import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pangolin/core/files/file_actions.dart';
import 'package:pangolin/core/files/file_ops.dart';
import 'package:pangolin/core/files/places.dart';
import 'package:pangolin/core/files/trash.dart';
import 'package:path/path.dart' as p;

import '../fakes/fake_runner.dart';

FileEntry file(String name, {int mode = 420, bool dir = false}) => FileEntry(
      path: '/x/$name',
      name: name,
      type: dir ? FileSystemEntityType.directory : FileSystemEntityType.file,
      targetType: dir ? FileSystemEntityType.directory : FileSystemEntityType.file,
      size: 0,
      modified: DateTime(2026),
      mode: mode,
    );

void main() {
  group('places', () {
    test('parseUserDirs', () {
      const String text = '''
# This file is written by xdg-user-dirs-update
XDG_DESKTOP_DIR="\$HOME/Desktop"
XDG_DOWNLOAD_DIR="\$HOME/Downloads/"
XDG_TEMPLATES_DIR="\$HOME/"
XDG_MUSIC_DIR="/srv/music"
XDG_VIDEOS_DIR="relative/ignored"
''';
      expect(parseUserDirs(text, '/home/ana'), {
        'DESKTOP': '/home/ana/Desktop',
        'DOWNLOAD': '/home/ana/Downloads',
        'MUSIC': '/srv/music',
      });
    });

    test('standardPlaces keeps existing folders, in order', () {
      final List<Place> places = standardPlaces(
        '/home/ana',
        {'MUSIC': '/home/ana/Music', 'DESKTOP': '/home/ana/Desktop', 'VIDEOS': '/gone'},
        (dir) => dir != '/gone',
      );
      expect(places.map((x) => x.label), ['Home', 'Desktop', 'Music', 'Computer']);
      expect(places.last.path, '/');
    });

    test('parseUserMounts', () {
      const String mounts = '/dev/sda1 / ext4 rw 0 0\n'
          'proc /proc proc rw 0 0\n'
          '/dev/sdb1 /media/ana/USB\\040Stick vfat rw 0 0\n'
          '/dev/sdc1 /run/media/ana/Backup ext4 rw 0 0\n'
          '/dev/sdb1 /media/ana/USB\\040Stick vfat rw 0 0\n';
      final List<Volume> v = parseUserMounts(mounts);
      expect(v.map((x) => x.label), ['Backup', 'USB Stick']);
      expect(v.last.mountPoint, '/media/ana/USB Stick');
      expect(v.last.type, 'vfat');
    });

    test('breadcrumbs', () {
      expect(breadcrumbs('/home/ana/'), [('/', '/'), ('home', '/home'), ('ana', '/home/ana')]);
      expect(breadcrumbs('/'), [('/', '/')]);
    });
  });

  group('trash', () {
    test('parseTrashInfo', () {
      final parsed = parseTrashInfo(
        '[Trash Info]\nPath=/home/ana/My%20Notes/a%25b.txt\nDeletionDate=2026-03-04T05:06:07\n',
      );
      expect(parsed!.path, '/home/ana/My Notes/a%b.txt');
      expect(parsed.date, DateTime(2026, 3, 4, 5, 6, 7));
      expect(parseTrashInfo('[Trash Info]\nPath=sub/x\n', topDir: '/media/usb')!.path, '/media/usb/sub/x');
      expect(parseTrashInfo('[Other]\nPath=/x\n'), isNull);
      expect(parseTrashInfo('[Trash Info]\nPath=/bad%zz\n'), isNull);
    });

    late Directory tmp;
    late TrashStore store;
    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('tarsier_trash_');
      store = TrashStore(p.join(tmp.path, 'Trash'));
      await Directory(store.filesDir).create(recursive: true);
      await Directory(store.infoDir).create(recursive: true);
    });
    tearDown(() => tmp.delete(recursive: true));

    Future<void> trashed(String name, String original, String date) async {
      await File(p.join(store.filesDir, name)).writeAsString(name);
      await File(p.join(store.infoDir, '$name.trashinfo'))
          .writeAsString('[Trash Info]\nPath=${Uri.encodeFull(original)}\nDeletionDate=$date\n');
    }

    test('list: newest first, stale info skipped', () async {
      await trashed('old.txt', '/home/ana/old.txt', '2026-01-01T00:00:00');
      await trashed('new.txt', '/home/ana/new.txt', '2026-02-01T00:00:00');
      await File(p.join(store.infoDir, 'gone.txt.trashinfo')).writeAsString('[Trash Info]\nPath=/g\n');
      final List<TrashItem> items = await store.list();
      expect(items.map((t) => t.trashName), ['new.txt', 'old.txt']);
      expect(items.first.originalPath, '/home/ana/new.txt');
    });

    test('restore puts the item back under its original name', () async {
      await File(p.join(store.filesDir, 'a.2.txt')).writeAsString('data');
      await File(p.join(store.infoDir, 'a.2.txt.trashinfo')).writeAsString('[Trash Info]\n');
      final String original = p.join(tmp.path, 'restored', 'a.txt');
      final TrashItem item = TrashItem('a.2.txt', original, null);
      expect(await store.restore(item), original);
      expect(await File(original).readAsString(), 'data');
      expect(await File(p.join(store.infoDir, 'a.2.txt.trashinfo')).exists(), isFalse);
      expect(await File(p.join(store.filesDir, 'a.2.txt')).exists(), isFalse);
    });

    test('restore never overwrites', () async {
      await File(p.join(store.filesDir, 'a.txt')).writeAsString('trashed');
      final String original = p.join(tmp.path, 'a.txt');
      await File(original).writeAsString('newer');
      await expectLater(
        store.restore(TrashItem('a.txt', original, null)),
        throwsA(isA<FileOperationException>()),
      );
      expect(await File(original).readAsString(), 'newer');
      expect(await File(p.join(store.filesDir, 'a.txt')).exists(), isTrue);
    });

    test('delete and empty', () async {
      await trashed('a', '/home/ana/a', '2026-01-01T00:00:00');
      await trashed('b', '/home/ana/b', '2026-01-01T00:00:00');
      await File(p.join(store.trashDir, 'directorysizes')).writeAsString('');
      await store.delete((await store.list()).firstWhere((t) => t.trashName == 'a'));
      expect((await store.list()).map((t) => t.trashName), ['b']);
      await store.empty();
      expect(await store.list(), isEmpty);
      expect(await Directory(store.filesDir).list().isEmpty, isTrue);
      expect(await File(p.join(store.trashDir, 'directorysizes')).exists(), isFalse);
    });

    test('a missing trash lists as empty', () async {
      expect(await const TrashStore('/nonexistent/Trash').list(), isEmpty);
    });
  });

  group('FileActions', () {
    FakeRunner runner({int exit = 0, String out = ''}) => FakeRunner(
          executables: {'/usr/bin/gio', '/usr/bin/foot'},
          respond: (_) => ProcessResult(1, exit, out, exit == 0 ? '' : 'gio: failed'),
        );

    test('puts -- before every file argument', () async {
      final FakeRunner r = runner();
      final FileActions a = FileActions(runner: r, pathEnv: '/usr/bin');
      await a.open('/home/ana/-rf');
      await a.openWith('/usr/share/applications/x.desktop', ['/home/ana/a.txt']);
      await a.trash(['/home/ana/a', '/home/ana/--help']);
      expect(r.calls, [
        ['/usr/bin/gio', 'open', '--', '/home/ana/-rf'],
        ['/usr/bin/gio', 'launch', '--', '/usr/share/applications/x.desktop', '/home/ana/a.txt'],
        ['/usr/bin/gio', 'trash', '--', '/home/ana/a', '/home/ana/--help'],
      ]);
    });

    test('refuses relative paths and non-desktop launchers', () {
      final FileActions a = FileActions(runner: runner(), pathEnv: '/usr/bin');
      expect(() => a.open('relative.txt'), throwsArgumentError);
      expect(() => a.trash(['/ok', '-rf']), throwsArgumentError);
      expect(() => a.openWith('/usr/bin/sh', ['/x']), throwsArgumentError);
    });

    test('failures become FileOperationException with gio stderr', () async {
      final FileActions a = FileActions(runner: runner(exit: 2), pathEnv: '/usr/bin');
      await expectLater(
        a.trash(['/x']),
        throwsA(isA<FileOperationException>().having((e) => e.message, 'message', 'gio: failed')),
      );
    });

    test('missing gio is reported', () async {
      final FileActions a = FileActions(runner: FakeRunner(executables: <String>{}), pathEnv: '/usr/bin');
      expect(a.available, isFalse);
      await expectLater(a.open('/x'), throwsA(isA<FileOperationException>()));
    });

    test('contentType', () async {
      final FakeRunner r = runner(out: 'attributes:\n  standard::content-type: text/plain\n');
      final FileActions a = FileActions(runner: r, pathEnv: '/usr/bin');
      expect(await a.contentType('/home/ana/a.txt'), 'text/plain');
      expect(r.calls.single, ['/usr/bin/gio', 'info', '-a', 'standard::content-type', '--', '/home/ana/a.txt']);
      expect(parseContentType('nothing'), isNull);
    });

    test('openTerminal starts a terminal in the folder', () async {
      final FakeRunner r = runner();
      await FileActions(runner: r, pathEnv: '/usr/bin').openTerminal('/home/ana/src');
      expect(r.detached.single.executable, '/usr/bin/foot');
      expect(r.detached.single.arguments, isEmpty);
      expect(r.detached.single.workingDirectory, '/home/ana/src');
    });

    test('kindOf', () {
      expect(kindOf(file('dir', dir: true)), FileKind.folder);
      expect(kindOf(file('photo.JPG')), FileKind.image);
      expect(kindOf(file('main.dart')), FileKind.code);
      expect(kindOf(file('run', mode: 493)), FileKind.executable);
      expect(kindOf(file('blob')), FileKind.other);
    });
  });
}
