import type { Context } from "hono";
import { isInviteCode, normalizeInviteCode } from "../Domain/Model/Friendship";

/** The custom URL scheme registered by the iOS app (`Config/Himatch-Info.plist`) and the Android app (`AndroidManifest.xml`). */
export const inviteAppScheme = "aimano";
/** The iOS app as `<Team ID>.<bundle ID>` (`apps/ios/Himatch.xcodeproj`). */
export const iosAppID = "3AR6NX434Z.com.beyond-labo.aimano";

/**
 * `/.well-known/apple-app-site-association` on the invite host: lets iOS open `/i/<code>` links directly in the
 * app (universal links, Associated Domains `applinks:<invite host>`). Without the app, the link stays on the page.
 */
export const appleAppSiteAssociation = (context: Context): Response =>
  context.json(
    { applinks: { details: [{ appIDs: [iosAppID], components: [{ "/": "/i/*" }] }] } },
    200,
    { "Cache-Control": "public, max-age=3600" },
  );

/** The Android application ID (`apps/android/app/build.gradle.kts`). */
export const androidPackageName = "com.beyondlabo.aimano";

/**
 * The link behind "アプリで開く".
 * Android Chrome gets an intent URL: it opens the app, or its Play Store page when the app is missing.
 * Everything else (iOS Safari) gets the custom scheme.
 */
export const inviteAppURL = (code: string, userAgent: string | undefined): string =>
  /Android/i.test(userAgent ?? "")
    ? `intent://invite?code=${code}#Intent;scheme=${inviteAppScheme};package=${androidPackageName};end`
    : `${inviteAppScheme}://invite?code=${code}`;

/**
 * Public landing page for a shared invite link (`/i/<code>`).
 * It never resolves the code: who owns it, and whether it is still valid, stays private (ios-friendship 2.3).
 * The page only hands the code to the app, or shows it for manual entry.
 */
export const inviteLinkPage = (context: Context): Response => {
  const raw = context.req.param("code") ?? "";
  const code = normalizeInviteCode(raw);
  const headers = {
    "Cache-Control": "no-store",
    "Content-Security-Policy": "default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'",
    "Referrer-Policy": "no-referrer",
    "Vary": "User-Agent",
    "X-Robots-Tag": "noindex",
  };
  if (!isInviteCode(code)) {
    return context.html(page(
      "招待リンクを読み取れません",
      "<p>リンクが途中で切れているかもしれません。送ってくれた人に、もう一度送ってもらってください。</p>",
    ), 404, headers);
  }
  // `code` only contains [A-Z0-9-] here, so it is safe in HTML and in the URL.
  const appURL = inviteAppURL(code, context.req.header("User-Agent"));
  return context.html(page(
    "アイマノで友達になろう",
    `<p>アプリで開くと、招待コードが入力された状態で始まります。</p>
<a class="button" href="${appURL}">アプリで開く</a>
<p class="label">招待コード</p>
<p class="code">${code}</p>
<p class="note">開けないときは、アプリの「コードを受け取った」にこのコードを入力してください。</p>`,
  ), 200, headers);
};

const page = (title: string, body: string): string => `<!DOCTYPE html>
<html lang="ja">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>${title}</title>
<style>
body{font-family:-apple-system,system-ui,sans-serif;margin:0;padding:48px 24px;background:#f2f2f7;color:#1c1c1e;line-height:1.6}
main{max-width:420px;margin:0 auto;background:#fff;border-radius:20px;padding:28px 24px}
h1{font-size:22px;margin:0 0 8px}
.button{display:block;text-align:center;background:#5e55f2;color:#fff;text-decoration:none;font-weight:600;padding:14px;border-radius:14px;margin:20px 0}
.label{font-size:13px;color:#8e8e93;margin:16px 0 0}
.code{font-family:ui-monospace,Menlo,monospace;font-size:18px;font-weight:600;margin:4px 0 0;user-select:all;-webkit-user-select:all}
.note{font-size:13px;color:#8e8e93}
@media (prefers-color-scheme: dark){body{background:#000;color:#fff}main{background:#1c1c1e}}
</style>
</head>
<body><main><h1>${title}</h1>${body}</main></body>
</html>`;
