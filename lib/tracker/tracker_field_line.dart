import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../project/review_link.dart';
import '../shared/cut_line.dart' show SizedWidgetSpan;
import 'review_mark.dart';
import 'tracker_fields.dart';
import 'tracker_found.dart';

/// The words of [text], a value of [field], as spans: each number and
/// address of it that opens a page a link of its own (task 492).
typedef TrackerFieldLinked = List<InlineSpan> Function(
  TrackerTypeFieldDecl field,
  String text,
);

/// A line with values of fields in it, as a row, a card and the bar of a tab
/// draw them: [spans] makes its spans, the links of a value by the
/// [TrackerFieldLinked] it is given ([TrackerFieldLinks]).
class TrackerFieldLine extends StatelessWidget {
  const TrackerFieldLine({
    super.key,
    this.textKey,
    required this.spans,
    required this.onAddress,
    this.style,
    this.maxLines,
    this.closed = false,
  });

  /// The key of the text itself.
  final Key? textKey;
  final List<InlineSpan> Function(TrackerFieldLinked linked) spans;
  final ValueChanged<Uri>? onAddress;
  final TextStyle? style;

  /// One line cuts the words short at its end.
  final int? maxLines;

  /// See [TrackerFieldLinks.closed].
  final bool closed;

  @override
  Widget build(BuildContext context) => TrackerFieldLinks(
    onAddress: onAddress,
    closed: closed,
    builder: (linked) {
      final short = maxLines == 1;
      return Text.rich(
        key: textKey,
        TextSpan(children: spans(linked)),
        maxLines: maxLines,
        softWrap: short ? false : null,
        overflow: short ? TextOverflow.ellipsis : null,
        style: style,
      );
    },
  );
}

/// The links in the values of fields that [builder] draws, by the
/// [TrackerFieldLinked] it is given and calls as it builds. A link looks as
/// the words round it, is underlined under the pointer, as a tag beside it
/// takes a press with no colour of its own, and a press on it opens its page
/// by [onAddress] and nothing under it. Without [onAddress], and in a value
/// with no links, the words are plain. What the search of the block round it
/// found in a value is lit ([TrackerFound]), in a link too. A link to a merge
/// or pull request has the sign of its state after it ([ReviewMark], task
/// 645).
///
/// The presses are held here, over whatever [builder] wraps the text in: a
/// press begun stays when the text is cut as a field fills, and gets its
/// tooltip (`CutLine`, task 602).
class TrackerFieldLinks extends StatefulWidget {
  const TrackerFieldLinks({
    super.key,
    required this.onAddress,
    this.closed = false,
    required this.builder,
  });

  final ValueChanged<Uri>? onAddress;

  /// Whether the item is closed: how its requests are is asked by a link's
  /// card alone.
  final bool closed;
  final Widget Function(TrackerFieldLinked linked) builder;

  /// The links by which [CutLine] and its like measure a line drawn with
  /// [onAddress]: the same words, and the same room after them for the sign of
  /// a request.
  static TrackerFieldLinked measured(
    BuildContext context,
    ValueChanged<Uri>? onAddress,
  ) {
    final signs = onAddress != null && ReviewsScope.of(context) != null;
    return (field, text) => [
      if (signs)
        for (final (:words, :link) in _cut(field, text)) ...[
          TextSpan(text: words),
          if (link != null)
            const SizedWidgetSpan(size: reviewMarkSize, child: SizedBox()),
        ]
      else
        TextSpan(text: text),
    ];
  }

  /// [text] cut after each link to a request.
  static Iterable<({String words, ReviewLink? link})> _cut(
    TrackerTypeFieldDecl field,
    String text,
  ) sync* {
    var from = 0;
    for (final (start: _, :end, :address) in trackerFieldLinks(field, text)) {
      if (reviewLink(address) case final link?) {
        yield (words: text.substring(from, end), link: link);
        from = end;
      }
    }
    yield (words: text.substring(from), link: null);
  }

  @override
  State<TrackerFieldLinks> createState() => _TrackerFieldLinksState();
}

