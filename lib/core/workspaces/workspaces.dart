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
import 'package:flutter/services.dart';

/// One of the compositor's workspaces (virtual desktops), as
/// ext-workspace-v1 describes it.
@immutable
class Workspace {
  /// Stable while the workspace exists; assigned by linux/workspaces.cc.
  final int id;
  final String name;
  final bool active;
  final bool urgent;

  /// The compositor asks clients not to show it.
  final bool hidden;
  final bool canActivate;

  /// Position in the compositor's grid (labwc: one row, so `[index]`).
  final List<int> coordinates;

  const Workspace({
    required this.id,
    required this.name,
    this.active = false,
    this.urgent = false,
    this.hidden = false,
    this.canActivate = true,
    this.coordinates = const [],
  });

  /// From the map linux/workspaces.cc sends; null if it is malformed.
  static Workspace? fromWire(Object? value) {
    if (value is! Map) return null;
    final Object? id = value['id'];
    if (id is! int) return null;
    final Object? name = value['name'];
    final Object? coordinates = value['coordinates'];
    bool flag(String key, {bool fallback = false}) {
      final Object? v = value[key];
      return v is bool ? v : fallback;
    }

    return Workspace(
      id: id,
      name: name is String ? name : '',
      active: flag('active'),
      urgent: flag('urgent'),
      hidden: flag('hidden'),
      canActivate: flag('canActivate', fallback: true),
      coordinates: coordinates is List ? coordinates.whereType<int>().toList() : const [],
    );
  }

  @override
  bool operator ==(Object other) =>
      other is Workspace &&
      other.id == id &&
      other.name == name &&
      other.active == active &&
      other.urgent == urgent &&
      other.hidden == hidden &&
      other.canActivate == canActivate &&
      listEquals(other.coordinates, coordinates);

  @override
  int get hashCode => Object.hash(id, name, active, urgent, hidden, canActivate, Object.hashAll(coordinates));

  @override
  String toString() => 'Workspace($id, $name${active ? ', active' : ''})';
}

/// The workspaces to show, in the compositor's order: hidden ones dropped,
/// sorted by their coordinates (announcement order breaks ties, as the
/// list arrives in it).
List<Workspace> visibleWorkspaces(Iterable<Workspace> all) {
  final List<(int, Workspace)> indexed = [
    for (final (int i, Workspace w) in all.indexed)
      if (!w.hidden) (i, w),
  ];
  int compareCoordinates(List<int> a, List<int> b) {
    for (int i = 0; i < a.length && i < b.length; i++) {
      final int c = a[i].compareTo(b[i]);
      if (c != 0) return c;
    }
    return a.length.compareTo(b.length);
  }

  indexed.sort((x, y) {
    final int c = compareCoordinates(x.$2.coordinates, y.$2.coordinates);
    return c != 0 ? c : x.$1.compareTo(y.$1);
  });
  return [for (final (_, Workspace w) in indexed) w];
}

/// The workspace [offset] steps from the active one in [workspaces]
/// (wrapping), or null when there is nothing to switch to.
Workspace? neighbourWorkspace(List<Workspace> workspaces, int offset) {
  if (workspaces.length < 2) return null;
  final int current = workspaces.indexWhere((w) => w.active);
  if (current < 0) return null;
  final int n = workspaces.length;
  return workspaces[((current + offset) % n + n) % n];
}

/// Access to the compositor's workspaces (linux/workspaces.cc).
abstract class WorkspaceChannel {
  /// Starts receiving [updates]. False if the compositor has no
  /// ext-workspace-v1 or the runner lacks support.
  Future<bool> start();

  /// The full list after each change; empty when the compositor stops
  /// sending workspace information.
  Stream<List<Workspace>> get updates;

  Future<void> activate(int id);
}

class MethodChannelWorkspaces implements WorkspaceChannel {
  final MethodChannel _channel;
  final StreamController<List<Workspace>> _updates = StreamController<List<Workspace>>.broadcast();

  MethodChannelWorkspaces([this._channel = const MethodChannel('io.tarsier/workspaces')]);

  @override
  Stream<List<Workspace>> get updates => _updates.stream;

  @override
  Future<bool> start() async {
    // The handler must be in place first: the initial list follows the bind.
    _channel.setMethodCallHandler(_onCall);
    try {
      return await _channel.invokeMethod<bool>('start') ?? false;
    } on MissingPluginException {
      _channel.setMethodCallHandler(null);
      return false;
    }
  }

  Future<void> _onCall(MethodCall call) async {
    switch (call.method) {
      case 'workspaces':
        final Object? list = call.arguments;
        if (list is! List) return;
        _updates.add(list.map(Workspace.fromWire).whereType<Workspace>().toList());
      case 'finished':
        _updates.add(const []);
      default:
        throw MissingPluginException('Unknown method ${call.method}');
    }
  }

  @override
  Future<void> activate(int id) => _channel.invokeMethod<void>('activate', id);
}
