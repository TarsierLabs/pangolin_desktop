import 'dart:io';

import 'package:dbus/dbus.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pangolin/core/updates/packagekit.dart';
import 'package:pangolin/core/updates/update_notifier.dart';
import 'package:pangolin/services/app_window.dart';
import 'package:pangolin/services/update_notifier.dart';
import 'package:pangolin/settings/settings_app.dart';

import 'packagekit_test.dart' show FakePackageKit, daemon, txIface;

/// PackageKit with [updates] (info, id) on every GetUpdates.
FakePackageKit withUpdates(List<(int, String)> Function() updates, {void Function()? onRefresh}) {
  final FakePackageKit f = FakePackageKit();
  f.script['RefreshCache'] = (tx, _) {
    onRefresh?.call();
    f.finished(tx);
  };
  f.script['GetUpdates'] = (tx, _) {
    for (final (int info, String id) in updates()) {
      f.package(tx, info, id);
    }
    f.finished(tx);
  };
  return f;
}

void main() {
  final DateTime t0 = DateTime.utc(2026, 12, 1, 9);

  test('notice texts', () {
    expect(const UpdateNotice(total: 1, security: 0).body, '1 update is ready to install.');
    expect(const UpdateNotice(total: 1, security: 0).summary, 'Software updates available');
    expect(const UpdateNotice(total: 5, security: 2).body,
        '5 updates are ready to install. 2 of them fix security problems.');
    expect(const UpdateNotice(total: 5, security: 1).summary, 'Security updates available');
  });

  test('first check refreshes without asking, then tells about the updates once', () async {
    int refreshes = 0;
    final FakePackageKit f = withUpdates(
      () => [(8, 'openssl;3;amd64;debian-security'), (5, 'nano;7;amd64;debian')],
      onRefresh: () => refreshes++,
    );
    final InMemoryUpdateNotifierStore store = InMemoryUpdateNotifierStore();
    final List<UpdateNotice> shown = [];
    DateTime now = t0;
    final UpdateNotifier n =
        UpdateNotifier(client: PackageKitClient(f.bus), store: store, notify: shown.add, now: () => now);

    final UpdateNotice? notice = await n.check();
    expect(notice?.total, 2);
    expect(notice?.security, 1);
    expect(shown, hasLength(1));
    expect(refreshes, 1);
    expect(store.state.lastRefresh, t0);
    expect(store.state.notified, {'openssl;3;amd64;debian-security', 'nano;7;amd64;debian'});

    // Background transactions never ask for a password.
    for (final c in f.bus.calls.where((c) => c.method == 'SetHints')) {
      expect(c.args.single.asStringArray(), contains('interactive=false'));
    }
    expect(f.bus.calls.where((c) => c.method == 'RefreshCache' || c.method == 'GetUpdates').map((c) => c.interactive),
        everyElement(isFalse));

    // Same updates, a few hours later: no refresh, no new notice.
    now = t0.add(const Duration(hours: 6));
    expect(await n.check(), isNull);
    expect(refreshes, 1);
    expect(shown, hasLength(1));

    // A day later the lists are refreshed again.
    now = t0.add(const Duration(hours: 25));
    await n.check();
    expect(refreshes, 2);
    expect(shown, hasLength(1));
  });

  test('a new update causes a new notice; none after they are installed', () async {
    List<(int, String)> current = [(5, 'nano;7;amd64;debian')];
    final FakePackageKit f = withUpdates(() => current);
    final InMemoryUpdateNotifierStore store = InMemoryUpdateNotifierStore(
      UpdateNotifierState(lastRefresh: t0, notified: const {'nano;7;amd64;debian'}),
    );
    final List<UpdateNotice> shown = [];
    final UpdateNotifier n =
        UpdateNotifier(client: PackageKitClient(f.bus), store: store, notify: shown.add, now: () => t0);

    expect(await n.check(), isNull, reason: 'told in an earlier session');
    current = [(5, 'nano;7;amd64;debian'), (6, 'curl;8;amd64;debian')];
    expect((await n.check())?.total, 2);

    current = [];
    expect(await n.check(), isNull);
    expect(store.state.notified, isEmpty);
    current = [(5, 'nano;7;amd64;debian')];
    expect(await n.check(), isNotNull, reason: 'forgotten once installed');
    expect(shown, hasLength(2));
  });

  test('nothing while updates wait for the next restart', () async {
    final FakePackageKit f = withUpdates(() => [(5, 'nano;7;amd64;debian')]);
    f.bus.setProps(daemon, PackageKitClient.offlineInterface, {'UpdatePrepared': const DBusBoolean(true)});
    final List<UpdateNotice> shown = [];
    final UpdateNotifier n = UpdateNotifier(
        client: PackageKitClient(f.bus), store: InMemoryUpdateNotifierStore(), notify: shown.add, now: () => t0);
    expect(await n.check(), isNull);
    expect(shown, isEmpty);
  });

  test('a failed refresh still checks, and waits a day before trying again', () async {
    final FakePackageKit f = withUpdates(() => [(5, 'nano;7;amd64;debian')]);
    f.script['RefreshCache'] = (tx, _) {
      f.bus.emitSignal(tx, txIface, 'ErrorCode', [const DBusUint32(4), const DBusString('No network')]);
      f.finished(tx, 2);
    };
    final InMemoryUpdateNotifierStore store = InMemoryUpdateNotifierStore();
    final UpdateNotifier n =
        UpdateNotifier(client: PackageKitClient(f.bus), store: store, notify: (_) {}, now: () => t0);
    expect(await n.check(), isNotNull);
    expect(store.state.lastRefresh, t0);
  });

  test('without PackageKit the notifier does not start; failures are quiet', () async {
    final FakePackageKit f = FakePackageKit();
    f.bus.unknownServices.add(PackageKitClient.busName);
    final UpdateNotifier n =
        UpdateNotifier(client: PackageKitClient(f.bus), store: InMemoryUpdateNotifierStore(), notify: (_) {});
    expect(await n.start(), isFalse);
    expect(await n.check(), isNull);
  });

  testWidgets('schedule: first check after the delay, then on UpdatesChanged', (tester) async {
    List<(int, String)> current = [(5, 'nano;7;amd64;debian')];
    int refreshes = 0;
    final FakePackageKit f = withUpdates(() => current, onRefresh: () => refreshes++);
    final List<UpdateNotice> shown = [];
    final UpdateNotifier n = UpdateNotifier(
      client: PackageKitClient(f.bus),
      store: InMemoryUpdateNotifierStore(),
      notify: shown.add,
      initialDelay: const Duration(seconds: 10),
      interval: const Duration(minutes: 1),
      changedDelay: const Duration(seconds: 2),
    );
    expect(await n.start(), isTrue);

    await tester.pump(n.initialDelay - const Duration(seconds: 1));
    expect(shown, isEmpty, reason: 'login is not slowed down');
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    expect(shown, hasLength(1));
    expect(refreshes, 1);

    current = [(5, 'nano;7;amd64;debian'), (8, 'openssl;3;amd64;debian-security')];
    f.bus.emitSignal(PackageKitClient.daemonPath, PackageKitClient.daemonInterface, 'UpdatesChanged');
    await tester.pump(n.changedDelay + const Duration(seconds: 1));
    await tester.pump();
    expect(shown.last.security, 1);
    expect(refreshes, 1, reason: 'UpdatesChanged means the lists are fresh');

    // Stopped: signals no longer trigger checks.
    await n.stop();
    current = [...current, (5, 'curl;8;amd64;debian')];
    f.bus.emitSignal(PackageKitClient.daemonPath, PackageKitClient.daemonInterface, 'UpdatesChanged');
    await tester.pump(n.changedDelay + const Duration(seconds: 1));
    expect(shown, hasLength(2));
  });

  group('FileUpdateNotifierStore', () {
    late Directory dir;
    setUp(() async => dir = await Directory.systemTemp.createTemp('tarsier-un'));
    tearDown(() => dir.delete(recursive: true));

    test('round trip, in a folder it creates', () async {
      final FileUpdateNotifierStore s = FileUpdateNotifierStore('${dir.path}/tarsier/update-notifier');
      expect((await s.load()).notified, isEmpty);
      await s.save(UpdateNotifierState(lastRefresh: t0, notified: const {'a;1;amd64;x', 'b;2;all;y'}));
      final UpdateNotifierState back = await s.load();
      expect(back.lastRefresh, t0);
      expect(back.notified, {'a;1;amd64;x', 'b;2;all;y'});
      expect(File('${dir.path}/tarsier/update-notifier.tmp').existsSync(), isFalse);
    });

    test('unknown or broken lines are ignored', () async {
      final File f = File('${dir.path}/state')..writeAsStringSync('junk\nrefreshed=never\nid=\nid=a;1;x;y\n');
      final UpdateNotifierState s = await FileUpdateNotifierStore(f.path).load();
      expect(s.lastRefresh, isNull);
      expect(s.notified, {'a;1;x;y'});
    });

    test('path from XDG_STATE_HOME, else ~/.local/state', () {
      expect(FileUpdateNotifierStore.forEnvironment(const {'XDG_STATE_HOME': '/s', 'HOME': '/h'}).path,
          '/s/tarsier/update-notifier');
      expect(FileUpdateNotifierStore.forEnvironment(const {'XDG_STATE_HOME': 'rel', 'HOME': '/h'}).path,
          '/h/.local/state/tarsier/update-notifier');
    });
  });

  test('the notification opens Settings › Updates and closes', () {
    int opened = 0;
    final notification = updateNotification(const UpdateNotice(total: 3, security: 1), () => opened++);
    expect(notification.summary, 'Security updates available');
    expect(notification.actions.map((a) => a.key), ['default', viewUpdatesAction]);
    expect(notification.invokeAction(viewUpdatesAction), isTrue);
    expect(notification.invokeAction('default'), isTrue);
    expect(opened, 2);
  });

  group('second launch arguments', () {
    test('pageFromArgs', () {
      expect(pageFromArgs(['--settings', '--page=updates']), SettingsPageId.updates);
      expect(pageFromArgs(['--page=nope']), isNull);
      expect(initialPageFor(const []), SettingsPageId.network);
    });

    testWidgets('AppWindow passes the arguments of a second launch', (tester) async {
      const MethodChannel channel = MethodChannel('io.tarsier/window-test');
      final AppWindow window = AppWindow(channel: channel);
      List<String>? got;
      window.onArguments = (a) => got = a;
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        channel.name,
        const StandardMethodCodec()
            .encodeMethodCall(const MethodCall('arguments', ['--settings', '--page=updates', 3])),
        (_) {},
      );
      expect(got, ['--settings', '--page=updates']);
      window.dispose();
    });
  });
}
