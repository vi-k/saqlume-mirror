import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart' show Rect;

import 'mark_pictures.dart';
import 'marked_picture.dart';

/// What a field that takes remarks holds: its words, its pictures by their
/// paths, and the pictures remarks were made on. The picture with the frames
/// drawn is among [images] as any other.
@immutable
final class MarkedWords {
  const MarkedWords({
    this.text = '',
    this.images = const [],
    this.marked = const [],
  });

  final String text;
  final List<String> images;
  final List<MarkedPicture> marked;

  /// Whether a picture shows other frames than the words have lines of.
  bool get isStale => marked.any((picture) => picture.staleIn(text));

  /// These with [next] in place of the marked picture of its clean copy, and
  /// its drawn one where the old one stood, last where there was none.
  MarkedWords withPicture(MarkedPicture next) {
    final at = marked.indexWhere((one) => one.clean == next.clean);
    final old = at < 0 ? null : marked[at].drawn;
    return MarkedWords(
      text: text,
      images: List.unmodifiable([
        for (final image in images)
          if (image != old) image else ?next.drawn,
        if (!images.contains(old)) ?next.drawn,
      ]),
      marked: List.unmodifiable([
        for (final (index, one) in marked.indexed) index == at ? next : one,
        if (at < 0) next,
      ]),
    );
  }

  /// These with the picture [image] let go by its ×: the lines of its frames
  /// go with it, the words under them stay. The frames are remembered, as
  /// for a line wiped: Command-Z brings both back.
  MarkedWords without(String image) {
    final picture = marked.where((one) => one.drawn == image).firstOrNull;
    if (picture != null) {
      return MarkedWords(
        text: withoutMarkLines(text, picture),
        images: images,
        marked: marked,
      ).withPicture(picture.withDrawn(null, const []));
    }
    return MarkedWords(
      text: text,
      images: List.unmodifiable(images.where((one) => one != image)),
      marked: marked,
    );
  }

  /// These before [then], another draft's, its words put after these by
  /// [words]: the pictures of both, each once, and the frames of both
  /// numbered on ([joinMarked]).
  MarkedWords before(
    MarkedWords then,
    String Function(String first, String then) words,
  ) {
    final joined = joinMarked(marked, then.marked, then.text);
    return MarkedWords(
      text: words(text, joined.then),
      images: List.unmodifiable({
        ...images,
        ...then.images.where((image) => !joined.gone.contains(image)),
      }),
      marked: joined.marked,
    );
  }

  /// These with the pictures' files where [to] says they are now
  /// ([movedSources]); these themselves where none moved.
  MarkedWords moved(String? Function(String source) to) {
    final moved = movedSources(marked, to);
    return identical(moved, marked)
        ? this
        : MarkedWords(text: text, images: images, marked: moved);
  }

  @override
  bool operator ==(Object other) =>
      other is MarkedWords &&
      other.text == text &&
      listEquals(other.images, images) &&
      listEquals(other.marked, marked);

  @override
  int get hashCode =>
      Object.hash(text, Object.hashAll(images), Object.hashAll(marked));
}

/// Why a remark is not taken, or a message with frames does not go.
enum MarkRefusal {
  /// A command is written there, or on its way to the agent: a remark would
  /// become a part of it.
  command,

  /// The field holds as many pictures as it takes.
  pictures,

  /// Larger than a field takes however small the picture was made.
  tooLarge,

  /// The picture did not read, or was not written to the disk.
  unwritten,

  /// No shot of the page came out.
  unshot,

  /// The field holds an entry of the task being edited, not a comment.
  editing,

  /// The task takes no comment: it is not in its tracker's list.
  gone,
}

/// One remark to be put into a field: where it is and the words for it.
@immutable
final class MarkRemark {
  const MarkRemark({
    required this.source,
    required this.bytes,
    required this.kind,
    required this.rect,
    required this.words,
    this.page = false,
    this.selector,
    this.trace,
    this.part,
    this.pictures = const {},
    this.element,
    this.said,
  });

  /// The tab's file, its whole path.
  final String source;

  /// The picture's own bytes, a file of [kind]: the tab's file, or a shot of
  /// its page.
  final Uint8List bytes;
  final String kind;

  /// The place, in pixels of the picture.
  final Rect rect;

