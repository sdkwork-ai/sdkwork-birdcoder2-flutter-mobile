import 'dart:convert';

import 'package:sdkwork_iam_app_sdk/sdkwork_iam_app_sdk.dart';
import 'package:sdkwork_iam_flutter_mobile_core/sdkwork_iam_flutter_mobile_core.dart';

import 'iam_runtime_env.dart';

/// Secure-storage keys of the persisted IAM session.
///
/// These are session tokens and identifiers only; the public application
/// access token is rebuilt from the build profile at every launch, so it is
/// never written here.
abstract final class IamSessionKeys {
  static const accessToken = 'sdkwork.iam.session.access_token';
  static const authToken = 'sdkwork.iam.session.auth_token';
  static const refreshToken = 'sdkwork.iam.session.refresh_token';
  static const sessionId = 'sdkwork.iam.session.session_id';
  static const userId = 'sdkwork.iam.session.user_id';
  static const tenantId = 'sdkwork.iam.session.tenant_id';
  static const organizationId = 'sdkwork.iam.session.organization_id';
  static const loginScope = 'sdkwork.iam.session.login_scope';

  static const all = <String>[
    accessToken,
    authToken,
    refreshToken,
    sessionId,
    userId,
    tenantId,
    organizationId,
    loginScope,
  ];
}

typedef IamRead = Future<String?> Function(String key);
typedef IamWrite = Future<void> Function(String key, String? value);
typedef IamDelete = Future<void> Function(String key);

/// One global IAM session for this app: a single token manager, a single
/// context store, and the OS-backed secure storage the session is mirrored
/// into.
///
/// The public application `Access-Token` is seeded before any SDK client is
/// constructed, so a credential-entry call can never dispatch without it. That
/// token is *not* a session: [hasSession] stays false until a real dual-token
/// login, or a validated restore, writes the context store.
class IamRuntime {
  IamRuntime._(this._read, this._write, this._delete);

  factory IamRuntime.create({required IamRead read, required IamWrite write, required IamDelete delete}) =>
      IamRuntime._(read, write, delete);

  final IamRead _read;
  final IamWrite _write;
  final IamDelete _delete;
  final List<void Function()> _listeners = <void Function()>[];

  /// Shared by every IAM app-api call for this session.
  final SdkworkTokenManager tokenManager = SdkworkTokenManager();

  /// The one session context store.
  final IamFlutterMobileCoreContextStore contextStore = IamFlutterMobileCoreContextStore();

  /// Notifies the auth gate when the session is established, refreshed or
  /// cleared (including a terminal refresh failure, which happens off the
  /// sign-in controller).
  void Function() addListener(void Function() listener) {
    _listeners.add(listener);
    return () => _listeners.remove(listener);
  }

  void _notifySessionChanged() {
    for (final listener in List<void Function()>.of(_listeners)) {
      listener();
    }
  }

  /// Runtime configuration this build carries (`--dart-define-from-file`).
  final SdkworkRuntimeEnv environment = resolveIamRuntimeEnv();

  /// Selected OEM identity carried by the generated Flutter profile carrier.
  final IamOemIdentity oem = IamOemIdentity.current;

  String? _bootstrapAccessToken;
  bool _initialized = false;

  /// True only when a complete dual-token session is available.
  bool get hasSession => contextStore.current?.isComplete ?? false;

  /// The public application token of this launch, or null before [initialize].
  String? get bootstrapAccessToken => _bootstrapAccessToken;

  /// Resolves the build's public `Access-Token`, seeds it, then restores a
  /// persisted session and validates it against the server.
  ///
  /// Throws [StateError] naming `SDKWORK_ACCESS_TOKEN` when the build carries
  /// none: a missing credential-entry token would otherwise fail every login
  /// only after the user typed one.
  Future<void> initialize() async {
    if (_initialized) return;
    final resolved = resolveSdkworkFlutterCredentialEntryBootstrapAccessToken(environment: environment.environment);
    _bootstrapAccessToken = requireSdkworkFlutterCredentialEntryBootstrapAccessToken(
      resolved,
      profileId: environment.profileId,
    );
    tokenManager.seedBootstrapAccessToken(_bootstrapAccessToken!);
    await _restorePersistedSession();
    _initialized = true;
  }

