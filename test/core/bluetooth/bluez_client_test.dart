import 'package:dbus/dbus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pangolin/core/bluetooth/bluez_client.dart';

import '../fakes/fake_bus.dart';

Map<String, Map<String, DBusValue>> adapter({required bool powered}) => {
      'org.bluez.Adapter1': {'Powered': DBusBoolean(powered)},
    };

Map<String, Map<String, DBusValue>> device(
  String adapter,
  String alias, {
  bool paired = true,
  bool connected = false,
}) =>
    {
      'org.bluez.Device1': {
        'Adapter': DBusObjectPath(adapter),
        'Alias': DBusString(alias),
        'Paired': DBusBoolean(paired),
        'Connected': DBusBoolean(connected),
        'Icon': const DBusString('audio-headset'),
      },
    };

void main() {
  test('no adapters: bluetoothd running but nothing to control', () {
    final BluetoothState state = parseBluezObjects({});
    expect(state.available, isTrue);
    expect(state.hasAdapter, isFalse);
  });

  test('prefers a powered adapter, lists only its known devices', () {
    final BluetoothState state = parseBluezObjects({
      '/org/bluez': {'org.bluez.AgentManager1': {}},
      '/org/bluez/hci0': adapter(powered: false),
      '/org/bluez/hci1': adapter(powered: true),
      '/org/bluez/hci0/dev_1': device('/org/bluez/hci0', 'Other adapter'),
      '/org/bluez/hci1/dev_2': device('/org/bluez/hci1', 'keyboard'),
      '/org/bluez/hci1/dev_3': device('/org/bluez/hci1', 'Headphones', connected: true),
      '/org/bluez/hci1/dev_4': device('/org/bluez/hci1', 'Stranger', paired: false),
    });

    expect(state.adapterPath, '/org/bluez/hci1');
    expect(state.powered, isTrue);
    expect(state.devices.map((d) => d.name), ['Headphones', 'keyboard']);
    expect(state.connectedDevices.single.icon, 'audio-headset');
  });

  test('falls back to the first adapter by path when none is powered', () {
    final BluetoothState state = parseBluezObjects({
      '/org/bluez/hci1': adapter(powered: false),
      '/org/bluez/hci0': adapter(powered: false),
    });
    expect(state.adapterPath, '/org/bluez/hci0');
    expect(state.powered, isFalse);
  });

  test('BluezClient reads managed objects and powers the adapter', () async {
    final bus = FakeBus()..managed = {'/org/bluez/hci0': adapter(powered: false)};
    final client = BluezClient(bus);

    expect((await client.read()).adapterPath, '/org/bluez/hci0');
    await client.setPowered('/org/bluez/hci0', true);
    expect(bus.log, ['set /org/bluez/hci0 Powered=true interactive=true']);
  });
}
