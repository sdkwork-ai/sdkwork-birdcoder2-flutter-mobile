// Server-resolved auth policy of the SDKWork IAM login surface
// (sdkwork-specs IAM_LOGIN_INTEGRATION_SPEC section 5.0, IAM_SSO_SPEC section 4).
//
// `GET /app/v3/api/system/iam/runtime` is the authority for the login entry
// (`auth.loginEntry`), the per-application account-scope policy
// (`accountScopePolicy`) and the capability method lists. The verification
// policy endpoint supplies the messaging verification switches (code login and
// contact verification). A failed runtime-metadata read or an unknown/missing
// login entry fails closed: the gate renders an unavailable/retry state and
// never falls back to a local credential form.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sdkwork_iam_flutter_mobile_auth/sdkwork_iam_flutter_mobile_auth.dart';

import 'iam_auth_data_source.dart' show iamAppSdkClientProvider;

/// Server-resolved login entry mode (IAM_SSO_SPEC section 4).
enum IamAuthLoginEntryState { local, sso, unavailable }

/// The server's `auth.loginEntry` object.
class IamAuthLoginEntry {
  const IamAuthLoginEntry({
    required this.state,
    this.policyRevision,
    this.ssoAuthorityId,
    this.ssoAuthorityRevision,
    this.ssoLoginOrigin,
  });

  /// Only an explicit `LOCAL` opens the integrated SDKWork IAM login screen.
  factory IamAuthLoginEntry.fromWire(Object? raw) {
    if (raw is! Map) return unavailable;
    final state = switch ((raw['state'] as Object?)?.toString().trim().toUpperCase()) {
      'LOCAL' => IamAuthLoginEntryState.local,
      'SSO' => IamAuthLoginEntryState.sso,
      'UNAVAILABLE' => IamAuthLoginEntryState.unavailable,
      _ => IamAuthLoginEntryState.unavailable,
    };
    if (state == IamAuthLoginEntryState.unavailable) return IamAuthLoginEntry(state: state);
    return IamAuthLoginEntry(
      state: state,
      policyRevision: _optionalString(raw['policyRevision']),
      ssoAuthorityId: _optionalString(raw['ssoAuthorityId']),
      ssoAuthorityRevision: _optionalString(raw['ssoAuthorityRevision']),
      ssoLoginOrigin: _optionalString(raw['ssoLoginOrigin']),
    );
  }

  static const unavailable = IamAuthLoginEntry(state: IamAuthLoginEntryState.unavailable);

  final IamAuthLoginEntryState state;
  final String? policyRevision;
  final String? ssoAuthorityId;
  final String? ssoAuthorityRevision;
  final String? ssoLoginOrigin;
}

/// Everything the login surface needs from the server's IAM runtime metadata.
class IamAuthRuntimePolicy {
  const IamAuthRuntimePolicy({required this.config, required this.loginEntry});

  final IamFlutterMobileAuthRuntimeConfig config;
  final IamAuthLoginEntry loginEntry;
}

/// Reads the runtime authority once per app run. Any runtime-metadata failure
/// is surfaced to the gate as an unavailable/retry state (never a local form).
final iamAuthRuntimePolicyProvider = FutureProvider<IamAuthRuntimePolicy>((ref) async {
  final client = ref.watch(iamAppSdkClientProvider);
  final runtimeResponse = await client.system.iamRuntimeRetrieve();
  final runtime = _asMap(runtimeResponse?.data);
  if (runtime == null) {
    throw StateError('The IAM runtime metadata response was empty.');
  }
  Map<String, dynamic>? verification;
  try {
    verification = _asMap((await client.system.iamVerificationPolicyRetrieve())?.data);
  } catch (_) {
    // Without the verification policy, messaging code flows stay off and no
    // additional channel is granted; plain local login still obeys runtime.
    verification = null;
  }
  return iamAuthRuntimePolicyFromMetadata(runtime, verificationPolicy: verification);
});

