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
import 'package:pangolin/core/audio/pipewire.dart';
import 'package:pangolin/settings/backends.dart';
import 'package:pangolin/settings/sound_controller.dart';
import 'package:pangolin/settings/widgets.dart';

/// Output and input devices, their volumes, applications playing or
/// recording, and sound card profiles, through PipeWire (pw-dump, wpctl).
class SoundPage extends StatefulWidget {
  const SoundPage({super.key});

  @override
  State<SoundPage> createState() => _SoundPageState();
}

class _SoundPageState extends State<SoundPage> {
  PipeWireAudio? _audio;
  SoundController? _controller;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final PipeWireAudio? audio = SettingsScope.of(context).sound;
    if (audio == _audio) return;
    _audio = audio;
    _controller?.dispose();
    _controller = audio == null || !audio.available ? null : (SoundController(audio)..start());
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final SoundController? controller = _controller;
    if (controller == null) {
      return const SettingsPage(
        title: 'Sound',
        children: [
          SettingsSection(
            title: 'Output',
            children: [
              SettingsMessage(
                'No audio output found. PipeWire and WirePlumber must be running.',
                icon: Icons.volume_off_rounded,
              ),
            ],
          ),
        ],
      );
    }
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final AudioGraph? graph = controller.graph;
        if (graph == null) {
          return SettingsPage(
            title: 'Sound',
            children: [
              SettingsSection(
                children: [
                  if (controller.error != null)
                    const SettingsMessage(
                      'No audio output found. PipeWire and WirePlumber must be running.',
                      icon: Icons.volume_off_rounded,
                    )
                  else
                    const ListTile(leading: SmallProgress(), title: Text('Loading…')),
                ],
              ),
            ],
          );
        }
        return SettingsPage(
          title: 'Sound',
          children: [
            _DeviceSection(
              controller: controller,
              title: 'Output',
              devices: graph.outputs,
              current: graph.defaultOf(AudioNodeKind.output),
              deviceLabel: 'Output device',
              volumeLabel: 'Volume',
              emptyText: 'No output device. Check that the sound card is not turned off below.',
              icon: Icons.volume_up_rounded,
              mutedIcon: Icons.volume_off_rounded,
            ),
            _DeviceSection(
              controller: controller,
              title: 'Input',
              devices: graph.inputs,
              current: graph.defaultOf(AudioNodeKind.input),
              deviceLabel: 'Input device',
              volumeLabel: 'Microphone volume',
              emptyText: 'No microphone or other input device.',
              icon: Icons.mic_rounded,
              mutedIcon: Icons.mic_off_rounded,
            ),
            SettingsSection(
              title: 'Applications',
              children: [
                if (graph.playback.isEmpty && graph.recording.isEmpty)
                  const SettingsMessage('No application is playing or recording sound.',
                      icon: Icons.apps_rounded),
                for (final AudioNode n in graph.playback) _StreamTile(controller: controller, node: n),
                for (final AudioNode n in graph.recording) _StreamTile(controller: controller, node: n),
              ],
            ),
            if (graph.cards.isNotEmpty)
              SettingsSection(
                title: 'Sound cards',
                children: [
                  for (final AudioCard card in graph.cards) _CardTile(controller: controller, card: card),
                ],
              ),
          ],
        );
      },
    );
  }
}

class _DeviceSection extends StatelessWidget {
  final SoundController controller;
  final String title;
  final List<AudioNode> devices;
  final AudioNode? current;
  final String deviceLabel;
  final String volumeLabel;
  final String emptyText;
  final IconData icon;
  final IconData mutedIcon;

  const _DeviceSection({
    required this.controller,
    required this.title,
    required this.devices,
    required this.current,
    required this.deviceLabel,
    required this.volumeLabel,
    required this.emptyText,
    required this.icon,
    required this.mutedIcon,
  });

