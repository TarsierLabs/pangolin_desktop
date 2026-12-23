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

import 'package:dbus/dbus.dart';

/// The two keys of `org.gnome.desktop.interface` that apps read for
/// dark mode, as far as [ColorSchemeSync] uses them.
abstract interface class ColorSchemeKeys {
  Future<String?> get(String key);
  Future<void> setAll(Map<String, DBusValue> values);
}

/// Mirrors the shell's dark mode into GSettings so applications follow:
/// `color-scheme` (GTK 4, libadwaita, Qt and browsers through the
/// portal) and, for GTK 3, `gtk-theme` — but only while it is one of the
/// stock Adwaita themes, so a theme the user chose is never replaced.
class ColorSchemeSync {
  final ColorSchemeKeys keys;

  const ColorSchemeSync(this.keys);

  static const Set<String> _stockGtkThemes = {'Adwaita', 'Adwaita-dark', ''};

  /// The keys to write for [dark] given the current values; empty when
  /// nothing needs to change.
  static Map<String, DBusValue> changes({required bool dark, String? colorScheme, String? gtkTheme}) {
    final String wantScheme = dark ? 'prefer-dark' : 'default';
    // 'prefer-light' also means light; leave it.
    final bool schemeOk = dark ? colorScheme == 'prefer-dark' : colorScheme != 'prefer-dark';
    final String wantTheme = dark ? 'Adwaita-dark' : 'Adwaita';
    return {
      if (!schemeOk) 'color-scheme': DBusString(wantScheme),
      if (_stockGtkThemes.contains(gtkTheme ?? '') && gtkTheme != wantTheme) 'gtk-theme': DBusString(wantTheme),
    };
  }

  Future<void> apply({required bool dark}) async {
    final Map<String, DBusValue> c = changes(
      dark: dark,
      colorScheme: await keys.get('color-scheme'),
      gtkTheme: await keys.get('gtk-theme'),
    );
    if (c.isNotEmpty) await keys.setAll(c);
  }
}
