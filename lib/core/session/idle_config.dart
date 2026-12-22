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

import 'package:flutter/foundation.dart';
import 'package:pangolin/core/process/process_runner.dart';
import 'package:pangolin/core/session/screen_locker.dart';
import 'package:path/path.dart' as p;

/// Idle settings read by `system/libexec/tarsier-idle`.
///
/// File format (`$XDG_CONFIG_HOME/tarsier/idle.conf`): `key=seconds`
/// lines; other lines are ignored; the last valid line for a key wins.
/// `0` means never; 1–29 become 30. This class and the script must agree.
@immutable
class IdleConfig {
  static const int defaultLockAfter = 300;
  static const int defaultScreenOffAfter = 600;
  static const int minimum = 30;
  static const int maximum = 999999; // six digits, as the script accepts

  /// Seconds idle before locking; 0 = never.
  final int lockAfter;

  /// Seconds idle before turning screens off; 0 = never.
  final int screenOffAfter;

  const IdleConfig({
    this.lockAfter = defaultLockAfter,
    this.screenOffAfter = defaultScreenOffAfter,
  });

  /// Normalizes [seconds] the way the script does (plus the upper bound).
  static int normalize(int seconds) {
    if (seconds <= 0) return 0;
    if (seconds < minimum) return minimum;
    if (seconds > maximum) return maximum;
    return seconds;
  }

  static final RegExp _line = RegExp(
    r'^[ \t]*(lock_after|screen_off_after)[ \t]*=[ \t]*([0-9]{1,6})[ \t]*$',
  );

  factory IdleConfig.parse(String text) {
    int lockAfter = defaultLockAfter;
    int screenOffAfter = defaultScreenOffAfter;
    for (final String raw in text.split('\n')) {
      final RegExpMatch? m = _line.firstMatch(raw.replaceAll('\r', ''));
      if (m == null) continue;
      final int value = normalize(int.parse(m.group(2)!));
      if (m.group(1) == 'lock_after') {
        lockAfter = value;
      } else {
        screenOffAfter = value;
      }
    }
    return IdleConfig(lockAfter: lockAfter, screenOffAfter: screenOffAfter);
  }

  String format() => '# Tarsier idle settings, in seconds; 0 = never.\n'
      'lock_after=${normalize(lockAfter)}\n'
      'screen_off_after=${normalize(screenOffAfter)}\n';

  @override
  bool operator ==(Object other) =>
      other is IdleConfig &&
      other.lockAfter == lockAfter &&
      other.screenOffAfter == screenOffAfter;

  @override
  int get hashCode => Object.hash(lockAfter, screenOffAfter);

  @override
  String toString() =>
      'IdleConfig(lockAfter: $lockAfter, screenOffAfter: $screenOffAfter)';
}

/// Loads and saves [IdleConfig] and makes tarsier-idle pick it up.
class IdleConfigStore {
  /// `$XDG_CONFIG_HOME/tarsier`.
  final String configDir;
  final ProcessRunner runner;
  final String? pathEnv;

  const IdleConfigStore({
    required this.configDir,
    required this.runner,
    this.pathEnv,
  });

  String get path => p.join(configDir, 'idle.conf');

  Future<IdleConfig> load() async {
    final File file = File(path);
    if (!file.existsSync()) return const IdleConfig();
    return IdleConfig.parse(await file.readAsString());
  }

  /// Writes atomically, then restarts tarsier-idle if it is running.
  Future<void> save(IdleConfig config) async {
    await Directory(configDir).create(recursive: true);
    final File temp = File('$path.new');
    await temp.writeAsString(config.format(), flush: true);
    await temp.rename(path);

    final String? systemctl =
        findExecutable('systemctl', pathEnv, runner.isExecutable);
    if (systemctl == null) throw StateError('systemctl not found');
    final List<String> args = ['--user', 'try-restart', idleUnit];
    final ProcessResult result = await runner.run(systemctl, args);
    if (result.exitCode != 0) {
      throw ProcessException(
        systemctl,
        args,
        result.stderr.toString().trim(),
        result.exitCode,
      );
    }
  }
}
