import { exports } from "cloudflare:workers";
import { describe, expect, it } from "vitest";
import { createApp } from "../src/Composition/createApp";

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
  const app = createApp({ INVITE_HOST: "invite.example.com" });
  const fetchFrom = (url: string) => app.fetch(new Request(url));

  it("serves invite pages only on the invite host", async () => {
    expect((await fetchFrom("https://invite.example.com/i/HIMA-4PGK-Z8KY-B7YL-GHLU")).status).toBe(200);
    expect((await fetchFrom("https://api.example.com/i/HIMA-4PGK-Z8KY-B7YL-GHLU")).status).toBe(404);
  });

  it("keeps the API off the invite host", async () => {
    expect((await fetchFrom("https://invite.example.com/healthz")).status).toBe(404);
    expect((await fetchFrom("https://invite.example.com/v1/friendships")).status).toBe(404);
    expect((await fetchFrom("https://api.example.com/healthz")).status).toBe(200);
  });

  it("serves the apple-app-site-association for /i/* only on the invite host", async () => {
    const response = await fetchFrom("https://invite.example.com/.well-known/apple-app-site-association");
    expect(response.status).toBe(200);
    expect(response.headers.get("content-type")).toContain("application/json");
    expect(await response.json()).toEqual({
      applinks: { details: [{ appIDs: ["3AR6NX434Z.com.beyond-labo.aimano"], components: [{ "/": "/i/*" }] }] },
    });
    expect((await fetchFrom("https://api.example.com/.well-known/apple-app-site-association")).status).toBe(404);
  });
});
