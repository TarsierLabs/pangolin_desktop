import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pangolin/components/overlays/quick_settings/widgets/qs_toggle_button.dart';
import 'package:pangolin/utils/data/globals.dart';
import 'package:pangolin/widgets/branding/tarsier_theme.dart';

void main() {
  group('focus is clearly visible', () {
    for (final bool dark in [false, true]) {
      test('buttons get a 2 px outline when focused (dark=$dark)', () {
        final ThemeData t = tarsierTheme(brightness: dark ? Brightness.dark : Brightness.light);
        for (final ButtonStyle? style in [
          t.filledButtonTheme.style,
          t.elevatedButtonTheme.style,
          t.outlinedButtonTheme.style,
          t.textButtonTheme.style,
          t.segmentedButtonTheme.style,
        ]) {
          final BorderSide? side = style!.side!.resolve({WidgetState.focused});
          expect(side?.width, focusOutlineWidth);
          expect(side?.color, t.colorScheme.onSurface);
          // Unfocused: the button's own (or Material's default) border.
          expect(style.side!.resolve(<WidgetState>{})?.width, isNot(focusOutlineWidth));
        }
      });
    }

    test('rows and tiles get an accent focus tint, stronger in high contrast', () {
      final ThemeData t = tarsierTheme();
      expect(t.focusColor, t.colorScheme.primary.withValues(alpha: 0.24));
      final ThemeData hc = tarsierTheme(highContrast: true);
      expect(hc.focusColor.a, closeTo(0.4, 0.01));
    });

    testWidgets('an OutlinedButton keeps its border when not focused', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: tarsierTheme(),
          home: Scaffold(body: Center(child: OutlinedButton(onPressed: () {}, child: const Text('Cancel')))),
        ),
      );
      final Material m = tester.widget<Material>(
        find.descendant(of: find.byType(OutlinedButton), matching: find.byType(Material)),
      );
      expect((m.shape! as RoundedRectangleBorder).side.style, BorderStyle.solid);
    });
  });

  group('quick settings tile', () {
    Widget tile({double scale = 1}) => MaterialApp(
          theme: tarsierTheme(),
          home: MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(scale)),
            child: Scaffold(
              body: Center(
                child: QsToggleButton(
                  title: const ToggleProperty.singleState('Do not disturb'),
                  subtitle: const ToggleProperty(base: 'Off', active: 'On'),
                  icon: const ToggleProperty.singleState(Icons.do_not_disturb_on_rounded),
                  onPressed: (_) {},
                  onMenuPressed: () {},
                ),
              ),
            ),
          ),
        );

    testWidgets('large text grows the tile instead of overflowing', (tester) async {
      await tester.pumpWidget(tile(scale: 1.5));
      expect(tester.takeException(), isNull);
      expect(tester.getSize(find.byType(QsToggleButton)).height, greaterThanOrEqualTo(56));
      final Text title = tester.widget<Text>(find.text('Do not disturb'));
      expect(title.overflow, TextOverflow.ellipsis);
    });

    testWidgets('keyboard focus draws an outline', (tester) async {
      await tester.pumpWidget(tile());
      Material outer() => tester.widget<Material>(
            find.descendant(of: find.byType(QsToggleButton), matching: find.byType(Material)).first,
          );
      expect((outer().shape! as RoundedRectangleBorder).side, BorderSide.none);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect((outer().shape! as RoundedRectangleBorder).side.width, focusOutlineWidth);
    });
  });

  group('real name for headers', () {
    const String passwd = 'root:x:0:0:root:/root:/bin/bash\n'
        'tarsier:x:1000:1000:Tarsier Tester,,,:/home/tarsier:/bin/bash\n'
        'bare:x:1001:1001::/home/bare:/bin/sh\n';

    test('the GECOS name up to the first comma', () {
      expect(realNameFromPasswd(passwd, 'tarsier'), 'Tarsier Tester');
      expect(realNameFromPasswd(passwd, 'root'), 'root');
    });

    test('empty or missing', () {
      expect(realNameFromPasswd(passwd, 'bare'), '');
      expect(realNameFromPasswd(passwd, 'nobody'), isNull);
      expect(realNameFromPasswd('garbage', 'garbage'), isNull);
    });
  });
}
