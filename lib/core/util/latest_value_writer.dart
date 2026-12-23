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

/// Applies values one at a time and drops intermediate ones.
///
/// A slider produces dozens of values per second; each write here may start a
/// process or a D-Bus call. While one write is in flight, newer submissions
/// replace each other and only the latest one is written next.
class LatestValueWriter<T> {
  final Future<void> Function(T value) _write;
  final void Function(Object error, StackTrace stack)? _onError;

  bool _busy = false;
  bool _hasPending = false;
  late T _pending;
  Completer<void>? _idle;

  LatestValueWriter(this._write, {void Function(Object, StackTrace)? onError})
      : _onError = onError;

  void submit(T value) {
    _pending = value;
    _hasPending = true;
    if (!_busy) unawaited(_drain());
  }

  /// Whether a value is being written or waits to be.
  bool get busy => _busy || _hasPending;

  /// Completes when every submitted value has been handled.
  Future<void> get idle => _busy ? (_idle ??= Completer()).future : Future.value();

  Future<void> _drain() async {
    _busy = true;
    while (_hasPending) {
      final T value = _pending;
      _hasPending = false;
      try {
        await _write(value);
      } catch (e, s) {
        _onError?.call(e, s);
      }
    }
    _busy = false;
    _idle?.complete();
    _idle = null;
  }
}
