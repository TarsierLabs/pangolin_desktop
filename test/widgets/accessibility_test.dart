/*
Copyright 2026 The Tarsier Desktop Authors

Licensed under the Apache License, Version 2.0 (the "License");
you may not use this file except in compliance with the License.
You may obtain a copy of the License at

    http://www.apache.org/licenses/LICENSE-2.0

Unless required by applicable law or agreed to in writing, software
distributed under the License is distributed on an "AS IS" BASIS,
WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
See the License for the specific language governing permissions and
limitations under the License.
*/

import 'package:dahlia_shared/dahlia_shared.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pangolin/core/accessibility/accessibility_prefs.dart';
import 'package:pangolin/settings/backends.dart';
import 'package:pangolin/settings/pages/accessibility_page.dart';
import 'package:pangolin/widgets/accessibility_scope.dart';
import 'package:pangolin/widgets/branding/tarsier_logo.dart';
import 'package:pangolin/widgets/branding/tarsier_theme.dart';

void main() {
  group('contrast', () {
    test('contrastRatio is the WCAG ratio', () {
      expect(contrastRatio(Colors.black, Colors.white), closeTo(21, 0.01));
      expect(contrastRatio(Colors.white, Colors.white), 1);
      expect(contrastRatio(Colors.white, Colors.black), contrastRatio(Colors.black, Colors.white));
    });

    // The colours on accent buttons and accent text in each theme.
    void expectReadable(ThemeData theme, double minimum, String what) {
      final ColorScheme cs = theme.colorScheme;
      expect(contrastRatio(cs.onPrimary, cs.primary), greaterThanOrEqualTo(minimum), reason: '$what: text on accent');
      expect(contrastRatio(cs.primary, cs.surface), greaterThanOrEqualTo(minimum), reason: '$what: accent on surface');
      expect(
        contrastRatio(cs.primary, theme.scaffoldBackgroundColor),
        greaterThanOrEqualTo(minimum),
        reason: '$what: accent on background',
      );
      expect(contrastRatio(cs.onSurface, cs.surface), greaterThanOrEqualTo(minimum), reason: '$what: body text');
    }

    for (final BuiltinColor color in BuiltinColor.values) {
      for (final Brightness b in Brightness.values) {
        test('${color.name} accent, ${b.name}: AA, and AAA in high contrast', () {
          expectReadable(tarsierTheme(brightness: b, accent: color.value), minTextContrast, 'normal');
          expectReadable(
            tarsierTheme(brightness: b, accent: color.value, highContrast: true),
            highContrastMinimum,
            'high contrast',
          );
        });
      }
    }

    test('the brand green is kept where it already passes and only darkened or lightened', () {
      final Color light = accessibleAccent(TarsierColors.green, Brightness.light);
      final Color dark = accessibleAccent(TarsierColors.green, Brightness.dark);
      expect(HSLColor.fromColor(light).hue, closeTo(HSLColor.fromColor(TarsierColors.green).hue, 1));
      expect(HSLColor.fromColor(dark).hue, closeTo(HSLColor.fromColor(TarsierColors.green).hue, 1));
      expect(dark.computeLuminance(), greaterThan(TarsierColors.green.computeLuminance()));
    });

    test('an accent that already passes is returned unchanged', () {
      const Color deep = Color(0xFF05592F);
      expect(accessibleAccent(deep, Brightness.light), deep);
    });

    test('high contrast surfaces are black or white', () {
      expect(tarsierTheme(brightness: Brightness.dark, highContrast: true).colorScheme.surface, Colors.black);
      expect(tarsierTheme(highContrast: true).colorScheme.surface, Colors.white);
    });
  });

  group('AccessibilityScope', () {
    Widget app(FixedAccessibilityStore store, Widget home) => AccessibilityScope(
          store: store,
          child: Builder(
            builder: (context) => MaterialApp(
              theme: AccessibilityScope.themeOf(context),
              builder: accessibilityBuilder,
              home: home,
            ),
          ),
        );

    testWidgets('applies text size, reduced motion and high contrast', (tester) async {
      final store = FixedAccessibilityStore(
        const AccessibilityPrefs(textScale: 2.0, reduceMotion: true, highContrast: true),
      );
      late BuildContext inner;
      await tester.pumpWidget(app(store, Builder(builder: (c) {
        inner = c;
        return const SizedBox();
      })));
      await tester.pump();
      expect(MediaQuery.textScalerOf(inner), const TextScaler.linear(2.0));
      expect(MediaQuery.disableAnimationsOf(inner), isTrue);
      expect(MediaQuery.highContrastOf(inner), isTrue);
      expect(motionDuration(inner, const Duration(milliseconds: 200)), Duration.zero);
      expect(Theme.of(inner).colorScheme.surface, Colors.white);
      await store.close();
    });

    testWidgets('follows changes made elsewhere', (tester) async {
      final store = FixedAccessibilityStore();
      late BuildContext inner;
      await tester.pumpWidget(app(store, Builder(builder: (c) {
        inner = c;
        return const SizedBox();
      })));
      await tester.pump();
      expect(MediaQuery.textScalerOf(inner), TextScaler.noScaling);
      expect(motionDuration(inner, const Duration(milliseconds: 200)), const Duration(milliseconds: 200));

      store.changeExternally(const AccessibilityPrefs(textScale: 1.5));
      await tester.pump();
      await tester.pump();
      expect(MediaQuery.textScalerOf(inner), const TextScaler.linear(1.5));
      await store.close();
    });

    testWidgets('without a scope the defaults apply', (tester) async {
      late BuildContext inner;
      await tester.pumpWidget(Builder(builder: (c) {
        inner = c;
        return const SizedBox();
      }));
      expect(AccessibilityScope.of(inner), AccessibilityPrefs.defaults);
    });
  });

  group('Settings › Accessibility', () {
    Future<void> pumpPage(
      WidgetTester tester,
      FixedAccessibilityStore store, {
      bool orca = true,
      Brightness brightness = Brightness.light,
    }) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        AccessibilityScope(
          store: store,
          child: Builder(
            builder: (context) => MaterialApp(
              theme: AccessibilityScope.themeOf(context, brightness: brightness),
              builder: accessibilityBuilder,
              home: SettingsScope(
                backends: SettingsBackends(accessibility: store, screenReaderInstalled: orca),
                child: const Scaffold(body: AccessibilityPage()),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      // The stored values arrive after the first frame; let the buttons'
      // colour transitions finish before anything is measured.
      await tester.pump(const Duration(milliseconds: 500));
    }

    testWidgets('switches write the GSettings keys and the page follows', (tester) async {
      final store = FixedAccessibilityStore();
      await pumpPage(tester, store);

      await tester.tap(find.text('High contrast'));
      await tester.pump();
      await tester.pump();
      expect(store.prefs.highContrast, isTrue);
      expect(tester.widget<SwitchListTile>(find.widgetWithText(SwitchListTile, 'High contrast')).value, isTrue);

      await tester.tap(find.text('Reduce motion'));
      await tester.pump();
      expect(store.prefs.reduceMotion, isTrue);

      await tester.tap(find.text('Screen reader').last);
      await tester.pump();
      expect(store.prefs.screenReader, isTrue);

      await tester.tap(find.text('150%'));
      await tester.pump();
      await tester.pump();
      expect(store.prefs.textScale, 1.5);
      expect(store.saved.last,
          const AccessibilityPrefs(textScale: 1.5, highContrast: true, reduceMotion: true, screenReader: true));
      await store.close();
    });

    testWidgets('a text size set elsewhere is shown as it is', (tester) async {
      final store = FixedAccessibilityStore(const AccessibilityPrefs(textScale: 1.1));
      await pumpPage(tester, store);
      expect(find.text('110%'), findsOneWidget);
      await store.close();
    });

    testWidgets('says what is missing', (tester) async {
      final store = FixedAccessibilityStore()..available = false;
      await pumpPage(tester, store);
      expect(find.textContaining('gsettings-desktop-schemas'), findsOneWidget);
      expect(find.byType(Switch), findsNothing);
      await store.close();

      final withoutOrca = FixedAccessibilityStore();
      await pumpPage(tester, withoutOrca, orca: false);
      expect(find.textContaining('Orca screen reader is not installed'), findsOneWidget);
      expect(find.widgetWithText(SwitchListTile, 'Screen reader'), findsNothing);
      await withoutOrca.close();
    });

    for (final (String name, AccessibilityPrefs prefs, Brightness b) in [
      ('light', AccessibilityPrefs.defaults, Brightness.light),
      ('dark', AccessibilityPrefs.defaults, Brightness.dark),
      ('high contrast', const AccessibilityPrefs(highContrast: true), Brightness.dark),
      ('large text', const AccessibilityPrefs(textScale: 2.0), Brightness.light),
    ]) {
      testWidgets('meets the text contrast and labelled tap target guidelines ($name)', (tester) async {
        final SemanticsHandle semantics = tester.ensureSemantics();
        final store = FixedAccessibilityStore(prefs);
        await pumpPage(tester, store, brightness: b);
        await expectLater(tester, meetsGuideline(textContrastGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        await store.close();
        semantics.dispose();
      });
    }
  });
}
