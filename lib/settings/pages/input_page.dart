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
import 'package:pangolin/core/input/input_config.dart';
import 'package:pangolin/settings/backends.dart';
import 'package:pangolin/settings/widgets.dart';

/// Caps Lock choices: label → XKB option (null = keep Caps Lock).
const Map<String, String?> capsLockChoices = {
  'Caps Lock': null,
  'Escape': 'caps:escape',
  'Ctrl': 'ctrl:nocaps',
  'Disabled': 'caps:none',
};

/// Compose key choices: label → XKB option (null = no compose key).
const Map<String, String?> composeChoices = {
  'None': null,
  'Right Alt': 'compose:ralt',
  'Menu': 'compose:menu',
  'Right Ctrl': 'compose:rctrl',
};

/// [options] with whichever of [choices] it holds replaced by [option].
List<String> replaceChoice(List<String> options, Map<String, String?> choices, String? option) => [
      for (final String o in options)
        if (!choices.containsValue(o)) o,
      if (option != null) option,
    ];

String? currentChoice(List<String> options, Map<String, String?> choices) {
  for (final String? value in choices.values) {
    if (value != null && options.contains(value)) return value;
  }
  return null;
}

/// Keyboard layout and repeat, mouse and touchpad (labwc + libinput).
class InputPage extends StatefulWidget {
  const InputPage({super.key});

  @override
  State<InputPage> createState() => _InputPageState();
}

class _InputPageState extends State<InputPage> {
  InputConfigStore? _store;
  InputConfig? _config;
  List<XkbLayout> _layouts = const [];
  Object? _loadError;
  bool _saving = false;

