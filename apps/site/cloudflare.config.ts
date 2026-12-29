import { defineConfig } from "cf/config";

/**
 * The public pages (terms, privacy policy, community rules, contact): static assets only, no Worker code.
 * One environment, apart from the backend Workers, so the pages do not wait for a backend release.
 */
export default defineConfig({
  worker: {
    name: "aimano-site",
    compatibilityDate: "2026-09-20",
    workersDev: false,
    domains: ["aimano.beyond-labo.com"],
    assets: { notFoundHandling: "404-page" },
  },
});
