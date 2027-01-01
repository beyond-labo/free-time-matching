use crate::*;
use std::collections::BTreeSet;
use unicode_segmentation::UnicodeSegmentation;

const MAX_SAFE_INTEGER: u64 = 9_007_199_254_740_991;

fn bad(message: &str) -> Error {
    invalid("invalid_hosting", message)
}
fn unavailable() -> Error {
    error(404, "hosting_unavailable", "この募集は利用できません。")
}
fn map_error(err: Error) -> Error {
    let Error::Db(_, ref detail) = err else {
        return err;
    };
    match detail["message"].as_str() {
        Some("hosting_conflict" | "availability_operation_conflict") => error(
            409,
            "hosting_conflict",
            "募集の状態が変わりました。最新の状態を確認してください。",
        ),
        Some("hosting_message_limit") => error(
            409,
            "hosting_message_limit",
            "このお誘いで送れるひとことの数を超えました。",
        ),
        // A failed input check and an authorization failure may have the same message.
        _ if detail["code"] == "23514" => {
            invalid("hosting_invalid", "募集内容を確認してください。")
        }
        Some("hosting_invalid" | "availability_invalid") => {
            invalid("hosting_invalid", "募集内容を確認してください。")
        }
        Some("hosting_unavailable") => unavailable(),
        _ => Error::Unavailable,
    }
}

fn id(raw: &str) -> Result<&str> {
    if uuid(raw)
        && matches!(raw.as_bytes()[14], b'1'..=b'8')
        && matches!(
            raw.as_bytes()[19].to_ascii_lowercase(),
            b'8' | b'9' | b'a' | b'b'
        )
    {
        Ok(raw)
    } else {
        Err(bad("IDを確認してください。"))
    }
}
fn operation(input: &Value) -> Result<&str> {
    id(input["operationId"].as_str().unwrap_or_default())
}
fn valid_category(value: &Value) -> bool {
    value.is_null() || matches!(value.as_str(), Some("game" | "meal" | "call" | "work"))
}
/// ホストが自由に書く内容。表示に使う40文字の上限は iOS と同じく書記素で数える。
fn activity(input: &Value) -> Result<Option<&str>> {
    let raw = match &input["activity"] {
        Value::Null => return Ok(None),
        value => value
            .as_str()
            .ok_or_else(|| bad("内容を確認してください。"))?
            .trim(),
    };
    if !input["category"].is_null() {
        return Err(bad("内容とカテゴリは同時に指定できません。"));
    }
    if !(1..=40).contains(&raw.graphemes(true).take(41).count())
        || raw.chars().any(char::is_control)
    {
        return Err(bad("内容は1〜40文字で入力してください。"));
    }
    if nickname::is_offensive(raw) {
        return Err(bad("不適切な言葉が含まれるため、この内容は使えません。"));
    }
    Ok(Some(raw))
}
/// お誘いの中だけで送り合う文。改行は残し、200文字の上限は iOS と同じく書記素で数える。
fn message(hosting_id: &str, input: &Value) -> Result<Value> {
    let raw = input["body"].as_str().unwrap_or_default().trim();
    if !(1..=200).contains(&raw.graphemes(true).take(201).count())
        || raw.chars().count() > 2000
        || raw.chars().any(|c| c.is_control() && c != '\n')
    {
        return Err(bad("ひとことは1〜200文字で入力してください。"));
    }
    if nickname::is_offensive(raw) {
        return Err(bad("不適切な言葉が含まれるため、この文は送れません。"));
    }
    Ok(json!({"p_hosting_id":id(hosting_id)?,"p_body":raw,"p_operation_id":operation(input)?}))
}
fn messages(rows: &Value) -> Result<Value> {
    let items = rows
        .as_array()
        .ok_or_else(unavailable)?
        .iter()
        .map(|row| {
            Ok(json!({"id":row["id"].as_str().ok_or_else(unavailable)?,
                "body":row["body"].as_str().ok_or_else(unavailable)?,
                "createdAt":row["createdAt"].as_str().ok_or_else(unavailable)?,
                "mine":row["mine"].as_bool().ok_or_else(unavailable)?,
                "sender":profile(&row["sender"])?}))
        })
        .collect::<Result<Vec<_>>>()?;
    Ok(json!({"messages":items}))
}
fn valid_area(value: &Value) -> bool {
    matches!(
        value.as_str(),
        Some("shinjuku" | "shibuya" | "discussLater")
    )
}

