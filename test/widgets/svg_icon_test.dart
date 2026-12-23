import 'dart:io';
import 'dart:typed_data';

import 'package:dahlia_shared/dahlia_shared.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pangolin/widgets/resource/image/image.dart';
import 'package:path/path.dart' as p;

const String _svg = '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 16 16"> '
    '<rect width="16" height="16" fill="#1a8f4c"/></svg>';

// Most application icons in Debian are SVG files in hicolor. Their renderer
// was a stub that always drew an empty box (found on the VM: no icon in the
// launcher).
void main() {
  late Directory dir;

  setUp(() => dir = Directory.systemTemp.createTempSync('tarsier-svg-'));
  tearDown(() {
    try {
      dir.deleteSync(recursive: true);
    } on FileSystemException {
      // Windows keeps a file open a little longer; the OS cleans temp.
    }
  });

  File write(String name, List<int> bytes) => File(p.join(dir.path, name))..writeAsBytesSync(bytes);

  group('loadSvgBytes', () {
    test('reads a plain SVG', () async {
      final File f = write('a.svg', _svg.codeUnits);
      expect(await loadSvgBytes(f, maxBytes: 1 << 20), _svg.codeUnits);
    });

    test('decompresses .svgz', () async {
      final File f = write('a.svgz', gzip.encode(_svg.codeUnits));
      expect(await loadSvgBytes(f, maxBytes: 1 << 20), _svg.codeUnits);
    });

    test('refuses a file over the limit', () async {
      final File f = write('big.svg', List<int>.filled(2048, 0x20));
      expect(await loadSvgBytes(f, maxBytes: 1024), isNull);
    });

    test('refuses a small .svgz that expands past the limit', () async {
      final File f = write('bomb.svgz', gzip.encode(List<int>.filled(1 << 20, 0x20)));
      expect(f.lengthSync(), lessThan(1024 * 8));
      expect(await loadSvgBytes(f, maxBytes: 64 * 1024), isNull);
    });

    test('gives null for a missing file or corrupt gzip', () async {
      expect(await loadSvgBytes(File(p.join(dir.path, 'none.svg')), maxBytes: 1024), isNull);
      final File f = write('bad.svgz', [0x1f, 0x8b, 1, 2, 3, 4, 5]);
      expect(await loadSvgBytes(f, maxBytes: 1024), isNull);
    });
  });

  testWidgets('an SVG icon file is drawn', (tester) async {
    final File f = write('org.example.App.svg', _svg.codeUnits);
    // The file is read with real IO, which only completes outside the
    // test's fake-async zone.
    await tester.runAsync(() async {
      await tester.pumpWidget(
        MaterialApp(
          home: ResourceImage(
            resource: ImageResource(type: ImageResourceType.file, value: f.path),
            width: 32,
            height: 32,
          ),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await tester.pump();
    final SvgPicture picture = tester.widget<SvgPicture>(find.byType(SvgPicture));
    expect((picture.bytesLoader as SvgBytesLoader).bytes, Uint8List.fromList(_svg.codeUnits));
  });
}
