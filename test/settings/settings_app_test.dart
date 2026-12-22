import 'package:dahlia_shared/dahlia_shared.dart';
import 'package:dbus/dbus.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pangolin/core/appearance/appearance.dart';
import 'package:pangolin/services/audio.dart';
import 'package:pangolin/services/bluetooth.dart';
import 'package:pangolin/services/brightness.dart';
import 'package:pangolin/services/network.dart';
import 'package:pangolin/services/session.dart';
import 'package:pangolin/settings/appearance_controller.dart';
import 'package:pangolin/settings/backends.dart';
import 'package:pangolin/settings/pages/appearance_page.dart';
import 'package:pangolin/settings/pages/power_page.dart';
import 'package:pangolin/settings/settings_app.dart';

import '../core/fakes/fake_bus.dart';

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
      ServiceManager.registerService(const AudioServiceFactory());
      ServiceManager.registerService(const BrightnessServiceFactory());
      ServiceManager.registerService(const SessionServiceFactory());
      await ServiceManager.startServices();
    });

    testWidgets('every page explains what is missing', (tester) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(const SettingsApp(backends: SettingsBackends.none));
      await tester.pump();
      expect(find.textContaining('NetworkManager is not running'), findsOneWidget);

      Future<void> open(String label) async {
        await tester.tap(find.widgetWithText(ListTile, label).first);
        await tester.pump();
      }

      await open('Bluetooth');
      expect(find.textContaining('bluetoothd'), findsOneWidget);
      await open('Sound');
      expect(find.textContaining('No audio output found'), findsOneWidget);
      await open('Display');
      expect(find.textContaining('no adjustable backlight'), findsOneWidget);
      await open('Appearance');
      expect(find.textContaining('only available in a Tarsier session'), findsOneWidget);
      await open('Power & Lock');
      expect(find.textContaining('Idle settings are only available'), findsOneWidget);
      expect(find.text('Lock the screen now'), findsNothing);
      await open('Date & Time');
      expect(find.textContaining('systemd-timedated'), findsOneWidget);
      await open('About');
      await tester.pump();
      expect(find.textContaining('does not report any details'), findsOneWidget);

      // No switches or buttons that would do nothing.
      expect(find.byType(Switch), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('appearance page drives the shell properties', (tester) async {
    final FakeBus bus = FakeBus()
      ..setProps(appearancePath, appearanceInterface, {
        darkModeProperty: const DBusBoolean(false),
        accentColorProperty: const DBusString('blue'),
      });
    final AppearanceController controller =
        AppearanceController(ShellAppearanceClient(bus))..start();
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(home: Scaffold(body: AppearancePage(controller: controller))),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Teal'));
    await tester.pumpAndSettle();

    expect(bus.log, containsAllInOrder([
      'set $appearancePath DarkMode=true interactive=false',
      'set $appearancePath AccentColor=teal interactive=false',
    ]));
    expect(controller.appearance,
        const Appearance(darkMode: true, accentColor: 'teal'));
  });
}