fn timestamp(value: &Value) -> Result<i64> {
    let raw = value
        .as_str()
        .ok_or_else(|| bad("日時を確認してください。"))?;
    if raw.as_bytes().get(10) != Some(&b'T') || raw.ends_with('z') {
        return Err(bad("日時を確認してください。"));
    }
    let ms = instant(raw).ok_or_else(|| bad("日時を確認してください。"))?;
    let fraction = raw
        .split_once('.')
        .is_some_and(|(_, s)| s.bytes().take_while(u8::is_ascii_digit).any(|b| b != b'0'));
    if ms % 900_000 != 0 || fraction {
        return Err(bad("15分単位の日時を指定してください。"));
    }
    Ok(ms)
}
fn interval(input: &Value) -> Result<Value> {
    if !input.is_object() {
        return Err(bad("時間を確認してください。"));
    }
    let (start, end) = (timestamp(&input["start"])?, timestamp(&input["end"])?);
    if start >= end {
        return Err(bad("開始と終了を確認してください。"));
    }
    Ok(json!({"start":iso(start)?,"end":iso(end)?}))
}

fn targets(input: &Value) -> Result<Vec<Value>> {
    let targets = input
        .as_array()
        .filter(|items| (1..=50).contains(&items.len()))
        .ok_or_else(|| bad("招待先を1〜50人選んでください。"))?;
    let mut seen = BTreeSet::new();
    targets
        .iter()
        .map(|target| {
            if target["type"] != "friend" {
                return Err(bad("招待先を確認してください。"));
            }
            let friend = id(target["id"].as_str().unwrap_or_default())?;
            if !seen.insert(friend.to_ascii_lowercase()) {
                return Err(bad("同じ友達を重複指定できません。"));
            }
            Ok(json!({"type":"friend","id":friend}))
        })
        .collect()
}

fn create(input: &Value) -> Result<Value> {
    let bounds = interval(input)?;
    match input["mode"].as_str() {
        Some("online") if !input["area"].is_null() => {
            return Err(bad("オンライン募集にエリアは指定できません。"));
        }
        Some("offline") if !valid_area(&input["area"]) => {
            return Err(bad("エリアを確認してください。"));
        }
        Some("online" | "offline") => (),
        _ => return Err(bad("開催形態を確認してください。")),
    }
    if !valid_category(&input["category"]) {
        return Err(bad("カテゴリを確認してください。"));
    }
    let friends = targets(&input["targets"])?;
    let metadata = &input["availabilityMetadata"];
    if !metadata.is_object() {
        return Err(bad("暇時間の属性を確認してください。"));
    }
    if !valid_category(&metadata["category"]) {
        return Err(bad("暇時間のカテゴリを確認してください。"));
    }
    if !matches!(
        metadata["visibility"].as_str(),
        Some("privateUntilAccepted" | "shareOnHosting")
    ) {
        return Err(bad("共有設定を確認してください。"));
    }
    let mut args = json!({
        "p_start_at":bounds["start"],"p_end_at":bounds["end"],"p_mode":input["mode"],
        "p_area":input["area"],"p_category":input["category"],"p_targets":friends,
        "p_availability_category":metadata["category"],"p_availability_visibility":metadata["visibility"],
        "p_operation_id":operation(input)?
    });
    if let Some(activity) = activity(input)? {
        args["p_activity"] = json!(activity);
    }
    // Absence leaves the RPC default and idempotency payload unchanged.
    if let Some(origin) = input.get("origin") {
        if origin != "hint" {
            return Err(bad("作成元を確認してください。"));
        }
        args["p_origin"] = json!("hint");
    }
    Ok(args)
}

fn mutation(hosting_id: &str, input: &Value) -> Result<Value> {
    let version = input["expectedVersion"]
        .as_u64()
        .filter(|v| (1..=MAX_SAFE_INTEGER).contains(v))
        .ok_or_else(|| bad("versionを確認してください。"))?;
    Ok(
        json!({"p_hosting_id":id(hosting_id)?,"p_operation_id":operation(input)?,"p_expected_version":version}),
    )
}

