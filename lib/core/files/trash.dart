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

import 'package:pangolin/core/files/file_ops.dart';
import 'package:path/path.dart' as p;

/// One item in the home trash (`$XDG_DATA_HOME/Trash`).
class TrashItem {
  /// Name in `Trash/files` (and `Trash/info/<name>.trashinfo`).
  final String trashName;

  /// Where it was deleted from.
  final String originalPath;
  final DateTime? deletedAt;

  const TrashItem(this.trashName, this.originalPath, this.deletedAt);

  String get name => p.basename(originalPath);
}

/// A `.trashinfo` file (freedesktop Trash spec 1.0): `Path` is
/// percent-encoded; `DeletionDate` is local time `YYYY-MM-DDThh:mm:ss`.
/// Relative paths (trash directories on other volumes) are resolved against
/// [topDir].
({String path, DateTime? date})? parseTrashInfo(String text, {String topDir = '/'}) {
  bool inGroup = false;
  String? path;
  DateTime? date;
  for (final String raw in text.split('\n')) {
    final String line = raw.trim();
    if (line.startsWith('[')) {
      inGroup = line == '[Trash Info]';
      continue;
    }
    if (!inGroup) continue;
    if (line.startsWith('Path=')) {
      try {
        path = Uri.decodeFull(line.substring(5));
        // decodeFull reports bad %-escapes as an ArgumentError.
        // ignore: avoid_catching_errors
      } on ArgumentError {
        return null;
      }
    } else if (line.startsWith('DeletionDate=')) {
      date = DateTime.tryParse(line.substring(13));
    }
  }
  if (path == null || path.isEmpty) return null;
  if (!path.startsWith('/')) path = p.posix.join(topDir, path);
  return (path: p.posix.normalize(path), date: date);
}

/// Lists, restores and empties the home trash. Moving files *to* the trash
/// is done with `gio trash`, which also picks the right trash folder for
/// files on other volumes ([FileActions.trash]).
class TrashStore {
  /// `$XDG_DATA_HOME/Trash`.
  final String trashDir;

  const TrashStore(this.trashDir);

  String get filesDir => p.join(trashDir, 'files');
  String get infoDir => p.join(trashDir, 'info');

  Future<List<TrashItem>> list() async {
    final Directory info = Directory(infoDir);
    if (!await info.exists()) return const [];
    final List<TrashItem> result = [];
    await for (final FileSystemEntity e in info.list(followLinks: false)) {
      final String file = p.basename(e.path);
      if (!file.endsWith('.trashinfo')) continue;
      final String name = file.substring(0, file.length - '.trashinfo'.length);
      // An info file without its data is stale.
      if (await FileSystemEntity.type(p.join(filesDir, name), followLinks: false) == FileSystemEntityType.notFound) {
        continue;
      }
      final String text;
      try {
        text = await File(e.path).readAsString();
      } on FileSystemException {
        continue;
      }
      final parsed = parseTrashInfo(text);
      if (parsed == null) continue;
      result.add(TrashItem(name, parsed.path, parsed.date));
    }
    result.sort((a, b) => (b.deletedAt ?? DateTime(0)).compareTo(a.deletedAt ?? DateTime(0)));
    return result;
  }

  String pathOf(TrashItem item) => p.join(filesDir, item.trashName);

  /// Moves [item] back to where it was. Refuses to overwrite: if something
  /// new exists there, the item stays in the trash.
  Future<String> restore(TrashItem item) async {
    final String target = item.originalPath;
    if (await FileSystemEntity.type(target, followLinks: false) != FileSystemEntityType.notFound) {
      throw FileOperationException('"${item.name}" cannot be restored: something with that name '
          'is already in ${p.dirname(target)}.');
    }
    final String parent = p.dirname(target);
    await Directory(parent).create(recursive: true);
    final List<String> moved = await moveInto([pathOf(item)], parent);
    // moveInto keeps the trash name; give back the original one.
    if (p.basename(moved.single) != item.name) {
      await renameEntry(moved.single, item.name);
    }
    await _deleteInfo(item);
    return target;
  }

  /// Deletes [item] permanently.
  Future<void> delete(TrashItem item) async {
    await deleteRecursively(pathOf(item));
    await _deleteInfo(item);
  }

  /// Deletes everything in the home trash permanently.
  Future<void> empty() async {
    for (final String dir in [filesDir, infoDir]) {
      final Directory d = Directory(dir);
      if (!await d.exists()) continue;
      await for (final FileSystemEntity e in d.list(followLinks: false)) {
        await deleteRecursively(e.path);
      }
    }
    // GLib's size cache for trashed folders.
    await deleteRecursively(p.join(trashDir, 'directorysizes'));
  }

  Future<void> _deleteInfo(TrashItem item) => deleteRecursively(p.join(infoDir, '${item.trashName}.trashinfo'));
}
