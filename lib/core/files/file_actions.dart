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
import 'package:pangolin/core/process/process_runner.dart';

/// What the file manager runs: GLib's `gio` tool for opening, launching,
/// type detection and trashing, and the terminal.
///
/// Every call passes an argv list (no shell), puts `--` before file
/// arguments and only ever passes absolute paths, so a file named
/// `--help` or `-rf` is always a file, never an option.
class FileActions {
  final ProcessRunner runner;
  final String? pathEnv;

  const FileActions({required this.runner, this.pathEnv});

  String? _which(String name) => findExecutable(name, pathEnv, runner.isExecutable);

  String get _gio {
    final String? gio = _which('gio');
    if (gio == null) {
      throw const FileOperationException('The gio tool (libglib2.0-bin) is not installed.');
    }
    return gio;
  }

  bool get available => _which('gio') != null;

  static void _checkAbsolute(List<String> paths) {
    for (final String path in paths) {
      if (!path.startsWith('/')) throw ArgumentError.value(path, 'path', 'must be absolute');
    }
  }

  Future<void> _run(List<String> args, String what) async {
    final ProcessResult r = await runner.run(_gio, args);
    if (r.exitCode != 0) {
      final String err = r.stderr.toString().trim();
      throw FileOperationException(err.isEmpty ? 'Could not $what.' : err);
    }
  }

  /// Opens [path] with its default application (`mimeapps.list`).
  Future<void> open(String path) {
    _checkAbsolute([path]);
    return _run(['open', '--', path], 'open the file');
  }

  /// Opens [paths] with the application of [desktopFile] (`gio launch`).
  Future<void> openWith(String desktopFile, List<String> paths) {
    _checkAbsolute([desktopFile, ...paths]);
    if (!desktopFile.endsWith('.desktop')) {
      throw ArgumentError.value(desktopFile, 'desktopFile', 'not a desktop file');
    }
    return _run(['launch', '--', desktopFile, ...paths], 'start the application');
  }

  /// Moves [paths] to the trash. GLib picks the home trash or the volume's
  /// own `.Trash-<uid>` folder, as the Trash spec says.
  Future<void> trash(List<String> paths) {
    _checkAbsolute(paths);
    return _run(['trash', '--', ...paths], 'move to the trash');
  }

  /// The MIME type of [path], e.g. `text/plain`, or null if unknown.
  Future<String?> contentType(String path) async {
    _checkAbsolute([path]);
    final ProcessResult r = await runner.run(_gio, ['info', '-a', 'standard::content-type', '--', path]);
    if (r.exitCode != 0) return null;
    return parseContentType(r.stdout.toString());
  }

  /// Opens a terminal in [dir].
  Future<void> openTerminal(String dir) async {
    _checkAbsolute([dir]);
    for (final String name in ['x-terminal-emulator', 'foot']) {
      final String? terminal = _which(name);
      if (terminal != null) {
        await runner.startDetached(terminal, const [], workingDirectory: dir);
        return;
      }
    }
    throw const FileOperationException('No terminal is installed (install foot).');
  }
}

/// `gio info -a standard::content-type` output → the type.
String? parseContentType(String output) {
  final RegExpMatch? m = RegExp(r'^\s*standard::content-type:\s*(\S+)\s*$', multiLine: true).firstMatch(output);
  return m?.group(1);
}

/// A broad kind of file, for icons, from the name only (no process per
/// file while listing).
enum FileKind { folder, image, audio, video, text, code, pdf, archive, document, executable, other }

FileKind kindOf(FileEntry e) {
  if (e.isDirectory) return FileKind.folder;
  final String ext = fileExtension(e.name);
  const Map<FileKind, Set<String>> byExt = {
    FileKind.image: {'png', 'jpg', 'jpeg', 'gif', 'webp', 'svg', 'bmp', 'tif', 'tiff', 'avif', 'heic', 'ico'},
    FileKind.audio: {'mp3', 'ogg', 'oga', 'opus', 'flac', 'wav', 'm4a', 'aac'},
    FileKind.video: {'mp4', 'mkv', 'webm', 'avi', 'mov', 'ogv', 'm4v'},
    FileKind.text: {'txt', 'md', 'log', 'csv', 'ini', 'conf', 'cfg', 'toml', 'yaml', 'yml', 'json', 'xml'},
    FileKind.code: {
      'dart',
      'c',
      'cc',
      'cpp',
      'h',
      'hpp',
      'py',
      'js',
      'ts',
      'rs',
      'go',
      'java',
      'kt',
      'sh',
      'html',
      'css'
    },
    FileKind.pdf: {'pdf'},
    FileKind.archive: {'zip', 'tar', 'gz', 'tgz', 'xz', 'bz2', 'zst', '7z', 'rar', 'deb'},
    FileKind.document: {'odt', 'ods', 'odp', 'doc', 'docx', 'xls', 'xlsx', 'ppt', 'pptx', 'rtf'},
  };
  for (final MapEntry<FileKind, Set<String>> k in byExt.entries) {
    if (k.value.contains(ext)) return k.key;
  }
  if (e.mode & 0x49 != 0 && e.targetType == FileSystemEntityType.file) return FileKind.executable;
  return FileKind.other;
}
