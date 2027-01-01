import 'dart:convert';

import 'package:dsh_app/remote/iam/iam_remote_session.dart';
import 'package:dsh_app/remote/iam/iam_runtime.dart';
import 'package:dsh_app/remote/relay/dsh_remote_backend.dart';
import 'package:dsh_app/remote/secret_store.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../packages/dsh_remote/test/support/fake_remote.dart';

IamRuntime _runtime() => IamRuntime.create(read: (_) async => null, write: (_, _) async {}, delete: (_) async {});

void main() {
  test('syncs the IAM dual-token session into the Remote backend and local host', () async {
    final server = await FakeRemoteServer.start();
    server.addIamSession('iam-auth-token', 'iam-access-token');
    final secrets = MemorySecretStore();
    final backend = DshRemoteRelayBackend(secrets: secrets, serverUrl: server.url, direct: false);
    addTearDown(server.close);
    addTearDown(backend.close);
    final runtime = _runtime();
    addTearDown(runtime.clearSession);
    await runtime.establishSession(
      accessToken: 'iam-access-token',
      authToken: 'iam-auth-token',
      userId: 'user-1',
      tenantId: '100001',
      organizationId: '0',
      loginScope: 'TENANT',
      sessionId: 'session-1',
    );
    final localHost = <String?>[];
    await syncIamRemoteSession(
      runtime,
      backend: backend,
      invalidateRemoteAccount: () {},
      syncLocalHost: ({authToken, accessToken, account, serverUrl, scope}) async {
        localHost.add('$authToken|$accessToken|$account|$serverUrl|$scope');
      },
    );
    expect(server.requests, contains('POST /app/v3/api/ai/devices/register'));
    expect((await backend.currentUser())?.id, isNotEmpty);
    expect(backend.account.hasIamSession, isTrue);
    expect(localHost, ['iam-auth-token|iam-access-token|user-1|${server.url.origin}|100001|0|user-1']);
    final stored = secrets.values.values.join();
    expect(stored, isNot(contains('iam-auth-token')));
    expect(stored, isNot(contains('iam-access-token')));

    await runtime.clearSession();
    await syncIamRemoteSession(
      runtime,
      backend: backend,
      invalidateRemoteAccount: () {},
      syncLocalHost: ({authToken, accessToken, account, serverUrl, scope}) async {
        localHost.add('cleared');
      },
    );
    expect(backend.account.hasIamSession, isFalse);
    expect(localHost.last, 'cleared');
  });

  test('keeps a legacy remote account and clears the local host IAM session', () async {
    final server = await FakeRemoteServer.start();
    server.addIamSession('iam-auth-token', 'iam-access-token');
    final secrets = MemorySecretStore();
    final backend = DshRemoteRelayBackend(secrets: secrets, serverUrl: server.url, direct: false);
    addTearDown(server.close);
    addTearDown(backend.close);
    await backend.account.loginWithPassword(FakeRemoteServer.account, FakeRemoteServer.password);
    final runtime = _runtime();
    addTearDown(runtime.clearSession);
    await runtime.establishSession(
      accessToken: 'iam-access-token',
      authToken: 'iam-auth-token',
      userId: 'user-1',
      tenantId: '100001',
      organizationId: '0',
      loginScope: 'TENANT',
      sessionId: 'session-1',
    );
    final localHost = <String?>[];
    await syncIamRemoteSession(
      runtime,
      backend: backend,
      invalidateRemoteAccount: () {},
      syncLocalHost: ({authToken, accessToken, account, serverUrl, scope}) async {
        localHost.add(authToken == null ? 'cleared' : '$authToken|$account|$scope');
      },
    );
    expect((await backend.currentUser())?.provider, 'password');
    expect(backend.account.hasIamSession, isFalse);
    expect(server.requests, isNot(contains('POST /app/v3/api/ai/devices/register')));
    expect(localHost, ['cleared']);
  });

  test('treats credentials saved before providers were recorded as legacy', () async {
    final server = await FakeRemoteServer.start();
    server.addIamSession('iam-auth-token', 'iam-access-token');
    final secrets = MemorySecretStore();
    final first = DshRemoteRelayBackend(secrets: secrets, serverUrl: server.url, direct: false);
    addTearDown(server.close);
    addTearDown(first.close);
    await first.account.loginWithPassword(FakeRemoteServer.account, FakeRemoteServer.password);
    final stored = secrets.values.entries.firstWhere((entry) => entry.key.endsWith('.credentials'));
    final json = (jsonDecode(stored.value) as Map).cast<String, Object?>()..remove('provider');
    secrets.values[stored.key] = jsonEncode(json);

    // Reload from a fresh store snapshot: the shared sign-in state keys off
    // the same store object and would carry the in-memory provider over.
    final reopened = MemorySecretStore({...secrets.values});
    final backend = DshRemoteRelayBackend(secrets: reopened, serverUrl: server.url, direct: false);
    addTearDown(backend.close);
    final runtime = _runtime();
    addTearDown(runtime.clearSession);
    await runtime.establishSession(
      accessToken: 'iam-access-token',
      authToken: 'iam-auth-token',
      userId: 'user-1',
      tenantId: '100001',
      organizationId: '0',
      loginScope: 'TENANT',
      sessionId: 'session-1',
    );
    final localHost = <String?>[];
    await syncIamRemoteSession(
      runtime,
      backend: backend,
      invalidateRemoteAccount: () {},
      syncLocalHost: ({authToken, accessToken, account, serverUrl, scope}) async {
        localHost.add(authToken == null ? 'cleared' : '$authToken|$account|$scope');
      },
    );
    expect((await backend.currentUser())?.provider, isNull);
    expect(backend.account.hasIamSession, isFalse);
    expect(server.requests, isNot(contains('POST /app/v3/api/ai/devices/register')));
    expect(localHost, ['cleared']);
  });
}
