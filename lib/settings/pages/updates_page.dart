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
import 'package:pangolin/core/updates/packagekit.dart';
import 'package:pangolin/settings/backends.dart';
import 'package:pangolin/settings/updates_controller.dart';
import 'package:pangolin/settings/widgets.dart';

/// Software updates through PackageKit. Installing asks polkit, which
/// may ask for a password.
class UpdatesPage extends StatefulWidget {
  const UpdatesPage({super.key});

  @override
  State<UpdatesPage> createState() => _UpdatesPageState();
}

class _UpdatesPageState extends State<UpdatesPage> {
  UpdatesController? _controller;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final SettingsBackends b = SettingsScope.of(context);
    if (_controller?.client == b.packageKit) return;
    _controller?.dispose();
    _controller = b.packageKit == null ? null : (UpdatesController(b.packageKit!, reboot: b.reboot)..start());
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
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

  @override
  Widget build(BuildContext context) {
    final UpdatesController? c = _controller;
    if (c == null) {
      return const SettingsPage(
        title: 'Updates',
        children: [
          SettingsSection(children: [SettingsMessage('Software updates need PackageKit (Linux only).')]),
        ],
      );
    }
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) => SettingsPage(
        title: 'Updates',
        actions: [
          if (c.phase == UpdatesPhase.idle)
            TextButton.icon(
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Check for Updates'),
              onPressed: c.check,
            ),
        ],
        children: [
          SettingsSection(children: _status(c)),
          if (c.error != null)
            SettingsSection(children: [SettingsMessage(c.error!, icon: Icons.error_outline_rounded)]),
          if (c.updates.isNotEmpty && c.phase != UpdatesPhase.unavailable)
            SettingsSection(
              title: '${c.updates.length} ${c.updates.length == 1 ? 'update' : 'updates'}',
              children: [for (final PackageUpdate u in c.updates) _UpdateTile(update: u, client: c.client)],
            ),
        ],
      ),
    );
  }

  List<Widget> _status(UpdatesController c) {
    switch (c.phase) {
      case UpdatesPhase.starting:
        return const [ListTile(leading: SmallProgress(), title: Text('Looking for the update service…'))];
      case UpdatesPhase.unavailable:
        return const [
          SettingsMessage('PackageKit is not installed, so updates cannot be managed here. '
              'Install it with: sudo apt install packagekit'),
        ];
      case UpdatesPhase.checking:
      case UpdatesPhase.downloading:
      case UpdatesPhase.installing:
        final TransactionProgress? p = c.progress;
        final String what = switch (c.phase) {
          UpdatesPhase.checking => 'Checking for updates',
          UpdatesPhase.downloading => 'Downloading updates',
          _ => 'Installing updates',
        };
        return [
          ListTile(
            leading: const Icon(Icons.downloading_rounded),
            title: Text(what),
            subtitle: Text([
              if (p != null) p.label,
              if (p?.package != null) p!.package!,
              if (p?.percent != null) '${p!.percent} %',
            ].join(' · ')),
            trailing: c.canCancel ? TextButton(onPressed: c.cancel, child: const Text('Cancel')) : null,
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: LinearProgressIndicator(value: p?.percent == null ? null : p!.percent! / 100),
          ),
        ];
      case UpdatesPhase.idle:
        return [
          if (c.offlinePrepared)
            ListTile(
              leading: const Icon(Icons.restart_alt_rounded),
              title: const Text('Updates are ready to install'),
              subtitle: const Text('They are installed while the computer restarts.'),
              trailing: Wrap(
                spacing: 8,
                children: [
                  TextButton(onPressed: c.cancelPrepared, child: const Text('Not Now')),
                  if (c.reboot != null)
                    FilledButton(onPressed: () => _restartToInstall(c), child: const Text('Restart & Install')),
                ],
              ),
            ),
          if (c.restartNeeded == RestartKind.system)
            ListTile(
              leading: const Icon(Icons.restart_alt_rounded),
              title: const Text('Restart to finish updating'),
              subtitle: const Text('Some updates take effect only after a restart.'),
              trailing: c.reboot == null ? null : FilledButton(onPressed: c.restart, child: const Text('Restart')),
            )
          else if (c.restartNeeded == RestartKind.session)
            const SettingsMessage('Sign out and back in to finish updating.', icon: Icons.logout_rounded),
          if (c.updates.isEmpty)
            ListTile(
              leading: const Icon(Icons.verified_rounded),
              title: const Text('Your system is up to date'),
              subtitle: Text(c.lastChecked == null
                  ? 'Based on the last check of the software sources.'
                  : 'Checked at ${TimeOfDay.fromDateTime(c.lastChecked!).format(context)}.'),
            )
          else
            ListTile(
              leading: Icon(c.securityCount > 0 ? Icons.gpp_maybe_rounded : Icons.system_update_alt_rounded),
              title: Text('${c.updates.length} ${c.updates.length == 1 ? 'update is' : 'updates are'} available'),
              subtitle: c.securityCount > 0
                  ? Text(
                      '${c.securityCount} ${c.securityCount == 1 ? 'is a security update' : 'are security updates'}.')
                  : null,
              trailing: Wrap(
                spacing: 8,
                children: [
                  TextButton(onPressed: () => _installNow(c), child: const Text('Install Now')),
                  if (c.reboot != null)
                    FilledButton(onPressed: () => _installOnRestart(c), child: const Text('Restart & Install')),
                ],
              ),
            ),
        ];
    }
  }

  Future<void> _installOnRestart(UpdatesController c) async {
    if (!await _confirm(
      'Restart and install updates?',
      'The updates are downloaded first, then the computer restarts and installs them. '
          'Save your work in open applications.',
      'Restart & Install',
    )) {
      return;
    }
    await c.installOnRestart();
  }

  Future<void> _restartToInstall(UpdatesController c) async {
    if (!await _confirm(
      'Restart and install updates?',
      'Save your work in open applications first.',
      'Restart & Install',
    )) {
      return;
    }
    await c.restartToInstall();
  }

  Future<void> _installNow(UpdatesController c) async {
    if (!await _confirm(
      'Install updates now?',
      'Applications that are being updated may misbehave until they are restarted. '
          'Installing on restart is safer.',
      'Install Now',
    )) {
      return;
    }
    await c.installNow();
  }
}

