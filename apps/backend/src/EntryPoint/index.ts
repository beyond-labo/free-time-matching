import { createApp } from "../Composition/createApp";
import type { BackendBindings } from "../Composition/createApp";
import { dispatchNotifications } from "../Notification/Composition/Factory/dispatchNotifications";

const apps = new WeakMap<BackendBindings, ReturnType<typeof createApp>>();

/** Must match `notificationDeliveryCron` in cloudflare.config.ts. */
export const notificationDeliveryCron = "* * * * *";

/** Notification delivery is the only scheduled task. */
export const runScheduledTasks = async (
  cron: string,
  bindings: BackendBindings,
  dispatch: (bindings: BackendBindings) => Promise<void> = dispatchNotifications,
): Promise<void> => {
  if (cron !== notificationDeliveryCron) throw new Error("Unknown scheduled task.");
  try { await dispatch(bindings); }
  catch {
    // The underlying response body may contain private data. Do not propagate it
    // into the runtime's automatic scheduled-event exception logging.
    throw new Error("Scheduled notification delivery failed.");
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
