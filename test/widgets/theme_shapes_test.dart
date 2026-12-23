import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pangolin/widgets/branding/tarsier_theme.dart';

BorderRadiusGeometry? _radius(ShapeBorder? shape) => (shape as RoundedRectangleBorder?)?.borderRadius;

void main() {
  // Dialogs have the windows' corners (labwc cornerRadius 8), and buttons
  // small rounded corners instead of Material's pill shape.
  for (final bool dark in [false, true]) {
    for (final bool highContrast in [false, true]) {
      test('dark=$dark highContrast=$highContrast', () {
        final ThemeData t = tarsierTheme(
          brightness: dark ? Brightness.dark : Brightness.light,
          highContrast: highContrast,
        );
        const BorderRadius window = BorderRadius.all(Radius.circular(windowCornerRadius));
        const BorderRadius button = BorderRadius.all(Radius.circular(buttonCornerRadius));

        expect(_radius(t.dialogTheme.shape), window);
        expect(_radius(t.timePickerTheme.shape), window);
        expect(_radius(t.datePickerTheme.shape), window);
        for (final ButtonStyle? style in [
          t.filledButtonTheme.style,
          t.elevatedButtonTheme.style,
          t.outlinedButtonTheme.style,
          t.textButtonTheme.style,
          t.segmentedButtonTheme.style,
        ]) {
          expect(_radius(style!.shape!.resolve(<WidgetState>{})), button);
        }
      });
    }
  }

  testWidgets('a FilledButton draws with the small radius', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: tarsierTheme(),
        home: Scaffold(body: Center(child: FilledButton(onPressed: () {}, child: const Text('Add user')))),
      ),
    );
    final Material m = tester.widget<Material>(
      find.descendant(of: find.byType(FilledButton), matching: find.byType(Material)),
    );
    expect(_radius(m.shape), const BorderRadius.all(Radius.circular(buttonCornerRadius)));
  });
}
