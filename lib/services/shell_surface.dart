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
import 'dart:ui';

import 'package:dahlia_shared/dahlia_shared.dart';
import 'package:flutter/scheduler.dart';
import 'package:http/http.dart' as http;
import 'package:pangolin/core/display/hotplug.dart';
import 'package:pangolin/core/display/outputs.dart';
import 'package:pangolin/core/process/process_runner.dart';
import 'package:pangolin/core/shell_surface/shell_surface.dart';
import 'package:pangolin/core/wallpaper/local_wallpapers.dart' show bundledOrDefault;
import 'package:pangolin/core/wallpaper/wallpaper_sync.dart';
import 'package:pangolin/services/privacy.dart';
import 'package:pangolin/services/shell.dart';
import 'package:pangolin/services/taskbar_prefs.dart';
import 'package:pangolin/widgets/shell/input_region.dart';
import 'package:path/path.dart' as p;
import 'package:xdg_directories/xdg_directories.dart' as xdg;

export 'package:pangolin/core/shell_surface/shell_surface.dart'
    show ShellBackend, ShellPanel;

/// Height of the taskbar, reserved on the output in compositor mode.
const double taskbarHeight = taskbarThickness;

class ShellSurfaceServiceFactory extends ServiceFactory<ShellSurfaceService> {
  const ShellSurfaceServiceFactory();

  @override
  ShellSurfaceService build() =>
      ShellSurfaceServiceImpl(const MethodChannelShellSurface());

  @override
  ShellSurfaceService fallback() => ShellSurfaceServiceImpl.windowOnly();
}

/// Connects the shell's UI state to the layer surface it lives on.
abstract class ShellSurfaceService extends ListenableService {
  ShellSurfaceService();

  static ShellSurfaceService get current =>
      ServiceManager.getService<ShellSurfaceService>()!;

  ShellBackend get backend;

  /// True under the compositor: app windows are below the shell, the
  /// desktop area is transparent and the wallpaper is drawn by swaybg.
  bool get isLayerShell => backend == ShellBackend.layerShell;

  /// The shell's panels, primary first; one (or none, outside compositor
  /// mode) unless several outputs are connected.
  List<ShellPanel> get panels;

  /// The panel shown in [viewId], if any.
  ShellPanel? panelOf(int viewId) {
    for (final ShellPanel p in panels) {
      if (p.viewId == viewId) return p;
    }
    return null;
  }
}

class ShellSurfaceServiceImpl extends ShellSurfaceService {
  final ShellSurfaceChannel? _channel;
  ShellBackend _backend = ShellBackend.window;
  final Map<int, SurfacePolicy> _sent = {};
  bool _sending = false;
  List<ShellPanel> _panels = const [];
  StreamSubscription<List<ShellPanel>>? _panelSub;
  bool _active = false;
  bool _callbackAdded = false;

  WallpaperSync? _wallpaper;
  String? _syncedWallpaper;
  OutputHotplugWatcher? _hotplug;

  ShellSurfaceServiceImpl(ShellSurfaceChannel channel) : _channel = channel;

  ShellSurfaceServiceImpl.windowOnly() : _channel = null;

  @override
  ShellBackend get backend => _backend;

  @override
  List<ShellPanel> get panels => _panels;

  void _setPanels(List<ShellPanel> panels) {
    _panels = List.unmodifiable(panels);
    // A view that went away no longer needs updates; a new one needs its
    // first policy.
    _sent.removeWhere((id, _) => !panels.any((p) => p.viewId == id));
    logger.info('Panels: $panels');
    notifyListeners();
    SchedulerBinding.instance.scheduleFrame();
  }

