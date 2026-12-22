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

import 'package:flutter/services.dart';
import 'package:pangolin/core/windows/shell_window.dart';

/// Something the compositor said about its windows.
sealed class ToplevelEvent {
  const ToplevelEvent();
}

/// A window appeared or one of its properties changed.
class ToplevelChanged extends ToplevelEvent {
  final ShellWindow window;
  const ToplevelChanged(this.window);
}

/// A window was closed.
class ToplevelClosed extends ToplevelEvent {
  final String id;
  const ToplevelClosed(this.id);
}

/// The compositor stopped sending window information.
class ToplevelsFinished extends ToplevelEvent {
  const ToplevelsFinished();
}

/// Access to the compositor's window list (linux/toplevels.cc).
abstract class ToplevelChannel {
  /// Starts receiving [events]. False if the compositor has no
  /// wlr-foreign-toplevel-management or the runner lacks support.
  Future<bool> start();

  Stream<ToplevelEvent> get events;

  Future<void> activate(String id);
  Future<void> close(String id);
  Future<void> setMinimized(String id, bool minimized);
  Future<void> setMaximized(String id, bool maximized);
  Future<void> setFullscreen(String id, bool fullscreen);
}

class MethodChannelToplevels implements ToplevelChannel {
  final MethodChannel _channel;
  final StreamController<ToplevelEvent> _events =
      StreamController<ToplevelEvent>.broadcast();

  MethodChannelToplevels([
    this._channel = const MethodChannel('io.tarsier/toplevels'),
  ]);

  @override
  Stream<ToplevelEvent> get events => _events.stream;

  @override
  Future<bool> start() async {
    // The handler must be in place before native code binds the manager:
    // the first events follow right after.
    _channel.setMethodCallHandler(_onCall);
    try {
      return await _channel.invokeMethod<bool>('start') ?? false;
    } on MissingPluginException {
      _channel.setMethodCallHandler(null);
      return false;
    }
  }

  Future<void> _onCall(MethodCall call) async {
    switch (call.method) {
      case 'changed':
        _events.add(ToplevelChanged(ShellWindow.fromWire(call.arguments)));
      case 'closed':
        final Object? id = call.arguments;
        if (id is int) _events.add(ToplevelClosed(id.toString()));
      case 'finished':
        _events.add(const ToplevelsFinished());
      default:
        throw MissingPluginException('Unknown method ${call.method}');
    }
  }

  static int _wireId(String id) {
    final int? value = int.tryParse(id);
    if (value == null) throw ArgumentError.value(id, 'id', 'not a toplevel id');
    return value;
  }

  @override
  Future<void> activate(String id) =>
      _channel.invokeMethod<void>('activate', _wireId(id));

  @override
  Future<void> close(String id) =>
      _channel.invokeMethod<void>('close', _wireId(id));

  @override
  Future<void> setMinimized(String id, bool minimized) => _channel
      .invokeMethod<void>('setMinimized', [_wireId(id), minimized]);

  @override
  Future<void> setMaximized(String id, bool maximized) => _channel
      .invokeMethod<void>('setMaximized', [_wireId(id), maximized]);

  @override
  Future<void> setFullscreen(String id, bool fullscreen) => _channel
      .invokeMethod<void>('setFullscreen', [_wireId(id), fullscreen]);
}
