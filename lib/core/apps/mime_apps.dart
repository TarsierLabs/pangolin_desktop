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

import 'package:path/path.dart' as p;
import 'package:pangolin/core/system/system_info.dart' show TextFileReader;

/// Default applications, per the freedesktop "Association between MIME
/// types and applications" specification 1.0.1 (`mimeapps.list`). xdg-open,
/// GIO and Qt read the same files, so a choice made here is honoured by
/// every app that opens files or links.

const String defaultApplicationsGroup = 'Default Applications';

/// `[Default Applications]` of one `mimeapps.list`: MIME type → desktop
/// ids in preference order.
Map<String, List<String>> parseDefaultApplications(String text) {
  final Map<String, List<String>> result = {};
  bool inGroup = false;
  for (final String raw in text.split('\n')) {
    final String line = raw.trim();
    if (line.isEmpty || line.startsWith('#')) continue;
    if (line.startsWith('[') && line.endsWith(']')) {
      inGroup = line.substring(1, line.length - 1) == defaultApplicationsGroup;
      continue;
    }
    if (!inGroup) continue;
    final int eq = line.indexOf('=');
    if (eq <= 0) continue;
    final String mime = line.substring(0, eq).trim();
    final List<String> ids = line
        .substring(eq + 1)
        .split(';')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    // Within one file the first occurrence of a key counts.
    result.putIfAbsent(mime, () => ids);
  }
  return result;
}

/// Returns [text] with `mime=desktopId;` for each entry of [defaults] in
/// `[Default Applications]`. Everything else (comments, other groups and
/// keys) is kept as it was. The group is created if missing.
String setDefaultApplications(String text, Map<String, String> defaults) {
  final List<String> lines = text.isEmpty ? [] : text.split('\n');
  if (lines.isNotEmpty && lines.last.isEmpty) lines.removeLast();
  final Set<String> pending = defaults.keys.toSet();

  int groupStart = -1;
  int groupEnd = lines.length;
  for (int i = 0; i < lines.length; i++) {
    final String t = lines[i].trim();
    if (t.startsWith('[') && t.endsWith(']')) {
      if (groupStart >= 0) {
        groupEnd = i;
        break;
      }
      if (t == '[$defaultApplicationsGroup]') groupStart = i;
    }
  }

  if (groupStart < 0) {
    if (lines.isNotEmpty && lines.last.trim().isNotEmpty) lines.add('');
    lines.add('[$defaultApplicationsGroup]');
    for (final String mime in defaults.keys) {
      lines.add('$mime=${defaults[mime]};');
    }
    return '${lines.join('\n')}\n';
  }

  final List<String> out = [...lines.sublist(0, groupStart + 1)];
  for (int i = groupStart + 1; i < groupEnd; i++) {
    final String line = lines[i];
    final int eq = line.indexOf('=');
    final String key = eq > 0 ? line.substring(0, eq).trim() : '';
    if (defaults.containsKey(key)) {
      if (pending.remove(key)) out.add('$key=${defaults[key]};');
      // Later duplicates of the key are dropped.
    } else {
      out.add(line);
    }
  }
  // New keys go after the group's last non-blank line.
  int insertAt = out.length;
  while (insertAt > groupStart + 1 && out[insertAt - 1].trim().isEmpty) {
    insertAt--;
  }
  out.insertAll(insertAt, [for (final String m in pending) '$m=${defaults[m]};']);
  out.addAll(lines.sublist(groupEnd));
  return '${out.join('\n')}\n';
}

/// The `mimeapps.list` files in lookup order (spec §2): per-desktop then
/// generic, config dirs before data dirs.
List<String> mimeappsListPaths({
  required String configHome,
  required List<String> configDirs,
  required String dataHome,
  required List<String> dataDirs,
  required List<String> desktops,
}) {
  final List<String> names = [
    for (final String d in desktops) '${d.toLowerCase()}-mimeapps.list',
    'mimeapps.list',
  ];
  return [
    for (final String dir in [configHome, ...configDirs])
      for (final String n in names) p.join(dir, n),
    for (final String dir in [dataHome, ...dataDirs])
      for (final String n in names) p.join(dir, 'applications', n),
  ];
}

/// An installed application that can handle some MIME types.
class MimeHandler {
  /// Desktop file id, e.g. `firefox-esr.desktop`.
  final String desktopId;
  final String name;
  final String? icon;
  final Set<String> mimeTypes;

  /// The desktop file, when read from disk.
  final String? path;

  const MimeHandler({
    required this.desktopId,
    required this.name,
    this.icon,
    this.mimeTypes = const {},
    this.path,
  });
}

/// Minimal desktop-entry reading for handler discovery: `[Desktop Entry]`
/// `Name`, `Icon`, `MimeType`, `NoDisplay`, `Hidden`, `Type`. Returns null
/// for entries that must not be offered.
MimeHandler? parseMimeHandler(String desktopId, String text, {String? path}) {
  final Map<String, String> keys = {};
  bool inEntry = false;
  for (final String raw in text.split('\n')) {
    final String line = raw.trim();
    if (line.startsWith('[')) {
      inEntry = line == '[Desktop Entry]';
      continue;
    }
    if (!inEntry || line.startsWith('#')) continue;
    final int eq = line.indexOf('=');
    if (eq <= 0) continue;
    keys.putIfAbsent(line.substring(0, eq).trim(), () => line.substring(eq + 1).trim());
  }
  if ((keys['Type'] ?? 'Application') != 'Application') return null;
  if (keys['Hidden'] == 'true' || keys['NoDisplay'] == 'true') return null;
  final Set<String> mimes = (keys['MimeType'] ?? '')
      .split(';')
      .map((e) => e.trim())
      .where((e) => e.isNotEmpty)
      .toSet();
  if (mimes.isEmpty || keys['Name'] == null) return null;
  return MimeHandler(
    desktopId: desktopId,
    name: keys['Name']!,
    icon: keys['Icon'],
    mimeTypes: mimes,
    path: path,
  );
}

