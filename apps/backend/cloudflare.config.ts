import { bindings, defineConfig, triggers } from "cf/config";
import * as entrypoint from "./src/EntryPoint/index.ts" with { type: "cf-worker" };

/**
 * Cloudflare configuration for `cf` (the source of truth for Worker names, domains, crons and bindings).
 *
 * Modes:
 * - `staging` / `prod`: the deployed Workers. Select one with `--mode`.
 * - anything else (`development` for `cf dev`, `test` for Vitest): local only, no domains or crons.
 *
 * Vite builds default to the `production` mode, so a deploy mode named `production` could be selected by
 * accident. That name is refused; production is `prod`.
 *
 * Public settings (`SUPABASE_URL`, `SUPABASE_PUBLISHABLE_KEY`, `APPLE_CLIENT_ID`) are read from the
 * process environment when the config is evaluated (CI sets them from the GitHub Environment).
 * Secrets are declared here and their values are uploaded by `cf deploy --secrets-file`.
 */

const compatibilityDate = "2026-09-20";
/** The config is evaluated in Node.js; the Worker's own types do not include Node globals. */
const processEnv: Record<string, string | undefined> =
  (globalThis as { process?: { env: Record<string, string | undefined> } }).process?.env ?? {};
/** Must match `notificationDeliveryCron` in src/EntryPoint/index.ts. */
const notificationDeliveryCron = "* * * * *";

interface DeployTarget {
  readonly name: string;
  readonly apiHost: string;
  /** Serves only the shared invite pages (`/i/<code>`), apart from the API host. */
  readonly inviteHost: string;
}

const deployTargets: Record<string, DeployTarget> = {
  staging: {
    name: "himatch-backend-staging",
    apiHost: "api-staging.beyond-labo.com",
    inviteHost: "invite-staging.beyond-labo.com",
  },
  prod: {
    name: "himatch-backend-production",
    apiHost: "api.beyond-labo.com",
    inviteHost: "invite.beyond-labo.com",
  },
};

const requiredSecrets = [
  "SUPABASE_SECRET_KEY",
  "APPLE_TEAM_ID",
  "APPLE_KEY_ID",
  "APPLE_PRIVATE_KEY",
  "ACCOUNT_DELETION_STATUS_SECRET",
] as const;
/** Optional APNs delivery: declared only when configured, all four together. */
const apnsSecrets = ["APNS_TEAM_ID", "APNS_KEY_ID", "APNS_PRIVATE_KEY", "APNS_TOPIC"] as const;
const publicSettings = ["SUPABASE_URL", "SUPABASE_PUBLISHABLE_KEY", "APPLE_CLIENT_ID"] as const;

const deployedEnv = (target: DeployTarget) => {
  const env: Record<string, ReturnType<typeof bindings.text> | ReturnType<typeof bindings.secret>> = {
    INVITE_HOST: bindings.text(target.inviteHost),
  };
  for (const name of publicSettings) {
    const value = processEnv[name];
    if (value) env[name] = bindings.text(value);
  }
  for (const name of requiredSecrets) env[name] = bindings.secret();
  if (apnsSecrets.some((name) => processEnv[name])) {
    for (const name of apnsSecrets) env[name] = bindings.secret();
  }
  return env;
};

export default defineConfig((ctx) => {
  if (ctx.mode === "production") {
    throw new Error("Use `--mode prod` for production. The `production` mode is Vite's implicit default.");
  }
  const target = ctx.mode ? deployTargets[ctx.mode] : undefined;
  if (!target) {
    return {
      worker: {
        name: "himatch-backend",
        compatibilityDate,
        entrypoint,
        workersDev: false,
        observability: { traces: { enabled: true } },
      },
    };
  }
  return {
    worker: {
      name: target.name,
      compatibilityDate,
      entrypoint,
      workersDev: false,
      observability: { traces: { enabled: true } },
      domains: [target.apiHost, target.inviteHost],
      triggers: [triggers.scheduled({ schedule: notificationDeliveryCron })],
      env: deployedEnv(target),
    },
  };
});