  @override
  Widget build(BuildContext context) {
    final AudioNode? node = current;
    if (node == null) {
      return SettingsSection(title: title, children: [SettingsMessage(emptyText, icon: mutedIcon)]);
    }
    return SettingsSection(
      title: title,
      children: [
        ListTile(
          leading: Icon(title == 'Output' ? Icons.speaker_rounded : Icons.settings_voice_rounded),
          title: Text(deviceLabel),
          subtitle: Text(
            devices.length < 2 ? node.label : '${devices.length} devices available',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: devices.length < 2
              ? null
              : _Compact(
                  child: DropdownButton<int>(
                    value: node.id,
                    isExpanded: true,
                    underline: const SizedBox.shrink(),
                    items: [
                      for (final AudioNode d in devices)
                        DropdownMenuItem(
                          value: d.id,
                          child: Text(d.label, maxLines: 1, overflow: TextOverflow.ellipsis),
                        ),
                    ],
                    onChanged: (id) {
                      if (id == null || id == node.id) return;
                      final AudioNode chosen = devices.firstWhere((d) => d.id == id);
                      runSettingsAction(context, 'change the $title device', () => controller.setDefault(chosen));
                    },
                  ),
                ),
        ),
        _VolumeTile(
          controller: controller,
          node: node,
          label: volumeLabel,
          subtitle: node.label,
          icon: icon,
          mutedIcon: mutedIcon,
        ),
      ],
    );
  }
}

/// The width of the controls on the right of a row, so every row's
/// sliders and menus line up.
class _Compact extends StatelessWidget {
  final Widget child;
  const _Compact({required this.child});

  static const double width = 320;

  @override
  Widget build(BuildContext context) => SizedBox(width: width, child: child);
}

/// Icon, label and description on the left; slider, level and mute on
/// the right.
class _VolumeTile extends StatelessWidget {
  final SoundController controller;
  final AudioNode node;
  final String label;
  final String? subtitle;
  final IconData icon;
  final IconData mutedIcon;

  const _VolumeTile({
    required this.controller,
    required this.node,
    required this.label,
    required this.icon,
    required this.mutedIcon,
    this.subtitle,
  });

  @override
  Widget build(BuildContext context) {
    final int percent = (node.volume.clamp(0.0, 1.0) * 100).round();
    return ListTile(
      leading: Icon(node.muted ? mutedIcon : icon),
      title: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: subtitle == null ? null : Text(subtitle!, maxLines: 1, overflow: TextOverflow.ellipsis),
      trailing: _Compact(
        child: Row(
          children: [
            Expanded(
              child: Slider(
                value: node.volume.clamp(0.0, 1.0),
                onChanged: node.muted ? null : (v) => controller.setVolume(node, v),
                semanticFormatterCallback: (v) => '$label ${(v * 100).round()} percent',
              ),
            ),
            SizedBox(
              width: 48,
              child: Text(
                node.muted ? 'Muted' : '$percent%',
                textAlign: TextAlign.end,
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            ),
            IconButton(
              icon: Icon(node.muted ? mutedIcon : icon),
              tooltip: node.muted ? 'Unmute $label' : 'Mute $label',
              isSelected: node.muted,
              onPressed: () => runSettingsAction(
                context,
                node.muted ? 'unmute' : 'mute',
                () => controller.setMuted(node, !node.muted),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StreamTile extends StatelessWidget {
  final SoundController controller;
  final AudioNode node;

  const _StreamTile({required this.controller, required this.node});

  @override
  Widget build(BuildContext context) {
    final bool recording = node.kind == AudioNodeKind.recording;
    return _VolumeTile(
      controller: controller,
      node: node,
      label: node.label,
      subtitle: recording ? 'Recording${node.detail != null ? ': ${node.detail}' : ''}' : node.detail ?? 'Playing',
      icon: recording ? Icons.mic_rounded : Icons.music_note_rounded,
      mutedIcon: recording ? Icons.mic_off_rounded : Icons.music_off_rounded,
    );
  }
}

class _CardTile extends StatelessWidget {
  final SoundController controller;
  final AudioCard card;

  const _CardTile({required this.controller, required this.card});

  @override
  Widget build(BuildContext context) {
    final List<AudioProfile> choices = card.profiles.where((p) => p.available || p.index == card.activeProfile).toList();
    final bool known = choices.any((p) => p.index == card.activeProfile);
    return ListTile(
      leading: const Icon(Icons.speaker_group_rounded),
      title: Text(card.label),
      subtitle: const Text('Profile'),
      trailing: choices.isEmpty
          ? null
          : _Compact(
              child: DropdownButton<int>(
                value: known ? card.activeProfile : null,
                hint: const Text('Choose'),
                isExpanded: true,
                underline: const SizedBox.shrink(),
                items: [
                  for (final AudioProfile p in choices)
                    DropdownMenuItem(
                      value: p.index,
                      child: Text(p.description, maxLines: 1, overflow: TextOverflow.ellipsis),
                    ),
                ],
                onChanged: (index) {
                  if (index == null || index == card.activeProfile) return;
                  runSettingsAction(context, 'change the profile', () => controller.setProfile(card, index));
                },
              ),
            ),
    );
  }
}
