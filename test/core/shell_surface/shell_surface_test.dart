import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pangolin/core/shell_surface/shell_surface.dart';
import 'package:pangolin/widgets/shell/input_region.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('computeSurfacePolicy', () {
    const Size screen = Size(1920, 1080);
    const Rect taskbar = Rect.fromLTWH(0, 1032, 1920, 48);

    test('modal UI takes all input and the keyboard', () {
      final policy = computeSurfacePolicy(modal: true, interactive: [taskbar], surface: screen);
      expect(policy.inputRegion, isNull);
      expect(policy.keyboard, KeyboardMode.exclusive);
    });

    test('otherwise only interactive parts, keyboard stays with apps', () {
      const Rect popup = Rect.fromLTWH(1492, 900, 420, 120);
      final policy = computeSurfacePolicy(
        modal: false,
        interactive: [taskbar, popup],
        surface: screen,
      );
      expect(policy.inputRegion, [popup, taskbar]);
      expect(policy.keyboard, KeyboardMode.none);
    });

    test('clips to the surface and drops off-screen rects', () {
      final policy = computeSurfacePolicy(
        modal: false,
        interactive: const [
          Rect.fromLTWH(1800, 1000, 400, 200),
          Rect.fromLTWH(3000, 0, 10, 10),
        ],
        surface: screen,
      );
      expect(policy.inputRegion, [const Rect.fromLTRB(1800, 1000, 1920, 1080)]);
    });

    test('equal policies compare equal (no redundant native calls)', () {
      final a = computeSurfacePolicy(modal: false, interactive: [taskbar], surface: screen);
      final b = computeSurfacePolicy(modal: false, interactive: [taskbar], surface: screen);
      expect(a, b);
      expect(a.hashCode, b.hashCode);
      expect(a == computeSurfacePolicy(modal: true, interactive: [], surface: screen), isFalse);
    });
  });

  test('encodeRegion wire format', () {
    expect(encodeRegion(null), isNull);
    expect(encodeRegion(const [Rect.fromLTWH(1, 2, 3, 4)]), [
      [1.0, 2.0, 3.0, 4.0],
    ]);
  });

  group('MethodChannelShellSurface', () {
    const channel = MethodChannel('io.tarsier/shell_surface');
    final List<MethodCall> calls = [];

    tearDown(() {
      calls.clear();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test('no native side means window backend', () async {
      expect(await const MethodChannelShellSurface().backend(), ShellBackend.window);
    });

    test('reads the backend and sends updates', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return call.method == 'getInfo' ? {'backend': 'layer-shell'} : null;
      });
      const surface = MethodChannelShellSurface();

      expect(await surface.backend(), ShellBackend.layerShell);
      await surface.setInputRegion(const [Rect.fromLTWH(0, 1032, 1920, 48)]);
      await surface.setKeyboardMode(KeyboardMode.onDemand);
      await surface.setExclusiveZone(48, edge: 'left');

      expect(calls.map((c) => c.method),
          ['getInfo', 'setInputRegion', 'setKeyboardMode', 'setExclusiveZone']);
      expect(calls[1].arguments, [
        [0.0, 1032.0, 1920.0, 48.0],
      ]);
      expect(calls[2].arguments, 'on_demand');
      expect(calls[3].arguments, {'size': 48.0, 'edge': 'left'});
    });
  });

  group('modality', () {
    setUp(ShellModality.instance.reset);

    test('enter/leave are idempotent per token', () {
      int changes = 0;
      void listener() => changes++;
      ShellModality.instance.addListener(listener);
      final Object a = Object();
      final Object b = Object();

      ShellModality.instance.enter(a);
      ShellModality.instance.enter(a);
      ShellModality.instance.enter(b);
      ShellModality.instance.leave(a);
      expect(ShellModality.instance.active, isTrue);
      ShellModality.instance.leave(b);
      ShellModality.instance.leave(b);

      expect(ShellModality.instance.active, isFalse);
      expect(changes, 4);
      ShellModality.instance.removeListener(listener);
    });

    testWidgets('dialogs count as modal while open', (tester) async {
      late BuildContext ctx;
      await tester.pumpWidget(MaterialApp(
        navigatorObservers: [ShellModalityObserver()],
        home: Builder(builder: (c) {
          ctx = c;
          return const SizedBox();
        }),
      ));
      expect(ShellModality.instance.active, isFalse);

      showDialog<void>(context: ctx, builder: (_) => const Text('dialog'));
      await tester.pumpAndSettle();
      expect(ShellModality.instance.active, isTrue);

      Navigator.of(ctx).pop();
      await tester.pumpAndSettle();
      expect(ShellModality.instance.active, isFalse);
    });
  });

  testWidgets('InputRegion reports its global bounds', (tester) async {
    await tester.pumpWidget(const Directionality(
      textDirection: TextDirection.ltr,
      child: Stack(children: [
        Positioned(
          left: 10,
          top: 20,
          width: 100,
          height: 30,
          child: InputRegion(child: SizedBox.expand()),
        ),
      ]),
    ));

    final rects = ShellInputRegions.instance.keys.map(globalBoundsOf).whereType<Rect>();
    expect(rects, [const Rect.fromLTWH(10, 20, 100, 30)]);

    await tester.pumpWidget(const SizedBox());
    expect(ShellInputRegions.instance.keys, isEmpty);
  });
}
