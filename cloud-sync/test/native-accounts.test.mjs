import assert from "node:assert/strict";
import { pbkdf2Sync, randomBytes, randomUUID } from "node:crypto";
import test from "node:test";

const origin = process.env.SYNC_TEST_ORIGIN;

test("native accounts authorize devices and isolate their data", { skip: !origin }, async () => {
  async function api(path, { method = "GET", data, token, cookie, expected = 200 } = {}) {
    const response = await fetch(origin + "/v1" + path, {
      method,
      headers: {
        Origin: origin,
        ...(data ? { "Content-Type": "application/json" } : {}),
        ...(token ? { Authorization: `Bearer ${token}` } : {}),
        ...(cookie ? { Cookie: cookie } : {}),
      },
      body: data ? JSON.stringify(data) : undefined,
    });
    const value = await response.json();
    assert.equal(response.status, expected, `${method} ${path}: ${value.error ?? ""}`);
    return { value, headers: response.headers };
  }

  const installationId = randomUUID();
  function accountDetails(prefix) {
    const salt = randomBytes(16);
    return {
      account: prefix + "-" + randomBytes(5).toString("hex"),
      installationId, name: "Test Mac", role: "hybrid",
      salt: salt.toString("hex"),
      verifier: pbkdf2Sync("test password 隔离", salt, 600_000, 32, "sha256").toString("hex"),
    };
  }
  const primary = accountDetails("primary");
  const secondary = accountDetails("secondary");
  const web = accountDetails("web");
  const signup = (data, expected) => api("/register", { method: "POST", data, expected });
  await signup({ ...web, account: "!bad" }, 400);
  await signup({ ...web, salt: "invalid" }, 400);
  const registered = await signup(web, 201);
  assert.match(registered.headers.get("set-cookie"), /Secure; HttpOnly; SameSite=Strict/);
  const webCookie = registered.headers.get("set-cookie").split(";")[0];
  const empty = (await api("/dashboard", { cookie: webCookie })).value;
  assert.equal(empty.account, web.account);
  assert.deepEqual(empty.devices, []);
  await signup(web, 409);
  const mac = (await api("/device/login", { method: "POST", data: web })).value;
  assert.equal((await api("/dashboard", { cookie: webCookie })).value.monitorDeviceId, mac.device.id);
  await api("/device", { method: "DELETE", token: mac.token });
  await api("/logout", { method: "POST", cookie: webCookie });
  await api("/dashboard", { cookie: webCookie, expected: 401 });

  const first = (await api("/device/register", { method: "POST", data: primary, expected: 201 })).value;
  const other = (await api("/device/register", { method: "POST", data: secondary, expected: 201 })).value;
  assert.notEqual(first.device.id, other.device.id);
  assert.notEqual(first.token, other.token);
  await api("/device/register", { method: "POST", data: primary, expected: 409 });
  await api("/device/login", { method: "POST", data: { ...primary, verifier: "0".repeat(64) }, expected: 401 });
  const salt = (await api("/account/salt", { method: "POST", data: { account: primary.account } })).value;
  assert.equal(salt.salt, primary.salt);
  const { headers } = await api("/login", {
    method: "POST", data: { account: secondary.account, verifier: secondary.verifier },
  });
  const cookie = headers.get("set-cookie").split(";")[0];

  const now = Date.now();
  await api("/snapshots", { method: "POST", token: first.token, data: {
    reportedAt: now, providers: [{
      provider: "codex", attemptedAt: now, fetchedAt: now,
      windows: [{ kind: "weekly", usedPercent: 42, resetsAt: now + 96 * 3_600_000 }],
    }],
  } });
  const switchRole = (role, expected = 200) => api("/device/role", {
    method: "POST", token: first.token, data: { role, id: other.device.id }, expected,
  });
  await switchRole("collector", 400);
  assert.deepEqual((await switchRole("viewer")).value, { id: first.device.id, role: "viewer" });
  assert.equal((await api("/dashboard", { token: first.token })).value.monitorDeviceId, null);
  assert.equal((await api("/dashboard", { token: other.token })).value.devices[0].role, "hybrid");
  await api("/snapshots", { method: "POST", token: first.token, data: { reportedAt: now, providers: [] }, expected: 403 });
  assert.deepEqual((await switchRole("hybrid")).value, { id: first.device.id, role: "hybrid" });
  assert.equal((await api("/dashboard", { token: first.token })).value.monitorDeviceId, first.device.id);
  const viewer = (await api("/device/login", {
    method: "POST", data: { ...primary, role: "viewer", installationId: randomUUID() },
  })).value;
  assert.equal(viewer.device.role, "viewer");
  await api("/snapshots", { method: "POST", token: viewer.token, data: { reportedAt: now, providers: [] }, expected: 403 });
  const board = (await api("/dashboard", { token: viewer.token })).value;
  assert.equal(board.devices.find(item => item.id === first.device.id).providers[0].windows[0].usedPercent, 42);
  assert.deepEqual((await api("/dashboard", { token: other.token })).value.devices.map(item => item.id), [other.device.id]);
  assert.deepEqual((await api("/dashboard", { cookie })).value.devices.map(item => item.id), [other.device.id]);
  const history = `/history?deviceId=${first.device.id}&provider=codex&kind=weekly`;
  assert.deepEqual((await api(history, { cookie })).value.points, []);
  await api(`/devices/${first.device.id}`, { method: "DELETE", cookie, expected: 404 });

  await api("/device/sign-out", { method: "POST", token: first.token, data: { installationId } });
  await api("/dashboard", { token: first.token, expected: 401 });
  await switchRole("hybrid", 401);
  const paused = (await api("/dashboard", { token: viewer.token })).value;
  assert.ok(paused.devices.find(item => item.id === first.device.id).signedOutAt);
  assert.equal(paused.monitorDeviceId, null);
  const resumed = (await api("/device/login", { method: "POST", data: primary })).value;
  assert.equal(resumed.device.id, first.device.id);
  assert.notEqual(resumed.token, first.token);
  const restored = (await api("/dashboard", { token: resumed.token })).value.devices.find(item => item.id === first.device.id);
  assert.equal(restored.signedOutAt, null);
  assert.equal(restored.providers[0].windows[0].usedPercent, 42);

  const switched = (await api("/device/login", { method: "POST", data: { ...primary, role: "viewer" } })).value;
  assert.equal(switched.device.id, resumed.device.id);
  await api("/dashboard", { token: resumed.token, expected: 401 });
  await api("/snapshots", { method: "POST", token: switched.token, data: { reportedAt: now, providers: [] }, expected: 403 });
  assert.equal((await api("/dashboard", { token: switched.token })).value.monitorDeviceId, null);
  for (const token of [switched.token, viewer.token, other.token]) {
    await api("/device", { method: "DELETE", token });
  }
  await api("/logout", { method: "POST", cookie });
});
