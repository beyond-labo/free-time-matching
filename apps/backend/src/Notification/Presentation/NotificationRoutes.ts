import { Hono, type Context } from "hono";
import type { AccessTokenVerifier } from "../../Auth/Application/Port/AccessTokenVerifier";
import { readBearerToken } from "../../Auth/Presentation/BearerToken";
import { InvalidRequestError, apiErrorResponse } from "../../Shared/Presentation/ApiError";
import type { NotificationDeviceRepository } from "../Application/Port/NotificationDeviceRepository";
import { NotificationInvalidError, parseNotificationDeviceInput } from "../Domain/Model/Notification";

export interface NotificationRouteDependencies {
  readonly tokenVerifier: AccessTokenVerifier;
  readonly devices: NotificationDeviceRepository;
}

export const createNotificationRoutes = (dependencies: NotificationRouteDependencies) => {
  const routes = new Hono();
  routes.put("/notifications/device", (context) => authenticated(context, dependencies, async (actorId, token) => {
    const input = parseNotificationDeviceInput(await readJson(context.req.raw));
    return context.json({ device: await dependencies.devices.put(actorId, token, input) });
  }));
  return routes;
};

const authenticated = async (
  context: Context,
  dependencies: NotificationRouteDependencies,
  operation: (actorId: string, accessToken: string) => Promise<Response>,
): Promise<Response> => {
  context.header("Cache-Control", "private, no-store");
  try {
    const accessToken = readBearerToken(context.req.header("authorization"));
    const actor = await dependencies.tokenVerifier.verify(accessToken);
    return await operation(actor.id, accessToken);
  } catch (error) {
    if (error instanceof NotificationInvalidError) {
      return context.json({ error: { code: "notification_invalid", message: "入力内容を確認してください。" } }, 400);
    }
    return apiErrorResponse(context, error);
  }
};

const readJson = async (request: Request): Promise<unknown> => {
  try { return await request.json(); } catch { throw new InvalidRequestError("invalid_json", "JSON形式で入力してください。"); }
};
