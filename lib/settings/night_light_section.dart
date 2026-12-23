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
import 'package:pangolin/core/display/night_light.dart';
import 'package:pangolin/settings/backends.dart';
import 'package:pangolin/settings/widgets.dart';

/// Settings › Display › Night light: on/off, warmth, and the hours it is on.
/// Each change is saved at once and applied by restarting the night light
/// unit (tarsier-night-light → wlsunset).
class NightLightSection extends StatefulWidget {
  const NightLightSection({super.key});

  @override
  State<NightLightSection> createState() => _NightLightSectionState();
}

/// "Warm" to "Slightly warm", for the slider's value.
String warmthLabel(int kelvin) {
  if (kelvin <= 3000) return 'Very warm';
  if (kelvin <= 4000) return 'Warm';
  if (kelvin <= 5000) return 'Slightly warm';
  return 'Barely warm';
}

class _NightLightSectionState extends State<NightLightSection> {
  NightLightStore? _store;
  NightLightConfig? _config;

  /// The slider's position while dragging; saved on release.
  double? _dragging;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final NightLightStore? store = SettingsScope.of(context).nightLight;
    if (store == _store) return;
    _store = store;
    _load();
  }

  Future<void> _load() async {
    final NightLightStore? store = _store;
    if (store == null) return;
    final NightLightConfig config = await store.load();
    if (mounted) setState(() => _config = config);
  }

  Future<void> _save(NightLightConfig next) async {
    final NightLightConfig? previous = _config;
    setState(() => _config = next);
    final bool ok = await runSettingsAction(context, 'change night light', () => _store!.save(next));
    if (!ok && mounted) setState(() => _config = previous);
  }

  Future<void> _pickTime({required bool start}) async {
    final NightLightConfig config = _config!;
    final int minutes = start ? config.from : config.to;
    final TimeOfDay? picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: minutes ~/ 60, minute: minutes % 60),
      helpText: start ? 'Night light starts at' : 'Night light ends at',
    );
    if (picked == null || !mounted) return;
    final int value = picked.hour * 60 + picked.minute;
    await _save(start ? config.copyWith(from: value) : config.copyWith(to: value));
  }

  @override
  Widget build(BuildContext context) {
    final NightLightStore? store = _store;
    if (store == null) {
      return const SettingsSection(
        title: 'Night light',
        children: [SettingsMessage('Night light is only available in a Tarsier session on Linux.')],
      );
    }
    if (!store.available) {
      return const SettingsSection(
        title: 'Night light',
        children: [SettingsMessage('Night light needs wlsunset (install the wlsunset package).')],
      );
    }
    final NightLightConfig? config = _config;
    if (config == null) {
      return const SettingsSection(
        title: 'Night light',
        children: [ListTile(leading: SmallProgress(), title: Text('Loading…'))],
      );
    }
    final MaterialLocalizations l10n = MaterialLocalizations.of(context);
    String time(int minutes) => l10n.formatTimeOfDay(
          TimeOfDay(hour: minutes ~/ 60, minute: minutes % 60),
          alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
        );
    // Warmer is to the right: the slider runs from 6000 K down to 2500 K.
    final double warmth = _dragging ?? (NightLightConfig.maxTemperature - config.temperature).toDouble();
    const double range = (NightLightConfig.maxTemperature - NightLightConfig.minTemperature) + 0.0;
    final int shownKelvin = NightLightConfig.maxTemperature - warmth.round();

    return SettingsSection(
      title: 'Night light',
      children: [
        SwitchListTile(
          secondary: const Icon(Icons.nightlight_round),
          title: const Text('Night light'),
          subtitle: Text(
            config.from == config.to
                ? 'Set different start and end times'
                : 'Warmer colours from ${time(config.from)} to ${time(config.to)}, to rest your eyes',
          ),
          value: config.enabled,
          onChanged: (v) => _save(config.copyWith(enabled: v)),
        ),
        ListTile(
          enabled: config.enabled,
          leading: const Icon(Icons.wb_twilight_rounded),
          title: const Text('Warmth'),
          subtitle: Slider(
            value: warmth.clamp(0.0, range),
            max: range,
            divisions: 35,
            label: warmthLabel(shownKelvin),
            semanticFormatterCallback: (_) => '${warmthLabel(shownKelvin)}, $shownKelvin kelvin',
            onChanged: config.enabled ? (v) => setState(() => _dragging = v) : null,
            onChangeEnd: (v) {
              setState(() => _dragging = null);
              _save(config.copyWith(temperature: NightLightConfig.maxTemperature - v.round()));
            },
          ),
          trailing: Text('$shownKelvin K'),
        ),
        ListTile(
          enabled: config.enabled,
          leading: const Icon(Icons.schedule_rounded),
          title: const Text('Starts at'),
          trailing: Text(time(config.from)),
          onTap: () => _pickTime(start: true),
        ),
        ListTile(
          enabled: config.enabled,
          leading: const Icon(Icons.wb_sunny_outlined),
          title: const Text('Ends at'),
          trailing: Text(time(config.to)),
          onTap: () => _pickTime(start: false),
        ),
      ],
    );
  }
}
