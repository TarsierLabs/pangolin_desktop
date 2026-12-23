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

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:pangolin/core/process/process_runner.dart';
import 'package:path/path.dart' as p;

/// Display configuration through `wlr-randr`, a client of the compositor's
/// `wlr-output-management-unstable-v1` protocol (labwc implements it).
/// Arguments are built from validated values and passed as an argv list,
/// never through a shell.

const List<String> outputTransforms = [
  'normal',
  '90',
  '180',
  '270',
  'flipped',
  'flipped-90',
  'flipped-180',
  'flipped-270',
];

const List<double> outputScales = [1.0, 1.25, 1.5, 1.75, 2.0, 2.5, 3.0];

@immutable
class OutputMode {
  final int width;
  final int height;

  /// Hz.
  final double refresh;
  final bool preferred;

  const OutputMode(this.width, this.height, this.refresh, {this.preferred = false});

  /// `1920x1080@60.000Hz`, the form `wlr-randr --mode` takes.
  String get argument => '${width}x$height@${refresh.toStringAsFixed(3)}Hz';

  String get label => '$width × $height, ${refresh.toStringAsFixed(refresh.truncateToDouble() == refresh ? 0 : 2)} Hz';

  bool sameAs(OutputMode other) =>
      width == other.width && height == other.height && (refresh * 100).round() == (other.refresh * 100).round();

  @override
  bool operator ==(Object other) => other is OutputMode && sameAs(other);

  @override
  int get hashCode => Object.hash(width, height, (refresh * 100).round());
}

/// The configurable state of one output.
@immutable
class OutputConfig {
  final bool enabled;
  final OutputMode? mode;
  final int x;
  final int y;
  final String transform;
  final double scale;

  const OutputConfig({
    required this.enabled,
    this.mode,
    this.x = 0,
    this.y = 0,
    this.transform = 'normal',
    this.scale = 1.0,
  });

  OutputConfig copyWith({
    bool? enabled,
    OutputMode? mode,
    int? x,
    int? y,
    String? transform,
    double? scale,
  }) =>
      OutputConfig(
        enabled: enabled ?? this.enabled,
        mode: mode ?? this.mode,
        x: x ?? this.x,
        y: y ?? this.y,
        transform: transform ?? this.transform,
        scale: scale ?? this.scale,
      );

  bool get rotated => transform.endsWith('90') || transform.endsWith('270');

  /// Size in the compositor's layout (logical pixels).
  (int, int) get logicalSize {
    final OutputMode? m = mode;
    if (m == null) return (0, 0);
    final int w = rotated ? m.height : m.width;
    final int h = rotated ? m.width : m.height;
    return ((w / scale).round(), (h / scale).round());
  }

  @override
  bool operator ==(Object other) =>
      other is OutputConfig &&
      other.enabled == enabled &&
      other.mode == mode &&
      other.x == x &&
      other.y == y &&
      other.transform == transform &&
      other.scale == scale;

  @override
  int get hashCode => Object.hash(enabled, mode, x, y, transform, scale);
}

@immutable
class OutputInfo {
  /// Connector, e.g. `eDP-1`, `HDMI-A-1`.
  final String name;
  final String description;
  final String make;
  final String model;
  final List<OutputMode> modes;
  final OutputConfig config;

  const OutputInfo({
    required this.name,
    this.description = '',
    this.make = '',
    this.model = '',
    this.modes = const [],
    required this.config,
  });

  bool get builtIn => RegExp(r'^(eDP|LVDS|DSI)-').hasMatch(name);

  String get displayName {
    if (builtIn) return 'Built-in display';
    final String m = [make, model].where((e) => e.isNotEmpty && e != 'Unknown' && e != '(null)').join(' ');
    return m.isEmpty ? name : m;
  }

  /// [description] without wlroots' `(null)` placeholders for a missing
  /// make or model; empty when nothing but the connector name is left.
  String get detail {
    final String d = description.replaceAll('(null)', '').replaceAll(RegExp(r'\s+'), ' ').trim();
    return d == name || d == '($name)' ? '' : d;
  }

  OutputInfo withConfig(OutputConfig c) => OutputInfo(
        name: name,
        description: description,
        make: make,
        model: model,
        modes: modes,
        config: c,
      );
}

bool isValidOutputName(String name) => RegExp(r'^[A-Za-z0-9_.\-]{1,64}$').hasMatch(name);

