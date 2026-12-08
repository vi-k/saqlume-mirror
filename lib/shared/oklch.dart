/// Colours in OKLCH: lightness, chroma and hue as the eye takes them, so
/// that two colours of one chroma look equally coloured, which sRGB's
/// numbers do not promise. See Björn Ottosson, «A perceptual color space
/// for image processing», 2020.
library;

import 'dart:math' as math;
import 'dart:ui';

/// A colour in OKLCH: [lightness] from 0 (black) to 1 (white), [chroma]
/// from 0 (grey) up, [hue] in radians.
typedef Oklch = ({double lightness, double chroma, double hue});

double _linear(double v) =>
    v <= 0.04045 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();

double _gamma(double v) => v <= 0.0031308
    ? 12.92 * v
    : 1.055 * math.pow(v, 1 / 2.4).toDouble() - 0.055;

double _cubeRoot(double v) =>
    v < 0 ? -math.pow(-v, 1 / 3).toDouble() : math.pow(v, 1 / 3).toDouble();

/// [colour] in OKLCH; its alpha is not looked at.
Oklch toOklch(Color colour) {
  final r = _linear(colour.r), g = _linear(colour.g), b = _linear(colour.b);
  final l = _cubeRoot(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b);
  final m = _cubeRoot(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b);
  final s = _cubeRoot(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b);
  final a = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s;
  final bb = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s;
  return (
    lightness: 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
    chroma: math.sqrt(a * a + bb * bb),
    hue: math.atan2(bb, a),
  );
}

/// The linear sRGB channels of [lightness], [chroma] and [hue], each
/// within 0 and 1 only when sRGB holds the colour.
(double, double, double) _linearOf(
  double lightness,
  double chroma,
  double hue,
) {
  final a = chroma * math.cos(hue), b = chroma * math.sin(hue);
  final l = math.pow(lightness + 0.3963377774 * a + 0.2158037573 * b, 3);
  final m = math.pow(lightness - 0.1055613458 * a - 0.0638541728 * b, 3);
  final s = math.pow(lightness - 0.0894841775 * a - 1.2914855480 * b, 3);
  return (
    4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
    -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
    -0.0041960699 * l - 0.7034186395 * m + 1.7076451353 * s,
  );
}

/// Whether sRGB, and so the screen, holds [lightness], [chroma] and [hue].
bool inSrgb(double lightness, double chroma, double hue) {
  const slack = 1e-6;
  final (r, g, b) = _linearOf(lightness, chroma, hue);
  return [r, g, b].every((v) => v >= -slack && v <= 1 + slack);
}

/// The opaque colour [lightness], [chroma] and [hue] name. Where sRGB does
/// not hold it, the chroma comes down until it does, the lightness and the
/// hue kept: a clipped channel would turn the hue.
Color fromOklch(double lightness, double chroma, double hue) {
  var held = chroma;
  if (!inSrgb(lightness, chroma, hue)) {
    var low = 0.0, high = chroma;
    for (var step = 0; step < 24; step++) {
      final mid = (low + high) / 2;
      if (inSrgb(lightness, mid, hue)) {
        low = mid;
      } else {
        high = mid;
      }
    }
    held = low;
  }
  final (r, g, b) = _linearOf(lightness, held, hue);
  double channel(double v) => _gamma(v.clamp(0.0, 1.0));
  return Color.from(
    alpha: 1,
    red: channel(r),
    green: channel(g),
    blue: channel(b),
  );
}