/// Desktop file id of a file below an `applications` dir: the relative
/// path with `/` replaced by `-` (spec of desktop file ids).
String desktopIdFor(String applicationsDir, String file) =>
    p.relative(file, from: applicationsDir).replaceAll(p.separator, '-');

/// Lists entries of a directory recursively; injectable for tests.
typedef DirectoryLister = List<String> Function(String dir);

List<String> listFilesRecursively(String dir) {
  final Directory d = Directory(dir);
  if (!d.existsSync()) return const [];
  try {
    return d
        .listSync(recursive: true, followLinks: true)
        .whereType<File>()
        .map((f) => f.path)
        .toList();
  } on FileSystemException {
    return const [];
  }
}

/// Reads and writes default applications for one user.
class MimeAppsStore {
  final String configHome;
  final List<String> configDirs;
  final String dataHome;
  final List<String> dataDirs;
  final List<String> desktops;
  final TextFileReader read;
  final DirectoryLister list;

  const MimeAppsStore({
    required this.configHome,
    required this.configDirs,
    required this.dataHome,
    required this.dataDirs,
    required this.desktops,
    required this.read,
    this.list = listFilesRecursively,
  });

  /// `$XDG_CONFIG_HOME/mimeapps.list`: where user choices are written.
  String get userListPath => p.join(configHome, 'mimeapps.list');

  /// Installed handlers, by desktop id; earlier data dirs win (the user's
  /// own entries override system ones with the same id).
  Future<Map<String, MimeHandler>> handlers() async {
    final Map<String, MimeHandler> result = {};
    for (final String base in [dataHome, ...dataDirs]) {
      final String apps = p.join(base, 'applications');
      for (final String file in list(apps)) {
        if (!file.endsWith('.desktop')) continue;
        final String id = desktopIdFor(apps, file);
        if (result.containsKey(id)) continue;
        final String? text = await read(file);
        if (text == null) continue;
        final MimeHandler? h = parseMimeHandler(id, text, path: file);
        if (h != null) result[id] = h;
      }
    }
    return result;
  }

  /// The default handler of [mime]: the first listed id, in lookup order,
  /// that is installed and supports it (spec §3 "Default Application").
  Future<String?> defaultFor(String mime, Map<String, MimeHandler> installed) async {
    for (final String path in mimeappsListPaths(
      configHome: configHome,
      configDirs: configDirs,
      dataHome: dataHome,
      dataDirs: dataDirs,
      desktops: desktops,
    )) {
      final String? text = await read(path);
      if (text == null) continue;
      for (final String id in parseDefaultApplications(text)[mime] ?? const <String>[]) {
        if (installed[id]?.mimeTypes.contains(mime) ?? false) return id;
      }
    }
    return null;
  }

  /// Makes [desktopId] the default for every type in [mimes].
  Future<void> setDefault(List<String> mimes, String desktopId) async {
    if (!RegExp(r'^[A-Za-z0-9_.\-]+\.desktop$').hasMatch(desktopId)) {
      throw ArgumentError.value(desktopId, 'desktopId', 'not a desktop file id');
    }
    final String existing = await read(userListPath) ?? '';
    final String updated = setDefaultApplications(existing, {
      for (final String m in mimes) m: desktopId,
    });
    await Directory(configHome).create(recursive: true);
    final File temp = File('$userListPath.new');
    await temp.writeAsString(updated, flush: true);
    await temp.rename(userListPath);
  }
}

/// A row of the Default Apps page: one choice sets all of [mimeTypes];
/// handlers are those supporting [primary].
class DefaultAppCategory {
  final String id;
  final String label;
  final String primary;
  final List<String> mimeTypes;

  const DefaultAppCategory(this.id, this.label, this.primary, this.mimeTypes);
}

const List<DefaultAppCategory> defaultAppCategories = [
  DefaultAppCategory('web', 'Web browser', 'x-scheme-handler/https', [
    'x-scheme-handler/http',
    'x-scheme-handler/https',
    'text/html',
    'application/xhtml+xml',
  ]),
  DefaultAppCategory('mail', 'Email', 'x-scheme-handler/mailto', [
    'x-scheme-handler/mailto',
  ]),
  DefaultAppCategory('files', 'Files', 'inode/directory', ['inode/directory']),
  DefaultAppCategory('text', 'Text editor', 'text/plain', ['text/plain']),
  DefaultAppCategory('pdf', 'Documents (PDF)', 'application/pdf', [
    'application/pdf',
  ]),
  DefaultAppCategory('images', 'Images', 'image/png', [
    'image/png',
    'image/jpeg',
    'image/gif',
    'image/webp',
  ]),
  DefaultAppCategory('music', 'Music', 'audio/mpeg', [
    'audio/mpeg',
    'audio/flac',
    'audio/ogg',
    'audio/x-wav',
  ]),
  DefaultAppCategory('video', 'Videos', 'video/mp4', [
    'video/mp4',
    'video/x-matroska',
    'video/webm',
  ]),
];
