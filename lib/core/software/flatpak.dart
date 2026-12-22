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

import 'package:pangolin/core/process/process_runner.dart';
import 'package:pangolin/core/process/process_starter.dart';

/// Where a Flatpak app is installed.
enum FlatpakInstallation {
  /// `~/.local/share/flatpak`: no administrator needed.
  user,

  /// `/var/lib/flatpak`: for every user; polkit asks.
  system;

  String get flag => '--$name';

  static FlatpakInstallation parse(String s) => s.trim() == 'system' ? system : user;
}

class FlatpakApp {
  /// Reverse-DNS application id, e.g. `org.gnome.Calculator`.
  final String id;
  final String name;
  final String description;
  final String version;

  /// The remote (e.g. `flathub`), or the remotes it is available from.
  final String origin;
  final FlatpakInstallation? installation;

  const FlatpakApp({
    required this.id,
    required this.name,
    this.description = '',
    this.version = '',
    this.origin = '',
    this.installation,
  });

  bool get installed => installation != null;
}

class FlatpakRemote {
  final String name;
  final FlatpakInstallation installation;

  const FlatpakRemote(this.name, this.installation);
}

class FlatpakException implements Exception {
  final String message;
  const FlatpakException(this.message);

  @override
  String toString() => message;
}

class FlatpakCancelled extends FlatpakException {
  const FlatpakCancelled() : super('Cancelled.');
}

/// Application ids are reverse-DNS names (Flatpak's own rule); anything
/// else is refused before it reaches the command line.
bool isValidFlatpakId(String id) =>
    id.length <= 255 && RegExp(r'^[A-Za-z_][A-Za-z0-9_-]*(\.[A-Za-z0-9_-]+)+$').hasMatch(id);

bool isValidRemoteName(String name) => RegExp(r'^[A-Za-z0-9][A-Za-z0-9_.-]{0,63}$').hasMatch(name);

/// The last `NN%` in a line of flatpak's progress output.
int? parseFlatpakPercent(String line) {
  final Iterable<RegExpMatch> m = RegExp(r'(\d{1,3})%').allMatches(line);
  if (m.isEmpty) return null;
  final int v = int.parse(m.last.group(1)!);
  return v <= 100 ? v : null;
}

/// Tab-separated `--columns` output → rows. Blank lines and flatpak's
/// "No matches found" are skipped.
List<List<String>> parseColumns(String output, int columns) => [
      for (final String line in output.split('\n'))
        if (line.contains('\t')) [...line.split('\t'), for (int i = line.split('\t').length; i < columns; i++) ''],
    ];

/// Flathub, the default source of Flatpak apps.
const String flathubName = 'flathub';
const String flathubRepo = 'https://dl.flathub.org/repo/flathub.flatpakrepo';

/// Flatpak apps through the `flatpak` command.
///
/// Flatpak has no public D-Bus API for installing (its system helper is
/// private to libflatpak), so this runs the CLI: always with an argv list,
/// `--noninteractive`, validated ids, and `--` before free text. User
/// installs need no administrator; system installs are authorized by
/// polkit through flatpak's own helper.
class FlatpakClient {
  final ProcessRunner runner;
  final ProcessStarter starter;
  final String? pathEnv;

  const FlatpakClient({required this.runner, required this.starter, this.pathEnv});

  String? get _flatpak => findExecutable('flatpak', pathEnv, runner.isExecutable);

  bool get available => _flatpak != null;

  String get _exe {
    final String? f = _flatpak;
    if (f == null) throw const FlatpakException('Flatpak is not installed (sudo apt install flatpak).');
    return f;
  }

  Future<String> _run(List<String> args) async {
    final ProcessResult r = await runner.run(_exe, args);
    if (r.exitCode != 0) {
      final String err = r.stderr.toString().trim();
      throw FlatpakException(err.isEmpty ? 'flatpak ${args.first} failed.' : err.split('\n').last);
    }
    return r.stdout.toString();
  }

