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

import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';
import 'package:pangolin/core/audio/pipewire.dart';
import 'package:pangolin/core/util/latest_value_writer.dart';

final Logger _log = Logger('Sound');

/// The Sound page's state: the PipeWire graph, re-read every [interval]
/// while the page is open (devices come and go, applications start and
/// stop playing), and the changes made on the page.
class SoundController extends ChangeNotifier {
  final PipeWireAudio audio;
  final Duration interval;

  AudioGraph? _graph;
  Object? _error;
  Timer? _timer;
  bool _disposed = false;
  bool _reading = false;

  /// Slider values not yet confirmed by a read, by node id.
  final Map<int, double> _pendingVolume = {};
  final Map<int, LatestValueWriter<double>> _writers = {};

  SoundController(this.audio, {this.interval = const Duration(seconds: 2)});

  /// Null until the first read finishes.
  AudioGraph? get graph => _graph;

  /// The last read's error, if it failed.
  Object? get error => _error;

  void start() {
    unawaited(refresh());
    _timer ??= Timer.periodic(interval, (_) => refresh());
  }

  Future<void> refresh() async {
    if (_reading || _disposed) return;
    _reading = true;
    // A value counts as written once its writer was idle when a read began;
    // until then the slider keeps showing it.
    final Set<int> settled = {
      for (final int id in _pendingVolume.keys)
        if (!(_writers[id]?.busy ?? false)) id,
    };
    try {
      final AudioGraph read = await audio.read();
      if (_disposed) return;
      _pendingVolume.removeWhere((id, _) => settled.contains(id) && !(_writers[id]?.busy ?? false));
      final AudioGraph shown = _withPending(read);
      if (shown != _graph || _error != null) {
        _graph = shown;
        _error = null;
        notifyListeners();
      }
    } catch (e) {
      if (_disposed) return;
      _log.warning('Could not read the PipeWire graph', e);
      _error = e;
      notifyListeners();
    } finally {
      _reading = false;
    }
  }

  AudioGraph _withPending(AudioGraph g) {
    if (_pendingVolume.isEmpty) return g;
    return AudioGraph(
      cards: g.cards,
      nodes: [
        for (final AudioNode n in g.nodes)
          if (_pendingVolume.containsKey(n.id)) _copy(n, volume: _pendingVolume[n.id]) else n,
      ],
    );
  }

  static AudioNode _copy(AudioNode n, {double? volume, bool? muted, bool? isDefault}) => AudioNode(
        id: n.id,
        kind: n.kind,
        name: n.name,
        label: n.label,
        detail: n.detail,
        iconName: n.iconName,
        volume: volume ?? n.volume,
        muted: muted ?? n.muted,
        isDefault: isDefault ?? n.isDefault,
      );

  void _update(AudioNode Function(AudioNode n) change) {
    final AudioGraph? g = _graph;
    if (g == null) return;
    _graph = AudioGraph(cards: g.cards, nodes: g.nodes.map(change).toList());
    notifyListeners();
  }

  /// Optimistic; the latest value is written, intermediate ones dropped.
  void setVolume(AudioNode node, double volume) {
    _pendingVolume[node.id] = volume;
    _update((n) => n.id == node.id ? _copy(n, volume: volume) : n);
    _writers
        .putIfAbsent(
          node.id,
          () => LatestValueWriter<double>(
            (v) => audio.setVolume(node.id, v),
            onError: (e, _) => _log.warning('Could not set the volume of ${node.label}', e),
          ),
        )
        .submit(volume);
  }

  Future<void> setMuted(AudioNode node, bool muted) async {
    await audio.setMuted(node.id, muted);
    _update((n) => n.id == node.id ? _copy(n, muted: muted) : n);
    unawaited(refresh());
  }

  Future<void> setDefault(AudioNode node) async {
    await audio.setDefault(node.id);
    _update((n) => n.kind == node.kind ? _copy(n, isDefault: n.id == node.id) : n);
    unawaited(refresh());
  }

  Future<void> setProfile(AudioCard card, int profileIndex) async {
    await audio.setProfile(card.id, profileIndex);
    // Devices appear and disappear with the profile; read it back.
    await refresh();
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    super.dispose();
  }
}
