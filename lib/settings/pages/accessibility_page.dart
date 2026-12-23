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
import 'package:pangolin/core/accessibility/accessibility_prefs.dart';
import 'package:pangolin/settings/backends.dart';
import 'package:pangolin/settings/widgets.dart';
import 'package:pangolin/widgets/accessibility_scope.dart';

/// Text size, contrast, motion and the screen reader. The values are the
/// desktop's standard GSettings keys, so GTK apps and Orca follow them too.
/// The page shows what [AccessibilityScope] last read; a save comes back
/// through the store's change notification.
class AccessibilityPage extends StatelessWidget {
  const AccessibilityPage({super.key});

  static String percent(double scale) => '${(scale * 100).round()}%';

  @override
  Widget build(BuildContext context) {
    final SettingsBackends backends = SettingsScope.of(context);
    final AccessibilityStore? store = backends.accessibility;
    final AccessibilityPrefs prefs = AccessibilityScope.of(context);

    if (store == null || !store.available) {
      return SettingsPage(
        title: 'Accessibility',
        children: [
          SettingsSection(
            children: [
              SettingsMessage(
                store == null
                    ? 'Accessibility settings are only available on Linux.'
                    : 'Accessibility settings need the desktop settings schemas '
                        '(the gsettings-desktop-schemas package).',
              ),
            ],
          ),
        ],
      );
    }

    Future<void> change(String what, AccessibilityPrefs next) async {
      await runSettingsAction(context, 'change $what', () => store.save(next, previous: prefs));
    }

    // A size set elsewhere (gsettings, another desktop) is shown as it is.
    final List<double> sizes = [
      ...textScaleChoices,
      if (!textScaleChoices.contains(prefs.textScale)) prefs.textScale,
    ]..sort();

    return SettingsPage(
      title: 'Accessibility',
      children: [
        SettingsSection(
          title: 'Seeing',
          children: [
            ListTile(
              leading: const Icon(Icons.format_size_rounded),
              title: const Text('Text size'),
              // The choices get a row of their own, so they keep room at 200%.
              subtitle: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Scales text in Tarsier and in GTK apps.'),
                  const SizedBox(height: 8),
                  SegmentedButton<double>(
                    showSelectedIcon: false,
                    segments: [
                      for (final double s in sizes) ButtonSegment(value: s, label: Text(percent(s))),
                    ],
                    selected: {prefs.textScale},
                    onSelectionChanged: (choice) => change('the text size', prefs.copyWith(textScale: choice.single)),
                  ),
                  const SizedBox(height: 4),
                ],
              ),
            ),
            SwitchListTile(
              secondary: const Icon(Icons.contrast_rounded),
              title: const Text('High contrast'),
              subtitle: const Text('Black and white surfaces with stronger outlines and colours.'),
              value: prefs.highContrast,
              onChanged: (on) => change('high contrast', prefs.copyWith(highContrast: on)),
            ),
            SwitchListTile(
              secondary: const Icon(Icons.animation_rounded),
              title: const Text('Reduce motion'),
              subtitle: const Text('Panels, windows and notifications appear without animation.'),
              value: prefs.reduceMotion,
              onChanged: (on) => change('reduce motion', prefs.copyWith(reduceMotion: on)),
            ),
          ],
        ),
        SettingsSection(
          title: 'Screen reader',
          children: [
            if (backends.screenReaderInstalled)
              SwitchListTile(
                secondary: const Icon(Icons.record_voice_over_outlined),
                title: const Text('Screen reader'),
                subtitle: const Text(
                  'Orca reads what is on the screen aloud. Super+Alt+S turns it on or off '
                  'from anywhere in the session.',
                ),
                isThreeLine: true,
                value: prefs.screenReader,
                onChanged: (on) => change('the screen reader', prefs.copyWith(screenReader: on)),
              )
            else
              const SettingsMessage(
                'The Orca screen reader is not installed. Install the orca package to use it.',
                icon: Icons.record_voice_over_outlined,
              ),
          ],
        ),
      ],
    );
  }
}
