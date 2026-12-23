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

import 'package:dahlia_shared/dahlia_shared.dart';
import 'package:dbus/dbus.dart';
import 'package:flutter/foundation.dart';
import 'package:pangolin/core/bluetooth/bluez_client.dart';
import 'package:pangolin/core/bluetooth/pairing_agent.dart';
import 'package:pangolin/core/dbus/bus.dart';

export 'package:pangolin/core/bluetooth/bluez_client.dart'
    show BluetoothDevice, BluetoothState;
export 'package:pangolin/core/bluetooth/pairing_agent.dart'
    show PairingUi, formatPasskey, isValidPinCode;

class BluetoothServiceFactory extends ServiceFactory<BluetoothService> {
  const BluetoothServiceFactory();

  @override
  BluetoothService build() {
    if (kIsWeb || !Platform.isLinux) return UnavailableBluetoothService();
    // One connection: BlueZ sends a Pair call's prompts to the agent
    // registered by the same caller.
    final DBusClient client = DBusClient.system();
    return BluezBluetoothService(
      BluezClient(DBusBus(client)),
      agentHost: DBusPairingAgentHost(client),
    );
  }

  @override
  BluetoothService fallback() => UnavailableBluetoothService();
}

abstract class BluetoothService extends ListenableService {
  BluetoothService();

  static BluetoothService get current => ServiceManager.getService<BluetoothService>()!;

  BluetoothState get state;

  Future<void> setPowered(bool powered);

  /// [device] must be one of [state]'s devices.
  Future<void> connect(BluetoothDevice device);
  Future<void> disconnect(BluetoothDevice device);

  /// Unpairs [device]; it must be paired again to be used.
  Future<void> forget(BluetoothDevice device);

  Future<void> startDiscovery();
  Future<void> stopDiscovery();

  /// Pairs with a nearby [device], trusts it and tries to connect. Returns
  /// whether it is connected afterwards; pairing errors are thrown.
  Future<bool> pair(BluetoothDevice device);

  /// Answers BlueZ's pairing prompts with [ui] until [unregisterAgent].
  Future<void> registerAgent(PairingUi ui);
  Future<void> unregisterAgent();
}

/// Exports the pairing agent and registers it with BlueZ.
abstract interface class PairingAgentHost {
  Future<void> register(PairingAgent Function(Future<bool> Function(String? sender) trusted) build);
  Future<void> unregister();
}

class DBusPairingAgentHost implements PairingAgentHost {
  final DBusClient _client;
  PairingAgentObject? _object;

  DBusPairingAgentHost(this._client);

  late final DBusRemoteObject _manager =
      DBusRemoteObject(_client, name: BluezClient.service, path: DBusObjectPath('/org/bluez'));

  static const String _managerInterface = 'org.bluez.AgentManager1';

  /// The caller must be the current owner of `org.bluez` (bluetoothd).
  Future<bool> _isBluez(String? sender) async =>
      sender != null && sender == await _client.getNameOwner(BluezClient.service);

  @override
  Future<void> register(
    PairingAgent Function(Future<bool> Function(String? sender) trusted) build,
  ) async {
    await unregister();
    final PairingAgentObject object = PairingAgentObject(build(_isBluez));
    await _client.registerObject(object);
    _object = object;
    try {
      await _manager.callMethod(
        _managerInterface,
        'RegisterAgent',
        [DBusObjectPath(agentObjectPath), const DBusString(agentCapability)],
        replySignature: DBusSignature.empty,
      );
      // Also answer pairing requests that remote devices start.
      await _manager.callMethod(
        _managerInterface,
        'RequestDefaultAgent',
        [DBusObjectPath(agentObjectPath)],
        replySignature: DBusSignature.empty,
      );
    } catch (_) {
      await unregister();
      rethrow;
    }
  }

  @override
  Future<void> unregister() async {
    final PairingAgentObject? object = _object;
    if (object == null) return;
    _object = null;
    try {
      await _manager.callMethod(
        _managerInterface,
        'UnregisterAgent',
        [DBusObjectPath(agentObjectPath)],
        replySignature: DBusSignature.empty,
      );
    } on DBusMethodResponseException {
      // Not registered (bluetoothd restarted).
    }
    await _client.unregisterObject(object);
  }
}