  /// Replaces the bootstrap credential with a real session and persists it.
  Future<void> establishSession({
    required String accessToken,
    required String authToken,
    String? refreshToken,
    required String userId,
    required String tenantId,
    String? organizationId,
    String? sessionId,
    String? loginScope,
  }) async {
    final context = IamFlutterMobileCoreSessionContext(
      accessToken: sdkworkNormalizeOptionalString(accessToken),
      authToken: sdkworkNormalizeOptionalString(authToken),
      refreshToken: sdkworkNormalizeOptionalString(refreshToken),
      organizationId: sdkworkNormalizeOptionalString(organizationId),
      loginScope: sdkworkNormalizeOptionalString(loginScope),
      sessionId: sdkworkNormalizeOptionalString(sessionId),
      tenantId: sdkworkNormalizeOptionalString(tenantId),
      userId: sdkworkNormalizeOptionalString(userId),
    );
    if (!context.isComplete) throw StateError('The session context is incomplete or incoherent.');
    final previous = contextStore.current;
    try {
      // Order: persist tokens, write context, then sync the global token
      // manager (IAM_LOGIN_INTEGRATION_SPEC section 5).
      await _persistSession(context);
      contextStore.set(context);
      tokenManager.setTokens(
        accessToken: context.accessToken,
        authToken: context.authToken,
        refreshToken: context.refreshToken,
      );
    } catch (_) {
      // A failed commit must not leave new in-memory or persisted state behind.
      tokenManager.setTokens(
        accessToken: previous?.accessToken ?? _bootstrapAccessToken,
        authToken: previous?.authToken,
        refreshToken: previous?.refreshToken,
      );
      if (previous == null) {
        contextStore.clear();
        try {
          for (final key in IamSessionKeys.all) {
            await _delete(key);
          }
        } catch (_) {}
      } else {
        contextStore.set(previous);
        try {
          await _persistSession(previous);
        } catch (_) {}
      }
      rethrow;
    }
    _notifySessionChanged();
  }

  /// Restores the public application token after the session ends.
  void restoreBootstrapAccessToken() => tokenManager.setTokens(accessToken: _bootstrapAccessToken);

  /// Clears the session everywhere, keeping the public token for the next
  /// sign-in.
  Future<void> clearSession() async {
    restoreBootstrapAccessToken();
    contextStore.clear();
    for (final key in IamSessionKeys.all) {
      try {
        await _delete(key);
      } catch (_) {
        // Local in-memory credentials are already gone; one unreadable storage
        // key must not block logout or a terminal refresh failure.
      }
    }
    _notifySessionChanged();
  }

  Future<void> _restorePersistedSession() async {
    final context = IamFlutterMobileCoreSessionContext(
      accessToken: sdkworkNormalizeOptionalString(await _read(IamSessionKeys.accessToken)),
      authToken: sdkworkNormalizeOptionalString(await _read(IamSessionKeys.authToken)),
      refreshToken: sdkworkNormalizeOptionalString(await _read(IamSessionKeys.refreshToken)),
      sessionId: sdkworkNormalizeOptionalString(await _read(IamSessionKeys.sessionId)),
      userId: sdkworkNormalizeOptionalString(await _read(IamSessionKeys.userId)),
      tenantId: sdkworkNormalizeOptionalString(await _read(IamSessionKeys.tenantId)),
      organizationId: sdkworkNormalizeOptionalString(await _read(IamSessionKeys.organizationId)),
      loginScope: sdkworkNormalizeOptionalString(await _read(IamSessionKeys.loginScope)),
    );
    // A partial record cannot be authenticated: drop it before anything sees it.
    if (!context.isComplete) {
      await clearSession();
      return;
    }
    try {
      final data = await _validateCurrentSession(context);
      final validated = _contextFromPayload(data, fallbackRefreshToken: context.refreshToken);
      if (!validated.isComplete) throw StateError('The current session is incomplete.');
      await establishSession(
        accessToken: validated.accessToken!,
        authToken: validated.authToken!,
        refreshToken: validated.refreshToken,
        userId: validated.userId!,
        tenantId: validated.tenantId!,
        organizationId: validated.organizationId,
        loginScope: validated.loginScope,
        sessionId: validated.sessionId,
      );
    } catch (_) {
      // Offline, revoked, malformed and incomplete sessions all fail closed.
      await clearSession();
    }
  }

