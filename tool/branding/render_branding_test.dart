// Renders every branded image of Tarsier Desktop from code: the logo (PNG and
// SVG, from lib/widgets/branding/tarsier_logo.dart), the wallpapers, the
// icon theme, the boot splash, the installer and the web icons.
//
//   flutter test tool/branding/render_branding_test.dart
//
// The output is committed; run this again after changing the logo or the
// palette. Rendering is deterministic (fixed seeds). The wordmark uses the
// Roboto font that ships with the Flutter SDK (Apache-2.0).
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show FontLoader;
import 'package:flutter_test/flutter_test.dart';
import 'package:pangolin/widgets/branding/tarsier_logo.dart';

typedef Painter = void Function(Canvas canvas, double w, double h);

Future<Uint8List> render(String path, int w, int h, Painter paint) async {
  final ui.PictureRecorder recorder = ui.PictureRecorder();
  final Canvas canvas = Canvas(recorder);
  paint(canvas, w.toDouble(), h.toDouble());
  final ui.Image image = await recorder.endRecording().toImage(w, h);
  final ByteData? png = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  File(path)
    ..parent.createSync(recursive: true)
    ..writeAsBytesSync(png!.buffer.asUint8List());
  // ignore: avoid_print
  print('wrote $path ($w×$h, ${(png.lengthInBytes / 1024).round()} KiB)');
  return png.buffer.asUint8List();
}

/// A .ico holding PNG images (supported by every current browser).
void writeIco(String path, List<(int, Uint8List)> images) {
  final BytesBuilder b = BytesBuilder();
  final ByteData head = ByteData(6 + 16 * images.length);
  head
    ..setUint16(2, 1, Endian.little)
    ..setUint16(4, images.length, Endian.little);
  int offset = head.lengthInBytes;
  for (int i = 0; i < images.length; i++) {
    final (int size, Uint8List png) = images[i];
    final int e = 6 + 16 * i;
    head
      ..setUint8(e, size)
      ..setUint8(e + 1, size)
      ..setUint16(e + 4, 1, Endian.little)
      ..setUint16(e + 6, 32, Endian.little)
      ..setUint32(e + 8, png.length, Endian.little)
      ..setUint32(e + 12, offset, Endian.little);
    offset += png.length;
  }
  b.add(head.buffer.asUint8List());
  for (final (_, Uint8List png) in images) {
    b.add(png);
  }
  File(path).writeAsBytesSync(b.takeBytes());
}

Painter logo({bool badge = true}) => (c, w, h) => paintTarsierLogo(c, min(w, h), badge: badge);

/// Full-bleed square for maskable icons: the face sits in the safe zone.
void maskable(Canvas c, double w, double h) {
  final Rect r = Rect.fromLTWH(0, 0, w, h);
  c.drawRect(
    r,
    Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [TarsierColors.greenLight, TarsierColors.greenDark],
      ).createShader(r),
  );
  final double s = w * 0.72;
  c.save();
  c.translate((w - s) / 2, (h - s) / 2 + w * 0.02);
  paintTarsierLogo(c, s, badge: false);
  c.restore();
}

void text(Canvas c, String s, Offset at, double size, Color color, {FontWeight weight = FontWeight.w500}) {
  final TextPainter tp = TextPainter(
    text: TextSpan(
      text: s,
      style: TextStyle(fontFamily: 'Roboto', fontSize: size, fontWeight: weight, color: color, letterSpacing: -0.5),
    ),
    textDirection: TextDirection.ltr,
  )..layout();
  tp.paint(c, at - Offset(0, tp.height / 2));
}

void verticalGradient(Canvas c, double w, double h, List<Color> colors) {
  final Rect r = Rect.fromLTWH(0, 0, w, h);
  c.drawRect(
    r,
    Paint()
      ..shader =
          LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: colors).createShader(r),
  );
}

