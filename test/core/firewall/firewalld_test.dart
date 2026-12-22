import 'package:dbus/dbus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pangolin/core/firewall/firewalld.dart';

import '../fakes/fake_bus.dart';

const String fwPath = FirewalldClient.path;
const String zoneIface = FirewalldClient.zoneInterface;

DBusMethodResponseException dbusError(String name, [String? message]) => DBusMethodResponseException(
      DBusMethodErrorResponse(name, [if (message != null) DBusString(message)]),
    );

/// A fake firewalld with zone "public" allowing ssh and dhcpv6-client.
class FakeFirewall {
  final FakeBus bus = FakeBus();
  String unitState = 'enabled';
  bool installed = true;
  bool panic = false;
  final List<String> services = ['ssh', 'dhcpv6-client'];
  String defaultZone = 'public';
  DBusMethodResponseException? failRuntimeAdd;

  FakeFirewall({bool running = true}) {
    if (running) bus.setProps(fwPath, FirewalldClient.mainInterface, {'state': const DBusString('RUNNING')});
    bus.onCall = (path, interface, method, args) {
      switch (method) {
        case 'GetUnitFileState':
          if (!installed) throw dbusError('org.freedesktop.systemd1.NoSuchUnit', 'No such file');
          return [DBusString(unitState)];
        case 'getDefaultZone':
          return [DBusString(defaultZone)];
        case 'getZones':
          return [
            DBusArray.string(['work', 'home', 'public'])
          ];
        case 'getActiveZones':
          return [
            DBusDict(DBusSignature('s'), DBusSignature('a{sas}'), {
              const DBusString('public'): DBusDict(DBusSignature('s'), DBusSignature('as'), {
                const DBusString('interfaces'): DBusArray.string(['enp1s0', 'wlp2s0']),
              }),
            }),
          ];
        case 'getServices':
          return [DBusArray.string(services)];
        case 'listServices':
          return [
            DBusArray.string(['ssh', 'http', 'https', 'dhcpv6-client', 'samba'])
          ];
        case 'queryPanicMode':
          return [DBusBoolean(panic)];
        case 'getZoneByName':
          return [DBusObjectPath('/org/fedoraproject/FirewallD1/config/zone/3')];
        case 'addService' when interface == zoneIface:
          if (failRuntimeAdd != null) throw failRuntimeAdd!;
          services.add(args[1].asString());
          return [args[0]];
      }
      return const [];
    };
  }
}

void main() {
  test('names are checked before they reach the bus', () {
    expect(isValidFirewallName('ssh'), isTrue);
    expect(isValidFirewallName('dhcpv6-client'), isTrue);
    expect(isValidFirewallName('../x'), isFalse);
    expect(isValidFirewallName(''), isFalse);
    expect(isValidFirewallName('a b'), isFalse);
  });

  test('not installed, stopped, running', () async {
    final FakeFirewall none = FakeFirewall(running: false)..installed = false;
    expect((await FirewalldClient(none.bus).read()).service, FirewallService.notInstalled);

    final FakeFirewall stopped = FakeFirewall(running: false)..unitState = 'disabled';
    final FirewallState s = await FirewalldClient(stopped.bus).read();
    expect(s.service, FirewallService.stopped);
    expect(s.enabledAtBoot, isFalse);
  });

  test('reads zones, interfaces, services and panic mode', () async {
    final FirewallState s = await FirewalldClient(FakeFirewall().bus).read();
    expect(s.running, isTrue);
    expect(s.enabledAtBoot, isTrue);
    expect(s.defaultZone, 'public');
    expect(s.zones, ['home', 'public', 'work']);
    expect(s.activeZones, {
      'public': ['enp1s0', 'wlp2s0'],
    });
    expect(s.allowedServices, ['dhcpv6-client', 'ssh']);
    expect(s.knownServices, contains('samba'));
    expect(s.panic, isFalse);
  });

  test('allowing a service changes permanent and runtime config, interactively', () async {
    final FakeFirewall f = FakeFirewall();
    await FirewalldClient(f.bus).setServiceAllowed('public', 'samba', allowed: true);
    final calls = f.bus.calls.where((c) => c.method == 'addService').toList();
    expect(calls.map((c) => c.path), ['/org/fedoraproject/FirewallD1/config/zone/3', fwPath]);
    expect(calls.first.args.single.asString(), 'samba');
    expect(calls.last.args.map((a) => a.toNative()), ['public', 'samba', 0]);
    expect(calls.every((c) => c.interactive), isTrue);

    await FirewalldClient(f.bus).setServiceAllowed('public', 'ssh', allowed: false);
    final remove = f.bus.calls.where((c) => c.method == 'removeService').toList();
    expect(remove.last.args.map((a) => a.toNative()), ['public', 'ssh']);
  });

  test('"already enabled" is not a failure; other errors are', () async {
    final FakeFirewall f = FakeFirewall()
      ..failRuntimeAdd = dbusError('org.fedoraproject.FirewallD1.Exception', 'ALREADY_ENABLED: ssh');
    await FirewalldClient(f.bus).setServiceAllowed('public', 'ssh', allowed: true);
    f.failRuntimeAdd = dbusError('org.fedoraproject.FirewallD1.Exception', 'INVALID_SERVICE: nope');
    await expectLater(
      FirewalldClient(f.bus).setServiceAllowed('public', 'nope', allowed: true),
      throwsA(isA<DBusMethodResponseException>()),
    );
  });

  test('invalid names are refused without a call', () async {
    final FakeFirewall f = FakeFirewall();
    await expectLater(
      FirewalldClient(f.bus).setServiceAllowed('public', '../../etc', allowed: true),
      throwsArgumentError,
    );
    await expectLater(FirewalldClient(f.bus).setDefaultZone('pub lic'), throwsArgumentError);
    expect(f.bus.calls, isEmpty);
  });

  test('turning on enables and starts the unit; off stops and disables it', () async {
    final FakeFirewall f = FakeFirewall();
    await FirewalldClient(f.bus).setEnabled(true);
    expect(f.bus.calls.map((c) => c.method), ['EnableUnitFiles', 'Reload', 'StartUnit']);
    expect(f.bus.calls.first.args.first.asStringArray(), ['firewalld.service']);
    expect(f.bus.calls.every((c) => c.interactive), isTrue);
    f.bus.calls.clear();
    await FirewalldClient(f.bus).setEnabled(false);
    expect(f.bus.calls.map((c) => c.method), ['StopUnit', 'DisableUnitFiles', 'Reload']);
  });

  test('zone and panic mode', () async {
    final FakeFirewall f = FakeFirewall();
    final FirewalldClient c = FirewalldClient(f.bus);
    await c.setDefaultZone('home');
    await c.setPanic(true);
    await c.setPanic(false);
    expect(f.bus.calls.map((x) => '${x.method}${x.args.map((a) => a.toNative()).toList()}'),
        ['setDefaultZone[home]', 'enablePanicMode[]', 'disablePanicMode[]']);
  });

  test('changed fires on firewalld signals', () async {
    final FakeFirewall f = FakeFirewall();
    int n = 0;
    final sub = FirewalldClient(f.bus).changed.listen((_) => n++);
    f.bus.emitSignal(fwPath, zoneIface, 'ServiceAdded', [const DBusString('public'), const DBusString('http')]);
    f.bus.emitSignal(fwPath, FirewalldClient.mainInterface, 'Reloaded');
    await Future<void>.delayed(Duration.zero);
    expect(n, 2);
    await sub.cancel();
  });
}
