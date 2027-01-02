// Throwaway MCP server for checking Muse's custom connector (#98, stage 0).
// Returns made-up data only and touches no Aimano API or database.
// Stateless: clients, codes and tokens are HMAC-signed blobs, so no storage is needed.

const SCOPE = "plans:read";
const LEGACY_VERSIONS = ["2025-11-25", "2025-06-18", "2025-03-26"];
const MODERN_VERSION = "2026-07-28";
const SERVER = { name: "aimano-muse-probe", version: "0.1.0" };
// Callbacks seen in public field reports. Anything else is refused and logged.
const CALLBACKS = [
  "https://agent.meta.ai/api/hatch/oauth/callback",
  "https://muse.ai/api/hatch/oauth/callback",
];
const MANUAL_CLIENT_ID = "aimano-probe-manual";
const METADATA_HOSTS = /(^|\.)(muse\.ai|meta\.ai|meta\.com)$/;
const CORS = {
  "access-control-allow-origin": "*",
  "access-control-allow-headers": "authorization, content-type, accept, mcp-protocol-version, mcp-method, mcp-name, mcp-session-id",
  "access-control-allow-methods": "GET, POST, OPTIONS",
  "access-control-expose-headers": "www-authenticate",
};

const TOOLS = [
  {
    name: "get_sample_plans",
    title: "試験用の予定を見る",
    description: "接続確認のための作り物の予定を返す。実在の人や予定は含まない。読み取りだけで、何も変更しない。",
    inputSchema: { type: "object", properties: {}, additionalProperties: false },
    annotations: { readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: false },
  },
  {
    name: "get_connection_report",
    title: "つながり方を見る",
    description: "この接続で使われた登録方式、スコープ、MCP の版を返す。読み取りだけで、何も変更しない。",
    inputSchema: { type: "object", properties: {}, additionalProperties: false },
    annotations: { readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: false },
  },
];

const encoder = new TextEncoder();
const toBase64Url = (bytes) =>
  btoa(String.fromCharCode(...new Uint8Array(bytes))).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
const fromBase64Url = (text) =>
  Uint8Array.from(atob(text.replace(/-/g, "+").replace(/_/g, "/")), (c) => c.charCodeAt(0));
const now = () => Math.floor(Date.now() / 1000);

const key = (secret) =>
  crypto.subtle.importKey("raw", encoder.encode(secret), { name: "HMAC", hash: "SHA-256" }, false, ["sign", "verify"]);

const mac = async (env, text) => toBase64Url(await crypto.subtle.sign("HMAC", await key(env.SECRET), encoder.encode(text)));

async function seal(env, kind, data, ttl) {
  const body = toBase64Url(encoder.encode(JSON.stringify({ ...data, kind, exp: now() + ttl })));
  return `${body}.${await mac(env, body)}`;
}

async function open(env, kind, value) {
  try {
    const [body, signature] = String(value).split(".");
    const valid = await crypto.subtle.verify("HMAC", await key(env.SECRET), fromBase64Url(signature), encoder.encode(body));
    const data = valid && JSON.parse(new TextDecoder().decode(fromBase64Url(body)));
    return data && data.kind === kind && data.exp > now() ? data : undefined;
  } catch {
    return undefined;
  }
}

const json = (body, status = 200, headers = {}) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { "content-type": "application/json", "cache-control": "no-store", ...CORS, ...headers },
  });
const oauthError = (error, description, status = 400) => json({ error, error_description: description }, status);

// Never pass codes, tokens, state or header values here.
const log = (event, fields = {}) => console.log(JSON.stringify({ event, ...fields }));
const clip = (value) => (value == null ? undefined : String(value).slice(0, 200));

const allowedCallbacks = (env) => (env.TEST_CALLBACK ? [...CALLBACKS, env.TEST_CALLBACK] : CALLBACKS);

async function findClient(env, clientId) {
  if (clientId === MANUAL_CLIENT_ID) return { method: "manual", redirects: allowedCallbacks(env), auth: "none" };
  if (/^https:\/\//.test(clientId ?? "")) {
    const url = new URL(clientId);
    log("client.metadata", { host: url.hostname, path: clip(url.pathname) });
    if (!METADATA_HOSTS.test(url.hostname)) return undefined;
    const response = await fetch(url, { redirect: "error", signal: AbortSignal.timeout(5000) }).catch(() => undefined);
    const body = response?.ok ? await response.json().catch(() => undefined) : undefined;
    if (body?.client_id !== clientId || !Array.isArray(body.redirect_uris)) return undefined;
    return { method: "metadata-document", redirects: body.redirect_uris.filter((u) => allowedCallbacks(env).includes(u)), auth: "none" };
  }
  const client = await open(env, "client", clientId);
  return client && { method: "dynamic", redirects: client.redirects, auth: client.auth };
}

