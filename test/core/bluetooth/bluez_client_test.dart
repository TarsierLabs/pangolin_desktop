import 'package:dbus/dbus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pangolin/core/bluetooth/bluez_client.dart';
import 'package:pangolin/services/bluetooth.dart';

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

  test('nearby: unpaired named devices, strongest first; nameless ones hidden', () {
    Map<String, Map<String, DBusValue>> seen(String name, int? rssi, {bool named = true}) => {
          'org.bluez.Device1': {
            'Adapter': DBusObjectPath('/org/bluez/hci0'),
            'Alias': DBusString(name),
            if (named) 'Name': DBusString(name),
            'Address': const DBusString('AA:BB:CC:DD:EE:FF'),
            'Paired': const DBusBoolean(false),
            'Connected': const DBusBoolean(false),
            if (rssi != null) 'RSSI': DBusInt16(rssi),
          },
        };
    final BluetoothState state = parseBluezObjects({
      '/org/bluez/hci0': {
        'org.bluez.Adapter1': {
          'Powered': const DBusBoolean(true),
          'Discovering': const DBusBoolean(true),
        },
      },
      '/org/bluez/hci0/dev_1': seen('Far speaker', -90),
      '/org/bluez/hci0/dev_2': seen('Near phone', -40),
      '/org/bluez/hci0/dev_3': seen('AA-BB-CC-DD-EE-FF', -30, named: false),
      '/org/bluez/hci0/dev_4': seen('No signal', null),
      '/org/bluez/hci0/dev_5': device('/org/bluez/hci0', 'Paired one'),
    });

    expect(state.discovering, isTrue);
    expect(state.nearby.map((d) => d.name), ['Near phone', 'Far speaker', 'No signal']);
    expect(state.nearby.first.rssi, -40);
    expect(state.nearby.first.address, 'AA:BB:CC:DD:EE:FF');
    expect(state.devices.map((d) => d.name), ['Paired one']);
  });

  test('discovery, pairing and trust calls', () async {
    final bus = FakeBus()
      ..setProps('/org/bluez/hci0/dev_1', 'org.bluez.Device1', {
        'Alias': const DBusString('Keyboard'),
      });
    final client = BluezClient(bus);

    await client.startDiscovery('/org/bluez/hci0');
    await client.pair('/org/bluez/hci0/dev_1');
    await client.setTrusted('/org/bluez/hci0/dev_1', true);
    await client.stopDiscovery('/org/bluez/hci0');
    expect(bus.log, [
      'call /org/bluez/hci0 StartDiscovery',
      'call /org/bluez/hci0/dev_1 Pair',
      'set /org/bluez/hci0/dev_1 Trusted=true interactive=false',
      'call /org/bluez/hci0 StopDiscovery',
    ]);
    expect(await client.deviceName('/org/bluez/hci0/dev_1'), 'Keyboard');
    expect(await client.deviceName('/org/bluez/hci0/dev_9'), '/org/bluez/hci0/dev_9');
  });

  test('BluezClient reads managed objects and powers the adapter', () async {
    final bus = FakeBus()..managed = {'/org/bluez/hci0': adapter(powered: false)};
    final client = BluezClient(bus);

    expect((await client.read()).adapterPath, '/org/bluez/hci0');
    await client.setPowered('/org/bluez/hci0', true);
    expect(bus.log, ['set /org/bluez/hci0 Powered=true interactive=true']);
  });

  // On a machine without an adapter, bluetoothd is not running and asking the
  // bus to start it timed out after 25 s, holding up the shell's startup.
  test('the service does not start bluetoothd, and fails fast without it', () async {
    final bus = FakeBus()..unknownServices.add(BluezClient.service);
    final client = BluezClient(bus);
    expect(await client.running(), isFalse);
    await expectLater(BluezBluetoothService(client).start(), throwsStateError);
    expect(bus.log, isEmpty, reason: 'no call that would activate org.bluez');
  });

  test('the service reads the adapters when bluetoothd runs', () async {
    final bus = FakeBus()..managed = {'/org/bluez/hci0': adapter(powered: true)};
    final BluezBluetoothService service = BluezBluetoothService(BluezClient(bus));
    await service.start();
    expect(service.state.adapterPath, '/org/bluez/hci0');
    await service.stop();
  });
}
