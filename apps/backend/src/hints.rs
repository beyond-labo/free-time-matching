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

#[derive(Deserialize, Serialize)]
struct Sharing {
    acknowledged: bool,
    visible: bool,
    friends: Vec<FriendTimes>,
}

#[derive(Deserialize, Serialize)]
#[serde(rename_all = "camelCase")]
struct FriendTimes {
    friend_id: String,
    intervals: Vec<Interval>,
}

#[derive(Deserialize, Serialize)]
struct Interval {
    start: String,
    end: String,
}

// Friends' free time carries only the friend's id and the times: no category,
// no setting and no slot id, even if the database response later gains them.
fn project_sharing(value: Value) -> Result<Value> {
    let friends = value["friends"].as_array().ok_or(Error::Unavailable)?;
    let named = |friend: &Value| {
        friend["intervals"]
            .as_array()
            .is_some_and(|all| all.iter().all(Value::is_object))
    };
    if !friends.iter().all(named) {
        return Err(Error::Unavailable);
    }
    let mut sharing: Sharing = serde_json::from_value(value).map_err(|_| Error::Unavailable)?;
    for friend in &mut sharing.friends {
        if !uuid(&friend.friend_id) {
            return Err(Error::Unavailable);
        }
        for interval in &mut friend.intervals {
            let start = instant(&interval.start).ok_or(Error::Unavailable)?;
            let end = instant(&interval.end).ok_or(Error::Unavailable)?;
            if start >= end {
                return Err(Error::Unavailable);
            }
            interval.start = iso(start)?;
            interval.end = iso(end)?;
        }
    }
    serde_json::to_value(sharing).map_err(|_| Error::Unavailable)
}

async fn acknowledge(io: &impl Io, req: &Request, function: &str) -> Result<Value> {
    let result = rpc(io, req, function, json!({})).await?;
    if result["acknowledged"] != true {
        return Err(Error::Unavailable);
    }
    Ok(json!({"acknowledged": true}))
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
            acknowledge(io, req, "availability_meaning_acknowledge").await
        }
        ("GET", ["friend-availability"]) => {
            project_sharing(rpc(io, req, "friend_availability", json!({})).await?)
        }
        ("POST", ["friend-availability", "acknowledgement"]) => {
            acknowledge(io, req, "availability_sharing_acknowledge").await
        }
        ("PUT", ["friend-availability", "visibility"]) => {
            let visible = req.body["visible"].as_bool().ok_or_else(|| {
                invalid(
                    "availability_visibility_invalid",
                    "入力内容を確認してください。",
                )
            })?;
            let body = json!({"p_visible": visible});
            let result = rpc(io, req, "availability_visibility_set", body).await?;
            if result["visible"] != visible {
                return Err(Error::Unavailable);
            }
            Ok(json!({"visible": visible}))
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

    #[test]
    fn friend_times_expose_only_ids_and_times_in_utc() {
        let io = Mock::new(vec![
            Ok(json!({"acknowledged": false, "visible": true, "friends": [{
            "friendId": FRIEND, "nickname": "Two", "intervals": [
                {"start": "2026-12-08T13:00:00+09:00", "end": "2026-12-08T16:00:00+09:00", "category": "game"}
            ]}]})),
            Ok(json!({"acknowledged": true})),
        ]);
        let req = request("GET", "/v1/friend-availability", Value::Null);
        assert_eq!(
            run(handle(&io, &req, &["friend-availability"])).unwrap(),
            json!({"acknowledged": false, "visible": true, "friends": [{"friendId": FRIEND, "intervals": [
                {"start": "2026-12-08T04:00:00.000Z", "end": "2026-12-08T07:00:00.000Z"}
            ]}]})
        );
        let req = request(
            "POST",
            "/v1/friend-availability/acknowledgement",
            json!({"actor": FRIEND}),
        );
        run(handle(
            &io,
            &req,
            &["friend-availability", "acknowledgement"],
        ))
        .unwrap();
        let calls = io.calls.borrow();
        assert_eq!(calls[0].1["path"], "/rest/v1/rpc/friend_availability");
        assert_eq!(
            calls[1].1["path"],
            "/rest/v1/rpc/availability_sharing_acknowledge"
        );
        assert!(calls.iter().all(|call| call.1["body"] == json!({})));
        assert!(calls.iter().all(|call| call.1["token"] == req.token));
    }

    #[test]
    fn visibility_is_the_callers_own_boolean() {
        let io = Mock::new(vec![
            Ok(json!({"visible": false})),
            Ok(json!({"visible": true})),
        ]);
        let path = ["friend-availability", "visibility"];
        let put = |body| request("PUT", "/v1/friend-availability/visibility", body);
        let off = put(json!({"visible": false, "actor": FRIEND}));
        assert_eq!(
            run(handle(&io, &off, &path)).unwrap(),
            json!({"visible": false})
        );
        // An answer that differs from what was asked is not reported as saved.
        assert_eq!(run(handle(&io, &off, &path)), Err(Error::Unavailable));
        for body in [Value::Null, json!({}), json!({"visible": "false"})] {
            assert!(run(handle(&io, &put(body), &path)).is_err());
        }
        let calls = io.calls.borrow();
        assert_eq!(calls.len(), 2);
        assert_eq!(
            calls[0].1["path"],
            "/rest/v1/rpc/availability_visibility_set"
        );
        assert_eq!(calls[0].1["body"], json!({"p_visible": false}));
        assert_eq!(calls[0].1["token"], off.token);
    }

    #[test]
    fn rejects_malformed_friend_times() {
        let times = |start: &str, end: &str| json!({"friendId": FRIEND, "intervals": [{"start": start, "end": end}]});
        let good = times("2026-12-08T04:00:00Z", "2026-12-08T07:00:00Z");
        for value in [
            json!({"acknowledged": true, "visible": true}),
            json!({"acknowledged": true, "friends": [good]}),
            json!({"acknowledged": true, "visible": true, "friends": [good, times("2026-12-08T07:00:00Z", "2026-12-08T07:00:00Z")]}),
            json!({"acknowledged": true, "visible": true, "friends": [{"friendId": "x", "intervals": []}]}),
            json!({"acknowledged": true, "visible": true, "friends": [{"friendId": FRIEND, "intervals": [["2026-12-08T04:00:00Z", "2026-12-08T07:00:00Z"]]}]}),
        ] {
            assert_eq!(project_sharing(value), Err(Error::Unavailable));
        }
    }
}