  Future<List<FlatpakRemote>> remotes() async {
    final String out = await _run(['remotes', '--columns=name,options']);
    return [
      for (final List<String> row in parseColumns(out, 2))
        FlatpakRemote(row[0].trim(), row[1].contains('user') ? FlatpakInstallation.user : FlatpakInstallation.system),
    ];
  }

  /// Adds Flathub for this user and downloads its app catalogue.
  Future<void> addFlathub() async {
    await _run(['remote-add', '--user', '--if-not-exists', flathubName, flathubRepo]);
    await _run(['update', '--user', '--appstream', '--noninteractive', flathubName]);
  }

  /// Apps matching [query] in the remotes' catalogues.
  Future<List<FlatpakApp>> search(String query) async {
    final String q = query.trim();
    if (q.isEmpty) return const [];
    final String out = await _run(['search', '--columns=application,name,description,version,remotes', '--', q]);
    return [
      for (final List<String> r in parseColumns(out, 5))
        if (isValidFlatpakId(r[0].trim()))
          FlatpakApp(
              id: r[0].trim(), name: r[1].trim(), description: r[2].trim(), version: r[3].trim(), origin: r[4].trim()),
    ];
  }

  Future<List<FlatpakApp>> installed() async {
    final String out = await _run(['list', '--app', '--columns=application,name,version,origin,installation']);
    return [
      for (final List<String> r in parseColumns(out, 5))
        if (isValidFlatpakId(r[0].trim()))
          FlatpakApp(
            id: r[0].trim(),
            name: r[1].trim(),
            version: r[2].trim(),
            origin: r[3].trim(),
            installation: FlatpakInstallation.parse(r[4]),
          ),
    ];
  }

  /// Installed apps with an update available.
  Future<Set<String>> updatable() async {
    final String out = await _run(['remote-ls', '--updates', '--app', '--columns=application']);
    return {
      for (final String line in out.split('\n'))
        if (isValidFlatpakId(line.trim())) line.trim(),
    };
  }

  Future<void> install(
    String remote,
    String id, {
    FlatpakInstallation installation = FlatpakInstallation.user,
    void Function(int? percent, String line)? progress,
    FlatpakCancelToken? cancel,
  }) {
    _checkId(id);
    if (!isValidRemoteName(remote)) throw ArgumentError.value(remote, 'remote', 'not a remote name');
    return _stream(['install', installation.flag, '--noninteractive', '-y', remote, id], progress, cancel);
  }

  Future<void> uninstall(
    String id, {
    required FlatpakInstallation installation,
    void Function(int? percent, String line)? progress,
    FlatpakCancelToken? cancel,
  }) {
    _checkId(id);
    return _stream(['uninstall', installation.flag, '--noninteractive', '-y', id], progress, cancel);
  }

  /// Updates every app and runtime of [installation].
  Future<void> updateAll({
    required FlatpakInstallation installation,
    void Function(int? percent, String line)? progress,
    FlatpakCancelToken? cancel,
  }) =>
      _stream(['update', installation.flag, '--noninteractive', '-y'], progress, cancel);

  static void _checkId(String id) {
    if (!isValidFlatpakId(id)) throw ArgumentError.value(id, 'id', 'not a Flatpak application id');
  }

  Future<void> _stream(
    List<String> args,
    void Function(int? percent, String line)? progress,
    FlatpakCancelToken? cancel,
  ) async {
    if (cancel?.requested ?? false) throw const FlatpakCancelled();
    final RunningProcess p = await starter.start(_exe, args);
    cancel?._process = p;
    String last = '';
    final Future<void> output = p.lines.forEach((line) {
      last = line;
      progress?.call(parseFlatpakPercent(line), line);
    });
    final int code = await p.exitCode;
    await output; // the last lines carry the error message
    cancel?._process = null;
    if (cancel?.requested ?? false) throw const FlatpakCancelled();
    if (code != 0) throw FlatpakException(last.isEmpty ? 'flatpak ${args.first} failed.' : last);
  }
}

class FlatpakCancelToken {
  RunningProcess? _process;
  bool _requested = false;

  bool get requested => _requested;

  void cancel() {
    _requested = true;
    _process?.terminate();
  }
}
