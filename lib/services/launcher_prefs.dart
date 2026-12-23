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
import 'package:flutter/foundation.dart';
import 'package:pangolin/core/launcher/launcher_catalog.dart';
import 'package:path/path.dart' as p;
import 'package:xdg_directories/xdg_directories.dart' as xdg;

class LauncherPrefsServiceFactory extends ServiceFactory<LauncherPrefsService> {
  const LauncherPrefsServiceFactory();

  @override
  LauncherPrefsService build() {
    if (kIsWeb || !Platform.isLinux) return LauncherPrefsService(null);
    final String home = Platform.environment['HOME'] ?? '/';
    final String state = Platform.environment['XDG_STATE_HOME'] ?? p.join(home, '.local', 'state');
    return LauncherPrefsService(LauncherPrefsStore(
      configDir: p.join(xdg.configHome.path, 'tarsier'),
      stateDir: p.join(state, 'tarsier'),
    ));
  }

  @override
  LauncherPrefsService fallback() => LauncherPrefsService(null);
}

/// The launcher's favourite and recently started apps. Kept in memory
/// without a store (web, tests).
class LauncherPrefsService extends ListenableService {
  final LauncherPrefsStore? store;
  LauncherPrefs _prefs = const LauncherPrefs();

  LauncherPrefsService(this.store);

  static LauncherPrefsService? get maybeCurrent => ServiceManager.getService<LauncherPrefsService>();

  LauncherPrefs get prefs => _prefs;

  @override
  Future<void> start() async {
    final LauncherPrefsStore? s = store;
    if (s == null) return;
    _prefs = await s.load();
    notifyListeners();
  }

  @override
  Future<void> stop() async {}

  void toggleFavourite(String id) {
    if (isValidDesktopId(id)) _set(_prefs.toggleFavourite(id));
  }

  void recordLaunch(String id) {
    if (isValidDesktopId(id)) _set(_prefs.launched(id));
  }

  void _set(LauncherPrefs next) {
    if (next == _prefs) return;
    _prefs = next;
    notifyListeners();
    unawaited(store?.save(next));
  }
}
