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

import 'package:flutter/foundation.dart';

/// One application window as the shell sees it: from the compositor
/// (wlr-foreign-toplevel) or from the in-process window manager.
@immutable
class ShellWindow {
  /// Opaque, unique for the lifetime of the window.
  final String id;
  final String title;

  /// Wayland app_id (usually the desktop-file id or the WM class).
  final String appId;
  final bool maximized;
  final bool minimized;
  final bool activated;
  final bool fullscreen;

  /// The window this one is a dialog/child of, if any.
  final String? parent;

  /// wl_output ids of the outputs the window is on (sorted); empty when
  /// unknown (in-process windows).
  final List<int> outputs;

  const ShellWindow({
    required this.id,
    this.title = '',
    this.appId = '',
    this.maximized = false,
    this.minimized = false,
    this.activated = false,
    this.fullscreen = false,
    this.parent,
    this.outputs = const [],
  });

  /// Parses the `changed` payload sent by linux/toplevels.cc.
  /// Throws [FormatException] for a payload without an integer id.
  factory ShellWindow.fromWire(Object? payload) {
    if (payload is! Map) {
      throw FormatException('toplevel payload is not a map', payload);
    }
    final Object? id = payload['id'];
    if (id is! int) throw FormatException('toplevel id is not an int', id);
    final Object? parent = payload['parent'];
    bool flag(String key) => payload[key] == true;
    String text(String key) {
      final Object? value = payload[key];
      return value is String ? value : '';
    }

    return ShellWindow(
      id: id.toString(),
      title: text('title'),
      appId: text('appId'),
      maximized: flag('maximized'),
      minimized: flag('minimized'),
      activated: flag('activated'),
      fullscreen: flag('fullscreen'),
      parent: parent is int ? parent.toString() : null,
      outputs: _outputs(payload['outputs']),
    );
  }

  static List<int> _outputs(Object? value) {
    if (value is! List) return const [];
    return List.unmodifiable(value.whereType<int>().toSet().toList()..sort());
  }

  ShellWindow copyWith({
    String? title,
    String? appId,
    bool? maximized,
    bool? minimized,
    bool? activated,
    bool? fullscreen,
  }) {
    return ShellWindow(
      id: id,
      title: title ?? this.title,
      appId: appId ?? this.appId,
      maximized: maximized ?? this.maximized,
      minimized: minimized ?? this.minimized,
      activated: activated ?? this.activated,
      fullscreen: fullscreen ?? this.fullscreen,
      parent: parent,
      outputs: outputs,
    );
  }

  /// A label for lists: the title, else the app id.
  String get label => title.isNotEmpty ? title : appId;

  @override
  bool operator ==(Object other) =>
      other is ShellWindow &&
      other.id == id &&
      other.title == title &&
      other.appId == appId &&
      other.maximized == maximized &&
      other.minimized == minimized &&
      other.activated == activated &&
      other.fullscreen == fullscreen &&
      other.parent == parent &&
      listEquals(other.outputs, outputs);

  @override
  int get hashCode => Object.hash(
        id,
        title,
        appId,
        maximized,
        minimized,
        activated,
        fullscreen,
        parent,
        Object.hashAll(outputs),
      );

  @override
  String toString() => 'ShellWindow($id, "$title", $appId'
      '${activated ? ', active' : ''}${minimized ? ', minimized' : ''})';
}
