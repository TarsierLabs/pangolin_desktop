import 'package:flutter_test/flutter_test.dart';
import 'package:pangolin/core/windows/shell_window.dart';
import 'package:pangolin/core/windows/toplevel_channel.dart';
import 'package:pangolin/core/windows/window_registry.dart';

ShellWindow win(
  String id, {
  String appId = 'app',
  bool activated = false,
  bool minimized = false,
  String title = '',
}) =>
    ShellWindow(
      id: id,
      appId: appId,
      activated: activated,
      minimized: minimized,
      title: title,
    );

void main() {
  group('ShellWindow.fromWire', () {
    test('parses the payload sent by toplevels.cc', () {
      final ShellWindow w = ShellWindow.fromWire(const {
        'id': 7,
        'title': 'Files',
        'appId': 'org.gnome.Nautilus',
        'maximized': true,
        'minimized': false,
        'activated': true,
        'fullscreen': false,
        'parent': 3,
      });
      expect(w.id, '7');
      expect(w.title, 'Files');
      expect(w.appId, 'org.gnome.Nautilus');
      expect(w.maximized, isTrue);
      expect(w.activated, isTrue);
      expect(w.minimized, isFalse);
      expect(w.parent, '3');
    });

    test('reads outputs, deduplicated and sorted', () {
      final ShellWindow w = ShellWindow.fromWire(const {
        'id': 2,
        'outputs': [9, 3, 9, 'x'],
      });
      expect(w.outputs, [3, 9]);
      expect(w, const ShellWindow(id: '2', outputs: [3, 9]));
      expect(w == const ShellWindow(id: '2', outputs: [3]), isFalse);
    });

    test('tolerates missing fields and a null parent', () {
      final ShellWindow w = ShellWindow.fromWire(const {'id': 1, 'parent': null});
      expect(w, const ShellWindow(id: '1'));
      expect(w.label, '');
    });

    test('rejects payloads without an integer id', () {
      expect(() => ShellWindow.fromWire(null), throwsFormatException);
      expect(() => ShellWindow.fromWire(const {'id': '1'}), throwsFormatException);
    });

    test('label falls back to the app id', () {
      expect(win('1', appId: 'foot').label, 'foot');
      expect(win('1', appId: 'foot', title: 'Terminal').label, 'Terminal');
    });
  });

  group('WindowRegistry', () {
    test('keeps opening order and focus order', () {
      final WindowRegistry r = WindowRegistry();
      expect(r.apply(ToplevelChanged(win('1', activated: true))), isTrue);
      r.apply(ToplevelChanged(win('2')));
      r.apply(ToplevelChanged(win('3')));
      expect(r.windows.map((w) => w.id), ['1', '2', '3']);
      expect(r.byFocus.map((w) => w.id), ['1', '2', '3']);

      // 3 gets focus.
      r.apply(ToplevelChanged(win('1')));
      r.apply(ToplevelChanged(win('3', activated: true)));
      expect(r.byFocus.map((w) => w.id), ['3', '1', '2']);
      expect(r.active?.id, '3');
      expect(r.windows.map((w) => w.id), ['1', '2', '3']);
    });

    test('ignores repeated identical state', () {
      final WindowRegistry r = WindowRegistry();
      r.apply(ToplevelChanged(win('1', title: 'a')));
      expect(r.apply(ToplevelChanged(win('1', title: 'a'))), isFalse);
      expect(r.apply(ToplevelChanged(win('1', title: 'b'))), isTrue);
      expect(r['1']?.title, 'b');
    });

    test('a title change does not reorder focus', () {
      final WindowRegistry r = WindowRegistry();
      r.apply(ToplevelChanged(win('1', activated: true)));
      r.apply(ToplevelChanged(win('2', activated: true)));
      r.apply(ToplevelChanged(win('1')));
      expect(r.byFocus.map((w) => w.id), ['2', '1']);
      r.apply(ToplevelChanged(win('2', activated: true, title: 'new')));
      expect(r.byFocus.map((w) => w.id), ['2', '1']);
    });

    test('closed and finished remove windows', () {
      final WindowRegistry r = WindowRegistry();
      r.apply(ToplevelChanged(win('1')));
      r.apply(ToplevelChanged(win('2')));
      expect(r.apply(const ToplevelClosed('1')), isTrue);
      expect(r.apply(const ToplevelClosed('1')), isFalse);
      expect(r.windows.map((w) => w.id), ['2']);
      expect(r.byFocus.map((w) => w.id), ['2']);
      expect(r.apply(const ToplevelsFinished()), isTrue);
      expect(r.isEmpty, isTrue);
    });

    test('sync replaces the content with a snapshot', () {
      final WindowRegistry r = WindowRegistry();
      r.sync([win('a'), win('b')]);
      expect(r.sync([win('a'), win('b')]), isFalse);
      expect(r.sync([win('b'), win('c', activated: true)]), isTrue);
      expect(r.windows.map((w) => w.id), ['b', 'c']);
      expect(r.byFocus.first.id, 'c');
    });
  });
}
