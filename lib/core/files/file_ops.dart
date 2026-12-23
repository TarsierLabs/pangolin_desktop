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

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

/// One entry of a directory listing.
class FileEntry {
  final String path;
  final String name;

  /// The type of the entry itself; a symlink is [FileSystemEntityType.link].
  final FileSystemEntityType type;

  /// For a symlink, the type of what it points to
  /// ([FileSystemEntityType.notFound] when dangling); otherwise [type].
  final FileSystemEntityType targetType;
  final int size;
  final DateTime modified;

  /// Permission bits (`st_mode & 0o7777`).
  final int mode;

  const FileEntry({
    required this.path,
    required this.name,
    required this.type,
    required this.targetType,
    required this.size,
    required this.modified,
    required this.mode,
  });

  bool get isLink => type == FileSystemEntityType.link;
  bool get isDirectory => targetType == FileSystemEntityType.directory;
  bool get isHidden => name.startsWith('.');
}

Future<FileEntry> statEntry(String path) async {
  final FileSystemEntityType type = await FileSystemEntity.type(path, followLinks: false);
  final FileSystemEntityType target = type == FileSystemEntityType.link ? await FileSystemEntity.type(path) : type;
  // FileStat follows links: size and date of the target, like `ls -lL`.
  final FileStat stat = await FileStat.stat(path);
  return FileEntry(
    path: path,
    name: p.basename(path),
    type: type,
    targetType: target,
    size: stat.type == FileSystemEntityType.notFound ? 0 : stat.size,
    modified: stat.modified,
    mode: stat.mode & 0xFFF,
  );
}

/// The entries of [dir]. Entries that vanish while listing are skipped.
Future<List<FileEntry>> listDirectory(String dir, {bool showHidden = false}) async {
  final List<FileEntry> result = [];
  await for (final FileSystemEntity e in Directory(dir).list(followLinks: false)) {
    final String name = p.basename(e.path);
    if (!showHidden && name.startsWith('.')) continue;
    try {
      result.add(await statEntry(e.path));
    } on FileSystemException {
      continue;
    }
  }
  return result;
}

enum FileSort { name, size, modified, type }

/// Folders first, then by [sort]; names compare case-insensitively with
/// numbers in natural order (`file2` before `file10`).
List<FileEntry> sortEntries(
  List<FileEntry> entries, {
  FileSort sort = FileSort.name,
  bool ascending = true,
}) {
  int byName(FileEntry a, FileEntry b) => compareNatural(a.name, b.name);
  int compare(FileEntry a, FileEntry b) {
    final int c = switch (sort) {
      FileSort.name => byName(a, b),
      FileSort.size => a.size.compareTo(b.size),
      FileSort.modified => a.modified.compareTo(b.modified),
      FileSort.type => fileExtension(a.name).compareTo(fileExtension(b.name)),
    };
    return c != 0 ? c : byName(a, b);
  }

  return [...entries]..sort((a, b) {
      if (a.isDirectory != b.isDirectory) return a.isDirectory ? -1 : 1;
      return ascending ? compare(a, b) : compare(b, a);
    });
}

/// Case-insensitive comparison where digit runs compare as numbers.
int compareNatural(String a, String b) {
  final RegExp chunk = RegExp(r'\d+|\D+');
  final List<String> x = chunk.allMatches(a.toLowerCase()).map((m) => m[0]!).toList();
  final List<String> y = chunk.allMatches(b.toLowerCase()).map((m) => m[0]!).toList();
  for (int i = 0; i < x.length && i < y.length; i++) {
    final BigInt? nx = BigInt.tryParse(x[i]);
    final BigInt? ny = BigInt.tryParse(y[i]);
    final int c = nx != null && ny != null ? nx.compareTo(ny) : x[i].compareTo(y[i]);
    if (c != 0) return c;
  }
  final int c = x.length.compareTo(y.length);
  return c != 0 ? c : a.compareTo(b);
}

/// Lower-case extension without the dot; '' for none or dot files.
String fileExtension(String name) {
  final int dot = name.lastIndexOf('.');
  return dot <= 0 ? '' : name.substring(dot + 1).toLowerCase();
}

