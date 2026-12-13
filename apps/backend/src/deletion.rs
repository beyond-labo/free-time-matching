//! An accepted deletion blocks normal access immediately. Only the creator of
//! that receipt may revoke the Apple credential and hard-delete the Auth user.
use crate::*;
use serde::Deserialize;

const TABLE: &str = "/rest/v1/account_deletion_requests";
const COLUMNS: &str = "id,user_id,idempotency_key,reference,status,message";
const ACTION_REQUIRED: &str = "アカウントへのアクセスは停止しました。削除処理を再試行するため、しばらくしてから状況を確認してください。";

#[derive(Deserialize)]
struct Status {
    reference: String,
    status: String,
    message: Option<String>,
}

impl Status {
    fn project(&self) -> Result<Value> {
        let status = match self.status.as_str() {
            "action_required" => "actionRequired",
            s @ ("accepted" | "processing" | "completed") => s,
            _ => return Err(Error::Unavailable),
        };
        let mut out = json!({"reference":self.reference, "status":status});
        if let Some(text) = self.message.as_ref().filter(|m| !m.is_empty()) {
            out["message"] = json!(text);
        }
        Ok(out)
    }
}

#[derive(Deserialize)]
struct Record {
    id: String,
    user_id: String,
    idempotency_key: String,
    #[serde(flatten)]
    view: Status,
}

impl Record {
    fn parse(rows: Value, req: &Request) -> Result<Self> {
        let [row] = rows.as_array().ok_or(Error::Unavailable)?.as_slice() else {
            return Err(Error::Unavailable);
        };
        let record: Self = serde_json::from_value(row.clone()).map_err(|_| Error::Unavailable)?;
        if !uuid(&record.id)
            || !record.user_id.eq_ignore_ascii_case(&req.actor)
            || record.idempotency_key != req.idempotency_key
            || record.view.reference.is_empty()
        {
            return Err(Error::Unavailable);
        }
        Ok(record)
    }

    async fn set_status(&self, io: &impl Io, req: &Request, next: &str) -> Result<Self> {
        let mut payload = json!({"status":next, "message":null});
        match next {
            "completed" => {
                // Both external operations must have finished before this instant.
                #[cfg(target_arch = "wasm32")]
                let now = js_sys::Date::now() as i64;
                #[cfg(not(target_arch = "wasm32"))]
                let now = req.now;
                payload["completed_at"] = json!(iso(now)?);
            }
            "action_required" => payload["message"] = json!(ACTION_REQUIRED),
            _ => {}
        }
        let path = format!("{TABLE}?id=eq.{}&select={COLUMNS}", self.id);
        let rows = admin(io, "PATCH", &path, payload, "return=representation").await?;
        let updated = Self::parse(rows, req)?;
        if updated.id != self.id
            || updated.view.reference != self.view.reference
            || updated.view.status != next
        {
            return Err(Error::Unavailable);
        }
        Ok(updated)
    }

    fn receipt(&self, token: &str) -> Result<Value> {
        let mut out = self.view.project()?;
        out["statusToken"] = json!(token);
        Ok(out)
    }

    async fn replay(&self, io: &impl Io) -> Result<Value> {
        let issued = issue(io, &self.view.reference).await?;
        self.receipt(&issued.token)
    }
}

#[derive(Deserialize)]
struct IssuedToken {
    token: String,
    hash: String,
}

async fn issue(io: &impl Io, reference: &str) -> Result<IssuedToken> {
    let issued: IssuedToken = serde_json::from_value(
        io.call("deletion_token", json!({"reference":reference}))
            .await?,
    )
    .map_err(|_| Error::Unavailable)?;
    if issued.token.is_empty()
        || issued.hash.len() != 64
        || !issued.hash.bytes().all(|c| c.is_ascii_hexdigit())
    {
        return Err(Error::Unavailable);
    }
    Ok(issued)
}

// Encode the complete key, including query delimiters that are valid in the header.
fn encode_key(key: &str) -> String {
    use std::fmt::Write;
    let mut encoded = String::with_capacity(key.len());
    for b in key.bytes() {
        if b.is_ascii_alphanumeric() || b"-_.~".contains(&b) {
            encoded.push(char::from(b));
        } else {
            write!(encoded, "%{b:02X}").expect("writing to a String cannot fail");
        }
    }
    encoded
}

