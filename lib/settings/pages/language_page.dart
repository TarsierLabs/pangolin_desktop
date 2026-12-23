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
import 'package:pangolin/core/locale/locale1_client.dart';
import 'package:pangolin/settings/backends.dart';
import 'package:pangolin/settings/widgets.dart';

/// The system language and formats (systemd-localed). They apply to every
/// account from the next sign-in.
class LanguagePage extends StatefulWidget {
  const LanguagePage({super.key});

  @override
  State<LanguagePage> createState() => _LanguagePageState();
}

class _LanguagePageState extends State<LanguagePage> {
  Locale1Client? _client;
  SystemLocale? _locale;
  SystemLocale? _loadedAtStart;
  List<String> _installed = const [];
  final Map<String, String> _names = {};
  Object? _error;
  bool _saving = false;
  StreamSubscription<void>? _changes;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final Locale1Client? client = SettingsScope.of(context).locale;
    if (client == _client) return;
    _client = client;
    unawaited(_changes?.cancel());
    _changes = client?.changed.listen((_) => _load(), onError: (Object _) {});
    _load();
  }

  @override
  void dispose() {
    _changes?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final Locale1Client? client = _client;
    if (client == null) return;
    try {
      final SystemLocale locale = await client.load();
      final List<String> installed = await client.installed();
      final List<String> unnamed =
          {...installed, locale.language, locale.formats}.where((l) => !_names.containsKey(l)).toList();
      final List<String> names = await Future.wait(unnamed.map(client.displayName));
      for (int i = 0; i < unnamed.length; i++) {
        _names[unnamed[i]] = names[i];
      }
      if (!mounted) return;
      setState(() {
        _locale = locale;
        _loadedAtStart ??= locale;
        _installed = installed;
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _save({required String language, required String formats}) async {
    final SystemLocale current = _locale!;
    setState(() => _saving = true);
    await runSettingsAction(
      context,
      'change the system language',
      () => _client!.save(current, language: language, formats: formats),
    );
    await _load();
    if (mounted) setState(() => _saving = false);
  }

  @override
  Widget build(BuildContext context) {
    return SettingsPage(title: 'Language & Region', children: _body());
  }

  List<Widget> _body() {
    if (_client == null) {
      return const [
        SettingsSection(children: [SettingsMessage('The system language is set through systemd-localed on Linux.')]),
      ];
    }
    if (_error != null) {
      return [
        SettingsSection(children: [
          SettingsMessage('systemd-localed is not available: $_error', icon: Icons.warning_amber_rounded),
        ]),
      ];
    }
    final SystemLocale? locale = _locale;
    if (locale == null) {
      return const [
        SettingsSection(children: [ListTile(leading: SmallProgress(), title: Text('Loading…'))]),
      ];
    }
    List<String> choices(String current) => _installed.contains(current) ? _installed : ([current, ..._installed]);
    String name(String l) => _names[l] ?? l;
    final bool changed = _loadedAtStart != null && _loadedAtStart != locale;

    return [
      SettingsSection(
        title: 'System',
        children: [
          if (changed)
            const SettingsMessage(
              'Sign out and in again for the change to apply everywhere.',
              icon: Icons.logout_rounded,
            ),
          _row(
            icon: Icons.translate_rounded,
            title: 'Language',
            subtitle: 'Menus and messages of applications',
            value: locale.language,
            items: choices(locale.language),
            name: name,
            onChanged: (l) => _save(
              language: l,
              // Formats that followed the language keep following it.
              formats: locale.formats == locale.language ? l : locale.formats,
            ),
          ),
          _row(
            icon: Icons.calendar_month_rounded,
            title: 'Formats',
            subtitle: 'Dates, times, numbers, currency, paper and units',
            value: locale.formats,
            items: choices(locale.formats),
            name: name,
            onChanged: (l) => _save(language: locale.language, formats: l),
          ),
        ],
      ),
      if (_installed.length < 2)
        const SettingsSection(children: [
          SettingsMessage(
            'Only one language is installed. An administrator can add more with '
            '"sudo dpkg-reconfigure locales".',
          ),
        ]),
    ];
  }

  Widget _row({
    required IconData icon,
    required String title,
    required String subtitle,
    required String value,
    required List<String> items,
    required String Function(String) name,
    required ValueChanged<String> onChanged,
  }) {
    return ListTile(
      leading: Icon(icon),
      title: Text(title),
      subtitle: Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis),
      trailing: SizedBox(
        width: 280,
        child: DropdownButton<String>(
          value: value,
          isExpanded: true,
          underline: const SizedBox.shrink(),
          items: [
            for (final String l in items)
              DropdownMenuItem(value: l, child: Text(name(l), maxLines: 1, overflow: TextOverflow.ellipsis)),
          ],
          onChanged: _saving
              ? null
              : (l) {
                  if (l != null && l != value) onChanged(l);
                },
        ),
      ),
    );
  }
}
