import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pangolin/core/text/text_file.dart';
import 'package:pangolin/services/app_window.dart';
import 'package:pangolin/text_editor/editor_document.dart';
import 'package:pangolin/text_editor/text_editor_app.dart';
import 'package:path/path.dart' as p;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;
  setUp(() async => tmp = await Directory.systemTemp.createTemp('tarsier_editor_'));
  tearDown(() => tmp.delete(recursive: true));
  String at(String name) => p.join(tmp.path, name);

  test('dirty tracks edits against the saved text, and format changes', () async {
    await File(at('a.txt')).writeAsString('one\r\ntwo\r\n');
    final EditorDocument d = await EditorDocument.open(at('a.txt'));
    expect(d.controller.text, 'one\ntwo\n');
    expect(d.lineEnding, LineEnding.crlf);
    expect(d.dirty, isFalse);
    d.controller.text = 'one\ntwo\nthree\n';
    expect(d.dirty, isTrue);
    d.controller.text = 'one\ntwo\n';
    expect(d.dirty, isFalse);
    d.setLineEnding(LineEnding.lf);
    expect(d.dirty, isTrue);
    await d.save();
    expect(d.dirty, isFalse);
    expect(await File(at('a.txt')).readAsString(), 'one\ntwo\n');
  });

  test('save keeps the line ending and encoding of the file', () async {
    await File(at('w.txt')).writeAsBytes([0xEF, 0xBB, 0xBF, ...'x\r\n'.codeUnits]);
    final EditorDocument d = await EditorDocument.open(at('w.txt'));
    d.controller.text = 'x\ny\n';
    await d.save();
    expect(await File(at('w.txt')).readAsBytes(), [0xEF, 0xBB, 0xBF, ...'x\r\ny\r\n'.codeUnits]);
  });

  test('save detects changes by another program; overwrite wins', () async {
    await File(at('c.txt')).writeAsString('start');
    final EditorDocument d = await EditorDocument.open(at('c.txt'));
    await File(at('c.txt')).writeAsString('changed elsewhere');
    expect(await d.changedOnDisk(), isTrue);
    d.controller.text = 'mine';
    await expectLater(d.save(), throwsA(isA<FileChangedException>()));
    await d.save(overwrite: true);
    expect(await File(at('c.txt')).readAsString(), 'mine');
    expect(await d.changedOnDisk(), isFalse);
  });

  test('untitled documents save as a new file; reload drops edits', () async {
    final EditorDocument d = EditorDocument.untitled(3);
    expect(d.title, 'Untitled 3');
    expect(d.pristine, isTrue);
    d.controller.text = 'draft';
    await d.save(to: at('draft.txt'));
    expect(d.title, 'draft.txt');
    expect(d.path, at('draft.txt'));
    d.controller.text = 'draft, edited';
    await d.reload();
    expect(d.controller.text, 'draft');
    expect(d.dirty, isFalse);
  });

  test('workspace: open, switch to an open file, close, pristine tab replaced', () async {
    await File(at('a.txt')).writeAsString('a');
    await File(at('b.txt')).writeAsString('b');
    final EditorWorkspace ws = EditorWorkspace();
    ws.newDocument();
    await ws.open(at('a.txt'));
    expect(ws.documents.map((d) => d.title), ['a.txt']); // the empty tab gave way
    await ws.open(at('b.txt'));
    await ws.open(at('a.txt'));
    expect(ws.documents.length, 2);
    expect(ws.active!.title, 'a.txt');
    ws.active!.controller.text = 'changed';
    expect(ws.anyDirty, isTrue);
    expect(ws.dirtyDocuments.single.title, 'a.txt');
    ws.close(ws.active!);
    expect(ws.documents.single.title, 'b.txt');
    expect(ws.anyDirty, isFalse);
    ws.dispose();
  });

  test('filesFromArgs', () {
    expect(
      filesFromArgs(['--text-editor', 'notes.txt', '/etc/hosts', 'file:///tmp/My%20File', 'https://x', '/etc/hosts'],
          '/home/ana'),
      ['/home/ana/notes.txt', '/etc/hosts', '/tmp/My File'],
    );
  });

  test('AppWindow sends title and guard once, and reports close requests', () async {
    const MethodChannel channel = MethodChannel('test/window');
    final List<MethodCall> calls = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
    final AppWindow w = AppWindow(channel: channel);
    await w.setTitle('a');
    await w.setTitle('a');
    await w.setCloseGuard(true);
    await w.setCloseGuard(true);
    await w.close();
    expect(calls.map((c) => '${c.method}:${c.arguments}'), ['setTitle:a', 'setCloseGuard:true', 'close:null']);

    int requested = 0;
    w.onCloseRequested = () => requested++;
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(const MethodCall('closeRequested')),
      (_) {},
    );
    expect(requested, 1);
    w.dispose();
  });

  test('AppWindow without a native side does nothing', () async {
    final AppWindow w = AppWindow(channel: const MethodChannel('test/missing'));
    await w.setTitle('x');
    await w.close();
  });
}