async fn find(io: &impl Io, req: &Request) -> Result<Option<Record>> {
    let path = format!(
        "{TABLE}?select={COLUMNS}&user_id=eq.{}&idempotency_key=eq.{}&limit=1",
        req.actor,
        encode_key(&req.idempotency_key)
    );
    let rows = admin(io, "GET", &path, Value::Null, "").await?;
    if rows.as_array().is_some_and(Vec::is_empty) {
        return Ok(None);
    }
    Record::parse(rows, req).map(Some)
}

fn reauthenticate() -> Error {
    error(
        401,
        "apple_reauthentication_failed",
        "Appleで再認証してください。",
    )
}

async fn verify_apple(io: &impl Io, req: &Request, code: &str) -> Result<Value> {
    let (user, authorization) = futures_util::join!(
        db(io, req, "GET", "/auth/v1/user", Value::Null, ""),
        io.call("apple_exchange", json!({"code":code}))
    );
    let user = user.map_err(|_| reauthenticate())?;
    let auth = authorization.map_err(|_| reauthenticate())?;
    let apple = user["identities"]
        .as_array()
        .and_then(|rows| rows.iter().find(|row| row["provider"] == "apple"))
        .ok_or_else(reauthenticate)?;
    let subject = apple["identity_data"]["sub"]
        .as_str()
        .or_else(|| apple["provider_id"].as_str())
        .filter(|s| !s.is_empty())
        .ok_or_else(reauthenticate)?;
    if user["id"] != req.actor
        || auth["subject"] != subject
        || !matches!(
            auth["tokenTypeHint"].as_str(),
            Some("access_token" | "refresh_token")
        )
        || auth["revocationToken"].as_str().is_none_or(str::is_empty)
    {
        return Err(reauthenticate());
    }
    Ok(json!({"revocationToken":auth["revocationToken"],"tokenTypeHint":auth["tokenTypeHint"]}))
}

async fn create(io: &impl Io, req: &Request) -> Result<Value> {
    let code = req.body["appleAuthorizationCode"]
        .as_str()
        .filter(|code| !code.is_empty() && code.encode_utf16().count() <= 4096)
        .ok_or_else(|| {
            invalid(
                "invalid_apple_authorization_code",
                "Apple authorization codeを指定してください。",
            )
        })?;
    if let Some(record) = find(io, req).await? {
        return record.replay(io).await;
    }
    let auth = verify_apple(io, req, code).await?;
    let reference = io.call("deletion_reference", json!({})).await?;
    let reference = reference
        .as_str()
        .filter(|s| !s.is_empty())
        .ok_or(Error::Unavailable)?;
    let issued = issue(io, reference).await?;
    let result = admin(
        io,
        "POST",
        &format!("{TABLE}?select={COLUMNS}"),
        json!({
            "user_id":req.actor,"idempotency_key":req.idempotency_key,"reference":reference,
            "status":"accepted","status_token_hash":issued.hash
        }),
        "return=representation",
    )
    .await;
    let record = match result {
        // Only a successful insert owns the destructive steps. Reload the
        // winner's reference and derive its original token on concurrent retry.
        Err(Error::Db(409, _)) => {
            return find(io, req)
                .await?
                .ok_or(Error::Unavailable)?
                .replay(io)
                .await;
        }
        rows => Record::parse(rows?, req)?,
    };
    if record.view.reference != reference || record.view.status != "accepted" {
        return Err(Error::Unavailable);
    }
    let completed = async {
        record.set_status(io, req, "processing").await?;
        io.call("apple_revoke", auth).await?;
        admin(
            io,
            "DELETE",
            &format!("/auth/v1/admin/users/{}", req.actor),
            Value::Null,
            "",
        )
        .await?;
        record.set_status(io, req, "completed").await
    }
    .await;
    let receipt = match completed {
        Ok(record) => record,
        Err(_) => record.set_status(io, req, "action_required").await?,
    };
    receipt.receipt(&issued.token)
}

async fn status(io: &impl Io, req: &Request, reference: &str) -> Result<Value> {
    // The capability belongs only in the RPC body, never in Bearer.
    let public = Request {
        token: String::new(),
        ..req.clone()
    };
    let rows = rpc(
        io,
        &public,
        "get_account_deletion_status",
        json!({
            "p_reference":reference,"p_status_token":req.token
        }),
    )
    .await?;
    let rows = rows.as_array().ok_or(Error::Unavailable)?;
    let Some(row) = rows.first() else {
        return Err(error(404, "not_found", "削除受付が見つかりません。"));
    };
    let view: Status = serde_json::from_value(row.clone()).map_err(|_| Error::Unavailable)?;
    if view.reference != reference {
        return Err(Error::Unavailable);
    }
    view.project()
}

