import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/hosts_state.dart';

/// Connects the signed-in SDKWork IAM account to its DSH Remote host through
/// the standard ds-harness-remote path, without a QR pairing step: once the
/// account directory lists an online host, that host becomes active and the
/// relay link connects.
///
/// A host already chosen (and still listed) is kept. A host whose identity key
/// changed is never trusted automatically.
class RemoteAutoConnect extends ConsumerStatefulWidget {
  const RemoteAutoConnect({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<RemoteAutoConnect> createState() => _RemoteAutoConnectState();
}

class _RemoteAutoConnectState extends ConsumerState<RemoteAutoConnect> {
  String? _selected;

  Future<void> _sync(RelayAccountState account) async {
    if (!mounted || !account.signedIn || account.hostsFailed) return;
    final hosts = account.hosts;
    if (hosts.isEmpty) return;
    // The host chosen on an earlier launch is restored asynchronously; never
    // replace it before that settles.
    await ref.read(activeHostProvider.notifier).ready;
    if (!mounted) return;
    final active = ref.read(activeHostProvider);
    if (active.kind == HostKind.relay && account.hostById(active.id) != null) return;
    final candidate = hosts.where((host) => host.online && _trustable(host)).firstOrNull;
    if (candidate == null || candidate.id == _selected) return;
    _selected = candidate.id;
    final backend = ref.read(relayBackendProvider);
    // The descriptor comes from the server's authorized device directory; a
    // first connect pins exactly that key, as the trust dialog would.
    if (candidate.trust == RelayTrust.unpinned) backend.approveHost(candidate);
    ref.read(activeHostProvider.notifier).select(HostRef.relay(candidate.id, name: candidate.name));
  }

  static bool _trustable(RelayHost host) =>
      host.trust != RelayTrust.keyChanged && host.trust != RelayTrust.unknown;

  @override
  Widget build(BuildContext context) {
    final account = ref.watch(relayAccountProvider).asData?.value;
    if (account != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_sync(account));
      });
    }
    return widget.child;
  }
}