class _UpdateTile extends StatelessWidget {
  final PackageUpdate update;
  final PackageKitClient client;

  const _UpdateTile({required this.update, required this.client});

  @override
  Widget build(BuildContext context) {
    final bool security = update.severity.isSecurity;
    return ListTile(
      leading: Icon(security ? Icons.security_rounded : Icons.inventory_2_outlined),
      title: Text(update.id.name),
      subtitle: Text(
        [update.id.version, if (update.summary.isNotEmpty) update.summary, if (security) 'Security update'].join(' · '),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      onTap: () => showDialog<void>(
        context: context,
        builder: (_) => UpdateDetailDialog(update: update, client: client),
      ),
    );
  }
}

/// What an update changes, from `GetUpdateDetail`.
class UpdateDetailDialog extends StatefulWidget {
  final PackageUpdate update;
  final PackageKitClient client;

  const UpdateDetailDialog({required this.update, required this.client, super.key});

  @override
  State<UpdateDetailDialog> createState() => _UpdateDetailDialogState();
}

class _UpdateDetailDialogState extends State<UpdateDetailDialog> {
  UpdateDetail? _detail;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final List<UpdateDetail> d = await widget.client.getUpdateDetails([widget.update.id]);
      if (mounted) setState(() => _detail = d.isEmpty ? null : d.first);
      if (mounted && d.isEmpty) setState(() => _error = 'No details are available.');
    } on Exception catch (e) {
      if (mounted) setState(() => _error = describeError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final UpdateDetail? d = _detail;
    final String body = d == null
        ? (_error ?? 'Loading…')
        : [
            if (d.text.isNotEmpty) d.text,
            if (d.changelog.isNotEmpty) d.changelog,
            if (d.cves.isNotEmpty) 'Fixes: ${d.cves.join(', ')}',
            if (d.restart == RestartKind.system) 'Needs a restart.',
          ].join('\n\n');
    return AlertDialog(
      title: Text('${widget.update.id.name} ${widget.update.id.version}'),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(child: SelectableText(body.isEmpty ? 'No details are available.' : body)),
      ),
      actions: [TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Close'))],
    );
  }
}
