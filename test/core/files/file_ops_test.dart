import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pangolin/core/files/file_ops.dart';
import 'package:path/path.dart' as p;

FileEntry entry(String name, {bool dir = false, int size = 0, int day = 1}) => FileEntry(
      path: '/x/$name',
      name: name,
      type: dir ? FileSystemEntityType.directory : FileSystemEntityType.file,
      targetType: dir ? FileSystemEntityType.directory : FileSystemEntityType.file,
      size: size,
      modified: DateTime(2026, 1, day),
      mode: 420,
    );

void main() {
  late Directory tmp;

  setUp(() async => tmp = await Directory.systemTemp.createTemp('tarsier_files_'));
  tearDown(() async {
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  String at(String rel) => p.join(tmp.path, rel);
  Future<void> write(String rel, [String text = 'x']) async {
    await File(at(rel)).create(recursive: true);
    await File(at(rel)).writeAsString(text);
  }

  group('names', () {
    test('natural order', () {
      final List<String> names = ['file10', 'File2', 'file1', 'a', 'file2b'];
      names.sort(compareNatural);
      expect(names, ['a', 'file1', 'File2', 'file2b', 'file10']);
    });

    test('extension', () {
      expect(fileExtension('photo.JPG'), 'jpg');
      expect(fileExtension('archive.tar.gz'), 'gz');
      expect(fileExtension('.bashrc'), '');
      expect(fileExtension('Makefile'), '');
    });

    test('validateFileName', () {
      expect(validateFileName('report.txt'), isNull);
      expect(validateFileName(''), isNotNull);
      expect(validateFileName('   '), isNotNull);
      expect(validateFileName('.'), isNotNull);
      expect(validateFileName('..'), isNotNull);
      expect(validateFileName('a/b'), isNotNull);
      expect(validateFileName('a\u0000b'), isNotNull);
      expect(validateFileName('é' * 128), isNotNull); // 256 bytes
      expect(validateFileName('-rf'), isNull); // a name, never an option
    });

    test('uniqueName keeps the extension', () async {
      final Set<String> taken = {'/d/a.txt', '/d/a (2).txt', '/d/New Folder'};
      Future<bool> exists(String path) async => taken.contains(path.replaceAll(r'\', '/'));
      expect(await uniqueName('/d', 'b.txt', exists: exists), 'b.txt');
      expect(await uniqueName('/d', 'a.txt', exists: exists), 'a (3).txt');
      expect(await uniqueName('/d', 'New Folder', exists: exists), 'New Folder (2)');
    });

    test('isWithin', () {
      expect(isWithin(at('a'), at('a')), isTrue);
      expect(isWithin(at('a'), at(p.join('a', 'b'))), isTrue);
      expect(isWithin(at('a'), at('ab')), isFalse);
    });

    test('formatMode', () {
      expect(formatMode(493), 'rwxr-xr-x'); // 0755
      expect(formatMode(416), 'rw-r-----'); // 0640
    });
  });

  test('sortEntries puts folders first and honours the order', () {
    final List<FileEntry> list = [
      entry('b.txt', size: 5, day: 3),
      entry('Zdir', dir: true),
      entry('a.png', size: 50),
      entry('adir', dir: true),
    ];
    expect(sortEntries(list).map((e) => e.name), ['adir', 'Zdir', 'a.png', 'b.txt']);
    expect(
      sortEntries(list, sort: FileSort.size, ascending: false).map((e) => e.name),
      ['Zdir', 'adir', 'a.png', 'b.txt'],
    );
    expect(sortEntries(list, sort: FileSort.modified).skip(2).map((e) => e.name), ['a.png', 'b.txt']);
    expect(sortEntries(list, sort: FileSort.type).skip(2).map((e) => e.name), ['a.png', 'b.txt']);
  });

  test('listDirectory hides dot files unless asked', () async {
    await write('visible.txt', 'hello');
    await write('.hidden');
    await Directory(at('sub')).create();
    final List<FileEntry> shown = await listDirectory(tmp.path);
    expect(shown.map((e) => e.name).toSet(), {'visible.txt', 'sub'});
    expect(shown.firstWhere((e) => e.name == 'visible.txt').size, 5);
    expect(shown.firstWhere((e) => e.name == 'sub').isDirectory, isTrue);
    expect((await listDirectory(tmp.path, showHidden: true)).length, 3);
  });

  group('copyInto', () {
    test('copies files and trees, renaming on clashes', () async {
      await write(p.join('src', 'tree', 'one.txt'), '1');
      await write(p.join('src', 'tree', 'deep', 'two.txt'), '22');
      await write(p.join('src', 'note.txt'), 'n');
      await write(p.join('dst', 'note.txt'), 'old');
      final List<(int, String)> steps = [];
      final List<String> made = await copyInto(
        [at(p.join('src', 'tree')), at(p.join('src', 'note.txt'))],
        at('dst'),
        progress: (done, current) => steps.add((done, current)),
      );
      expect(made, [at(p.join('dst', 'tree')), at(p.join('dst', 'note (2).txt'))]);
      expect(await File(at(p.join('dst', 'tree', 'deep', 'two.txt'))).readAsString(), '22');
      expect(await File(at(p.join('dst', 'note.txt'))).readAsString(), 'old');
      expect(await File(at(p.join('dst', 'note (2).txt'))).readAsString(), 'n');
      expect(steps.last.$1, steps.length);
      // Sources untouched.
      expect(await File(at(p.join('src', 'note.txt'))).exists(), isTrue);
    });

    test('refuses to copy a folder into itself', () async {
      await Directory(at(p.join('a', 'b'))).create(recursive: true);
      await expectLater(
        copyInto([at('a')], at(p.join('a', 'b'))),
        throwsA(isA<FileOperationException>()),
      );
    });

    test('stops when cancelled', () async {
      await write(p.join('src', 'f1'));
      final CancelToken token = CancelToken()..cancel();
      await expectLater(
        copyInto([at(p.join('src', 'f1'))], tmp.path, cancel: token),
        throwsA(isA<FileOperationException>()),
      );
    });

    test('copies symlinks as links, not their targets', () async {
      await Directory(at('src')).create();
      await Directory(at('dst')).create();
      await Link(at(p.join('src', 'root'))).create('/');
      await copyInto([at(p.join('src', 'root'))], at('dst'));
      final String copied = at(p.join('dst', 'root'));
      expect(await FileSystemEntity.type(copied, followLinks: false), FileSystemEntityType.link);
      expect(await Link(copied).target(), '/');
    }, skip: Platform.isWindows ? 'symlinks need privileges on Windows' : null);
  });

  group('moveInto', () {
    test('moves and skips entries already in place', () async {
      await write(p.join('src', 'a.txt'), 'a');
      await Directory(at('dst')).create();
      final List<String> moved = await moveInto([at(p.join('src', 'a.txt'))], at('dst'));
      expect(moved, [at(p.join('dst', 'a.txt'))]);
      expect(await File(at(p.join('src', 'a.txt'))).exists(), isFalse);
      expect(await moveInto(moved, at('dst')), moved);
    });

    test('refuses to move a folder into itself', () async {
      await Directory(at(p.join('a', 'b'))).create(recursive: true);
      await expectLater(moveInto([at('a')], at(p.join('a', 'b'))), throwsA(isA<FileOperationException>()));
    });
  });

  group('rename, create, delete', () {
    test('renameEntry never overwrites', () async {
      await write('a.txt', 'a');
      await write('b.txt', 'b');
      expect(await renameEntry(at('a.txt'), 'c.txt'), at('c.txt'));
      await expectLater(renameEntry(at('c.txt'), 'b.txt'), throwsA(isA<FileOperationException>()));
      await expectLater(renameEntry(at('c.txt'), 'x/y'), throwsA(isA<FileOperationException>()));
      expect(await File(at('b.txt')).readAsString(), 'b');
    });

    test('createFolder', () async {
      expect(await createFolder(tmp.path, 'New'), at('New'));
      expect(await Directory(at('New')).exists(), isTrue);
      await expectLater(createFolder(tmp.path, 'New'), throwsA(isA<FileOperationException>()));
    });

    test('deleteRecursively removes a tree; missing paths are fine', () async {
      await write(p.join('t', 'u', 'v.txt'));
      await deleteRecursively(at('t'));
      expect(await Directory(at('t')).exists(), isFalse);
      await deleteRecursively(at('nothing'));
    });

    test('deleteRecursively removes a link, not its target', () async {
      await write(p.join('keep', 'precious.txt'));
      await Link(at('link')).create(at('keep'));
      await deleteRecursively(at('link'));
      expect(await File(at(p.join('keep', 'precious.txt'))).exists(), isTrue);
    }, skip: Platform.isWindows ? 'symlinks need privileges on Windows' : null);

    test('measure', () async {
      await write(p.join('m', 'a'), '123');
      await write(p.join('m', 'n', 'b'), '45');
      final m = await measure(at('m'));
      expect(m, (bytes: 5, files: 2, folders: 1));
    });
  });
}
