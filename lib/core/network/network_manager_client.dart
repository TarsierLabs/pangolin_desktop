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

  /// 802.1X / Enterprise: needs an identity and server validation → only
  /// the Settings app can set it up.
  enterprise,

  /// WEP: obsolete and insecure; not offered.
  wep;

  bool get needsPassword => this == wpaPersonal || this == sae;
  bool get quickConnectSupported => this != enterprise && this != wep;

  /// Can be set up from the Settings app.
  bool get settingsSupported => this != wep;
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
      throw UnsupportedError('Enterprise networks need EnterpriseCredentials; '
          'use buildEnterpriseSettings');
    case WifiSecurity.wep:
      throw UnsupportedError('WEP is insecure and not supported');
  }
}

/// Outer EAP method for WPA/WPA2/WPA3 Enterprise. Only tunnelled,
/// password-based methods are offered; certificate (EAP-TLS) logins are not
/// configurable here.
enum EapMethod {
  peap('peap', 'PEAP'),
  ttls('ttls', 'TTLS');

  final String nmName;
  final String label;
  const EapMethod(this.nmName, this.label);

  /// Inner methods that are valid inside this tunnel.
  List<Phase2Auth> get phase2Methods => switch (this) {
        EapMethod.peap => const [Phase2Auth.mschapv2],
        EapMethod.ttls => const [Phase2Auth.mschapv2, Phase2Auth.pap],
      };
}

/// Inner (phase 2) authentication inside the TLS tunnel.
enum Phase2Auth {
  mschapv2('mschapv2', 'MSCHAPv2'),
  pap('pap', 'PAP');

  final String nmName;
  final String label;
  const Phase2Auth(this.nmName, this.label);
}

/// Login details for an 802.1X network.
///
/// The server certificate is always validated against the system CA store,
/// and [domainSuffixMatch] is mandatory, so that a rogue access point with
/// any CA-signed certificate cannot collect the password. There is
/// deliberately no "do not validate" option.
class EnterpriseCredentials {
  final EapMethod method;
  final Phase2Auth phase2;
  final String identity;
  final String password;

  /// Outer identity sent before the tunnel is up; null sends [identity].
  final String? anonymousIdentity;

  /// e.g. `radius.example.org`: the server certificate's name must end in it.
  final String domainSuffixMatch;

  const EnterpriseCredentials({
    required this.method,
    required this.phase2,
    required this.identity,
    required this.password,
    required this.domainSuffixMatch,
    this.anonymousIdentity,
  });
}

final RegExp _domainPattern = RegExp(
  r'^(?=.{1,253}$)([A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?)(\.[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?)*$',
);

/// Returns a user-facing problem with [c], or null if it is acceptable.
String? validateEnterprise(EnterpriseCredentials c) {
  if (!c.method.phase2Methods.contains(c.phase2)) {
    return '${c.phase2.label} cannot be used with ${c.method.label}.';
  }
  if (c.identity.trim().isEmpty) return 'Enter your user name.';
  if (c.identity.contains(RegExp(r'[\x00-\x1F]'))) {
    return 'The user name contains unsupported characters.';
  }
  final String? anonymous = c.anonymousIdentity;
  if (anonymous != null && anonymous.contains(RegExp(r'[\x00-\x1F]'))) {
    return 'The anonymous identity contains unsupported characters.';
  }
  if (c.password.isEmpty) return 'Enter your password.';
  if (c.domainSuffixMatch.isEmpty) {
    return 'Enter the authentication server domain. Your organisation can '
        'tell you what it is.';
  }
  if (!_domainPattern.hasMatch(c.domainSuffixMatch)) {
    return 'Enter a domain name such as radius.example.org.';
  }
  return null;
}

/// `802-11-wireless-security` and `802-1x` settings for [c]. Throws an
/// [ArgumentError] when [validateEnterprise] would reject [c].
Map<String, Map<String, DBusValue>> buildEnterpriseSettings(EnterpriseCredentials c) {
  final String? problem = validateEnterprise(c);
  if (problem != null) throw ArgumentError(problem);
  final String? anonymous = c.anonymousIdentity?.trim();
  return {
    '802-11-wireless-security': {'key-mgmt': const DBusString('wpa-eap')},
    '802-1x': {
      'eap': DBusArray.string([c.method.nmName]),
      'identity': DBusString(c.identity.trim()),
      'password': DBusString(c.password),
      'phase2-auth': DBusString(c.phase2.nmName),
      if (anonymous != null && anonymous.isNotEmpty)
        'anonymous-identity': DBusString(anonymous),
      'system-ca-certs': const DBusBoolean(true),
      'domain-suffix-match': DBusString(c.domainSuffixMatch),
    },
  };
}

