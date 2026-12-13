use crate::*;

const WINDOW_MS: i64 = 14 * 24 * 60 * 60 * 1000;
const QUARTER_MS: i64 = 900_000;
const SLOTS: &str = "/rest/v1/availability_slots";
const FIELDS: &str = "id,start_at,end_at,category,visibility";

fn bad(message: &str) -> Error {
    invalid("invalid_availability", message)
}
fn conflict() -> Error {
    error(
        409,
        "availability_conflict",
        "登録時間が既存の暇時間と重なっています。",
    )
}
fn unavailable() -> Error {
    invalid("availability_unavailable", "暇時間を保存できません。")
}
fn map_error(err: Error) -> Error {
    let Error::Db(_, ref detail) = err else {
        return err;
    };
    let message = detail["message"].as_str();
    if message == Some("availability_hosting_conflict") {
        return error(
            409,
            "availability_hosting_conflict",
            "募集中の時間は削除できません。先に募集を取り消してください。",
        );
    }
    match detail["code"].as_str().or(message) {
        Some("23P01" | "23505" | "availability_overlap" | "availability_operation_conflict") => {
            conflict()
        }
        Some("23514" | "22P02" | "availability_invalid") => unavailable(),
        _ => Error::Unavailable,
    }
}

fn valid_id(id: &str) -> bool {
    uuid(id)
        && matches!(id.as_bytes()[14], b'1'..=b'5')
        && matches!(
            id.as_bytes()[19].to_ascii_lowercase(),
            b'8' | b'9' | b'a' | b'b'
        )
}

fn category_ok(value: &Value) -> bool {
    value.is_null() || matches!(value.as_str(), Some("game" | "meal" | "call" | "work"))
}

fn visibility_ok(value: &Value) -> bool {
    matches!(
        value.as_str(),
        Some("privateUntilAccepted" | "shareOnHosting")
    )
}

fn attributes(input: &Value) -> Result<(&Value, &str)> {
    if !category_ok(&input["category"]) {
        return Err(bad("categoryを確認してください。"));
    }
    let visibility = &input["visibility"];
    if !visibility.is_null() && !visibility_ok(visibility) {
        return Err(bad("visibilityを確認してください。"));
    }
    Ok((
        &input["category"],
        visibility.as_str().unwrap_or("privateUntilAccepted"),
    ))
}

fn parse_ms(value: &Value) -> Option<i64> {
    let raw = value.as_str()?;
    // A sub-millisecond fraction cannot be rounded down onto the grid.
    if let Some((_, fraction)) = raw.split_once('.')
        && fraction
            .bytes()
            .take_while(u8::is_ascii_digit)
            .any(|b| b != b'0')
    {
        return None;
    }
    // The previous client also sent minute precision and compact UTC offsets.
    if !raw.is_ascii() || !raw.contains('T') {
        return None;
    }
    let mut normalized = raw.to_string();
    if let Some(i) = raw.rfind(['+', '-'])
        && i > 10
        && raw.len() - i == 5
    {
        normalized.insert(i + 3, ':');
    }
    if matches!(normalized.as_bytes().get(16), Some(b'Z' | b'+' | b'-')) {
        normalized.insert_str(16, ":00");
    }
    instant(&normalized)
}

#[test]
fn accepts_legacy_instant_formats() {
    for raw in ["2026-12-13T09:00+0900", "2026-12-13T00:00Z"] {
        assert_eq!(parse_ms(&json!(raw)), instant("2026-12-13T00:00:00Z"));
    }
}

fn bounds(input: &Value, now: Option<i64>) -> Result<(i64, i64)> {
    let (Some(start), Some(end)) = (parse_ms(&input["start"]), parse_ms(&input["end"])) else {
        return Err(bad("startとendはUTCの日時を指定してください。"));
    };
    let aligned = start < end && start % QUARTER_MS == 0 && end % QUARTER_MS == 0;
    // Interval RPCs check operation replay *before* enforcing their 14-day window.
    match now {
        Some(now) if !aligned || start < now || end > now.saturating_add(WINDOW_MS) => {
            Err(bad("15分単位で現在から14日以内の時間を指定してください。"))
        }
        None if !aligned => Err(bad("開始・終了を15分単位で指定してください。")),
        _ => Ok((start, end)),
    }
}

fn project(row: &Value) -> Result<Value> {
    if !row["id"].is_string()
        || !row["start_at"].is_string()
        || !row["end_at"].is_string()
        || !category_ok(&row["category"])
        || !visibility_ok(&row["visibility"])
    {
        return Err(unavailable());
    }
    Ok(
        json!({"id":row["id"], "start":row["start_at"], "end":row["end_at"],
        "category":row["category"], "visibility":row["visibility"]}),
    )
}

