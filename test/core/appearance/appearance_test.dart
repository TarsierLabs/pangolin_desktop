import 'package:dahlia_shared/dahlia_shared.dart' show BuiltinColor;
import 'package:dbus/dbus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pangolin/core/appearance/appearance.dart';

import '../fakes/fake_bus.dart';

void main() {
  test("accent names match the shell's built-in colors", () {
    expect(accentColorNames, BuiltinColor.values.map((c) => c.name).toList());
  });

  test('client reads and writes the typed shell properties', () async {
    final FakeBus bus = FakeBus()
      ..setProps(appearancePath, appearanceInterface, {
        darkModeProperty: const DBusBoolean(true),
        accentColorProperty: const DBusString('teal'),
      });
    final ShellAppearanceClient client = ShellAppearanceClient(bus);

    expect(
      await client.read(),
      const Appearance(darkMode: true, accentColor: 'teal'),
    );

    await client.setDarkMode(false);
    await client.setAccentColor('orange');
    await client.showWallpaperPicker();
    expect(bus.log, [
      'set $appearancePath DarkMode=false interactive=false',
      'set $appearancePath AccentColor=orange interactive=false',
      'call $appearancePath ShowWallpaperPicker',
    ]);
    expect(() => client.setAccentColor('#ff0000'), throwsArgumentError);
  });
}
