/// A task's feed as one page of markdown, each entry in a frame of its own,
/// as the Conversation draws a session's: «вообще во всём сделай оформление
/// как в Беседе» (the owner, 2026-11-28). What the page cannot draw — the
/// pictures, the tick of an entry read, the actions under an entry — its
/// view puts over it, where [TrackerPage] says it goes.
library;

import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:intl/intl.dart';

import '../app/formatting.dart';
import '../changes/line_comment_card.dart' show lineCommentWhere;
import '../changes/line_comments.dart';
import '../changes/task_changes.dart' show ChangesNear;
import '../console/console_link.dart' show consoleLinkIsPage;
import '../console/conversation_view.dart'
    show conversationFenceClosed, conversationLinesBroken;
import '../console/quoting.dart';
import '../l10n/app_localizations.dart';
import '../markdown/md_ansi.dart';
import '../markdown/md_doc.dart';
import '../markdown/md_inline.dart';
import '../markdown/md_text.dart' show mdFenceLeftOpen;
import 'tracker_directory.dart';
import 'tracker_edits.dart';
import 'tracker_folds.dart';
import 'tracker_model.dart';
import 'tracker_numbers.dart' show trackerTaskAddress;
import 'tracker_offers.dart';
import 'tracker_questions.dart';
import 'tracker_routine_words.dart' show routineWhyWords;
import 'tracker_search.dart' show trackerArchiveMoment;

/// An entry of a [TrackerPage]: where it stands in the page's text and what
/// its view puts over it; or a row its service notes are folded into
/// ([fold]), which is no entry and takes nothing but its press.
final class TrackerPageEntry {
  const TrackerPageEntry({
    required this.index,
    required this.frame,
    required this.pictures,
    required this.pictureRows,
    required this.canReply,
    required this.canEdit,
    required this.canDelete,
    required this.mine,
    required this.note,
    required this.caption,
    required this.replies,
    required this.quoted,
    required this.quote,
    required this.repliesMark,
    required this.replyLines,
    required this.read,
    this.offer,
    this.offerOpen = false,
    this.offerAdvice,
    this.question,
    this.acceptNear = false,
    this.edit,
    this.editStale = false,
    this.fold,
    this.opens,
    this.comments = const [],
  });

  /// A row of service notes folded away, standing at entry [index]; the
  /// notes stand under it once it is open.
  const TrackerPageEntry.row(
    TrackerFold this.fold, {
    required this.index,
    required this.frame,
    required this.opens,
  }) : pictures = const [],
       pictureRows = 0,
       canReply = false,
       canEdit = false,
       canDelete = false,
       mine = false,
       note = false,
       caption = '',
       replies = const [],
       quoted = null,
       quote = null,
       repliesMark = null,
       replyLines = const [],
       read = false,
       offer = null,
       offerOpen = false,
       offerAdvice = null,
       question = null,
       acceptNear = false,
       edit = null,
       editStale = false,
       comments = const [];

  /// Its place in the task's entries.
  final int index;

  /// What a [TrackerPageEntry.row] folds; null for an entry.
  final TrackerFold? fold;

  /// The words a click on which opens or folds it, [start, end] in the
  /// page's text, and what it is known by while open: a row's, a short
  /// card's (an answered question, a round's result), the first line of an
  /// open one. Null for one with nothing to open.
  final ({int start, int end, TrackerFoldKey key})? opens;

  /// The comments on the task's changes it is a packet of: where the place
  /// of each stands in the page's text, and the comment's own id, which a
  /// click on it opens (task 382).
  final List<({int start, int end, String id})> comments;

  /// Its place among the feed's places ([TrackerPage.placeOfFrame]).
  int get place => fold == null ? index : trackerFoldPlace(index);

  /// Its frame's place in [TrackerPage.frames].
  final int frame;

  /// The names of its pictures in the task's folder, in their order.
  final List<String> pictures;

  /// How many lines its pictures stand in, at the top of its frame.
  final int pictureRows;

  /// Whether it may be answered, changed and deleted, its pictures taken
  /// out: none of it on a duplicate or a broken header, whose every change
  /// the helper refuses (codex review 2026-11-30, finding 12), nor in a
  /// feed shown read only.
  final bool canReply, canEdit, canDelete;

  /// Whether it is the owner's, or the tracker's own note.
  final bool mine, note;

  /// Its words as the file has them, with no quote and no pictures: what
  /// an edit or a reply starts from.
  final String caption;

  /// The entries that answer it, oldest first.
  final List<int> replies;

  /// The entry it answers, when it does and that one is in the feed.
  final int? quoted;

  /// Where its quote, its count of replies and each reply's line unfolded
  /// under it stand in the page's text, [start, end).
  final ({int start, int end})? quote, repliesMark;
  final List<({int reply, int start, int end})> replyLines;

  /// Whether it is the owner's and a session has read it as it is.
  final bool read;

  /// The number of the offer it makes the owner, when it is one (task 167).
  final int? offer;

  /// Whether that offer waits for the owner's press in this feed: its last
  /// line is left blank for the feed to put its decisions over.
  final bool offerOpen;

  /// The decision that offer's session recommends, which its press wears
  /// a star for (task 185); none when it named none.
  final TrackerOfferAdvice? offerAdvice;

  /// The session's question it asks, while it waits for the owner's answer
  /// in this feed (task 267): its last lines are left blank for the feed to
  /// put the answers and the field over.
  final TrackerQuestion? question;

  /// Whether the owner's words of it meant to accept the gate the item
  /// waits at, and the tracker did not count them (task 256): its last
  /// line is left blank for the feed to put «Accept» over, as an open
  /// offer's decisions.
  final bool acceptNear;

  /// A session's edit of a periodic task it proposes, while it waits for
  /// the owner's press in this feed (task 334): its last lines are left
  /// blank for the feed to put «Accept» and «Reject» over.
  final TrackerRoutineEdit? edit;

  /// Whether that edit was written over a task changed since: it can only
  /// be rejected.
  final bool editStale;
}

/// A task's feed as a page: its [text] and [frames] for [MdGridView], and
/// its [entries], one for each of the task's it shows; before them its
/// [request] and the frame of its [files].
final class TrackerPage {
  const TrackerPage({
    required this.text,
    required this.frames,
    required this.entries,
    required this.count,
    this.request,
    this.files,
  });

  final String text;
  final List<MdFrame> frames;
  final List<TrackerPageEntry> entries;

  /// How many entries the task has, the ones not shown among them: the
  /// place after the last ([TrackerPageEntry.index]).
  final int count;

  /// The task's request, its first entry by the owner, its
  /// [TrackerPageEntry.index] [trackerRequestEntry]; none when it has no
  /// words and none can be given it.
  final TrackerPageEntry? request;

  /// The frame the folder's files stand over, under the request, and how
  /// many lines they take; none for a folder of none.
  final ({int frame, int rows})? files;

  /// How many frames stand before the first entry's: the request's and
  /// the files'.
  int get before => (request == null ? 0 : 1) + (files == null ? 0 : 1);

  /// The entry [index] names, the request's for [trackerRequestEntry];
  /// none past them, or for one not shown. Never a row.
  TrackerPageEntry? entry(int index) => index == trackerRequestEntry
      ? request
      : _at(index, (entry) => entry.fold == null);

  /// The row standing at entry [index]; none when the feed has none there.
  TrackerPageEntry? row(int index) => _at(index, (entry) => entry.fold != null);

  /// What of entry [index] is [wanted]: it and its row share the index.
  TrackerPageEntry? _at(int index, bool Function(TrackerPageEntry) wanted) {
    for (var at = _shownTo(index) - 1; at >= 0; at--) {
      if (entries[at].index != index) return null;
      if (wanted(entries[at])) return entries[at];
    }
    return null;
  }

  /// How many of [entries] stand at entry [index] or before it.
  int _shownTo(int index) {
    var from = 0, to = entries.length;
    while (from < to) {
      final middle = (from + to) >> 1;
      if (entries[middle].index <= index) {
        from = middle + 1;
      } else {
        to = middle;
      }
    }
    return from;
  }

  /// The entry frame [frame] is of; none for the files': under them the
  /// request's words were offered (codex review of task 115, finding 7).
  TrackerPageEntry? entryOfFrame(int frame) {
    if (request case final request? when request.frame == frame) {
      return request;
    }
    if (files?.frame == frame) return null;
    final at = frame - before;
    return at >= 0 && at < entries.length ? entries[at] : null;
  }

  /// The place among the entries [frame] stands at, as a reading spot
  /// keeps it: [trackerRequestEntry] for the request's,
  /// [trackerFilesEntry] for the files', the entry's index for an entry's,
  /// [trackerFoldPlace] for a row's.
  int placeOfFrame(int frame) {
    if (request?.frame == frame) return trackerRequestEntry;
    if (files?.frame == frame) return trackerFilesEntry;
    return entryOfFrame(frame)?.place ?? count;
  }

  /// The frame of the place [place] names, as [placeOfFrame] gives it: the
  /// request's and the files' by their own, whatever stands before them now,
  /// a file come or gone moving no spot (codex review of task 115,
  /// finding 5); the nearest entry or row shown before it for one not shown
  /// (tasks 447 and 449); the first frame for one the page has no more.
  int frameOfPlace(int place) {
    if (place == trackerRequestEntry) return request?.frame ?? 0;
    final first = files?.frame ?? request?.frame ?? 0;
    if (place == trackerFilesEntry) return first;
    if (named(place) case final named?) return named.frame;
    // A row's place says its entry the same way back.
    final index = place >= 0 ? place : trackerFoldPlace(place);
    if (index >= count) return 0;
    final before = _shownTo(index);
    return before == 0 ? first : entries[before - 1].frame;
  }

  /// The entry or the row of [place], as [placeOfFrame] gives it, the
  /// request's among them; none for one not shown and for the files'.
  TrackerPageEntry? named(int place) => switch (place) {
    trackerFilesEntry => null,
    >= trackerRequestEntry => entry(place),
    _ => row(trackerFoldPlace(place)),
  };

  /// The source offset [offset] into the place [place]: no further than its
  /// frame; the end of the frame before it for an entry or a row not shown.
  int sourceOf(int place, int offset) {
    final frame = frameOfPlace(place);
    final start = frames[frame].start, end = endOf(frame);
    final gone =
        place != trackerRequestEntry &&
        place != trackerFilesEntry &&
        named(place) == null;
    return gone ? end : (start + offset).clamp(start, end);
  }

  /// Where the words of [frame] end in the [text].
  int endOf(int frame) => frame + 1 < frames.length
      ? math.max(frames[frame].start, frames[frame + 1].start - 2)
      : text.length;

  /// Where [source] of this page stands on [next], the same feed made anew:
  /// as far into the same entry, though entries before it came or went.
  int sourceOn(TrackerPage next, int source) {
    if (frames.isEmpty || next.frames.isEmpty) return source;
    var at = 0;
    for (final (index, frame) in frames.indexed) {
      if (frame.start > source) break;
      at = index;
    }
    return next.sourceOf(placeOfFrame(at), source - frames[at].start);
  }
}

/// The request's place among a feed's entries ([TrackerPageEntry.index],
/// [TrackerEntryName.entry]), before the first: «из шапки задачи вынеси
/// текст "Что надо сделать" в ленту задачи в виде первого авторского
/// комментария с возможностью ответить и изменить. удалять не надо» (the
/// owner's task 115, 2026-12-05).
const trackerRequestEntry = -1;

/// The place of the folder's files under the request among a feed's
/// places ([TrackerPage.placeOfFrame]): no entry, but a reading spot may
/// stand on them.
const trackerFilesEntry = -2;

/// The place of the row standing at entry [index] among a feed's places,
/// under the request's and the files'; and of such a place, its entry.
int trackerFoldPlace(int index) => -3 - index;

/// The writer a reply's quote names the request by: its head is
/// `> request` ([trackerRequestQuote]).
const trackerRequestAuthor = 'request';

/// The name a reply to the request and its edit know it by.
const trackerRequestName = TrackerEntryName(
  entry: trackerRequestEntry,
  at: '',
  author: trackerRequestAuthor,
);

/// What a reply to the request [body] starts with, as the helper quotes
/// an entry (`TrackerFormat.quoting`): `> request`, then up to three lines
/// of its words, 300 characters at most, «(picture)» when it has none but
/// pictures, and a blank line. The helper names an entry it quotes by its
/// time and writer, which the request has neither of.
String trackerRequestQuote(String body) {
  final words = body
      .replaceAll('\r\n', '\n')
      .replaceAll(trackerPictureLink, '')
      .trim()
      .replaceAll(RegExp(r'\n\s*\n(\s*\n)+'), '\n\n');
  var room = 300;
  final lines = <String>[];
  for (final line in words.split('\n').take(3)) {
    if (room <= 0) break;
    final cut = line.length > room ? line.substring(0, room) : line;
    room -= cut.length;
    lines.add(cut.trimRight());
  }
  final said = words.isEmpty
      ? [if (trackerPictureLink.hasMatch(body)) '(picture)']
      : lines;
  final quote = [
    '> $trackerRequestAuthor',
    for (final line in said) line.isEmpty ? '>' : '> $line',
  ].join('\n');
  return '$quote\n\n';
}

/// The sign of an entry by another session than the one at work on the
/// item (task 252): a small square, «маленький квадрат, желтый из
/// палитры, текст тоже желтым» (the owner, 2026-12-10).
const trackerForeignSign = '▪';

/// The name of the session [author] names, `session <name>` as the helper
/// signs a session's entry; [author] itself otherwise.
String trackerSessionName(String author) => author.startsWith('session ')
    ? author.substring('session '.length)
    : author;

/// The sign of an entry by [author], as the feed draws it: ❯ the owner's,
/// ◇ the tracker's and a verdict's, ⏺ a session's. «ответы агента как
/// в истории через большую точку теми же цветами. мои промпты - как
/// в Беседе. комментарии трекера - как "Сейчас"» (the owner, 2026-11-28).
String trackerSignOf(String author) => switch (author) {
  'owner' || trackerRequestAuthor => '❯',
  'note' || 'verdict accepted' || 'verdict returned' => '◇',
  _ => trackerSessionSign,
};

/// The sign of a session's words ([trackerSignOf]).
const trackerSessionSign = '⏺';

/// The [MdInk] of an entry by [author]'s frame: the owner's words as
/// a prompt's on the Conversation's page, the tracker's as its «Сейчас».
int trackerInkOf(String author) => switch (author) {
  'owner' => MdInk.said,
  'note' ||
  'verdict accepted' ||
  'verdict returned' => MdInk.accent | MdInk.step,
  _ => 0,
};

/// What stands in an entry of pictures alone, under its pictures' last
/// line: the page draws a frame round some words, and this one draws
/// blank. U+2800, which no reading of white space takes away.
const trackerPictureFill = '⠀';

