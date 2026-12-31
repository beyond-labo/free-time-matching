import { afterEach, beforeAll, describe, expect, it, vi } from "vitest";
import { exportJWK, generateKeyPair, SignJWT } from "jose";
import worker from "../host/index";
import { createIo } from "../host/io";

const actor = "8e26166a-a14a-4933-a953-199798829ab5";
const url = "https://project.example";
const env = { SUPABASE_URL: url, SUPABASE_PUBLISHABLE_KEY: "sb_publishable_test", SUPABASE_SECRET_KEY: "sb_secret_test" };
const cron = { cron: "* * * * *" } as ScheduledController;
let token: string;
let jwks: string;

beforeAll(async () => {
  const pair = await generateKeyPair("ES256", { extractable: true });
  jwks = JSON.stringify({ keys: [{ ...await exportJWK(pair.publicKey), kid: "test", alg: "ES256" }] });
  token = await new SignJWT({ role: "authenticated", session_id: "example" })
    .setProtectedHeader({ kid: "test", alg: "ES256" }).setSubject(actor)
    .setIssuer(url + "/auth/v1").setAudience("authenticated").setExpirationTime("5m").sign(pair.privateKey);
});
afterEach(() => vi.unstubAllGlobals());

function upstream(responses: Response[]) {
  const calls: { url: string; init: RequestInit }[] = [];
  vi.stubGlobal("fetch", vi.fn(async (input: RequestInfo | URL, init: RequestInit = {}) => {
    const target = input instanceof Request ? input.url : String(input);
    if (target === url + "/auth/v1/.well-known/jwks.json") return new Response(jwks);
    calls.push({ url: target, init });
    return responses.shift() ?? new Response("unexpected", { status: 500 });
  }));
  return calls;
}
const invoke = (path: string, method = "GET", body?: string) =>
  worker.fetch(new Request("https://api.example/v1/" + path, { method, body, headers: { authorization: "Bearer " + token }}), { ...env });