void glow(Canvas c, Offset at, double radius, Color color) {
  c.drawCircle(
    at,
    radius,
    Paint()
      ..shader = RadialGradient(colors: [color, color.withValues(alpha: 0)])
          .createShader(Rect.fromCircle(center: at, radius: radius)),
  );
}

/// Rolling layers of canopy, back (light, hazy) to front (dark).
void hills(Canvas c, double w, double h, Random r, List<Color> colors, {double top = 0.42, double step = 0.1}) {
  for (int i = 0; i < colors.length; i++) {
    final double base = h * (top + step * i);
    final List<(double, double, double)> waves = [
      for (int k = 0; k < 3; k++)
        (h * (0.012 + r.nextDouble() * 0.03), 1 + r.nextDouble() * (2 + k * 2), r.nextDouble() * 2 * pi),
    ];
    final Path p = Path()..moveTo(0, h);
    for (double x = 0; x <= w + 1; x += w / 240) {
      double y = base;
      for (final (double a, double f, double ph) in waves) {
        y += a * sin(2 * pi * f * x / w + ph);
      }
      p.lineTo(x, y);
    }
    p
      ..lineTo(w, h)
      ..close();
    c.drawPath(p, Paint()..color = colors[i]);
  }
}

void fireflies(Canvas c, double w, double h, Random r, int count, Color color) {
  final double unit = w / 1920;
  for (int i = 0; i < count; i++) {
    final Offset at = Offset(r.nextDouble() * w, h * (0.35 + r.nextDouble() * 0.5));
    final double size = unit * (1.5 + r.nextDouble() * 3.5);
    final Paint p = Paint()..color = color.withValues(alpha: 0.35 + r.nextDouble() * 0.5);
    c.drawCircle(
        at,
        size * 3,
        Paint()
          ..color = p.color.withValues(alpha: p.color.a * 0.25)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, size * 2.5));
    c.drawCircle(at, size, p);
  }
}

Path leafPath(double l) => Path()
  ..moveTo(0, 0)
  ..cubicTo(l * 0.25, -l * 0.33, l * 0.72, -l * 0.3, l, 0)
  ..cubicTo(l * 0.72, l * 0.3, l * 0.25, l * 0.33, 0, 0)
  ..close();

void leaf(Canvas c, Offset at, double angle, double l, Color from, Color to, double alpha) {
  c.save();
  c.translate(at.dx, at.dy);
  c.rotate(angle);
  final Path p = leafPath(l);
  c.drawShadow(p, Colors.black, l * 0.04, false);
  c.drawPath(
    p,
    Paint()
      ..shader = LinearGradient(colors: [from.withValues(alpha: alpha), to.withValues(alpha: alpha)])
          .createShader(Rect.fromLTWH(0, -l * 0.3, l, l * 0.6)),
  );
  final Paint vein = Paint()
    ..color = Colors.white.withValues(alpha: 0.18 * alpha)
    ..style = PaintingStyle.stroke
    ..strokeWidth = l * 0.008
    ..strokeCap = StrokeCap.round;
  c.drawLine(Offset(l * 0.02, 0), Offset(l * 0.94, 0), vein);
  for (int i = 1; i <= 6; i++) {
    final double x = l * i / 7.5;
    final double side = l * 0.17 * sin(pi * x / l);
    c.drawLine(Offset(x, 0), Offset(x + side * 0.9, -side), vein);
    c.drawLine(Offset(x, 0), Offset(x + side * 0.9, side), vein);
  }
  c.restore();
}

void canopyDark(Canvas c, double w, double h) {
  final Random r = Random(7);
  verticalGradient(c, w, h, const [Color(0xFF0E3524), TarsierColors.forest, TarsierColors.forestDeep]);
  glow(c, Offset(w * 0.72, h * 0.3), w * 0.45, TarsierColors.greenLight.withValues(alpha: 0.35));
  glow(c, Offset(w * 0.72, h * 0.3), w * 0.08, TarsierColors.greenPale.withValues(alpha: 0.35));
  hills(c, w, h, r, const [
    Color(0x8C2E9E62),
    Color(0xA61E7A4B),
    Color(0xCC145C38),
    Color(0xE60C412A),
    Color(0xFF07291A),
    Color(0xFF041A10),
  ]);
  fireflies(c, w, h, r, 70, const Color(0xFFD8F79B));
}

