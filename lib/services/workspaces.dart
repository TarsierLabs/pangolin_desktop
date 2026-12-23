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

import 'package:dahlia_shared/dahlia_shared.dart';
import 'package:pangolin/core/workspaces/workspaces.dart';
import 'package:pangolin/services/shell_surface.dart';

class WorkspaceServiceFactory extends ServiceFactory<WorkspaceService> {
  const WorkspaceServiceFactory();

  @override
  WorkspaceService build() => WorkspaceServiceImpl(
        channel: MethodChannelWorkspaces(),
        useCompositor: () async {
          await ServiceManager.waitForService<ShellSurfaceService>();
          return ShellSurfaceService.current.isLayerShell;
        },
      );
}

/// The compositor's workspaces, for the taskbar's switcher. Empty when the
/// compositor has none to offer (or only one), and then nothing is shown.
abstract class WorkspaceService extends ListenableService {
  WorkspaceService();

  static WorkspaceService? get maybeCurrent => ServiceManager.getService<WorkspaceService>();

  /// In display order, without hidden ones.
  List<Workspace> get workspaces;

  Workspace? get active;

  Future<void> activate(Workspace workspace);

  /// Switches to the next (1) or previous (-1) workspace, wrapping around.
  Future<void> step(int offset);
}

class WorkspaceServiceImpl extends WorkspaceService {
  final WorkspaceChannel _channel;
  final Future<bool> Function() _useCompositor;
  StreamSubscription<List<Workspace>>? _updates;
  List<Workspace> _workspaces = const [];

  WorkspaceServiceImpl({
    required WorkspaceChannel channel,
    required Future<bool> Function() useCompositor,
  })  : _channel = channel,
        _useCompositor = useCompositor;

  @override
  List<Workspace> get workspaces => _workspaces;

  @override
  Workspace? get active {
    for (final Workspace w in _workspaces) {
      if (w.active) return w;
    }
    return null;
  }

  @override
  Future<void> start() async {
    // Subscribed before start(): the first list arrives during it.
    _updates = _channel.updates.listen(_onUpdate);
    bool ok = false;
    try {
      ok = await _useCompositor() && await _channel.start();
    } catch (e) {
      logger.warning('Workspaces unavailable', e);
    }
    if (!ok) {
      await _updates?.cancel();
      _updates = null;
      logger.info('Workspaces: the compositor offers none (no ext-workspace-v1)');
    }
  }

  void _onUpdate(List<Workspace> all) {
    final List<Workspace> visible = visibleWorkspaces(all);
    if (_listEquals(visible, _workspaces)) return;
    _workspaces = List.unmodifiable(visible);
    notifyListeners();
  }

  static bool _listEquals(List<Workspace> a, List<Workspace> b) {
    if (a.length != b.length) return false;
    for (int i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  @override
  Future<void> activate(Workspace workspace) async {
    if (workspace.active || !workspace.canActivate) return;
    await _channel.activate(workspace.id);
  }

  @override
  Future<void> step(int offset) async {
    final Workspace? next = neighbourWorkspace(_workspaces, offset);
    if (next != null) await activate(next);
  }

  @override
  Future<void> stop() async {
    await _updates?.cancel();
    _updates = null;
    _workspaces = const [];
  }
}