fn response(hosting_id: &str, input: &Value) -> Result<Value> {
    let answer = match input["status"].as_str() {
        Some(status @ ("accepted" | "declined")) => status,
        _ => return Err(bad("回答を確認してください。")),
    };
    let intervals = input["intervals"]
        .as_array()
        .filter(|items| items.is_empty() == (answer == "declined"))
        .ok_or_else(|| bad("回答時間を確認してください。"))?
        .iter()
        .map(interval)
        .collect::<Result<Vec<_>>>()?;
    let mut args = mutation(hosting_id, input)?;
    args["p_status"] = json!(answer);
    args["p_intervals"] = Value::Array(intervals);
    Ok(args)
}

// Always project nested values too. DB-only keys include origin, hostUserId, and createdAt.
fn profile(row: &Value) -> Result<Value> {
    Ok(
        json!({"userId":row["userId"].as_str().ok_or_else(unavailable)?,
              "nickname":row["nickname"].as_str().ok_or_else(unavailable)?,
              "presetIconKey":row["presetIconKey"].as_str().ok_or_else(unavailable)?}),
    )
}
fn intervals(value: &Value) -> Result<Value> {
    value
        .as_array()
        .ok_or_else(unavailable)?
        .iter()
        .map(|piece| {
            Ok(
                json!({"start":piece["start"].as_str().ok_or_else(unavailable)?,
                  "end":piece["end"].as_str().ok_or_else(unavailable)?}),
            )
        })
        .collect::<Result<Vec<_>>>()
        .map(Value::Array)
}
fn version(value: &Value) -> Result<u64> {
    value
        .as_u64()
        .filter(|v| (1..=MAX_SAFE_INTEGER).contains(v))
        .ok_or_else(unavailable)
}

fn project(row: &Value) -> Result<Value> {
    if !matches!(row["mode"].as_str(), Some("online" | "offline"))
        || !matches!(
            row["status"].as_str(),
            Some("open" | "cancelled" | "expired")
        )
        || row.get("area").is_none()
        || !(row["area"].is_null() || valid_area(&row["area"]))
        || row.get("category").is_none()
        || !valid_category(&row["category"])
        || !(row["activity"].is_null() || row["activity"].is_string())
    {
        return Err(unavailable());
    }
    let mut result = json!({"id":row["id"].as_str().ok_or_else(unavailable)?,
        "start":row["start"].as_str().ok_or_else(unavailable)?,
        "end":row["end"].as_str().ok_or_else(unavailable)?,
        "mode":row["mode"],"area":row["area"],"category":row["category"],
        "activity":row["activity"],
        "status":row["status"],"version":version(&row["version"])?});
    let own = &row["myInvitation"];
    if !own.is_null() {
        if !matches!(
            own["status"].as_str(),
            Some("pending" | "accepted" | "declined")
        ) {
            return Err(unavailable());
        }
        if let Some(host) = row.get("host") {
            result["host"] = profile(host)?;
        }
        let windows = match own.get("intervals").ok_or_else(unavailable)? {
            Value::Null => Value::Null,
            value => intervals(value)?,
        };
        result["myInvitation"] =
            json!({"status":own["status"],"version":version(&own["version"])?,"intervals":windows});
    } else {
        let participants = row["acceptedParticipants"]
            .as_array()
            .ok_or_else(unavailable)?;
        result["acceptedParticipants"] = Value::Array(
            participants
                .iter()
                .map(|participant| {
                    let mut person = profile(participant)?;
                    person["intervals"] = intervals(&participant["intervals"])?;
                    Ok(person)
                })
                .collect::<Result<Vec<_>>>()?,
        );
    }
    Ok(result)
}