/// `wlr-randr --json` (wlr-randr ≥ 0.4). Fields of the wrong type are
/// treated as missing: a mode without a usable size or refresh is skipped,
/// other fields fall back to their defaults.
List<OutputInfo> parseWlrRandrJson(String text) {
  final Object? decoded = jsonDecode(text);
  if (decoded is! List) throw const FormatException('expected a JSON list');
  String? str(Object? v) => v is String ? v : null;
  int? integer(Object? v) => v is num && v.isFinite ? v.toInt() : null;
  double? real(Object? v) => v is num && v.isFinite ? v.toDouble() : null;
  final List<OutputInfo> outputs = [];
  for (final Object? o in decoded) {
    if (o is! Map) continue;
    final String? name = str(o['name']);
    if (name == null || !isValidOutputName(name)) continue;
    final List<OutputMode> modes = [];
    OutputMode? current;
    final Object? rawModes = o['modes'];
    for (final Object? m in rawModes is List ? rawModes : const []) {
      if (m is! Map) continue;
      final int? width = integer(m['width']), height = integer(m['height']);
      final double? refresh = real(m['refresh']);
      if (width == null || height == null || refresh == null || width <= 0 || height <= 0) continue;
      final OutputMode mode = OutputMode(width, height, refresh, preferred: m['preferred'] == true);
      modes.add(mode);
      if (m['current'] == true) current = mode;
    }
    final Object? rawPos = o['position'];
    final Map pos = rawPos is Map ? rawPos : const {};
    final double? scale = real(o['scale']);
    outputs.add(OutputInfo(
      name: name,
      description: str(o['description']) ?? '',
      make: str(o['make']) ?? '',
      model: str(o['model']) ?? '',
      modes: modes,
      config: OutputConfig(
        enabled: o['enabled'] == true,
        mode: current,
        x: integer(pos['x']) ?? 0,
        y: integer(pos['y']) ?? 0,
        transform: outputTransforms.contains(o['transform']) ? o['transform'] as String : 'normal',
        scale: scale != null && scale > 0 ? scale : 1.0,
      ),
    ));
  }
  return outputs;
}

/// The human-readable output of plain `wlr-randr` (older versions have no
/// `--json`).
List<OutputInfo> parseWlrRandrText(String text) {
  final List<OutputInfo> outputs = [];
  String? name;
  String description = '', make = '', model = '';
  List<OutputMode> modes = [];
  OutputMode? current;
  bool enabled = false;
  int x = 0, y = 0;
  String transform = 'normal';
  double scale = 1.0;
  bool inModes = false;

  void flush() {
    if (name != null && isValidOutputName(name)) {
      outputs.add(OutputInfo(
        name: name,
        description: description,
        make: make,
        model: model,
        modes: modes,
        config: OutputConfig(
          enabled: enabled,
          mode: current,
          x: x,
          y: y,
          transform: transform,
          scale: scale,
        ),
      ));
    }
  }

  final RegExp header = RegExp(r'^(\S+)(?:\s+"(.*)")?\s*$');
  final RegExp modeLine = RegExp(r'^\s+(\d+)x(\d+) px, ([\d.]+) Hz(?: \((.*)\))?');
  for (final String raw in text.split('\n')) {
    final String line = raw.replaceAll('\r', '');
    if (line.trim().isEmpty) continue;
    if (!line.startsWith(' ')) {
      flush();
      final RegExpMatch? m = header.firstMatch(line);
      name = m?.group(1);
      description = m?.group(2) ?? '';
      make = model = '';
      modes = [];
      current = null;
      enabled = false;
      x = y = 0;
      transform = 'normal';
      scale = 1.0;
      inModes = false;
      continue;
    }
    final RegExpMatch? mm = modeLine.firstMatch(line);
    if (inModes && mm != null) {
      final String flags = mm.group(4) ?? '';
      final OutputMode mode = OutputMode(
        int.parse(mm.group(1)!),
        int.parse(mm.group(2)!),
        double.parse(mm.group(3)!),
        preferred: flags.contains('preferred'),
      );
      modes.add(mode);
      if (flags.contains('current')) current = mode;
      continue;
    }
    final String t = line.trim();
    final int colon = t.indexOf(':');
    if (colon < 0) continue;
    final String key = t.substring(0, colon);
    final String value = t.substring(colon + 1).trim();
    inModes = key == 'Modes';
    switch (key) {
      case 'Make':
        make = value;
      case 'Model':
        model = value;
      case 'Enabled':
        enabled = value == 'yes';
      case 'Position':
        final List<String> xy = value.split(',');
        if (xy.length == 2) {
          x = int.tryParse(xy[0]) ?? 0;
          y = int.tryParse(xy[1]) ?? 0;
        }
      case 'Transform':
        if (outputTransforms.contains(value)) transform = value;
      case 'Scale':
        scale = double.tryParse(value) ?? 1.0;
    }
  }
  flush();
  return outputs;
}

/// Places enabled outputs left to right in list order, tops aligned, so
/// there are no gaps or overlaps (which the compositor would accept but
/// which make the pointer jump).
List<OutputInfo> layoutLeftToRight(List<OutputInfo> outputs) {
  int x = 0;
  return [
    for (final OutputInfo o in outputs)
      if (!o.config.enabled)
        o
      else
        () {
          final OutputInfo placed = o.withConfig(o.config.copyWith(x: x, y: 0));
          x += o.config.logicalSize.$1;
          return placed;
        }(),
  ];
}

