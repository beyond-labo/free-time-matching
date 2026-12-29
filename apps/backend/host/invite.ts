/**
 * Shared invite links (`https://<invite host>/i/<code>`): the public landing page, the universal-link association
 * file, and the split between the invite host and the API host.
 *
 * The page never resolves the code: who owns it, and whether it is still valid, stays private (ios-friendship 2.3).
 * It only hands the code to the app, or shows it for manual entry.
 */

/** The custom URL scheme registered by the iOS app (`Config/Himatch-Info.plist`) and the Android app (`AndroidManifest.xml`). */
export const inviteAppScheme = "aimano";
/** The iOS app as `<Team ID>.<bundle ID>` (`apps/ios/Himatch.xcodeproj`). */
export const iosAppID = "3AR6NX434Z.com.beyond-labo.aimano";
/** The Android application ID (`apps/android/app/build.gradle.kts`). */
export const androidPackageName = "com.beyondlabo.aimano";

/**
 * Where an iPhone without the app gets it, per invite host: a TestFlight public link now, the App Store page after
 * release. A host without an entry shows no install step. Only `https://` Apple URLs without quotes belong here.
 */
export const iosInstallURLs: Readonly<Record<string, string>> = {
  // "invite-staging.beyond-labo.com": "https://testflight.apple.com/join/<code>" (#40 で公開リンクを発行したら入れる)
};

export const appleAppSiteAssociationPath = "/.well-known/apple-app-site-association";
const invitePagePrefix = "/i/";
const inviteCodePattern = /^HIMA(?:-[ABCDEFGHJKLMNPQRSTUVWXYZ23456789]{4}){4}$/;

const isInvitePath = (path: string): boolean =>
  path.startsWith(invitePagePrefix) || path === appleAppSiteAssociationPath;

/**
 * Serves the invite paths, or refuses a path on the wrong host. Returns `undefined` for an API request that the
 * Wasm router should handle.
 *
 * With `inviteHost` set (deployed Workers), the invite host serves only the invite paths and the API host never
 * serves them. Without it (local development and tests), both are served from one host.
 */
export const handleInviteRequest = (
  request: Request,
  inviteHost: string | undefined,
  installURLs: Readonly<Record<string, string>> = iosInstallURLs,
): Response | undefined => {
  const url = new URL(request.url);
  const invitePath = isInvitePath(url.pathname);
  if (inviteHost && (url.hostname === inviteHost) !== invitePath) return notFound();
  if (!invitePath) return undefined;
  if (request.method !== "GET" && request.method !== "HEAD") {
    return new Response(null, { status: 405, headers: { Allow: "GET, HEAD" } });
  }
  return url.pathname === appleAppSiteAssociationPath
    ? appleAppSiteAssociation()
    : inviteLinkPage(
      url.pathname.slice(invitePagePrefix.length),
      request.headers.get("User-Agent"),
      installURLs[url.hostname],
    );
};

/**
 * Lets iOS open `/i/<code>` links directly in the app (universal links, Associated Domains
 * `applinks:<invite host>`). Without the app, the link stays on the page.
 */
export const appleAppSiteAssociation = (): Response =>
  Response.json(
    { applinks: { details: [{ appIDs: [iosAppID], components: [{ "/": "/i/*" }] }] } },
    { headers: { "Cache-Control": "public, max-age=3600" } },
  );

/**
 * The link behind "アプリで開く".
 * Android Chrome gets an intent URL: it opens the app, or its Play Store page when the app is missing.
 * Everything else (iOS Safari) gets the custom scheme.
 */
export const inviteAppURL = (code: string, userAgent: string | null): string =>
  /Android/i.test(userAgent ?? "")
    ? `intent://invite?code=${code}#Intent;scheme=${inviteAppScheme};package=${androidPackageName};end`
    : `${inviteAppScheme}://invite?code=${code}`;

const pageHeaders = {
  "Cache-Control": "no-store",
  "Content-Security-Policy":
    "default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'",
  "Content-Type": "text/html; charset=UTF-8",
  "Referrer-Policy": "no-referrer",
  "Vary": "User-Agent",
  "X-Robots-Tag": "noindex",
};

const decode = (value: string): string => {
  try {
    return decodeURIComponent(value);
  } catch {
    return "";
  }
};

/** Shown only on iPhone, where the custom scheme does nothing without the app. */
const installStep = (userAgent: string | null, installURL: string | undefined): string =>
  installURL && /iPhone/i.test(userAgent ?? "")
    ? `
<p class="label">アプリをまだ持っていないとき</p>
<ol>
<li><a href="${installURL}">アイマノを入手する</a></li>
<li>入手できたら、招待リンクをもう一度開く（コードが入力された状態で始まります）</li>
</ol>`
    : "";

export const inviteLinkPage = (rawCode: string, userAgent: string | null, installURL?: string): Response => {
  const code = decode(rawCode).trim().toUpperCase();
  if (!inviteCodePattern.test(code)) {
    return new Response(page(
      "招待リンクを読み取れません",
      "<p>リンクが途中で切れているかもしれません。送ってくれた人に、もう一度送ってもらってください。</p>",
    ), { status: 404, headers: pageHeaders });
  }
  // `code` only contains [A-Z0-9-] here, so it is safe in HTML and in the URL.
  const appURL = inviteAppURL(code, userAgent);
  return new Response(page(
    "アイマノで友達になろう",
    `<p>アプリで開くと、招待コードが入力された状態で始まります。</p>
<a class="button" href="${appURL}">アプリで開く</a>${installStep(userAgent, installURL)}
<p class="label">招待コード</p>
<p class="code">${code}</p>
<p class="note">開けないときは、アプリの「コードを受け取った」にこのコードを入力してください。</p>`,
  ), { status: 200, headers: pageHeaders });
};

/** Same as the Wasm router's 404 (no body). */
const notFound = (): Response => new Response(null, { status: 404 });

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
ol{margin:4px 0 0;padding-left:20px}
ol a{color:#5e55f2;font-weight:600}
@media (prefers-color-scheme: dark){body{background:#000;color:#fff}main{background:#1c1c1e}ol a{color:#a9a4ff}}
</style>
</head>
<body><main><h1>${title}</h1>${body}</main></body>
</html>`;
