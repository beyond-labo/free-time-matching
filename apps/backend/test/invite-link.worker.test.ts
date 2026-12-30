import { exports } from "cloudflare:workers";
import { describe, expect, it } from "vitest";
import { handleInviteRequest, iosInstallURLs } from "../host/invite";

const fetchPage = (path: string, userAgent?: string) =>
  exports.default.fetch(new Request(`https://example.com${path}`, userAgent ? { headers: { "User-Agent": userAgent } } : {}));

describe("GET /i/:code", () => {
  it("hands a valid code to the app without resolving it", async () => {
    const response = await fetchPage("/i/hima-4pgk-z8ky-b7yl-ghlu");
    const html = await response.text();

    expect(response.status).toBe(200);
    expect(response.headers.get("content-type")).toContain("text/html");
    expect(response.headers.get("cache-control")).toBe("no-store");
    expect(response.headers.get("x-robots-tag")).toBe("noindex");
    expect(html).toContain('href="aimano://invite?code=HIMA-4PGK-Z8KY-B7YL-GHLU"');
    expect(html).toContain("HIMA-4PGK-Z8KY-B7YL-GHLU");
  });

  it("opens the Android app, or its Play Store page, from Android Chrome", async () => {
    const response = await fetchPage(
      "/i/HIMA-4PGK-Z8KY-B7YL-GHLU",
      "Mozilla/5.0 (Linux; Android 16; Pixel 9) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0 Mobile Safari/537.36",
    );
    const html = await response.text();

    expect(response.status).toBe(200);
    expect(response.headers.get("vary")).toBe("User-Agent");
    expect(html).toContain(
      'href="intent://invite?code=HIMA-4PGK-Z8KY-B7YL-GHLU#Intent;scheme=aimano;package=com.beyondlabo.aimano;end"',
    );
  });

  it.each([
    "/i/HIMA-4PGK",
    "/i/%3Cscript%3Ealert(1)%3C%2Fscript%3E",
    "/i/HIMA-0000-0000-0000-0000",
    "/i/%E0%A4%A",
  ])("rejects %s without echoing it", async (path) => {
    const response = await fetchPage(path);
    const html = await response.text();

    expect(response.status).toBe(404);
    expect(html).not.toContain("aimano://");
    expect(html).not.toContain("<script>");
  });
});

describe("invite host", () => {
  const inviteHost = "invite.example.com";
  const route = (url: string) => handleInviteRequest(new Request(url), inviteHost);

  it("serves invite pages only on the invite host", () => {
    expect(route("https://invite.example.com/i/HIMA-4PGK-Z8KY-B7YL-GHLU")?.status).toBe(200);
    expect(route("https://api.example.com/i/HIMA-4PGK-Z8KY-B7YL-GHLU")?.status).toBe(404);
  });

  it("keeps the API off the invite host and leaves API requests to the router", () => {
    expect(route("https://invite.example.com/healthz")?.status).toBe(404);
    expect(route("https://invite.example.com/v1/friendships")?.status).toBe(404);
    expect(route("https://api.example.com/healthz")).toBeUndefined();
    expect(route("https://api.example.com/v1/friendships")).toBeUndefined();
  });

  it("serves the apple-app-site-association for /i/* only on the invite host", async () => {
    const response = route("https://invite.example.com/.well-known/apple-app-site-association")!;
    expect(response.status).toBe(200);
    expect(response.headers.get("content-type")).toContain("application/json");
    expect(await response.json()).toEqual({
      applinks: { details: [{ appIDs: ["3AR6NX434Z.com.beyond-labo.aimano"], components: [{ "/": "/i/*" }] }] },
    });
    expect(route("https://api.example.com/.well-known/apple-app-site-association")?.status).toBe(404);
  });

  it("serves both from one host when no invite host is configured", () => {
    expect(handleInviteRequest(new Request("https://example.com/i/HIMA-4PGK-Z8KY-B7YL-GHLU"), undefined)?.status).toBe(200);
    expect(handleInviteRequest(new Request("https://example.com/healthz"), undefined)).toBeUndefined();
  });
});

describe("install step", () => {
  const inviteHost = "invite.example.com";
  const installURL = "https://testflight.apple.com/join/AbCd1234";
  const iPhone = "Mozilla/5.0 (iPhone; CPU iPhone OS 26_0 like Mac OS X) AppleWebKit/605.1.15 Version/26.0 Mobile/15E148 Safari/604.1";
  const page = async (userAgent: string, installURLs: Record<string, string>) =>
    (await handleInviteRequest(
      new Request(`https://${inviteHost}/i/HIMA-4PGK-Z8KY-B7YL-GHLU`, { headers: { "User-Agent": userAgent } }),
      inviteHost,
      installURLs,
    )!.text());

  it("tells an iPhone without the app where to get it", async () => {
    const html = await page(iPhone, { [inviteHost]: installURL });
    expect(html).toContain(`href="${installURL}"`);
    expect(html).toContain("招待リンクをもう一度開く");
  });

  it("shows nothing on Android or without a link for this host", async () => {
    expect(await page("Mozilla/5.0 (Linux; Android 16; Pixel 9)", { [inviteHost]: installURL })).not.toContain(installURL);
    expect(await page(iPhone, {})).not.toContain("アプリをまだ持っていないとき");
    expect(await page(iPhone, { "other.example.com": installURL })).not.toContain(installURL);
  });

  it("only links to Apple", () => {
    for (const url of Object.values(iosInstallURLs)) {
      expect(url).toMatch(/^https:\/\/(?:testflight|apps)\.apple\.com\/[A-Za-z0-9/._-]+$/);
    }
  });
});
