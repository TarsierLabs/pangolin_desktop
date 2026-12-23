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
import 'package:flutter/services.dart';

/// How the shell is hosted.
enum ShellBackend {
  /// A normal window (development on any desktop, web, other OSes). The
  /// shell draws the wallpaper and in-process windows.
  window,

  /// A full-output wlr-layer-shell surface on a wlroots compositor (labwc,
  /// `TARSIER_BACKEND=labwc`). Real app windows are below it; the desktop
  /// area is transparent and only interactive parts take input.
  layerShell,
}

enum KeyboardMode {
  none('none'),
  onDemand('on_demand'),
  exclusive('exclusive');

  final String wireName;
  const KeyboardMode(this.wireName);
}

/// One layer surface of the shell: the primary panel (the implicit view,
/// with the whole shell) or a secondary panel on another output.
@immutable
class ShellPanel {
  /// The Flutter view id (`FlutterView.viewId`).
  final int viewId;
  final bool primary;

  /// The output's wl_output id, as foreign-toplevel windows report it;
  /// null when unknown.
  final int? outputId;

  /// The monitor's model name, for logs and settings.
  final String? model;

  const ShellPanel({
    required this.viewId,
    required this.primary,
    this.outputId,
    this.model,
  });

  /// Parses `getPanels` / `panelsChanged`; malformed entries are skipped.
  static List<ShellPanel> listFromWire(Object? payload) {
    if (payload is! List) return const [];
    return [
      for (final Object? entry in payload)
        if (entry is Map && entry['view'] is int)
          ShellPanel(
            viewId: entry['view'] as int,
            primary: entry['primary'] == true,
            outputId: entry['output'] is int ? entry['output'] as int : null,
            model: entry['model'] is String ? entry['model'] as String : null,
          ),
    ];
  }

  @override
  bool operator ==(Object other) =>
      other is ShellPanel &&
      other.viewId == viewId &&
      other.primary == primary &&
      other.outputId == outputId &&
      other.model == model;

  @override
  int get hashCode => Object.hash(viewId, primary, outputId, model);

  @override
  String toString() =>
      'ShellPanel(view $viewId${primary ? ', primary' : ''}, output $outputId, $model)';
}

/// The native side of `linux/shell_surface.cc`.
abstract interface class ShellSurfaceChannel {
  Future<ShellBackend> backend();

  /// Null makes the whole surface take input. [viewId] selects the panel;
  /// null is the primary one.
  Future<void> setInputRegion(List<Rect>? region, {int? viewId});
  Future<void> setKeyboardMode(KeyboardMode mode, {int? viewId});

  /// The current panels; empty without a native side.
  Future<List<ShellPanel>> panels();

  /// New panel lists as outputs come and go.
  Stream<List<ShellPanel>> get panelChanges;

  /// Fires whenever a monitor is added or removed, also when the panels
  /// stay the same (single-panel mode).
  Stream<void> get outputChanges;

  /// Space reserved along [edge] ("bottom", "top", "left" or "right") of
  /// every output so maximised windows don't go under the taskbar; 0
  /// reserves nothing.
  Future<void> setExclusiveZone(double size, {String edge = 'bottom'});
}

class MethodChannelShellSurface implements ShellSurfaceChannel {
  static const MethodChannel _channel =
      MethodChannel('io.tarsier/shell_surface');
  static final StreamController<List<ShellPanel>> _panels =
      StreamController<List<ShellPanel>>.broadcast();
  static final StreamController<void> _outputs = StreamController<void>.broadcast();
  static bool _listening = false;

  const MethodChannelShellSurface();

  static void _listen() {
    if (_listening) return;
    _listening = true;
    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'panelsChanged':
          _panels.add(ShellPanel.listFromWire(call.arguments));
          return;
        case 'outputsChanged':
          _outputs.add(null);
          return;
      }
      throw MissingPluginException('Unknown method ${call.method}');
    });
  }

  @override
  Stream<List<ShellPanel>> get panelChanges {
    _listen();
    return _panels.stream;
  }

  @override
  Stream<void> get outputChanges {
    _listen();
    return _outputs.stream;
  }

  @override
  Future<List<ShellPanel>> panels() async {
    try {
      return ShellPanel.listFromWire(
        await _channel.invokeMethod<Object?>('getPanels'),
      );
    } on MissingPluginException {
      return const [];
    }
  }

  @override
  Future<ShellBackend> backend() async {
    try {
      final Map<Object?, Object?>? info =
          await _channel.invokeMapMethod<Object?, Object?>('getInfo');
      return info?['backend'] == 'layer-shell'
          ? ShellBackend.layerShell
          : ShellBackend.window;
    } on MissingPluginException {
      // Web, Windows, macOS, or a runner without shell_surface.cc.
      return ShellBackend.window;
    }
  }

  @override
  Future<void> setInputRegion(List<Rect>? region, {int? viewId}) =>
      _channel.invokeMethod<void>(
        'setInputRegion',
        viewId == null
            ? encodeRegion(region)
            : {'view': viewId, 'region': encodeRegion(region)},
      );

  @override
  Future<void> setKeyboardMode(KeyboardMode mode, {int? viewId}) =>
      _channel.invokeMethod<void>(
        'setKeyboardMode',
        viewId == null ? mode.wireName : {'view': viewId, 'mode': mode.wireName},
      );

  @override
  Future<void> setExclusiveZone(double size, {String edge = 'bottom'}) =>
      _channel.invokeMethod<void>('setExclusiveZone', {'size': size, 'edge': edge});
}

