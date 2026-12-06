import { afterEach, describe, expect, it, vi } from "vitest";
import { InvalidAccessTokenError } from "../src/Auth/Application/Port/AccessTokenVerifier";
import { createApp, type AppDependencies } from "../src/Composition/createApp";
import type { SafetyRepository } from "../src/Safety/Application/Port/SafetyRepository";
import { SafetyConflictError, SafetyUnavailableError } from "../src/Safety/Domain/Safety";
import { SupabaseSafetyRepository } from "../src/Safety/Infrastructure/Repository/SupabaseSafetyRepository";
import { AccountDeletionInProgressError } from "../src/User/Application/Port/ProfileRepository";

const actorId = "00000000-0000-4000-8000-0000000000aa";
const userId = "00000000-0000-4000-8000-0000000000bb";
const hostingId = "00000000-0000-4000-8000-0000000000cc";
const operationId = "00000000-0000-4000-8000-0000000000dd";

afterEach(() => vi.unstubAllGlobals());

const setup = (overrides: Partial<SafetyRepository> = {}) => {
  const safety = {
    block: vi.fn(async () => ({ blocked: true as const })),
    unblock: vi.fn(async () => ({ blocked: false as const })),
    list: vi.fn(async () => [{ userId, nickname: "Two", iconKey: "figure.run" }]),
    report: vi.fn(async () => ({ reported: true as const })),
    ...overrides,
  };
  const app = createApp({}, {
    tokenVerifier: { verify: async (value: string) => {
      if (value !== "valid-token") throw new InvalidAccessTokenError();
      return { id: actorId };
    } },
    safety,
  } as unknown as AppDependencies);
  return { app, safety };
};

const send = (app: ReturnType<typeof createApp>, method: string, path: string, body?: unknown, authorization = "Bearer valid-token") =>
  app.request(`/v1/safety${path}`, {
    method,
    headers: { authorization, "content-type": "application/json" },
    ...(body === undefined ? {} : { body: typeof body === "string" ? body : JSON.stringify(body) }),
  });

const code = async (response: Response) => ((await response.json()) as { error: { code: string } }).error.code;

describe("safety API", () => {
  it("blocks, unblocks, lists and reports as the signed-in user", async () => {
    const { app, safety } = setup();
    const blocked = await send(app, "POST", "/blocks", { userId, operationId, actorId: userId });
    expect(blocked.status).toBe(200);
    expect(await blocked.json()).toEqual({ blocked: true });
    expect(safety.block).toHaveBeenCalledWith(actorId, "valid-token", { userId, operationId });

    const unblocked = await send(app, "DELETE", `/blocks/${userId}`, { operationId });
    expect(await unblocked.json()).toEqual({ blocked: false });
    expect(safety.unblock).toHaveBeenCalledWith(actorId, "valid-token", { userId, operationId });

    const list = await send(app, "GET", "/blocks");
    expect(await list.json()).toEqual({ blocks: [{ userId, nickname: "Two", iconKey: "figure.run" }] });

    const reported = await send(app, "POST", "/reports", { userId, reason: "harassment", hostingId, operationId });
    expect(reported.status).toBe(201);
    expect(await reported.json()).toEqual({ reported: true });
    expect(safety.report).toHaveBeenCalledWith(actorId, "valid-token", { userId, reason: "harassment", hostingId, operationId });
    await send(app, "POST", "/reports", { userId, reason: "spam", operationId });
    expect(safety.report).toHaveBeenLastCalledWith(actorId, "valid-token", { userId, reason: "spam", operationId });

    for (const response of [blocked, unblocked, list, reported]) {
      expect(response.headers.get("cache-control")).toBe("private, no-store");
    }
  });

  it("rejects malformed input before touching the database", async () => {
    const { app, safety } = setup();
    const cases: [string, string, unknown][] = [
      ["POST", "/blocks", { userId: "two", operationId }],
      ["POST", "/blocks", { userId }],
      ["POST", "/blocks", [userId]],
      ["POST", "/blocks", "{"],
      ["DELETE", "/blocks/not-a-uuid", { operationId }],
      ["DELETE", `/blocks/${userId}`, {}],
      ["POST", "/reports", { userId, reason: "rude", operationId }],
      ["POST", "/reports", { userId, reason: "spam", hostingId: "h1", operationId }],
    ];
    for (const [method, path, body] of cases) {
      const response = await send(app, method, path, body);
      expect(response.status, `${method} ${path}`).toBe(400);
      expect(response.headers.get("cache-control")).toBe("private, no-store");
      expect(await code(response)).toBe("safety_invalid");
    }
    expect(safety.block).not.toHaveBeenCalled();
    expect(safety.unblock).not.toHaveBeenCalled();
    expect(safety.report).not.toHaveBeenCalled();
  });

  it("maps the common errors without telling why", async () => {
    const unavailable = setup({ block: vi.fn(async () => { throw new SafetyUnavailableError(); }) });
    const notFound = await send(unavailable.app, "POST", "/blocks", { userId, operationId });
    expect(notFound.status).toBe(404);
    expect(await notFound.clone().json()).toEqual({ error: { code: "safety_unavailable", message: "この操作はできません。" } });
    expect(notFound.headers.get("cache-control")).toBe("private, no-store");

    const conflict = setup({ report: vi.fn(async () => { throw new SafetyConflictError(); }) });
    expect((await send(conflict.app, "POST", "/reports", { userId, reason: "other", operationId })).status).toBe(409);

    const deleting = setup({ unblock: vi.fn(async () => { throw new AccountDeletionInProgressError(); }) });
    const forbidden = await send(deleting.app, "DELETE", `/blocks/${userId}`, { operationId });
    expect(forbidden.status).toBe(403);
    expect(await code(forbidden)).toBe("account_deletion_in_progress");

    const down = setup({ list: vi.fn(async () => { throw new Error("database down"); }) });
    expect((await send(down.app, "GET", "/blocks")).status).toBe(503);

    const { app } = setup();
    const unauthorized = await send(app, "GET", "/blocks", undefined, "Bearer other");
    expect(unauthorized.status).toBe(401);
    expect(unauthorized.headers.get("cache-control")).toBe("private, no-store");
  });
});