/// [task]'s feed as a page [columns] wide. [pictureRows] says how many
/// lines the pictures at the given paths take, the given columns wide;
/// [unfolded], the entries
/// whose replies are listed under them; [when], an entry's time. A task's
/// number, `#N`, stays as written: the view's Markdown links it
/// ([MdNumberLinks]).
/// A feed [readOnly], its item archived or on its way there, offers no
/// entry to be answered, changed or deleted. [stageName] names a stage of
/// the workflow by its key in the service entries ([trackerNoted]).
///
/// Before the entries stand the task's [request], the owner's first entry,
/// to be answered and changed but not deleted, its words [words]'s hint
/// while it has none and [requestEdits]; and under it, [fileRows] lines for
/// the folder's files, which the feed puts over the page there. A null
/// [request] has no frame.
///
/// [acceptNear] are the places of the owner's entries under which the feed
/// offers «Accept» (task 256, [TrackerTask.nearAccepts]): a blank line is
/// left under their words for it. The request, which is no entry after a
/// handing over, never has one.
///
/// The owner's words to the session's console ([TrackerEntry.typed]) are
/// left out unless [typedShown], but for one of [acceptNear]: «Accept» needs
/// the words it stands under. A comment sent to the session at work says so
/// while there is one to answer it ([toSession], task 447).
///
/// The notes that only say how the work goes are folded into a row for each
/// stay on a stage, and an answered question and a round's result stand
/// short ([trackerFoldsOf], task 449): but for those [opened] names, by the
/// entry a row or a card stands at.
///
/// A task of another project a note names by its path is a link when
/// [directory] has it ([_taskInLinked], task 527).
TrackerPage trackerPage(
  TrackerTask task, {
  required AppLocalizations words,
  required int columns,
  required int Function(List<String> paths, int columns) pictureRows,
  required String Function(String at) when,
  Set<int> unfolded = const {},
  bool readOnly = false,
  String? Function(String key)? stageName,
  String? request,
  bool requestEdits = false,
  int fileRows = 0,
  Set<int> acceptNear = const {},
  bool typedShown = false,
  bool toSession = false,
  Set<TrackerFoldKey> opened = const {},
  TrackerDirectory? directory,
}) {
  bool shows(int index) =>
      index < 0 ||
      !task.entries[index].typed ||
      typedShown ||
      acceptNear.contains(index);
  final open = !task.item.duplicate && !task.item.headerBroken && !readOnly;
  final replies = trackerRepliesOf(task);
  // The owner's decisions on the offers, by offer (task 167).
  final decisions = trackerOfferDecisionsOf(task);
  // How the sessions' questions ended, by question (task 267).
  final ends = trackerQuestionEndsOf(task);
  final folds = trackerFoldsOf(task);
  // How the sessions' edits of a periodic task ended, by edit (task 334).
  final editEnds = trackerEditEndsOf(task);
  String? endedAt(int question) => switch (folds.ended[question]) {
    final at? => when(at),
    null => null,
  };
  final text = StringBuffer();
  final frames = <MdFrame>[];
  final entries = <TrackerPageEntry>[];
  TrackerPageEntry? requestEntry;
  ({int frame, int rows})? filesFrame;

  void add(int index, TrackerEntry entry) {
    if (frames.isNotEmpty) text.write('\n\n');
    final start = text.length;
    final asked = index == trackerRequestEntry;
    final mine = asked || entry.author == 'owner';
    final note = entry.author == 'note';
    // A file a session put: its picture under the note's words, or its name
    // a link to it (the owner, 2026-11-30: a session left to show it on its
    // own forgets).
    final put = note ? trackerPutFile(entry.text) : null;
    // A brief the tracker gave a reviewer (task 388): its name a link to
    // its file in the item's folder.
    final brief = note ? trackerBriefGiven(entry.text) : null;
    // And one it gave a judge (task 389).
    final judge = note ? trackerJudgeBriefGiven(entry.text) : null;
    // A session's edit of the request: what it changed, drawn by words.
    final edit = note ? trackerRequestEdit(entry.text) : null;
    // A title a session or the owner's press gave the item (task 669).
    final renamed = note ? trackerRenamed(entry.text) : null;
    // A session's offer to the owner, drawn as a card: its decisions go
    // over its last line while it is open (task 167).
    final offer = note ? trackerOfferOf(entry.text) : null;
    final offerState = offer == null
        ? null
        : trackerOfferStateOf(task.item, offer.number, decisions);
    final offerOpen = offerState == TrackerOfferState.open && open;
    // A session's question to the owner, a card as an offer is, its answers
    // over its last lines while it waits (task 267).
    final question = note ? trackerQuestionOf(entry.text) : null;
    final questionState = question == null
        ? null
        : trackerQuestionStateOf(task.item, question.number, ends);
    final asks = open && (questionState?.waits ?? false);
    // What stands short till it is opened (task 449).
    final folding =
        questionState == TrackerOfferState.answered ||
        (note && _reviewFolds(entry.text));
    final foldKey = trackerFoldKey(entry);
    final unfoldedCard = folding && opened.contains(foldKey);
    // A session's edit of a periodic task, a card as an offer is, its
    // presses over its last line while it waits (task 334).
    final routineEdit = note ? trackerRoutineEditOf(entry.text) : null;
    final editState = routineEdit == null
        ? null
        : trackerEditStateOf(task.item, routineEdit.number, editEnds);
    final editOpen = editState == TrackerOfferState.edit && open;
    final editStale =
        editState == TrackerOfferState.edit &&
        (task.editFacts(routineEdit!.number)?.stale ?? false);
    // Deleted since, by the window or by hand: its name plain, with no
    // picture and no link that leads nowhere.
    final gone = put != null && !task.files.contains(put.file);
    final putPicture = put != null && !gone && trackerIsPicture(put.file);
    final nextRun = entry.author == 'owner' && task.item.isRoutine
        ? trackerNextRunOnceSaid(words, entry.text, when)
        : null;
    final split = nextRun != null
        ? (quote: null, rest: nextRun)
        : note
        ? (
            quote: null,
            rest: trackerNoted(
              words,
              entry.text,
              epic: task.item.isEpic,
              release: task.item.isRelease,
              stageName: stageName,
            ),
          )
        : asked
        ? (quote: null, rest: entry.text)
        : trackerSplitQuote(entry.text);
    final pictures = <String>[];
    final said = split.rest
        .replaceAllMapped(trackerPictureLink, (match) {
          pictures.add(match[1]!);
          return '';
        })
        .trim()
        .replaceAll(RegExp(r'\n{3,}'), '\n\n');
    if (putPicture) pictures.add(put.file);
    final verdict = switch (entry.author) {
      'verdict accepted' => words.trackerAuthorAccepted,
      'verdict returned' => words.trackerAuthorReturned,
      _ => null,
    };
    // Another session's words (task 252): its name before the time.
    final foreign = entry.foreign && !note && !mine && verdict == null;
    // On its way to the session at work: what it says is answered in this
    // feed, and goes from it then (task 447).
    final sent = entry.sent && toSession && open;
    // The request's time is the task's, when it says one.
    final aside = asked && entry.at.isEmpty
        ? ''
        : foreign
        ? '${trackerSessionName(entry.author)} · ${when(entry.at)} '
        : entry.typed
        ? '${words.trackerEntryTyped(when(entry.at))} '
        : sent
        ? '${words.trackerEntrySent(when(entry.at))} '
        : '${when(entry.at)} ';
    final pictureLines = pictures.isEmpty
        ? 0
        : pictureRows([
            for (final name in pictures) '${task.folder}/$name',
          ], trackerPictureColumns(columns, aside));
    var rows = pictureLines;
    final spans = <({int start, int end, int ink})>[];
    // What the page puts here beside the words ([MdFrame.unsaid]).
    final unsaid = <({int start, int end})>[];
    void fill() {
      final from = text.length;
      text.write(trackerPictureFill);
      unsaid.add((start: from, end: text.length));
    }

    // The quote of the entry it answers: its writer's sign and its first
    // words, quieter, in a markdown quote two lines high at most.
    ({int start, int end})? quoteAt;
    int? quoted;
    if (split.quote case final quote?) {
      final of = trackerQuotedBy(task, index, quote);
      quoted = of != null && shows(of) ? of : null;
      final gist = quote.text == '(picture)'
          ? words.trackerPicture
          : quote.text.replaceAll(RegExp(r'\s+'), ' ').trim();
      // The first lines of a frame stop before its time; its room stands
      // over them.
      final narrow = rows >= 2 ? 0 : 2 - rows;
      final sign = '${trackerSignOf(quote.author)} ';
      final lines = _quoteLines(
        '$sign$gist',
        first: columns - 4 - (narrow > 0 ? aside.length + 2 : 0),
        second: columns - 4 - (narrow > 1 ? aside.length + 2 : 0),
      );
      final from = text.length;
      text.write([for (final line in lines) '> ${_plain(line)}'].join('  \n'));
      quoteAt = (start: from, end: text.length);
      unsaid.add((start: from, end: from + '> $sign'.length));
      spans.add((start: from, end: text.length, ink: MdInk.quiet));
    }

    final shown = verdict == null
        ? said
        : said.isEmpty
        ? verdict
        : words.trackerVerdictSays(verdict, said);
    // A request with no words, which the owner can give it, says what goes
    // there, quieter, as its field did.
    final hint = asked && said.isEmpty && pictures.isEmpty && requestEdits;
    // The owner's words the tracker did not count as acceptance: a blank
    // line under them for «Accept» (task 256).
    final near =
        open && !asked && entry.author == 'owner' && acceptNear.contains(index);
    // The owner's comments on the changes, drawn of what the task keeps of
    // them; of the entry's own words when that does not read (task 382).
    final packet = switch (entry.packet) {
      final number? when mine && !asked => _packetBody(
        words,
        task.lineComments,
        number,
      ),
      _ => null,
    };
    final comments = <({int start, int end, String id})>[];
    final edited = packet != null
        ? (text: packet.text, spans: packet.spans)
        : edit != null
        ? _requestEditBody(words, edit)
        : renamed != null
        ? _renamedBody(words, renamed)
        : offer != null
        ? _offerBody(
            words,
            offer,
            offerState!,
            decisions[offer.number],
            directory: directory,
            pressLines: offerOpen
                ? trackerOfferPresses(
                    words,
                    offer.advice,
                    columns - MdFrame.lead,
                  ).lines
                : 0,
          )
        : routineEdit != null
        ? _editBody(
            words,
            routineEdit,
            editState!,
            stale: editStale,
            scriptThere: switch (routineEdit.script) {
              final script? => task.files.contains(script),
              null => false,
            },
            pressLines: editOpen
                ? trackerEditPresses(
                    words,
                    routineEdit,
                    stale: editStale,
                    columns: columns - MdFrame.lead,
                  ).lines
                : 0,
          )
        : question != null && folding && !unfoldedCard
        ? _questionShort(
            words,
            question,
            ends[question.number],
            at: endedAt(question.number),
          )
        : question != null
        ? _questionBody(
            words,
            question,
            questionState!,
            ends[question.number],
            at: endedAt(question.number),
            stageName: stageName,
            answerLines: asks
                ? trackerQuestionPresses(question, columns - MdFrame.lead).lines
                : 0,
          )
        : null;
    var body = hint
        ? _plain(words.trackerRequestHint)
        : edited != null
        ? edited.text
        : gone
        ? _plain(words.trackerNoteFileGone(put.by, put.file))
        : put != null && !putPicture
        ? _plain(words.trackerNoteFile(put.by, _fileMark))
              .replaceFirst(_fileMark, '[${_plain(put.file)}](${put.file})')
        : brief != null
        ? _plain(
            words.trackerNoteBriefGiven(
              brief.by,
              _fileMark,
              stageName?.call(brief.stage) ?? brief.stage,
            ),
          ).replaceFirst(_fileMark, '[${brief.number}](${brief.file})')
        : judge != null
        ? _plain(
            words.trackerNoteJudgeBriefGiven(
              judge.by,
              _fileMark,
              '${judge.on}',
            ),
          ).replaceFirst(_fileMark, '[${judge.number}](${judge.file})')
        : note
        // The links to the briefs a round's result names (tasks 388, 389)
        // are the note's own, not words to escape.
        ? _elsewhereLinked(
            _plain(shown),
            entry.text,
            directory,
          ).replaceAllMapped(
            _escapedBriefLink,
            (m) => '[${m[1]}](briefs/${m[1]}/brief.md)',
          )
        : verdict != null
        ? _plain(shown)
        : conversationLinesBroken(_goneFilesPlain(words, shown, task.files));
    // A finding and a question are the session's words to the owner, though
    // the tracker writes them down as its notes: drawn as a session's, or
    // what waits for the owner is the dimmest of the feed (task 267). A
    // stage's outcome is the session's too (task 449).
    final says =
        offer != null ||
        question != null ||
        routineEdit != null ||
        (note && _outcome.hasMatch(entry.text.trim()));
    if (folding && question == null) {
      final head = body.split('\n').first.trimRight();
      body = unfoldedCard ? '$_unfoldedSign $body' : '$_foldedSign $head';
    } else if (folds.of.containsKey(index) && !says) {
      // An item under its row.
      body = '· $body';
    }
    ({int start, int end, TrackerFoldKey key})? opens;
    if (body.isNotEmpty) {
      if (quoteAt != null) text.write('\n\n');
      if (folding) {
        final head = unfoldedCard ? body.split('\n').first.trimRight() : body;
        opens = (
          start: text.length,
          end: text.length + head.length,
          key: foldKey,
        );
      }
      if (hint) {
        spans.add((
          start: text.length,
          end: text.length + body.length,
          ink: MdInk.quiet,
        ));
      }
      if (packet != null) {
        for (final one in packet.places) {
          comments.add((
            start: text.length + one.start,
            end: text.length + one.end,
            id: one.id,
          ));
        }
      }
      if (edited != null) {
        final at = text.length;
        for (final span in edited.spans) {
          spans.add((
            start: at + span.start,
            end: at + span.end,
            ink: span.ink,
          ));
        }
      }
      // Among the feed's entries, not one of them: quieter (task 447).
      if (entry.typed) {
        spans.add((
          start: text.length,
          end: text.length + body.length,
          ink: MdInk.quiet,
        ));
      }
      text.write(body);
      if (_presses.firstMatch(body) case final left?) {
        final end = text.length;
        unsaid.add((start: end - left[0]!.length, end: end));
      }
      // A fence left open closes, or it takes the entries after it.
      if (mdFenceLeftOpen(body) case final marks?) text.write('\n$marks');
      if (near) {
        text.write('\n\n');
        fill();
      }
    } else if (quoteAt == null) {
      // Pictures alone: their last line is the filler's.
      fill();
      if (rows > 0) rows--;
    }

    // How many replies it has, and each one's line when unfolded.
    final answers = replies[index] ?? const <int>[];
    ({int start, int end})? repliesAt;
    final replyAt = <({int reply, int start, int end})>[];
    if (answers.isNotEmpty) {
      text.write('\n\n');
      final from = text.length;
      text.write(words.trackerReplies(answers.length));
      repliesAt = (start: from, end: text.length);
      spans.add((start: from, end: text.length, ink: MdInk.accent));
      if (unfolded.contains(index)) {
        for (final reply in answers) {
          text.write('  \n');
          final at = text.length;
          final of = task.entries[reply];
          text.write(
            _plain(
              '↳ ${when(of.at)} ${trackerSignOf(of.author)} '
              '${trackerGist(words, of)}',
            ),
          );
          replyAt.add((reply: reply, start: at, end: text.length));
          spans.add((start: at, end: text.length, ink: MdInk.accent));
        }
      }
      unsaid.add((start: from, end: text.length));
    }

    frames.add(
      MdFrame(
        start: start,
        mark: foreign
            ? trackerForeignSign
            : says
            ? trackerSessionSign
            : trackerSignOf(entry.author),
        ink: foreign
            ? MdInk.otherSession
            : says
            ? 0
            : trackerInkOf(entry.author),
        markInk: foreign ? MdInk.bold : 0,
        // The owner's words on the panels' ground, as the
        // Conversation's prompts: «промптам добавь фон как у сводки» (the
        // owner, 2026-11-29).
        ground: entry.author == 'owner' && !entry.typed
            ? MdGround.said
            : MdGround.none,
        aside: aside.isEmpty ? null : aside,
        room: rows,
        spans: spans,
        unsaid: unsaid,
      ),
    );
    final made = TrackerPageEntry(
      index: index,
      frame: frames.length - 1,
      pictures: List.unmodifiable(pictures),
      pictureRows: pictureLines,
      // The request is answered once it says something, changed while it
      // can be, and never deleted.
      // The words the tracker judged the work by stay as they were said
      // (task 447).
      canReply: asked
          ? open && (said.isNotEmpty || pictures.isNotEmpty)
          : !note && !entry.typed && entry.packet == null && open,
      // Nor do the comments sent to a session, which it answers one by one.
      canEdit: asked
          ? open && requestEdits
          : mine && !entry.typed && entry.packet == null && open,
      canDelete: !asked && !entry.typed && entry.packet == null && open,
      mine: mine,
      note: note,
      caption: said,
      replies: answers,
      quoted: quoted,
      quote: quoteAt,
      repliesMark: repliesAt,
      replyLines: List.unmodifiable(replyAt),
      read:
          !asked &&
          mine &&
          !entry.typed &&
          (sent ? entry.seen : trackerReadByAgent(task, index)),
      offer: offer?.number,
      offerOpen: offerOpen,
      offerAdvice: offer?.advice,
      question: asks ? question : null,
      acceptNear: near && body.isNotEmpty,
      edit: editOpen ? routineEdit : null,
      editStale: editStale,
      opens: opens,
      comments: List.unmodifiable(comments),
    );
    if (asked) {
      requestEntry = made;
    } else {
      entries.add(made);
    }
  }

  // The row of [fold]: the stage's name, and how many notes a click opens.
  void addRow(TrackerFold fold) {
    if (frames.isNotEmpty) text.write('\n\n');
    final start = text.length;
    final stage = fold.stage;
    final said = [
      if (stage != null) stageName?.call(stage) ?? stage,
      if (fold.count > 0) words.trackerServiceNotes(fold.count),
    ].join(' · ');
    final sign = opened.contains(fold.key) ? _unfoldedSign : _foldedSign;
    text.write(fold.count > 0 ? '$sign ${_plain(said)}' : _plain(said));
    frames.add(
      MdFrame(
        start: start,
        mark: trackerSignOf('note'),
        ink: trackerInkOf('note'),
        aside: '${when(fold.at)} ',
      ),
    );
    entries.add(
      TrackerPageEntry.row(
        fold,
        index: fold.index,
        frame: frames.length - 1,
        opens: fold.count > 0
            ? (start: start, end: text.length, key: fold.key)
            : null,
      ),
    );
  }

  if (request != null) {
    add(
      trackerRequestEntry,
      TrackerEntry(at: task.item.created ?? '', author: 'owner', text: request),
    );
  }
  // The files under the request, as they stood under its field: lines left
  // blank for the feed to put them over.
  if (fileRows > 0) {
    if (frames.isNotEmpty) text.write('\n\n');
    final start = text.length;
    text.write(trackerPictureFill);
    frames.add(
      MdFrame(
        start: start,
        room: fileRows - 1,
        unsaid: [(start: start, end: text.length)],
      ),
    );
    filesFrame = (frame: frames.length - 1, rows: fileRows);
  }
  for (final (index, entry) in task.entries.indexed) {
    // Its card says it.
    if (folds.told.contains(index)) continue;
    final row = folds.rows[index];
    if (row != null && row.stage == null) addRow(row);
    final folded = folds.of[index];
    final hidden = folded != null && !opened.contains(folded.key);
    // A session's step onto a stage is the stage's row; the owner's return
    // to one stands over it.
    final step =
        entry.author == 'note' &&
        row != null &&
        trackerNoteStage(entry.text) != null;
    if (shows(index) && !hidden && !step) add(index, entry);
    if (row != null && row.stage != null) addRow(row);
  }
  return TrackerPage(
    text: '$text',
    frames: List.unmodifiable(frames),
    entries: List.unmodifiable(entries),
    count: task.entries.length,
    request: requestEntry,
    files: filesFrame,
  );
}

