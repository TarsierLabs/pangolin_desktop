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

import 'package:dahlia_shared/dahlia_shared.dart';
import 'package:pangolin/core/taskbar/taskbar_layout.dart';

export 'package:pangolin/core/taskbar/taskbar_layout.dart';

class TaskbarPrefsServiceFactory extends ServiceFactory<TaskbarPrefsService> {
  const TaskbarPrefsServiceFactory();

  @override
  TaskbarPrefsService build() => PreferencesTaskbarPrefsService();

  @override
  TaskbarPrefsService fallback() => PreferencesTaskbarPrefsService.inMemory();
}

/// Where the taskbar is and whether it hides. Owned by the shell; Tarsier
/// Settings changes it through `io.tarsier.Shell`.
abstract class TaskbarPrefsService extends ListenableService {
  static TaskbarPrefsService get current => ServiceManager.getService<TaskbarPrefsService>()!;

  /// The running service, or null (widget tests, other apps).
  static TaskbarPrefsService? get maybeCurrent {
    try {
      return ServiceManager.getService<TaskbarPrefsService>();
    } catch (_) {
      return null;
    }
  }

  TaskbarPosition get position;
  set position(TaskbarPosition value);

  bool get autoHide;
  set autoHide(bool value);
}

class PreferencesTaskbarPrefsService extends TaskbarPrefsService {
  static const String positionKey = 'tarsier.taskbar.position';
  static const String autoHideKey = 'tarsier.taskbar.autoHide';

  final bool _persist;
  TaskbarPosition _position = TaskbarPosition.bottom;
  bool _autoHide = false;

  PreferencesTaskbarPrefsService() : _persist = true;
  PreferencesTaskbarPrefsService.inMemory() : _persist = false;

  @override
  Future<void> start() async {
    if (!_persist) return;
    await ServiceManager.waitForService<PreferencesService>();
    final PreferencesService prefs = PreferencesService.current;
    _position = TaskbarPosition.parse(prefs.get<String>(positionKey));
    _autoHide = prefs.get<bool>(autoHideKey, false) ?? false;
  }

  @override
  void stop() {}

  @override
  TaskbarPosition get position => _position;

  @override
  set position(TaskbarPosition value) {
    if (value == _position) return;
    _position = value;
    if (_persist) PreferencesService.current.set<String>(positionKey, value.name);
    notifyListeners();
  }

  @override
  bool get autoHide => _autoHide;

  @override
  set autoHide(bool value) {
    if (value == _autoHide) return;
    _autoHide = value;
    if (_persist) PreferencesService.current.set<bool>(autoHideKey, value);
    notifyListeners();
  }
}
