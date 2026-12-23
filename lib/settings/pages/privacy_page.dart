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
import 'package:pangolin/core/appearance/appearance.dart';
import 'package:pangolin/settings/appearance_controller.dart';
import 'package:pangolin/settings/disk_encryption_section.dart';
import 'package:pangolin/settings/widgets.dart';

/// What the desktop may send to third parties (everything is off until the
/// user turns it on), and whether the disks are encrypted.
class PrivacyPage extends StatelessWidget {
  final AppearanceController controller;

  const PrivacyPage({required this.controller, super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final Appearance? a = controller.appearance;
        return SettingsPage(
          title: 'Privacy & Security',
          children: [
            SettingsSection(
              title: 'Online content',
              children: [
                if (a == null)
                  SettingsMessage(
                    controller.available
                        ? 'The Tarsier shell is not running.'
                        : 'Privacy settings are only available in a Tarsier '
                            'session.',
                  )
                else
                  SwitchListTile(
                    secondary: const Icon(Icons.cloud_download_outlined),
                    title: const Text('Online wallpapers'),
                    subtitle: const Text(
                      'The wallpaper picker may load the wallpaper list from '
                      'api.github.com, the picture of the day from bing.com, '
                      'and images from addresses you enter. These sites see '
                      'your IP address.',
                    ),
                    isThreeLine: true,
                    value: a.onlineWallpapers,
                    onChanged: (on) => runSettingsAction(
                      context,
                      'change online wallpapers',
                      () => controller.setOnlineWallpapers(on),
                    ),
                  ),
              ],
            ),
            const DiskEncryptionSection(),
          ],
        );
      },
    );
  }
}
