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

class VolumeState {
  /// 0.0–1.0 (values above 1.0 are amplification and are capped by the UI).
  final double volume;
  final bool muted;

  const VolumeState(this.volume, {required this.muted});

  @override
  bool operator ==(Object other) =>
      other is VolumeState && other.volume == volume && other.muted == muted;

  @override
  int get hashCode => Object.hash(volume, muted);

  @override
  String toString() => 'VolumeState($volume${muted ? ', muted' : ''})';
}

/// Parses `wpctl get-volume` output, e.g. `Volume: 0.40` or
/// `Volume: 0.40 [MUTED]`. Returns null if the format is not recognised.
VolumeState? parseWpctlVolume(String output) {
  final RegExpMatch? match =
      RegExp(r'Volume:\s*([0-9]+(?:\.[0-9]+)?)(\s*\[MUTED\])?').firstMatch(output);
  if (match == null) return null;
  return VolumeState(double.parse(match.group(1)!), muted: match.group(2) != null);
}

/// Default-output volume through WirePlumber's `wpctl` (PipeWire).
///
/// `wpctl` is the supported CLI of the session manager; it is run without a
/// shell with fixed arguments. There is no change subscription in this
/// first version: callers re-[read] when the volume UI is opened.
class WpctlAudioControl {
  static const String _sink = '@DEFAULT_AUDIO_SINK@';

  final ProcessRunner _runner;
  final String? _wpctl;

  WpctlAudioControl({
    ProcessRunner runner = const SystemProcessRunner(),
    Map<String, String>? environment,
  })  : _runner = runner,
        _wpctl = findExecutable(
          'wpctl',
          (environment ?? Platform.environment)['PATH'],
          runner.isExecutable,
        );

  bool get available => _wpctl != null;

  Future<VolumeState?> read() async {
    final String? wpctl = _wpctl;
    if (wpctl == null) return null;
    final ProcessResult result = await _runner.run(wpctl, ['get-volume', _sink]);
    if (result.exitCode != 0) return null;
    return parseWpctlVolume(result.stdout.toString());
  }

  Future<void> setVolume(double volume) => _run([
        'set-volume',
        '-l',
        '1.0',
        _sink,
        volume.clamp(0.0, 1.0).toStringAsFixed(2),
      ]);

  Future<void> setMuted(bool muted) =>
      _run(['set-mute', _sink, muted ? '1' : '0']);

  Future<void> _run(List<String> args) async {
    final String? wpctl = _wpctl;
    if (wpctl == null) throw StateError('wpctl is not installed');
    final ProcessResult result = await _runner.run(wpctl, args);
    if (result.exitCode != 0) {
      throw ProcessException(wpctl, args, result.stderr.toString().trim(), result.exitCode);
    }
  }
}
