import { afterEach, describe, expect, it, vi } from "vitest";
import { exportPKCS8, generateKeyPair, jwtVerify } from "jose";
import { ApnsNotificationAdapter } from "../src/Notification/Infrastructure/Adapter/ApnsNotificationAdapter";
import { DeliverNotifications } from "../src/Notification/Application/UseCase/DeliverNotifications";
import { dispatchNotifications } from "../src/Notification/Composition/Factory/dispatchNotifications";
import { SupabaseNotificationDeliveryRepository } from "../src/Notification/Infrastructure/Repository/SupabaseNotificationDeliveryRepository";
import type { DeliveryOutcome, NotificationDelivery } from "../src/Notification/Domain/Model/Notification";
import { SupabaseNotificationDeviceRepository } from "../src/Notification/Infrastructure/Repository/SupabaseNotificationDeviceRepository";
import { createApp, type AppDependencies } from "../src/Composition/createApp";
import { InvalidAccessTokenError } from "../src/Auth/Application/Port/AccessTokenVerifier";
import { AccountDeletionInProgressError } from "../src/User/Application/Port/ProfileRepository";
import { runScheduledTasks } from "../src/EntryPoint/index";
import type { NotificationDeviceRepository } from "../src/Notification/Application/Port/NotificationDeviceRepository";

const delivery: NotificationDelivery = {
  id: "00000000-0000-4000-8000-000000000001",
  token: "ab".repeat(32), environment: "sandbox", kind: "hosting_invitation",
  recipientId: "00000000-0000-4000-8000-0000000000aa",
};
afterEach(() => vi.unstubAllGlobals());

describe("notification delivery", () => {
  it("signs APNs credentials and sends a generic alert with a stable collapse ID", async () => {
    const keys = await generateKeyPair("ES256", { extractable: true });
    const privateKey = await exportPKCS8(keys.privateKey);
    const requests: { url: string; init: RequestInit }[] = [];
    vi.stubGlobal("fetch", vi.fn(async (url: string, init: RequestInit) => {
      requests.push({ url, init });
      return new Response(null, { status: 200 });
    }));
    const adapter = new ApnsNotificationAdapter({ teamId: "TEAM", keyId: "KEY", privateKey, topic: "com.beyond-labo.aimano" });
    expect(await Promise.all([adapter.send(delivery), adapter.send({ ...delivery, environment: "production" })])).toEqual(["sent", "sent"]);
    expect(requests[0]!.url).toBe(`https://api.sandbox.push.apple.com/3/device/${delivery.token}`);
    expect(requests[1]!.url).toBe(`https://api.push.apple.com/3/device/${delivery.token}`);
    const headers = new Headers(requests[0]!.init.headers);
    expect(headers.get("apns-topic")).toBe("com.beyond-labo.aimano");
    expect(headers.get("apns-push-type")).toBe("alert");
    expect(headers.get("apns-collapse-id")).toBe(delivery.id);
    const token = headers.get("authorization")!.replace(/^bearer /, "");
    const verified = await jwtVerify(token, keys.publicKey, { issuer: "TEAM", algorithms: ["ES256"] });
    expect(verified.protectedHeader.kid).toBe("KEY");
    expect(verified.payload.iat).toBeTypeOf("number");
    expect(new Headers(requests[1]!.init.headers).get("authorization")).toBe(headers.get("authorization"));
    expect(JSON.parse(requests[0]!.init.body as string)).toEqual({
      aps: { alert: { title: "アイマノ", body: "新しいお誘いが届きました。アプリで確認してください。" }, sound: "default" },
      kind: "hosting_invitation",
      recipientId: delivery.recipientId,
    });
  });

  it("distinguishes invalid devices from transient APNs failures", async () => {
    const keys = await generateKeyPair("ES256", { extractable: true });
    const adapter = new ApnsNotificationAdapter({ teamId: "TEAM", keyId: "KEY", privateKey: await exportPKCS8(keys.privateKey), topic: "com.beyond-labo.aimano" });
    const responses = [
      new Response(null, { status: 410 }),
      new Response(JSON.stringify({ reason: "BadDeviceToken" }), { status: 400 }),
      new Response(JSON.stringify({ reason: "DeviceTokenNotForTopic" }), { status: 400 }),
      new Response(null, { status: 429 }), new Response(null, { status: 503 }),
    ];
    vi.stubGlobal("fetch", vi.fn(async () => responses.shift()!));
    for (const expected of ["invalid_token", "invalid_token", "invalid_token", "retry", "retry"]) {
      expect(await adapter.send(delivery)).toBe(expected);
    }
  });

  it("acknowledges every leased delivery even when another delivery fails", async () => {
    const finishes: [string, DeliveryOutcome][] = [];
    const other = { ...delivery, id: "00000000-0000-4000-8000-000000000002" };
    const useCase = new DeliverNotifications({
      claim: async () => [delivery, other],
      finish: async (id, outcome) => { finishes.push([id, outcome]); },
    }, { send: async (item) => {
      if (item.id === delivery.id) throw new Error("private transport details");
      return "sent";
    } });
    await expect(useCase.execute()).rejects.toThrow("notification_delivery_pending");
    expect(finishes).toContainEqual([delivery.id, "retry"]);
    expect(finishes).toContainEqual([other.id, "sent"]);
  });

  it("uses service-only RPC and rejects malformed delivery destinations", async () => {
    const calls: { url: string; init: RequestInit }[] = [];
    vi.stubGlobal("fetch", vi.fn(async (url: string, init: RequestInit) => {
      calls.push({ url, init });
      return new Response(JSON.stringify(url.endsWith("_claim") ? [delivery] : null));
    }));
    const repository = new SupabaseNotificationDeliveryRepository("https://db.example", "service-secret");
    expect(await repository.claim()).toEqual([delivery]);
    await repository.finish(delivery.id, "sent");
    expect(calls.map((call) => call.url)).toEqual([
      "https://db.example/rest/v1/rpc/notification_delivery_claim",
      "https://db.example/rest/v1/rpc/notification_delivery_finish",
    ]);
    expect(new Headers(calls[0]!.init.headers).get("authorization")).toBe("Bearer service-secret");
    expect(JSON.parse(calls[1]!.init.body as string)).toEqual({ p_id: delivery.id, p_outcome: "sent" });
    vi.stubGlobal("fetch", vi.fn(async () => new Response(JSON.stringify([{ ...delivery, token: "../../arbitrary" }]))));
    await expect(repository.claim()).rejects.toThrow("invalid_notification_delivery");
    for (const kind of ["unknown", "invitation", "proposal", "toString"]) {
      vi.stubGlobal("fetch", vi.fn(async () => new Response(JSON.stringify([{ ...delivery, kind }]))));
      await expect(repository.claim()).rejects.toThrow("invalid_notification_delivery");
    }
    vi.stubGlobal("fetch", vi.fn(async () => new Response(JSON.stringify([{ ...delivery, recipientId: "someone" }]))));
    await expect(repository.claim()).rejects.toThrow("invalid_notification_delivery");
  });

  it("leaves outbox untouched until credentials exist and rejects partial configuration", async () => {
    const network = vi.fn(); vi.stubGlobal("fetch", network);
    await dispatchNotifications({});
    expect(network).not.toHaveBeenCalled();
    await expect(dispatchNotifications({ APNS_TEAM_ID: "TEAM" })).rejects.toThrow("notification_configuration_incomplete");
    expect(network).not.toHaveBeenCalled();
  });
  it("never sends a delivery whose kind has no fixed body", async () => {
    const send = vi.fn(async () => "sent" as const);
    vi.stubGlobal("fetch", vi.fn(async () => new Response(JSON.stringify([delivery, { ...delivery, id: "00000000-0000-4000-8000-000000000009", kind: "new_kind" }]))));
    const useCase = new DeliverNotifications(new SupabaseNotificationDeliveryRepository("https://db.example", "service-secret"), { send });
    await expect(useCase.execute()).rejects.toThrow("invalid_notification_delivery");
    expect(send).not.toHaveBeenCalled();
  });
});

