import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pangolin/core/storage/disk_encryption.dart';
import 'package:pangolin/settings/backends.dart';
import 'package:pangolin/settings/disk_encryption_section.dart';

import '../fakes/fake_runner.dart';

/// The Debian 13 test VM: ext4 root and swap on plain partitions.
const String plainDisk = '''
{"blockdevices": [
  {"name": "sda1", "path": "/dev/sda1", "type": "part", "fstype": "ext4", "fsver": "1.0", "mountpoints": ["/"],
   "children": [{"name": "sda", "path": "/dev/sda", "type": "disk", "fstype": null, "fsver": null, "mountpoints": []}]},
  {"name": "sda2", "path": "/dev/sda2", "type": "part", "fstype": null, "fsver": null, "mountpoints": [],
   "children": [{"name": "sda", "path": "/dev/sda", "type": "disk", "fstype": null, "fsver": null, "mountpoints": []}]},
  {"name": "sda5", "path": "/dev/sda5", "type": "part", "fstype": "swap", "fsver": "1", "mountpoints": ["[SWAP]"],
   "children": [{"name": "sda", "path": "/dev/sda", "type": "disk", "fstype": null, "fsver": null, "mountpoints": []}]}
]}
''';

/// The Debian installer's "guided, encrypted LVM": root and swap are
/// logical volumes on a LUKS2 partition; the EFI partition is plain.
const String lvmOnLuks = '''
{"blockdevices": [
  {"name": "vg-root", "path": "/dev/mapper/vg-root", "type": "lvm", "fstype": "ext4", "fsver": "1.0", "mountpoints": ["/"],
   "children": [{"name": "nvme0n1p3_crypt", "path": "/dev/mapper/nvme0n1p3_crypt", "type": "crypt", "fstype": "LVM2_member",
     "fsver": "LVM2 001", "mountpoints": [null],
     "children": [{"name": "nvme0n1p3", "path": "/dev/nvme0n1p3", "type": "part", "fstype": "crypto_LUKS", "fsver": "2",
       "mountpoints": [null],
       "children": [{"name": "nvme0n1", "path": "/dev/nvme0n1", "type": "disk", "mountpoints": [null]}]}]}]},
  {"name": "vg-swap", "path": "/dev/mapper/vg-swap", "type": "lvm", "fstype": "swap", "fsver": "1", "mountpoints": ["[SWAP]"],
   "children": [{"name": "nvme0n1p3_crypt", "path": "/dev/mapper/nvme0n1p3_crypt", "type": "crypt", "fstype": "LVM2_member",
     "children": [{"name": "nvme0n1p3", "path": "/dev/nvme0n1p3", "type": "part", "fstype": "crypto_LUKS", "fsver": "2"}]}]},
  {"name": "nvme0n1p1", "path": "/dev/nvme0n1p1", "type": "part", "fstype": "vfat", "mountpoints": ["/boot/efi"]}
]}
''';

/// Calamares with btrfs: one LUKS1 device mounted at / and /home
/// (subvolumes), a plain /var disk, zram swap and a plain dm-crypt volume.
const String mixed = '''
{"blockdevices": [
  {"name": "zram0", "path": "/dev/zram0", "type": "disk", "fstype": "swap", "mountpoints": ["[SWAP]"]},
  {"name": "luks-abc", "path": "/dev/mapper/luks-abc", "type": "crypt", "fstype": "btrfs", "mountpoints": ["/home", "/"],
   "children": [{"name": "sda2", "path": "/dev/sda2", "type": "part", "fstype": "crypto_LUKS", "fsver": "1"}]},
  {"name": "sdb1", "path": "/dev/sdb1", "type": "part", "fstype": "xfs", "mountpoints": ["/var"]},
  {"name": "plain", "path": "/dev/mapper/plain", "type": "crypt", "fstype": "ext4", "mountpoints": ["/srv"]}
]}
''';

