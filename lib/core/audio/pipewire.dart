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
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:pangolin/core/process/process_runner.dart';

/// What a PipeWire audio node is, from its `media.class`.
enum AudioNodeKind {
  /// `Audio/Sink`: speakers, headphones, HDMI.
  output,

  /// `Audio/Source`: microphones, line in.
  input,

  /// `Stream/Output/Audio`: an application playing sound.
  playback,

  /// `Stream/Input/Audio`: an application recording.
  recording;

  static AudioNodeKind? fromMediaClass(Object? mediaClass) => switch (mediaClass) {
        'Audio/Sink' => output,
        'Audio/Source' => input,
        'Stream/Output/Audio' => playback,
        'Stream/Input/Audio' => recording,
        _ => null,
      };
}

@immutable
class AudioNode {
  final int id;
  final AudioNodeKind kind;

  /// `node.name`; the default device is stored by name.
  final String name;

  /// What to show: the device description or the application's name.
  final String label;

  /// For streams, what is playing (`media.name`), if anything useful.
  final String? detail;

  /// For streams, the application's icon name, if it set one.
  final String? iconName;

  /// 0.0–1.0 on wpctl's (cubic) scale; above 1.0 is amplification.
  final double volume;
  final bool muted;
  final bool isDefault;

  const AudioNode({
    required this.id,
    required this.kind,
    required this.name,
    required this.label,
    this.detail,
    this.iconName,
    this.volume = 1.0,
    this.muted = false,
    this.isDefault = false,
  });

  bool get isStream => kind == AudioNodeKind.playback || kind == AudioNodeKind.recording;

  @override
  bool operator ==(Object other) =>
      other is AudioNode &&
      other.id == id &&
      other.kind == kind &&
      other.name == name &&
      other.label == label &&
      other.detail == detail &&
      other.iconName == iconName &&
      other.volume == volume &&
      other.muted == muted &&
      other.isDefault == isDefault;

  @override
  int get hashCode => Object.hash(id, kind, name, label, detail, iconName, volume, muted, isDefault);

  @override
  String toString() => 'AudioNode($id ${kind.name} "$label" $volume${muted ? ' muted' : ''}${isDefault ? ' default' : ''})';
}

@immutable
class AudioProfile {
  final int index;
  final String description;
  final bool available;

  const AudioProfile(this.index, this.description, {this.available = true});

  @override
  bool operator ==(Object other) =>
      other is AudioProfile && other.index == index && other.description == description && other.available == available;

  @override
  int get hashCode => Object.hash(index, description, available);
}

/// A sound card (`Audio/Device`) and its profiles (e.g. "Analog Stereo
/// Duplex", "Digital Stereo (HDMI) Output", "Off").
@immutable
class AudioCard {
  final int id;
  final String label;
  final List<AudioProfile> profiles;
  final int? activeProfile;

  const AudioCard({required this.id, required this.label, this.profiles = const [], this.activeProfile});

  @override
  bool operator ==(Object other) =>
      other is AudioCard &&
      other.id == id &&
      other.label == label &&
      listEquals(other.profiles, profiles) &&
      other.activeProfile == activeProfile;

  @override
  int get hashCode => Object.hash(id, label, Object.hashAll(profiles), activeProfile);
}

@immutable
class AudioGraph {
  final List<AudioNode> nodes;
  final List<AudioCard> cards;

  const AudioGraph({this.nodes = const [], this.cards = const []});

  static const AudioGraph empty = AudioGraph();

  Iterable<AudioNode> ofKind(AudioNodeKind kind) => nodes.where((n) => n.kind == kind);
  List<AudioNode> get outputs => ofKind(AudioNodeKind.output).toList();
  List<AudioNode> get inputs => ofKind(AudioNodeKind.input).toList();
  List<AudioNode> get playback => ofKind(AudioNodeKind.playback).toList();
  List<AudioNode> get recording => ofKind(AudioNodeKind.recording).toList();

  AudioNode? defaultOf(AudioNodeKind kind) {
    final List<AudioNode> list = ofKind(kind).toList();
    for (final AudioNode n in list) {
      if (n.isDefault) return n;
    }
    // No default stored yet: WirePlumber then uses the first device.
    return list.isEmpty ? null : list.first;
  }

