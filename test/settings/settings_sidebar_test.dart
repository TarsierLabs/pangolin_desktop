import 'dart:io';

import 'package:dahlia_shared/dahlia_shared.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pangolin/services/bluetooth.dart';
import 'package:pangolin/services/brightness.dart';
import 'package:pangolin/services/network.dart';
import 'package:pangolin/services/session.dart';
import 'package:pangolin/settings/backends.dart';
import 'package:pangolin/settings/settings_app.dart';
import 'package:pangolin/settings/settings_sidebar.dart';

void main() {
  test('search matches labels and keywords, case-insensitively', () {
    expect(searchPages(''), SettingsPageId.values);
    expect(searchPages('WiFi'), [SettingsPageId.network]);
    expect(searchPages('night'), [SettingsPageId.display]);
    expect(searchPages('mic'), [SettingsPageId.sound]);
    expect(searchPages('lid'), [SettingsPageId.power]);
    expect(searchPages('zzz'), isEmpty);
    expect(searchPages('  sound '), contains(SettingsPageId.sound));
  });

  test('every page has keywords', () {
    expect(pageKeywords.keys.toSet(), SettingsPageId.values.toSet());
  });

  group('SidebarPrefsStore', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('settings-app'));
    tearDown(() => dir.deleteSync(recursive: true));

    test('round-trips and ignores garbage', () async {
      final SidebarPrefsStore store = SidebarPrefsStore('${dir.path}/tarsier');
      expect(store.loadCompact(), isFalse);
      await store.saveCompact(true);
      expect(store.loadCompact(), isTrue);
      await store.saveCompact(false);
      expect(store.loadCompact(), isFalse);
      File(store.path).writeAsStringSync('sidebar_compact=yes\n');
      expect(store.loadCompact(), isFalse);
    });
  });

  group('sidebar', () {
    setUpAll(() async {
      ServiceManager.registerService(const NetworkServiceFactory());
      ServiceManager.registerService(const BluetoothServiceFactory());
      ServiceManager.registerService(const BrightnessServiceFactory());
      ServiceManager.registerService(const SessionServiceFactory());
      await ServiceManager.startServices();
    });

    Future<void> pumpApp(WidgetTester tester) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(const SettingsApp(backends: SettingsBackends.none));
      await tester.pump();
    }

    testWidgets('typing filters the pages; Enter opens the first match', (tester) async {
      await pumpApp(tester);
      await tester.enterText(find.byType(TextField), 'volume');
      await tester.pump();
      expect(find.widgetWithText(ListTile, 'Sound'), findsOneWidget);
      expect(find.widgetWithText(ListTile, 'Network'), findsNothing);

      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pump();
      expect(find.textContaining('No audio output found'), findsOneWidget);

      await tester.enterText(find.byType(TextField), 'qqq');
      await tester.pump();
      expect(find.textContaining('No settings match'), findsOneWidget);

      await tester.tap(find.byTooltip('Clear search'));
      await tester.pump();
      expect(find.widgetWithText(ListTile, 'Network'), findsOneWidget);
    });

    testWidgets('Escape clears the search', (tester) async {
      await pumpApp(tester);
      await tester.enterText(find.byType(TextField), 'wifi');
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(find.widgetWithText(ListTile, 'Sound'), findsOneWidget); // filtered out by 'wifi'
    });

    testWidgets('compact view shows icons with names for screen readers', (tester) async {
      await pumpApp(tester);
      await tester.tap(find.byTooltip('Compact sidebar'));
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsNothing);
      expect(find.widgetWithText(ListTile, 'Bluetooth'), findsNothing);
      expect(find.bySemanticsLabel('Bluetooth'), findsOneWidget);

      await tester.tap(find.byTooltip('Bluetooth'));
      await tester.pump();
      expect(find.text('Bluetooth'), findsWidgets); // the page title

      // The search button brings the names and the field back, focused.
      await tester.tap(find.byTooltip('Search settings'));
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsOneWidget);
      expect(tester.widget<TextField>(find.byType(TextField)).focusNode!.hasFocus, isTrue);
    });
  });
}
