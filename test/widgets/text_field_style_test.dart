import 'package:flutter_test/flutter_test.dart';
import 'package:pangolin/widgets/branding/tarsier_theme.dart';
import 'package:zenit_ui/zenit_ui.dart';

InputDecoration _decorationOf(WidgetTester tester) =>
    tester.widget<InputDecorator>(find.byType(InputDecorator)).decoration;

Future<void> _pump(WidgetTester tester, Widget field, {bool highContrast = false}) => tester.pumpWidget(
      MaterialApp(
        theme: tarsierTheme(highContrast: highContrast),
        home: Scaffold(body: Center(child: SizedBox(width: 300, child: field))),
      ),
    );

void _expectFilledBox(InputDecoration d, {required bool outlined}) {
  expect(d.filled, isTrue);
  expect(d.floatingLabelBehavior, FloatingLabelBehavior.never);
  for (final InputBorder? b in [d.border, d.enabledBorder, d.focusedBorder]) {
    expect(b, isA<OutlineInputBorder>(), reason: 'no underline');
  }
  expect(d.enabledBorder!.borderSide.style, outlined ? BorderStyle.solid : BorderStyle.none);
  expect(d.focusedBorder!.borderSide.width, 2, reason: 'focus stays visible');
}

/// How many of the Texts reading [text] are actually visible: not inside a
/// faded-out label or hint.
int _visible(String text) => find.text(text).evaluate().where((Element e) {
      bool shown = true;
      e.visitAncestorElements((Element a) {
        final Widget w = a.widget;
        if (w is AnimatedOpacity && w.opacity == 0) shown = false;
        if (w is FadeTransition && w.opacity.value == 0) shown = false;
        return shown && w is! TextField;
      });
      return shown;
    }).length;

void main() {
  // With a never-floating label, Flutter hides the label while the field has
  // focus. Found on the VM: the autofocused login field was an empty box.
  // The fields therefore also give the same text as hintText.
  testWidgets('a focused empty field still shows its placeholder', (tester) async {
    await _pump(
      tester,
      const TextField(autofocus: true, decoration: InputDecoration(labelText: 'Password', hintText: 'Password')),
    );
    await tester.pumpAndSettle();
    expect(_visible('Password'), 1);

    await tester.enterText(find.byType(TextField), 'x');
    await tester.pumpAndSettle();
    expect(_visible('Password'), 0, reason: 'the placeholder goes once there is text');
  });

  testWidgets('TextField is a filled box with an inline label', (tester) async {
    await _pump(tester, const TextField(decoration: InputDecoration(labelText: 'Password')));
    _expectFilledBox(_decorationOf(tester), outlined: false);
  });

  testWidgets('ZenitTextField looks the same as TextField', (tester) async {
    await _pump(tester, const ZenitTextField(decoration: InputDecoration(labelText: 'Search')));
    _expectFilledBox(_decorationOf(tester), outlined: false);
  });

  testWidgets('high contrast keeps an outline on the resting box', (tester) async {
    await _pump(tester, const TextField(decoration: InputDecoration(labelText: 'Name')), highContrast: true);
    _expectFilledBox(_decorationOf(tester), outlined: true);
  });

  testWidgets('a password field keeps its name for screen readers after typing', (tester) async {
    final SemanticsHandle handle = tester.ensureSemantics();
    await _pump(tester, const TextField(obscureText: true, decoration: InputDecoration(labelText: 'Password')));
    await tester.enterText(find.byType(TextField), 'secret');
    await tester.pump();
    expect(find.bySemanticsLabel(RegExp('Password')), findsOneWidget);
    handle.dispose();
  });
}
