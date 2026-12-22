import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pangolin/core/text/text_file.dart';
import 'package:path/path.dart' as p;

void main() {
  group('decode and encode', () {
    test('UTF-8, LF', () {
      final DecodedText d = decodeText(utf8.encode('héllo\nwörld\n'));
      expect(d.text, 'héllo\nwörld\n');
      expect(d.encoding, TextEncoding.utf8);
      expect(d.lineEnding, LineEnding.lf);
    });

    test('UTF-8 with BOM and CRLF round-trips byte for byte', () {
      final List<int> bytes = [0xEF, 0xBB, 0xBF, ...utf8.encode('a\r\nb\r\n')];
      final DecodedText d = decodeText(bytes);
      expect(d.text, 'a\nb\n');
      expect(d.encoding, TextEncoding.utf8Bom);
      expect(d.lineEnding, LineEnding.crlf);
      expect(encodeText(d.text, d.encoding, d.lineEnding), bytes);
    });

    test('not UTF-8 opens as ISO-8859-1 without loss', () {
      final List<int> bytes = [0x63, 0x61, 0x66, 0xE9, 0x0A]; // "café\n" in Latin-1
      final DecodedText d = decodeText(bytes);
      expect(d.encoding, TextEncoding.latin1);
      expect(d.text, 'café\n');
      expect(encodeText(d.text, d.encoding, d.lineEnding), bytes);
    });

    test('ISO-8859-1 refuses characters it cannot store', () {
      expect(
        () => encodeText('€', TextEncoding.latin1, LineEnding.lf),
        throwsA(isA<TextFileException>()),
      );
    });

    test('UTF-16 with BOM, both byte orders', () {
      for (final TextEncoding e in [TextEncoding.utf16le, TextEncoding.utf16be]) {
        final List<int> bytes = encodeText('ä😀\nz', e, LineEnding.crlf);
        final DecodedText d = decodeText(bytes);
        expect(d.encoding, e);
        expect(d.text, 'ä😀\nz');
        expect(d.lineEnding, LineEnding.crlf);
      }
      expect(() => decodeText([0xFF, 0xFE, 0x41]), throwsA(isA<TextFileException>()));
    });

    test('NUL bytes mean binary', () {
      expect(() => decodeText([0x7F, 0x45, 0x4C, 0x46, 0, 1]), throwsA(isA<BinaryFileException>()));
    });

    test('line ending detection picks the most common', () {
      expect(detectLineEnding('no newline'), LineEnding.lf);
      expect(detectLineEnding('a\r\nb\r\nc\n'), LineEnding.crlf);
      expect(detectLineEnding('a\rb\rc'), LineEnding.cr);
      expect(normalizeLineEndings('a\r\nb\rc\n'), 'a\nb\nc\n');
    });
  });

  group('files', () {
    late Directory tmp;
    setUp(() async => tmp = await Directory.systemTemp.createTemp('tarsier_text_'));
    tearDown(() => tmp.delete(recursive: true));
    String at(String name) => p.join(tmp.path, name);

    test('load reports stamp, refuses folders, missing and large files', () async {
      await File(at('a.txt')).writeAsString('hi\n');
      final LoadedText t = await loadTextFile(at('a.txt'));
      expect(t.content.text, 'hi\n');
      expect(t.stamp.size, 3);
      expect(t.writable, isTrue);
      await expectLater(loadTextFile(tmp.path), throwsA(isA<TextFileException>()));
      await expectLater(loadTextFile(at('none')), throwsA(isA<TextFileException>()));
      await expectLater(loadTextFile(at('a.txt'), maxBytes: 2), throwsA(isA<FileTooLargeException>()));
    });

    test('save creates, replaces and leaves no temporary file', () async {
      final FileStamp s1 = await saveTextFile(at('new.txt'), utf8.encode('one'));
      expect(await File(at('new.txt')).readAsString(), 'one');
      final FileStamp s2 = await saveTextFile(at('new.txt'), utf8.encode('two!'), expected: s1);
      expect(s2.size, 4);
      expect(await File(at('new.txt')).readAsString(), 'two!');
      expect(tmp.listSync().map((e) => p.basename(e.path)), ['new.txt']);
    });

    test('save refuses when the file changed on disk', () async {
      final FileStamp s = await saveTextFile(at('f.txt'), utf8.encode('mine'));
      await File(at('f.txt')).writeAsString('someone else, longer');
      await expectLater(
        saveTextFile(at('f.txt'), utf8.encode('mine again'), expected: s),
        throwsA(isA<FileChangedException>()),
      );
      expect(await File(at('f.txt')).readAsString(), 'someone else, longer');
    });

    test('save keeps permissions and saves through symlinks', () async {
      await File(at('script.sh')).writeAsString('#!/bin/sh\n');
      await Process.run('chmod', ['0750', at('script.sh')]);
      await Link(at('link.sh')).create(at('script.sh'));
      await saveTextFile(at('link.sh'), utf8.encode('#!/bin/sh\necho hi\n'));
      expect(await FileSystemEntity.isLink(at('link.sh')), isTrue);
      expect(await File(at('script.sh')).readAsString(), '#!/bin/sh\necho hi\n');
      expect((await FileStat.stat(at('script.sh'))).mode & 0x1FF, 488); // 0750
    }, skip: Platform.isWindows ? 'POSIX permissions and symlinks' : null);
  });
}