async function register(request, env) {
  const body = await request.json().catch(() => undefined);
  const redirects = Array.isArray(body?.redirect_uris) ? body.redirect_uris.map(String) : [];
  const auth = body?.token_endpoint_auth_method ?? "client_secret_basic";
  const accepted = redirects.length > 0 && redirects.every((u) => allowedCallbacks(env).includes(u));
  log("register", { accepted, redirects: redirects.slice(0, 5).map(clip), auth: clip(auth), name: clip(body?.client_name),
    grants: clip(body?.grant_types), scope: clip(body?.scope) });
  if (!accepted) return oauthError("invalid_redirect_uri", "This test server accepts Muse callbacks only.");
  if (!["none", "client_secret_basic", "client_secret_post"].includes(auth)) {
    return oauthError("invalid_client_metadata", "Unsupported token_endpoint_auth_method.");
  }
  const clientId = await seal(env, "client", { redirects, auth }, 30 * 86400);
  return json({
    client_id: clientId,
    client_id_issued_at: now(),
    ...(auth === "none" ? {} : { client_secret: await mac(env, `secret:${clientId}`), client_secret_expires_at: 0 }),
    redirect_uris: redirects,
    token_endpoint_auth_method: auth,
    grant_types: ["authorization_code", "refresh_token"],
    response_types: ["code"],
    scope: SCOPE,
    ...(body.client_name ? { client_name: String(body.client_name).slice(0, 100) } : {}),
  }, 201);
}

const page = (title, inner, status = 200) =>
  new Response(`<!doctype html><html lang="ja"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<meta name="robots" content="noindex"><title>${title}</title>
<style>body{font:17px/1.6 system-ui;max-width:30rem;margin:3rem auto;padding:0 1.25rem;color:#222;background:#fff}button{font:inherit;padding:.8rem 1.4rem;border-radius:.8rem;border:1px solid #777;background:#fff;color:#222;margin:.5rem .5rem 0 0}button[value=allow]{background:#222;color:#fff}</style>
<h1>${title}</h1>${inner}</html>`, {
    status,
    headers: { "content-type": "text/html; charset=utf-8", "cache-control": "no-store", "referrer-policy": "no-referrer",
      "x-frame-options": "DENY", "content-security-policy": "default-src 'none'; style-src 'unsafe-inline'; frame-ancestors 'none'" },
  });

async function authorize(request, env, origin) {
  if (request.method === "POST") {
    const form = await request.formData();
    const pending = await open(env, "consent", form.get("consent"));
    if (!pending) return page("やり直してください", "<p>時間が切れました。Muse からもう一度つないでください。</p>", 400);
    const target = new URL(pending.redirect);
    if (form.get("decision") === "allow") {
      const { kind, exp, state, ...grant } = pending;
      target.searchParams.set("code", await seal(env, "code", grant, 120));
    } else {
      target.searchParams.set("error", "access_denied");
    }
    if (pending.state) target.searchParams.set("state", pending.state);
    target.searchParams.set("iss", origin);
    log("consent", { allowed: form.get("decision") === "allow", callback: target.origin + target.pathname });
    return new Response(null, { status: 303, headers: { location: target.href, "cache-control": "no-store" } });
  }
  const q = new URL(request.url).searchParams;
  const client = await findClient(env, q.get("client_id"));
  const redirect = q.get("redirect_uri") ?? (client?.redirects.length === 1 ? client.redirects[0] : undefined);
  log("authorize", { client: client?.method ?? "unknown", callback: clip(redirect), scope: clip(q.get("scope")),
    resource: clip(q.get("resource")), pkce: clip(q.get("code_challenge_method")), responseType: clip(q.get("response_type")) });
  if (!client || !client.redirects.includes(redirect)) {
    return page("つなげません", "<p>この試験用サーバーは、Muse からの接続だけを受け付けます。</p>", 400);
  }
  const resource = q.get("resource");
  const wrongResource = resource && ![origin, `${origin}/`, `${origin}/mcp`].includes(resource);
  if (q.get("response_type") !== "code" || q.get("code_challenge_method") !== "S256" || !q.get("code_challenge") || wrongResource) {
    const target = new URL(redirect);
    target.searchParams.set("error", wrongResource ? "invalid_target" : "invalid_request");
    if (q.get("state")) target.searchParams.set("state", q.get("state"));
    target.searchParams.set("iss", origin);
    return new Response(null, { status: 302, headers: { location: target.href } });
  }
  const consent = await seal(env, "consent", {
    client: q.get("client_id"), method: client.method, redirect, challenge: q.get("code_challenge"),
    state: q.get("state") ?? undefined, resourceSent: Boolean(resource), requestedScope: clip(q.get("scope")) ?? "",
  }, 600);
  return page("アイマノ（接続テスト）", `<p>Muse がこの試験用サーバーにつなごうとしています。</p>
<p>渡るのは<strong>作り物の予定だけ</strong>です。アイマノのアカウント、予定、友達の情報は含まれません。</p>
<form method="post" action="/authorize"><input type="hidden" name="consent" value="${consent}">
<button name="decision" value="allow">許可する</button><button name="decision" value="deny">許可しない</button></form>`);
}

