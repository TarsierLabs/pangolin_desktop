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

import 'package:pangolin/core/shell_surface/shell_surface.dart';
import 'package:pangolin/core/windows/shell_window.dart';

/// The windows [panel]'s taskbar lists, keeping [windows]' order.
///
/// - With one panel (or none), every window.
/// - Otherwise each panel lists the windows on its output; a window that
///   spans outputs is on each of them.
/// - Windows on no known panel output (output unknown, not reported yet,
///   or in-process windows) go to the primary panel, so none is lost.
List<ShellWindow> windowsForPanel(
  Iterable<ShellWindow> windows,
  ShellPanel? panel,
  List<ShellPanel> panels,
) {
  if (panel == null || panels.length <= 1) return windows.toList();
  final Set<int> panelOutputs = {
    for (final ShellPanel p in panels)
      if (p.outputId != null) p.outputId!,
  };
  return [
    for (final ShellWindow w in windows)
      if (_shows(w, panel, panelOutputs)) w,
  ];
}

bool _shows(ShellWindow w, ShellPanel panel, Set<int> panelOutputs) {
  final Iterable<int> on = w.outputs.where(panelOutputs.contains);
  if (on.isEmpty) return panel.primary;
  return panel.outputId != null && on.contains(panel.outputId);
}
