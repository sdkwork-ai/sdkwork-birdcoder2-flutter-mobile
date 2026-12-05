import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sdkwork_iam_app_sdk/sdkwork_iam_app_sdk.dart';
import 'package:sdkwork_iam_flutter_mobile_auth/sdkwork_iam_flutter_mobile_auth.dart';

import '../../secrets/secure_storage.dart';
import '../../state/credential_recovery.dart';
import 'iam_runtime.dart';

/// The one IAM runtime of this app: one token manager, one context store, and
/// the Keystore/HUKS-backed storage the session is mirrored into.
///
/// [IamRuntime.initialize] must complete before the first login screen builds,
/// so [iamAuthGateProvider] waits for it.
final iamRuntimeProvider = FutureProvider<IamRuntime>((ref) async {
  final storage = ref.watch(credentialStorageProvider);
  final runtime = buildIamRuntime(storage);
  await runtime.initialize();
  return runtime;
});

/// The generated IAM app-api client, constructed once the bootstrap
/// `Access-Token` is known.
///
/// Every login, session, refresh and logout call goes through this client; the
/// app must never issue raw `/auth/*` requests or assemble token headers
/// (sdkwork-specs `IAM_LOGIN_INTEGRATION_SPEC` section 5).
final iamAppSdkClientProvider = Provider<SdkworkAppClient>((ref) {
  final runtime = ref.watch(iamRuntimeProvider).requireValue;
  final client = SdkworkAppClient.withBaseUrl(
    baseUrl: runtime.environment.appApiBaseUrl,
    accessToken: runtime.bootstrapAccessToken,
  );
  ref.onDispose(client.close);
  return client;
});

/// [IamFlutterMobileAuthDataSource] over the generated app SDK.
///
/// Credential-entry calls send only the public bootstrap `Access-Token`: no
/// user session, API key or context-projection header may select the tenant
/// (sdkwork-specs `IAM_LOGIN_INTEGRATION_SPEC` section 5.1).
class IamAuthDataSource implements IamFlutterMobileAuthDataSource {
  IamAuthDataSource({required this._client, required this._runtime});

  final SdkworkAppClient _client;
  final IamRuntime _runtime;

  @override
  IamFlutterMobileAuthSession? get currentSession {
    final context = _runtime.contextStore.current;
    if (context == null || !context.isComplete) return null;
    return IamFlutterMobileAuthSession(
      accessToken: context.accessToken,
      authToken: context.authToken,
      refreshToken: context.refreshToken,
      sessionId: context.sessionId,
      userId: context.userId,
      tenantId: context.tenantId,
      organizationId: context.organizationId,
      loginScope: context.loginScope,
    );
  }

  @override
  Future<IamFlutterMobileLoginResult> signInWithPassword({
    required String password,
    required String username,
  }) async {
    final data = await _credentialEntry(
      () => _client.auth.sessionsCreate(AppbaseSessionCreateCommand(password: password, username: username)),
    );
    final challenge = parseIamLoginContextSelectionChallenge(data);
    if (challenge != null) return IamFlutterMobileLoginContextSelectionRequiredResult(challenge);
    return IamFlutterMobileLoginSessionResult(await _commit(data));
  }

  @override
  Future<IamFlutterMobileAuthSession> selectLoginContext(Map<String, String> body) async {
    final continuationToken = body['continuationToken']?.trim();
    if (continuationToken == null || continuationToken.isEmpty) {
      throw const FormatException('A continuation token is required.');
    }
    final data = await _credentialEntry(() => _client.auth.sessionsLoginContextSelectionCreate(body));
    // A second challenge is not a final session and must fail closed.
    if (parseIamLoginContextSelectionChallenge(data) != null) {
      throw StateError('Login-context selection returned another challenge instead of a session.');
    }
    return _commit(data);
  }

  @override
  Future<void> requestPasswordResetCode(String account) =>
      _client.auth.passwordResetRequestsCreate(<String, dynamic>{'account': account});

  @override
  Future<void> resetPassword(IamFlutterMobileAuthResetDraft draft) => _client.auth.passwordResetsCreate(<String, dynamic>{
    'account': draft.account.trim(),
    'code': draft.code.trim(),
    'confirmPassword': draft.confirmPassword,
    'newPassword': draft.newPassword,
  });

  @override
  Future<void> signOut() async {
    try {
      await _client.auth.sessionsCurrentDelete();
    } catch (_) {
      // Local credentials are cleared even when server-side sign-out fails.
    }
    await _runtime.clearSession();
  }

  Future<IamFlutterMobileAuthSession> _commit(Map<String, dynamic> data) async {
    final session = parseIamFlutterMobileAuthSession(data);
    // Session side effects are ordered: validate the payload, persist the
    // tokens, write the context, then sync the token manager (section 5).
    await _runtime.establishSession(
      accessToken: session.accessToken!,
      authToken: session.authToken!,
      refreshToken: session.refreshToken,
      userId: session.userId!,
      tenantId: session.tenantId!,
      organizationId: session.organizationId,
      loginScope: session.loginScope,
      sessionId: session.sessionId,
    );
    return session;
  }

  Future<Map<String, dynamic>> _credentialEntry(Future<SdkWorkResourceResponse?> Function() request) async {
    final bootstrap = _runtime.bootstrapAccessToken;
    if (bootstrap == null) throw StateError('The bootstrap credential is unavailable.');
    _client.setAccessToken(bootstrap);
    _client.setAuthToken('');
    try {
      final data = (await request())?.data;
      if (data is Map) return Map<String, dynamic>.from(data);
      throw StateError('The sign-in response carried no data object.');
    } catch (_) {
      if (!_runtime.hasSession) _runtime.restoreBootstrapAccessToken();
      rethrow;
    }
  }
}

/// Keeps [AppSecureStorage] (Android Keystore / HarmonyOS HUKS) as the one
/// place session tokens are persisted, instead of a second plaintext store.
IamRuntime buildIamRuntime(AppSecureStorage storage) => IamRuntime.create(
  read: (key) => storage.read(key: key),
  write: (key, value) => storage.write(key: key, value: value),
  delete: (key) => storage.delete(key: key),
);
