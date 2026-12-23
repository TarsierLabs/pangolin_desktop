import 'package:dahlia_shared/dahlia_shared.dart';
import 'package:dbus/dbus.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pangolin/core/appearance/appearance.dart';
import 'package:pangolin/core/session/idle_config.dart';
import 'package:pangolin/services/app_window.dart';
import 'package:pangolin/services/bluetooth.dart';
import 'package:pangolin/services/brightness.dart';
import 'package:pangolin/services/network.dart';
import 'package:pangolin/services/session.dart';
import 'package:pangolin/settings/appearance_controller.dart';
import 'package:pangolin/settings/backends.dart';
import 'package:pangolin/settings/pages/appearance_page.dart';
import 'package:pangolin/core/display/outputs.dart';
import 'package:pangolin/settings/pages/display_page.dart';
import 'package:pangolin/settings/pages/power_page.dart';
import 'package:pangolin/settings/pages/privacy_page.dart';
import 'package:pangolin/settings/pages/users_page.dart';
import 'package:pangolin/settings/settings_app.dart';

import '../core/fakes/fake_bus.dart';
import '../core/fakes/fake_runner.dart';

void main() {
  group('arguments and idle choices', () {
    test('--page selects the first page', () {
      expect(initialPageFor(['--settings', '--page=about']), SettingsPageId.about);
      expect(initialPageFor(['--settings', '--page=nope']), SettingsPageId.network);
      expect(initialPageFor(const []), SettingsPageId.network);
    });

    test('idle durations', () {
      expect(describeIdle(0), 'Never');
      expect(describeIdle(60), '1 minute');
      expect(describeIdle(900), '15 minutes');
      expect(describeIdle(3600), '1 hour');
      expect(describeIdle(45), '45 seconds');
      expect(idleChoicesFor(300), idleChoices);
      expect(idleChoicesFor(45), [0, 45, 60, 120, 300, 600, 900, 1800, 3600]);
    });
  });

  group('without system services', () {
    setUpAll(() async {
      // On the test host the factories give the "unavailable" services.
      ServiceManager.registerService(const NetworkServiceFactory());
      ServiceManager.registerService(const BluetoothServiceFactory());
      ServiceManager.registerService(const BrightnessServiceFactory());
      ServiceManager.registerService(const SessionServiceFactory());
      await ServiceManager.startServices();
    });

    testWidgets('Settings switches to the page of a second launch', (tester) async {
      const MethodChannel channel = MethodChannel('io.tarsier/window-settings-test');
      await tester.binding.setSurfaceSize(const Size(1000, 700));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(SettingsApp(backends: SettingsBackends.none, window: AppWindow(channel: channel)));
      await tester.pump();
      expect(find.textContaining('need PackageKit'), findsNothing);
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        channel.name,
        const StandardMethodCodec().encodeMethodCall(const MethodCall('arguments', ['--settings', '--page=updates'])),
        (_) {},
      );
      await tester.pump();
      expect(find.textContaining('need PackageKit'), findsOneWidget);
    });

    // Without separate traversal groups, Flutter orders focus by position
    // and Tab jumped between sidebar rows and page rows at the same height.
    testWidgets('Tab walks the whole sidebar, in order, before the page', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(const SettingsApp(backends: SettingsBackends.none, initialPage: SettingsPageId.display));
      await tester.pump();
      // First the search field, then the compact-view toggle.
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'Search settings');
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<Tooltip>()?.message, 'Compact sidebar');
      final List<String> visited = [];
      for (int i = 0; i < SettingsPageId.values.length; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        final ListTile? tile = FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<ListTile>();
        visited.add((tile?.title as Text?)?.data ?? '(not a sidebar row)');
      }
      expect(visited, [for (final SettingsPageId page in SettingsPageId.values) page.label]);
    });

    testWidgets('Power & Lock offers auto-suspend, and the lid choice only with a lid', (tester) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      // A config file that does not exist: the defaults, without real IO.
      final IdleConfigStore store = IdleConfigStore(configDir: '/nonexistent/tarsier', runner: FakeRunner());
      for (final bool lid in [false, true]) {
        await tester.pumpWidget(SettingsApp(
          key: ValueKey(lid),
          backends: SettingsBackends(idle: store, lidPresent: () async => lid),
          initialPage: SettingsPageId.power,
        ));
        await tester.pump();
        await tester.pump();
        expect(find.text('Suspend after'), findsOneWidget);
        expect(find.text('When the lid is closed'), lid ? findsOneWidget : findsNothing);
      }
      expect(find.text('Suspend'), findsOneWidget); // the default
    });

    testWidgets('every page explains what is missing', (tester) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(const SettingsApp(backends: SettingsBackends.none));
      await tester.pump();
      expect(find.textContaining('NetworkManager is not running'), findsOneWidget);

      Future<void> open(String label) async {
        await tester.ensureVisible(find.widgetWithText(ListTile, label).first);
        await tester.tap(find.widgetWithText(ListTile, label).first);
        await tester.pump();
      }

      await open('Bluetooth');
      expect(find.textContaining('bluetoothd'), findsOneWidget);
      await open('Sound');
      expect(find.textContaining('No audio output found'), findsOneWidget);
      await open('Display');
      expect(find.textContaining('no adjustable backlight'), findsOneWidget);
      expect(find.textContaining('Display layout is only available'), findsOneWidget);
      await open('Appearance');
      expect(find.textContaining('only available in a Tarsier session'), findsOneWidget);
      await open('Accessibility');
      expect(find.textContaining('Accessibility settings are only available on Linux'), findsOneWidget);
      await open('Power & Lock');
      expect(find.textContaining('Idle settings are only available'), findsOneWidget);
      expect(find.text('Lock the screen now'), findsNothing);
      await open('Privacy & Security');
      expect(find.textContaining('Privacy settings are only available'), findsOneWidget);
      await open('Firewall');
      expect(find.textContaining('needs firewalld'), findsOneWidget);
      await open('Default Apps');
      expect(find.textContaining('only be chosen on Linux'), findsOneWidget);
      await open('Users');
      expect(find.textContaining('only be managed on Linux'), findsOneWidget);
      expect(find.text('Add user'), findsNothing);
      await open('Date & Time');
      expect(find.textContaining('systemd-timedated'), findsOneWidget);
      await open('Updates');
      expect(find.textContaining('need PackageKit'), findsOneWidget);
      expect(find.text('Install Now'), findsNothing);
      await open('About');
      await tester.pump();
      expect(find.textContaining('does not report any details'), findsOneWidget);

      // No switches or buttons that would do nothing.
      expect(find.byType(Switch), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('About opens the open-source licences', (tester) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(const SettingsApp(backends: SettingsBackends.none, initialPage: SettingsPageId.about));
      await tester.pump();
      await tester.tap(find.text('Open-source licences'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(LicensePage), findsOneWidget);
      expect(find.textContaining('Derived from Pangolin Desktop'), findsOneWidget);
    });
  });

  testWidgets('appearance page drives the shell properties', (tester) async {
    final FakeBus bus = FakeBus()
      ..setProps(appearancePath, appearanceInterface, {
        darkModeProperty: const DBusBoolean(false),
        accentColorProperty: const DBusString('blue'),
      });
    final AppearanceController controller = AppearanceController(ShellAppearanceClient(bus))..start();
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(home: Scaffold(body: AppearancePage(controller: controller))),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(SwitchListTile, 'Dark mode'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Teal'));
    await tester.pumpAndSettle();

    // Taskbar: position and auto-hide.
    await tester.ensureVisible(find.text('Hide automatically'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bottom'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Left').last);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(SwitchListTile, 'Hide automatically'));
    await tester.pumpAndSettle();

    expect(
        bus.log,
        containsAllInOrder([
          'set $appearancePath DarkMode=true interactive=false',
          'set $appearancePath AccentColor=teal interactive=false',
          'set $appearancePath TaskbarPosition=left interactive=false',
          'set $appearancePath TaskbarAutoHide=true interactive=false',
        ]));
    expect(
      controller.appearance,
      const Appearance(darkMode: true, accentColor: 'teal', taskbarPosition: 'left', taskbarAutoHide: true),
    );
  });

  test('password rules and output ordering', () {
    expect(checkNewPassword('short', 'short'), contains('at least'));
    expect(checkNewPassword('long enough', 'different!'), contains('do not match'));
    expect(checkNewPassword('long enough', 'long enough'), isNull);

    const OutputInfo a = OutputInfo(name: 'A', config: OutputConfig(enabled: true));
    const OutputInfo b = OutputInfo(name: 'B', config: OutputConfig(enabled: true));
    expect(moveOutput([a, b], 1, -1).map((o) => o.name), ['B', 'A']);
    expect(moveOutput([a, b], 0, -1).map((o) => o.name), ['A', 'B']);
    expect(transformLabel('90'), '90°');
    expect(scaleLabel(1.25), '125%');
  });

  testWidgets('unconfirmed display changes revert by themselves', (tester) async {
    bool? result;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async => result = await showDialog<bool>(
            context: context,
            builder: (_) => const KeepDisplaySettingsDialog(seconds: 3),
          ),
          child: const Text('open'),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pump();
    expect(find.textContaining('come back in 3 s'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    expect(find.textContaining('come back in 2 s'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(result, isFalse);
    expect(find.byType(KeepDisplaySettingsDialog), findsNothing);
  });

  testWidgets('privacy page asks the shell to allow online wallpapers', (tester) async {
    final FakeBus bus = FakeBus()
      ..setProps(appearancePath, appearanceInterface, {
        darkModeProperty: const DBusBoolean(false),
        accentColorProperty: const DBusString('blue'),
        onlineWallpapersProperty: const DBusBoolean(false),
      });
    final AppearanceController controller = AppearanceController(ShellAppearanceClient(bus))..start();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(home: Scaffold(body: PrivacyPage(controller: controller))),
    );
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(bus.log, contains('set $appearancePath OnlineWallpapers=true interactive=false'));
    expect(controller.appearance!.onlineWallpapers, isTrue);
  });
}
