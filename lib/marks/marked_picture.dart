import 'dart:io';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show StringCharacters;

/// One place of a picture or a page a remark is about: a numbered frame
/// drawn on the picture that goes with the words (the owner's task 647,
/// 2027-01-02).
@immutable
final class PlaceMark {
  const PlaceMark({
    required this.number,
    required this.label,
    required this.rect,
    this.selector,
    this.trace,
    this.part,
    this.pictures = const {},
  });

  final int number;

  /// How its line in the words begins, «Рамка 3»: kept as it was written, so
  /// a window in another language still finds the line.
  final String label;

  /// Where it is, in pixels of the clean copy.
  final Rect rect;

  /// The element of a page it is on, for the page to find it again; null on
  /// a picture.
  final String? selector;

  /// A print of that element, where [selector] counts its place among its
  /// neighbours and would name another once one of them is gone.
  final String? trace;

  /// The part of that element a frame was drawn around: of a picture in
  /// shares of its sides, of any other in points from its corner; null for
  /// the whole element.
  final Rect? part;

  /// The pictures that element shows, by their names from the page, and what
  /// each held: one drawn anew under its name has another frame's place.
  final Map<String, String> pictures;

  /// Whether [text] has its line: one that begins with [label], after
  /// spaces and the bracket of a link. A quoted line does not count, and
  /// «Рамка 1» is not «Рамка 12».
  bool livesIn(String text) => _line([label]).hasMatch(text);

  PlaceMark _renumbered(int to) => PlaceMark(
    number: to,
    label: label.replaceFirst('$number', '$to'),
    rect: rect,
    selector: selector,
    trace: trace,
    part: part,
    pictures: pictures,
  );

  Map<String, Object?> toJson() => {
    'number': number,
    'label': label,
    'rect': [rect.left, rect.top, rect.width, rect.height],
    'selector': ?selector,
    'trace': ?trace,
    if (part case final part?)
      'part': [part.left, part.top, part.right, part.bottom],
    if (pictures.isNotEmpty) 'pictures': pictures,
  };

  static PlaceMark? fromJson(Object? json) {
    if (json
        case {
          'number': final int number,
          'label': final String label,
          'rect': [
            final num left,
            final num top,
            final num width,
            final num height,
          ],
        }
        when number > 0 && label.contains('$number')) {
      return PlaceMark(
        number: number,
        label: label,
        rect: Rect.fromLTWH(
          left.toDouble(),
          top.toDouble(),
          width.toDouble(),
          height.toDouble(),
        ),
        selector: switch (json['selector']) {
          final String selector => selector,
          _ => null,
        },
        trace: switch (json['trace']) {
          final String trace => trace,
          _ => null,
        },
        part: switch (json['part']) {
          [final num left, final num top, final num right, final num bottom] =>
            Rect.fromLTRB(
              left.toDouble(),
              top.toDouble(),
              right.toDouble(),
              bottom.toDouble(),
            ),
          _ => null,
        },
        pictures: switch (json['pictures']) {
          final Map<String, Object?> pictures => Map.unmodifiable({
            for (final MapEntry(:key, :value) in pictures.entries)
              if (value is String) key: value,
          }),
          _ => const {},
        },
      );
    }
    return null;
  }

  @override
  bool operator ==(Object other) =>
      other is PlaceMark &&
      other.number == number &&
      other.label == label &&
      other.rect == rect &&
      other.selector == selector &&
      other.trace == trace &&
      other.part == part &&
      mapEquals(other.pictures, pictures);

  @override
  int get hashCode => Object.hash(
    number,
    label,
    rect,
    selector,
    trace,
    part,
    Object.hashAllUnordered(pictures.keys),
  );
}

/// The lines that begin with one of [labels], the label itself in group 1.
RegExp _line(Iterable<String> labels) => RegExp(
  '(?<=^[ \\t]*\\[?)(${labels.map(RegExp.escape).join('|')})(?![0-9])',
  multiLine: true,
);

/// A picture remarks were made on, as a draft keeps it: its copy without
/// frames and every frame made on it. The picture that goes, [drawn], is
/// drawn of them anew each time the frames that live change: a frame lives
/// while the words have its line, and by nothing else.
@immutable
final class MarkedPicture {
  const MarkedPicture({
    required this.source,
    required this.clean,
    required this.width,
    required this.height,
    required this.marks,
    this.stamp = '',
    this.drawn,
    this.shows = const [],
  });

  /// The tab's file, its whole path.
  final String source;

  /// The sha256 of the file's bytes; empty for a page, whose every shot is a
  /// picture of its own.
  final String stamp;

