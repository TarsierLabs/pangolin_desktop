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

import 'package:dbus/dbus.dart';
import 'package:pangolin/core/dbus/bus.dart';

class BluetoothDevice {
  final String path;
  final String name;
  final bool connected;
  final bool paired;

  /// freedesktop icon name BlueZ derives from the device class, e.g.
  /// `audio-headset`.
  final String? icon;

  /// `AA:BB:CC:DD:EE:FF`.
  final String? address;

  /// Signal strength in dBm while discovering; null when not seen.
  final int? rssi;

  const BluetoothDevice({
    required this.path,
    required this.name,
    required this.connected,
    required this.paired,
    this.icon,
    this.address,
    this.rssi,
  });
}

class BluetoothState {
  /// bluetoothd is running.
  final bool available;
  final String? adapterPath;
  final bool powered;

  /// The adapter is scanning for devices.
  final bool discovering;

  /// Paired or connected devices of the adapter (not scan results),
  /// connected ones first.
  final List<BluetoothDevice> devices;

  /// Unpaired devices that announced a name, strongest signal first.
  final List<BluetoothDevice> nearby;

  const BluetoothState({
    required this.available,
    this.adapterPath,
    this.powered = false,
    this.discovering = false,
    this.devices = const [],
    this.nearby = const [],
  });

  static const BluetoothState unavailable = BluetoothState(available: false);

  bool get hasAdapter => adapterPath != null;
  List<BluetoothDevice> get connectedDevices =>
      devices.where((d) => d.connected).toList();
}

const String _adapterInterface = 'org.bluez.Adapter1';
const String _deviceInterface = 'org.bluez.Device1';

/// Builds the state from `GetManagedObjects`. With several adapters the
/// first powered one is used, else the first by path (hci0 before hci1).
BluetoothState parseBluezObjects(ManagedObjects objects) {
  final List<String> adapters = objects.entries
      .where((e) => e.value.containsKey(_adapterInterface))
      .map((e) => e.key)
      .toList()
    ..sort();

  if (adapters.isEmpty) return const BluetoothState(available: true);

  bool isPowered(String path) =>
      objects[path]![_adapterInterface]!['Powered']?.asBoolean() ?? false;

  final String adapter =
      adapters.firstWhere(isPowered, orElse: () => adapters.first);

  final List<BluetoothDevice> devices = [];
  final List<BluetoothDevice> nearby = [];
  for (final MapEntry<String, Map<String, Map<String, DBusValue>>> entry
      in objects.entries) {
    final Map<String, DBusValue>? props = entry.value[_deviceInterface];
    if (props == null) continue;
    if (props['Adapter']?.asObjectPath().value != adapter) continue;

    final bool paired = props['Paired']?.asBoolean() ?? false;
    final bool connected = props['Connected']?.asBoolean() ?? false;
    final DBusValue? rssi = props['RSSI'];
    final BluetoothDevice device = BluetoothDevice(
      path: entry.key,
      name: props['Alias']?.asString() ??
          props['Name']?.asString() ??
          props['Address']?.asString() ??
          entry.key,
      connected: connected,
      paired: paired,
      icon: props['Icon']?.asString(),
      address: props['Address']?.asString(),
      rssi: rssi is DBusInt16 ? rssi.value : null,
    );

    if (paired || connected) {
      devices.add(device);
    } else if (props['Name'] != null) {
      // Without a Name, the alias is only the address: not worth listing.
      nearby.add(device);
    }
  }

  devices.sort((a, b) {
    if (a.connected != b.connected) return a.connected ? -1 : 1;
    return a.name.toLowerCase().compareTo(b.name.toLowerCase());
  });
  nearby.sort((a, b) {
    final int byRssi = (b.rssi ?? -1000).compareTo(a.rssi ?? -1000);
    return byRssi != 0 ? byRssi : a.name.toLowerCase().compareTo(b.name.toLowerCase());
  });

  return BluetoothState(
    available: true,
    adapterPath: adapter,
    powered: isPowered(adapter),
    discovering: objects[adapter]![_adapterInterface]!['Discovering']?.asBoolean() ?? false,
    devices: devices,
    nearby: nearby,
  );
}

class BluezClient {
  static const String service = 'org.bluez';

  final Bus _bus;

  BluezClient(this._bus);

  /// Whether bluetoothd is on the bus. systemd starts it when an adapter is
  /// present (bluetooth.target). Asking the bus to start it on a machine
  /// without an adapter only times out, after 25 seconds.
  Future<bool> running() => _bus.hasOwner(service);

  Future<BluetoothState> read() async =>
      parseBluezObjects(await _bus.managedObjects(service, '/'));

  /// Any adapter/device appearing, disappearing or changing.
  Stream<void> get changes => _bus.managedObjectsChanged(service, '/');

  /// Fails with `org.bluez.Error.Failed` / `Blocked` when rfkill blocks
  /// the radio.
  Future<void> setPowered(String adapterPath, bool powered) =>
      _bus.object(service, adapterPath).setProperty(
            _adapterInterface,
            'Powered',
            DBusBoolean(powered),
            interactive: true,
          );

  /// Connects the device's auto-connectable profiles. Fails with
  /// `org.bluez.Error.*` (e.g. `Failed`, `InProgress`) when out of range.
  Future<void> connect(String devicePath) =>
      _bus.object(service, devicePath).call(_deviceInterface, 'Connect');

  Future<void> disconnect(String devicePath) =>
      _bus.object(service, devicePath).call(_deviceInterface, 'Disconnect');

  /// Starts scanning; devices appear in [read]'s `nearby` list.
  Future<void> startDiscovery(String adapterPath) =>
      _bus.object(service, adapterPath).call(_adapterInterface, 'StartDiscovery');

  Future<void> stopDiscovery(String adapterPath) =>
      _bus.object(service, adapterPath).call(_adapterInterface, 'StopDiscovery');

  /// Pairs with the device. BlueZ asks the registered agent for PIN codes,
  /// passkeys or confirmation while this runs; it fails with
  /// `org.bluez.Error.AuthenticationFailed`, `AuthenticationCanceled` or
  /// `AuthenticationRejected` when the user or the device says no.
  Future<void> pair(String devicePath) =>
      _bus.object(service, devicePath).call(_deviceInterface, 'Pair');

  /// Stops a [pair] in progress.
  Future<void> cancelPairing(String devicePath) =>
      _bus.object(service, devicePath).call(_deviceInterface, 'CancelPairing');

  /// A trusted device may connect its profiles without asking again.
  Future<void> setTrusted(String devicePath, bool trusted) =>
      _bus.object(service, devicePath).setProperty(
            _deviceInterface,
            'Trusted',
            DBusBoolean(trusted),
          );

  /// The device's display name for agent prompts.
  Future<String> deviceName(String devicePath) async {
    try {
      final Map<String, DBusValue> props =
          await _bus.object(service, devicePath).getAllProperties(_deviceInterface);
      return props['Alias']?.asString() ??
          props['Name']?.asString() ??
          props['Address']?.asString() ??
          devicePath;
    } on DBusMethodResponseException {
      return devicePath;
    }
  }

  /// Unpairs and forgets the device (`Adapter1.RemoveDevice`).
  Future<void> remove(String adapterPath, String devicePath) =>
      _bus.object(service, adapterPath).call(
        _adapterInterface,
        'RemoveDevice',
        [DBusObjectPath(devicePath)],
      );
}
