import 'dart:convert';

import 'package:dbus/dbus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pangolin/core/network/network_manager_client.dart';

import '../fakes/fake_bus.dart';

const String nm = 'org.freedesktop.NetworkManager';
const String managerPath = '/org/freedesktop/NetworkManager';
const String wifiDev = '/org/freedesktop/NetworkManager/Devices/2';
const String ethDev = '/org/freedesktop/NetworkManager/Devices/1';

DBusArray paths(List<String> p) =>
    DBusArray.objectPath(p.map(DBusObjectPath.new));

void addAp(
  FakeBus bus,
  String path,
  String ssid,
  int strength, {
  int flags = 0,
  int wpa = 0,
  int rsn = 0,
}) {
  bus.setProps(path, '$nm.AccessPoint', {
    'Ssid': DBusArray.byte(utf8.encode(ssid)),
    'Strength': DBusByte(strength),
    'Flags': DBusUint32(flags),
    'WpaFlags': DBusUint32(wpa),
    'RsnFlags': DBusUint32(rsn),
  });
}

FakeBus networkBus({bool wifiEnabled = true, int wifiState = 100}) {
  final bus = FakeBus();
  bus.setProps(managerPath, nm, {
    'Devices': paths([ethDev, wifiDev]),
    'WirelessEnabled': DBusBoolean(wifiEnabled),
    'WirelessHardwareEnabled': const DBusBoolean(true),
    'Connectivity': const DBusUint32(4),
    'PrimaryConnection': DBusObjectPath('/active/1'),
  });
  bus.setProps(ethDev, '$nm.Device', {'DeviceType': const DBusUint32(1)});
  bus.setProps(wifiDev, '$nm.Device', {'DeviceType': const DBusUint32(2), 'State': DBusUint32(wifiState)});
  bus.setProps(wifiDev, '$nm.Device.Wireless', {
    'ActiveAccessPoint': DBusObjectPath('/ap/1'),
    // /ap/9 vanished during the scan and must be skipped.
    'AccessPoints': paths(['/ap/1', '/ap/2', '/ap/3', '/ap/9', '/ap/4']),
  });
  bus.setProps('/active/1', '$nm.Connection.Active', {
    'Id': const DBusString('Home'),
    'Type': const DBusString('802-11-wireless'),
  });
  addAp(bus, '/ap/1', 'Home', 60, flags: 1, rsn: 0x100);
  addAp(bus, '/ap/2', 'Cafe', 80);
  addAp(bus, '/ap/3', 'Home', 90, flags: 1, rsn: 0x100);
  addAp(bus, '/ap/4', '', 99);
  return bus;
}

const WifiNetwork cafeWpa = WifiNetwork(
  ssid: 'Cafe',
  strength: 80,
  security: WifiSecurity.wpaPersonal,
  active: false,
  accessPointPath: '/ap/2',
);

