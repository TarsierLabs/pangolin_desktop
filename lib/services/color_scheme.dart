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

import 'package:dahlia_shared/dahlia_shared.dart';
import 'package:dbus/dbus.dart';
import 'package:flutter/foundation.dart';
import 'package:gsettings/gsettings.dart';
import 'package:pangolin/core/appearance/color_scheme_sync.dart';
import 'package:pangolin/core/appearance/desktop_interface.dart';

class ColorSchemeServiceFactory extends ServiceFactory<ColorSchemeService> {
  const ColorSchemeServiceFactory();

  @override
  ColorSchemeService build() {
    if (kIsWeb || !Platform.isLinux) return ColorSchemeService(null);
    return ColorSchemeService(_GSettingsKeys(GSettings(desktopInterfaceSchema)));
  }

  @override
  ColorSchemeService fallback() => ColorSchemeService(null);
}

/// Keeps applications' dark mode in step with the shell's: whoever changes
/// it (quick settings, Settings, the welcome screen), apps follow.
class ColorSchemeService extends Service {
  final _GSettingsKeys? _keys;
  CustomizationService? _customization;
  bool? _applied;

  ColorSchemeService(this._keys);

  @override
  Future<void> start() async {
    if (_keys == null) return;
    await ServiceManager.waitForService<CustomizationService>();
    _customization = ServiceManager.getService<CustomizationService>()?..addListener(_onChange);
    _onChange();
  }

  void _onChange() {
    final bool dark = _customization?.darkMode ?? false;
    if (dark == _applied) return;
    _applied = dark;
    unawaited(ColorSchemeSync(_keys!).apply(dark: dark).catchError((Object e) {
      logger.warning("Could not set the applications' color scheme", e);
    }));
  }

  @override
  Future<void> stop() async {
    _customization?.removeListener(_onChange);
    await _keys?.settings.close();
  }
}

class _GSettingsKeys implements ColorSchemeKeys {
  final GSettings settings;
  _GSettingsKeys(this.settings);

  @override
  Future<String?> get(String key) async {
    try {
      final Object? v = (await settings.get(key)).toNative();
      return v is String ? v : null;
    } on Exception {
      return null;
    }
  }

  @override
  Future<void> setAll(Map<String, DBusValue> values) => settings.setAll(values);
}
