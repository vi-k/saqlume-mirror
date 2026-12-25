import 'package:material_ui/material_ui.dart';

/// Words on one line, cut with an ellipsis where they do not fit, and whole
/// in a tooltip then: [tip], or the words themselves without one. With room
/// for all of them there is no tooltip: it would say what is read already.
final class CutLine extends StatelessWidget {
  const CutLine(this.words, {super.key, this.textKey, this.style, this.tip});

  final TextSpan words;

  /// The key of the text itself.
  final Key? textKey;
  final TextStyle? style;
  final String? tip;

  @override
  Widget build(BuildContext context) {
    final text = Text.rich(
      words,
      key: textKey,
      style: style,
      maxLines: 1,
      softWrap: false,
      overflow: TextOverflow.ellipsis,
    );
    return LayoutBuilder(
      builder: (context, constraints) =>
          cutLineWidth(context, words, style: style) <= constraints.maxWidth
          ? text
          : Tooltip(
              message: tip ?? words.toPlainText(),
              waitDuration: const Duration(milliseconds: 400),
              child: text,
            ),
    );
  }
}

/// How wide [words] in [style] are on one line here, whole.
double cutLineWidth(
  BuildContext context,
  InlineSpan words, {
  TextStyle? style,
}) {
  final painter = TextPainter(
    text: TextSpan(
      style: DefaultTextStyle.of(context).style.merge(style),
      children: [words],
    ),
    maxLines: 1,
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
  )..layout();
  final width = painter.width;
  painter.dispose();
  return width;
}