void main() {
  group('classifySecurity', () {
    test('open, OWE, WEP', () {
      expect(classifySecurity(flags: 0, wpaFlags: 0, rsnFlags: 0), WifiSecurity.open);
      expect(classifySecurity(flags: 0, wpaFlags: 0, rsnFlags: 0x800), WifiSecurity.open);
      expect(classifySecurity(flags: 1, wpaFlags: 0, rsnFlags: 0), WifiSecurity.wep);
    });

    test('personal, WPA3-only and transition mode', () {
      expect(classifySecurity(flags: 1, wpaFlags: 0x100, rsnFlags: 0), WifiSecurity.wpaPersonal);
      expect(classifySecurity(flags: 1, wpaFlags: 0, rsnFlags: 0x400), WifiSecurity.sae);
      expect(classifySecurity(flags: 1, wpaFlags: 0, rsnFlags: 0x500), WifiSecurity.wpaPersonal);
    });

    test('enterprise wins over everything', () {
      expect(classifySecurity(flags: 1, wpaFlags: 0, rsnFlags: 0x300), WifiSecurity.enterprise);
      expect(classifySecurity(flags: 1, wpaFlags: 0, rsnFlags: 0x2000), WifiSecurity.enterprise);
    });
  });

  test('mergeAccessPoints dedupes by SSID, drops hidden, sorts', () {
    final List<WifiNetwork> nets = mergeAccessPoints(const [
      AccessPointInfo(path: '/a', ssid: 'B', strength: 40, security: WifiSecurity.open),
      AccessPointInfo(path: '/b', ssid: 'A', strength: 40, security: WifiSecurity.open),
      AccessPointInfo(path: '/c', ssid: 'Home', strength: 20, security: WifiSecurity.sae),
      AccessPointInfo(path: '/d', ssid: 'Home', strength: 70, security: WifiSecurity.sae),
      AccessPointInfo(path: '/e', ssid: '', strength: 99, security: WifiSecurity.open),
      AccessPointInfo(path: '/f', ssid: 'Strong', strength: 95, security: WifiSecurity.open),
    ], '/c');

    expect(nets.map((n) => n.ssid), ['Home', 'Strong', 'A', 'B']);
    // Active because one of its APs is active; shows the strongest AP.
    expect(nets.first.active, isTrue);
    expect(nets.first.accessPointPath, '/d');
    expect(nets.first.strength, 70);
  });

  group('validateWifiPassword', () {
    test('WPA-PSK length and charset rules', () {
      expect(validateWifiPassword(WifiSecurity.wpaPersonal, 'short'), isNotNull);
      expect(validateWifiPassword(WifiSecurity.wpaPersonal, '12345678'), isNull);
      expect(validateWifiPassword(WifiSecurity.wpaPersonal, 'x' * 63), isNull);
      expect(validateWifiPassword(WifiSecurity.wpaPersonal, 'x' * 64), isNotNull);
      expect(validateWifiPassword(WifiSecurity.wpaPersonal, 'a' * 64), isNull, reason: 'hex PSK');
      expect(validateWifiPassword(WifiSecurity.wpaPersonal, 'pässwörd1'), isNotNull);
    });

    test('SAE needs any non-empty password; unsupported types refused', () {
      expect(validateWifiPassword(WifiSecurity.sae, ''), isNotNull);
      expect(validateWifiPassword(WifiSecurity.sae, 'x'), isNull);
      expect(validateWifiPassword(WifiSecurity.open, ''), isNull);
      expect(validateWifiPassword(WifiSecurity.enterprise, 'whatever'), isNotNull);
      expect(validateWifiPassword(WifiSecurity.wep, '12345'), isNotNull);
    });
  });

  group('buildWifiSettings', () {
    test('open needs no security section', () {
      expect(buildWifiSettings(WifiSecurity.open, null), isEmpty);
    });

    test('PSK and SAE carry the key in the settings dict', () {
      final psk = buildWifiSettings(WifiSecurity.wpaPersonal, 'secret123');
      expect(psk['802-11-wireless-security']!['key-mgmt'], const DBusString('wpa-psk'));
      expect(psk['802-11-wireless-security']!['psk'], const DBusString('secret123'));
      final sae = buildWifiSettings(WifiSecurity.sae, 'pw');
      expect(sae['802-11-wireless-security']!['key-mgmt'], const DBusString('sae'));
    });

    test('rejects missing password and unsupported types', () {
      expect(() => buildWifiSettings(WifiSecurity.wpaPersonal, null), throwsArgumentError);
      expect(() => buildWifiSettings(WifiSecurity.enterprise, 'x'), throwsUnsupportedError);
      expect(() => buildWifiSettings(WifiSecurity.wep, 'x'), throwsUnsupportedError);
    });
  });

  group('enterprise', () {
    const EnterpriseCredentials good = EnterpriseCredentials(
      method: EapMethod.peap,
      phase2: Phase2Auth.mschapv2,
      identity: ' alice ',
      password: 'pw',
      domainSuffixMatch: 'radius.example.org',
    );

    EnterpriseCredentials variant({
      EapMethod method = EapMethod.peap,
      Phase2Auth phase2 = Phase2Auth.mschapv2,
      String identity = 'alice',
      String password = 'pw',
      String domain = 'radius.example.org',
      String? anonymous,
    }) =>
        EnterpriseCredentials(
          method: method,
          phase2: phase2,
          identity: identity,
          password: password,
          domainSuffixMatch: domain,
          anonymousIdentity: anonymous,
        );

    test('validation requires identity, password and a server domain', () {
      expect(validateEnterprise(good), isNull);
      expect(validateEnterprise(variant(identity: '  ')), isNotNull);
      expect(validateEnterprise(variant(password: '')), isNotNull);
      expect(validateEnterprise(variant(domain: '')), isNotNull);
      expect(validateEnterprise(variant(domain: 'bad domain')), isNotNull);
      expect(validateEnterprise(variant(domain: '-x.org')), isNotNull);
      expect(validateEnterprise(variant(domain: 'example.org')), isNull);
      expect(validateEnterprise(variant(identity: 'a\nb')), isNotNull);
      expect(validateEnterprise(variant(anonymous: 'x\u0000')), isNotNull);
    });

    test('PAP is only allowed inside TTLS', () {
      expect(validateEnterprise(variant(phase2: Phase2Auth.pap)), isNotNull);
      expect(validateEnterprise(variant(method: EapMethod.ttls, phase2: Phase2Auth.pap)), isNull);
    });

    test('settings always validate the server certificate', () {
      final settings = buildEnterpriseSettings(good);
      expect(settings['802-11-wireless-security'], {'key-mgmt': const DBusString('wpa-eap')});
      final eap = settings['802-1x']!;
      expect(eap['eap'], DBusArray.string(['peap']));
      expect(eap['identity'], const DBusString('alice'));
      expect(eap['password'], const DBusString('pw'));
      expect(eap['phase2-auth'], const DBusString('mschapv2'));
      expect(eap['system-ca-certs'], const DBusBoolean(true));
      expect(eap['domain-suffix-match'], const DBusString('radius.example.org'));
      expect(eap.containsKey('anonymous-identity'), isFalse);

      final ttls = buildEnterpriseSettings(
        variant(method: EapMethod.ttls, phase2: Phase2Auth.pap, anonymous: 'anon@example.org'),
      )['802-1x']!;
      expect(ttls['eap'], DBusArray.string(['ttls']));
      expect(ttls['anonymous-identity'], const DBusString('anon@example.org'));
    });

    test('invalid credentials are refused before anything is sent', () {
      expect(() => buildEnterpriseSettings(variant(domain: '')), throwsArgumentError);
    });
  });

  group('hidden networks', () {
    test('validateSsid', () {
      expect(validateSsid(''), isNotNull);
      expect(validateSsid('x' * 32), isNull);
      expect(validateSsid('x' * 33), isNotNull);
      expect(validateSsid('ü' * 16), isNull, reason: '32 bytes');
      expect(validateSsid('ü' * 17), isNotNull, reason: '34 bytes');
      expect(validateSsid('a\tb'), isNotNull);
    });

    test('settings carry the SSID bytes and the hidden flag', () {
      final settings = buildHiddenWifiSettings('Lab', WifiSecurity.sae, password: 'pw');
      expect(settings['connection']!['type'], const DBusString('802-11-wireless'));
      expect(settings['connection']!['id'], const DBusString('Lab'));
      expect(settings['802-11-wireless']!['ssid'], DBusArray.byte(utf8.encode('Lab')));
      expect(settings['802-11-wireless']!['hidden'], const DBusBoolean(true));
      expect(settings['802-11-wireless-security']!['key-mgmt'], const DBusString('sae'));
    });

    test('open, enterprise and invalid input', () {
      expect(
        buildHiddenWifiSettings('Lab', WifiSecurity.open).containsKey('802-11-wireless-security'),
        isFalse,
      );
      final eap = buildHiddenWifiSettings(
        'Lab',
        WifiSecurity.enterprise,
        enterprise: const EnterpriseCredentials(
          method: EapMethod.ttls,
          phase2: Phase2Auth.mschapv2,
          identity: 'bob',
          password: 'pw',
          domainSuffixMatch: 'example.org',
        ),
      );
      expect(eap['802-1x']!['eap'], DBusArray.string(['ttls']));
      expect(() => buildHiddenWifiSettings('', WifiSecurity.open), throwsArgumentError);
      expect(() => buildHiddenWifiSettings('Lab', WifiSecurity.enterprise), throwsArgumentError);
      expect(() => buildHiddenWifiSettings('Lab', WifiSecurity.wep, password: 'x'), throwsUnsupportedError);
    });
  });

  group('NetworkManagerClient.read', () {
    test('finds the Wi-Fi device and merges access points', () async {
      final NetworkState state = await NetworkManagerClient(networkBus()).read();

      expect(state.available, isTrue);
      expect(state.wifiDevicePath, wifiDev);
      expect(state.wifiEnabled, isTrue);
      expect(state.connectivity, Connectivity.full);
      expect(state.primaryConnectionName, 'Home');
      expect(state.primaryConnectionType, '802-11-wireless');
      expect(state.networks.map((n) => n.ssid), ['Home', 'Cafe']);
      expect(state.networks.first.active, isTrue);
      expect(state.networks.first.security, WifiSecurity.wpaPersonal);
      expect(state.networks.last.security, WifiSecurity.open);
    });

    // NM sets ActiveAccessPoint as soon as it starts associating, also with
    // a wrong password (seen on the VM): that is not "Connected" yet.
    test('a network is active only once the device is activated', () async {
      for (final int state in [40, 50, 60, 70, 80, 90, 120]) {
        final NetworkState s = await NetworkManagerClient(networkBus(wifiState: state)).read();
        expect(s.networks.any((n) => n.active), isFalse, reason: 'device state $state');
      }
    });

    test('does not list networks while Wi-Fi is off', () async {
      final NetworkState state =
          await NetworkManagerClient(networkBus(wifiEnabled: false)).read();
      expect(state.hasWifi, isTrue);
      expect(state.networks, isEmpty);
    });

    test('throws when NetworkManager is absent', () {
      expect(NetworkManagerClient(FakeBus()).read(), throwsA(isA<DBusMethodResponseException>()));
    });
  });

  test('setWifiEnabled writes the property with interactive auth', () async {
    final bus = networkBus();
    await NetworkManagerClient(bus).setWifiEnabled(false);
    expect(bus.log, contains('set $managerPath WirelessEnabled=false interactive=true'));
  });

  group('NetworkManagerClient.connect', () {
    late FakeBus bus;
    late List<DBusValue> addArgs;

    void activateLater(String activePath, int finalState) {
      bus.setProps(activePath, '$nm.Connection.Active', {'State': const DBusUint32(1)});
      Future<void>.delayed(const Duration(milliseconds: 10), () {
        bus.setProps(activePath, '$nm.Connection.Active', {'State': DBusUint32(finalState)});
        bus.emitChanged(activePath);
      });
    }

    setUp(() {
      bus = networkBus();
      addArgs = [];
      bus.onCall = (path, iface, method, args) {
        switch (method) {
          case 'ListConnections':
            return [paths([])];
          case 'AddAndActivateConnection':
            addArgs = args;
            return [DBusObjectPath('/settings/9'), DBusObjectPath('/active/9')];
          default:
            return const [];
        }
      };
    });

    test('new network: password goes in the settings dict, not argv', () async {
      activateLater('/active/9', 2);
      final result = await NetworkManagerClient(bus).connect(wifiDev, cafeWpa, password: 'secret123');

      expect(result, ConnectResult.connected);
      final Map<dynamic, dynamic> settings = addArgs[0].toNative() as Map;
      final Map<dynamic, dynamic> security = settings['802-11-wireless-security'] as Map;
      expect(security['psk'], 'secret123');
      expect(addArgs[1], DBusObjectPath(wifiDev));
      expect(addArgs[2], DBusObjectPath('/ap/2'));
      expect(bus.log, isNot(contains('call /settings/9 Delete')));
    });

    test('failed activation deletes the profile it created', () async {
      activateLater('/active/9', 4);
      final result = await NetworkManagerClient(bus).connect(wifiDev, cafeWpa, password: 'wrongpass');

      expect(result, ConnectResult.failed);
      expect(bus.log, contains('call /settings/9 Delete'));
    });

    test('timeout is reported and the new profile removed', () async {
      bus.setProps('/active/9', '$nm.Connection.Active', {'State': const DBusUint32(1)});
      final result = await NetworkManagerClient(bus).connect(
        wifiDev,
        cafeWpa,
        password: 'secret123',
        timeout: const Duration(milliseconds: 30),
      );

      expect(result, ConnectResult.timedOut);
      expect(bus.log, contains('call /settings/9 Delete'));
    });

    test('saved profile is activated instead of creating a new one', () async {
      bus.onCall = (path, iface, method, args) {
        switch (method) {
          case 'ListConnections':
            return [paths(['/settings/1'])];
          case 'GetSettings':
            return [
              DBusDict(DBusSignature.string, DBusSignature('a{sv}'), {
                const DBusString('802-11-wireless'): DBusDict.stringVariant({
                  'ssid': DBusArray.byte(utf8.encode('Cafe')),
                }),
              }),
            ];
          case 'ActivateConnection':
            expect(args.first, DBusObjectPath('/settings/1'));
            return [DBusObjectPath('/active/5')];
          default:
            fail('unexpected $method');
        }
      };
      bus.setProps('/active/5', '$nm.Connection.Active', {'State': const DBusUint32(2)});

      final client = NetworkManagerClient(bus);
      expect(await client.findSavedConnection('Cafe'), '/settings/1');
      expect(await client.connect(wifiDev, cafeWpa), ConnectResult.connected);
      expect(bus.log, isNot(contains(contains('AddAndActivateConnection'))));
    });

    test('hidden network: full settings, no access point', () async {
      activateLater('/active/9', 2);
      final result = await NetworkManagerClient(bus)
          .connectHidden(wifiDev, 'Lab', WifiSecurity.wpaPersonal, password: 'secret123');

      expect(result, ConnectResult.connected);
      final Map<dynamic, dynamic> settings = addArgs[0].toNative() as Map;
      expect((settings['802-11-wireless'] as Map)['hidden'], isTrue);
      expect(
        utf8.decode(((settings['802-11-wireless'] as Map)['ssid'] as Iterable).cast<int>().toList()),
        'Lab',
      );
      expect(addArgs[2], DBusObjectPath('/'));
    });

    test('enterprise: failed login removes the profile', () async {
      activateLater('/active/9', 4);
      const network = WifiNetwork(
        ssid: 'Corp',
        strength: 70,
        security: WifiSecurity.enterprise,
        active: false,
        accessPointPath: '/ap/7',
      );
      final result = await NetworkManagerClient(bus).connectEnterprise(
        wifiDev,
        network,
        const EnterpriseCredentials(
          method: EapMethod.peap,
          phase2: Phase2Auth.mschapv2,
          identity: 'alice',
          password: 'wrong',
          domainSuffixMatch: 'corp.example',
        ),
      );

      expect(result, ConnectResult.failed);
      final Map<dynamic, dynamic> settings = addArgs[0].toNative() as Map;
      expect((settings['802-1x'] as Map)['domain-suffix-match'], 'corp.example');
      expect(addArgs[2], DBusObjectPath('/ap/7'));
      expect(bus.log, contains('call /settings/9 Delete'));
    });

    test('active connection object vanishing means failure', () async {
      final result = await NetworkManagerClient(bus)
          .waitForActivation('/active/missing', const Duration(seconds: 1));
      expect(result, ConnectResult.failed);
    });
  });
}