void canopyLight(Canvas c, double w, double h) {
  final Random r = Random(11);
  verticalGradient(c, w, h, const [Color(0xFFF2FBF4), Color(0xFFDDF2E3), Color(0xFFBFE6CB)]);
  glow(c, Offset(w * 0.28, h * 0.28), w * 0.4, Colors.white.withValues(alpha: 0.8));
  hills(c, w, h, r, const [
    Color(0x80A9DDBA),
    Color(0x9978C795),
    Color(0xB34DB073),
    Color(0xD92E9A5B),
    Color(0xFF168048),
    Color(0xFF0B6436),
  ]);
}

void leaves(Canvas c, double w, double h) {
  final Random r = Random(23);
  verticalGradient(c, w, h, const [Color(0xFF0D3A26), Color(0xFF082619), TarsierColors.forestDeep]);
  glow(c, Offset(w * 0.5, h * 0.55), w * 0.5, TarsierColors.green.withValues(alpha: 0.35));
  final List<(Color, Color)> shades = [
    (TarsierColors.greenLight, TarsierColors.greenDark),
    (const Color(0xFF6FD39A), TarsierColors.green),
    (TarsierColors.green, const Color(0xFF033D20)),
    (const Color(0xFF9BE3B5), const Color(0xFF1E8C50)),
  ];
  // Leaves reach in from the edges and leave the middle calm.
  for (int i = 0; i < 26; i++) {
    final bool left = i.isEven;
    final double y = h * (r.nextDouble() * 1.1 - 0.05);
    final Offset at = Offset(left ? -w * 0.06 + r.nextDouble() * w * 0.08 : w * 1.06 - r.nextDouble() * w * 0.08, y);
    final double angle = (left ? 0 : pi) + (r.nextDouble() - 0.5) * 1.3;
    final double length = w * (0.16 + r.nextDouble() * 0.2);
    final (Color, Color) s = shades[r.nextInt(shades.length)];
    leaf(c, at, angle, length, s.$1, s.$2, 0.75 + r.nextDouble() * 0.25);
  }
  fireflies(c, w, h, r, 30, const Color(0xFFD8F79B));
}

