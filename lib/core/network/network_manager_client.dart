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
import 'dart:convert';

import 'package:dbus/dbus.dart';
import 'package:pangolin/core/dbus/bus.dart';

/// NetworkManager's global connectivity (`NMConnectivityState`).
enum Connectivity {
  unknown,
  none,
  portal,
  limited,
  full;

  static Connectivity fromCode(int code) => switch (code) {
        1 => Connectivity.none,
        2 => Connectivity.portal,
        3 => Connectivity.limited,
        4 => Connectivity.full,
        _ => Connectivity.unknown,
      };
}

/// How a Wi-Fi network is secured, as far as the quick-connect UI cares.
enum WifiSecurity {
  open,

  /// WPA/WPA2 Personal (also WPA2/WPA3 transition networks).
  wpaPersonal,

  /// WPA3 Personal only.
  sae,

  /// 802.1X / Enterprise: needs certificates/identity → full Settings app.
  enterprise,

  /// WEP: obsolete and insecure; not offered.
  wep;

  bool get needsPassword => this == wpaPersonal || this == sae;
  bool get quickConnectSupported => this != enterprise && this != wep;
}

/// One SSID as shown to the user (several access points may share it).
class WifiNetwork {
  final String ssid;

  /// 0–100.
  final int strength;
  final WifiSecurity security;
  final bool active;

  /// Strongest access point for this SSID.
  final String accessPointPath;

  const WifiNetwork({
    required this.ssid,
    required this.strength,
    required this.security,
    required this.active,
    required this.accessPointPath,
  });

  @override
  String toString() => 'WifiNetwork($ssid, $strength%, $security${active ? ', active' : ''})';
}

/// A raw access point as read from NetworkManager.
class AccessPointInfo {
  final String path;
  final String ssid;
  final int strength;
  final WifiSecurity security;

  const AccessPointInfo({
    required this.path,
    required this.ssid,
    required this.strength,
    required this.security,
  });
}

class NetworkState {
  /// NetworkManager is running.
  final bool available;
  final String? wifiDevicePath;
  final bool wifiEnabled;

  /// False when a hardware switch / rfkill hard-block disables the radio.
  final bool wifiHardwareEnabled;
  final Connectivity connectivity;

  /// `Id` of the primary active connection, e.g. "Home Wi-Fi".
  final String? primaryConnectionName;

  /// NM connection type of it, e.g. `802-11-wireless`, `802-3-ethernet`.
  final String? primaryConnectionType;
  final List<WifiNetwork> networks;

  const NetworkState({
    required this.available,
    this.wifiDevicePath,
    this.wifiEnabled = false,
    this.wifiHardwareEnabled = false,
    this.connectivity = Connectivity.unknown,
    this.primaryConnectionName,
    this.primaryConnectionType,
    this.networks = const [],
  });

  static const NetworkState unavailable = NetworkState(available: false);

  bool get hasWifi => wifiDevicePath != null;
}

// NM80211ApFlags / NM80211ApSecurityFlags.
const int _apFlagPrivacy = 0x1;
const int _keyMgmtPsk = 0x100;
const int _keyMgmt8021x = 0x200;
const int _keyMgmtSae = 0x400;
const int _keyMgmtOwe = 0x800;
const int _eapSuiteB192 = 0x2000;

WifiSecurity classifySecurity({
  required int flags,
  required int wpaFlags,
  required int rsnFlags,
}) {
  final int sec = wpaFlags | rsnFlags;
  if (sec & (_keyMgmt8021x | _eapSuiteB192) != 0) return WifiSecurity.enterprise;
  // Transition-mode networks advertise PSK and SAE; PSK works for both.
  if (sec & _keyMgmtPsk != 0) return WifiSecurity.wpaPersonal;
  if (sec & _keyMgmtSae != 0) return WifiSecurity.sae;
  // OWE ("Enhanced Open") needs no password.
  if (sec & _keyMgmtOwe != 0) return WifiSecurity.open;
  if (flags & _apFlagPrivacy != 0) return WifiSecurity.wep;
  return WifiSecurity.open;
}

