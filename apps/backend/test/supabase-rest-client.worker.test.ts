import { afterEach, describe, expect, it, vi } from "vitest";
import { supabaseFetch } from "../host/supabase";

afterEach(() => vi.unstubAllGlobals());
describe("Supabase authentication headers", () => {
  it("rejects redirects without forwarding Supabase credentials", async () => {
    const transport = vi.fn(async (url: string, init: RequestInit) => {
      // Construct the request in workerd so unsupported redirect modes fail here.
      const request = new Request(url, init);
      expect(request.redirect).toBe("manual");
      return Response.redirect("https://other.example/", 307);
    });
    vi.stubGlobal("fetch", transport);
    await expect(supabaseFetch(
      { url: "https://db.example", apiKey: "sb_publishable_test-only" },
      "/rest/v1/rpc/example", { method: "POST", body: "{}" }, "user-access-jwt",
    )).rejects.toMatchObject({ status: 307 });
    expect(transport).toHaveBeenCalledTimes(1);
  });
  it("uses secret keys only as apikey for notification delivery RPCs", async () => {
    const calls: Headers[] = [];
    vi.stubGlobal("fetch", vi.fn(async (url: string, init: RequestInit) => {
      calls.push(new Headers(init.headers));
      return new Response(JSON.stringify([]));
    }));
    await supabaseFetch({url:"https://db.example", apiKey:"sb_secret_test-only"}, "/rest/v1/rpc/notification_delivery_claim", {method:"POST"});
    expect(calls).toHaveLength(1);
    for (const headers of calls) {
      expect(headers.get("apikey")).toBe("sb_secret_test-only");
      expect(headers.has("authorization")).toBe(false);
    }
  });
  it("preserves the actual user JWT with publishable keys", async () => {
    let headers = new Headers();
    vi.stubGlobal("fetch", vi.fn(async (_url: string, init: RequestInit) => {
      headers = new Headers(init.headers); return new Response("{}");
    }));
    await supabaseFetch({ url: "https://db.example", apiKey: "sb_publishable_test-only" }, "/rest/v1/rpc/example", { method: "POST", body: "{}" }, "user-access-jwt");
    expect(headers.get("apikey")).toBe("sb_publishable_test-only");
    expect(headers.get("authorization")).toBe("Bearer user-access-jwt");
  });
  it("keeps legacy service-role JWTs compatible", async () => {
    let headers = new Headers();
    vi.stubGlobal("fetch", vi.fn(async (_url: string, init: RequestInit) => {
      headers = new Headers(init.headers); return new Response("{}");
    }));
    await supabaseFetch({ url: "https://db.example", apiKey: "eyJ.legacy-jwt.signature" }, "/rest/v1/rpc/example", { method: "POST" });
    expect(headers.get("authorization")).toBe("Bearer eyJ.legacy-jwt.signature");
  });
});