  @override
  Future<void> start() async {
    final ShellSurfaceChannel? channel = _channel;
    if (channel == null) return;
    _backend = await channel.backend();
    if (_backend != ShellBackend.layerShell) return;

    logger.info('Running as a layer-shell surface (compositor backend)');
    _panelSub = channel.panelChanges.listen(_setPanels);
    _setPanels(await channel.panels());
    _active = true;
    await ServiceManager.waitForService<TaskbarPrefsService>();
    TaskbarPrefsService.current.addListener(_applyZone);
    await _applyZone();
    unawaited(_watchHotplug(channel));
    if (!_callbackAdded) {
      SchedulerBinding.instance.addPersistentFrameCallback(_onFrame);
      _callbackAdded = true;
    }
    SchedulerBinding.instance.scheduleFrame();

    // Every service is up once the shell is; CustomizationService may start
    // after this one.
    ShellService.current.onShellReadyCallback(() {
      if (!_active) return;
      _wallpaper = _createWallpaperSync();
      CustomizationService.current.addListener(_syncWallpaper);
      unawaited(_syncWallpaper());
    });
  }

  /// Re-applies the saved display layout (tarsier-outputs) when monitors
  /// are connected or disconnected. Needs wlr-randr to tell outputs apart.
  Future<void> _watchHotplug(ShellSurfaceChannel channel) async {
    const ProcessRunner runner = SystemProcessRunner();
    final OutputManager outputs = OutputManager(
      runner: runner,
      configDir: p.join(xdg.configHome.path, 'tarsier'),
      pathEnv: Platform.environment['PATH'],
    );
    if (!outputs.available || !runner.isExecutable(outputsScript)) {
      logger.info('Display hotplug: wlr-randr or tarsier-outputs missing; '
          'the saved layout is only applied at login');
      return;
    }
    final OutputHotplugWatcher watcher = OutputHotplugWatcher(
      events: channel.outputChanges,
      connectedOutputs: () => connectedOutputNames(outputs),
      reapply: () async {
        logger.info('Outputs changed; re-applying the saved display layout');
        try {
          await runOutputsScript(runner);
        } catch (e) {
          logger.warning('Could not re-apply the display layout', e);
        }
      },
    );
    await watcher.start();
    if (_active) {
      _hotplug = watcher;
    } else {
      await watcher.stop();
    }
  }

  (TaskbarPosition, bool)? _zone;

  /// Reserves room along the taskbar's edge, or none while it auto-hides.
  Future<void> _applyZone() async {
    final ShellSurfaceChannel? channel = _channel;
    if (channel == null || !_active) return;
    final TaskbarPrefsService prefs = TaskbarPrefsService.current;
    final (TaskbarPosition, bool) zone = (prefs.position, prefs.autoHide);
    if (zone == _zone) return;
    _zone = zone;
    try {
      await channel.setExclusiveZone(exclusiveZone(autoHide: zone.$2), edge: zone.$1.name);
    } catch (e) {
      logger.warning('Could not reserve room for the taskbar', e);
    }
  }

  @override
  void stop() {
    if (_active) TaskbarPrefsService.maybeCurrent?.removeListener(_applyZone);
    _active = false;
    unawaited(_panelSub?.cancel());
    _panelSub = null;
    unawaited(_hotplug?.stop());
    _hotplug = null;
    if (_wallpaper != null) {
      CustomizationService.current.removeListener(_syncWallpaper);
    }
  }

  /// After every frame: if what needs input changed on any panel, tell
  /// the compositor.
  void _onFrame(Duration _) {
    if (!_active || _sending) return;
    final PlatformDispatcher dispatcher = PlatformDispatcher.instance;
    final int primary =
        dispatcher.implicitView?.viewId ?? ShellModality.primaryView;
    // Only views the native side knows as panels (a view may exist briefly
    // before or after its panel).
    final Set<int> known = {primary, ..._panels.map((p) => p.viewId)};
    final Map<int, Size> views = {
      for (final FlutterView v in dispatcher.views)
        if (known.contains(v.viewId)) v.viewId: v.physicalSize / v.devicePixelRatio,
    };
    if (views.isEmpty) return;

    final Map<int, SurfacePolicy> policies = computePanelPolicies(
      views: views,
      primaryViewId: primary,
      overlaysShown: ShellService.current.anyOverlayShown,
      modalViews: ShellModality.instance.modalViews,
      regions: [
        for (final Object key in ShellInputRegions.instance.keys)
          if (globalBoundsOf(key) case final Rect rect) (viewIdOf(key), rect),
      ],
    );
    final Map<int, SurfacePolicy> changed = {
      for (final MapEntry(:key, :value) in policies.entries)
        if (_sent[key] != value) key: value,
    };
    if (changed.isEmpty) return;
    unawaited(_send(changed, primary));
  }

