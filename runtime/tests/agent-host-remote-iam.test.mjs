// Contract tests for the SDKWork app-api device authority used by the
// embedded ds-harness-remote client:
//   POST /app/v3/api/ai/devices/register
//   POST /app/v3/api/ai/devices/refresh
//   GET  /app/v3/api/ai/devices
//   GET  /app/v3/api/ai/devices/{deviceId}
//   DELETE /app/v3/api/ai/devices/{deviceId}
import assert from 'node:assert/strict';
import { randomBytes } from 'node:crypto';
import { mkdtempSync, readFileSync, rmSync } from 'node:fs';
import http from 'node:http';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { generateKey } from '../agent-host/lib/gateway/noise.js';
import { RemoteManager } from '../agent-host/lib/remote/manager.js';
import { RemoteServerApi } from '../agent-host/lib/remote/server-api.js';
import { toBase64Url, uuidV7 } from '../agent-host/lib/remote/protocol.js';

const IAM_AUTH = 'iam-auth-token';
const IAM_ACCESS = 'iam-access-token';

async function startDeviceAuthority() {
  const devices = new Map();
  const tokens = new Map();
  const requests = [];
  const state = { problemErrors: false };
  const secret = () => randomBytes(32).toString('base64url');
  const issue = deviceId => {
    const access = `acc-${secret()}`;
    const refresh = `ref-${secret()}`;
    const accessExpires = Date.now() + 3600_000;
    const refreshExpires = Date.now() + 30 * 86400_000;
    tokens.set(access, { kind: 'access', deviceId, expiresAt: accessExpires, used: false });
    tokens.set(refresh, { kind: 'refresh', deviceId, expiresAt: refreshExpires, used: false });
    return {
      accessToken: access,
      accessTokenExpiresAt: accessExpires,
      refreshToken: refresh,
      refreshTokenExpiresAt: refreshExpires,
    };
  };
  const json = (res, status, body) => {
    const bytes = Buffer.from(JSON.stringify(body));
    res.writeHead(status, { 'content-type': 'application/json', 'content-length': bytes.length });
    res.end(bytes);
  };
  const error = (res, status, code) => json(res, status, {
    error: { code, message: code, retryable: status >= 500 || status === 429 },
  });
  const authorized = req => req.headers.authorization === `Bearer ${IAM_AUTH}`
    && req.headers['access-token'] === IAM_ACCESS;
  const unauthorized = res => {
    if (!state.problemErrors) return error(res, 401, 'AUTH_INVALID');
    return json(res, 401, { code: 40101, title: 'Authentication Required', detail: 'dual-token session required', status: 401 });
  };
  const server = http.createServer(async (req, res) => {
    const url = new URL(req.url, 'http://127.0.0.1');
    const path = url.pathname;
    requests.push({ method: req.method, path, headers: req.headers });
    const chunks = [];
    for await (const chunk of req) chunks.push(chunk);
    const body = chunks.length ? JSON.parse(Buffer.concat(chunks).toString('utf8')) : null;
    if (req.method === 'POST' && path === '/app/v3/api/ai/devices/refresh') {
      const recorded = tokens.get(body.refreshToken);
      if (!recorded || recorded.kind !== 'refresh' || recorded.used || recorded.deviceId !== body.deviceId) {
        return error(res, 401, 'AUTH_INVALID');
      }
      recorded.used = true;
      return json(res, 200, issue(recorded.deviceId));
    }
    if (path.startsWith('/app/v3/api/ai/devices') && !authorized(req)) return unauthorized(res);
    if (req.method === 'POST' && path === '/app/v3/api/ai/devices/register') {
      const descriptor = body.device;
      const old = devices.get(descriptor.deviceId);
      if (old?.revoked) return error(res, 403, 'DEVICE_REVOKED');
      if (old && (old.descriptor.identityKey !== descriptor.identityKey || old.descriptor.role !== descriptor.role)) {
        return error(res, 409, 'PEER_IDENTITY_MISMATCH');
      }
      devices.set(descriptor.deviceId, { descriptor, revoked: false });
      return json(res, 200, issue(descriptor.deviceId));
    }
    if (req.method === 'GET' && path === '/app/v3/api/ai/devices') {
      return json(res, 200, {
        items: [...devices.values()]
          .filter(device => !device.revoked && device.descriptor.role === 'host')
          .map(device => ({
            ...device.descriptor,
            membershipId: 'tenant:100001',
            online: false,
            lastSeenAt: 1786000000000,
          })),
        nextCursor: null,
      });
    }
    const match = /^\/app\/v3\/api\/ai\/devices\/([^/]+)$/.exec(path);
    if (match) {
      const device = devices.get(decodeURIComponent(match[1]));
      if (req.method === 'GET') {
        if (!device || device.revoked) return error(res, 404, 'DEVICE_NOT_FOUND');
        return json(res, 200, {
          ...device.descriptor,
          membershipId: 'tenant:100001',
          online: false,
          lastSeenAt: 1786000000000,
        });
      }
      if (req.method === 'DELETE') {
        if (!device) return error(res, 404, 'DEVICE_NOT_FOUND');
        if (device.revoked) return error(res, 403, 'DEVICE_REVOKED');
        device.revoked = true;
        return json(res, 200, { status: 'revoked' });
      }
    }
    return error(res, 404, 'METHOD_NOT_FOUND');
  });
  server.on('upgrade', (_req, socket) => socket.destroy());
  await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
  const { port } = server.address();
  return {
    url: `http://127.0.0.1:${port}`,
    devices,
    requests,
    state,
    close: () => new Promise(resolve => server.close(resolve)),
  };
}

