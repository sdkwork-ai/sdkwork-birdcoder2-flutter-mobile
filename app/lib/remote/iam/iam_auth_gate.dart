import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sdkwork_iam_flutter_mobile_auth/sdkwork_iam_flutter_mobile_auth.dart';

import '../../desktop/this_computer.dart';
import '../../l10n/l10n.dart';
import '../../state/hosts_state.dart';
import '../../state/locale_state.dart';
import 'iam_auth_config.dart';
import 'iam_auth_data_source.dart';
import 'iam_login_screen.dart';
import 'iam_remote_session.dart';
import 'iam_runtime.dart';

/// The sign-in surface of this app: SDKWork IAM owns login, registration,
/// password reset and login-context selection (sdkwork-specs
/// `IAM_LOGIN_INTEGRATION_SPEC`).
///
/// It is the first screen of a launch. Product routes are only rendered once a
/// complete dual-token session is confirmed, and a failed or partial restore
/// drops back here instead of showing protected data.
final iamAuthDataSourceProvider = Provider<IamAuthDataSource?>((ref) {
  final runtime = ref.watch(iamRuntimeProvider).asData?.value;
  if (runtime == null) return null;
  return IamAuthDataSource(client: ref.watch(iamAppSdkClientProvider), runtime: runtime);
});

final iamAuthControllerProvider = Provider<IamFlutterMobileAuthController?>((ref) {
  final dataSource = ref.watch(iamAuthDataSourceProvider);
  if (dataSource == null) return null;
  return IamFlutterMobileAuthController(service: IamFlutterMobileAuthService(dataSource: dataSource));
});

/// The login screen's copy, read from the auth package's own `.arb`
/// fragments in the app's current language.
final iamAuthMessagesProvider = FutureProvider<Map<String, String>>((ref) async {
  final language = ref.watch(appLanguageProvider);
  final locale = switch (language) {
    AppLanguage.zh => 'zh-CN',
    // The IAM auth package ships zh-CN and en-US; other app languages use en-US.
    AppLanguage.en || AppLanguage.ja || AppLanguage.ru || AppLanguage.es || AppLanguage.ko => 'en-US',
    // The system choice follows the phone's own language for this surface.
    AppLanguage.system => WidgetsBinding.instance.platformDispatcher.locale.languageCode == 'zh' ? 'zh-CN' : 'en-US',
  };
  final raw = await rootBundle.loadString(
    'packages/sdkwork_iam_flutter_mobile_auth/lib/src/i18n/$locale/iam/auth/auth.arb',
  );
  // The package's copy is IAM-tenant generic; the host owns the app's voice.
  return {
    ...iamAuthMessagesFromArb(raw),
    'title': appL10n.iamLoginTitle,
    'subtitle': appL10n.iamLoginSubtitle,
    'registerTitle': appL10n.iamRegisterTitle,
    'registerSubtitle': appL10n.iamRegisterSubtitle,
  };
});

