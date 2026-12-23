import 'package:dbus/dbus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pangolin/core/system/system_info.dart';

import '../fakes/fake_bus.dart';

void main() {
  group('os-release', () {
    test('parses quoted, unquoted and escaped values; skips the rest', () {
      final Map<String, String> os = parseOsRelease(
        '# comment\n'
        'PRETTY_NAME="Debian GNU/Linux 13 (trixie)"\n'
        'NAME=Debian\n'
        "VERSION_ID='13'\n"
        r'HOME_URL="https://www.debian.org/ \"x\""' '\n'
        'not a line\n'
        'lower=ignored\n',
      );
      expect(os['PRETTY_NAME'], 'Debian GNU/Linux 13 (trixie)');
      expect(os['NAME'], 'Debian');
      expect(os['VERSION_ID'], '13');
      expect(os['HOME_URL'], 'https://www.debian.org/ "x"');
      expect(os.containsKey('lower'), isFalse);
    });
  });

  group('cpuinfo', () {
    test('x86: model name and logical CPU count', () {
      final CpuInfo cpu = parseCpuInfo(
        'processor\t: 0\nmodel name\t: AMD Ryzen 7 5800U\n\n'
        'processor\t: 1\nmodel name\t: AMD Ryzen 7 5800U\n',
      )!;
      expect(cpu.model, 'AMD Ryzen 7 5800U');
      expect(cpu.threads, 2);
    });

    test('ARM: falls back to Model, and to a neutral name', () {
      expect(
        parseCpuInfo('processor : 0\nModel : Raspberry Pi 5 Model B\n')!.model,
        'Raspberry Pi 5 Model B',
      );
      expect(parseCpuInfo('processor : 0\nCPU part : 0xd0b\n')!.model,
          'Unknown processor');
      expect(parseCpuInfo(''), isNull);
    });
  });

  test('meminfo and byte formatting', () {
    expect(parseMemTotal('MemTotal:       16183772 kB\nMemFree: 1 kB\n'),
        16183772 * 1024);
    expect(parseMemTotal('nothing'), isNull);
    expect(formatBytes(16183772 * 1024), '15.4 GiB');
    expect(formatBytes(512), '512 B');
    expect(formatBytes(1536), '1.5 KiB');
  });

  test('SystemInfoReader uses only what the files say', () async {
    final Map<String, String> files = {
      '/usr/lib/os-release': 'NAME="Tarsier"\nVERSION="1.0"\n',
      '/proc/sys/kernel/osrelease': '6.12.9-amd64\n',
      '/proc/meminfo': 'MemTotal: 2048 kB\n',
    };
    final SystemInfo info =
        await SystemInfoReader(read: (p) async => files[p]).load();
    expect(info.osName, 'Tarsier'); // /etc/os-release missing → /usr/lib
    expect(info.osVersion, '1.0');
    expect(info.kernel, '6.12.9-amd64');
    expect(info.cpu, isNull);
    expect(info.memoryBytes, 2048 * 1024);
  });

  group('hostname', () {
    test('static names follow RFC 1123 labels', () {
      expect(isValidStaticHostname('tarsier-laptop'), isTrue);
      expect(isValidStaticHostname('a.b-c.d'), isTrue);
      expect(isValidStaticHostname(''), isFalse);
      expect(isValidStaticHostname('-bad'), isFalse);
      expect(isValidStaticHostname('bad-'), isFalse);
      expect(isValidStaticHostname('has space'), isFalse);
      expect(isValidStaticHostname('x' * 65), isFalse);
    });

    test('pretty names map to static names', () {
      expect(staticHostnameFor("Ana's Laptop"), 'ana-s-laptop');
      expect(staticHostnameFor('  --Work PC!! '), 'work-pc');
      expect(staticHostnameFor('日本'), '');
    });

    test('HostnameClient reads hostnamed and renames interactively', () async {
      final FakeBus bus = FakeBus()
        ..setProps(hostnamePath, hostnameInterface, {
          'Hostname': const DBusString('debian'),
          'StaticHostname': const DBusString('debian'),
          'PrettyHostname': const DBusString(''),
          'Chassis': const DBusString('laptop'),
          'HardwareVendor': const DBusString('LENOVO'),
          'HardwareModel': const DBusString(''),
        });
      final List<String> calls = [];
      bus.onCall = (path, iface, method, args) {
        calls.add('$method ${args.map((a) => a.toNative()).join(',')}');
        return const [];
      };
      final HostnameClient client = HostnameClient(bus);

      final HostInfo host = await client.read();
      expect(host.displayName, 'debian');
      expect(host.vendor, 'LENOVO');
      expect(host.model, isNull);
      expect(host.chassis, 'laptop');

      await client.rename(' Work Laptop ');
      expect(calls, [
        'SetPrettyHostname Work Laptop,true',
        'SetStaticHostname work-laptop,true',
      ]);
      expect(() => client.rename('!!!'), throwsArgumentError);
    });
  });
}
