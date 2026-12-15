import assert from "node:assert/strict";
import { randomBytes, randomUUID } from "node:crypto";
import { readFileSync } from "node:fs";
import test from "node:test";
import { Miniflare, convertV4MiniflareOptions } from "miniflare";
import { bundle } from "../tools/private-cloud.mjs";

const release = JSON.parse(readFileSync(new URL("../../AIBell/PrivateCloud.json", import.meta.url)));

test("the desktop app includes the current private server", async () => {
  assert.deepEqual(await bundle(), release);
  assert.doesNotMatch(release.script, /\/Users\/|\/home\/|\.wrangler\/|database_id/);
});

test("bundled private server serves the PWA and only bootstraps one owner", async t => {
  const setup = randomBytes(32).toString("base64url");
  const runtime = new Miniflare(convertV4MiniflareOptions({ workers: [{
    name: "private-sync",
    compatibilityDate: "2025-12-01",
    compatibilityFlags: ["nodejs_compat"],
    modules: [{ type: "ESModule", path: "index.js", contents: release.script }],
    d1Databases: { DB: "db" },
    ratelimits: { AUTH_LIMIT: { namespace_id: "1532", simple: { limit: 20, period: 60 } } },
    bindings: { OWNER_SETUP: setup, INSTANCE_ID: "instance-1" },
  }] }));
  t.after(() => runtime.dispose());
  const db = await runtime.getD1Database("DB");
  for (const { sql } of release.migrations) {
    await db.exec(sql.split(";").map(line => line.trim().replace(/\n/g, " ")).filter(Boolean).join("\n"));
  }
  const origin = "https://private.example.test";
  const get = path => runtime.dispatchFetch(origin + path);
  const page = await get("/");
  assert.equal(page.status, 200);
  assert.match(page.headers.get("Content-Security-Policy"), /frame-ancestors 'none'/);
  const html = await page.text();
  assert.match(html, /aria-label="账号操作" hidden/);
  assert.match(html, /<strong>AI Bell<\/strong>/);
  assert.ok(html.includes('href="https://usage.growhub.cn/AI-Bell.apk"'));
  assert.equal((await (await get("/manifest.webmanifest")).json()).short_name, "AI Bell");
  assert.match((await get("/sw.js")).headers.get("Content-Type"), /javascript/);
  assert.deepEqual(Buffer.from(await (await get("/icon-192.png")).arrayBuffer()),
    readFileSync(new URL("../public/icon-192.png", import.meta.url)));
  assert.deepEqual(await (await get("/v1/config")).json(),
    { privateCloud: true, instance: "instance-1", vapidPublicKey: null });

  const post = (path, account, secret = "", header = "X-AIBell-Setup") => runtime.dispatchFetch(origin + "/v1/" + path, {
    method: "POST",
    headers: { Origin: origin, "Content-Type": "application/json", [header]: secret },
    body: JSON.stringify({
      account, salt: "d".repeat(32), verifier: "f".repeat(64),
      installationId: randomUUID(), name: "Private Mac", role: "hybrid",
    }),
  });
  assert.equal((await post("device/register", "user")).status, 403);
  assert.equal((await post("device/register", "user", "incorrect")).status, 403);
  assert.equal((await post("register", "user", setup)).status, 403);
  const attempts = await Promise.all([
    post("device/register", "owner-a", setup),
    post("device/register", "owner-b", setup, "X-AIUsage-Setup"),
  ]);
  assert.deepEqual(attempts.map(r => r.status).sort(), [201, 409]);
  const { account } = await attempts.find(r => r.status === 201).json();
  for (const table of ["accounts", "devices", "account_credentials"]) {
    assert.equal(await db.prepare("SELECT COUNT(*) AS n FROM " + table).first("n"), 1);
  }
  assert.equal((await post("login", account)).status, 200);
  assert.equal((await post("device/login", account)).status, 200);
});
