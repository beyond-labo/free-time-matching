/**
 * アイマノの問い合わせフォームを作る。運営専用の Google アカウントの Apps Script で1回だけ実行する。
 * 手順は docs/operations/public-pages.md。
 */
function createContactForm() {
  const form = FormApp.create("アイマノ お問い合わせ");
  form
    .setDescription(
      "アイマノについてのご質問、不具合、安全に関するご連絡を受け付けます。1週間以内を目安に返信します。" +
        "いただいた内容は、お問い合わせへの対応のために使います。詳しくはプライバシーポリシーをご覧ください。\n" +
        "https://beyond-labo.github.io/free-time-matching/privacy/",
    )
    .setConfirmationMessage("お問い合わせを受け付けました。返信先を書いた方には、メールでご連絡します。")
    // どちらも回答者に Google へのログインを求めないための設定。
    .setCollectEmail(false)
    .setLimitOneResponsePerUser(false);

  form
    .addMultipleChoiceItem()
    .setTitle("お問い合わせの種類")
    .setChoiceValues(["使い方・不具合", "迷惑行為や安全のこと", "退会・登録データのこと", "その他"])
    .setRequired(true);
  form.addParagraphTextItem().setTitle("お問い合わせの内容").setRequired(true);
  form
    .addTextItem()
    .setTitle("返信先のメールアドレス")
    .setHelpText("返信が必要な方だけ書いてください。")
    .setValidation(
      FormApp.createTextValidation().setHelpText("メールアドレスの形で書いてください。").requireTextIsEmail().build(),
    );
  form.addTextItem().setTitle("受付番号または操作ID").setHelpText("画面に出ている場合だけ書いてください。");
  form.addTextItem().setTitle("お使いの機種とアプリのバージョン");

  // 新しいフォームは、公開するまで回答を受け付けないことがある。
  form.setPublished(true);

  console.log("回答用 URL: " + form.getPublishedUrl());
  console.log("編集用 URL: " + form.getEditUrl());
}
