import { initSync, handle, scheduled } from "../generated/backend.js";
import module from "../generated/backend_bg.wasm";
import { handleInviteRequest } from "./invite";
import { createIo, type Bindings } from "./io";

initSync({ module });

const unavailable = () => Response.json({
  error: { code: "service_unavailable", message: "一時的に処理できません。時間をおいて再試行してください。" },
}, { status: 503 });

export default {
  async fetch(request: Request, env: Bindings): Promise<Response> {
    const invite = handleInviteRequest(request, env.INVITE_HOST);
    if (invite) return request.method === "HEAD" ? new Response(null, invite) : invite;
    const path = new URL(request.url).pathname;
    const start = performance.now();
    let response: Response;
    try {
      const result = await handle(JSON.stringify({
        method: request.method, path, now: Date.now(),
        authorization: request.headers.get("authorization") ?? "",
        idempotency_key: request.headers.get("idempotency-key") ?? "",
      }), createIo(env, request));
      const [status, body] = JSON.parse(result);
      response = body === null ? new Response(null, { status }) : Response.json(body, { status });
    } catch {
      response = unavailable();
    }
    if (path.startsWith("/v1/")) response.headers.set("Cache-Control", "private, no-store");
    if (/^\/v1\/availability(?:\/|$)/.test(path)) {
      const requestId = crypto.randomUUID();
      response.headers.set("X-Request-ID", requestId);
      console.info(JSON.stringify({
        event: "availability_request", requestId, method: request.method,
        status: response.status, durationMs: Math.round(performance.now() - start),
      }));
    }
    return request.method === "HEAD" ? new Response(null, response) : response;
  },
  async scheduled(controller: ScheduledController, env: Bindings) {
    const keys = [env.APNS_KEY_ID, env.APNS_PRIVATE_KEY, env.APNS_TEAM_ID, env.APNS_TOPIC];
    if (controller.cron !== "* * * * *") throw new Error("Unknown scheduled task.");
    if (keys.every(key => !key)) return;
    if (!keys.every(Boolean)) throw new Error("notification_configuration_incomplete");
    try { await scheduled(controller.cron, createIo(env)); }
    catch { throw new Error("Scheduled notification delivery failed."); }
  },
};
