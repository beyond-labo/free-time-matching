import { InvalidAccessTokenError, SupabaseJwtVerifier, deriveSupabaseAuthConfiguration } from "./auth";
import { AppleOAuthGateway, HmacStatusTokenIssuer, hex } from "./apple";
import { ApnsNotificationAdapter } from "./apns";
import { supabaseFetch, SupabaseRequestError } from "./supabase";

export interface Bindings {
  SUPABASE_URL?: string;
  SUPABASE_PUBLISHABLE_KEY?: string;
  SUPABASE_SECRET_KEY?: string;
  ACCOUNT_DELETION_STATUS_SECRET?: string;
  APPLE_CLIENT_ID?: string;
  APPLE_TEAM_ID?: string;
  APPLE_KEY_ID?: string;
  APPLE_PRIVATE_KEY?: string;
  APNS_TEAM_ID?: string;
  APNS_KEY_ID?: string;
  APNS_PRIVATE_KEY?: string;
  APNS_TOPIC?: string;
  /** The host that serves only shared invite pages (`cloudflare.config.ts`); unset locally and in tests. */
  INVITE_HOST?: string;
}

const verifiers = new WeakMap<Bindings, SupabaseJwtVerifier>();
const senders = new WeakMap<Bindings, ApnsNotificationAdapter>();
const required = (value?: string) => {
  if (!value) throw new Error("Missing Worker binding.");
  return value;
};

interface DbRequest {
  method: string;
  path: string;
  token: string;
  admin: boolean;
  prefer: string;
  body: unknown;
}

async function database(env: Bindings, args: DbRequest, cron: boolean, deletingActor?: string) {
  const { admin, path, token, body, method, prefer } = args;
  const url = required(env.SUPABASE_URL);
  deriveSupabaseAuthConfiguration(url);
  const target = new URL(path, url);
  if (target.origin !== new URL(url).origin || target.pathname !== path.split("?")[0]) throw new Error();
  if (admin) {
    const allowed = cron
      ? /^\/rest\/v1\/rpc\/notification_delivery_(claim|finish)$/.test(target.pathname) && method === "POST"
      : !!deletingActor && (target.pathname === "/rest/v1/account_deletion_requests"
        || (method === "DELETE" && target.pathname === `/auth/v1/admin/users/${deletingActor}`));
    if (token || !allowed) throw new Error();
  } else if (cron || (!token && path !== "/rest/v1/rpc/get_account_deletion_status")) {
    throw new Error();
  }
  const apiKey = required(admin ? env.SUPABASE_SECRET_KEY : env.SUPABASE_PUBLISHABLE_KEY);
  const response = await supabaseFetch({ url, apiKey }, path, {
    method, headers: prefer ? { prefer } : {},
    body: body === null ? undefined : JSON.stringify(body),
  }, token || undefined);
  const text = await response.text();
  return text ? JSON.parse(text) : null;
}

// Buffer only bounded input, and only after the Rust router authenticates the caller.
async function readBody(request: Request) {
  const reader = request.body?.getReader();
  if (!reader) return "";
  const decoder = new TextDecoder();
  let bytes = 0, text = "";
  for (;;) {
    const { value, done } = await reader.read();
    if (done) return text + decoder.decode();
    bytes += value.byteLength;
    if (bytes > 131072) {
      await reader.cancel();
      return null;
    }
    text += decoder.decode(value, { stream: true });
  }
}

export function createIo(env: Bindings, request?: Request) {
  const isDeletion = request?.method === "POST" && new URL(request.url).pathname === "/v1/account-deletion-requests";
  let deletingActor: string | undefined;
  let issuer: HmacStatusTokenIssuer | undefined;
  let apple: AppleOAuthGateway | undefined;
  const oauth = () => apple ??= new AppleOAuthGateway({
    clientId: required(env.APPLE_CLIENT_ID), teamId: required(env.APPLE_TEAM_ID),
    privateKey: required(env.APPLE_PRIVATE_KEY), keyId: required(env.APPLE_KEY_ID),
  });

  return async (op: string, input: string) => {
    const args = JSON.parse(input);
    let value: unknown;
    try {
      if ((op.startsWith("apple_") || op.startsWith("deletion_")) && !deletingActor) throw new Error();
      switch (op) {
        case "verify": {
          let verifier = verifiers.get(env);
          if (!verifier) {
            verifier = new SupabaseJwtVerifier(deriveSupabaseAuthConfiguration(required(env.SUPABASE_URL)));
            verifiers.set(env, verifier);
          }
          const { id } = await verifier.verify(args);
          value = id;
          if (isDeletion) {
            issuer = new HmacStatusTokenIssuer(required(env.ACCOUNT_DELETION_STATUS_SECRET));
            required(env.SUPABASE_SECRET_KEY);
            required(env.SUPABASE_PUBLISHABLE_KEY);
            oauth();
            deletingActor = id;
          }
          break;
        }
        case "body":
          if (!request) throw new Error();
          value = await readBody(request);
          if (value === null) return JSON.stringify({ tooLarge: true });
          break;
        case "db": value = await database(env, args, !request, deletingActor); break;
        case "randomBytes": value = Array.from(crypto.getRandomValues(new Uint8Array(args))); break;
        case "sha256": value = hex(new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(args)))); break;
        case "apple_exchange": value = await oauth().exchange(args.code); break;
        case "apple_revoke": await oauth().revoke(args); break;
        case "deletion_reference": value = "DEL-" + crypto.randomUUID().replaceAll("-", "").slice(0, 16).toUpperCase(); break;
        case "deletion_token": {
          if (!issuer) throw new Error();
          const token = await issuer.issue(args.reference);
          value = { token, hash: await issuer.hash(token) };
          break;
        }
        case "apns": {
          if (request) throw new Error();
          let sender = senders.get(env);
          if (!sender) {
            sender = new ApnsNotificationAdapter({
              teamId: required(env.APNS_TEAM_ID), keyId: required(env.APNS_KEY_ID),
              privateKey: required(env.APNS_PRIVATE_KEY), topic: required(env.APNS_TOPIC),
            });
            senders.set(env, sender);
          }
          value = await sender.send(args);
          break;
        }
        default: throw new Error();
      }
      return JSON.stringify({ value: value ?? null });
    } catch (err) {
      if (err instanceof InvalidAccessTokenError) return JSON.stringify({ value: null });
      if (err instanceof SupabaseRequestError) {
        let payload = null;
        try { payload = JSON.parse(err.responseBody); } catch { /* Non-JSON upstream failure */ }
        return JSON.stringify({ dbError: err.status, value: payload });
      }
      throw new Error("Worker adapter failed.");
    }
  };
}
