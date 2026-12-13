use crate::*;
use serde::{Deserialize, Serialize};

const ALPHABET: &[u8; 32] = b"ABCDEFGHJKLMNPQRSTUVWXYZ23456789";
const LIFETIME_MS: i64 = 7 * 24 * 60 * 60 * 1000;

// Supabase uses snake_case. The public projection must not expose extra fields
// (e.g. online status, unrelated profile data or a code hash).
#[derive(Deserialize, Serialize)]
#[serde(rename_all(serialize = "camelCase"))]
struct Profile {
    user_id: String,
    nickname: String,
    preset_icon_key: String,
}

#[derive(Deserialize, Serialize)]
#[serde(rename_all(serialize = "camelCase"))]
struct InviteCode {
    value: String,
    expires_at: String,
}

#[derive(Deserialize, Serialize)]
#[serde(rename_all(serialize = "camelCase"))]
struct Friend {
    profile: Profile,
    version: u64,
    created_at: String,
}

#[derive(Deserialize, Serialize)]
#[serde(rename_all(serialize = "camelCase"))]
struct Pending {
    id: String,
    profile: Profile,
    version: u64,
    created_at: String,
}

#[derive(Deserialize, Serialize)]
#[serde(rename_all(serialize = "camelCase"))]
struct Snapshot {
    invite_code: Option<InviteCode>,
    friends: Vec<Friend>,
    incoming_requests: Vec<Pending>,
    outgoing_requests: Vec<Pending>,
}

fn public_error(err: Error) -> Error {
    match err {
        Error::Db(_, value) => match value["message"].as_str() {
            Some("invite_code_unavailable") => error(
                404,
                "invite_code_unavailable",
                "この招待コードは利用できません。共有した相手に新しいコードを確認してください。",
            ),
            Some("friendship_unavailable") => error(
                404,
                "friendship_unavailable",
                "この友達関係は利用できません。最新の状態を確認してください。",
            ),
            Some("friendship_conflict") => error(
                409,
                "friendship_conflict",
                "友達の状態が更新されました。最新の状態を確認してください。",
            ),
            _ => Error::Unavailable,
        },
        other => other,
    }
}

fn require_object(body: &Value) -> Result<()> {
    if body.is_object() {
        Ok(())
    } else {
        Err(invalid("invalid_json", "JSON形式で入力してください。"))
    }
}

fn required_uuid<'a>(id: Option<&'a str>, field: &str) -> Result<&'a str> {
    id.filter(|s| {
        uuid(s)
            && matches!(s.as_bytes()[14], b'1'..=b'8')
            && matches!(
                s.as_bytes()[19].to_ascii_lowercase(),
                b'8' | b'9' | b'a' | b'b'
            )
    })
    .ok_or_else(|| {
        invalid(
            "invalid_friendship_request",
            &format!("{field}を確認してください。"),
        )
    })
}

fn mutation(body: &Value) -> Result<(&str, u64)> {
    require_object(body)?;
    let version = body["expectedVersion"]
        .as_u64()
        .filter(|v| (1..=9_007_199_254_740_991).contains(v))
        .ok_or_else(|| invalid("invalid_friendship_request", "versionを確認してください。"))?;
    Ok((
        required_uuid(body["operationId"].as_str(), "operationId")?,
        version,
    ))
}

fn read_code(body: &Value) -> Result<String> {
    require_object(body)?;
    let bad = || invalid("invalid_invite_code", "招待コードを確認してください。");
    let value = body["code"]
        .as_str()
        .ok_or_else(bad)?
        .trim()
        .to_ascii_uppercase();
    let mut parts = value.split('-');
    if parts.next() != Some("HIMA")
        || !(0..4).all(|_| {
            parts.next().is_some_and(|group| {
                group.len() == 4 && group.bytes().all(|c| ALPHABET.contains(&c))
            })
        })
        || parts.next().is_some()
    {
        return Err(bad());
    }
    Ok(value)
}

async fn code_hash(io: &impl Io, code: &str) -> Result<String> {
    let digest = io.call("sha256", json!(code)).await?;
    let hash = digest
        .as_str()
        .filter(|s| s.len() == 64 && s.bytes().all(|c| c.is_ascii_hexdigit()))
        .ok_or(Error::Unavailable)?;
    Ok(hash.to_ascii_lowercase())
}

