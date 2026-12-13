import { exports } from "cloudflare:workers";
import { describe, expect, it } from "vitest";

const fetchPage = (path: string) => exports.default.fetch(new Request(`https://example.com${path}`));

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
