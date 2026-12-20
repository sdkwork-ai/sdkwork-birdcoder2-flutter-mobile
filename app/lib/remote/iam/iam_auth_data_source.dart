import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sdkwork_iam_app_sdk/sdkwork_iam_app_sdk.dart';
import 'package:sdkwork_iam_flutter_mobile_auth/sdkwork_iam_flutter_mobile_auth.dart';

import '../../l10n/l10n.dart';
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
class IamAuthDataSource implements IamFlutterMobileAuthDataSource, IamFlutterMobileAuthExtendedDataSource {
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
    String? accountType,
  }) async {
    final data = await _credentialEntry(
      () => _client.auth.sessionsCreate(
        _PasswordSessionCommand(
          password: password,
          username: username,
          loginScope: _loginScopeForAccountType(accountType),
        ),
      ),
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
    // A session restored at launch lives in the context store, not on this
    // client (it was seeded with the public token); sign out with the real
    // session so the server revokes the right one.
    final current = _runtime.contextStore.current;
    if (current != null && current.isComplete) {
      _client
        ..setAccessToken(current.accessToken!)
        ..setAuthToken(current.authToken!);
    }
    try {
      await _client.auth.sessionsCurrentDelete();
    } catch (_) {
      // Local credentials are cleared even when server-side sign-out fails.
    }
    await _runtime.clearSession();
    _client
      ..setAccessToken(_runtime.bootstrapAccessToken ?? '')
      ..setAuthToken('');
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
    // Credential-entry calls ran on the public application token; every later
    // IAM call this client makes belongs to the session it just established.
    _client
      ..setAccessToken(session.accessToken!)
      ..setAuthToken(session.authToken!);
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
    } catch (error) {
      if (!_runtime.hasSession) {
        _runtime.restoreBootstrapAccessToken();
        _client
          ..setAccessToken(_runtime.bootstrapAccessToken ?? '')
          ..setAuthToken('');
      }
      throw StateError(iamAuthErrorText(error));
    }
  }

  // ── Registration and verification codes (extended port) ──────────────────

  @override
  Future<IamFlutterMobileLoginResult> register(IamFlutterMobileRegisterDraft draft) async {
    final account = draft.account.trim();
    final field = switch (draft.channel) {
      'email' => 'email',
      'phone' => 'phone',
      'username' => 'username',
      _ => throw StateError('Registration needs a username, email or phone channel.'),
    };
    final body = <String, dynamic>{
      field: account,
      'password': draft.password,
      'confirmPassword': draft.confirmPassword,
      if (draft.code.trim().isNotEmpty) 'verificationCode': draft.code.trim(),
    };
    final data = await _credentialEntry(() => _client.auth.registrationsCreate(body));
    final challenge = parseIamLoginContextSelectionChallenge(data);
    if (challenge != null) return IamFlutterMobileLoginContextSelectionRequiredResult(challenge);
    return IamFlutterMobileLoginSessionResult(await _commit(data));
  }

  @override
  Future<void> requestVerificationCode({
    required String account,
    required IamFlutterMobileVerificationScene scene,
  }) async {
    await _credentialEntry(
      () => _client.auth.verificationCodeRequestsCreate(<String, dynamic>{
        'target': account.trim(),
        'scene': scene.wireName,
      }),
    );
  }

  @override
  Future<IamFlutterMobileLoginResult> signInWithCode({
    required String account,
    required String code,
    String? accountType,
  }) {
    // The generated IAM app SDK's `sessions.create` command has no code field,
    // so this build never advertises code login; a caller reaching here is a
    // configuration error, not a credential problem.
    throw UnsupportedError('Verification-code sign-in is not offered by this build.');
  }
}

/// Turns an SDK exception body into the line the IAM form shows.
///
/// The generated SDK throws a plain `Exception` whose text carries the
/// ProblemDetail JSON; the form prints `StateError.message` as-is, so extract
/// `detail` and map the few credential-entry failures people actually hit.
String iamAuthErrorText(Object error) {
  final raw = '$error';
  final detail = RegExp(r'"detail"\s*:\s*"([^"]*)"').firstMatch(raw)?.group(1)?.trim();
  if (detail == null || detail.isEmpty) return appL10n.iamErrorRequestFailed;
  final lower = detail.toLowerCase();
  if (lower.contains('invalid username or password')) return appL10n.iamErrorInvalidCredentials;
  if (lower.contains('account already exists')) return appL10n.iamErrorAccountExists;
  if (lower.contains('password must be')) return appL10n.iamErrorPasswordPolicy;
  if (lower.contains('verification code')) return appL10n.iamErrorCodeRequired;
  return detail;
}

/// `AppbaseSessionCreateCommand` for the password grant.
///
/// The generated command's `toJson()` writes every field, including the null
/// context selectors (`tenantId`, `organizationId`, ...); the IAM app API
/// rejects a credential-entry body that carries a context selector field at
/// all, even null. This override sends only the fields the grant uses.
class _PasswordSessionCommand extends AppbaseSessionCreateCommand {
  _PasswordSessionCommand({super.password, super.username, super.loginScope}) : super(grantType: 'password');

  @override
  Map<String, dynamic> toJson() => <String, dynamic>{
    'grantType': grantType!,
    'username': username!,
    'password': password!,
    if (loginScope != null) 'loginScope': loginScope,
  };
}

/// Maps the wire account type chosen on the sign-in form to the session
/// command's login scope; unknown or absent leaves the server default.
String? _loginScopeForAccountType(String? accountType) =>
    switch (accountType?.trim().toLowerCase()) {
      'enterprise' => 'ORGANIZATION',
      'personal' => 'TENANT',
      _ => null,
    };

/// Keeps [AppSecureStorage] (Android Keystore / HarmonyOS HUKS) as the one
/// place session tokens are persisted, instead of a second plaintext store.
IamRuntime buildIamRuntime(AppSecureStorage storage) => IamRuntime.create(
  read: (key) => storage.read(key: key),
  write: (key, value) => storage.write(key: key, value: value),
  delete: (key) => storage.delete(key: key),
);