describe("Supabase safety repository", () => {
  it("calls the RPCs with the user's token and maps database errors", async () => {
    const calls: { url: string; init: RequestInit }[] = [];
    const responses = [
      new Response(JSON.stringify({ blocked: true })),
      new Response(JSON.stringify({ blocked: false })),
      new Response(JSON.stringify([{ userId, nickname: "Two", iconKey: "figure.run" }])),
      new Response(JSON.stringify({ reported: true })),
      new Response(JSON.stringify({ code: "P0002", message: "safety_unavailable" }), { status: 404 }),
      new Response(JSON.stringify({ code: "42501", message: "safety_unavailable" }), { status: 403 }),
      new Response(JSON.stringify({ code: "23505", message: "safety_conflict" }), { status: 409 }),
      new Response(JSON.stringify({ message: "account_deletion_in_progress" }), { status: 400 }),
      new Response(JSON.stringify([{ userId, nickname: "Two", iconKey: "figure.run", blockedAt: "2026-12-01" }])),
      new Response(JSON.stringify([{ userId: "x", nickname: "Two", iconKey: "figure.run" }])),
    ];
    vi.stubGlobal("fetch", vi.fn(async (url: string, init: RequestInit) => { calls.push({ url, init }); return responses.shift()!; }));
    const repository = new SupabaseSafetyRepository({ url: "https://db.example", apiKey: "sb_publishable_test" });

    expect(await repository.block(actorId, "user-jwt", { userId, operationId })).toEqual({ blocked: true });
    expect(calls[0]!.url).toBe("https://db.example/rest/v1/rpc/safety_block");
    expect(new Headers(calls[0]!.init.headers).get("authorization")).toBe("Bearer user-jwt");
    expect(JSON.parse(calls[0]!.init.body as string)).toEqual({ p_target: userId, p_operation_id: operationId });

    expect(await repository.unblock(actorId, "user-jwt", { userId, operationId })).toEqual({ blocked: false });
    expect(calls[1]!.url).toBe("https://db.example/rest/v1/rpc/safety_unblock");
    expect(await repository.list(actorId, "user-jwt")).toEqual([{ userId, nickname: "Two", iconKey: "figure.run" }]);
    expect(await repository.report(actorId, "user-jwt", { userId, reason: "spam", operationId })).toEqual({ reported: true });
    expect(JSON.parse(calls[3]!.init.body as string)).toEqual({ p_target: userId, p_reason: "spam", p_hosting_id: null, p_operation_id: operationId });

    await expect(repository.block(actorId, "user-jwt", { userId, operationId })).rejects.toBeInstanceOf(SafetyUnavailableError);
    await expect(repository.block(actorId, "user-jwt", { userId, operationId })).rejects.toBeInstanceOf(SafetyUnavailableError);
    await expect(repository.block(actorId, "user-jwt", { userId, operationId })).rejects.toBeInstanceOf(SafetyConflictError);
    await expect(repository.block(actorId, "user-jwt", { userId, operationId })).rejects.toBeInstanceOf(AccountDeletionInProgressError);
    // Extra fields from the database never reach the client: the list carries no time.
    expect(await repository.list(actorId, "user-jwt")).toEqual([{ userId, nickname: "Two", iconKey: "figure.run" }]);
    await expect(repository.list(actorId, "user-jwt")).rejects.toThrow("invalid_safety_response");
  });
});