  /// What the owner wrote of it.
  final String words;

  /// Whether [bytes] are a shot of a page: each is a picture of its own.
  final bool page;

  /// The element of a page ([PlaceMark.selector], [PlaceMark.trace]) or its
  /// part ([PlaceMark.part]), its short name and the beginning of its text.
  final String? selector;
  final String? trace;
  final Rect? part;

  /// What the pictures of a part's element hold ([PlaceMark.pictures]).
  final Map<String, String> pictures;
  final String? element;
  final String? said;
}

/// The words of the window's language a remark's line is written in.
typedef MarkLineWords = ({
  String Function(int number) label,
  String Function(String said) quoted,
  String Function(String element) partOf,
});

/// The drafts of a kind of field that takes remarks, by their keys: draws
/// the frames anew as the lines in the words come and go, and puts remarks
/// in, whether a field shows the draft or not.
final class MarkedDrafts<K> {
  MarkedDrafts({
    required this.pictures,
    required this.into,
    required this.most,
    required this._of,
    required this._put,
    required this._letGo,
    this._busy = _never,
  });

  final MarkPictures pictures;

  /// The folder the pictures drawn go to: the field's own pastes'.
  final String into;

  /// The most pictures a field holds.
  final int most;

  final MarkedWords? Function(K key) _of;
  final void Function(K key, MarkedWords words) _put;

  /// A picture drawn that no draft has now.
  final void Function(String path) _letGo;

  /// Done once the draft by a key is out of its field no more: its words are
  /// being sent, its frames with them, and may come back. Null while they
  /// are not.
  final Future<void>? Function(K key) _busy;

  static Future<void>? _never(Object? key) => null;

  /// The drafts being drawn anew ([refresh]).
  final _drawing = <K>{};

  /// The remarks on their way into the drafts ([add]).
  final _coming = <K, Future<void>>{};

  /// Done once the remarks on their way into the draft by [key] are there or
  /// refused; null with none. Return pressed right after a remark was added
  /// waits for this: the message goes with its frame.
  Future<void>? coming(K key) => _coming[key];

  /// Whether [picture] has to come back among the pictures of [words], which
  /// has no room for it: its line was wiped, another picture took its place,
  /// and the line is there again.
  bool _hasNoRoom(MarkedWords words, MarkedPicture picture) =>
      words.images.length >= most &&
      !words.images.contains(picture.drawn) &&
      picture.living(words.text).isNotEmpty;

  /// Draws anew each picture of the draft by [key] whose frames are not the
  /// ones its words have lines of, until they are: what is written meanwhile
  /// is seen too. A picture that cannot be drawn stays as it was, until the
  /// words change again or are sent.
  Future<void> refresh(K key) async {
    if (!(_of(key)?.isStale ?? false) || !_drawing.add(key)) return;
    try {
      final failed = <String>{};
      while (true) {
        final words = _of(key);
        final stale = words?.marked
            .where((one) => one.staleIn(words.text))
            .where((one) => !failed.contains(one.clean))
            .firstOrNull;
        if (words == null || stale == null) return;
        if (_hasNoRoom(words, stale)) {
          failed.add(stale.clean);
          continue;
        }
        final result = await pictures.draw(stale, words.text, into: into);
        if (result is! MarksOnPicture) {
          failed.add(stale.clean);
          continue;
        }
        final MarkedPicture(:drawn, :shows) = result.picture;
        final now = _of(key);
        final at = now?.marked
            .where((one) => one.clean == stale.clean)
            .firstOrNull;
        if (now == null || at == null) {
          // Sent or joined to another meanwhile.
          if (drawn != null) _letGo(drawn);
          continue;
        }
        if (drawn != null && _hasNoRoom(now, at)) {
          _letGo(drawn);
          failed.add(at.clean);
          continue;
        }
        _put(key, now.withPicture(at.withDrawn(drawn, shows)));
        if (at.drawn case final old?) _letGo(old);
      }
    } finally {
      _drawing.remove(key);
    }
  }