pub(crate) async fn handle(io: &impl Io, req: &Request, path: &[&str]) -> Result<Value> {
    if req.method != "GET" && !req.body.is_object() {
        return Err(bad("募集内容を確認してください。"));
    }
    let (name, args) = match (req.method.as_str(), path) {
        ("GET", ["hostings"]) => {
            let rows = rpc(io, req, "hosting_snapshot", json!({}))
                .await
                .map_err(map_error)?;
            let items = rows
                .as_array()
                .ok_or_else(unavailable)?
                .iter()
                .map(project)
                .collect::<Result<Vec<_>>>()?;
            return Ok(json!({"hostings":items}));
        }
        ("GET", ["hostings", key, "messages"]) => {
            let args = json!({"p_hosting_id":id(key)?});
            let rows = rpc(io, req, "hosting_messages", args)
                .await
                .map_err(map_error)?;
            return messages(&rows);
        }
        ("POST", ["hostings", key, "messages"]) => {
            let args = message(key, &req.body)?;
            let rows = rpc(io, req, "hosting_message_send", args)
                .await
                .map_err(map_error)?;
            return messages(&rows);
        }
        ("POST", ["hostings"]) => ("hosting_create", create(&req.body)?),
        ("GET", ["hostings", key]) => ("hosting_get", json!({"p_hosting_id":id(key)?})),
        ("PUT", ["hostings", key, "response"]) => ("hosting_respond", response(key, &req.body)?),
        ("POST", ["hostings", key, "cancel"]) => ("hosting_cancel", mutation(key, &req.body)?),
        _ => return Err(missing()),
    };
    let row = rpc(io, req, name, args).await.map_err(map_error)?;
    Ok(json!({"hosting":project(&row)?}))
}

#[cfg(test)]
mod tests {
    use super::*;

    const FRIEND: &str = "0a000000-0000-4000-8000-000000000002";
    const ID: &str = "00000000-0000-4000-8000-000000000003";
    const OP: &str = "00000000-0000-4000-8000-000000000004";
    const START: &str = "2026-12-13T00:00:00.000Z";
    const END: &str = "2026-12-13T01:00:00.000Z";

