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

import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';
import 'package:pangolin/core/appearance/appearance.dart';

final Logger _log = Logger('Settings.Appearance');

/// The shell's appearance as last read over D-Bus. Settings themes itself
/// from it, so it follows the desktop.
class AppearanceController extends ChangeNotifier {
  final ShellAppearanceClient? _client;
  StreamSubscription<void>? _changes;
  Appearance? _appearance;
  bool _disposed = false;

  AppearanceController(this._client);

  /// There is a session bus to ask (Linux).
  bool get available => _client != null;

  /// Null while the shell cannot be reached.
  Appearance? get appearance => _appearance;

  void start() {
    final ShellAppearanceClient? client = _client;
    if (client == null) return;
    _changes = client.changed.listen((_) => refresh());
    refresh();
  }

  Future<void> refresh() async {
    final ShellAppearanceClient? client = _client;
    if (client == null) return;
    Appearance? next;
    try {
      next = await client.read();
    } catch (e) {
      _log.fine('Shell appearance not available', e);
    }
    if (_disposed || next == _appearance) return;
    _appearance = next;
    notifyListeners();
  }

  Future<void> setDarkMode(bool value) async {
    await _client!.setDarkMode(value);
    await refresh();
  }

  Future<void> setAccentColor(String name) async {
    await _client!.setAccentColor(name);
    await refresh();
  }

  Future<void> setOnlineWallpapers(bool value) async {
    await _client!.setOnlineWallpapers(value);
    await refresh();
  }

  Future<void> setTaskbarPosition(String name) async {
    await _client!.setTaskbarPosition(name);
    await refresh();
  }

  Future<void> setTaskbarAutoHide(bool value) async {
    await _client!.setTaskbarAutoHide(value);
    await refresh();
  }

  Future<void> showWallpaperPicker() => _client!.showWallpaperPicker();

  @override
  void dispose() {
    _disposed = true;
    _changes?.cancel();
    super.dispose();
  }
}
