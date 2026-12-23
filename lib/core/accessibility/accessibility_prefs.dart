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
import 'package:gsettings/gsettings.dart';

/// The user's accessibility preferences. They live in the desktop's
/// standard GSettings keys, so GTK and Qt apps, Orca and Flutter's Linux
/// engine follow the same choices as Tarsier:
///
/// | Preference | Schema | Key |
/// |---|---|---|
/// | [textScale] | `org.gnome.desktop.interface` | `text-scaling-factor` |
/// | [reduceMotion] | `org.gnome.desktop.interface` | `enable-animations` (inverted) |
/// | [highContrast] | `org.gnome.desktop.a11y.interface` | `high-contrast` |
/// | [screenReader] | `org.gnome.desktop.a11y.applications` | `screen-reader-enabled` |
class AccessibilityPrefs {
  final double textScale;
  final bool highContrast;
  final bool reduceMotion;
  final bool screenReader;

  const AccessibilityPrefs({
    this.textScale = 1.0,
    this.highContrast = false,
    this.reduceMotion = false,
    this.screenReader = false,
  });

  static const AccessibilityPrefs defaults = AccessibilityPrefs();

  AccessibilityPrefs copyWith({double? textScale, bool? highContrast, bool? reduceMotion, bool? screenReader}) =>
      AccessibilityPrefs(
        textScale: textScale ?? this.textScale,
        highContrast: highContrast ?? this.highContrast,
        reduceMotion: reduceMotion ?? this.reduceMotion,
        screenReader: screenReader ?? this.screenReader,
      );

  @override
  bool operator ==(Object other) =>
      other is AccessibilityPrefs &&
      other.textScale == textScale &&
      other.highContrast == highContrast &&
      other.reduceMotion == reduceMotion &&
      other.screenReader == screenReader;

  @override
  int get hashCode => Object.hash(textScale, highContrast, reduceMotion, screenReader);

  @override
  String toString() =>
      'AccessibilityPrefs(text ×$textScale, contrast $highContrast, motion ${!reduceMotion}, reader $screenReader)';
}

/// Text sizes offered in Settings. Other values set elsewhere (for example
/// with `gsettings`) are kept and shown as they are.
const List<double> textScaleChoices = [1.0, 1.25, 1.5, 2.0];

/// The range the GSettings schema allows for `text-scaling-factor`.
const double minTextScale = 0.5;
const double maxTextScale = 3.0;

/// A usable scale from whatever the setting holds: in range and finite.
double sanitizeTextScale(double value) {
  if (!value.isFinite) return 1.0;
  return value.clamp(minTextScale, maxTextScale);
}

const String interfaceSchema = 'org.gnome.desktop.interface';
const String a11yInterfaceSchema = 'org.gnome.desktop.a11y.interface';
const String a11yApplicationsSchema = 'org.gnome.desktop.a11y.applications';
const String textScalingKey = 'text-scaling-factor';
const String enableAnimationsKey = 'enable-animations';
const String toolkitAccessibilityKey = 'toolkit-accessibility';
const String highContrastKey = 'high-contrast';
const String screenReaderKey = 'screen-reader-enabled';

/// [AccessibilityStore.save] without the schemas to save into.
class AccessibilityUnavailableException implements Exception {
  const AccessibilityUnavailableException();

  @override
  String toString() => 'the desktop settings schemas (gsettings-desktop-schemas) are not installed';
}

/// Reads and writes [AccessibilityPrefs].
abstract class AccessibilityStore {
  /// False when the schemas are not installed; [load] then returns the
  /// defaults and [save] throws [AccessibilityUnavailableException].
  bool get available;

  Future<AccessibilityPrefs> load();

  /// Writes only what differs from [previous].
  Future<void> save(AccessibilityPrefs prefs, {AccessibilityPrefs previous = AccessibilityPrefs.defaults});

  /// Fires when another program changes one of the keys.
  Stream<void> get changes;

  Future<void> close();
}

/// [AccessibilityStore] on GSettings (dconf). Each schema is optional: a
/// missing one leaves its preferences at their defaults.
class GSettingsAccessibilityStore implements AccessibilityStore {
  final GSettings? _interface;
  final GSettings? _a11yInterface;
  final GSettings? _a11yApplications;
  final StreamController<void> _changes = StreamController<void>.broadcast();
  final List<StreamSubscription<List<String>>> _subscriptions = [];

  /// Opens the schemas; [open] is replaceable for tests.
  factory GSettingsAccessibilityStore({GSettings Function(String schema)? open}) {
    final GSettings Function(String) make = open ?? GSettings.new;
    GSettings? tryOpen(String schema) {
      try {
        return make(schema);
      } on Exception {
        return null;
      }
    }

    return GSettingsAccessibilityStore._(
      tryOpen(interfaceSchema),
      tryOpen(a11yInterfaceSchema),
      tryOpen(a11yApplicationsSchema),
    );
  }