/// Wire format: null, or a list of `[x, y, width, height]`.
List<List<double>>? encodeRegion(List<Rect>? region) => region
    ?.map((r) => [r.left, r.top, r.width, r.height])
    .toList(growable: false);

/// What the surface should accept, given what the shell shows.
@immutable
class SurfacePolicy {
  /// Null = the whole surface.
  final List<Rect>? inputRegion;
  final KeyboardMode keyboard;

  const SurfacePolicy({required this.inputRegion, required this.keyboard});

  @override
  bool operator ==(Object other) =>
      other is SurfacePolicy &&
      other.keyboard == keyboard &&
      listEquals(other.inputRegion, inputRegion);

  @override
  int get hashCode =>
      Object.hash(keyboard, inputRegion == null ? null : Object.hashAll(inputRegion!));

  @override
  String toString() => 'SurfacePolicy($inputRegion, $keyboard)';
}

/// While anything modal is up (an overlay, dialog or menu) the shell takes
/// all pointer input, so a click outside dismisses it, and the keyboard, so
/// typing goes to the launcher/search. Otherwise only the [interactive]
/// rectangles (taskbar, notification pop-ups) take pointer input and the
/// keyboard stays with the focused app.
SurfacePolicy computeSurfacePolicy({
  required bool modal,
  required Iterable<Rect> interactive,
  required Size surface,
}) {
  if (modal) {
    return const SurfacePolicy(inputRegion: null, keyboard: KeyboardMode.exclusive);
  }
  final Rect bounds = Offset.zero & surface;
  final List<Rect> region = [
    for (final Rect r in interactive)
      if (r.overlaps(bounds)) r.intersect(bounds),
  ]..sort((a, b) {
      final int byTop = a.top.compareTo(b.top);
      return byTop != 0 ? byTop : a.left.compareTo(b.left);
    });
  return SurfacePolicy(inputRegion: region, keyboard: KeyboardMode.none);
}

/// Policies for every panel ([views]: view id → logical size).
///
/// Shell overlays live on the primary panel, so only it goes modal for
/// them ([overlaysShown]). Menus and dialogs make modal the view they are
/// on ([modalViews]). Each view takes input only on its own [regions].
/// Only one surface can hold the keyboard: if several views are modal the
/// primary one wins, else the lowest view id.
Map<int, SurfacePolicy> computePanelPolicies({
  required Map<int, Size> views,
  required int primaryViewId,
  required bool overlaysShown,
  required Set<int> modalViews,
  required Iterable<(int, Rect)> regions,
}) {
  final List<int> ids = views.keys.toList()..sort();
  final Set<int> modal = {
    for (final int id in ids)
      if (modalViews.contains(id) || (id == primaryViewId && overlaysShown)) id,
  };
  final int? keyboardOwner = modal.contains(primaryViewId)
      ? primaryViewId
      : (modal.isEmpty ? null : modal.reduce((a, b) => a < b ? a : b));

  return {
    for (final int id in ids)
      id: () {
        final SurfacePolicy policy = computeSurfacePolicy(
          modal: modal.contains(id),
          interactive: [
            for (final (int view, Rect rect) in regions)
              if (view == id) rect,
          ],
          surface: views[id]!,
        );
        if (policy.keyboard == KeyboardMode.exclusive && id != keyboardOwner) {
          return SurfacePolicy(
            inputRegion: policy.inputRegion,
            keyboard: KeyboardMode.none,
          );
        }
        return policy;
      }(),
  };
}

/// Keys of the widgets whose on-screen bounds must take pointer input while
/// nothing modal is shown (see `InputRegion`).
class ShellInputRegions {
  ShellInputRegions._();

  static final ShellInputRegions instance = ShellInputRegions._();

  final Set<Object> _keys = {};

  Iterable<Object> get keys => _keys;

  void add(Object key) => _keys.add(key);
  void remove(Object key) => _keys.remove(key);
}

/// Counts modal UI (menus, dialogs) that is not a shell overlay. Widgets
/// call [enter] when they open and [leave] when they close, with the id of
/// the view (panel) they are shown on.
class ShellModality extends ChangeNotifier {
  ShellModality._();

  static final ShellModality instance = ShellModality._();

  /// The primary panel's view id (the implicit view).
  static const int primaryView = 0;

  final Map<Object, int> _active = {};

  bool get active => _active.isNotEmpty;

  /// The views with modal UI open.
  Set<int> get modalViews => _active.values.toSet();

  void enter(Object token, {int viewId = primaryView}) {
    if (_active[token] == viewId) return;
    _active[token] = viewId;
    notifyListeners();
  }

  void leave(Object token) {
    if (_active.remove(token) != null) notifyListeners();
  }

  @visibleForTesting
  void reset() => _active.clear();
}
