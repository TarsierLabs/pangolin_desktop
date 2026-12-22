import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:pangolin/services/date_time.dart';
import 'package:pangolin/services/notifications.dart';
import 'package:pangolin/services/tray.dart';
import 'package:pangolin/utils/other/logging.dart';

void main() {
  group('NotificationAction equality', () {
    test('equal only to actions with the same key and label', () {
      const a = NotificationAction('open', 'Open');
      expect(a, const NotificationAction('open', 'Open'));
      expect(a == const NotificationAction('open', 'View'), isFalse);
      // Regression: used to return true for any non-action object.
      // ignore: unrelated_type_equality_checks
      expect(a == 'open', isFalse);
      expect(a.hashCode, const NotificationAction('open', 'Open').hashCode);
    });
  });

  group('resolveNotificationId', () {
    int counter = 0;
    int next() => ++counter;
    setUp(() => counter = 10);

    test('keeps replaces_id when it names a live notification', () {
      expect(
        resolveNotificationId(replaces: 3, exists: (id) => id == 3, nextId: next),
        3,
      );
      expect(counter, 10, reason: 'no id should be allocated');
    });

    test('allocates a new id for 0 or an unknown replaces_id', () {
      expect(resolveNotificationId(replaces: 0, exists: (_) => true, nextId: next), 11);
      expect(resolveNotificationId(replaces: 7, exists: (_) => false, nextId: next), 12);
    });
  });

  group('isSameTrayItem', () {
    test('needs both bus name and path to match', () {
      expect(isSameTrayItem(':1.5', '/StatusNotifierItem', ':1.5', '/StatusNotifierItem'), isTrue);
      // Regression: two apps with the conventional path are different items.
      expect(isSameTrayItem(':1.5', '/StatusNotifierItem', ':1.9', '/StatusNotifierItem'), isFalse);
      expect(isSameTrayItem(':1.5', '/a', ':1.5', '/b'), isFalse);
    });
  });

  group('formatLogRecord', () {
    test('includes time, level, logger, message and error', () {
      final record = LogRecord(
        Level.WARNING,
        'Could not restart',
        'ActionManager',
        StateError('denied'),
      );
      final text = formatLogRecord(record);
      expect(text, startsWith(record.time.toIso8601String()));
      expect(text, contains('WARNING [ActionManager] Could not restart'));
      expect(text, contains('error: Bad state: denied'));
    });
  });

  group('durationUntilNextSecond', () {
    test('lands just after the next second boundary', () {
      final now = DateTime(2026, 12, 22, 10, 0, 0, 250);
      final wait = durationUntilNextSecond(now);
      final at = now.add(wait);
      expect(at.second, 1);
      expect(at.millisecond, lessThan(50));
    });

    test('at an exact boundary waits a full second', () {
      final wait = durationUntilNextSecond(DateTime(2026, 1, 1, 0, 0, 5));
      expect(wait.inMilliseconds, 1005);
    });
  });
}
