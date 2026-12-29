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
/// so `IamAuthGate` waits for it.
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

/// Sends a refresh-token proof and returns the refreshed session document.
typedef IamSessionRefreshRequest = Future<Map<String, dynamic>?> Function(String refreshToken);

/// [IamFlutterMobileAuthDataSource] over the generated app SDK.
///
/// Credential-entry calls send only the public bootstrap `Access-Token`: no
/// user session, API key or context-projection header may select the tenant
/// (sdkwork-specs `IAM_LOGIN_INTEGRATION_SPEC` section 5.1).
class IamAuthDataSource implements IamFlutterMobileAuthDataSource, IamFlutterMobileAuthExtendedDataSource {
  IamAuthDataSource({required SdkworkAppClient client, required IamRuntime runtime, IamSessionRefreshRequest? refreshRequest})
    : _client = client,
      _runtime = runtime,
      _refreshRequest =
          refreshRequest ??
          ((refreshToken) async =>
              _commandData(await client.auth.sessionsRefresh(<String, dynamic>{'refreshToken': refreshToken})));

  final SdkworkAppClient _client;
  final IamRuntime _runtime;
  final IamSessionRefreshRequest _refreshRequest;
  Future<void>? _refreshInFlight;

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
  }) => _sessionResult(
    _credentialEntry(
      () => _client.auth.sessionsCreate(
        _SessionCreateCommand(
          grantType: 'password',
          password: password,
          username: username,
          loginScope: _loginScopeForAccountType(accountType),
        ),
      ),
    ),
  );

  @override
  Future<IamFlutterMobileLoginResult> signInWithCode({
    required String account,
    required String code,
    String? accountType,
  }) async {
    final target = account.trim();
    final isEmail = target.contains('@');
    return _sessionResult(
      _credentialEntry(
        () => _client.auth.sessionsCreate(
          _SessionCreateCommand(
            grantType: isEmail ? 'email_code' : 'phone_code',
            email: isEmail ? target : null,
            phone: isEmail ? null : target,
            code: code.trim(),
            loginScope: _loginScopeForAccountType(accountType),
          ),
        ),
      ),
    );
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
  Future<void> requestPasswordResetCode(String account) async {
    await _credentialRequest(() => _client.auth.passwordResetRequestsCreate(<String, dynamic>{'account': account.trim()}));
  }

  @override
  Future<void> resetPassword(IamFlutterMobileAuthResetDraft draft) async {
    await _credentialRequest(
      () => _client.auth.passwordResetsCreate(<String, dynamic>{
        'account': draft.account.trim(),
        'code': draft.code.trim(),
        'confirmPassword': draft.confirmPassword,
        'newPassword': draft.newPassword,
      }),
    );
  }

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
      final refreshToken = current?.refreshToken?.trim();
      if (refreshToken != null && refreshToken.isNotEmpty) {
        await _client.auth.sessionsCurrentLogout(SessionsCurrentLogoutRequest(refreshToken: refreshToken));
      } else {
        await _client.auth.sessionsCurrentDelete();
      }
    } catch (_) {
      try {
        await _client.auth.sessionsCurrentDelete();
      } catch (_) {
        // Local credentials are cleared even when server-side sign-out fails.
      }
    }
    await _runtime.clearSession();
    _client
      ..setAccessToken(_runtime.bootstrapAccessToken ?? '')
      ..setAuthToken('');
  }

  /// Rotates the session through the refresh operation and commits the
  /// resulting dual-token session. Concurrent callers share one refresh.
  Future<void> refreshSession() {
    final existing = _refreshInFlight;
    if (existing != null) return existing;
    late final Future<void> tracked;
    tracked = _refreshSession().whenComplete(() {
      if (identical(_refreshInFlight, tracked)) _refreshInFlight = null;
    });
    _refreshInFlight = tracked;
    return tracked;
  }

  Future<void> _refreshSession() async {
    final current = _runtime.contextStore.current;
    final refreshToken = current?.refreshToken?.trim();
    if (current == null || !current.isComplete || refreshToken == null || refreshToken.isEmpty) {
      throw StateError('No refresh token is available to rotate the session.');
    }
    final data = await _refreshRequest(refreshToken);
    if (data == null) throw StateError('The refresh response carried no data object.');
    final payload = Map<String, dynamic>.from(data);
    final returnedRefreshToken = (payload['refreshToken'] ?? payload['refresh_token'])?.toString().trim();
    if (returnedRefreshToken == null || returnedRefreshToken.isEmpty) {
      // A rotated token response without a new refresh credential keeps the
      // current one (section 5).
      payload['refreshToken'] = refreshToken;
    }
    await _commit(payload);
  }

  Future<IamFlutterMobileLoginResult> _sessionResult(Future<Map<String, dynamic>> pending) async {
    final data = await pending;
    final challenge = parseIamLoginContextSelectionChallenge(data);
    if (challenge != null) return IamFlutterMobileLoginContextSelectionRequiredResult(challenge);
    return IamFlutterMobileLoginSessionResult(await _commit(data));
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
    final response = await _credentialRequest(request);
    return _sessionData(response);
  }

  Future<T> _credentialRequest<T>(Future<T> Function() request) async {
    final bootstrap = _runtime.bootstrapAccessToken;
    if (bootstrap == null) throw StateError('The bootstrap credential is unavailable.');
    _client.setAccessToken(bootstrap);
    _client.setAuthToken('');
    try {
      return await request();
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
    final channel = (draft.channel?.trim().isNotEmpty ?? false)
        ? draft.channel!.trim().toLowerCase()
        : account.contains('@')
        ? 'email'
        : looksLikeIamFlutterMobileAuthPhone(account)
        ? 'phone'
        : 'username';
    final field = switch (channel) {
      'email' => 'email',
      'phone' => 'phone',
      _ => 'username',
    };
    final body = <String, dynamic>{
      field: account,
      'password': draft.password,
      'confirmPassword': draft.confirmPassword,
      if (draft.accountType != null && draft.accountType!.trim().isNotEmpty) 'accountType': draft.accountType!.trim(),
      if (draft.accountType == 'enterprise') 'organizationName': draft.organizationName.trim(),
      if (draft.code.trim().isNotEmpty) ...<String, dynamic>{
        if (draft.channel != null && draft.channel!.trim().isNotEmpty) 'channel': draft.channel!.trim(),
        'verificationCode': draft.code.trim(),
      },
    };
    return _sessionResult(_credentialEntry(() => _client.auth.registrationsCreate(body)));
  }

  @override
  Future<void> requestVerificationCode({
    required String account,
    required IamFlutterMobileVerificationScene scene,
  }) async {
    final target = account.trim();
    await _credentialRequest(
      () => _client.auth.verificationCodeRequestsCreate(<String, dynamic>{
        'account': target,
        'target': target,
        'scene': scene.wireName,
      }),
    );
  }
}