/// Returns a user-facing problem with a typed-in [ssid], or null. SSIDs are
/// 1–32 bytes; they are sent as UTF-8.
String? validateSsid(String ssid) {
  if (ssid.isEmpty) return 'Enter the network name.';
  if (utf8.encode(ssid).length > 32) return 'Network names are at most 32 bytes long.';
  if (ssid.contains(RegExp(r'[\x00-\x1F]'))) {
    return 'The network name contains unsupported characters.';
  }
  return null;
}

/// Full settings for a network that does not broadcast its name. With no
/// access point to copy from, NetworkManager needs the SSID, and `hidden`
/// makes it probe for the network directly.
Map<String, Map<String, DBusValue>> buildHiddenWifiSettings(
  String ssid,
  WifiSecurity security, {
  String? password,
  EnterpriseCredentials? enterprise,
}) {
  final String? problem = validateSsid(ssid);
  if (problem != null) throw ArgumentError(problem);
  final Map<String, Map<String, DBusValue>> securitySettings;
  if (security == WifiSecurity.enterprise) {
    if (enterprise == null) throw ArgumentError.notNull('enterprise');
    securitySettings = buildEnterpriseSettings(enterprise);
  } else {
    securitySettings = buildWifiSettings(security, password);
  }
  return {
    'connection': {
      'id': DBusString(ssid),
      'type': const DBusString('802-11-wireless'),
    },
    '802-11-wireless': {
      'ssid': DBusArray.byte(utf8.encode(ssid)),
      'mode': const DBusString('infrastructure'),
      'hidden': const DBusBoolean(true),
    },
    ...securitySettings,
  };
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
  static const int _deviceStateActivated = 100;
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
    // ActiveAccessPoint is set as soon as the device starts associating,
    // also with a wrong password; a network counts as connected only once
    // the device is activated.
    final int deviceState = (await wifi.getProperty(_device, 'State')).asUint32();
    final String activeAp =
        deviceState == _deviceStateActivated ? props['ActiveAccessPoint']?.asObjectPath().value ?? '/' : '/';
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

    if (saved != null) {
      final List<DBusValue> result = await manager.call(_nm, 'ActivateConnection', [
        DBusObjectPath(saved),
        DBusObjectPath(wifiDevicePath),
        DBusObjectPath(network.accessPointPath),
      ]);
      return await waitForActivation(result.first.asObjectPath().value, timeout);
    }
    return await _addAndActivate(
      buildWifiSettings(network.security, password),
      wifiDevicePath,
      network.accessPointPath,
      timeout,
    );
  }

  /// Creates a profile for the visible Enterprise [network] and connects.
  /// Like [connect], the profile is removed again if it does not connect.
  Future<ConnectResult> connectEnterprise(
    String wifiDevicePath,
    WifiNetwork network,
    EnterpriseCredentials credentials, {
    Duration timeout = const Duration(seconds: 60),
  }) =>
      _addAndActivate(
        buildEnterpriseSettings(credentials),
        wifiDevicePath,
        network.accessPointPath,
        timeout,
      );

  /// Creates a profile for a hidden network called [ssid] and connects.
  Future<ConnectResult> connectHidden(
    String wifiDevicePath,
    String ssid,
    WifiSecurity security, {
    String? password,
    EnterpriseCredentials? enterprise,
    Duration timeout = const Duration(seconds: 60),
  }) =>
      _addAndActivate(
        buildHiddenWifiSettings(ssid, security, password: password, enterprise: enterprise),
        wifiDevicePath,
        // No access point to copy from: NM picks one that answers a probe.
        '/',
        timeout,
      );

  Future<ConnectResult> _addAndActivate(
    Map<String, Map<String, DBusValue>> settings,
    String wifiDevicePath,
    String specificObject,
    Duration timeout,
  ) async {
    final List<DBusValue> result = await manager.call(_nm, 'AddAndActivateConnection', [
      _settingsToDBus(settings),
      DBusObjectPath(wifiDevicePath),
      DBusObjectPath(specificObject),
    ]);
    final String createdProfile = result[0].asObjectPath().value;
    final String activePath = result[1].asObjectPath().value;

    final ConnectResult outcome = await waitForActivation(activePath, timeout);
    if (outcome != ConnectResult.connected) {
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
