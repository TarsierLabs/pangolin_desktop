import 'dart:async';
import 'dart:io';

import 'package:dbus/dbus.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pangolin/core/appearance/color_scheme_sync.dart';
import 'package:pangolin/core/appearance/desktop_interface.dart';
import 'package:pangolin/settings/backends.dart';
import 'package:pangolin/settings/interface_sections.dart';

import '../fakes/fake_runner.dart';

class FakeInterfaceStore implements InterfaceStore {
  InterfacePrefs prefs;
  final List<Map<String, DBusValue>> writes = [];
  final StreamController<void> _changes = StreamController.broadcast();
  FakeInterfaceStore([this.prefs = InterfacePrefs.defaults]);

  @override
  Future<InterfacePrefs> load() async => prefs;

  @override
  Future<void> save(InterfacePrefs next, {required InterfacePrefs previous}) async {
    writes.add(next.diff(previous));
    prefs = next;
  }

  @override
  Stream<void> get changes => _changes.stream;

  @override
  Future<void> close() => _changes.close();
}

class FakeKeys implements ColorSchemeKeys {
  final Map<String, String> values;
  final List<Map<String, DBusValue>> writes = [];
  FakeKeys(this.values);

  @override
  Future<String?> get(String key) async => values[key];

  @override
  Future<void> setAll(Map<String, DBusValue> v) async {
    writes.add(v);
    v.forEach((k, value) => values[k] = (value as DBusString).value);
  }
}

