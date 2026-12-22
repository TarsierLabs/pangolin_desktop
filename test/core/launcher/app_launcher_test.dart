import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:pangolin/core/launcher/app_launcher.dart';
import 'package:pangolin/core/process/process_runner.dart';

/// Records calls; "installs" only the executables it is given.
class FakeRunner implements ProcessRunner {
  final Set<String> executables;
  final String systemState;
  final List<List<String>> runs = [];
  final List<(List<String>, String?)> detached = [];

  FakeRunner(this.executables, {this.systemState = 'running'});

  @override
  bool isExecutable(String path) => executables.contains(path);

  @override
  Future<ProcessResult> run(
    String executable,
    List<String> arguments, {
    String? workingDirectory,
  }) async {
    runs.add([executable, ...arguments]);
    return ProcessResult(1, 0, '$systemState\n', '');
  }

  @override
  Future<int> startDetached(
    String executable,
    List<String> arguments, {
    String? workingDirectory,
  }) async {
    detached.add(([executable, ...arguments], workingDirectory));
    return 4242;
  }
}

const env = {'PATH': '/usr/local/bin:/usr/bin:/bin'};

AppLauncher launcherWith(FakeRunner runner) => AppLauncher(
      runner: runner,
      environment: env,
      random: Random(1),
    );

void main() {
  group('findExecutable', () {
    bool exists(String p) => p == '/usr/bin/gedit' || p == '/opt/x/app';

    test('searches PATH in order', () {
      expect(findExecutable('gedit', env['PATH'], exists), '/usr/bin/gedit');
    });

    test('checks names with a slash as-is', () {
      expect(findExecutable('/opt/x/app', env['PATH'], exists), '/opt/x/app');
      expect(findExecutable('/opt/x/nope', env['PATH'], exists), isNull);
    });

    test('returns null when not found or PATH is empty', () {
      expect(findExecutable('missing', env['PATH'], exists), isNull);
      expect(findExecutable('gedit', null, exists), isNull);
      expect(findExecutable('gedit', '::', exists), isNull);
    });
  });

  group('AppLauncher.buildCommand', () {
    test('wraps the resolved program in a systemd user scope', () async {
      final runner = FakeRunner({
        '/usr/bin/gedit',
        '/usr/bin/systemctl',
        '/usr/bin/systemd-run',
      });
      final argv = await launcherWith(runner).buildCommand(
        const LaunchSpec(
          id: 'org.gnome.gedit',
          exec: 'gedit --new-window %U',
          name: 'Text Editor',
        ),
        files: ['/tmp/a.txt'],
      );

      expect(argv.take(5), [
        '/usr/bin/systemd-run',
        '--user',
        '--scope',
        '--quiet',
        '--slice=app.slice',
      ]);
      expect(argv[5], matches(RegExp(r'^--unit=app-tarsier-org\.gnome\.gedit-[0-9a-f]{8}\.scope$')));
      expect(argv[6], '--description=Text Editor');
      expect(argv.sublist(7), [
        '--',
        '/usr/bin/gedit',
        '--new-window',
        'file:///tmp/a.txt',
      ]);
      expect(runner.runs.single, ['/usr/bin/systemctl', '--user', 'is-system-running']);
    });

    test('runs the program directly without a user manager', () async {
      final runner = FakeRunner(
        {'/usr/bin/gedit', '/usr/bin/systemctl', '/usr/bin/systemd-run'},
        systemState: 'offline',
      );
      final argv = await launcherWith(runner).buildCommand(
        const LaunchSpec(id: 'gedit', exec: 'gedit'),
      );
      expect(argv, ['/usr/bin/gedit']);
    });

    test('extra arguments follow the Exec line unexpanded', () async {
      final runner = FakeRunner({'/usr/bin/tarsier-settings'});
      final argv = await launcherWith(runner).buildCommand(
        const LaunchSpec(id: 'io.tarsier.Settings', exec: 'tarsier-settings'),
        arguments: ['--page=updates', '%U'],
      );
      expect(argv, ['/usr/bin/tarsier-settings', '--page=updates', '%U']);
    });

    test('runs the program directly when systemctl is missing', () async {
      final runner = FakeRunner({'/usr/bin/gedit'});
      final argv = await launcherWith(runner).buildCommand(
        const LaunchSpec(id: 'gedit', exec: 'gedit'),
      );
      expect(argv, ['/usr/bin/gedit']);
      expect(runner.runs, isEmpty);
    });

    test('wraps Terminal=true entries in the first available terminal', () async {
      final runner = FakeRunner({'/usr/bin/htop', '/usr/bin/xterm'});
      final argv = await launcherWith(runner).buildCommand(
        const LaunchSpec(id: 'htop', exec: 'htop', terminal: true),
      );
      expect(argv, ['/usr/bin/xterm', '-e', '/usr/bin/htop']);
    });

    test('fails clearly when no terminal is installed', () {
      final runner = FakeRunner({'/usr/bin/htop'});
      expect(
        launcherWith(runner).buildCommand(
          const LaunchSpec(id: 'htop', exec: 'htop', terminal: true),
        ),
        throwsA(isA<LaunchException>()),
      );
    });

    test('fails clearly when the program is not installed', () async {
      final runner = FakeRunner({});
      await expectLater(
        launcherWith(runner).buildCommand(
          const LaunchSpec(id: 'x', exec: 'not-installed', name: 'X'),
        ),
        throwsA(
          isA<LaunchException>().having(
            (e) => e.message,
            'message',
            contains('not-installed'),
          ),
        ),
      );
    });

    test('reports malformed Exec lines as LaunchException', () {
      final runner = FakeRunner({'/usr/bin/app'});
      expect(
        launcherWith(runner).buildCommand(
          const LaunchSpec(id: 'x', exec: 'app "unterminated'),
        ),
        throwsA(isA<LaunchException>()),
      );
    });
  });

  group('AppLauncher.launch', () {
    test('starts detached in the entry working directory', () async {
      final runner = FakeRunner({'/usr/bin/app'});
      final pid = await launcherWith(runner).launch(
        const LaunchSpec(id: 'x', exec: 'app', workingDirectory: '/srv'),
      );
      expect(pid, 4242);
      expect(runner.detached.single.$1, ['/usr/bin/app']);
      expect(runner.detached.single.$2, '/srv');
    });

    test('caches the systemd probe across launches', () async {
      final runner = FakeRunner({'/usr/bin/app', '/usr/bin/systemctl'});
      final launcher = launcherWith(runner);
      await launcher.launch(const LaunchSpec(id: 'x', exec: 'app'));
      await launcher.launch(const LaunchSpec(id: 'x', exec: 'app'));
      expect(runner.runs.length, 1);
    });
  });

  group('scopeUnitName', () {
    test('escapes characters systemd does not allow and drops .desktop', () {
      final name = scopeUnitName('my-app@v2.desktop', Random(1));
      expect(name, matches(RegExp(r'^app-tarsier-my_app_v2-[0-9a-f]{8}\.scope$')));
    });
  });
}
