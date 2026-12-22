import 'package:flutter_test/flutter_test.dart';
import 'package:pangolin/core/windows/app_matching.dart';
import 'package:pangolin/core/windows/shell_window.dart';
import 'package:xdg_desktop/xdg_desktop.dart';

DesktopEntry app(String id, {String? exec, String? wmClass}) => DesktopEntry(
      id: id,
      type: DesktopEntryType.application,
      name: LocalizedString(id),
      exec: exec,
      startupWmClass: wmClass,
    );

void main() {
  group('matchDesktopEntry', () {
    final List<DesktopEntry> apps = [
      app('org.gnome.Nautilus', exec: 'nautilus --new-window'),
      app('firefox', exec: '/usr/lib/firefox/firefox %u'),
      app('code', exec: '/usr/share/code/code --unity-launch %F',
          wmClass: 'Code'),
      app('foot', exec: 'foot'),
      app('envapp', exec: 'env GDK_BACKEND=x11 something'),
      app('org.example.Tool', exec: 'example-tool'),
    ];

    String? match(String appId) => matchDesktopEntry(appId, apps)?.id;

    test('exact desktop-file id', () {
      expect(match('org.gnome.Nautilus'), 'org.gnome.Nautilus');
      expect(match('firefox'), 'firefox');
    });

    test('id ignoring case', () {
      expect(match('Firefox'), 'firefox');
      expect(match('FOOT'), 'foot');
    });

    test('StartupWMClass', () {
      expect(match('Code'), 'code');
    });

    test('last segment of a reverse-DNS id, both ways', () {
      expect(match('nautilus'), 'org.gnome.Nautilus');
      expect(match('tool'), 'org.example.Tool');
      expect(match('com.vendor.foot'), 'foot');
    });

    test('Exec basename', () {
      expect(match('example-tool'), 'org.example.Tool');
    });

    test('does not match wrappers such as env', () {
      expect(match('env'), isNull);
    });

    test('nothing for unknown or empty ids', () {
      expect(match('unknown.App'), isNull);
      expect(match(''), isNull);
      expect(match('  '), isNull);
    });

    test('an earlier stage wins over a later one', () {
      // "foot" is both an id and the Exec of another entry.
      final List<DesktopEntry> list = [
        app('terminal', exec: 'foot'),
        app('foot', exec: 'foot'),
      ];
      expect(matchDesktopEntry('foot', list)?.id, 'foot');
    });
  });

  group('decideTaskbarClick', () {
    ShellWindow w(String id, {bool active = false, bool min = false}) =>
        ShellWindow(id: id, activated: active, minimized: min);

    test('launches when nothing is open', () {
      expect(decideTaskbarClick(const []), const TaskbarClick.launch());
    });

    test('activates the most recent window when not focused', () {
      expect(
        decideTaskbarClick([w('2'), w('1')]),
        const TaskbarClick.activate('2'),
      );
      expect(
        decideTaskbarClick([w('2', min: true)]),
        const TaskbarClick.activate('2'),
      );
    });

    test('minimizes a focused single window', () {
      expect(
        decideTaskbarClick([w('1', active: true)]),
        const TaskbarClick.minimize('1'),
      );
    });

    test('cycles through several windows', () {
      expect(
        decideTaskbarClick([w('3', active: true), w('2'), w('1')]),
        const TaskbarClick.activate('1'),
      );
    });

    test('never cycles to the focused window itself', () {
      expect(
        decideTaskbarClick([w('2'), w('1', active: true)]),
        const TaskbarClick.activate('2'),
      );
    });
  });
}
