import 'package:flutter/widgets.dart';

import '../../shared/window_measure.dart';
import 'section_colours.dart';

/// The colour of [platform]'s sign on a bright row: the head green, the
/// owner's «Г» of 2026-11-06 in teal and then «сделай значок Android
/// позеленее», and the apple gold, his «сделай значок iPhone золотистым» the
/// same day. The gold is metallic gold on the dark ground and
/// the same gone dark on the light one, 4.5 from it as the sections' hues.
Color platformColour(DevicePlatform platform, Brightness ground) =>
    switch (platform) {
      DevicePlatform.android => sectionHueColour(SectionHue.green, ground),
      DevicePlatform.apple =>
        ground == Brightness.dark
            ? const Color(0xFFD4AF37)
            : const Color(0xFF8A6D1C),
    };

/// Which of the two phone platforms a row of the devices block is about.
enum DevicePlatform {
  /// An Android phone, on the cable or the network, or an emulator.
  android,

  /// An iPhone, attached or remembered, or a simulator of this Mac.
  apple,
}

/// The platform of a phone, in a column between its mark and its name:
/// Android's robot head or Apple's apple.
///
/// By the owner's word of 2026-11-06, «давай сделаем какой-то значок, чтобы
/// отделять Android от iPhone. значок показываем, только если оба типа
/// в панели. значок идёт вторым рядом со значком состояния». The two
/// platforms' own pictures rather than ours, as the programs' signs of
/// [VendorMark] were after he sent ours back, «не похожи»: both are Simple
/// Icons' paths (CC0), line for line.
class PlatformMark extends StatelessWidget {
  const PlatformMark(
    this.platform, {
    super.key,
    required this.color,
    this.size,
  });

  final DevicePlatform platform;
  final Color color;

  /// The side of the square the sign stands in; 12 on a row, the width of
  /// the column. The sign is smaller than the square and stands on its
  /// [_baseline] — see [_PlatformPainter].
  final double? size;

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: Size.square(WindowMeasure.of(context)(size ?? 12)),
    painter: _PlatformPainter(platform, color),
  );
}

class _PlatformPainter extends CustomPainter {
  _PlatformPainter(this.platform, this.color);

  final DevicePlatform platform;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final path = switch (platform) {
      DevicePlatform.android => _android,
      DevicePlatform.apple => _apple,
    };
    // Sized by its own bounds rather than the 24-unit square it is drawn
    // in, and stood on the letters' baseline rather than centred. Fitted to
    // the whole square, the apple was 11.5 points tall beside capitals of
    // 8.5 and went two points under the line: the owner's word of
    // 2026-11-06, «значки сделай меньше. сейчас яблоко уходит сильно ниже
    // baseline текста». The apple is now 9 points tall at a side of 12 and
    // ends on the baseline. The head, 10 wide, stands [_headLift] over it,
    // its dome in the middle of the lowercase letters: on the line it read
    // as sunk, «подними Android выше», and in the middle of the capitals as
    // too high, «Android надо пониже. ориентируйся на середину строчных
    // букв».
    final bounds = path.getBounds();
    final scale = switch (platform) {
      DevicePlatform.android => size.width * _headWidth / bounds.width,
      DevicePlatform.apple => size.height * _appleHeight / bounds.height,
    };
    canvas
      ..translate(
        (size.width - bounds.width * scale) / 2,
        size.height * _baseline -
            bounds.height * scale -
            (platform == DevicePlatform.android ? size.height * _headLift : 0),
      )
      ..scale(scale)
      ..translate(-bounds.left, -bounds.top)
      ..drawPath(path, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_PlatformPainter old) =>
      old.platform != platform || old.color != color;
}

/// Where the letters of a row stand in the square of the column, as a share
/// of its side: 9.5 points down a square of 12. Measured on the screen on
/// 2026-11-06 — the column centres the square a point under the row's middle,
/// and the baseline of «iPhone (nashol)» fell 2.5 points over its bottom.
const _baseline = 9.5 / 12;

/// The apple's height and the head's width, as shares of the side.
const _appleHeight = 9 / 12;
const _headWidth = 10 / 12;

/// How far the head stands over the baseline: a point at a side of 12. The
/// dome without its antennae is 4.2 points tall, and the lowercase letters of
/// a row 6.25 — measured on the screen on 2026-11-06, «iPhone (nashol)» —
/// so a point up puts the dome's middle on theirs, 3.1 points over the line.
const _headLift = 1 / 12;

