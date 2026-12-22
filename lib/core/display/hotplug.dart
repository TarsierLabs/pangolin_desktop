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
import 'dart:io';

import 'package:pangolin/core/display/outputs.dart';
import 'package:pangolin/core/process/process_runner.dart';

/// The fixed, root-owned script that applies the saved display layout.
const String outputsScript = '/usr/lib/tarsier/tarsier-outputs';

/// Re-applies the saved display layout when a monitor is plugged in or
/// unplugged, the way the session applies it at start-up.
///
/// [events] fire on every monitor change. Changes are debounced, and the
/// layout is applied only when the set of *connected* outputs (enabled or
/// not) differs from the last one seen. Applying a layout can itself turn
/// outputs on or off, which fires [events] again; the connected set does not
/// change then, so this never loops.
class OutputHotplugWatcher {
  final Stream<void> events;
  final Future<Set<String>> Function() connectedOutputs;
  final Future<void> Function() reapply;
  final Duration debounce;

  StreamSubscription<void>? _sub;
  Timer? _timer;
  Set<String>? _last;
  bool _busy = false;
  bool _again = false;

  OutputHotplugWatcher({
    required this.events,
    required this.connectedOutputs,
    required this.reapply,
    this.debounce = const Duration(milliseconds: 1500),
  });

  /// The connected outputs at the last check; null before [start].
  Set<String>? get lastSeen => _last;

  Future<void> start() async {
    // The session applied the layout for the outputs present at start-up.
    _last = await _read();
    _sub = events.listen((_) {
      _timer?.cancel();
      _timer = Timer(debounce, check);
    });
  }

  Future<void> stop() async {
    _timer?.cancel();
    await _sub?.cancel();
    _sub = null;
  }

  Future<Set<String>?> _read() async {
    try {
      return await connectedOutputs();
    } catch (_) {
      return null;
    }
  }

  /// Compares the connected outputs with the last set and re-applies the
  /// layout if they differ. Returns whether it re-applied.
  Future<bool> check() async {
    if (_busy) {
      _again = true;
      return false;
    }
    _busy = true;
    try {
      final Set<String>? now = await _read();
      if (now == null) return false;
      final Set<String>? last = _last;
      _last = now;
      if (last != null && last.length == now.length && last.containsAll(now)) {
        return false;
      }
      await reapply();
      return true;
    } finally {
      _busy = false;
      if (_again) {
        _again = false;
        unawaited(check());
      }
    }
  }
}

/// Connected output names, from wlr-randr.
Future<Set<String>> connectedOutputNames(OutputManager outputs) async =>
    {for (final OutputInfo o in await outputs.read()) o.name};

/// Runs [outputsScript]; a missing script or a failure is reported, never
/// fatal.
Future<void> runOutputsScript(ProcessRunner runner) async {
  if (!runner.isExecutable(outputsScript)) {
    throw StateError('$outputsScript is not installed');
  }
  final ProcessResult result = await runner.run(outputsScript, const []);
  if (result.exitCode != 0) {
    throw ProcessException(outputsScript, const [], result.stderr.toString().trim(), result.exitCode);
  }
}