function descriptor(role) {
  const keys = generateKey();
  return {
    deviceId: uuidV7(),
    name: `${role} device`,
    role,
    platform: 'linux',
    identityKey: toBase64Url(keys.publicKey),
    clientVersion: '0.6.14',
  };
}

test('RemoteServerApi uses the SDKWork app-api device authority routes', async t => {
  const authority = await startDeviceAuthority();
  t.after(() => authority.close());
  const api = new RemoteServerApi(authority.url);
  api.setIamSession({ authToken: IAM_AUTH, accessToken: IAM_ACCESS });
  api.setAccountProvider('sdkwork-iam');

  const client = descriptor('client');
  const host = descriptor('host');
  const clientTokens = await api.registerIamDevice(client);
  assert.ok(clientTokens.accessToken);
  const hostTokens = await api.registerIamDevice(host);
  assert.ok(hostTokens.refreshToken);

  const listed = await api.listDevices('device-token-is-not-used-for-iam');
  assert.deepEqual(listed.map(item => item.deviceId), [host.deviceId]);
  const peer = await api.getDeviceDescriptor('device-token-is-not-used-for-iam', host.deviceId);
  assert.equal(peer.identityKey, host.identityKey);
  assert.equal(peer.role, 'host');

  const registerCalls = authority.requests.filter(req => req.path === '/app/v3/api/ai/devices/register');
  assert.equal(registerCalls.length, 2);
  assert.equal(registerCalls[0].headers.authorization, `Bearer ${IAM_AUTH}`);
  assert.equal(registerCalls[0].headers['access-token'], IAM_ACCESS);
  const listCall = authority.requests.find(req => req.method === 'GET' && req.path === '/app/v3/api/ai/devices');
  assert.equal(listCall.headers.authorization, `Bearer ${IAM_AUTH}`);

  const refreshed = await api.refreshTokens(host.deviceId, hostTokens.refreshToken);
  assert.notEqual(refreshed.accessToken, hostTokens.accessToken);
  assert.ok(authority.requests.some(req => req.path === '/app/v3/api/ai/devices/refresh'));

  await api.revokeSelf(clientTokens.accessToken, client.deviceId);
  assert.equal(authority.devices.get(client.deviceId).revoked, true);

  authority.state.problemErrors = true;
  api.setIamSession({ authToken: 'bad', accessToken: 'bad' });
  await assert.rejects(() => api.listDevices('ignored'), error => {
    assert.equal(error.code, 'AUTH_INVALID');
    assert.equal(error.status, 401);
    return true;
  });
});

test('RemoteManager registers Host and Client roles from an IAM session', async t => {
  const authority = await startDeviceAuthority();
  t.after(() => authority.close());
  const dataRoot = mkdtempSync(join(tmpdir(), 'agent-host-iam-'));
  t.after(() => rmSync(dataRoot, { recursive: true, force: true }));
  const manager = new RemoteManager({
    dataRoot,
    hub: {},
    gateway: { key: generateKey(), name: 'test-host', id: 'gateway-1' },
    dsh: null,
  });
  t.after(() => manager.close());
  const state = await manager.setIamSession(
    { authToken: IAM_AUTH, accessToken: IAM_ACCESS },
    { serverUrl: authority.url, account: 'user-1' },
  );
  assert.equal(state.signedIn, true);
  assert.equal(state.provider, 'sdkwork-iam');
  assert.equal(state.account, 'user-1');
  assert.equal(state.serverUrl, authority.url);
  const registered = [...authority.devices.values()].map(device => device.descriptor.role).sort();
  assert.deepEqual(registered, ['client', 'host']);
  assert.ok(authority.requests.some(req => req.path === '/app/v3/api/ai/devices/register'
    && req.headers.authorization === `Bearer ${IAM_AUTH}`));
});

test('RemoteManager re-registers device roles when the IAM login scope changes', async t => {
  const authority = await startDeviceAuthority();
  t.after(() => authority.close());
  const dataRoot = mkdtempSync(join(tmpdir(), 'agent-host-iam-scope-'));
  t.after(() => rmSync(dataRoot, { recursive: true, force: true }));
  const manager = new RemoteManager({
    dataRoot,
    hub: {},
    gateway: { key: generateKey(), name: 'scope-host', id: 'gateway-scope' },
    dsh: null,
  });
  t.after(() => manager.close());
  const registers = () => authority.requests.filter(req => req.path === '/app/v3/api/ai/devices/register').length;
  const tokens = scope => ({ authToken: IAM_AUTH, accessToken: IAM_ACCESS, scope });
  const state = await manager.setIamSession(tokens('tenant-1|0|user-1'), {
    serverUrl: authority.url, account: 'user-1',
  });
  assert.equal(registers(), 2);
  assert.equal(state.signedIn, true);

  // Same login scope keeps the registered device roles.
  await manager.setIamSession(tokens('tenant-1|0|user-1'), {
    serverUrl: authority.url, account: 'user-1',
  });
  assert.equal(registers(), 2);

  // A different organization/tenant re-registers both roles under the new scope.
  await manager.setIamSession(tokens('tenant-1|org-2|user-1'), {
    serverUrl: authority.url, account: 'user-1',
  });
  assert.equal(registers(), 4);
  const persisted = JSON.parse(readFileSync(join(dataRoot, 'remote', 'account.json'), 'utf8'));
  assert.equal(persisted.iamScope, 'tenant-1|org-2|user-1');
});
