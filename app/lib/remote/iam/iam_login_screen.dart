import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:sdkwork_iam_flutter_mobile_auth/sdkwork_iam_flutter_mobile_auth.dart';

import '../../l10n/l10n.dart';
import '../../ui/shell/brand_mark.dart';
import '../../ui/theme/theme.dart';

/// How the form collects the credential; only methods the server enabled are
/// offered.
enum IamLoginMethod { phone, email, password }

/// The mobile sign-in surface of this app's SDKWork IAM login.
///
/// The package screen is tenant-generic (plain fields and a text switch); this
/// screen keeps the same controller, policy and callbacks but gives iOS,
/// Android and HarmonyOS the app's own login layout: brand header, method
/// icons (phone code, email code, username & password), rounded fields, a
/// send-code suffix, the service-agreement consent and the primary button.
/// Copy comes from the app's l10n (`iamLogin*`).
class IamLoginScreen extends StatefulWidget {
  const IamLoginScreen({
    super.key,
    required this.controller,
    required this.runtimeConfig,
    this.onSignedIn,
    this.onOpenForgotPassword,
    this.onOpenRegister,
    this.onContextSelectionRequired,
  });

  final IamFlutterMobileAuthController controller;
  final IamFlutterMobileAuthRuntimeConfig runtimeConfig;
  final VoidCallback? onSignedIn;
  final VoidCallback? onOpenForgotPassword;
  final VoidCallback? onOpenRegister;
  final ValueChanged<IamLoginContextSelectionChallenge>? onContextSelectionRequired;

  @override
  State<IamLoginScreen> createState() => _IamLoginScreenState();
}

class _IamLoginScreenState extends State<IamLoginScreen> {
  void Function()? _unsubscribeController;
  late IamFlutterMobileAuthState _state;
  late IamLoginMethod _method;

  final TextEditingController _account = TextEditingController();
  final TextEditingController _password = TextEditingController();
  final TextEditingController _code = TextEditingController();

  bool _obscurePassword = true;
  bool _agreed = false;
  bool _codeSent = false;
  String? _validationMessage;
  String _accountType = 'personal';

  IamFlutterMobileAuthRuntimeConfig get _config => widget.runtimeConfig;

  List<IamLoginMethod> get _methods => [
    if (_config.phoneCodeLoginEnabled) IamLoginMethod.phone,
    if (_config.emailCodeLoginEnabled) IamLoginMethod.email,
    if (_config.passwordLoginEnabled) IamLoginMethod.password,
  ];

  IamLoginMethod get _initialMethod {
    final methods = _methods;
    if (methods.contains(IamLoginMethod.phone)) return IamLoginMethod.phone;
    if (methods.contains(IamLoginMethod.email)) return IamLoginMethod.email;
    return IamLoginMethod.password;
  }

  bool get _isCodeMode => _method != IamLoginMethod.password;

  List<String> get _loginAccountTypes => _config.loginAccountTypes;

  String get _effectiveAccountType => _loginAccountTypes.contains(_accountType)
      ? _accountType
      : (_loginAccountTypes.isEmpty ? 'personal' : _loginAccountTypes.first);

  /// Explicit policy: forward the selected channel on every login grant.
  String? get _requestAccountType =>
      _config.hasLoginAccountScopePolicy && _loginAccountTypes.isNotEmpty ? _effectiveAccountType : null;

  @override
  void initState() {
    super.initState();
    _method = _initialMethod;
    _state = widget.controller.state;
    _unsubscribeController = widget.controller.addListener(_onState);
  }

