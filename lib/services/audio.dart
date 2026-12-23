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

import 'package:dahlia_shared/dahlia_shared.dart';
import 'package:flutter/foundation.dart';
import 'package:pangolin/core/audio/wpctl_audio.dart';
import 'package:pangolin/core/util/latest_value_writer.dart';

export 'package:pangolin/core/audio/wpctl_audio.dart' show VolumeState;

class AudioServiceFactory extends ServiceFactory<AudioService> {
  const AudioServiceFactory();

  @override
  AudioService build() {
    if (kIsWeb || !Platform.isLinux) return UnavailableAudioService();
    return WpctlAudioService(WpctlAudioControl());
  }

  @override
  AudioService fallback() => UnavailableAudioService();
}

/// Volume of the default output device.
abstract class AudioService extends ListenableService {
  AudioService();

  static AudioService get current => ServiceManager.getService<AudioService>()!;

  /// Null when there is no controllable output.
  VolumeState? get volume;

  /// Re-reads the volume (e.g. when the quick settings open).
  Future<void> refresh();

  /// Optimistic: [volume] updates immediately, the write follows.
  void setVolume(double volume);
  Future<void> setMuted(bool muted);
}

class WpctlAudioService extends AudioService {
  final WpctlAudioControl _control;
  VolumeState? _volume;
  late final LatestValueWriter<double> _writer = LatestValueWriter(
    _control.setVolume,
    onError: (e, _) => logger.warning('Could not set volume', e),
  );

  WpctlAudioService(this._control);

  @override
  VolumeState? get volume => _volume;

  @override
  Future<void> start() async {
    if (!_control.available) {
      throw StateError('wpctl (WirePlumber) is not installed');
    }
    _volume = await _control.read();
  }

  @override
  void stop() {}

  @override
  Future<void> refresh() async {
    try {
      final VolumeState? read = await _control.read();
      if (read != _volume) {
        _volume = read;
        notifyListeners();
      }
    } catch (e) {
      logger.warning('Could not read volume', e);
    }
  }

  @override
  void setVolume(double volume) {
    final bool wasMuted = _volume?.muted ?? false;
    _volume = VolumeState(volume, muted: wasMuted && volume == 0);
    notifyListeners();
    _writer.submit(volume);
    // Raising the volume from a muted state unmutes, as on other desktops.
    if (wasMuted && volume > 0) unawaited(_control.setMuted(false));
  }

  @override
  Future<void> setMuted(bool muted) async {
    await _control.setMuted(muted);
    await refresh();
  }
}

class UnavailableAudioService extends AudioService {
  @override
  VolumeState? get volume => null;

  @override
  void start() {}

  @override
  void stop() {}

  @override
  Future<void> refresh() async {}

  @override
  void setVolume(double volume) {}

  @override
  Future<void> setMuted(bool muted) async {}
}
