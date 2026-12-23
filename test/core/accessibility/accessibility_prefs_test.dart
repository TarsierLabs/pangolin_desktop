/*
Copyright 2026 The Tarsier Desktop Authors

Licensed under the Apache License, Version 2.0 (the "License");
you may not use this file except in compliance with the License.
You may obtain a copy of the License at

    http://www.apache.org/licenses/LICENSE-2.0

Unless required by applicable law or agreed to in writing, software
distributed under the License is distributed on an "AS IS" BASIS,
WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
See the License for the specific language governing permissions and
limitations under the License.
*/

import 'dart:async';

import 'package:dbus/dbus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gsettings/gsettings.dart';
import 'package:pangolin/core/accessibility/accessibility_prefs.dart';

/// One schema in memory. [installed] false behaves like a schema that
/// gsettings-desktop-schemas did not install: every access throws.
class _FakeGSettings implements GSettings {
  @override
  final String schemaName;
  final bool installed;
  final Map<String, DBusValue> values;
  final List<Map<String, DBusValue?>> writes = [];
  final StreamController<List<String>> _changed = StreamController<List<String>>.broadcast();
  bool closed = false;

  _FakeGSettings(this.schemaName, {this.installed = true, Map<String, DBusValue>? values}) : values = values ?? {};

  void _check() {
    if (!installed) throw GSettingsSchemaNotInstalledException(schemaName);
  }

  void emit(List<String> keys) => _changed.add(keys);
  void fail(Object error) => _changed.addError(error);

  @override
  Stream<List<String>> get keysChanged => _changed.stream;

  @override
  Future<DBusValue> get(String name) async {
    _check();
    final DBusValue? v = values[name];
    if (v == null) throw GSettingsUnknownKeyException(schemaName, name);
    return v;
  }

  @override
  Future<void> set(String name, DBusValue value) => setAll({name: value});

  @override
  Future<void> setAll(Map<String, DBusValue?> v) async {
    _check();
    writes.add(v);
    v.forEach((k, value) => values[k] = value!);
  }

