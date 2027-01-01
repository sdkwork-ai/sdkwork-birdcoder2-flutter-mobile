// The Birdcoder HostTunnel must expose only the same remote RPC surface as the
// canonical plugin; local-only Host APIs stay unreachable from paired clients.
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { isAllowedRemoteEndpoint } from '../agent-host/lib/remote/remote-allowlist.js';
import { admitRemoteFrames, allowedFeed } from '../agent-host/lib/remote/host-tunnel.js';

test('HostTunnel allows remote conversation and workspace endpoints only', () => {
  for (const endpoint of [
    '$events',
    'session/list',
    'session/follow',
    'session/prompt',
    'session/control',
    'session/page',
    'workspace/follow',
    'workspaceFiles/list',
    'workspaceFiles/stat',
    'workspaceFiles/readBytes',
    'workspaceFiles/changes',
    'fileUploads/upload',
    'agentBackends/call',
    'agentBackends/watch',
    'terminal/follow',
    'hostTerminal/capabilities',
  ]) {
    assert.equal(isAllowedRemoteEndpoint(endpoint), true, endpoint);
  }
  for (const endpoint of [
    'account/getState',
    'account/signOut',
    'dynamicCordisRunner/inventory',
    'pluginManager/inspect',
    'internal/secret',
    '../dsh-go/v1/plugin-config',
    '',
    undefined,
  ]) {
    assert.equal(isAllowedRemoteEndpoint(endpoint), false, String(endpoint));
  }
});

test('HostTunnel fences Hive guests while keeping direct AgentChannel session feeds', () => {
  assert.equal(allowedFeed('node/hive'), true);
  assert.equal(allowedFeed('node/t/room'), true);
  assert.equal(allowedFeed('node/s/session-1'), false);

  const denied = [];
  const admitted = admitRemoteFrames([
    ['open', 1, 'node/s/session-1'],
    ['open', 2, 'node/t/room'],
    ['data', 3, null, []],
  ], true, frame => denied.push(frame));
  assert.deepEqual(admitted, [
    ['open', 2, 'node/t/room'],
    ['data', 3, null, []],
  ]);
  assert.deepEqual(denied, [['data', 1, null]]);

  // A guest with no reply callback still must not reach a private feed.
  assert.deepEqual(admitRemoteFrames([['open', 4, 'node/s/private']], true), []);

  // Direct agent-channel links follow the Host session feed (s/...).
  assert.deepEqual(admitRemoteFrames([['open', 5, 'node/s/session-1']], false), [
    ['open', 5, 'node/s/session-1'],
  ]);
});