fn slots(rows: Value) -> Result<Value> {
    let slots = rows
        .as_array()
        .ok_or_else(unavailable)?
        .iter()
        .map(project)
        .collect::<Result<Vec<_>>>()?;
    Ok(json!({"slots": slots}))
}

async fn create(io: &impl Io, req: &Request, id: &str) -> Result<Value> {
    let (start, end) = bounds(&req.body, Some(req.now))?;
    let (category, visibility) = attributes(&req.body)?;
    let body = json!({"id":id, "owner_user_id":req.actor, "start_at":iso(start)?,
                      "end_at":iso(end)?, "category":category, "visibility":visibility});
    // Insert only. Recover the existing row through RLS only on constraint conflict.
    let row = match db(io, req, "POST", SLOTS, body, "return=representation")
        .await
        .map_err(map_error)
    {
        Ok(rows) => project(&rows[0])?,
        Err(Error::Api(409, detail)) if detail["error"]["code"] == "availability_conflict" => {
            let path = format!("{SLOTS}?id=eq.{id}&select={FIELDS}");
            let rows = db(io, req, "GET", &path, Value::Null, "")
                .await
                .map_err(map_error)?;
            let row = project(rows.get(0).ok_or_else(conflict)?)?;
            if parse_ms(&row["start"]) != Some(start)
                || parse_ms(&row["end"]) != Some(end)
                || &row["category"] != category
                || row["visibility"] != visibility
            {
                return Err(conflict());
            }
            row
        }
        Err(err) => return Err(err),
    };
    Ok(json!({"slot":row}))
}

async fn change(io: &impl Io, req: &Request, union: bool) -> Result<Value> {
    let operation = req.body["operationId"]
        .as_str()
        .filter(|id| valid_id(id))
        .ok_or_else(|| bad("operationIdはUUIDで指定してください。"))?;
    let (start, end) = bounds(&req.body, None)?;
    let mut args =
        json!({"p_start_at":iso(start)?, "p_end_at":iso(end)?, "p_operation_id":operation});
    let name = if union {
        let (category, visibility) = attributes(&req.body)?;
        args["p_category"] = category.clone();
        args["p_visibility"] = json!(visibility);
        "availability_union_interval"
    } else {
        "availability_subtract_interval"
    };
    slots(rpc(io, req, name, args).await.map_err(map_error)?)
}