  @override
  Future<void> close() async {
    closed = true;
    await _changed.close();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late Map<String, _FakeGSettings> schemas;

  GSettingsAccessibilityStore storeWith({
    Map<String, DBusValue>? interface,
    Map<String, DBusValue>? a11y,
    Map<String, DBusValue>? apps,
    Set<String> missing = const {},
  }) {
    schemas = {
      interfaceSchema: _FakeGSettings(
        interfaceSchema,
        installed: !missing.contains(interfaceSchema),
        values: interface ??
            {
              textScalingKey: const DBusDouble(1.0),
              enableAnimationsKey: const DBusBoolean(true),
              toolkitAccessibilityKey: const DBusBoolean(false),
            },
      ),
      a11yInterfaceSchema: _FakeGSettings(
        a11yInterfaceSchema,
        installed: !missing.contains(a11yInterfaceSchema),
        values: a11y ?? {highContrastKey: const DBusBoolean(false)},
      ),
      a11yApplicationsSchema: _FakeGSettings(
        a11yApplicationsSchema,
        installed: !missing.contains(a11yApplicationsSchema),
        values: apps ?? {screenReaderKey: const DBusBoolean(false)},
      ),
    };
    return GSettingsAccessibilityStore(open: (s) => schemas[s]!);
  }

  group('sanitizeTextScale', () {
    test('keeps values in range', () {
      expect(sanitizeTextScale(1.25), 1.25);
    });
    test('clamps to the schema range and rejects non-finite values', () {
      expect(sanitizeTextScale(10), maxTextScale);
      expect(sanitizeTextScale(0.1), minTextScale);
      expect(sanitizeTextScale(double.nan), 1.0);
      expect(sanitizeTextScale(double.infinity), 1.0);
    });
  });

  group('GSettingsAccessibilityStore', () {
    test('reads the standard keys; enable-animations is inverted', () async {
      final store = storeWith(
        interface: {textScalingKey: const DBusDouble(1.5), enableAnimationsKey: const DBusBoolean(false)},
        a11y: {highContrastKey: const DBusBoolean(true)},
        apps: {screenReaderKey: const DBusBoolean(true)},
      );
      expect(
        await store.load(),
        const AccessibilityPrefs(textScale: 1.5, reduceMotion: true, highContrast: true, screenReader: true),
      );
    });

    test('defaults when everything is at its default', () async {
      expect(await storeWith().load(), AccessibilityPrefs.defaults);
    });

    test('an out-of-range or mistyped value reads as a usable default', () async {
      final store = storeWith(
        interface: {textScalingKey: const DBusDouble(9), enableAnimationsKey: const DBusString('no')},
      );
      final AccessibilityPrefs prefs = await store.load();
      expect(prefs.textScale, maxTextScale);
      expect(prefs.reduceMotion, isFalse);
    });

    test('writes only what changed', () async {
      final store = storeWith();
      await store.save(
        const AccessibilityPrefs(highContrast: true),
      );
      expect(schemas[interfaceSchema]!.writes, isEmpty);
      expect(schemas[a11yApplicationsSchema]!.writes, isEmpty);
      expect(schemas[a11yInterfaceSchema]!.writes, [
        {highContrastKey: const DBusBoolean(true)},
      ]);
    });

    test('text size and motion go to org.gnome.desktop.interface in one write', () async {
      final store = storeWith();
      await store.save(const AccessibilityPrefs(textScale: 2.0, reduceMotion: true));
      expect(schemas[interfaceSchema]!.writes, [
        {textScalingKey: const DBusDouble(2.0), enableAnimationsKey: const DBusBoolean(false)},
      ]);
    });

    test('turning the screen reader on also turns on toolkit accessibility', () async {
      final store = storeWith();
      await store.save(const AccessibilityPrefs(screenReader: true));
      expect(schemas[a11yApplicationsSchema]!.values[screenReaderKey], const DBusBoolean(true));
      expect(schemas[interfaceSchema]!.values[toolkitAccessibilityKey], const DBusBoolean(true));
    });

    test('turning it off leaves toolkit accessibility alone', () async {
      final store = storeWith(
        interface: {toolkitAccessibilityKey: const DBusBoolean(true)},
        apps: {screenReaderKey: const DBusBoolean(true)},
      );
      await store.save(AccessibilityPrefs.defaults, previous: const AccessibilityPrefs(screenReader: true));
      expect(schemas[a11yApplicationsSchema]!.values[screenReaderKey], const DBusBoolean(false));
      expect(schemas[interfaceSchema]!.writes, isEmpty);
    });

    test('a missing optional schema leaves its preference at the default', () async {
      final store = storeWith(
        a11y: {highContrastKey: const DBusBoolean(true)},
        missing: {a11yInterfaceSchema},
      );
      final AccessibilityPrefs prefs = await store.load();
      expect(prefs.highContrast, isFalse);
      expect(store.available, isTrue);
      // The other keys still save.
      await store.save(const AccessibilityPrefs(highContrast: true, textScale: 1.25));
      expect(schemas[interfaceSchema]!.values[textScalingKey], const DBusDouble(1.25));
    });

    test('without org.gnome.desktop.interface the store is unavailable and save says why', () async {
      final store = storeWith(missing: {interfaceSchema, a11yInterfaceSchema, a11yApplicationsSchema});
      expect(await store.load(), AccessibilityPrefs.defaults);
      expect(store.available, isFalse);
      await expectLater(
        store.save(const AccessibilityPrefs(highContrast: true)),
        throwsA(isA<AccessibilityUnavailableException>()
            .having((e) => e.toString(), 'message', contains('gsettings-desktop-schemas'))),
      );
    });

    test('a schema that cannot be opened at all is skipped', () async {
      final store = GSettingsAccessibilityStore(
        open: (s) => s == interfaceSchema
            ? _FakeGSettings(s, values: {textScalingKey: const DBusDouble(1.25)})
            : throw Exception('no'),
      );
      expect((await store.load()).textScale, 1.25);
    });

    test('changes from any schema are reported; errors are not', () async {
      final store = storeWith();
      int changes = 0;
      final StreamSubscription<void> sub = store.changes.listen((_) => changes++);
      schemas[a11yInterfaceSchema]!.emit([highContrastKey]);
      schemas[interfaceSchema]!.fail(Exception('dconf went away'));
      schemas[interfaceSchema]!.emit([textScalingKey]);
      await pumpEventQueue();
      expect(changes, 2);
      await sub.cancel();
    });

    test('close closes every schema', () async {
      final store = storeWith();
      await store.close();
      expect(schemas.values.every((s) => s.closed), isTrue);
    });
  });

  group('FixedAccessibilityStore', () {
    test('save stores and notifies, like dconf', () async {
      final store = FixedAccessibilityStore();
      final Future<void> notified = store.changes.first;
      await store.save(const AccessibilityPrefs(reduceMotion: true));
      await notified;
      expect(await store.load(), const AccessibilityPrefs(reduceMotion: true));
      expect(store.saved, hasLength(1));
      await store.close();
    });

    test('unavailable stores refuse to save', () async {
      final store = FixedAccessibilityStore()..available = false;
      await expectLater(store.save(AccessibilityPrefs.defaults), throwsA(isA<AccessibilityUnavailableException>()));
      await store.close();
    });
  });

  test('AccessibilityPrefs equality and copyWith', () {
    const AccessibilityPrefs a = AccessibilityPrefs(textScale: 1.5);
    expect(a.copyWith(highContrast: true), const AccessibilityPrefs(textScale: 1.5, highContrast: true));
    expect(a, const AccessibilityPrefs(textScale: 1.5));
    expect(a.hashCode, const AccessibilityPrefs(textScale: 1.5).hashCode);
    expect(a == AccessibilityPrefs.defaults, isFalse);
  });
}
