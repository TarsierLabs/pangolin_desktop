import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pangolin/components/shell/shell_views.dart';
import 'package:pangolin/core/shell_surface/shell_surface.dart';
import 'package:pangolin/core/windows/panel_windows.dart';
import 'package:pangolin/core/windows/shell_window.dart';
import 'package:pangolin/widgets/shell/input_region.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const MethodChannel channel = MethodChannel('io.tarsier/shell_surface');
  final TestDefaultBinaryMessenger messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  group('ShellPanel.listFromWire', () {
    test('parses the native panel list', () {
      final List<ShellPanel> panels = ShellPanel.listFromWire([
        {'view': 0, 'primary': true, 'output': 12, 'model': 'DELL U2720Q'},
        {'view': 1, 'primary': false, 'output': null, 'model': null},
      ]);
      expect(panels, const [
        ShellPanel(viewId: 0, primary: true, outputId: 12, model: 'DELL U2720Q'),
        ShellPanel(viewId: 1, primary: false),
      ]);
    });

    test('skips malformed entries', () {
      expect(ShellPanel.listFromWire(null), isEmpty);
      expect(
        ShellPanel.listFromWire([
          'x',
          {'view': '1'},
          {'view': 2, 'output': 'no'},
        ]),
        const [ShellPanel(viewId: 2, primary: false)],
      );
    });
  });

  group('computePanelPolicies', () {
    const Size screen = Size(1920, 1080);
    const Rect taskbar = Rect.fromLTWH(0, 1032, 1920, 48);

    Map<int, SurfacePolicy> policies({
      bool overlays = false,
      Set<int> modal = const {},
    }) =>
        computePanelPolicies(
          views: const {0: screen, 1: screen, 2: Size(1280, 1024)},
          primaryViewId: 0,
          overlaysShown: overlays,
          modalViews: modal,
          regions: const [(0, taskbar), (1, taskbar), (2, Rect.fromLTWH(0, 976, 1280, 48))],
        );

    test('each view takes input only on its own regions', () {
      final Map<int, SurfacePolicy> p = policies();
      expect(p[0]!.inputRegion, [taskbar]);
      expect(p[1]!.inputRegion, [taskbar]);
      expect(p[2]!.inputRegion, [const Rect.fromLTWH(0, 976, 1280, 48)]);
      expect(p.values.every((x) => x.keyboard == KeyboardMode.none), isTrue);
    });

    test('shell overlays make only the primary panel modal', () {
      final Map<int, SurfacePolicy> p = policies(overlays: true);
      expect(p[0]!.inputRegion, isNull);
      expect(p[0]!.keyboard, KeyboardMode.exclusive);
      expect(p[1]!.inputRegion, [taskbar]);
      expect(p[1]!.keyboard, KeyboardMode.none);
    });

    test('a menu on a secondary panel makes that panel modal', () {
      final Map<int, SurfacePolicy> p = policies(modal: {2});
      expect(p[2]!.inputRegion, isNull);
      expect(p[2]!.keyboard, KeyboardMode.exclusive);
      expect(p[0]!.inputRegion, [taskbar]);
    });

    test('only one view gets the keyboard; the primary wins', () {
      Map<int, SurfacePolicy> p = policies(overlays: true, modal: {1, 2});
      expect(p.entries.where((e) => e.value.keyboard == KeyboardMode.exclusive)
          .map((e) => e.key), [0]);
      expect(p[1]!.inputRegion, isNull); // still takes the pointer

      p = policies(modal: {2, 1});
      expect(p.entries.where((e) => e.value.keyboard == KeyboardMode.exclusive)
          .map((e) => e.key), [1]);
    });

    test('single view behaves like computeSurfacePolicy', () {
      final Map<int, SurfacePolicy> p = computePanelPolicies(
        views: const {0: screen},
        primaryViewId: 0,
        overlaysShown: false,
        modalViews: const {},
        regions: const [(0, taskbar)],
      );
      expect(
        p[0],
        computeSurfacePolicy(modal: false, interactive: [taskbar], surface: screen),
      );
    });
  });

  group('windowsForPanel', () {
    const ShellPanel primary = ShellPanel(viewId: 0, primary: true, outputId: 10);
    const ShellPanel second = ShellPanel(viewId: 1, primary: false, outputId: 20);
    const List<ShellPanel> both = [primary, second];
    const List<ShellWindow> windows = [
      ShellWindow(id: 'a', outputs: [10]),
      ShellWindow(id: 'b', outputs: [20]),
      ShellWindow(id: 'c', outputs: [10, 20]),
      ShellWindow(id: 'd'),
      ShellWindow(id: 'e', outputs: [99]),
    ];

    List<String> ids(ShellPanel? panel, List<ShellPanel> panels) =>
        windowsForPanel(windows, panel, panels).map((w) => w.id).toList();

    test('one panel lists everything', () {
      expect(ids(primary, const [primary]), ['a', 'b', 'c', 'd', 'e']);
      expect(ids(null, both), ['a', 'b', 'c', 'd', 'e']);
    });

    test('each panel lists its output; spanning windows on both', () {
      expect(ids(second, both), ['b', 'c']);
    });

    test('unknown outputs go to the primary panel', () {
      expect(ids(primary, both), ['a', 'c', 'd', 'e']);
    });
  });

  group('MethodChannelShellSurface panels', () {
    tearDown(() => messenger.setMockMethodCallHandler(channel, null));

    test('no native side: no panels', () async {
      expect(await const MethodChannelShellSurface().panels(), isEmpty);
    });

    test('per-view requests use the map format', () async {
      final List<MethodCall> calls = [];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return call.method == 'getPanels'
            ? [
                {'view': 0, 'primary': true, 'output': 3},
              ]
            : null;
      });
      const MethodChannelShellSurface surface = MethodChannelShellSurface();
      expect(await surface.panels(),
          const [ShellPanel(viewId: 0, primary: true, outputId: 3)]);
      await surface.setInputRegion(const [Rect.fromLTWH(0, 0, 10, 10)], viewId: 2);
      await surface.setInputRegion(null, viewId: 2);
      await surface.setKeyboardMode(KeyboardMode.exclusive, viewId: 2);
      await surface.setKeyboardMode(KeyboardMode.none);

      expect(calls[1].arguments, {
        'view': 2,
        'region': [
          [0.0, 0.0, 10.0, 10.0],
        ],
      });
      expect(calls[2].arguments, {'view': 2, 'region': null});
      expect(calls[3].arguments, {'view': 2, 'mode': 'exclusive'});
      expect(calls[4].arguments, 'none');
    });

    test('panelsChanged from native reaches the stream', () async {
      final List<List<ShellPanel>> seen = [];
      final sub = const MethodChannelShellSurface().panelChanges.listen(seen.add);
      await messenger.handlePlatformMessage(
        channel.name,
        const StandardMethodCodec().encodeMethodCall(const MethodCall(
          'panelsChanged',
          [
            {'view': 0, 'primary': true},
            {'view': 4, 'primary': false, 'output': 7},
          ],
        )),
        (_) {},
      );
      await Future<void>.delayed(Duration.zero);
      expect(seen.single.map((p) => p.viewId), [0, 4]);
      await sub.cancel();
    });
  });

  group('per-view modality', () {
    setUp(ShellModality.instance.reset);

    test('tracks which views have modal UI', () {
      final Object menu = Object();
      final Object dialog = Object();
      ShellModality.instance.enter(menu, viewId: 3);
      ShellModality.instance.enter(dialog);
      expect(ShellModality.instance.modalViews, {0, 3});
      ShellModality.instance.leave(dialog);
      expect(ShellModality.instance.modalViews, {3});
      ShellModality.instance.leave(menu);
      expect(ShellModality.instance.active, isFalse);
    });

    test('the observer reports its own view', () {
      final ShellModalityObserver observer = ShellModalityObserver(viewId: 5);
      final PopupRoute<void> route = _TestPopup();
      observer.didPush(route, null);
      expect(ShellModality.instance.modalViews, {5});
      observer.didPop(route, null);
      expect(ShellModality.instance.active, isFalse);
    });
  });

  testWidgets('ShellViews renders the primary builder in the implicit view',
      (tester) async {
    await tester.pumpWidget(
      ShellViews(
        primary: (_) => const Directionality(
          textDirection: TextDirection.ltr,
          child: Text('primary'),
        ),
        secondary: (_, id) => Text('secondary $id'),
      ),
      wrapWithView: false,
    );
    expect(find.text('primary'), findsOneWidget);
    expect(find.textContaining('secondary'), findsNothing);
  });

  testWidgets('viewIdOf finds the view of a registered region',
      (tester) async {
    await tester.pumpWidget(const Directionality(
      textDirection: TextDirection.ltr,
      child: InputRegion(child: SizedBox(width: 10, height: 10)),
    ));
    final Object key = ShellInputRegions.instance.keys.single;
    expect(viewIdOf(key), tester.view.viewId);
    expect(viewIdOf(Object()), ShellModality.primaryView);
  });
}

class _TestPopup extends PopupRoute<void> {
  @override
  Color? get barrierColor => null;
  @override
  bool get barrierDismissible => true;
  @override
  String? get barrierLabel => null;
  @override
  Duration get transitionDuration => Duration.zero;
  @override
  Widget buildPage(BuildContext context, Animation<double> a, Animation<double> b) =>
      const SizedBox();
}