describe("notification logging", () => {
  it("writes no token, recipient or error detail to the logs while delivering", async () => {
    const logs = (["log", "info", "warn", "error", "debug"] as const).map((level) => vi.spyOn(console, level).mockImplementation(() => {}));
    vi.stubGlobal("fetch", vi.fn(async (url: string) => {
      if (url.endsWith("_claim")) return new Response(JSON.stringify([delivery]));
      if (url.endsWith("_finish")) return new Response("null");
      return new Response(JSON.stringify({ reason: "TooManyRequests" }), { status: 429 });
    }));
    const keys = await generateKeyPair("ES256", { extractable: true });
    await expect(dispatchNotifications({
      SUPABASE_URL: "https://db.example", SUPABASE_SECRET_KEY: "service-secret",
      APNS_TEAM_ID: "TEAM", APNS_KEY_ID: "KEY", APNS_PRIVATE_KEY: await exportPKCS8(keys.privateKey), APNS_TOPIC: "com.beyond-labo.aimano",
    })).rejects.toThrow(/^notification_delivery_pending$/);
    for (const log of logs) expect(log).not.toHaveBeenCalled();
    for (const log of logs) log.mockRestore();
  });
});

describe("scheduled tasks", () => {
  it("routes each cron to its own task", async () => {
    const order: string[] = [];
    const tick = async () => { order.push("tick"); };
    const dispatch = async () => { order.push("dispatch"); };
    await runScheduledTasks("* * * * *", {}, tick, dispatch);
    await runScheduledTasks("*/15 * * * *", {}, tick, dispatch);
    expect(order).toEqual(["dispatch", "tick"]);
    await expect(runScheduledTasks("0 0 * * *", {}, tick, dispatch)).rejects.toThrow("Unknown scheduled task.");
    expect(order).toHaveLength(2);
  });

  it("keeps failures independent and never leaks the underlying error", async () => {
    const dispatch = vi.fn(async () => {});
    await expect(runScheduledTasks("*/15 * * * *", {}, async () => { throw new Error("private SQL"); }, dispatch))
      .rejects.toThrow(/^Scheduled automatic scheduling failed\.$/);
    expect(dispatch).not.toHaveBeenCalled();
    await expect(runScheduledTasks("* * * * *", {}, async () => {}, async () => { throw new Error("private device token"); }))
      .rejects.toThrow(/^Scheduled notification delivery failed\.$/);
  });
});