async fn generate(io: &impl Io, now: i64) -> Result<Value> {
    let bytes: [u8; 16] = serde_json::from_value(io.call("randomBytes", json!(16)).await?)
        .map_err(|_| Error::Unavailable)?;
    let mut code = String::from("HIMA");
    for group in bytes.chunks_exact(4) {
        code.push('-');
        for byte in group {
            code.push(ALPHABET[(byte & 31) as usize] as char);
        }
    }
    let hash = code_hash(io, &code).await?;
    let expires = iso(now.checked_add(LIFETIME_MS).ok_or(Error::Unavailable)?)?;
    Ok(json!({"p_code": code, "p_code_hash": hash, "p_expires_at": expires}))
}

async fn snapshot(io: &impl Io, req: &Request, name: &str, args: Value) -> Result<Snapshot> {
    let payload = rpc(io, req, name, args).await.map_err(public_error)?;
    if !matches!(
        payload.get("invite_code"),
        Some(Value::Null | Value::Object(_))
    ) {
        return Err(Error::Unavailable);
    }
    for field in ["friends", "incoming_requests", "outgoing_requests"] {
        let rows = payload[field].as_array().ok_or(Error::Unavailable)?;
        if !rows.iter().all(|row| row["profile"].is_object()) {
            return Err(Error::Unavailable);
        }
    }
    serde_json::from_value(payload).map_err(|_| Error::Unavailable)
}

pub(crate) async fn handle(io: &impl Io, req: &Request, path: &[&str]) -> Result<Value> {
    let input = &req.body;
    let (name, args) = match (req.method.as_str(), path) {
        ("GET", ["friendships"]) => {
            let current = snapshot(io, req, "friendship_snapshot", json!({})).await?;
            if current.invite_code.is_some() {
                return Ok(json!(current));
            }
            // The RPC rechecks under lock, so concurrent first loads do not rotate a code.
            ("ensure_friend_invite_code", generate(io, req.now).await?)
        }
        ("POST", ["friendship-invite-code", "rotate"]) => {
            ("rotate_friend_invite_code", generate(io, req.now).await?)
        }
        ("POST", ["friendship-invite-code", "resolve"]) => {
            let code = read_code(input)?;
            let hash = code_hash(io, &code).await?;
            let payload = rpc(
                io,
                req,
                "resolve_friend_invite_code",
                json!({"p_code_hash":hash}),
            )
            .await
            .map_err(public_error)?;
            if !payload.is_object() {
                return Err(Error::Unavailable);
            }
            let candidate: Profile =
                serde_json::from_value(payload).map_err(|_| Error::Unavailable)?;
            return Ok(json!({"candidate": candidate}));
        }
        ("POST", ["friendship-requests"]) => {
            let code = read_code(input)?;
            let operation = required_uuid(input["operationId"].as_str(), "operationId")?;
            let hash = code_hash(io, &code).await?;
            (
                "send_friend_request",
                json!({"p_operation_id": operation, "p_code_hash": hash}),
            )
        }
        (
            "POST",
            [
                "friendship-requests",
                id,
                transition @ ("accept" | "reject" | "cancel"),
            ],
        ) => {
            let id = required_uuid(Some(id), "requestId")?;
            let (operation, version) = mutation(input)?;
            (
                "transition_friend_request",
                json!({
                    "p_request_id": id, "p_transition": transition,
                    "p_operation_id": operation, "p_expected_version": version,
                }),
            )
        }
        ("DELETE", ["friendships", id]) => {
            let id = required_uuid(Some(id), "friendId")?;
            let (operation, version) = mutation(input)?;
            (
                "remove_friendship",
                json!({
                    "p_friend_id": id, "p_operation_id": operation, "p_expected_version": version,
                }),
            )
        }
        _ => return Err(missing()),
    };
    Ok(json!(snapshot(io, req, name, args).await?))
}

#[cfg(test)]
mod tests {
    use super::*;
    const CODE: &str = "HIMA-ABCD-EFGH-JKLM-NPQR";
    const ID: &str = "00000000-0000-4000-8000-000000000001";
    const OP: &str = "00000000-0000-4000-8000-000000000002";