    fn input() -> Value {
        json!({"start":"2026-12-13T09:00:00+09:00","end":END,"mode":"online","category":"game",
               "targets":[{"type":"friend","id":FRIEND,"other":"private"}],
               "availabilityMetadata":{"category":"meal","visibility":"privateUntilAccepted"},
               "operationId":OP})
    }
    fn host_view() -> Value {
        json!({"id":ID,"start":START,"end":END,"mode":"online","area":null,
            "category":"game","activity":null,"status":"open","version":1,"acceptedParticipants":[]})
    }
    fn person() -> Value {
        json!({"userId":FRIEND,"nickname":"友達","presetIconKey":"sun.max.fill"})
    }
    #[test]
    fn creation_uses_one_rpc_and_only_explicit_hint_origin() {
        for hinted in [false, true] {
            let mut data = input();
            if hinted {
                data["origin"] = json!("hint");
            }
            let req = request("POST", "", data);
            let io = Mock::new(vec![Ok(host_view())]);
            assert_eq!(
                run(handle(&io, &req, &["hostings"])).unwrap(),
                json!({"hosting":host_view()})
            );
            let calls = io.calls.borrow();
            assert_eq!(calls.len(), 1);
            let call = &calls[0].1;
            assert_eq!(call["path"], "/rest/v1/rpc/hosting_create");
            assert_eq!(call["token"], req.token);
            let mut expected = json!({"p_start_at":START,"p_end_at":END,"p_mode":"online","p_area":null,
                "p_category":"game","p_targets":[{"type":"friend","id":FRIEND}],
                "p_availability_category":"meal","p_availability_visibility":"privateUntilAccepted",
                "p_operation_id":OP});
            if hinted {
                expected["p_origin"] = json!("hint");
            }
            assert_eq!(call["body"], expected);
        }
    }
    #[test]
    fn invalid_time_mode_or_origin_cannot_write() {
        let io = Mock::new(vec![]);
        for (key, value) in [
            ("origin", json!("manual")),
            ("origin", json!("suggested")),
            ("origin", json!(null)),
            ("origin", json!(1)),
            ("mode", json!("offline")),
            ("area", json!("shinjuku")),
            ("category", json!("other")),
            ("start", json!("2026-12-13T00:00:00.00001Z")),
            ("start", json!("2026-12-13T00:01:00Z")),
            ("start", json!(END)),
            ("start", json!("2026-12-13T00:00:00")),
            ("operationId", json!("bad")),
            ("availabilityMetadata", json!({"visibility":"other"})),
        ] {
            let mut data = input();
            data[key] = value;
            let result = run(handle(&io, &request("POST", "", data), &["hostings"]));
            assert!(
                matches!(result,Err(Error::Api(400,ref body)) if body["error"]["code"]=="invalid_hosting")
            );
        }
        assert!(io.calls.borrow().is_empty());
    }
    #[test]
    fn free_text_activity_is_trimmed_saved_and_shown() {
        let mut data = input();
        data["category"] = Value::Null;
        data["activity"] = json!(" 新しいボドゲ🎲 ");
        let mut row = host_view();
        row["category"] = Value::Null;
        row["activity"] = json!("新しいボドゲ🎲");
        let io = Mock::new(vec![Ok(row.clone())]);
        let result = run(handle(&io, &request("POST", "", data), &["hostings"])).unwrap();
        assert_eq!(result, json!({"hosting":row}));
        assert_eq!(
            io.calls.borrow()[0].1["body"]["p_activity"],
            "新しいボドゲ🎲"
        );
    }
    #[test]
    fn activity_limits_are_checked_before_writing() {
        let with = |value: Value| activity(&json!({"activity":value})).is_ok();
        assert!(with(json!("あ".repeat(40))) && with(json!("👨‍👩‍👧".repeat(40))));
        assert!(with(json!("文化祭の運営")) && with(Value::Null));
        for value in [
            json!("あ".repeat(41)),
            json!(""),
            json!("  "),
            json!("映画\nご飯"),
            json!("死ね"),
            json!(1),
        ] {
            assert!(!with(value.clone()), "{value}");
        }
        assert!(activity(&json!({"activity":"映画","category":"game"})).is_err());
    }
    #[test]
    fn messages_are_trimmed_sent_and_projected() {
        let mut wire = json!({"id":OP,"body":"遅れる\n10分","createdAt":START,"mine":true,"sender":person(),"hostingId":ID});
        wire["sender"]["other"] = json!("private");
        let expected = json!({"messages":[{"id":OP,"body":"遅れる\n10分","createdAt":START,"mine":true,"sender":person()}]});
        let path = ["hostings", ID, "messages"];
        let io = Mock::new(vec![Ok(json!([wire])), Ok(json!([wire]))]);
        let send = request(
            "POST",
            "",
            json!({"body":" 遅れる\n10分 ","operationId":OP,"sender":FRIEND}),
        );
        assert_eq!(run(handle(&io, &send, &path)).unwrap(), expected);
        let read = request("GET", "", Value::Null);
        assert_eq!(run(handle(&io, &read, &path)).unwrap(), expected);
        let calls = io.calls.borrow();
        assert_eq!(calls[0].1["path"], "/rest/v1/rpc/hosting_message_send");
        assert_eq!(
            calls[0].1["body"],
            json!({"p_hosting_id":ID,"p_body":"遅れる\n10分","p_operation_id":OP})
        );
        assert_eq!(calls[1].1["path"], "/rest/v1/rpc/hosting_messages");
        assert_eq!(calls[1].1["body"], json!({"p_hosting_id":ID}));
    }
    #[test]
    fn message_limits_are_checked_before_writing() {
        let with = |body: Value| message(ID, &json!({"body":body,"operationId":OP})).is_ok();
        assert!(with(json!("あ".repeat(200))) && with(json!("👨‍👩‍👧".repeat(200))));
        for body in [
            json!("あ".repeat(201)),
            json!(" \n "),
            json!("a\u{0}b"),
            json!("死ね"),
            json!(1),
            Value::Null,
        ] {
            assert!(!with(body.clone()), "{body}");
        }
        assert!(matches!(
            map_error(Error::Db(
                400,
                json!({"code":"23514","message":"hosting_message_limit"})
            )),
            Error::Api(409, _)
        ));
    }
    #[test]
    fn only_distinct_friend_targets_are_allowed() {
        let friend = json!({"type":"friend","id":FRIEND});
        for invalid in [
            json!([]),
            json!([{"type":"group","id":FRIEND}]),
            json!([{"type":"friend","id":"bad"}]),
            json!([friend, {"type":"friend","id":FRIEND.to_uppercase()}]),
            json!(vec![&friend; 51]),
        ] {
            assert!(targets(&invalid).is_err());
        }
    }
    #[test]
    fn list_drops_host_only_fields_for_invitees_and_redacts_nested_metadata() {
        let mut wire = host_view();
        wire["origin"] = json!("hint");
        wire["host"] = person();
        wire["host"]["other"] = json!("private");
        wire["myInvitation"] =
            json!({"status":"pending","version":1,"intervals":null,"other":"private"});
        wire["acceptedParticipants"] = json!([person()]);
        let mut expected = host_view();
        expected
            .as_object_mut()
            .unwrap()
            .remove("acceptedParticipants");
        expected["host"] = person();
        expected["myInvitation"] = json!({"status":"pending","version":1,"intervals":null});
        let io = Mock::new(vec![Ok(json!([wire]))]);
        let result = run(handle(&io, &request("GET", "", Value::Null), &["hostings"])).unwrap();
        assert_eq!(result, json!({"hostings":[expected]}));
        assert_eq!(
            io.calls.borrow()[0].1["path"],
            "/rest/v1/rpc/hosting_snapshot"
        );
    }
    #[test]
    fn host_detail_shows_only_accepted_profiles_and_intervals() {
        let mut row = host_view();
        let mut participant = person();
        participant["intervals"] = json!([{"start":START,"end":END}]);
        row["acceptedParticipants"] = json!([participant]);
        let mut wire = row.clone();
        wire["acceptedParticipants"][0]["intervals"][0]["other"] = json!("private");
        wire["declined"] = json!([person()]);
        wire["origin"] = json!("hint");
        let io = Mock::new(vec![Ok(wire), Ok(Value::Null)]);
        let req = request("GET", "", Value::Null);
        let result = run(handle(&io, &req, &["hostings", ID])).unwrap();
        assert_eq!(result, json!({"hosting":row}));
        assert_eq!(io.calls.borrow()[0].1["body"], json!({"p_hosting_id":ID}));
        assert_eq!(
            run(handle(&io, &req, &["hostings", ID])).unwrap_err(),
            unavailable()
        );
    }
    #[test]
    fn partial_response_and_decline_have_distinct_interval_rules() {
        let partial = json!([{"start":START,"end":"2026-12-13T00:30:00.000Z"}]);
        for (status, intervals) in [("accepted", partial), ("declined", json!([]))] {
            let mut data =
                json!({"operationId":OP,"expectedVersion":1,"status":status,"intervals":intervals});
            let io = Mock::new(vec![Ok(host_view())]);
            let req = request("PUT", "", data.clone());
            run(handle(&io, &req, &["hostings", ID, "response"])).unwrap();
            let calls = io.calls.borrow();
            assert_eq!(calls[0].1["path"], "/rest/v1/rpc/hosting_respond");
            assert_eq!(
                calls[0].1["body"],
                json!({"p_status":status,"p_intervals":intervals,
                "p_operation_id":OP,"p_expected_version":1,"p_hosting_id":ID})
            );
            data["status"] = if status == "accepted" {
                json!("declined")
            } else {
                json!("accepted")
            };
            assert!(response(ID, &data).is_err());
        }
    }
    #[test]
    fn cancellation_forwards_expected_version_and_maps_stale_conflict() {
        let io = Mock::new(vec![Err(Error::Db(
            409,
            json!({"message":"hosting_conflict"}),
        ))]);
        let req = request("POST", "", json!({"operationId":OP,"expectedVersion":2}));
        let err = run(handle(&io, &req, &["hostings", ID, "cancel"])).unwrap_err();
        assert!(matches!(err,Error::Api(409,ref v) if v["error"]["code"]=="hosting_conflict"));
        let calls = io.calls.borrow();
        assert_eq!(calls[0].1["path"], "/rest/v1/rpc/hosting_cancel");
        assert_eq!(
            calls[0].1["body"],
            json!({"p_operation_id":OP,"p_expected_version":2,"p_hosting_id":ID})
        );
        for version in [json!(0), json!(1.5), json!(MAX_SAFE_INTEGER + 1)] {
            assert!(mutation(ID, &json!({"operationId":OP,"expectedVersion":version})).is_err());
        }
    }
    #[test]
    fn input_violations_and_access_denied_are_distinct() {
        let failure = |code| {
            map_error(Error::Db(
                400,
                json!({"message":"hosting_unavailable","code":code}),
            ))
        };
        assert_eq!(failure("42501"), unavailable());
        assert!(
            matches!(failure("23514"),Error::Api(400,ref v) if v["error"]["code"]=="hosting_invalid")
        );
        assert_eq!(
            map_error(Error::Db(500, json!({"message":"private"}))),
            Error::Unavailable
        );
    }
}
