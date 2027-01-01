//! User-scoped device registration and service-only, leased delivery.
use crate::*;
use futures_util::future::join_all;

const APP_TITLE: &str = "アイマノ";
const INVITATION_BODY: &str = "新しいお誘いが届きました。アプリで確認してください。";

/// The displayed title and body. Without content, as from an older database or for a hosting the
/// recipient can no longer see, the text names nobody.
fn invitation_text(content: &Value) -> (String, String) {
    let text = |key: &str| content[key].as_str().filter(|s| !s.trim().is_empty());
    let Some(host) = text("hostName") else {
        return (APP_TITLE.into(), INVITATION_BODY.into());
    };
    let what = text("activity").or(match text("category") {
        Some("game") => Some("ゲーム"),
        Some("meal") => Some("ご飯"),
        Some("call") => Some("通話"),
        Some("work") => Some("作業"),
        _ => None,
    });
    (
        format!("{host}さんからお誘い"),
        match what {
            Some(what) => format!("{what}\nアプリで返事できます。"),
            None => "アプリで日時を確認して、返事できます。".into(),
        },
    )
}

/// Says who wrote, never what: the text may be read only inside the app.
fn message_text(content: &Value) -> (String, String) {
    match content["senderName"]
        .as_str()
        .filter(|s| !s.trim().is_empty())
    {
        Some(sender) => (
            format!("{sender}さんからひとこと"),
            "アプリで確認できます。".into(),
        ),
        None => (
            APP_TITLE.into(),
            "お誘いにひとことが届きました。アプリで確認してください。".into(),
        ),
    }
}

fn destination(value: &Value) -> Option<(&str, &str)> {
    let token = value["token"].as_str()?;
    let environment = value["environment"].as_str()?;
    (token.len() == 64
        && token.bytes().all(|b| b.is_ascii_hexdigit())
        && matches!(environment, "sandbox" | "production"))
    .then_some((token, environment))
}

pub(crate) async fn handle(io: &impl Io, req: &Request, path: &[&str]) -> Result<Value> {
    if (req.method.as_str(), path) != ("PUT", &["notifications", "device"][..]) {
        return Err(missing());
    }
    let bad_input = || invalid("notification_invalid", "入力内容を確認してください。");
    let (token, environment) = destination(&req.body).ok_or_else(bad_input)?;
    let enabled = req.body["enabled"].as_bool().ok_or_else(bad_input)?;
    let result = rpc(io, req, "notification_device", json!({
        "p_token": token.to_ascii_lowercase(), "p_environment": environment, "p_enabled": enabled
    })).await;
    match result {
        Err(Error::Db(_, msg)) if msg["message"] == "notification_invalid" => Err(bad_input()),
        Ok(device) => {
            let enabled = device["enabled"].as_bool().ok_or(Error::Unavailable)?;
            Ok(json!({"device":{"enabled":enabled}}))
        }
        Err(other) => Err(other),
    }
}

fn delivery_id(id: &str) -> bool {
    uuid(id)
        && matches!(id.as_bytes()[14], b'1'..=b'8')
        && matches!(
            id.as_bytes()[19].to_ascii_lowercase(),
            b'8' | b'9' | b'a' | b'b'
        )
}

struct Delivery<'a> {
    id: &'a str,
    token: &'a str,
    environment: &'a str,
    recipient: &'a str,
    kind: &'a str,
    title: String,
    body: String,
}

impl<'a> Delivery<'a> {
    fn parse(item: &'a Value) -> Option<Self> {
        let (token, environment) = destination(item)?;
        let id = item["id"].as_str().filter(|s| delivery_id(s))?;
        let recipient = item["recipientId"].as_str().filter(|s| delivery_id(s))?;
        let kind = item["kind"].as_str()?;
        let (title, body) = match kind {
            "hosting_invitation" => invitation_text(&item["content"]),
            "hosting_message" => message_text(&item["content"]),
            _ => return None,
        };
        Some(Self {
            id,
            token,
            environment,
            recipient,
            kind,
            title,
            body,
        })
    }

