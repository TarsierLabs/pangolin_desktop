import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pangolin/core/files/file_ops.dart';
import 'package:pangolin/core/files/trash.dart';
import 'package:pangolin/files/browser_controller.dart';
import 'package:pangolin/files/files_app.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory tmp;
  late BrowserController c;
  final List<List<String>> trashed = [];

  String at(String rel) => p.join(tmp.path, rel);

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('tarsier_browser_');
    for (final String f in ['a.txt', 'b.txt', 'c.txt', '.hidden']) {
      await File(at(f)).writeAsString(f);
    }
    await Directory(at('sub')).create();
    await Directory(at(p.join('Trash', 'files'))).create(recursive: true);
    await Directory(at(p.join('Trash', 'info'))).create(recursive: true);
    trashed.clear();
    c = BrowserController(
      initial: tmp.path,
      trash: TrashStore(at('Trash')),
      trashPaths: (paths) async => trashed.add(paths),
      watch: null,
    );
    await c.start();
  });

  tearDown(() async {
    c.dispose();
    await tmp.delete(recursive: true);
  });

  List<String> names() => c.visible.map((e) => e.name).toList();

  test('lists folders first, hides dot files until asked', () async {
    expect(names(), ['sub', 'Trash', 'a.txt', 'b.txt', 'c.txt']);
    c.setShowHidden(true);
    await c.reload();
    expect(names(), contains('.hidden'));
  });

  test('filter and sort', () {
    c.setFilter('B.');
    expect(names(), ['b.txt']);
    c.setFilter('');
    c.setSort(FileSort.name); // same key toggles the direction
    expect(c.ascending, isFalse);
    expect(names().take(2), ['Trash', 'sub']);
  });

  test('history: go, back, forward, up', () async {
    await c.go(at('sub'));
    expect(c.location, at('sub'));
    expect(c.canGoBack, isTrue);
    await c.back();
    expect(c.location, p.normalize(tmp.path));
    expect(c.canGoForward, isTrue);
    await c.forward();
    expect(c.location, at('sub'));
    await c.up();
    expect(c.location, p.normalize(tmp.path));
    expect(c.selected, {at('sub')});
    expect(c.canGoForward, isFalse);
  });

  test('trash is part of the history', () async {
    await c.goTrash();
    expect(c.inTrash, isTrue);
    expect(c.location, isNull);
    await c.back();
    expect(c.inTrash, isFalse);
    await c.forward();
    expect(c.inTrash, isTrue);
  });

  test('a folder that cannot be listed sets error', () async {
    await c.go(at('missing'));
    expect(c.error, isNotNull);
    expect(c.visible, isEmpty);
  });

  test('selection: click, ctrl, shift, all', () {
    c.select(at('a.txt'));
    c.select(at('c.txt'), range: true);
    expect(c.selected, {at('a.txt'), at('b.txt'), at('c.txt')});
    c.select(at('b.txt'), toggle: true);
    expect(c.selected, {at('a.txt'), at('c.txt')});
    c.select(at('sub'));
    expect(c.selected, {at('sub')});
    c.selectAll();
    expect(c.selected.length, 5);
    c.clearSelection();
    expect(c.selected, isEmpty);
  });

  test('copy and paste into another folder', () async {
    c.select(at('a.txt'));
    c.copySelection();
    await c.go(at('sub'));
    expect(c.canPaste, isTrue);
    final List<String> made = await c.paste();
    expect(made, [at(p.join('sub', 'a.txt'))]);
    expect(names(), ['a.txt']);
    expect(c.selected, made.toSet());
    expect(await File(at('a.txt')).exists(), isTrue);
    // A copy stays on the clipboard; pasting again makes "a (2).txt".
    await c.paste();
    expect(names(), ['a (2).txt', 'a.txt']);
    expect(c.job, isNull);
  });

  test('cut and paste moves and clears the clipboard', () async {
    c.select(at('b.txt'));
    c.cutSelection();
    await c.go(at('sub'));
    await c.paste();
    expect(names(), ['b.txt']);
    expect(await File(at('b.txt')).exists(), isFalse);
    expect(c.clipboard, isEmpty);
    expect(c.canPaste, isFalse);
  });

  test('new folder, rename, delete', () async {
    expect(await c.suggestFolderName(), 'New Folder');
    await c.newFolder('New Folder');
    expect(await c.suggestFolderName(), 'New Folder (2)');
    expect(c.selected, {at('New Folder')});
    final FileEntry a = c.visible.firstWhere((e) => e.name == 'a.txt');
    await c.rename(a, 'z.txt');
    expect(names(), isNot(contains('a.txt')));
    expect(c.selected, {at('z.txt')});
    c.select(at('z.txt'));
    await c.deleteSelection();
    expect(names(), isNot(contains('z.txt')));
    expect(await File(at('z.txt')).exists(), isFalse);
  });

  test('move to trash hands the selection to gio', () async {
    c.select(at('a.txt'));
    c.select(at('b.txt'), toggle: true);
    await c.trashSelection();
    expect(trashed.single.toSet(), {at('a.txt'), at('b.txt')});
  });

  test('trash view: restore, delete, empty', () async {
    Future<void> item(String name) async {
      await File(at(p.join('Trash', 'files', name))).writeAsString(name);
      await File(at(p.join('Trash', 'info', '$name.trashinfo')))
          .writeAsString('[Trash Info]\nPath=/nonexistent/$name\nDeletionDate=2026-01-01T00:00:00\n');
    }

    await item('x');
    await item('y');
    await c.goTrash();
    expect(c.trashItems.map((t) => t.trashName).toSet(), {'x', 'y'});
    c.select('x');
    expect(c.selectedTrashItems.single.trashName, 'x');
    await c.deleteTrashSelection();
    expect(c.trashItems.map((t) => t.trashName), ['y']);
    await c.emptyTrash();
    expect(c.trashItems, isEmpty);
  });

  test('initialFolderFor', () {
    expect(initialFolderFor(['--files'], '/home/ana'), '/home/ana');
    expect(initialFolderFor(['--files', 'relative'], '/home/ana'), '/home/ana');
    expect(initialFolderFor(['--files', '/srv/data'], '/home/ana'), '/srv/data');
    expect(initialFolderFor(['--files', 'file:///srv/My%20Data'], '/home/ana'), '/srv/My Data');
  });
}
