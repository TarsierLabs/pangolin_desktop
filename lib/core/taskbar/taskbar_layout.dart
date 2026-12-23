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

/// Thickness of the taskbar: its height at the top or bottom, its width
/// at the left or right.
const double taskbarThickness = 48;

/// Width of the strip along the screen edge that brings back a hidden
/// taskbar when the pointer touches it.
const double taskbarRevealThickness = 2;

/// The output edge the taskbar is on.
enum TaskbarPosition {
  bottom('Bottom'),
  top('Top'),
  left('Left'),
  right('Right');

  final String label;

  const TaskbarPosition(this.label);

  /// [name] as stored and sent over D-Bus; anything unknown is [bottom].
  static TaskbarPosition parse(String? name) => values.firstWhere((p) => p.name == name, orElse: () => bottom);

  bool get vertical => this == left || this == right;

  /// The direction the taskbar's items run.
  Axis get axis => vertical ? Axis.vertical : Axis.horizontal;
}

/// The strip of the screen the taskbar covers: the area that windows keep
/// clear of and that overlays open beside.
EdgeInsets taskbarInsets(TaskbarPosition position) => switch (position) {
      TaskbarPosition.bottom => const EdgeInsets.only(bottom: taskbarThickness),
      TaskbarPosition.top => const EdgeInsets.only(top: taskbarThickness),
      TaskbarPosition.left => const EdgeInsets.only(left: taskbarThickness),
      TaskbarPosition.right => const EdgeInsets.only(right: taskbarThickness),
    };

/// The taskbar's rectangle on a screen of [screen] size. [shown] runs from
/// 0 (hidden past the edge) to 1 (fully on screen).
Rect taskbarRect(Size screen, TaskbarPosition position, {double shown = 1}) {
  final double off = taskbarThickness * (1 - shown.clamp(0.0, 1.0));
  return switch (position) {
    TaskbarPosition.bottom => Rect.fromLTWH(0, screen.height - taskbarThickness + off, screen.width, taskbarThickness),
    TaskbarPosition.top => Rect.fromLTWH(0, -off, screen.width, taskbarThickness),
    TaskbarPosition.left => Rect.fromLTWH(-off, 0, taskbarThickness, screen.height),
    TaskbarPosition.right => Rect.fromLTWH(screen.width - taskbarThickness + off, 0, taskbarThickness, screen.height),
  };
}

/// The strip along the taskbar's edge that reveals it while hidden.
Rect revealStrip(Size screen, TaskbarPosition position) => switch (position) {
      TaskbarPosition.bottom =>
        Rect.fromLTWH(0, screen.height - taskbarRevealThickness, screen.width, taskbarRevealThickness),
      TaskbarPosition.top => Rect.fromLTWH(0, 0, screen.width, taskbarRevealThickness),
      TaskbarPosition.left => Rect.fromLTWH(0, 0, taskbarRevealThickness, screen.height),
      TaskbarPosition.right =>
        Rect.fromLTWH(screen.width - taskbarRevealThickness, 0, taskbarRevealThickness, screen.height),
    };

/// Top-left corner of a popup of [popup] size opened from a taskbar button
/// at [button] (global coordinates): beside the bar, centred on the button,
/// kept [gap] inside the [screen].
Offset popupOrigin(Rect button, Size popup, TaskbarPosition position, Size screen, {double gap = 8}) {
  final Offset o = switch (position) {
    TaskbarPosition.bottom => Offset(button.center.dx - popup.width / 2, button.top - gap - popup.height),
    TaskbarPosition.top => Offset(button.center.dx - popup.width / 2, button.bottom + gap),
    TaskbarPosition.left => Offset(button.right + gap, button.center.dy - popup.height / 2),
    TaskbarPosition.right => Offset(button.left - gap - popup.width, button.center.dy - popup.height / 2),
  };
  double clampTo(double v, double size, double extent) =>
      size + 2 * gap > extent ? gap : v.clamp(gap, extent - size - gap);
  return Offset(clampTo(o.dx, popup.width, screen.width), clampTo(o.dy, popup.height, screen.height));
}

