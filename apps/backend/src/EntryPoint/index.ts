import { createApp } from "../Composition/createApp";
import type { BackendBindings } from "../Composition/createApp";
import { runAutomaticSchedulingTick } from "../AutomaticScheduling/Infrastructure/Adapter/SupabaseSchedulingTickAdapter";
import { dispatchNotifications } from "../Notification/Composition/Factory/dispatchNotifications";

const apps = new WeakMap<BackendBindings, ReturnType<typeof createApp>>();

/** Must match `triggers.crons` in wrangler.jsonc. */
export const notificationDeliveryCron = "* * * * *";
export const automaticSchedulingTickCron = "*/15 * * * *";

/**
 * Each cron is its own scheduled event, so a failed matching pass never delays notification
 * delivery and the reverse.
 */
export const runScheduledTasks = async (
  cron: string,
  bindings: BackendBindings,
  tick: (bindings: BackendBindings) => Promise<void> = runAutomaticSchedulingTick,
  dispatch: (bindings: BackendBindings) => Promise<void> = dispatchNotifications,
): Promise<void> => {
  const task = cron === notificationDeliveryCron ? dispatch : cron === automaticSchedulingTickCron ? tick : undefined;
  if (!task) throw new Error("Unknown scheduled task.");
  try { await task(bindings); }
  catch {
    // The underlying response body may contain private data. Do not propagate it
    // into the runtime's automatic scheduled-event exception logging.
    throw new Error(task === dispatch ? "Scheduled notification delivery failed." : "Scheduled automatic scheduling failed.");
  }
};

export default {
  fetch(request: Request, env: BackendBindings, executionContext: ExecutionContext) {
    let app = apps.get(env);
    if (!app) { app = createApp(env); apps.set(env, app); }
    return app.fetch(request, env, executionContext);
  },
  scheduled(controller: ScheduledController, env: BackendBindings, _executionContext: ExecutionContext) {
    return runScheduledTasks(controller.cron, env);
  },
};
