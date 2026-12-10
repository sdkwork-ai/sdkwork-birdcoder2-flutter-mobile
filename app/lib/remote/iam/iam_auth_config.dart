// The auth policy this build offers on the SDKWork IAM login surface
// (sdkwork-specs IAM_LOGIN_INTEGRATION_SPEC section 5, IAM_SPEC):
//
// - the host's `/system/iam/verification_policy` is the authority: registration
//   is offered only when the deployment says it is enabled, and the email /
//   phone verification requirements are the server's;
// - this app signs in with the password grant. The generated IAM app SDK's
//   `sessions.create` command has no verification-code field, so code login is
//   not advertised (the screen would have no approved call to make);
// - registration goes through the IAM app SDK's `registrations.create` and
//   verification-code requests through `verificationCodeRequests.create`,
//   both credential-entry-bootstrap calls.
//
// The endpoint is advisory for the screen: if it cannot be read, the app keeps
// the verified standalone-production policy (email and phone registration,
// no code step) instead of hiding registration behind a transient failure.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sdkwork_iam_flutter_mobile_auth/sdkwork_iam_flutter_mobile_auth.dart';

import 'iam_auth_data_source.dart' show iamAppSdkClientProvider;

/// The policy used before the host answers, and when it cannot: the
/// standalone-production deployment's policy (registration on for the contact
/// channels, no verification code step).
const defaultIamAuthRuntimeConfig = IamFlutterMobileAuthRuntimeConfig(
  loginMethods: ['password'],
  registerMethods: ['email', 'phone'],
  verificationPolicy: IamFlutterMobileAuthVerificationPolicy(
    emailRegistrationVerificationRequired: false,
    phoneRegistrationVerificationRequired: false,
  ),
);

/// The host's public auth policy, read once per app run.
final iamAuthRuntimeConfigProvider = FutureProvider<IamFlutterMobileAuthRuntimeConfig>((ref) async {
  try {
    final client = ref.watch(iamAppSdkClientProvider);
    final data = (await client.system.iamVerificationPolicyRetrieve())?.data;
    return iamAuthRuntimeConfigFromPolicy(data is Map ? Map<String, dynamic>.from(data) : null);
  } catch (_) {
    return defaultIamAuthRuntimeConfig;
  }
});

/// Maps `/system/iam/verification_policy` onto the auth screen's policy model.
IamFlutterMobileAuthRuntimeConfig iamAuthRuntimeConfigFromPolicy(Map<String, dynamic>? policy) {
  final registrationEnabled = _readBool(policy, const ['registrationEnabled']) ?? true;
  final emailVerification =
      _readBool(policy, const ['emailRegistrationVerificationRequired', 'emailRegisterVerificationRequired']) ?? false;
  final phoneVerification =
      _readBool(policy, const ['phoneRegistrationVerificationRequired', 'phoneRegisterVerificationRequired']) ?? false;
  return IamFlutterMobileAuthRuntimeConfig(
    loginMethods: const ['password'],
    // The server's registration handler accepts email and phone accounts; the
    // policy carries one switch for registration and one verification flag per
    // contact channel.
    registerMethods: registrationEnabled ? const ['email', 'phone'] : const [],
    verificationPolicy: IamFlutterMobileAuthVerificationPolicy(
      emailRegistrationVerificationRequired: emailVerification,
      phoneRegistrationVerificationRequired: phoneVerification,
    ),
  );
}

bool? _readBool(Map<String, dynamic>? source, List<String> keys) {
  if (source == null) return null;
  for (final key in keys) {
    final value = source[key];
    if (value is bool) return value;
  }
  return null;
}