/// Flattens an `.arb` document into the flat key→text map the auth screens
/// take. `.arb` metadata keys (`@…`) are not copy and are dropped.
Map<String, String> iamAuthMessagesFromArb(String raw) {
  final messages = <String, String>{};
  for (final line in raw.split('\n')) {
    final match = RegExp(r'^\s*"([^"@][^"]*)"\s*:\s*"((?:[^"\\]|\\.)*)"').firstMatch(line);
    if (match == null) continue;
    final value = match.group(2)!.replaceAll(r'\"', '"').replaceAll(r'\n', '\n').replaceAll(r'\\', r'\');
    messages[match.group(1)!] = value;
  }
  return messages;
}

/// Startup gate: sign in first, then the app.
///
/// Sign-in state comes from [IamRuntime.contextStore], never from a cached
/// user or profile object, and it is re-read after logout, a failed refresh,
/// or an account switch because this widget listens to both the controller
/// and the runtime.
class IamAuthGate extends ConsumerStatefulWidget {
  const IamAuthGate({super.key, required this.child});

  /// The signed-in application: onboarding, the home shell and everything
  /// behind it.
  final Widget child;

  @override
  ConsumerState<IamAuthGate> createState() => _IamAuthGateState();
}

class _IamAuthGateState extends ConsumerState<IamAuthGate> {
  @override
  Widget build(BuildContext context) {
    final runtime = ref.watch(iamRuntimeProvider);
    return switch (runtime) {
      AsyncData(:final value) => _buildGate(value),
      AsyncError(:final error) => _IamAuthErrorView(
        error: error,
        title: appL10n.remoteIamConfigMissing,
        onRetry: () => ref.invalidate(iamRuntimeProvider),
      ),
      _ => const _IamAuthSplash(),
    };
  }

  Widget _buildGate(IamRuntime runtime) {
    final controller = ref.watch(iamAuthControllerProvider);
    if (controller == null) return const _IamAuthSplash();
    final messages = ref.watch(iamAuthMessagesProvider);
    if (messages case AsyncError(:final error)) {
      return _IamAuthErrorView(
        error: error,
        title: appL10n.iamAuthUnavailableTitle,
        message: appL10n.iamAuthUnavailableBody,
        onRetry: () => ref.invalidate(iamAuthMessagesProvider),
      );
    }
    if (messages is! AsyncData<Map<String, String>>) return const _IamAuthSplash();
    final policy = ref.watch(iamAuthRuntimePolicyProvider);
    return _IamAuthSurface(
      controller: controller,
      runtime: runtime,
      messages: messages.value,
      policy: policy,
      onRetryPolicy: () {
        ref.invalidate(iamAuthRuntimePolicyProvider);
        ref.invalidate(iamAuthMessagesProvider);
      },
      onSessionExpired: () => ref.invalidate(iamAuthControllerProvider),
      onSignedOut: () => ref.invalidate(iamAuthRuntimePolicyProvider),
      child: widget.child,
    );
  }
}

/// Shows the product once [runtime] holds a session, and the sign-in screen
/// otherwise.
class _IamAuthSurface extends ConsumerStatefulWidget {
  const _IamAuthSurface({
    required this.controller,
    required this.runtime,
    required this.messages,
    required this.policy,
    required this.onRetryPolicy,
    required this.onSessionExpired,
    required this.onSignedOut,
    required this.child,
  });

  final IamFlutterMobileAuthController controller;
  final IamRuntime runtime;
  final Map<String, String> messages;
  final AsyncValue<IamAuthRuntimePolicy> policy;
  final VoidCallback onRetryPolicy;
  final VoidCallback onSessionExpired;
  final VoidCallback onSignedOut;
  final Widget child;

  @override
  ConsumerState<_IamAuthSurface> createState() => _IamAuthSurfaceState();
}

class _IamAuthSurfaceState extends ConsumerState<_IamAuthSurface> {
  late bool _authenticated = _isAuthenticated;
  late void Function() _unsubscribeController;
  late void Function() _unsubscribeRuntime;
  late void Function() _unsubscribeAccessToken;
  late void Function() _unsubscribeAuthToken;
  Timer? _refreshTimer;
  int _refreshAttempt = 0;
  String? _syncedRemoteSession;
  bool _hadRemoteSession = false;

  bool get _isAuthenticated => widget.controller.state.authenticated && widget.runtime.hasSession;

  @override
  void initState() {
    super.initState();
    _unsubscribeController = widget.controller.addListener((_) => _syncAuthState());
    _subscribeRuntime(widget.runtime);
    if (_authenticated) _scheduleSessionRefresh();
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncRemote());
  }

  @override
  void didUpdateWidget(_IamAuthSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      _unsubscribeController();
      _unsubscribeController = widget.controller.addListener((_) => _syncAuthState());
    }
    if (oldWidget.runtime != widget.runtime) {
      _unsubscribeRuntimeListeners();
      _subscribeRuntime(widget.runtime);
      _cancelSessionRefresh();
      _scheduleSessionRefresh();
    }
    _syncAuthState();
  }

  @override
  void dispose() {
    _cancelSessionRefresh();
    _unsubscribeController();
    _unsubscribeRuntimeListeners();
    super.dispose();
  }

  void _subscribeRuntime(IamRuntime runtime) {
    _unsubscribeRuntime = runtime.addListener(_syncAuthState);
    _unsubscribeAccessToken = runtime.tokenManager.addListener((_) => _syncAuthState());
    _unsubscribeAuthToken = runtime.tokenManager.addAuthTokenListener((_) => _syncAuthState());
  }

  void _unsubscribeRuntimeListeners() {
    _unsubscribeRuntime();
    _unsubscribeAccessToken();
    _unsubscribeAuthToken();
  }

  void _syncAuthState() {
    final next = _isAuthenticated;
    if (next != _authenticated) {
      if (mounted) setState(() => _authenticated = next);
      if (next) {
        _refreshAttempt = 0;
        _scheduleSessionRefresh();
      } else {
        _cancelSessionRefresh();
        // Re-read runtime metadata before rendering the next login entry so a
        // changed account-scope or SSO policy is never served from a stale cache.
        if (mounted) widget.onSignedOut();
      }
    } else if (next && _refreshTimer == null) {
      _scheduleSessionRefresh();
    }
    _syncRemote();
  }

  void _syncRemote() {
    if (!mounted || !ref.exists(relayBackendProvider)) return;
    final runtime = widget.runtime;
    final authToken = runtime.tokenManager.currentAuthToken;
    final accessToken = runtime.tokenManager.currentAccessToken;
    final active = _authenticated && authToken != null && accessToken != null;
    if (!active && !_hadRemoteSession) return;
    final userId = runtime.contextStore.current?.userId ?? 'sdkwork-iam';
    final scope = iamRemoteScopeOf(runtime) ?? '';
    final signature = active ? '$userId|$scope|${authToken.hashCode}|${accessToken.hashCode}' : '';
    if (active && signature == _syncedRemoteSession) return;
    _syncedRemoteSession = active ? signature : null;
    _hadRemoteSession = active;
    unawaited(
      syncIamRemoteSession(
        runtime,
        backend: ref.read(relayBackendProvider),
        invalidateRemoteAccount: () {
          if (mounted) ref.invalidate(relayAccountProvider);
        },
        syncLocalHost: ref.exists(thisComputerProvider)
            ? ({authToken, accessToken, account, serverUrl, scope}) => ref
                  .read(thisComputerProvider.notifier)
                  .syncIamSession(
                    authToken: authToken,
                    accessToken: accessToken,
                    account: account,
                    serverUrl: serverUrl,
                    scope: scope,
                  )
            : null,
      ),
    );
  }

  void _cancelSessionRefresh() {
    _refreshTimer?.cancel();
    _refreshTimer = null;
  }

  /// Pre-expiry refresh, mirroring the SDKWork IAM Flutter shell: without it
  /// the session would end at access-token expiry even with a valid refresh
  /// token. Transient failures retry with bounded backoff; a terminal failure
  /// clears the session and returns to the login surface.
  void _scheduleSessionRefresh() {
    _cancelSessionRefresh();
    if (!_isAuthenticated) return;
    final current = widget.runtime.contextStore.current;
    final refreshToken = current?.refreshToken?.trim();
    if (current == null || refreshToken == null || refreshToken.isEmpty) return;
    final expiryMs = iamAccessTokenExpiryMs(current.accessToken);
    if (expiryMs == null) return;
    final delayMs = expiryMs - DateTime.now().millisecondsSinceEpoch - 60000;
    _refreshTimer = Timer(
      Duration(milliseconds: delayMs < 0 ? 0 : delayMs),
      () => unawaited(_runSessionRefresh(_refreshAttempt)),
    );
  }

  Future<void> _runSessionRefresh(int attempt) async {
    _refreshTimer = null;
    if (!mounted || !_isAuthenticated) return;
    try {
      final source = ref.read(iamAuthDataSourceProvider);
      if (source == null) return;
      await source.refreshSession();
      if (!mounted || !_isAuthenticated) return;
      _refreshAttempt = 0;
      _scheduleSessionRefresh();
    } catch (error) {
      if (!mounted) return;
      if (_isTransientRefreshError(error) && attempt < 8) {
        final shift = attempt < 4 ? attempt : 4;
        final delayMs = (5000 << shift).clamp(5000, 60000);
        _refreshTimer = Timer(Duration(milliseconds: delayMs), () => unawaited(_runSessionRefresh(attempt + 1)));
        return;
      }
      await widget.runtime.clearSession();
      if (mounted) widget.onSessionExpired();
    }
  }

  bool _isTransientRefreshError(Object error) => RegExp(
    r'429|5\d\d|SocketException|TimeoutException|Failed host lookup|Connection',
    caseSensitive: false,
  ).hasMatch(error.toString());

  void _signedIn() {
    if (!mounted) return;
    setState(() => _authenticated = true);
    _refreshAttempt = 0;
    _scheduleSessionRefresh();
  }

  /// A session confirmed from a pushed auth screen: the screen must go before
  /// the signed-in product shows underneath it.
  void _signedInFromRoute() {
    if (!mounted) return;
    Navigator.of(context).popUntil((route) => route.isFirst);
    _signedIn();
  }

  @override
  Widget build(BuildContext context) {
    if (_authenticated) return widget.child;
    return switch (widget.policy) {
      AsyncData(:final value) => _buildUnauthenticated(value),
      AsyncError(:final error) => _IamAuthErrorView(
        error: error,
        title: appL10n.iamAuthUnavailableTitle,
        message: appL10n.iamAuthUnavailableBody,
        onRetry: widget.onRetryPolicy,
      ),
      _ => const _IamAuthSplash(),
    };
  }

  Widget _buildUnauthenticated(IamAuthRuntimePolicy policy) {
    switch (policy.loginEntry.state) {
      case IamAuthLoginEntryState.sso:
        return _IamAuthNotice(
          title: appL10n.iamAuthSsoTitle,
          message: policy.loginEntry.ssoLoginOrigin == null
              ? appL10n.iamAuthSsoBody
              : '${appL10n.iamAuthSsoBody}\n${policy.loginEntry.ssoLoginOrigin}',
          onRetry: widget.onRetryPolicy,
        );
      case IamAuthLoginEntryState.unavailable:
        return _IamAuthNotice(
          title: appL10n.iamAuthUnavailableTitle,
          message: appL10n.iamAuthUnavailableBody,
          onRetry: widget.onRetryPolicy,
        );
      case IamAuthLoginEntryState.local:
        if (policy.config.loginUnavailable ||
            (!policy.config.passwordLoginEnabled && !policy.config.codeLoginEnabled)) {
          return _IamAuthNotice(
            title: appL10n.iamAuthUnavailableTitle,
            message: appL10n.iamAuthUnavailableBody,
            onRetry: widget.onRetryPolicy,
          );
        }
        return IamLoginScreen(
          controller: widget.controller,
          runtimeConfig: policy.config,
          onSignedIn: _signedIn,
          onOpenRegister: _openRegister,
          onOpenForgotPassword: _openForgotPassword,
          // A login-context challenge is not a session yet: both screens must
          // share one controller (section 5.1).
          onContextSelectionRequired: (challenge) => _openContextSelection(challenge),
        );
    }
  }

  void _openRegister() {
    final policy = widget.policy;
    final config = policy is AsyncData<IamAuthRuntimePolicy> ? policy.value.config : null;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => IamFlutterMobileAuthRegisterScreen(
          controller: widget.controller,
          messages: widget.messages,
          runtimeConfig: config,
          onBackToLogin: () => Navigator.of(context).maybePop(),
          onSignedIn: _signedInFromRoute,
          onContextSelectionRequired: _openContextSelection,
        ),
      ),
    );
  }

  void _openForgotPassword() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => IamFlutterMobileAuthForgotPasswordScreen(
          controller: widget.controller,
          messages: widget.messages,
          onReset: () => Navigator.of(context).maybePop(),
        ),
      ),
    );
  }

  void _openContextSelection(IamLoginContextSelectionChallenge challenge) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => IamFlutterMobileAuthContextSelectionScreen(
          controller: widget.controller,
          messages: widget.messages,
          onSignedIn: _signedInFromRoute,
        ),
      ),
    );
  }
}

