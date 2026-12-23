import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pangolin/core/files/places.dart';
import 'package:pangolin/files/files_app.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory tmp;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('tarsier_view_');
    await File(p.join(tmp.path, 'notes.txt')).writeAsString('hello');
    await File(p.join(tmp.path, 'photo.png')).writeAsString('');
    await Directory(p.join(tmp.path, 'Projects')).create();
    await File(p.join(tmp.path, 'Projects', 'inner.md')).writeAsString('');
  });
  tearDown(() => tmp.delete(recursive: true));

  /// File system work runs outside the fake clock; then the frame settles.
  Future<void> settle(WidgetTester tester) async {
    // Each await on real IO resumes in the test zone only when pumped.
    for (int i = 0; i < 30; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump();
    }
    await tester.pumpAndSettle();
  }

  Future<void> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      FilesApp(
        backend: FilesBackend(
          home: tmp.path,
          watchFolders: false,
          places: () async => [Place('Home', tmp.path, 'home')],
        ),
        initialFolder: tmp.path,
      ),
    );
    await settle(tester);
  }

  testWidgets('lists the folder, opens a subfolder and goes back', (tester) async {
    await open(tester);
    expect(find.text('notes.txt'), findsOneWidget);
    expect(find.text('photo.png'), findsOneWidget);
    expect(find.text('Projects'), findsOneWidget);
    expect(find.text('3 items'), findsOneWidget);

    await tester.tap(find.text('notes.txt'));
    await tester.pumpAndSettle();
    expect(find.textContaining('"notes.txt" selected'), findsOneWidget);

    // Double-click a folder to open it.
    await tester.tap(find.text('Projects'));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(find.text('Projects'));
    await settle(tester);
    expect(find.text('inner.md'), findsOneWidget);
    expect(find.text('notes.txt'), findsNothing);

    await tester.tap(find.byTooltip('Back (Alt+Left)'));
    await settle(tester);
    expect(find.text('notes.txt'), findsOneWidget);
  });

  testWidgets('filter narrows the listing', (tester) async {
    await open(tester);
    await tester.enterText(find.byKey(const ValueKey('filter')), 'pho');
    await tester.pumpAndSettle();
    expect(find.text('photo.png'), findsOneWidget);
    expect(find.text('notes.txt'), findsNothing);
  });

  testWidgets('Ctrl+Shift+N creates a folder after validating the name', (tester) async {
    await open(tester);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await settle(tester);
    expect(find.text('New Folder'), findsWidgets);

    await tester.enterText(find.byKey(const ValueKey('name')), 'a/b');
    await tester.tap(find.text('Create'));
    await tester.pumpAndSettle();
    expect(find.text('Names cannot contain "/".'), findsOneWidget);

    await tester.enterText(find.byKey(const ValueKey('name')), 'Fresh');
    await tester.tap(find.text('Create'));
    await settle(tester);
    expect(Directory(p.join(tmp.path, 'Fresh')).existsSync(), isTrue);
    expect(find.text('Fresh'), findsOneWidget);
  });

  testWidgets('permanent delete asks first', (tester) async {
    await open(tester);
    await tester.tap(find.text('notes.txt'));
    await tester.pumpAndSettle();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pumpAndSettle();
    expect(find.text('Delete "notes.txt" permanently?'), findsOneWidget);

    await tester.tap(find.text('Cancel'));
    await settle(tester);
    expect(File(p.join(tmp.path, 'notes.txt')).existsSync(), isTrue);
  });

  testWidgets('an unreadable folder shows why', (tester) async {
    await tester.pumpWidget(
      FilesApp(
        backend: FilesBackend(home: tmp.path, watchFolders: false),
        initialFolder: p.join(tmp.path, 'missing'),
      ),
    );
    await settle(tester);
    expect(find.textContaining('Cannot show this folder'), findsOneWidget);
  });
}
