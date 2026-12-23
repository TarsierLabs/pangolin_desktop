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

import 'dart:async';

import 'package:dahlia_shared/dahlia_shared.dart';
import 'package:flutter/material.dart';
import 'package:pangolin/services/session.dart';
import 'package:pangolin/services/shell.dart';
import 'package:pangolin/utils/action_manager/action_manager.dart';
import 'package:pangolin/utils/data/globals.dart';
import 'package:pangolin/widgets/power_account_button.dart';
import 'package:pangolin/widgets/surface/surface_layer.dart';
import 'package:zenit_ui/zenit_ui.dart';

class PowerOverlay extends ShellOverlay {
  static const String overlayId = "power";

  PowerOverlay({super.key}) : super(id: overlayId);

  @override
  _PowerOverlayState createState() => _PowerOverlayState();
}

class _PowerOverlayState extends ShellOverlayState<PowerOverlay> {
  /// Only actions that logind reports as allowed are offered.
  Widget _buildActions(BuildContext context) {
    final SessionService session = SessionService.current;
    final List<Widget> buttons = [
      if (session.canPerform(PowerAction.powerOff))
        PowerAccountMenuButton(
          title: strings.powerOverlay.poweroff,
          icon: Icons.power_settings_new_rounded,
          context: context,
          onPressed: ActionManager.powerOff,
        ),
      if (session.canPerform(PowerAction.suspend))
        PowerAccountMenuButton(
          title: strings.powerOverlay.sleep,
          icon: Icons.brightness_4_outlined,
          context: context,
          onPressed: ActionManager.suspend,
        ),
      if (session.canPerform(PowerAction.hibernate))
        PowerAccountMenuButton(
          // TODO(tarsier): add to the yatl string table.
          title: "Hibernate",
          icon: Icons.bedtime_outlined,
          context: context,
          onPressed: ActionManager.hibernate,
        ),
      if (session.canPerform(PowerAction.reboot))
        PowerAccountMenuButton(
          title: strings.powerOverlay.restart,
          icon: Icons.replay_rounded,
          context: context,
          onPressed: ActionManager.reboot,
        ),
    ];

    if (buttons.isEmpty) {
      return const Padding(
        padding: EdgeInsets.all(8.0),
        child: Text("Power actions are not available on this system."),
      );
    }
    return Column(children: buttons);
  }

  @override
  FutureOr<void> requestShow(Map<String, dynamic> args) async {
    controller.showing = true;
    animationController.forward();
  }

  @override
  FutureOr<void> requestDismiss(Map<String, dynamic> args) async {
    animationController.reverse();
    controller.showing = false;
  }

  @override
  Widget build(BuildContext context) {
    if (shouldHide) return const SizedBox();

    return Stack(
      children: [
        GestureDetector(
          onTap: () {
            controller.requestDismiss({});
          },
        ),
        Positioned(
          left: horizontalPadding(context, 328),
          right: horizontalPadding(context, 328),
          top: verticalPadding(context, 500),
          bottom: verticalPadding(context, 500),
          child: FadeTransition(
            opacity: animation,
            child: ScaleTransition(
              scale: animation,
              alignment: FractionalOffset.center,
              child: SurfaceLayer(
                outline: true,
                shape: Constants.bigShape,
                child: Material(
                  type: MaterialType.transparency,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: 328,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            // @TODO: commented
                            //color: Theme.of(context).surfaceColor,
                            color: Theme.of(context).colorScheme.surface,
                          ),
                          child: Padding(
                            padding: const EdgeInsets.all(24.0),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  strings.powerOverlay.title,
                                  style: const TextStyle(
                                    fontSize: 24,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                const SizedBox(height: 12),
                                Text(strings.powerOverlay.subtitle),
                              ],
                            ),
                          ),
                        ),
                      ),
                      const Spacer(),
                      Padding(
                        padding: const EdgeInsets.all(16.0),
                        child: _buildActions(context),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
