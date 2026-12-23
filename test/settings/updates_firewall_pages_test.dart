import 'package:dbus/dbus.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pangolin/core/firewall/firewalld.dart';
import 'package:pangolin/core/updates/packagekit.dart';
import 'package:pangolin/settings/backends.dart';
import 'package:pangolin/settings/pages/firewall_page.dart';
import 'package:pangolin/settings/pages/updates_page.dart';

import '../core/firewall/firewalld_test.dart' show FakeFirewall;
import '../core/updates/packagekit_test.dart' show FakePackageKit;

Future<void> pumpPage(WidgetTester tester, SettingsBackends backends, Widget page) async {
  tester.view.physicalSize = const Size(1200, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(home: SettingsScope(backends: backends, child: Scaffold(body: page))),
  );
  await tester.pumpAndSettle();
}

void main() {
  group('Updates page', () {
    testWidgets('lists updates, security first, with a count', (tester) async {
      final FakePackageKit f = FakePackageKit()..defaultUpdates();
      await pumpPage(
          tester, SettingsBackends(packageKit: PackageKitClient(f.bus), reboot: () async {}), const UpdatesPage());
      expect(find.text('3 updates are available'), findsOneWidget);
      expect(find.text('1 is a security update.'), findsOneWidget);
      expect(find.text('openssl'), findsOneWidget);
      expect(find.text('Restart & Install'), findsOneWidget);
    });

    testWidgets('Restart & Install asks, downloads, triggers and restarts', (tester) async {
      final FakePackageKit f = FakePackageKit()..defaultUpdates();
      f.script['UpdatePackages'] = (tx, _) => f.finished(tx);
      int reboots = 0;
      await pumpPage(
        tester,
        SettingsBackends(packageKit: PackageKitClient(f.bus), reboot: () async => reboots++),
        const UpdatesPage(),
      );
      await tester.tap(find.text('Restart & Install'));
      await tester.pumpAndSettle();
      expect(find.text('Restart and install updates?'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Restart & Install').last);
      await tester.pumpAndSettle();
      expect(f.bus.calls.map((c) => c.method), containsAllInOrder(['UpdatePackages', 'Trigger']));
      expect(reboots, 1);
    });

    testWidgets('up to date, and a missing PackageKit', (tester) async {
      final FakePackageKit f = FakePackageKit();
      f.script['GetUpdates'] = (tx, _) => f.finished(tx);
      await pumpPage(tester, SettingsBackends(packageKit: PackageKitClient(f.bus)), const UpdatesPage());
      expect(find.text('Your system is up to date'), findsOneWidget);
      expect(find.text('Restart & Install'), findsNothing); // no way to restart

      final FakePackageKit none = FakePackageKit();
      none.bus.unknownServices.add(PackageKitClient.busName);
      await pumpPage(tester, SettingsBackends(packageKit: PackageKitClient(none.bus)), const UpdatesPage());
      expect(find.textContaining('PackageKit is not installed'), findsOneWidget);
    });

    testWidgets("a failed check shows PackageKit's reason", (tester) async {
      final FakePackageKit f = FakePackageKit();
      f.script['GetUpdates'] = (tx, _) => f.finished(tx);
      f.script['RefreshCache'] = (tx, _) {
        f.bus.emitSignal(tx, PackageKitClient.transactionInterface, 'ErrorCode',
            [const DBusUint32(21), const DBusString('No network connection')]);
        f.finished(tx, 2);
      };
      await pumpPage(tester, SettingsBackends(packageKit: PackageKitClient(f.bus)), const UpdatesPage());
      await tester.tap(find.text('Check for Updates'));
      await tester.pumpAndSettle();
      expect(find.text('No network connection'), findsOneWidget);
    });
  });

  group('Firewall page', () {
    testWidgets('shows the zone, interfaces and allowed services; blocks one', (tester) async {
      final FakeFirewall f = FakeFirewall();
      await pumpPage(tester, SettingsBackends(firewall: FirewalldClient(f.bus)), const FirewallPage());
      expect(find.text('Firewall'), findsWidgets);
      expect(find.textContaining('incoming connections are blocked'), findsOneWidget);
      expect(find.text('enp1s0, wlp2s0'), findsOneWidget);
      expect(find.text('Remote login (SSH)'), findsOneWidget);

      await tester.tap(find.descendant(
        of: find.widgetWithText(ListTile, 'ssh'),
        matching: find.byTooltip('Block'),
      ));
      await tester.pumpAndSettle();
      expect(
        f.bus.calls.where((c) => c.method == 'removeService').map((c) => c.args.last.asString()),
        everyElement('ssh'),
      );
    });

    testWidgets('allowing a service picks from the list', (tester) async {
      final FakeFirewall f = FakeFirewall();
      await pumpPage(tester, SettingsBackends(firewall: FirewalldClient(f.bus)), const FirewallPage());
      await tester.tap(find.text('Allow a service…'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('service-search')), 'samba');
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, 'samba'));
      await tester.pumpAndSettle();
      expect(f.bus.calls.where((c) => c.method == 'addService').length, 2);
    });

    testWidgets('turning off asks first', (tester) async {
      final FakeFirewall f = FakeFirewall();
      await pumpPage(tester, SettingsBackends(firewall: FirewalldClient(f.bus)), const FirewallPage());
      await tester.tap(find.byType(Switch).first);
      await tester.pumpAndSettle();
      expect(find.text('Turn off the firewall?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(f.bus.calls.where((c) => c.method == 'StopUnit'), isEmpty);
    });

    testWidgets('not installed', (tester) async {
      final FakeFirewall f = FakeFirewall(running: false)..installed = false;
      await pumpPage(tester, SettingsBackends(firewall: FirewalldClient(f.bus)), const FirewallPage());
      expect(find.textContaining('No firewall is installed'), findsOneWidget);
      expect(find.byType(Switch), findsNothing);
    });
  });
}
