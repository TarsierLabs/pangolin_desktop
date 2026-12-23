import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pangolin/utils/wm/layout.dart';
import 'package:pangolin/utils/wm/wm.dart';

/// Records the MediaQuery its subtree sees.
class _Probe extends StatelessWidget {
  final void Function(MediaQueryData) onBuild;
  const _Probe(this.onBuild);

  @override
  Widget build(BuildContext context) {
    onBuild(MediaQuery.of(context));
    return const SizedBox.expand();
  }
}

// The window layout gave every layer (the shell's taskbar and panels, and app
// windows) a fresh MediaQueryData holding only a size. That dropped the text
// size, reduced motion and high contrast chosen in Settings › Accessibility
// (found on the VM: the shell ignored 150 % text).
void main() {
  testWidgets('shell layers keep the accessibility settings of the app', (tester) async {
    final WindowHierarchyController controller = WindowHierarchyController();
    MediaQueryData? seen;

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: const TextScaler.linear(1.5),
              disableAnimations: true,
              highContrast: true,
            ),
            child: WindowHierarchy(controller: controller, layoutDelegate: const PangolinLayoutDelegate()),
          ),
        ),
      ),
    );

    const WindowEntry shell = WindowEntry(
      features: [],
      layoutInfo: FreeformLayoutInfo(alwaysOnTop: true, alwaysOnTopMode: AlwaysOnTopMode.systemOverlay),
      properties: {
        WindowEntry.title: 'shell',
        WindowExtras.stableId: 'shell',
        WindowEntry.showOnTaskbar: false,
        WindowEntry.icon: null,
      },
    );
    controller.addWindowEntry(shell.newInstance(content: _Probe((d) => seen = d)));
    await tester.pump();

    expect(seen, isNotNull);
    expect(seen!.textScaler, const TextScaler.linear(1.5));
    expect(seen!.disableAnimations, isTrue);
    expect(seen!.highContrast, isTrue);
    expect(seen!.size, tester.view.physicalSize / tester.view.devicePixelRatio);
  });
}
