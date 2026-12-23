import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:pangolin/core/display/hotplug.dart';

void main() {
  late StreamController<void> events;
  late Set<String> connected;
  late int applied;
  late OutputHotplugWatcher watcher;

  setUp(() async {
    events = StreamController<void>.broadcast();
    connected = {'eDP-1'};
    applied = 0;
    watcher = OutputHotplugWatcher(
      events: events.stream,
      connectedOutputs: () async => Set.of(connected),
      reapply: () async => applied++,
      debounce: const Duration(milliseconds: 20),
    );
    await watcher.start();
  });

  tearDown(() => watcher.stop());

  Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 60));

  test('start records the outputs without applying', () {
    expect(watcher.lastSeen, {'eDP-1'});
    expect(applied, 0);
  });

  test('a new monitor re-applies once after the burst settles', () async {
    connected = {'eDP-1', 'HDMI-A-1'};
    events
      ..add(null)
      ..add(null)
      ..add(null);
    await settle();
    expect(applied, 1);
    expect(watcher.lastSeen, {'eDP-1', 'HDMI-A-1'});
  });

  test('events caused by applying the layout do not loop', () async {
    connected = {'eDP-1', 'HDMI-A-1'};
    events.add(null);
    await settle();
    // tarsier-outputs disabled eDP-1: a monitor-removed event, same
    // connected set.
    events.add(null);
    await settle();
    expect(applied, 1);
  });

  test('unplugging re-applies too', () async {
    connected = {'eDP-1', 'HDMI-A-1'};
    events.add(null);
    await settle();
    connected = {'eDP-1'};
    events.add(null);
    await settle();
    expect(applied, 2);
  });

  test('a failing output query skips the check', () async {
    final w = OutputHotplugWatcher(
      events: const Stream.empty(),
      connectedOutputs: () async => throw StateError('wlr-randr failed'),
      reapply: () async => applied++,
    );
    await w.start();
    expect(await w.check(), isFalse);
    expect(applied, 0);
  });
}