/// Turns an SDK exception body into the line the IAM form shows.
///
/// The generated SDK throws a plain `Exception` whose text carries the
/// ProblemDetail JSON; the form prints `StateError.message` as-is, so extract
/// the stable domain code or `detail` and map the credential-entry failures
/// people actually hit (section 5.0.3).
String iamAuthErrorText(Object error) {
  final raw = '$error';
  final detail = RegExp(r'"detail"\s*:\s*"([^"]*)"').firstMatch(raw)?.group(1)?.trim();
  final lower = '${detail ?? ''} ${raw.replaceAll(RegExp(r'\s+'), ' ')}'.toLowerCase();
  if (lower.contains('iam_personal_login_disabled') || lower.contains('personal login is disabled')) {
    return appL10n.iamErrorPersonalLoginDisabled;
  }
  if (lower.contains('iam_enterprise_login_disabled') || lower.contains('enterprise login is disabled')) {
    return appL10n.iamErrorEnterpriseLoginDisabled;
  }
  if (lower.contains('iam_enterprise_membership_required') || lower.contains('no active organization')) {
    return appL10n.iamErrorEnterpriseMembershipRequired;
  }
  if (lower.contains('iam_account_type_invalid') || lower.contains('loginscope must be personal or enterprise')) {
    return appL10n.iamErrorAccountTypeInvalid;
  }
  if (lower.contains('iam_personal_registration_disabled') || lower.contains('personal registration is disabled')) {
    return appL10n.iamErrorPersonalRegistrationDisabled;
  }
  if (lower.contains('iam_enterprise_registration_disabled') || lower.contains('enterprise registration is disabled')) {
    return appL10n.iamErrorEnterpriseRegistrationDisabled;
  }
  if (lower.contains('iam_organization_name_required') || lower.contains('organizationname is required')) {
    return appL10n.iamErrorOrganizationNameRequired;
  }
  if (lower.contains('iam_account_already_exists') || lower.contains('account already exists')) {
    return appL10n.iamErrorAccountExists;
  }
  if (lower.contains('iam_invalid_credentials') || lower.contains('invalid username or password')) {
    return appL10n.iamErrorInvalidCredentials;
  }
  if (lower.contains('iam_password_policy_violation') || lower.contains('password must be')) {
    return appL10n.iamErrorPasswordPolicy;
  }
  if (lower.contains('iam_password_confirmation_mismatch') || lower.contains('password confirmation does not match')) {
    return appL10n.iamErrorPasswordMismatch;
  }
  if (lower.contains('iam_verification_unavailable') || lower.contains('verification is not configured')) {
    return appL10n.iamErrorVerificationUnavailable;
  }
  if (lower.contains('iam_verification_code_invalid') || lower.contains('verification code is invalid')) {
    return appL10n.iamErrorInvalidCode;
  }
  if (lower.contains('iam_verification_code_required') || lower.contains('verification code is required')) {
    return appL10n.iamErrorCodeRequired;
  }
  if (lower.contains('too many requests') || lower.contains('rate limit') || RegExp(r'(^|\D)429(\D|$)').hasMatch(raw)) {
    return appL10n.iamErrorTooManyRequests;
  }
  if (lower.contains('verification code')) return appL10n.iamErrorCodeRequired;
  if (detail != null && detail.isNotEmpty) return detail;
  return appL10n.iamErrorRequestFailed;
}

