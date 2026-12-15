import api from "./index.ts";
import type { Env } from "./db.ts";

// Embedded by tools/private-cloud.mjs. The native installer only uploads a single module.
declare const ASSETS: Record<string, { type: string; body: string; binary: boolean }>;
declare const HEADERS: Record<string, string>;

export default {
  scheduled: api.scheduled,
  async fetch(request, env, ctx) {
    // A missing installation binding must never silently reopen public registration.
    if (!env.INSTANCE_ID) return new Response("Missing instance ID", { status: 503 });
    const url = new URL(request.url);
    if (url.protocol !== "https:" || url.pathname.startsWith("/v1/")) return api.fetch(request, env, ctx);
    const path = url.pathname === "/" ? "/index.html" : url.pathname;
    if (!Object.hasOwn(ASSETS, path)) return new Response("Not found", { status: 404 });
    if (!["GET", "HEAD"].includes(request.method)) return new Response(null, { status: 405 });
    const asset = ASSETS[path];
    const body = request.method === "HEAD" ? null :
      asset.binary ? Uint8Array.from(atob(asset.body), char => char.charCodeAt(0)) : asset.body;
    return new Response(body, {
      headers: { ...HEADERS, "Content-Type": asset.type, "Cache-Control": "no-cache" },
    });
  },
} satisfies ExportedHandler<Env>;
