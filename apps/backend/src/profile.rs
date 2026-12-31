use crate::*;
use unicode_segmentation::UnicodeSegmentation;

/// Limits of an uploaded image, after decoding. The app sends 320x320.
const IMAGE_BYTES: usize = 65_536;
const IMAGE_SIDE: u16 = 1_024;

/// What the profile shows: a stored icon key (`<template>`, `<template>#<color>` or the
/// owner's current `image:<uuid>`), or a new image to store.
enum Icon<'a> {
    Key(&'a str),
    Image(&'a str),
}

fn validate(input: &Value) -> Result<(&str, Icon<'_>)> {
    let icon = match (&input["iconImage"], &input["presetIconKey"]) {
        (Value::String(image), _) => Some(Icon::Image(image)),
        (Value::Null, Value::String(key)) => Some(Icon::Key(key)),
        _ => None,
    };
    match (input["nickname"].as_str(), icon) {
        (Some(nickname), Some(icon)) => Ok((nickname.trim(), icon)),
        _ => Err(invalid(
            "invalid_profile",
            "nicknameとpresetIconKeyまたはiconImageを指定してください。",
        )),
    }
}

/// The frame size written in a JPEG. Reading it first keeps an image that expands to a huge
/// bitmap away from friends' devices.
fn jpeg_size(bytes: &[u8]) -> Option<(u16, u16)> {
    let word = |at: usize| Some(u16::from_be_bytes([*bytes.get(at)?, *bytes.get(at + 1)?]));
    if word(0)? != 0xffd8 {
        return None;
    }
    let mut at = 2;
    loop {
        if *bytes.get(at)? != 0xff {
            return None;
        }
        match *bytes.get(at + 1)? {
            0xff => at += 1,
            // The image data starts before any frame header.
            0xda => return None,
            0xc0..=0xc3 | 0xc5..=0xc7 | 0xc9..=0xcb | 0xcd..=0xcf => {
                return Some((word(at + 7)?, word(at + 5)?));
            }
            _ => at += 2 + usize::from(word(at + 2)?),
        }
    }
}

fn is_accepted_image(image: &str) -> bool {
    use base64::{Engine, engine::general_purpose::STANDARD};
    image.len() <= IMAGE_BYTES.div_ceil(3) * 4
        && STANDARD.decode(image).is_ok_and(|bytes| {
            bytes.len() <= IMAGE_BYTES
                && jpeg_size(&bytes).is_some_and(|(width, height)| {
                    (1..=IMAGE_SIDE).contains(&width) && (1..=IMAGE_SIDE).contains(&height)
                })
        })
}

fn is_accepted_key(key: &str) -> bool {
    if let Some(id) = key.strip_prefix("image:") {
        return uuid(id) && !id.bytes().any(|c| c.is_ascii_uppercase());
    }
    let (template, color) = match key.split_once('#') {
        Some((template, color)) => (template, Some(color)),
        None => (key, None),
    };
    matches!(
        template,
        "sun.max.fill" | "leaf.fill" | "gamecontroller.fill" | "figure.run"
    ) && matches!(
        color,
        None | Some("blue" | "teal" | "green" | "orange" | "red" | "pink" | "brown")
    )
}

fn rejected(errors: Value) -> Error {
    Error::Api(
        400,
        json!({"error":{"code":"invalid_profile","message":"プロフィールを確認してください。","fields":errors}}),
    )
}
fn fields(nickname: &str, icon: &Icon) -> Result<()> {
    let mut errors = json!({});
    if !(1..=20).contains(&nickname.graphemes(true).take(21).count()) {
        errors["nickname"] = json!("ニックネームは1〜20文字で入力してください。");
    } else if nickname::is_rejected(nickname) {
        errors["nickname"] = json!(nickname::REJECTED);
    }
    match icon {
        Icon::Key(key) if !is_accepted_key(key) => {
            errors["presetIconKey"] = json!("定義済みのアイコンを選択してください。");
        }
        Icon::Image(image) if !is_accepted_image(image) => {
            errors["iconImage"] = json!("この画像は使えません。別の画像を選んでください。");
        }
        _ => {}
    }
    if errors != json!({}) {
        return Err(rejected(errors));
    }
    Ok(())
}

async fn require_active(io: &impl Io, req: &Request) -> Result<()> {
    match rpc(io, req, "is_account_active", json!({})).await? {
        Value::Bool(true) => Ok(()),
        Value::Bool(false) => Err(inactive()),
        _ => Err(Error::Unavailable),
    }
}

pub(crate) async fn handle(io: &impl Io, req: &Request) -> Result<Value> {
    let input = if req.method == "PUT" {
        Some(validate(&req.body)?)
    } else {
        None
    };
    require_active(io, req).await?;
    let rows = if let Some((nickname, icon)) = &input {
        fields(nickname, icon)?;
        let saved = match icon {
            Icon::Key(key) => db(
                io,
                req,
                "POST",
                "/rest/v1/user_profiles?on_conflict=user_id&select=user_id,nickname,preset_icon_key",
                json!({"user_id":req.actor,"nickname":nickname,"preset_icon_key":key}),
                "resolution=merge-duplicates,return=representation",
            )
            .await,
            Icon::Image(image) => rpc(
                io,
                req,
                "save_profile_image",
                json!({"p_nickname":nickname,"p_image":image}),
            )
            .await
            .map(|row| json!([row])),
        };
        match saved {
            // The image was replaced from another device, or was never the caller's.
            Err(Error::Db(_, v)) if v["message"] == "profile_icon_unavailable" => {
                return Err(rejected(
                    json!({"presetIconKey":"この画像はもう使えません。選び直してください。"}),
                ));
            }
            other => other?,
        }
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

/// `GET /v1/profile-images/{id}`: the id comes only with a profile the caller may see.
pub(crate) async fn image(io: &impl Io, req: &Request, id: &str) -> Result<Value> {
    if !uuid(id) {
        return Err(missing());
    }
    match rpc(io, req, "profile_image", json!({"p_id":id})).await? {
        Value::Null => Err(missing()),
        Value::String(image) => Ok(json!({"image":image})),
        _ => Err(Error::Unavailable),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn japanese_graphemes() {
        assert!(fields(&"👨‍👩‍👧".repeat(20), &Icon::Key("leaf.fill")).is_ok());
        assert!(fields(&"あ".repeat(21), &Icon::Key("leaf.fill")).is_err());
        assert!(fields("", &Icon::Key("unexpected")).is_err());
    }
    #[test]
    fn templates_take_listed_colors_only() {
        for key in [
            "leaf.fill",
            "leaf.fill#green",
            "image:8e26166a-a14a-4933-a953-199798829ab5",
        ] {
            assert!(is_accepted_key(key), "{key}");
        }
        for key in [
            "leaf.fill#",
            "leaf.fill#black",
            "#green",
            "person.fill#green",
            "image:1",
        ] {
            assert!(!is_accepted_key(key), "{key}");
        }
    }
    fn jpeg(width: u16, height: u16) -> String {
        use base64::{Engine, engine::general_purpose::STANDARD};
        let ([w1, w2], [h1, h2]) = (width.to_be_bytes(), height.to_be_bytes());
        // SOI, APP0 with two bytes, SOF0.
        STANDARD.encode([
            0xff, 0xd8, 0xff, 0xe0, 0, 4, 1, 2, 0xff, 0xc0, 0, 11, 8, h1, h2, w1, w2, 1, 1, 0x11, 0,
        ])
    }
    #[test]
    fn accepts_only_small_jpegs() {
        assert!(is_accepted_image(&jpeg(320, 200)));
        assert!(!is_accepted_image(&jpeg(1025, 320)));
        assert!(!is_accepted_image(&jpeg(320, 0)));
        for image in [
            "",
            "not base64!",
            "R0lGODlhAQABAAAAACw=",
            "/9j/",
            "/9j/4AAA",
        ] {
            assert!(!is_accepted_image(image), "{image}");
        }
        assert!(!is_accepted_image(&"A".repeat(87_388 + 4)));
    }
    #[test]
    fn saves_a_new_image_with_the_name() {
        let key = "image:9e26166a-a14a-4933-a953-199798829ab5";
        let io = Mock::new(vec![
            Ok(json!(true)),
            Ok(
                json!({"user_id":"8e26166a-a14a-4933-a953-199798829ab5","nickname":"a","preset_icon_key":key}),
            ),
        ]);
        let body = json!({"nickname":" a ","iconImage":jpeg(320, 320)});
        let out = run(handle(&io, &request("PUT", "/v1/me", body))).unwrap();
        assert_eq!(out["profile"]["presetIconKey"], key);
        let calls = io.calls.borrow();
        assert_eq!(calls[1].1["path"], "/rest/v1/rpc/save_profile_image");
        assert_eq!(calls[1].1["body"]["p_nickname"], "a");
    }
    #[test]
    fn someone_elses_image_is_a_field_error() {
        let io = Mock::new(vec![
            Ok(json!(true)),
            Err(Error::Db(
                400,
                json!({"code":"23514","message":"profile_icon_unavailable"}),
            )),
        ]);
        let body =
            json!({"nickname":"a","presetIconKey":"image:9e26166a-a14a-4933-a953-199798829ab5"});
        let Err(Error::Api(400, body)) = run(handle(&io, &request("PUT", "/v1/me", body))) else {
            panic!("400 で拒否する");
        };
        assert!(body["error"]["fields"]["presetIconKey"].is_string());
    }
    #[test]
    fn reads_an_image_by_id() {
        let get = request("GET", "", Value::Null);
        let id = "9e26166a-a14a-4933-a953-199798829ab5";
        let io = Mock::new(vec![Ok(json!("/9j/")), Ok(Value::Null)]);
        assert_eq!(run(image(&io, &get, id)), Ok(json!({"image":"/9j/"})));
        assert_eq!(run(image(&io, &get, id)), Err(missing()));
        assert_eq!(run(image(&io, &get, "other")), Err(missing()));
        assert_eq!(io.calls.borrow().len(), 2);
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
