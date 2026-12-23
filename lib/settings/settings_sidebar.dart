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

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:logging/logging.dart';
import 'package:pangolin/settings/settings_app.dart';
import 'package:path/path.dart' as p;

final Logger _log = Logger('Settings');

/// Words that find a page besides its name, e.g. "wifi" finds Network.
const Map<SettingsPageId, List<String>> pageKeywords = {
  SettingsPageId.network: ['wifi', 'wi-fi', 'wireless', 'ethernet', 'internet', 'airplane', 'hotspot', 'enterprise'],
  SettingsPageId.bluetooth: ['pair', 'headphones', 'devices', 'wireless'],
  SettingsPageId.sound: ['audio', 'volume', 'speaker', 'microphone', 'mic', 'mute', 'headphones', 'profile'],
  SettingsPageId.display: [
    'monitor', 'screen', 'resolution', 'scale', 'rotation', 'brightness', 'night light', 'refresh', //
  ],
  SettingsPageId.input: ['keyboard', 'mouse', 'touchpad', 'layout', 'caps lock', 'compose', 'pointer', 'scrolling'],
  SettingsPageId.appearance: ['theme', 'dark mode', 'accent', 'colour', 'color', 'wallpaper', 'background'],
  SettingsPageId.accessibility: [
    'text size', 'large text', 'contrast', 'motion', 'animations', 'screen reader', 'orca', //
  ],
  SettingsPageId.power: ['lock', 'idle', 'sleep', 'suspend', 'screen off', 'lid', 'battery'],
  SettingsPageId.privacy: ['online', 'wallpaper sources', 'security', 'disk encryption', 'luks', 'encrypted'],
  SettingsPageId.firewall: ['security', 'ports', 'services', 'zone', 'firewalld'],
  SettingsPageId.defaultApps: ['browser', 'email', 'files', 'pdf', 'music', 'video', 'open with', 'mime'],
  SettingsPageId.users: ['accounts', 'password', 'administrator', 'admin', 'user'],
  SettingsPageId.datetime: ['time zone', 'timezone', 'clock', 'ntp', 'date'],
  SettingsPageId.language: ['locale', 'region', 'formats', 'translation', 'date format', 'currency', 'units'],
  SettingsPageId.updates: ['upgrade', 'packages', 'security updates', 'packagekit'],
  SettingsPageId.about: ['system', 'version', 'hardware', 'device name', 'hostname', 'kernel', 'licences', 'licenses'],
};

/// The pages matching [query] (case-insensitive, on the label and the
/// keywords), in sidebar order; every page for an empty query.
List<SettingsPageId> searchPages(String query) {
  final String q = query.trim().toLowerCase();
  if (q.isEmpty) return SettingsPageId.values;
  return [
    for (final SettingsPageId page in SettingsPageId.values)
      if (page.label.toLowerCase().contains(q) || (pageKeywords[page] ?? const []).any((k) => k.contains(q))) page,
  ];
}

/// Remembers whether the sidebar is compact, in
/// `$XDG_CONFIG_HOME/tarsier/settings-app.conf` (`sidebar_compact=0|1`).
class SidebarPrefsStore {
  final String configDir;
  const SidebarPrefsStore(this.configDir);

  String get path => p.join(configDir, 'settings-app.conf');

  bool loadCompact() {
    try {
      final File f = File(path);
      if (!f.existsSync()) return false;
      final RegExp line = RegExp(r'^[ \t]*sidebar_compact[ \t]*=[ \t]*([01])[ \t]*$', multiLine: true);
      final Iterable<RegExpMatch> m = line.allMatches(f.readAsStringSync().replaceAll('\r', ''));
      return m.isNotEmpty && m.last.group(1) == '1';
    } catch (e) {
      _log.warning('Could not read $path', e);
      return false;
    }
  }

  Future<void> saveCompact(bool compact) async {
    try {
      await Directory(configDir).create(recursive: true);
      final File temp = File('$path.new');
      await temp.writeAsString('# Tarsier Settings window\nsidebar_compact=${compact ? 1 : 0}\n', flush: true);
      await temp.rename(path);
    } catch (e) {
      _log.warning('Could not save $path', e);
    }
  }
}

/// The page list: a search field and a compact-view toggle at the top,
/// then the pages (all, or those matching the search).
class SettingsSidebar extends StatefulWidget {
  final SettingsPageId selected;
  final ValueChanged<SettingsPageId> onSelected;
  final bool compact;
  final ValueChanged<bool> onCompactChanged;

