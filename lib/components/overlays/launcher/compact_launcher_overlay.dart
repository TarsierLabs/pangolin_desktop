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
import 'package:pangolin/components/overlays/launcher/launcher_view.dart';
import 'package:pangolin/components/taskbar/taskbar_scope.dart';
import 'package:pangolin/core/launcher/launcher_catalog.dart';
import 'package:pangolin/services/application.dart';
import 'package:pangolin/services/launcher_prefs.dart';
import 'package:pangolin/services/shell.dart';
import 'package:pangolin/utils/action_manager/action_manager.dart';
import 'package:pangolin/utils/data/globals.dart';
import 'package:pangolin/widgets/branding/tarsier_logo.dart';
import 'package:pangolin/widgets/quick_button.dart';
import 'package:pangolin/widgets/surface/surface_layer.dart';
import 'package:xdg_desktop/xdg_desktop.dart';
import 'package:yatl_flutter/yatl_flutter.dart';

/// The desktop id of Tarsier Software, which removes apps for the launcher.
const String softwareAppId = 'io.tarsier.Software';

class CompactLauncherOverlay extends ShellOverlay {
  static const String overlayId = 'compactlauncher';

  CompactLauncherOverlay({super.key}) : super(id: overlayId);

  @override
  _CompactLauncherOverlayState createState() => _CompactLauncherOverlayState();
}

class _CompactLauncherOverlayState extends ShellOverlayState<CompactLauncherOverlay> {
  final GlobalKey<LauncherBrowserState> _browser = GlobalKey();
  final List<DesktopEntry> applications = [];

  @override
  Future<void> requestShow(Map<String, dynamic> args) async {
    applications
      ..clear()
      ..addAll(ApplicationService.current.listApplications());
    controller.showing = true;
    animationController.forward();
    WidgetsBinding.instance.addPostFrameCallback((_) => _browser.currentState?.reset());
  }

  @override
  Future<void> requestDismiss(Map<String, dynamic> args) async {
    controller.showing = false;
    animationController.reverse();
  }

  Future<void> _launch(DesktopEntry app) async {
    LauncherPrefsService.maybeCurrent?.recordLaunch(app.id);
    ShellService.current.dismissEverything();
    await ApplicationService.current.startApp(app.id);
  }

  void _uninstall(DesktopEntry app) {
    ShellService.current.dismissEverything();
    ApplicationService.current.startApp(softwareAppId, arguments: ['--remove=${app.filePath}']);
  }

  @override
  Widget build(BuildContext context) {
    if (shouldHide) return const SizedBox();
    final LauncherPrefsService? prefs = LauncherPrefsService.maybeCurrent;
    final CustomizationService customization = CustomizationService.current;
    final bool canUninstall = ApplicationService.current.getApp(softwareAppId) != null;

    final PanelAnchor at = PanelAnchor.of(currentTaskbarPosition(), end: false);
    return Positioned(
      left: at.left,
      top: at.top,
      right: at.right,
      bottom: at.bottom,
      child: FadeTransition(
        opacity: animation,
        child: ScaleTransition(
          scale: animation,
          alignment: at.alignment,
          child: SurfaceLayer(
            shape: Constants.bigShape,
            height: 560,
            width: 740,
            outline: true,
            dropShadow: true,
            child: Material(
              type: MaterialType.transparency,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const _LauncherRail(),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(displayName),
                              const SizedBox(height: 2.0),
                              Text(username, style: const TextStyle(fontSize: 12)),
                            ],
                          ),
                        ),
                        Expanded(
                          child: ListenableBuilder(
                            listenable: Listenable.merge([customization, if (prefs != null) prefs]),
                            builder: (context, _) => LauncherBrowser(
                              key: _browser,
                              applications: applications,
                              prefs: prefs?.prefs ?? const LauncherPrefs(),
                              locale: context.locale,
                              actions: LauncherActions(
                                launch: _launch,
                                toggleFavourite: (id) => prefs?.toggleFavourite(id),
                                togglePin: customization.togglePinnedApp,
                                isPinned: customization.pinnedApps.contains,
                                uninstall: canUninstall ? _uninstall : null,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The brand mark and the Settings, Account and Power buttons.
class _LauncherRail extends StatelessWidget {
  const _LauncherRail();

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        // The brand mark; decorative, not a control.
        const Padding(
          padding: EdgeInsets.only(left: 24.0, right: 24.0, top: 24.0, bottom: 8.0),
          child: ExcludeSemantics(child: TarsierLogo(size: 24)),
        ),
        const Spacer(),
        if (ActionManager.canOpenSettings)
          QuickActionButton(
            margin: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 8.0),
            leading: const Icon(Icons.settings_outlined),
            tooltip: 'Settings',
            onPressed: () => ActionManager.openSettings(context),
          ),
        QuickActionButton(
          margin: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 8.0),
          leading: const Icon(Icons.exit_to_app_rounded),
          tooltip: 'Account',
          onPressed: () => ActionManager.showAccountMenu(context),
        ),
        QuickActionButton(
          margin: const EdgeInsets.only(left: 16.0, right: 16.0, bottom: 16.0, top: 8.0),
          leading: const Icon(Icons.power_settings_new_rounded),
          tooltip: 'Power',
          onPressed: () => ActionManager.showPowerMenu(context),
        ),
      ],
    );
  }
}
