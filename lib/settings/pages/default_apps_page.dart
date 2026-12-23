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
import 'package:pangolin/core/apps/mime_apps.dart';
import 'package:pangolin/settings/backends.dart';
import 'package:pangolin/settings/widgets.dart';

/// Which app opens links, folders and common file types
/// (`~/.config/mimeapps.list`, honoured by xdg-open, GIO and Qt).
class DefaultAppsPage extends StatefulWidget {
  const DefaultAppsPage({super.key});

  @override
  State<DefaultAppsPage> createState() => _DefaultAppsPageState();
}

class _DefaultAppsPageState extends State<DefaultAppsPage> {
  MimeAppsStore? _store;
  Map<String, MimeHandler>? _handlers;
  Map<String, String?> _defaults = const {};
  Object? _error;
  String? _saving;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final MimeAppsStore? store = SettingsScope.of(context).mimeApps;
    if (store == _store) return;
    _store = store;
    _load();
  }

  Future<void> _load() async {
    final MimeAppsStore? store = _store;
    if (store == null) return;
    try {
      final Map<String, MimeHandler> handlers = await store.handlers();
      final Map<String, String?> defaults = {
        for (final DefaultAppCategory c in defaultAppCategories)
          c.id: await store.defaultFor(c.primary, handlers),
      };
      if (!mounted) return;
      setState(() {
        _handlers = handlers;
        _defaults = defaults;
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _set(DefaultAppCategory category, String desktopId) async {
    setState(() => _saving = category.id);
    final bool ok = await runSettingsAction(
      context,
      'change the default ${category.label.toLowerCase()}',
      () => _store!.setDefault(category.mimeTypes, desktopId),
    );
    if (!mounted) return;
    setState(() {
      _saving = null;
      if (ok) _defaults = {..._defaults, category.id: desktopId};
    });
  }

  @override
  Widget build(BuildContext context) {
    final Map<String, MimeHandler>? handlers = _handlers;
    return SettingsPage(
      title: 'Default Apps',
      children: [
        SettingsSection(
          children: [
            if (_store == null)
              const SettingsMessage('Default apps can only be chosen on Linux.')
            else if (_error != null)
              SettingsMessage('Could not read the installed apps: $_error',
                  icon: Icons.error_outline_rounded)
            else if (handlers == null)
              const ListTile(leading: SmallProgress(), title: Text('Loading…'))
            else
              for (final DefaultAppCategory c in defaultAppCategories)
                _row(c, handlers),
          ],
        ),
      ],
    );
  }

  Widget _row(DefaultAppCategory category, Map<String, MimeHandler> handlers) {
    final List<MimeHandler> options = handlers.values
        .where((h) => h.mimeTypes.contains(category.primary))
        .toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    final String? current = _defaults[category.id];
    return ListTile(
      title: Text(category.label),
      trailing: _saving == category.id
          ? const SmallProgress()
          : options.isEmpty
              ? const Text('No app installed')
              : DropdownButton<String>(
                  value: options.any((o) => o.desktopId == current) ? current : null,
                  hint: const Text('Not set'),
                  items: [
                    for (final MimeHandler h in options)
                      DropdownMenuItem(value: h.desktopId, child: Text(h.name)),
                  ],
                  onChanged: (id) {
                    if (id != null && id != current) _set(category, id);
                  },
                ),
    );
  }
}