class _IamAuthSplash extends StatelessWidget {
  const _IamAuthSplash();

  @override
  Widget build(BuildContext context) => const Scaffold(body: Center(child: CircularProgressIndicator.adaptive()));
}

class _IamAuthNotice extends StatelessWidget {
  const _IamAuthNotice({required this.title, required this.message, required this.onRetry});

  final String title;
  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.lock_outline, color: theme.colorScheme.primary),
              const SizedBox(height: 12),
              Text(title, style: theme.textTheme.titleMedium, textAlign: TextAlign.center),
              const SizedBox(height: 8),
              Text(message, style: theme.textTheme.bodyMedium, textAlign: TextAlign.center),
              const SizedBox(height: 16),
              OutlinedButton(onPressed: onRetry, child: Text(appL10n.commonRetry)),
            ],
          ),
        ),
      ),
    );
  }
}

/// The build carries no usable IAM configuration or the runtime metadata
/// cannot be read: say so instead of showing a screen that cannot work.
class _IamAuthErrorView extends StatelessWidget {
  const _IamAuthErrorView({required this.error, required this.title, this.message, required this.onRetry});

  final Object error;
  final String title;
  final String? message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.key_off_outlined, color: theme.colorScheme.error),
              const SizedBox(height: 12),
              Text(title, style: theme.textTheme.titleMedium, textAlign: TextAlign.center),
              if (message != null) ...[
                const SizedBox(height: 8),
                Text(message!, style: theme.textTheme.bodyMedium, textAlign: TextAlign.center),
              ],
              const SizedBox(height: 8),
              Text('$error', style: theme.textTheme.bodySmall, textAlign: TextAlign.center),
              const SizedBox(height: 16),
              OutlinedButton(onPressed: onRetry, child: Text(appL10n.commonRetry)),
            ],
          ),
        ),
      ),
    );
  }
}
