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
import 'package:pangolin/services/audio.dart';
import 'package:pangolin/settings/widgets.dart';

/// Output volume of the default sink, through PipeWire (wpctl).
class SoundPage extends StatefulWidget {
  const SoundPage({super.key});

  @override
  State<SoundPage> createState() => _SoundPageState();
}

class _SoundPageState extends State<SoundPage> {
  AudioService get _audio => AudioService.current;

  @override
  void initState() {
    super.initState();
    // The default sink may have changed while Settings was open elsewhere.
    _audio.refresh();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _audio,
      builder: (context, _) {
        final VolumeState? volume = _audio.volume;
        return SettingsPage(
          title: 'Sound',
          children: [
            SettingsSection(
              title: 'Output',
              children: volume == null
                  ? const [
                      SettingsMessage(
                        'No audio output found. PipeWire and WirePlumber '
                        'must be running.',
                        icon: Icons.volume_off_rounded,
                      ),
                    ]
                  : [
                      ListTile(
                        leading: Icon(
                          volume.muted || volume.volume == 0
                              ? Icons.volume_off_rounded
                              : Icons.volume_up_rounded,
                        ),
                        title: const Text('Volume'),
                        subtitle: Slider(
                          value: volume.volume.clamp(0.0, 1.0),
                          onChanged: volume.muted ? null : _audio.setVolume,
                        ),
                        trailing: Text(
                          '${(volume.volume * 100).round()}%',
                        ),
                      ),
                      SwitchListTile(
                        secondary: const Icon(Icons.volume_mute_rounded),
                        title: const Text('Mute'),
                        value: volume.muted,
                        onChanged: (muted) => runSettingsAction(
                          context,
                          muted ? 'mute' : 'unmute',
                          () => _audio.setMuted(muted),
                        ),
                      ),
                    ],
            ),
          ],
        );
      },
    );
  }
}