/// SSIDs are arbitrary bytes; most are UTF-8.
String decodeSsid(Iterable<int> bytes) =>
    utf8.decode(bytes.toList(), allowMalformed: true);

/// One entry per SSID: hidden (empty) SSIDs dropped, strongest AP kept,
/// active network first, then by strength, then by name.
List<WifiNetwork> mergeAccessPoints(
  List<AccessPointInfo> accessPoints,
  String? activeAccessPointPath,
) {
  final Map<String, AccessPointInfo> best = {};
  final Set<String> activeSsids = {};

  for (final AccessPointInfo ap in accessPoints) {
    if (ap.ssid.isEmpty) continue;
    if (ap.path == activeAccessPointPath) activeSsids.add(ap.ssid);
    final AccessPointInfo? current = best[ap.ssid];
    if (current == null || ap.strength > current.strength) best[ap.ssid] = ap;
  }

  final List<WifiNetwork> networks = [
    for (final AccessPointInfo ap in best.values)
      WifiNetwork(
        ssid: ap.ssid,
        strength: ap.strength,
        security: ap.security,
        active: activeSsids.contains(ap.ssid),
        accessPointPath: ap.path,
      ),
  ];

  networks.sort((a, b) {
    if (a.active != b.active) return a.active ? -1 : 1;
    final int byStrength = b.strength.compareTo(a.strength);
    return byStrength != 0 ? byStrength : a.ssid.compareTo(b.ssid);
  });
  return networks;
}

/// Returns a user-facing problem with [password] for [security], or null
/// if it is acceptable. WPA-PSK passphrases are 8–63 ASCII characters, or
/// exactly 64 hex digits (IEEE 802.11i).
String? validateWifiPassword(WifiSecurity security, String password) {
  switch (security) {
    case WifiSecurity.wpaPersonal:
      if (RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(password)) return null;
      if (password.length < 8 || password.length > 63) {
        return 'The password must be 8 to 63 characters long.';
      }
      if (!RegExp(r'^[\x20-\x7E]+$').hasMatch(password)) {
        return 'The password contains unsupported characters.';
      }
      return null;
    case WifiSecurity.sae:
      return password.isEmpty ? 'Enter the network password.' : null;
    case WifiSecurity.open:
      return null;
    case WifiSecurity.enterprise:
    case WifiSecurity.wep:
      return 'This network type is not supported here.';
  }
}

/// Partial connection settings for `AddAndActivateConnection`. NetworkManager
/// fills in SSID, mode etc. from the access point given as specific object.
Map<String, Map<String, DBusValue>> buildWifiSettings(
  WifiSecurity security,
  String? password,
) {
  switch (security) {
    case WifiSecurity.open:
      return {};
    case WifiSecurity.wpaPersonal:
    case WifiSecurity.sae:
      if (password == null) {
        throw ArgumentError.notNull('password');
      }
      return {
        '802-11-wireless-security': {
          'key-mgmt': DBusString(security == WifiSecurity.sae ? 'sae' : 'wpa-psk'),
          'psk': DBusString(password),
        },
      };
    case WifiSecurity.enterprise:
    case WifiSecurity.wep:
      throw UnsupportedError('$security cannot be configured from quick settings');
  }
}

DBusDict _settingsToDBus(Map<String, Map<String, DBusValue>> settings) => DBusDict(
      DBusSignature.string,
      DBusSignature('a{sv}'),
      {
        for (final entry in settings.entries)
          DBusString(entry.key): DBusDict.stringVariant(entry.value),
      },
    );

/// Outcome of a connection attempt.
enum ConnectResult { connected, failed, timedOut }

