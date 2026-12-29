import 'package:dsh_app/remote/iam/iam_runtime.dart';
import 'package:flutter_test/flutter_test.dart';

/// The startup gate keeps protected routes unmounted until a complete
/// dual-token session exists, and a partial or failed restore stays anonymous
/// (sdkwork-specs `IAM_LOGIN_INTEGRATION_SPEC` sections 4 and 5).
void main() {
  late Map<String, String> stored;
  late IamRuntime runtime;

  IamRuntime build({Map<String, String>? seed}) {
    stored = {...?seed};
    return IamRuntime.create(
      read: (key) async => stored[key],
      write: (key, value) async {
        if (value == null) {
          stored.remove(key);
        } else {
          stored[key] = value;
        }
      },
      delete: (key) async => stored.remove(key),
    );
  }

  const complete = <String, String>{
    IamSessionKeys.accessToken: 'access',
    IamSessionKeys.authToken: 'auth',
    IamSessionKeys.userId: 'user-1',
    IamSessionKeys.tenantId: '100001',
  };

  tearDown(() => runtime.contextStore.clear());

  test('no stored session leaves the gate anonymous', () async {
    runtime = build();
    expect(runtime.hasSession, isFalse);
    expect(runtime.contextStore.current, isNull);
  });

  test('a partial stored record is cleared instead of half-signing-in', () async {
    runtime = build(
      seed: const {IamSessionKeys.accessToken: 'access', IamSessionKeys.authToken: 'auth'},
    );
    await runtime.clearSession();
    expect(runtime.contextStore.current, isNull);
    expect(stored, isEmpty);
  });

  test('establishSession commits tokens and context together', () async {
    runtime = build();
    await runtime.establishSession(
      accessToken: complete[IamSessionKeys.accessToken]!,
      authToken: complete[IamSessionKeys.authToken]!,
      userId: complete[IamSessionKeys.userId]!,
      tenantId: complete[IamSessionKeys.tenantId]!,
    );
    expect(runtime.hasSession, isTrue);
    final context = runtime.contextStore.current!;
    expect(context.userId, 'user-1');
    expect(context.tenantId, '100001');
    expect(stored[IamSessionKeys.userId], 'user-1');
  });

  test('an incomplete session is rejected before anything is written', () async {
    runtime = build();
    await expectLater(
      runtime.establishSession(accessToken: 'access', authToken: '', userId: 'user-1', tenantId: '100001'),
      throwsA(isA<StateError>()),
    );
    expect(runtime.hasSession, isFalse);
    expect(stored, isEmpty);
  });

  test('clearSession drops every persisted session field', () async {
    runtime = build();
    await runtime.establishSession(
      accessToken: 'access',
      authToken: 'auth',
      userId: 'user-1',
      tenantId: '100001',
      sessionId: 'session-1',
    );
    await runtime.clearSession();
    expect(runtime.hasSession, isFalse);
    for (final key in IamSessionKeys.all) {
      expect(stored.containsKey(key), isFalse, reason: '$key must be cleared');
    }
  });

  test('session commits and clears notify the auth gate', () async {
    runtime = build();
    var changes = 0;
    runtime.addListener(() => changes++);
    await runtime.establishSession(
      accessToken: 'access',
      authToken: 'auth',
      userId: 'user-1',
      tenantId: '100001',
    );
    await runtime.clearSession();
    expect(changes, 2);
  });
}