pub(crate) async fn handle(io: &impl Io, req: &Request, path: &[&str]) -> Result<Value> {
    match (req.method.as_str(), path) {
        ("GET", ["availability"]) => {
            let now = iso(req.now)?.replace(':', "%3A");
            let until = iso(req.now.saturating_add(WINDOW_MS))?.replace(':', "%3A");
            let path = format!(
                "{SLOTS}?select={FIELDS}&end_at=gt.{now}&start_at=lt.{until}&order=start_at.asc"
            );
            slots(
                db(io, req, "GET", &path, Value::Null, "")
                    .await
                    .map_err(map_error)?,
            )
        }
        ("PUT" | "DELETE", ["availability", id]) if !valid_id(id) => {
            Err(bad("idを確認してください。"))
        }
        ("DELETE", ["availability", id]) => {
            db(
                io,
                req,
                "DELETE",
                &format!("{SLOTS}?id=eq.{id}"),
                Value::Null,
                "",
            )
            .await
            .map_err(map_error)?;
            Ok(Value::Null)
        }
        ("PUT" | "POST", _) if !req.body.is_object() => Err(bad("暇時間を確認してください。")),
        ("PUT", ["availability", id]) => create(io, req, id).await,
        ("POST", ["availability", "intervals:union"]) => change(io, req, true).await,
        ("POST", ["availability", "intervals:subtract"]) => change(io, req, false).await,
        _ => Err(missing()),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const ID: &str = "8e26166a-a14a-4933-a953-199798829ab6";
    fn row() -> Value {
        json!({"id":ID,"start_at":"2026-12-13T00:00:00+00:00","end_at":"2026-12-13T01:00:00+00:00",
            "owner_user_id":"private","category":"game","visibility":"privateUntilAccepted"})
    }
    fn input() -> Request {
        let mut req = request(
            "PUT",
            "",
            json!({"start":"2026-12-13T09:00:00+09:00","end":"2026-12-13T10:00:00+09:00",
            "category":"game","owner_user_id":"injected","operationId":ID}),
        );
        req.now = instant("2026-12-13T00:00:00Z").unwrap();
        req
    }
    #[test]
    fn list_projects_only_public_fields_then_delete_is_empty() {
        let io = Mock::new(vec![Ok(json!([row()])), Ok(Value::Null)]);
        let mut req = input();
        req.method = "GET".into();
        let result = run(handle(&io, &req, &["availability"])).unwrap();
        assert_eq!(result["slots"][0].as_object().unwrap().len(), 5);
        assert_eq!(result["slots"][0]["id"], ID);
        assert!(result["slots"][0].get("owner_user_id").is_none());
        req.method = "DELETE".into();
        assert_eq!(
            run(handle(&io, &req, &["availability", ID])).unwrap(),
            Value::Null
        );
        let calls = io.calls.borrow();
        assert!(
            calls[0].1["path"]
                .as_str()
                .unwrap()
                .contains("start_at=lt.2026-12-27T00%3A00%3A00.000Z&order=start_at.asc")
        );
        assert_eq!(calls[1].1["path"], format!("{SLOTS}?id=eq.{ID}"));
        assert_eq!(calls[1].1["method"], "DELETE");
    }
    #[test]
    fn insert_uses_verified_actor_and_one_round_trip() {
        let io = Mock::new(vec![Ok(json!([row()]))]);
        let req = input();
        let result = run(handle(&io, &req, &["availability", ID])).unwrap();
        assert_eq!(result["slot"]["id"], ID);
        let calls = io.calls.borrow();
        assert_eq!(calls.len(), 1);
        let call = &calls[0].1;
        assert_eq!(call["method"], "POST");
        assert_eq!(call["prefer"], "return=representation");
        assert_eq!(call["body"]["owner_user_id"], req.actor);
        assert_eq!(call["body"]["visibility"], "privateUntilAccepted");
        assert_eq!(call["body"]["start_at"], "2026-12-13T00:00:00.000Z");
        assert_eq!(call["token"], req.token);
    }
    #[test]
    fn conflict_replays_only_the_same_visible_slot() {
        for (rows, ok) in [
            (json!([row()]), true),
            (json!([]), false),
            (
                {
                    let mut changed = row();
                    changed["category"] = json!("work");
                    json!([changed])
                },
                false,
            ),
        ] {
            let io = Mock::new(vec![Err(Error::Db(409, json!({"code":"23505"}))), Ok(rows)]);
            let result = run(handle(&io, &input(), &["availability", ID]));
            if ok {
                assert_eq!(result.unwrap()["slot"]["id"], ID);
            } else {
                assert_eq!(result.unwrap_err(), conflict());
            }
            assert_eq!(io.calls.borrow()[1].1["method"], "GET");
        }
    }
    #[test]
    fn malformed_slots_do_not_reach_storage() {
        let io = Mock::new(vec![]);
        for (field, bad) in [
            ("start", "2026-12-12T23:45:00Z"),
            ("start", "2026-12-13T00:00:00.0001Z"),
            ("start", "2026-12-13T00:01:00Z"),
            ("end", "2026-12-13T00:00:00Z"),
            ("end", "2026-12-27T00:15:00Z"),
            ("category", "other"),
            ("visibility", "public"),
        ] {
            let mut req = input();
            req.body[field] = json!(bad);
            assert!(matches!(
                run(handle(&io, &req, &["availability", ID])),
                Err(Error::Api(400, _))
            ));
        }
        assert!(run(handle(&io, &input(), &["availability", "invalid"])).is_err());
        assert!(io.calls.borrow().is_empty());
    }
    #[test]
    fn retry_after_start_still_reaches_rpc_with_operation_id() {
        let io = Mock::new(vec![Ok(json!([row()])), Ok(json!([]))]);
        let mut req = input();
        req.method = "POST".into();
        req.now += 1;
        for (op, name) in [
            ("intervals:union", "availability_union_interval"),
            ("intervals:subtract", "availability_subtract_interval"),
        ] {
            let result = run(handle(&io, &req, &["availability", op])).unwrap();
            let calls = io.calls.borrow();
            let call = &calls.last().unwrap().1;
            assert_eq!(call["path"], format!("/rest/v1/rpc/{name}"));
            assert_eq!(call["body"]["p_operation_id"], ID);
            if op == "intervals:union" {
                assert_eq!(call["body"]["p_category"], "game");
                assert_eq!(result["slots"][0]["id"], ID);
            } else {
                assert_eq!(call["body"].as_object().unwrap().len(), 3);
                assert_eq!(result["slots"], json!([]));
            }
        }
    }
    #[test]
    fn hosting_guard_has_priority_over_overlap_and_unknown_failures_are_private() {
        let guard = map_error(Error::Db(
            409,
            json!({"code":"23P01","message":"availability_hosting_conflict"}),
        ));
        assert!(
            matches!(guard, Error::Api(409,ref body) if body["error"]["code"]=="availability_hosting_conflict")
        );
        assert_eq!(
            map_error(Error::Db(400, json!({"code":"23514"}))),
            unavailable()
        );
        assert_eq!(
            map_error(Error::Db(500, json!({"message":"private"}))),
            Error::Unavailable
        );
    }
}