/// Thin client for the NetworkManager D-Bus API (version 1.x).
class NetworkManagerClient {
  static const String service = 'org.freedesktop.NetworkManager';
  static const String _nm = 'org.freedesktop.NetworkManager';
  static const String _device = 'org.freedesktop.NetworkManager.Device';
  static const String _wireless = 'org.freedesktop.NetworkManager.Device.Wireless';
  static const String _ap = 'org.freedesktop.NetworkManager.AccessPoint';
  static const String _active = 'org.freedesktop.NetworkManager.Connection.Active';
  static const String _settings = 'org.freedesktop.NetworkManager.Settings';
  static const String _connection = 'org.freedesktop.NetworkManager.Settings.Connection';

  static const int _deviceTypeWifi = 2;
  static const int _activeStateActivated = 2;
  static const int _activeStateDeactivated = 4;

  final Bus _bus;
  late final BusObject manager = _bus.object(service, '/org/freedesktop/NetworkManager');

  NetworkManagerClient(this._bus);

  BusObject object(String path) => _bus.object(service, path);

  Future<NetworkState> read() async {
    final Map<String, DBusValue> props = await manager.getAllProperties(_nm);

    final String? wifiPath = await _findWifiDevice(props);
    String? primaryName;
    String? primaryType;
    final String primaryPath = props['PrimaryConnection']?.asObjectPath().value ?? '/';
    if (primaryPath != '/') {
      try {
        final Map<String, DBusValue> active = await object(primaryPath).getAllProperties(_active);
        primaryName = active['Id']?.asString();
        primaryType = active['Type']?.asString();
      } on DBusMethodResponseException {
        // The connection went away between the two calls.
      }
    }

    List<WifiNetwork> networks = const [];
    final bool wifiEnabled = props['WirelessEnabled']?.asBoolean() ?? false;
    if (wifiPath != null && wifiEnabled) {
      networks = await _readNetworks(wifiPath);
    }

    return NetworkState(
      available: true,
      wifiDevicePath: wifiPath,
      wifiEnabled: wifiEnabled,
      wifiHardwareEnabled: props['WirelessHardwareEnabled']?.asBoolean() ?? false,
      connectivity: Connectivity.fromCode(props['Connectivity']?.asUint32() ?? 0),
      primaryConnectionName: primaryName,
      primaryConnectionType: primaryType,
      networks: networks,
    );
  }

  Future<String?> _findWifiDevice(Map<String, DBusValue> managerProps) async {
    final Iterable<DBusObjectPath> devices =
        managerProps['Devices']?.asObjectPathArray() ?? const [];
    for (final DBusObjectPath path in devices) {
      final DBusValue type = await object(path.value).getProperty(_device, 'DeviceType');
      if (type.asUint32() == _deviceTypeWifi) return path.value;
    }
    return null;
  }

  Future<List<WifiNetwork>> _readNetworks(String wifiPath) async {
    final BusObject wifi = object(wifiPath);
    final Map<String, DBusValue> props = await wifi.getAllProperties(_wireless);
    final String activeAp = props['ActiveAccessPoint']?.asObjectPath().value ?? '/';
    final Iterable<DBusObjectPath> apPaths =
        props['AccessPoints']?.asObjectPathArray() ?? const [];

    final List<AccessPointInfo> aps = [];
    for (final DBusObjectPath path in apPaths) {
      try {
        final Map<String, DBusValue> ap = await object(path.value).getAllProperties(_ap);
        aps.add(
          AccessPointInfo(
            path: path.value,
            ssid: decodeSsid(ap['Ssid']?.asByteArray() ?? const []),
            strength: ap['Strength']?.asByte() ?? 0,
            security: classifySecurity(
              flags: ap['Flags']?.asUint32() ?? 0,
              wpaFlags: ap['WpaFlags']?.asUint32() ?? 0,
              rsnFlags: ap['RsnFlags']?.asUint32() ?? 0,
            ),
          ),
        );
      } on DBusMethodResponseException {
        // Access points disappear while scanning; skip them.
      }
    }
    return mergeAccessPoints(aps, activeAp);
  }

  /// Polkit: `org.freedesktop.NetworkManager.enable-disable-wifi`.
  Future<void> setWifiEnabled(bool enabled) => manager.setProperty(
        _nm,
        'WirelessEnabled',
        DBusBoolean(enabled),
        interactive: true,
      );

