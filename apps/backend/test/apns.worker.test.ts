import { afterEach, describe, expect, it, vi } from "vitest";
import { exportPKCS8, generateKeyPair, jwtVerify } from "jose";
import { ApnsNotificationAdapter, type NotificationDelivery } from "../host/apns";

const delivery: NotificationDelivery = {
  id: "00000000-0000-4000-8000-000000000001",
  token: "ab".repeat(32), environment: "sandbox", kind: "hosting_invitation", title: "はるさんからお誘い", body: "新しいボドゲ\nアプリで返事できます。",
  recipientId: "00000000-0000-4000-8000-0000000000aa",
};
afterEach(() => vi.unstubAllGlobals());

describe("notification delivery", () => {
  it("signs APNs credentials and sends the given alert with a stable collapse ID", async () => {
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
      aps: { alert: { title: "はるさんからお誘い", body: "新しいボドゲ\nアプリで返事できます。" }, sound: "default" },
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

});
