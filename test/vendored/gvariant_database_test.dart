import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
// The class is internal to the vendored package; the test pins a local fix.
import 'package:gsettings/src/gvariant_database.dart';
import 'package:path/path.dart' as p;

void main() {
  // dconf creates ~/.config/dconf/user on the first write only. Until then the
  // database must read as empty, as it does in dconf, not throw.
  group('GVariantDatabase with a missing file', () {
    late Directory dir;
    late GVariantDatabase db;

    setUp(() {
      dir = Directory.systemTemp.createTempSync('tarsier-gvdb-');
      db = GVariantDatabase(p.join(dir.path, 'user'));
    });

    tearDown(() => dir.deleteSync(recursive: true));

    test('lookup returns null', () async {
      expect(await db.lookup('/org/gnome/desktop/interface/icon-theme'), isNull);
    });

    test('lookupTable returns null', () async {
      expect(await db.lookupTable('org.gnome.desktop.interface'), isNull);
    });

    test('list returns nothing', () async {
      expect(await db.list(dir: '/'), isEmpty);
    });
  });

  test('a file that exists but is not a database still fails', () async {
    final Directory dir = Directory.systemTemp.createTempSync('tarsier-gvdb-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final File file = File(p.join(dir.path, 'user'))..writeAsBytesSync(List<int>.filled(32, 0));

    await expectLater(GVariantDatabase(file.path).lookup('/a'), throwsA(anything));
  });
}
