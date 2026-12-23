/*
Copyright 2021 The dahliaOS Authors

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

import 'package:dahlia_shared/dahlia_shared.dart';
import 'package:flutter/material.dart';
import 'package:pangolin/components/overlays/quick_settings/quick_settings_overlay.dart';
import 'package:pangolin/components/taskbar/taskbar_element.dart';
import 'package:pangolin/components/taskbar/taskbar_scope.dart';
import 'package:pangolin/services/bluetooth.dart';
import 'package:pangolin/services/date_time.dart';
import 'package:pangolin/services/network.dart';
import 'package:pangolin/services/notifications.dart';
import 'package:pangolin/services/power.dart';
import 'package:pangolin/services/shell.dart';
import 'package:pangolin/widgets/battery_indicator.dart';
import 'package:pangolin/widgets/separated_flex.dart';
import 'package:pangolin/widgets/status/system_status.dart';
import 'package:zenit_ui/zenit_ui.dart';

class QuickSettingsButton extends StatelessWidget with StatelessServiceListener<CustomizationService> {
  const QuickSettingsButton({super.key});

  @override
  Widget buildChild(BuildContext context, CustomizationService service) {
    final theme = Theme.of(context);
    final showingNotifier = ShellService.current.getShowingNotifier(
          QuickSettingsOverlay.overlayId,
        ) ??
        ValueNotifier(false);
    final bool vertical = TaskbarScope.of(context).vertical;
    return TaskbarElement(
      iconSize: 18,
      overlayID: QuickSettingsOverlay.overlayId,
      semanticLabel: 'Quick settings',
      height: 40.0,
      child: Padding(
        padding: vertical ? const EdgeInsets.symmetric(vertical: 10.0) : const EdgeInsets.symmetric(horizontal: 12.0),
        child: ValueListenableBuilder<bool>(
          valueListenable: showingNotifier,
          builder: (context, showing, child) {
            // The theme's text colour, like the other taskbar items; on the
            // accent while the overlay is open.
            final foregroundColor = showing ? theme.accentForegroundColor : theme.colorScheme.onSurface;
            final TextStyle timeStyle = TextStyle(
              fontWeight: FontWeight.w600,
              fontSize: vertical ? 12 : 13,
              color: foregroundColor,
            );
            return SeparatedFlex(
              axis: vertical ? Axis.vertical : Axis.horizontal,
              separator: const SizedBox.square(dimension: 8),
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                ...items(context, foregroundColor, service),
                if (vertical)
                  Divider(height: 2, endIndent: 10, indent: 10, color: foregroundColor)
                else
                  VerticalDivider(
                    width: 2,
                    endIndent: 12,
                    indent: 12,
                    color: foregroundColor,
                  ),
                ListenableServiceBuilder<DateTimeService>(
                  builder: (BuildContext context, _) {
                    final String time = DateTimeService.current.formattedTime;
                    if (!vertical) return Text(time, style: timeStyle);
                    // Hours, minutes (and seconds) on lines of their own:
                    // the whole time does not fit across a side bar.
                    return Semantics(
                      label: time,
                      excludeSemantics: true,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (final String part in time.split(RegExp(r'[:\s]+')))
                            if (part.isNotEmpty) Text(part, style: timeStyle),
                        ],
                      ),
                    );
                  },
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  List<Widget> items(
    BuildContext context,
    Color foregroundColor,
    CustomizationService service,
  ) {
    return [
      ListenableServiceBuilder<NetworkService>(
        builder: (context, _) {
          final IconData? icon = networkStatusIcon(NetworkService.current.state);
          return icon == null ? const SizedBox.shrink() : Icon(icon, color: foregroundColor);
        },
      ),
      ListenableServiceBuilder<BluetoothService>(
        builder: (context, _) {
          final IconData? icon = bluetoothStatusIcon(BluetoothService.current.state);
          return icon == null ? const SizedBox.shrink() : Icon(icon, color: foregroundColor);
        },
      ),
      ListenableServiceBuilder<NotificationService>(
        builder: (context, _) => NotificationService.current.doNotDisturb
            ? Icon(Icons.do_not_disturb_on_rounded, color: foregroundColor)
            : const SizedBox.shrink(),
      ),
      if (PowerService.current.hasBattery)
        PowerServiceBuilder(
          builder: (context, child, percentage, charging, powerSaver) {
            return BatteryIndicator(
              percentage: percentage,
              charging: charging,
              color: foregroundColor,
              powerSaving: powerSaver,
              size: 18,
            );
          },
        ),
    ];
  }
}