pub(crate) async fn handle(io: &impl Io, req: &Request, path: &[&str]) -> Result<Value> {
    match (req.method.as_str(), path) {
        ("POST", ["account-deletion-requests"]) => create(io, req).await,
        ("GET", ["account-deletion-requests", reference]) => status(io, req, reference).await,
        _ => Err(missing()),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const REFERENCE: &str = "DEL-0123456789ABCDEF";

    fn post() -> Request {
        request(
            "POST",
            "/v1/account-deletion-requests",
            json!({"appleAuthorizationCode":"fresh","userId":"ignored"}),
        )
    }

    fn record(status: &str) -> Value {
        let req = post();
        json!([{"id":"a454e09b-1da0-4f6f-8735-69733ca1111b","user_id":req.actor,
             "idempotency_key":req.idempotency_key,"status":status,"reference":REFERENCE,
             "message":(status=="action_required").then_some(ACTION_REQUIRED)}])
    }

    fn token() -> Value {
        json!({"token":"opaque","hash":"a".repeat(64)})
    }

    fn initial() -> Vec<Result<Value>> {
        vec![
            Ok(json!([])),
            Ok(
                json!({"id":post().actor,"identities":[{"provider":"apple","identity_data":{"sub":"same"}}]}),
            ),
            Ok(
                json!({"subject":"same","revocationToken":"secret","tokenTypeHint":"refresh_token"}),
            ),
            Ok(json!(REFERENCE)),
            Ok(token()),
        ]
    }

    #[test]
    fn revoke_before_hard_delete_and_store_only_hash() {
        let mut steps = initial();
        steps.extend([
            Ok(record("accepted")),
            Ok(record("processing")),
            Ok(Value::Null),
            Ok(Value::Null),
            Ok(record("completed")),
        ]);
        let io = Mock::new(steps);
        let req = post();
        assert_eq!(
            run(create(&io, &req)).unwrap(),
            json!({"reference":REFERENCE,"status":"completed","statusToken":"opaque"})
        );
        let log = io.calls.borrow();
        assert_eq!(log[0].1["admin"], true);
        assert_eq!(log[1].1["path"], "/auth/v1/user");
        assert_eq!(log[1].1["token"], req.token);
        assert_eq!(log[1].1["admin"], false);
        assert_eq!(log[2].0, "apple_exchange");
        assert_eq!(log[2].1, json!({"code":"fresh"}));
        assert_eq!(
            log[5].1["body"],
            json!({
                "user_id":req.actor,"idempotency_key":req.idempotency_key,
                "status":"accepted","reference":REFERENCE,"status_token_hash":"a".repeat(64)
            })
        );
        assert_eq!(log[6].1["body"]["status"], "processing");
        assert_eq!(log[7].0, "apple_revoke");
        assert_eq!(
            log[7].1,
            json!({"revocationToken":"secret","tokenTypeHint":"refresh_token"})
        );
        assert_eq!(log[8].1["method"], "DELETE");
        assert_eq!(
            log[8].1["path"],
            format!("/auth/v1/admin/users/{}", req.actor)
        );
        assert_eq!(log[8].1["admin"], true);
        assert_eq!(log[9].1["body"]["status"], "completed");
        assert_eq!(log[9].1["body"]["completed_at"], iso(req.now).unwrap());
    }

    #[test]
    fn replay_does_not_exchange_code_again() {
        let io = Mock::new(vec![Ok(record("completed")), Ok(token())]);
        assert_eq!(
            run(create(&io, &post())).unwrap(),
            json!({"reference":REFERENCE,"status":"completed","statusToken":"opaque"})
        );
        let log = io.calls.borrow();
        assert_eq!(log.len(), 2);
        assert_eq!(log[1].0, "deletion_token");
        assert_eq!(log[1].1["reference"], REFERENCE);
    }

    #[test]
    fn mismatched_record_cannot_issue_a_token() {
        for field in ["user_id", "idempotency_key"] {
            let mut row = record("accepted");
            row[0][field] = json!("wrong");
            let io = Mock::new(vec![Ok(row)]);
            assert_eq!(run(create(&io, &post())), Err(Error::Unavailable));
            assert_eq!(io.calls.borrow().len(), 1);
        }
    }

    #[test]
    fn conflict_reloads_winner_without_mutating_it() {
        let mut steps = initial();
        let mut winner = record("accepted");
        winner[0]["reference"] = json!("DEL-WINNER");
        steps.extend([Err(Error::Db(409, Value::Null)), Ok(winner), Ok(token())]);
        let io = Mock::new(steps);
        assert_eq!(
            run(create(&io, &post())).unwrap(),
            json!({"reference":"DEL-WINNER","status":"accepted","statusToken":"opaque"})
        );
        let log = io.calls.borrow();
        assert_eq!(log[6].1["method"], "GET");
        assert_eq!(log[7].1["reference"], "DEL-WINNER");
    }

    #[test]
    fn failures_after_acceptance_preserve_block_and_expose_no_internal_detail() {
        for revoke_fails in [true, false] {
            let mut steps = initial();
            steps.extend([Ok(record("accepted")), Ok(record("processing"))]);
            if !revoke_fails {
                steps.push(Ok(Value::Null));
            }
            steps.extend([Err(Error::Unavailable), Ok(record("action_required"))]);
            let io = Mock::new(steps);
            assert_eq!(
                run(create(&io, &post())).unwrap(),
                json!({
                    "status":"actionRequired","statusToken":"opaque","reference":REFERENCE,"message":ACTION_REQUIRED
                })
            );
            let log = io.calls.borrow();
            assert_eq!(
                log.iter().any(|(_, args)| args["method"] == "DELETE"),
                !revoke_fails
            );
            assert_eq!(log.last().unwrap().1["body"]["status"], "action_required");
        }
    }

    #[test]
    fn wrong_supabase_identity_cannot_be_accepted() {
        let mut steps = initial();
        steps[1].as_mut().unwrap()["id"] = json!("another-user");
        assert_eq!(
            run(create(&Mock::new(steps), &post())),
            Err(reauthenticate())
        );
    }

    #[test]
    fn wrong_apple_identity_cannot_be_accepted() {
        let mut steps = initial();
        steps[1] = Ok(
            json!({"id":post().actor,"identities":[{"provider":"apple","provider_id":"another-user"}]}),
        );
        let io = Mock::new(steps);
        assert_eq!(run(create(&io, &post())), Err(reauthenticate()));
        assert_eq!(io.calls.borrow().len(), 3);
    }

    #[test]
    fn malformed_input_never_starts_deletion() {
        let io = Mock::new(vec![]);
        let mut req = post();
        for code in [json!(""), json!("x".repeat(4097)), Value::Null] {
            req.body["appleAuthorizationCode"] = code;
            assert!(matches!(run(create(&io, &req)), Err(Error::Api(400, _))));
        }
        assert!(io.calls.borrow().is_empty());
    }

    #[test]
    fn lookup_is_scoped_to_actor_and_full_key() {
        let mut req = post();
        req.idempotency_key = "operation?key=1&extra=%2A#".into();
        let io = Mock::new(vec![Ok(json!([]))]);
        assert!(run(find(&io, &req)).unwrap().is_none());
        assert_eq!(
            io.calls.borrow()[0].1["path"],
            format!(
                "{TABLE}?select={COLUMNS}&user_id=eq.{}&idempotency_key=eq.operation%3Fkey%3D1%26extra%3D%252A%23&limit=1",
                req.actor
            )
        );
    }

    #[test]
    fn status_lookup_never_forwards_capability_as_bearer_or_returns_private_fields() {
        let mut req = request(
            "GET",
            "/v1/account-deletion-requests/DEL-0123456789ABCDEF",
            Value::Null,
        );
        req.token = "opaque".into();
        let io = Mock::new(vec![Ok(record("processing")), Ok(json!([]))]);
        assert_eq!(
            run(status(&io, &req, REFERENCE)).unwrap(),
            json!({"reference":REFERENCE,"status":"processing"})
        );
        assert!(matches!(
            run(status(&io, &req, REFERENCE)),
            Err(Error::Api(404, _))
        ));
        let log = io.calls.borrow();
        assert_eq!(log[0].1["admin"], false);
        assert_eq!(log[0].1["token"], "");
        assert_eq!(
            log[0].1["body"],
            json!({"p_status_token":"opaque","p_reference":REFERENCE})
        );
    }
}
