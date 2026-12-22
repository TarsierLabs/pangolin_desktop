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
import 'package:flutter/painting.dart';
import 'package:pangolin/core/windows/app_matching.dart';
import 'package:pangolin/core/windows/shell_window.dart';
import 'package:pangolin/core/windows/toplevel_channel.dart';
import 'package:pangolin/core/windows/window_registry.dart';
import 'package:pangolin/services/application.dart';
import 'package:pangolin/services/shell_surface.dart';
import 'package:pangolin/services/wm.dart';
import 'package:pangolin/utils/wm/wm.dart';
import 'package:xdg_desktop/xdg_desktop.dart';

export 'package:pangolin/core/windows/shell_window.dart';

/// Where the window list comes from.
enum WindowSource {
  /// Not started yet, or nothing available.
  none,

  /// The compositor's windows (wlr-foreign-toplevel), under labwc.
  compositor,

  /// The shell's own in-process windows (development / window backend).
  inProcess,
}

class WindowListServiceFactory extends ServiceFactory<WindowListService> {
  const WindowListServiceFactory();

  @override
  WindowListService build() => WindowListServiceImpl(
        channel: MethodChannelToplevels(),
        useCompositor: () async {
          await ServiceManager.waitForService<ShellSurfaceService>();
          return ShellSurfaceService.current.isLayerShell;
        },
        inProcess: InProcessWindows(),
      );
}

/// The open application windows, for the taskbar, the overview and
/// window switching. Independent of where the windows come from.
abstract class WindowListService extends ListenableService {
  WindowListService();

  static WindowListService get current =>
      ServiceManager.getService<WindowListService>()!;

  WindowSource get source;

  /// In opening order.
  List<ShellWindow> get windows;

  /// Most recently focused first.
  List<ShellWindow> get byFocus;

  ShellWindow? get active;

  /// The installed application [window] belongs to, if one matches.
  DesktopEntry? entryFor(ShellWindow window);

  /// The id windows are grouped under: the desktop-file id when known,
  /// otherwise `app:<app_id>`.
  String groupKeyOf(ShellWindow window) {
    final DesktopEntry? entry = entryFor(window);
    return entry?.id ?? 'app:${window.appId}';
  }

  /// [groupKey]'s windows, most recently focused first.
  List<ShellWindow> windowsOf(String groupKey) =>
      byFocus.where((w) => groupKeyOf(w) == groupKey).toList();

  /// The icon an in-process window carries; null for compositor windows
  /// (use the desktop entry's icon).
  ImageProvider? iconOf(ShellWindow window);

  /// Brings [id] to the front, restoring it if minimized.
  Future<void> activate(String id);
  Future<void> close(String id);
  Future<void> setMinimized(String id, bool minimized);
  Future<void> setMaximized(String id, bool maximized);

  /// A click on [groupKey]'s taskbar button (see [decideTaskbarClick]).
  Future<void> clickApp(String groupKey) =>
      clickGroup(groupKey, windowsOf(groupKey));

  /// Like [clickApp], but deciding among [windows] only (a panel's windows
  /// of that app, most recently focused first).
  Future<void> clickGroup(String groupKey, List<ShellWindow> windows);

  /// Minimizes every visible window; called again with all of them still
  /// minimized, restores the ones it minimized.
  Future<void> toggleShowDesktop();
}

/// The actions both window sources support.
abstract class WindowControl {
  Future<void> activate(String id);
  Future<void> close(String id);
  Future<void> setMinimized(String id, bool minimized);
  Future<void> setMaximized(String id, bool maximized);
}

class WindowListServiceImpl extends WindowListService {
  final ToplevelChannel _channel;
  final Future<bool> Function() _useCompositor;
  final InProcessWindows? _inProcess;
  final Iterable<DesktopEntry> Function() _appEntries;
  final Future<void> Function(String entryId) _launch;

  final WindowRegistry _registry = WindowRegistry();
  final Map<String, DesktopEntry?> _matchCache = {};
  WindowSource _source = WindowSource.none;
  WindowControl? _control;
  StreamSubscription<ToplevelEvent>? _events;
  ApplicationService? _apps;
  bool _stopped = false;

  WindowListServiceImpl({
    required ToplevelChannel channel,
    required Future<bool> Function() useCompositor,
    InProcessWindows? inProcess,
    Iterable<DesktopEntry> Function()? appEntries,
    Future<void> Function(String entryId)? launch,
  })  : _channel = channel,
        _useCompositor = useCompositor,
        _inProcess = inProcess,
        _appEntries = appEntries ?? _installedApps,
        _launch = launch ?? _launchApp;

