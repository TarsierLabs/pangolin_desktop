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

import 'package:flutter/material.dart';
import 'package:pangolin/core/dbus/errors.dart';
import 'package:pangolin/core/firewall/firewalld.dart';
import 'package:pangolin/settings/backends.dart';
import 'package:pangolin/settings/widgets.dart';

/// Short explanations of common firewalld services.
const Map<String, String> _serviceHints = {
  'ssh': 'Remote login (SSH)',
  'http': 'Web server',
  'https': 'Secure web server',
  'samba': 'Windows file sharing (Samba)',
  'samba-client': 'Browsing Windows shares',
  'mdns': 'Finding printers and devices on the network',
  'ipp': 'Sharing printers',
  'ipp-client': 'Network printing',
  'dhcpv6-client': 'Automatic IPv6 addresses',
  'kdeconnect': 'Phone integration (KDE Connect)',
  'cockpit': 'Web administration (Cockpit)',
  'vnc-server': 'Remote desktop (VNC)',
  'rdp': 'Remote desktop (RDP)',
  'syncthing': 'File synchronisation (Syncthing)',
};

/// The firewall, through firewalld. Every change is authorized by polkit.
class FirewallPage extends StatefulWidget {
  const FirewallPage({super.key});

  @override
  State<FirewallPage> createState() => _FirewallPageState();
}

class _FirewallPageState extends State<FirewallPage> {
  FirewalldClient? _client;
  FirewallState? _state;
  String? _error;
  bool _busy = false;
  StreamSubscription<void>? _changes;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final FirewalldClient? client = SettingsScope.of(context).firewall;
    if (client == _client) return;
    _client = client;
    unawaited(_changes?.cancel());
    if (client != null) {
      _changes = client.changed.listen((_) => _load());
      unawaited(_load());
    }
  }

  @override
  void dispose() {
    unawaited(_changes?.cancel());
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final FirewallState s = await _client!.read();
      if (mounted) {
        setState(() {
          _state = s;
          _error = null;
        });
      }
    } on Exception catch (e) {
      if (mounted) setState(() => _error = describeError(e));
    }
  }

  Future<void> _run(String verb, Future<void> Function() op) async {
    setState(() => _busy = true);
    await runSettingsAction(context, verb, op);
    await _load();
    if (mounted) setState(() => _busy = false);
  }

  Future<bool> _confirm(String title, String message, String action) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          content: Text(message),
          actions: [
            TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.of(context).pop(true), child: Text(action)),
          ],
        ),
      ) ??
      false;

  Future<void> _setEnabled(bool on) async {
    if (!on &&
        !await _confirm(
          'Turn off the firewall?',
          'Every service on this computer becomes reachable from the network it is connected to.',
          'Turn Off',
        )) {
      return;
    }
    await _run(on ? 'turn on the firewall' : 'turn off the firewall', () async {
      await _client!.setEnabled(on);
      if (on) await _client!.waitUntilRunning();
    });
  }

  Future<void> _setPanic(bool on) async {
    if (on &&
        !await _confirm(
          'Block all network traffic?',
          'Every connection, in and out, stops until you turn this off again — including this '
              'computer’s internet access.',
          'Block',
        )) {
      return;
    }
    await _run(on ? 'block all traffic' : 'unblock traffic', () => _client!.setPanic(on));
  }

  @override
  Widget build(BuildContext context) {
    return SettingsPage(title: 'Firewall', children: _content());
  }

  List<Widget> _content() {
    if (_client == null) {
      return const [
        SettingsSection(children: [SettingsMessage('The firewall needs firewalld (Linux only).')]),
      ];
    }
    if (_error != null && _state == null) {
      return [
        SettingsSection(
            children: [SettingsMessage('The firewall cannot be read: $_error', icon: Icons.error_outline_rounded)]),
      ];
    }
    final FirewallState? s = _state;
    if (s == null) {
      return const [
        SettingsSection(children: [ListTile(leading: SmallProgress(), title: Text('Loading…'))]),
      ];
    }
    if (s.service == FirewallService.notInstalled) {
      return const [
        SettingsSection(
          children: [
            SettingsMessage(
              'No firewall is installed. Incoming connections are only limited by the services you run. '
              'Install one with: sudo apt install firewalld',
              icon: Icons.shield_outlined,
            ),
          ],
        ),
      ];
    }
    return [
      SettingsSection(
        children: [
          SwitchListTile(
            secondary: Icon(s.running ? Icons.shield_rounded : Icons.shield_outlined),
            title: const Text('Firewall'),
            subtitle: Text(s.running
                ? (s.panic ? 'Blocking all traffic' : 'On — incoming connections are blocked unless allowed below')
                : 'Off'),
            value: s.running,
            onChanged: _busy ? null : _setEnabled,
          ),
          if (s.running && !s.enabledAtBoot)
            const SettingsMessage('The firewall does not start at boot. Turn it off and on to fix this.'),
        ],
      ),
      if (s.running) ...[
        SettingsSection(
          title: 'Network',
          children: [
            ListTile(
              leading: const Icon(Icons.lan_outlined),
              title: const Text('Zone for new connections'),
              subtitle: const Text('Decides what is allowed in by default, e.g. "public" or "home".'),
              trailing: DropdownButton<String>(
                value: s.zones.contains(s.defaultZone) ? s.defaultZone : null,
                items: [for (final String z in s.zones) DropdownMenuItem(value: z, child: Text(z))],
                onChanged: _busy
                    ? null
                    : (z) {
                        if (z != null && z != s.defaultZone) {
                          _run('change the zone', () => _client!.setDefaultZone(z));
                        }
                      },
              ),
            ),
            for (final MapEntry<String, List<String>> zone in s.activeZones.entries)
              SettingsValueTile(
                'Zone "${zone.key}"',
                zone.value.isEmpty ? 'No network interfaces' : zone.value.join(', '),
              ),
            SwitchListTile(
              secondary: const Icon(Icons.block_rounded),
              title: const Text('Block all network traffic'),
              subtitle: const Text('Panic mode: drops every connection, in and out.'),
              value: s.panic,
              onChanged: _busy ? null : _setPanic,
            ),
          ],
        ),
        SettingsSection(
          title: 'Allowed in zone "${s.defaultZone}"',
          children: [
            if (s.allowedServices.isEmpty) const SettingsMessage('No incoming services are allowed.'),
            for (final String service in s.allowedServices)
              ListTile(
                leading: const Icon(Icons.check_circle_outline_rounded),
                title: Text(service),
                subtitle: _serviceHints[service] == null ? null : Text(_serviceHints[service]!),
                trailing: IconButton(
                  tooltip: 'Block',
                  icon: const Icon(Icons.remove_circle_outline_rounded),
                  onPressed: _busy
                      ? null
                      : () => _run(
                            'block $service',
                            () => _client!.setServiceAllowed(s.defaultZone, service, allowed: false),
                          ),
                ),
              ),
            ListTile(
              leading: const Icon(Icons.add_rounded),
              title: const Text('Allow a service…'),
              enabled: !_busy,
              onTap: () => _allow(s),
            ),
          ],
        ),
      ],
    ];
  }

  Future<void> _allow(FirewallState s) async {
    final String? service = await showDialog<String>(
      context: context,
      builder: (_) => ServicePickerDialog(
        services: [
          for (final String x in s.knownServices)
            if (!s.allowedServices.contains(x)) x
        ],
      ),
    );
    if (service == null || !mounted) return;
    await _run('allow $service', () => _client!.setServiceAllowed(s.defaultZone, service, allowed: true));
  }
}

