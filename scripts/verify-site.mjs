import assert from "node:assert/strict";
import { existsSync, readFileSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

// 公開ページ（site/）と、アプリが開く URL の対応を確認する。
const root = fileURLToPath(new URL("../", import.meta.url));
const site = join(root, "site");
const pages = ["index.html", ...["terms", "privacy", "rules", "support"].map((name) => `${name}/index.html`)];

for (const page of pages) {
  const path = join(site, page);
  const html = readFileSync(path, "utf8");
  assert.doesNotMatch(html, /【|】/, `公開前に埋める箇所が残っています: site/${page}`);
  for (const [, target] of html.matchAll(/(?:href|src)="([^"]+)"/g)) {
    if (/^https:\/\//.test(target)) continue;
    assert.doesNotMatch(target, /^(?:[a-z][a-z0-9+.-]*:|\/)/i, `相対パスか https のリンクにしてください: site/${page} → ${target}`);
    const local = resolve(dirname(path), target);
    assert.ok(existsSync(target.endsWith("/") ? join(local, "index.html") : local), `リンク先がありません: site/${page} → ${target}`);
  }
}

const support = readFileSync(join(site, "support/index.html"), "utf8");
assert.match(
  support,
  /class="button" href="https:\/\/(?:docs\.google\.com\/forms\/d\/e\/[\w-]+\/viewform|forms\.gle\/[\w-]+)"/,
  "問い合わせフォームの URL がありません",
);

const publicPages = readFileSync(join(root, "apps/ios/Himatch/App/Domain/PublicPage.swift"), "utf8");
assert.ok(publicPages.includes('"https://beyond-labo.github.io/free-time-matching/"'));
for (const [, name] of publicPages.matchAll(/^\s*case (\w+)$/gm)) {
  assert.ok(existsSync(join(site, name, "index.html")), `アプリが開くページがありません: site/${name}/`);
}
console.log(`公開ページ: ${pages.length} 件を確認しました。`);
