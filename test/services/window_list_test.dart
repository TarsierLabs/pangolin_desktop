import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:pangolin/core/windows/toplevel_channel.dart';
import 'package:pangolin/services/window_list.dart';
import 'package:xdg_desktop/xdg_desktop.dart';

/// A compositor that applies requests to its own window list, like labwc.
class FakeCompositor implements ToplevelChannel {
  final bool supported;
  final StreamController<ToplevelEvent> _events =
      StreamController<ToplevelEvent>.broadcast(sync: true);
  final Map<String, ShellWindow> windows = {};
  final List<String> requests = [];

  FakeCompositor({this.supported = true});

  @override
  Stream<ToplevelEvent> get events => _events.stream;

  @override
  Future<bool> start() async => supported;

  void open(String id, String appId) {
    _put(ShellWindow(id: id, appId: appId, title: '$appId $id'));
    _focus(id);
  }

  void _put(ShellWindow w) {
    windows[w.id] = w;
    _events.add(ToplevelChanged(w));
  }

  void _focus(String? id) {
    for (final ShellWindow w in windows.values.toList()) {
      final bool active = w.id == id;
      if (w.activated != active) _put(w.copyWith(activated: active));
    }
  }

  @override
  Future<void> activate(String id) async {
    requests.add('activate $id');
    _put(windows[id]!.copyWith(minimized: false));
    _focus(id);
  }

  @override
  Future<void> close(String id) async {
    requests.add('close $id');
    windows.remove(id);
    _events.add(ToplevelClosed(id));
  }

  @override
  Future<void> setMinimized(String id, bool minimized) async {
    requests.add('minimize $id $minimized');
    _put(windows[id]!.copyWith(minimized: minimized, activated: false));
  }

  @override
  Future<void> setMaximized(String id, bool maximized) async {
    requests.add('maximize $id $maximized');
    _put(windows[id]!.copyWith(maximized: maximized));
  }

  @override
  Future<void> setFullscreen(String id, bool fullscreen) async {}
}

DesktopEntry app(String id) => DesktopEntry(
      id: id,
      type: DesktopEntryType.application,
      name: LocalizedString(id),
    );

void main() {
  late FakeCompositor compositor;
  late List<String> launched;
  late WindowListServiceImpl service;

  Future<void> startService({bool compositorMode = true}) async {
    launched = [];
    service = WindowListServiceImpl(
      channel: compositor,
      useCompositor: () async => compositorMode,
      appEntries: () => [app('foot'), app('org.gnome.Nautilus')],
      launch: (id) async => launched.add(id),
    );
    await service.start();
  }

  setUp(() => compositor = FakeCompositor());
  tearDown(() => service.stop());

  test('uses the compositor when running as a layer surface', () async {
    await startService();
    expect(service.source, WindowSource.compositor);
    compositor.open('1', 'foot');
    expect(service.windows.single.appId, 'foot');
    expect(service.active?.id, '1');
  });

  test('no source when the compositor lacks the protocol', () async {
    compositor = FakeCompositor(supported: false);
    await startService();
    expect(service.source, WindowSource.none);
    // Actions are safe no-ops.
    await service.activate('1');
    expect(compositor.requests, isEmpty);
  });

  test('does not ask the compositor outside layer-shell mode', () async {
    await startService(compositorMode: false);
    expect(service.source, WindowSource.none);
  });

  test('groups windows by matched desktop entry', () async {
    await startService();
    compositor.open('1', 'foot');
    compositor.open('2', 'nautilus');
    compositor.open('3', 'Foot');
    compositor.open('4', 'unknown');
    expect(service.groupKeyOf(service.windows[0]), 'foot');
    expect(service.groupKeyOf(service.windows[1]), 'org.gnome.Nautilus');
    expect(service.windowsOf('foot').map((w) => w.id), ['3', '1']);
    expect(service.groupKeyOf(service.windows[3]), 'app:unknown');
  });

  test('taskbar clicks: launch, minimize, restore, cycle', () async {
    await startService();

    await service.clickApp('foot');
    expect(launched, ['foot']);

    compositor.open('1', 'foot');
    await service.clickApp('foot'); // focused, single → minimize
    expect(service.windows.single.minimized, isTrue);

    await service.clickApp('foot'); // minimized → restore and focus
    expect(compositor.requests.last, 'activate 1');
    expect(service.active?.id, '1');
    expect(service.windows.single.minimized, isFalse);

    compositor.open('2', 'foot');
    await service.clickApp('foot'); // 2 focused → cycle to 1
    expect(service.active?.id, '1');
    await service.clickApp('foot');
    expect(service.active?.id, '2');
  });

  test('clicking an unmatched group never launches anything', () async {
    await startService();
    await service.clickApp('app:unknown');
    expect(launched, isEmpty);
  });

  test('restoring a minimized window unminimizes before activating',
      () async {
    await startService();
    compositor.open('1', 'foot');
    await service.setMinimized('1', true);
    await service.activate('1');
    expect(compositor.requests, ['minimize 1 true', 'minimize 1 false', 'activate 1']);
  });

  test('close and maximize go to the compositor', () async {
    await startService();
    compositor.open('1', 'foot');
    await service.setMaximized('1', true);
    expect(service.windows.single.maximized, isTrue);
    await service.close('1');
    expect(service.windows, isEmpty);
  });

  test('show desktop hides visible windows and brings them back', () async {
    await startService();
    compositor.open('1', 'foot');
    compositor.open('2', 'nautilus');
    compositor.open('3', 'foot');
    await service.setMinimized('1', true);

    await service.toggleShowDesktop();
    expect(service.windows.every((w) => w.minimized), isTrue);

    await service.toggleShowDesktop();
    // Window 1 was minimized before; it stays minimized.
    expect(service.windows.where((w) => !w.minimized).map((w) => w.id),
        unorderedEquals(['2', '3']));
    expect(service.active?.id, '3');
  });

  test('a failing request is logged, not thrown', () async {
    await startService();
    // The fake throws for unknown windows (null check), like a closed one.
    await expectLater(service.setMinimized('missing', true), completes);
  });

  test('notifies listeners on changes', () async {
    await startService();
    int notified = 0;
    service.addListener(() => notified++);
    compositor.open('1', 'foot');
    expect(notified, greaterThan(0));
  });
}