  // Slider positions while dragging; saved on release.
  double? _rate;
  double? _delay;
  double? _touchpadSpeed;
  double? _mouseSpeed;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final InputConfigStore? store = SettingsScope.of(context).input;
    if (store != _store) {
      _store = store;
      _load();
    }
  }

  Future<void> _load() async {
    final InputConfigStore? store = _store;
    if (store == null) return;
    try {
      final InputConfig config = await store.load();
      final List<XkbLayout> layouts = await store.layouts();
      if (!mounted) return;
      setState(() {
        _config = config;
        _layouts = layouts;
      });
    } catch (e) {
      if (mounted) setState(() => _loadError = e);
    }
  }

  Future<void> _save(InputConfig config) async {
    final InputConfig? previous = _config;
    setState(() {
      _config = config;
      _saving = true;
    });
    final bool ok = await runSettingsAction(
      context,
      'apply the input settings',
      () => _store!.save(config),
    );
    if (!mounted) return;
    setState(() {
      _saving = false;
      _rate = _delay = _touchpadSpeed = _mouseSpeed = null;
      if (!ok) _config = previous;
    });
  }

  @override
  Widget build(BuildContext context) {
    final InputConfigStore? store = _store;
    final InputConfig? config = _config;
    return SettingsPage(
      title: 'Keyboard & Mouse',
      children: [
        if (store == null)
          const SettingsSection(
            children: [
              SettingsMessage('Input settings are only available in a Tarsier session on Linux.'),
            ],
          )
        else if (_loadError != null)
          SettingsSection(
            children: [SettingsMessage('Could not read the input settings: $_loadError')],
          )
        else if (config == null)
          const SettingsSection(
            children: [ListTile(leading: SmallProgress(), title: Text('Loading…'))],
          )
        else ...[
          if (store.usesCustomLabwcConfig)
            const SettingsSection(
              children: [
                SettingsMessage(
                  'You use your own labwc configuration (~/.config/tarsier/labwc), '
                  'so these settings have no effect. Remove or rename that folder '
                  'to use them.',
                  icon: Icons.warning_amber_rounded,
                ),
              ],
            )
          else if (!store.available)
            const SettingsSection(
              children: [
                SettingsMessage(
                  'tarsier-labwc-config is not installed, so these settings '
                  'cannot be applied.',
                  icon: Icons.warning_amber_rounded,
                ),
              ],
            ),
          SettingsSection(title: 'Keyboard', children: _keyboard(config)),
          SettingsSection(title: 'Touchpad', children: _touchpad(config)),
          SettingsSection(title: 'Mouse', children: _mouse(config)),
        ],
      ],
    );
  }

  bool get _enabled => !_saving && _store!.available && !_store!.usesCustomLabwcConfig;

  XkbLayout? _layout(String? name) {
    for (final XkbLayout l in _layouts) {
      if (l.name == name) return l;
    }
    return null;
  }

  List<Widget> _keyboard(InputConfig config) {
    final XkbLayout? layout = _layout(config.primaryLayout);
    final String layoutLabel = config.primaryLayout == null
        ? 'System default'
        : layout?.description ?? config.primaryLayout!;
    final List<XkbVariant> variants = layout?.variants ?? const [];
    final String variant = config.primaryVariant;
    return [
      ListTile(
        leading: const Icon(Icons.keyboard_rounded),
        title: const Text('Layout'),
        subtitle: Text(layoutLabel),
        trailing: const Icon(Icons.chevron_right_rounded),
        enabled: _enabled && _layouts.isNotEmpty,
        onTap: () => _pickLayout(config),
      ),
      if (_layouts.isEmpty)
        const SettingsMessage(
          'The list of keyboard layouts (xkb-data) is not installed.',
        ),
      if (variants.isNotEmpty)
        ListTile(
          leading: const SizedBox(width: 24),
          title: const Text('Variant'),
          trailing: DropdownButton<String>(
            value: variants.any((v) => v.name == variant) ? variant : '',
            onChanged: !_enabled
                ? null
                : (v) {
                    if (v == null || v == variant) return;
                    final List<String> all = [...config.variants];
                    while (all.length < config.layouts.length) {
                      all.add('');
                    }
                    all[0] = v;
                    _save(config.copyWith(variants: all));
                  },
            items: [
              const DropdownMenuItem(value: '', child: Text('Default')),
              for (final XkbVariant v in variants)
                DropdownMenuItem(
                  value: v.name,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 280),
                    child: Text(v.description, overflow: TextOverflow.ellipsis),
                  ),
                ),
            ],
          ),
        ),
      _optionTile('Caps Lock key acts as', capsLockChoices, config),
      _optionTile('Compose key', composeChoices, config),
      _slider(
        title: 'Repeat delay',
        value: _delay ?? config.repeatDelay.toDouble(),
        min: InputConfig.minRepeatDelay.toDouble(),
        max: InputConfig.maxRepeatDelay.toDouble(),
        divisions: (InputConfig.maxRepeatDelay - InputConfig.minRepeatDelay) ~/ 50,
        label: (v) => '${v.round()} ms',
        onChanged: (v) => setState(() => _delay = v),
        onChangeEnd: (v) => _save(config.copyWith(repeatDelay: v.round())),
      ),
      _slider(
        title: 'Repeat rate',
        value: _rate ?? config.repeatRate.toDouble(),
        min: InputConfig.minRepeatRate.toDouble(),
        max: InputConfig.maxRepeatRate.toDouble(),
        divisions: InputConfig.maxRepeatRate - InputConfig.minRepeatRate,
        label: (v) => '${v.round()} per second',
        onChanged: (v) => setState(() => _rate = v),
        onChangeEnd: (v) => _save(config.copyWith(repeatRate: v.round())),
      ),
      const Padding(
        padding: EdgeInsets.fromLTRB(16, 0, 16, 12),
        child: TextField(
          decoration: InputDecoration(labelText: 'Type here to test the repeat settings', hintText: 'Type here to test the repeat settings'),
        ),
      ),
    ];
  }

  Widget _optionTile(String title, Map<String, String?> choices, InputConfig config) {
    final String? current = currentChoice(config.options, choices);
    return ListTile(
      leading: const SizedBox(width: 24),
      title: Text(title),
      trailing: DropdownButton<String?>(
        value: current,
        onChanged: !_enabled
            ? null
            : (v) {
                if (v == current) return;
                _save(config.copyWith(options: replaceChoice(config.options, choices, v)));
              },
        items: [
          for (final MapEntry<String, String?> e in choices.entries)
            DropdownMenuItem(value: e.value, child: Text(e.key)),
        ],
      ),
    );
  }

  List<Widget> _touchpad(InputConfig config) => [
        SwitchListTile(
          secondary: const Icon(Icons.touch_app_rounded),
          title: const Text('Tap to click'),
          value: config.touchpadTap,
          onChanged: _enabled ? (v) => _save(config.copyWith(touchpadTap: v)) : null,
        ),
        SwitchListTile(
          secondary: const Icon(Icons.swap_vert_rounded),
          title: const Text('Natural scrolling'),
          subtitle: const Text('Content moves with your fingers'),
          value: config.touchpadNaturalScroll,
          onChanged: _enabled ? (v) => _save(config.copyWith(touchpadNaturalScroll: v)) : null,
        ),
        SwitchListTile(
          secondary: const Icon(Icons.keyboard_alt_outlined),
          title: const Text('Disable while typing'),
          value: config.touchpadDisableWhileTyping,
          onChanged:
              _enabled ? (v) => _save(config.copyWith(touchpadDisableWhileTyping: v)) : null,
        ),
        _speedSlider(
          _touchpadSpeed ?? config.touchpadPointerSpeed,
          (v) => setState(() => _touchpadSpeed = v),
          (v) => _save(config.copyWith(touchpadPointerSpeed: v)),
        ),
      ];

  List<Widget> _mouse(InputConfig config) => [
        SwitchListTile(
          secondary: const Icon(Icons.mouse_rounded),
          title: const Text('Left-handed buttons'),
          subtitle: const Text('Also applies to touchpads'),
          value: config.leftHanded,
          onChanged: _enabled ? (v) => _save(config.copyWith(leftHanded: v)) : null,
        ),
        SwitchListTile(
          secondary: const Icon(Icons.swap_vert_rounded),
          title: const Text('Natural scrolling'),
          value: config.mouseNaturalScroll,
          onChanged: _enabled ? (v) => _save(config.copyWith(mouseNaturalScroll: v)) : null,
        ),
        _speedSlider(
          _mouseSpeed ?? config.mousePointerSpeed,
          (v) => setState(() => _mouseSpeed = v),
          (v) => _save(config.copyWith(mousePointerSpeed: v)),
        ),
      ];

  Widget _speedSlider(
    double value,
    ValueChanged<double> onChanged,
    ValueChanged<double> onChangeEnd,
  ) =>
      _slider(
        title: 'Pointer speed',
        value: value,
        min: -1,
        max: 1,
        divisions: 40,
        label: (v) => v == 0 ? 'Default' : (v < 0 ? 'Slower' : 'Faster'),
        onChanged: onChanged,
        onChangeEnd: (v) => onChangeEnd((v * 20).round() / 20),
      );

  Widget _slider({
    required String title,
    required double value,
    required double min,
    required double max,
    required int divisions,
    required String Function(double) label,
    required ValueChanged<double> onChanged,
    required ValueChanged<double> onChangeEnd,
  }) {
    final double v = value.clamp(min, max);
    return ListTile(
      leading: const SizedBox(width: 24),
      title: Text(title),
      subtitle: Slider(
        value: v,
        min: min,
        max: max,
        divisions: divisions,
        label: label(v),
        onChanged: _enabled ? onChanged : null,
        onChangeEnd: _enabled ? onChangeEnd : null,
      ),
    );
  }

  Future<void> _pickLayout(InputConfig config) async {
    final String? picked = await showDialog<String>(
      context: context,
      builder: (_) => LayoutPickerDialog(layouts: _layouts, selected: config.primaryLayout),
    );
    if (picked == null || !mounted || picked == config.primaryLayout) return;
    // Replace the first layout; keep any extra layouts from the file.
    final List<String> layouts = picked.isEmpty
        ? const []
        : [picked, ...config.layouts.skip(1)];
    final List<String> variants = layouts.isEmpty
        ? const []
        : ['', ...config.variants.skip(1)].take(layouts.length).toList();
    await _save(config.copyWith(layouts: layouts, variants: variants));
  }
}