/// The blank lines a card ends with, left for its buttons.
final _presses = RegExp('(?:$trackerPictureFill(?:  \n)?)+\$');

/// What a row or a card that a click opens starts with, folded and open.
const _foldedSign = '▸', _unfoldedSign = '▾';

/// A link to a file of the item's folder by its bare name, as a comment
/// with a file shows it: `[name](name)`; not a picture's.
final _fileLink = RegExp(r'(?<!!)\[((?:\\.|[^\]\\])*)\]\(([^)\s/:#]+)\)');

/// [said] with each link to a file of the folder no longer among [files]
/// its words plain, marked deleted: a link that leads nowhere is not drawn
/// as one (the owner, 2026-11-30, task 44: a file of a comment deleted by
/// the × of the heading).
String _goneFilesPlain(
  AppLocalizations words,
  String said,
  List<String> files,
) => said.replaceAllMapped(
  _fileLink,
  (match) => files.contains(match[2])
      ? match[0]!
      : words.trackerFileGone(_linkingNothing(match[1]!)),
);

/// [label], a link's words, with its numbers and routines' keys words when
/// it is no link: `\#12`, `\@mail`. A code span takes no such mark, and one
/// that is a number whole would link: its words stand without the backticks.
String _linkingNothing(String label) => label.splitMapJoin(
  _codeSpan,
  onMatch: (match) =>
      _itemMark.hasMatch(match[1]!) ? _marked(_plain(match[1]!)) : match[0]!,
  onNonMatch: _marked,
);

String _marked(String words) =>
    words.replaceAllMapped(_itemMark, (match) => '\\${match[0]}');

final _codeSpan = RegExp('`+([^`]+)`+');

/// The `#` of a number or the `@` of a routine's key, not escaped already.
final _itemMark = RegExp(r'(?<!\\)(?:#(?=[0-9])|@(?=[a-z]))');

/// How many columns an entry's pictures stand across on a page [columns]
/// wide: from its words' column to the gap before its [aside].
int trackerPictureColumns(int columns, String aside) =>
    math.max(1, columns - MdFrame.lead - MdFrame.beforeAside - aside.length);

/// [said] on two lines at most, [first] and [second] columns wide, cut at
/// a word where it can be, «…» at the end of what does not fit.
List<String> _quoteLines(
  String said, {
  required int first,
  required int second,
}) {
  final one = first < 8 ? 8 : first, two = second < 8 ? 8 : second;
  if (said.length <= one) return [said];
  var cut = said.lastIndexOf(' ', one);
  if (cut <= 0) cut = one;
  final head = said.substring(0, cut).trimRight();
  final rest = said.substring(cut).trimLeft();
  if (rest.length <= two) return [head, rest];
  return [head, '${rest.substring(0, two - 1).trimRight()}…'];
}

/// [words] with the marks markdown reads escaped: words of the window, not
/// of a writer, drawn as they are.
String _plain(String words) =>
    words.replaceAllMapped(RegExp(r'[\\`*_\[\]<>#~|!]'), (m) => '\\${m[0]}');

/// The replies of [task]'s entries, by the place of the entry they answer,
/// each list oldest first; the owner's words the feed does not show are
/// none ([TrackerEntry.typed]).
Map<int, List<int>> trackerRepliesOf(TrackerTask task) {
  final replies = <int, List<int>>{};
  for (final (index, entry) in task.entries.indexed) {
    if (entry.author == 'note' || entry.typed) continue;
    final quote = trackerSplitQuote(entry.text).quote;
    // [trackerRequestEntry] for the request's.
    if (quote == null) continue;
    if (trackerQuotedBy(task, index, quote) case final at?) {
      (replies[at] ??= []).add(index);
    }
  }
  return replies;
}

/// The place of the entry [quote] of entry [index] names: the last such
/// before it, [trackerRequestEntry] for the request. Null when none is.
int? trackerQuotedBy(TrackerTask task, int index, TrackerEntry quote) {
  if (quote.author == trackerRequestAuthor && quote.at.isEmpty) {
    return trackerRequestEntry;
  }
  int? named;
  for (var at = index - 1; at >= 0; at--) {
    final entry = task.entries[at];
    if (entry.at != quote.at || entry.author != quote.author) continue;
    // Of two entries of one author in a minute, the one whose words the
    // quote starts with (review of task 163, finding 11).
    if (_startsWith(entry, quote.text)) return at;
    named ??= at;
  }
  return named;
}

/// Whether [quoted], the lines a reply quotes (`TrackerFormat.quoting`:
/// up to three, cut at 300 characters), start [entry]'s own words, the
/// spaces aside.
bool _startsWith(TrackerEntry entry, String quoted) {
  String spaced(String text) => text.replaceAll(RegExp(r'\s+'), ' ').trim();
  final said = spaced(quoted);
  if (said.isEmpty) return false;
  final words = trackerSplitQuote(entry.text).rest
      .replaceAll(trackerPictureLink, '');
  // Without what the owner quotes in them, as the helper quotes them now;
  // with it, as it did before (task 646).
  return spaced(withoutQuotes(words)).startsWith(said) ||
      spaced(words).startsWith(said);
}

/// A reply's quote, as the helper writes it: `> at · author`, then its
/// lines after `> `, and a blank line; and the words after it. A reply to
/// the request heads its quote `> request` ([trackerRequestQuote]), and
/// its quote names no time. A text that does not start so has no quote.
({TrackerEntry? quote, String rest}) trackerSplitQuote(String text) {
  final lines = text.split('\n');
  final first = lines.first.trimRight();
  final head = _quoteHead.firstMatch(first);
  final asked = first == '> $trackerRequestAuthor';
  if (head == null && !asked) return (quote: null, rest: text);
  var count = 1;
  while (count < lines.length && lines[count].startsWith('>')) {
    count++;
  }
  final said = [
    for (final line in lines.sublist(1, count))
      line.substring(line.startsWith('> ') ? 2 : 1).trimRight(),
  ].join('\n');
  var rest = count;
  if (rest < lines.length && lines[rest].trim().isEmpty) rest++;
  return (
    quote: head == null
        ? TrackerEntry(at: '', author: trackerRequestAuthor, text: said)
        : TrackerEntry(at: head[1]!, author: head[2]!, text: said),
    rest: lines.sublist(rest).join('\n'),
  );
}

final _quoteHead = RegExp(
  r'^> (\d{4}-\d{2}-\d{2} \d{2}:\d{2}(?:(?::\d{2})? [+-]\d{2}:\d{2})?) · (.+)$',
);

/// Whether a session has read the owner's entry [index] as it is: the
/// helper counts what `describe_tracker` gave it, and an entry edited
/// since waits for the next reading.
bool trackerReadByAgent(TrackerTask task, int index) =>
    index < task.read && !task.entries[index].edited;

/// The start of [reply]'s own words: its first line, with no quotes and no
/// pictures, and «…» when more follow. «Picture» for a reply of pictures
/// alone.
String trackerGist(AppLocalizations words, TrackerEntry reply) {
  final rest = trackerSplitQuote(reply.text).rest;
  final said = withoutQuotes(rest.replaceAll(trackerPictureLink, '')).trim();
  if (said.isEmpty) {
    return trackerPictureLink.hasMatch(rest) ? words.trackerPicture : '';
  }
  final line = said.split('\n').first.trim();
  return line == said ? line : '$line…';
}

/// Where the feed has a service entry (task 449): folded into the row of its
/// stage, that row itself, or on show.
enum TrackerNotePart { service, stage, shown }

/// The part of the feed the helper's note [text] is of. A step of the work
/// that decides nothing is [TrackerNotePart.service]; what the owner did, or
/// a session on their words, is on show, and so is all that turns the work,
/// a picture or a page put into the folder (the sheet of a design is a page,
/// task 605), and a note this build does not know.
///
/// `feed` of each sample in `protocol/fixtures/tracker-notes.json` says the
/// same: a new note of the helper chooses its part there.
TrackerNotePart trackerNotePart(String text) {
  final said = text.trim();
  if (trackerNoteStage(said) != null) return TrackerNotePart.stage;
  if (trackerPutFile(said) case final put?) {
    return trackerIsPicture(put.file) || consoleLinkIsPage(put.file)
        ? TrackerNotePart.shown
        : TrackerNotePart.service;
  }
  if (trackerQuestionEndOf(said) case (question: _, :final end)?) {
    return end is TrackerQuestionAnswered
        ? TrackerNotePart.shown
        : TrackerNotePart.service;
  }
  return _isServiceNote(said) ? TrackerNotePart.service : TrackerNotePart.shown;
}

/// The key of the stage the note [text] says a session moved the item onto,
/// `stage <key> by <session>`; null for any other note.
String? trackerNoteStage(String text) => _stageBy.firstMatch(text.trim())?[1];

/// The key of the stage the note [text] says the owner returned the item to;
/// null for any other note.
String? trackerNoteReturned(String text) =>
    _stageReturned.firstMatch(text.trim())?[1];

/// Whether [said] is a step of the work alone, [trackerNotePart]'s stages,
/// files and ends of questions aside.
bool _isServiceNote(String said) {
  // On the owner's words, or by the owner: theirs, whatever the step.
  if (_addedOnTheOwnersWord.hasMatch(said) ||
      _reviewAskedOnWord.hasMatch(said) ||
      said == 'released by owner') {
    return false;
  }
  if (_intoRelease.firstMatch(said) ?? _outOfRelease.firstMatch(said)
      case final m?) {
    return m[2] != 'owner';
  }
  if (_reviewWaits.firstMatch(said) case final m?) return m[2] != null;
  if (_sessionNote.firstMatch(said) case final m?) {
    return switch (m[1]) {
      'taken' || 'led' || 'released' || 'added' => true,
      // With a reason after the name, it calls the owner.
      'ready for review' => !_callsYou.hasMatch(said),
      _ => false,
    };
  }
  if (said == 'next by saqlume' || said == 'next taken off: started') {
    return true;
  }
  return _serviceNotes.any((note) => note.hasMatch(said));
}

final _serviceNotes = [
  _addedFrom,
  _atGate,
  _atGateWith,
  _reviewWithdrawn,
  _reviewWithdrawnForRework,
  _gatePassed,
  _roundBegun,
  _gateFiles,
  _briefGiven,
  _judgeBriefGiven,
  _reviewGoes,
  _reviewOut,
  _reviewAskedWhy,
  _movedInto,
  _movedOut,
  _movedBetween,
  _releaseTask,
  _nextTakenOff,
  _waitedClosed,
];

