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

import 'dart:io';

/// The only way Tarsier Core code starts processes.
///
/// It never runs a shell (`runInShell` is always false) and always takes the
/// executable and arguments separately, so no caller can build a command
/// line by string concatenation. Tests replace it with a fake that records
/// calls.
abstract interface class ProcessRunner {
  /// Runs [executable] to completion and returns its result.
  Future<ProcessResult> run(
    String executable,
    List<String> arguments, {
    String? workingDirectory,
  });

  /// Starts [executable] fully detached from the shell (no stdio pipes, not
  /// killed when the shell exits) and returns its pid.
  Future<int> startDetached(
    String executable,
    List<String> arguments, {
    String? workingDirectory,
  });

  /// Whether [path] is an existing file the current user may execute.
  bool isExecutable(String path);
}

class SystemProcessRunner implements ProcessRunner {
  const SystemProcessRunner();

  @override
  Future<ProcessResult> run(
    String executable,
    List<String> arguments, {
    String? workingDirectory,
  }) {
    return Process.run(
      executable,
      arguments,
      workingDirectory: workingDirectory,
    );
  }

  @override
  Future<int> startDetached(
    String executable,
    List<String> arguments, {
    String? workingDirectory,
  }) async {
    final Process process = await Process.start(
      executable,
      arguments,
      workingDirectory: workingDirectory,
      mode: ProcessStartMode.detached,
    );
    return process.pid;
  }

  @override
  bool isExecutable(String path) {
    final FileStat stat = FileStat.statSync(path);
    if (stat.type != FileSystemEntityType.file) return false;
    // Any of the user/group/other execute bits (0o111).
    return stat.mode & 0x49 != 0;
  }
}

/// Resolves [name] like `execvp` does: a name containing `/` is checked
/// as-is, otherwise each entry of the colon-separated [pathEnv] is tried in
/// order. Returns the full path, or `null` if nothing executable was found.
String? findExecutable(
  String name,
  String? pathEnv,
  bool Function(String path) isExecutable,
) {
  if (name.isEmpty) return null;
  if (name.contains('/')) return isExecutable(name) ? name : null;

  for (final String dir in (pathEnv ?? '').split(':')) {
    if (dir.isEmpty) continue;
    final String candidate = dir.endsWith('/') ? '$dir$name' : '$dir/$name';
    if (isExecutable(candidate)) return candidate;
  }
  return null;
}
