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
import 'package:path/path.dart' as p;

/// The night light unit; `system/libexec/tarsier-night-light` runs wlsunset.
const String nightLightUnit = 'tarsier-night-light.service';

/// Night light settings, read by `system/libexec/tarsier-night-light`.
///
/// File format (`$XDG_CONFIG_HOME/tarsier/night-light.conf`): `key=value`
/// lines, `enabled=0|1`, `temperature=<kelvin>` (clamped to
/// [minTemperature]–[maxTemperature]), `from=HH:MM` and `to=HH:MM` (the
/// warm period). Other lines are ignored; the last valid line for a key
/// wins. This class and the script must agree.
@immutable
class NightLightConfig {
  static const int minTemperature = 2500;
  static const int maxTemperature = 6000;

  /// Daytime colour temperature: unchanged (sRGB white).
  static const int dayTemperature = 6500;
  static const int defaultTemperature = 4000;

  /// Minutes after midnight.
  static const int defaultFrom = 20 * 60;
  static const int defaultTo = 7 * 60;

  final bool enabled;
  final int temperature;

  /// Start and end of the warm period, in minutes after midnight. [from]
  /// may be later than [to]: the period then crosses midnight.
  final int from;
  final int to;

  const NightLightConfig({
    this.enabled = false,
    this.temperature = defaultTemperature,
    this.from = defaultFrom,
    this.to = defaultTo,
  });

  static int clampTemperature(int kelvin) => kelvin.clamp(minTemperature, maxTemperature);

  static final RegExp _line = RegExp(r'^[ \t]*(enabled|temperature|from|to)[ \t]*=[ \t]*([0-9:]{1,5})[ \t]*$');
  static final RegExp _time = RegExp(r'^([01][0-9]|2[0-3]):([0-5][0-9])$');

  /// `HH:MM` → minutes after midnight, or null.
  static int? parseTime(String s) {
    final RegExpMatch? m = _time.firstMatch(s);
    if (m == null) return null;
    return int.parse(m.group(1)!) * 60 + int.parse(m.group(2)!);
  }

  static String formatTime(int minutes) {
    final int m = minutes % (24 * 60);
    return '${(m ~/ 60).toString().padLeft(2, '0')}:${(m % 60).toString().padLeft(2, '0')}';
  }

  factory NightLightConfig.parse(String text) {
    bool enabled = false;
    int temperature = defaultTemperature;
    int from = defaultFrom;
    int to = defaultTo;
    for (final String raw in text.split('\n')) {
      final RegExpMatch? m = _line.firstMatch(raw.replaceAll('\r', ''));
      if (m == null) continue;
      final String value = m.group(2)!;
      switch (m.group(1)) {
        case 'enabled':
          if (value == '0' || value == '1') enabled = value == '1';
        case 'temperature':
          final int? k = int.tryParse(value);
          if (k != null) temperature = clampTemperature(k);
        case 'from':
          from = parseTime(value) ?? from;
        case 'to':
          to = parseTime(value) ?? to;
      }
    }
    return NightLightConfig(enabled: enabled, temperature: temperature, from: from, to: to);
  }

  String format() => '# Tarsier night light: warmer colours from `from` to `to`.\n'
      'enabled=${enabled ? 1 : 0}\n'
      'temperature=${clampTemperature(temperature)}\n'
      'from=${formatTime(from)}\n'
      'to=${formatTime(to)}\n';

  /// Whether the warm period covers [minutes] after midnight.
  bool coversTime(int minutes) {
    final int t = minutes % (24 * 60);
    if (from == to) return false;
    return from < to ? t >= from && t < to : t >= from || t < to;
  }

  NightLightConfig copyWith({bool? enabled, int? temperature, int? from, int? to}) => NightLightConfig(
        enabled: enabled ?? this.enabled,
        temperature: temperature ?? this.temperature,
        from: from ?? this.from,
        to: to ?? this.to,
      );

  @override
  bool operator ==(Object other) =>
      other is NightLightConfig &&
      other.enabled == enabled &&
      other.temperature == temperature &&
      other.from == from &&
      other.to == to;

  @override
  int get hashCode => Object.hash(enabled, temperature, from, to);

  @override
  String toString() => 'NightLightConfig(${format().replaceAll('\n', ' ')})';
}

/// Loads and saves [NightLightConfig] and (re)starts the night light unit,
/// which applies the file or exits at once when night light is off.
class NightLightStore {
  /// `$XDG_CONFIG_HOME/tarsier`.
  final String configDir;
  final ProcessRunner runner;
  final String? pathEnv;

  const NightLightStore({required this.configDir, required this.runner, this.pathEnv});

  String get path => p.join(configDir, 'night-light.conf');

  /// Whether wlsunset is installed; without it night light cannot work.
  bool get available => findExecutable('wlsunset', pathEnv, runner.isExecutable) != null;

  Future<NightLightConfig> load() async {
    final File file = File(path);
    if (!file.existsSync()) return const NightLightConfig();
    return NightLightConfig.parse(await file.readAsString());
  }

  /// Writes atomically, then restarts the unit (also when turning off, so
  /// the colours return to normal at once).
  Future<void> save(NightLightConfig config) async {
    await Directory(configDir).create(recursive: true);
    final File temp = File('$path.new');
    await temp.writeAsString(config.format(), flush: true);
    await temp.rename(path);

    final String? systemctl = findExecutable('systemctl', pathEnv, runner.isExecutable);
    if (systemctl == null) throw StateError('systemctl not found');
    final List<String> args = ['--user', 'restart', nightLightUnit];
    final ProcessResult result = await runner.run(systemctl, args);
    if (result.exitCode != 0) {
      throw ProcessException(systemctl, args, result.stderr.toString().trim(), result.exitCode);
    }
  }
}