/// What a service entry says, in the window's words when the helper wrote
/// one it knows: the file keeps the English word of its format. A text is
/// matched whole, so a known phrase inside another sentence stays as it is.
/// The helper hands an entry over with the line end the file keeps, so
/// the text is matched without its surrounding white space. A session
/// releasing an [epic] lets it go; the owner releasing one, and changing
/// its mode, is the owner's own word. A stage is said by its name in the
/// workflow, [stageName] of its key, or by its key when it has none there.
///
/// The notes are the cases of `TrackerNote` on the helper's side:
/// `test/tracker/tracker_notes_test.dart` wants each of them said here in
/// Russian (task 361). What the project's workflow says by itself stays as
/// it is, and so does a note this build does not know.
String trackerNoted(
  AppLocalizations words,
  String text, {
  required bool epic,
  bool release = false,
  String? Function(String key)? stageName,
}) {
  final said = text.trim();
  final kind = release
      ? 'release'
      : epic
      ? 'epic'
      : 'task';
  if (_limitNoted(words, said, stageName) case final limit?) return limit;
  if (_stageNoted(words, said, stageName) case final stage?) return stage;
  if (_reviewNoted(words, said) case final review?) return review;
  if (_placeNoted(words, said, release: release) case final place?) {
    return place;
  }
  if (_runNoted(words, said) case final run?) return run;
  if (said == 'created') return words.trackerNoteCreated(kind);
  if (said == 'closed by the owner') {
    return words.trackerNoteClosedByOwner(kind);
  }
  if (said == 'dropped by the owner') {
    return words.trackerNoteDroppedByOwner(kind);
  }
  if (said == 'reopened by the owner') return words.trackerNoteReopened(kind);
  if (_closedWithEpic.firstMatch(said) case final m?) {
    return words.trackerNoteClosedWithEpic('#${m[1]}');
  }
  if (said == 'released by owner') {
    return words.trackerNoteReleasedByOwner;
  }
  // The owner deleted the session that held it (task 193).
  if (said == 'session removed by owner') {
    return words.trackerNoteSessionRemoved(kind);
  }
  // The owner's deferral and its undoing (task 76).
  if (said == 'deferred by the owner') return words.trackerNoteDeferred;
  if (said == 'put back in the plan by the owner') {
    return words.trackerNotePlanned;
  }
  // A session's, on the owner's words or by its own decision (tasks 187, 665
  // and 668): what stands before the first «: » says which.
  if (_movedBySession.firstMatch(said) case final moved?) {
    final why = moved[3]!;
    final name = moved[2]!;
    if (!name.endsWith(_onTheOwnersWord)) {
      return switch (moved[1]) {
        'deferred' => words.trackerNoteDeferredItself(name, why),
        'wait lifted' => words.trackerNoteWaitLiftedItself(name, why),
        _ => words.trackerNotePlannedItself(name, why),
      };
    }
    final session = name.substring(0, name.length - _onTheOwnersWord.length);
    return switch (moved[1]) {
      'deferred' => words.trackerNoteDeferredQuoting(session, why),
      'wait lifted' => words.trackerNoteWaitLiftedQuoting(session, why),
      _ => words.trackerNotePlannedQuoting(session, why),
    };
  }
  if (_ownersMode.firstMatch(said) case final mode?) {
    return words.trackerNoteMode(mode.group(1)!);
  }
  if (trackerPutFile(said) case final put?) {
    return words.trackerNoteFile(put.by, put.file);
  }
  // Its first line: the diff under it is the feed's to draw.
  if (trackerRequestEdit(said) case final edit?) {
    return words.trackerNoteRequestEdited(edit.by, edit.reason);
  }
  if (trackerRenamed(said) case final renamed?) {
    return _renamedSaid(words, renamed);
  }
  // A session's edit of a periodic task, and how it ended (task 334).
  if (trackerRoutineEditOf(said) case final edit?) {
    return words.trackerNoteEdit(edit.by, edit.number, edit.reason);
  }
  if (trackerEditEndOf(said) case final end?) {
    final state = end.state == TrackerOfferState.accepted
        ? 'accepted'
        : 'rejected';
    return switch (end) {
      (state: TrackerOfferState.replaced, :final edit, by: _, quote: _) =>
        words.trackerNoteEditReplaced(edit, _replacedBy(said) ?? 0),
      (state: TrackerOfferState.lapsed, :final edit, by: _, quote: _) =>
        words.trackerNoteEditLapsed(edit),
      (:final edit, by: final by?, :final quote, state: _) =>
        words.trackerNoteEditDecidedBy(state, by, edit, quote ?? ''),
      (:final edit, by: null, state: _, quote: _) =>
        words.trackerNoteEditDecided(state, edit),
    };
  }
  if (_doneOnTheOwnersWord.firstMatch(said) case final done?) {
    return words.trackerNoteDoneQuoting(kind, done.group(1)!, done.group(2)!);
  }
  // The owner's decision on an offer, and the task made of one (task 167).
  if (trackerOfferDecidedOf(said) case final decided?) {
    return switch (decided.decision) {
      TrackerOfferDecision.task => switch (decided.project) {
        final project? => words.trackerNoteOfferTaskIn(
          decided.offer,
          _taskIn(project, decided.task),
        ),
        null => words.trackerNoteOfferTask(decided.offer, '#${decided.task}'),
      },
      TrackerOfferDecision.fix => words.trackerNoteOfferFix(decided.offer),
      TrackerOfferDecision.drop => words.trackerNoteOfferDropped(decided.offer),
    };
  }
  // A session's decision on the owner's words, beside the decision itself
  // (task 204).
  if (_offerOnTheOwnersWord.firstMatch(said) case final decided?) {
    return words.trackerNoteOfferTaskQuoting(
      decided.group(2)!,
      int.parse(decided.group(1)!),
      decided.group(3)!,
    );
  }
  if (trackerOfferNotDecidedOf(said) case final missed?) {
    return words.trackerNoteOfferNotDecided(
      missed.offer,
      _taskIn(missed.project, missed.task),
      missed.reason,
    );
  }
  if (trackerAddedFromOfferOf(said) case final added?) {
    return switch (added.project) {
      final project? => words.trackerNoteAddedFromOfferIn(
        added.offer,
        _taskIn(project, added.task),
      ),
      null => words.trackerNoteAddedFromOffer(added.offer, '#${added.task}'),
    };
  }
  // A task for later a session made on the owner's words, which it quoted
  // (task 167): before the plain «added», whose name would run to them.
  if (_addedOnTheOwnersWord.firstMatch(said) case final added?) {
    return switch (added.group(1)) {
      final from? => words.trackerNoteAddedFromQuoting(
        added.group(2)!,
        _folderName(from),
        added.group(3)!,
      ),
      null => words.trackerNoteAddedQuoting(added.group(2)!, added.group(3)!),
    };
  }
  if (_addedFrom.firstMatch(said) case final added?) {
    return words.trackerNoteAddedFrom(
      added.group(2)!,
      _folderName(added.group(1)!),
    );
  }
  // What the session calls the owner for, on any stage: its own words, of
  // several lines at times.
  if (_callsYou.firstMatch(said) case final m?) {
    return words.trackerNoteCallsYou(m[1]!, m[2]!);
  }
  final by = _sessionNote.firstMatch(said);
  if (by == null) return text;
  final name = by.group(2)!;
  return switch (by.group(1)) {
    'taken' => words.trackerNoteTaken(name),
    'ready for review' => words.trackerNoteHandedOver(kind, name),
    // An epic's lead closing a task on its own: «закрытие задачи в задаче
    // прописано как "done by доработки беседы". во-первых, английский.
    // во-вторых, может добавить слово сессия?» (the owner, 2026-11-29).
    'done' => words.trackerNoteDone(kind, name),
    // The lead of a release closes it once it is published.
    'closed' when release => words.trackerNoteDone(kind, name),
    'closed' => text,
    'released' when epic || release => words.trackerNoteLetGo(kind, name),
    'released' => words.trackerNoteReleased(name),
    'led' => words.trackerNoteLed(kind, name),
    _ => words.trackerNoteAdded(kind, name),
  };
}

final _sessionNote = RegExp(
  r'^(taken|ready for review|done|closed|released|added|led) by (.+)$',
);

/// The name runs to the first «: », as the helper reads it.
final _callsYou = RegExp(r'^ready for review by (.+?): (.+)$', dotAll: true);

/// A task closed as its epic was.
final _closedWithEpic = RegExp(r'^closed with epic (\d+)$');

// Where an item stands: its epic, its release, its folder (task 361).
final _movedInto = RegExp(r'^moved into epic (\d+) by (.+)$');
final _movedOut = RegExp(r'^moved out of epic (\d+) by (.+)$');
final _movedBetween = RegExp(
  r'^moved from epic (\d+) into epic (\d+) by (.+)$',
);
final _oldNameTaken = RegExp(
  r'^Moved from (.+) to (.+)\. Something already took the old name, so no '
  r'link to the new folder was left there\.$',
);
final _titled = RegExp(r'^title (.+) by (.+?)$');
// A session's edit of a field of the task's type (task 425): the key is the
// type file's, by the rule of a stage's, the value as the header keeps it.
final _fieldSet = RegExp(r'^field ([a-z0-9][a-z0-9-]*) set by (.+?): (.+)$');
final _fieldRemoved = RegExp(r'^field ([a-z0-9][a-z0-9-]*) removed by (.+)$');
final _nextTakenOff = RegExp(r'^next taken off: #(\d+) is next$');
// By saqlume, the owner or a session (task 419).
final _intoRelease = RegExp(r'^release (\d+) by (.+)$');
final _outOfRelease = RegExp(r'^out of release (\d+) by (.+)$');
// A release's feed: a session moved a task in or out (task 419).
final _releaseTask = RegExp(r'^#(\d+) moved (in|out) by (.+)$');
final _compositionChanged = RegExp(
  r'^(handing stale|acceptance withdrawn): #(\d+) '
  r'(moved|dropped|reopened|forgotten|deleted)$',
);

/// What a note of an item's epic, release or folder says, in [words]; none
/// for any other note. Only a [release] has a title given it by a note.
String? _placeNoted(
  AppLocalizations words,
  String said, {
  required bool release,
}) {
  if (_movedInto.firstMatch(said) case final m?) {
    return words.trackerNoteMovedInto(m[2]!, '#${m[1]}');
  }
  if (_movedOut.firstMatch(said) case final m?) {
    return words.trackerNoteMovedOut(m[2]!, '#${m[1]}');
  }
  if (_movedBetween.firstMatch(said) case final m?) {
    return words.trackerNoteMovedBetween(m[3]!, '#${m[1]}', '#${m[2]}');
  }
  if (_oldNameTaken.firstMatch(said) case final m?) {
    return words.trackerNoteOldNameTaken(m[1]!, m[2]!);
  }
  if (_fieldSet.firstMatch(said) case final m?) {
    return words.trackerNoteFieldSet(m[2]!, m[1]!, m[3]!);
  }
  if (_fieldRemoved.firstMatch(said) case final m?) {
    return words.trackerNoteFieldRemoved(m[2]!, m[1]!);
  }
  if (said == 'next by saqlume') return words.trackerNoteNextRelease;
  if (said == 'next taken off: started') return words.trackerNoteNextStarted;
  if (_nextTakenOff.firstMatch(said) case final m?) {
    return words.trackerNoteNextTakenOff('#${m[1]}');
  }
  if (_intoRelease.firstMatch(said) case final m?) {
    return switch (m[2]!) {
      'owner' => words.trackerNoteReleaseChosen('#${m[1]}'),
      'saqlume' => words.trackerNoteReleaseGathered('#${m[1]}'),
      final name => words.trackerNoteReleaseChosenBy(name, '#${m[1]}'),
    };
  }
  if (_outOfRelease.firstMatch(said) case final m?) {
    return m[2] == 'owner'
        ? words.trackerNoteReleaseLeft('#${m[1]}')
        : words.trackerNoteReleaseLeftBy(m[2]!, '#${m[1]}');
  }
  if (_releaseTask.firstMatch(said) case final m?) {
    return m[2] == 'in'
        ? words.trackerNoteReleaseTaskIn(m[3]!, '#${m[1]}')
        : words.trackerNoteReleaseTaskOut(m[3]!, '#${m[1]}');
  }
  if (_compositionChanged.firstMatch(said) case final m?) {
    return m[1] == 'handing stale'
        ? words.trackerNoteHandingStale(m[3]!, '#${m[2]}')
        : words.trackerNoteAcceptanceWithdrawn(m[3]!, '#${m[2]}');
  }
  if (!release) return null;
  if (_titled.firstMatch(said) case final m?) {
    return m[2] == 'owner'
        ? words.trackerNoteTitled(m[1]!)
        : words.trackerNoteTitledBy(m[2]!, m[1]!);
  }
  return null;
}

/// A run's end: its id after its routine's key, `mail-4`, or, a run begun
/// before routines went apart, after its number, `84-4` (task 426).
final _runEnded = RegExp(
  r'^run ((?:\d+|[a-z][a-z0-9]*(?:-[a-z0-9]+)*)-\d+) '
  r'(found|stopped|failed):(?: (.*))?$',
  dotAll: true,
);

/// What a run of a routine of one run asked for, not taken (the review of
/// task 393): `the run asked to run again at <moment>[: <why>]`.
final _runAsked = RegExp(r'^the run asked to run again at (\S+)(?:: (.*))?$');

/// Why a run failed, after the report it left: `<report> (<why>)`.
final _runBecause = RegExp(r'^(.+) \(([^()]+)\)$', dotAll: true);

/// A run's ask to run again at [stamp], for [reason] if it gave one: the
/// moment as the Mac's clock reads it, the stamp itself if unreadable.
String _askedWords(AppLocalizations words, String stamp, String? reason) {
  final moment = DateTime.tryParse(stamp);
  final when = moment == null
      ? stamp
      : formatDayAndTime(words, moment.toLocal());
  return reason == null
      ? words.trackerNoteRunAsked(when)
      : words.trackerNoteRunAskedWhy(when, reason);
}

/// What a note of a periodic task's run says, in [words]: how the run ended
/// and its report, then a line for each thing that went wrong beside it
/// (`RoutineRunNote` of the helper, task 361). None for any other note.
String? _runNoted(AppLocalizations words, String said) {
  final lines = said.split('\n');
  final beside = <String>[];
  while (lines.isNotEmpty) {
    final line = switch (lines.last) {
      'macOS refused the command something: a command of the helper has no '
          'local network and no protected folders' =>
        words.trackerNoteRunDenied,
      'the system refused the command something: «Operation not permitted» '
          'is in its output' =>
        words.trackerNoteRunDeniedLinux,
      'the next run the command asked for had passed; the rule counts from '
          'the end' =>
        words.trackerNoteRunLapsed,
      "the Codex turn is not stopped: stop it in its thread's console" =>
        words.trackerNoteRunCodexGoesOn,
      final asked => switch (_runAsked.firstMatch(asked)) {
        final m? => _askedWords(words, m[1]!, m[2]),
        null => null,
      },
    };
    if (line == null) break;
    beside.insert(0, line);
    lines.removeLast();
  }
  if (lines.isEmpty) return beside.join('\n');
  final ended = _runEnded.firstMatch(lines.join('\n'));
  if (ended == null) return null;
  String because(String why) => why == 'folder not trusted'
      ? words.trackerNoteRunNotTrusted
      : routineWhyWords(words, why);
  var report = ended[3] ?? '';
  if (report.isEmpty) {
    report = words.trackerNoteRunSilent;
  } else if (ended[2] == 'failed') {
    // The why alone, or after what the run had reported. A report that only
    // ends in brackets of its own keeps them, its words no code of the
    // helper's.
    report = switch (_runBecause.firstMatch(report)) {
      final m? => '${m[1]} (${because(m[2]!)})',
      null => because(report),
    };
  }
  return [
    words.trackerNoteRun(ended[1]!, ended[2]!, report),
    ...beside,
  ].join('\n');
}

/// What the helper writes as the owner's when they set a periodic task's
/// next run once (`TrackerNote.nextRunOnce`): the whole entry, one line, with
/// nothing of theirs in it but the reason.
final _nextRunOnce = RegExp(
  r'^Next run (\d{4}-(?:0[1-9]|1[0-2])-(?:0[1-9]|[12]\d|3[01])'
  r'T\d{2}:\d{2}:\d{2}[+-]\d{2}:\d{2})(?:\.|: (.+))$',
);

/// [text], an entry of the owner's in a periodic task's feed, in [words] when
/// it is the helper's line of the next run set once, its moment said by
/// [when]; null for a comment they wrote themselves (task 361).
String? trackerNextRunOnceSaid(
  AppLocalizations words,
  String text,
  String Function(String at) when,
) => switch (_nextRunOnce.firstMatch(text.trim())) {
  null => null,
  final m => switch (m[2]) {
    final reason? => words.trackerNextRunOnceWhy(when(m[1]!), reason),
    null => words.trackerNextRunOnce(when(m[1]!)),
  },
};

/// A session of another project added the task (task 93): the helper
/// writes the whole path of that project's main checkout, and the session's
/// name runs from the first « by » after it.
final _addedFrom = RegExp(r'^added from (/.*?) by (.+)$');

/// The last part of [path], the project's folder; the path itself when it
/// has none.
String _folderName(String path) {
  final parts = path.split('/').where((part) => part.isNotEmpty);
  return parts.isEmpty ? path : parts.last;
}

/// Task [task] of the project at [project], as words of this one name it:
/// `tez#41` (task 527).
String _taskIn(String project, int? task) => '${_folderName(project)}#$task';

/// [_taskIn] as the page's Markdown: a link to the very task when
/// [directory] has it, words otherwise. The number is escaped either way:
/// the rule of names would take a folder called as this project's own for
/// this one.
String _taskInLinked(String project, int task, TrackerDirectory? directory) {
  final name = _plain(_taskIn(project, task));
  return directory?.of(project)?.knows(task) ?? false
      ? '[$name](${trackerTaskAddress(task, project: project)})'
      : name;
}

/// The note [said], [shown] in the window's words and escaped, with the
/// task of another project it names a link ([_taskInLinked]).
String _elsewhereLinked(
  String shown,
  String said,
  TrackerDirectory? directory,
) {
  final (String? project, int? task) = switch (trackerOfferDecidedOf(said)) {
    final decided? => (decided.project, decided.task),
    null => switch (trackerOfferNotDecidedOf(said)) {
      final missed? => (missed.project, missed.task),
      null => switch (trackerAddedFromOfferOf(said)) {
        final added? => (added.project, added.task),
        null => (null, null),
      },
    },
  };
  if (project == null || task == null) return shown;
  return shown.replaceFirst(
    _plain(_taskIn(project, task)),
    _taskInLinked(project, task, directory),
  );
}

/// A session closing a task on the owner's words, which it quoted (task
/// 60): the name runs to the first « on the owner's word: ».
final _doneOnTheOwnersWord = RegExp(
  r"^done by (.+?) on the owner's word: (.+)$",
  dotAll: true,
);

/// A session deferring a task, putting a deferred one back in the plan or
/// lifting its wait (task 668): `deferred by <name>: <reason>`, and with the
/// owner's words `deferred by <name> on the owner's word: <line>`. No name
/// has a «: ».
final _movedBySession = RegExp(
  r'^(deferred|put back in the plan|wait lifted) by (.+?): (.+)$',
  dotAll: true,
);

const _onTheOwnersWord = " on the owner's word";

/// A session deciding an offer a task for later on the owner's words, which
/// it quoted (task 204), as its note says it:
/// `offer <N> decided by <name> on the owner's word: <quote>`, the name
/// running to the first « on the owner's word: ».
final _offerOnTheOwnersWord = RegExp(
  r"^offer ([0-9]+) decided by (.+?) on the owner's word: (.+)$",
);

/// A session making a task for later on the owner's words, which it quoted
/// (task 167): `added by <name> on the owner's word: <quote>`, and from
/// another project `added from <path> by <name> on the owner's word: …`.
/// The path runs to the first « by », the name to the first « on the
/// owner's word: », as for [_doneOnTheOwnersWord].
final _addedOnTheOwnersWord = RegExp(
  r"^added (?:from (/.*?) )?by (.+?) on the owner's word: (.+)$",
  dotAll: true,
);

