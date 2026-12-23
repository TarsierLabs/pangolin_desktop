import 'package:flutter_test/flutter_test.dart';
import 'package:pangolin/core/power/lid.dart';
import 'package:pangolin/core/session/idle_config.dart';

class _Lock implements InhibitorLock {
  final FakeLid owner;
  _Lock(this.owner);

  @override
  Future<void> release() async => owner.held--;
}

class FakeLid implements LidPlatform {
  int held = 0;
  int taken = 0;
  int locks = 0;
  bool isDocked = false;
  bool failInhibit = false;

  @override
  Future<InhibitorLock> inhibitLidSwitch() async {
    if (failInhibit) throw Exception('denied');
    taken++;
    held++;
    return _Lock(this);
  }

  @override
  Future<bool> docked() async => isDocked;

  @override
  Future<void> lock() async => locks++;
}

void main() {
  group('IdleConfig lid and suspend', () {
    test('defaults: never suspend, lid suspends (logind default)', () {
      expect(const IdleConfig().suspendAfter, 0);
      expect(const IdleConfig().lidClose, LidCloseAction.suspend);
    });

    test('parses and round-trips', () {
      final IdleConfig c = IdleConfig.parse('suspend_after=1200\nlid_close=lock\n');
      expect(c.suspendAfter, 1200);
      expect(c.lidClose, LidCloseAction.lock);
      expect(IdleConfig.parse(c.format()), c);
      expect(c.format(), contains('lid_close=lock\n'));
      expect(IdleConfig.parse('lid_close=explode\nlid_close=nothing\nlid_close=x').lidClose, LidCloseAction.nothing);
      expect(IdleConfig.parse('suspend_after=10').suspendAfter, 30);
    });

    test('copyWith keeps the other fields', () {
      const IdleConfig c = IdleConfig(lockAfter: 60, suspendAfter: 900, lidClose: LidCloseAction.nothing);
      expect(c.copyWith(screenOffAfter: 120),
          const IdleConfig(lockAfter: 60, screenOffAfter: 120, suspendAfter: 900, lidClose: LidCloseAction.nothing));
    });
  });

  group('LidHandler', () {
    late FakeLid platform;
    late LidHandler handler;
    setUp(() {
      platform = FakeLid();
      handler = LidHandler(platform);
    });

    test('suspend (the default) holds nothing: logind acts', () async {
      await handler.update(present: true, closed: false);
      await handler.update(present: true, closed: true);
      expect(platform.held, 0);
      expect(platform.locks, 0);
    });

    test('lock: holds the inhibitor and locks on close', () async {
      await handler.setAction(LidCloseAction.lock);
      expect(platform.held, 0, reason: 'no lid known yet');
      await handler.update(present: true, closed: false);
      expect(platform.held, 1);
      await handler.update(present: true, closed: true);
      expect(platform.locks, 1);
      // Other property changes while closed do not lock again.
      await handler.update(present: true, closed: true);
      expect(platform.locks, 1);
      await handler.update(present: true, closed: false);
      await handler.update(present: true, closed: true);
      expect(platform.locks, 2);
      expect(platform.taken, 1);
    });

    test('a lid already closed at start does not lock', () async {
      await handler.setAction(LidCloseAction.lock);
      await handler.update(present: true, closed: true);
      expect(platform.locks, 0);
    });

    test('docked: nothing happens', () async {
      await handler.setAction(LidCloseAction.lock);
      await handler.update(present: true, closed: false);
      platform.isDocked = true;
      await handler.update(present: true, closed: true);
      expect(platform.locks, 0);
    });

    test('nothing: holds the inhibitor, never locks', () async {
      await handler.setAction(LidCloseAction.nothing);
      await handler.update(present: true, closed: false);
      await handler.update(present: true, closed: true);
      expect(platform.held, 1);
      expect(platform.locks, 0);
    });

    test('back to suspend, no lid, or dispose releases the inhibitor', () async {
      await handler.setAction(LidCloseAction.lock);
      await handler.update(present: true, closed: false);
      await handler.setAction(LidCloseAction.suspend);
      expect(platform.held, 0);
      await handler.setAction(LidCloseAction.nothing);
      expect(platform.held, 1);
      await handler.update(present: false, closed: false);
      expect(platform.held, 0);
      await handler.update(present: true, closed: false);
      expect(platform.held, 1);
      await handler.dispose();
      expect(platform.held, 0);
    });

    test('a refused inhibitor leaves logind in charge and is retried', () async {
      platform.failInhibit = true;
      await handler.setAction(LidCloseAction.lock);
      await handler.update(present: true, closed: false);
      expect(handler.holdsInhibitor, isFalse);
      platform.failInhibit = false;
      await handler.update(present: true, closed: false);
      expect(handler.holdsInhibitor, isTrue);
    });
  });
}
