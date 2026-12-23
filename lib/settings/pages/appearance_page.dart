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

import 'package:dahlia_shared/dahlia_shared.dart' show BuiltinColor;
import 'package:flutter/material.dart';
import 'package:pangolin/core/appearance/appearance.dart';
import 'package:pangolin/settings/appearance_controller.dart';
import 'package:pangolin/settings/interface_sections.dart';
import 'package:pangolin/settings/widgets.dart';

/// Dark mode, accent color and wallpaper of the shell. The shell owns
/// these; Settings changes them through `io.tarsier.Shell`.
class AppearancePage extends StatelessWidget {
  final AppearanceController controller;

  const AppearancePage({required this.controller, super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final Appearance? a = controller.appearance;
        return SettingsPage(
          title: 'Appearance',
          children: [
            if (a == null)
              SettingsSection(
                children: [
                  SettingsMessage(
                    controller.available
                        ? 'The Tarsier shell is not running, so its '
                            'appearance cannot be changed.'
                        : 'Appearance settings are only available in a '
                            'Tarsier session.',
                    icon: Icons.palette_outlined,
                  ),
                ],
              )
            else ...[
              SettingsSection(
                children: [
                  SwitchListTile(
                    secondary: const Icon(Icons.dark_mode_rounded),
                    title: const Text('Dark mode'),
                    value: a.darkMode,
                    onChanged: (on) => runSettingsAction(
                      context,
                      'change dark mode',
                      () => controller.setDarkMode(on),
                    ),
                  ),
                ],
              ),
              SettingsSection(
                title: 'Accent color',
                children: [
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Wrap(
                      spacing: 12,
                      runSpacing: 12,
                      children: [
                        for (final String name in accentColorNames)
                          _AccentSwatch(
                            name: name,
                            selected: a.accentColor == name,
                            onTap: () => runSettingsAction(
                              context,
                              'change the accent color',
                              () => controller.setAccentColor(name),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
              SettingsSection(
                title: 'Wallpaper',
                children: [
                  ListTile(
                    leading: const Icon(Icons.wallpaper_rounded),
                    title: const Text('Change the wallpaper…'),
                    subtitle: const Text('Opens the picker on the desktop'),
                    onTap: () => runSettingsAction(
                      context,
                      'open the wallpaper picker',
                      controller.showWallpaperPicker,
                    ),
                  ),
                ],
              ),
            ],
            // GSettings, not the shell: works without it.
            const InterfaceSections(),
          ],
        );
      },
    );
  }
}

class _AccentSwatch extends StatelessWidget {
  final String name;
  final bool selected;
  final VoidCallback onTap;

  const _AccentSwatch({
    required this.name,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final Color color = BuiltinColor.getFromName(name)?.value ?? Colors.grey;
    return Tooltip(
      message: name[0].toUpperCase() + name.substring(1),
      child: Semantics(
        selected: selected,
        button: true,
        label: '$name accent color',
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: color,
              shape: BoxShape.circle,
              border: selected
                  ? Border.all(
                      color: Theme.of(context).colorScheme.onSurface,
                      width: 3,
                    )
                  : null,
            ),
            child: selected
                ? const Icon(Icons.check_rounded, color: Colors.white)
                : null,
          ),
        ),
      ),
    );
  }
}
