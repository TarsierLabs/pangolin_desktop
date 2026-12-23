// Renders Tarsier's Flutter screens to PNG files for a visual check without
// a Linux machine: the login screen, the welcome card and Settings, with the
// real fonts, assets and theme.
//
//   flutter test tool/screenshots/render_screens_test.dart
//
// Output: build/screenshots/*.png (not committed). Screens that need a
// running system (the panel, the compositor, the boot splash) are not
// covered; check those on a VM.
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:dahlia_shared/dahlia_shared.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pangolin/components/overlays/welcome_overlay.dart';
import 'package:pangolin/core/accessibility/accessibility_prefs.dart';
import 'package:pangolin/core/accounts/accounts_client.dart';
import 'package:pangolin/greeter/greeter_app.dart';
import 'package:pangolin/services/app_window.dart';
import 'package:pangolin/services/audio.dart';
import 'package:pangolin/services/bluetooth.dart';
import 'package:pangolin/services/brightness.dart';
import 'package:pangolin/services/network.dart';
import 'package:pangolin/services/session.dart';
import 'package:pangolin/settings/backends.dart';
import 'package:pangolin/settings/settings_app.dart';
import 'package:pangolin/widgets/branding/tarsier_logo.dart';
import 'package:pangolin/widgets/branding/tarsier_theme.dart';

import '../../test/greeter/greeter_test.dart' as greeter;

const String outDir = 'build/screenshots';

/// Just enough of CustomizationService for the welcome card.
class _Customization extends CustomizationService {
  bool dark = false;

  @override
  bool get darkMode => dark;
  @override
  bool get showWelcomeScreen => true;
  @override
  ColorResource get accentColor => BuiltinColor.green.resource;
  @override
  void start() {}
  @override
  void stop() {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _CustomizationFactory extends ServiceFactory<CustomizationService> {
  final _Customization instance;
  const _CustomizationFactory(this.instance);
  @override
  CustomizationService build() => instance;
}

Future<void> loadFonts() async {
  final String root = Platform.environment['FLUTTER_ROOT'] ??
      File(Platform.resolvedExecutable).parent.parent.parent.parent.parent.parent.path;
  final String fonts = '$root/bin/cache/artifacts/material_fonts';
  Future<ByteData> read(String f) async => ByteData.sublistView(File('$fonts/$f').readAsBytesSync());
  final FontLoader roboto = FontLoader('Roboto');
  for (final String f in [
    'roboto-thin.ttf',
    'roboto-light.ttf',
    'roboto-regular.ttf',
    'roboto-medium.ttf',
    'roboto-bold.ttf',
  ]) {
    roboto.addFont(read(f));
  }
  await roboto.load();
  await (FontLoader('MaterialIcons')..addFont(read('materialicons-regular.otf'))).load();
  // zenit_ui's own font, as the app bundle registers it.
  final FontLoader inter = FontLoader('packages/zenit_ui/Inter');
  for (final FileSystemEntity f in Directory('packages/zenit_ui/lib/src/fonts').listSync()) {
    if (f.path.endsWith('.ttf')) inter.addFont(Future.value(ByteData.sublistView((f as File).readAsBytesSync())));
  }
  await inter.load();
}

final GlobalKey _boundary = GlobalKey();

Widget frame(Widget child) => RepaintBoundary(key: _boundary, child: child);

/// Lets images decode in real time, then writes the frame to [name].png.
Future<void> shoot(WidgetTester tester, String name) async {
  for (int i = 0; i < 3; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 400)));
    await tester.pump(const Duration(milliseconds: 300));
  }
  await tester.runAsync(() async {
    final RenderRepaintBoundary b = _boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final ui.Image image = await b.toImage();
    final ByteData? png = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    File('$outDir/$name.png')
      ..parent.createSync(recursive: true)
      ..writeAsBytesSync(png!.buffer.asUint8List());
  });
  // ignore: avoid_print
  print('wrote $outDir/$name.png');
}

void size(WidgetTester tester, Size s) {
  tester.view.physicalSize = s;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

void main() {
  final _Customization customization = _Customization();

  setUpAll(() async {
    await loadFonts();
    ServiceManager.registerService(_CustomizationFactory(customization));
    ServiceManager.registerService(const NetworkServiceFactory());
    ServiceManager.registerService(const BluetoothServiceFactory());
    ServiceManager.registerService(const AudioServiceFactory());
    ServiceManager.registerService(const BrightnessServiceFactory());
    ServiceManager.registerService(const SessionServiceFactory());
    await ServiceManager.startServices();
  });

  testWidgets('greeter: users', (tester) async {
    size(tester, const Size(1920, 1080));
    final greeter.Harness h = greeter.Harness(
      [greeter.secret()],
      users: const [
        UserAccount(path: '/u/1000', uid: 1000, userName: 'ana', realName: 'Ana Silva'),
        UserAccount(path: '/u/1001', uid: 1001, userName: 'jose', realName: 'José Rizal'),
      ],
    );
    await tester.pumpWidget(frame(GreeterApp(backend: h.backend)));
    await shoot(tester, 'greeter-users');
    await tester.tap(find.text('Ana Silva'));
    await shoot(tester, 'greeter-password');
  });

  for (final bool dark in [false, true]) {
    testWidgets('welcome card (${dark ? 'dark' : 'light'})', (tester) async {
      size(tester, const Size(800, 600));
      customization.dark = dark;
      await tester.pumpWidget(
        frame(
          MaterialApp(
            debugShowCheckedModeBanner: false,
            // As the shell (main.dart): the Tarsier theme with the accent.
            theme: tarsierTheme(
              brightness: dark ? Brightness.dark : Brightness.light,
              accent: TarsierColors.green,
            ),
            home: const Scaffold(
              backgroundColor: Color(0xFF555555),
              body: Center(child: WelcomeCard()),
            ),
          ),
        ),
      );
      await shoot(tester, 'welcome-${dark ? 'dark' : 'light'}');
    });
  }

  testWidgets('settings', (tester) async {
    size(tester, const Size(1100, 720));
    const MethodChannel channel = MethodChannel('io.tarsier/window-screenshots');
    await tester.pumpWidget(
      frame(SettingsApp(backends: SettingsBackends.none, window: AppWindow(channel: channel))),
    );
    await shoot(tester, 'settings');
  });

  for (final (String name, AccessibilityPrefs prefs) in [
    ('settings-accessibility', AccessibilityPrefs.defaults),
    ('settings-accessibility-large-contrast', const AccessibilityPrefs(textScale: 2.0, highContrast: true)),
  ]) {
    testWidgets(name, (tester) async {
      size(tester, const Size(1100, 720));
      final FixedAccessibilityStore store = FixedAccessibilityStore(prefs);
      const MethodChannel channel = MethodChannel('io.tarsier/window-screenshots');
      await tester.pumpWidget(
        frame(
          SettingsApp(
            backends: SettingsBackends(accessibility: store, screenReaderInstalled: true),
            initialPage: SettingsPageId.accessibility,
            window: AppWindow(channel: channel),
          ),
        ),
      );
      await shoot(tester, name);
      await store.close();
    });
  }
}