/// Searchable list of firewalld services; pops the chosen one.
class ServicePickerDialog extends StatefulWidget {
  final List<String> services;

  const ServicePickerDialog({required this.services, super.key});

  @override
  State<ServicePickerDialog> createState() => _ServicePickerDialogState();
}

class _ServicePickerDialogState extends State<ServicePickerDialog> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final String q = _query.trim().toLowerCase();
    final List<String> shown = [
      for (final String s in widget.services)
        if (q.isEmpty || s.contains(q) || (_serviceHints[s]?.toLowerCase().contains(q) ?? false)) s,
    ]..sort((a, b) {
        // Services with an explanation first: they are the common ones.
        final int c = (_serviceHints.containsKey(a) ? 0 : 1).compareTo(_serviceHints.containsKey(b) ? 0 : 1);
        return c != 0 ? c : a.compareTo(b);
      });
    return AlertDialog(
      title: const Text('Allow a service'),
      content: SizedBox(
        width: 420,
        height: 460,
        child: Column(
          children: [
            TextField(
              key: const ValueKey('service-search'),
              autofocus: true,
              decoration: const InputDecoration(prefixIcon: Icon(Icons.search_rounded), hintText: 'Search, e.g. ssh'),
              onChanged: (v) => setState(() => _query = v),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: ListView.builder(
                itemCount: shown.length,
                itemBuilder: (context, i) => ListTile(
                  dense: true,
                  title: Text(shown[i]),
                  subtitle: _serviceHints[shown[i]] == null ? null : Text(_serviceHints[shown[i]]!),
                  onTap: () => Navigator.of(context).pop(shown[i]),
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel'))],
    );
  }
}