class BluezBluetoothService extends BluetoothService {
  final BluezClient _client;
  final PairingAgentHost? _agentHost;
  BluetoothState _state = BluetoothState.unavailable;
  StreamSubscription<void>? _sub;
  Timer? _debounce;

  BluezBluetoothService(this._client, {PairingAgentHost? agentHost}) : _agentHost = agentHost;

  @override
  BluetoothState get state => _state;

  @override
  Future<void> start() async {
    // Throws if bluetoothd is not on the bus → fallback service. Check first:
    // reading would make the bus try to start it, which on a machine without
    // an adapter blocked the shell's startup for 25 s (found on the VM).
    if (!await _client.running()) throw StateError('bluetoothd is not running');
    _state = await _client.read();
    _sub = _client.changes.listen((_) {
      _debounce?.cancel();
      _debounce = Timer(const Duration(milliseconds: 250), _refresh);
    });
  }

  @override
  Future<void> stop() async {
    _debounce?.cancel();
    await _sub?.cancel();
    await _agentHost?.unregister();
  }

  Future<void> _refresh() async {
    try {
      _state = await _client.read();
      notifyListeners();
    } catch (e) {
      logger.warning('Could not read BlueZ state', e);
    }
  }

  @override
  Future<void> setPowered(bool powered) async {
    final String? adapter = _state.adapterPath;
    if (adapter == null) throw StateError('No Bluetooth adapter');
    await _client.setPowered(adapter, powered);
    await _refresh();
  }

  @override
  Future<void> connect(BluetoothDevice device) async {
    await _client.connect(device.path);
    await _refresh();
  }

  @override
  Future<void> disconnect(BluetoothDevice device) async {
    await _client.disconnect(device.path);
    await _refresh();
  }

  @override
  Future<void> forget(BluetoothDevice device) async {
    final String? adapter = _state.adapterPath;
    if (adapter == null) throw StateError('No Bluetooth adapter');
    await _client.remove(adapter, device.path);
    await _refresh();
  }

  String get _adapter {
    final String? adapter = _state.adapterPath;
    if (adapter == null) throw StateError('No Bluetooth adapter');
    return adapter;
  }

  @override
  Future<void> startDiscovery() => _client.startDiscovery(_adapter);

  @override
  Future<void> stopDiscovery() async {
    try {
      await _client.stopDiscovery(_adapter);
    } on DBusMethodResponseException {
      // Not discovering (any more).
    }
  }

  @override
  Future<bool> pair(BluetoothDevice device) async {
    await _client.pair(device.path);
    await _client.setTrusted(device.path, true);
    bool connected = true;
    try {
      await _client.connect(device.path);
    } on DBusMethodResponseException catch (e) {
      // Paired, but nothing to auto-connect yet (e.g. a phone) or out of
      // range: the pairing itself still stands.
      logger.info('Paired ${device.path} but could not connect', e);
      connected = false;
    }
    await _refresh();
    return connected;
  }

  @override
  Future<void> registerAgent(PairingUi ui) async {
    final PairingAgentHost? host = _agentHost;
    if (host == null) throw UnsupportedError('Pairing is not available');
    await host.register(
      (trusted) => PairingAgent(
        ui: ui,
        isTrustedSender: trusted,
        deviceName: _client.deviceName,
      ),
    );
  }

  @override
  Future<void> unregisterAgent() async => await _agentHost?.unregister();
}

class UnavailableBluetoothService extends BluetoothService {
  @override
  BluetoothState get state => BluetoothState.unavailable;

  @override
  void start() {}

  @override
  void stop() {}

  @override
  Future<void> setPowered(bool powered) => _unavailable();

  @override
  Future<void> connect(BluetoothDevice device) => _unavailable();

  @override
  Future<void> disconnect(BluetoothDevice device) => _unavailable();

  @override
  Future<void> forget(BluetoothDevice device) => _unavailable();

  @override
  Future<void> startDiscovery() => _unavailable();

  @override
  Future<void> stopDiscovery() async {}

  @override
  Future<bool> pair(BluetoothDevice device) async {
    await _unavailable();
    return false;
  }

  @override
  Future<void> registerAgent(PairingUi ui) => _unavailable();

  @override
  Future<void> unregisterAgent() async {}

  static Future<void> _unavailable() =>
      Future.error(UnsupportedError('Bluetooth is not available'));
}
