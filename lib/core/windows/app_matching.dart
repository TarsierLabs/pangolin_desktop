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

import 'package:pangolin/core/launcher/desktop_exec.dart';
import 'package:pangolin/core/windows/shell_window.dart';
import 'package:path/path.dart' as p;
import 'package:xdg_desktop/xdg_desktop.dart';

/// Finds the desktop entry a window's Wayland app_id belongs to.
///
/// Tries, in order, and returns the first stage with a match:
/// 1. the desktop-file id, exactly (`org.gnome.Nautilus`);
/// 2. the id, ignoring case;
/// 3. `StartupWMClass`, ignoring case;
/// 4. the last segment of a reverse-DNS id (`org.gnome.Nautilus` ↔
///    `nautilus`), ignoring case;
/// 5. the basename of the first word of `Exec` (`/usr/bin/foot` ↔ `foot`).
DesktopEntry? matchDesktopEntry(String appId, Iterable<DesktopEntry> entries) {
  final String wanted = appId.trim();
  if (wanted.isEmpty) return null;
  final String lower = wanted.toLowerCase();
  final List<DesktopEntry> list = entries.toList();

  for (final DesktopEntry e in list) {
    if (e.id == wanted) return e;
  }
  for (final DesktopEntry e in list) {
    if (e.id.toLowerCase() == lower) return e;
  }
  for (final DesktopEntry e in list) {
    if (e.startupWmClass?.trim().toLowerCase() == lower) return e;
  }
  final String wantedTail = _lastSegment(lower);
  for (final DesktopEntry e in list) {
    final String id = e.id.toLowerCase();
    if (_lastSegment(id) == lower || id == wantedTail) return e;
  }
  for (final DesktopEntry e in list) {
    if (_execName(e) == lower) return e;
  }
  return null;
}

String _lastSegment(String id) {
  final int dot = id.lastIndexOf('.');
  return dot < 0 ? id : id.substring(dot + 1);
}

String? _execName(DesktopEntry e) {
  final String? exec = e.exec;
  if (exec == null || exec.isEmpty) return null;
  try {
    final List<String> argv = parseDesktopExec(exec);
    if (argv.isEmpty) return null;
    // `env FOO=bar app` and `flatpak run` launch something else; skip them
    // rather than matching every window to "env".
    final String name = p.posix.basename(argv.first).toLowerCase();
    if (name == 'env' || name == 'flatpak' || name == 'sh') return null;
    return name;
  } on FormatException {
    return null;
  }
}

/// What a click on a taskbar button should do.
enum TaskbarClickKind { launch, activate, minimize }

class TaskbarClick {
  final TaskbarClickKind kind;

  /// The window to act on; null for [TaskbarClickKind.launch].
  final String? windowId;

  const TaskbarClick.launch()
      : kind = TaskbarClickKind.launch,
        windowId = null;
  const TaskbarClick.activate(String this.windowId)
      : kind = TaskbarClickKind.activate;
  const TaskbarClick.minimize(String this.windowId)
      : kind = TaskbarClickKind.minimize;

  @override
  bool operator ==(Object other) =>
      other is TaskbarClick && other.kind == kind && other.windowId == windowId;

  @override
  int get hashCode => Object.hash(kind, windowId);

  @override
  String toString() => 'TaskbarClick(${kind.name}, $windowId)';
}

/// Decides a click on an app's taskbar button. [group] is that app's
/// windows, most recently focused first.
///
/// - no windows: launch the app;
/// - not focused: bring back its most recent window;
/// - focused, one window: minimize it;
/// - focused, several windows: switch to the least recent one, so that
///   repeated clicks go through all of them.
TaskbarClick decideTaskbarClick(List<ShellWindow> group) {
  if (group.isEmpty) return const TaskbarClick.launch();
  final ShellWindow? focused =
      group.where((w) => w.activated && !w.minimized).firstOrNull;
  if (focused == null) return TaskbarClick.activate(group.first.id);
  if (group.length == 1) return TaskbarClick.minimize(focused.id);
  return TaskbarClick.activate(
    group.lastWhere((w) => w.id != focused.id).id,
  );
}