/// The Chocolate Hills of Bohol, home of the Philippine tarsier: rows of
/// rounded haystack hills, green with chocolate-brown tops, fading into the
/// morning mist.
void bohol(Canvas c, double w, double h) {
  final Random r = Random(31);
  // Dawn sky, warm at the horizon.
  verticalGradient(c, w, h, const [Color(0xFFBFE3D2), Color(0xFFE4F0D8), Color(0xFFF7E6BE), Color(0xFFF3D9A4)]);
  glow(c, Offset(w * 0.3, h * 0.44), w * 0.35, const Color(0xFFFFF4D6));
  glow(c, Offset(w * 0.3, h * 0.44), w * 0.05, const Color(0xFFFFFBEF));

  // A far ridge.
  hills(c, w, h, r, const [Color(0x6688B59A), Color(0x8070A386)], top: 0.4, step: 0.04);

  const Color mist = Color(0xFFF1EBD3);
  const List<Color> greens = [Color(0xFF6E9A3E), Color(0xFF5C8A35), Color(0xFF7FA548), Color(0xFF4F7D2F)];
  const List<Color> chocolates = [Color(0xFF8A5A2E), Color(0xFF9A6B3A), Color(0xFF7A4E28)];
  const Color groundGreen = Color(0xFF4A7A2C);
  const int rows = 11;
  for (int row = 0; row < rows; row++) {
    final double depth = row / (rows - 1); // 0 = far, 1 = near
    final double base = h * (0.5 + 0.42 * pow(depth, 1.25));
    final double size = w * (0.03 + 0.08 * depth * depth);
    final double haze = 0.8 * pow(1 - depth, 1.4).toDouble(); // far rows melt into the mist

    // Hills of this row, scattered and overlapping, front ones last.
    final List<(double, double, double, double)> row_ = [];
    double x = -size * r.nextDouble();
    while (x < w + size) {
      final double hillW = size * (0.8 + r.nextDouble() * 0.5);
      row_.add((x, hillW, hillW * (0.45 + r.nextDouble() * 0.15), base + r.nextDouble() * size * 0.45));
      x += hillW * (0.45 + r.nextDouble() * 0.7);
    }
    row_.sort((a, b) => a.$4.compareTo(b.$4));
    for (final (double hx, double hillW, double hillH, double baseY) in row_) {
      final Color green = greens[r.nextInt(greens.length)];
      // Chocolate tops show more in the near rows.
      final double brown = (0.2 + r.nextDouble() * 0.5) * (0.6 + 0.4 * depth);
      final Color top = Color.lerp(green, chocolates[r.nextInt(chocolates.length)], brown)!;
      final double foot = baseY + hillH * 0.25; // runs under the ground
      final Path p = Path()
        ..moveTo(hx - hillW / 2, foot)
        ..cubicTo(hx - hillW * 0.3, foot, hx - hillW * 0.24, baseY - hillH, hx, baseY - hillH)
        ..cubicTo(hx + hillW * 0.24, baseY - hillH, hx + hillW * 0.3, foot, hx + hillW / 2, foot)
        ..close();
      final Rect bounds = Rect.fromLTRB(hx - hillW / 2, baseY - hillH, hx + hillW / 2, foot);
      c.drawPath(
        p,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color.lerp(top, mist, haze)!, Color.lerp(groundGreen, mist, haze)!],
          ).createShader(bounds),
      );
      // Morning light from the left, shade on the right.
      c.drawPath(
        p,
        Paint()
          ..shader = LinearGradient(
            colors: [
              const Color(0xFFFFF1C9).withValues(alpha: 0.25 * (1 - haze)),
              const Color(0x00000000),
              const Color(0xFF1B2E12).withValues(alpha: 0.3 * (1 - haze)),
            ],
            stops: const [0, 0.45, 1],
          ).createShader(bounds),
      );
    }

    // Rolling ground with a soft edge hides the feet of the hills.
    final double groundTop = base + size * 0.5;
    final double phase = r.nextDouble() * 2 * pi;
    final Path ground = Path()..moveTo(0, h);
    for (double gx = 0; gx <= w + 1; gx += w / 160) {
      ground.lineTo(gx, groundTop + size * 0.12 * sin(phase + 2 * pi * 3 * gx / w));
    }
    ground
      ..lineTo(w, h)
      ..close();
    c.drawPath(
      ground,
      Paint()
        ..color = Color.lerp(groundGreen, mist, haze)!
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, size * 0.12),
    );
    // A thin veil of mist at the hill feet, strongest far away.
    final Rect band = Rect.fromLTRB(0, groundTop - size * 0.6, w, groundTop + size * 0.3);
    c.drawRect(
      band,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [mist.withValues(alpha: 0), mist.withValues(alpha: 0.35 * (1 - depth)), mist.withValues(alpha: 0)],
        ).createShader(band),
    );
  }
  // Jungle in the foreground.
  hills(c, w, h, r, const [Color(0xFF2E5A24), Color(0xFF1E4219), Color(0xFF12301A)], top: 0.9, step: 0.035);
  for (int i = 0; i < 18; i++) {
    final bool left = i.isEven;
    final Offset at =
        Offset(left ? r.nextDouble() * w * 0.18 : w - r.nextDouble() * w * 0.18, h * (0.92 + r.nextDouble() * 0.1));
    final double angle = (left ? -pi * 0.35 : -pi * 0.65) + (r.nextDouble() - 0.5) * 0.8;
    leaf(c, at, angle, w * (0.06 + r.nextDouble() * 0.06), const Color(0xFF3E7A2E), const Color(0xFF173A16), 0.95);
  }
}