/// Why [name] cannot be used as a file name, or null.
String? validateFileName(String name) {
  if (name.trim().isEmpty) return 'Enter a name.';
  if (name == '.' || name == '..') return '"$name" is not allowed as a name.';
  if (name.contains('/')) return 'Names cannot contain "/".';
  if (name.contains('\u0000')) return 'The name contains an invalid character.';
  if (utf8.encode(name).length > 255) return 'The name is too long.';
  return null;
}

/// A name for [name] in [dir] that does not exist yet: `name`, then
/// `name (2).ext`, `name (3).ext`, … [exists] is injectable for tests.
Future<String> uniqueName(
  String dir,
  String name, {
  Future<bool> Function(String path)? exists,
}) async {
  final Future<bool> Function(String) taken =
      exists ?? (path) async => await FileSystemEntity.type(path, followLinks: false) != FileSystemEntityType.notFound;
  if (!await taken(p.join(dir, name))) return name;
  // Keep the extension of files; "archive.tar.gz" keeps ".gz" only.
  final String ext = fileExtension(name);
  final String stem = ext.isEmpty ? name : name.substring(0, name.length - ext.length - 1);
  final String suffix = ext.isEmpty ? '' : '.${name.substring(name.length - ext.length)}';
  for (int i = 2;; i++) {
    final String candidate = '$stem ($i)$suffix';
    if (!await taken(p.join(dir, candidate))) return candidate;
  }
}

/// Whether [path] is [dir] or inside it (after normalizing both).
bool isWithin(String dir, String path) {
  final String d = p.normalize(dir);
  final String x = p.normalize(path);
  return d == x || p.isWithin(d, x);
}

class FileOperationException implements Exception {
  final String message;
  const FileOperationException(this.message);

  @override
  String toString() => message;
}

/// Lets the UI stop a long copy between two files.
class CancelToken {
  bool _cancelled = false;
  bool get cancelled => _cancelled;
  void cancel() => _cancelled = true;
}

typedef ProgressCallback = void Function(int done, String current);

/// Copies [sources] into [targetDir]. A name that already exists there gets
/// a " (2)" suffix. Symlinks are copied as symlinks (never followed), so a
/// link to `/` cannot turn a copy into a copy of the whole disk. Returns
/// the new paths.
Future<List<String>> copyInto(
  List<String> sources,
  String targetDir, {
  CancelToken? cancel,
  ProgressCallback? progress,
}) async {
  final List<String> created = [];
  int done = 0;
  for (final String source in sources) {
    if (isWithin(source, targetDir)) {
      throw FileOperationException('"${p.basename(source)}" cannot be copied into itself.');
    }
    final String target = p.join(targetDir, await uniqueName(targetDir, p.basename(source)));
    await _copy(source, target, cancel, (current) => progress?.call(++done, current));
    created.add(target);
  }
  return created;
}

Future<void> _copy(
  String source,
  String target,
  CancelToken? cancel,
  void Function(String current) step,
) async {
  if (cancel?.cancelled ?? false) throw const FileOperationException('Cancelled.');
  step(source);
  switch (await FileSystemEntity.type(source, followLinks: false)) {
    case FileSystemEntityType.link:
      await Link(target).create(await Link(source).target());
    case FileSystemEntityType.directory:
      await Directory(target).create();
      await for (final FileSystemEntity e in Directory(source).list(followLinks: false)) {
        await _copy(e.path, p.join(target, p.basename(e.path)), cancel, step);
      }
    case FileSystemEntityType.file:
      await File(source).copy(target);
    case FileSystemEntityType.notFound:
      throw FileOperationException('"${p.basename(source)}" no longer exists.');
    default:
      // Sockets, pipes and devices are not copied.
      throw FileOperationException('"${p.basename(source)}" is a special file and cannot be copied.');
  }
}

