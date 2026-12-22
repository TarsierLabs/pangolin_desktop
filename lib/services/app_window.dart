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

import 'package:flutter/services.dart';

/// The window of a bundled app (`linux/window_guard.cc`): its title, and a
/// guard that asks Dart before the window closes. Without the native side
/// (tests, web, other platforms) every call quietly does nothing.
class AppWindow {
  static const MethodChannel _channel = MethodChannel('io.tarsier/window');

  final MethodChannel channel;

  /// Called when the user closes the window while the guard is on. Call
  /// [close] to let it close.
  VoidCallback? onCloseRequested;

  /// Called with the arguments of a second launch of a unique app (the
  /// running window was raised instead of a new one opening).
  void Function(List<String> arguments)? onArguments;

  AppWindow({MethodChannel? channel}) : channel = channel ?? _channel {
    this.channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'closeRequested':
          onCloseRequested?.call();
        case 'arguments':
          final Object? args = call.arguments;
          if (args is List) {
            onArguments?.call([
              for (final Object? a in args)
                if (a is String) a,
            ]);
          }
      }
    });
  }

  bool? _guarded;
  String? _title;

  Future<void> _invoke(String method, [Object? args]) async {
    try {
      await channel.invokeMethod<void>(method, args);
    } on MissingPluginException {
      // No native window channel here.
    }
  }

  Future<void> setTitle(String title) async {
    if (title == _title) return;
    _title = title;
    await _invoke('setTitle', title);
  }

  /// While [on], closing the window calls [onCloseRequested] instead.
  Future<void> setCloseGuard(bool on) async {
    if (on == _guarded) return;
    _guarded = on;
    await _invoke('setCloseGuard', on);
  }

  Future<void> close() => _invoke('close');

  void dispose() => channel.setMethodCallHandler(null);
}
