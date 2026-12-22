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

import 'package:pangolin/core/process/process_runner.dart';

/// The user unit that answers logind's `Lock` signal (swayidle → swaylock).
const String idleUnit = 'tarsier-idle.service';

/// Whether something will actually lock the screen when the shell asks
/// logind to (`Session.Lock` only emits a signal).
///
/// The shell never starts the locker itself: a locker in the shell's
/// cgroup would die, and the lock with it, whenever the shell restarts.
class ScreenLockerProbe {
  final ProcessRunner runner;
  final String? pathEnv;

  const ScreenLockerProbe({required this.runner, this.pathEnv});

  /// True when [idleUnit] is active.
  Future<bool> isAvailable() async {
    final String? systemctl =
        findExecutable('systemctl', pathEnv, runner.isExecutable);
    if (systemctl == null) return false;
    try {
      final ProcessResult result = await runner
          .run(systemctl, ['--user', 'is-active', '--quiet', idleUnit]);
      return result.exitCode == 0;
    } on ProcessException {
      return false;
    }
  }
}
