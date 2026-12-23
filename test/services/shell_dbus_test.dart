import 'dart:math';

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

  @override
  Appearance appearance = const Appearance(darkMode: false, accentColor: 'blue');

  @override
  void setDarkMode(bool value) {
    log.add('dark $value');
    appearance = Appearance(darkMode: value, accentColor: appearance.accentColor);
  }

  @override
  void setOnlineWallpapers(bool value) {
    log.add('online $value');
    appearance = Appearance(
      darkMode: appearance.darkMode,
      accentColor: appearance.accentColor,
      onlineWallpapers: value,
    );
  }

  @override
  void setTaskbarPosition(String name) {
    log.add('taskbar $name');
    appearance = appearance.copyWith(taskbarPosition: name);
  }

  @override
  void setTaskbarAutoHide(bool value) {
    log.add('autohide $value');
    appearance = appearance.copyWith(taskbarAutoHide: value);
  }

  @override
  void setAccentColor(String name) {
    log.add('accent $name');
    appearance = Appearance(darkMode: appearance.darkMode, accentColor: name);
  }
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

  test('appearance is five typed, validated properties', () async {
    final all = await object.getAllProperties(shellInterface) as DBusGetAllPropertiesResponse;
    expect(all.values.single.asStringVariantDict(), {
      'DarkMode': const DBusBoolean(false),
      'AccentColor': const DBusString('blue'),
      'OnlineWallpapers': const DBusBoolean(false),
      'TaskbarPosition': const DBusString('bottom'),
      'TaskbarAutoHide': const DBusBoolean(false),
    });
    final one = await object.getProperty(shellInterface, 'AccentColor') as DBusGetPropertyResponse;
    expect(one.values.single, const DBusVariant(DBusString('blue')));

    expect(await object.setProperty(shellInterface, 'DarkMode', const DBusBoolean(true)),
        isA<DBusMethodSuccessResponse>());
    expect(await object.setProperty(shellInterface, 'AccentColor', const DBusString('teal')),
        isA<DBusMethodSuccessResponse>());
    expect(await object.setProperty(shellInterface, 'OnlineWallpapers', const DBusBoolean(true)),
        isA<DBusMethodSuccessResponse>());
    expect(await object.setProperty(shellInterface, 'TaskbarPosition', const DBusString('left')),
        isA<DBusMethodSuccessResponse>());
    expect(await object.setProperty(shellInterface, 'TaskbarAutoHide', const DBusBoolean(true)),
        isA<DBusMethodSuccessResponse>());
    expect(actions.log, ['dark true', 'accent teal', 'online true', 'taskbar left', 'autohide true']);
    final after = await object.getProperty(shellInterface, 'TaskbarPosition') as DBusGetPropertyResponse;
    expect(after.values.single, const DBusVariant(DBusString('left')));
  });

  test('anything else is refused without touching the shell', () async {
    final wrongType = await object.setProperty(shellInterface, 'DarkMode', const DBusString('yes'));
    final hex = await object.setProperty(shellInterface, 'AccentColor', const DBusString('#ff0000'));
    final unknown = await object.setProperty(shellInterface, 'Wallpaper', const DBusString('/etc/shadow'));
    final otherIface = await object.setProperty('org.example', 'DarkMode', const DBusBoolean(true));
    final getUnknown = await object.getProperty(shellInterface, 'Secret');
    final onlineType = await object.setProperty(shellInterface, 'OnlineWallpapers', const DBusString('true'));
    final edge = await object.setProperty(shellInterface, 'TaskbarPosition', const DBusString('middle'));
    final edgeType = await object.setProperty(shellInterface, 'TaskbarPosition', const DBusUint32(1));
    final hideType = await object.setProperty(shellInterface, 'TaskbarAutoHide', const DBusString('yes'));
    for (final r in [edge, edgeType, hideType]) {
      expect((r as DBusMethodErrorResponse).errorName, 'org.freedesktop.DBus.Error.InvalidArgs');
    }
    expect((onlineType as DBusMethodErrorResponse).errorName, 'org.freedesktop.DBus.Error.InvalidArgs');

    expect((wrongType as DBusMethodErrorResponse).errorName, 'org.freedesktop.DBus.Error.InvalidArgs');
    expect((hex as DBusMethodErrorResponse).errorName, 'org.freedesktop.DBus.Error.InvalidArgs');
    expect((unknown as DBusMethodErrorResponse).errorName, 'org.freedesktop.DBus.Error.UnknownProperty');
    expect((otherIface as DBusMethodErrorResponse).errorName, 'org.freedesktop.DBus.Error.UnknownProperty');
    expect((getUnknown as DBusMethodErrorResponse).errorName, 'org.freedesktop.DBus.Error.UnknownProperty');
    expect(actions.log, isEmpty);
  });

  test('introspection lists the properties', () {
    final props = object.introspect().single.properties;
    expect(props.map((p) => '${p.name}:${p.type.value}'), [
      'DarkMode:b',
      'AccentColor:s',
      'OnlineWallpapers:b',
      'TaskbarPosition:s',
      'TaskbarAutoHide:b',
    ]);
  });

  test('notifyAppearance is safe before registration', () async {
    await object.notifyAppearance(); // baseline
    actions.setDarkMode(true);
    await object.notifyAppearance(); // no client: emitSignal is a no-op
  });

  test('fuzz: any peer call gets a reply, never an exception', () async {
    final Random r = Random(23);
    final List<String> names = [
      ...object.introspect().single.methods.map((m) => m.name),
      ...object.introspect().single.properties.map((p) => p.name),
      'Exec',
      '',
    ];
    List<DBusValue> args() => [
          for (int i = r.nextInt(3); i > 0; i--)
            switch (r.nextInt(6)) {
              0 => DBusString(String.fromCharCodes(List.generate(r.nextInt(12), (_) => 32 + r.nextInt(90)))),
              1 => const DBusString('launcher'),
              2 => DBusBoolean(r.nextBool()),
              3 => DBusInt32(r.nextInt(1 << 31) - (1 << 30)),
              4 => DBusArray.string(['a', 'b']),
              _ => DBusVariant(DBusString(r.nextBool() ? 'blue' : '#zz')),
            },
        ];
    for (int i = 0; i < 2000; i++) {
      final String name = names[r.nextInt(names.length)];
      expect(await object.handleMethodCall(call(name, args())), isA<DBusMethodResponse>());
      if (r.nextBool()) {
        final List<DBusValue> a = args();
        if (a.isNotEmpty) {
          expect(await object.setProperty(shellInterface, name, a.first), isA<DBusMethodResponse>());
        }
      }
      expect(await object.getProperty(shellInterface, name), isA<DBusMethodResponse>());
    }
  });
}
