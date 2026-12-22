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
import 'package:pangolin/services/brightness.dart';
import 'package:pangolin/settings/widgets.dart';

/// Built-in panel brightness (sysfs read, logind write).
class DisplayPage extends StatefulWidget {
  const DisplayPage({super.key});

  @override
  State<DisplayPage> createState() => _DisplayPageState();
}

class _DisplayPageState extends State<DisplayPage> {
  BrightnessService get _brightness => BrightnessService.current;

  @override
  void initState() {
    super.initState();
    _brightness.refresh();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _brightness,
      builder: (context, _) {
        return SettingsPage(
          title: 'Display',
          children: [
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
          ],
        );
      },
    );
  }
}