  GSettingsAccessibilityStore._(this._interface, this._a11yInterface, this._a11yApplications) {
    for (final GSettings? s in [_interface, _a11yInterface, _a11yApplications]) {
      // An unreachable dconf (no session bus, as for the greeter user) only
      // means no live updates.
      if (s != null) {
        _subscriptions.add(s.keysChanged.listen((_) => _changes.add(null), onError: (Object _) {}));
      }
    }
  }

  /// Schemas found missing by [load] (gsettings-desktop-schemas absent).
  final Set<String> _missing = {};

  @override
  bool get available => _interface != null && !_missing.contains(interfaceSchema);

  @override
  Stream<void> get changes => _changes.stream;

  Future<T?> _read<T>(GSettings? s, String key, T? Function(DBusValue v) as) async {
    if (s == null || _missing.contains(s.schemaName)) return null;
    try {
      return as(await s.get(key));
    } on GSettingsSchemaNotInstalledException {
      _missing.add(s.schemaName);
      return null;
    } on Exception {
      return null; // a schema without the key, or dconf unreachable
    }
  }

  GSettings? _writable(GSettings? s) => s == null || _missing.contains(s.schemaName) ? null : s;

  static bool? _bool(DBusValue v) => v is DBusBoolean ? v.value : null;
  static double? _double(DBusValue v) => v is DBusDouble ? v.value : null;

  @override
  Future<AccessibilityPrefs> load() async {
    final double? scale = await _read(_interface, textScalingKey, _double);
    final bool? animations = await _read(_interface, enableAnimationsKey, _bool);
    final bool? contrast = await _read(_a11yInterface, highContrastKey, _bool);
    final bool? reader = await _read(_a11yApplications, screenReaderKey, _bool);
    return AccessibilityPrefs(
      textScale: sanitizeTextScale(scale ?? 1.0),
      reduceMotion: animations == false,
      highContrast: contrast ?? false,
      screenReader: reader ?? false,
    );
  }

  @override
  Future<void> save(AccessibilityPrefs prefs, {AccessibilityPrefs previous = AccessibilityPrefs.defaults}) async {
    if (!available) throw const AccessibilityUnavailableException();
    final Map<String, DBusValue> interface = {
      if (prefs.textScale != previous.textScale) textScalingKey: DBusDouble(sanitizeTextScale(prefs.textScale)),
      if (prefs.reduceMotion != previous.reduceMotion) enableAnimationsKey: DBusBoolean(!prefs.reduceMotion),
      // GTK apps expose themselves to assistive technology when this is on.
      if (prefs.screenReader != previous.screenReader && prefs.screenReader)
        toolkitAccessibilityKey: const DBusBoolean(true),
    };
    if (interface.isNotEmpty) await _writable(_interface)?.setAll(interface);
    if (prefs.highContrast != previous.highContrast) {
      await _writable(_a11yInterface)?.set(highContrastKey, DBusBoolean(prefs.highContrast));
    }
    if (prefs.screenReader != previous.screenReader) {
      await _writable(_a11yApplications)?.set(screenReaderKey, DBusBoolean(prefs.screenReader));
    }
  }

  @override
  Future<void> close() async {
    for (final StreamSubscription<List<String>> s in _subscriptions) {
      await s.cancel();
    }
    await _changes.close();
    for (final GSettings? s in [_interface, _a11yInterface, _a11yApplications]) {
      await s?.close();
    }
  }
}

/// Defaults only; for platforms without GSettings and for tests.
class FixedAccessibilityStore implements AccessibilityStore {
  AccessibilityPrefs prefs;
  final StreamController<void> _changes = StreamController<void>.broadcast();
  final List<AccessibilityPrefs> saved = [];

  FixedAccessibilityStore([this.prefs = AccessibilityPrefs.defaults]);

  @override
  bool available = true;

  @override
  Stream<void> get changes => _changes.stream;

  /// Simulates another program changing the keys.
  void changeExternally(AccessibilityPrefs next) {
    prefs = next;
    _changes.add(null);
  }

  @override
  Future<AccessibilityPrefs> load() async => prefs;

  @override
  Future<void> save(AccessibilityPrefs next, {AccessibilityPrefs previous = AccessibilityPrefs.defaults}) async {
    if (!available) throw const AccessibilityUnavailableException();
    saved.add(next);
    prefs = next;
    // As dconf does: every writer's change reaches every reader.
    _changes.add(null);
  }

  @override
  Future<void> close() => _changes.close();
}
