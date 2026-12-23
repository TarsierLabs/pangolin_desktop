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

import 'package:dahlia_shared/dahlia_shared.dart';
import 'package:flutter/material.dart';
import 'package:pangolin/components/overlays/quick_settings/widgets/qs_titlebar.dart';
import 'package:pangolin/services/network.dart';
import 'package:pangolin/utils/action_manager/action_manager.dart';
import 'package:pangolin/widgets/quick_button.dart';
import 'package:pangolin/widgets/status/system_status.dart';
import 'package:pangolin/widgets/wifi_password_dialog.dart';

/// Wi-Fi network list backed by NetworkManager over D-Bus. Passwords are
/// sent to NetworkManager in the connection settings, never on a command
/// line.
class QsNetworkPage extends StatefulWidget {
  const QsNetworkPage({super.key});

  @override
  State<QsNetworkPage> createState() => _QsNetworkPageState();
}

class _QsNetworkPageState extends State<QsNetworkPage> {
  /// SSID being connected to, to show progress and block double taps.
  String? _connecting;

  NetworkService get _service => NetworkService.current;

  @override
  void initState() {
    super.initState();
    _service.scan();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableServiceBuilder<NetworkService>(
      builder: (context, _) {
        final NetworkState state = _service.state;
        return Scaffold(
          backgroundColor: Colors.transparent,
          appBar: QsTitlebar(
            title: 'Wi-Fi',
            trailing: [
              if (state.hasWifi && state.wifiEnabled)
                QuickActionButton(
                  leading: const Icon(Icons.refresh_rounded),
                  tooltip: 'Scan for networks',
                  onPressed: _service.scan,
                  margin: EdgeInsets.zero,
                ),
            ],
          ),
          body: _buildBody(context, state),
        );
      },
    );
  }

  Widget _buildBody(BuildContext context, NetworkState state) {
    if (!state.available) {
      return const _Message('NetworkManager is not running.');
    }
    if (!state.hasWifi) {
      return const _Message('No Wi-Fi adapter found.');
    }
    if (!state.wifiHardwareEnabled) {
      return const _Message('Wi-Fi is disabled by a hardware switch.');
    }
    if (!state.wifiEnabled) {
      return const _Message('Wi-Fi is off.');
    }
    if (state.networks.isEmpty) {
      return const _Message('Searching for networks…');
    }

    return ListView.builder(
      itemCount: state.networks.length,
      itemBuilder: (context, index) {
        final WifiNetwork network = state.networks[index];
        final bool supported = network.security.quickConnectSupported;
        final bool busy = _connecting == network.ssid;

        return ListTile(
          dense: true,
          leading: Icon(wifiStrengthIcon(network.strength)),
          title: Text(network.ssid, overflow: TextOverflow.ellipsis),
          subtitle: Text(busy ? 'Connecting…' : _describe(network)),
          trailing: busy
              ? const SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : network.security == WifiSecurity.open
                  ? null
                  : const Icon(Icons.lock_rounded, size: 16),
          enabled: supported && !network.active && _connecting == null,
          onTap: () => _connect(network),
        );
      },
    );
  }

  String _describe(WifiNetwork network) {
    if (network.active) return 'Connected';
    switch (network.security) {
      case WifiSecurity.open:
        return 'Open';
      case WifiSecurity.wpaPersonal:
        return 'WPA/WPA2';
      case WifiSecurity.sae:
        return 'WPA3';
      case WifiSecurity.enterprise:
        return 'Enterprise (802.1X) — not supported yet';
      case WifiSecurity.wep:
        return 'WEP — not supported (insecure)';
    }
  }

  Future<void> _connect(WifiNetwork network) async {
    String? password;
    final bool saved = await _service.hasSavedConnection(network.ssid);
    if (!saved && network.security.needsPassword) {
      if (!mounted) return;
      password = await showDialog<String>(
        context: context,
        builder: (_) => WifiPasswordDialog(network: network),
      );
      if (password == null) return;
    }

    setState(() => _connecting = network.ssid);
    ConnectResult result;
    try {
      result = await _service.connect(network, password: password);
    } catch (e) {
      ActionManager.reportFailure('connect to ${network.ssid}', e);
      result = ConnectResult.failed;
    }
    if (!mounted) return;
    setState(() => _connecting = null);

    final String message = switch (result) {
      ConnectResult.connected => 'Connected to ${network.ssid}',
      ConnectResult.failed => saved || password == null
          ? 'Could not connect to ${network.ssid}'
          : 'Could not connect to ${network.ssid}. Check the password.',
      ConnectResult.timedOut => 'Connecting to ${network.ssid} timed out',
    };
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(message)));
  }
}

class _Message extends StatelessWidget {
  final String text;

  const _Message(this.text);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Center(child: Text(text, textAlign: TextAlign.center)),
    );
  }
}
