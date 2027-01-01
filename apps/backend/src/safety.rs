use crate::*;
use serde::{Deserialize, Serialize};

#[derive(Deserialize, Serialize)]
#[serde(rename_all = "camelCase")]
struct BlockedPerson {
    user_id: String,
    nickname: String,
    icon_key: String,
}

fn invalid_input() -> Error {
    invalid("safety_invalid", "入力内容を確認してください。")
}

fn id(value: Option<&str>) -> Result<String> {
    value
        .filter(|s| uuid(s))
        .map(str::to_ascii_lowercase)
        .ok_or_else(invalid_input)
}

fn public_error(err: Error) -> Error {
    match err {
        Error::Db(_, payload) => match payload["message"].as_str() {
            Some("safety_invalid") => invalid_input(),
            // Unknown users, no prior contact and missing blocks are indistinguishable.
            Some("safety_unavailable") => {
                error(404, "safety_unavailable", "この操作はできません。")
            }
            Some("safety_conflict") => {
                error(409, "safety_conflict", "同じ操作が別の内容で送られました。")
            }
            _ => Error::Unavailable,
        },
        other => other,
    }
}

pub(crate) async fn handle(io: &impl Io, req: &Request, path: &[&str]) -> Result<Value> {
    let input = &req.body;
    let operation = || id(input["operationId"].as_str());
    let (name, args, field, expected) = match (req.method.as_str(), path) {
        ("GET", ["safety", "blocks"]) => {
            let list = rpc(io, req, "safety_blocks", json!({}))
                .await
                .map_err(public_error)?;
            if !list
                .as_array()
                .is_some_and(|rows| rows.iter().all(Value::is_object))
            {
                return Err(Error::Unavailable);
            }
            let blocks: Vec<BlockedPerson> =
                serde_json::from_value(list).map_err(|_| Error::Unavailable)?;
            if !blocks.iter().all(|p| uuid(&p.user_id)) {
                return Err(Error::Unavailable);
            }
            return Ok(json!({"blocks": blocks}));
        }
        ("POST", ["safety", "blocks"]) => (
            "safety_block",
            json!({"p_target": id(input["userId"].as_str())?, "p_operation_id": operation()?}),
            "blocked",
            true,
        ),
        ("DELETE", ["safety", "blocks", user_id]) => (
            "safety_unblock",
            json!({"p_target": id(Some(user_id))?, "p_operation_id": operation()?}),
            "blocked",
            false,
        ),
        ("POST", ["safety", "reports"]) => {
            let Some(reason @ ("spam" | "harassment" | "other")) = input["reason"].as_str() else {
                return Err(invalid_input());
            };
            // The database finds who wrote the message, so the client names only the message.
            if !input["messageId"].is_null() {
                let args = json!({
                    "p_message_id": id(input["messageId"].as_str())?,
                    "p_reason": reason,
                    "p_operation_id": operation()?,
                });
                let result = rpc(io, req, "safety_report_message", args)
                    .await
                    .map_err(public_error)?;
                if result["reported"] != true {
                    return Err(Error::Unavailable);
                }
                return Ok(json!({"reported": true}));
            }
            let hosting = match &input["hostingId"] {
                Value::Null => None,
                value => Some(id(value.as_str())?),
            };
            (
                "safety_report",
                json!({
                    "p_target": id(input["userId"].as_str())?,
                    "p_operation_id": operation()?,
                    "p_hosting_id": hosting,
                    "p_reason": reason,
                }),
                "reported",
                true,
            )
        }
        _ => return Err(missing()),
    };
    let result = rpc(io, req, name, args).await.map_err(public_error)?;
    if result[field] != expected {
        return Err(Error::Unavailable);
    }
    Ok(json!({(field): expected}))
}

#[cfg(test)]
mod tests {
    use super::*;
    const USER: &str = "00000000-0000-4000-8000-0000000000bb";
    const HOSTING: &str = "00000000-0000-4000-8000-0000000000cc";
    const OP: &str = "00000000-0000-4000-8000-0000000000dd";

    #[test]
    fn block_and_unblock_send_only_target_and_operation_under_callers_token() {
        let io = Mock::new(vec![
            Ok(json!({"blocked": true, "extra": 1})),
            Ok(json!({"blocked": false})),
        ]);
        let create = request(
            "POST",
            "/v1/safety/blocks",
            json!({"userId": USER.to_uppercase(), "operationId": OP, "actorId": USER}),
        );
        let remove = request(
            "DELETE",
            &format!("/v1/safety/blocks/{USER}"),
            json!({"userId": OP, "operationId": OP}),
        );
        assert_eq!(
            run(handle(&io, &create, &["safety", "blocks"])).unwrap(),
            json!({"blocked": true})
        );
        assert_eq!(
            run(handle(&io, &remove, &["safety", "blocks", USER])).unwrap(),
            json!({"blocked": false})
        );
        let calls = io.calls.borrow();
        assert_eq!(calls[0].1["path"], "/rest/v1/rpc/safety_block");
        assert_eq!(calls[1].1["path"], "/rest/v1/rpc/safety_unblock");
        for (_, args) in calls.iter() {
            assert_eq!(args["token"], create.token);
            assert_eq!(
                args["body"],
                json!({"p_target": USER, "p_operation_id": OP})
            );
        }
    }