  static Iterable<DesktopEntry> _installedApps() =>
      ServiceManager.getService<ApplicationService>()?.listApplications() ??
      const [];

  static Future<void> _launchApp(String id) async {
    await ServiceManager.getService<ApplicationService>()?.startApp(id);
  }

  @override
  WindowSource get source => _source;

  @override
  List<ShellWindow> get windows => _registry.windows;

  @override
  List<ShellWindow> get byFocus => _registry.byFocus;

  @override
  ShellWindow? get active => _registry.active;

  @override
  Future<void> start() async {
    _stopped = false;
    bool compositor = false;
    try {
      compositor = await _useCompositor() && await _channel.start();
    } catch (e) {
      logger.warning('Window list: compositor windows unavailable', e);
    }
    if (_stopped) return;

    if (compositor) {
      logger.info('Window list: using the compositor (foreign-toplevel)');
      _source = WindowSource.compositor;
      _control = _ChannelControl(_channel);
      _events = _channel.events.listen(_onEvent);
    } else {
      final InProcessWindows? inProcess = _inProcess;
      if (inProcess != null) {
        _source = WindowSource.inProcess;
        _control = inProcess;
        inProcess.attach(_onSnapshot);
      }
    }

    // Matching depends on the installed apps, which load in the background.
    unawaited(_watchApps());
  }

  Future<void> _watchApps() async {
    try {
      await ServiceManager.waitForService<ApplicationService>();
    } catch (_) {
      return; // Not registered (tests).
    }
    if (_stopped) return;
    _apps = ServiceManager.getService<ApplicationService>();
    _apps?.addListener(_onAppsChanged);
    _onAppsChanged();
  }

  void _onAppsChanged() {
    _matchCache.clear();
    notifyListeners();
  }

  void _onEvent(ToplevelEvent event) {
    if (event is ToplevelsFinished) {
      logger.warning('Window list: the compositor stopped sending windows');
    }
    if (_registry.apply(event)) notifyListeners();
  }

  void _onSnapshot(List<ShellWindow> snapshot) {
    if (_registry.sync(snapshot)) notifyListeners();
  }

  @override
  void stop() {
    _stopped = true;
    unawaited(_events?.cancel());
    _events = null;
    _inProcess?.detach();
    _apps?.removeListener(_onAppsChanged);
    _apps = null;
    _registry.clear();
    _matchCache.clear();
    _control = null;
    _source = WindowSource.none;
  }

  @override
  DesktopEntry? entryFor(ShellWindow window) {
    return _matchCache.putIfAbsent(
      window.appId,
      () => matchDesktopEntry(window.appId, _appEntries()),
    );
  }

  @override
  ImageProvider? iconOf(ShellWindow window) =>
      _source == WindowSource.inProcess ? _inProcess?.iconOf(window.id) : null;

  Future<void> _run(String what, Future<void> Function(WindowControl) action) async {
    final WindowControl? control = _control;
    if (control == null) return;
    try {
      await action(control);
    } catch (e) {
      // Usually the window closed in the meantime.
      logger.warning('Window list: could not $what', e);
    }
  }

  @override
  Future<void> activate(String id) => _run('activate $id', (c) async {
        if (_registry[id]?.minimized ?? false) await c.setMinimized(id, false);
        await c.activate(id);
      });

  @override
  Future<void> close(String id) => _run('close $id', (c) => c.close(id));

  @override
  Future<void> setMinimized(String id, bool minimized) =>
      _run('minimize $id', (c) => c.setMinimized(id, minimized));

  @override
  Future<void> setMaximized(String id, bool maximized) =>
      _run('maximize $id', (c) => c.setMaximized(id, maximized));

  @override
  Future<void> clickGroup(String groupKey, List<ShellWindow> windows) async {
    final TaskbarClick click = decideTaskbarClick(windows);
    switch (click.kind) {
      case TaskbarClickKind.launch:
        if (!groupKey.startsWith('app:')) await _launch(groupKey);
      case TaskbarClickKind.activate:
        await activate(click.windowId!);
      case TaskbarClickKind.minimize:
        await setMinimized(click.windowId!, true);
    }
  }

  /// Windows hidden by [toggleShowDesktop], most recently focused first.
  final List<String> _hiddenByShowDesktop = [];

