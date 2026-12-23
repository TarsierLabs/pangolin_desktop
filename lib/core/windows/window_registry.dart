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

import 'package:pangolin/core/windows/shell_window.dart';
import 'package:pangolin/core/windows/toplevel_channel.dart';

/// The open windows, in opening order and in focus (most recent first)
/// order. Pure state: fed with [ToplevelEvent]s.
class WindowRegistry {
  // A LinkedHashMap: iteration order is opening order.
  final Map<String, ShellWindow> _windows = {};
  final List<String> _focus = [];

  /// In the order they were opened.
  List<ShellWindow> get windows => List.unmodifiable(_windows.values);

  /// Most recently activated first; never-activated windows last, in
  /// opening order.
  List<ShellWindow> get byFocus =>
      List.unmodifiable(_focus.map((id) => _windows[id]!));

  /// The window with keyboard focus, if it is an app window.
  ShellWindow? get active {
    for (final ShellWindow w in _windows.values) {
      if (w.activated) return w;
    }
    return null;
  }

  ShellWindow? operator [](String id) => _windows[id];

  bool get isEmpty => _windows.isEmpty;

  /// Applies [event]; true if anything changed.
  bool apply(ToplevelEvent event) {
    switch (event) {
      case ToplevelChanged(:final ShellWindow window):
        final ShellWindow? old = _windows[window.id];
        if (old == window) return false;
        _windows[window.id] = window;
        if (old == null) _focus.add(window.id);
        if (window.activated && !(old?.activated ?? false)) {
          _focus
            ..remove(window.id)
            ..insert(0, window.id);
        }
        return true;
      case ToplevelClosed(:final String id):
        _focus.remove(id);
        return _windows.remove(id) != null;
      case ToplevelsFinished():
        final bool had = _windows.isNotEmpty;
        clear();
        return had;
    }
  }

  /// Makes the registry hold exactly [current] (for sources that report
  /// a full snapshot). True if anything changed.
  bool sync(Iterable<ShellWindow> current) {
    bool changed = false;
    final Set<String> seen = {};
    for (final ShellWindow w in current) {
      seen.add(w.id);
      changed = apply(ToplevelChanged(w)) || changed;
    }
    for (final String id in _windows.keys.toList()) {
      if (!seen.contains(id)) changed = apply(ToplevelClosed(id)) || changed;
    }
    return changed;
  }

  void clear() {
    _windows.clear();
    _focus.clear();
  }
}