    #[test]
    fn reports_preserve_operation_and_optional_hosting_without_extra_fields() {
        for hosting in [None, Some(HOSTING)] {
            let io = Mock::new(vec![Ok(json!({"reported": true, "private": 1}))]);
            let mut body = json!({"userId": USER, "reason": "harassment", "operationId": OP});
            if let Some(id) = hosting {
                body["hostingId"] = json!(id);
            }
            let req = request("POST", "/v1/safety/reports", body);
            assert_eq!(
                run(handle(&io, &req, &["safety", "reports"])).unwrap(),
                json!({"reported": true})
            );
            let calls = io.calls.borrow();
            assert_eq!(calls[0].1["path"], "/rest/v1/rpc/safety_report");
            assert_eq!(
                calls[0].1["body"],
                json!({"p_target": USER, "p_reason": "harassment", "p_hosting_id": hosting, "p_operation_id": OP})
            );
        }
    }

    #[test]
    fn message_report_names_only_the_message() {
        let io = Mock::new(vec![Ok(json!({"reported": true}))]);
        let body =
            json!({"userId": USER, "messageId": HOSTING, "reason": "spam", "operationId": OP});
        let req = request("POST", "/v1/safety/reports", body);
        assert_eq!(
            run(handle(&io, &req, &["safety", "reports"])).unwrap(),
            json!({"reported": true})
        );
        let calls = io.calls.borrow();
        assert_eq!(calls[0].1["path"], "/rest/v1/rpc/safety_report_message");
        assert_eq!(
            calls[0].1["body"],
            json!({"p_message_id": HOSTING, "p_reason": "spam", "p_operation_id": OP})
        );
    }

    #[test]
    fn rejects_bad_input_before_rpc() {
        let io = Mock::new(vec![]);
        for (route, body) in [
            ("blocks", json!({"userId": "bad", "operationId": OP})),
            ("blocks", json!({"userId": USER})),
            ("blocks", json!([USER])),
            (
                "reports",
                json!({"userId": USER, "operationId": OP, "reason": "rude"}),
            ),
            (
                "reports",
                json!({"userId": USER, "operationId": OP, "reason": "spam", "hostingId": "h1"}),
            ),
        ] {
            let req = request("POST", &format!("/v1/safety/{route}"), body);
            assert_eq!(
                run(handle(&io, &req, &["safety", route])),
                Err(invalid_input())
            );
        }
        let req = request(
            "DELETE",
            "/v1/safety/blocks/bad",
            json!({"operationId": OP}),
        );
        assert_eq!(
            run(handle(&io, &req, &["safety", "blocks", "bad"])),
            Err(invalid_input())
        );
        assert!(io.calls.borrow().is_empty());
    }

    #[test]
    fn lists_only_public_profile_fields_and_rejects_invalid_ids() {
        let io = Mock::new(vec![
            Ok(
                json!([{"userId": USER, "nickname": "Two", "iconKey":"figure.run", "blockedAt":"private"}]),
            ),
            Ok(json!([{"userId": "x", "nickname": "Two", "iconKey":"figure.run"}])),
            Ok(json!([[USER, "Two", "private"]])),
        ]);
        let req = request("GET", "/v1/safety/blocks", Value::Null);
        let path = ["safety", "blocks"];
        assert_eq!(
            run(handle(&io, &req, &path)).unwrap(),
            json!({"blocks": [{"userId": USER, "nickname": "Two", "iconKey":"figure.run"}]})
        );
        for _ in 0..2 {
            assert_eq!(run(handle(&io, &req, &path)), Err(Error::Unavailable));
        }
    }

    #[test]
    fn conceals_db_reason_and_maps_conflicts() {
        for status in [403, 404] {
            let err = public_error(Error::Db(
                status,
                json!({"message":"safety_unavailable","details":USER}),
            ));
            assert_eq!(
                err,
                error(404, "safety_unavailable", "この操作はできません。")
            );
        }
        assert!(matches!(
            public_error(Error::Db(409, json!({"message":"safety_conflict"}))),
            Error::Api(409, _)
        ));
        assert_eq!(
            public_error(Error::Db(500, json!({"details":USER}))),
            Error::Unavailable
        );
    }
}