/// Orders outputs by their current position (left to right, then top).
List<OutputInfo> sortByPosition(List<OutputInfo> outputs) => [...outputs]..sort((a, b) {
    if (a.config.enabled != b.config.enabled) return a.config.enabled ? -1 : 1;
    final int byX = a.config.x.compareTo(b.config.x);
    return byX != 0 ? byX : a.config.y.compareTo(b.config.y);
  });

String _scale(double s) => s.toStringAsFixed(3);

/// `wlr-randr` arguments that apply [outputs] in one request. Throws
/// [ArgumentError] on invalid values or when every output would be off.
List<String> wlrRandrArguments(List<OutputInfo> outputs) {
  if (!outputs.any((o) => o.config.enabled)) {
    throw ArgumentError('at least one display must stay on');
  }
  final List<String> args = [];
  for (final OutputInfo o in outputs) {
    if (!isValidOutputName(o.name)) throw ArgumentError.value(o.name, 'name');
    final OutputConfig c = o.config;
    args.addAll(['--output', o.name]);
    if (!c.enabled) {
      args.add('--off');
      continue;
    }
    if (!outputTransforms.contains(c.transform)) {
      throw ArgumentError.value(c.transform, 'transform');
    }
    if (c.scale < 0.5 || c.scale > 4) throw ArgumentError.value(c.scale, 'scale');
    args.add('--on');
    if (c.mode != null) args.addAll(['--mode', c.mode!.argument]);
    args.addAll([
      '--pos',
      '${c.x},${c.y}',
      '--transform',
      c.transform,
      '--scale',
      _scale(c.scale),
    ]);
  }
  return args;
}

/// `outputs.conf`: one line per output, read at session start by
/// `system/libexec/tarsier-outputs` (which validates every field the same
/// way; it is parsed, never sourced):
/// `output NAME on|off [mode WxH@R] pos X,Y transform T scale S`
String formatOutputsConf(List<OutputInfo> outputs) {
  final StringBuffer out = StringBuffer(
    '# Tarsier display settings, written by Settings. Applied at login by\n'
    '# /usr/lib/tarsier/tarsier-outputs.\n',
  );
  for (final OutputInfo o in outputs) {
    final OutputConfig c = o.config;
    if (!c.enabled) {
      out.writeln('output ${o.name} off');
      continue;
    }
    out.write('output ${o.name} on');
    if (c.mode != null) {
      out.write(' mode ${c.mode!.width}x${c.mode!.height}@${c.mode!.refresh.toStringAsFixed(3)}');
    }
    out.writeln(' pos ${c.x},${c.y} transform ${c.transform} scale ${_scale(c.scale)}');
  }
  return out.toString();
}

/// Reads outputs from and applies them to the compositor.
class OutputManager {
  final ProcessRunner runner;
  final String? pathEnv;

  /// `$XDG_CONFIG_HOME/tarsier`.
  final String configDir;

  const OutputManager({
    required this.runner,
    required this.configDir,
    this.pathEnv,
  });

  String get confPath => p.join(configDir, 'outputs.conf');

  String? get _wlrRandr => findExecutable('wlr-randr', pathEnv, runner.isExecutable);

  bool get available => _wlrRandr != null;

  Future<List<OutputInfo>> read() async {
    final String? exe = _wlrRandr;
    if (exe == null) throw StateError('wlr-randr is not installed');
    final ProcessResult json = await runner.run(exe, ['--json']);
    if (json.exitCode == 0) {
      try {
        return sortByPosition(parseWlrRandrJson(json.stdout.toString()));
      } on FormatException {
        // Fall through to the text format.
      }
    }
    final ProcessResult plain = await runner.run(exe, const []);
    if (plain.exitCode != 0) {
      throw ProcessException(exe, const [], plain.stderr.toString().trim(), plain.exitCode);
    }
    return sortByPosition(parseWlrRandrText(plain.stdout.toString()));
  }

  /// Applies [outputs] now (not saved).
  Future<void> apply(List<OutputInfo> outputs) async {
    final String? exe = _wlrRandr;
    if (exe == null) throw StateError('wlr-randr is not installed');
    final List<String> args = wlrRandrArguments(outputs);
    final ProcessResult r = await runner.run(exe, args);
    if (r.exitCode != 0) {
      throw ProcessException(exe, args, r.stderr.toString().trim(), r.exitCode);
    }
  }

  /// Saves [outputs] for the next login (atomic write).
  Future<void> save(List<OutputInfo> outputs) async {
    await Directory(configDir).create(recursive: true);
    final File temp = File('$confPath.new');
    await temp.writeAsString(formatOutputsConf(outputs), flush: true);
    await temp.rename(confPath);
  }
}