async function token(request, env) {
  const form = await request.formData().catch(() => new FormData());
  let clientId = form.get("client_id");
  let secret = form.get("client_secret");
  const basic = /^Basic (.+)$/i.exec(request.headers.get("authorization") ?? "");
  if (basic) {
    try {
      const [id, ...rest] = atob(basic[1]).split(":");
      clientId = decodeURIComponent(id);
      secret = decodeURIComponent(rest.join(":"));
    } catch { /* falls through to invalid_client */ }
  }
  const grantType = form.get("grant_type");
  const fail = (error, reason) => {
    log("token", { ok: false, grantType: clip(grantType), reason });
    return oauthError(error, reason, error === "invalid_client" ? 401 : 400);
  };
  const client = await findClient(env, clientId);
  if (!client) return fail("invalid_client", "unknown client");
  if (client.auth !== "none" && secret !== (await mac(env, `secret:${clientId}`))) return fail("invalid_client", "bad client secret");

  let grant;
  if (grantType === "authorization_code") {
    grant = await open(env, "code", form.get("code"));
    if (!grant || grant.client !== clientId) return fail("invalid_grant", "invalid or expired code");
    if (form.get("redirect_uri") && form.get("redirect_uri") !== grant.redirect) return fail("invalid_grant", "redirect_uri mismatch");
    const verifier = form.get("code_verifier") ?? "";
    if (toBase64Url(await crypto.subtle.digest("SHA-256", encoder.encode(verifier))) !== grant.challenge) {
      return fail("invalid_grant", "PKCE mismatch");
    }
  } else if (grantType === "refresh_token") {
    grant = await open(env, "refresh", form.get("refresh_token"));
    if (!grant || grant.client !== clientId) return fail("invalid_grant", "invalid or expired refresh token");
  } else {
    return fail("unsupported_grant_type", "unsupported grant type");
  }
  const claims = { client: clientId, method: grant.method, auth: client.auth, resourceSent: grant.resourceSent,
    requestedScope: grant.requestedScope, refreshed: grantType === "refresh_token" };
  log("token", { ok: true, grantType, client: client.method, auth: client.auth });
  return json({
    access_token: await seal(env, "access", claims, 3600), token_type: "Bearer", expires_in: 3600, scope: SCOPE,
    refresh_token: await seal(env, "refresh", claims, 14 * 86400),
  });
}

function callTool(name, access, version, request) {
  if (name === "get_sample_plans") {
    return { plans: [
      { id: "sample-1", title: "ボードゲーム（見本）", start: "2027-02-06T14:00:00+09:00", end: "2027-02-06T17:00:00+09:00", mode: "会う", with: "友達1人" },
      { id: "sample-2", title: "オンラインでゲーム（見本）", start: "2027-02-10T21:00:00+09:00", end: "2027-02-10T22:30:00+09:00", mode: "オンライン", with: "友達1人" },
    ], note: "接続確認のための作り物です。" };
  }
  if (name === "get_connection_report") {
    return { registration: access.method, tokenAuth: access.auth, resourceParameterSent: access.resourceSent,
      requestedScope: access.requestedScope, refreshed: access.refreshed, protocolVersion: version ?? "未送信",
      userAgent: clip(request.headers.get("user-agent")) ?? "未送信" };
  }
  return undefined;
}