  Future<Map<String, dynamic>> _validateCurrentSession(IamFlutterMobileCoreSessionContext session) async {
    final client = SdkworkAppClient.withBaseUrl(
      baseUrl: environment.appApiBaseUrl,
      authToken: session.authToken,
      accessToken: session.accessToken,
    );
    try {
      final data = (await client.auth.sessionsCurrentRetrieve())?.data;
      if (data is! Map) throw StateError('The current-session response carried no data.');
      return Map<String, dynamic>.from(data);
    } finally {
      client.close();
    }
  }

  /// Reads the session back from the server's own projection, accepting both
  /// camelCase and snake_case field names.
  IamFlutterMobileCoreSessionContext _contextFromPayload(
    Map<String, dynamic> payload, {
    String? fallbackRefreshToken,
  }) {
    final context = payload['context'] is Map
        ? Map<String, dynamic>.from(payload['context'] as Map)
        : const <String, dynamic>{};
    final user = payload['user'] is Map
        ? Map<String, dynamic>.from(payload['user'] as Map)
        : const <String, dynamic>{};
    String? pick(Iterable<Map<String, dynamic>> sources, List<String> keys) {
      for (final source in sources) {
        for (final key in keys) {
          final value = sdkworkNormalizeOptionalString(source[key]);
          if (value != null) return value;
        }
      }
      return null;
    }

    final sources = <Map<String, dynamic>>[context, payload, user];
    return IamFlutterMobileCoreSessionContext(
      accessToken: pick(sources, const ['accessToken', 'access_token']),
      authToken: pick(sources, const ['authToken', 'auth_token']),
      refreshToken: pick(sources, const ['refreshToken', 'refresh_token']) ?? fallbackRefreshToken,
      sessionId: pick(sources, const ['sessionId', 'session_id']),
      userId: pick(sources, const ['userId', 'user_id', 'id']),
      tenantId: pick(sources, const ['tenantId', 'tenant_id']),
      organizationId: pick(sources, const ['organizationId', 'organization_id']),
      loginScope: pick(sources, const ['loginScope', 'login_scope']),
    );
  }

  Future<void> _persistSession(IamFlutterMobileCoreSessionContext context) async {
    await _write(IamSessionKeys.accessToken, context.accessToken);
    await _write(IamSessionKeys.authToken, context.authToken);
    await _write(IamSessionKeys.refreshToken, context.refreshToken);
    await _write(IamSessionKeys.userId, context.userId);
    await _write(IamSessionKeys.tenantId, context.tenantId);
    await _write(IamSessionKeys.organizationId, context.organizationId);
    await _write(IamSessionKeys.sessionId, context.sessionId);
    await _write(IamSessionKeys.loginScope, context.loginScope);
  }
}

/// Access-token expiry in milliseconds since epoch, read for refresh timing
/// only; authorization still comes from the server's verified session.
int? iamAccessTokenExpiryMs(String? token) {
  if (token == null || token.isEmpty) return null;
  final segments = token.split('.');
  if (segments.length < 2) return null;
  try {
    var payload = segments[1].replaceAll('-', '+').replaceAll('_', '/');
    while (payload.length % 4 != 0) {
      payload += '=';
    }
    final claims = jsonDecode(utf8.decode(base64Decode(payload)));
    if (claims is! Map) return null;
    final exp = claims['exp'];
    return exp is num ? (exp * 1000).toInt() : null;
  } catch (_) {
    return null;
  }
}

/// Decodes a stored JSON object, or null when the value is absent/invalid.
Map<String, dynamic>? decodeIamJson(String? raw) {
  if (raw == null || raw.isEmpty) return null;
  try {
    final decoded = jsonDecode(raw);
    return decoded is Map ? Map<String, dynamic>.from(decoded) : null;
  } on FormatException {
    return null;
  }
}
