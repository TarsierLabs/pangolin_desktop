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
import 'dart:io';

import 'package:dahlia_shared/dahlia_shared.dart' show BuiltinColor;
import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';
import 'package:pangolin/core/appearance/appearance.dart';
import 'package:pangolin/core/dbus/bus.dart';
import 'package:pangolin/core/process/process_runner.dart';
import 'package:pangolin/core/process/process_starter.dart';
import 'package:pangolin/core/software/flatpak.dart';
import 'package:pangolin/core/updates/packagekit.dart';
import 'package:pangolin/settings/appearance_controller.dart';
import 'package:pangolin/software/software_controller.dart';
import 'package:pangolin/software/software_view.dart';
import 'package:pangolin/utils/other/logging.dart';
import 'package:pangolin/widgets/accessibility_scope.dart';
import 'package:pangolin/widgets/branding/tarsier_logo.dart';
import 'package:zenit_ui/zenit_ui.dart';

SoftwareBackend softwareBackendForPlatform() {
  if (kIsWeb || !Platform.isLinux) return const SoftwareBackend();
  final Map<String, String> env = Platform.environment;
  return SoftwareBackend(
    packageKit: PackageKitClient(DBusBus.system(), locale: env['LC_ALL'] ?? env['LANG']),
    flatpak: FlatpakClient(
      runner: const SystemProcessRunner(),
      starter: const SystemProcessStarter(),
      pathEnv: env['PATH'],
    ),
  );
}

/// Entry point of Software (`pangolin_desktop --software`).
void runSoftware(List<String> args) {
  setupLogger(Level.ALL, Level.OFF);
  const String flag = '--remove=';
  final String? remove = args.where((a) => a.startsWith(flag)).map((a) => a.substring(flag.length)).firstOrNull;
  runApp(SoftwareApp(
    backend: softwareBackendForPlatform(),
    removeDesktopFile: remove,
    appearance: kIsWeb || !Platform.isLinux ? null : ShellAppearanceClient(DBusBus.session()),
  ));
}

class SoftwareApp extends StatefulWidget {
  final SoftwareBackend backend;
  final ShellAppearanceClient? appearance;

  /// See [SoftwareView.removeDesktopFile].
  final String? removeDesktopFile;

  const SoftwareApp({required this.backend, this.appearance, this.removeDesktopFile, super.key});

  @override
  State<SoftwareApp> createState() => _SoftwareAppState();
}

class _SoftwareAppState extends State<SoftwareApp> {
  late final AppearanceController _appearance = AppearanceController(widget.appearance)..start();
  late final SoftwareController _controller = SoftwareController(widget.backend);

  @override
  void initState() {
    super.initState();
    unawaited(_controller.start());
  }

  @override
  void dispose() {
    _controller.dispose();
    _appearance.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AccessibilityScope(
      child: ListenableBuilder(
        listenable: _appearance,
        builder: (context, _) {
          final Appearance? a = _appearance.appearance;
          // The brand green until the shell is reachable or names an accent.
          final Color accent =
              (a == null ? null : BuiltinColor.getFromName(a.accentColor)?.value) ?? TarsierColors.green;
          return MaterialApp(
            title: 'Software',
            debugShowCheckedModeBanner: false,
            theme: AccessibilityScope.themeOf(context, accent: accent),
            darkTheme: AccessibilityScope.themeOf(context, brightness: Brightness.dark, accent: accent),
            builder: accessibilityBuilder,
            themeMode: a == null ? ThemeMode.system : (a.darkMode ? ThemeMode.dark : ThemeMode.light),
            home: SoftwareView(controller: _controller, removeDesktopFile: widget.removeDesktopFile),
          );
        },
      ),
    );
  }
}
