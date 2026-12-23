import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pangolin/core/audio/wpctl_audio.dart';

import '../fakes/fake_runner.dart';

const Map<String, String> env = {'PATH': '/usr/local/bin:/usr/bin'};

void main() {
  group('parseWpctlVolume', () {
    test('plain and muted output', () {
      expect(parseWpctlVolume('Volume: 0.40\n'), const VolumeState(0.40, muted: false));
      expect(parseWpctlVolume('Volume: 1.00 [MUTED]\n'), const VolumeState(1.0, muted: true));
      expect(parseWpctlVolume('Volume: 1.25'), const VolumeState(1.25, muted: false));
    });

    test('unrecognised output', () {
      expect(parseWpctlVolume(''), isNull);
      expect(parseWpctlVolume('Translate ID error'), isNull);
    });
  });

  test('unavailable when wpctl is not on PATH', () async {
    final control = WpctlAudioControl(runner: FakeRunner(executables: {}), environment: env);
    expect(control.available, isFalse);
    expect(await control.read(), isNull);
    expect(control.setVolume(0.5), throwsStateError);
  });

  test('reads and writes the default sink with fixed argv', () async {
    final runner = FakeRunner(respond: (_) => ProcessResult(1, 0, 'Volume: 0.55\n', ''));
    final control = WpctlAudioControl(runner: runner, environment: env);

    expect(await control.read(), const VolumeState(0.55, muted: false));
    await control.setVolume(1.7);
    await control.setMuted(true);

    expect(runner.calls, [
      ['/usr/bin/wpctl', 'get-volume', '@DEFAULT_AUDIO_SINK@'],
      ['/usr/bin/wpctl', 'set-volume', '-l', '1.0', '@DEFAULT_AUDIO_SINK@', '1.00'],
      ['/usr/bin/wpctl', 'set-mute', '@DEFAULT_AUDIO_SINK@', '1'],
    ]);
  });

  test('nonzero exit becomes a ProcessException', () {
    final runner = FakeRunner(respond: (_) => ProcessResult(1, 1, '', 'no sink'));
    final control = WpctlAudioControl(runner: runner, environment: env);
    expect(control.setMuted(false), throwsA(isA<ProcessException>()));
  });
}