/// A stage's key, as the helper writes it into a note.
const _stageKey = r'([a-z0-9][a-z0-9-]{0,39})';

final _stageBy = RegExp('^stage $_stageKey by (.+)\$');
// The session's name runs to the first «: », as the helper reads it.
final _stageSkipped = RegExp(
  '^stage $_stageKey skipped by (.+?): (.+)\$',
  dotAll: true,
);
// A session passing over a gate ahead on the owner's words that name it,
// which it quoted (task 127): the name runs to the first « on the owner's
// word: » and has no «: » of its own, as for a plain skip, so a skip's
// reason that says «on the owner's word: » stays a reason (the codex review
// of task 127, finding 5).
final _stageSkippedQuoting = RegExp(
  "^stage $_stageKey skipped by ((?:(?!: ).)+?) on the owner's word: (.+)\$",
  dotAll: true,
);
// A session passing over again a trial the owner accepted on this path
// (task 188), with its reason: the mark stands before the name, which runs
// to the first «: » as for a plain skip, so no name reads as the mark.
final _stageSkippedAccepted = RegExp(
  '^stage $_stageKey skipped as accepted before by (.+?): (.+)\$',
  dotAll: true,
);
// The owner, accepting a stage, let the next one be passed over (task 267).
final _stageMaySkip = RegExp('^stage $_stageKey may be skipped, by owner\$');
final _stageAccepted = RegExp('^stage $_stageKey accepted by owner\$');
// A session passing a gate on the owner's words, which it quoted (task
// 65): the name runs to the first « on the owner's word: ».
final _stageAcceptedQuoting = RegExp(
  "^stage $_stageKey accepted by (.+?) on the owner's word: (.+)\$",
  dotAll: true,
);
final _stageReturned = RegExp('^returned to stage $_stageKey by owner\$');
final _reviewWithdrawn = RegExp(r'^review withdrawn by (.+)$');
// The owner's answer made the task's handing over at a gate stale (task
// 435): Accept stage waits for the session to hand the stage over again.
final _handoverStale = RegExp(
  '^handing over of stage $_stageKey stale: question (\\d+) answered by the owner\$',
);
// At a gate the task waited at, the session took the task back to make the
// change the owner asked for there (task 269).
final _reviewWithdrawnForRework = RegExp(
  r'^review withdrawn for rework by (.+)$',
);
// A round of review begun, and one that was none (task 269): the name of
// the latter runs to the first «: », as the helper reads it.
final _roundBegun = RegExp(
  '^round ([1-9][0-9]{0,3}) of stage $_stageKey by (.+)\$',
);
final _noRound = RegExp('^no round at stage $_stageKey by (.+?): (.+)\$');
final _gatePassed = RegExp('^gate $_stageKey passed: mode auto\$');
final _closedAtStage = RegExp('^closed at stage $_stageKey\$');
final _atGate = RegExp('^at gate $_stageKey by (.+)\$');
// A release handed over names its tasks (task 290), or none.
final _atGateWith = RegExp(
  '^at gate $_stageKey by (.+)\ncomposition:(?: (.+))?\$',
);
// What a session said of the stage it left or handed over (task 322):
// the name runs to the first «: », a «: » in it written « - ».
final _outcome = RegExp('^outcome of stage $_stageKey by (.+?): (.+)\$');

// A session's answers to the owner's comments on the changes (task 382), one
// to a line.
final _commentsAnswered = RegExp(
  r'^comments? [\d, ]+ answered by [^\n]+:((?:\n\d+ (?:fixed|not done)(?:: .+)?)+)$',
);
final _commentAnswer = RegExp(
  r'^(\d+) (fixed|not done)(?:: (.+))?$',
  multiLine: true,
);

String _commentsAnsweredSaid(AppLocalizations words, String lines) {
  final answers = [
    for (final m in _commentAnswer.allMatches(lines))
      (m[2] == 'fixed'
              ? words.trackerNoteCommentFixed(m[1]!)
              : words.trackerNoteCommentNotDone(m[1]!)) +
          (m[3] == null ? '' : ': ${m[3]}'),
  ];
  return [
    words.trackerNoteCommentsAnswered(answers.length),
    ...answers,
  ].join('\n');
}

/// A length as the helper writes it: `30m`, `4h`, `1h30m`.
const _length = r'(?:\d+h)?(?:\d+m)?';
final _lengthParts = RegExp(r'^(?:(\d+)h)?(?:(\d+)m)?$');

/// What a stage had counted before its limits were moved, as the helper
/// writes it: `3 of 3 rounds, 20m of 1h`, either part alone too.
const _counted =
    '(?:\\d+ of \\d+ rounds(?:, $_length of $_length)?|$_length of $_length)';
final _roundsReached = RegExp(
  '^ready for review by (.+?): stage $_stageKey reached its limit of '
  '(\\d+) rounds\$',
);
final _timeReached = RegExp(
  '^stage $_stageKey time limit ($_length) reached\$',
);
final _pastItsTime = RegExp('^stage $_stageKey ended past its time\$');
// Half an hour by its words, any other time in minutes (task 562).
const _moreTime = r'half an hour more|\d+ minutes more';
final _goesOnByOwner = RegExp(
  '^stage $_stageKey (goes on|$_moreTime|one more round|limits anew) '
  'by owner(?: \\(was ($_counted)\\))?\$',
);
// On the owner's words, which the session quoted: the name runs to the
// first « on the owner's word». «counted anew» is of files from before task
// 288, and no helper writes it now.
final _goesOnQuoting = RegExp(
  '^stage $_stageKey '
  '(goes on|$_moreTime|one more round|limits anew|counted anew) '
  "by (.+?) on the owner's word(?: \\(was ($_counted)\\))?: (.+)\$",
  dotAll: true,
);

/// What a note of a stage's limits says (tasks 72 and 288), in [words];
/// none for any other note.
String? _limitNoted(
  AppLocalizations words,
  String said,
  String? Function(String key)? stageName,
) {
  String name(String key) => stageName?.call(key) ?? key;
  String length(String written) {
    final m = _lengthParts.firstMatch(written)!;
    final time = Duration(
      hours: int.parse(m[1] ?? '0'),
      minutes: int.parse(m[2] ?? '0'),
    );
    return time == Duration.zero
        ? words.durationMinutes(0)
        : formatDuration(words, time);
  }

  String before(String line, String? was) => was == null
      ? line
      : words.trackerNoteBefore(
          line,
          [
            for (final part in was.split(', '))
              switch (part.split(' ')) {
                [final round, _, final rounds, _] => words.trackerLimitRounds(
                  int.parse(round),
                  int.parse(rounds),
                ),
                [final worked, _, final limit] => words.trackerLimitTime(
                  length(worked),
                  length(limit),
                ),
                _ => part,
              },
          ].join(', '),
        );
  String more(String given) => switch (given) {
    'one more round' => 'round',
    _ when given.endsWith(' more') => 'minutes',
    _ => 'other',
  };
  int minutes(String given) => int.tryParse(given.split(' ').first) ?? 30;

  if (said == 'stopped at the stage limit by owner') {
    return words.trackerNoteStoppedByOwner;
  }
  if (_roundsReached.firstMatch(said) case final m?) {
    return words.trackerNoteRoundsReached(m[1]!, name(m[2]!), int.parse(m[3]!));
  }
  if (_timeReached.firstMatch(said) case final m? when m[2]!.isNotEmpty) {
    return words.trackerNoteTimeReached(name(m[1]!), length(m[2]!));
  }
  if (_pastItsTime.firstMatch(said) case final m?) {
    return words.trackerNotePastItsTime(name(m[1]!));
  }
  if (_goesOnByOwner.firstMatch(said) case final m?) {
    final stage = name(m[1]!);
    return before(
      m[2] == 'limits anew'
          ? words.trackerNoteLimitsAnew(stage)
          : words.trackerNoteStageMore(more(m[2]!), minutes(m[2]!), stage),
      m[3],
    );
  }
  if (_goesOnQuoting.firstMatch(said) case final m?) {
    final stage = name(m[1]!);
    return before(
      m[2]!.endsWith(' anew')
          ? words.trackerNoteLimitsAnewQuoting(m[3]!, stage, m[5]!)
          : words.trackerNoteStageMoreQuoting(
              m[3]!,
              more(m[2]!),
              minutes(m[2]!),
              stage,
              m[5]!,
            ),
      m[4],
    );
  }
  return null;
}

/// What a note of the stages says, `stage <key> by <session>` and the
/// rest of «Общие требования» of the stages' design, in [words]; none for
/// any other note.
String? _stageNoted(
  AppLocalizations words,
  String said,
  String? Function(String key)? stageName,
) {
  String name(String key) => stageName?.call(key) ?? key;
  // Before the plain skip, whose name would run to the owner's words.
  if (_stageSkippedQuoting.firstMatch(said) case final m?) {
    return words.trackerNoteStageSkippedQuoting(m[2]!, name(m[1]!), m[3]!);
  }
  if (_stageSkippedAccepted.firstMatch(said) case final m?) {
    return words.trackerNoteStageSkippedAccepted(m[2]!, name(m[1]!), m[3]!);
  }
  if (_stageSkipped.firstMatch(said) case final m?) {
    return words.trackerNoteStageSkipped(m[2]!, name(m[1]!), m[3]!);
  }
  if (_stageMaySkip.firstMatch(said) case final m?) {
    return words.trackerNoteStageMaySkip(name(m[1]!));
  }
  if (trackerQuestionEndOf(said) case (:final question, :final end)?) {
    return switch (end) {
      TrackerQuestionAnswered(:final answer, :final by?, :final quote?) =>
        words.trackerNoteQuestionAnsweredByQuoting(by, question, answer, quote),
      TrackerQuestionAnswered(:final answer, :final by?) =>
        words.trackerNoteQuestionAnsweredBy(by, question, answer),
      TrackerQuestionAnswered(:final answer) =>
        words.trackerNoteQuestionAnswered(question, answer),
      TrackerQuestionWithdrawn(:final by, :final reason) =>
        words.trackerNoteQuestionWithdrawn(by, question, reason),
      TrackerQuestionLapsed(deleted: true) => words.trackerNoteQuestionDeleted(
        question,
      ),
      TrackerQuestionLapsed(retitled: true) =>
        words.trackerNoteQuestionRetitled(question),
      TrackerQuestionLapsed(replaced: true) =>
        words.trackerNoteQuestionReplaced(question),
      TrackerQuestionLapsed(:final stage?) =>
        words.trackerNoteQuestionLapsedStage(question, name(stage)),
      TrackerQuestionLapsed() => words.trackerNoteQuestionLapsed(question),
    };
  }
  if (_stageAccepted.firstMatch(said) case final m?) {
    return words.trackerNoteStageAccepted(name(m[1]!));
  }
  if (_stageAcceptedQuoting.firstMatch(said) case final m?) {
    return words.trackerNoteStageAcceptedQuoting(m[2]!, name(m[1]!), m[3]!);
  }
  if (_stageReturned.firstMatch(said) case final m?) {
    return words.trackerNoteReturnedToStage(name(m[1]!));
  }
  if (_reviewWithdrawn.firstMatch(said) case final m?) {
    return words.trackerNoteReviewWithdrawn(m[1]!);
  }
  if (_handoverStale.firstMatch(said) case final m?) {
    return words.trackerNoteHandoverStale(int.parse(m[2]!), name(m[1]!));
  }
  if (_reviewWithdrawnForRework.firstMatch(said) case final m?) {
    return words.trackerNoteReviewWithdrawnForRework(m[1]!);
  }
  if (_roundBegun.firstMatch(said) case final m?) {
    return words.trackerNoteRoundBegun(m[3]!, int.parse(m[1]!), name(m[2]!));
  }
  if (_noRound.firstMatch(said) case final m?) {
    return words.trackerNoteNoRound(m[2]!, name(m[1]!), m[3]!);
  }
  if (_gatePassed.firstMatch(said) case final m?) {
    return words.trackerNoteGatePassed(name(m[1]!));
  }
  if (_closedAtStage.firstMatch(said) case final m?) {
    return words.trackerNoteClosedAtStage(name(m[1]!));
  }
  if (_atGateWith.firstMatch(said) case final m?) {
    return switch (m[3]) {
      final tasks? => words.trackerNoteAtGateWith(m[2]!, name(m[1]!), tasks),
      null => words.trackerNoteAtGateEmpty(m[2]!, name(m[1]!)),
    };
  }
  if (_atGate.firstMatch(said) case final m?) {
    return words.trackerNoteAtGate(m[2]!, name(m[1]!));
  }
  // A task waiting on others (task 135): the owner's first, whose «by the
  // owner» a session's name would take.
  if (_waitsByOwner.firstMatch(said) case final m?) {
    return words.trackerNoteWaitsByOwner(_numbers(words, m[1]!));
  }
  if (_waitsQuoting.firstMatch(said) case final m?) {
    return words.trackerNoteWaitsQuoting(m[2]!, _numbers(words, m[1]!), m[3]!);
  }
  if (_waits.firstMatch(said) case final m?) {
    return words.trackerNoteWaits(m[2]!, _numbers(words, m[1]!));
  }
  if (said == 'wait lifted by the owner') return words.trackerNoteWaitLifted;
  if (_waitedClosed.firstMatch(said) case final m?) {
    return words.trackerNoteWaitedClosed(m[1]!, m[2]!);
  }
  if (said == 'waiting over: you may go on') return words.trackerNoteWaitOver;
  if (_waitOverAt.firstMatch(said) case final m?) {
    return words.trackerNoteWaitOverAt(name(m[1]!));
  }
  if (_outcome.firstMatch(said) case final m?) {
    return words.trackerNoteOutcome(name(m[1]!), m[3]!);
  }
  if (_commentsAnswered.firstMatch(said) case final m?) {
    return _commentsAnsweredSaid(words, m[1]!);
  }
  if (_stageBy.firstMatch(said) case final m?) {
    return words.trackerNoteStage(m[2]!, name(m[1]!));
  }
  // A reviewer's brief from the tracker (task 388).
  if (trackerBriefGiven(said) case final brief?) {
    return words.trackerNoteBriefGiven(
      brief.by,
      '${brief.number}',
      name(brief.stage),
    );
  }
  if (_gateFiles.firstMatch(said) case final m?) {
    return words.trackerNoteGateFiles(m[2]!, name(m[1]!), m[3]!);
  }
  if (_resultWithoutBrief.firstMatch(said) case final m?) {
    return words.trackerNoteResultWithoutBrief(m[2]!, name(m[1]!));
  }
  if (_handedWithoutBrief.firstMatch(said) case final m?) {
    return words.trackerNoteHandedWithoutBrief(m[2]!, name(m[1]!));
  }
  // A judge's brief from the tracker (task 389).
  if (trackerJudgeBriefGiven(said) case final judge?) {
    return words.trackerNoteJudgeBriefGiven(
      judge.by,
      '${judge.number}',
      '${judge.on}',
    );
  }
  if (_reviewRunNoted(words, said) case final run?) return run;
  if (_resultWithoutJudgeBrief.firstMatch(said) case final m?) {
    return words.trackerNoteResultWithoutJudgeBrief(m[2]!, name(m[1]!));
  }
  if (_handedWithoutJudgeBrief.firstMatch(said) case final m?) {
    return words.trackerNoteHandedWithoutJudgeBrief(m[2]!, name(m[1]!));
  }
  return null;
}

/// The notes of the review the app runs (task 390): who started, who is
/// out and why, waiting, stopped, and asked again.
String? _reviewRunNoted(AppLocalizations words, String said) {
  if (_reviewGoes.firstMatch(said) case final m?) {
    return words.trackerNoteReviewGoes(
      m[1]!,
      _reviewAgent(m[2]!),
      m[3] == null ? 'no' : 'yes',
      m[4]!,
    );
  }
  if (_reviewOut.firstMatch(said) case final m?) {
    final back = m[4] == null ? null : DateTime.tryParse(m[4]!);
    final rest = [
      if (back != null)
        words.trackerNoteReviewUntil(formatDayAndTime(words, back)),
      if (m[5] != null) ': ${m[5]}',
    ].join();
    return words.trackerNoteReviewOut(m[1]!, _reviewAgent(m[2]!), m[3]!, rest);
  }
  if (_reviewWaits.firstMatch(said) case final m?) {
    final until = m[2] == null ? null : DateTime.tryParse(m[2]!);
    return until == null
        ? words.trackerNoteReviewWaitsForOwner(m[1]!)
        : words.trackerNoteReviewWaitsUntil(
            m[1]!,
            formatDayAndTime(words, until),
          );
  }
  if (said == 'review stopped by the owner') {
    return words.trackerNoteReviewStopped;
  }
  if (said == 'review asked again by the owner') {
    return words.trackerNoteReviewAskedByOwner;
  }
  if (_reviewAskedOnWord.firstMatch(said) case final m?) {
    return words.trackerNoteReviewAskedOnWord(m[1]!, m[2]!);
  }
  if (_reviewAskedWhy.firstMatch(said) case final m?) {
    return words.trackerNoteReviewAskedWhy(m[1]!, m[2]!);
  }
  return null;
}

