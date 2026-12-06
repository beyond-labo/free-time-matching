import { Hono, type Context } from "hono";

// Automatic scheduling was replaced by invitation hints and removed (7.5). Old apps still call
// these paths; every method answers 410 before authentication, so nothing is read or written.
export const createAutomaticSchedulingEndedRoutes = () => {
  const routes = new Hono();
  const ended = (context: Context) => {
    context.header("cache-control", "private, no-store");
    return context.json({ error: { code: "automatic_scheduling_ended", message: "自動提案は終了しました。" } }, 410);
  };
  routes.all("/automatic-scheduling", ended);
  routes.all("/automatic-scheduling/*", ended);
  return routes;
};
