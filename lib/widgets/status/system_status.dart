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

/// Pure mapping from system state to what the shell shows. Kept free of
/// services so it can be unit-tested.

const String nmWirelessType = '802-11-wireless';
const String nmEthernetType = '802-3-ethernet';

/// Airplane mode is not a separate switch on Linux: it is "every radio we
/// know about is off". Null when there are no radios to switch at all.
bool? airplaneModeActive(NetworkState network, BluetoothState bluetooth) {
  final bool hasWifi = network.hasWifi;
  final bool hasBt = bluetooth.hasAdapter;
  if (!hasWifi && !hasBt) return null;
  final bool wifiOff = !hasWifi || !network.wifiEnabled;
  final bool btOff = !hasBt || !bluetooth.powered;
  return wifiOff && btOff;
}

WifiNetwork? activeWifiNetwork(NetworkState state) {
  for (final WifiNetwork n in state.networks) {
    if (n.active) return n;
  }
  return null;
}

IconData wifiStrengthIcon(int strength) {
  if (strength >= 75) return Icons.signal_wifi_4_bar_rounded;
  if (strength >= 50) return Icons.network_wifi_3_bar_rounded;
  if (strength >= 25) return Icons.network_wifi_2_bar_rounded;
  return Icons.network_wifi_1_bar_rounded;
}

/// Subtitle of the Wi-Fi tile.
String wifiSubtitle(NetworkState state) {
  if (!state.wifiHardwareEnabled) return 'Hardware switch off';
  if (!state.wifiEnabled) return 'Off';
  final WifiNetwork? active = activeWifiNetwork(state);
  if (active != null) return active.ssid;
  return 'Not connected';
}

/// Taskbar icon for the network, or null if nothing should be shown
/// (NetworkManager not running).
IconData? networkStatusIcon(NetworkState state) {
  if (!state.available) return null;
  if (state.primaryConnectionType == nmEthernetType) {
    return Icons.settings_ethernet_rounded;
  }
  final WifiNetwork? active = activeWifiNetwork(state);
  if (active != null) return wifiStrengthIcon(active.strength);
  if (state.primaryConnectionName != null) {
    // VPN, mobile broadband, bridges...
    return Icons.lan_rounded;
  }
  if (state.hasWifi && state.wifiEnabled) return Icons.wifi_find_rounded;
  return Icons.signal_wifi_off_rounded;
}

/// Taskbar icon for Bluetooth, or null when it's off or absent.
IconData? bluetoothStatusIcon(BluetoothState state) {
  if (!state.hasAdapter || !state.powered) return null;
  return state.connectedDevices.isNotEmpty
      ? Icons.bluetooth_connected_rounded
      : Icons.bluetooth_rounded;
}

String bluetoothSubtitle(BluetoothState state) {
  if (!state.powered) return 'Off';
  final List<BluetoothDevice> connected = state.connectedDevices;
  if (connected.isEmpty) return 'On';
  if (connected.length == 1) return connected.single.name;
  return '${connected.length} devices';
}