/// Android's robot head in a 24-unit square, Simple Icons' path (CC0).
final Path _android = Path()
  ..moveTo(18.4395, 5.5586)
  ..cubicTo(17.7645, 6.725, 17.0875, 7.8904, 16.4121, 9.0566)
  ..cubicTo(16.3755, 9.0411, 16.3379, 9.028, 16.3008, 9.0136)
  ..cubicTo(14.4759, 8.3179, 12.8168, 8.2136, 11.8808, 8.2266)
  ..cubicTo(10.0257, 8.2451, 8.5264, 8.6909, 7.6211, 9.0469)
  ..cubicTo(7.5371, 8.8975, 5.8685, 6.0259, 5.5996, 5.5605)
  ..arcToPoint(
    Offset(5.459, 5.3691),
    radius: Radius.elliptical(1.1451, 1.1451),
    clockwise: false,
  )
  ..cubicTo(5.1278, 5.0051, 4.5536, 4.8832, 4.08, 5.1661)
  ..cubicTo(3.605, 5.4481, 3.3664, 6.1022, 3.6914, 6.668)
  ..cubicTo(5.638, 10.0376, 3.5948, 6.4522, 5.6387, 10.0273)
  ..cubicTo(5.6559, 10.0583, 5.1441, 10.2915, 4.2461, 11.045)
  ..cubicTo(2.8987, 12.176, 0.452, 14.772, 0, 18.9902)
  ..lineTo(24, 18.9902)
  ..cubicTo(23.881, 17.8794, 23.6314, 16.8912, 23.2539, 15.9219)
  ..cubicTo(22.5101, 14.0101, 21.4104, 12.6291, 20.5137, 11.7383)
  ..arcToPoint(
    Offset(18.3828, 10.0508),
    radius: Radius.elliptical(12.1048, 12.1048),
    clockwise: false,
  )
  ..cubicTo(19.0422, 8.9288, 19.6948, 7.7949, 20.3477, 6.666)
  ..cubicTo(20.5554, 6.3045, 20.5363, 5.8704, 20.3398, 5.5469)
  ..arcToPoint(
    Offset(19.4883, 5.0137),
    radius: Radius.elliptical(1.1001, 1.1001),
    clockwise: false,
  )
  ..cubicTo(18.9658, 4.9601, 18.5491, 5.3265, 18.4395, 5.5586)
  ..close()
  ..moveTo(18.4004, 14.0196)
  ..cubicTo(18.7948, 14.6122, 18.7244, 15.3502, 18.2441, 15.6699)
  ..cubicTo(17.7642, 15.9896, 17.0561, 15.7684, 16.6621, 15.1758)
  ..cubicTo(16.2677, 14.5831, 16.3381, 13.8451, 16.8184, 13.5254)
  ..cubicTo(17.2911, 13.2104, 17.9996, 13.4168, 18.4004, 14.0195)
  ..close()
  ..moveTo(7.207, 13.5273)
  ..cubicTo(7.6873, 13.847, 7.7576, 14.585, 7.3633, 15.1777)
  ..cubicTo(6.9693, 15.7703, 6.2595, 15.9915, 5.7793, 15.6718)
  ..cubicTo(5.2993, 15.3521, 5.229, 14.6141, 5.623, 14.0214)
  ..cubicTo(6.0238, 13.4193, 6.7317, 13.2108, 7.207, 13.5273)
  ..close();

/// Apple's apple in a 24-unit square, Simple Icons' path (CC0).
final Path _apple = Path()
  ..moveTo(12.152, 6.896)
  ..cubicTo(11.204, 6.896, 9.737, 5.818, 8.192, 5.856)
  ..cubicTo(6.152, 5.883, 4.282, 7.039, 3.231, 8.87)
  ..cubicTo(1.114, 12.545, 2.685, 17.973, 4.75, 20.96)
  ..cubicTo(5.763, 22.414, 6.958, 24.05, 8.542, 23.999)
  ..cubicTo(10.062, 23.934, 10.632, 23.012, 12.477, 23.012)
  ..cubicTo(14.308, 23.012, 14.827, 23.999, 16.437, 23.96)
  ..cubicTo(18.074, 23.934, 19.113, 22.48, 20.113, 21.012)
  ..cubicTo(21.269, 19.324, 21.749, 17.687, 21.775, 17.597)
  ..cubicTo(21.736, 17.584, 18.593, 16.376, 18.555, 12.74)
  ..cubicTo(18.529, 9.7, 21.035, 8.246, 21.152, 8.181)
  ..cubicTo(19.723, 6.091, 17.529, 5.857, 16.762, 5.805)
  ..cubicTo(14.762, 5.649, 13.087, 6.895, 12.152, 6.895)
  ..close()
  ..moveTo(15.53, 3.83)
  ..cubicTo(16.373, 2.818, 16.93, 1.403, 16.775, 0)
  ..cubicTo(15.568, 0.052, 14.113, 0.805, 13.243, 1.818)
  ..cubicTo(12.463, 2.714, 11.789, 4.156, 11.97, 5.532)
  ..cubicTo(13.308, 5.636, 14.685, 4.844, 15.529, 3.831);
