import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pangolin/components/taskbar/taskbar.dart';
import 'package:pangolin/components/taskbar/taskbar_scope.dart';
import 'package:pangolin/core/taskbar/taskbar_layout.dart';
import 'package:pangolin/services/taskbar_prefs.dart';

void main() {
  const Size screen = Size(1280, 800);

  test('positions parse, with bottom for anything unknown', () {
    expect(TaskbarPosition.parse('left'), TaskbarPosition.left);
    expect(TaskbarPosition.parse('top'), TaskbarPosition.top);
    expect(TaskbarPosition.parse('middle'), TaskbarPosition.bottom);
    expect(TaskbarPosition.parse(null), TaskbarPosition.bottom);
    expect(TaskbarPosition.left.axis, Axis.vertical);
    expect(TaskbarPosition.top.axis, Axis.horizontal);
  });

  test('the bar, its insets and its reveal strip on each edge', () {
    expect(taskbarRect(screen, TaskbarPosition.bottom), const Rect.fromLTWH(0, 752, 1280, 48));
    expect(taskbarRect(screen, TaskbarPosition.top), const Rect.fromLTWH(0, 0, 1280, 48));
    expect(taskbarRect(screen, TaskbarPosition.left), const Rect.fromLTWH(0, 0, 48, 800));
    expect(taskbarRect(screen, TaskbarPosition.right), const Rect.fromLTWH(1232, 0, 48, 800));
    // Hidden: just past the edge.
    expect(taskbarRect(screen, TaskbarPosition.bottom, shown: 0).top, 800);
    expect(taskbarRect(screen, TaskbarPosition.left, shown: 0).right, 0);
    expect(taskbarRect(screen, TaskbarPosition.right, shown: 0.5).left, 1256);

    expect(taskbarInsets(TaskbarPosition.right), const EdgeInsets.only(right: 48));
    expect(revealStrip(screen, TaskbarPosition.top), const Rect.fromLTWH(0, 0, 1280, 2));
    expect(revealStrip(screen, TaskbarPosition.right), const Rect.fromLTWH(1278, 0, 2, 800));
    expect(exclusiveZone(autoHide: false), 48);
    expect(exclusiveZone(autoHide: true), 0);
  });

  test('panels open beside the bar, at its start or end', () {
    expect(PanelAnchor.of(TaskbarPosition.bottom, end: false), const PanelAnchor(left: 8, bottom: 56));
    expect(PanelAnchor.of(TaskbarPosition.bottom, end: true), const PanelAnchor(right: 8, bottom: 56));
    expect(PanelAnchor.of(TaskbarPosition.top, end: true), const PanelAnchor(right: 8, top: 56));
    expect(PanelAnchor.of(TaskbarPosition.left, end: false), const PanelAnchor(left: 56, top: 8));
    expect(PanelAnchor.of(TaskbarPosition.left, end: true), const PanelAnchor(left: 56, bottom: 8));
    expect(PanelAnchor.of(TaskbarPosition.right, end: false), const PanelAnchor(right: 56, top: 8));
    expect(PanelAnchor.of(TaskbarPosition.bottom, end: false).alignment, Alignment.bottomLeft);
    expect(PanelAnchor.of(TaskbarPosition.right, end: true).alignment, Alignment.bottomRight);
  });

  test('popups open beside their button and stay on screen', () {
    const Size popup = Size(200, 100);
    const Rect bottomButton = Rect.fromLTWH(1100, 756, 40, 40);
    expect(popupOrigin(bottomButton, popup, TaskbarPosition.bottom, screen), const Offset(1020, 648));
    // Near the right edge: pushed back inside.
    const Rect cornerButton = Rect.fromLTWH(1236, 756, 40, 40);
    expect(popupOrigin(cornerButton, popup, TaskbarPosition.bottom, screen).dx, 1280 - 200 - 8);
    const Rect topButton = Rect.fromLTWH(600, 4, 40, 40);
    expect(popupOrigin(topButton, popup, TaskbarPosition.top, screen), const Offset(520, 52));
    const Rect leftButton = Rect.fromLTWH(4, 700, 40, 40);
    expect(popupOrigin(leftButton, popup, TaskbarPosition.left, screen), const Offset(52, 670));
    const Rect rightButton = Rect.fromLTWH(1236, 20, 40, 40);
    expect(popupOrigin(rightButton, popup, TaskbarPosition.right, screen), const Offset(1028, 8));
  });

  group('auto-hide', () {
    late List<(Duration, void Function())> timers;
    late TaskbarVisibility v;

    setUp(() {
      timers = [];
      v = TaskbarVisibility(
        autoHide: true,
        schedule: (delay, callback) {
          final entry = (delay, callback);
          timers.add(entry);
          return entry;
        },
        cancel: (handle) => timers.remove(handle),
      );
    });

    void fire() {
      final pending = List.of(timers);
      timers.clear();
      for (final (_, callback) in pending) {
        callback();
      }
    }

    test('hides after the pointer leaves, shows on the edge', () {
      expect(v.shown, isTrue, reason: 'shown at start, until the pointer has been somewhere');
      v.hovered = true;
      v.hovered = false;
      expect(v.shown, isTrue, reason: 'waits before hiding');
      expect(timers.single.$1, const Duration(milliseconds: 600));
      fire();
      expect(v.shown, isFalse);

      v.hovered = true;
      expect(v.shown, isTrue);
      expect(timers, isEmpty);
    });

    test('coming back before the delay keeps it shown', () {
      v.hovered = true;
      v.hovered = false;
      v.hovered = true;
      expect(timers, isEmpty);
      expect(v.shown, isTrue);
    });

    test('an open panel keeps it shown; turning auto-hide off shows it', () {
      v.hovered = true;
      v.hovered = false;
      fire();
      v.pinnedOpen = true;
      expect(v.shown, isTrue);
      v.pinnedOpen = false;
      fire();
      expect(v.shown, isFalse);

      v.autoHide = false;
      expect(v.shown, isTrue);
      v.hovered = true;
      v.hovered = false;
      expect(timers, isEmpty, reason: 'never hides without auto-hide');
    });
  });

  group('Taskbar', () {
    Future<PreferencesTaskbarPrefsService> pump(WidgetTester tester, {required TaskbarPosition at}) async {
      final prefs = PreferencesTaskbarPrefsService.inMemory()..position = at;
      tester.view.physicalSize = screen;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: Stack(
            children: [
              Taskbar(
                prefs: prefs,
                leading: [Builder(builder: (context) => Text('start ${TaskbarScope.of(context).name}'))],
                trailing: const [SizedBox.square(dimension: 40, child: Text('end'))],
              ),
            ],
          ),
        ),
      );
      return prefs;
    }

    testWidgets('lays out along the chosen edge and follows changes', (tester) async {
      final prefs = await pump(tester, at: TaskbarPosition.left);
      expect(find.text('start left'), findsOneWidget);
      // Items run down the left edge: the start at the top, the end at the bottom.
      expect(tester.getTopLeft(find.text('start left')).dx, lessThan(48));
      expect(tester.getTopLeft(find.text('end')).dy, greaterThan(700));

      prefs.position = TaskbarPosition.top;
      await tester.pump();
      expect(find.text('start top'), findsOneWidget);
      expect(tester.getTopLeft(find.text('end')).dy, lessThan(48));
      expect(tester.getTopLeft(find.text('end')).dx, greaterThan(1200));
    });

    testWidgets('auto-hide slides it away and the edge brings it back', (tester) async {
      final prefs = await pump(tester, at: TaskbarPosition.bottom);
      prefs.autoHide = true;
      await tester.pump();

      final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(gesture.removePointer);
      await gesture.addPointer(location: const Offset(1260, 780));
      await tester.pump();
      await gesture.moveTo(const Offset(640, 300));
      await tester.pump(const Duration(milliseconds: 700));
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(find.text('end')).dy, greaterThanOrEqualTo(800), reason: 'off the screen');

      await gesture.moveTo(const Offset(640, 799));
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(find.text('end')).dy, lessThan(800));
      expect(tester.getTopLeft(find.text('end')).dy, greaterThan(750));
    });
  });
}
