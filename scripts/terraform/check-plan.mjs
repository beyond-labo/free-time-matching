import { fileURLToPath } from "node:url";
// terraform show -json includes sensitive values. Never print the payload or parser errors.
export function safeToApply(plan) {
  if (!plan || typeof plan.format_version !== "string" || !plan.format_version.startsWith("1.")) return false;
  if (plan.errored || plan.complete === false || plan.deferred_changes?.length) return false;
  const changes = plan.resource_changes ?? [];
  return Array.isArray(changes) && changes.every(resource => {
    const actions = resource?.change?.actions;
    return Array.isArray(actions) && actions.length === 1 && ["no-op","read","create","update"].includes(actions[0]);
  });
}

if (process.argv[1] && fileURLToPath(import.meta.url) === process.argv[1]) {
  let input = "";
  for await (const chunk of process.stdin.setEncoding("utf8")) input += chunk;
  let ok = false;
  try { ok = safeToApply(JSON.parse(input)); } catch {}
  if (!ok) {
    console.error("Terraform plan rejected. Review destructive, incomplete or unknown actions.");
    process.exitCode = 1;
  }
}
