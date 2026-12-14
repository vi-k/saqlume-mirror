import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// A sign that stands beside words on a line: Claude's spark before a
/// session's name, the chip before a count of processes, the thermometer
/// beside the machine's load. Its middle stands level with the middle of the
/// capitals and figures of the words, wherever the text engine sets them in
/// their line.
///
/// One way for every such sign, by the owner's word of 2026-11-11: «значок
/// cpu выше, чем надо. мы уже чинили это в ряду агентов. что надо сделать,
/// чтобы такое не повторялось? может, как-то починить сам значок? и в целом
/// все значки?» — and on the answer, «давай единый способ». Until then
/// each place moved its sign by hand, a point down beside a row's name, half
/// a point beside the chip, more beside a smaller name, nothing in the status
/// line, and each new place stood off until the owner saw it.
///
/// The box is one line of [style] tall, so a row that centres its children
/// centres it as it centres the words, and a row that starts them at the top
/// starts it level with their first line; its baseline is the words', for a
/// row that sets its children on one. The sign is centred in the box across,
/// and down at the middle of the capitals and figures, [capitalMiddle] over
/// the line's baseline. A sign whose ink is not in the middle of its own
/// square stands off by as much: the spark, the knot and the chip have it
/// there (`test/shared/sign_beside_test.dart`).
class SignBeside extends StatelessWidget {
  const SignBeside({
    super.key,
    required this.child,
    this.style,
    this.letterSize,
    this.width,
  });

  /// The sign, at its own size.
  final Widget child;

  /// The words' style, over the [DefaultTextStyle]: it gives the line its
  /// height and its baseline.
  final TextStyle? style;

  /// The size of the letters the sign stands beside, when they are smaller
  /// than the line's: a session's name a step smaller than the rest of its
  /// row sits on the row's baseline with lower capitals. The line's size when
  /// not given.
  final double? letterSize;

  /// How wide the box is, the sign centred in it; the sign's own width when
  /// not given.
  final double? width;

  /// How far over the baseline the middle of SF's capitals and figures
  /// stands, in ems: half its 'H', 0.3525 by the face's geometry, and
  /// within a twentieth of a point of 0.355 as the engine draws an 'I' at
  /// every size from 10 to 14, measured in ink at eight pixels to the point
  /// on `/System/Library/Fonts/SFNS.ttf` on 2026-11-11.
  static const double capitalMiddle = 0.355;

  /// Where the sign's middle stands in a line of [style] at [scaler], from
  /// the line's top, and the line's height and baseline.
  ///
  /// The engine draws the letters on the baseline it reports rounded to
  /// a whole point, and reports it unrounded: 11.6 points under the top of
  /// a line of SF at 12, drawn at 12, and 13.13 on a row's line of 16,
  /// drawn at 13. Read off the reported baseline, a sign stood up to half
  /// a point off, a different half in each place: hence the half point under
  /// the chip and the point under the spark that the owner had set by eye,
  /// and the spark of the status line that stood a point lower than on its
  /// row, «значок claude в заголовке, кажется, ниже, чем в панели агентов»
  /// (2026-11-07).
  static SignLine lineOf(
    TextStyle style,
    TextScaler scaler, {
    double? letterSize,
    TextHeightBehavior? heightBehavior,
  }) {
    final key = (style, scaler, letterSize, heightBehavior);
    final known = _lines[key];
    if (known != null) return known;
    final painter = TextPainter(
      text: TextSpan(text: 'H', style: style),
      textDirection: TextDirection.ltr,
      textScaler: scaler,
      textHeightBehavior: heightBehavior,
    )..layout();
    final baseline = painter.computeDistanceToActualBaseline(
      TextBaseline.alphabetic,
    );
    final size = scaler.scale(letterSize ?? style.fontSize ?? 14);
    final line = SignLine(
      height: painter.height,
      baseline: baseline,
      middle: baseline.roundToDouble() - size * capitalMiddle,
    );
    painter.dispose();
    if (_lines.length > 64) _lines.clear();
    return _lines[key] = line;
  }