async function mcp(request, env, origin) {
  const bearer = /^Bearer (.+)$/i.exec(request.headers.get("authorization") ?? "");
  const access = bearer && (await open(env, "access", bearer[1]));
  const userAgent = clip(request.headers.get("user-agent"));
  if (!access) {
    log("mcp.unauthorized", { http: request.method, tokenSent: Boolean(bearer), userAgent });
    return json({ error: "invalid_token" }, 401, {
      "www-authenticate": `Bearer ${bearer ? 'error="invalid_token", ' : ""}resource_metadata="${origin}/.well-known/oauth-protected-resource/mcp", scope="${SCOPE}"`,
    });
  }
  if (request.method !== "POST") return json({ error: "method_not_allowed" }, 405, { allow: "POST" });

  const message = await request.json().catch(() => undefined);
  const { id, method, params } = message ?? {};
  const version = params?._meta?.["io.modelcontextprotocol/protocolVersion"] ?? request.headers.get("mcp-protocol-version")
    ?? (method === "initialize" ? params?.protocolVersion : undefined);
  const modern = version === MODERN_VERSION && method !== "initialize";
  log("mcp", { method: clip(method), tool: clip(params?.name), version: clip(version), userAgent });

  const error = (code, text, status = 200, data) =>
    json({ jsonrpc: "2.0", id: id ?? null, error: { code, message: text, ...(data ? { data } : {}) } }, status);
  if (!message || Array.isArray(message) || message.jsonrpc !== "2.0" || typeof method !== "string") return error(-32600, "Invalid Request", 400);
  if (id === undefined) return new Response(null, { status: 202, headers: CORS });
  if (method !== "initialize" && version && version !== MODERN_VERSION && !LEGACY_VERSIONS.includes(version)) {
    return error(-32022, "Unsupported protocol version", 400, { supported: [MODERN_VERSION, ...LEGACY_VERSIONS], requested: clip(version) });
  }
  const result = (value, cacheable = false) => json({ jsonrpc: "2.0", id, result: {
    ...value,
    ...(modern ? { resultType: "complete", _meta: { "io.modelcontextprotocol/serverInfo": SERVER } } : {}),
    ...(modern && cacheable ? { ttlMs: 0, cacheScope: "private" } : {}),
  } });

  switch (method) {
    case "initialize":
      return result({ protocolVersion: LEGACY_VERSIONS.includes(params?.protocolVersion) ? params.protocolVersion : LEGACY_VERSIONS[0],
        capabilities: { tools: {} }, serverInfo: SERVER });
    case "server/discover":
      return result({ supportedVersions: [MODERN_VERSION, ...LEGACY_VERSIONS], capabilities: { tools: {} }, serverInfo: SERVER }, true);
    case "ping":
      return result({});
    case "tools/list":
      return result({ tools: TOOLS }, true);
    case "tools/call": {
      const output = callTool(params?.name, access, version, request);
      if (!output) return error(-32602, "Unknown tool");
      return result({ content: [{ type: "text", text: JSON.stringify(output) }], structuredContent: output, isError: false });
    }
    default:
      return error(-32601, "Method not found", modern ? 404 : 200);
  }
}

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    const origin = url.origin;
    if (!env.SECRET) return json({ error: "not_configured" }, 503);
    if (request.method === "OPTIONS") return new Response(null, { status: 204, headers: CORS });
    const route = `${request.method} ${url.pathname}`;
    switch (route) {
      case "GET /":
        return page("アイマノ（接続テスト）", "<p>Muse との接続を確かめるための試験用サーバーです。実際の予定や利用者の情報は扱いません。</p>");
      case "GET /.well-known/oauth-protected-resource":
      case "GET /.well-known/oauth-protected-resource/mcp":
        log("metadata.resource");
        return json({ resource: `${origin}/mcp`, authorization_servers: [origin], scopes_supported: [SCOPE],
          bearer_methods_supported: ["header"], resource_name: "アイマノ（接続テスト）" });
      case "GET /.well-known/oauth-authorization-server":
      case "GET /.well-known/openid-configuration":
        log("metadata.server", { path: url.pathname });
        return json({
          issuer: origin, authorization_endpoint: `${origin}/authorize`, token_endpoint: `${origin}/token`,
          registration_endpoint: `${origin}/register`, scopes_supported: [SCOPE], response_types_supported: ["code"],
          grant_types_supported: ["authorization_code", "refresh_token"], code_challenge_methods_supported: ["S256"],
          token_endpoint_auth_methods_supported: ["none", "client_secret_basic", "client_secret_post"],
          client_id_metadata_document_supported: true, authorization_response_iss_parameter_supported: true,
        });
      case "POST /register": return register(request, env);
      case "GET /authorize": case "POST /authorize": return authorize(request, env, origin);
      case "POST /token": return token(request, env);
      case "POST /mcp": case "GET /mcp": case "DELETE /mcp": return mcp(request, env, origin);
      default:
        log("not_found", { http: request.method, path: clip(url.pathname) });
        return json({ error: "not_found" }, 404);
    }
  },
};
