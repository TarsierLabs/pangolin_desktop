import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pangolin/core/desktop/desktop_items.dart';
import 'package:pangolin/core/files/file_actions.dart';
import 'package:pangolin/core/files/file_ops.dart';
import 'package:pangolin/desktop/desktop_app.dart';

import '../fakes/fake_runner.dart';

FileEntry entry(String name, {bool dir = false, int mode = 0x1a4}) => FileEntry(
      path: '/home/u/Desktop/$name',
      name: name,
      type: dir ? FileSystemEntityType.directory : FileSystemEntityType.file,
      targetType: dir ? FileSystemEntityType.directory : FileSystemEntityType.file,
      size: 1,
      modified: DateTime(2026),
      mode: mode,
    );

const String launcherText = '[Desktop Entry]\nType=Application\nName=Firefox\nIcon=firefox-esr\nExec=firefox-esr %u\n';

void main() {
  group('desktop items', () {
    test('desktop folder from user-dirs, else ~/Desktop', () {
      expect(desktopDirectory('/home/u', 'XDG_DESKTOP_DIR="\$HOME/Schreibtisch"\n'), '/home/u/Schreibtisch');
      expect(desktopDirectory('/home/u', null), '/home/u/Desktop');
    });

    test('themed icons by kind', () {
      expect(themedIconFor(entry('Projects', dir: true)), 'folder');
      expect(themedIconFor(entry('a.png')), 'image-x-generic');
      expect(themedIconFor(entry('report.pdf')), 'application-pdf');
      expect(themedIconFor(entry('notes')), 'text-x-generic');
    });

    test('only executable .desktop files are launchers', () async {
      Future<String?> read(String _) async => launcherText;
      final DesktopItem trusted = await desktopItemFor(entry('firefox.desktop', mode: 0x1ed), read);
      expect(trusted.launcher, isTrue);
      expect(trusted.label, 'Firefox');
      expect(trusted.icon, 'firefox-esr');

      final DesktopItem untrusted = await desktopItemFor(entry('firefox.desktop'), read);
      expect(untrusted.launcher, isFalse);
      expect(untrusted.label, 'firefox.desktop');

      final DesktopItem broken = await desktopItemFor(entry('x.desktop', mode: 0x1ed), (_) async => 'garbage');
      expect(broken.launcher, isFalse);
    });

    test('arrangement: saved cells first, then down each column', () {
      expect(arrangeIcons(['a', 'b', 'c', 'd'], {}, 2, 3),
          {'a': const GridCell(0, 0), 'b': const GridCell(0, 1), 'c': const GridCell(0, 2), 'd': const GridCell(1, 0)});
      expect(
        arrangeIcons(
            ['a', 'b', 'c'], {'c': const GridCell(0, 0), 'b': const GridCell(9, 9), 'a': const GridCell(0, 0)}, 2, 2),
        {'a': const GridCell(0, 0), 'b': const GridCell(0, 1), 'c': const GridCell(1, 0)},
        reason: 'name order decides a shared cell; off-grid cells are re-placed',
      );
      expect(arrangeIcons(['a', 'b', 'c'], {}, 1, 2).keys, ['a', 'b'], reason: 'what does not fit is left out');
      expect(arrangeIcons(['a'], {}, 0, 5), isEmpty);
    });

    test('layout text round trip; junk ignored', () {
      final Map<String, GridCell> layout = {'My File.txt': const GridCell(2, 3), 'bad\tname': const GridCell(0, 0)};
      final String text = formatLayout(layout);
      expect(parseLayout(text), {'My File.txt': const GridCell(2, 3)});
      expect(parseLayout('x\t1\ta\n-1\t0\tb\n1\t2\n1\t2\t\n'), isEmpty);
    });

    test('store and folder loading on disk', () async {
      final Directory tmp = await Directory.systemTemp.createTemp('desktop');
      addTearDown(() => tmp.delete(recursive: true));
      final DesktopLayoutStore store = DesktopLayoutStore('${tmp.path}/state');
      expect(await store.load(), isEmpty);
      await store.save({'a': const GridCell(1, 1)});
      expect(await store.load(), {'a': const GridCell(1, 1)});

      final Directory desk = await Directory('${tmp.path}/Desktop').create();
      await File('${desk.path}/b.txt').writeAsString('x');
      await File('${desk.path}/.hidden').writeAsString('x');
      await Directory('${desk.path}/Zeta').create();
      final List<DesktopItem> items = await loadDesktopItems(desk.path, (_) async => null);
      expect(items.map((i) => i.name), ['Zeta', 'b.txt']);
      expect(await loadDesktopItems('${tmp.path}/missing', (_) async => null), isEmpty);
    });
  });

  group('DesktopView', () {
    // Real file I/O: let each step finish, then run its continuation.
    Future<void> settle(WidgetTester tester) async {
      for (int i = 0; i < 20; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump();
      }
    }

    late Directory tmp;
    late FakeRunner runner;

    Future<void> pump(WidgetTester tester) async {
      await tester.runAsync(() async {
        tmp = await Directory.systemTemp.createTemp('desktopview');
        await Directory('${tmp.path}/Projects').create();
        await File('${tmp.path}/notes.txt').writeAsString('x');
      });
      addTearDown(() => tester.runAsync(() => tmp.delete(recursive: true)));
      runner = FakeRunner(executables: {'/usr/bin/gio'}, respond: (_) => ProcessResult(1, 0, '', ''));
      tester.view.physicalSize = const Size(800, 600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        home: DesktopView(
          backend: DesktopBackend(
            home: '/home/u',
            desktopDir: tmp.path,
            read: (_) async => null,
            actions: FileActions(runner: runner, pathEnv: '/usr/bin'),
            runner: runner,
            pathEnv: '/usr/bin',
            watch: false,
          ),
          iconBuilder: (_, size) => SizedBox.square(dimension: size),
        ),
      ));
      await settle(tester);
    }

    testWidgets('shows the folder, selects, opens and trashes', (tester) async {
      await pump(tester);
      expect(find.text('Projects'), findsOneWidget);
      expect(find.text('notes.txt'), findsOneWidget);
      // Folders first: Projects above notes.txt in the first column.
      expect(tester.getTopLeft(find.text('Projects')).dy, lessThan(tester.getTopLeft(find.text('notes.txt')).dy));

      await tester.tap(find.text('notes.txt'));
      await tester.pump(const Duration(milliseconds: 400));
      // FileActions accepts only POSIX absolute paths; a Windows temp dir is not one.
      if (Platform.isWindows) return;
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(runner.calls.last, ['/usr/bin/gio', 'open', '--', '${tmp.path}/notes.txt']);

      await tester.sendKeyEvent(LogicalKeyboardKey.delete);
      await settle(tester);
      expect(runner.calls.last, ['/usr/bin/gio', 'trash', '--', '${tmp.path}/notes.txt']);
    });

    testWidgets('menus for an icon and for the desktop', (tester) async {
      await pump(tester);
      await tester.tap(find.text('Projects'), buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      expect(find.text('Open'), findsOneWidget);
      expect(find.text('Rename…'), findsOneWidget);
      expect(find.text('Move to Trash'), findsOneWidget);
      await tester.tap(find.text('Rename…'));
      await tester.pumpAndSettle();
      expect(find.text('Rename'), findsWidgets);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      await tester.tapAt(const Offset(700, 500), buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      expect(find.text('New Folder…'), findsOneWidget);
      expect(find.text('Open Terminal Here'), findsOneWidget);
      expect(find.text('Arrange Icons by Name'), findsOneWidget);
      expect(find.text('Display Settings'), findsOneWidget);
      expect(find.text('Change Wallpaper…'), findsNothing, reason: 'no shell connection in the test');
    });

    testWidgets('dragging an icon moves it to another cell', (tester) async {
      await pump(tester);
      final Offset before = tester.getTopLeft(find.text('notes.txt'));
      await tester.drag(find.text('notes.txt'), const Offset(DesktopView.cellWidth * 3, 0));
      await tester.pump();
      final Offset after = tester.getTopLeft(find.text('notes.txt'));
      expect(after.dx - before.dx, closeTo(DesktopView.cellWidth * 3, 1));
      expect(after.dy, closeTo(before.dy, 1));
      await tester.pump(const Duration(seconds: 1)); // Let the double-tap timer expire.
    });
  });
}
