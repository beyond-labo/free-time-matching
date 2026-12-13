import { cloudflareTest } from "@cloudflare/vitest-plugin";
import { defineConfig } from "vitest/config";

export default defineConfig({
  plugins: [
    // Loads cloudflare.config.ts in its local (`test`) mode: no domains, crons or deployed bindings.
    cloudflareTest({
      config: true,
    }),
  ],
});