/// An agent as a note writes it, `codex gpt-6.3 high` or `claude - high`,
/// with its program's name.
String _reviewAgent(String written) {
  final words = written.split(' ');
  final program = switch (words.first) {
    'codex' => 'Codex',
    'claude' => 'Claude Code',
    final other => other,
  };
  return [program, ...words.skip(1).where((word) => word != '-')].join(' ');
}

const _agentWords = r'((?:codex|claude)(?: [^ ]+){0,2})';
final _reviewGoes = RegExp(
  '^(reviewer|judge) $_agentWords started (again )?on brief ([1-9][0-9]{0,8})\$',
);
final _reviewOut = RegExp(
  '^(reviewer|judge) $_agentWords out: ([a-z_]+)(?: until ([0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]+(?:Z|[+-][0-9]{2}:[0-9]{2})))?(?:: (.*))?\$',
);
final _reviewWaits = RegExp(
  "^review waits for a (reviewer|judge) (?:until (.+)|till the owner's word)\$",
);
final _reviewAskedOnWord = RegExp(
  "^review asked again by (.+?) on the owner's word: (.*)\$",
  dotAll: true,
);
final _reviewAskedWhy = RegExp(
  r'^review asked again by (.+?): (.*)$',
  dotAll: true,
);

final _briefGiven = RegExp(
  '^brief ([1-9][0-9]*) of stage $_stageKey given to (.+)\$',
);
final _gateFiles = RegExp('^documents of stage $_stageKey by (.+?): (.+)\$');
final _resultWithoutBrief = RegExp(
  "^result of stage $_stageKey without the tracker's brief by (.+)\$",
);
final _handedWithoutBrief = RegExp(
  "^stage $_stageKey handed without the tracker's brief by (.+)\$",
);
final _judgeBriefGiven = RegExp(
  r'^judge brief ([1-9][0-9]{0,8}) on brief ([1-9][0-9]{0,8}) given to (.+)$',
);
final _resultWithoutJudgeBrief = RegExp(
  "^result of stage $_stageKey without the tracker's judge brief by (.+)\$",
);
final _handedWithoutJudgeBrief = RegExp(
  "^stage $_stageKey handed without the tracker's judge brief by (.+)\$",
);

/// The brief a note `brief <n> of stage <key> given to <session>` says the
/// tracker gave, and its file in the item's folder; null for any other
/// note (task 388).
({int number, String stage, String by, String file})? trackerBriefGiven(
  String text,
) {
  final match = _briefGiven.firstMatch(text.trim());
  if (match == null) return null;
  final number = int.parse(match[1]!);
  return (
    number: number,
    stage: match[2]!,
    by: match[3]!,
    file: 'briefs/$number/brief.md',
  );
}

/// The brief a note `judge brief <n> on brief <r> given to <session>` says
/// the tracker gave the judge of the report of the reviewer's brief `r`,
/// and its file in the item's folder; null for any other note (task 389).
({int number, int on, String by, String file})? trackerJudgeBriefGiven(
  String text,
) {
  final match = _judgeBriefGiven.firstMatch(text.trim());
  if (match == null) return null;
  final number = int.parse(match[1]!);
  return (
    number: number,
    on: int.parse(match[2]!),
    by: match[3]!,
    file: 'briefs/$number/brief.md',
  );
}

/// The first line of a note of a round's result (task 269), the name
/// running to the first «: »:
/// `findings [corrected ]of round <N> at stage <key> by <name>: <who>`.
final _reviewHead = RegExp(
  '^findings( corrected)? of round ([1-9][0-9]{0,3}) at stage $_stageKey '
  'by (.+?): (.+)\$',
);
// A finding of it: `- <verdict> <rule or -> <fate>[ <severity>][ from-fix]:
// <title>`, the severity and the mark of a fix since task 322. No colon
// in the verdict or the fate: with the severity a choice, «fix:» of
// `- defect - fix: P1: …` would be the fate. A point of the bar may have
// one (`UI:1`), as `post_review` takes it.
final _reviewFinding = RegExp(
  r'^- ([^\s:]+) (\S+) ([^\s:]+)'
  r'(?: (critical|important|minor|P1|P2|Minor))?'
  r'(?: (from-fix))?: (.+)$',
);

/// The line of a round's result naming the tracker's brief (task 388).
final _reviewBrief = RegExp(r'^brief: ([1-9][0-9]{0,8})$');

/// The line naming the brief its judge worked by (task 389).
final _reviewJudgeBrief = RegExp(r'^judge brief: ([1-9][0-9]{0,8})$');

/// The links [_reviewNoted] makes to those briefs, as [_plain] escapes
/// them: at the end of the line, or before the comma between the two, as
/// both languages put them.
final _escapedBriefLink = RegExp(
  r'\\\[([1-9][0-9]{0,8})\\\]\(briefs/\1/brief\.md\)(?=$|, )',
  multiLine: true,
);

/// Whether the note [text] is a round's result with more to say than its
/// first line, which the feed shows alone till it is opened (task 449).
bool _reviewFolds(String text) {
  final lines = text.replaceAll('\r', '').trim().split('\n');
  return lines.length > 1 && _reviewHead.hasMatch(lines.first.trimRight());
}

/// The part of the task's work that follows [entry], the tracker's word of a
/// round of review or of the owner's return, or the owner's comments on the
/// changes: what its «Edits» opens (task 452). None for any other entry.
ChangesNear? trackerChangesAfter(TrackerEntry entry) {
  if (entry.packet case final packet?) return ChangesNear.packet(packet);
  if (entry.author != 'note') return null;
  final said = entry.text.trim();
  final head = _reviewHead.firstMatch(said.split('\n').first.trimRight());
  if (head != null) {
    return head[1] == null
        ? ChangesNear.review(
            stage: head[3]!,
            round: int.parse(head[2]!),
            at: trackerMomentOf(entry.at),
          )
        : null;
  }
  if (!_stageReturned.hasMatch(said) &&
      !_reviewWithdrawnForRework.hasMatch(said)) {
    return null;
  }
  return switch (trackerMomentOf(entry.at)) {
    final at? => ChangesNear.rework(at),
    null => null,
  };
}

/// What a note of a round's result says (task 269), in [words]: a line
/// with what the findings came to, the models under it, and the findings
/// one a line, each with its verdict, the point of the bar that decided
/// it and what became of it. Where the session did otherwise than the judge
/// advised, the advice and its reason stand under the finding (task 390,
/// finding 9 of round 1). A line it does not know is passed over, as
/// the helper reads it; a finding of a verdict it does not know is shown
/// as written. None for any other note.
String? _reviewNoted(AppLocalizations words, String said) {
  final lines = said.replaceAll('\r', '').split('\n');
  final head = _reviewHead.firstMatch(lines.first.trimRight());
  if (head == null) return null;
  var defects = 0, notDefects = 0, unconfirmed = 0;
  var critical = 0, important = 0, minor = 0;
  String? models;
  String? brief, judge;
  final findings = <String>[];
  final rest = [for (final line in lines.skip(1)) line.trimRight()];
  for (final (at, line) in rest.indexed) {
    if (line.startsWith('models: ')) {
      models = _reviewModels(words, line.substring('models: '.length));
      continue;
    }
    // The tracker's brief the round reviewed by (task 388), a link to its
    // file in the task's folder.
    final named = _reviewBrief.firstMatch(line);
    if (named != null) {
      final number = named[1]!;
      brief = words.trackerNoteReviewBrief(
        '[$number](briefs/$number/brief.md)',
      );
      continue;
    }
    if (_reviewJudgeBrief.firstMatch(line) case final named?) {
      final number = named[1]!;
      judge = words.trackerNoteReviewJudgeBrief(
        '[$number](briefs/$number/brief.md)',
      );
      continue;
    }
    final m = _reviewFinding.firstMatch(line);
    if (m == null) continue;
    final verdict = switch (m[1]!) {
      'defect' => words.trackerNoteFindingDefect,
      'not_defect' => words.trackerNoteFindingNotDefect,
      'unconfirmed' => words.trackerNoteFindingUnconfirmed,
      _ => null,
    };
    switch (m[1]!) {
      case 'defect':
        defects++;
        switch (m[4]) {
          case 'critical' || 'P1':
            critical++;
          case 'important' || 'P2':
            important++;
          case 'minor' || 'Minor':
            minor++;
        }
      case 'not_defect':
        notDefects++;
      case 'unconfirmed':
        unconfirmed++;
    }
    if (verdict == null) {
      findings.add(line);
      continue;
    }
    final more = _findingMore(rest.skip(at + 1));
    final fate = switch (m[3]!) {
      'fix' => words.trackerNoteFindingFix,
      'task' when more['task'] != null =>
        '${words.trackerNoteFindingTask} #${more['task']}',
      'task' => words.trackerNoteFindingTask,
      'offer' => words.trackerNoteFindingOffer,
      _ => null,
    };
    // The severity in the owner's words; P1, P2, Minor are the scale
    // before «бери critical/important/minor» (2026-12-14).
    final severity = switch (m[4]) {
      'critical' || 'P1' => words.trackerStageCardSeverityCritical,
      'important' || 'P2' => words.trackerStageCardSeverityImportant,
      'minor' || 'Minor' => words.trackerStageCardSeverityMinor,
      _ => null,
    };
    final marks = [
      verdict,
      ?severity,
      if (m[2] != '-') m[2]!,
      ?fate,
      if (m[5] != null) words.trackerNoteFindingFromFix,
      if (more['by'] == 'owner') words.trackerNoteFindingByOwner,
    ].join(', ');
    findings.add('- $marks: ${m[6]!}');
    if (more['judge'] case final advised?) {
      // Of the same point of the list, on a line of its own.
      // `fix`, or `task 12` with the task it named.
      final [fate, ...named] = advised.split(' ');
      final task = named.isEmpty ? '' : ' #${named.first}';
      final why = more['why'] ?? '';
      findings.last +=
          '  \n  ${words.trackerNoteFindingOtherwise(fate, task, why)}';
    }
  }
  // How grave the defects are, the ones of no severity, from before task
  // 322, by themselves; none of any, and their count alone is said.
  final rated = critical + important + minor;
  final graves = [
    if (critical > 0) words.trackerNoteReviewCritical(critical),
    if (important > 0) words.trackerNoteReviewImportant(important),
    if (minor > 0) words.trackerNoteReviewMinor(minor),
    if (defects > rated) words.trackerNoteReviewUnrated(defects - rated),
  ].join(', ');
  final counts = [
    if (defects > 0)
      rated == 0
          ? words.trackerNoteReviewDefects(defects)
          : '${words.trackerNoteReviewDefects(defects)}: $graves',
    if (notDefects > 0) words.trackerNoteReviewNotDefects(notDefects),
    if (unconfirmed > 0) words.trackerNoteReviewUnconfirmed(unconfirmed),
  ];
  final found = counts.isEmpty
      ? words.trackerNoteReviewNone
      : counts.join(rated == 0 ? ', ' : '; ');
  final round = int.parse(head[2]!);
  final reviewer = head[5]!;
  final title = head[1] != null
      ? words.trackerNoteReviewCorrected(round, reviewer, found)
      : words.trackerNoteReview(round, reviewer, found);
  final briefs = [?brief, ?judge].join(', ');
  return [
    [title, ?models, if (briefs.isNotEmpty) briefs].join('  \n'),
    if (findings.isNotEmpty) findings.join('\n'),
  ].join('\n\n');
}

/// What the lines under a finding say of it (task 390), by their keys:
/// `  task: 12`, `  judge: fix`, `  why: …` and `  by: owner`. [lines] are
/// those after the finding's own; the first with no two spaces before it
/// ends them.
Map<String, String> _findingMore(Iterable<String> lines) => {
  for (final line in lines.takeWhile((line) => line.startsWith('  ')))
    if (line.indexOf(': ') case final colon when colon > 2)
      line.substring(2, colon): line.substring(colon + 2),
};

/// The models of a round in [words]; none when no reviewer is named. The
/// line says `reviewer <model> [<effort>], judge <model>, author <model>`.
String? _reviewModels(AppLocalizations words, String line) {
  String? reviewer, judge, author;
  for (final part in line.split(', ')) {
    final named = part.split(' ').where((word) => word.isNotEmpty).toList();
    if (named.length < 2) continue;
    final model = named.skip(1).join(' ');
    switch (named.first) {
      case 'reviewer':
        reviewer = model;
      case 'judge':
        judge = model;
      case 'author':
        author = model;
    }
  }
  if (reviewer == null) return null;
  return words.trackerNoteReviewModels(
    [
      words.trackerNoteReviewReviewer(reviewer),
      if (judge != null) words.trackerNoteReviewJudge(judge),
      if (author != null) words.trackerNoteReviewAuthor(author),
    ].join(', '),
  );
}

/// How a line of a request fared in a session's edit of it.
enum TrackerRequestLineFate { kept, gone, came }

/// A line of a request as the note of an edit has it.
typedef TrackerRequestLine = ({TrackerRequestLineFate fate, String text});

/// A session's edit of a request (task 155), as the helper writes its note:
/// `request edited by <session>: <reason>`, then the old request and the
/// new line by line, `  ` before a line both keep, `- ` before one only the
/// old has, `+ ` before one only the new has, an empty line `""`, `-` or
/// `+`. The name runs to the first «: ». Null for any other note.
({String by, String reason, List<TrackerRequestLine> lines})?
trackerRequestEdit(String text) {
  final lines = text.replaceAll('\r', '').split('\n');
  final head = _requestEdited.firstMatch(lines.first.trimRight());
  if (head == null) return null;
  var rest = lines.skip(1).toList();
  // The line end the file keeps after the note.
  while (rest.isNotEmpty && rest.last.isEmpty) {
    rest = rest.sublist(0, rest.length - 1);
  }
  String after(String line, int mark) =>
      line.length > mark ? line.substring(mark) : '';
  return (
    by: head[1]!,
    reason: head[2]!,
    lines: [
      for (final line in rest)
        if (line.startsWith('-'))
          (fate: TrackerRequestLineFate.gone, text: after(line, 2))
        else if (line.startsWith('+'))
          (fate: TrackerRequestLineFate.came, text: after(line, 2))
        else
          (fate: TrackerRequestLineFate.kept, text: after(line, 2)),
    ],
  );
}

final _requestEdited = RegExp(r'^request edited by (.+?): (.+)$');

/// An item renamed, as the helper writes its note (task 669): `renamed by`
/// the session, `: ` and its reason; the same with ` on the owner's word`
/// after the name and their words (`quoted`, `said` the words); or `renamed
/// by the owner: question N` (`by` null). Then `- ` the title it had and
/// `+ ` the one it got. Null for any other note.
({String? by, bool quoted, String said, List<TrackerRequestLine> lines})?
trackerRenamed(String text) {
  final lines = text.replaceAll('\r', '').trimRight().split('\n');
  final head = _renamed.firstMatch(lines.first);
  if (head == null ||
      lines.length != 3 ||
      !lines[1].startsWith('- ') ||
      !lines[2].startsWith('+ ')) {
    return null;
  }
  final owner = _renamedByOwner.hasMatch(lines.first);
  final name = head[1]!;
  final quoted = !owner && name.endsWith(_onTheOwnersWord);
  return (
    by: owner
        ? null
        : quoted
        ? name.substring(0, name.length - _onTheOwnersWord.length)
        : name,
    quoted: quoted,
    said: head[2]!,
    lines: [
      (fate: TrackerRequestLineFate.gone, text: lines[1].substring(2)),
      (fate: TrackerRequestLineFate.came, text: lines[2].substring(2)),
    ],
  );
}

final _renamed = RegExp(r'^renamed by (.+?): (.+)$');
final _renamedByOwner = RegExp(r'^renamed by the owner: question \d+$');

