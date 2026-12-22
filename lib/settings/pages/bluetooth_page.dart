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
import 'package:pangolin/services/bluetooth.dart';
import 'package:pangolin/settings/bluetooth_pairing_ui.dart';
import 'package:pangolin/settings/widgets.dart';

/// Adapter power, paired devices and pairing new ones, through BlueZ.
///
/// While this page is open, Settings is BlueZ's pairing agent: PIN, passkey
/// and confirmation prompts appear here, and nearby devices are scanned for.
class BluetoothPage extends StatefulWidget {
  const BluetoothPage({super.key});

  @override
  State<BluetoothPage> createState() => _BluetoothPageState();
}

class _BluetoothPageState extends State<BluetoothPage> with LoggerProvider {
  /// Device paths with an operation in flight.
  final Set<String> _busy = {};
  bool _switching = false;
  bool _agentReady = false;
  bool _scanRequested = false;
  late final DialogPairingUi _ui = DialogPairingUi(() => context);

  BluetoothService get _bt => BluetoothService.current;

  @override
  void initState() {
    super.initState();
    _bt.addListener(_maybeScan);
    _registerAgent();
  }

  @override
  void dispose() {
    _bt.removeListener(_maybeScan);
    _ui.cancel();
    if (_scanRequested) _bt.stopDiscovery();
    _bt.unregisterAgent();
    super.dispose();
  }

  Future<void> _registerAgent() async {
    if (!_bt.state.available) return;
    try {
      await _bt.registerAgent(_ui);
      if (!mounted) return;
      setState(() => _agentReady = true);
      _maybeScan();
    } catch (e) {
      logger.warning('Could not register the Bluetooth pairing agent', e);
    }
  }

  /// Scans while the page is open and the radio is on.
  void _maybeScan() {
    final BluetoothState state = _bt.state;
    if (!_agentReady || !state.powered) {
      _scanRequested = false;
      return;
    }
    if (_scanRequested || state.discovering) return;
    _scanRequested = true;
    _bt.startDiscovery().catchError((Object e) {
      logger.info('Bluetooth discovery could not start', e);
    });
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _bt,
      builder: (context, _) {
        final BluetoothState state = _bt.state;
        return SettingsPage(
          title: 'Bluetooth',
          children: [
            if (!state.available)
              const SettingsSection(
                children: [
                  SettingsMessage(
                    'The Bluetooth service (bluetoothd) is not running.',
                    icon: Icons.bluetooth_disabled_rounded,
                  ),
                ],
              )
            else if (!state.hasAdapter)
              const SettingsSection(
                children: [
                  SettingsMessage(
                    'No Bluetooth adapter found.',
                    icon: Icons.bluetooth_disabled_rounded,
                  ),
                ],
              )
            else ...[
              SettingsSection(
                children: [
                  SwitchListTile(
                    secondary: const Icon(Icons.bluetooth_rounded),
                    title: const Text('Bluetooth'),
                    value: state.powered,
                    onChanged: _switching ? null : _setPowered,
                  ),
                ],
              ),
              if (state.powered)
                SettingsSection(
                  title: 'Devices',
                  children: [
                    if (state.devices.isEmpty)
                      const SettingsMessage('No paired devices.'),
                    for (final BluetoothDevice d in state.devices)
                      _deviceTile(d),
                  ],
                ),
              if (state.powered)
                SettingsSection(
                  title: 'Nearby devices',
                  children: [
                    if (!_agentReady)
                      const SettingsMessage(
                        'Pairing is unavailable: Settings could not register '
                        'with the Bluetooth service.',
                      )
                    else ...[
                      if (state.nearby.isEmpty)
                        ListTile(
                          leading: state.discovering
                              ? const SmallProgress()
                              : const Icon(Icons.bluetooth_searching_rounded),
                          title: Text(
                            state.discovering
                                ? 'Searching… Make sure the device is in pairing mode.'
                                : 'No devices found.',
                          ),
                        ),
                      for (final BluetoothDevice d in state.nearby)
                        _nearbyTile(d),
                    ],
                  ],
                ),
            ],
          ],
        );
      },
    );
  }

  Widget _deviceTile(BluetoothDevice device) {
    final bool busy = _busy.contains(device.path);
    return ListTile(
      leading: Icon(_icon(device.icon)),
      title: Text(device.name, overflow: TextOverflow.ellipsis),
      subtitle: Text(device.connected ? 'Connected' : 'Not connected'),
      trailing: busy
          ? const SmallProgress()
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextButton(
                  onPressed: () => _run(
                    device,
                    device.connected
                        ? 'disconnect ${device.name}'
                        : 'connect ${device.name}',
                    () => device.connected
                        ? _bt.disconnect(device)
                        : _bt.connect(device),
                  ),
                  child: Text(device.connected ? 'Disconnect' : 'Connect'),
                ),
                IconButton(
                  tooltip: 'Forget',
                  icon: const Icon(Icons.delete_outline_rounded),
                  onPressed: () => _forget(device),
                ),
              ],
            ),
    );
  }

  Widget _nearbyTile(BluetoothDevice device) {
    final bool busy = _busy.contains(device.path);
    return ListTile(
      leading: Icon(_icon(device.icon)),
      title: Text(device.name, overflow: TextOverflow.ellipsis),
      subtitle: device.address == null ? null : Text(device.address!),
      trailing: busy
          ? const SmallProgress()
          : TextButton(
              onPressed: _busy.isEmpty ? () => _pair(device) : null,
              child: const Text('Pair'),
            ),
    );
  }

  Future<void> _pair(BluetoothDevice device) async {
    final ScaffoldMessengerState? messenger = ScaffoldMessenger.maybeOf(context);
    setState(() => _busy.add(device.path));
    bool connected = false;
    final bool ok = await runSettingsAction(
      context,
      'pair with ${device.name}',
      () async => connected = await _bt.pair(device),
    );
    // Closes a "type this code" prompt that is still showing.
    _ui.cancel();
    if (!mounted) return;
    setState(() => _busy.remove(device.path));
    if (!ok) return;
    messenger?.showSnackBar(
      SnackBar(
        content: Text(
          connected
              ? 'Paired and connected to ${device.name}'
              : 'Paired with ${device.name}. It is not connected yet.',
        ),
      ),
    );
  }

  static IconData _icon(String? name) => switch (name) {
        'audio-headset' || 'audio-headphones' => Icons.headphones_rounded,
        'audio-card' || 'audio-speakers' => Icons.speaker_rounded,
        'input-keyboard' => Icons.keyboard_rounded,
        'input-mouse' => Icons.mouse_rounded,
        'input-gaming' => Icons.sports_esports_rounded,
        'phone' => Icons.smartphone_rounded,
        'computer' => Icons.computer_rounded,
        _ => Icons.bluetooth_rounded,
      };

  Future<void> _setPowered(bool on) async {
    setState(() => _switching = true);
    await runSettingsAction(
      context,
      on ? 'turn on Bluetooth' : 'turn off Bluetooth',
      () => _bt.setPowered(on),
    );
    if (mounted) setState(() => _switching = false);
  }

  Future<void> _run(
    BluetoothDevice device,
    String verb,
    Future<void> Function() op,
  ) async {
    setState(() => _busy.add(device.path));
    await runSettingsAction(context, verb, op);
    if (mounted) setState(() => _busy.remove(device.path));
  }

  Future<void> _forget(BluetoothDevice device) async {
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Forget ${device.name}?'),
        content: const Text(
          'The device is unpaired and must be paired again before it can '
          'be used.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Forget'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _run(device, 'forget ${device.name}', () => _bt.forget(device));
  }
}