/// `AppbaseSessionCreateCommand` for one credential-entry grant.
///
/// The generated command's `toJson()` writes every field, including the null
/// context selectors (`tenantId`, `organizationId`, ...); the IAM app API
/// rejects a credential-entry body that carries a context selector field at
/// all, even null. This override sends only the fields the grant uses.
class _SessionCreateCommand extends AppbaseSessionCreateCommand {
  _SessionCreateCommand({
    required super.grantType,
    super.username,
    super.password,
    super.email,
    super.phone,
    super.code,
    super.loginScope,
  });

  @override
  Map<String, dynamic> toJson() => <String, dynamic>{
    'grantType': grantType!,
    if (username != null) 'username': username,
    if (password != null) 'password': password,
    if (email != null) 'email': email,
    if (phone != null) 'phone': phone,
    if (code != null) 'code': code,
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

Map<String, dynamic> _sessionData(SdkWorkResourceResponse? response) {
  final data = response?.data;
  if (data is Map) return Map<String, dynamic>.from(data);
  throw StateError('The sign-in response carried no data object.');
}

Map<String, dynamic>? _commandData(SdkWorkCommandResponse? response) {
  final data = response?.data;
  return data is Map ? Map<String, dynamic>.from(data) : null;
}

/// Keeps [AppSecureStorage] (Android Keystore / HarmonyOS HUKS) as the one
/// place session tokens are persisted, instead of a second plaintext store.
IamRuntime buildIamRuntime(AppSecureStorage storage) => IamRuntime.create(
  read: (key) => storage.read(key: key),
  write: (key, value) => storage.write(key: key, value: value),
  delete: (key) => storage.delete(key: key),
);
