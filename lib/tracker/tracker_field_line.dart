import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'tracker_fields.dart';

/// The words of [text], a value of [field], as spans: each number and
/// address of it that opens a page a link of its own (task 492).
typedef TrackerFieldLinked = List<InlineSpan> Function(
  TrackerTypeFieldDecl field,
  String text,
);

/// A line with values of fields in it, as a row, a card and the bar of a tab
/// draw them: [spans] makes its spans, the links of a value by the
/// [TrackerFieldLinked] it is given. A link looks as the words round it, is
/// underlined under the pointer, as a tag beside it takes a press with no
/// colour of its own, and a press on it opens its page by [onAddress] and
/// nothing under it. Without [onAddress], and in a value with no links, the
/// words are plain.
class TrackerFieldLine extends StatefulWidget {
  const TrackerFieldLine({
    super.key,
    this.textKey,
    required this.spans,
    required this.onAddress,
    this.style,
    this.maxLines,
  });

  /// The key of the text itself.
  final Key? textKey;
  final List<InlineSpan> Function(TrackerFieldLinked linked) spans;
  final ValueChanged<Uri>? onAddress;
  final TextStyle? style;

  /// One line cuts the words short at its end.
  final int? maxLines;

  @override
  State<TrackerFieldLine> createState() => _TrackerFieldLineState();
}

class _TrackerFieldLineState extends State<TrackerFieldLine> {
  /// The links drawn, by the field, the place among its links and the
  /// address: one kept through a rebuild keeps its press begun, and the
  /// span of a link under the pointer stays the same span to the mouse.
  var _links = <(String, int, Uri), _Link>{};
  (String, int, Uri)? _over;

  @override
  void dispose() {
    for (final link in _links.values) {
      link.press.dispose();
    }
    super.dispose();
  }

  _Link _make((String, int, Uri) key) => _Link(
    press: TapGestureRecognizer()..onTap = () => widget.onAddress?.call(key.$3),
    onEnter: (_) => _hover(key),
    onExit: (_) {
      if (_over == key) _hover(null);
    },
  );

  void _hover((String, int, Uri)? key) {
    if (mounted && _over != key) setState(() => _over = key);
  }

  @override
  Widget build(BuildContext context) {
    final drawn = <(String, int, Uri), _Link>{};
    List<InlineSpan> linked(TrackerTypeFieldDecl field, String text) {
      final links = widget.onAddress == null
          ? const <({int start, int end, Uri address})>[]
          : trackerFieldLinks(field, text);
      if (links.isEmpty) return [TextSpan(text: text)];
      final spans = <InlineSpan>[];
      var from = 0;
      for (final (index, (:start, :end, :address)) in links.indexed) {
        final key = (field.key, index, address);
        final link = drawn[key] = _links[key] ?? _make(key);
        if (start > from) {
          spans.add(TextSpan(text: text.substring(from, start)));
        }
        spans.add(
          TextSpan(
            text: text.substring(start, end),
            recognizer: link.press,
            mouseCursor: SystemMouseCursors.click,
            onEnter: link.onEnter,
            onExit: link.onExit,
            style: _over == key
                ? const TextStyle(decoration: TextDecoration.underline)
                : null,
          ),
        );
        from = end;
      }
      if (from < text.length) spans.add(TextSpan(text: text.substring(from)));
      return spans;
    }

    final spans = widget.spans(linked);
    for (final MapEntry(:key, :value) in _links.entries) {
      if (!drawn.containsKey(key)) value.press.dispose();
    }
    _links = drawn;
    final short = widget.maxLines == 1;
    return Text.rich(
      key: widget.textKey,
      TextSpan(children: spans),
      maxLines: widget.maxLines,
      softWrap: short ? false : null,
      overflow: short ? TextOverflow.ellipsis : null,
      style: widget.style,
    );
  }
}

/// A link of a [TrackerFieldLine]: its press and what the pointer over it
/// does, the same ones from build to build.
final class _Link {
  const _Link({
    required this.press,
    required this.onEnter,
    required this.onExit,
  });

  final TapGestureRecognizer press;
  final PointerEnterEventListener onEnter;
  final PointerExitEventListener onExit;
}
