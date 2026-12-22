import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pangolin/core/monitor/procfs.dart';
import 'package:pangolin/core/monitor/system_monitor.dart';

import '../fakes/fake_runner.dart';

String stat(int pid, String comm, {String state = 'S', int ppid = 1, int utime = 0, int stime = 0, int start = 100}) {
  // Fields 3..22: state ppid pgrp session tty tpgid flags minflt cminflt
  // majflt cmajflt utime stime cutime cstime priority nice threads
  // itrealvalue starttime, then more.
  final List<Object> rest = [
    state, ppid, 1, 1, 0, -1, 0, 0, 0, 0, 0, utime, stime, 0, 0, 20, 0, 1, 0, start, 1000, 50,
  ];
  return '$pid ($comm) ${rest.join(' ')}\n';
}

void main() {
  group('parsers', () {
    test('/proc/stat: aggregate first, usage from deltas', () {
      final a = parseProcStat('cpu  100 0 100 800 0 0 0 0 0 0\ncpu0 50 0 50 400 0 0 0 0\ncpu1 50 0 50 400 0 0 0 0\nintr 1\n');
      final b = parseProcStat('cpu  200 0 200 1000 0 0 0 0 0 0\ncpu0 150 0 150 400 0 0 0 0\ncpu1 50 0 50 600 0 0 0 0\n');
      expect(a, hasLength(3));
      expect(b.first.usageSince(a.first), closeTo(50, 0.01));
      expect(b[1].usageSince(a[1]), 100);
      expect(b[2].usageSince(a[2]), 0);
      expect(a.first.usageSince(a.first), 0, reason: 'no time passed');
    });

    test('/proc/meminfo uses MemAvailable', () {
      final m = parseMemInfo('MemTotal: 8000 kB\nMemFree: 1000 kB\nMemAvailable: 6000 kB\nSwapTotal: 2000 kB\nSwapFree: 1500 kB\n')!;
      expect(m.totalBytes, 8000 * 1024);
      expect(m.usedBytes, 2000 * 1024);
      expect(m.usedPercent, 25);
      expect(m.swapUsedPercent, 25);
      expect(parseMemInfo('nothing'), isNull);
    });

    test('/proc/<pid>/stat with spaces and parentheses in comm', () {
      final s = parsePidStat(stat(42, 'Web Content (x)', state: 'R', ppid: 7, utime: 30, stime: 12, start: 999))!;
      expect(s.comm, 'Web Content (x)');
      expect(s.state, 'R');
      expect(s.ppid, 7);
      expect(s.cpuTicks, 42);
      expect(s.startTime, 999);
      expect(parsePidStat('42 (truncated'), isNull);
      expect(parsePidStat('42 (x) S 1'), isNull);
    });

    test('/proc/<pid>/status, cmdline, passwd', () {
      final st = parsePidStatus('Name:\tfirefox\nUid:\t1000\t1000\t1000\t1000\nVmRSS:\t  2048 kB\n');
      expect(st.name, 'firefox');
      expect(st.uid, 1000);
      expect(st.rssBytes, 2048 * 1024);
      expect(parsePidStatus('Name:\tkthreadd\nUid:\t0\t0\t0\t0\n').rssBytes, 0);
      expect(parseCmdline('/usr/bin/foo\u0000--bar\u0000a b\u0000'), ['/usr/bin/foo', '--bar', 'a b']);
      expect(parseCmdline(''), isEmpty);
      expect(parsePasswd('root:x:0:0::/root:/bin/sh\nalice:x:1000:1000:Alice:/home/alice:/bin/bash\nbad\n'),
          {0: 'root', 1000: 'alice'});
    });

    test('/proc/net/dev skips loopback and headers', () {
      final n = parseNetDev('''
Inter-|   Receive                                                |  Transmit
 face |bytes    packets errs drop fifo frame compressed multicast|bytes    packets errs drop fifo colls carrier compressed
    lo: 500 5 0 0 0 0 0 0 500 5 0 0 0 0 0 0
  eth0: 1000 10 0 0 0 0 0 0 2000 20 0 0 0 0 0 0
''');
      expect(n.keys, ['eth0']);
      expect(n['eth0']!.rxBytes, 1000);
      expect(n['eth0']!.txBytes, 2000);
    });

    test('df output: spaces in mount points, duplicates dropped', () {
      final list = parseDf('''
Filesystem     Type       1B-blocks        Used      Avail Mounted on
/dev/sda1      ext4     100000000    40000000   50000000 /
/dev/sdb1      vfat       2000000     1000000    1000000 /media/alice/MY USB
/dev/sda1      ext4     100000000    40000000   50000000 /var/lib/bind
''');
      expect(list.map((f) => f.mountPoint), ['/', '/media/alice/MY USB']);
      expect(list.first.usedPercent, closeTo(44.44, 0.01));
      expect(list.last.type, 'vfat');
    });
  });

  group('SystemSampler', () {
    late Map<String, String> files;
    late List<int> pids;
    late DateTime clock;
    late SystemSampler sampler;

    setUp(() {
      clock = DateTime(2026);
      pids = [1, 50, 77];
      files = {
        '/etc/passwd': 'root:x:0:0::/root:/bin/sh\nalice:x:1000:1000::/home/alice:/bin/bash\n',
        '/proc/stat': 'cpu  0 0 0 0 0 0 0 0\ncpu0 0 0 0 0 0 0 0 0\ncpu1 0 0 0 0 0 0 0 0\n',
        '/proc/meminfo': 'MemTotal: 1000 kB\nMemAvailable: 500 kB\n',
        '/proc/net/dev': 'h\nh\n  eth0: 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0\n',
        '/proc/1/stat': stat(1, 'systemd'),
        '/proc/1/status': 'Name:\tsystemd\nUid:\t0\t0\t0\t0\nVmRSS:\t100 kB\n',
        '/proc/1/cmdline': '/sbin/init\u0000',
        '/proc/50/stat': stat(50, 'kworker/0:1', state: 'I', ppid: 2),
        '/proc/50/status': 'Name:\tkworker/0:1\nUid:\t0\t0\t0\t0\n',
        '/proc/50/cmdline': '',
        '/proc/77/stat': stat(77, 'editor'),
        '/proc/77/status': 'Name:\teditor\nUid:\t1000\t1000\t1000\t1000\nVmRSS:\t4096 kB\n',
        '/proc/77/cmdline': 'editor\u0000notes.txt\u0000',
      };
      sampler = SystemSampler(
        read: (path) async => files[path],
        listPids: () async => pids,
        now: () => clock,
      );
    });

    test('first sample: processes listed, rates zero', () async {
      final s = await sampler.sample();
      expect(s.processes.map((p) => p.pid), [1, 50, 77]);
      final editor = s.processes.last;
      expect(editor.user, 'alice');
      expect(editor.command, 'editor notes.txt');
      expect(editor.rssBytes, 4096 * 1024);
      expect(s.processes[1].command, '[kworker/0:1]');
      expect(s.processes[1].isKernelThread, isTrue);
      expect(s.cpuPercent, 0);
      expect(s.corePercent, [0, 0]);
      expect(s.memory!.usedPercent, 50);
    });

    test('second sample: CPU and network rates from deltas', () async {
      await sampler.sample();
      files['/proc/stat'] = 'cpu  100 0 100 200 0 0 0 0\ncpu0 100 0 100 0 0 0 0 0\ncpu1 0 0 0 200 0 0 0 0\n';
      files['/proc/77/stat'] = stat(77, 'editor', utime: 80, stime: 20);
      files['/proc/net/dev'] = 'h\nh\n  eth0: 4000 0 0 0 0 0 0 0 2000 0 0 0 0 0 0 0\n';
      clock = clock.add(const Duration(seconds: 2));

      final s = await sampler.sample();
      expect(s.cpuPercent, 50);
      expect(s.corePercent, [100, 0]);
      expect(s.processes.last.cpuPercent, 25, reason: '100 of 400 ticks');
      expect(s.network.single.rxPerSecond, 2000);
      expect(s.network.single.txPerSecond, 1000);
    });

    test('a reused pid does not inherit the old CPU time', () async {
      await sampler.sample();
      files['/proc/stat'] = 'cpu  100 0 0 100 0 0 0 0\ncpu0 0 0 0 0 0 0 0 0\ncpu1 0 0 0 0 0 0 0 0\n';
      files['/proc/77/stat'] = stat(77, 'other', utime: 90, start: 5000);
      final s = await sampler.sample();
      expect(s.processes.last.cpuPercent, 0);
    });

    test('a process that exits between list and read is skipped', () async {
      pids = [1, 50, 77, 99];
      final s = await sampler.sample();
      expect(s.processes.map((p) => p.pid), isNot(contains(99)));
    });
  });

  group('ProcessControl', () {
    const mine = ProcessInfo(pid: 77, ppid: 1, name: 'editor', command: 'editor', uid: 1000, user: 'alice', state: 'S', cpuPercent: 0, rssBytes: 0);
    const root = ProcessInfo(pid: 300, ppid: 1, name: 'sshd', command: 'sshd', uid: 0, user: 'root', state: 'S', cpuPercent: 0, rssBytes: 0);
    const kthread = ProcessInfo(pid: 50, ppid: 2, name: 'kworker', command: '[kworker]', uid: 1000, user: 'alice', state: 'I', cpuPercent: 0, rssBytes: 0);
    const self = ProcessInfo(pid: 4242, ppid: 1, name: 'pangolin_desktop', command: 'x', uid: 1000, user: 'alice', state: 'S', cpuPercent: 0, rssBytes: 0);

    test("signals only the user's own processes", () {
      final List<String> sent = [];
      final c = ProcessControl(
        myUid: 1000,
        myPid: 4242,
        signal: (pid, s) {
          sent.add('$pid $s');
          return true;
        },
      );
      c.end(mine);
      c.kill(mine);
      c.stop(mine);
      c.resume(mine);
      expect(sent, [
        '77 ${ProcessSignal.sigterm}',
        '77 ${ProcessSignal.sigkill}',
        '77 ${ProcessSignal.sigstop}',
        '77 ${ProcessSignal.sigcont}',
      ]);

      for (final ProcessInfo p in [root, kthread, self]) {
        expect(c.refusal(p), isNotNull);
        expect(() => c.end(p), throwsA(isA<ProcessControlException>()));
      }
      expect(c.refusal(const ProcessInfo(pid: 1, ppid: 0, name: 'init', command: 'init', uid: 1000, user: 'a', state: 'S', cpuPercent: 0, rssBytes: 0)), isNotNull);
      expect(sent, hasLength(4), reason: 'nothing sent for refused processes');
    });

    test('a vanished process is reported', () {
      final c = ProcessControl(myUid: 1000, myPid: 1, signal: (_, __) => false);
      expect(() => c.end(mine), throwsA(isA<ProcessControlException>()));
    });

    test('session-critical names', () {
      expect(isSessionCritical(self), isTrue);
      expect(isSessionCritical(mine), isFalse);
    });

    test('readOwnUid', () async {
      expect(await readOwnUid((_) async => 'Uid:\t1000\t1000\t1000\t1000\n'), 1000);
      expect(await readOwnUid((_) async => null), isNull);
    });
  });

  test('FileSystemReader runs df with fixed arguments', () async {
    final runner = FakeRunner(
      executables: {'/usr/bin/df'},
      respond: (_) => ProcessResult(1, 1, 'Filesystem Type 1B-blocks Used Avail Mounted on\n/dev/sda1 ext4 10 5 5 /\n', 'df: /run/user/1000/doc: Operation not permitted'),
    );
    final list = await FileSystemReader(runner: runner, pathEnv: '/usr/bin').read();
    expect(list.single.mountPoint, '/');
    expect(runner.calls.single, ['/usr/bin/df', ...dfArguments]);

    final missing = FileSystemReader(runner: FakeRunner(executables: <String>{}), pathEnv: '/usr/bin');
    await expectLater(missing.read(), throwsStateError);
  });
}