    async fn send(self, io: &impl Io) -> Result<()> {
        // Only explicitly allowed fields cross the APNs adapter boundary.
        let response = io
            .call(
                "apns",
                json!({
                    "id": self.id, "token": self.token, "environment": self.environment,
                    "recipientId": self.recipient, "kind": self.kind,
                    "title": self.title, "body": self.body
                }),
            )
            .await;
        let outcome = match response.as_ref().ok().and_then(Value::as_str) {
            Some("sent") => "sent",
            Some("invalid_token") => "invalid_token",
            _ => "retry",
        };
        admin(
            io,
            "POST",
            "/rest/v1/rpc/notification_delivery_finish",
            json!({"p_id":self.id, "p_outcome":outcome}),
            "",
        )
        .await?;
        if outcome == "retry" {
            return Err(Error::Unavailable);
        }
        Ok(())
    }
}

pub(crate) async fn scheduled(io: &impl Io) -> Result<()> {
    let claims = admin(
        io,
        "POST",
        "/rest/v1/rpc/notification_delivery_claim",
        json!({}),
        "",
    )
    .await?;
    let batch = claims
        .as_array()
        .filter(|rows| rows.len() <= 50)
        .ok_or(Error::Unavailable)?;
    // Validate the entire lease before the first send. Unknown kinds are retried
    // after expiry, when a newer Worker may support them.
    let deliveries = batch
        .iter()
        .map(Delivery::parse)
        .collect::<Option<Vec<_>>>()
        .ok_or(Error::Unavailable)?;
    // Wait for every acknowledgement even if another push or finish failed.
    let outcomes = join_all(deliveries.into_iter().map(|d| d.send(io))).await;
    outcomes.into_iter().collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    const DEVICE_PATH: &[&str] = &["notifications", "device"];

    fn device() -> Value {
        json!({"token": "AB".repeat(32), "environment":"production", "enabled":false, "userId":"ignored"})
    }

    fn delivery(index: u8) -> Value {
        json!({"id":format!("00000000-0000-4000-8000-{index:012}"), "environment":"sandbox",
               "token":"ab".repeat(32), "recipientId":"00000000-0000-4000-8000-0000000000aa",
               "kind":"hosting_invitation","privateMessage":"ignored"})
    }

    #[test]
    fn device_owner_comes_from_jwt_and_only_enabled_is_returned() {
        let io = Mock::new(vec![Ok(json!({"enabled":false,"token":"hidden"}))]);
        let req = request("PUT", "/v1/notifications/device", device());
        assert_eq!(
            run(handle(&io, &req, DEVICE_PATH)).unwrap(),
            json!({"device":{"enabled":false}})
        );
        let calls = io.calls.borrow();
        let args = &calls[0].1;
        assert_eq!(args["token"], req.token);
        assert_eq!(args["admin"], false);
        assert_eq!(args["path"], "/rest/v1/rpc/notification_device");
        assert_eq!(
            args["body"],
            json!({"p_token":"ab".repeat(32),"p_environment":"production","p_enabled":false})
        );
    }

    #[test]
    fn invalid_device_does_not_reach_rpc() {
        let io = Mock::new(vec![]);
        for (key, value) in [
            ("token", json!("short")),
            ("token", json!("g".repeat(64))),
            ("environment", json!("staging")),
            ("enabled", json!("yes")),
        ] {
            let mut body = device();
            body[key] = value;
            let req = request("PUT", "/v1/notifications/device", body);
            assert!(matches!(
                run(handle(&io, &req, DEVICE_PATH)),
                Err(Error::Api(400, _))
            ));
        }
        assert!(io.calls.borrow().is_empty());
    }

    #[test]
    fn registration_maps_errors_and_fails_closed_on_a_malformed_response() {
        let req = request("PUT", "/v1/notifications/device", device());
        let io = Mock::new(vec![
            Err(Error::Db(400, json!({"message":"notification_invalid"}))),
            Err(Error::Db(
                400,
                json!({"message":"account_deletion_in_progress"}),
            )),
            Ok(json!([])),
        ]);
        assert!(matches!(
            run(handle(&io, &req, DEVICE_PATH)),
            Err(Error::Api(400, _))
        ));
        assert!(matches!(
            run(handle(&io, &req, DEVICE_PATH)),
            Err(Error::Api(403, _))
        ));
        assert_eq!(run(handle(&io, &req, DEVICE_PATH)), Err(Error::Unavailable));
    }

    #[test]
    fn validate_every_claim_before_sending() {
        for (field, value) in [
            ("token", "../../private"),
            ("kind", "toString"),
            ("kind", "future_kind"),
            ("recipientId", "someone"),
            ("environment", "staging"),
            ("id", "00000000-0000-0000-0000-000000000000"),
        ] {
            let mut bad = delivery(2);
            bad[field] = json!(value);
            let io = Mock::new(vec![Ok(json!([delivery(1), bad]))]);
            assert!(run(scheduled(&io)).is_err());
            assert_eq!(io.calls.borrow().len(), 1);
        }
        let io = Mock::new(vec![Ok(json!(vec![delivery(1); 51]))]);
        assert!(run(scheduled(&io)).is_err());
        assert_eq!(io.calls.borrow().len(), 1);
    }

    #[test]
    fn invitation_text_names_the_host_and_what_to_do() {
        let text = |content: Value| invitation_text(&content);
        assert_eq!(
            text(
                json!({"hostName":"はる","activity":"新しいボドゲ","category":null,"area":"shibuya"})
            ),
            (
                "はるさんからお誘い".into(),
                "新しいボドゲ\nアプリで返事できます。".into()
            )
        );
        assert!(
            text(json!({"hostName":"はる","activity":null,"category":"meal"}))
                .1
                .starts_with("ご飯\n")
        );
        assert_eq!(
            text(json!({"hostName":"はる","activity":null,"category":null})).1,
            "アプリで日時を確認して、返事できます。"
        );
        for unknown in [
            Value::Null,
            json!({"activity":"新しいボドゲ"}),
            json!({"hostName":" "}),
        ] {
            assert_eq!(text(unknown), (APP_TITLE.into(), INVITATION_BODY.into()));
        }
    }

    #[test]
    fn message_push_names_the_sender_without_the_text() {
        let mut item = delivery(1);
        item["kind"] = json!("hosting_message");
        item["content"] = json!({"senderName":"はる","body":"secret"});
        let push = Delivery::parse(&item).unwrap();
        assert_eq!(push.title, "はるさんからひとこと");
        assert!(!push.body.contains("secret"));
        item["content"] = Value::Null;
        assert_eq!(Delivery::parse(&item).unwrap().title, APP_TITLE);
    }

    #[test]
    fn one_failed_send_does_not_prevent_other_finishes() {
        let io = Mock::new(vec![
            Ok(json!([delivery(1), delivery(2), delivery(3)])),
            Err(Error::Unavailable),
            Ok(Value::Null),
            Ok(json!("sent")),
            Ok(Value::Null),
            Ok(json!("invalid_token")),
            Ok(Value::Null),
        ]);
        assert!(run(scheduled(&io)).is_err());
        let log = io.calls.borrow();
        assert_eq!(log[0].1["path"], "/rest/v1/rpc/notification_delivery_claim");
        assert_eq!(log[0].1["admin"], true);
        for (i, expected) in ["retry", "sent", "invalid_token"].iter().enumerate() {
            let (op, push) = &log[1 + 2 * i];
            assert_eq!(op, "apns");
            assert_eq!(push["title"], APP_TITLE);
            assert_eq!(push["body"], INVITATION_BODY);
            assert!(push.get("privateMessage").is_none());
            let finish = &log[2 + 2 * i].1;
            assert_eq!(finish["path"], "/rest/v1/rpc/notification_delivery_finish");
            assert_eq!(finish["admin"], true);
            assert_eq!(
                finish["body"],
                json!({"p_id":delivery(i as u8+1)["id"],"p_outcome":expected})
            );
        }
    }

    #[test]
    fn failure_to_persist_a_finish_leaves_a_recoverable_lease() {
        let io = Mock::new(vec![
            Ok(json!([delivery(1), delivery(2)])),
            Ok(json!("sent")),
            Err(Error::Unavailable),
            Ok(json!("sent")),
            Ok(Value::Null),
        ]);
        assert!(run(scheduled(&io)).is_err());
        assert_eq!(io.calls.borrow().len(), 5);
        let ok = Mock::new(vec![
            Ok(json!([delivery(1)])),
            Ok(json!("sent")),
            Ok(Value::Null),
        ]);
        assert!(run(scheduled(&ok)).is_ok());
    }
}
