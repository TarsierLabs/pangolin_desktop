import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pangolin/core/process/process_starter.dart';
import 'package:pangolin/core/software/flatpak.dart';

import '../fakes/fake_runner.dart';

/// A process the test drives: [emit] lines, then [exit].
class FakeProcess implements RunningProcess {
  final StreamController<String> _lines = StreamController<String>();
  final Completer<int> _exit = Completer<int>();
  bool terminated = false;

  void emit(String line) => _lines.add(line);

  Future<void> exit(int code) async {
    await _lines.close();
    if (!_exit.isCompleted) _exit.complete(code);
  }

  @override
  Stream<String> get lines => _lines.stream;

  @override
  Future<int> get exitCode => _exit.future;

  @override
  void terminate() {
    terminated = true;
    unawaited(exit(143));
  }
}

/// Records started commands; [onStart] scripts each process.
class FakeStarter implements ProcessStarter {
  final List<List<String>> started = [];
  void Function(List<String> args, FakeProcess p) onStart = (_, p) => unawaited(p.exit(0));

  @override
  Future<RunningProcess> start(String executable, List<String> arguments, {Map<String, String>? environment}) async {
    started.add([executable, ...arguments]);
    final FakeProcess p = FakeProcess();
    scheduleMicrotask(() => onStart(arguments, p));
    return p;
  }
}

FlatpakClient client(FakeRunner runner, FakeStarter starter) =>
    FlatpakClient(runner: runner, starter: starter, pathEnv: '/usr/bin');

