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
import 'package:pangolin/settings/widgets.dart';

/// Adapter power and the paired devices, through BlueZ.
class BluetoothPage extends StatefulWidget {
  const BluetoothPage({super.key});

  @override
  State<BluetoothPage> createState() => _BluetoothPageState();
}

class _BluetoothPageState extends State<BluetoothPage> {
  /// Device paths with an operation in flight.
  final Set<String> _busy = {};
  bool _switching = false;

  BluetoothService get _bt => BluetoothService.current;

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
              const SettingsSection(
                children: [
                  SettingsMessage(
                    'Pairing new devices is not available in Settings yet; '
                    'use bluetoothctl in a terminal.',
                  ),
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
