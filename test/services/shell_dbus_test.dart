import 'package:dbus/dbus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pangolin/services/shell_dbus.dart';

class FakeActions implements ShellActions {
  final List<String> log = [];

  @override
  Future<void> toggleOverlay(String overlayId) async => log.add('toggle $overlayId');

  @override
  Future<void> showOverlay(String overlayId) async => log.add('show $overlayId');

  @override
  void dismissAll() => log.add('dismiss');

  @override
  void showWallpaperPicker() => log.add('wallpaper');
}

DBusMethodCall call(String name, [List<DBusValue> values = const [], String iface = shellInterface]) =>
    DBusMethodCall(sender: ':1.42', interface: iface, name: name, values: values);

void main() {
  late FakeActions actions;
  late ShellBusObject object;

  setUp(() {
    actions = FakeActions();
    object = ShellBusObject(actions);
  });

  test('public action names map to overlays', () async {
    final r1 = await object.handleMethodCall(call('ToggleOverlay', [const DBusString('launcher')]));
    final r2 = await object.handleMethodCall(call('ShowOverlay', [const DBusString('power')]));
    await object.handleMethodCall(call('DismissAll'));
    await object.handleMethodCall(call('ShowWallpaperPicker'));

    expect(r1, isA<DBusMethodSuccessResponse>());
    expect(r2, isA<DBusMethodSuccessResponse>());
    expect(actions.log, ['toggle compactlauncher', 'show power', 'dismiss', 'wallpaper']);
  });

  test('unknown actions, bad arguments and other interfaces are refused', () async {
    final unknown = await object.handleMethodCall(call('ToggleOverlay', [const DBusString('rm -rf')]));
    final badArgs = await object.handleMethodCall(call('ToggleOverlay', [const DBusUint32(1)]));
    final extra = await object.handleMethodCall(call('DismissAll', [const DBusString('x')]));
    final method = await object.handleMethodCall(call('Exec', [const DBusString('sh')]));
    final iface = await object.handleMethodCall(call('ToggleOverlay', [const DBusString('launcher')], 'org.example'));

    expect((unknown as DBusMethodErrorResponse).errorName, 'io.tarsier.Shell.Error.UnknownAction');
    expect((badArgs as DBusMethodErrorResponse).errorName, 'org.freedesktop.DBus.Error.InvalidArgs');
    expect((extra as DBusMethodErrorResponse).errorName, 'org.freedesktop.DBus.Error.InvalidArgs');
    expect((method as DBusMethodErrorResponse).errorName, 'org.freedesktop.DBus.Error.UnknownMethod');
    expect((iface as DBusMethodErrorResponse).errorName, 'org.freedesktop.DBus.Error.UnknownInterface');
    expect(actions.log, isEmpty);
  });

  test('ListActions and introspection describe the interface', () async {
    final r = await object.handleMethodCall(call('ListActions')) as DBusMethodSuccessResponse;
    expect(r.values.single.asStringArray(), shellActions.keys);

    final methods = object.introspect().single.methods.map((m) => m.name);
    expect(methods, containsAll(['ToggleOverlay', 'ShowOverlay', 'DismissAll', 'ShowWallpaperPicker', 'ListActions']));
  });
}