  @override
  bool operator ==(Object other) =>
      other is AudioGraph && listEquals(other.nodes, nodes) && listEquals(other.cards, cards);

  @override
  int get hashCode => Object.hash(Object.hashAll(nodes), Object.hashAll(cards));
}

/// Parses `pw-dump` output (a JSON array of PipeWire objects) into the
/// audio devices, application streams and sound cards. Objects of other
/// types, or with fields of the wrong type, are skipped.
AudioGraph parsePwDump(String text) {
  final Object? decoded = jsonDecode(text);
  if (decoded is! List) throw const FormatException('expected a JSON array');

  String? str(Object? v) => v is String && v.isNotEmpty ? v : null;

  // The default sink and source names (metadata "default").
  String? defaultSink;
  String? defaultSource;
  for (final Object? o in decoded) {
    if (o is! Map || o['type'] != 'PipeWire:Interface:Metadata') continue;
    final Object? props = o['props'];
    if (props is! Map || props['metadata.name'] != 'default') continue;
    final Object? entries = o['metadata'];
    for (final Object? e in entries is List ? entries : const []) {
      if (e is! Map) continue;
      final Object? value = e['value'];
      final String? name = value is Map ? str(value['name']) : null;
      if (e['key'] == 'default.audio.sink') defaultSink = name;
      if (e['key'] == 'default.audio.source') defaultSource = name;
    }
  }

  // A card's active routes, by card id and route device: for device nodes
  // the route holds the real volume and mute (what wpctl reads and sets);
  // the node's own Props do not follow a route's mute.
  final Map<(int, int), ({double? volume, bool? muted})> routes = {};
  for (final Object? o in decoded) {
    if (o is! Map || o['type'] != 'PipeWire:Interface:Device' || o['id'] is! int) continue;
    final Object? info = o['info'];
    final Object? params = info is Map ? info['params'] : null;
    final Object? route = params is Map ? params['Route'] : null;
    for (final Object? r in route is List ? route : const []) {
      if (r is! Map || r['device'] is! int) continue;
      final Object? props = r['props'];
      if (props is! Map) continue;
      routes[(o['id'] as int, r['device'] as int)] = (
        volume: _cubicVolume(props['channelVolumes']),
        muted: props['mute'] is bool ? props['mute'] as bool : null,
      );
    }
  }

  final List<AudioNode> nodes = [];
  final List<AudioCard> cards = [];
  for (final Object? o in decoded) {
    if (o is! Map) continue;
    final Object? id = o['id'];
    final Object? info = o['info'];
    if (id is! int || info is! Map) continue;
    final Object? rawProps = info['props'];
    final Map props = rawProps is Map ? rawProps : const {};
    final Object? rawParams = info['params'];
    final Map params = rawParams is Map ? rawParams : const {};

    if (o['type'] == 'PipeWire:Interface:Device' && props['media.class'] == 'Audio/Device') {
      final List<AudioProfile> profiles = [];
      final Object? enumProfile = params['EnumProfile'];
      for (final Object? p in enumProfile is List ? enumProfile : const []) {
        if (p is! Map || p['index'] is! int) continue;
        profiles.add(AudioProfile(
          p['index'] as int,
          str(p['description']) ?? str(p['name']) ?? 'Profile ${p['index']}',
          available: p['available'] != 'no',
        ));
      }
      final Object? active = params['Profile'];
      final Object? first = active is List && active.isNotEmpty ? active.first : null;
      cards.add(AudioCard(
        id: id,
        label: str(props['device.description']) ?? str(props['device.nick']) ?? str(props['device.name']) ?? 'Sound card $id',
        profiles: profiles,
        activeProfile: first is Map && first['index'] is int ? first['index'] as int : null,
      ));
      continue;
    }

    if (o['type'] != 'PipeWire:Interface:Node') continue;
    final AudioNodeKind? kind = AudioNodeKind.fromMediaClass(props['media.class']);
    if (kind == null) continue;
    final String name = str(props['node.name']) ?? '$id';

    double volume = 1.0;
    bool muted = false;
    final Object? propsParam = params['Props'];
    for (final Object? p in propsParam is List ? propsParam : const []) {
      if (p is! Map) continue;
      final Object? channels = p['channelVolumes'];
      volume = _cubicVolume(channels) ?? volume;
      if (p['mute'] is bool) muted = p['mute'] as bool;
      if (channels is List) break;
    }
    final Object? card = props['device.id'];
    final Object? routeDevice = props['card.profile.device'];
    if (card is int && routeDevice is int) {
      final ({double? volume, bool? muted})? r = routes[(card, routeDevice)];
      volume = r?.volume ?? volume;
      muted = r?.muted ?? muted;
    }

    final bool stream = kind == AudioNodeKind.playback || kind == AudioNodeKind.recording;
    final String? app = str(props['application.name']);
    final String? media = str(props['media.name']);
    final String label = stream
        ? app ?? str(props['node.description']) ?? media ?? name
        : str(props['node.description']) ?? str(props['node.nick']) ?? name;
    nodes.add(AudioNode(
      id: id,
      kind: kind,
      name: name,
      label: label,
      detail: stream && media != null && media != label ? media : null,
      iconName: stream ? str(props['application.icon-name']) : null,
      volume: volume,
      muted: muted,
      isDefault: (kind == AudioNodeKind.output && name == defaultSink) ||
          (kind == AudioNodeKind.input && name == defaultSource),
    ));
  }
  return AudioGraph(nodes: nodes, cards: cards);
}

