import 'package:flutter/foundation.dart';
import 'package:dsh_remote/dsh_remote.dart' as remote;

import '../link_status.dart';
import '../relay/dsh_remote_backend.dart';
import '../relay/relay_backend.dart';
import 'iam_runtime.dart';

/// Stable server-projected login scope (`tenant|organization|user`) for device
/// credentials. It is cache/identity namespacing only, never a credential.
String? iamRemoteScopeOf(IamRuntime runtime) {
  final context = runtime.contextStore.current;
  if (context == null) return null;
  final tenant = context.tenantId?.trim() ?? '';
  final organization = context.organizationId?.trim() ?? '';
  final user = context.userId?.trim() ?? '';
  if (tenant.isEmpty && organization.isEmpty && user.isEmpty) return null;
  return '$tenant|${organization.isEmpty ? '0' : organization}|$user';
}

/// Synchronizes the app's verified SDKWork IAM session into the Remote
/// protocol client's memory and registers this device with the app-api device
/// authority when needed. The IAM tokens are never persisted here.
Future<void> syncIamRemoteSession(
  IamRuntime runtime, {
  required RelayBackend backend,
  required void Function() invalidateRemoteAccount,
  Future<void> Function({String? authToken, String? accessToken, String? account, String? serverUrl, String? scope})? syncLocalHost,
}) async {
  if (backend is! DshRemoteRelayBackend) return;
  // The app's global TokenManager is the shared credential transport; read
  // the dual tokens from it and keep the context store for the account label.
  final authToken = runtime.tokenManager.currentAuthToken?.trim();
  final accessToken = runtime.tokenManager.currentAccessToken?.trim();
  final context = runtime.contextStore.current;
  if (authToken == null || authToken.isEmpty || accessToken == null || accessToken.isEmpty
      || context == null || !context.isComplete) {
    backend.setIamSession(null);
    await syncLocalHost?.call();
    invalidateRemoteAccount();
    return;
  }
  // A legacy self-hosted sign-in or QR pairing on a custom Server keeps its
  // own device credentials and authority; do not overwrite it from the page's
  // app-api IAM session. Credentials saved before providers were recorded have
  // no provider and are legacy too.
  final existing = await backend.account.currentUser();
  if (existing != null && existing.provider != 'sdkwork-iam') {
    backend.setIamSession(null);
    await syncLocalHost?.call();
    invalidateRemoteAccount();
    return;
  }
  final tokens = remote.IamSessionTokens(authToken: authToken, accessToken: accessToken);
  final account = context.userId ?? 'sdkwork-iam';
  final scope = iamRemoteScopeOf(runtime);
  backend.setIamSession(tokens);
  await syncLocalHost?.call(
    authToken: tokens.authToken,
    accessToken: tokens.accessToken,
    account: account,
    serverUrl: backend.account.serverUrl.toString(),
    scope: scope,
  );
  try {
    await backend.signInWithIam(tokens, account: account, scope: scope);
  } on HostLinkError catch (error) {
    // Offline or authority outage: keep the memory session so a later
    // reconnect/refresh can still re-authorize the device.
    debugPrint('[iam-remote] device registration deferred: ${error.detail ?? error.kind.name}');
  }
  invalidateRemoteAccount();
}