  @override
  void didUpdateWidget(IamLoginScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      _unsubscribeController?.call();
      _state = widget.controller.state;
      _unsubscribeController = widget.controller.addListener(_onState);
    }
    if (oldWidget.runtimeConfig != widget.runtimeConfig) {
      final methods = _methods;
      if (!methods.contains(_method) && methods.isNotEmpty) {
        _method = _initialMethod;
        _codeSent = false;
        _validationMessage = null;
      }
    }
  }

  void _onState(IamFlutterMobileAuthState next) {
    if (!mounted) return;
    setState(() => _state = next);
    if (next.status == IamFlutterMobileAuthStatus.selectingContext && next.challenge != null) {
      widget.onContextSelectionRequired?.call(next.challenge!);
    }
  }

  @override
  void dispose() {
    _unsubscribeController?.call();
    _account.dispose();
    _password.dispose();
    _code.dispose();
    super.dispose();
  }

  void _selectMethod(IamLoginMethod method) {
    if (method == _method) return;
    setState(() {
      _method = method;
      _validationMessage = null;
      _codeSent = false;
      _code.clear();
    });
  }

  void _clearValidation([String? _]) {
    if (_validationMessage != null) setState(() => _validationMessage = null);
  }

  String _accountRequired(L10n l10n) => switch (_method) {
    IamLoginMethod.phone => l10n.iamLoginPhoneRequired,
    IamLoginMethod.email => l10n.iamLoginEmailRequired,
    IamLoginMethod.password => l10n.iamLoginAccountRequired,
  };

  String _methodSubtitle(L10n l10n) => switch (_method) {
    IamLoginMethod.phone => l10n.iamLoginPhoneSubtitle,
    IamLoginMethod.email => l10n.iamLoginEmailSubtitle,
    IamLoginMethod.password => l10n.iamLoginPasswordSubtitle,
  };

  Future<void> _sendCode() async {
    final l10n = context.l10n;
    final account = _account.text.trim();
    if (account.isEmpty) {
      setState(() => _validationMessage = _accountRequired(l10n));
      return;
    }
    if (!_config.codeLoginEnabledFor(account)) {
      setState(() => _validationMessage = l10n.iamLoginCodeUnavailable);
      return;
    }
    setState(() => _validationMessage = null);
    final sent = await widget.controller.requestVerificationCode(
      account: account,
      scene: IamFlutterMobileVerificationScene.login,
    );
    if (!mounted) return;
    if (sent) setState(() => _codeSent = true);
  }

  Future<void> _submit() async {
    final l10n = context.l10n;
    final account = _account.text.trim();
    if (!_agreed) {
      setState(() => _validationMessage = l10n.iamLoginAgreementRequired);
      return;
    }
    if (account.isEmpty) {
      setState(() => _validationMessage = _accountRequired(l10n));
      return;
    }
    if (_isCodeMode) {
      if (_code.text.trim().isEmpty) {
        setState(() => _validationMessage = l10n.iamErrorCodeRequired);
        return;
      }
    } else if (_password.text.isEmpty) {
      setState(() => _validationMessage = l10n.iamLoginPasswordRequired);
      return;
    }
    setState(() => _validationMessage = null);
    final signedIn = _isCodeMode
        ? await widget.controller.signInWithCode(account: account, code: _code.text, accountType: _requestAccountType)
        : await widget.controller.signIn(password: _password.text, username: account, accountType: _requestAccountType);
    if (!mounted) return;
    if (signedIn) widget.onSignedIn?.call();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = DshColors.of(context);
    final methods = _methods;
    final error = _validationMessage ?? _state.errorMessage;
    final showForgot = _config.recoveryEnabled && widget.onOpenForgotPassword != null;
    final showRegister = _config.registerEnabled && widget.onOpenRegister != null;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: dshSystemOverlay(theme.brightness),
      child: AppBackdrop(
        child: Scaffold(
          backgroundColor: Colors.transparent,
          body: SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 440),
                child: LayoutBuilder(
                  builder: (context, constraints) => SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(24, 20, 24, 20),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(minHeight: constraints.maxHeight - 40),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const SizedBox(height: 8),
                          const Center(child: BrandMark(size: 60)),
                          const SizedBox(height: 18),
                          Text(l10n.iamLoginTitle, textAlign: TextAlign.center, style: theme.textTheme.headlineMedium),
                          const SizedBox(height: 6),
                          Text(
                            l10n.iamLoginSubtitle,
                            textAlign: TextAlign.center,
                            style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
                          ),
                          const SizedBox(height: 26),
                          if (methods.length > 1) ...[
                            _MethodPicker(methods: methods, selected: _method, onSelected: _selectMethod),
                            const SizedBox(height: 24),
                          ],
                          if (_config.hasLoginAccountScopePolicy && _loginAccountTypes.length > 1) ...[
                            SegmentedButton<String>(
                              segments: [
                                for (final accountType in _loginAccountTypes)
                                  ButtonSegment<String>(
                                    value: accountType,
                                    label: Text(
                                      accountType == 'enterprise'
                                          ? l10n.iamLoginEnterpriseChoice
                                          : l10n.iamLoginPersonalChoice,
                                    ),
                                  ),
                              ],
                              selected: {_effectiveAccountType},
                              onSelectionChanged: (selection) {
                                if (selection.isNotEmpty) setState(() => _accountType = selection.first);
                              },
                            ),
                            const SizedBox(height: 16),
                          ],
                          Text(
                            _methodSubtitle(l10n),
                            style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary),
                          ),
                          const SizedBox(height: 10),
                          ..._fields(context, l10n),
                          if (_state.notice == 'code-sent' || _codeSent) ...[
                            const SizedBox(height: 10),
                            _FormNotice(
                              icon: Icons.mark_email_read_outlined,
                              message: l10n.iamLoginCodeSent,
                              color: colors.success,
                            ),
                          ],
                          if (error != null) ...[
                            const SizedBox(height: 10),
                            _FormNotice(icon: Icons.error_outline_rounded, message: error, color: colors.danger),
                          ],
                          const SizedBox(height: 20),
                          FilledButton(
                            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                            onPressed: _state.submitting ? null : _submit,
                            child: _state.submitting
                                ? const SizedBox(
                                    height: 18,
                                    width: 18,
                                    child: CircularProgressIndicator(strokeWidth: 2),
                                  )
                                : Text(l10n.iamLoginSubmit),
                          ),
                          const SizedBox(height: 14),
                          _AgreementRow(
                            agreed: _agreed,
                            onChanged: (value) => setState(() {
                              _agreed = value;
                              if (value) _validationMessage = null;
                            }),
                          ),
                          if (showForgot || showRegister) ...[
                            const SizedBox(height: 6),
                            Wrap(
                              alignment: WrapAlignment.spaceBetween,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              spacing: 8,
                              children: [
                                if (showForgot)
                                  TextButton(
                                    onPressed: widget.onOpenForgotPassword,
                                    child: Text(l10n.iamLoginForgotPassword),
                                  ),
                                if (showRegister)
                                  TextButton(
                                    onPressed: widget.onOpenRegister,
                                    child: Text(l10n.iamLoginRegisterPrompt),
                                  ),
                              ],
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _fields(BuildContext context, L10n l10n) {
    switch (_method) {
      case IamLoginMethod.phone:
      case IamLoginMethod.email:
        final phone = _method == IamLoginMethod.phone;
        return [
          _LoginField(
            controller: _account,
            hint: phone ? l10n.iamLoginPhoneHint : l10n.iamLoginEmailHint,
            icon: phone ? Icons.smartphone_rounded : Icons.alternate_email_rounded,
            keyboardType: phone ? TextInputType.phone : TextInputType.emailAddress,
            autofillHints: [phone ? AutofillHints.telephoneNumber : AutofillHints.email],
            textInputAction: TextInputAction.next,
            onChanged: _clearValidation,
          ),
          const SizedBox(height: 12),
          _LoginField(
            controller: _code,
            hint: l10n.iamLoginCodeHint,
            icon: Icons.shield_outlined,
            keyboardType: TextInputType.number,
            autofillHints: const [AutofillHints.oneTimeCode],
            textInputAction: TextInputAction.done,
            onChanged: _clearValidation,
            onSubmitted: (_) => _submit(),
            suffix: TextButton(
              onPressed: _state.sendingCode ? null : _sendCode,
              child: _state.sendingCode
                  ? const SizedBox(height: 16, width: 16, child: CircularProgressIndicator(strokeWidth: 2))
                  : Text(_codeSent ? l10n.iamLoginResendCode : l10n.iamLoginSendCode),
            ),
          ),
        ];
      case IamLoginMethod.password:
        return [
          _LoginField(
            controller: _account,
            hint: l10n.iamLoginAccountHint,
            icon: Icons.person_outline_rounded,
            keyboardType: TextInputType.text,
            autofillHints: const [AutofillHints.username],
            textInputAction: TextInputAction.next,
            onChanged: _clearValidation,
          ),
          const SizedBox(height: 12),
          _LoginField(
            controller: _password,
            hint: l10n.iamLoginPasswordHint,
            icon: Icons.lock_outline_rounded,
            keyboardType: TextInputType.visiblePassword,
            obscureText: _obscurePassword,
            autofillHints: const [AutofillHints.password],
            textInputAction: TextInputAction.done,
            onChanged: _clearValidation,
            onSubmitted: (_) => _submit(),
            suffix: IconButton(
              tooltip: _obscurePassword ? l10n.iamLoginShowPassword : l10n.iamLoginHidePassword,
              onPressed: () => setState(() => _obscurePassword = !_obscurePassword),
              icon: Icon(_obscurePassword ? Icons.visibility_outlined : Icons.visibility_off_outlined, size: 20),
            ),
          ),
        ];
    }
  }
}

/// The method icons under the brand header: phone code, email code and
/// username & password, the chosen one filled with the accent container.
class _MethodPicker extends StatelessWidget {
  const _MethodPicker({required this.methods, required this.selected, required this.onSelected});

  final List<IamLoginMethod> methods;
  final IamLoginMethod selected;
  final ValueChanged<IamLoginMethod> onSelected;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Wrap(
      alignment: WrapAlignment.center,
      spacing: 12,
      runSpacing: 12,
      children: [
        for (final method in methods)
          _MethodButton(
            method: method,
            icon: switch (method) {
              IamLoginMethod.phone => Icons.smartphone_rounded,
              IamLoginMethod.email => Icons.alternate_email_rounded,
              IamLoginMethod.password => Icons.password_rounded,
            },
            label: switch (method) {
              IamLoginMethod.phone => l10n.iamLoginPhone,
              IamLoginMethod.email => l10n.iamLoginEmail,
              IamLoginMethod.password => l10n.iamLoginPassword,
            },
            selected: method == selected,
            onTap: () => onSelected(method),
          ),
      ],
    );
  }
}

class _MethodButton extends StatelessWidget {
  const _MethodButton({
    required this.method,
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IamLoginMethod method;
  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = DshColors.of(context);
    final idleFill = scheme.brightness == Brightness.dark
        ? scheme.onSurface.withValues(alpha: 0.08)
        : scheme.onSurface.withValues(alpha: 0.05);
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: InkWell(
        key: ValueKey('iam-method-${method.name}'),
        customBorder: const StadiumBorder(),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedContainer(
                duration: AppMotion.of(context, AppMotion.quick),
                width: 52,
                height: 52,
                decoration: BoxDecoration(shape: BoxShape.circle, color: selected ? scheme.primaryContainer : idleFill),
                child: Icon(icon, size: 24, color: selected ? scheme.onPrimaryContainer : scheme.onSurfaceVariant),
              ),
              const SizedBox(height: 6),
              Text(
                label,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: selected ? scheme.primary : colors.textTertiary,
                  fontWeight: selected ? FontWeight.w600 : null,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LoginField extends StatelessWidget {
  const _LoginField({
    required this.controller,
    required this.hint,
    required this.icon,
    required this.keyboardType,
    required this.autofillHints,
    required this.textInputAction,
    this.obscureText = false,
    this.suffix,
    this.onChanged,
    this.onSubmitted,
  });

  final TextEditingController controller;
  final String hint;
  final IconData icon;
  final TextInputType keyboardType;
  final List<String> autofillHints;
  final TextInputAction textInputAction;
  final bool obscureText;
  final Widget? suffix;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: hint,
      child: TextField(
        controller: controller,
        keyboardType: keyboardType,
        textInputAction: textInputAction,
        obscureText: obscureText,
        autocorrect: false,
        enableSuggestions: false,
        autofillHints: autofillHints,
        onChanged: onChanged,
        onSubmitted: onSubmitted,
        style: Theme.of(context).textTheme.bodyLarge,
        decoration: InputDecoration(hintText: hint, prefixIcon: Icon(icon, size: 20), suffixIcon: suffix),
      ),
    );
  }
}

/// The service-agreement consent: circular tick plus the app's consent copy.
/// Tapping the copy toggles the tick as well.
class _AgreementRow extends StatelessWidget {
  const _AgreementRow({required this.agreed, required this.onChanged});

  final bool agreed;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        SizedBox(
          width: 24,
          height: 24,
          child: Checkbox(
            value: agreed,
            onChanged: (value) => onChanged(value ?? false),
            shape: const CircleBorder(),
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            visualDensity: VisualDensity.compact,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => onChanged(!agreed),
            child: Text(
              context.l10n.iamLoginAgreement,
              style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary, height: 1.4),
            ),
          ),
        ),
      ],
    );
  }
}

class _FormNotice extends StatelessWidget {
  const _FormNotice({required this.icon, required this.message, required this.color});

  final IconData icon;
  final String message;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 1),
          child: Icon(icon, size: 16, color: color),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Text(message, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: color, height: 1.4)),
        ),
      ],
    );
  }
}