void installerWelcome(Canvas c, double w, double h) {
  final double logo = h * 0.6;
  final double y = (h - logo) / 2;
  c.save();
  c.translate(w * 0.12, y);
  paintTarsierLogo(c, logo);
  c.restore();
  text(c, 'Tarsier', Offset(w * 0.12 + logo * 1.22, h / 2), h * 0.3, TarsierColors.forest, weight: FontWeight.w600);
}

void progress(Canvas c, double w, double h, List<Color> colors) {
  final Rect r = Rect.fromLTWH(0, 0, w, h);
  c.drawRRect(
    RRect.fromRectAndRadius(r, Radius.circular(h / 2)),
    Paint()..shader = LinearGradient(colors: colors).createShader(r),
  );
}

Future<void> loadRoboto() async {
  final String root = Platform.environment['FLUTTER_ROOT'] ??
      File(Platform.resolvedExecutable).parent.parent.parent.parent.parent.parent.path;
  final FontLoader loader = FontLoader('Roboto');
  for (final String face in ['roboto-medium.ttf', 'roboto-bold.ttf', 'roboto-regular.ttf']) {
    final File f = File('$root/bin/cache/artifacts/material_fonts/$face');
    loader.addFont(Future.value(ByteData.sublistView(f.readAsBytesSync())));
  }
  await loader.load();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('render branding', () async {
    await loadRoboto();

    // Logo.
    File('system/icons/hicolor/scalable/apps/tarsier.svg')
      ..parent.createSync(recursive: true)
      ..writeAsStringSync(tarsierLogoSvg());
    await render('assets/images/logos/tarsier.png', 512, 512, logo());
    final Map<int, Uint8List> icons = {};
    for (final int s in [16, 24, 32, 48, 64, 128, 256, 512]) {
      icons[s] = await render('system/icons/hicolor/${s}x$s/apps/tarsier.png', s, s, logo());
    }

    // Wallpapers (4K, scaled down by the shell and swaybg as needed).
    await render('assets/images/wallpapers/tarsier-canopy.png', 3840, 2160, canopyDark);
    await render('assets/images/wallpapers/tarsier-canopy-light.png', 3840, 2160, canopyLight);
    await render('assets/images/wallpapers/tarsier-leaves.png', 3840, 2160, leaves);
    await render('assets/images/wallpapers/tarsier-bohol.png', 3840, 2160, bohol);

    // Boot splash.
    await render('system/plymouth/tarsier/logo.png', 128, 128, logo());
    await render('system/plymouth/tarsier/progress-box.png', 280, 6,
        (c, w, h) => progress(c, w, h, [const Color(0x33FFFFFF), const Color(0x33FFFFFF)]));
    await render('system/plymouth/tarsier/progress-bar.png', 280, 6,
        (c, w, h) => progress(c, w, h, [TarsierColors.green, TarsierColors.greenLight]));

    // Installer.
    const String calamares = 'distro/live/config/includes.chroot/etc/calamares/branding/tarsier';
    await render('$calamares/logo.png', 256, 256, logo());
    await render('$calamares/welcome.png', 640, 240, installerWelcome);

    // Web demo.
    await render('web/favicon.png', 16, 16, logo());
    writeIco('web/favicon.ico', [
      for (final int s in [16, 32, 48]) (s, icons[s]!)
    ]);
    await render('web/icons/Icon-192.png', 192, 192, logo());
    await render('web/icons/Icon-512.png', 512, 512, logo());
    await render('web/icons/Icon-maskable-192.png', 192, 192, maskable);
    await render('web/icons/Icon-maskable-512.png', 512, 512, maskable);
  }, timeout: const Timeout(Duration(minutes: 5)));
}