describe("Rust Worker with real signed JWT and simulated network", () => {
  it.each(["me", "availability", "friendships", "hostings", "safety/blocks", "invitation-hints", "friend-availability", "profile-images/" + actor])("protects %s", async path => {
    const response = await worker.fetch(new Request("https://api.example/v1/" + path), {});
    expect(response.status).toBe(401);
    expect(response.headers.get("cache-control")).toBe("private, no-store");
  });
  it("forwards only the caller token and returns only the whitelisted profile", async () => {
    const calls = upstream([Response.json(true), Response.json([{ user_id: actor, nickname: "友達", preset_icon_key: "leaf.fill", secret: true }])]);
    const res = await invoke("me", "PUT", JSON.stringify({ nickname:" 友達 ", presetIconKey: "leaf.fill", userId: "wrong" }));
    expect(res.status).toBe(200);
    expect(await res.json()).toEqual({ userId: actor, profile: { nickname: "友達", presetIconKey: "leaf.fill" } });
    expect(calls).toHaveLength(2);
    for (const { init } of calls) {
      expect(new Headers(init.headers).get("apikey")).toBe(env.SUPABASE_PUBLISHABLE_KEY);
      expect(new Headers(init.headers).get("authorization")).toBe("Bearer " + token);
    }
    expect(JSON.parse(String(calls[1].init.body)).user_id).toBe(actor);
  });
  it("stores a new icon image and serves it under the caller token", async () => {
    const jpeg = "/9j/4AAEAQL/wAALCAFAAUABAREA";
    const key = "image:9e26166a-a14a-4933-a953-199798829ab5";
    const calls = upstream([
      Response.json(true), Response.json({ user_id: actor, nickname: "友達", preset_icon_key: key }), Response.json(jpeg),
    ]);
    const saved = await invoke("me", "PUT", JSON.stringify({ nickname: "友達", iconImage: jpeg }));
    expect(await saved.json()).toEqual({ userId: actor, profile: { nickname: "友達", presetIconKey: key } });
    const image = await invoke("profile-images/" + key.slice(6));
    expect(image.headers.get("cache-control")).toBe("private, no-store");
    expect(await image.json()).toEqual({ image: jpeg });
    expect(calls.map(call => call.url.split("/rpc/")[1])).toEqual(["is_account_active", "save_profile_image", "profile_image"]);
    for (const { init } of calls) expect(new Headers(init.headers).get("authorization")).toBe("Bearer " + token);
  });
  it("keeps the API private on credential and DB failures", async () => {
    const calls = upstream([Response.json({ message:"private" }, { status:500 })]);
    const res = await invoke("availability");
    expect(res.status).toBe(503);
    expect(res.headers.get("x-request-id")).toMatch(/^[0-9a-f-]{36}$/);
    expect(await res.text()).not.toContain("private");
    expect(calls).toHaveLength(1);
    const bad = await worker.fetch(new Request("https://example.com/v1/me", {headers:{ authorization:"Bearer bad" }}),env);
    expect(bad.status).toBe(401);
    const missing = await worker.fetch(new Request("https://example.com/v1/me", {headers:{ authorization:"Bearer bad" }}),{});
    expect(missing.status).toBe(503);
  });
  it("routes interval writes with the original operation ID and maps deletion errors", async () => {
    const calls = upstream([Response.json([]), Response.json({message:"account_deletion_in_progress"},{status:403})]);
    const body = JSON.stringify({ operationId: actor, start: "2026-12-13T09:00+0900", end: "2026-12-13T01:00Z" });
    expect((await invoke("availability/intervals:union","POST",body)).status).toBe(200);
    expect(JSON.parse(String(calls[0].init.body)).p_operation_id).toBe(actor);
    expect((await invoke("availability/intervals:subtract","POST",body)).status).toBe(403);
  });
  it("never duplicates a hint counter update", async () => {
    const calls = upstream([Response.json({ acknowledged:true, hints:[], secret:"hidden" })]);
    expect(await (await invoke("invitation-hints")).json()).toEqual({ acknowledged:true,hints:[] });
    expect(calls.map(call=>call.url)).toEqual([url+"/rest/v1/rpc/invitation_hints"]);
  });
  it("routes the free time visibility with its body", async () => {
    const calls = upstream([Response.json({ visible:false })]);
    const res = await invoke("friend-availability/visibility","PUT",JSON.stringify({ visible:false }));
    expect([res.status, await res.json()]).toEqual([200, { visible:false }]);
    expect(JSON.parse(String(calls[0].init.body))).toEqual({ p_visible:false });
    expect((await invoke("friend-availability/visibility","PUT","{}")).status).toBe(400);
    expect(calls).toHaveLength(1);
  });
  it("rejects invalid and oversized bodies without writes", async () => {
    const calls = upstream([]);
    expect((await invoke("hostings","POST","{")).status).toBe(400);
    expect((await invoke("safety/reports","POST","{")).status).toBe(400);
    expect((await invoke("me","PUT","x".repeat(131073))).status).toBe(413);
    expect(calls).toHaveLength(0);
  });
  it("does not give ordinary requests or cron deletion privileges", async () => {
    const calls = upstream([]);
    for (const request of [undefined, new Request("https://api.example/v1/me")]) {
      const io = createIo(env,request);
      await expect(io("db", JSON.stringify({admin:true,path:"/auth/v1/admin/users/"+actor,method:"DELETE"}))).rejects.toThrow();
      await expect(io("apple_exchange","{}")).rejects.toThrow();
    }
    expect(calls).toHaveLength(0);
  });
  it("allows deletion lookup without sending its opaque token as a Bearer", async () => {
    const calls = upstream([Response.json([])]);
    const response = await worker.fetch(new Request("https://api.example/v1/account-deletion-requests/DEL-1234567890ABCDEF",
      {headers:{authorization:"Deletion opaque"}}),env);
    expect(response.status).toBe(404);
    expect(new Headers(calls[0].init.headers).has("authorization")).toBe(false);
    expect(JSON.parse(String(calls[0].init.body)).p_status_token).toBe("opaque");
  });
  it("takes only scheduled notification leases, with service credentials", async () => {
    const calls = upstream([Response.json([])]);
    await worker.scheduled(cron,env);
    expect(calls).toHaveLength(0);
    await expect(worker.scheduled(cron,{ ...env, APNS_KEY_ID:"key" })).rejects.toThrow();
    await worker.scheduled(cron,{...env,APNS_TEAM_ID:"team",APNS_KEY_ID:"key",APNS_PRIVATE_KEY:"test",APNS_TOPIC:"topic"});
    expect(calls.map(call=>call.url)).toEqual([url+"/rest/v1/rpc/notification_delivery_claim"]);
    expect(new Headers(calls[0].init.headers).get("apikey")).toBe(env.SUPABASE_SECRET_KEY);
  });
  it("projects reports and hides the cause of unavailable contacts", async () => {
    upstream([Response.json({ reported:true, private:"secret" }), Response.json({message:"safety_unavailable"},{status:400})]);
    const report = JSON.stringify({userId:actor,operationId:actor,reason:"spam"});
    const accepted = await invoke("safety/reports","POST",report);
    expect(accepted.status).toBe(201);
    expect(await accepted.json()).toEqual({reported:true});
    expect((await invoke("safety/reports","POST",report)).status).toBe(404);
  });
  it("does not disclose personal data on a hint failure", async () => {
    const log = vi.spyOn(console,"info");
    try {
      upstream([Response.json({message:"account_deletion_in_progress", details:actor},{status:403})]);
      const res = await invoke("invitation-hints");
      expect(res.status).toBe(403);
      expect(await res.text()).not.toContain(actor);
      expect(log).not.toHaveBeenCalled();
    } finally { log.mockRestore(); }
  });
  it("rejects anonymous device registration and unknown cron triggers", async () => {
    const res = await worker.fetch(new Request("https://api.example/v1/notifications/device",{method:"PUT"}),env);
    expect(res.status).toBe(401);
    expect(res.headers.get("cache-control")).toBe("private, no-store");
    await expect(worker.scheduled({cron:"*/15 * * * *"} as ScheduledController,env)).rejects.toThrow("Unknown scheduled task");
  });
  it("prevents hard deletion of a different actor after successful authentication", async () => {
    const calls = upstream([]);
    const io = createIo({
      ...env, ACCOUNT_DELETION_STATUS_SECRET:"x".repeat(32), APPLE_CLIENT_ID:"client", APPLE_TEAM_ID:"team",
      APPLE_PRIVATE_KEY:"test", APPLE_KEY_ID:"key",
    }, new Request("https://example.com/v1/account-deletion-requests",{method:"POST"}));
    expect(JSON.parse(await io("verify",JSON.stringify(token))).value).toBe(actor);
    await expect(io("db",JSON.stringify({admin:true,method:"DELETE",path:"/auth/v1/admin/users/00000000-0000-4000-8000-000000000001"}))).rejects.toThrow();
    expect(calls).toHaveLength(0);
  });
  it("gives each concurrent request its own request payload", async () => {
    const calls = upstream([Response.json({enabled:true}),Response.json({enabled:true})]);
    const res = await Promise.all(["ab","cd"].map(part => invoke("notifications/device","PUT",
      JSON.stringify({token:part.repeat(32),enabled:true,environment:"sandbox"}))));
    expect(res.map(r=>r.status)).toEqual([200,200]);
    expect(calls.map(c=>JSON.parse(String(c.init.body)).p_token).sort()).toEqual(["ab".repeat(32),"cd".repeat(32)]);
  });
  it("treats a JWKS outage as a service failure without executing an RPC", async () => {
    const transport = vi.fn(async () => new Response("private upstream failure", { status: 503 }));
    vi.stubGlobal("fetch", transport);
    const result = await invoke("me");
    expect(result.status).toBe(503);
    expect(await result.text()).not.toContain("private upstream failure");
    expect(transport).toHaveBeenCalledTimes(1);
  });
  it("checks the receipt signing secret before consuming an Apple code", async () => {
    const calls = upstream([]);
    const result = await worker.fetch(new Request("https://example.com/v1/account-deletion-requests", {
      method: "POST",
      headers: { authorization: "Bearer " + token, "Idempotency-Key": "delete-request" },
      body: JSON.stringify({ appleAuthorizationCode: "one-time" }),
    }), { ...env, ACCOUNT_DELETION_STATUS_SECRET: "short" });
    expect(result.status).toBe(503);
    expect(calls).toHaveLength(0);
  });
  it("does not expose the removed scheduling API", async () => {
    expect((await invoke("automatic-scheduling/proposals")).status).toBe(404);
  });
});
