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
import 'package:pangolin/core/dbus/bus.dart';
import 'package:pangolin/core/files/places.dart';
import 'package:pangolin/files/files_app.dart' show platformPlaces;
import 'package:pangolin/services/app_window.dart';
import 'package:pangolin/settings/appearance_controller.dart';
import 'package:pangolin/text_editor/editor_view.dart';
import 'package:pangolin/utils/other/logging.dart';
import 'package:pangolin/widgets/accessibility_scope.dart';
import 'package:pangolin/widgets/branding/tarsier_logo.dart';
import 'package:path/path.dart' as p;
import 'package:zenit_ui/zenit_ui.dart';

/// What an editor window works with.
class TextEditorBackend {
  final String home;
  final Future<List<Place>> Function() places;
  final ShellAppearanceClient? appearance;
  final AppWindow window;

  TextEditorBackend({
    required this.home,
    Future<List<Place>> Function()? places,
    this.appearance,
    AppWindow? window,
  })  : places = places ?? (() async => [Place('Home', home, 'home')]),
        window = window ?? AppWindow();

  factory TextEditorBackend.forPlatform() {
    final String home = Platform.environment['HOME'] ?? '/';
    if (kIsWeb || !Platform.isLinux) return TextEditorBackend(home: home);
    return TextEditorBackend(
      home: home,
      places: () => platformPlaces(home),
      appearance: ShellAppearanceClient(DBusBus.session()),
    );
  }
}

/// The files to open: every argument that is not a flag, as an absolute
/// path or a `file://` URI (the desktop file passes `%U`). Relative paths
/// are resolved against [cwd].
List<String> filesFromArgs(List<String> args, String cwd) {
  final List<String> files = [];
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
    } else if (arg.contains('://')) {
      continue; // other schemes are not files
    }
    final String absolute = p.posix.normalize(path.startsWith('/') ? path : p.posix.join(cwd, path));
    if (!files.contains(absolute)) files.add(absolute);
  }
  return files;
}

/// Entry point of the Text Editor (`pangolin_desktop --text-editor [FILE...]`).
void runTextEditor(List<String> args) {
  setupLogger(Level.ALL, Level.OFF);
  final TextEditorBackend backend = TextEditorBackend.forPlatform();
  runApp(TextEditorApp(backend: backend, files: filesFromArgs(args, Directory.current.path)));
}

class TextEditorApp extends StatefulWidget {
  final TextEditorBackend backend;
  final List<String> files;

  const TextEditorApp({required this.backend, this.files = const [], super.key});

  @override
  State<TextEditorApp> createState() => _TextEditorAppState();
}

class _TextEditorAppState extends State<TextEditorApp> {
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
            title: 'Text Editor',
            debugShowCheckedModeBanner: false,
            theme: AccessibilityScope.themeOf(context, accent: accent),
            darkTheme: AccessibilityScope.themeOf(context, brightness: Brightness.dark, accent: accent),
            builder: accessibilityBuilder,
            themeMode: a == null ? ThemeMode.system : (a.darkMode ? ThemeMode.dark : ThemeMode.light),
            home: EditorView(backend: widget.backend, files: widget.files),
          );
        },
      ),
    );
  }
}
