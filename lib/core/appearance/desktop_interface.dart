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
import 'dart:io';

import 'package:dbus/dbus.dart';
import 'package:flutter/foundation.dart';
import 'package:gsettings/gsettings.dart';
import 'package:pangolin/core/process/process_runner.dart';
import 'package:path/path.dart' as p;

/// `org.gnome.desktop.interface`: read by GTK and Qt (through the portal),
/// Flutter's GTK embedder, and `tarsier-labwc-config` (the cursor).
const String desktopInterfaceSchema = 'org.gnome.desktop.interface';

/// A Pango font description as GSettings stores it, e.g. `Cantarell 11`.
@immutable
class FontSetting {
  final String family;
  final double size;

  const FontSetting(this.family, this.size);

  static final RegExp _sized = RegExp(r'^(.*\S)\s+([0-9]+(?:\.[0-9]+)?)$');

  /// Parses `Family [Style…] Size`; without a size, 11 points.
  factory FontSetting.parse(String value) {
    final String v = value.trim();
    final RegExpMatch? m = _sized.firstMatch(v);
    if (m == null) return FontSetting(v.isEmpty ? 'Sans' : v, 11);
    return FontSetting(m.group(1)!, double.parse(m.group(2)!));
  }

  String format() => '$family ${size == size.roundToDouble() ? size.toInt() : size}';

  FontSetting copyWith({String? family, double? size}) => FontSetting(family ?? this.family, size ?? this.size);

  @override
  bool operator ==(Object other) => other is FontSetting && other.family == family && other.size == size;

  @override
  int get hashCode => Object.hash(family, size);

  @override
  String toString() => format();
}

@immutable
class InterfacePrefs {
  final String iconTheme;
  final String cursorTheme;
  final int cursorSize;
  final FontSetting font;
  final FontSetting documentFont;
  final FontSetting monospaceFont;
  final bool animations;

  /// GSettings' own defaults (gsettings-desktop-schemas 47).
  static const InterfacePrefs defaults = InterfacePrefs(
    iconTheme: 'Adwaita',
    cursorTheme: 'Adwaita',
    cursorSize: 24,
    font: FontSetting('Cantarell', 11),
    documentFont: FontSetting('Sans', 11),
    monospaceFont: FontSetting('Monospace', 11),
    animations: true,
  );

  const InterfacePrefs({
    required this.iconTheme,
    required this.cursorTheme,
    required this.cursorSize,
    required this.font,
    required this.documentFont,
    required this.monospaceFont,
    required this.animations,
  });

  InterfacePrefs copyWith({
    String? iconTheme,
    String? cursorTheme,
    int? cursorSize,
    FontSetting? font,
    FontSetting? documentFont,
    FontSetting? monospaceFont,
    bool? animations,
  }) =>
      InterfacePrefs(
        iconTheme: iconTheme ?? this.iconTheme,
        cursorTheme: cursorTheme ?? this.cursorTheme,
        cursorSize: cursorSize ?? this.cursorSize,
        font: font ?? this.font,
        documentFont: documentFont ?? this.documentFont,
        monospaceFont: monospaceFont ?? this.monospaceFont,
        animations: animations ?? this.animations,
      );

  /// The GSettings keys and values that differ from [previous].
  Map<String, DBusValue> diff(InterfacePrefs previous) => {
        if (iconTheme != previous.iconTheme) 'icon-theme': DBusString(iconTheme),
        if (cursorTheme != previous.cursorTheme) 'cursor-theme': DBusString(cursorTheme),
        if (cursorSize != previous.cursorSize) 'cursor-size': DBusInt32(cursorSize),
        if (font != previous.font) 'font-name': DBusString(font.format()),
        if (documentFont != previous.documentFont) 'document-font-name': DBusString(documentFont.format()),
        if (monospaceFont != previous.monospaceFont) 'monospace-font-name': DBusString(monospaceFont.format()),
        if (animations != previous.animations) 'enable-animations': DBusBoolean(animations),
      };

  @override
  bool operator ==(Object other) =>
      other is InterfacePrefs &&
      other.iconTheme == iconTheme &&
      other.cursorTheme == cursorTheme &&
      other.cursorSize == cursorSize &&
      other.font == font &&
      other.documentFont == documentFont &&
      other.monospaceFont == monospaceFont &&
      other.animations == animations;

  @override
  int get hashCode => Object.hash(iconTheme, cursorTheme, cursorSize, font, documentFont, monospaceFont, animations);
}

/// A theme or font name safe to store and to pass on (the labwc
/// environment, an `XCURSOR_THEME`): no paths, quotes or control characters.
bool isValidThemeName(String name) => RegExp(r'^[A-Za-z0-9][A-Za-z0-9 ._+\-]{0,63}$').hasMatch(name);

/// Reads and writes [InterfacePrefs].
abstract class InterfaceStore {
  Future<InterfacePrefs> load();

  /// Writes only what differs from [previous].
  Future<void> save(InterfacePrefs prefs, {required InterfacePrefs previous});

  Stream<void> get changes;
  Future<void> close();
}

class GSettingsInterfaceStore implements InterfaceStore {
  final GSettings _settings;

  GSettingsInterfaceStore([GSettings? settings]) : _settings = settings ?? GSettings(desktopInterfaceSchema);

  @override
  Stream<void> get changes => _settings.keysChanged.map((_) {});

