// Runtime configuration for this app's SDKWork IAM client.
//
// `sdkwork_iam_flutter_mobile_core` resolves the same values from
// `String.fromEnvironment`, but calls it outside a const context, where the Dart
// runtime returns the empty default instead of the compile-time value. The
// values here are top-level consts (so `--dart-define`/`--dart-define-from-file`
// land), and only the `;`-family reduction is done at runtime.

import 'package:sdkwork_iam_flutter_mobile_core/sdkwork_iam_flutter_mobile_core.dart';

const _environment = String.fromEnvironment('SDKWORK_ENVIRONMENT');
const _deploymentProfile = String.fromEnvironment('SDKWORK_DEPLOYMENT_PROFILE');
const _profileId = String.fromEnvironment('SDKWORK_PROFILE_ID');
const _runtimeTarget = String.fromEnvironment('SDKWORK_RUNTIME_TARGET');
const _appId = String.fromEnvironment('SDKWORK_APP_ID');
const _apiBaseUrl = String.fromEnvironment('SDKWORK_API_BASE_URL');
const _appApiBaseUrl = String.fromEnvironment('SDKWORK_APP_API_BASE_URL');
const _openApiBaseUrl = String.fromEnvironment('SDKWORK_OPEN_API_BASE_URL');
const _iamIssuer = String.fromEnvironment('SDKWORK_IAM_ISSUER');

/// This build's non-secret IAM runtime configuration.
SdkworkRuntimeEnv resolveIamRuntimeEnv() => SdkworkRuntimeEnv(
  environment: _environment,
  deploymentProfile: _deploymentProfile,
  profileId: _profileId,
  runtimeTarget: _runtimeTarget,
  appId: _appId,
  apiBaseUrl: sdkworkPrimaryOrigin(_apiBaseUrl),
  appApiBaseUrl: sdkworkPrimaryOrigin(_appApiBaseUrl),
  openApiBaseUrl: sdkworkPrimaryOrigin(_openApiBaseUrl),
  iamIssuer: sdkworkPrimaryOrigin(_iamIssuer),
);
