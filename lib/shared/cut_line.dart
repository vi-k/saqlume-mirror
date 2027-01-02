import 'package:material_ui/material_ui.dart';

/// Words on one line, cut with an ellipsis where they do not fit, and whole
/// in a tooltip then: [tip], or the words themselves without one. With room
/// for all of them there is no tooltip: it would say what is read already.
final class CutLine extends StatelessWidget {
  const CutLine(
    this.words, {
    super.key,
    this.textKey,
    this.style,
    this.tip,
    this.around,
  });

  final TextSpan words;

  /// The key of the text itself.
  final Key? textKey;
  final TextStyle? style;
  final String? tip;

  /// Drawn around the line, told whether it is cut and so has its tooltip.
  final Widget Function(Widget line, {required bool cut})? around;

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
      builder: (context, constraints) {
        final cut =
            cutLineWidth(context, words, style: style) > constraints.maxWidth;
        final line = cut
            ? LineTooltip(
                message: tip ?? words.toPlainText(includePlaceholders: false),
                child: text,
              )
            : text;
        return around?.call(line, cut: cut) ?? line;
      },
    );
  }
}

/// Told up from a part of a line with a card of its own, as the pointer comes
/// onto the part and leaves it: a [LineTooltip] round it keeps silent while it
/// is [over], or the two would stand one on the other.
final class PartCardNotification extends Notification {
  const PartCardNotification({required this.over});

  final bool over;
}

/// A tooltip with the whole of a line, silent while the pointer is over a part
/// with a card of its own ([PartCardNotification]).
final class LineTooltip extends StatefulWidget {
  const LineTooltip({super.key, required this.message, required this.child});

  final String message;
  final Widget child;

  @override
  State<LineTooltip> createState() => _LineTooltipState();
}

final class _LineTooltipState extends State<LineTooltip> {
  /// A silent tooltip goes from round its child, which has to stay itself: the
  /// part under the pointer is in it.
  final _line = GlobalKey();
  var _silent = false;

  void _hush(bool silent) {
    if (mounted && _silent != silent) setState(() => _silent = silent);
  }

  @override
  Widget build(BuildContext context) =>
      NotificationListener<PartCardNotification>(
        onNotification: (part) {
          _hush(part.over);
          return false;
        },
        child: MouseRegion(
          opaque: false,
          // The part may go from under the pointer and say nothing.
          onExit: (_) => _hush(false),
          child: TooltipVisibility(
            visible: !_silent && TooltipVisibility.of(context),
            child: Tooltip(
              message: widget.message,
              child: KeyedSubtree(key: _line, child: widget.child),
            ),
          ),
        ),
      );
}

/// A widget among words that says how large it is, for the words to be
/// measured with it ([cutLineWidth]).
final class SizedWidgetSpan extends WidgetSpan {
  const SizedWidgetSpan({
    required this.size,
    required super.child,
    super.alignment = PlaceholderAlignment.middle,
  });

  /// Its size at a text not scaled: the text grows it with the words.
  final Size size;
}

/// How wide [words] in [style] are on one line here, whole. A widget among
/// them is a [SizedWidgetSpan].
double cutLineWidth(
  BuildContext context,
  InlineSpan words, {
  TextStyle? style,
}) {
  final own = DefaultTextStyle.of(context).style.merge(style);
  final scaler = MediaQuery.textScalerOf(context);
  final widgets = <PlaceholderDimensions>[];
  void find(InlineSpan span, double points) {
    final at = span.style?.fontSize ?? points;
    if (span is WidgetSpan) {
      // A widget of no known size cannot be measured in a line.
      assert(span is SizedWidgetSpan);
      widgets.add(
        PlaceholderDimensions(
          size: switch (span) {
            SizedWidgetSpan(:final size) => size * (scaler.scale(at) / at),
            _ => Size.zero,
          },
          alignment: span.alignment,
        ),
      );
    }
    span.visitDirectChildren((child) {
      find(child, at);
      return true;
    });
  }

  find(words, own.fontSize ?? kDefaultFontSize);
  final painter =
      TextPainter(
          text: TextSpan(style: own, children: [words]),
          maxLines: 1,
          textDirection: Directionality.of(context),
          textScaler: scaler,
        )
        ..setPlaceholderDimensions(widgets)
        ..layout();
  final width = painter.width;
  painter.dispose();
  return width;
}