  @override
  Future<void> toggleShowDesktop() async {
    final List<ShellWindow> visible =
        byFocus.where((w) => !w.minimized).toList();
    if (visible.isNotEmpty) {
      _hiddenByShowDesktop
        ..clear()
        ..addAll(visible.map((w) => w.id));
      for (final ShellWindow w in visible.reversed) {
        await setMinimized(w.id, true);
      }
      return;
    }
    final List<String> restore = _hiddenByShowDesktop
        .where((id) => _registry[id] != null)
        .toList();
    _hiddenByShowDesktop.clear();
    // Least recent first, so the most recent ends up focused on top.
    for (final String id in restore.reversed) {
      await activate(id);
    }
  }
}

class _ChannelControl implements WindowControl {
  final ToplevelChannel channel;
  const _ChannelControl(this.channel);

  @override
  Future<void> activate(String id) => channel.activate(id);
  @override
  Future<void> close(String id) => channel.close(id);
  @override
  Future<void> setMinimized(String id, bool minimized) =>
      channel.setMinimized(id, minimized);
  @override
  Future<void> setMaximized(String id, bool maximized) =>
      channel.setMaximized(id, maximized);
}

/// The shell's own windows (utopia_wm), used when not under the
/// compositor.
class InProcessWindows implements WindowControl {
  void Function(List<ShellWindow>)? _onSnapshot;
  final Set<LayoutState> _watched = {};

  WindowHierarchyController get _controller =>
      WindowManagerService.current.controller;

  void attach(void Function(List<ShellWindow>) onSnapshot) {
    _onSnapshot = onSnapshot;
    _controller.addListener(_update);
    _update();
  }

  void detach() {
    if (_onSnapshot == null) return;
    _onSnapshot = null;
    _controller.removeListener(_update);
    for (final LayoutState s in _watched) {
      s.removeListener(_update);
    }
    _watched.clear();
  }

  void _update() {
    final void Function(List<ShellWindow>)? onSnapshot = _onSnapshot;
    if (onSnapshot == null) return;
    final WindowHierarchyController c = _controller;
    final List<LiveWindowEntry> entries = c.entries;

    // Minimizing changes the layout state, not the hierarchy.
    final Set<LayoutState> states = entries.map((e) => e.layoutState).toSet();
    for (final LayoutState s in _watched.difference(states)) {
      s.removeListener(_update);
    }
    for (final LayoutState s in states.difference(_watched)) {
      s.addListener(_update);
    }
    _watched
      ..clear()
      ..addAll(states);

    final List<String> focus = c.focusHierarchy;
    final String? top = focus.isEmpty ? null : focus.last;
    onSnapshot([
      for (final LiveWindowEntry e in entries)
        ShellWindow(
          id: e.registry.info.id,
          title: e.registry.info.title,
          appId: e.registry.get(WindowExtras.stableId) ?? '',
          minimized: e.layoutState.minimized,
          maximized: e.layoutState.dock == WindowDock.maximized,
          fullscreen: e.layoutState.fullscreen,
          activated: e.registry.info.id == top && !e.layoutState.minimized,
        ),
    ]);
  }

  LiveWindowEntry? _entry(String id) {
    for (final LiveWindowEntry e in _controller.entries) {
      if (e.registry.info.id == id) return e;
    }
    return null;
  }

  ImageProvider? iconOf(String id) => _entry(id)?.registry.info.icon;

  @override
  Future<void> activate(String id) async {
    final LiveWindowEntry? e = _entry(id);
    if (e == null) return;
    e.layoutState.minimized = false;
    _controller.requestEntryFocus(id);
  }

  @override
  Future<void> close(String id) async {
    if (_entry(id) != null) WindowManagerService.current.pop(id);
  }

  @override
  Future<void> setMinimized(String id, bool minimized) async {
    final LiveWindowEntry? e = _entry(id);
    if (e == null) return;
    e.layoutState.minimized = minimized;
    if (minimized) {
      // Give focus to the next window, as a compositor would.
      final List<LiveWindowEntry> rest = _controller.entriesByFocus
          .where((w) => w.registry.info.id != id && !w.layoutState.minimized)
          .toList();
      if (rest.isNotEmpty) _controller.requestEntryFocus(rest.last.registry.info.id);
    }
  }

  @override
  Future<void> setMaximized(String id, bool maximized) async {
    _entry(id)?.layoutState.dock =
        maximized ? WindowDock.maximized : WindowDock.none;
  }
}
