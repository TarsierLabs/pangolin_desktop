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
import 'package:pangolin/core/updates/packagekit.dart';
import 'package:pangolin/software/software_controller.dart';

enum SoftwareTab { search, installed }

class SoftwareView extends StatefulWidget {
  final SoftwareController controller;

  /// Started from the launcher's Uninstall: the app whose desktop file this
  /// is is offered for removal.
  final String? removeDesktopFile;

  const SoftwareView({required this.controller, this.removeDesktopFile, super.key});

  @override
  State<SoftwareView> createState() => _SoftwareViewState();
}

class _SoftwareViewState extends State<SoftwareView> {
  SoftwareController get c => widget.controller;
  SoftwareTab _tab = SoftwareTab.search;
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    final String? target = widget.removeDesktopFile;
    if (target != null) unawaited(_removeOwnerOf(target));
  }

  Future<void> _removeOwnerOf(String desktopFile) async {
    if (!c.started) {
      final Completer<void> started = Completer<void>();
      void listener() {
        if (c.started && !started.isCompleted) started.complete();
      }

      c.addListener(listener);
      await started.future;
      c.removeListener(listener);
    }
    SoftwareItem? item;
    try {
      item = await c.ownerOf(desktopFile);
    } on Exception {
      item = null;
    }
    if (!mounted) return;
    if (item == null || (item is DebianItem && item.protected)) {
      final String file = desktopFile.split('/').last;
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text("Can't uninstall"),
          content: Text(
            item == null
                ? 'No installed package or Flatpak app provides $file. It may have been copied by hand; '
                    'remove $desktopFile to take it out of the launcher.'
                : '${item.name} is part of the system and cannot be removed here.',
          ),
          actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('OK'))],
        ),
      );
      return;
    }
    await _remove(item);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  void _onQuery(String q) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), () => unawaited(c.search(q)));
  }

  Future<void> _install(SoftwareItem item) async {
    if (item is DebianItem && !await _confirmPlan(item)) return;
    await c.install(item);
  }

  Future<void> _remove(SoftwareItem item) async {
    if (item is DebianItem) {
      if (!await _confirmPlan(item)) return;
    } else {
      final bool? ok = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text('Remove ${item.name}?'),
          content: const Text('The app is removed. Its settings in your home folder stay.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Remove')),
          ],
        ),
      );
      if (ok != true) return;
    }
    await c.remove(item);
  }

  /// Simulates the change and shows what it would do.
  Future<bool> _confirmPlan(DebianItem item) async {
    final Future<List<PlannedChange>> plan = c.plan(item);
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (context) => PlanDialog(item: item, plan: plan),
    );
    return ok ?? false;
  }

  void _showDetails(SoftwareItem item) {
    final Future<PackageDetails?>? details = item is DebianItem ? c.details(item) : null;
    unawaited(showDialog<void>(
      context: context,
      builder: (context) => DetailsDialog(item: item, details: details),
    ));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: ListenableBuilder(
        listenable: c,
        builder: (context, _) {
          if (!c.started) return const Center(child: CircularProgressIndicator());
          if (!c.debianAvailable && !c.flatpakAvailable) {
            return const _Empty(
              icon: Icons.extension_off_outlined,
              text: 'Software needs PackageKit or Flatpak.\nsudo apt install packagekit flatpak',
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _header(context),
              if (c.flatpakAvailable && !c.hasFlathub) _flathubBanner(),
              if (c.job != null) _JobBar(job: c.job!, onCancel: c.cancel),
              if (c.error != null || c.message != null) _status(context),
              const Divider(height: 1),
              Expanded(child: _tab == SoftwareTab.search ? _searchList(context) : _installedList(context)),
            ],
          );
        },
      ),
    );
  }

  Widget _header(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
      child: Row(
        children: [
          SegmentedButton<SoftwareTab>(
            segments: [
              const ButtonSegment(value: SoftwareTab.search, icon: Icon(Icons.search), label: Text('Search')),
              ButtonSegment(
                value: SoftwareTab.installed,
                icon: const Icon(Icons.apps),
                label: Text(c.updatesAvailable > 0 ? 'Installed (${c.updatesAvailable})' : 'Installed'),
              ),
            ],
            selected: {_tab},
            onSelectionChanged: (s) => setState(() => _tab = s.first),
          ),
          const SizedBox(width: 16),
          if (_tab == SoftwareTab.search)
            Expanded(
              child: TextField(
                autofocus: true,
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.search),
                  hintText: c.debianAvailable ? 'Search apps and packages' : 'Search apps',
                  isDense: true,
                ),
                onChanged: _onQuery,
                onSubmitted: (q) {
                  _debounce?.cancel();
                  unawaited(c.search(q));
                },
              ),
            )
          else ...[
            const Spacer(),
            if (c.flatpakAvailable)
              FilledButton.icon(
                onPressed: c.busy || c.updatesAvailable == 0 ? null : c.updateFlatpaks,
                icon: const Icon(Icons.system_update_alt),
                label: const Text('Update All'),
              ),
          ],
        ],
      ),
    );
  }

  Widget _flathubBanner() => MaterialBanner(
        leading: const Icon(Icons.storefront_outlined),
        content: const Text('Add Flathub to find thousands of apps. They install for you only, without a password.'),
        actions: [TextButton(onPressed: c.busy ? null : c.addFlathub, child: const Text('Add Flathub'))],
      );

  Widget _status(BuildContext context) {
    final bool failed = c.error != null;
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return Material(
      color: failed ? scheme.errorContainer : scheme.secondaryContainer,
      child: ListTile(
        dense: true,
        leading: Icon(failed ? Icons.error_outline : Icons.check_circle_outline),
        title: Text(c.error ?? c.message!),
        trailing: IconButton(tooltip: 'Dismiss', icon: const Icon(Icons.close), onPressed: c.clearMessages),
      ),
    );
  }

  Widget _searchList(BuildContext context) {
    if (c.query.length < SoftwareController.minQueryLength) {
      return const _Empty(icon: Icons.search, text: 'Type the name of an app or package.');
    }
    if (c.searching && c.results.isEmpty) return const Center(child: CircularProgressIndicator());
    return ListView(
      children: [
        for (final String e in c.searchErrors)
          ListTile(dense: true, leading: const Icon(Icons.warning_amber_outlined), title: Text(e)),
        if (c.results.isEmpty && !c.searching) const _Empty(icon: Icons.search_off, text: 'Nothing found.'),
        for (final SoftwareItem item in c.results) _tile(item),
      ],
    );
  }

  Widget _installedList(BuildContext context) {
    if (!c.flatpakAvailable) {
      return const _Empty(
        icon: Icons.apps,
        text: 'Installed Debian packages show up in search.\nInstall flatpak to manage apps here.',
      );
    }
    if (c.installedApps.isEmpty) return const _Empty(icon: Icons.apps, text: 'No Flatpak apps installed.');
    return ListView(children: [for (final FlatpakItem item in c.installedApps) _tile(item)]);
  }

  Widget _tile(SoftwareItem item) {
    final bool protected = item is DebianItem && item.protected;
    return ListTile(
      key: ValueKey(item.key),
      leading: Icon(item is FlatpakItem ? Icons.widgets_outlined : Icons.inventory_2_outlined),
      title: Text(item.name),
      subtitle: Text(
        [
          if (item.summary.isNotEmpty) item.summary,
          [item.source, if (item.version.isNotEmpty) item.version].join(' · '),
        ].join('\n'),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      isThreeLine: item.summary.isNotEmpty,
      onTap: () => _showDetails(item),
      trailing: item.installed
          ? Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (item is FlatpakItem && item.updateAvailable)
                  const Padding(padding: EdgeInsets.only(right: 8), child: Chip(label: Text('Update'))),
                if (protected)
                  const Tooltip(
                    message: 'The system needs this package',
                    child: OutlinedButton(onPressed: null, child: Text('Remove')),
                  )
                else
                  OutlinedButton(
                    onPressed: c.busy ? null : () => unawaited(_remove(item)),
                    child: const Text('Remove'),
                  ),
              ],
            )
          : FilledButton(
              onPressed: c.busy ? null : () => unawaited(_install(item)),
              child: const Text('Install'),
            ),
    );
  }
}