void main() {
  test('ids and remote names are validated', () {
    expect(isValidFlatpakId('org.gnome.Calculator'), isTrue);
    expect(isValidFlatpakId('com.valvesoftware.Steam'), isTrue);
    expect(isValidFlatpakId('io.github.some_one.App-2'), isTrue);
    expect(isValidFlatpakId('nodots'), isFalse);
    expect(isValidFlatpakId('--user'), isFalse);
    expect(isValidFlatpakId('org.x;rm -rf'), isFalse);
    expect(isValidFlatpakId('org..x'), isFalse);
    expect(isValidRemoteName('flathub'), isTrue);
    expect(isValidRemoteName('flathub-beta'), isTrue);
    expect(isValidRemoteName('-x'), isFalse);
    expect(isValidRemoteName('a b'), isFalse);
  });

  test('progress percent is the last NN% of a line', () {
    expect(parseFlatpakPercent('Installing 1/2… ████▌ 42%  1.2 MB/s'), 42);
    expect(parseFlatpakPercent('Downloading 10% then 100%'), 100);
    expect(parseFlatpakPercent('No percent'), isNull);
    expect(parseFlatpakPercent('999%'), isNull);
  });

  test('columns: rows padded, lines without tabs skipped', () {
    expect(parseColumns('a\tb\nNo matches found\n\nc\n', 3), [
      ['a', 'b', ''],
    ]);
  });

  test('not installed: available is false and calls explain', () async {
    final FlatpakClient c = client(FakeRunner(executables: const {}), FakeStarter());
    expect(c.available, isFalse);
    await expectLater(c.installed(), throwsA(isA<FlatpakException>()));
  });

  test('search uses -- before the query and drops invalid ids', () async {
    final FakeRunner r = FakeRunner(
      executables: const {'/usr/bin/flatpak'},
      respond: (args) => ProcessResult(
        1,
        0,
        'org.gimp.GIMP\tGIMP\tImage editor\t2.10.38\tflathub\n'
            'bad id\tX\t\t\tflathub\n',
        '',
      ),
    );
    final List<FlatpakApp> found = await client(r, FakeStarter()).search(' --gimp ');
    expect(r.calls.single, [
      '/usr/bin/flatpak',
      'search',
      '--columns=application,name,description,version,remotes',
      '--',
      '--gimp',
    ]);
    expect(found.single.id, 'org.gimp.GIMP');
    expect(found.single.origin, 'flathub');
    expect(found.single.installed, isFalse);
  });

  test('installed apps carry their installation; remotes theirs', () async {
    final FakeRunner r = FakeRunner(
      executables: const {'/usr/bin/flatpak'},
      respond: (args) => switch (args.first) {
        'list' => ProcessResult(1, 0, 'org.gimp.GIMP\tGIMP\t2.10\tflathub\tsystem\norg.x.Y\tY\t1\tflathub\tuser\n', ''),
        'remotes' => ProcessResult(1, 0, 'flathub\tsystem\nflathub\tuser\n', ''),
        'remote-ls' => ProcessResult(1, 0, 'org.x.Y\n', ''),
        _ => ProcessResult(1, 1, '', 'error: nope'),
      },
    );
    final FlatpakClient c = client(r, FakeStarter());
    final List<FlatpakApp> apps = await c.installed();
    expect(apps.map((a) => a.installation), [FlatpakInstallation.system, FlatpakInstallation.user]);
    expect((await c.remotes()).map((x) => x.installation), [FlatpakInstallation.system, FlatpakInstallation.user]);
    expect(await c.updatable(), {'org.x.Y'});
  });

  test('a failing command reports the last line of stderr', () async {
    final FakeRunner r = FakeRunner(
      executables: const {'/usr/bin/flatpak'},
      respond: (_) => ProcessResult(1, 1, '', 'warning\nerror: Unable to connect'),
    );
    await expectLater(
      client(r, FakeStarter()).remotes(),
      throwsA(isA<FlatpakException>().having((e) => e.message, 'message', 'error: Unable to connect')),
    );
  });

  test('install: argv, non-interactive, progress, refuses bad input before running', () async {
    final FakeStarter s = FakeStarter()
      ..onStart = (_, p) {
        p
          ..emit('Installing… 10%')
          ..emit('Installing… 90%');
        unawaited(p.exit(0));
      };
    final FlatpakClient c = client(FakeRunner(executables: const {'/usr/bin/flatpak'}), s);
    final List<int?> seen = [];
    await c.install('flathub', 'org.gimp.GIMP', progress: (pct, _) => seen.add(pct));
    expect(s.started.single,
        ['/usr/bin/flatpak', 'install', '--user', '--noninteractive', '-y', 'flathub', 'org.gimp.GIMP']);
    expect(seen, [10, 90]);

    expect(() => c.install('flathub', '--system'), throwsArgumentError);
    expect(() => c.install('-x', 'org.gimp.GIMP'), throwsArgumentError);
    expect(s.started, hasLength(1));
  });

  test('uninstall and update target the installation', () async {
    final FakeStarter s = FakeStarter();
    final FlatpakClient c = client(FakeRunner(executables: const {'/usr/bin/flatpak'}), s);
    await c.uninstall('org.gimp.GIMP', installation: FlatpakInstallation.system);
    await c.updateAll(installation: FlatpakInstallation.user);
    expect(s.started, [
      ['/usr/bin/flatpak', 'uninstall', '--system', '--noninteractive', '-y', 'org.gimp.GIMP'],
      ['/usr/bin/flatpak', 'update', '--user', '--noninteractive', '-y'],
    ]);
  });

  test('a failed install reports its last output line', () async {
    final FakeStarter s = FakeStarter()
      ..onStart = (_, p) {
        p.emit('error: No remote refs found for ‘org.x.Y’');
        unawaited(p.exit(1));
      };
    await expectLater(
      client(FakeRunner(executables: const {'/usr/bin/flatpak'}), s).install('flathub', 'org.x.Y'),
      throwsA(isA<FlatpakException>().having((e) => e.message, 'message', contains('No remote refs'))),
    );
  });

  test('cancel terminates the process', () async {
    late FakeProcess running;
    final FakeStarter s = FakeStarter()..onStart = (_, p) => running = p;
    final FlatpakCancelToken token = FlatpakCancelToken();
    final Future<void> job = client(FakeRunner(executables: const {'/usr/bin/flatpak'}), s)
        .install('flathub', 'org.gimp.GIMP', cancel: token);
    await Future<void>.delayed(Duration.zero);
    token.cancel();
    await expectLater(job, throwsA(isA<FlatpakCancelled>()));
    expect(running.terminated, isTrue);
  });

  test('addFlathub adds the user remote and fetches its catalogue', () async {
    final FakeRunner r =
        FakeRunner(executables: const {'/usr/bin/flatpak'}, respond: (_) => ProcessResult(1, 0, '', ''));
    await client(r, FakeStarter()).addFlathub();
    expect(r.calls, [
      ['/usr/bin/flatpak', 'remote-add', '--user', '--if-not-exists', 'flathub', flathubRepo],
      ['/usr/bin/flatpak', 'update', '--user', '--appstream', '--noninteractive', 'flathub'],
    ]);
  });

  test('CrLfSplitter splits on \\n, \\r\\n and \\r across chunks', () async {
    final List<String> lines =
        await Stream.fromIterable(['a\r', '\nb 10%\rb 20', '%\nc']).transform(const CrLfSplitter()).toList();
    expect(lines, ['a', 'b 10%', 'b 20%', 'c']);
  });
}