  static final _lines = <Object, SignLine>{};

  /// Forgets the lines measured so far, for a test that loads a face after
  /// cases measured the test font's under the same style: the window's
  /// faces never change under it.
  @visibleForTesting
  static void forgetLines() => _lines.clear();

  @override
  Widget build(BuildContext context) {
    final words = DefaultTextStyle.of(context);
    final line = lineOf(
      words.style.merge(style),
      MediaQuery.textScalerOf(context),
      letterSize: letterSize,
      heightBehavior: words.textHeightBehavior,
    );
    return _SignOnLine(line: line, width: width, child: child);
  }
}

/// A line of text as a sign beside it needs it: how tall it is, where its
/// baseline is, and where the middle of its capitals is, both from its top.
class SignLine {
  const SignLine({
    required this.height,
    required this.baseline,
    required this.middle,
  });

  final double height;
  final double baseline;
  final double middle;

  @override
  bool operator ==(Object other) =>
      other is SignLine &&
      other.height == height &&
      other.baseline == baseline &&
      other.middle == middle;

  @override
  int get hashCode => Object.hash(height, baseline, middle);
}

class _SignOnLine extends SingleChildRenderObjectWidget {
  const _SignOnLine({required this.line, this.width, super.child});

  final SignLine line;
  final double? width;

  @override
  _RenderSignOnLine createRenderObject(BuildContext context) =>
      _RenderSignOnLine(line, width);

  @override
  void updateRenderObject(BuildContext context, _RenderSignOnLine sign) {
    sign
      ..line = line
      ..width = width;
  }
}

class _RenderSignOnLine extends RenderShiftedBox {
  _RenderSignOnLine(this._line, this._width) : super(null);

  SignLine _line;
  set line(SignLine value) {
    if (value == _line) return;
    _line = value;
    markNeedsLayout();
  }

  double? _width;
  set width(double? value) {
    if (value == _width) return;
    _width = value;
    markNeedsLayout();
  }

  BoxConstraints _signConstraints(BoxConstraints constraints) =>
      BoxConstraints(maxWidth: _width ?? constraints.maxWidth);

  Size _sizeFor(BoxConstraints constraints, Size? sign) =>
      constraints.constrain(Size(_width ?? sign?.width ?? 0, _line.height));

  /// From the box's top to the line's: the line in the middle of a box made
  /// taller than it, as a row that centres the words would set them.
  double get _lineTop => (size.height - _line.height) / 2;

  @override
  Size computeDryLayout(BoxConstraints constraints) =>
      _sizeFor(constraints, child?.getDryLayout(_signConstraints(constraints)));

  @override
  void performLayout() {
    final sign = child;
    if (sign == null) {
      size = _sizeFor(constraints, null);
      return;
    }
    sign.layout(_signConstraints(constraints), parentUsesSize: true);
    size = _sizeFor(constraints, sign.size);
    (sign.parentData! as BoxParentData).offset = Offset(
      (size.width - sign.size.width) / 2,
      _lineTop + _line.middle - sign.size.height / 2,
    );
  }

  @override
  double? computeDistanceToActualBaseline(TextBaseline baseline) =>
      _lineTop + _line.baseline;

  @override
  double computeMinIntrinsicHeight(double width) => _line.height;

  @override
  double computeMaxIntrinsicHeight(double width) => _line.height;

  @override
  double computeMinIntrinsicWidth(double height) =>
      _width ?? super.computeMinIntrinsicWidth(height);

  @override
  double computeMaxIntrinsicWidth(double height) =>
      _width ?? super.computeMaxIntrinsicWidth(height);

  /// The sign is pressed where it is drawn, over the line or under it as
  /// well: a sign taller than its line reaches out of the box.
  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    if (!hitTestChildren(result, position: position)) return false;
    result.add(BoxHitTestEntry(this, position));
    return true;
  }
}
