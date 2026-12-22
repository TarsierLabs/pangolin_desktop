import 'dart:async';

import 'package:dahlia_shared/dahlia_shared.dart';
import 'package:flutter/material.dart';
import 'package:pangolin/services/shell.dart';
import 'package:pangolin/widgets/branding/tarsier_logo.dart';

class WelcomeOverlay extends ShellOverlay {
  WelcomeOverlay({super.key}) : super(id: "welcome");

  @override
  ShellOverlayState<WelcomeOverlay> createState() => _WelcomeOverlayState();
}

class _WelcomeOverlayState extends ShellOverlayState<WelcomeOverlay> {
  @override
  FutureOr<void> requestShow(Map<String, dynamic> args) {
    animationController.value = 1;
    controller.showing = true;
  }

  @override
  FutureOr<void> requestDismiss(Map<String, dynamic> args) async {
    await animationController.reverse();
    controller.showing = false;
  }

  @override
  Widget build(BuildContext context) {
    if (shouldHide) return const SizedBox();

    return FadeTransition(
      opacity: animation,
      child: const Stack(
        children: [
          Positioned.fill(
            child: ColoredBox(
              color: Colors.black38,
            ),
          ),
          Center(child: WelcomeCard()),
        ],
      ),
    );
  }
}

/// The welcome card the overlay shows on first login.
class WelcomeCard extends StatefulWidget {
  const WelcomeCard({super.key});

  @override
  State<WelcomeCard> createState() => _WelcomeCardState();
}

class _WelcomeCardState extends State<WelcomeCard> with StateServiceListener<CustomizationService, WelcomeCard> {
  bool showAtStartup = true;

  @override
  Widget buildChild(BuildContext context, CustomizationService service) {
    final bool darkMode = service.darkMode;

    return SizedBox(
      width: 640,
      height: 480,
      child: Material(
        color: darkMode ? const Color(0xFF1E1E1E) : Colors.white,
        shape: Constants.mediumShape,
        clipBehavior: Clip.antiAlias,
        child: Stack(
          children: [
            // The leafy right edge of a Tarsier wallpaper, faded into the card.
            Positioned(
              top: 0,
              right: 0,
              bottom: 0,
              width: 220,
              child: ShaderMask(
                shaderCallback: (rect) => const LinearGradient(
                  colors: [Color(0x00FFFFFF), Color(0xFFFFFFFF)],
                  stops: [0, 0.6],
                ).createShader(rect),
                blendMode: BlendMode.dstIn,
                child: Image.asset(
                  'assets/images/wallpapers/tarsier-leaves.png',
                  fit: BoxFit.cover,
                  alignment: Alignment.centerRight,
                  filterQuality: FilterQuality.medium,
                  cacheHeight: 960,
                ),
              ),
            ),
            Positioned(
              top: 40,
              left: 40,
              child: TarsierLockup(
                height: 36,
                textColor: darkMode ? Colors.white : TarsierColors.forest,
              ),
            ),
            const Positioned(
              top: 132,
              left: 40,
              width: 368,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    "Welcome!",
                    style: TextStyle(
                      fontSize: 48,
                      fontWeight: FontWeight.w100,
                    ),
                  ),
                  Text(
                    "\nTarsier is pre-release software. Some features are incomplete, and applications may not yet work as expected on every device.\n\nYour feedback helps: tell us what works and what does not. Have fun!",
                    // The zenit theme ellipsizes by default; this paragraph wraps.
                    softWrap: true,
                    overflow: TextOverflow.visible,
                    style: TextStyle(
                      fontSize: 16,
                      height: 1.4,
                    ),
                  ),
                ],
              ),
            ),
            Positioned(
              bottom: 30,
              left: 30,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Checkbox(
                    value: showAtStartup,
                    onChanged: (val) {
                      setState(() {
                        showAtStartup = !showAtStartup;
                      });
                    },
                  ),
                  const Text("Show at every startup"),
                ],
              ),
            ),
            Positioned(
              bottom: 30,
              right: 30,
              child: ElevatedButton(
                onPressed: () {
                  service.showWelcomeScreen = showAtStartup;

                  ShellService.current.dismissOverlay("welcome");
                },
                child: Padding(
                  padding: ThemeConstants.buttonPadding,
                  child: const Text("LET'S GO!"),
                ),
              ),
            )
          ],
        ),
      ),
    );
  }
}
