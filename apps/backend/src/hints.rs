use crate::*;
use serde::{Deserialize, Serialize};

#[derive(Deserialize, Serialize)]
struct Snapshot {
    acknowledged: bool,
    hints: Vec<Hint>,
}

#[derive(Deserialize, Serialize)]
struct Hint {
    friend: Friend,
    start: String,
    end: String,
}

#[derive(Deserialize, Serialize)]
#[serde(rename_all = "camelCase")]
struct Friend {
    id: String,
    nickname: String,
    icon_key: String,
}

// Never forward raw RPC JSON. Only these fields describe the overlap, even if
// the database response later gains private availability or profile details.
fn project(value: Value) -> Result<Value> {
    // Serde also accepts positional arrays for structs. Require named fields
    // so a changed SQL projection cannot silently change a field's meaning.
    let hints = value["hints"].as_array().ok_or(Error::Unavailable)?;
    if !hints.iter().all(|hint| hint["friend"].is_object()) {
        return Err(Error::Unavailable);
    }
    let mut snapshot: Snapshot = serde_json::from_value(value).map_err(|_| Error::Unavailable)?;
    if !snapshot.acknowledged && !snapshot.hints.is_empty() {
        return Err(Error::Unavailable);
    }
    for hint in &mut snapshot.hints {
        let start = instant(&hint.start).ok_or(Error::Unavailable)?;
        let end = instant(&hint.end).ok_or(Error::Unavailable)?;
        if !uuid(&hint.friend.id) || start >= end {
            return Err(Error::Unavailable);
        }
        hint.start = iso(start)?;
        hint.end = iso(end)?;
    }
    serde_json::to_value(snapshot).map_err(|_| Error::Unavailable)
}

pub(crate) async fn handle(io: &impl Io, req: &Request, path: &[&str]) -> Result<Value> {
    match (req.method.as_str(), path) {
        ("GET", ["invitation-hints"]) => {
            // The RPC increments daily counters. Fetch once per request.
            project(rpc(io, req, "invitation_hints", json!({})).await?)
        }
        ("POST", ["invitation-hints", "acknowledgement"]) => {
            let result = rpc(io, req, "availability_meaning_acknowledge", json!({})).await?;
            if result["acknowledged"] != true {
                return Err(Error::Unavailable);
            }
            Ok(json!({"acknowledged": true}))
        }
        _ => Err(missing()),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    const FRIEND: &str = "00000000-0000-4000-8000-0000000000bb";

    fn hint() -> Value {
        json!({"friend": {"id": FRIEND, "nickname": "Two", "iconKey": "figure.run", "category": "game"},
               "start": "2026-12-08T13:00:00+09:00", "end": "2026-12-08T16:00:00+09:00", "availability": []})
    }

    #[test]
    fn fetches_once_as_caller_and_exposes_only_overlap_in_utc() {
        let io = Mock::new(vec![Ok(
            json!({"acknowledged": true, "hints": [hint()], "extra": 1}),
        )]);
        let req = request("GET", "/v1/invitation-hints", Value::Null);
        let response = run(handle(&io, &req, &["invitation-hints"])).unwrap();
        assert_eq!(
            response,
            json!({"acknowledged": true, "hints": [{
                "friend": {"id": FRIEND, "nickname": "Two", "iconKey": "figure.run"},
                "start": "2026-12-08T04:00:00.000Z", "end": "2026-12-08T07:00:00.000Z"
            }]})
        );
        let calls = io.calls.borrow();
        assert_eq!(calls.len(), 1);
        assert_eq!(calls[0].1["path"], "/rest/v1/rpc/invitation_hints");
        assert_eq!(calls[0].1["token"], req.token);
        assert_eq!(calls[0].1["body"], json!({}));
    }

    #[test]
    fn acknowledgement_is_separate_and_ignores_supplied_identity() {
        let io = Mock::new(vec![
            Ok(json!({"acknowledged": true, "actor": FRIEND})),
            Ok(json!({"acknowledged": false})),
        ]);
        let req = request(
            "POST",
            "/v1/invitation-hints/acknowledgement",
            json!({"actor": FRIEND}),
        );
        let path = ["invitation-hints", "acknowledgement"];
        assert_eq!(
            run(handle(&io, &req, &path)).unwrap(),
            json!({"acknowledged": true})
        );
        assert_eq!(run(handle(&io, &req, &path)), Err(Error::Unavailable));
        let calls = io.calls.borrow();
        assert_eq!(
            calls[0].1["path"],
            "/rest/v1/rpc/availability_meaning_acknowledge"
        );
        assert_eq!(calls[0].1["body"], json!({}));
        assert_eq!(calls[0].1["token"], req.token);
    }

    #[test]
    fn rejects_malformed_data_without_leaking_partial_results() {
        let empty = json!({"acknowledged": false, "hints": []});
        assert_eq!(project(empty.clone()).unwrap(), empty);
        let mut equal = hint();
        equal["end"] = equal["start"].clone();
        let mut bad_id = hint();
        bad_id["friend"]["id"] = json!("not-a-uuid");
        for value in [
            json!([true, []]),
            json!({"acknowledged":true, "hints":[{"friend":[FRIEND,"Two","game"],"start":"2026-12-08T04:00:00Z","end":"2026-12-08T07:00:00Z"}]}),
            json!({"acknowledged": "yes", "hints": []}),
            json!({"acknowledged": false, "hints": [hint()]}),
            json!({"acknowledged": true, "hints": [hint(), equal]}),
            json!({"acknowledged": true, "hints": [bad_id]}),
        ] {
            assert_eq!(project(value), Err(Error::Unavailable));
        }
    }
}
