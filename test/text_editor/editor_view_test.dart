import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pangolin/services/app_window.dart';
import 'package:pangolin/text_editor/text_editor_app.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory tmp;
  late List<MethodCall> windowCalls;
  const MethodChannel channel = MethodChannel('test/editor-window');

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('tarsier_editor_view_');
    await File(p.join(tmp.path, 'a.txt')).writeAsString('alpha beta\nalpha\n');
    await File(p.join(tmp.path, 'b.txt')).writeAsString('second');
    windowCalls = [];
  });
  tearDown(() => tmp.delete(recursive: true));

  String at(String name) => p.join(tmp.path, name);

  /// Real file IO resumes in the test zone only when pumped.
  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 30; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump();
    }
    await tester.pumpAndSettle();
  }

  Future<void> start(WidgetTester tester, List<String> files) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      windowCalls.add(call);
      return null;
    });
    await tester.pumpWidget(
      TextEditorApp(
        backend: TextEditorBackend(home: tmp.path, window: AppWindow(channel: channel)),
        files: files,
      ),
    );
    await settle(tester);
  }

  Future<void> keys(WidgetTester tester, LogicalKeyboardKey key, {bool control = false, bool shift = false}) async {
    if (control) await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(key);
    if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    if (control) await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
  }

  /// The editing area: the one text field that fills the window.
  final Finder editorField = find.byWidgetPredicate((w) => w is TextField && w.expands);

  EditableText editor(WidgetTester tester) => tester.widget<EditableText>(
        find.descendant(of: editorField, matching: find.byType(EditableText)),
      );

  testWidgets('opens files as tabs, marks edits, saves with Ctrl+S', (tester) async {
    await start(tester, [at('a.txt'), at('b.txt')]);
    expect(find.text('a.txt'), findsOneWidget);
    expect(find.text('b.txt'), findsOneWidget);
    expect(editor(tester).controller.text, 'second'); // the last one is active

    await tester.enterText(editorField, 'second, edited');
    await tester.pump();
    expect(find.text('• b.txt'), findsOneWidget);
    expect(windowCalls.any((c) => c.method == 'setCloseGuard' && c.arguments == true), isTrue);

    await keys(tester, LogicalKeyboardKey.keyS, control: true);
    await settle(tester);
    expect(File(at('b.txt')).readAsStringSync(), 'second, edited');
    expect(find.text('b.txt'), findsOneWidget);
    expect(windowCalls.last.method == 'setCloseGuard' ? windowCalls.last.arguments : false, isFalse);
  });

  testWidgets('find counts matches; Replace All replaces them', (tester) async {
    await start(tester, [at('a.txt')]);
    await keys(tester, LogicalKeyboardKey.keyH, control: true);
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('find')), 'alpha');
    await tester.pumpAndSettle();
    expect(find.text('2 matches'), findsOneWidget);

    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.text('1 of 2'), findsOneWidget);

    await tester.enterText(find.byKey(const ValueKey('replace')), 'omega');
    await tester.tap(find.text('Replace All'));
    await tester.pumpAndSettle();
    expect(editor(tester).controller.text, 'omega beta\nomega\n');
    expect(find.text('No matches'), findsOneWidget);
    expect(find.text('• a.txt'), findsOneWidget);
  });

  testWidgets('closing an edited tab asks first', (tester) async {
    await start(tester, [at('a.txt')]);
    await tester.enterText(editorField, 'changed');
    await tester.pump();
    await keys(tester, LogicalKeyboardKey.keyW, control: true);
    await tester.pumpAndSettle();
    expect(find.text('Save changes to "a.txt" before closing?'), findsOneWidget);

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('• a.txt'), findsOneWidget);

    await keys(tester, LogicalKeyboardKey.keyW, control: true);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Close Without Saving'));
    await tester.pumpAndSettle();
    expect(find.text('Untitled 1'), findsOneWidget); // the window keeps a tab
    expect(File(at('a.txt')).readAsStringSync(), 'alpha beta\nalpha\n');
  });

  testWidgets('closing the window with unsaved changes asks, then closes', (tester) async {
    await start(tester, [at('a.txt')]);
    await tester.enterText(editorField, 'changed');
    await tester.pump();
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(const MethodCall('closeRequested')),
      (_) {},
    );
    await tester.pumpAndSettle();
    expect(find.text('Save changes to "a.txt" before closing?'), findsOneWidget);
    await tester.tap(find.text('Close Without Saving'));
    await tester.pumpAndSettle();
    expect(windowCalls.last.method, 'close');
  });

  testWidgets('saving a new document asks for a name', (tester) async {
    await start(tester, const []);
    expect(find.text('Untitled 1'), findsOneWidget);
    await tester.enterText(editorField, 'fresh text');
    await keys(tester, LogicalKeyboardKey.keyS, control: true);
    await settle(tester);
    expect(find.text('Save As'), findsOneWidget);
    expect(find.byKey(const ValueKey('chooser:a.txt')), findsOneWidget); // lists the home folder

    await tester.enterText(find.byKey(const ValueKey('chooser-name')), 'notes.txt');
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await settle(tester);
    expect(File(at('notes.txt')).readAsStringSync(), 'fresh text');
    expect(find.text('notes.txt'), findsOneWidget);
  });

  testWidgets('Save As over an existing file asks to replace it', (tester) async {
    await start(tester, const []);
    await tester.enterText(editorField, 'new');
    await keys(tester, LogicalKeyboardKey.keyS, control: true);
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('chooser:b.txt')));
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await settle(tester);
    expect(find.text('Replace "b.txt"?'), findsOneWidget);
    await tester.tap(find.text('Cancel').last);
    await settle(tester);
    expect(File(at('b.txt')).readAsStringSync(), 'second');
  });

  testWidgets('Tab inserts a tab character', (tester) async {
    await start(tester, const []);
    await tester.tap(editorField);
    await tester.pump();
    await keys(tester, LogicalKeyboardKey.tab);
    expect(editor(tester).controller.text, '\t');
  });

  testWidgets('binary files are refused with a message', (tester) async {
    File(at('bin')).writeAsBytesSync([0x7F, 0x45, 0, 1, 2]);
    await start(tester, [at('bin')]);
    expect(find.textContaining('binary file'), findsOneWidget);
    expect(find.text('Untitled 1'), findsOneWidget);
  });

  testWidgets('go to line moves the cursor', (tester) async {
    await start(tester, [at('a.txt')]);
    await keys(tester, LogicalKeyboardKey.keyG, control: true);
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('line')), '9');
    await tester.tap(find.text('Go'));
    await tester.pumpAndSettle();
    expect(find.text('Enter a line from 1 to 3.'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('line')), '2');
    await tester.tap(find.text('Go'));
    await tester.pumpAndSettle();
    expect(find.text('Ln 2, Col 1'), findsOneWidget);
  });
}
