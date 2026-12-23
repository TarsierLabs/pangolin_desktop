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

import 'package:flutter/widgets.dart';

/// The Tarsier palette. Every branded surface (logo, wallpapers, greeter,
/// boot splash, installer, window decorations) takes its colours from here
/// or from the values documented next to them in `docs/BRANDING.md`.
abstract final class TarsierColors {
  /// The brand green; also the default accent (dahlia_shared's `green`).
  static const Color green = Color(0xFF078D48);
  static const Color greenLight = Color(0xFF34C27A);
  static const Color greenPale = Color(0xFFBDEFD0);
  static const Color greenDark = Color(0xFF05592F);

  /// Dark backgrounds (greeter, boot splash, installer sidebar).
  static const Color forest = Color(0xFF0B2A1C);
  static const Color forestDeep = Color(0xFF04120B);

  /// The eyes: the one warm colour, kept to the logo.
  static const Color amber = Color(0xFFF6B93B);
  static const Color amberDeep = Color(0xFFE08E1B);
  static const Color pupil = Color(0xFF0B1F14);
  static const Color eyeWhite = Color(0xFFF4FFF7);
}

/// Logo geometry on a 256 × 256 grid. [paintTarsierLogo] and
/// [tarsierLogoSvg] both draw from these values, so the PNGs, the SVG and the
/// in-shell logo cannot drift apart.
abstract final class _Geo {
  static const double size = 256;
  static const double corner = 60;
  static const List<Offset> eyes = [Offset(86, 136), Offset(170, 136)];
  static const double eyeRadius = 50;
  static const double irisRadius = 37;
  static const double pupilRadius = 20;
  static const Offset glintOffset = Offset(11, -11);
  static const double glintRadius = 7;
  static const List<Offset> ears = [Offset(46, 58), Offset(210, 58)];
  static const double earRadius = 30;
  static const double innerEarRadius = 15;
  static const List<Offset> nose = [Offset(119, 190), Offset(137, 190), Offset(128, 201)];
}

/// Paints the logo into a [size] square at the canvas origin. With
/// [badge] false, only the face is drawn (for use on a green surface).
void paintTarsierLogo(Canvas canvas, double size, {bool badge = true}) {
  canvas.save();
  canvas.scale(size / _Geo.size);
  final Paint paint = Paint()..isAntiAlias = true;

  if (badge) {
    const Rect r = Rect.fromLTWH(0, 0, _Geo.size, _Geo.size);
    paint.shader = const LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [TarsierColors.greenLight, TarsierColors.greenDark],
    ).createShader(r);
    canvas.drawRRect(RRect.fromRectAndRadius(r, const Radius.circular(_Geo.corner)), paint);
    paint.shader = null;
  }

  for (final Offset ear in _Geo.ears) {
    canvas.drawCircle(ear, _Geo.earRadius, paint..color = TarsierColors.greenDark);
    canvas.drawCircle(ear, _Geo.innerEarRadius, paint..color = TarsierColors.green);
  }
  for (final Offset eye in _Geo.eyes) {
    canvas.drawCircle(eye, _Geo.eyeRadius, paint..color = TarsierColors.eyeWhite);
    paint.shader = const RadialGradient(colors: [TarsierColors.amber, TarsierColors.amberDeep])
        .createShader(Rect.fromCircle(center: eye, radius: _Geo.irisRadius));
    canvas.drawCircle(eye, _Geo.irisRadius, paint);
    paint.shader = null;
    canvas.drawCircle(eye, _Geo.pupilRadius, paint..color = TarsierColors.pupil);
    canvas.drawCircle(eye + _Geo.glintOffset, _Geo.glintRadius, paint..color = const Color(0xFFFFFFFF));
  }
  final Path nose = Path()..addPolygon(_Geo.nose, true);
  canvas.drawPath(
    nose,
    paint
      ..color = TarsierColors.pupil
      ..style = PaintingStyle.fill,
  );
  canvas.drawPath(
    nose,
    paint
      ..style = PaintingStyle.stroke
      ..strokeWidth = 5
      ..strokeJoin = StrokeJoin.round,
  );
  canvas.restore();
}