  Future<T?> _get<T>(String key) async {
    try {
      final Object? v = (await _settings.get(key)).toNative();
      return v is T ? v : null;
    } on Exception {
      return null;
    }
  }

  @override
  Future<InterfacePrefs> load() async {
    const InterfacePrefs d = InterfacePrefs.defaults;
    final String? font = await _get<String>('font-name');
    final String? doc = await _get<String>('document-font-name');
    final String? mono = await _get<String>('monospace-font-name');
    return InterfacePrefs(
      iconTheme: await _get<String>('icon-theme') ?? d.iconTheme,
      cursorTheme: await _get<String>('cursor-theme') ?? d.cursorTheme,
      cursorSize: await _get<int>('cursor-size') ?? d.cursorSize,
      font: font == null ? d.font : FontSetting.parse(font),
      documentFont: doc == null ? d.documentFont : FontSetting.parse(doc),
      monospaceFont: mono == null ? d.monospaceFont : FontSetting.parse(mono),
      animations: await _get<bool>('enable-animations') ?? d.animations,
    );
  }

  @override
  Future<void> save(InterfacePrefs prefs, {required InterfacePrefs previous}) async {
    final Map<String, DBusValue> changes = prefs.diff(previous);
    for (final MapEntry<String, DBusValue> e in changes.entries) {
      if (e.value is DBusString && !isValidThemeName((e.value as DBusString).value)) {
        throw ArgumentError.value((e.value as DBusString).value, e.key, 'not a valid theme or font name');
      }
    }
    if (changes.isNotEmpty) await _settings.setAll(changes);
  }

  @override
  Future<void> close() => _settings.close();
}

/// The installed icon themes, cursor themes and font families.
class ThemeCatalog {
  /// Where themes live, most specific first: `~/.icons`,
  /// `$XDG_DATA_HOME/icons`, then each `$XDG_DATA_DIRS/icons`.
  final List<String> iconDirs;
  final ProcessRunner runner;
  final String? pathEnv;

  const ThemeCatalog({required this.iconDirs, required this.runner, this.pathEnv});

  Iterable<Directory> _themeDirs() sync* {
    for (final String base in iconDirs) {
      final Directory d = Directory(base);
      if (!d.existsSync()) continue;
      try {
        for (final FileSystemEntity e in d.listSync()) {
          if (e is Directory && isValidThemeName(p.basename(e.path))) yield e;
        }
      } on FileSystemException {
        continue;
      }
    }
  }

  /// Icon themes: a directory with an `index.theme` that lists icon
  /// `Directories=` and is not hidden (`Hidden=true`, e.g. `default`).
  List<String> iconThemes() {
    final Set<String> names = {};
    for (final Directory d in _themeDirs()) {
      final File index = File(p.join(d.path, 'index.theme'));
      if (!index.existsSync()) continue;
      try {
        final String text = index.readAsStringSync();
        if (parseIndexTheme(text).isIconTheme) names.add(p.basename(d.path));
      } on FileSystemException {
        continue;
      }
    }
    return names.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  }

  /// Cursor themes: a directory with a `cursors` subdirectory.
  List<String> cursorThemes() {
    final Set<String> names = {
      for (final Directory d in _themeDirs())
        if (Directory(p.join(d.path, 'cursors')).existsSync()) p.basename(d.path),
    }..remove('default'); // an alias of another theme
    return names.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  }

  /// Font families from fontconfig (`fc-list : family`); with
  /// [monospace], only fixed-width ones.
  Future<List<String>> fontFamilies({bool monospace = false}) async {
    final String? fcList = findExecutable('fc-list', pathEnv, runner.isExecutable);
    if (fcList == null) return const [];
    final ProcessResult r = await runner.run(fcList, [if (monospace) ':spacing=100' else ':', 'family']);
    if (r.exitCode != 0) return const [];
    final List<String> all = parseFcListFamilies(r.stdout.toString());
    // Colour emoji fonts are fixed-width to fontconfig, but no text font.
    return monospace ? all.where((f) => !f.toLowerCase().contains('emoji')).toList() : all;
  }
}

/// What [ThemeCatalog] needs from an icon theme's `index.theme`.
({bool isIconTheme, String? name}) parseIndexTheme(String text) {
  bool inSection = false;
  bool hidden = false;
  bool directories = false;
  String? name;
  for (final String raw in text.split('\n')) {
    final String line = raw.trim();
    if (line.startsWith('[')) {
      inSection = line == '[Icon Theme]';
      continue;
    }
    if (!inSection) continue;
    final int eq = line.indexOf('=');
    if (eq < 0) continue;
    final String key = line.substring(0, eq).trim();
    final String value = line.substring(eq + 1).trim();
    if (key == 'Hidden') hidden = value.toLowerCase() == 'true';
    if (key == 'Directories' && value.isNotEmpty) directories = true;
    if (key == 'Name') name = value;
  }
  return (isIconTheme: directories && !hidden, name: name);
}

/// `fc-list : family` prints one font per line, its family names
/// comma-separated (localized first names vary); the first name counts.
List<String> parseFcListFamilies(String output) {
  final Set<String> families = {};
  for (final String line in output.split('\n')) {
    final String first = line.split(',').first.replaceAll(r'\-', '-').trim();
    if (first.isNotEmpty && isValidThemeName(first)) families.add(first);
  }
  return families.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
}