/// Searchable list of keyboard layouts; pops the layout name, '' for the
/// system default, or null on cancel.
class LayoutPickerDialog extends StatefulWidget {
  final List<XkbLayout> layouts;
  final String? selected;

  const LayoutPickerDialog({required this.layouts, this.selected, super.key});

  @override
  State<LayoutPickerDialog> createState() => _LayoutPickerDialogState();
}

class _LayoutPickerDialogState extends State<LayoutPickerDialog> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final String q = _query.toLowerCase();
    final List<XkbLayout> shown = widget.layouts
        .where((l) => q.isEmpty || l.description.toLowerCase().contains(q) || l.name.contains(q))
        .toList();
    return AlertDialog(
      title: const Text('Keyboard layout'),
      content: SizedBox(
        width: 420,
        height: 420,
        child: Column(
          children: [
            TextField(
              autofocus: true,
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search_rounded),
                hintText: 'Search layouts',
              ),
              onChanged: (v) => setState(() => _query = v),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: ListView(
                children: [
                  if (q.isEmpty)
                    ListTile(
                      title: const Text('System default'),
                      selected: widget.selected == null,
                      onTap: () => Navigator.of(context).pop(''),
                    ),
                  for (final XkbLayout l in shown)
                    ListTile(
                      title: Text(l.description),
                      subtitle: Text(l.name),
                      selected: l.name == widget.selected,
                      onTap: () => Navigator.of(context).pop(l.name),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
      ],
    );
  }
}