  const SettingsSidebar({
    required this.selected,
    required this.onSelected,
    required this.compact,
    required this.onCompactChanged,
    super.key,
  });

  static const double compactWidth = 72;

  @override
  State<SettingsSidebar> createState() => _SettingsSidebarState();
}

class _SettingsSidebarState extends State<SettingsSidebar> {
  final TextEditingController _query = TextEditingController();
  final FocusNode _searchFocus = FocusNode(debugLabel: 'Search settings');

  @override
  void dispose() {
    _query.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  void _expandAndSearch() {
    widget.onCompactChanged(false);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _searchFocus.requestFocus();
    });
  }

  @override
  Widget build(BuildContext context) {
    final bool compact = widget.compact;
    // Wider with larger text, so labels are not cut off; at most 40 % of
    // the window, and wrapping beyond that.
    final double width = compact
        ? SettingsSidebar.compactWidth
        : MediaQuery.textScalerOf(context).scale(240).clamp(240.0, MediaQuery.sizeOf(context).width * 0.4);
    final List<SettingsPageId> pages = compact ? SettingsPageId.values : searchPages(_query.text);
    final Widget toggle = IconButton(
      icon: Icon(compact ? Icons.menu_open_rounded : Icons.menu_rounded),
      tooltip: compact ? 'Show page names' : 'Compact sidebar',
      isSelected: compact,
      onPressed: () => widget.onCompactChanged(!compact),
    );

    // The content is laid out at its final width and clipped while the
    // width animates, so rows never squeeze through in-between widths.
    return AnimatedContainer(
      duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 150),
      width: width,
      clipBehavior: Clip.hardEdge,
      decoration: const BoxDecoration(),
      child: OverflowBox(
        alignment: Alignment.topLeft,
        minWidth: width,
        maxWidth: width,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 12, 8, 4),
              child: compact
                  ? Column(
                      children: [
                        toggle,
                        IconButton(
                          icon: const Icon(Icons.search_rounded),
                          tooltip: 'Search settings',
                          onPressed: _expandAndSearch,
                        ),
                      ],
                    )
                  : Row(
                      children: [
                        Expanded(
                          child: CallbackShortcuts(
                            bindings: {
                              const SingleActivator(LogicalKeyboardKey.escape): () {
                                if (_query.text.isEmpty) return;
                                setState(_query.clear);
                              },
                            },
                            child: TextField(
                              controller: _query,
                              focusNode: _searchFocus,
                              decoration: InputDecoration(
                                hintText: 'Search settings',
                                prefixIcon: const Icon(Icons.search_rounded),
                                isDense: true,
                                suffixIcon: _query.text.isEmpty
                                    ? null
                                    : IconButton(
                                        icon: const Icon(Icons.close_rounded),
                                        tooltip: 'Clear search',
                                        onPressed: () => setState(_query.clear),
                                      ),
                              ),
                              textInputAction: TextInputAction.search,
                              onChanged: (_) => setState(() {}),
                              onSubmitted: (_) {
                                if (pages.isNotEmpty) widget.onSelected(pages.first);
                              },
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        toggle,
                      ],
                    ),
            ),
            Expanded(
              child: pages.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(
                        'No settings match “${_query.text.trim()}”.',
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                    )
                  : ListView(
                      padding: const EdgeInsets.fromLTRB(8, 4, 8, 16),
                      children: [
                        for (final SettingsPageId page in pages)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 2),
                            child: compact ? _compactRow(page) : _row(page),
                          ),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _row(SettingsPageId page) => ListTile(
        leading: Icon(page.icon),
        title: Text(page.label),
        selected: page == widget.selected,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        onTap: () => widget.onSelected(page),
      );

  Widget _compactRow(SettingsPageId page) {
    final bool selected = page == widget.selected;
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: page.label,
      waitDuration: const Duration(milliseconds: 400),
      child: Semantics(
        label: page.label,
        selected: selected,
        button: true,
        excludeSemantics: true,
        child: Material(
          color: selected ? scheme.primary.withValues(alpha: 0.12) : Colors.transparent,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => widget.onSelected(page),
            child: SizedBox(
              height: 48,
              child: Icon(page.icon, color: selected ? scheme.primary : null),
            ),
          ),
        ),
      ),
    );
  }
}