    fn empty() -> Value {
        json!({"invite_code":null, "friends":[], "incoming_requests":[], "outgoing_requests":[]})
    }
    fn profile() -> Value {
        json!({"user_id":ID, "nickname":"りく", "preset_icon_key":"figure.run", "private":"hidden"})
    }
    fn digest() -> Value {
        json!("ab".repeat(32))
    }
    fn random_bytes() -> Value {
        json!((0..16).collect::<Vec<u8>>())
    }

    #[test]
    fn first_snapshot_ensures_one_code_and_reuses_it() {
        let mut issued = empty();
        issued["invite_code"] =
            json!({"value":CODE, "expires_at":"2026-12-20T00:00:00.000Z", "code_hash":digest()});
        let io = Mock::new(vec![
            Ok(empty()),
            Ok(random_bytes()),
            Ok(digest()),
            Ok(issued.clone()),
            Ok(issued),
        ]);
        let mut req = request("GET", "/v1/friendships", Value::Null);
        req.now = instant("2026-12-13T00:00:00Z").unwrap();
        for _ in 0..2 {
            let out = run(handle(&io, &req, &["friendships"])).unwrap();
            assert_eq!(
                out["inviteCode"],
                json!({"value":CODE, "expiresAt":"2026-12-20T00:00:00.000Z"})
            );
        }
        let calls = io.calls.borrow();
        assert_eq!(calls.len(), 5);
        assert_eq!(calls[0].1["path"], "/rest/v1/rpc/friendship_snapshot");
        assert_eq!(calls[1], ("randomBytes".into(), json!(16)));
        assert_eq!(calls[2], ("sha256".into(), json!(CODE)));
        assert_eq!(calls[3].1["path"], "/rest/v1/rpc/ensure_friend_invite_code");
        assert_eq!(
            calls[3].1["body"],
            json!({"p_code":CODE, "p_code_hash":digest(), "p_expires_at":"2026-12-20T00:00:00.000Z"})
        );
    }

    #[test]
    fn rejects_positional_rpc_data_in_place_of_named_profile_fields() {
        let mut response = empty();
        response["friends"] = json!([{"profile":[ID,"Two","hidden"], "version":1,"created_at":"2026-12-13T00:00:00Z"}]);
        let io = Mock::new(vec![Ok(response)]);
        let req = request("GET", "/v1/friendships", Value::Null);
        assert_eq!(
            run(handle(&io, &req, &["friendships"])),
            Err(Error::Unavailable)
        );
    }

    #[test]
    fn rotation_uses_atomic_rpc_and_fails_without_random_bytes() {
        let io = Mock::new(vec![
            Ok(random_bytes()),
            Ok(digest()),
            Ok(empty()),
            Ok(json!([])),
        ]);
        let req = request("POST", "/v1/friendship-invite-code/rotate", Value::Null);
        let path = ["friendship-invite-code", "rotate"];
        run(handle(&io, &req, &path)).unwrap();
        assert_eq!(
            io.calls.borrow()[2].1["path"],
            "/rest/v1/rpc/rotate_friend_invite_code"
        );
        assert_eq!(run(handle(&io, &req, &path)), Err(Error::Unavailable));
    }

    #[test]
    fn resolve_normalizes_then_sends_hash_and_projects_only_candidate() {
        let io = Mock::new(vec![Ok(digest()), Ok(profile())]);
        let req = request(
            "POST",
            "/v1/friendship-invite-code/resolve",
            json!({"code":format!(" {} ", CODE.to_lowercase())}),
        );
        let out = run(handle(&io, &req, &["friendship-invite-code", "resolve"])).unwrap();
        assert_eq!(
            out,
            json!({"candidate":{"userId":ID, "nickname":"りく", "presetIconKey":"figure.run"}})
        );
        let calls = io.calls.borrow();
        assert_eq!(calls[0], ("sha256".into(), json!(CODE)));
        assert_eq!(calls[1].1["body"], json!({"p_code_hash":digest()}));
        assert_eq!(calls[1].1["token"], req.token);
    }

