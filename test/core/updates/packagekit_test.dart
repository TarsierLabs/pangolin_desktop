import 'package:dbus/dbus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pangolin/core/updates/packagekit.dart';
import 'package:pangolin/settings/updates_controller.dart';

import '../fakes/fake_bus.dart';

const String pk = PackageKitClient.busName;
const String daemon = PackageKitClient.daemonPath;
const String txIface = PackageKitClient.transactionInterface;

/// A fake PackageKit: each transaction gets a path; [script] runs when the
/// transaction's method is called and emits its signals.
class FakePackageKit {
  final FakeBus bus = FakeBus();
  int _next = 0;
  final Map<String, void Function(String tx, List<DBusValue> args)> script = {};

  FakePackageKit() {
    bus.setProps(daemon, PackageKitClient.daemonInterface, {
      'VersionMajor': const DBusUint32(1),
      'VersionMinor': const DBusUint32(3),
      'VersionMicro': const DBusUint32(1),
    });
    bus.setProps(daemon, PackageKitClient.offlineInterface, {'UpdatePrepared': const DBusBoolean(false)});
    bus.onCall = (path, interface, method, args) {
      if (method == 'CreateTransaction') return [DBusObjectPath('/tx/${++_next}')];
      final void Function(String, List<DBusValue>)? s = script[method];
      if (interface == txIface && s != null) s(path, args);
      return const [];
    };
  }

  void package(String tx, int info, String id, [String summary = '']) =>
      bus.emitSignal(tx, txIface, 'Package', [DBusUint32(info), DBusString(id), DBusString(summary)]);

  void finished(String tx, [int exit = 1]) =>
      bus.emitSignal(tx, txIface, 'Finished', [DBusUint32(exit), const DBusUint32(10)]);

  void defaultUpdates() {
    script['GetUpdates'] = (tx, _) {
      package(tx, 5, 'nano;7.2-2;amd64;debian', 'small editor');
      package(tx, 8, 'openssl;3.0.15-1;amd64;debian-security', 'TLS library');
      package(tx, 6, 'curl;8.5.0-2;amd64;debian', 'URL tool');
      finished(tx);
    };
  }
}

