import 'dart:io';

import 'package:dahlia_shared/dahlia_shared.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pangolin/core/wallpaper/local_wallpapers.dart';
import 'package:pangolin/widgets/branding/tarsier_logo.dart';

void main() {
  testWidgets('the logo paints at any size and is labelled', (tester) async {
    final SemanticsHandle semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      const Directionality(
        textDirection: TextDirection.ltr,
        child: Center(child: Column(children: [TarsierLogo(size: 16), TarsierLockup(height: 40)])),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(find.bySemanticsLabel('Tarsier'), findsWidgets);
    expect(tester.getSize(find.byType(TarsierLogo).first), const Size(16, 16));
    semantics.dispose();
  });

  test('the installed SVG icon matches the logo code', () {
    // Regenerate with: flutter test tool/branding/render_branding_test.dart
    final String svg = File('system/icons/hicolor/scalable/apps/tarsier.svg').readAsStringSync();
    expect(svg.replaceAll('\r\n', '\n'), tarsierLogoSvg());
    expect(svg, contains('viewBox="0 0 256 256"'));
  });

  test('every rendered icon size exists', () {
    for (final int s in [16, 24, 32, 48, 64, 128, 256, 512]) {
      expect(File('system/icons/hicolor/${s}x$s/apps/tarsier.png').existsSync(), isTrue, reason: '$s');
    }
  });

  test('bundled wallpapers exist and the default is Tarsier\'s', () {
    for (final String w in bundledWallpapers) {
      expect(File('assets/$w').existsSync(), isTrue, reason: w);
    }
    expect(Preference.wallpaper.defaultValue, 'image:dahlia#$defaultWallpaper');
    expect(Preference.accentColor.defaultValue, 'color:dahlia#green');
    expect(BuiltinColor.green.value, TarsierColors.green);
    expect(bundledOrDefault('images/wallpapers/lucerne.png'), defaultWallpaper);
    expect(bundledOrDefault(bundledWallpapers.last), bundledWallpapers.last);
  });

  test('tarsier-wallpaper falls back to the bundled default', () {
    final String script = File('system/libexec/tarsier-wallpaper').readAsStringSync();
    expect(script, contains('flutter_assets/assets/$defaultWallpaper'));
  });

  test('every asset path named in lib/ exists', () {
    final RegExp asset = RegExp(r"""['"](assets/[^'"$]+\.(?:png|jpg|svg|ttf))['"]""");
    final List<String> missing = [];
    for (final FileSystemEntity f in Directory('lib').listSync(recursive: true)) {
      if (f is! File || !f.path.endsWith('.dart')) continue;
      for (final RegExpMatch m in asset.allMatches(f.readAsStringSync())) {
        if (!File(m[1]!).existsSync()) missing.add('${f.path}: ${m[1]}');
      }
    }
    expect(missing, isEmpty);
  });
}
