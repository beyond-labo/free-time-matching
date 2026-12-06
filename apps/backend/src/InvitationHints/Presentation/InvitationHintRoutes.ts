import { Hono, type Context } from "hono";
import type { AccessTokenVerifier } from "../../Auth/Application/Port/AccessTokenVerifier";
import { readBearerToken } from "../../Auth/Presentation/BearerToken";
import { apiErrorResponse } from "../../Shared/Presentation/ApiError";
import type { InvitationHintRepository } from "../Application/Port/InvitationHintRepository";

export interface InvitationHintRouteDependencies {
  readonly tokenVerifier: AccessTokenVerifier;
  readonly hints: InvitationHintRepository;
}

// Hints carry friends' identifiers and overlapping times: never cached, never logged (3.4).
export const createInvitationHintRoutes = (dependencies: InvitationHintRouteDependencies) => {
  const routes = new Hono();
  routes.get("/invitation-hints", (context) => authenticated(context, dependencies, async (actorId, token) =>
    context.json(await dependencies.hints.load(actorId, token))));
  routes.post("/invitation-hints/acknowledgement", (context) => authenticated(context, dependencies, async (actorId, token) =>
    context.json(await dependencies.hints.acknowledge(actorId, token))));
  return routes;
};

const authenticated = async (
  context: Context,
  dependencies: InvitationHintRouteDependencies,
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
