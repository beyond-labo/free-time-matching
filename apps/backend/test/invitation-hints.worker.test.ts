import { afterEach, describe, expect, it, vi } from "vitest";
import { InvalidAccessTokenError } from "../src/Auth/Application/Port/AccessTokenVerifier";
import { createApp, type AppDependencies } from "../src/Composition/createApp";
import type { InvitationHintRepository } from "../src/InvitationHints/Application/Port/InvitationHintRepository";
import { SupabaseInvitationHintRepository } from "../src/InvitationHints/Infrastructure/Repository/SupabaseInvitationHintRepository";
import { AccountDeletionInProgressError } from "../src/User/Application/Port/ProfileRepository";

const actorId = "00000000-0000-4000-8000-0000000000aa";
const friendId = "00000000-0000-4000-8000-0000000000bb";
const hint = { friend: { id: friendId, nickname: "Two", iconKey: "figure.run" }, start: "2026-12-08T04:00:00.000Z", end: "2026-12-08T07:00:00.000Z" };

afterEach(() => { vi.unstubAllGlobals(); vi.restoreAllMocks(); });

const setup = (overrides: Partial<InvitationHintRepository> = {}) => {
  const hints = {
    load: vi.fn(async () => ({ acknowledged: true, hints: [hint] })),
    acknowledge: vi.fn(async () => ({ acknowledged: true as const })),
    ...overrides,
  };
  const app = createApp({}, {
    tokenVerifier: { verify: async (value: string) => {
      if (value !== "valid-token") throw new InvalidAccessTokenError();
      return { id: actorId };
    } },
    invitationHints: hints,
  } as unknown as AppDependencies);
  return { app, hints };
};

const send = (app: ReturnType<typeof createApp>, method: string, path: string, authorization = "Bearer valid-token") =>
  app.request(`/v1/invitation-hints${path}`, { method, headers: { authorization, "content-type": "application/json" }, ...(method === "POST" ? { body: "{}" } : {}) });

describe("invitation hints API", () => {
  it("returns the caller's hints and records acknowledgement, never cached or logged", async () => {
    const logs: unknown[] = [];
    for (const level of ["log", "info", "warn", "error"] as const) vi.spyOn(console, level).mockImplementation((...args) => { logs.push(args); });
    const { app, hints } = setup();
    const loaded = await send(app, "GET", "");
    expect(loaded.status).toBe(200);
    expect(loaded.headers.get("cache-control")).toBe("private, no-store");
    expect(await loaded.json()).toEqual({ acknowledged: true, hints: [hint] });
    expect(hints.load).toHaveBeenCalledWith(actorId, "valid-token");

    const acknowledged = await send(app, "POST", "/acknowledgement");
    expect(acknowledged.status).toBe(200);
    expect(acknowledged.headers.get("cache-control")).toBe("private, no-store");
    expect(await acknowledged.json()).toEqual({ acknowledged: true });

    const text = JSON.stringify(logs);
    expect(text).not.toContain(friendId);
    expect(text).not.toContain(hint.start);
  });

  it("maps authentication, deletion in progress and outages", async () => {
    const { app } = setup();
    const unauthorized = await send(app, "GET", "", "Bearer other");
    expect(unauthorized.status).toBe(401);
    expect(unauthorized.headers.get("cache-control")).toBe("private, no-store");
    const deleting = setup({ load: vi.fn(async () => { throw new AccountDeletionInProgressError(); }) });
    const forbidden = await send(deleting.app, "GET", "");
    expect(forbidden.status).toBe(403);
    expect(((await forbidden.json()) as { error: { code: string } }).error.code).toBe("account_deletion_in_progress");
    const down = setup({ acknowledge: vi.fn(async () => { throw new Error("database down"); }) });
    expect((await send(down.app, "POST", "/acknowledgement")).status).toBe(503);
  });
});

describe("removed automatic scheduling API", () => {
  it("has no route left, so old paths answer 404 like any unknown path", async () => {
    const { app, hints } = setup();
    const response = await app.request("/v1/automatic-scheduling/snapshot", { headers: { authorization: "Bearer valid-token" } });
    expect(response.status).toBe(404);
    expect(hints.load).not.toHaveBeenCalled();
  });
});

describe("Supabase invitation hint repository", () => {
  it("calls the RPCs with the user's token and keeps only the documented fields", async () => {
    const calls: { url: string; init: RequestInit }[] = [];
    const responses = [
      new Response(JSON.stringify({ acknowledged: true, hints: [{ ...hint, start: "2026-12-08T13:00:00+09:00", end: "2026-12-08T16:00:00+09:00",
        friend: { ...hint.friend, category: "game" }, availability: [] }], extra: 1 })),
      new Response(JSON.stringify({ acknowledged: true })),
      new Response(JSON.stringify({ message: "account_deletion_in_progress" }), { status: 400 }),
      new Response(JSON.stringify({ acknowledged: true, hints: [{ ...hint, end: hint.start }] })),
      new Response(JSON.stringify({ acknowledged: "yes", hints: [] })),
    ];
    vi.stubGlobal("fetch", vi.fn(async (url: string, init: RequestInit) => { calls.push({ url, init }); return responses.shift()!; }));
    const repository = new SupabaseInvitationHintRepository({ url: "https://db.example", apiKey: "sb_publishable_test" });

    expect(await repository.load(actorId, "user-jwt")).toEqual({ acknowledged: true, hints: [hint] });
    expect(calls[0]!.url).toBe("https://db.example/rest/v1/rpc/invitation_hints");
    expect(new Headers(calls[0]!.init.headers).get("authorization")).toBe("Bearer user-jwt");
    expect(await repository.acknowledge(actorId, "user-jwt")).toEqual({ acknowledged: true });
    expect(calls[1]!.url).toBe("https://db.example/rest/v1/rpc/availability_meaning_acknowledge");
    await expect(repository.load(actorId, "user-jwt")).rejects.toBeInstanceOf(AccountDeletionInProgressError);
    await expect(repository.load(actorId, "user-jwt")).rejects.toThrow("invalid_invitation_hints");
    await expect(repository.load(actorId, "user-jwt")).rejects.toThrow("invalid_invitation_hints");
  });
});
