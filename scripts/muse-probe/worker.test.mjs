import assert from "node:assert/strict";
import { createHash, randomBytes } from "node:crypto";
import { test } from "node:test";
import worker from "./worker.mjs";

const origin = "https://probe.example";
const callback = "https://agent.meta.ai/api/hatch/oauth/callback";
const env = { SECRET: "test-secret" };
console.log = () => {};
const call = (path, init) => worker.fetch(new Request(origin + path, { redirect: "manual", ...init }), env);
const form = (data) => ({ method: "POST", body: new URLSearchParams(data) });
const register = (body) => call("/register", { method: "POST", body: JSON.stringify(body) });

async function signIn(auth = "none", { resource = `${origin}/mcp`, decision = "allow", redirect = callback } = {}) {
  const client = await (await register({ redirect_uris: [callback], token_endpoint_auth_method: auth })).json();
  const verifier = randomBytes(32).toString("base64url");
  const query = new URLSearchParams({ client_id: client.client_id, redirect_uri: redirect, response_type: "code", state: "s&1",
    code_challenge: createHash("sha256").update(verifier).digest("base64url"), code_challenge_method: "S256", resource });
  const shown = await call(`/authorize?${query}`);
  if (shown.status !== 200) return { client, shown };
  const consent = /name="consent" value="([^"]+)"/.exec(await shown.text())[1];
  const back = new URL((await call("/authorize", form({ consent, decision }))).headers.get("location"));
  return { client, verifier, back, code: back.searchParams.get("code") };
}
const exchange = ({ client, verifier, code }, extra = {}) => call("/token", form({
  grant_type: "authorization_code", client_id: client.client_id, code, code_verifier: verifier, redirect_uri: callback,
  ...(client.client_secret ? { client_secret: client.client_secret } : {}), ...extra }));
const rpc = (token, message, headers = {}) => call("/mcp", { method: "POST",
  headers: { ...(token ? { authorization: `Bearer ${token}` } : {}), ...headers }, body: JSON.stringify({ jsonrpc: "2.0", id: 1, ...message }) });

test("token なしは 401 と metadata の場所を返す", async () => {
  const response = await rpc(undefined, { method: "tools/list" });
  assert.equal(response.status, 401);
  assert.match(response.headers.get("www-authenticate"), /resource_metadata="https:\/\/probe\.example\/\.well-known\/oauth-protected-resource\/mcp"/);
});

test("Muse 以外のコールバックは登録も認可もしない", async () => {
  for (const uri of ["https://evil.example/cb", `${callback}/x`, `${callback}?a=1`, "http://agent.meta.ai/api/hatch/oauth/callback"]) {
    assert.equal((await register({ redirect_uris: [uri] })).status, 400, uri);
  }
  const { shown } = await signIn("none", { redirect: "https://evil.example/cb" });
  assert.equal(shown.status, 400);
  assert.equal(shown.headers.get("location"), null);
});

for (const auth of ["none", "client_secret_post"]) {
  test(`登録から読み取りまで通る (${auth})`, async () => {
    const flow = await signIn(auth);
    assert.equal(flow.back.searchParams.get("state"), "s&1");
    assert.equal(flow.back.searchParams.get("iss"), origin);
    const tokens = await (await exchange(flow)).json();
    const report = await (await rpc(tokens.access_token, { method: "tools/call", params: { name: "get_connection_report" } })).json();
    assert.equal(report.result.structuredContent.registration, "dynamic");
    assert.equal(report.result.structuredContent.resourceParameterSent, true);
    const again = await call("/token", form({ grant_type: "refresh_token", refresh_token: tokens.refresh_token, client_id: flow.client.client_id,
      ...(flow.client.client_secret ? { client_secret: flow.client.client_secret } : {}) }));
    assert.equal(again.status, 200);
  });
}

test("断ると code を出さない", async () => {
  const { back, code } = await signIn("none", { decision: "deny" });
  assert.equal(code, null);
  assert.equal(back.searchParams.get("error"), "access_denied");
});

test("違う verifier、secret、改変した token、種類の違う token を拒む", async () => {
  assert.equal((await exchange(await signIn(), { code_verifier: "wrong" })).status, 400);
  assert.equal((await exchange(await signIn("client_secret_post"), { client_secret: "wrong" })).status, 401);
  const tokens = await (await exchange(await signIn())).json();
  for (const bad of [`x${tokens.access_token}`, tokens.refresh_token]) assert.equal((await rpc(bad, { method: "tools/list" })).status, 401);
});

test("2026-07-28 と以前の版の両方に答える", async () => {
  const { access_token: token } = await (await exchange(await signIn())).json();
  const init = await (await rpc(token, { method: "initialize", params: { protocolVersion: "2025-06-18", capabilities: {}, clientInfo: {} } })).json();
  assert.equal(init.result.protocolVersion, "2025-06-18");
  const modern = { _meta: { "io.modelcontextprotocol/protocolVersion": "2026-07-28" } };
  const list = await (await rpc(token, { method: "tools/list", params: modern })).json();
  assert.equal(list.result.resultType, "complete");
  assert.equal(list.result.tools.every((t) => t.annotations.readOnlyHint), true);
  const unknown = await rpc(token, { method: "tools/list" }, { "mcp-protocol-version": "1999-01-01" });
  assert.equal((await unknown.json()).error.code, -32022);
});
