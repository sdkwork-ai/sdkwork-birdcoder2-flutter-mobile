// Device realtime presence keeps IAM-registered Hosts online in the SDKWork
// app-api device directory (`online` comes from the realtime instance store).
import assert from 'node:assert/strict';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { generateKey } from '../agent-host/lib/gateway/noise.js';
import { HostPresence, deviceRealtimeUrl } from '../agent-host/lib/remote/host-presence.js';
import { RemoteManager } from '../agent-host/lib/remote/manager.js';

class FakeSocket {
  static instances = [];
  readyState = 0;
  listeners = new Map();
  sent = [];
  closed = false;

  constructor(url) {
    this.url = url;
    FakeSocket.instances.push(this);
  }

  addEventListener(type, listener) {
    const list = this.listeners.get(type) ?? [];
    list.push(listener);
    this.listeners.set(type, list);
  }

  emit(type, event = {}) {
    for (const listener of this.listeners.get(type) ?? []) listener(event);
  }

  open() {
    this.readyState = 1;
    this.emit('open');
  }

  message(value) {
    this.emit('message', { data: JSON.stringify(value) });
  }

  send(data) {
    this.sent.push(data);
  }

  close(code = 1000) {
    this.closed = true;
    this.readyState = 3;
    this.emit('close', { code, reason: '' });
  }
}

test('HostPresence authenticates and pings the device realtime socket', async t => {
  FakeSocket.instances = [];
  const presence = new HostPresence({
    serverUrl: 'https://api.example.com',
    deviceId: () => 'host-device-1',
    accessToken: async () => 'device-token',
    enabled: () => true,
    createSocket: url => new FakeSocket(url),
  });
  t.after(() => presence.stop());
  presence.apply();
  await Promise.resolve();
  await Promise.resolve();
  assert.equal(FakeSocket.instances.length, 1);
  const socket = FakeSocket.instances[0];
  assert.equal(socket.url, deviceRealtimeUrl('https://api.example.com'));
  assert.equal(socket.url, 'wss://api.example.com/app/v3/api/ai/devices/realtime/ws');
  socket.open();
  const auth = JSON.parse(socket.sent[0]);
  assert.equal(auth.type, 'auth.init');
  assert.equal(auth.deviceId, 'host-device-1');
  assert.equal(auth.accessToken, 'device-token');
  assert.equal(auth.surface, 'host');
  assert.equal(auth.protocolVersion, 1);
  assert.match(auth.instanceId, /^[0-9a-f-]{36}$/);
  socket.message({ v: 1, seq: 0, type: 'auth.ok', heartbeatIntervalMs: 5000 });
  assert.deepEqual(JSON.parse(socket.sent.at(-1)), { v: 1, type: 'ping' });
});

test('RemoteServerApi keeps legacy credentials on legacy routes despite an IAM session', async () => {
  const calls = [];
  const fetchImpl = async (url, init) => {
    calls.push({ url: String(url), method: init.method });
    if (String(url).endsWith('/api/v1/devices')) return new Response(JSON.stringify({ items: [] }), { status: 200, headers: { 'content-type': 'application/json' } });
    if (String(url).endsWith('/api/v1/auth/refresh')) {
      return new Response(JSON.stringify({
        accessToken: 'a'.repeat(32), accessTokenExpiresAt: Date.now() + 3600_000,
        refreshToken: 'r'.repeat(32), refreshTokenExpiresAt: Date.now() + 86400_000,
      }), { status: 200, headers: { 'content-type': 'application/json' } });
    }
    return new Response('{}', { status: 404, headers: { 'content-type': 'application/json' } });
  };
  const { RemoteServerApi } = await import('../agent-host/lib/remote/server-api.js');
  const api = new RemoteServerApi('https://legacy.example.com', { fetchImpl });
  api.setIamSession({ authToken: 'iam-auth', accessToken: 'iam-access' });
  api.setAccountProvider('pairing');
  await api.listDevices('device-token');
  await api.refreshTokens('device-1', 'refresh-token');
  assert.deepEqual(calls.map(call => new URL(call.url).pathname), ['/api/v1/devices', '/api/v1/auth/refresh']);

  api.setAccountProvider('sdkwork-iam');
  api.setIamSession(null);
  await assert.rejects(() => api.listDevices('device-token'), error => error.code === 'ACCOUNT_AUTH_REQUIRED');
  await assert.rejects(() => api.refreshTokens('device-2', 'refresh-token'), error => {
    assert.ok(calls.at(-1).url.endsWith('/app/v3/api/ai/devices/refresh'));
    return true;
  });
});

