import { cloudflare } from "@cloudflare/vite-plugin";
import { defineConfig } from "vite";

// `cf build` / `cf deploy` delegate to Vite; the plugin reads cloudflare.config.ts for the selected `--mode`.
export default defineConfig({
  plugins: [cloudflare()],
});
