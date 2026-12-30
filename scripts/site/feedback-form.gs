/**
 * アイマノのテスター向けアンケートを作る。運営専用の Google アカウントの Apps Script で1回だけ実行する。
 * 手順は docs/operations/testflight-external.md。
 */
function createFeedbackForm() {
  const form = FormApp.create("アイマノ テスト版アンケート");
  form
    .setDescription(
      "アイマノを試していただき、ありがとうございます。5問、2分ほどで終わります。\n" +
        "お名前や連絡先は聞きません。友達の名前や、具体的な予定は書かないでください。",
    )
    .setConfirmationMessage("回答を受け付けました。ありがとうございました。")
    // どちらも回答者に Google へのログインを求めないための設定。
    .setCollectEmail(false)
    .setLimitOneResponsePerUser(false);

  form
    .addMultipleChoiceItem()
    .setTitle("「合いそう」を見て友達を誘いましたか")
    .setChoiceValues(["誘った", "見たが誘わなかった", "出なかった・気づかなかった"])
    .setRequired(true);
  form.addParagraphTextItem().setTitle("誘わなかった、または誘いにくかった理由があれば教えてください");
  form
    .addMultipleChoiceItem()
    .setTitle("自分の空いている時間が、友達に「空いていそう」と伝わることをどう感じましたか")
    .setChoiceValues(["安心", "気にならない", "少し抵抗がある", "抵抗がある"])
    .setRequired(true);
  form.addParagraphTextItem().setTitle("使っていて止まったところ、分からなかったところはどこですか");
  form
    .addMultipleChoiceItem()
    .setTitle("これからも友達と使いたいですか")
    .setChoiceValues(["使いたい", "どちらともいえない", "使わない"])
    // 5問目の理由は「その他」に書ける。
    .showOtherOption(true)
    .setRequired(true);

  // 新しいフォームは、公開するまで回答を受け付けないことがある。
  form.setPublished(true);

  console.log("回答用 URL: " + form.getPublishedUrl());
  console.log("編集用 URL: " + form.getEditUrl());
}
