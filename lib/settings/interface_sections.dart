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
import 'package:pangolin/core/appearance/desktop_interface.dart';
import 'package:pangolin/settings/backends.dart';
import 'package:pangolin/settings/widgets.dart';

/// Cursor sizes offered (pixels); others found in GSettings are kept.
const List<int> cursorSizes = [24, 32, 48, 64, 96];

/// Font sizes offered (points).
const List<double> fontSizes = [8, 9, 10, 10.5, 11, 12, 13, 14, 16, 18, 20, 24];

/// Settings › Appearance › Style and Fonts: icon and cursor themes, cursor
/// size, animations and the three desktop fonts, as the standard
/// `org.gnome.desktop.interface` keys that apps follow.
class InterfaceSections extends StatefulWidget {
  const InterfaceSections({super.key});

  @override
  State<InterfaceSections> createState() => _InterfaceSectionsState();
}

class _InterfaceSectionsState extends State<InterfaceSections> {
  InterfaceStore? _store;
  ThemeCatalog? _catalog;
  InterfacePrefs? _prefs;
  List<String> _icons = const [];
  List<String> _cursors = const [];
  StreamSubscription<void>? _changes;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final SettingsBackends b = SettingsScope.of(context);
    if (b.interface == _store) return;
    _store = b.interface;
    _catalog = b.themes;
    unawaited(_changes?.cancel());
    _changes = _store?.changes.listen((_) => _load());
    _load();
    final ThemeCatalog? c = _catalog;
    if (c != null) {
      _icons = c.iconThemes();
      _cursors = c.cursorThemes();
    }
  }

  @override
  void dispose() {
    _changes?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final InterfaceStore? store = _store;
    if (store == null) return;
    final InterfacePrefs prefs = await store.load();
    if (mounted) setState(() => _prefs = prefs);
  }

  Future<void> _save(InterfacePrefs next) async {
    final InterfacePrefs previous = _prefs!;
    setState(() => _prefs = next);
    final bool ok = await runSettingsAction(context, 'change the appearance', () => _store!.save(next, previous: previous));
    if (!ok && mounted) setState(() => _prefs = previous);
  }

  /// [choices] plus [current] when it is not installed (or unknown).
  static List<String> _with(List<String> choices, String current) =>
      choices.contains(current) ? choices : [current, ...choices];

  @override
  Widget build(BuildContext context) {
    if (_store == null) {
      return const SettingsSection(
        title: 'Style',
        children: [SettingsMessage('Icon, cursor and font settings need GSettings (dconf) on Linux.')],
      );
    }
    final InterfacePrefs? prefs = _prefs;
    if (prefs == null) {
      return const SettingsSection(
        title: 'Style',
        children: [ListTile(leading: SmallProgress(), title: Text('Loading…'))],
      );
    }
    return Column(
      children: [
        SettingsSection(
          title: 'Style',
          children: [
            _dropdownRow<String>(
              icon: Icons.interests_rounded,
              title: 'Icons',
              subtitle: 'Icon theme of applications',
              value: prefs.iconTheme,
              items: _with(_icons, prefs.iconTheme),
              label: (s) => s,
              onChanged: (v) => _save(prefs.copyWith(iconTheme: v)),
            ),
            _dropdownRow<String>(
              icon: Icons.mouse_rounded,
              title: 'Cursor',
              subtitle: 'Window borders follow at the next sign-in',
              value: prefs.cursorTheme,
              items: _with(_cursors, prefs.cursorTheme),
              label: (s) => s,
              onChanged: (v) => _save(prefs.copyWith(cursorTheme: v)),
            ),
            _dropdownRow<int>(
              icon: Icons.open_in_full_rounded,
              title: 'Cursor size',
              subtitle: 'Larger cursors are easier to see',
              value: prefs.cursorSize,
              items: cursorSizes.contains(prefs.cursorSize) ? cursorSizes : ([...cursorSizes, prefs.cursorSize]..sort()),
              label: (s) => s <= 24 ? 'Default ($s px)' : '$s px',
              onChanged: (v) => _save(prefs.copyWith(cursorSize: v)),
            ),
            SwitchListTile(
              secondary: const Icon(Icons.animation_rounded),
              title: const Text('Animations'),
              subtitle: const Text('The same setting as Reduce motion in Accessibility'),
              value: prefs.animations,
              onChanged: (v) => _save(prefs.copyWith(animations: v)),
            ),
          ],
        ),
        SettingsSection(
          title: 'Fonts',
          children: [
            _fontRow(
              icon: Icons.text_fields_rounded,
              title: 'Interface',
              value: prefs.font,
              onChanged: (f) => _save(prefs.copyWith(font: f)),
            ),
            _fontRow(
              icon: Icons.article_rounded,
              title: 'Documents',
              value: prefs.documentFont,
              onChanged: (f) => _save(prefs.copyWith(documentFont: f)),
            ),
            _fontRow(
              icon: Icons.code_rounded,
              title: 'Monospace',
              value: prefs.monospaceFont,
              monospace: true,
              onChanged: (f) => _save(prefs.copyWith(monospaceFont: f)),
            ),
          ],
        ),
      ],
    );
  }

  Widget _dropdownRow<T>({
    required IconData icon,
    required String title,
    required String subtitle,
    required T value,
    required List<T> items,
    required String Function(T) label,
    required ValueChanged<T> onChanged,
  }) {
    return ListTile(
      leading: Icon(icon),
      title: Text(title),
      subtitle: Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis),
      trailing: SizedBox(
        width: 240,
        child: DropdownButton<T>(
          value: value,
          isExpanded: true,
          underline: const SizedBox.shrink(),
          items: [
            for (final T item in items)
              DropdownMenuItem(value: item, child: Text(label(item), maxLines: 1, overflow: TextOverflow.ellipsis)),
          ],
          onChanged: (v) {
            if (v != null && v != value) onChanged(v);
          },
        ),
      ),
    );
  }

  Widget _fontRow({
    required IconData icon,
    required String title,
    required FontSetting value,
    required ValueChanged<FontSetting> onChanged,
    bool monospace = false,
  }) {
    return ListTile(
      leading: Icon(icon),
      title: Text(title),
      subtitle: Text(value.format(), maxLines: 1, overflow: TextOverflow.ellipsis),
      trailing: SizedBox(
        width: 240,
        child: Row(
          children: [
            Expanded(
              child: OutlinedButton(
                onPressed: _catalog == null
                    ? null
                    : () async {
                        final String? family = await showDialog<String>(
                          context: context,
                          builder: (_) => FontPickerDialog(
                            title: '$title font',
                            current: value.family,
                            families: _catalog!.fontFamilies(monospace: monospace),
                          ),
                        );
                        if (family != null && family != value.family) onChanged(value.copyWith(family: family));
                      },
                child: Text(value.family, maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
            ),
            const SizedBox(width: 8),
            DropdownButton<double>(
              value: value.size,
              underline: const SizedBox.shrink(),
              items: [
                for (final double s in fontSizes.contains(value.size) ? fontSizes : ([...fontSizes, value.size]..sort()))
                  DropdownMenuItem(value: s, child: Text(FontSetting('', s).format().trim())),
              ],
              onChanged: (s) {
                if (s != null && s != value.size) onChanged(value.copyWith(size: s));
              },
            ),
          ],
        ),
      ),
    );
  }
}

/// A searchable list of font families.
class FontPickerDialog extends StatefulWidget {
  final String title;
  final String current;
  final Future<List<String>> families;

  const FontPickerDialog({required this.title, required this.current, required this.families, super.key});

  @override
  State<FontPickerDialog> createState() => _FontPickerDialogState();
}

class _FontPickerDialogState extends State<FontPickerDialog> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 420,
        height: 420,
        child: Column(
          children: [
            TextField(
              autofocus: true,
              decoration: const InputDecoration(hintText: 'Search fonts', prefixIcon: Icon(Icons.search_rounded)),
              onChanged: (q) => setState(() => _query = q.trim().toLowerCase()),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: FutureBuilder<List<String>>(
                future: widget.families,
                builder: (context, snapshot) {
                  if (!snapshot.hasData) return const Center(child: CircularProgressIndicator());
                  final List<String> shown =
                      snapshot.data!.where((f) => _query.isEmpty || f.toLowerCase().contains(_query)).toList();
                  if (snapshot.data!.isEmpty) return const Center(child: Text('No fonts found (fontconfig).'));
                  if (shown.isEmpty) return const Center(child: Text('No fonts match.'));
                  return ListView.builder(
                    itemCount: shown.length,
                    itemBuilder: (context, i) => ListTile(
                      dense: true,
                      selected: shown[i] == widget.current,
                      title: Text(shown[i]),
                      onTap: () => Navigator.of(context).pop(shown[i]),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
      actions: [TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel'))],
    );
  }
}