  /// The copy without frames, in the marks' folder.
  final String clean;

  /// The picture with the frames, among the draft's pictures; null while no
  /// frame lives.
  final String? drawn;

  /// The numbers of the frames [drawn] has.
  final List<int> shows;

  /// The clean copy's size in pixels.
  final int width;
  final int height;

  /// Every frame made on it, those whose line is gone too: the line come
  /// back brings its frame.
  final List<PlaceMark> marks;

  /// The frames whose line [text] has.
  List<PlaceMark> living(String text) =>
      List.unmodifiable(marks.where((mark) => mark.livesIn(text)));

  /// Whether [drawn] shows other frames than live in [text]: to be drawn
  /// anew.
  bool staleIn(String text) =>
      !listEquals(shows, [for (final mark in living(text)) mark.number]);

  /// Whether a remark on [source], its bytes of [stamp], goes on this
  /// picture.
  bool isOf(String source, String stamp) =>
      stamp.isNotEmpty && this.source == source && this.stamp == stamp;

  MarkedPicture withMarks(List<PlaceMark> marks) => MarkedPicture(
    source: source,
    stamp: stamp,
    clean: clean,
    drawn: drawn,
    shows: shows,
    width: width,
    height: height,
    marks: List.unmodifiable(marks),
  );

  /// This picture drawn at [path] with the frames [shows]; null for none.
  MarkedPicture withDrawn(String? path, List<int> shows) => MarkedPicture(
    source: source,
    stamp: stamp,
    clean: clean,
    drawn: path,
    shows: List.unmodifiable(shows),
    width: width,
    height: height,
    marks: marks,
  );

  /// This picture of the file now at [path]: its task's folder moved.
  MarkedPicture movedTo(String path) => MarkedPicture(
    source: path,
    stamp: stamp,
    clean: clean,
    drawn: drawn,
    shows: shows,
    width: width,
    height: height,
    marks: marks,
  );

  Map<String, Object?> toJson() => {
    'source': source,
    if (stamp.isNotEmpty) 'stamp': stamp,
    'clean': clean,
    'drawn': ?drawn,
    if (shows.isNotEmpty) 'shows': shows,
    'size': [width, height],
    'marks': [for (final mark in marks) mark.toJson()],
  };

  /// Null where [json] is none, or its clean copy is gone: the picture drawn
  /// stays in the draft as any picture does. One whose drawn picture is gone
  /// is to be drawn anew.
  static MarkedPicture? fromJson(Object? json) {
    if (json
        case {
          'source': final String source,
          'clean': final String clean,
          'size': [final int width, final int height],
          'marks': final List<Object?> marks,
        }
        when File(clean).existsSync()) {
      final read = [for (final mark in marks) ?PlaceMark.fromJson(mark)];
      if (read.isEmpty) return null;
      final drawn = switch (json['drawn']) {
        final String path when File(path).existsSync() => path,
        _ => null,
      };
      return MarkedPicture(
        source: source,
        stamp: switch (json['stamp']) {
          final String stamp => stamp,
          _ => '',
        },
        clean: clean,
        drawn: drawn,
        shows: switch (json['shows']) {
          final List<Object?> shows when drawn != null => List.unmodifiable(
            shows.whereType<int>(),
          ),
          _ => const [],
        },
        width: width,
        height: height,
        marks: List.unmodifiable(read),
      );
    }
    return null;
  }

  /// The pictures of a draft's `marked`; none where it has no such key, as a
  /// draft of a window before task 647.
  static List<MarkedPicture> listOf(Object? json) => switch (json) {
    final List<Object?> all => List.unmodifiable([
      for (final one in all) ?fromJson(one),
    ]),
    _ => const [],
  };

  @override
  bool operator ==(Object other) =>
      other is MarkedPicture &&
      other.source == source &&
      other.stamp == stamp &&
      other.clean == clean &&
      other.drawn == drawn &&
      listEquals(other.shows, shows) &&
      other.width == width &&
      other.height == height &&
      listEquals(other.marks, marks);

  @override
  int get hashCode => Object.hash(
    source,
    stamp,
    clean,
    drawn,
    Object.hashAll(shows),
    width,
    height,
    Object.hashAll(marks),
  );
}

/// [marked] with each picture at the path [to] says its file has now; the
/// same list where none moved.
List<MarkedPicture> movedSources(
  List<MarkedPicture> marked,
  String? Function(String source) to,
) {
  if (!marked.any((picture) => to(picture.source) != null)) return marked;
  return List.unmodifiable([
    for (final picture in marked)
      switch (to(picture.source)) {
        final path? => picture.movedTo(path),
        null => picture,
      },
  ]);
}