  Future<void> _send(Map<int, SurfacePolicy> policies, int primary) async {
    final ShellSurfaceChannel channel = _channel!;
    _sending = true;
    // Release the keyboard before another view takes it.
    final List<MapEntry<int, SurfacePolicy>> ordered = policies.entries.toList()
      ..sort((a, b) => (a.value.keyboard == KeyboardMode.exclusive ? 1 : 0)
          .compareTo(b.value.keyboard == KeyboardMode.exclusive ? 1 : 0));
    try {
      for (final MapEntry(key: int view, value: SurfacePolicy policy)
          in ordered) {
        final int? target = view == primary ? null : view;
        try {
          await channel.setInputRegion(policy.inputRegion, viewId: target);
          if (policy.keyboard != _sent[view]?.keyboard) {
            await channel.setKeyboardMode(policy.keyboard, viewId: target);
          }
        } catch (e) {
          logger.warning('Could not update panel $view', e);
        }
        _sent[view] = policy; // Even on failure: don't retry every frame.
      }
    } finally {
      _sending = false;
    }
    // A change may have happened while sending.
    SchedulerBinding.instance.scheduleFrame();
  }

  WallpaperSync _createWallpaperSync() {
    final Map<String, String> env = Platform.environment;
    final String home = env['HOME'] ?? '/';
    final String state = env['XDG_STATE_HOME'] ?? p.join(home, '.local', 'state');
    final String cache = env['XDG_CACHE_HOME'] ?? p.join(home, '.cache');
    return WallpaperSync(
      runner: const SystemProcessRunner(),
      stateDir: p.join(state, 'tarsier'),
      cacheDir: p.join(cache, 'tarsier', 'wallpapers'),
      assetRoot: p.join(
        File(Platform.resolvedExecutable).parent.path,
        'data',
        'flutter_assets',
      ),
      pathEnv: env['PATH'],
      fetch: (url) async {
        // A cached download is still used; nothing new is fetched without
        // consent (Settings › Privacy).
        if (!PrivacyService.current.onlineWallpapers) {
          throw StateError('online wallpapers are turned off');
        }
        final http.Response response =
            await http.get(url).timeout(const Duration(seconds: 30));
        if (response.statusCode != 200) {
          throw http.ClientException('HTTP ${response.statusCode}', url);
        }
        return response.bodyBytes;
      },
    );
  }

  Future<void> _syncWallpaper() async {
    final WallpaperSync? sync = _wallpaper;
    if (sync == null) return;
    // CustomizationService notifies on every preference change; only act
    // when the wallpaper itself changed.
    final ImageResource resource = CustomizationService.current.wallpaper;
    final String key = '${resource.subtype.name}:${resource.resolve()}';
    if (key == _syncedWallpaper) return;
    _syncedWallpaper = key;

    final WallpaperKind kind = switch (resource.subtype) {
      ImageResourceType.dahlia => WallpaperKind.asset,
      ImageResourceType.file => WallpaperKind.file,
      ImageResourceType.network => WallpaperKind.network,
    };
    // A bundled picture that is no longer shipped maps to the default, as in
    // the shell's own wallpaper layer.
    final String resolved =
        kind == WallpaperKind.asset ? 'assets/${bundledOrDefault(resource.value)}' : resource.resolve();
    try {
      await sync.apply(kind, resolved);
    } catch (e) {
      logger.warning('Could not apply wallpaper ${resource.resolve()}', e);
    }
  }
}
