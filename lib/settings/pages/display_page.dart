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
import 'package:pangolin/core/display/outputs.dart';
import 'package:pangolin/services/brightness.dart';
import 'package:pangolin/settings/backends.dart';
import 'package:pangolin/settings/night_light_section.dart';
import 'package:pangolin/settings/widgets.dart';

/// Seconds before an unconfirmed display change is undone.
const int displayConfirmSeconds = 15;

String transformLabel(String t) => switch (t) {
      'normal' => 'Normal',
      '90' => '90°',
      '180' => '180°',
      '270' => '270°',
      _ => t,
    };

String scaleLabel(double s) => '${(s * 100).round()}%';

/// Moves output [index] one place left (-1) or right (+1) in [outputs].
List<OutputInfo> moveOutput(List<OutputInfo> outputs, int index, int delta) {
  final int target = index + delta;
  if (target < 0 || target >= outputs.length) return outputs;
  final List<OutputInfo> copy = [...outputs];
  final OutputInfo o = copy.removeAt(index);
  copy.insert(target, o);
  return copy;
}

/// Brightness of the built-in panel, and the layout of every display
/// (wlr-randr / wlr-output-management).
class DisplayPage extends StatefulWidget {
  const DisplayPage({super.key});

  @override
  State<DisplayPage> createState() => _DisplayPageState();
}

class _DisplayPageState extends State<DisplayPage> {
  BrightnessService get _brightness => BrightnessService.current;

