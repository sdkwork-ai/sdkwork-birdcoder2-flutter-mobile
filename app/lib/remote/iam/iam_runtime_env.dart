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
const _oem = String.fromEnvironment('SDKWORK_OEM');
const _oemDomain = String.fromEnvironment('SDKWORK_OEM_DOMAIN');
const _oemBindingSha256 = String.fromEnvironment('SDKWORK_OEM_BINDING_SHA256');
const _brandName = String.fromEnvironment('SDKWORK_BRAND_NAME');
const _vendorName = String.fromEnvironment('SDKWORK_VENDOR_NAME');
const _primaryDomain = String.fromEnvironment('SDKWORK_PRIMARY_DOMAIN');

/// Non-secret OEM identity projected from the selected binding into the
/// materialized Flutter profile carrier. Display/diagnostics only; never a
/// second selection authority or credential.
class IamOemIdentity {
  const IamOemIdentity({
    this.key = '',
    this.domain = '',
    this.bindingSha256 = '',
    this.brandName = '',
    this.vendorName = '',
    this.primaryDomain = '',
  });

  /// Identity carried by this build's `env/sdkwork.<profileId>.json`.
  static const current = IamOemIdentity(
    key: _oem,
    domain: _oemDomain,
    bindingSha256: _oemBindingSha256,
    brandName: _brandName,
    vendorName: _vendorName,
    primaryDomain: _primaryDomain,
  );

  final String key;
  final String domain;
  final String bindingSha256;
  final String brandName;
  final String vendorName;
  final String primaryDomain;

  bool get isBound => key.isNotEmpty && domain.isNotEmpty;
}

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