  Future<void> setWwanEnabled(bool enabled) => manager.setProperty(
        _nm,
        'WwanEnabled',
        DBusBoolean(enabled),
        interactive: true,
      );

  Future<void> requestScan(String wifiDevicePath) async {
    await object(wifiDevicePath).call(
      _wireless,
      'RequestScan',
      [DBusDict.stringVariant(const {})],
    );
  }

  /// Saved connection profile for [ssid], if any.
  Future<String?> findSavedConnection(String ssid) async {
    final List<DBusValue> result = await object('/org/freedesktop/NetworkManager/Settings')
        .call(_settings, 'ListConnections');
    for (final DBusObjectPath path in result.first.asObjectPathArray()) {
      try {
        final List<DBusValue> settings = await object(path.value).call(_connection, 'GetSettings');
        final Map<DBusValue, DBusValue> groups = settings.first.asDict();
        final DBusValue? wireless = groups[const DBusString('802-11-wireless')];
        if (wireless == null) continue;
        final DBusValue? ssidValue = wireless.asStringVariantDict()['ssid'];
        if (ssidValue != null && decodeSsid(ssidValue.asByteArray()) == ssid) {
          return path.value;
        }
      } on DBusMethodResponseException {
        continue;
      }
    }
    return null;
  }

  /// Connects to [network] on [wifiDevicePath]. Uses the saved profile when
  /// one exists and no new [password] is given; otherwise creates a profile.
  /// Secrets are sent only inside the D-Bus settings dictionary.
  ///
  /// A profile created here is deleted again if activation fails, so a
  /// mistyped password is not remembered.
  Future<ConnectResult> connect(
    String wifiDevicePath,
    WifiNetwork network, {
    String? password,
    Duration timeout = const Duration(seconds: 45),
  }) async {
    final String? saved = password == null ? await findSavedConnection(network.ssid) : null;

    String? createdProfile;
    final String activePath;
    if (saved != null) {
      final List<DBusValue> result = await manager.call(_nm, 'ActivateConnection', [
        DBusObjectPath(saved),
        DBusObjectPath(wifiDevicePath),
        DBusObjectPath(network.accessPointPath),
      ]);
      activePath = result.first.asObjectPath().value;
    } else {
      final List<DBusValue> result = await manager.call(_nm, 'AddAndActivateConnection', [
        _settingsToDBus(buildWifiSettings(network.security, password)),
        DBusObjectPath(wifiDevicePath),
        DBusObjectPath(network.accessPointPath),
      ]);
      createdProfile = result[0].asObjectPath().value;
      activePath = result[1].asObjectPath().value;
    }

    final ConnectResult outcome = await waitForActivation(activePath, timeout);
    if (outcome != ConnectResult.connected && createdProfile != null) {
      try {
        await object(createdProfile).call(_connection, 'Delete');
      } on DBusMethodResponseException {
        // Already gone.
      }
    }
    return outcome;
  }

  /// Waits for the active connection at [activePath] to become activated or
  /// deactivated, driven by PropertiesChanged signals (no polling).
  Future<ConnectResult> waitForActivation(String activePath, Duration timeout) async {
    final BusObject active = object(activePath);
    final Completer<ConnectResult> done = Completer();

    Future<void> check() async {
      if (done.isCompleted) return;
      try {
        final int state = (await active.getProperty(_active, 'State')).asUint32();
        if (state == _activeStateActivated && !done.isCompleted) {
          done.complete(ConnectResult.connected);
        } else if (state == _activeStateDeactivated && !done.isCompleted) {
          done.complete(ConnectResult.failed);
        }
      } on DBusMethodResponseException {
        // The object is removed when activation fails.
        if (!done.isCompleted) done.complete(ConnectResult.failed);
      }
    }

    final StreamSubscription<void> sub = active.changed.listen((_) => check());
    try {
      await check();
      return await done.future.timeout(timeout, onTimeout: () => ConnectResult.timedOut);
    } finally {
      await sub.cancel();
    }
  }
}
