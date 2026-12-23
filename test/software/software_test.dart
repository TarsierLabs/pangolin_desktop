import 'dart:async';
import 'dart:io';

import 'package:dbus/dbus.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pangolin/core/software/flatpak.dart';
import 'package:pangolin/core/updates/packagekit.dart';
import 'package:pangolin/software/software_controller.dart';
import 'package:pangolin/software/software_view.dart';

import '../core/fakes/fake_runner.dart';
import '../core/software/flatpak_test.dart' show FakeStarter;
import '../core/updates/packagekit_test.dart' show FakePackageKit;

/// Flatpak with Flathub for the user, GIMP installed system-wide with an
/// update, and a catalogue with GIMP and Krita.
FakeRunner flatpakRunner({bool flathub = true}) => FakeRunner(
      executables: const {'/usr/bin/flatpak'},
      respond: (args) => switch (args.first) {
        'remotes' => ProcessResult(1, 0, flathub ? 'flathub\tuser\n' : '', ''),
        'list' => ProcessResult(1, 0, 'org.gimp.GIMP\tGIMP\t2.10\tflathub\tsystem\n', ''),
        'remote-ls' => ProcessResult(1, 0, 'org.gimp.GIMP\n', ''),
        'search' => ProcessResult(
            1,
            0,
            'org.gimp.GIMP\tGIMP\tImage editor\t2.10\tflathub\norg.kde.krita\tKrita\tPainting\t5.2\tflathub\n',
            '',
          ),
        _ => ProcessResult(1, 0, '', ''),
      },
    );

FakePackageKit debian() {
  final FakePackageKit f = FakePackageKit();
  f.script['SearchNames'] = (tx, _) {
    f.package(tx, 2, 'krita-data;5.2;all;debian', 'data');
    f.package(tx, 2, 'krita;5.2;amd64;debian', 'painting program');
    f.package(tx, 1, 'bash;5.2;amd64;installed', 'shell');
    f.finished(tx);
  };
  f.script['InstallPackages'] = (tx, args) {
    if (args[0].asUint64() & PackageKitClient.flagSimulate != 0) {
      f.package(tx, 12, 'krita;5.2;amd64;debian');
      f.package(tx, 12, 'krita-data;5.2;all;debian');
    }
    f.finished(tx);
  };
  return f;
}

SoftwareController controller({FakePackageKit? pk, FakeRunner? runner, FakeStarter? starter}) => SoftwareController(
      SoftwareBackend(
        packageKit: pk == null ? null : PackageKitClient(pk.bus),
        flatpak:
            FlatpakClient(runner: runner ?? flatpakRunner(), starter: starter ?? FakeStarter(), pathEnv: '/usr/bin'),
      ),
    );

