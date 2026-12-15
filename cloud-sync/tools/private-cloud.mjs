import { execFileSync } from "node:child_process";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { mkdtempSync, rmSync, readFileSync, readdirSync, writeFileSync } from "node:fs";
import { fileURLToPath } from "node:url";

const root = fileURLToPath(new URL("../", import.meta.url));
const read = path => readFileSync(root + path, "utf8");

function privatePage(html) {
  return html.replace('aria-label="账号操作"', 'aria-label="账号操作" hidden')
    .replace("Mac 和手机登录同一账号，就能同步剩余额度和重置时间。", "请登录部署时创建的私有云账号。此服务不开放注册。")
    .replace("安装后登录同一账号", "安装后展开「使用自建服务」，输入本页的 HTTPS 地址，再登录私有云账号")
    .replace('href="/AI-Bell.apk" download', 'href="https://usage.growhub.cn/AI-Bell.apk"');
}

export async function bundle() {
  const assets = {};
  for (const [file, type] of Object.entries({
    "index.html": "text/html; charset=utf-8",
    "app.js": "text/javascript; charset=utf-8",
    "sw.js": "text/javascript; charset=utf-8",
    "style.css": "text/css; charset=utf-8",
    "manifest.webmanifest": "application/manifest+json",
    "icon-192.png": "image/png",
    "icon-512.png": "image/png",
  })) {
    const binary = type === "image/png";
    const contents = readFileSync(root + "public/" + file).toString(binary ? "base64" : "utf8");
    assets["/" + file] = { type, binary, body: file === "index.html" ? privatePage(contents) : contents };
  }
  const headers = Object.fromEntries(read("public/_headers").split("\n\n")[0].trim().split("\n").slice(1)
    .map(line => line.trim().split(/: (.*)/, 2)));
  // Use Wrangler's Node compatibility shims for web-push, exactly as in the hosted Worker.
  const out = mkdtempSync(join(tmpdir(), "ai-bell-private-"));
  let script;
  try {
    execFileSync(process.execPath, [
      "node_modules/wrangler/bin/wrangler.js", "deploy", "src/private.ts", "--dry-run", "--minify", "--outdir", out,
    ], { cwd: root, env: { ...process.env, WRANGLER_SEND_METRICS: "false" } });
    script = `const ASSETS=${JSON.stringify(assets)},HEADERS=${JSON.stringify(headers)};\n` +
      readFileSync(join(out, "private.js"), "utf8").replace(/^\/\/# sourceMappingURL=.*$/gm, "");
  } finally {
    rmSync(out, { recursive: true, force: true });
  }
  const migrations = readdirSync(root + "migrations").filter(name => name.endsWith(".sql")).sort()
    .map(name => ({ name, sql: read("migrations/" + name) }));
  // A constant expression makes the single-account constraint atomic even for concurrent claims.
  migrations.push({ name: "private_owner.sql", sql: "CREATE UNIQUE INDEX private_owner ON accounts ((1));" });
  return { version: 3, script, migrations };
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  writeFileSync(root + "../AIBell/PrivateCloud.json", JSON.stringify(await bundle()) + "\n");
}
