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
import 'dart:math';

import 'package:pangolin/core/launcher/desktop_exec.dart';
import 'package:pangolin/core/process/process_runner.dart';

/// Why an application could not be started. [message] is shown to the user.
class LaunchException implements Exception {
  final String message;
  final Object? cause;

  const LaunchException(this.message, [this.cause]);

  @override
  String toString() =>
      cause == null ? 'LaunchException: $message' : 'LaunchException: $message ($cause)';
}

/// What the launcher needs from a desktop entry. Kept independent of the
/// xdg_desktop package so Tarsier apps can reuse the launcher.
class LaunchSpec {
  /// Desktop-file ID, e.g. `org.gnome.TextEditor`.
  final String id;

  /// Raw `Exec` value, exactly as read from the file.
  final String exec;

  /// `Path` key: working directory.
  final String? workingDirectory;

  /// `Terminal` key.
  final bool terminal;

  final String? icon;
  final String? name;
  final String? desktopFilePath;

  const LaunchSpec({
    required this.id,
    required this.exec,
    this.workingDirectory,
    this.terminal = false,
    this.icon,
    this.name,
    this.desktopFilePath,
  });
}

/// Terminal emulators tried, in order, for `Terminal=true` entries, with the
/// argument that precedes the command. `x-terminal-emulator` is Debian's
/// alternatives entry and must accept `-e`.
const List<(String, String?)> defaultTerminals = [
  ('x-terminal-emulator', '-e'),
  ('foot', null),
  ('kgx', '--'),
  ('gnome-terminal', '--'),
  ('konsole', '-e'),
  ('xterm', '-e'),
];

/// Starts desktop applications.
///
/// When a systemd user manager is running, each app is started in its own
/// transient scope (`app-tarsier-<id>-<random>.scope` in `app.slice`, as
/// systemd's desktop-environment conventions describe). The app then lives
/// in its own cgroup: it survives a shell restart, its resource use is
/// visible per app, and it can be stopped cleanly.
class AppLauncher {
  final ProcessRunner _runner;
  final Map<String, String> _environment;
  final List<(String, String?)> _terminals;
  final Random _random;

  bool? _systemdUserAvailable;

  AppLauncher({
    ProcessRunner runner = const SystemProcessRunner(),
    Map<String, String>? environment,
    List<(String, String?)> terminals = defaultTerminals,
    Random? random,
  })  : _runner = runner,
        _environment = environment ?? Platform.environment,
        _terminals = terminals,
        _random = random ?? Random();

  String? _which(String name) =>
      findExecutable(name, _environment['PATH'], _runner.isExecutable);

  /// Whether `TryExec`/`Exec` program [program] can be found.
  bool isAvailable(String program) => _which(program) != null;

  /// Builds the full argv (program first) that [launch] will run, without
  /// running it. Throws [LaunchException].
  /// [arguments] are appended to the expanded `Exec` line as they are,
  /// one argv entry each (never parsed or expanded).
  Future<List<String>> buildCommand(
    LaunchSpec spec, {
    List<String> files = const [],
    List<Uri> urls = const [],
    List<String> arguments = const [],
  }) async {
    List<String> argv;
    try {
      argv = parseDesktopExec(
        spec.exec,
        ExecContext(
          files: files,
          urls: urls,
          icon: spec.icon,
          name: spec.name,
          desktopFilePath: spec.desktopFilePath,
        ),
      );
    } on FormatException catch (e) {
      throw LaunchException('"${spec.name ?? spec.id}" has an invalid Exec line', e);
    }

    final String? program = _which(argv.first);
    if (program == null) {
      throw LaunchException(
        'Could not find the program "${argv.first}" for "${spec.name ?? spec.id}"',
      );
    }
    argv = [program, ...argv.skip(1), ...arguments];

    if (spec.terminal) {
      argv = _wrapInTerminal(argv);
    }

    if (await _hasSystemdUser()) {
      final String? systemdRun = _which('systemd-run');
      if (systemdRun != null) {
        argv = [
          systemdRun,
          '--user',
          '--scope',
          '--quiet',
          '--slice=app.slice',
          '--unit=${scopeUnitName(spec.id, _random)}',
          if (spec.name != null) '--description=${spec.name}',
          '--',
          ...argv,
        ];
      }
    }

    return argv;
  }

  /// Starts [spec] detached from the shell. Returns the pid.
  Future<int> launch(
    LaunchSpec spec, {
    List<String> files = const [],
    List<Uri> urls = const [],
    List<String> arguments = const [],
  }) async {
    final List<String> argv = await buildCommand(spec, files: files, urls: urls, arguments: arguments);

    String? workingDirectory = spec.workingDirectory;
    if (workingDirectory != null && workingDirectory.isEmpty) {
      workingDirectory = null;
    }

    try {
      return await _runner.startDetached(
        argv.first,
        argv.sublist(1),
        workingDirectory: workingDirectory,
      );
    } on ProcessException catch (e) {
      throw LaunchException('Could not start "${spec.name ?? spec.id}"', e);
    }
  }

  List<String> _wrapInTerminal(List<String> argv) {
    for (final (String name, String? flag) in _terminals) {
      final String? terminal = _which(name);
      if (terminal != null) {
        return [terminal, if (flag != null) flag, ...argv];
      }
    }
    throw const LaunchException(
      'This application must run in a terminal, but no terminal emulator is installed',
    );
  }

  Future<bool> _hasSystemdUser() async {
    if (_systemdUserAvailable != null) return _systemdUserAvailable!;
    final String? systemctl = _which('systemctl');
    if (systemctl == null) return _systemdUserAvailable = false;
    try {
      final ProcessResult result =
          await _runner.run(systemctl, ['--user', 'is-system-running']);
      final String state = result.stdout.toString().trim();
      // "degraded" means some unit failed; the manager itself works.
      return _systemdUserAvailable =
          const {'running', 'degraded', 'starting'}.contains(state);
    } on ProcessException {
      return _systemdUserAvailable = false;
    }
  }
}

/// `app-tarsier-<escaped id>-<8 hex>.scope`. systemd unit names allow only
/// `[A-Za-z0-9:_.\-]`, and a `-` inside the app part would read as a slice
/// separator, so everything else (including `-`) becomes `_`.
String scopeUnitName(String desktopId, Random random) {
  final String id = desktopId.endsWith('.desktop')
      ? desktopId.substring(0, desktopId.length - '.desktop'.length)
      : desktopId;
  final String escaped = id.replaceAll(RegExp('[^A-Za-z0-9:_.]'), '_');
  final String suffix =
      random.nextInt(0x7fffffff).toRadixString(16).padLeft(8, '0');
  return 'app-tarsier-$escaped-$suffix.scope';
}