void main() {
  test('start loads Flatpak apps with update marks; PackageKit presence', () async {
    final SoftwareController c = controller(pk: debian());
    await c.start();
    expect(c.debianAvailable, isTrue);
    expect(c.flatpakAvailable, isTrue);
    expect(c.hasFlathub, isTrue);
    expect(c.installedApps.single.app.id, 'org.gimp.GIMP');
    expect(c.updatesAvailable, 1);
    expect(c.installationFor('flathub'), FlatpakInstallation.user);
    expect(c.installationFor('elsewhere'), isNull);
  });

  test('search merges both sources, marks installed, ranks Debian names', () async {
    final SoftwareController c = controller(pk: debian());
    await c.start();
    await c.search('k');
    expect(c.results, isEmpty, reason: 'too short');
    await c.search('krita');
    expect(c.results.map((r) => '${r.source}:${r.name}:${r.installed}'), [
      'Flathub · all users:GIMP:true',
      'Flathub:Krita:false',
      'Debian:krita:false',
      'Debian:krita-data:false',
      'Debian:bash:true',
    ]);
    expect((c.results.last as DebianItem).protected, isTrue);
  });

  test('a failing source is reported, the other still answers', () async {
    final FakePackageKit pk = debian();
    pk.script['SearchNames'] = (tx, _) {
      pk.bus.emitSignal(tx, PackageKitClient.transactionInterface, 'ErrorCode',
          [const DBusUint32(4), const DBusString('No network')]);
      pk.finished(tx, 2);
    };
    final SoftwareController c = controller(pk: pk);
    await c.start();
    await c.search('krita');
    expect(c.results.map((r) => r.source), everyElement(startsWith('Flathub')));
    expect(c.searchErrors.single, 'Debian: No network');
  });

  test('Flatpak install goes to the user installation of the remote', () async {
    final FakeStarter starter = FakeStarter();
    final SoftwareController c = controller(starter: starter);
    await c.start();
    await c.search('krita');
    await c.install(c.results.firstWhere((r) => r.name == 'Krita'));
    expect(
        starter.started.single.sublist(1), ['install', '--user', '--noninteractive', '-y', 'flathub', 'org.kde.krita']);
    expect(c.message, 'Installed Krita');
    expect(c.busy, isFalse);
  });

  test('Flatpak removal uses the installation it is in; update all too', () async {
    final FakeStarter starter = FakeStarter();
    final SoftwareController c = controller(starter: starter);
    await c.start();
    await c.remove(c.installedApps.single);
    await c.updateFlatpaks();
    expect(starter.started.map((s) => s.sublist(1, 3)), [
      ['uninstall', '--system'],
      ['update', '--system'],
    ]);
  });

  test('Debian install: plan first, then install; protected removal refused', () async {
    final FakePackageKit pk = debian();
    final SoftwareController c = controller(pk: pk);
    await c.start();
    await c.search('krita');
    final DebianItem krita = c.results.whereType<DebianItem>().firstWhere((r) => r.name == 'krita');
    final List<PlannedChange> plan = await c.plan(krita);
    expect(plan.map((p) => p.id.name), ['krita', 'krita-data']);
    await c.install(krita);
    expect(c.error, isNull);
    expect(pk.bus.calls.where((x) => x.method == 'InstallPackages').map((x) => x.args[0].asUint64()), [
      PackageKitClient.flagOnlyTrusted | PackageKitClient.flagSimulate,
      PackageKitClient.flagOnlyTrusted,
    ]);

    final DebianItem bash = c.results.whereType<DebianItem>().firstWhere((r) => r.name == 'bash');
    await expectLater(c.plan(bash), throwsA(isA<PackageKitException>()));
    expect(pk.bus.calls.where((x) => x.method == 'RemovePackages'), isEmpty);
  });

  test('a failed change shows the error and keeps the app usable', () async {
    final FakeStarter starter = FakeStarter()
      ..onStart = (_, p) {
        p.emit('error: Not enough disk space');
        unawaited(p.exit(1));
      };
    final SoftwareController c = controller(starter: starter);
    await c.start();
    await c.search('krita');
    await c.install(c.results.firstWhere((r) => r.name == 'Krita'));
    expect(c.error, 'error: Not enough disk space');
    expect(c.busy, isFalse);
  });

  test('Add Flathub when no remote is set up', () async {
    final FakeRunner runner = flatpakRunner(flathub: false);
    final SoftwareController c = controller(runner: runner);
    await c.start();
    expect(c.hasFlathub, isFalse);
    await c.addFlathub();
    expect(runner.calls.any((x) => x.contains('remote-add')), isTrue);
  });

  test('formatSize', () {
    expect(formatSize(512), '512 B');
    expect(formatSize(1500), '1.5 KB');
    expect(formatSize(20000000), '20 MB');
  });

  group('view', () {
    Future<SoftwareController> pumpView(WidgetTester tester, SoftwareController c) async {
      await c.start();
      await tester.binding.setSurfaceSize(const Size(1000, 700));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(MaterialApp(home: SoftwareView(controller: c)));
      await tester.pump();
      return c;
    }

    Future<void> settle(WidgetTester tester) async {
      for (int i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    testWidgets('nothing to use: explains what to install', (tester) async {
      final SoftwareController c = SoftwareController(
        SoftwareBackend(
          flatpak:
              FlatpakClient(runner: FakeRunner(executables: const {}), starter: FakeStarter(), pathEnv: '/usr/bin'),
        ),
      );
      await pumpView(tester, c);
      expect(find.textContaining('needs PackageKit or Flatpak'), findsOneWidget);
    });

    testWidgets('search, then install a Debian package after the plan dialog', (tester) async {
      final FakePackageKit pk = debian();
      final SoftwareController c = await pumpView(tester, controller(pk: pk));
      await tester.enterText(find.byType(TextField), 'krita');
      await settle(tester);
      expect(find.text('Krita'), findsOneWidget);
      expect(find.text('krita-data'), findsOneWidget);

      // bash is protected: its Remove button is disabled.
      final Finder bashRemove = find.descendant(
        of: find.widgetWithText(ListTile, 'bash'),
        matching: find.widgetWithText(OutlinedButton, 'Remove'),
      );
      expect(tester.widget<OutlinedButton>(bashRemove).onPressed, isNull);

      await tester.tap(find.descendant(
        of: find.ancestor(of: find.text('krita'), matching: find.byType(ListTile)),
        matching: find.widgetWithText(FilledButton, 'Install'),
      ));
      await settle(tester);
      expect(find.text('Install krita?'), findsOneWidget);
      expect(find.text('Installed (2)'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Install').last);
      await settle(tester);
      expect(c.message, 'Installed krita');
      expect(find.text('Installed krita'), findsOneWidget);
    });

    testWidgets('installed tab lists Flatpak apps and offers Update All', (tester) async {
      final FakeStarter starter = FakeStarter();
      await pumpView(tester, controller(starter: starter));
      await tester.tap(find.text('Installed (1)'));
      await settle(tester);
      expect(find.text('GIMP'), findsOneWidget);
      expect(find.text('Update'), findsOneWidget);
      await tester.tap(find.text('Update All'));
      await settle(tester);
      expect(starter.started.single.sublist(1, 3), ['update', '--system']);
    });

    testWidgets('Flathub banner when no remote is set up', (tester) async {
      await pumpView(tester, controller(runner: flatpakRunner(flathub: false)));
      expect(find.text('Add Flathub'), findsOneWidget);
    });

    Future<void> pumpRemove(WidgetTester tester, SoftwareController c, String file) async {
      await tester.binding.setSurfaceSize(const Size(1000, 700));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(MaterialApp(home: SoftwareView(key: UniqueKey(), controller: c, removeDesktopFile: file)));
      await c.start();
      await settle(tester);
    }

    testWidgets('launcher Uninstall offers the owning Flatpak app for removal', (tester) async {
      await pumpRemove(tester, controller(), '/var/lib/flatpak/exports/share/applications/org.gimp.GIMP.desktop');
      expect(find.text('Remove GIMP?'), findsOneWidget);
    });

    testWidgets('launcher Uninstall refuses protected and unowned apps', (tester) async {
      final FakePackageKit pk = debian();
      pk.script['SearchFiles'] = (tx, _) {
        pk.package(tx, 1, 'bash;5.2;amd64;installed', 'shell');
        pk.finished(tx);
      };
      await pumpRemove(tester, controller(pk: pk), '/usr/share/applications/bash.desktop');
      expect(find.textContaining('bash is part of the system'), findsOneWidget);
      await tester.tap(find.text('OK'));
      await settle(tester);

      await pumpRemove(tester, controller(), '/home/u/.local/share/applications/mine.desktop');
      expect(find.textContaining('No installed package or Flatpak app provides mine.desktop'), findsOneWidget);
    });
  });

  group('ownerOf', () {
    test('Flatpak exports, Debian files, and nothing for the rest', () async {
      final FakePackageKit pk = debian();
      pk.script['SearchFiles'] = (tx, _) {
        pk.package(tx, 1, 'gnome-calculator;46.1;amd64;installed', 'calculator');
        pk.finished(tx);
      };
      final SoftwareController c = controller(pk: pk);
      await c.start();
      final SoftwareItem? flatpak =
          await c.ownerOf('/home/u/.local/share/flatpak/exports/share/applications/org.gimp.GIMP.desktop');
      expect(flatpak?.name, 'GIMP');
      expect(await c.ownerOf('/var/lib/flatpak/exports/share/applications/org.other.App.desktop'), isNull);

      final SoftwareItem? deb = await c.ownerOf('/usr/share/applications/org.gnome.Calculator.desktop');
      expect(deb, isA<DebianItem>());
      expect(deb!.name, 'gnome-calculator');
      final call = pk.bus.calls.firstWhere((c) => c.method == 'SearchFiles');
      expect(call.args[0].asUint64(), PackageKitClient.filterInstalled);
      expect(call.args[1].asStringArray(), ['/usr/share/applications/org.gnome.Calculator.desktop']);

      for (final String bad in ['relative.desktop', '/usr/share/applications/x.txt', '/a/../etc/x.desktop']) {
        expect(await c.ownerOf(bad), isNull, reason: bad);
      }
    });
  });
}