test('RemoteServerApi treats numeric ProblemDetail 404s as absent legacy routes', async () => {
  const { RemoteServerApi } = await import('../agent-host/lib/remote/server-api.js');
  const json = (body, status = 200) => new Response(JSON.stringify(body), { status, headers: { 'content-type': 'application/json' } });
  const fetchImpl = async url => {
    const path = new URL(url).pathname;
    if (path === '/api/v1/routing/hosts/host-1') {
      return json({ code: 40401, title: 'Not Found', detail: 'route not found', status: 404 }, 404);
    }
    if (path === '/api/v1/device-memberships/host-1') {
      return json({ code: 40401, title: 'Not Found', detail: 'route not found', status: 404 }, 404);
    }
    return json({}, 500);
  };
  const api = new RemoteServerApi('https://api.example.com', { fetchImpl });
  assert.equal(await api.discoverHostGateway('device-token', 'host-1'), 'https://api.example.com');
  await assert.rejects(() => api.revokeMembership('device-token', 'host-1'), error => {
    assert.equal(error.code, 'NOT_FOUND');
    assert.equal(error.status, 404);
    return true;
  });
});

test('RemoteManager opens host presence after an IAM sign-in', async t => {
  FakeSocket.instances = [];
  const fetched = [];
  const fetchImpl = async (url) => {
    fetched.push(String(url));
    const path = new URL(url).pathname;
    if (path === '/app/v3/api/ai/devices/register') {
      return new Response(JSON.stringify({
        accessToken: `acc-${Math.random().toString(36).slice(2).padEnd(20, 'x')}`,
        accessTokenExpiresAt: Date.now() + 3600_000,
        refreshToken: `ref-${Math.random().toString(36).slice(2).padEnd(20, 'x')}`,
        refreshTokenExpiresAt: Date.now() + 86400_000,
      }), { status: 200, headers: { 'content-type': 'application/json' } });
    }
    return new Response(JSON.stringify({}), { status: 404, headers: { 'content-type': 'application/json' } });
  };
  const dataRoot = mkdtempSync(join(tmpdir(), 'agent-host-presence-'));
  t.after(() => rmSync(dataRoot, { recursive: true, force: true }));
  const manager = new RemoteManager({
    dataRoot,
    hub: {},
    gateway: { key: generateKey(), name: 'presence-host', id: 'gw-1' },
    dsh: null,
    fetchImpl,
    webSocketFactory: url => new FakeSocket(url),
  });
  t.after(() => manager.close());
  const state = await manager.setIamSession(
    { authToken: 'iam-auth', accessToken: 'iam-access' },
    { serverUrl: 'http://127.0.0.1:9', account: 'user-1' },
  );
  await Promise.resolve();
  await Promise.resolve();
  assert.ok(fetched.some(url => url.endsWith('/app/v3/api/ai/devices/register')));
  assert.equal(state.provider, 'sdkwork-iam');
  const presenceSockets = FakeSocket.instances.filter(socket => socket.url.includes('/app/v3/api/ai/devices/realtime/ws'));
  assert.equal(presenceSockets.length, 1);
  presenceSockets[0].open();
  const auth = JSON.parse(presenceSockets[0].sent[0]);
  assert.equal(auth.type, 'auth.init');
  assert.equal(auth.deviceId, state.hostDeviceId);
  assert.equal(auth.surface, 'host');
});
