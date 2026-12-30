use crate::*;
use unicode_segmentation::UnicodeSegmentation;

fn validate(input: &Value) -> Result<(&str, &str)> {
    match (input["nickname"].as_str(), input["presetIconKey"].as_str()) {
        (Some(nickname), Some(icon)) => Ok((nickname.trim(), icon)),
        _ => Err(invalid(
            "invalid_profile",
            "nicknameとpresetIconKeyを指定してください。",
        )),
    }
}
fn fields(nickname: &str, icon: &str) -> Result<()> {
    let mut errors = json!({});
    if !(1..=20).contains(&nickname.graphemes(true).take(21).count()) {
        errors["nickname"] = json!("ニックネームは1〜20文字で入力してください。");
    } else if nickname::is_rejected(nickname) {
        errors["nickname"] = json!(nickname::REJECTED);
    }
    if !matches!(
        icon,
        "sun.max.fill" | "leaf.fill" | "gamecontroller.fill" | "figure.run"
    ) {
        errors["presetIconKey"] = json!("定義済みのアイコンを選択してください。");
    }
    if errors != json!({}) {
        return Err(Error::Api(
            400,
            json!({"error":{"code":"invalid_profile","message":"プロフィールを確認してください。","fields":errors}}),
        ));
    }
    Ok(())
}

pub(crate) async fn handle(io: &impl Io, req: &Request) -> Result<Value> {
    let input = if req.method == "PUT" {
        Some(validate(&req.body)?)
    } else {
        None
    };
    match rpc(io, req, "is_account_active", json!({})).await? {
        Value::Bool(true) => (),
        Value::Bool(false) => return Err(inactive()),
        _ => return Err(Error::Unavailable),
    }
    let rows = if let Some((nickname, icon)) = input {
        fields(nickname, icon)?;
        db(
            io,
            req,
            "POST",
            "/rest/v1/user_profiles?on_conflict=user_id&select=user_id,nickname,preset_icon_key",
            json!({"user_id":req.actor,"nickname":nickname,"preset_icon_key":icon}),
            "resolution=merge-duplicates,return=representation",
        )
        .await?
    } else {
        db(io,req,"GET",&format!("/rest/v1/user_profiles?select=user_id,nickname,preset_icon_key&user_id=eq.{}&limit=1",req.actor),Value::Null,"").await?
    };
    let profile = match rows.as_array().map(Vec::as_slice) {
        Some([]) if input.is_none() => Value::Null,
        Some([row])
            if row["user_id"] == req.actor
                && row["nickname"].is_string()
                && row["preset_icon_key"].is_string() =>
        {
            json!({"nickname":row["nickname"],"presetIconKey":row["preset_icon_key"]})
        }
        _ => return Err(Error::Unavailable),
    };
    Ok(json!({"userId":req.actor,"profile":profile}))
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn japanese_graphemes() {
        assert!(fields(&"👨‍👩‍👧".repeat(20), "leaf.fill").is_ok());
        assert!(fields(&"あ".repeat(21), "leaf.fill").is_err());
        assert!(fields("", "unexpected").is_err());
    }
    #[test]
    fn rejected_nickname_is_never_written() {
        let io = Mock::new(vec![Ok(json!(true))]);
        let req = request(
            "PUT",
            "/v1/me",
            json!({"nickname":"アイマノ運営","presetIconKey":"leaf.fill"}),
        );
        let Err(Error::Api(400, body)) = run(handle(&io, &req)) else {
            panic!("400 で拒否する");
        };
        assert_eq!(body["error"]["code"], "invalid_profile");
        assert_eq!(body["error"]["fields"]["nickname"], nickname::REJECTED);
        assert_eq!(io.calls.borrow().len(), 1);
    }
    #[test]
    fn inactive_user_is_never_written() {
        let io = Mock::new(vec![Ok(json!(false))]);
        let req = request(
            "PUT",
            "/v1/me",
            json!({"nickname":"a","presetIconKey":"leaf.fill"}),
        );
        assert_eq!(run(handle(&io, &req)), Err(inactive()));
        assert_eq!(io.calls.borrow().len(), 1);
    }
    #[test]
    fn rejects_mismatched_owner() {
        let io = Mock::new(vec![
            Ok(json!(true)),
            Ok(json!([{"user_id":"other","nickname":"secret","preset_icon_key":"leaf.fill"}])),
        ]);
        assert_eq!(
            run(handle(&io, &request("GET", "/v1/me", Value::Null))),
            Err(Error::Unavailable)
        );
    }
}