/// Space the compositor keeps free for the taskbar: none while it hides.
double exclusiveZone({required bool autoHide}) => autoHide ? 0 : taskbarThickness;

/// Where a panel opened from the taskbar sits, as `Positioned` offsets.
/// [end] panels (quick settings, notifications, the tray) belong to the
/// end of the bar, the others (the launcher) to its start. Panels open
/// beside the bar, [gap] away from it and from the screen edge.
class PanelAnchor {
  final double? left;
  final double? top;
  final double? right;
  final double? bottom;

  const PanelAnchor({this.left, this.top, this.right, this.bottom});

  factory PanelAnchor.of(TaskbarPosition position, {required bool end, double gap = 8}) {
    const double beside = taskbarThickness;
    return switch (position) {
      TaskbarPosition.bottom =>
        end ? PanelAnchor(right: gap, bottom: beside + gap) : PanelAnchor(left: gap, bottom: beside + gap),
      TaskbarPosition.top =>
        end ? PanelAnchor(right: gap, top: beside + gap) : PanelAnchor(left: gap, top: beside + gap),
      TaskbarPosition.left =>
        end ? PanelAnchor(left: beside + gap, bottom: gap) : PanelAnchor(left: beside + gap, top: gap),
      TaskbarPosition.right =>
        end ? PanelAnchor(right: beside + gap, bottom: gap) : PanelAnchor(right: beside + gap, top: gap),
    };
  }

  /// The corner a panel grows from (for its open animation).
  Alignment get alignment => Alignment(
        left != null ? -1 : 1,
        top != null ? -1 : 1,
      );

  @override
  bool operator ==(Object other) =>
      other is PanelAnchor && other.left == left && other.top == top && other.right == right && other.bottom == bottom;

  @override
  int get hashCode => Object.hash(left, top, right, bottom);

  @override
  String toString() => 'PanelAnchor(l: $left, t: $top, r: $right, b: $bottom)';
}

/// Decides when an auto-hiding taskbar is on screen: while the pointer is
/// over it or its reveal strip, while one of its panels is open, and for
/// [delay] after the pointer leaves. Without auto-hide it always shows.
class TaskbarVisibility extends ChangeNotifier {
  final Duration delay;
  bool _autoHide;
  bool _hovered = false;
  bool _pinnedOpen = false;
  bool _shown = true;
  Object? _timer;

  /// Schedules [callback] after [delay]; returns a handle for [cancel].
  /// Injectable so tests need no real timers.
  final Object Function(Duration delay, void Function() callback) schedule;
  final void Function(Object handle) cancel;

  TaskbarVisibility({
    required bool autoHide,
    required this.schedule,
    required this.cancel,
    this.delay = const Duration(milliseconds: 600),
  }) : _autoHide = autoHide;

  bool get shown => _shown;

  bool get autoHide => _autoHide;

  set autoHide(bool value) {
    if (value == _autoHide) return;
    _autoHide = value;
    _update(immediately: true);
  }

  bool get hovered => _hovered;

  /// The pointer entered (true) or left (false) the taskbar or its strip.
  set hovered(bool value) {
    if (value == _hovered) return;
    _hovered = value;
    _update();
  }

  bool get pinnedOpen => _pinnedOpen;

  /// A panel opened from the taskbar (or any shell overlay) is showing.
  set pinnedOpen(bool value) {
    if (value == _pinnedOpen) return;
    _pinnedOpen = value;
    _update(immediately: true);
  }

  void _update({bool immediately = false}) {
    final bool want = !_autoHide || _hovered || _pinnedOpen;
    _cancelTimer();
    if (want) {
      _set(true);
    } else if (immediately && !_shown) {
      // Already hidden.
    } else {
      _timer = schedule(delay, () {
        _timer = null;
        _set(false);
      });
    }
  }

  void _set(bool value) {
    if (value == _shown) return;
    _shown = value;
    notifyListeners();
  }

  void _cancelTimer() {
    final Object? t = _timer;
    if (t != null) cancel(t);
    _timer = null;
  }

  @override
  void dispose() {
    _cancelTimer();
    super.dispose();
  }
}
