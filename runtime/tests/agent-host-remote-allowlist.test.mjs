// The DSH Go HostTunnel must expose only the same remote RPC surface as the
// canonical plugin; local-only Host APIs stay unreachable from paired clients.
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { isAllowedRemoteEndpoint } from '../agent-host/lib/remote/remote-allowlist.js';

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