void main() {
  group('parseLsblkInverse', () {
    test('plain partitions are not encrypted', () {
      expect(parseLsblkInverse(plainDisk), const [
        VolumeEncryption(mountPoints: ['/'], device: '/dev/sda1', state: EncryptionState.notEncrypted),
        VolumeEncryption(mountPoints: ['[SWAP]'], device: '/dev/sda5', state: EncryptionState.notEncrypted),
      ]);
    });

    test('LVM on LUKS is followed down to the LUKS partition', () {
      final List<VolumeEncryption> v = parseLsblkInverse(lvmOnLuks);
      expect(v, hasLength(2));
      expect(
        v.first,
        const VolumeEncryption(
          mountPoints: ['/'],
          device: '/dev/mapper/vg-root',
          state: EncryptionState.encrypted,
          scheme: 'LUKS2',
          encryptedDevice: '/dev/nvme0n1p3',
        ),
      );
      expect(v.last.isSwap, isTrue);
      expect(v.last.state, EncryptionState.encrypted);
    });

    test('subvolumes, zram, other disks; ordered root first', () {
      final List<VolumeEncryption> v = parseLsblkInverse(mixed);
      expect(v.map((e) => e.mountPoints), [
        ['/', '/home'],
        ['/var'],
        ['[SWAP]'],
      ]);
      expect(v[0].scheme, 'LUKS1');
      expect(v[1].state, EncryptionState.notEncrypted);
      expect(v[2].state, EncryptionState.inMemory);
    });

    test('a crypt device that is not LUKS is reported as dm-crypt', () {
      const String json = '{"blockdevices": [{"name": "c", "path": "/dev/mapper/c", "type": "crypt", '
          '"mountpoints": ["/"], "children": [{"name": "sda1", "path": "/dev/sda1", "type": "part", "fstype": null}]}]}';
      expect(parseLsblkInverse(json).single.scheme, 'dm-crypt');
    });

    test('bad input gives nothing', () {
      for (final String bad in ['', 'nope', '[]', '{"blockdevices": 3}', '{"blockdevices": [1, null, {"name": 2}]}']) {
        expect(parseLsblkInverse(bad), isEmpty, reason: bad);
      }
    });

    test('older lsblk with a single mountpoint field', () {
      const String json = '{"blockdevices": [{"name": "sda1", "type": "part", "mountpoint": "/"}]}';
      expect(parseLsblkInverse(json).single.device, '/dev/sda1');
    });
  });

  group('DiskEncryptionReader', () {
    test('runs lsblk with fixed arguments', () async {
      final FakeRunner runner =
          FakeRunner(executables: {'/usr/bin/lsblk'}, respond: (_) => ProcessResult(1, 0, lvmOnLuks, ''));
      final List<VolumeEncryption>? v = await DiskEncryptionReader(runner: runner, pathEnv: '/usr/bin').read();
      expect(v, hasLength(2));
      expect(runner.calls.single, [
        '/usr/bin/lsblk',
        '--json',
        '--inverse',
        '--output',
        'NAME,PATH,TYPE,FSTYPE,FSVER,MOUNTPOINTS',
      ]);
    });

    test('missing or failing lsblk gives null', () async {
      expect(await DiskEncryptionReader(runner: FakeRunner(executables: {}), pathEnv: '/usr/bin').read(), isNull);
      final FakeRunner failing =
          FakeRunner(executables: {'/usr/bin/lsblk'}, respond: (_) => ProcessResult(1, 1, '', 'lsblk: failed'));
      expect(await DiskEncryptionReader(runner: failing, pathEnv: '/usr/bin').read(), isNull);
    });
  });

  group('DiskEncryptionSection', () {
    Future<void> pump(WidgetTester tester, String json) async {
      final FakeRunner runner =
          FakeRunner(executables: {'/usr/bin/lsblk'}, respond: (_) => ProcessResult(1, 0, json, ''));
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SettingsScope(
            backends: SettingsBackends(diskEncryption: DiskEncryptionReader(runner: runner, pathEnv: '/usr/bin')),
            child: const SingleChildScrollView(child: DiskEncryptionSection()),
          ),
        ),
      ));
      await tester.pump();
    }

    testWidgets('warns about unencrypted storage', (tester) async {
      final SemanticsHandle semantics = tester.ensureSemantics();
      await pump(tester, plainDisk);
      expect(find.text('Not all storage is encrypted'), findsOneWidget);
      expect(find.text('Not encrypted'), findsNWidgets(2));
      expect(find.text('System'), findsOneWidget);
      expect(find.text('Swap'), findsOneWidget);
      expect(find.bySemanticsLabel('System: Not encrypted'), findsOneWidget);
      semantics.dispose();
    });

    testWidgets('confirms encrypted storage with its scheme', (tester) async {
      await pump(tester, lvmOnLuks);
      expect(find.text('Your storage is encrypted'), findsOneWidget);
      expect(find.text('Encrypted'), findsNWidgets(2));
      expect(find.text('/dev/mapper/vg-root · LUKS2 · on /dev/nvme0n1p3'), findsOneWidget);
    });

    testWidgets('without the backend', (tester) async {
      await tester.pumpWidget(const MaterialApp(
        home: Scaffold(body: SettingsScope(backends: SettingsBackends.none, child: DiskEncryptionSection())),
      ));
      expect(find.textContaining('lsblk on Linux'), findsOneWidget);
    });
  });
}
