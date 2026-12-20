import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sdkwork_iam_flutter_mobile_auth/sdkwork_iam_flutter_mobile_auth.dart';

import '../../l10n/l10n.dart';
import '../../state/locale_state.dart';
import 'iam_auth_config.dart';
import 'iam_auth_data_source.dart';
import 'iam_runtime.dart';

/// The sign-in surface of this app: SDKWork IAM owns login, registration,
/// password reset and login-context selection (sdkwork-specs
/// `IAM_LOGIN_INTEGRATION_SPEC`).
///
/// It is the first screen of a launch. Product routes are only rendered once a
/// complete dual-token session is confirmed, and a failed or partial restore
/// drops back here instead of showing protected data.
final iamAuthControllerProvider = Provider<IamFlutterMobileAuthController?>((ref) {
  final runtime = ref.watch(iamRuntimeProvider).asData?.value;
  if (runtime == null) return null;
  final client = ref.watch(iamAppSdkClientProvider);
  return IamFlutterMobileAuthController(
    service: IamFlutterMobileAuthService(dataSource: IamAuthDataSource(client: client, runtime: runtime)),
  );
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
/// or an account switch because this widget rebuilds on the provider.
class IamAuthGate extends ConsumerStatefulWidget {
  const IamAuthGate({super.key, required this.child});

  /// The signed-in application: onboarding, the home shell and everything
  /// behind it.
  final Widget child;

  @override
  ConsumerState<IamAuthGate> createState() => _IamAuthGateState();
}

class _IamAuthGateState extends ConsumerState<IamAuthGate> {
  /// Kept next to the runtime so a context-selection push reuses it: the
  /// challenge lives on the controller, and a fresh one would look expired.
  IamFlutterMobileAuthController? _controller;

  @override
  Widget build(BuildContext context) {
    final runtime = ref.watch(iamRuntimeProvider);
    return switch (runtime) {
      AsyncData(:final value) => _buildGate(value),
      AsyncError(:final error) => _IamAuthStartupError(error: error),
      _ => const _IamAuthSplash(),
    };
  }

  Widget _buildGate(IamRuntime runtime) {
    final controller = _controller ??= ref.watch(iamAuthControllerProvider);
    if (controller == null) return const _IamAuthSplash();
    final messages = ref.watch(iamAuthMessagesProvider);
    return switch (messages) {
      AsyncData(:final value) => _IamAuthSurface(
        controller: controller,
        messages: value,
        runtimeConfig: ref.watch(iamAuthRuntimeConfigProvider).value ?? defaultIamAuthRuntimeConfig,
        child: widget.child,
      ),
      AsyncError(:final error) => _IamAuthStartupError(error: error),
      _ => const _IamAuthSplash(),
    };
  }
}

/// Shows the product once [runtime] holds a session, and the sign-in screen
/// otherwise.
class _IamAuthSurface extends StatefulWidget {
  const _IamAuthSurface({
    required this.controller,
    required this.messages,
    required this.runtimeConfig,
    required this.child,
  });

  final IamFlutterMobileAuthController controller;
  final Map<String, String> messages;
  final IamFlutterMobileAuthRuntimeConfig runtimeConfig;
  final Widget child;

  @override
  State<_IamAuthSurface> createState() => _IamAuthSurfaceState();
}

class _IamAuthSurfaceState extends State<_IamAuthSurface> {
  late bool _authenticated = widget.controller.state.authenticated;
  late void Function() _unsubscribe;

  @override
  void initState() {
    super.initState();
    _unsubscribe = widget.controller.addListener(_onChanged);
  }

  @override
  void didUpdateWidget(_IamAuthSurface old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      _unsubscribe();
      _unsubscribe = widget.controller.addListener(_onChanged);
      _authenticated = widget.controller.state.authenticated;
    }
  }

  @override
  void dispose() {
    _unsubscribe();
    super.dispose();
  }

  void _onChanged(IamFlutterMobileAuthState state) {
    final authenticated = state.authenticated;
    if (authenticated != _authenticated && mounted) setState(() => _authenticated = authenticated);
  }

  void _signedIn() {
    if (!mounted) return;
    setState(() => _authenticated = true);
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
    return IamFlutterMobileAuthScreen(
      controller: widget.controller,
      messages: widget.messages,
      runtimeConfig: widget.runtimeConfig,
      onSignedIn: _signedIn,
      onOpenRegister: _openRegister,
      onOpenForgotPassword: _openForgotPassword,
      // A login-context challenge is not a session yet: both screens must
      // share one controller (section 5.1).
      onContextSelectionRequired: (challenge) => _openContextSelection(challenge),
    );
  }

  void _openRegister() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => IamFlutterMobileAuthRegisterScreen(
          controller: widget.controller,
          messages: widget.messages,
          runtimeConfig: widget.runtimeConfig,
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
  Widget build(BuildContext context) =>
      const Scaffold(body: Center(child: CircularProgressIndicator.adaptive()));
}

/// The build carries no usable IAM configuration (no public access token, or
/// no reachable server): say so instead of showing a screen that cannot work.
class _IamAuthStartupError extends StatelessWidget {
  const _IamAuthStartupError({required this.error});

  final Object error;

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
              Text(appL10n.remoteIamConfigMissing, style: theme.textTheme.titleMedium, textAlign: TextAlign.center),
              const SizedBox(height: 8),
              Text('$error', style: theme.textTheme.bodySmall, textAlign: TextAlign.center),
            ],
          ),
        ),
      ),
    );
  }
}