/// The number the next frame of a draft with [marked] takes: one more than
/// any it has had, those whose line is gone too.
int nextMarkNumber(Iterable<MarkedPicture> marked) => _mostOf(marked) + 1;

int _mostOf(Iterable<MarkedPicture> marked) => marked
    .expand((picture) => picture.marks)
    .fold(0, (most, mark) => math.max(most, mark.number));

/// Two drafts' frames as one draft has them: see [joinMarked].
typedef JoinedMarks = ({
  /// The second draft's words, its frames' lines under their new numbers.
  String then,

  /// The frames of both.
  List<MarkedPicture> marked,

  /// The pictures drawn of the second draft that go with the first's now:
  /// to be left out of the joined draft's pictures.
  Set<String> gone,
});

/// The frames [then] of a draft with the words [text] put after [first],
/// another's: numbered on from it, in their lines too, and those of the same
/// picture on that picture. A picture whose frames changed is [MarkedPicture
/// .staleIn] the joined words, and so is drawn anew.
JoinedMarks joinMarked(
  List<MarkedPicture> first,
  List<MarkedPicture> then,
  String text,
) {
  if (first.isEmpty || then.isEmpty) {
    return (then: text, marked: first.isEmpty ? then : first, gone: const {});
  }
  final past = _mostOf(first);
  final labels = <String, String>{};
  final joined = [...first];
  final gone = <String>{};
  for (final picture in then) {
    final marks = <PlaceMark>[];
    for (final mark in picture.marks) {
      final moved = mark._renumbered(mark.number + past);
      labels[mark.label] = moved.label;
      marks.add(moved);
    }
    final same = joined.indexWhere(
      (one) => one.isOf(picture.source, picture.stamp),
    );
    if (same < 0) {
      joined.add(picture.withMarks(marks));
      continue;
    }
    joined[same] = joined[same].withMarks([...joined[same].marks, ...marks]);
    if (picture.drawn case final drawn?) gone.add(drawn);
  }
  return (
    then: text.replaceAllMapped(
      _line(labels.keys),
      (found) => labels[found[1]]!,
    ),
    marked: List.unmodifiable(joined),
    gone: gone,
  );
}

/// [text] without the lines of the frames of [picture] that live in it: its
/// × was pressed. The words under a line stay.
String withoutMarkLines(String text, MarkedPicture picture) {
  final living = picture.living(text);
  if (living.isEmpty) return text;
  final line = _line([for (final mark in living) mark.label]);
  return text.split('\n').where((one) => !line.hasMatch(one)).join('\n');
}

/// The line a remark begins with: [label] and the file's name as a link to
/// [source], and for an element of a page its short name [element] and the
/// beginning of its text [said], in [quoted]'s quotes; [partOf] says of the
/// name that the remark is on a part of it.
///
/// The name, the element and the text are others' words: with no line break,
/// backtick or bracket of theirs they make neither a line nor a link of
/// their own.
String markLine({
  required String label,
  required String source,
  required String Function(String said) quoted,
  String Function(String element)? partOf,
  String? element,
  String? said,
}) {
  final name = _tame(source.substring(source.lastIndexOf('/') + 1));
  final link = switch (source) {
    _ when source.contains(RegExp(r'[<>\x00-\x1f]')) => '[$label, $name]',
    _ when source.contains(RegExp(r'[\s()]')) => '[$label, $name](<$source>)',
    _ => '[$label, $name]($source)',
  };
  final of = _tame(element ?? '');
  final words = _tame(said ?? '').characters;
  return [
    link,
    if (of.isNotEmpty) partOf?.call('`$of`') ?? '`$of`',
    if (words.isNotEmpty)
      quoted(
        words.length > _mostSaid
            ? '${words.take(_mostSaid).string.trimRight()}…'
            : words.string,
      ),
  ].join(' ');
}

/// How much of an element's text its line says.
const _mostSaid = 80;

String _tame(String words) => words
    .replaceAll(RegExp(r'[`\[\]]'), '')
    .replaceAll(RegExp(r'[\s\x00-\x1f\u2028\u2029]+'), ' ')
    .trim();

/// [text] with the remark [words] under its [line] put after it, an empty
/// line between: remarks stand apart.
String withRemark(String text, String line, String words) {
  final before = text.trimRight();
  return '${before.isEmpty ? '' : '$before\n\n'}$line\n${words.trim()}';
}
