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

import 'package:pangolin/core/launcher/desktop_exec.dart';

/// A desktop session a display manager can start, from
/// `/usr/share/wayland-sessions/<id>.desktop`.
class LoginSession {
  /// File name without `.desktop` (`tarsier`).
  final String id;
  final String name;
  final List<String> command;

  /// `DesktopNames`, for `XDG_CURRENT_DESKTOP`.
  final List<String> desktopNames;

  const LoginSession({required this.id, required this.name, required this.command, this.desktopNames = const []});

  /// The environment greetd adds for the session. greetd itself sets the
  /// user's `HOME`, `USER`, `SHELL` and `XDG_*` runtime variables.
  List<String> get environment => [
        'XDG_SESSION_TYPE=wayland',
        'XDG_SESSION_DESKTOP=$id',
        if (desktopNames.isNotEmpty) 'XDG_CURRENT_DESKTOP=${desktopNames.join(':')}',
      ];
}

/// The session preferred when nothing else is chosen.
const String defaultSessionId = 'tarsier';

/// Parses a session desktop file. Returns null for entries a display
/// manager must not offer (hidden, no name, an `Exec` that does not parse).
LoginSession? parseLoginSession(String id, String text) {
  final Map<String, String> keys = {};
  bool inEntry = false;
  for (final String raw in text.split('\n')) {
    final String line = raw.trim();
    if (line.startsWith('[')) {
      inEntry = line == '[Desktop Entry]';
      continue;
    }
    if (!inEntry || line.isEmpty || line.startsWith('#')) continue;
    final int eq = line.indexOf('=');
    if (eq <= 0) continue;
    keys.putIfAbsent(line.substring(0, eq).trim(), () => line.substring(eq + 1).trim());
  }
  if (keys['Hidden'] == 'true' || keys['NoDisplay'] == 'true') return null;
  final String? name = keys['Name'];
  final String? exec = keys['Exec'];
  if (name == null || name.isEmpty || exec == null) return null;
  final List<String> command;
  try {
    command = parseDesktopExec(exec);
  } on FormatException {
    return null;
  }
  return LoginSession(
    id: id,
    name: name,
    command: command,
    desktopNames: (keys['DesktopNames'] ?? '').split(';').map((e) => e.trim()).where((e) => e.isNotEmpty).toList(),
  );
}

/// Sorts [sessions] with [defaultSessionId] first, then by name.
List<LoginSession> sortLoginSessions(Iterable<LoginSession> sessions) => sessions.toList()
  ..sort((a, b) {
    if (a.id == defaultSessionId) return -1;
    if (b.id == defaultSessionId) return 1;
    return a.name.toLowerCase().compareTo(b.name.toLowerCase());
  });

/// Wayland sessions installed in [dirs] (earlier directories win).
/// X11 sessions are not offered: the greeter has no X server to start.
Future<List<LoginSession>> loadLoginSessions({
  List<String> dirs = const ['/usr/local/share/wayland-sessions', '/usr/share/wayland-sessions'],
}) async {
  final Map<String, LoginSession> found = {};
  final Set<String> seen = {};
  for (final String dir in dirs) {
    final Directory d = Directory(dir);
    if (!await d.exists()) continue;
    await for (final FileSystemEntity e in d.list()) {
      final String file = e.uri.pathSegments.last;
      if (e is! File || !file.endsWith('.desktop')) continue;
      final String id = file.substring(0, file.length - '.desktop'.length);
      if (!seen.add(id)) continue; // an earlier directory overrides it
      try {
        final LoginSession? session = parseLoginSession(id, await e.readAsString());
        if (session != null) found[id] = session;
      } on Exception {
        continue; // unreadable, or not UTF-8
      }
    }
  }
  return sortLoginSessions(found.values);
}
