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
import 'package:pangolin/core/dbus/bus.dart';
import 'package:pangolin/core/network/network_manager_client.dart';

export 'package:pangolin/core/network/network_manager_client.dart'
    show
        ConnectResult,
        Connectivity,
        EapMethod,
        EnterpriseCredentials,
        NetworkState,
        Phase2Auth,
        WifiNetwork,
        WifiSecurity,
        validateEnterprise,
        validateSsid,
        validateWifiPassword;

class NetworkServiceFactory extends ServiceFactory<NetworkService> {
  const NetworkServiceFactory();

  @override
  NetworkService build() {
    if (kIsWeb || !Platform.isLinux) return UnavailableNetworkService();
    return NetworkManagerService(NetworkManagerClient(DBusBus.system()));
  }

  @override
  NetworkService fallback() => UnavailableNetworkService();
}

abstract class NetworkService extends ListenableService {
  NetworkService();

  static NetworkService get current => ServiceManager.getService<NetworkService>()!;

  NetworkState get state;

  Future<void> refresh();
  Future<void> scan();
  Future<void> setWifiEnabled(bool enabled);
  Future<void> setWwanEnabled(bool enabled);
  Future<bool> hasSavedConnection(String ssid);
  Future<ConnectResult> connect(WifiNetwork network, {String? password});
  Future<ConnectResult> connectEnterprise(WifiNetwork network, EnterpriseCredentials credentials);
  Future<ConnectResult> connectHidden(
    String ssid,
    WifiSecurity security, {
    String? password,
    EnterpriseCredentials? enterprise,
  });
}

class NetworkManagerService extends NetworkService {
  final NetworkManagerClient _client;
  NetworkState _state = NetworkState.unavailable;

  StreamSubscription<void>? _managerSub;
  StreamSubscription<void>? _wifiSub;
  String? _watchedWifiPath;
  Timer? _debounce;

  NetworkManagerService(this._client);

  @override
  NetworkState get state => _state;

  @override
  Future<void> start() async {
    // Throws if NetworkManager is not on the bus → fallback service.
    _state = await _client.read();
    _managerSub = _client.manager.changed.listen((_) => _scheduleRefresh());
    _watchWifiDevice();
  }

  @override
  Future<void> stop() async {
    _debounce?.cancel();
    await _managerSub?.cancel();
    await _wifiSub?.cancel();
  }

  void _watchWifiDevice() {
    if (_watchedWifiPath == _state.wifiDevicePath) return;
    _wifiSub?.cancel();
    _watchedWifiPath = _state.wifiDevicePath;
    if (_watchedWifiPath != null) {
      _wifiSub = _client.object(_watchedWifiPath!).changed.listen((_) => _scheduleRefresh());
    }
  }

  // Bursts of PropertiesChanged arrive during scans; coalesce them.
  void _scheduleRefresh() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), refresh);
  }

  @override
  Future<void> refresh() async {
    try {
      _state = await _client.read();
      _watchWifiDevice();
      notifyListeners();
    } catch (e) {
      logger.warning('Could not read NetworkManager state', e);
    }
  }

  @override
  Future<void> scan() async {
    final String? wifi = _state.wifiDevicePath;
    if (wifi == null || !_state.wifiEnabled) return;
    try {
      await _client.requestScan(wifi);
    } catch (e) {
      // NM rejects scans requested too often; the cached list is still valid.
      logger.fine('Wi-Fi scan request refused', e);
    }
  }

  @override
  Future<void> setWifiEnabled(bool enabled) async {
    await _client.setWifiEnabled(enabled);
    await refresh();
  }

  @override
  Future<void> setWwanEnabled(bool enabled) => _client.setWwanEnabled(enabled);

  @override
  Future<bool> hasSavedConnection(String ssid) async =>
      await _client.findSavedConnection(ssid) != null;

  @override
  Future<ConnectResult> connect(WifiNetwork network, {String? password}) async {
    final String? wifi = _state.wifiDevicePath;
    if (wifi == null) return ConnectResult.failed;
    final ConnectResult result = await _client.connect(wifi, network, password: password);
    await refresh();
    return result;
  }

  @override
  Future<ConnectResult> connectEnterprise(
    WifiNetwork network,
    EnterpriseCredentials credentials,
  ) async {
    final String? wifi = _state.wifiDevicePath;
    if (wifi == null) return ConnectResult.failed;
    final ConnectResult result = await _client.connectEnterprise(wifi, network, credentials);
    await refresh();
    return result;
  }

  @override
  Future<ConnectResult> connectHidden(
    String ssid,
    WifiSecurity security, {
    String? password,
    EnterpriseCredentials? enterprise,
  }) async {
    final String? wifi = _state.wifiDevicePath;
    if (wifi == null) return ConnectResult.failed;
    final ConnectResult result = await _client.connectHidden(
      wifi,
      ssid,
      security,
      password: password,
      enterprise: enterprise,
    );
    await refresh();
    return result;
  }
}

class UnavailableNetworkService extends NetworkService {
  @override
  NetworkState get state => NetworkState.unavailable;

  @override
  void start() {}

  @override
  void stop() {}

  @override
  Future<void> refresh() async {}

  @override
  Future<void> scan() async {}

  @override
  Future<void> setWifiEnabled(bool enabled) =>
      Future.error(UnsupportedError('NetworkManager is not available'));

  @override
  Future<void> setWwanEnabled(bool enabled) async {}

  @override
  Future<bool> hasSavedConnection(String ssid) async => false;

  @override
  Future<ConnectResult> connect(WifiNetwork network, {String? password}) async =>
      ConnectResult.failed;

  @override
  Future<ConnectResult> connectEnterprise(
    WifiNetwork network,
    EnterpriseCredentials credentials,
  ) async =>
      ConnectResult.failed;

  @override
  Future<ConnectResult> connectHidden(
    String ssid,
    WifiSecurity security, {
    String? password,
    EnterpriseCredentials? enterprise,
  }) async =>
      ConnectResult.failed;
}
