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
          subtitle: Text(_describe(network)),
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
        return 'Enterprise — use Settings';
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
        builder: (_) => _PasswordDialog(network: network),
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
    ScaffoldMessenger.maybeOf(context)
        ?.showSnackBar(SnackBar(content: Text(message)));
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

class _PasswordDialog extends StatefulWidget {
  final WifiNetwork network;

  const _PasswordDialog({required this.network});

  @override
  State<_PasswordDialog> createState() => _PasswordDialogState();
}

class _PasswordDialogState extends State<_PasswordDialog> {
  final TextEditingController _controller = TextEditingController();
  bool _obscure = true;
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final String? error =
        validateWifiPassword(widget.network.security, _controller.text);
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    Navigator.of(context).pop(_controller.text);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('Connect to ${widget.network.ssid}'),
      content: TextField(
        controller: _controller,
        autofocus: true,
        obscureText: _obscure,
        enableSuggestions: false,
        autocorrect: false,
        onSubmitted: (_) => _submit(),
        decoration: InputDecoration(
          labelText: 'Password',
          errorText: _error,
          suffixIcon: IconButton(
            tooltip: _obscure ? 'Show password' : 'Hide password',
            icon: Icon(
              _obscure
                  ? Icons.visibility_rounded
                  : Icons.visibility_off_rounded,
            ),
            onPressed: () => setState(() => _obscure = !_obscure),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _submit, child: const Text('Connect')),
      ],
    );
  }
}
