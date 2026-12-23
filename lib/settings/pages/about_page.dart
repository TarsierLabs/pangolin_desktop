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
import 'package:pangolin/core/system/system_info.dart';
import 'package:pangolin/settings/backends.dart';
import 'package:pangolin/settings/widgets.dart';

/// Shown above the licence list. Matches NOTICE.
const String tarsierLegalese = 'Licensed under the Apache License, Version 2.0.\n'
    'Derived from Pangolin Desktop by the dahliaOS Authors.';

/// Device name and what the system reports about itself. Nothing here is
/// hard-coded: missing values are left out.
class AboutPage extends StatefulWidget {
  const AboutPage({super.key});

  @override
  State<AboutPage> createState() => _AboutPageState();
}

class _AboutPageState extends State<AboutPage> {
  SettingsBackends? _backends;
  SystemInfo? _info;
  HostInfo? _host;
  bool _loaded = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final SettingsBackends backends = SettingsScope.of(context);
    if (backends == _backends) return;
    _backends = backends;
    _load();
  }

  Future<void> _load() async {
    final SettingsBackends backends = _backends!;
    SystemInfo? info;
    HostInfo? host;
    try {
      info = await backends.systemInfo?.load();
    } catch (_) {
      info = null;
    }
    try {
      host = await backends.hostname?.read();
    } catch (_) {
      host = null; // hostnamed not running (containers)
    }
    if (!mounted) return;
    setState(() {
      _info = info;
      _host = host;
      _loaded = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    final SystemInfo? info = _info;
    final HostInfo? host = _host;
    final List<Widget> device = [
      if (host != null)
        SettingsValueTile(
          'Device name',
          host.displayName,
          trailing: IconButton(
            tooltip: 'Rename',
            icon: const Icon(Icons.edit_rounded),
            onPressed: () => _rename(host),
          ),
        ),
      if (host?.vendor != null || host?.model != null)
        SettingsValueTile(
          'Hardware',
          [host?.vendor, host?.model].whereType<String>().join(' '),
        ),
      if (info?.cpu != null)
        SettingsValueTile(
          'Processor',
          info!.cpu!.threads > 0
              ? '${info.cpu!.model} × ${info.cpu!.threads}'
              : info.cpu!.model,
        ),
      if (info?.memoryBytes != null)
        SettingsValueTile('Memory', formatBytes(info!.memoryBytes!)),
    ];
    final List<Widget> software = [
      if (info?.osName != null) SettingsValueTile('Operating system', info!.osName!),
      if (info?.osVersion != null &&
          !(info!.osName ?? '').contains(info.osVersion!))
        SettingsValueTile('Version', info.osVersion!),
      if (info?.kernel != null) SettingsValueTile('Kernel', info!.kernel!),
      if (info?.osUrl != null) SettingsValueTile('Website', info!.osUrl!),
    ];
    return SettingsPage(
      title: 'About',
      children: [
        if (!_loaded)
          const SettingsSection(
            children: [ListTile(leading: SmallProgress(), title: Text('Loading…'))],
          )
        else if (device.isEmpty && software.isEmpty)
          const SettingsSection(
            children: [
              SettingsMessage('This system does not report any details.'),
            ],
          )
        else ...[
          if (device.isNotEmpty)
            SettingsSection(title: 'Device', children: device),
          if (software.isNotEmpty)
            SettingsSection(title: 'Software', children: software),
        ],
        SettingsSection(
          title: 'Tarsier Desktop',
          children: [
            ListTile(
              leading: const Icon(Icons.description_outlined),
              title: const Text('Open-source licences'),
              subtitle: const Text('Licences of the software Tarsier Desktop is built from'),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => showLicensePage(
                context: context,
                applicationName: 'Tarsier Desktop',
                applicationLegalese: tarsierLegalese,
              ),
            ),
          ],
        ),
      ],
    );
  }

  Future<void> _rename(HostInfo host) async {
    final String? name = await showDialog<String>(
      context: context,
      builder: (_) => RenameDeviceDialog(initial: host.displayName),
    );
    if (name == null || !mounted) return;
    final bool ok = await runSettingsAction(
      context,
      'rename the device',
      () => _backends!.hostname!.rename(name),
    );
    if (ok) await _load();
  }
}

class RenameDeviceDialog extends StatefulWidget {
  final String initial;

  const RenameDeviceDialog({required this.initial, super.key});

  @override
  State<RenameDeviceDialog> createState() => _RenameDeviceDialogState();
}

class _RenameDeviceDialogState extends State<RenameDeviceDialog> {
  late final TextEditingController _controller =
      TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final String hostname = staticHostnameFor(_controller.text.trim());
    final bool valid = isValidStaticHostname(hostname);
    void submit() {
      if (valid) Navigator.of(context).pop(_controller.text.trim());
    }

    return AlertDialog(
      title: const Text('Rename this device'),
      content: TextField(
        controller: _controller,
        autofocus: true,
        maxLength: 64,
        onChanged: (_) => setState(() {}),
        onSubmitted: (_) => submit(),
        decoration: InputDecoration(
          labelText: 'Device name', hintText: 'Device name',
          helperText: valid ? 'Network name: $hostname' : null,
          errorText: valid || _controller.text.isEmpty
              ? null
              : 'Use letters or digits',
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: valid ? submit : null,
          child: const Text('Rename'),
        ),
      ],
    );
  }
}