void main() {
  test('PackageId parses name;version;arch;data', () {
    final PackageId id = PackageId.parse('openssl;3.0.15-1;amd64;debian-security');
    expect([id.name, id.version, id.arch, id.data], ['openssl', '3.0.15-1', 'amd64', 'debian-security']);
    expect(PackageId.parse('odd').version, '');
  });

  test('version, or null when PackageKit is not installed', () async {
    final FakePackageKit f = FakePackageKit();
    expect(await PackageKitClient(f.bus).version(), '1.3.1');
    f.bus.unknownServices.add(pk);
    expect(await PackageKitClient(f.bus).version(), isNull);
  });

  test('getUpdates: hints, filter, sorted most urgent first', () async {
    final FakePackageKit f = FakePackageKit()..defaultUpdates();
    final List<PackageUpdate> u = await PackageKitClient(f.bus, locale: 'de_DE.UTF-8').getUpdates();
    expect(u.map((x) => x.id.name), ['openssl', 'curl', 'nano']);
    expect(u.first.severity, UpdateSeverity.security);
    expect(u.first.summary, 'TLS library');

    final hints = f.bus.calls.firstWhere((c) => c.method == 'SetHints');
    expect(hints.args.single.asStringArray(), ['interactive=true', 'locale=de_DE.UTF-8']);
    final get = f.bus.calls.firstWhere((c) => c.method == 'GetUpdates');
    expect(get.args.single.asUint64(), PackageKitClient.filterNone);
    expect(get.path, '/tx/1');
  });

  test('update: trusted only, download-only flag, strongest restart, interactive', () async {
    final FakePackageKit f = FakePackageKit();
    f.script['UpdatePackages'] = (tx, _) {
      f.bus.emitSignal(tx, txIface, 'RequireRestart', [const DBusUint32(2), const DBusString('a;1;amd64;x')]);
      f.bus.emitSignal(tx, txIface, 'RequireRestart', [const DBusUint32(6), const DBusString('linux;6;amd64;x')]);
      f.finished(tx);
    };
    final PackageKitClient c = PackageKitClient(f.bus);
    final UpdateOutcome o = await c.update([PackageId.parse('linux;6;amd64;x')]);
    expect(o.restart, RestartKind.system);
    final call = f.bus.calls.lastWhere((c) => c.method == 'UpdatePackages');
    expect(call.args[0].asUint64(), PackageKitClient.flagOnlyTrusted);
    expect(call.args[1].asStringArray(), ['linux;6;amd64;x']);
    expect(call.interactive, isTrue);

    await c.update([PackageId.parse('a;1;amd64;x')], downloadOnly: true);
    expect(
      f.bus.calls.lastWhere((c) => c.method == 'UpdatePackages').args[0].asUint64(),
      PackageKitClient.flagOnlyTrusted | PackageKitClient.flagOnlyDownload,
    );
  });

  test("errors carry PackageKit's text; cancellation is its own exception", () async {
    final FakePackageKit f = FakePackageKit();
    f.script['RefreshCache'] = (tx, _) {
      f.bus.emitSignal(
          tx, txIface, 'ErrorCode', [const DBusUint32(21), const DBusString('Cannot reach deb.debian.org')]);
      f.finished(tx, 2);
    };
    final PackageKitClient c = PackageKitClient(f.bus);
    await expectLater(
      c.refresh(),
      throwsA(isA<PackageKitException>().having((e) => e.message, 'message', 'Cannot reach deb.debian.org')),
    );
    f.script['RefreshCache'] = (tx, _) => f.finished(tx, PackageKitClient.exitCancelled);
    await expectLater(c.refresh(), throwsA(isA<PackageKitCancelled>()));
  });

  test('a transaction destroyed without Finished does not hang', () async {
    final FakePackageKit f = FakePackageKit();
    f.script['RefreshCache'] = (tx, _) => f.bus.emitSignal(tx, txIface, 'Destroy');
    await expectLater(PackageKitClient(f.bus).refresh(), throwsA(isA<PackageKitException>()));
  });

  test('progress from the transaction properties; 101 means unknown', () async {
    final FakePackageKit f = FakePackageKit();
    final List<TransactionProgress> seen = [];
    f.script['UpdatePackages'] = (tx, _) {
      f.bus.setProps(tx, txIface, {'Percentage': const DBusUint32(40), 'Status': const DBusUint32(8)});
      f.bus.emitChanged(tx);
    };
    final PackageKitClient c = PackageKitClient(f.bus);
    final Future<UpdateOutcome> running = c.update([PackageId.parse('a;1;amd64;x')], progress: seen.add);
    await Future<void>.delayed(Duration.zero);
    f.package('/tx/1', 11, 'a;1;amd64;x');
    await Future<void>.delayed(Duration.zero);
    f.bus.setProps('/tx/1', txIface, {'Percentage': const DBusUint32(101), 'Status': const DBusUint32(2)});
    f.bus.emitChanged('/tx/1');
    await Future<void>.delayed(Duration.zero);
    f.finished('/tx/1');
    await running;
    expect(seen.first.percent, 40);
    expect(seen.first.label, 'Downloading packages');
    expect(seen.any((p) => p.package == 'a'), isTrue);
    expect(seen.last.percent, isNull);
  });

  test('cancel calls Cancel on the running transaction', () async {
    final FakePackageKit f = FakePackageKit();
    final PackageKitCancel cancel = PackageKitCancel();
    final Future<void> running = PackageKitClient(f.bus).refresh(cancel: cancel);
    await Future<void>.delayed(Duration.zero);
    await cancel.cancel();
    expect(f.bus.calls.last.method, 'Cancel');
    expect(f.bus.calls.last.path, '/tx/1');
    f.finished('/tx/1', PackageKitClient.exitCancelled);
    await expectLater(running, throwsA(isA<PackageKitCancelled>()));
  });

  test('update details', () async {
    final FakePackageKit f = FakePackageKit();
    f.script['GetUpdateDetail'] = (tx, _) {
      f.bus.emitSignal(tx, txIface, 'UpdateDetail', [
        const DBusString('openssl;3;amd64;debian-security'),
        DBusArray.string([]),
        DBusArray.string([]),
        DBusArray.string([]),
        DBusArray.string(['https://bugs.debian.org/1']),
        DBusArray.string(['CVE-2026-0001']),
        const DBusUint32(4),
        const DBusString('Fixes a buffer overflow.'),
        const DBusString('* upload'),
        const DBusUint32(0),
        const DBusString(''),
        const DBusString(''),
      ]);
      f.finished(tx);
    };
    final List<UpdateDetail> d =
        await PackageKitClient(f.bus).getUpdateDetails([PackageId.parse('openssl;3;amd64;debian-security')]);
    expect(d.single.cves, ['CVE-2026-0001']);
    expect(d.single.text, 'Fixes a buffer overflow.');
    expect(d.single.restart, RestartKind.system);
  });

  test('offline updates', () async {
    final FakePackageKit f = FakePackageKit();
    final PackageKitClient c = PackageKitClient(f.bus);
    expect(await c.offlineUpdatePrepared(), isFalse);
    await c.triggerOfflineUpdate();
    final trigger = f.bus.calls.last;
    expect([trigger.interface, trigger.method, trigger.args.single.asString(), trigger.interactive],
        [PackageKitClient.offlineInterface, 'Trigger', 'reboot', true]);
  });

  group('UpdatesController', () {
    test('unavailable without PackageKit', () async {
      final FakePackageKit f = FakePackageKit();
      f.bus.unknownServices.add(pk);
      final UpdatesController c = UpdatesController(PackageKitClient(f.bus));
      await c.start();
      expect(c.phase, UpdatesPhase.unavailable);
    });

    test('lists known updates at start; check refreshes first', () async {
      final FakePackageKit f = FakePackageKit()..defaultUpdates();
      f.script['RefreshCache'] = (tx, _) => f.finished(tx);
      final UpdatesController c = UpdatesController(PackageKitClient(f.bus));
      await c.start();
      expect(c.phase, UpdatesPhase.idle);
      expect(c.updates.length, 3);
      expect(c.securityCount, 1);
      expect(f.bus.calls.any((x) => x.method == 'RefreshCache'), isFalse);
      await c.check();
      expect(f.bus.calls.map((x) => x.method).where((m) => m == 'RefreshCache' || m == 'GetUpdates'),
          ['GetUpdates', 'RefreshCache', 'GetUpdates']);
      expect(c.lastChecked, isNotNull);
    });

    test('install on restart: download only, trigger, reboot', () async {
      final FakePackageKit f = FakePackageKit()..defaultUpdates();
      f.script['UpdatePackages'] = (tx, _) => f.finished(tx);
      int reboots = 0;
      final UpdatesController c = UpdatesController(PackageKitClient(f.bus), reboot: () async => reboots++);
      await c.start();
      await c.installOnRestart();
      final List<String> methods = f.bus.calls.map((x) => x.method).toList();
      expect(methods.indexOf('UpdatePackages'), lessThan(methods.indexOf('Trigger')));
      expect(
        f.bus.calls.firstWhere((x) => x.method == 'UpdatePackages').args[0].asUint64() &
            PackageKitClient.flagOnlyDownload,
        isNonZero,
      );
      expect(reboots, 1);
      expect(c.offlinePrepared, isTrue);
      expect(c.phase, UpdatesPhase.idle);
    });

    test('install now reports the needed restart; failures become the error', () async {
      final FakePackageKit f = FakePackageKit()..defaultUpdates();
      f.script['UpdatePackages'] = (tx, _) {
        f.bus.emitSignal(tx, txIface, 'RequireRestart', [const DBusUint32(4), const DBusString('x;1;a;b')]);
        f.finished(tx);
      };
      final UpdatesController c = UpdatesController(PackageKitClient(f.bus));
      await c.start();
      await c.installNow();
      expect(c.restartNeeded, RestartKind.system);
      expect(c.error, isNull);

      f.script['UpdatePackages'] = (tx, _) {
        f.bus.emitSignal(tx, txIface, 'ErrorCode', [const DBusUint32(1), const DBusString('dpkg was interrupted')]);
        f.finished(tx, 2);
      };
      await c.installNow();
      expect(c.error, 'dpkg was interrupted');
      expect(c.phase, UpdatesPhase.idle);
    });
  });
}
