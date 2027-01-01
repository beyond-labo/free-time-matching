use crate::*;

#[derive(serde::Deserialize)]
pub(crate) struct Incoming {
    method: String,
    path: String,
    authorization: String,
    idempotency_key: String,
    now: i64,
}

#[derive(Clone, Copy)]
enum Route {
    Profile,
    ProfileImage,
    Friendship,
    Availability,
    Hosting,
    Safety,
    Hints,
    Device,
    Deletion,
    Status,
}

fn route(method: &str, path: &[&str]) -> Result<Route> {
    use Route::*;
    if path.iter().any(|s| s.is_empty()) {
        return Err(missing());
    }
    Ok(match (method, path) {
        ("GET" | "PUT", ["me"]) => Profile,
        ("GET", ["profile-images", _]) => ProfileImage,
        ("GET", ["friendships"])
        | ("DELETE", ["friendships", _])
        | (
            "POST",
            ["friendship-invite-code", "rotate" | "resolve"]
            | ["friendship-requests"]
            | ["friendship-requests", _, "accept" | "reject" | "cancel"],
        ) => Friendship,
        ("GET", ["availability"])
        | ("PUT" | "DELETE", ["availability", _])
        | ("POST", ["availability", "intervals:union" | "intervals:subtract"]) => Availability,
        ("GET" | "POST", ["hostings"])
        | ("GET", ["hostings", _])
        | ("GET" | "POST", ["hostings", _, "messages"])
        | ("PUT", ["hostings", _, "response"])
        | ("POST", ["hostings", _, "cancel"]) => Hosting,
        ("GET" | "POST", ["safety", "blocks"])
        | ("DELETE", ["safety", "blocks", _])
        | ("POST", ["safety", "reports"]) => Safety,
        ("GET", ["invitation-hints" | "friend-availability"])
        | (
            "POST",
            [
                "invitation-hints" | "friend-availability",
                "acknowledgement",
            ],
        )
        | ("PUT", ["friend-availability", "visibility"]) => Hints,
        ("PUT", ["notifications", "device"]) => Device,
        ("POST", ["account-deletion-requests"]) => Deletion,
        ("GET", ["account-deletion-requests", _]) => Status,
        _ => return Err(missing()),
    })
}

fn unauthorized() -> Error {
    error(401, "unauthorized", "認証が必要です。")
}
async fn dispatch(io: &impl Io, mut input: Incoming) -> Result<(u16, Value)> {
    if input.method == "HEAD" {
        input.method = "GET".into();
    }
    if input.method == "GET" && input.path == "/healthz" {
        return Ok((200, json!({"status":"ok"})));
    }
    let segments: Vec<_> = input
        .path
        .strip_prefix("/v1/")
        .ok_or_else(missing)?
        .split('/')
        .collect();
    let path = segments.as_slice();
    let route = route(&input.method, path)?;
    let status_token = matches!(route, Route::Status);
    let token = input
        .authorization
        .strip_prefix(if status_token { "Deletion " } else { "Bearer " })
        .filter(|s| !s.is_empty() && !s.chars().any(char::is_whitespace))
        .ok_or_else(|| {
            if status_token {
                error(401, "unauthorized", "削除状況tokenが必要です。")
            } else {
                unauthorized()
            }
        })?;
    let actor = if status_token {
        String::new()
    } else {
        let verified = io.call("verify", json!(token)).await?;
        verified
            .as_str()
            .filter(|id| uuid(id))
            .ok_or_else(unauthorized)?
            .to_string()
    };
    let key = &input.idempotency_key;
    if matches!(route, Route::Deletion)
        && (!(8..=200).contains(&key.len()) || !key.bytes().all(|c| c.is_ascii_graphic()))
    {
        return Err(invalid(
            "invalid_idempotency_key",
            "Idempotency-Keyには8〜200文字のASCII文字列を指定してください。",
        ));
    }
    let body = match (input.method.as_str(), path) {
        ("GET", _)
        | ("DELETE", ["availability", _])
        | (
            "POST",
            ["friendship-invite-code", "rotate"]
            | [
                "invitation-hints" | "friend-availability",
                "acknowledgement",
            ],
        ) => Value::Null,
        _ => {
            let text = io.call("body", Value::Null).await?;
            serde_json::from_str(text.as_str().ok_or(Error::Unavailable)?).map_err(
                |_| match route {
                    Route::Safety => invalid("safety_invalid", "入力内容を確認してください。"),
                    _ => invalid("invalid_json", "JSON形式で入力してください。"),
                },
            )?
        }
    };
    let status = match (input.method.as_str(), path) {
        ("POST", ["safety", "reports"] | ["hostings"] | ["hostings", _, "messages"]) => 201,
        ("DELETE", ["availability", _]) => 204,
        _ => 200,
    };
    let req = Request {
        method: input.method,
        body,
        token: token.to_string(),
        actor,
        idempotency_key: input.idempotency_key,
        now: input.now,
    };
    let value = match route {
        Route::Profile => profile::handle(io, &req).await?,
        Route::ProfileImage => profile::image(io, &req, path[1]).await?,
        Route::Friendship => friendship::handle(io, &req, path).await?,
        Route::Availability => availability::handle(io, &req, path).await?,
        Route::Hosting => hosting::handle(io, &req, path).await?,
        Route::Safety => safety::handle(io, &req, path).await?,
        Route::Hints => hints::handle(io, &req, path).await?,
        Route::Device => notification::handle(io, &req, path).await?,
        Route::Deletion | Route::Status => deletion::handle(io, &req, path).await?,
    };
    Ok((status, value))
}
pub(crate) async fn respond(io: &impl Io, input: Incoming) -> (u16, Value) {
    match dispatch(io, input).await {
        Ok(res) => res,
        Err(Error::Api(status, value)) => (status, value),
        Err(_) => (
            503,
            json!({"error":{"code":"service_unavailable","message":"一時的に処理できません。時間をおいて再試行してください。"}}),
        ),
    }
}
#[cfg(test)]
mod tests {
    use super::*;
    fn get(path: &str) -> Incoming {
        Incoming {
            method: "GET".into(),
            path: path.into(),
            authorization: "".into(),
            idempotency_key: "".into(),
            now: 0,
        }
    }
    #[test]
    fn no_io_on_unknown_and_public_routes() {
        let io = Mock::new(vec![]);
        for path in [
            "/v1/automatic-scheduling",
            "/v1/hostings/",
            "/undefined",
            "/v1/availability/unknown",
        ] {
            assert_eq!(run(respond(&io, get(path))), (404, Value::Null));
        }
        assert_eq!(
            run(respond(&io, get("/healthz"))),
            (200, json!({"status":"ok"}))
        );
    }
    #[test]
    fn rejects_unauthorized_before_reading_body() {
        let io = Mock::new(vec![]);
        for auth in ["", "Bearer ", "Bearer a b", "Deletion test"] {
            let mut req = get("/v1/me");
            req.method = "PUT".into();
            req.authorization = auth.into();
            assert_eq!(run(respond(&io, req)).0, 401);
        }
    }
    #[test]
    fn does_not_propagate_upstream_errors() {
        let io = Mock::new(vec![
            Ok(json!("8e26166a-a14a-4933-a953-199798829ab5")),
            Err(Error::Db(500, json!({"message":"secret"}))),
        ]);
        let mut req = get("/v1/me");
        req.authorization = "Bearer test".into();
        let (status, body) = run(respond(&io, req));
        assert_eq!(status, 503);
        assert!(!body.to_string().contains("secret"));
    }
}
