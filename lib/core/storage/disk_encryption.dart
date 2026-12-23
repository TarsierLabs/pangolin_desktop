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

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:pangolin/core/process/process_runner.dart';

/// The mount points whose storage holds the system and the users' data.
/// `/boot` is left out: it is unencrypted on purpose in most setups.
const List<String> systemMountPoints = ['/', '/home', '/var', '[SWAP]'];

enum EncryptionState {
  /// On a dm-crypt device (LUKS or plain), possibly under LVM or RAID.
  encrypted,

  /// Readable by anyone with the disk.
  notEncrypted,

  /// Compressed swap in memory (zram): never written to a disk.
  inMemory,
}

/// How one system volume is stored.
@immutable
class VolumeEncryption {
  /// Where it is used: `/`, `/home`, `/var` or `[SWAP]`; several for one
  /// device (btrfs subvolumes).
  final List<String> mountPoints;

  /// The block device, e.g. `/dev/mapper/vg-root`.
  final String device;

  final EncryptionState state;

  /// `LUKS2`, `LUKS1`, `dm-crypt` (plain or another format); null when not
  /// encrypted.
  final String? scheme;

  /// The device the encryption sits on, e.g. `/dev/nvme0n1p3`.
  final String? encryptedDevice;

  const VolumeEncryption({
    required this.mountPoints,
    required this.device,
    required this.state,
    this.scheme,
    this.encryptedDevice,
  });

  bool get isSwap => mountPoints.contains('[SWAP]');

  @override
  bool operator ==(Object other) =>
      other is VolumeEncryption &&
      listEquals(other.mountPoints, mountPoints) &&
      other.device == device &&
      other.state == state &&
      other.scheme == scheme &&
      other.encryptedDevice == encryptedDevice;

  @override
  int get hashCode => Object.hash(Object.hashAll(mountPoints), device, state, scheme, encryptedDevice);

  @override
  String toString() => 'VolumeEncryption($mountPoints, $device, $state, $scheme, $encryptedDevice)';
}

/// The system volumes from `lsblk --json --inverse --output
/// NAME,PATH,TYPE,FSTYPE,FSVER,MOUNTPOINTS`. With `--inverse`, each
/// top-level device is one that is used (mounted, swap) and its children
/// are the devices it is built on, down to the disk, so LVM on LUKS and
/// LUKS on RAID are followed whole. Unparseable input gives an empty list.
List<VolumeEncryption> parseLsblkInverse(String json) {
  final Object? root;
  try {
    root = jsonDecode(json);
  } on FormatException {
    return const [];
  }
  final Object? devices = root is Map ? root['blockdevices'] : null;
  if (devices is! List) return const [];

  String? str(Map<dynamic, dynamic> d, String key) {
    final Object? v = d[key];
    return v is String && v.isNotEmpty ? v : null;
  }

  List<Map<dynamic, dynamic>> children(Map<dynamic, dynamic> d) => [
        for (final Object? c in d['children'] is List ? d['children'] as List : const [])
          if (c is Map) c
      ];

  // The first crypt device on the way down and what it sits on.
  ({Map<dynamic, dynamic> crypt, Map<dynamic, dynamic>? below})? findCrypt(Map<dynamic, dynamic> d, int depth) {
    if (depth > 16) return null;
    if (str(d, 'type') == 'crypt') {
      final List<Map<dynamic, dynamic>> c = children(d);
      return (crypt: d, below: c.isEmpty ? null : c.first);
    }
    for (final Map<dynamic, dynamic> c in children(d)) {
      final found = findCrypt(c, depth + 1);
      if (found != null) return found;
    }
    return null;
  }

  final List<VolumeEncryption> result = [];
  final Set<String> seen = {};
  for (final Object? entry in devices) {
    if (entry is! Map) continue;
    final Object? mp = entry['mountpoints'] ?? entry['mountpoint'];
    final List<String> mounts = [
      for (final Object? m in mp is List ? mp : [mp])
        if (m is String && systemMountPoints.contains(m)) m,
    ]..sort((a, b) => systemMountPoints.indexOf(a).compareTo(systemMountPoints.indexOf(b)));
    final String? path = str(entry, 'path') ?? (str(entry, 'name') == null ? null : '/dev/${str(entry, 'name')}');
    if (mounts.isEmpty || path == null || !seen.add(path)) continue;

    final found = findCrypt(entry, 0);
    if (found != null) {
      final Map<dynamic, dynamic>? below = found.below;
      final String? fsver = below == null ? null : str(below, 'fsver');
      final bool luks = below != null && str(below, 'fstype') == 'crypto_LUKS';
      result.add(VolumeEncryption(
        mountPoints: mounts,
        device: path,
        state: EncryptionState.encrypted,
        scheme: luks ? (fsver == null ? 'LUKS' : 'LUKS$fsver') : 'dm-crypt',
        encryptedDevice: below == null ? null : str(below, 'path'),
      ));
    } else {
      final bool zram = (str(entry, 'name') ?? '').startsWith('zram');
      result.add(VolumeEncryption(
        mountPoints: mounts,
        device: path,
        state: zram ? EncryptionState.inMemory : EncryptionState.notEncrypted,
      ));
    }
  }
  int rank(VolumeEncryption v) => systemMountPoints.indexOf(v.mountPoints.first);
  result.sort((a, b) => rank(a).compareTo(rank(b)));
  return result;
}

/// Reads the encryption state of the system volumes with lsblk
/// (util-linux), which needs no privileges.
class DiskEncryptionReader {
  final ProcessRunner runner;
  final String? pathEnv;

  const DiskEncryptionReader({required this.runner, this.pathEnv});

  /// Null when lsblk is missing or fails.
  Future<List<VolumeEncryption>?> read() async {
    final String? lsblk = findExecutable('lsblk', pathEnv, runner.isExecutable);
    if (lsblk == null) return null;
    final ProcessResult r =
        await runner.run(lsblk, ['--json', '--inverse', '--output', 'NAME,PATH,TYPE,FSTYPE,FSVER,MOUNTPOINTS']);
    if (r.exitCode != 0) return null;
    return parseLsblkInverse(r.stdout.toString());
  }
}
