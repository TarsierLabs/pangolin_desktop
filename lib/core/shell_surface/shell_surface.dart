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

/// The native side of `linux/shell_surface.cc`.
abstract interface class ShellSurfaceChannel {
  Future<ShellBackend> backend();

  /// Null makes the whole surface take input.
  Future<void> setInputRegion(List<Rect>? region);
  Future<void> setKeyboardMode(KeyboardMode mode);

  /// Space reserved at the bottom of the output so maximised windows don't
  /// go under the taskbar.
  Future<void> setExclusiveZone(double size);
}

class MethodChannelShellSurface implements ShellSurfaceChannel {
  static const MethodChannel _channel =
      MethodChannel('io.tarsier/shell_surface');

  const MethodChannelShellSurface();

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
  Future<void> setInputRegion(List<Rect>? region) =>
      _channel.invokeMethod<void>('setInputRegion', encodeRegion(region));

  @override
  Future<void> setKeyboardMode(KeyboardMode mode) =>
      _channel.invokeMethod<void>('setKeyboardMode', mode.wireName);

  @override
  Future<void> setExclusiveZone(double size) =>
      _channel.invokeMethod<void>('setExclusiveZone', size);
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
/// call [enter] when they open and [leave] when they close.
class ShellModality extends ChangeNotifier {
  ShellModality._();

  static final ShellModality instance = ShellModality._();

  final Set<Object> _active = {};

  bool get active => _active.isNotEmpty;

  void enter(Object token) {
    if (_active.add(token)) notifyListeners();
  }

  void leave(Object token) {
    if (_active.remove(token)) notifyListeners();
  }

  @visibleForTesting
  void reset() => _active.clear();
}
