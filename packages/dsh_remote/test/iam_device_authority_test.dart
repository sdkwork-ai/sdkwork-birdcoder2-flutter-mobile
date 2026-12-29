import 'dart:convert';

import 'package:dsh_remote/dsh_remote.dart';
import 'package:test/test.dart';

import 'support/fake_remote.dart';

const _hostIdentityKey = 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA';

void main() {
  late FakeRemoteServer server;
  late MemorySecretStore secrets;
  late RemoteAccount account;

  setUp(() async {
    server = await FakeRemoteServer.start();
    server.addIamSession('iam-auth-token', 'iam-access-token');
    secrets = MemorySecretStore();
    account = RemoteAccount(secrets: secrets, serverUrl: server.url);
  });

  tearDown(() async {
    await account.close();
    await server.close();
  });

  Map<String, Object?> storedCredentials() {
    final raw = secrets.values.entries.firstWhere((entry) => entry.key.endsWith('.credentials')).value;
    return (jsonDecode(raw) as Map).cast<String, Object?>();
  }

  void seedHost() {
    server.devices['host-1'] = FakeDevice({
      'deviceId': 'host-1',
      'name': 'Studio workstation',
      'role': 'host',
      'platform': 'windows',
      'identityKey': _hostIdentityKey,
      'clientVersion': '0.6.14',
      'harnessVersion': '0.2.0',
    });
  }

  test('app-api device registration uses the IAM dual-token authority', () async {
    final api = RemoteServerApi(server.url);
    addTearDown(api.close);
    final descriptor = DeviceDescriptor(
      deviceId: '0198f7c0-1234-7abc-8def-0123456789ab',
      name: 'Pixel',
      role: 'client',
      platform: 'dsh-app-android',
      identityKey: _hostIdentityKey,
      clientVersion: '0.6.14',
    );
    final tokens = await api.registerIamDevice(
      descriptor,
      const IamSessionTokens(authToken: 'iam-auth-token', accessToken: 'iam-access-token'),
    );
    expect(tokens.accessToken, isNotEmpty);
    expect(tokens.refreshToken, isNot(tokens.accessToken));
    expect(server.requests, contains('POST /app/v3/api/ai/devices/register'));
    expect(server.devices[descriptor.deviceId]!.role, 'client');

    server.iamProblemErrors = true;
    await expectLater(
      api.registerIamDevice(descriptor, const IamSessionTokens(authToken: 'bad', accessToken: 'bad')),
      throwsA(
        isA<RemoteApiException>().having((e) => e.code, 'code', 'AUTH_INVALID').having((e) => e.status, 'status', 401),
      ),
    );
  });

  test('an IAM session registers the device without persisting the IAM tokens', () async {
    final user = await account.signInWithIamSession(
      const IamSessionTokens(authToken: 'iam-auth-token', accessToken: 'iam-access-token'),
      account: 'user-1',
    );
    expect(user.provider, 'sdkwork-iam');
    expect(user.account, 'user-1');
    expect(server.requests, contains('POST /app/v3/api/ai/devices/register'));
    expect(server.devices[user.deviceId]!.descriptor['role'], 'client');
    expect(server.devices[user.deviceId]!.descriptor.containsKey('harnessVersion'), isFalse);
    final stored = secrets.values.values.join();
    expect(stored, isNot(contains('iam-auth-token')));
    expect(stored, isNot(contains('iam-access-token')));

    seedHost();
    final hosts = await account.listHosts();
    expect(hosts.single.id, 'host-1');
    expect(hosts.single.name, 'Studio workstation');
    expect(hosts.single.identityKey, _hostIdentityKey);
    expect(hosts.single.online, isFalse);
    expect(server.requests, contains('GET /app/v3/api/ai/devices'));
    expect(server.requests, contains('GET /app/v3/api/ai/devices/host-1'));
  });

  test('device refresh uses the app-api authority endpoint', () async {
    final user = await account.signInWithIamSession(
      const IamSessionTokens(authToken: 'iam-auth-token', accessToken: 'iam-access-token'),
      account: 'user-1',
    );
    final before = await account.accessToken();
    server.expireAccessTokens(deviceId: user.deviceId);
    final after = await account.accessToken(forceRefresh: true);
    expect(after, isNot(before));
    expect(server.requests, contains('POST /app/v3/api/ai/devices/refresh'));
    expect(server.refreshCount, 1);
  });

  test('a rejected refresh re-registers the same identity from the IAM session', () async {
    final user = await account.signInWithIamSession(
      const IamSessionTokens(authToken: 'iam-auth-token', accessToken: 'iam-access-token'),
      account: 'user-1',
    );
    final stored = storedCredentials();
    final identityKey = server.devices[user.deviceId]!.descriptor['identityKey'];
    final api = RemoteServerApi(server.url);
    addTearDown(api.close);
    // Consume the account's refresh token elsewhere: the next rotation by the
    // account is refused as a reused token.
    await api.refreshIamDevice(user.deviceId, stored['refreshToken']! as String);
    server.requests.clear();

    final renewed = await account.accessToken(forceRefresh: true);
    expect(renewed, isNotEmpty);
    expect(server.requests, contains('POST /app/v3/api/ai/devices/refresh'));
    expect(server.requests, contains('POST /app/v3/api/ai/devices/register'));
    expect(server.devices[user.deviceId]!.revoked, isFalse);
    expect(server.devices[user.deviceId]!.descriptor['identityKey'], identityKey);
  });

  test('logout revokes the device through the app-api authority', () async {
    final user = await account.signInWithIamSession(
      const IamSessionTokens(authToken: 'iam-auth-token', accessToken: 'iam-access-token'),
      account: 'user-1',
    );
    await account.logout();
    expect(server.requests, contains('DELETE /app/v3/api/ai/devices/${user.deviceId}'));
    expect(server.devices[user.deviceId]!.revoked, isTrue);
    expect(await account.currentUser(), isNull);
  });

  test('a changed IAM login scope re-registers the device and keeps the scope across refresh', () async {
    final first = await account.signInWithIamSession(
      const IamSessionTokens(authToken: 'iam-auth-token', accessToken: 'iam-access-token'),
      account: 'user-1',
      scope: 'tenant-1|0|user-1',
    );
    expect(storedCredentials()['iamScope'], 'tenant-1|0|user-1');
    server.requests.clear();

    // Rotating tokens inside the same login scope keeps the stored device.
    await account.signInWithIamSession(
      const IamSessionTokens(authToken: 'iam-auth-token', accessToken: 'iam-access-token'),
      account: 'user-1',
      scope: 'tenant-1|0|user-1',
    );
    expect(server.requests, isNot(contains('POST /app/v3/api/ai/devices/register')));

    // A different organization/tenant is a new principal: register again.
    final changed = await account.signInWithIamSession(
      const IamSessionTokens(authToken: 'iam-auth-token', accessToken: 'iam-access-token'),
      account: 'user-1',
      scope: 'tenant-1|org-2|user-1',
    );
    expect(changed.deviceId, first.deviceId);
    expect(server.requests, contains('POST /app/v3/api/ai/devices/register'));
    expect(storedCredentials()['iamScope'], 'tenant-1|org-2|user-1');

    // A device token refresh preserves the scope that issued the credentials.
    server.expireAccessTokens(deviceId: changed.deviceId);
    await account.accessToken(forceRefresh: true);
    expect(storedCredentials()['iamScope'], 'tenant-1|org-2|user-1');
  });

  test('legacy device credentials keep legacy routes when an IAM session is also present', () async {
    final user = await account.loginWithPassword(FakeRemoteServer.account, FakeRemoteServer.password);
    expect(user.provider, 'password');
    account.setIamSession(const IamSessionTokens(authToken: 'iam-auth-token', accessToken: 'iam-access-token'));
    seedHost();
    server.requests.clear();
    final hosts = await account.listHosts();
    expect(hosts.single.id, 'host-1');
    expect(server.requests, contains('GET /api/v1/devices'));
    expect(server.requests, contains('GET /api/v1/devices/host-1'));
    expect(server.requests, isNot(contains('GET /app/v3/api/ai/devices')));

    server.requests.clear();
    server.expireAccessTokens(deviceId: user.deviceId);
    await account.accessToken(forceRefresh: true);
    expect(server.requests, contains('POST /api/v1/auth/refresh'));
    expect(server.requests, isNot(contains('POST /app/v3/api/ai/devices/refresh')));
  });
}