class _TrackerFieldLinksState extends State<TrackerFieldLinks> {
  /// The links drawn, by the field, the address and which of its links to
  /// that address it is: one kept through a rebuild keeps its press begun, a
  /// number written before it too, and the span of a link under the pointer
  /// stays the same span to the mouse.
  var _links = <(String, int, Uri), _Link>{};
  (String, int, Uri)? _over, _left;

  @override
  void dispose() {
    for (final link in _links.values) {
      link.dispose();
    }
    super.dispose();
  }

  _Link _make((String, int, Uri) key) => _Link(
    press: TapGestureRecognizer()..onTap = () => widget.onAddress?.call(key.$3),
    onEnter: (event) => _hover(key, event.position),
    onExit: (_) => _leave(key),
  );

  /// The pointer left a part of the link: for another part of it, the words
  /// for the sign, it says so in the same event.
  void _leave((String, int, Uri) key) {
    _left = key;
    scheduleMicrotask(() {
      if (_left == key && _over == key) _hover(null);
    });
  }

  void _hover((String, int, Uri)? key, [Offset? at]) {
    if (key != null && _left == key) _left = null;
    if (!mounted || _over == key) return;
    _links[_over]?.over.value = null;
    _links[key]?.over.value = at;
    setState(() => _over = key);
  }

  @override
  Widget build(BuildContext context) {
    final drawn = <(String, int, Uri), _Link>{};
    final search = TrackerFound.of(context);
    final signs = ReviewsScope.of(context) != null;
    final ThemeData(:brightness, colorScheme: ColorScheme(onSurface: ink)) =
        Theme.of(context);
    List<InlineSpan> linked(TrackerTypeFieldDecl field, String text) {
      final links = widget.onAddress == null
          ? const <({int start, int end, Uri address})>[]
          : trackerFieldLinks(field, text);
      final found = search.inField(field, text);
      List<InlineSpan> words(int start, int end) => trackerFoundSpans(
        text.substring(start, end),
        trackerFoundWithin(found, start, end),
        brightness: brightness,
        ink: ink,
      );
      if (links.isEmpty) return words(0, text.length);
      final spans = <InlineSpan>[];
      var from = 0;
      final same = <Uri, int>{};
      for (final (:start, :end, :address) in links) {
        final nth = same.update(address, (n) => n + 1, ifAbsent: () => 0);
        final key = (field.key, nth, address);
        final link = drawn[key] = _links[key] ?? _make(key);
        if (start > from) spans.addAll(words(from, start));
        spans.addAll(
          trackerFoundSpans(
            text.substring(start, end),
            trackerFoundWithin(found, start, end),
            brightness: brightness,
            ink: ink,
            // A press goes to the span under it alone: each piece has it.
            span: (piece, ground) => TextSpan(
              text: piece,
              recognizer: link.press,
              mouseCursor: SystemMouseCursors.click,
              onEnter: link.onEnter,
              onExit: link.onExit,
              // A style either way: a span that gains or loses one is laid out
              // anew, and the words chosen round it blink, drawn as not chosen
              // for a frame (task 602).
              style: (ground ?? const TextStyle()).copyWith(
                decoration: _over == key
                    ? TextDecoration.underline
                    : TextDecoration.none,
              ),
            ),
          ),
        );
        if (signs) {
          if (reviewLink(address) case final request?) {
            spans.add(
              reviewMarkSpan(
                request,
                asks: !widget.closed,
                over: link.over,
                onEnter: (at) => _hover(key, at),
                onExit: () => _leave(key),
                onTap: () => widget.onAddress?.call(address),
              ),
            );
          }
        }
        from = end;
      }
      if (from < text.length) spans.addAll(words(from, text.length));
      return spans;
    }

    final built = widget.builder(linked);
    for (final MapEntry(:key, :value) in _links.entries) {
      if (!drawn.containsKey(key)) value.dispose();
    }
    _links = drawn;
    return built;
  }
}

/// A link of [TrackerFieldLinks]: its press, what the pointer over it does and
/// where it came onto it, the same ones from build to build.
final class _Link {
  _Link({required this.press, required this.onEnter, required this.onExit});

  final TapGestureRecognizer press;
  final PointerEnterEventListener onEnter;
  final PointerExitEventListener onExit;
  final over = ValueNotifier<Offset?>(null);

  void dispose() {
    press.dispose();
    over.dispose();
  }
}
