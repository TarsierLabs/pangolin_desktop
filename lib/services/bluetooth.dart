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
import 'package:flutter/foundation.dart';
import 'package:pangolin/core/bluetooth/bluez_client.dart';
import 'package:pangolin/core/dbus/bus.dart';

export 'package:pangolin/core/bluetooth/bluez_client.dart'
    show BluetoothDevice, BluetoothState;

class BluetoothServiceFactory extends ServiceFactory<BluetoothService> {
  const BluetoothServiceFactory();

  @override
  BluetoothService build() {
    if (kIsWeb || !Platform.isLinux) return UnavailableBluetoothService();
    return BluezBluetoothService(BluezClient(DBusBus.system()));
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
}

class BluezBluetoothService extends BluetoothService {
  final BluezClient _client;
  BluetoothState _state = BluetoothState.unavailable;
  StreamSubscription<void>? _sub;
  Timer? _debounce;

  BluezBluetoothService(this._client);

  @override
  BluetoothState get state => _state;

  @override
  Future<void> start() async {
    // Throws if bluetoothd is not on the bus → fallback service.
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

  static Future<void> _unavailable() =>
      Future.error(UnsupportedError('Bluetooth is not available'));
}
