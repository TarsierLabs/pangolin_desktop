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

import 'dart:io';

import 'package:dahlia_shared/dahlia_shared.dart' show BuiltinColor;
import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';
import 'package:pangolin/core/appearance/appearance.dart';
import 'package:pangolin/core/apps/mime_apps.dart';
import 'package:pangolin/core/dbus/bus.dart';
import 'package:pangolin/core/files/file_actions.dart';
import 'package:pangolin/core/files/places.dart';
import 'package:pangolin/core/files/trash.dart';
import 'package:pangolin/core/launcher/show_in.dart';
import 'package:pangolin/core/process/process_runner.dart';
import 'package:pangolin/core/system/system_info.dart';
import 'package:pangolin/files/browser_view.dart';
import 'package:pangolin/settings/appearance_controller.dart';
import 'package:pangolin/utils/other/logging.dart';
import 'package:pangolin/widgets/accessibility_scope.dart';
import 'package:pangolin/widgets/branding/tarsier_logo.dart';
import 'package:path/path.dart' as p;
import 'package:xdg_directories/xdg_directories.dart' as xdg;
import 'package:zenit_ui/zenit_ui.dart';

/// What a Files window works with. Null members mean "not available" and
/// the matching commands are hidden or explain why.
class FilesBackend {
  final String home;
  final FileActions? actions;
  final TrashStore? trash;
  final MimeAppsStore? mimeApps;
  final Future<List<Place>> Function() places;
  final Future<List<Volume>> Function() volumes;
  final ShellAppearanceClient? appearance;

  /// Reload a folder when it changes (inotify). Off in widget tests.
  final bool watchFolders;

  FilesBackend({
    required this.home,
    this.actions,
    this.trash,
    this.mimeApps,
    Future<List<Place>> Function()? places,
    Future<List<Volume>> Function()? volumes,
    this.appearance,
    this.watchFolders = true,
  })  : places = places ?? (() async => [Place('Home', home, 'home')]),
        volumes = volumes ?? (() async => const []);

  factory FilesBackend.forPlatform() {
    final String home = Platform.environment['HOME'] ?? '/';
    if (kIsWeb || !Platform.isLinux) return FilesBackend(home: home);
    final Map<String, String> env = Platform.environment;
    return FilesBackend(
      home: home,
      actions: FileActions(runner: const SystemProcessRunner(), pathEnv: env['PATH']),
      trash: TrashStore(p.join(xdg.dataHome.path, 'Trash')),
      mimeApps: MimeAppsStore(
        configHome: xdg.configHome.path,
        configDirs: xdg.configDirs.map((d) => d.path).toList(),
        dataHome: xdg.dataHome.path,
        dataDirs: xdg.dataDirs.map((d) => d.path).toList(),
        desktops: currentDesktops(env['XDG_CURRENT_DESKTOP']),
        read: readTextFile,
      ),
      places: () => platformPlaces(home),
      volumes: () async => parseUserMounts(await readTextFile('/proc/mounts') ?? ''),
      appearance: ShellAppearanceClient(DBusBus.session()),
    );
  }
}

/// Home, the XDG user folders that exist and `/`, from `user-dirs.dirs`.
Future<List<Place>> platformPlaces(String home) async => standardPlaces(
      home,
      parseUserDirs(await readTextFile(p.join(xdg.configHome.path, 'user-dirs.dirs')) ?? '', home),
      (dir) => Directory(dir).existsSync(),
    );

/// The folder to open for the arguments: the first that is not a flag, as
/// a path or a `file://` URI (the desktop file passes `%U`); else home.
String initialFolderFor(List<String> args, String home) {
  for (final String arg in args) {
    if (arg.startsWith('--')) continue;
    String path = arg;
    if (arg.startsWith('file://')) {
      try {
        path = Uri.parse(arg).toFilePath(windows: false);
      } on FormatException {
        continue;
        // toFilePath reports a URI with a host or query this way.
        // ignore: avoid_catching_errors
      } on UnsupportedError {
        continue;
      }
    }
    if (!path.startsWith('/')) continue;
    // A file opens its folder.
    if (FileSystemEntity.isFileSync(path)) return p.dirname(path);
    return path;
  }
  return home;
}

/// Entry point of Files (`pangolin_desktop --files [PATH]`).
void runFiles(List<String> args) {
  setupLogger(Level.ALL, Level.OFF);
  final FilesBackend backend = FilesBackend.forPlatform();
  runApp(FilesApp(backend: backend, initialFolder: initialFolderFor(args, backend.home)));
}

class FilesApp extends StatefulWidget {
  final FilesBackend backend;
  final String initialFolder;

  const FilesApp({required this.backend, required this.initialFolder, super.key});

  @override
  State<FilesApp> createState() => _FilesAppState();
}

class _FilesAppState extends State<FilesApp> {
  late final AppearanceController _appearance = AppearanceController(widget.backend.appearance)..start();

  @override
  void dispose() {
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
            title: 'Files',
            debugShowCheckedModeBanner: false,
            theme: AccessibilityScope.themeOf(context, accent: accent),
            darkTheme: AccessibilityScope.themeOf(context, brightness: Brightness.dark, accent: accent),
            builder: accessibilityBuilder,
            themeMode: a == null ? ThemeMode.system : (a.darkMode ? ThemeMode.dark : ThemeMode.light),
            home: BrowserView(backend: widget.backend, initialFolder: widget.initialFolder),
          );
        },
      ),
    );
  }
}