    #[test]
    fn retries_send_same_operation_and_filter_pending_fields() {
        let mut pending = empty();
        pending["outgoing_requests"] = json!([{"id":ID,"profile":profile(),"version":1,"created_at":"2026-12-13T00:00:00Z","activity":"hidden"}]);
        let io = Mock::new(vec![
            Ok(digest()),
            Ok(pending.clone()),
            Ok(digest()),
            Ok(pending),
        ]);
        let req = request(
            "POST",
            "/v1/friendship-requests",
            json!({"code":CODE, "operationId":OP, "actorId":ID}),
        );
        for _ in 0..2 {
            let out = run(handle(&io, &req, &["friendship-requests"])).unwrap();
            assert_eq!(out["incomingRequests"], json!([]));
            assert_eq!(
                out["outgoingRequests"][0],
                json!({"id":ID, "profile":{"userId":ID, "nickname":"りく", "presetIconKey":"figure.run"}, "createdAt":"2026-12-13T00:00:00Z", "version":1})
            );
        }
        let calls = io.calls.borrow();
        assert_eq!(calls[1], calls[3]);
        assert_eq!(calls[1].1["path"], "/rest/v1/rpc/send_friend_request");
        assert_eq!(
            calls[1].1["body"],
            json!({"p_operation_id":OP,"p_code_hash":digest()})
        );
    }

    #[test]
    fn transitions_and_removal_bind_id_and_version() {
        let body = json!({"expectedVersion":2,"operationId":OP});
        for action in ["accept", "reject", "cancel"] {
            let mut response = empty();
            if action == "accept" {
                response["friends"] =
                    json!([{"profile":profile(),"version":3,"created_at":"2026-12-13T00:00:00Z"}]);
            }
            let io = Mock::new(vec![Ok(response)]);
            let req = request(
                "POST",
                &format!("/v1/friendship-requests/{ID}/{action}"),
                body.clone(),
            );
            let out = run(handle(&io, &req, &["friendship-requests", ID, action])).unwrap();
            if action == "accept" {
                assert_eq!(out["friends"][0]["profile"]["userId"], ID);
            }
            let calls = io.calls.borrow();
            assert_eq!(calls[0].1["path"], "/rest/v1/rpc/transition_friend_request");
            assert_eq!(
                calls[0].1["body"],
                json!({"p_request_id":ID,"p_transition":action,"p_expected_version":2,"p_operation_id":OP})
            );
        }
        let io = Mock::new(vec![Ok(empty())]);
        let req = request("DELETE", &format!("/v1/friendships/{ID}"), body);
        let out = run(handle(&io, &req, &["friendships", ID])).unwrap();
        assert_eq!(out["friends"], json!([]));
        assert_eq!(
            io.calls.borrow()[0].1["body"],
            json!({"p_friend_id":ID,"p_expected_version":2,"p_operation_id":OP})
        );
    }

    #[test]
    fn rejects_bad_code_operation_id_and_version_before_io() {
        let io = Mock::new(vec![]);
        for code in [
            "HIMA-ABCD-EFGH-IJKL-MNOP",
            "HIMA-ABCD-EFGH-JKLM",
            "HIMA-ABCD-EFGH-JKLM-NPQR-",
        ] {
            assert!(read_code(&json!({"code":code})).is_err());
        }
        for body in [
            json!({"operationId": "00000000-0000-0000-0000-000000000000", "expectedVersion":1}),
            json!({"operationId":OP,"expectedVersion":0}),
            json!({"operationId":OP,"expectedVersion":1.5}),
            json!({"operationId":OP,"expectedVersion":9_007_199_254_740_992_u64}),
        ] {
            let req = request(
                "POST",
                &format!("/v1/friendship-requests/{ID}/accept"),
                body,
            );
            assert!(matches!(
                run(handle(&io, &req, &["friendship-requests", ID, "accept"])),
                Err(Error::Api(400, _))
            ));
        }
        assert!(io.calls.borrow().is_empty());
    }

    #[test]
    fn masks_private_reasons_and_returns_conflict_for_stale_versions() {
        for (name, status) in [
            ("invite_code_unavailable", 404),
            ("friendship_unavailable", 404),
            ("friendship_conflict", 409),
        ] {
            let err = public_error(Error::Db(400, json!({"message":name,"details":CODE})));
            let Error::Api(actual, body) = err else {
                panic!()
            };
            assert_eq!(actual, status);
            assert_eq!(body["error"]["code"], name);
            assert!(!body.to_string().contains(CODE));
        }
    }
}