String _hex(Color c) => '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';
String _n(double v) => v == v.roundToDouble() ? v.toInt().toString() : v.toString();

/// The same logo as SVG (for the hicolor `scalable` icon and documents).
String tarsierLogoSvg({bool badge = true}) {
  final StringBuffer b = StringBuffer()
    ..writeln('<svg xmlns="http://www.w3.org/2000/svg" width="256" height="256" viewBox="0 0 256 256">')
    ..writeln('  <title>Tarsier</title>')
    ..writeln('  <defs>')
    ..writeln('    <linearGradient id="badge" x1="0" y1="0" x2="1" y2="1">')
    ..writeln('      <stop offset="0" stop-color="${_hex(TarsierColors.greenLight)}"/>')
    ..writeln('      <stop offset="1" stop-color="${_hex(TarsierColors.greenDark)}"/>')
    ..writeln('    </linearGradient>')
    ..writeln('    <radialGradient id="iris">')
    ..writeln('      <stop offset="0" stop-color="${_hex(TarsierColors.amber)}"/>')
    ..writeln('      <stop offset="1" stop-color="${_hex(TarsierColors.amberDeep)}"/>')
    ..writeln('    </radialGradient>')
    ..writeln('  </defs>');
  if (badge) {
    b.writeln('  <rect width="256" height="256" rx="${_n(_Geo.corner)}" fill="url(#badge)"/>');
  }
  void circle(Offset c, double r, String fill) =>
      b.writeln('  <circle cx="${_n(c.dx)}" cy="${_n(c.dy)}" r="${_n(r)}" fill="$fill"/>');
  for (final Offset ear in _Geo.ears) {
    circle(ear, _Geo.earRadius, _hex(TarsierColors.greenDark));
    circle(ear, _Geo.innerEarRadius, _hex(TarsierColors.green));
  }
  for (final Offset eye in _Geo.eyes) {
    circle(eye, _Geo.eyeRadius, _hex(TarsierColors.eyeWhite));
    circle(eye, _Geo.irisRadius, 'url(#iris)');
    circle(eye, _Geo.pupilRadius, _hex(TarsierColors.pupil));
    circle(eye + _Geo.glintOffset, _Geo.glintRadius, '#ffffff');
  }
  final String points = _Geo.nose.map((p) => '${_n(p.dx)},${_n(p.dy)}').join(' ');
  b
    ..writeln('  <polygon points="$points" fill="${_hex(TarsierColors.pupil)}" '
        'stroke="${_hex(TarsierColors.pupil)}" stroke-width="5" stroke-linejoin="round"/>')
    ..writeln('</svg>');
  return b.toString();
}

/// The Tarsier logo, drawn as vectors at any size.
class TarsierLogo extends StatelessWidget {
  final double size;
  final bool badge;

  const TarsierLogo({super.key, this.size = 48, this.badge = true});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Tarsier',
      image: true,
      child: CustomPaint(size: Size.square(size), painter: _TarsierLogoPainter(badge)),
    );
  }
}

class _TarsierLogoPainter extends CustomPainter {
  final bool badge;

  const _TarsierLogoPainter(this.badge);

  @override
  void paint(Canvas canvas, Size size) => paintTarsierLogo(canvas, size.shortestSide, badge: badge);

  @override
  bool shouldRepaint(_TarsierLogoPainter old) => old.badge != badge;
}

/// Logo plus the "Tarsier" wordmark, for welcome and about screens.
class TarsierLockup extends StatelessWidget {
  final double height;
  final Color? textColor;

  const TarsierLockup({super.key, this.height = 40, this.textColor});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        TarsierLogo(size: height),
        SizedBox(width: height * 0.3),
        ExcludeSemantics(
          child: Text(
            'Tarsier',
            style: TextStyle(
              fontSize: height * 0.72,
              fontWeight: FontWeight.w600,
              letterSpacing: -0.5,
              height: 1,
              color: textColor,
            ),
          ),
        ),
      ],
    );
  }
}