/// wpctl shows and sets the cube root of the (largest) linear channel
/// volume; null if [channels] is not a list of non-negative numbers.
double? _cubicVolume(Object? channels) {
  if (channels is! List || channels.isEmpty || !channels.every((c) => c is num && c.isFinite && c >= 0)) {
    return null;
  }
  final double linear = channels.cast<num>().map((c) => c.toDouble()).reduce(math.max);
  return double.parse(math.pow(linear, 1 / 3).toStringAsFixed(2));
}

/// The PipeWire graph through `pw-dump` (read) and WirePlumber's `wpctl`
/// (change). Both run without a shell with fixed arguments; ids are
/// integers from the graph, never user text.
class PipeWireAudio {
  final ProcessRunner _runner;
  final String? _pwDump;
  final String? _wpctl;

  PipeWireAudio({ProcessRunner runner = const SystemProcessRunner(), String? pathEnv})
      : _runner = runner,
        _pwDump = findExecutable('pw-dump', pathEnv, runner.isExecutable),
        _wpctl = findExecutable('wpctl', pathEnv, runner.isExecutable);

  bool get available => _pwDump != null && _wpctl != null;

  Future<AudioGraph> read() async {
    final String? pwDump = _pwDump;
    if (pwDump == null) throw StateError('pw-dump is not installed (pipewire-bin)');
    final ProcessResult result = await _runner.run(pwDump, const []);
    if (result.exitCode != 0) {
      throw ProcessException(pwDump, const [], result.stderr.toString().trim(), result.exitCode);
    }
    return parsePwDump(result.stdout.toString());
  }

  Future<void> setDefault(int nodeId) => _wpctlRun(['set-default', '$nodeId']);

  Future<void> setVolume(int nodeId, double volume) =>
      _wpctlRun(['set-volume', '-l', '1.0', '$nodeId', volume.clamp(0.0, 1.0).toStringAsFixed(2)]);

  Future<void> setMuted(int nodeId, bool muted) => _wpctlRun(['set-mute', '$nodeId', if (muted) '1' else '0']);

  Future<void> setProfile(int cardId, int profileIndex) => _wpctlRun(['set-profile', '$cardId', '$profileIndex']);

  Future<void> _wpctlRun(List<String> args) async {
    final String? wpctl = _wpctl;
    if (wpctl == null) throw StateError('wpctl is not installed (wireplumber)');
    final ProcessResult result = await _runner.run(wpctl, args);
    if (result.exitCode != 0) {
      throw ProcessException(wpctl, args, result.stderr.toString().trim(), result.exitCode);
    }
  }
}
