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

import 'package:dahlia_shared/dahlia_shared.dart';
import 'package:flutter/material.dart';
import 'package:pangolin/components/overlays/quick_settings/quick_settings_overlay.dart';
import 'package:pangolin/components/overlays/quick_settings/widgets/qs_slider.dart';
import 'package:pangolin/components/overlays/quick_settings/widgets/qs_toggle_button.dart';
import 'package:pangolin/services/audio.dart';
import 'package:pangolin/services/bluetooth.dart';
import 'package:pangolin/services/brightness.dart';
import 'package:pangolin/services/network.dart';
import 'package:pangolin/services/notifications.dart';
import 'package:pangolin/utils/action_manager/action_manager.dart';
import 'package:pangolin/widgets/status/system_status.dart';
import 'package:yatl_flutter/yatl_flutter.dart';

/// The toggle grid. Each tile is backed by a real system service and only
/// appears when that service has something to control.
class QsQuickControls extends StatelessWidget {
  const QsQuickControls({super.key});

  @override
  Widget build(BuildContext context) {
    final NetworkService network = NetworkService.current;
    final BluetoothService bluetooth = BluetoothService.current;
    final NotificationService notifications = NotificationService.current;
    final CustomizationService customization = CustomizationService.current;

    return ListenableBuilder(
      listenable: Listenable.merge(
        [network, bluetooth, notifications, customization],
      ),
      builder: (context, _) {
        final NetworkState net = network.state;
        final BluetoothState bt = bluetooth.state;
        final bool? airplane = airplaneModeActive(net, bt);

        return Wrap(
          spacing: 6,
          runSpacing: 8,
          children: [
            if (net.hasWifi)
              QsToggleButton(
                title: ToggleProperty.singleState(
                  strings.quicksettingsOverlay.quickControlsNetworkTitle,
                ),
                icon: const ToggleProperty(
                  base: Icons.wifi_off_rounded,
                  active: Icons.wifi_rounded,
                ),
                subtitle: ToggleProperty.singleState(wifiSubtitle(net)),
                enabled: net.wifiEnabled,
                onPressed: net.wifiHardwareEnabled
                    ? (value) => _run(
                          value ? 'turn on Wi-Fi' : 'turn off Wi-Fi',
                          () => network.setWifiEnabled(value),
                        )
                    : null,
                onMenuPressed: () =>
                    QsController.pushRoute(context, "/pages/network"),
              ),
            if (bt.hasAdapter)
              QsToggleButton(
                title: ToggleProperty.singleState(
                  strings.quicksettingsOverlay.quickControlsBluetoothTitle,
                ),
                subtitle: ToggleProperty.singleState(bluetoothSubtitle(bt)),
                icon: const ToggleProperty(
                  base: Icons.bluetooth_disabled_rounded,
                  active: Icons.bluetooth_rounded,
                ),
                enabled: bt.powered,
                onPressed: (value) => _run(
                  value ? 'turn on Bluetooth' : 'turn off Bluetooth',
                  () => bluetooth.setPowered(value),
                ),
              ),
            if (airplane != null)
              QsToggleButton(
                title: ToggleProperty.singleState(
                  strings.quicksettingsOverlay.quickControlsAirplaneModeTitle,
                ),
                icon: const ToggleProperty(
                  base: Icons.airplanemode_off_rounded,
                  active: Icons.airplanemode_active_rounded,
                ),
                enabled: airplane,
                onPressed: (value) => _setAirplaneMode(value, net, bt),
              ),
            QsToggleButton(
              title: ToggleProperty.singleState(
                strings.quicksettingsOverlay.quickControlsDonotdisturbTitle,
              ),
              icon: const ToggleProperty(
                base: Icons.do_not_disturb_off_rounded,
                active: Icons.do_not_disturb_on_rounded,
              ),
              subtitle: ToggleProperty(
                base: strings.global.off,
                active: strings.global.on,
              ),
              enabled: notifications.doNotDisturb,
              onPressed: (value) => notifications.doNotDisturb = value,
            ),
            QsToggleButton(
              title: ToggleProperty.singleState(
                strings.quicksettingsOverlay.quickControlsThemeTitle,
              ),
              icon: const ToggleProperty(
                base: Icons.light_mode_outlined,
                active: Icons.dark_mode_outlined,
              ),
              enabled: customization.darkMode,
              onPressed: (value) => customization.darkMode = value,
              onMenuPressed: () =>
                  QsController.pushRoute(context, "/pages/theme"),
            ),
            QsToggleButton(
              title: ToggleProperty.singleState(
                strings.quicksettingsOverlay.quickControlsLanguageTitle,
              ),
              subtitle: ToggleProperty.singleState(
                context.locale.toLanguageTag(),
              ),
              icon: const ToggleProperty.singleState(Icons.language_rounded),
              onPressed: (_) {
                final int index =
                    context.supportedLocales.indexOf(context.locale);
                context.locale = context.supportedLocales[
                    (index + 1) % context.supportedLocales.length];
              },
              onMenuPressed: () =>
                  QsController.pushRoute(context, "/pages/language"),
            ),
          ],
        );
      },
    );
  }

  static Future<void> _setAirplaneMode(
    bool on,
    NetworkState net,
    BluetoothState bt,
  ) async {
    final String verb =
        on ? 'turn on airplane mode' : 'turn off airplane mode';
    await _run(verb, () async {
      final List<Future<void>> ops = [
        if (net.hasWifi) NetworkService.current.setWifiEnabled(!on),
        // Mobile broadband follows Wi-Fi; harmless without a modem.
        if (net.available) NetworkService.current.setWwanEnabled(!on),
        if (bt.hasAdapter) BluetoothService.current.setPowered(!on),
      ];
      await Future.wait(ops);
    });
  }

  static Future<void> _run(String verb, Future<void> Function() op) async {
    try {
      await op();
    } catch (e) {
      ActionManager.reportFailure(verb, e);
    }
  }
}

/// Volume and brightness sliders; each is hidden when there is nothing to
/// control (no audio sink / no backlight).
class QsSliders extends StatelessWidget {
  const QsSliders({super.key});

  @override
  Widget build(BuildContext context) {
    final AudioService audio = AudioService.current;
    final BrightnessService brightness = BrightnessService.current;

    return ListenableBuilder(
      listenable: Listenable.merge([audio, brightness]),
      builder: (context, _) {
        final VolumeState? volume = audio.volume;
        return Column(
          children: [
            if (volume != null)
              QsSlider(
                icon: volume.muted || volume.volume == 0
                    ? Icons.volume_off_rounded
                    : Icons.volume_up_rounded,
                value: volume.muted ? 0 : volume.volume.clamp(0.0, 1.0),
                onChanged: audio.setVolume,
                onIconTap: () => unawaited(
                  audio.setMuted(!volume.muted).catchError(
                        (Object e) => ActionManager.reportFailure(
                          volume.muted ? 'unmute' : 'mute',
                          e,
                        ),
                      ),
                ),
              ),
            if (brightness.available)
              QsSlider(
                icon: Icons.brightness_5_rounded,
                value: brightness.brightness,
                onChanged: brightness.setBrightness,
              ),
          ],
        );
      },
    );
  }
}
