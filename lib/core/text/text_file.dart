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
import 'dart:math';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

/// How lines end in a file. In memory text always uses `\n`; the file's
/// own ending is restored when saving.
enum LineEnding {
  lf('\n', 'LF (Linux)'),
  crlf('\r\n', 'CRLF (Windows)'),
  cr('\r', 'CR (classic Mac)');

  final String sequence;
  final String label;
  const LineEnding(this.sequence, this.label);
}

enum TextEncoding {
  utf8('UTF-8'),
  utf8Bom('UTF-8 with BOM'),
  utf16le('UTF-16 LE'),
  utf16be('UTF-16 BE'),

  /// Any byte sequence decodes as ISO-8859-1 and encodes back to the same
  /// bytes, so a file that is not UTF-8 opens without loss.
  latin1('ISO-8859-1');

  final String label;
  const TextEncoding(this.label);
}

class TextFileException implements Exception {
  final String message;
  const TextFileException(this.message);

  @override
  String toString() => message;
}

class BinaryFileException extends TextFileException {
  const BinaryFileException() : super('This looks like a binary file, not text.');
}

class FileTooLargeException extends TextFileException {
  const FileTooLargeException(int limit) : super('The file is larger than ${limit ~/ (1024 * 1024)} MB.');
}

/// The file changed on disk since it was opened or last saved.
class FileChangedException extends TextFileException {
  const FileChangedException() : super('The file was changed by another program.');
}

/// What identifies one version of a file on disk.
class FileStamp {
  final DateTime modified;
  final int size;

  const FileStamp(this.modified, this.size);

  static Future<FileStamp?> of(String path) async {
    final FileStat s = await FileStat.stat(path);
    if (s.type == FileSystemEntityType.notFound) return null;
    return FileStamp(s.modified, s.size);
  }

  @override
  bool operator ==(Object other) => other is FileStamp && other.modified == modified && other.size == size;

  @override
  int get hashCode => Object.hash(modified, size);
}

class DecodedText {
  /// With `\n` line endings.
  final String text;
  final TextEncoding encoding;
  final LineEnding lineEnding;

  const DecodedText(this.text, this.encoding, this.lineEnding);
}

/// The most common line ending in [text]; LF when there is none.
LineEnding detectLineEnding(String text) {
  int crlf = 0;
  int lf = 0;
  int cr = 0;
  for (int i = 0; i < text.length; i++) {
    final int c = text.codeUnitAt(i);
    if (c == 0x0D) {
      if (i + 1 < text.length && text.codeUnitAt(i + 1) == 0x0A) {
        crlf++;
        i++;
      } else {
        cr++;
      }
    } else if (c == 0x0A) {
      lf++;
    }
  }
  if (crlf > lf && crlf >= cr) return LineEnding.crlf;
  if (cr > lf && cr > crlf) return LineEnding.cr;
  return LineEnding.lf;
}

/// Every line ending becomes `\n`.
String normalizeLineEndings(String text) => text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');

/// Decodes a file's bytes. UTF-16 needs a byte-order mark; other files are
/// UTF-8 if they are valid UTF-8, else ISO-8859-1. A NUL byte in a
/// non-UTF-16 file means binary.
DecodedText decodeText(List<int> bytes) {
  String raw;
  TextEncoding encoding;
  if (bytes.length >= 2 && bytes[0] == 0xFF && bytes[1] == 0xFE) {
    raw = _decodeUtf16(bytes, 2, littleEndian: true);
    encoding = TextEncoding.utf16le;
  } else if (bytes.length >= 2 && bytes[0] == 0xFE && bytes[1] == 0xFF) {
    raw = _decodeUtf16(bytes, 2, littleEndian: false);
    encoding = TextEncoding.utf16be;
  } else {
    if (bytes.contains(0)) throw const BinaryFileException();
    final bool bom = bytes.length >= 3 && bytes[0] == 0xEF && bytes[1] == 0xBB && bytes[2] == 0xBF;
    try {
      raw = utf8.decode(bom ? bytes.sublist(3) : bytes);
      encoding = bom ? TextEncoding.utf8Bom : TextEncoding.utf8;
    } on FormatException {
      raw = latin1.decode(bytes);
      encoding = TextEncoding.latin1;
    }
  }
  return DecodedText(normalizeLineEndings(raw), encoding, detectLineEnding(raw));
}

String _decodeUtf16(List<int> bytes, int start, {required bool littleEndian}) {
  if ((bytes.length - start).isOdd) throw const TextFileException('The UTF-16 file is truncated.');
  final List<int> units = List<int>.filled((bytes.length - start) ~/ 2, 0);
  for (int i = 0; i < units.length; i++) {
    final int a = bytes[start + 2 * i];
    final int b = bytes[start + 2 * i + 1];
    units[i] = littleEndian ? a | (b << 8) : (a << 8) | b;
  }
  return String.fromCharCodes(units);
}

