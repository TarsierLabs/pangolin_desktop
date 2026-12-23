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
import 'dart:convert';
import 'dart:io';

/// A process whose output is read while it runs.
abstract interface class RunningProcess {
  /// stdout and stderr, split into lines at `\n` and `\r` (progress bars
  /// redraw with `\r`).
  Stream<String> get lines;

  Future<int> get exitCode;

  /// Asks the process to stop (SIGTERM).
  void terminate();
}

/// Starts processes with streamed output. Like [ProcessRunner] it never
/// runs a shell and takes the executable and arguments separately.
abstract interface class ProcessStarter {
  Future<RunningProcess> start(String executable, List<String> arguments, {Map<String, String>? environment});
}

class SystemProcessStarter implements ProcessStarter {
  const SystemProcessStarter();

  @override
  Future<RunningProcess> start(String executable, List<String> arguments, {Map<String, String>? environment}) async =>
      _SystemRunningProcess(await Process.start(executable, arguments, environment: environment));
}

class _SystemRunningProcess implements RunningProcess {
  final Process _process;
  final StreamController<String> _lines = StreamController<String>();
  int _open = 2;

  _SystemRunningProcess(this._process) {
    for (final Stream<List<int>> s in [_process.stdout, _process.stderr]) {
      s.transform(const Utf8Decoder(allowMalformed: true)).transform(const CrLfSplitter()).listen(
        _lines.add,
        onDone: () {
          if (--_open == 0) unawaited(_lines.close());
        },
      );
    }
  }

  @override
  Stream<String> get lines => _lines.stream;

  @override
  Future<int> get exitCode => _process.exitCode;

  @override
  void terminate() => _process.kill();
}

/// Splits text into lines at `\n`, `\r\n` and `\r`; empty lines are dropped.
class CrLfSplitter extends StreamTransformerBase<String, String> {
  const CrLfSplitter();

  @override
  Stream<String> bind(Stream<String> stream) async* {
    String pending = '';
    await for (final String chunk in stream) {
      final List<String> parts = (pending + chunk).split(RegExp('\r\n|\r|\n'));
      pending = parts.removeLast();
      for (final String p in parts) {
        if (p.isNotEmpty) yield p;
      }
    }
    if (pending.isNotEmpty) yield pending;
  }
}