class _JobBar extends StatelessWidget {
  final SoftwareJob job;
  final Future<void> Function() onCancel;

  const _JobBar({required this.job, required this.onCancel});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(job.title, style: Theme.of(context).textTheme.titleSmall),
                const SizedBox(height: 4),
                LinearProgressIndicator(value: job.percent == null ? null : job.percent! / 100),
                if (job.detail.isNotEmpty)
                  Text(job.detail,
                      maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.bodySmall),
              ],
            ),
          ),
          const SizedBox(width: 12),
          TextButton(onPressed: () => unawaited(onCancel()), child: const Text('Cancel')),
        ],
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  final IconData icon;
  final String text;

  const _Empty({required this.icon, required this.text});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(48),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, size: 48, color: Theme.of(context).disabledColor),
          const SizedBox(height: 12),
          Text(text, textAlign: TextAlign.center),
        ],
      ),
    );
  }
}

/// Shows the simulated transaction and asks to go ahead.
class PlanDialog extends StatelessWidget {
  final DebianItem item;
  final Future<List<PlannedChange>> plan;

  const PlanDialog({required this.item, required this.plan, super.key});

  @override
  Widget build(BuildContext context) {
    final String verb = item.installed ? 'Remove' : 'Install';
    return AlertDialog(
      title: Text('$verb ${item.name}?'),
      content: SizedBox(
        width: 420,
        child: FutureBuilder<List<PlannedChange>>(
          future: plan,
          builder: (context, snap) {
            if (snap.hasError) return Text('${snap.error}');
            if (!snap.hasData) {
              return const Row(children: [
                SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
                SizedBox(width: 12),
                Text('Checking what changes…'),
              ]);
            }
            final List<PlannedChange> changes = snap.data!;
            List<String> names(PlannedAction a) => [
                  for (final PlannedChange c in changes)
                    if (c.action == a) c.id.name,
                ]..sort();
            final Map<String, List<String>> groups = {
              'Installed': names(PlannedAction.install),
              'Updated': names(PlannedAction.update),
              'Removed': names(PlannedAction.remove),
            };
            return ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 320),
              child: ListView(
                shrinkWrap: true,
                children: [
                  Text(item.installed
                      ? 'Programs that depend on it are removed too. Your files are kept.'
                      : 'Your administrator password may be asked for.'),
                  for (final MapEntry<String, List<String>> g in groups.entries)
                    if (g.value.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      Text('${g.key} (${g.value.length})', style: Theme.of(context).textTheme.titleSmall),
                      Text(g.value.join(', ')),
                    ],
                ],
              ),
            );
          },
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
        FutureBuilder<List<PlannedChange>>(
          future: plan,
          builder: (context, snap) => FilledButton(
            onPressed: snap.hasData ? () => Navigator.pop(context, true) : null,
            child: Text(verb),
          ),
        ),
      ],
    );
  }
}