/// Pure mapping of the two public metadata documents onto the auth package's
/// policy model. Kept separate from the client so policy behavior is testable.
IamAuthRuntimePolicy iamAuthRuntimePolicyFromMetadata(
  Map<String, dynamic> metadata, {
  Map<String, dynamic>? verificationPolicy,
}) {
  final auth = _asMap(metadata['auth']) ?? const <String, dynamic>{};
  var loginEntry = IamAuthLoginEntry.fromWire(auth['loginEntry'] ?? metadata['loginEntry']);
  // Partial metadata that cannot describe the local capability must fail
  // closed instead of becoming LOCAL by omission.
  if (loginEntry.state == IamAuthLoginEntryState.local &&
      auth['loginMethods'] is! List &&
      auth['supportsLocalCredentials'] is! bool) {
    loginEntry = IamAuthLoginEntry.unavailable;
  }
  final scope = _asMap(metadata['accountScopePolicy']) ?? _asMap(auth['accountScopePolicy']);
  final verification = verificationPolicy ?? const <String, dynamic>{};

  bool? personalLoginEnabled;
  bool? enterpriseLoginEnabled;
  bool? personalRegistrationEnabled;
  bool? enterpriseRegistrationEnabled;
  if (scope != null) {
    personalLoginEnabled = _readBool(scope, const ['personalLoginEnabled']) ?? true;
    enterpriseLoginEnabled = _readBool(scope, const ['enterpriseLoginEnabled']) ?? true;
    personalRegistrationEnabled = _readBool(scope, const ['personalRegistrationEnabled']) ?? true;
    enterpriseRegistrationEnabled = _readBool(scope, const ['enterpriseRegistrationEnabled']) ?? true;
    // A registration channel is effective only behind an enabled matching
    // login channel (IAM_LOGIN_INTEGRATION_SPEC section 5.0.1).
    if (!personalLoginEnabled) personalRegistrationEnabled = false;
    if (!enterpriseLoginEnabled) enterpriseRegistrationEnabled = false;
  }

  final emailCodeLoginEnabled =
      _readBool(verification, const ['emailCodeLoginEnabled']) ??
      _readBool(metadata, const ['emailCodeLoginEnabled']) ??
      false;
  final phoneCodeLoginEnabled =
      _readBool(verification, const ['phoneCodeLoginEnabled']) ??
      _readBool(metadata, const ['phoneCodeLoginEnabled']) ??
      false;

  final runtimeLoginMethods = _readStringList(auth['loginMethods']);
  final loginMethods = <String>{};
  if (runtimeLoginMethods != null) {
    for (final method in runtimeLoginMethods) {
      if (method == 'password' || method == 'emailCode' || method == 'phoneCode') {
        loginMethods.add(method);
      }
    }
  } else if (_readBool(auth, const ['supportsLocalCredentials']) ?? true) {
    loginMethods.add('password');
  }
  if (!(_readBool(verification, const ['passwordLoginEnabled']) ?? true)) {
    loginMethods.remove('password');
  }
  if (emailCodeLoginEnabled) {
    loginMethods.add('emailCode');
  } else {
    loginMethods.remove('emailCode');
  }
  if (phoneCodeLoginEnabled) {
    loginMethods.add('phoneCode');
  } else {
    loginMethods.remove('phoneCode');
  }

  final registrationEnabled = _readBool(verification, const ['registrationEnabled']);
  var registerMethods = _readStringList(auth['registerMethods']);
  if (registrationEnabled == false) {
    registerMethods = const <String>[];
  } else if (registerMethods == null) {
    final supported = _readBool(auth, const ['supportsLocalCredentials']) ?? true;
    registerMethods = supported ? const <String>['email', 'phone'] : const <String>[];
  }
  registerMethods = registerMethods
      .where((method) => method == 'username' || method == 'email' || method == 'phone')
      .toList(growable: false);

  final runtimeRecoveryMethods = _readStringList(auth['recoveryMethods']);
  final recoveryMethods = (runtimeRecoveryMethods ??
          ((_readBool(auth, const ['supportsLocalCredentials']) ?? true)
              ? const <String>['email', 'phone']
              : const <String>[]))
      .where((method) => method == 'email' || method == 'phone')
      .toList(growable: false);

  final emailRegistrationVerificationRequired =
      _readBool(
        verification,
        const ['emailRegistrationVerificationRequired', 'emailRegisterVerificationRequired'],
      ) ??
      false;
  final phoneRegistrationVerificationRequired =
      _readBool(
        verification,
        const ['phoneRegistrationVerificationRequired', 'phoneRegisterVerificationRequired'],
      ) ??
      false;

  return IamAuthRuntimePolicy(
    loginEntry: loginEntry,
    config: IamFlutterMobileAuthRuntimeConfig(
      loginMethods: loginMethods.toList(growable: false),
      registerMethods: registerMethods,
      recoveryMethods: recoveryMethods,
      oauthLoginEnabled: _readBool(auth, const ['oauthLoginEnabled']) ?? false,
      verificationPolicy: IamFlutterMobileAuthVerificationPolicy(
        emailCodeLoginEnabled: emailCodeLoginEnabled,
        phoneCodeLoginEnabled: phoneCodeLoginEnabled,
        emailRegistrationVerificationRequired: emailRegistrationVerificationRequired,
        phoneRegistrationVerificationRequired: phoneRegistrationVerificationRequired,
      ),
      personalLoginEnabled: personalLoginEnabled,
      enterpriseLoginEnabled: enterpriseLoginEnabled,
      personalRegistrationEnabled: personalRegistrationEnabled,
      enterpriseRegistrationEnabled: enterpriseRegistrationEnabled,
    ),
  );
}

Map<String, dynamic>? _asMap(Object? value) =>
    value is Map ? Map<String, dynamic>.from(value) : null;

bool? _readBool(Map<String, dynamic>? source, List<String> keys) {
  if (source == null) return null;
  for (final key in keys) {
    final value = source[key];
    if (value is bool) return value;
  }
  return null;
}

List<String>? _readStringList(Object? value) {
  if (value is! List) return null;
  return [
    for (final item in value)
      if (item is String && item.trim().isNotEmpty) item.trim(),
  ];
}

String? _optionalString(Object? value) {
  if (value is! String) return null;
  final trimmed = value.trim();
  return trimmed.isEmpty ? null : trimmed;
}