describe("notification device API", () => {
  const actorId = "00000000-0000-4000-8000-0000000000aa";
  const token = "AB".repeat(32);
  const setup = (put: NotificationDeviceRepository["put"]) => {
    const devices = { put: vi.fn(put) };
    const app = createApp({}, {
      tokenVerifier: { verify: async (value: string) => {
        if (value !== "valid-token") throw new InvalidAccessTokenError();
        return { id: actorId };
      } },
      notificationDevices: devices,
    } as unknown as AppDependencies);
    return { app, devices };
  };
  const request = (app: ReturnType<typeof createApp>, body: unknown, authorization = "Bearer valid-token") =>
    app.request("/v1/notifications/device", { method: "PUT", headers: { authorization, "content-type": "application/json" },
      body: typeof body === "string" ? body : JSON.stringify(body) });

  it("registers the signed-in user's device with a lower-case token and returns only its state", async () => {
    const { app, devices } = setup(async () => ({ enabled: true }));
    const response = await request(app, { token, environment: "production", enabled: true, userId: "someone-else" });
    expect(response.status).toBe(200);
    expect(response.headers.get("cache-control")).toBe("private, no-store");
    expect(await response.json()).toEqual({ device: { enabled: true } });
    expect(devices.put).toHaveBeenCalledWith(actorId, "valid-token", { token: token.toLowerCase(), environment: "production", enabled: true });
  });

  it("rejects malformed input before touching the database", async () => {
    const { app, devices } = setup(async () => ({ enabled: true }));
    for (const body of [
      { token: "short", environment: "sandbox", enabled: true },
      { token, environment: "staging", enabled: true },
      { token, environment: "sandbox", enabled: "yes" },
      [token],
    ]) {
      const response = await request(app, body);
      expect(response.status).toBe(400);
      expect(response.headers.get("cache-control")).toBe("private, no-store");
      expect(((await response.json()) as { error: { code: string } }).error.code).toBe("notification_invalid");
    }
    expect((await request(app, "{")).status).toBe(400);
    expect(devices.put).not.toHaveBeenCalled();
  });

  it("maps authentication, deletion in progress and outages", async () => {
    const { app } = setup(async () => { throw new AccountDeletionInProgressError(); });
    const unauthorized = await request(app, { token, environment: "sandbox", enabled: true }, "Bearer other");
    expect(unauthorized.status).toBe(401);
    expect(unauthorized.headers.get("cache-control")).toBe("private, no-store");
    const deleting = await request(app, { token, environment: "sandbox", enabled: false });
    expect(deleting.status).toBe(403);
    expect(((await deleting.json()) as { error: { code: string } }).error.code).toBe("account_deletion_in_progress");
    const { app: down } = setup(async () => { throw new Error("database down"); });
    expect((await request(down, { token, environment: "sandbox", enabled: true })).status).toBe(503);
  });

  it("calls the device RPC with the user's token and maps database errors", async () => {
    const calls: { url: string; init: RequestInit }[] = [];
    const responses = [
      new Response(JSON.stringify({ enabled: false })),
      new Response(JSON.stringify({ message: "account_deletion_in_progress" }), { status: 400 }),
      new Response(JSON.stringify({ code: "23514", message: "notification_invalid" }), { status: 400 }),
      new Response(JSON.stringify({ enabled: false, automaticScheduling: {} })),
      new Response(JSON.stringify([])),
    ];
    vi.stubGlobal("fetch", vi.fn(async (url: string, init: RequestInit) => { calls.push({ url, init }); return responses.shift()!; }));
    const repository = new SupabaseNotificationDeviceRepository({ url: "https://db.example", apiKey: "sb_publishable_test" });
    const input = { token: "ab".repeat(32), environment: "sandbox" as const, enabled: false };
    expect(await repository.put(actorId, "user-jwt", input)).toEqual({ enabled: false });
    expect(calls[0]!.url).toBe("https://db.example/rest/v1/rpc/notification_device");
    expect(new Headers(calls[0]!.init.headers).get("authorization")).toBe("Bearer user-jwt");
    expect(JSON.parse(calls[0]!.init.body as string)).toEqual({ p_token: input.token, p_environment: "sandbox", p_enabled: false });
    await expect(repository.put(actorId, "user-jwt", input)).rejects.toBeInstanceOf(AccountDeletionInProgressError);
    await expect(repository.put(actorId, "user-jwt", input)).rejects.toThrow("notification_invalid");
    expect(await repository.put(actorId, "user-jwt", input)).toEqual({ enabled: false });
    await expect(repository.put(actorId, "user-jwt", input)).rejects.toThrow("invalid_notification_device");
  });
});