class DetailsDialog extends StatelessWidget {
  final SoftwareItem item;
  final Future<PackageDetails?>? details;

  const DetailsDialog({required this.item, this.details, super.key});

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    Widget row(String label, String value) => value.isEmpty
        ? const SizedBox.shrink()
        : Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(width: 90, child: Text(label, style: text.labelMedium)),
              Expanded(child: SelectableText(value)),
            ]),
          );
    return AlertDialog(
      title: Text(item.name),
      content: SizedBox(
        width: 460,
        child: FutureBuilder<PackageDetails?>(
          future: details,
          builder: (context, snap) {
            final PackageDetails? d = snap.data;
            return SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  SelectableText(d?.description.isNotEmpty ?? false ? d!.description : item.summary),
                  const SizedBox(height: 8),
                  if (details != null && snap.connectionState != ConnectionState.done) const LinearProgressIndicator(),
                  if (snap.hasError) Text('${snap.error}'),
                  row('Source', item.source),
                  row('Version', item.version),
                  if (item case final FlatpakItem f) row('App ID', f.app.id),
                  if (d != null) ...[
                    row('Licence', d.license),
                    row('Homepage', d.url),
                    row('Size', d.size > 0 ? formatSize(d.size) : ''),
                  ],
                  row('Status', item.installed ? 'Installed' : 'Not installed'),
                ],
              ),
            );
          },
        ),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close'))],
    );
  }
}

String formatSize(int bytes) {
  const List<String> units = ['B', 'KB', 'MB', 'GB'];
  double v = bytes.toDouble();
  int u = 0;
  while (v >= 1000 && u < units.length - 1) {
    v /= 1000;
    u++;
  }
  return u == 0 ? '$bytes B' : '${v.toStringAsFixed(v < 10 ? 1 : 0)} ${units[u]}';
}
