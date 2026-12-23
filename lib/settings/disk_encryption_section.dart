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
import 'package:pangolin/core/storage/disk_encryption.dart';
import 'package:pangolin/settings/backends.dart';
import 'package:pangolin/settings/widgets.dart';

/// Whether the system disk, home, /var and swap are encrypted. Read-only:
/// encryption is chosen when installing.
class DiskEncryptionSection extends StatefulWidget {
  const DiskEncryptionSection({super.key});

  @override
  State<DiskEncryptionSection> createState() => _DiskEncryptionSectionState();
}

class _DiskEncryptionSectionState extends State<DiskEncryptionSection> {
  DiskEncryptionReader? _reader;
  List<VolumeEncryption>? _volumes;
  bool _loaded = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final DiskEncryptionReader? reader = SettingsScope.of(context).diskEncryption;
    if (reader == _reader) return;
    _reader = reader;
    _load();
  }

  Future<void> _load() async {
    final DiskEncryptionReader? reader = _reader;
    if (reader == null) return;
    List<VolumeEncryption>? volumes;
    try {
      volumes = await reader.read();
    } catch (_) {
      volumes = null;
    }
    if (mounted) {
      setState(() {
        _volumes = volumes;
        _loaded = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return SettingsSection(title: 'Disk encryption', children: _children(context));
  }

  List<Widget> _children(BuildContext context) {
    if (_reader == null) {
      return const [SettingsMessage('Disk encryption status is read with lsblk on Linux.')];
    }
    if (!_loaded) return const [ListTile(leading: SmallProgress(), title: Text('Checking…'))];
    final List<VolumeEncryption>? volumes = _volumes;
    if (volumes == null) {
      return const [
        SettingsMessage('Could not read the disks: lsblk is missing or failed.', icon: Icons.warning_amber_rounded),
      ];
    }
    if (volumes.isEmpty) return const [SettingsMessage('No system volumes were found.')];

    final bool exposed = volumes.any((v) => v.state == EncryptionState.notEncrypted);
    return [
      ListTile(
        leading: Icon(exposed ? Icons.no_encryption_gmailerrorred_rounded : Icons.verified_user_outlined),
        title: Text(exposed ? 'Not all storage is encrypted' : 'Your storage is encrypted'),
        subtitle: Text(
          exposed
              ? 'Anyone who has the disk can read what is stored on the unencrypted parts, without your '
                  'password. Encryption is chosen when Tarsier OS is installed ("Encrypt system" in the installer).'
              : 'Your files can only be read after the disk is unlocked with its passphrase at startup.',
        ),
      ),
      for (final VolumeEncryption v in volumes) _VolumeRow(volume: v),
    ];
  }
}

class _VolumeRow extends StatelessWidget {
  final VolumeEncryption volume;

  const _VolumeRow({required this.volume});

  static String label(VolumeEncryption v) {
    String one(String m) => switch (m) {
          '/' => 'System',
          '/home' => 'Home folders',
          '/var' => 'System data (/var)',
          '[SWAP]' => 'Swap',
          _ => m,
        };
    return v.mountPoints.map(one).join(', ');
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme colors = Theme.of(context).colorScheme;
    final VolumeEncryption v = volume;
    final (IconData icon, String status, Color color) = switch (v.state) {
      EncryptionState.encrypted => (Icons.lock_rounded, 'Encrypted', colors.primary),
      EncryptionState.notEncrypted => (Icons.lock_open_rounded, 'Not encrypted', colors.error),
      EncryptionState.inMemory => (Icons.memory_rounded, 'In memory only', colors.onSurfaceVariant),
    };
    final String detail = switch (v.state) {
      EncryptionState.encrypted => [
          v.device,
          if (v.scheme != null) v.scheme!,
          if (v.encryptedDevice != null) 'on ${v.encryptedDevice}'
        ].join(' · '),
      EncryptionState.notEncrypted => v.device,
      EncryptionState.inMemory => '${v.device} · compressed swap in memory, never written to disk',
    };
    return Semantics(
      label: '${label(v)}: $status',
      container: true,
      excludeSemantics: true,
      child: ListTile(
        leading: Icon(icon),
        title: Text(label(v)),
        subtitle: Text(detail, maxLines: 1, overflow: TextOverflow.ellipsis),
        trailing: Text(
          status,
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: color, fontWeight: FontWeight.w600),
        ),
      ),
    );
  }
}
