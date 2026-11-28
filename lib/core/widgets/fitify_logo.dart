import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../theme/app_colors.dart';

/// The Fitify mark: a dumbbell whose bar is an italic "F".
///
/// Drawn as vector geometry so it stays sharp at any size. The geometry is the
/// same as `branding/fitify_mark.svg` (a 200 x 80 box), which is the master the
/// app icons are rendered from. Keep the two in sync.
///
/// The plates follow the theme (navy on light, near-white on dark) unless
/// [onDark] forces one; the F always keeps its blue gradient.
class FitifyLogo extends StatelessWidget {
  const FitifyLogo({super.key, this.width = 120, this.onDark});

  final double width;

  /// Force the plate colour: true for a dark background, false for light.
  /// Null follows [AppColors.isDark].
  final bool? onDark;

  static const double aspect = 200 / 80;

  @override
  Widget build(BuildContext context) {
    final dark = onDark ?? AppColors.isDark;
    return Semantics(
      label: 'Fitify',
      image: true,
      child: SizedBox(
        width: width,
        height: width / aspect,
        child: CustomPaint(
          painter: _FitifyMarkPainter(
            dark ? AppColors.brandPlatesDark : AppColors.brandPlatesLight,
          ),
        ),
      ),
    );
  }
}

/// The app icon as a widget: the mark on the light icon tile, with the iOS
/// corner ratio and a soft shadow. Same look on light and dark screens, like a
/// home-screen icon.
class FitifyAppIcon extends StatelessWidget {
  const FitifyAppIcon({super.key, this.size = 88});

  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: AppColors.brandTile,
        ),
        borderRadius: BorderRadius.circular(size * 0.2237),
        boxShadow: [
          BoxShadow(
            color: AppColors.shadowTint.withValues(alpha: 0.18),
            blurRadius: size * 0.25,
            offset: Offset(0, size * 0.08),
          ),
        ],
      ),
      alignment: Alignment.center,
      child: FitifyLogo(width: size * 0.8, onDark: false),
    );
  }
}

class _FitifyMarkPainter extends CustomPainter {
  _FitifyMarkPainter(this.plates);

  final List<Color> plates;

  // Rects in SVG user space (x, y, w, h, radius). The view box starts at (20, 10).
  static const _plateRects = <List<double>>[
    [28, 37, 10, 26, 4],
    [44, 28, 12, 44, 4.8],
    [62, 18, 14, 64, 5.6],
    [80, 46, 13, 8, 4],
    [145, 46, 15, 8, 4],
    [164, 18, 14, 64, 5.6],
    [184, 28, 12, 44, 4.8],
    [202, 37, 10, 26, 4],
  ];
  static const _fRects = <List<double>>[
    [101, 18, 15, 64, 3.5],
    [101, 18, 42, 14, 3.5],
    [101, 44, 35, 12, 3.5],
  ];

  static RRect _rr(List<double> r) => RRect.fromRectAndRadius(
        Rect.fromLTWH(r[0], r[1], r[2], r[3]),
        Radius.circular(r[4]),
      );

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 200, size.height / 80);
    canvas.translate(-20, -10);

    // Each plate has its own top-to-bottom gradient, like the SVG's
    // objectBoundingBox gradient.
    final platePaint = Paint();
    for (final r in _plateRects) {
      platePaint.shader = ui.Gradient.linear(
        Offset(r[0], r[1]),
        Offset(r[0], r[1] + r[3]),
        plates,
      );
      canvas.drawRRect(_rr(r), platePaint);
    }

    // The F: skewed -12 degrees about (120, 50), with one gradient across the
    // whole letter so the three rects read as a single shape.
    canvas.translate(120, 50);
    canvas.transform(
      (Matrix4.identity()..setEntry(0, 1, math.tan(-12 * math.pi / 180)))
          .storage,
    );
    canvas.translate(-120, -50);
    final fPath = Path();
    for (final r in _fRects) {
      fPath.addRRect(_rr(r));
    }
    canvas.drawPath(
      fPath,
      Paint()
        ..shader = ui.Gradient.linear(
          const Offset(140, 16),
          const Offset(104, 84),
          AppColors.brandF,
          const [0, 0.5, 1],
        ),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_FitifyMarkPainter old) => old.plates != plates;
}
