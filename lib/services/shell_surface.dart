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
import 'package:pangolin/core/process/process_runner.dart';
import 'package:pangolin/core/shell_surface/shell_surface.dart';
import 'package:pangolin/core/wallpaper/wallpaper_sync.dart';
import 'package:pangolin/services/shell.dart';
import 'package:pangolin/widgets/shell/input_region.dart';
import 'package:path/path.dart' as p;

export 'package:pangolin/core/shell_surface/shell_surface.dart' show ShellBackend;

/// Height of the taskbar, reserved on the output in compositor mode.
const double taskbarHeight = 48;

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
}

class ShellSurfaceServiceImpl extends ShellSurfaceService {
  final ShellSurfaceChannel? _channel;
  ShellBackend _backend = ShellBackend.window;
  SurfacePolicy? _sent;
  bool _sending = false;
  bool _active = false;
  bool _callbackAdded = false;

  WallpaperSync? _wallpaper;
  String? _syncedWallpaper;

  ShellSurfaceServiceImpl(ShellSurfaceChannel channel) : _channel = channel;

  ShellSurfaceServiceImpl.windowOnly() : _channel = null;

  @override
  ShellBackend get backend => _backend;

  @override
  Future<void> start() async {
    final ShellSurfaceChannel? channel = _channel;
    if (channel == null) return;
    _backend = await channel.backend();
    if (_backend != ShellBackend.layerShell) return;

    logger.info('Running as a layer-shell surface (compositor backend)');
    await channel.setExclusiveZone(taskbarHeight);
    _active = true;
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

  @override
  void stop() {
    _active = false;
    if (_wallpaper != null) {
      CustomizationService.current.removeListener(_syncWallpaper);
    }
  }

  /// After every frame: if what needs input changed, tell the compositor.
  void _onFrame(Duration _) {
    if (!_active) return;
    final FlutterView? view = PlatformDispatcher.instance.implicitView;
    if (view == null) return;

    final SurfacePolicy policy = computeSurfacePolicy(
      modal: ShellService.current.anyOverlayShown ||
          ShellModality.instance.active,
      interactive: ShellInputRegions.instance.keys
          .map(globalBoundsOf)
          .whereType<Rect>(),
      surface: view.physicalSize / view.devicePixelRatio,
    );
    if (policy == _sent || _sending) return;
    unawaited(_send(policy));
  }

  Future<void> _send(SurfacePolicy policy) async {
    final ShellSurfaceChannel channel = _channel!;
    _sending = true;
    try {
      await channel.setInputRegion(policy.inputRegion);
      if (policy.keyboard != _sent?.keyboard) {
        await channel.setKeyboardMode(policy.keyboard);
      }
      _sent = policy;
    } catch (e) {
      logger.warning('Could not update the shell surface', e);
      _sent = policy; // Don't retry every frame.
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
    try {
      await sync.apply(kind, resource.resolve());
    } catch (e) {
      logger.warning('Could not apply wallpaper ${resource.resolve()}', e);
    }
  }
}
