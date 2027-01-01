import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/ui/remote/remote_auto_connect.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_relay.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<ProviderContainer> pump(WidgetTester tester, FakeRelayBackend backend) async {
    final container = ProviderContainer(overrides: [relayBackendProvider.overrideWithValue(backend)]);
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: RemoteAutoConnect(child: SizedBox.shrink())),
      ),
    );
    await tester.pumpAndSettle();
    return container;
  }

  testWidgets('picks the online host and pins its key once signed in', (tester) async {
    final backend = FakeRelayBackend(
      user: sampleRelayUser,
      hosts: const [
        RelayHost(id: 'nas', name: '书房 NAS', online: false, trust: RelayTrust.pinned),
        RelayHost(id: 'mac', name: '家里的 Mac', online: true, fingerprint: '3F2A 9C41 07BE', trust: RelayTrust.unpinned),
      ],
    );
    final container = await pump(tester, backend);

    expect(container.read(activeHostProvider), const HostRef.relay('mac', name: '家里的 Mac'));
    expect(backend.approved, {'mac'});
  });

  testWidgets('keeps a chosen host that is still listed', (tester) async {
    SharedPreferences.setMockInitialValues({ActiveHostController.prefsKey: const HostRef.relay('nas').encode()});
    final backend = FakeRelayBackend(
      user: sampleRelayUser,
      hosts: const [
        RelayHost(id: 'mac', name: '家里的 Mac', online: true, trust: RelayTrust.pinned),
        RelayHost(id: 'nas', name: '书房 NAS', online: true, trust: RelayTrust.pinned),
      ],
    );
    final container = await pump(tester, backend);

    expect(container.read(activeHostProvider), const HostRef.relay('nas'));
    expect(backend.approved, isEmpty);
  });

  testWidgets('never trusts a host whose key changed', (tester) async {
    final backend = FakeRelayBackend(
      user: sampleRelayUser,
      hosts: const [
        RelayHost(id: 'mac', name: '家里的 Mac', online: true, fingerprint: '3F2A 9C41 07BE', trust: RelayTrust.keyChanged),
      ],
    );
    final container = await pump(tester, backend);

    expect(container.read(activeHostProvider).isLocal, isTrue);
    expect(backend.approved, isEmpty);
  });

  testWidgets('does nothing while signed out', (tester) async {
    final backend = FakeRelayBackend(hosts: sampleRelayHosts);
    final container = await pump(tester, backend);

    expect(container.read(activeHostProvider).isLocal, isTrue);
    expect(backend.approved, isEmpty);
  });
}
