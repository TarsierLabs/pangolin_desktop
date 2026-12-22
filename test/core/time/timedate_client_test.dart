import 'package:dbus/dbus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pangolin/core/time/timedate_client.dart';

import '../fakes/fake_bus.dart';

void main() {
  late FakeBus bus;
  late List<String> calls;
  late Map<String, String> files;
  late TimedateClient client;

  setUp(() {
    bus = FakeBus()
      ..setProps(timedatePath, timedateInterface, {
        'Timezone': const DBusString('Europe/Berlin'),
        'CanNTP': const DBusBoolean(true),
        'NTP': const DBusBoolean(true),
        'NTPSynchronized': const DBusBoolean(false),
        'LocalRTC': const DBusBoolean(false),
      });
    calls = [];
    files = {};
    bus.onCall = (path, iface, method, args) {
      calls.add('$method ${args.map((a) => a.toNative()).join(',')}');
      if (method == 'ListTimezones') {
        return [DBusArray.string(['Europe/Berlin', 'America/New_York'])];
      }
      return const [];
    };
    client = TimedateClient(bus, read: (p) async => files[p]);
  });

  test('reads the settings', () async {
    final TimeSettings s = await client.read();
    expect(s.timezone, 'Europe/Berlin');
    expect(s.canNtp, isTrue);
    expect(s.ntp, isTrue);
    expect(s.synchronized, isFalse);
    expect(s.canSetTime, isFalse); // NTP owns the clock
  });

  test('writes are interactive (polkit may prompt)', () async {
    await client.setTimezone('Asia/Manila');
    await client.setNtp(false);
    final DateTime t = DateTime.utc(2026, 12, 22, 10);
    await client.setTime(t);
    expect(calls, [
      'SetTimezone Asia/Manila,true',
      'SetNTP false,true',
      'SetTime ${t.microsecondsSinceEpoch},false,true',
    ]);
  });

  test('ListTimezones, sorted', () async {
    expect(await client.listTimezones(), ['America/New_York', 'Europe/Berlin']);
  });

  test('falls back to zone1970.tab on older systemd', () async {
    bus.onCall = (path, iface, method, args) => throw DBusMethodResponseException(
          DBusMethodErrorResponse.unknownMethod(),
        );
    files['/usr/share/zoneinfo/zone1970.tab'] = '# comment\n'
        'DE,DK\t+5230+01322\tEurope/Berlin\n'
        'PH\t+1435+12100\tAsia/Manila\n'
        'bad line\n';
    expect(await client.listTimezones(), ['Asia/Manila', 'Europe/Berlin']);
  });
}