/// Moves [sources] into [targetDir]: a rename on the same file system,
/// otherwise a copy followed by deleting the original. Returns the new
/// paths.
Future<List<String>> moveInto(
  List<String> sources,
  String targetDir, {
  CancelToken? cancel,
  ProgressCallback? progress,
}) async {
  final List<String> moved = [];
  int done = 0;
  for (final String source in sources) {
    if (p.normalize(p.dirname(source)) == p.normalize(targetDir)) {
      moved.add(source); // already there
      continue;
    }
    if (isWithin(source, targetDir)) {
      throw FileOperationException('"${p.basename(source)}" cannot be moved into itself.');
    }
    final String target = p.join(targetDir, await uniqueName(targetDir, p.basename(source)));
    try {
      await _rename(source, target);
      progress?.call(++done, source);
    } on FileSystemException catch (e) {
      // EXDEV: a different file system.
      if (e.osError?.errorCode != 18) rethrow;
      await _copy(source, target, cancel, (current) => progress?.call(++done, current));
      await deleteRecursively(source);
    }
    moved.add(target);
  }
  return moved;
}

Future<void> _rename(String source, String target) async {
  switch (await FileSystemEntity.type(source, followLinks: false)) {
    case FileSystemEntityType.directory:
      await Directory(source).rename(target);
    case FileSystemEntityType.link:
      await Link(source).rename(target);
    default:
      await File(source).rename(target);
  }
}

/// Renames [path] to [newName] in the same folder. Refuses invalid names and
/// never overwrites an existing entry.
Future<String> renameEntry(String path, String newName) async {
  final String? problem = validateFileName(newName);
  if (problem != null) throw FileOperationException(problem);
  final String target = p.join(p.dirname(path), newName);
  if (target == path) return path;
  if (await FileSystemEntity.type(target, followLinks: false) != FileSystemEntityType.notFound) {
    throw FileOperationException('"$newName" already exists.');
  }
  await _rename(path, target);
  return target;
}

/// Creates a folder [name] in [dir]; returns its path.
Future<String> createFolder(String dir, String name) async {
  final String? problem = validateFileName(name);
  if (problem != null) throw FileOperationException(problem);
  final String path = p.join(dir, name);
  if (await FileSystemEntity.type(path, followLinks: false) != FileSystemEntityType.notFound) {
    throw FileOperationException('"$name" already exists.');
  }
  await Directory(path).create();
  return path;
}

/// Deletes [path] permanently. A symlink is removed itself; what it points
/// to is never touched.
Future<void> deleteRecursively(String path) async {
  switch (await FileSystemEntity.type(path, followLinks: false)) {
    case FileSystemEntityType.notFound:
      return;
    case FileSystemEntityType.link:
      await Link(path).delete();
    case FileSystemEntityType.directory:
      await for (final FileSystemEntity e in Directory(path).list(followLinks: false)) {
        await deleteRecursively(e.path);
      }
      await Directory(path).delete();
    default:
      await File(path).delete();
  }
}

/// Total size and number of files below [path], symlinks not followed.
Future<({int bytes, int files, int folders})> measure(String path) async {
  int bytes = 0;
  int files = 0;
  int folders = 0;
  Future<void> walk(String x) async {
    switch (await FileSystemEntity.type(x, followLinks: false)) {
      case FileSystemEntityType.directory:
        folders++;
        try {
          await for (final FileSystemEntity e in Directory(x).list(followLinks: false)) {
            await walk(e.path);
          }
        } on FileSystemException {
          // Unreadable folder: counted, contents skipped.
        }
      case FileSystemEntityType.file:
        files++;
        bytes += (await FileStat.stat(x)).size;
      case FileSystemEntityType.link:
        files++;
      default:
        break;
    }
  }

  await walk(path);
  return (bytes: bytes, files: files, folders: folders > 0 ? folders - 1 : 0);
}

/// `rwxr-xr-x` style.
String formatMode(int mode) {
  const String letters = 'rwxrwxrwx';
  final StringBuffer b = StringBuffer();
  for (int i = 0; i < 9; i++) {
    b.write(mode & (1 << (8 - i)) != 0 ? letters[i] : '-');
  }
  return b.toString();
}