/// [text] (with `\n` endings) as file bytes. Throws [TextFileException]
/// when [encoding] cannot store a character.
Uint8List encodeText(String text, TextEncoding encoding, LineEnding lineEnding) {
  final String out = lineEnding == LineEnding.lf ? text : text.replaceAll('\n', lineEnding.sequence);
  switch (encoding) {
    case TextEncoding.utf8:
      return utf8.encode(out);
    case TextEncoding.utf8Bom:
      return Uint8List.fromList([0xEF, 0xBB, 0xBF, ...utf8.encode(out)]);
    case TextEncoding.latin1:
      if (out.codeUnits.any((u) => u > 0xFF)) {
        throw const TextFileException(
          'The text has characters ISO-8859-1 cannot store. Save it as UTF-8 instead.',
        );
      }
      return latin1.encode(out);
    case TextEncoding.utf16le:
    case TextEncoding.utf16be:
      final bool le = encoding == TextEncoding.utf16le;
      final Uint8List b = Uint8List(2 + out.length * 2);
      b[0] = le ? 0xFF : 0xFE;
      b[1] = le ? 0xFE : 0xFF;
      for (int i = 0; i < out.length; i++) {
        final int u = out.codeUnitAt(i);
        b[2 + 2 * i] = le ? u & 0xFF : u >> 8;
        b[3 + 2 * i] = le ? u >> 8 : u & 0xFF;
      }
      return b;
  }
}

class LoadedText {
  final DecodedText content;
  final FileStamp stamp;

  /// Whether this user can write the file.
  final bool writable;

  const LoadedText(this.content, this.stamp, {required this.writable});
}

/// Files above this open slowly in a text field; they are refused.
const int defaultMaxTextBytes = 16 * 1024 * 1024;

Future<LoadedText> loadTextFile(String path, {int maxBytes = defaultMaxTextBytes}) async {
  final FileStat stat = await FileStat.stat(path);
  switch (stat.type) {
    case FileSystemEntityType.notFound:
      throw TextFileException('"${p.basename(path)}" does not exist.');
    case FileSystemEntityType.directory:
      throw TextFileException('"${p.basename(path)}" is a folder.');
    case FileSystemEntityType.file:
      break;
    default:
      throw TextFileException('"${p.basename(path)}" is not a regular file.');
  }
  if (stat.size > maxBytes) throw FileTooLargeException(maxBytes);
  final Uint8List bytes = await File(path).readAsBytes();
  return LoadedText(decodeText(bytes), FileStamp(stat.modified, stat.size), writable: await canWrite(path));
}

/// Whether [path] can be opened for writing; nothing is changed.
Future<bool> canWrite(String path) async {
  try {
    final RandomAccessFile f = await File(path).open(mode: FileMode.append);
    await f.close();
    return true;
  } on FileSystemException {
    return false;
  }
}

/// Writes [bytes] to [path] safely and returns the new stamp.
///
/// - With [expected], refuses ([FileChangedException]) if the file changed
///   on disk since then.
/// - A symlink is followed: its target is saved, the link stays.
/// - The data goes to a temporary file next to the target, which is
///   flushed to disk and then renamed over it, so a crash or a full disk
///   never leaves a half-written file. The temporary file starts as a copy
///   of the original, so it keeps the original's permissions.
/// - If the folder is not writable (but the file is), the file is
///   rewritten in place.
Future<FileStamp> saveTextFile(String path, List<int> bytes, {FileStamp? expected}) async {
  String target = path;
  if (await FileSystemEntity.isLink(path)) {
    try {
      target = await File(path).resolveSymbolicLinks();
    } on FileSystemException {
      // Dangling: writing through the link creates its target.
    }
  }
  final FileStamp? current = await FileStamp.of(target);
  if (expected != null && current != null && current != expected) throw const FileChangedException();

  final String dir = p.dirname(target);
  final String temp = p.join(
    dir,
    '.${p.basename(target)}.$pid-${Random.secure().nextInt(1 << 32).toRadixString(36)}~',
  );
  bool tempCreated = false;
  try {
    if (current != null) {
      await File(target).copy(temp);
    } else {
      await File(temp).create(exclusive: true);
    }
    tempCreated = true;
  } on FileSystemException {
    // No room for a temporary file in the folder: write in place.
  }

  if (!tempCreated) {
    await File(target).writeAsBytes(bytes, flush: true);
  } else {
    try {
      final RandomAccessFile f = await File(temp).open(mode: FileMode.writeOnly);
      try {
        await f.truncate(0);
        await f.writeFrom(bytes);
        await f.flush();
      } finally {
        await f.close();
      }
      await File(temp).rename(target);
    } catch (_) {
      try {
        await File(temp).delete();
      } on FileSystemException {
        // Already gone.
      }
      rethrow;
    }
  }
  return (await FileStamp.of(target))!;
}
