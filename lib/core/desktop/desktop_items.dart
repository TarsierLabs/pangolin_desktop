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

import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';
import 'package:pangolin/core/files/file_actions.dart';
import 'package:pangolin/core/files/file_ops.dart';
import 'package:pangolin/core/files/places.dart';
import 'package:path/path.dart' as p;
import 'package:xdg_desktop/xdg_desktop.dart';

final Logger _log = Logger('DesktopItems');

/// The desktop folder: `XDG_DESKTOP_DIR` from `user-dirs.dirs`, else
/// `~/Desktop`.
String desktopDirectory(String home, String? userDirsText) =>
    parseUserDirs(userDirsText ?? '', home)['DESKTOP'] ?? p.posix.join(home, 'Desktop');

/// One icon on the desktop.
@immutable
class DesktopItem {
  final FileEntry entry;

  /// What is shown under the icon: the file name, or a launcher's Name.
  final String label;

  /// An icon theme name (or a launcher's own icon: a name or a path).
  final String icon;

  /// A `.desktop` launcher the user made executable: opening it starts the
  /// application. An untrusted one is shown as a plain file.
  final bool launcher;

  const DesktopItem({required this.entry, required this.label, required this.icon, this.launcher = false});

  String get path => entry.path;
  String get name => entry.name;

  @override
  bool operator ==(Object other) =>
      other is DesktopItem &&
      other.entry.path == entry.path &&
      other.entry.modified == entry.modified &&
      other.label == label &&
      other.icon == icon &&
      other.launcher == launcher;

  @override
  int get hashCode => Object.hash(entry.path, entry.modified, label, icon, launcher);
}

/// The icon theme name for a file, by kind (freedesktop icon naming).
String themedIconFor(FileEntry e) => switch (kindOf(e)) {
      FileKind.folder => 'folder',
      FileKind.image => 'image-x-generic',
      FileKind.audio => 'audio-x-generic',
      FileKind.video => 'video-x-generic',
      FileKind.text => 'text-x-generic',
      FileKind.code => 'text-x-script',
      FileKind.pdf => 'application-pdf',
      FileKind.archive => 'package-x-generic',
      FileKind.document => 'x-office-document',
      FileKind.executable => 'application-x-executable',
      FileKind.other => 'text-x-generic',
    };

/// Whether a `.desktop` file on the desktop may be started from its icon:
/// a regular file whose owner may execute it (the convention of desktops
/// that put launchers there), so a launcher
/// that was just downloaded or extracted does not run with a misleading
/// name and icon.
bool isTrustedLauncher(FileEntry e) =>
    e.name.endsWith('.desktop') && e.targetType == FileSystemEntityType.file && (e.mode & 0x40) != 0;

/// The item for [e]; [read] gives a `.desktop` file's text.
Future<DesktopItem> desktopItemFor(FileEntry e, Future<String?> Function(String path) read) async {
  if (isTrustedLauncher(e)) {
    final String? text = await read(e.path);
    if (text != null) {
      try {
        final DesktopEntry d = DesktopEntry.fromIni(e.path, text);
        if (d.type == DesktopEntryType.application && (d.exec?.isNotEmpty ?? false)) {
          return DesktopItem(
              entry: e, label: d.name.main, icon: d.icon?.main ?? 'application-x-executable', launcher: true);
        }
      } catch (err) {
        _log.info('Not a usable desktop file: ${e.path}', err);
      }
    }
  }
  return DesktopItem(entry: e, label: e.name, icon: themedIconFor(e));
}

/// The desktop's items: visible entries of [dir], folders first, then by
/// name. Empty when the folder does not exist.
Future<List<DesktopItem>> loadDesktopItems(String dir, Future<String?> Function(String path) read) async {
  if (!await Directory(dir).exists()) return const [];
  final List<FileEntry> entries = sortEntries(await listDirectory(dir));
  return [for (final FileEntry e in entries) await desktopItemFor(e, read)];
}

/// A cell of the icon grid.
@immutable
class GridCell {
  final int column;
  final int row;

  const GridCell(this.column, this.row);

  @override
  bool operator ==(Object other) => other is GridCell && other.column == column && other.row == row;

  @override
  int get hashCode => Object.hash(column, row);

  @override
  String toString() => '($column, $row)';
}

/// Where each item goes on a [columns] × [rows] grid: a saved cell when it
/// is on the grid and free, else the first free cell going down each
/// column from the top left. Items that do not fit are left out.
Map<String, GridCell> arrangeIcons(List<String> names, Map<String, GridCell> saved, int columns, int rows) {
  final Map<String, GridCell> result = {};
  if (columns <= 0 || rows <= 0) return result;
  final Set<GridCell> taken = {};
  for (final String n in names) {
    final GridCell? c = saved[n];
    if (c != null && c.column >= 0 && c.column < columns && c.row >= 0 && c.row < rows && taken.add(c)) {
      result[n] = c;
    }
  }
  int next = 0;
  for (final String n in names) {
    if (result.containsKey(n)) continue;
    while (next < columns * rows && taken.contains(GridCell(next ~/ rows, next % rows))) {
      next++;
    }
    if (next >= columns * rows) break;
    final GridCell c = GridCell(next ~/ rows, next % rows);
    taken.add(c);
    result[n] = c;
  }
  return result;
}

/// The saved arrangement: `column<TAB>row<TAB>name` lines. Names cannot
/// contain a tab or line break (they would not round-trip).
Map<String, GridCell> parseLayout(String text) {
  final Map<String, GridCell> result = {};
  for (final String line in text.split('\n')) {
    final List<String> parts = line.split('\t');
    if (parts.length != 3) continue;
    final int? c = int.tryParse(parts[0]);
    final int? r = int.tryParse(parts[1]);
    if (c == null || r == null || c < 0 || r < 0 || c > 999 || r > 999 || parts[2].isEmpty) continue;
    result[parts[2]] = GridCell(c, r);
  }
  return result;
}

String formatLayout(Map<String, GridCell> layout) => [
      '# Tarsier desktop icon positions: column, row, name',
      for (final MapEntry<String, GridCell> e in layout.entries)
        if (!e.key.contains('\t') && !e.key.contains('\n')) '${e.value.column}\t${e.value.row}\t${e.key}',
    ].join('\n');

/// Icon positions in `$XDG_STATE_HOME/tarsier/desktop-layout`.
class DesktopLayoutStore {
  final String stateDir;

  const DesktopLayoutStore(this.stateDir);

  String get path => p.join(stateDir, 'desktop-layout');

  Future<Map<String, GridCell>> load() async {
    try {
      final File f = File(path);
      if (!await f.exists()) return {};
      return parseLayout((await f.readAsString()).replaceAll('\r', ''));
    } catch (e) {
      _log.warning('Could not read $path', e);
      return {};
    }
  }

  Future<void> save(Map<String, GridCell> layout) async {
    try {
      await Directory(stateDir).create(recursive: true);
      final File temp = File('$path.new');
      await temp.writeAsString('${formatLayout(layout)}\n', flush: true);
      await temp.rename(path);
    } catch (e) {
      _log.warning('Could not save $path', e);
    }
  }
}
