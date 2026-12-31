use unicode_normalization::UnicodeNormalization;

pub(crate) const REJECTED: &str = "不適切な言葉や運営と間違われる言葉が含まれるため、この表示名は使えません。別の表示名を入力してください。";

// 普通の名前を巻き込まないことを優先した小さな一覧。漏れは通報の運用で補う。
// 日本語は normalize 後の形（ひらがな・小文字）で書く。

/// どこにあっても拒否する不適切な語。表示名とお誘いの内容の両方に使う。
const ANYWHERE: &[&str] = &[
    "死ね",
    "殺す",
    "強姦",
    "輪姦",
    "痴漢",
    "盗撮",
    "売春",
    "買春",
    "援交",
    "淫乱",
    "気違い",
    "せっくす",
    "ちんこ",
    "ちんぽ",
    "まんこ",
    "おなにー",
    "ぺにす",
    "れいぷ魔",
    "児童ぽるの",
    "fuck",
    "nigger",
    "nigga",
];
/// 名前のどこにあっても、運営に見えるため拒否する語。
const OPERATOR_ANYWHERE: &[&str] = &["運営", "管理者", "事務局"];
/// 短く、別の語の一部にもなるため、全体（末尾の数字を除く）が一致したときだけ拒否する語。
/// 例: 「れいぷ」は「プレイプラン」、「きちがい」は「行きちがい」に含まれる。
const WHOLE: &[&str] = &[
    "しね",
    "ころす",
    "れいぷ",
    "あなる",
    "ぽるの",
    "やりまん",
    "やりちん",
    "きちがい",
    "ひとらー",
];
/// 名前全体（末尾の数字を除く）が一致したとき、運営に見えるため拒否する語。
const OPERATOR_WHOLE: &[&str] = &[
    "公式",
    "管理人",
    "さぽーと",
    "すたっふ",
    "official",
    "admin",
    "administrator",
    "moderator",
    "support",
    "staff",
    "あいまの",
    "aimano",
];
/// 英字の並び1つと一致したときだけ拒否する語。「Essex」「Yoshito」などは通す。
const LATIN_WORDS: &[&str] = &[
    "sex", "porn", "penis", "pussy", "cunt", "shit", "bitch", "rape", "rapist", "nazi",
];
/// アプリ名と一緒に使うと運営に見える語。
const OFFICIAL: &[&str] = &[
    "公式",
    "管理",
    "さぽーと",
    "すたっふ",
    "official",
    "admin",
    "support",
    "staff",
    "team",
];
/// 拒否する語を含むが問題のない語。判定の前に取り除く。
const HARMLESS: &[&str] = &["ぱちんこ", "かちんこ", "えせっくす", "させっくす"];

/// 全角・半角、大文字・小文字、カタカナ・ひらがなの違いをなくす。
fn normalize(value: &str) -> String {
    value
        .nfkc()
        .flat_map(char::to_lowercase)
        .map(|c| match c {
            'ァ'..='ヶ' => char::from_u32(c as u32 - 0x60).unwrap_or(c),
            _ => c,
        })
        .collect()
}

/// 空白・記号・絵文字・見えない文字を挟んだ書き方も同じ語として扱う。
fn join(normalized: &str) -> String {
    normalized.chars().filter(|c| c.is_alphanumeric()).collect()
}
fn without_number(joined: &str) -> &str {
    joined.trim_end_matches(|c: char| c.is_ascii_digit())
}

/// 運営が既存の表示名を直す手順は docs/operations/safety-reports.md にある。
pub(crate) fn is_rejected(nickname: &str) -> bool {
    let joined = join(&normalize(nickname));
    is_offensive(nickname)
        || OPERATOR_ANYWHERE.iter().any(|word| joined.contains(word))
        || OPERATOR_WHOLE.contains(&without_number(&joined))
        || (["あいまの", "aimano"]
            .iter()
            .any(|app| joined.contains(app))
            && OFFICIAL.iter().any(|word| joined.contains(word)))
}