  /// [words], taken out of their field to be sent, with every picture drawn
  /// as they say; or why they cannot go.
  Future<({MarkedWords words, MarkRefusal? refusal})> settle(
    MarkedWords words,
  ) async {
    var settled = words;
    for (final picture in words.marked) {
      if (!picture.staleIn(words.text)) continue;
      if (_hasNoRoom(settled, picture)) {
        return (words: settled, refusal: MarkRefusal.pictures);
      }
      switch (await pictures.draw(picture, words.text, into: into)) {
        case MarksOnPicture(picture: final drawn):
          settled = settled.withPicture(drawn);
        case final failed:
          return (words: settled, refusal: _refusalOf(failed));
      }
    }
    return (words: settled, refusal: null);
  }

  /// Whether the draft by [key] has no room for the picture a remark on the
  /// file [source] needs; with no [source], for one of a page.
  bool isFull(K key, {String? source}) {
    final words = _of(key);
    if (words == null || words.images.length < most) return false;
    return !words.marked.any(
      (one) =>
          source != null &&
          one.source == source &&
          one.stamp.isNotEmpty &&
          one.drawn != null,
    );
  }

  /// Puts [remark] into the draft by [key]: its frame on the picture, its
  /// line and words under what is written, in one step, once the picture is
  /// drawn. Null once it is there; else why not, the draft as it was.
  /// [refusal] is asked until it is put: a command may be begun in the field
  /// while the picture is drawn.
  Future<MarkRefusal?> add(
    K key,
    MarkRemark remark,
    MarkLineWords line, {
    MarkRefusal? Function()? refusal,
  }) {
    final added = _add(key, remark, line, refusal);
    late final Future<void> coming;
    coming =
        Future.wait([
          ?_coming[key],
          added.then<void>((_) {}, onError: (Object _) {}),
        ]).whenComplete(() {
          if (identical(_coming[key], coming)) _coming.remove(key);
        });
    _coming[key] = coming;
    return added;
  }

  Future<MarkRefusal?> _add(
    K key,
    MarkRemark remark,
    MarkLineWords line,
    MarkRefusal? Function()? refusal,
  ) async {
    final stamp = remark.page ? '' : '${sha256.convert(remark.bytes)}';
    MarkedPicture? kept;
    while (true) {
      for (var sent = _busy(key); sent != null; sent = _busy(key)) {
        await sent;
      }
      if (refusal?.call() case final refused?) return refused;
      final now = _of(key) ?? const MarkedWords();
      var picture = now.marked
          .where((one) => one.isOf(remark.source, stamp))
          .firstOrNull;
      if (picture?.drawn == null && now.images.length >= most) {
        return MarkRefusal.pictures;
      }
      if (picture == null) {
        if (kept == null) {
          final copy = await pictures.keep(remark.bytes, kind: remark.kind);
          if (copy == null) return MarkRefusal.unwritten;
          kept = MarkedPicture(
            source: remark.source,
            stamp: stamp,
            clean: copy.path,
            width: copy.width,
            height: copy.height,
            marks: const [],
          );
          // The draft may have changed meanwhile.
          continue;
        }
        picture = kept;
      }
      final number = nextMarkNumber(now.marked);
      final label = line.label(number);
      final text = withRemark(
        now.text,
        markLine(
          label: label,
          source: remark.source,
          quoted: line.quoted,
          partOf: remark.part == null ? null : line.partOf,
          element: remark.element,
          said: remark.said,
        ),
        remark.words,
      );
      final old = picture.drawn;
      final marked = picture.withMarks([
        ...picture.marks,
        PlaceMark(
          number: number,
          label: label,
          rect: remark.rect,
          selector: remark.selector,
          trace: remark.trace,
          part: remark.part,
          pictures: remark.pictures,
        ),
      ]);
      final result = await pictures.draw(marked, text, into: into);
      if (result is! MarksOnPicture) return _refusalOf(result);
      final drawn = result.picture.drawn;
      if (_busy(key) != null ||
          (_of(key) ?? const MarkedWords()) != now ||
          refusal?.call() != null) {
        if (drawn != null) _letGo(drawn);
        continue;
      }
      // By the clean copy: [withPicture] finds the picture as it was.
      _put(
        key,
        MarkedWords(
          text: text,
          images: now.images,
          marked: now.marked,
        ).withPicture(result.picture),
      );
      if (old != null) _letGo(old);
      return null;
    }
  }

  static MarkRefusal _refusalOf(MarksDrawn failed) =>
      failed is MarksTooLarge ? MarkRefusal.tooLarge : MarkRefusal.unwritten;
}
