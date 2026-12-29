import 'package:material_ui/material_ui.dart';

import '../markdown/md_glyphs.dart' show mdHighlighter;
import '../shared/whole_commands.dart' show commandMarks, wholeCommands;
import 'tracker_search.dart';

/// The words typed into the search of a block of the tracker, for the rows
/// under it: they light in their number, title and fields what the search
/// found there, as a highlighter would ([mdHighlighter]) (the owner,
/// 2026-12-28, task 596: «можем ли мы подсвечивать найденный отрывок?», and
/// of the orange of ⌘F it had first, «у нас оранжевый часто используется,
/// давай сделаем жёлтый»). A row found by what it does not draw, a field that is not
/// important, lights nothing.
class TrackerFound extends InheritedWidget {
  const TrackerFound({super.key, required this.typed, required super.child});

  final String typed;

  /// The search the rows round [context] stand under; none, nothing typed.
  static TrackerSearch of(BuildContext context) => TrackerSearch(
    context.dependOnInheritedWidgetOfExactType<TrackerFound>()?.typed ?? '',
  );

  @override
  bool updateShouldNotify(TrackerFound old) => old.typed != typed;
}

/// [text] as spans, each of [places] in it, in order, on the ground of what
/// was found in the theme of [brightness], in [ink] when given: quiet words are lost on that ground.
/// [span] makes a piece's, a link's with its press.
List<InlineSpan> trackerFoundSpans(
  String text,
  List<TrackerFoundPlace> places, {
  required Brightness brightness,
  Color? ink,
  InlineSpan Function(String piece, TextStyle? ground) span = _plain,
}) {
  final lit = TextStyle(backgroundColor: mdHighlighter(brightness), color: ink);
  final spans = <InlineSpan>[];
  var from = 0;
  for (final (:start, :end) in places) {
    if (start > from) spans.add(span(text.substring(from, start), null));
    spans.add(span(text.substring(start, end), lit));
    from = end;
  }
  if (from < text.length) spans.add(span(text.substring(from), null));
  return spans;
}

InlineSpan _plain(String piece, TextStyle? ground) =>
    TextSpan(text: piece, style: ground);

/// The part of each of [places] between [start] and [end], from [start].
List<TrackerFoundPlace> trackerFoundWithin(
  List<TrackerFoundPlace> places,
  int start,
  int end,
) => [
  for (final place in places)
    if (place.start < end && place.end > start)
      (
        start: place.start < start ? 0 : place.start - start,
        end: (place.end > end ? end : place.end) - start,
      ),
];

/// [text] in [style] with [places] in it lit, its commands kept whole where
/// it wraps ([wholeCommands]) with [whole].
Text trackerFoundText(
  String text,
  List<TrackerFoundPlace> places, {
  required Brightness brightness,
  Key? key,
  TextStyle? style,
  int? maxLines,
  bool? softWrap,
  bool whole = false,
}) {
  final said = whole ? wholeCommands(text) : text;
  if (places.isEmpty) {
    return Text(
      said,
      key: key,
      style: style,
      maxLines: maxLines,
      softWrap: softWrap,
    );
  }
  // What keeps a command whole stands in the text drawn: a place moves by
  // the marks before it.
  final marks = whole ? commandMarks(text) : const [];
  return Text.rich(
    TextSpan(
      children: trackerFoundSpans(said, [
        for (final (:start, :end) in places)
          (
            start: start + marks.where((mark) => mark.at <= start).length,
            end: end + marks.where((mark) => mark.at < end).length,
          ),
      ], brightness: brightness),
    ),
    key: key,
    style: style,
    maxLines: maxLines,
    softWrap: softWrap,
  );
}