  OutputManager? _manager;
  List<OutputInfo>? _current;
  List<OutputInfo>? _draft;
  Object? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _brightness.refresh();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final OutputManager? manager = SettingsScope.of(context).outputs;
    if (manager == _manager) return;
    _manager = manager;
    _load();
  }

  Future<void> _load() async {
    final OutputManager? manager = _manager;
    if (manager == null || !manager.available) return;
    try {
      final List<OutputInfo> outputs = await manager.read();
      if (!mounted) return;
      setState(() {
        _current = outputs;
        _draft = outputs;
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  bool get _dirty {
    final List<OutputInfo>? a = _current, b = _draft;
    if (a == null || b == null) return false;
    if (a.length != b.length) return true;
    for (int i = 0; i < a.length; i++) {
      if (a[i].name != b[i].name || a[i].config != b[i].config) return true;
    }
    return false;
  }

  void _edit(int index, OutputConfig config) {
    setState(() {
      _draft = [..._draft!]..[index] = _draft![index].withConfig(config);
    });
  }

  Future<void> _apply() async {
    final List<OutputInfo> previous = _current!;
    final List<OutputInfo> next = layoutLeftToRight(_draft!);
    setState(() => _busy = true);
    final bool applied = await runSettingsAction(
      context,
      'change the display settings',
      () => _manager!.apply(next),
    );
    if (!mounted) return;
    if (!applied) {
      setState(() => _busy = false);
      return;
    }
    final bool keep = await showDialog<bool>(
          context: context,
          barrierDismissible: false,
          builder: (_) => const KeepDisplaySettingsDialog(),
        ) ??
        false;
    if (!mounted) return;
    if (keep) {
      await runSettingsAction(
        context,
        'save the display settings',
        () => _manager!.save(next),
      );
    } else {
      await runSettingsAction(
        context,
        'restore the display settings',
        () => _manager!.apply(previous),
      );
    }
    setState(() => _busy = false);
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _brightness,
      builder: (context, _) {
        return SettingsPage(
          title: 'Display',
          children: [
            ..._outputs(),
            SettingsSection(
              title: 'Brightness',
              children: [
                if (_brightness.available)
                  ListTile(
                    leading: const Icon(Icons.brightness_6_rounded),
                    title: const Text('Screen brightness'),
                    subtitle: Slider(
                      value: _brightness.brightness.clamp(0.0, 1.0),
                      onChanged: _brightness.setBrightness,
                    ),
                    trailing:
                        Text('${(_brightness.brightness * 100).round()}%'),
                  )
                else
                  const SettingsMessage(
                    'This display has no adjustable backlight. External '
                    'monitors are adjusted with their own controls.',
                  ),
              ],
            ),
            const NightLightSection(),
          ],
        );
      },
    );
  }

  List<Widget> _outputs() {
    final OutputManager? manager = _manager;
    if (manager == null) {
      return const [
        SettingsSection(
          title: 'Displays',
          children: [
            SettingsMessage('Display layout is only available in a Tarsier '
                'session on Linux.'),
          ],
        ),
      ];
    }
    if (!manager.available) {
      return const [
        SettingsSection(
          title: 'Displays',
          children: [
            SettingsMessage('Display layout needs wlr-randr (install the '
                'wlr-randr package).'),
          ],
        ),
      ];
    }
    if (_error != null) {
      return [
        SettingsSection(
          title: 'Displays',
          children: [
            SettingsMessage('Could not read the displays: $_error',
                icon: Icons.error_outline_rounded),
          ],
        ),
      ];
    }
    final List<OutputInfo>? draft = _draft;
    if (draft == null) {
      return const [
        SettingsSection(
          title: 'Displays',
          children: [ListTile(leading: SmallProgress(), title: Text('Loading…'))],
        ),
      ];
    }
    final int enabledCount = draft.where((o) => o.config.enabled).length;
    return [
      for (int i = 0; i < draft.length; i++)
        _outputCard(draft, i, enabledCount),
      Padding(
        padding: const EdgeInsets.only(bottom: 20),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            TextButton(
              onPressed: _dirty && !_busy
                  ? () => setState(() => _draft = _current)
                  : null,
              child: const Text('Reset'),
            ),
            const SizedBox(width: 8),
            FilledButton(
              onPressed: _dirty && !_busy ? _apply : null,
              child: const Text('Apply'),
            ),
          ],
        ),
      ),
    ];
  }

  Widget _outputCard(List<OutputInfo> draft, int i, int enabledCount) {
    final OutputInfo o = draft[i];
    final OutputConfig c = o.config;
    final bool multiple = draft.length > 1;
    return SettingsSection(
      title: multiple ? '${i + 1}. ${o.displayName}' : o.displayName,
      children: [
        ListTile(
          leading: Icon(o.builtIn ? Icons.laptop_rounded : Icons.monitor_rounded),
          title: Text(o.name),
          subtitle: o.detail.isEmpty ? null : Text(o.detail),
          trailing: multiple
              ? Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: 'Move left',
                      icon: const Icon(Icons.arrow_back_rounded),
                      onPressed: i == 0 || _busy
                          ? null
                          : () => setState(() => _draft = moveOutput(draft, i, -1)),
                    ),
                    IconButton(
                      tooltip: 'Move right',
                      icon: const Icon(Icons.arrow_forward_rounded),
                      onPressed: i == draft.length - 1 || _busy
                          ? null
                          : () => setState(() => _draft = moveOutput(draft, i, 1)),
                    ),
                  ],
                )
              : null,
        ),
        if (multiple)
          SwitchListTile(
            title: const Text('Use this display'),
            value: c.enabled,
            // The last display that is on cannot be turned off.
            onChanged: _busy || (c.enabled && enabledCount == 1)
                ? null
                : (on) => _edit(i, c.copyWith(enabled: on)),
          ),
        if (c.enabled) ...[
          if (o.modes.isNotEmpty)
            _dropdown<OutputMode>(
              'Resolution',
              c.mode ?? o.modes.first,
              [
                for (final OutputMode m in {...o.modes, if (c.mode != null) c.mode!})
                  DropdownMenuItem(
                    value: m,
                    child: Text(m.preferred ? '${m.label} (recommended)' : m.label),
                  ),
              ],
              (m) => _edit(i, c.copyWith(mode: m)),
            ),
          _dropdown<double>(
            'Scale',
            c.scale,
            [
              for (final double s in {...outputScales, c.scale}.toList()..sort())
                DropdownMenuItem(value: s, child: Text(scaleLabel(s))),
            ],
            (s) => _edit(i, c.copyWith(scale: s)),
          ),
          _dropdown<String>(
            'Rotation',
            c.transform,
            [
              for (final String t in {'normal', '90', '180', '270', c.transform})
                DropdownMenuItem(value: t, child: Text(transformLabel(t))),
            ],
            (t) => _edit(i, c.copyWith(transform: t)),
          ),
        ],
      ],
    );
  }

  Widget _dropdown<T>(
    String label,
    T value,
    List<DropdownMenuItem<T>> items,
    ValueChanged<T> onChanged,
  ) {
    return ListTile(
      title: Text(label),
      trailing: DropdownButton<T>(
        value: value,
        items: items,
        onChanged: _busy
            ? null
            : (v) {
                if (v != null) onChanged(v);
              },
      ),
    );
  }
}

/// "Keep these display settings?" with a countdown; pops false (revert)
/// when the time runs out, so an unusable configuration undoes itself.
class KeepDisplaySettingsDialog extends StatefulWidget {
  final int seconds;

  const KeepDisplaySettingsDialog({this.seconds = displayConfirmSeconds, super.key});

  @override
  State<KeepDisplaySettingsDialog> createState() =>
      _KeepDisplaySettingsDialogState();
}

class _KeepDisplaySettingsDialogState extends State<KeepDisplaySettingsDialog> {
  late int _left = widget.seconds;
  late final Timer _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_left <= 1) {
        _timer.cancel();
        Navigator.of(context).pop(false);
        return;
      }
      setState(() => _left--);
    });
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Keep these display settings?'),
      content: Text('The previous settings come back in $_left s.'),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Revert'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('Keep'),
        ),
      ],
    );
  }
}
