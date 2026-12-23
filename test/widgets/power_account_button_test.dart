import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pangolin/widgets/power_account_button.dart';

void main() {
  testWidgets('PowerAccountMenuButton shows its label and fires onPressed',
      (tester) async {
    int taps = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => PowerAccountMenuButton(
              title: 'Restart',
              icon: Icons.replay_rounded,
              context: context,
              onPressed: () => taps++,
            ),
          ),
        ),
      ),
    );

    expect(find.text('Restart'), findsOneWidget);
    expect(find.byIcon(Icons.replay_rounded), findsOneWidget);

    await tester.tap(find.text('Restart'));
    expect(taps, 1);
  });
}
