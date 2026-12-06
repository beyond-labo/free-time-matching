import { Hono, type Context } from "hono";
import type { AccessTokenVerifier } from "../../Auth/Application/Port/AccessTokenVerifier";
import { readBearerToken } from "../../Auth/Presentation/BearerToken";
import { apiErrorResponse } from "../../Shared/Presentation/ApiError";
import type { SafetyRepository } from "../Application/Port/SafetyRepository";
import { SafetyInvalidError, parseBlockInput, parseReportInput, parseUnblockInput } from "../Domain/Safety";

export interface SafetyRouteDependencies {
  readonly tokenVerifier: AccessTokenVerifier;
  readonly safety: SafetyRepository;
}

export const createSafetyRoutes = (dependencies: SafetyRouteDependencies) => {
  const routes = new Hono();
  routes.post("/safety/blocks", (context) => authenticated(context, dependencies, async (actorId, token) =>
    context.json(await dependencies.safety.block(actorId, token, parseBlockInput(await readJson(context.req.raw))))));
  routes.delete("/safety/blocks/:userId", (context) => authenticated(context, dependencies, async (actorId, token) =>
    context.json(await dependencies.safety.unblock(actorId, token,
      parseUnblockInput(context.req.param("userId"), await readJson(context.req.raw))))));
  routes.get("/safety/blocks", (context) => authenticated(context, dependencies, async (actorId, token) =>
    context.json({ blocks: await dependencies.safety.list(actorId, token) })));
  routes.post("/safety/reports", (context) => authenticated(context, dependencies, async (actorId, token) =>
    context.json(await dependencies.safety.report(actorId, token, parseReportInput(await readJson(context.req.raw))), 201)));
  return routes;
};

// Every answer, including errors, is private and never cached (3.4).
const authenticated = async (
  context: Context,
  dependencies: SafetyRouteDependencies,
  operation: (actorId: string, accessToken: string) => Promise<Response>,
): Promise<Response> => {
  context.header("Cache-Control", "private, no-store");
  try {
    const accessToken = readBearerToken(context.req.header("authorization"));
    const actor = await dependencies.tokenVerifier.verify(accessToken);
    return await operation(actor.id, accessToken);
  } catch (error) {
    return apiErrorResponse(context, error);
  }
};

const readJson = async (request: Request): Promise<unknown> => {
  try { return await request.json(); } catch { throw new SafetyInvalidError(); }
};