/// The first line of a note of a new title: who gave it, and why.
String _renamedSaid(
  AppLocalizations words,
  ({String? by, bool quoted, String said, List<TrackerRequestLine> lines})
  renamed,
) => switch (renamed.by) {
  null => words.trackerNoteRenamedByOwner,
  final by when renamed.quoted => words.trackerNoteRenamedQuoting(
    by,
    renamed.said,
  ),
  final by => words.trackerNoteRenamed(by, renamed.said),
};

/// The page's words for a new title: its first line, and under it the titles
/// as an edit of the request has its lines ([_requestEditBody]).
({String text, List<({int start, int end, int ink})> spans}) _renamedBody(
  AppLocalizations words,
  ({String? by, bool quoted, String said, List<TrackerRequestLine> lines})
  renamed,
) {
  final out = StringBuffer(_plain(_renamedSaid(words, renamed)));
  final spans = <({int start, int end, int ink})>[];
  _lineDiff(out, spans, renamed.lines);
  return (text: out.toString(), spans: spans);
}

/// The number of the edit that took the place of another, as its end note
/// `edit <N> replaced by edit <M>` says it; none for any other.
int? _replacedBy(String said) => switch (_editReplaced.firstMatch(said)) {
  final match? => int.parse(match[1]!),
  null => null,
};

final _editReplaced = RegExp(r' replaced by edit ([1-9][0-9]{0,8})$');

/// The page's words for a session's edit of a request: its first line,
/// then only the lines it changed, a paragraph each, «…» between pieces
/// apart. A line that came in place of one alike that went
/// ([trackerLinePairs]) is drawn once, by words ([trackerWordDiff]): what
/// went struck through and quieter, what came in the accent; any other line
/// that went is struck through whole, one that came is in the accent. The
/// trial on epic 139's request drew words in turn, «толькоочередь
/// длянужна», and its rewritten paragraph twice. The spans are where in the
/// text.
({String text, List<({int start, int end, int ink})> spans}) _requestEditBody(
  AppLocalizations words,
  ({String by, String reason, List<TrackerRequestLine> lines}) edit,
) {
  final out = StringBuffer(
    _plain(words.trackerNoteRequestEdited(edit.by, edit.reason)),
  );
  final spans = <({int start, int end, int ink})>[];
  _lineDiff(out, spans, edit.lines);
  return (text: out.toString(), spans: spans);
}

/// What went, struck through and quieter.
const _went = MdInk.strike | MdInk.quiet;

/// What came, in the console's green: the note's frame draws
/// [MdInk.accent] in its own colour, which the words both keep wear too
/// (codex review of task 155, finding 1).
final _came =
    MdInk.accent |
    mdAnsiInk((
      foreground: _consoleGreen,
      background: MdAnsiColour.none,
      flags: 0,
    ));

/// Writes into [out] the lines of [lines] that changed, a paragraph each,
/// «…» between pieces apart, and their inks into [spans]: a line that came
/// in place of one alike that went ([trackerLinePairs]) once, by words
/// ([trackerWordDiff]), what went [_went] and what came [_came]; any other
/// line that went [_went] whole, one that came [_came].
void _lineDiff(
  StringBuffer out,
  List<({int start, int end, int ink})> spans,
  List<TrackerRequestLine> lines,
) {
  const went = _went;
  final came = _came;
  void paragraph(List<({String text, int ink})> parts) {
    out.write('\n\n');
    var first = true;
    for (final part in parts) {
      // A paragraph's own indent would read as code, and its list's or
      // rule's mark as a list or a rule (codex review of task 155,
      // finding 9).
      final said = first
          ? _plain(part.text.trimLeft()).replaceFirstMapped(
              _blockMark,
              (m) => m[1] != null ? '\\${m[1]}' : '${m[2]}\\${m[3]}',
            )
          : _plain(part.text);
      first = false;
      final at = out.length;
      out.write(said);
      if (part.ink != 0 && said.isNotEmpty) {
        spans.add((start: at, end: out.length, ink: part.ink));
      }
    }
  }

  var skipped = false, shown = false;
  var i = 0;
  while (i < lines.length) {
    if (lines[i].fate == TrackerRequestLineFate.kept) {
      if (lines[i].text.trim().isNotEmpty) skipped = true;
      i++;
      continue;
    }
    final gone = <String>[], cameIn = <String>[];
    while (i < lines.length && lines[i].fate != TrackerRequestLineFate.kept) {
      final line = lines[i];
      if (line.text.trim().isNotEmpty) {
        (line.fate == TrackerRequestLineFate.gone ? gone : cameIn).add(
          line.text,
        );
      }
      i++;
    }
    if (gone.isEmpty && cameIn.isEmpty) continue;
    if (shown && skipped) paragraph([(text: '…', ink: MdInk.quiet)]);
    skipped = false;
    shown = true;
    // Each line that went, with the line that came in its place when one
    // is alike enough: those are drawn once, by words.
    final pairs = trackerLinePairs(gone, cameIn);
    final placed = {for (final pair in pairs) pair.came: pair.gone};
    var left = 0;
    for (var j = 0; j < cameIn.length; j++) {
      final from = placed[j];
      if (from == null) {
        paragraph([(text: cameIn[j], ink: came)]);
        continue;
      }
      for (; left < from; left++) {
        if (!placed.containsValue(left)) {
          paragraph([(text: gone[left], ink: went)]);
        }
      }
      left = from + 1;
      final parts = trackerWordDiff(gone[from], cameIn[j], went, came);
      if (parts.any((part) => part.ink != 0)) {
        paragraph(parts);
      } else {
        // Only its white space changed, which words do not show: both
        // lines whole (codex review of task 155, finding 8).
        paragraph([(text: gone[from], ink: went)]);
        paragraph([(text: cameIn[j], ink: came)]);
      }
    }
    for (; left < gone.length; left++) {
      if (!placed.containsValue(left)) {
        paragraph([(text: gone[left], ink: went)]);
      }
    }
  }
}

/// xterm's green among the console's colours.
const _consoleGreen = 2;

/// The page's words for packet [number] of the owner's comments on what the
/// task changed ([sent], task 382): how many, the owner's words to all of
/// them, and for each its place, which a click opens ([places]), what became
/// of it, the owner's words and the session's, quieter. None when [sent] has
/// no such packet.
({
  String text,
  List<({int start, int end, int ink})> spans,
  List<({int start, int end, String id})> places,
})?
_packetBody(AppLocalizations words, LineComments sent, int number) {
  final packet = sent.packet(number);
  if (packet == null) return null;
  final out = StringBuffer();
  final spans = <({int start, int end, int ink})>[];
  final places = <({int start, int end, String id})>[];
  void inked(String said, int ink) {
    final at = out.length;
    out.write(said);
    spans.add((start: at, end: out.length, ink: ink));
  }

  String whole(String said) {
    final trimmed = said.trim();
    // Under a place, on the next line: a rule there would make it a heading.
    final apart = _underline.hasMatch(trimmed) ? '\n\n' : '  \n';
    // A fence left open closes, or it takes the comments after it.
    return '$apart'
        '${conversationLinesBroken(conversationFenceClosed(trimmed))}';
  }

  final asked = [
    for (final comment in sent.comments)
      for (final said in comment.thread)
        if (said.packet == number && said.answer == null) (comment, said),
  ];
  out.write('**${_plain(words.lineCommentsPacket(asked.length))}**');
  if (packet.words.trim().isNotEmpty) out.write(whole(packet.words));
  for (final (comment, said) in asked) {
    out.write('\n\n');
    final at = out.length;
    inked(_plain(lineCommentWhere(words, comment.place)), _placeInk);
    places.add((start: at, end: out.length, id: comment.id));
    // A session that answered had read all the packets up to its answer's.
    final answer = comment.thread
        .where((one) => one.answer != null && one.packet >= number)
        .lastOrNull;
    out.write(' · ');
    switch (answer?.answer) {
      case (fixed: true, by: _, at: _):
        inked(_plain(words.lineCommentStateFixed), _fixedInk);
      case (fixed: false, by: _, at: _):
        inked(_plain(words.lineCommentStateNotDone), _notDoneInk);
      case null:
        inked(
          _plain(
            comment.closed
                ? words.lineCommentStateClosed
                : words.lineCommentStateDue,
          ),
          MdInk.quiet,
        );
    }
    out.write(whole(said.text));
    if (answer != null && answer.text.trim().isNotEmpty) {
      final from = out.length;
      out.write(whole(answer.text));
      spans.add((start: from, end: out.length, ink: MdInk.quiet));
    }
  }
  return (text: out.toString(), spans: spans, places: places);
}

/// A line that makes a heading of the one over it.
final _underline = RegExp(r'^ {0,3}(=+|-+)[ \t]*(\n|$)');

/// A comment's place, in the blue of the console's links, and what became of
/// the comment: over the ink of the owner's words.
final _placeInk = _paletteInk(4);
final _fixedInk = _paletteInk(_consoleGreen);
final _notDoneInk = _paletteInk(3);

int _paletteInk(int colour) =>
    mdAnsiInk((foreground: colour, background: MdAnsiColour.none, flags: 0));

/// The page's words for [offer], a session's offer to the owner (task 167),
/// as a card: who offered it, quieter, its title in bold, its text as the
/// session wrote it, the project it is for when another, quieter, and last
/// where it stands. Open, its last [pressLines] lines are left blank for
/// the feed to put the owner's decisions over; decided, the decision
/// says itself, a task of this project a link to its tab ([decided] names
/// it). The spans are where in the text.
({String text, List<({int start, int end, int ink})> spans}) _offerBody(
  AppLocalizations words,
  TrackerOffer offer,
  TrackerOfferState state,
  TrackerOfferDecided? decided, {
  required int pressLines,
  required TrackerDirectory? directory,
}) {
  final out = StringBuffer();
  final spans = <({int start, int end, int ink})>[];
  void quiet(String said) {
    final at = out.length;
    out.write(said);
    spans.add((start: at, end: out.length, ink: MdInk.quiet));
  }

  quiet(_plain(words.trackerOfferHeading(offer.number, offer.by)));
  out.write('  \n**${_plain(offer.title)}**');
  // What the judge found, in its own colour, over the session's text (task
  // 266).
  if (offer.verdict case final verdict?) {
    out.write('\n\n');
    final at = out.length;
    out.write(
      '**${_plain(words.trackerOfferJudge)}** '
      '${conversationLinesBroken(verdict)}',
    );
    spans.add((start: at, end: out.length, ink: MdInk.judge));
  }
  if (offer.text.isNotEmpty) {
    out.write('\n\n${conversationLinesBroken(offer.text)}');
    // A fence left open closes, or it takes the lines after it.
    if (mdFenceLeftOpen(offer.text) case final marks?) out.write('\n$marks');
  }
  if (offer.project case final project?) {
    out.write('\n\n');
    quiet(_plain(words.trackerOfferInto(project)));
  }
  final word = switch (state) {
    TrackerOfferState.open => null,
    TrackerOfferState.task => switch (decided) {
      (task: final task?, project: null, decision: _, offer: _) =>
        // Its number a link, as the page's Markdown reads `#N`.
        _plain(words.trackerOfferDecidedTask(_fileMark))
            .replaceFirst(_fileMark, '#$task'),
      (task: final task?, project: final project?, decision: _, offer: _) =>
        // The same of another project's, `tez#41` (task 527).
        _plain(words.trackerOfferDecidedTaskIn(_fileMark))
            .replaceFirst(_fileMark, _taskInLinked(project, task, directory)),
      _ => _plain(words.trackerOfferDecidedTaskMade),
    },
    TrackerOfferState.fix => _plain(words.trackerOfferDecidedFix),
    TrackerOfferState.drop => _plain(words.trackerOfferDecidedDrop),
    // A question's: its number is no finding's ([_questionBody]).
    TrackerOfferState.ask ||
    TrackerOfferState.may ||
    TrackerOfferState.title ||
    TrackerOfferState.answered ||
    TrackerOfferState.withdrawn ||
    TrackerOfferState.lapsed => null,
    // An edit's: its number is no finding's ([_editBody]).
    TrackerOfferState.edit ||
    TrackerOfferState.accepted ||
    TrackerOfferState.rejected ||
    TrackerOfferState.replaced => null,
  };
  if (word != null) {
    out.write('\n\n');
    final at = out.length;
    out.write(word);
    spans.add((start: at, end: out.length, ink: MdInk.accent));
  } else if (pressLines > 0) {
    // A blank line for each line of its presses ([trackerOfferPresses]).
    out.write(
      '\n\n${List.filled(pressLines, trackerPictureFill).join('  \n')}',
    );
  }
  return (text: out.toString(), spans: spans);
}

/// The page's words for [edit], a session's edit of a periodic task (task
/// 334), as a card, as an offer's is: who proposes it, quieter, its reason
/// in bold, what the judge found in the judge's ink, then each value it
/// changes, the one now struck through and the one proposed in green, its
/// script a link to its file while [scriptThere], the lines of the text it
/// changes as a request's edit draws them ([_lineDiff]), and last where it
/// stands. Open, a [stale] one says it can only be rejected, and its last
/// [pressLines] lines are left blank for the feed's presses.
({String text, List<({int start, int end, int ink})> spans}) _editBody(
  AppLocalizations words,
  TrackerRoutineEdit edit,
  TrackerOfferState state, {
  required bool stale,
  required bool scriptThere,
  required int pressLines,
}) {
  final out = StringBuffer();
  final spans = <({int start, int end, int ink})>[];
  void inked(String said, int ink) {
    final at = out.length;
    out.write(said);
    spans.add((start: at, end: out.length, ink: ink));
  }

  inked(_plain(words.trackerEditHeading(edit.number, edit.by)), MdInk.quiet);
  out.write('  \n**${_plain(edit.reason)}**');
  if (edit.verdict case final verdict?) {
    out.write('\n\n');
    inked(
      '**${_plain(words.trackerOfferJudge)}** '
      '${conversationLinesBroken(verdict)}',
      MdInk.judge,
    );
  }
  String value(String key, String? said) => trackerEditValue(words, key, said);
  final changes = [
    if (edit.title case final title?) ('title', title),
    for (final MapEntry(:key, value: change) in edit.settings.entries)
      (key, change),
  ];
  for (final (index, (key, change)) in changes.indexed) {
    out.write(index == 0 ? '\n\n' : '  \n');
    out.write('**${_plain(words.trackerEditSettingName(key))}:** ');
    inked(_plain(value(key, change.was)), _went);
    out.write(' → ');
    inked(_plain(value(key, change.now)), _came);
  }
  if (edit.script case final script?) {
    out.write('\n\n');
    final said = _plain(words.trackerEditScript(_fileMark));
    out.write(
      scriptThere
          ? said.replaceFirst(_fileMark, '[${_plain(script)}]($script)')
          : said.replaceFirst(_fileMark, _plain(script)),
    );
  }
  if (edit.text case final lines?) {
    out.write('\n\n**${_plain(words.trackerEditText)}**');
    _lineDiff(out, spans, lines);
  }
  final word = switch (state) {
    TrackerOfferState.accepted => words.trackerEditDecided('accepted'),
    TrackerOfferState.rejected => words.trackerEditDecided('rejected'),
    TrackerOfferState.replaced => words.trackerEditDecided('replaced'),
    TrackerOfferState.lapsed => words.trackerEditDecided('lapsed'),
    _ => null,
  };
  if (word != null) {
    out.write('\n\n');
    inked(_plain(word), MdInk.accent);
  } else {
    if (stale) {
      out.write('\n\n');
      inked(_plain(words.trackerEditStale), MdInk.quiet);
    }
    if (pressLines > 0) {
      // A blank line for each line of its presses ([trackerEditPresses]).
      out.write(
        '\n\n${List.filled(pressLines, trackerPictureFill).join('  \n')}',
      );
    }
  }
  return (text: out.toString(), spans: spans);
}

/// What the owner answered a question, bold, and when, [at], as both forms
/// of its card end.
void _writeAnswer(
  AppLocalizations words,
  TrackerQuestionEnd? end,
  String? at,
  StringBuffer out,
  List<({int start, int end, int ink})> spans,
) {
  final said = switch (end) {
    TrackerQuestionAnswered(:final answer) when answer.isNotEmpty =>
      words.trackerQuestionAnswered(answer),
    _ => words.trackerQuestionAnsweredBare,
  };
  out.write('\n\n');
  final start = out.length;
  out.write(conversationLinesBroken(_plain(said)));
  spans.add((start: start, end: out.length, ink: MdInk.bold));
  if (at != null) out.write(' · $at');
}

