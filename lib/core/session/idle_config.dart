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

/// What closing the laptop lid does (the shell's lid handler).
enum LidCloseAction {
  /// logind's own default: the shell does not interfere.
  suspend,

  /// Lock the screen and stay on (e.g. to keep a download running).
  lock,

  /// Nothing at all.
  nothing;

  static LidCloseAction? parse(String s) => switch (s) {
        'suspend' => suspend,
        'lock' => lock,
        'nothing' => nothing,
        _ => null,
      };
}

/// Idle and lid settings read by `system/libexec/tarsier-idle` (the
/// timeouts) and the shell's lid handler (`lid_close`).
///
/// File format (`$XDG_CONFIG_HOME/tarsier/idle.conf`): `key=value` lines;
/// other lines are ignored; the last valid line for a key wins. Timeouts
/// are seconds: `0` means never; 1–29 become 30. This class and the script
/// must agree.
@immutable
class IdleConfig {
  static const int defaultLockAfter = 300;
  static const int defaultScreenOffAfter = 600;
  static const int defaultSuspendAfter = 0;
  static const int minimum = 30;
  static const int maximum = 999999; // six digits, as the script accepts

  /// Seconds idle before locking; 0 = never.
  final int lockAfter;

  /// Seconds idle before turning screens off; 0 = never.
  final int screenOffAfter;

  /// Seconds idle before suspending; 0 = never (the default).
  final int suspendAfter;

  final LidCloseAction lidClose;

  const IdleConfig({
    this.lockAfter = defaultLockAfter,
    this.screenOffAfter = defaultScreenOffAfter,
    this.suspendAfter = defaultSuspendAfter,
    this.lidClose = LidCloseAction.suspend,
  });

  /// Normalizes [seconds] the way the script does (plus the upper bound).
  static int normalize(int seconds) {
    if (seconds <= 0) return 0;
    if (seconds < minimum) return minimum;
    if (seconds > maximum) return maximum;
    return seconds;
  }

  static final RegExp _line = RegExp(
    r'^[ \t]*(lock_after|screen_off_after|suspend_after)[ \t]*=[ \t]*([0-9]{1,6})[ \t]*$',
  );
  static final RegExp _lidLine = RegExp(r'^[ \t]*lid_close[ \t]*=[ \t]*([a-z]+)[ \t]*$');

  factory IdleConfig.parse(String text) {
    int lockAfter = defaultLockAfter;
    int screenOffAfter = defaultScreenOffAfter;
    int suspendAfter = defaultSuspendAfter;
    LidCloseAction lidClose = LidCloseAction.suspend;
    for (final String raw in text.split('\n')) {
      final String line = raw.replaceAll('\r', '');
      final RegExpMatch? lid = _lidLine.firstMatch(line);
      if (lid != null) {
        lidClose = LidCloseAction.parse(lid.group(1)!) ?? lidClose;
        continue;
      }
      final RegExpMatch? m = _line.firstMatch(line);
      if (m == null) continue;
      final int value = normalize(int.parse(m.group(2)!));
      switch (m.group(1)) {
        case 'lock_after':
          lockAfter = value;
        case 'screen_off_after':
          screenOffAfter = value;
        default:
          suspendAfter = value;
      }
    }
    return IdleConfig(
      lockAfter: lockAfter,
      screenOffAfter: screenOffAfter,
      suspendAfter: suspendAfter,
      lidClose: lidClose,
    );
  }

  String format() => '# Tarsier idle settings, in seconds; 0 = never.\n'
      'lock_after=${normalize(lockAfter)}\n'
      'screen_off_after=${normalize(screenOffAfter)}\n'
      'suspend_after=${normalize(suspendAfter)}\n'
      '# What closing the lid does: suspend, lock or nothing.\n'
      'lid_close=${lidClose.name}\n';

  IdleConfig copyWith({int? lockAfter, int? screenOffAfter, int? suspendAfter, LidCloseAction? lidClose}) =>
      IdleConfig(
        lockAfter: lockAfter ?? this.lockAfter,
        screenOffAfter: screenOffAfter ?? this.screenOffAfter,
        suspendAfter: suspendAfter ?? this.suspendAfter,
        lidClose: lidClose ?? this.lidClose,
      );

  @override
  bool operator ==(Object other) =>
      other is IdleConfig &&
      other.lockAfter == lockAfter &&
      other.screenOffAfter == screenOffAfter &&
      other.suspendAfter == suspendAfter &&
      other.lidClose == lidClose;

  @override
  int get hashCode => Object.hash(lockAfter, screenOffAfter, suspendAfter, lidClose);

  @override
  String toString() => 'IdleConfig(lockAfter: $lockAfter, screenOffAfter: $screenOffAfter, '
      'suspendAfter: $suspendAfter, lidClose: ${lidClose.name})';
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