/// 不適切な語だけを調べる。「文化祭の運営」のような普通の内容は通す。
pub(crate) fn is_offensive(text: &str) -> bool {
    let normalized = normalize(text);
    let joined = join(&normalized);
    let whole = without_number(&joined);
    let searched = HARMLESS
        .iter()
        .fold(joined.clone(), |text, word| text.replace(word, " "));

    ANYWHERE.iter().any(|word| searched.contains(word))
        || WHOLE.contains(&whole)
        || LATIN_WORDS.contains(&whole)
        || normalized
            .split(|c: char| !c.is_ascii_alphabetic())
            .any(|word| LATIN_WORDS.contains(&word))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn rejects_inappropriate_names() {
        for name in [
            "死ね",
            "みんな殺す",
            "シネ",
            "しね123",
            "セックス",
            "ｾｯｸｽ大好き",
            "セ ッ ク ス",
            "ち★ん★こ",
            "ちん\u{200b}こ",
            "レイプ",
            "レイプ魔",
            "FUCK you",
            "ｆｕｃｋ",
            "f.u.c.k",
            "SEX",
            "s e x",
            "sex69",
            "I love sex",
        ] {
            assert!(is_rejected(name), "{name} は拒否する");
        }
    }

    #[test]
    fn rejects_names_posing_as_the_operator() {
        for name in [
            "運営",
            "アイマノ運営",
            "【公式】",
            "アイマノ公式",
            "ｱｲﾏﾉ サポート",
            "管理者",
            "アイマノ",
            "Aimano",
            "AIMANO Support",
            "aimano_official",
            "Admin",
            "admin01",
        ] {
            assert!(is_rejected(name), "{name} は拒否する");
        }
    }

    #[test]
    fn offensive_check_ignores_words_about_the_operator() {
        for text in ["死ね", "セ ッ ク ス", "f.u.c.k", "I love sex"] {
            assert!(is_offensive(text), "{text} は拒否する");
        }
        for text in ["文化祭の運営", "公式", "スタッフ", "パチンコ", "ボドゲ"] {
            assert!(!is_offensive(text), "{text} は使える");
        }
    }

    #[test]
    fn accepts_ordinary_names() {
        for name in [
            "ひまり",
            "りく",
            "友達",
            "田中 太郎",
            "Kohei",
            "Yoshito",
            "Shitara",
            "Essex",
            "Dick",
            "Hancock",
            "Bitchu",
            "Pornchai",
            "パチンコ好き",
            "カチンコ",
            "サセックス",
            "プレイプラン",
            "としね",
            "よしね",
            "コロスケ",
            "行きちがい",
            "思いやりマン",
            "ひとラーメン",
            "さあなるほど",
            "ポルノグラフィティ好き",
            "あいまのすけ",
            "サポーター",
            "管理栄養士",
            "QAA",
            "テストユーザー",
            "👨‍👩‍👧",
            "🌞",
            "김민준",
            "José",
        ] {
            assert!(!is_rejected(name), "{name} は登録できる");
        }
    }

    /// iOS の GeneratedNickname が最初に入れる仮名は、必ず登録できなければならない。
    #[test]
    fn accepts_every_generated_nickname() {
        let source = include_str!("../../ios/Himatch/Profile/Domain/Model/GeneratedNickname.swift");
        let list = |name: &str| -> Vec<&str> {
            let body = source.split_once(&format!("let {name} = [")).unwrap().1;
            let body = body.split_once(']').unwrap().0;
            body.split('"').skip(1).step_by(2).collect()
        };
        let (modifiers, animals) = (list("modifiers"), list("animals"));
        assert!(modifiers.len() > 1 && animals.len() > 1);
        for modifier in &modifiers {
            for animal in &animals {
                let name = format!("{modifier}{animal}10");
                assert!(!is_rejected(&name), "{name} は登録できる");
            }
        }
    }
}
