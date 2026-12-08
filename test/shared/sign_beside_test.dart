import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/core/model/agent_session.dart';
import 'package:saqlume/core/model/host_sample.dart' show ThermalLevel;
import 'package:saqlume/panel/blocks/agent_marks.dart';
import 'package:saqlume/panel/blocks/vendor_mark.dart';
import 'package:saqlume/shared/sign_beside.dart';
import 'package:saqlume/window/heat_sign.dart';

/// SF itself, the face the window sets its words in, under a name of the
/// case's own: the place of a sign is a matter of where this face puts its
/// capitals, and the test font's square glyphs would say nothing about it.
const _sf = 'SignBesideSF';
final _sfFile = File('/System/Library/Fonts/SFNS.ttf');

const _scale = 8.0;
const _red = Color(0xFFFF0000);
const _blue = Color(0xFF0000FF);

typedef _Ink = ({double top, double bottom, double left, double right});

/// The ink of [probe] in red and in blue, in points from its top left: the
/// box around it, and where its middle is down, the coverage of every pixel
/// weighed, so that a pixel half covered counts for half.
Future<((_Ink, double)?, (_Ink, double)?)> _inkOf(
  WidgetTester tester,
  Widget probe,
) async {
  final key = GlobalKey();
  await tester.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: DefaultTextStyle(
        style: const TextStyle(fontFamily: _sf),
        child: Align(
          alignment: Alignment.topLeft,
          child: RepaintBoundary(
            key: key,
            child: ColoredBox(color: Colors.white, child: probe),
          ),
        ),
      ),
    ),
  );
  late ((_Ink, double)?, (_Ink, double)?) found;
  await tester.runAsync(() async {
    final boundary =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: _scale);
    final bytes = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!
        .buffer
        .asUint8List();
    image.dispose();
    final w = image.width, h = image.height;
    final red = _Gather(w, h), blue = _Gather(w, h);
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final i = (y * w + x) * 4;
        final r = bytes[i], g = bytes[i + 1], b = bytes[i + 2];
        final cover = 255 - g;
        if (cover < 8) continue;
        // Red and blue only: the image's edge, where the probe ends part of
        // the way through a pixel, comes out grey.
        if (r > g + 40 && r > b + 40) {
          red.add(x, y, cover);
        } else if (b > r + 40 && b > g + 40) {
          blue.add(x, y, cover);
        }
      }
    }
    found = (red.ink, blue.ink);
  });
  return found;
}

class _Gather {
  _Gather(this.w, this.h) : top = h, left = w;

  final int w, h;
  int top, bottom = -1, left, right = -1;
  double sum = 0, weight = 0;

  void add(int x, int y, int cover) {
    if (y < top) top = y;
    if (y > bottom) bottom = y;
    if (x < left) left = x;
    if (x > right) right = x;
    sum += cover * (y + 0.5);
    weight += cover;
  }

  (_Ink, double)? get ink => bottom < 0
      ? null
      : (
          (
            top: top / _scale,
            bottom: (bottom + 1) / _scale,
            left: left / _scale,
            right: (right + 1) / _scale,
          ),
          sum / weight / _scale,
        );
}

void main() {
  setUpAll(() async {
    if (!_sfFile.existsSync()) return;
    final bytes = _sfFile.readAsBytesSync();
    await (FontLoader(
      _sf,
    )..addFont(Future.value(ByteData.view(bytes.buffer)))).load();
  });

  testWidgets(
    'a sign stands level with the middle of the capitals beside it',
    (tester) async {
      tester.view.physicalSize = const Size(400, 200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      // The sizes and lines the window sets words in: the rows' 12 on their
      // line of 16, the status bar's 11 on a line of its own, a session's
      // name a step smaller on a row of 12, a card's title at 14. The
      // letters are an 'I', whose ink has its middle where its box has.
      for (final (size, height, letters, align) in [
        (12.0, null, null, CrossAxisAlignment.center),
        (12.0, 16 / 12, null, CrossAxisAlignment.center),
        (11.0, null, null, CrossAxisAlignment.center),
        (11.0, 16 / 11, null, CrossAxisAlignment.center),
        (10.0, null, null, CrossAxisAlignment.center),
        (13.0, null, null, CrossAxisAlignment.center),
        (14.0, null, null, CrossAxisAlignment.center),
        (12.0, 16 / 12, 11.0, CrossAxisAlignment.center),
        (12.0, 16 / 12, null, CrossAxisAlignment.start),
        (12.0, 16 / 12, null, CrossAxisAlignment.baseline),
      ]) {
        final style = TextStyle(fontSize: size, height: height, color: _blue);
        final (sign, words) = await _inkOf(
          tester,
          SizedBox(
            height: 24,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: align,
              textBaseline: TextBaseline.alphabetic,
              children: [
                SignBeside(
                  style: style,
                  letterSize: letters,
                  child: const SizedBox.square(
                    dimension: 9,
                    child: ColoredBox(color: _red),
                  ),
                ),
                const SizedBox(width: 2),
                Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: 'I',
                        style: TextStyle(fontSize: letters),
                      ),
                      // The line's own letters, unseen, to give it the
                      // line's height when the 'I' is smaller.
                      const TextSpan(
                        text: ' x',
                        style: TextStyle(color: Colors.white),
                      ),
                    ],
                  ),
                  style: style,
                ),
              ],
            ),
          ),
        );
        expect(
          sign!.$2 - words!.$2,
          moreOrLessEquals(0, epsilon: 0.1),
          reason:
              '$size on a line of ${height ?? 'its own'}, letters '
              '${letters ?? size}, $align: sign ${sign.$2}, '
              'letters ${words.$2}',
        );
      }
    },
    skip: !_sfFile.existsSync(),
    tags: 'macos',
  );

  testWidgets('a sign that stands beside words has its ink in the middle', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const side = 40.0;
    final signs = <String, Widget>{
      for (final sign in signsBesideWords)
        sign.name: AgentMark(sign, size: side, color: _red, accent: _red),
      for (final vendor in AgentVendor.values)
        if (VendorMark.draws(vendor))
          vendor.name: VendorMark(vendor, size: side, color: _red),
      for (final level in ThermalLevel.values)
        'heat ${level.name}': HeatSign(
          level: level,
          size: side,
          glass: _red,
          fill: _red,
        ),
    };
    final off = <String>[];
    for (final MapEntry(key: name, value: sign) in signs.entries) {
      final (found, _) = await _inkOf(
        tester,
        SizedBox.square(
          dimension: side,
          child: Center(child: sign),
        ),
      );
      final (ink, _) = found!;
      final down = (ink.top + ink.bottom) / 2 - side / 2;
      final across = (ink.left + ink.right) / 2 - side / 2;
      if (down.abs() > side / 40 || across.abs() > side / 40) {
        off.add(
          '$name: ${down.toStringAsFixed(2)} down, '
          '${across.toStringAsFixed(2)} across',
        );
      }
    }
    expect(off, isEmpty);
  });
}
