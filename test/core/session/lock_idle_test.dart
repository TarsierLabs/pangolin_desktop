import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pangolin/core/session/idle_config.dart';
import 'package:pangolin/core/session/screen_locker.dart';
import 'package:pangolin/core/session/session_controller.dart';
import 'package:pangolin/services/session.dart';

import '../fakes/fake_logind.dart';
import '../fakes/fake_runner.dart';

void main() {
  group('IdleConfig', () {
    test('defaults when empty or unreadable lines', () {
      expect(IdleConfig.parse(''), const IdleConfig());
      expect(
        IdleConfig.parse('lock_after=abc\nscreen_off_after = -5\n'),
        const IdleConfig(),
      );
    });

    test('reads key=seconds with spaces, CRLF and comments', () {
      final IdleConfig c = IdleConfig.parse(
        '# comment\r\n  lock_after = 120 \r\nscreen_off_after=0\r\n',
      );
      expect(c.lockAfter, 120);
      expect(c.screenOffAfter, 0);
    });

    test('the last valid line wins', () {
      expect(
        IdleConfig.parse('lock_after=100\nlock_after=200\nlock_after=x')
            .lockAfter,
        200,
      );
    });

    test('rejects anything that is not plain digits (never executed)', () {
      final IdleConfig c = IdleConfig.parse(
        r'lock_after=$(rm -rf ~)' '\n'
        'lock_after=60; reboot\n'
        'lock_after=1234567\n',
      );
      expect(c.lockAfter, IdleConfig.defaultLockAfter);
    });

    test('values under 30 seconds become 30, like the script', () {
      expect(IdleConfig.parse('lock_after=5').lockAfter, 30);
      expect(IdleConfig.normalize(0), 0);
      expect(IdleConfig.normalize(-1), 0);
      expect(IdleConfig.normalize(10000000), IdleConfig.maximum);
    });

    test('format round-trips', () {
      const IdleConfig c = IdleConfig(lockAfter: 900, screenOffAfter: 0);
      expect(IdleConfig.parse(c.format()), c);
      expect(c.format(), contains('lock_after=900\n'));
    });
  });

  group('IdleConfigStore', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('tarsier-idle'));
    tearDown(() => dir.deleteSync(recursive: true));

    test('saves atomically and try-restarts the idle service', () async {
      final FakeRunner runner = FakeRunner(
        executables: {'/usr/bin/systemctl'},
        respond: (_) => ProcessResult(1, 0, '', ''),
      );
      final IdleConfigStore store = IdleConfigStore(
        configDir: '${dir.path}/tarsier',
        runner: runner,
        pathEnv: '/usr/bin',
      );
      expect(await store.load(), const IdleConfig());

      const IdleConfig c = IdleConfig(lockAfter: 60, screenOffAfter: 120);
      await store.save(c);
      expect(await store.load(), c);
      expect(File('${store.path}.new').existsSync(), isFalse);
      expect(runner.calls.single, [
        '/usr/bin/systemctl',
        '--user',
        'try-restart',
        'tarsier-idle.service',
      ]);
    });

    test('reports a failed restart', () async {
      final IdleConfigStore store = IdleConfigStore(
        configDir: dir.path,
        runner: FakeRunner(
          executables: {'/usr/bin/systemctl'},
          respond: (_) => ProcessResult(1, 1, '', 'Failed'),
        ),
        pathEnv: '/usr/bin',
      );
      await expectLater(
        store.save(const IdleConfig()),
        throwsA(isA<ProcessException>()),
      );
    });
  });

  group('ScreenLockerProbe', () {
    test('available only while tarsier-idle is active', () async {
      int exitCode = 0;
      final FakeRunner runner = FakeRunner(
        executables: {'/usr/bin/systemctl'},
        respond: (_) => ProcessResult(1, exitCode, '', ''),
      );
      final ScreenLockerProbe probe =
          ScreenLockerProbe(runner: runner, pathEnv: '/usr/bin');
      expect(await probe.isAvailable(), isTrue);
      expect(runner.calls.single.sublist(1),
          ['--user', 'is-active', '--quiet', 'tarsier-idle.service']);
      exitCode = 3;
      expect(await probe.isAvailable(), isFalse);
    });

    test('unavailable without systemctl', () async {
      final ScreenLockerProbe probe = ScreenLockerProbe(
        runner: FakeRunner(executables: const {}),
        pathEnv: '/usr/bin',
      );
      expect(await probe.isAvailable(), isFalse);
    });
  });

  group('LogindSessionService.lock', () {
    LogindSessionService service(FakeLogind logind, bool Function() locker) =>
        LogindSessionService(
          SessionController(logind),
          lockerAvailable: () async => locker(),
        );

    test('asks logind to lock when a locker runs', () async {
      final FakeLogind logind = FakeLogind({'CanPowerOff': 'yes'});
      final LogindSessionService s = service(logind, () => true);
      await s.start();
      expect(s.canLock, isTrue);
      await s.lock();
      expect(logind.calls.last, 'Session.Lock');
    });

    test('refuses (and offers no button) without a locker', () async {
      final FakeLogind logind = FakeLogind({'CanPowerOff': 'yes'});
      bool running = false;
      final LogindSessionService s = service(logind, () => running);
      await s.start();
      expect(s.canLock, isFalse);
      await expectLater(s.lock(), throwsStateError);
      expect(logind.calls, isNot(contains('Session.Lock')));

      running = true;
      int notified = 0;
      s.addListener(() => notified++);
      await s.refreshLock();
      expect(s.canLock, isTrue);
      expect(notified, 1);
    });

    test('a failing probe counts as no locker', () async {
      final LogindSessionService s = LogindSessionService(
        SessionController(FakeLogind({'CanPowerOff': 'yes'})),
        lockerAvailable: () async => throw const ProcessException('x', []),
      );
      await s.start();
      expect(s.canLock, isFalse);
    });

    test('the unavailable service never locks', () async {
      final UnavailableSessionService s = UnavailableSessionService();
      expect(s.canLock, isFalse);
      await expectLater(s.lock(), throwsUnsupportedError);
    });
  });
}
