import assert from "node:assert/strict";
import { existsSync, readFileSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

// 公開ページ（apps/site/）と、アプリが開く URL の対応を確認する。
const root = fileURLToPath(new URL("../", import.meta.url));
const site = join(root, "apps/site/public");
const pages = ["index.html", "404.html", ...["terms", "privacy", "rules", "support"].map((name) => `${name}/index.html`)];

for (const page of pages) {
  const path = join(site, page);
  const html = readFileSync(path, "utf8");
  assert.doesNotMatch(html, /【|】/, `公開前に埋める箇所が残っています: apps/site/public/${page}`);
  for (const [, target] of html.matchAll(/(?:href|src)="([^"]+)"/g)) {
    if (/^https:\/\//.test(target)) continue;
    assert.doesNotMatch(target, /^[a-z][a-z0-9+.-]*:|^\/\//i, `サイト内のパスか https のリンクにしてください: apps/site/public/${page} → ${target}`);
    const local = target.startsWith("/") ? join(site, target) : resolve(dirname(path), target);
    assert.ok(existsSync(target.endsWith("/") ? join(local, "index.html") : local), `リンク先がありません: apps/site/public/${page} → ${target}`);
  }
}

const support = readFileSync(join(site, "support/index.html"), "utf8");
assert.match(
  support,
  /class="button" href="https:\/\/(?:docs\.google\.com\/forms\/d\/e\/[\w-]+\/viewform|forms\.gle\/[\w-]+)"/,
  "問い合わせフォームの URL がありません",
);

const publicPages = readFileSync(join(root, "apps/ios/Himatch/App/Domain/PublicPage.swift"), "utf8");
assert.ok(publicPages.includes('"https://aimano.beyond-labo.com/"'));
for (const [, name] of publicPages.matchAll(/^\s*case (\w+)$/gm)) {
  assert.ok(existsSync(join(site, name, "index.html")), `アプリが開くページがありません: apps/site/public/${name}/`);
}
const siteConfig = readFileSync(join(root, "apps/site/cloudflare.config.ts"), "utf8");
assert.ok(siteConfig.includes('domains: ["aimano.beyond-labo.com"]'));
assert.match(siteConfig, /workersDev: false/);
console.log(`公開ページ: ${pages.length} 件を確認しました。`);