void main() {
  group('FontSetting', () {
    test('parses Pango descriptions', () {
      expect(FontSetting.parse('Cantarell 11'), const FontSetting('Cantarell', 11));
      expect(FontSetting.parse('Noto Sans CJK JP Bold 10.5'), const FontSetting('Noto Sans CJK JP Bold', 10.5));
      expect(FontSetting.parse('Monospace'), const FontSetting('Monospace', 11));
      expect(FontSetting.parse(''), const FontSetting('Sans', 11));
      expect(const FontSetting('Inter', 12).format(), 'Inter 12');
      expect(const FontSetting('Inter', 10.5).format(), 'Inter 10.5');
    });
  });

  test('diff writes only changed keys with their GSettings types', () {
    const InterfacePrefs d = InterfacePrefs.defaults;
    expect(d.diff(d), isEmpty);
    final Map<String, DBusValue> c = d
        .copyWith(cursorSize: 48, monospaceFont: const FontSetting('DejaVu Sans Mono', 12), animations: false)
        .diff(d);
    expect(c, {
      'cursor-size': const DBusInt32(48),
      'monospace-font-name': const DBusString('DejaVu Sans Mono 12'),
      'enable-animations': const DBusBoolean(false),
    });
  });

  test('theme names are validated', () {
    expect(isValidThemeName('Adwaita'), isTrue);
    expect(isValidThemeName('Breeze_Snow'), isTrue);
    expect(isValidThemeName('Noto Sans Mono'), isTrue);
    expect(isValidThemeName('../etc'), isFalse);
    expect(isValidThemeName("a'b"), isFalse);
    expect(isValidThemeName('a\nb'), isFalse);
    expect(isValidThemeName(''), isFalse);
  });

  group('ThemeCatalog', () {
    late Directory dir;
    setUp(() {
      dir = Directory.systemTemp.createTempSync('icons');
      void theme(String name, String index, {bool cursors = false}) {
        final Directory d = Directory('${dir.path}/$name')..createSync();
        if (index.isNotEmpty) File('${d.path}/index.theme').writeAsStringSync(index);
        if (cursors) Directory('${d.path}/cursors').createSync();
      }

      theme('Adwaita', '[Icon Theme]\nName=Adwaita\nDirectories=16x16/apps\n', cursors: true);
      theme('hicolor', '[Icon Theme]\nName=Hicolor\nDirectories=16x16/apps\n');
      theme('default', '[Icon Theme]\nInherits=Adwaita\n', cursors: true);
      theme('Hidden', '[Icon Theme]\nDirectories=x\nHidden=true\n');
      theme('DMZ-White', '[Icon Theme]\nName=DMZ\n', cursors: true);
      theme('stray', '');
    });
    tearDown(() => dir.deleteSync(recursive: true));

    test('icon and cursor themes', () {
      final ThemeCatalog c = ThemeCatalog(iconDirs: [dir.path, '/nonexistent'], runner: FakeRunner());
      expect(c.iconThemes(), ['Adwaita', 'hicolor']);
      expect(c.cursorThemes(), ['Adwaita', 'DMZ-White']);
    });

    test('font families from fc-list', () async {
      final FakeRunner runner = FakeRunner(
        executables: {'/usr/bin/fc-list'},
        respond: (args) => ProcessResult(1, 0, 'DejaVu Sans,DejaVu Sans Condensed\nCantarell\nNoto Color Emoji\nDejaVu Sans\n\n', ''),
      );
      final ThemeCatalog c = ThemeCatalog(iconDirs: const [], runner: runner, pathEnv: '/usr/bin');
      expect(await c.fontFamilies(), ['Cantarell', 'DejaVu Sans', 'Noto Color Emoji']);
      expect(await c.fontFamilies(monospace: true), ['Cantarell', 'DejaVu Sans']);
      expect(runner.calls.last, ['/usr/bin/fc-list', ':spacing=100', 'family']);
    });
  });

  group('ColorSchemeSync', () {
    test('dark mode sets color-scheme and the stock GTK 3 theme', () async {
      final FakeKeys keys = FakeKeys({'color-scheme': 'default', 'gtk-theme': 'Adwaita'});
      await ColorSchemeSync(keys).apply(dark: true);
      expect(keys.values, {'color-scheme': 'prefer-dark', 'gtk-theme': 'Adwaita-dark'});
      await ColorSchemeSync(keys).apply(dark: true);
      expect(keys.writes, hasLength(1), reason: 'nothing to change the second time');
      await ColorSchemeSync(keys).apply(dark: false);
      expect(keys.values, {'color-scheme': 'default', 'gtk-theme': 'Adwaita'});
    });

    test('a theme the user chose is kept; prefer-light counts as light', () {
      expect(ColorSchemeSync.changes(dark: true, colorScheme: 'default', gtkTheme: 'Arc'),
          {'color-scheme': const DBusString('prefer-dark')});
      expect(ColorSchemeSync.changes(dark: false, colorScheme: 'prefer-light', gtkTheme: 'Arc'), isEmpty);
    });
  });

  group('InterfaceSections', () {
    Widget host(SettingsBackends b) => MaterialApp(
          home: Scaffold(body: SettingsScope(backends: b, child: const SingleChildScrollView(child: InterfaceSections()))),
        );

    testWidgets('explains when unavailable', (tester) async {
      await tester.pumpWidget(host(SettingsBackends.none));
      expect(find.textContaining('need GSettings'), findsOneWidget);
    });

    testWidgets('shows and changes the settings', (tester) async {
      tester.view.physicalSize = const Size(1000, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final FakeInterfaceStore store = FakeInterfaceStore();
      await tester.pumpWidget(host(SettingsBackends(
        interface: store,
        themes: ThemeCatalog(iconDirs: const [], runner: FakeRunner()),
      )));
      await tester.pump();
      expect(find.text('Cantarell 11'), findsOneWidget);
      expect(find.text('Default (24 px)'), findsOneWidget);

      await tester.tap(find.text('Default (24 px)'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('48 px').last);
      await tester.pumpAndSettle();
      expect(store.writes.last, {'cursor-size': const DBusInt32(48)});

      await tester.tap(find.byType(Switch));
      await tester.pump();
      expect(store.writes.last, {'enable-animations': const DBusBoolean(false)});
    });
  });
}