/// The page's words for the answered [question] till its card is opened
/// (task 449): the question and what the owner answered, whole, however
/// long, for the words are theirs.
({String text, List<({int start, int end, int ink})> spans}) _questionShort(
  AppLocalizations words,
  TrackerQuestion question,
  TrackerQuestionEnd? end, {
  required String? at,
}) {
  final out = StringBuffer(
    '$_foldedSign '
    '${_plain(words.trackerQuestionShort(question.number, question.title))}',
  );
  final spans = <({int start, int end, int ink})>[];
  _writeAnswer(words, end, at, out, spans);
  return (text: out.toString(), spans: spans);
}

/// The page's words for [question], a session's question to the owner (task
/// 267), as a card: who asks, and whether it may be left, quieter, the
/// question in bold, the session's text, and last [answerLines] blank lines
/// for the feed to put the answers over while it waits, or how it ended,
/// [at] when: the owner's answer in bold, and which session closed it on
/// which words of theirs; any other end quieter. The note of the end is not
/// shown, so the card says all it does (task 449).
({String text, List<({int start, int end, int ink})> spans}) _questionBody(
  AppLocalizations words,
  TrackerQuestion question,
  TrackerOfferState state,
  TrackerQuestionEnd? end, {
  required String? at,
  required String? Function(String key)? stageName,
  required int answerLines,
}) {
  final out = StringBuffer();
  final spans = <({int start, int end, int ink})>[];
  void inked(String said, int ink) {
    final at = out.length;
    out.write(said);
    spans.add((start: at, end: out.length, ink: ink));
  }

  final answered = state == TrackerOfferState.answered;
  if (answered) out.write('$_unfoldedSign ');
  final heading = words.trackerQuestionHeading(question.number, question.by);
  inked(
    _plain(
      state == TrackerOfferState.may || state == TrackerOfferState.title
          ? '$heading · ${words.trackerQuestionOptional}'
          : heading,
    ),
    MdInk.quiet,
  );
  out.write('  \n**${_plain(question.title)}**');
  // The title it would replace, while it waits (task 669).
  if (question.retitle case (:final from, to: _) when state.waits) {
    out.write('\n\n${_plain(words.trackerQuestionTitleNow(from))}');
  }
  // What the judge found, in its own colour, over the session's text (task
  // 266), as a finding's.
  if (question.verdict case final verdict?) {
    out.write('\n\n');
    final at = out.length;
    out.write(
      '**${_plain(words.trackerOfferJudge)}** '
      '${conversationLinesBroken(verdict)}',
    );
    spans.add((start: at, end: out.length, ink: MdInk.judge));
  }
  if (question.text.isNotEmpty) {
    out.write('\n\n${conversationLinesBroken(question.text)}');
    if (mdFenceLeftOpen(question.text) case final marks?) {
      out.write('\n$marks');
    }
  }
  if (state.waits) {
    if (answerLines > 0) {
      out.write(
        '\n\n${List.filled(answerLines, trackerPictureFill).join('  \n')}',
      );
    }
    return (text: out.toString(), spans: spans);
  }
  if (answered) {
    _writeAnswer(words, end, at, out, spans);
    if (end case TrackerQuestionAnswered(by: final by?, :final quote)) {
      out.write('\n\n');
      inked(
        conversationLinesBroken(
          _plain(
            quote == null
                ? words.trackerQuestionAnsweredBy(by)
                : words.trackerQuestionAnsweredByQuoting(by, quote),
          ),
        ),
        MdInk.quiet,
      );
    }
    return (text: out.toString(), spans: spans);
  }
  final said = switch (state) {
    TrackerOfferState.withdrawn => switch (end) {
      TrackerQuestionWithdrawn(:final by, :final reason) =>
        words.trackerQuestionWithdrawn(by, reason),
      _ => words.trackerQuestionWithdrawnBare,
    },
    _ => switch (end) {
      TrackerQuestionLapsed(:final stage?) => words.trackerQuestionLapsedStage(
        stageName?.call(stage) ?? stage,
      ),
      TrackerQuestionLapsed(retitled: true) => words.trackerQuestionRetitled,
      TrackerQuestionLapsed(replaced: true) => words.trackerQuestionReplaced,
      _ => words.trackerQuestionLapsed,
    },
  };
  out.write('\n\n');
  inked(
    conversationLinesBroken(_plain(at == null ? said : '$said · $at')),
    MdInk.quiet,
  );
  return (text: out.toString(), spans: spans);
}

/// What opens a line as a list's item, a rule or a heading's underline
/// rather than words: `-`, `+`, `=`, or a number with `.` or `)`.
final _blockMark = RegExp(r'^([-+=])|^(\d+)([.)])');

/// Which line of [gone] the line of [came] took the place of, in order:
/// the one most alike after the last paired, when at least
/// [trackerAlikeEnough] of its words are kept.
List<({int gone, int came})> trackerLinePairs(
  List<String> gone,
  List<String> came,
) {
  final pairs = <({int gone, int came})>[];
  // Weighing every line against every other costs their words' product
  // each: past one long line's worth, the lines are drawn whole (codex
  // review of task 155, finding 10: 2.9 s for two lists of 256 lines).
  final goneWords = [for (final line in gone) _tokens(line).length];
  final cameWords = [for (final line in came) _tokens(line).length];
  var cost = 0;
  for (final x in goneWords) {
    for (final y in cameWords) {
      cost += x * y + 1;
    }
  }
  if (cost > _longestWeighing) return pairs;
  var after = -1;
  for (var g = 0; g < gone.length; g++) {
    var best = -1;
    var most = trackerAlikeEnough;
    for (var c = after + 1; c < came.length; c++) {
      final alike = _alike(gone[g], came[c]);
      if (alike >= most) {
        most = alike;
        best = c;
      }
    }
    if (best >= 0) {
      pairs.add((gone: g, came: best));
      after = best;
    }
  }
  return pairs;
}

/// The share of words two lines keep that makes one the other's new form.
const trackerAlikeEnough = 0.4;

/// The share of the longer line's words both lines keep, 0 to 1.
double _alike(String a, String b) {
  final x = _tokens(a), y = _tokens(b);
  final longer = math.max(x.length, y.length);
  if (longer == 0 || x.length * y.length > _longestWeighing) return 0;
  return _kept(x, y)[0][0] / longer;
}

/// The most words two lines are weighed by, the product of their counts.
const _longestWeighing = 250000;

/// [line]'s words, each with the white space after it, the white space
/// before the first a token of its own.
List<String> _tokens(String line) =>
    _words.allMatches(line).map((m) => m[0]!).toList();

/// A word as two lines are matched by: without the white space after it.
String _bare(String token) => token.trimRight();

/// kept[i][j]: how many words [a] from i and [b] from j keep in order.
List<List<int>> _kept(List<String> a, List<String> b) {
  final kept = List.generate(a.length + 1, (_) => List.filled(b.length + 1, 0));
  for (var i = a.length - 1; i >= 0; i--) {
    for (var j = b.length - 1; j >= 0; j--) {
      kept[i][j] = _bare(a[i]) == _bare(b[j])
          ? kept[i + 1][j + 1] + 1
          : math.max(kept[i + 1][j], kept[i][j + 1]);
    }
  }
  return kept;
}

/// [from] and [to] as one run of words: those both keep with no ink, then
/// each piece that changed whole, what went in [went] and after it what
/// came in [came], a space apart. A single kept word between two changed
/// pieces goes with them: «только для сессий» against «нужна всем
/// сессиям» reads as two phrases, not as words in turn. Two lines too long
/// to weigh word by word come back whole, one after the other.
List<({String text, int ink})> trackerWordDiff(
  String from,
  String to,
  int went,
  int came,
) {
  final a = _tokens(from), b = _tokens(to);
  if (a.length * b.length > _longestWeighing) {
    return [
      (text: from.trimRight(), ink: went),
      (text: ' ', ink: 0),
      (text: to, ink: came),
    ];
  }
  final kept = _kept(a, b);
  // The walk: a kept word is told by its index in [b], a changed one by
  // its side.
  final steps = <({int? a, int? b})>[];
  var i = 0, j = 0;
  while (i < a.length || j < b.length) {
    if (i < a.length && j < b.length && _bare(a[i]) == _bare(b[j])) {
      steps.add((a: i++, b: j++));
    } else if (i < a.length &&
        (j == b.length || kept[i + 1][j] >= kept[i][j + 1])) {
      steps.add((a: i++, b: null));
    } else {
      steps.add((a: null, b: j++));
    }
  }
  bool keeps(int at) => steps[at].a != null && steps[at].b != null;

  final parts = <({String text, int ink})>[];
  void add(String text, int ink) {
    if (text.isEmpty) return;
    if (parts.isNotEmpty && parts.last.ink == ink) {
      parts[parts.length - 1] = (text: parts.last.text + text, ink: ink);
    } else {
      parts.add((text: text, ink: ink));
    }
  }

  var at = 0;
  while (at < steps.length) {
    if (keeps(at)) {
      add(b[steps[at].b!], 0);
      at++;
      continue;
    }
    // A changed piece, and the lone kept words inside it.
    final wentOut = StringBuffer(), cameIn = StringBuffer();
    while (at < steps.length) {
      if (keeps(at)) {
        final lone =
            at + 1 < steps.length &&
            !keeps(at + 1) &&
            (at == 0 || !keeps(at - 1));
        if (!lone) break;
        wentOut.write(a[steps[at].a!]);
        cameIn.write(b[steps[at].b!]);
      } else if (steps[at].a != null) {
        wentOut.write(a[steps[at].a!]);
      } else {
        cameIn.write(b[steps[at].b!]);
      }
      at++;
    }
    final out = wentOut.toString(), into = cameIn.toString();
    // A kept word at the end of [to] has no space after it: «картой» and
    // «онлайн» that went would run together (codex review of task 155,
    // finding 4).
    if (parts.isNotEmpty && !_space.hasMatch(parts.last.text)) add(' ', 0);
    if (into.isEmpty) {
      add(out, went);
      continue;
    }
    if (out.isNotEmpty) {
      add(out.trimRight(), went);
      add(' ', 0);
    }
    add(into, came);
  }
  return parts;
}

final _space = RegExp(r'\s$');

/// A word with the white space after it, or the white space a line
/// starts with.
final _words = RegExp(r'^\s+|\S+\s*');

/// The tasks a note of waiting names, as the helper writes them: `#10`,
/// `#10 and #12`, `#10, #12 and #14`.
const _waitNumbers = r'(#\d+(?:(?:, | and )#\d+)*)';
final _waitsByOwner = RegExp('^waits on $_waitNumbers by the owner\$');
// The session's name runs to the first « on the owner's word: », as for a
// close on the owner's word.
final _waitsQuoting = RegExp(
  "^waits on $_waitNumbers by (.+?) on the owner's word: (.+)\$",
  dotAll: true,
);
final _waits = RegExp('^waits on $_waitNumbers by (.+)\$');
final _waitedClosed = RegExp(r'^(#\d+) (done|dropped|removed)$');
final _waitOverAt = RegExp(
  '^waiting over: you may go on at stage $_stageKey\$',
);

/// [list] of a note of waiting in [words]: its last « and » is the
/// language's.
String _numbers(AppLocalizations words, String list) {
  final at = list.lastIndexOf(' and ');
  if (at < 0) return list;
  return list.replaceRange(at, at + 5, ' ${words.trackerNumbersAnd} ');
}

final _ownersMode = RegExp(r'^mode (interactive|auto) by owner$');
final _sessionFile = RegExp(r'^file ([A-Za-z0-9][A-Za-z0-9._-]*) by (.+)$');

/// The file a note `file <name> by <session>` says a session put into the
/// item's folder, and who put it; null for any other note.
({String file, String by})? trackerPutFile(String text) {
  final match = _sessionFile.firstMatch(text.trim());
  return match == null ? null : (file: match[1]!, by: match[2]!);
}

/// Where the put file's link stands in the note's words: a mark that no
/// translation holds and [_plain] leaves as it is.
const _fileMark = '\u0000';

/// When an entry was written, as the Conversation says it
/// ([formatTimeNear]): the clock alone for today, after «yest.» for
/// yesterday, after the day for an older one. [at] is the file's
/// `YYYY-MM-DD HH:MM:SS ±HH:MM` (task 164), `YYYY-MM-DD HH:MM ±HH:MM`
/// written before (task 163) or, before that, local
/// `YYYY-MM-DD HH:MM`, or a moment as the helper writes the dates of an
/// item, ISO 8601 with its offset ([trackerArchiveMoment]); one that reads
/// as neither is said as it is. An entry written at another offset than
/// this Mac's at that moment is said in the hours its writer saw, with
/// the offset after them.
String trackerWhen(AppLocalizations words, String at) {
  final now = clock.now();
  final written = _writtenAt(at);
  if (written != null) {
    final (:moment, :wall, :offset) = written;
    if (offset == null || offset == moment.toLocal().timeZoneOffset) {
      return formatTimeNear(words, moment, now: now);
    }
    return '${_wallNear(words, wall, now: now)} ${_offsetText(offset)}';
  }
  final moment = trackerArchiveMoment(at);
  if (moment == null) return at;
  return formatTimeNear(words, moment, now: now);
}

/// The moment of an entry's [at], `YYYY-MM-DD HH:MM[:SS] ±HH:MM`, or
/// local `YYYY-MM-DD HH:MM` written before task 163; null for one that
/// does not read so, a day or an hour past its range among them.
DateTime? trackerMomentOf(String at) => _writtenAt(at)?.moment;

/// [formatTimeNear] of the clock an entry's writer saw: [wall]'s own
/// figures, a UTC [DateTime] no zone of this Mac moves (an hour its clocks
/// skip in spring included: review of task 163, finding 6); today and
/// yesterday are this Mac's.
String _wallNear(
  AppLocalizations words,
  DateTime wall, {
  required DateTime now,
}) {
  final today = now.toLocal();
  bool on(DateTime day) =>
      wall.year == day.year && wall.month == day.month && wall.day == day.day;
  final time = DateFormat.Hm(words.localeName).format(wall);
  if (on(today)) return time;
  if (on(DateTime(today.year, today.month, today.day - 1))) {
    return words.yesterdayAt(time);
  }
  return DateFormat.MMMd(words.localeName).add_Hm().format(wall);
}

/// An entry's [at] read: its moment; for one with its offset, its hours,
/// minutes and seconds as a UTC [DateTime] that says them, and the offset;
/// for one without, the moment twice and no offset.
({DateTime moment, DateTime wall, Duration? offset})? _writtenAt(String at) {
  final match = _stamp.firstMatch(at);
  if (match == null) return null;
  final [year, month, day, hour, minute] = [
    for (var group = 1; group <= 5; group++) int.parse(match[group]!),
  ];
  final second = int.parse(match[6] ?? '0');
  final sign = match[7];
  if (sign == null) {
    final moment = DateTime(year, month, day, hour, minute);
    final same =
        moment.year == year &&
        moment.month == month &&
        moment.day == day &&
        moment.hour == hour &&
        moment.minute == minute;
    return same ? (moment: moment, wall: moment, offset: null) : null;
  }
  final (hours, minutes) = (int.parse(match[8]!), int.parse(match[9]!));
  // Eighteen hours at most, as the helper reads it (review of task 163,
  // finding 9).
  if (hours * 60 + minutes > 18 * 60 || minutes > 59) {
    return null;
  }
  final utc = DateTime.utc(year, month, day, hour, minute, second);
  final same =
      utc.year == year &&
      utc.month == month &&
      utc.day == day &&
      utc.hour == hour &&
      utc.minute == minute &&
      utc.second == second;
  if (!same) return null;
  final offset =
      Duration(hours: hours, minutes: minutes) * (sign == '-' ? -1 : 1);
  return (moment: utc.subtract(offset).toLocal(), wall: utc, offset: offset);
}

String _offsetText(Duration offset) {
  final minutes = offset.inMinutes.abs();
  String two(int value) => value.toString().padLeft(2, '0');
  return '${offset.isNegative ? '-' : '+'}${two(minutes ~/ 60)}:${two(minutes % 60)}';
}

/// Seconds come with the offset alone (task 164).
final _stamp = RegExp(
  r'^(\d{4})-(\d{2})-(\d{2}) (\d{2}):(\d{2})(?:(?::(\d{2}))? ([+-])(\d{2}):(\d{2}))?$',
);
