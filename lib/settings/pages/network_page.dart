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

import 'package:flutter/material.dart';
import 'package:pangolin/services/bluetooth.dart';
import 'package:pangolin/services/network.dart';
import 'package:pangolin/settings/widgets.dart';
import 'package:pangolin/settings/wifi_connect_dialog.dart';
import 'package:pangolin/widgets/status/system_status.dart';
import 'package:pangolin/widgets/wifi_password_dialog.dart';

/// Wi-Fi and airplane mode, through NetworkManager (and BlueZ for the
/// Bluetooth radio in airplane mode).
class NetworkPage extends StatefulWidget {
  const NetworkPage({super.key});

  @override
  State<NetworkPage> createState() => _NetworkPageState();
}

class _NetworkPageState extends State<NetworkPage> {
  String? _connecting;
  bool _switching = false;

  NetworkService get _net => NetworkService.current;
  BluetoothService get _bt => BluetoothService.current;

  @override
  void initState() {
    super.initState();
    _net.scan();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([_net, _bt]),
      builder: (context, _) {
        final NetworkState state = _net.state;
        final bool? airplane = airplaneModeActive(state, _bt.state);
        return SettingsPage(
          title: 'Network',
          actions: [
            if (state.hasWifi && state.wifiEnabled)
              IconButton(
                tooltip: 'Search for networks',
                icon: const Icon(Icons.refresh_rounded),
                onPressed: _net.scan,
              ),
          ],
          children: [
            if (!state.available)
              const SettingsSection(
                children: [
                  SettingsMessage(
                    'NetworkManager is not running, so network settings are '
                    'unavailable.',
                    icon: Icons.signal_wifi_off_rounded,
                  ),
                ],
              )
            else ...[
              SettingsSection(
                children: [
                  ListTile(
                    leading: Icon(networkStatusIcon(state) ?? Icons.lan_rounded),
                    title: const Text('Status'),
                    subtitle: Text(_status(state)),
                  ),
                  if (airplane != null)
                    SwitchListTile(
                      secondary: const Icon(Icons.airplanemode_active_rounded),
                      title: const Text('Airplane mode'),
                      subtitle: const Text('Turns off Wi-Fi, mobile broadband '
                          'and Bluetooth'),
                      value: airplane,
                      onChanged: _switching
                          ? null
                          : (on) => _setAirplane(on, state, _bt.state),
                    ),
                ],
              ),
              SettingsSection(
                title: 'Wi-Fi',
                children: _wifi(state),
              ),
            ],
          ],
        );
      },
    );
  }

  String _status(NetworkState state) {
    final String? name = state.primaryConnectionName;
    final String connectivity = switch (state.connectivity) {
      Connectivity.full => 'Connected to the internet',
      Connectivity.limited => 'Limited connectivity',
      Connectivity.portal => 'Sign-in required (captive portal)',
      Connectivity.none => 'Not connected',
      Connectivity.unknown => name == null ? 'Not connected' : 'Connected',
    };
    return name == null ? connectivity : '$connectivity — $name';
  }

  List<Widget> _wifi(NetworkState state) {
    if (!state.hasWifi) {
      return const [SettingsMessage('No Wi-Fi adapter found.')];
    }
    return [
      SwitchListTile(
        secondary: const Icon(Icons.wifi_rounded),
        title: const Text('Wi-Fi'),
        subtitle: state.wifiHardwareEnabled
            ? null
            : const Text('Disabled by a hardware switch'),
        value: state.wifiEnabled && state.wifiHardwareEnabled,
        onChanged: !state.wifiHardwareEnabled || _switching
            ? null
            : (on) => _guard(
                  on ? 'turn on Wi-Fi' : 'turn off Wi-Fi',
                  () => _net.setWifiEnabled(on),
                ),
      ),
      if (state.wifiEnabled && state.wifiHardwareEnabled) ...[
        const Divider(height: 1),
        if (state.networks.isEmpty)
          const ListTile(
            leading: SmallProgress(),
            title: Text('Searching for networks…'),
          ),
        for (final WifiNetwork network in state.networks) _networkTile(network),
        const Divider(height: 1),
        ListTile(
          leading: const Icon(Icons.add_rounded),
          title: const Text('Connect to a hidden network…'),
          enabled: _connecting == null,
          onTap: _connectHidden,
        ),
      ],
    ];
  }

  Widget _networkTile(WifiNetwork network) {
    final bool supported = network.security.settingsSupported;
    return ListTile(
      leading: Icon(wifiStrengthIcon(network.strength)),
      title: Text(network.ssid, overflow: TextOverflow.ellipsis),
      subtitle: Text(_connecting == network.ssid ? 'Connecting…' : _describe(network)),
      trailing: _connecting == network.ssid
          ? const SmallProgress()
          : network.security == WifiSecurity.open
              ? null
              : const Icon(Icons.lock_rounded, size: 18),
      enabled: supported && !network.active && _connecting == null,
      onTap: () => _connect(network),
    );
  }

  String _describe(WifiNetwork network) {
    if (network.active) return 'Connected';
    return switch (network.security) {
      WifiSecurity.open => 'Open',
      WifiSecurity.wpaPersonal => 'WPA/WPA2',
      WifiSecurity.sae => 'WPA3',
      WifiSecurity.enterprise => 'Enterprise (802.1X)',
      WifiSecurity.wep => 'WEP — not supported (insecure)',
    };
  }

  Future<void> _guard(String verb, Future<void> Function() op) async {
    setState(() => _switching = true);
    await runSettingsAction(context, verb, op);
    if (mounted) setState(() => _switching = false);
  }

  Future<void> _setAirplane(bool on, NetworkState net, BluetoothState bt) =>
      _guard(
        on ? 'turn on airplane mode' : 'turn off airplane mode',
        () => Future.wait([
          if (net.hasWifi) _net.setWifiEnabled(!on),
          if (net.available) _net.setWwanEnabled(!on),
          if (bt.hasAdapter) _bt.setPowered(!on),
        ]),
      );

  Future<void> _connect(WifiNetwork network) async {
    String? password;
    final bool saved = await _net.hasSavedConnection(network.ssid);
    if (!saved && network.security == WifiSecurity.enterprise) {
      if (!mounted) return;
      final WifiConnectRequest? request = await showDialog<WifiConnectRequest>(
        context: context,
        builder: (_) => WifiConnectDialog(network: network),
      );
      if (request == null || !mounted) return;
      return await _run(
        network.ssid,
        () => _net.connectEnterprise(network, request.enterprise!),
        failedHint: 'Check your user name, password and the server domain.',
      );
    }
    if (!saved && network.security.needsPassword) {
      if (!mounted) return;
      password = await showDialog<String>(
        context: context,
        builder: (_) => WifiPasswordDialog(network: network),
      );
      if (password == null) return;
    }
    if (!mounted) return;
    await _run(
      network.ssid,
      () => _net.connect(network, password: password),
      failedHint: saved || password == null ? null : 'Check the password.',
    );
  }

  Future<void> _connectHidden() async {
    final WifiConnectRequest? request = await showDialog<WifiConnectRequest>(
      context: context,
      builder: (_) => const WifiConnectDialog(),
    );
    if (request == null || !mounted) return;
    await _run(
      request.ssid,
      () => _net.connectHidden(
        request.ssid,
        request.security,
        password: request.password,
        enterprise: request.enterprise,
      ),
      failedHint: request.security == WifiSecurity.open
          ? 'Check the network name.'
          : 'Check the network name and your login details.',
    );
  }

  Future<void> _run(
    String ssid,
    Future<ConnectResult> Function() connect, {
    String? failedHint,
  }) async {
    final ScaffoldMessengerState? messenger = ScaffoldMessenger.maybeOf(context);
    setState(() => _connecting = ssid);
    ConnectResult result = ConnectResult.failed;
    final bool ok = await runSettingsAction(
      context,
      'connect to $ssid',
      () async => result = await connect(),
    );
    if (!mounted) return;
    setState(() => _connecting = null);
    if (!ok) return;
    final String message = switch (result) {
      ConnectResult.connected => 'Connected to $ssid',
      ConnectResult.failed => failedHint == null
          ? 'Could not connect to $ssid'
          : 'Could not connect to $ssid. $failedHint',
      ConnectResult.timedOut => 'Connecting to $ssid timed out',
    };
    messenger?.showSnackBar(SnackBar(content: Text(message)));
  }
}
