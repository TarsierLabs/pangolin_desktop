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

import 'package:flutter/widgets.dart';
import 'package:pangolin/services/taskbar_prefs.dart';

export 'package:pangolin/core/taskbar/taskbar_layout.dart' show PanelAnchor, TaskbarPosition, popupOrigin;

/// Tells taskbar items which edge the bar is on, so that they lay out
/// along it (rows at the top or bottom, columns at the left or right).
class TaskbarScope extends InheritedWidget {
  final TaskbarPosition position;

  const TaskbarScope({required this.position, required super.child, super.key});

  /// The bar's position; [TaskbarPosition.bottom] outside a taskbar.
  static TaskbarPosition of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<TaskbarScope>()?.position ?? TaskbarPosition.bottom;

  @override
  bool updateShouldNotify(TaskbarScope oldWidget) => oldWidget.position != position;
}

/// The taskbar position the shell uses now (bottom without the service),
/// for panels that open beside the bar.
TaskbarPosition currentTaskbarPosition() => TaskbarPrefsService.maybeCurrent?.position ?? TaskbarPosition.bottom;
