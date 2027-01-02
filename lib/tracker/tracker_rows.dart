import 'dart:async';
import 'dart:math' show max;

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app/action_log.dart';
import '../app/app_dialog.dart';
import '../core/model/agent_session.dart' show AgentVendor;
import '../core/platform/platform_keys.dart';
import '../l10n/app_localizations.dart';
import '../launch/new_session_rules.dart';
import '../panel/block_arrangement.dart' show CompactBlockKind;
import '../panel/block_colour.dart' show blockPaint;
import '../panel/block_menu.dart';
import '../panel/blocks/agent_marks.dart';
import '../panel/blocks/agents_block.dart' show markCalling;
import '../panel/blocks/section_colours.dart' show SectionPaint, paintSections;
import '../panel/compact_block.dart';
import '../panel/hover_card.dart' show HoverCardSurface;
import '../panel/side_fit.dart' show FitRows;
import '../shared/row_parts.dart';
import '../shared/window_measure.dart';
import '../window/window_controller.dart';
import '../window/window_layout.dart' show WindowLayout;
import 'task_send.dart';
import 'tracker_book.dart';
import 'tracker_card.dart';
import 'tracker_comments_first.dart';
import 'tracker_field_line.dart';
import 'tracker_filter.dart';
import 'tracker_found.dart';
import 'tracker_item_block.dart' show trackerItemBlock;
import 'tracker_model.dart';
import 'tracker_offers.dart';
import 'tracker_pill.dart';
import 'tracker_questions.dart' show trackerQuestionsLapsing;
import 'tracker_release_parts.dart';
import 'tracker_review_bar.dart' show trackerReviewRowLine;
import 'tracker_row_entries.dart';
import 'tracker_row_parts.dart';
import 'tracker_search.dart' show TrackerSearch, trackerArchiveNewestFirst;
import 'tracker_sessions.dart';
import 'tracker_stage_actions.dart';
import 'tracker_stage_pills.dart' show TrackerStageCells;
import 'tracker_task_view.dart' show TrackerHeldStages;
import 'tracker_wait_dialog.dart';

/// What [TrackerRows] draws (tasks 82 and 125).
enum TrackerRowsView {
  /// The Backlog block's open tasks and live epics under its filter
  /// ([trackerRowEntries]).
  backlog,

  /// The Deferred block's deferred tasks under its filter.
  deferred,

  /// The Archive block's closed tasks and epics under its filter, the
  /// greater number first.
  archive,

  /// The In progress block's: the tasks at work, waiting and returned, the
  /// epics and releases at a gate and the epics asking the owner
  /// ([trackerWorkingPlaces]): a task of an epic in its epic's section, the
  /// rest as rows.
  working,

  /// The open releases, each a section of its heading alone.
  releases;

  /// The block of the tracker these rows stand in, whose filter and order
  /// they take; none for the releases.
  TrackerShelf? get shelf => switch (this) {
    backlog => TrackerShelf.backlog,
    deferred => TrackerShelf.deferred,
    archive => TrackerShelf.archive,
    working => TrackerShelf.working,
    releases => null,
  };

  /// The block of the panel the rows stand in, on whose ground in its
  /// colour those of no section stand ([TrackerRows]).
  CompactBlockKind get block => switch (this) {
    backlog => CompactBlockKind.trackerBacklog,
    deferred => CompactBlockKind.trackerDeferred,
    archive => CompactBlockKind.trackerArchive,
    working => CompactBlockKind.trackerWorking,
    releases => CompactBlockKind.trackerReleases,
  };

  /// The status the block's heading says of what stands under it, whose
  /// pill would only repeat it (task 525); none where it says several, as
  /// the Archive of the done and the dropped.
  TrackerStatus? get says => switch (this) {
    backlog => TrackerStatus.open,
    deferred => TrackerStatus.deferred,
    working => TrackerStatus.working,
    archive || releases => null,
  };

  /// The view of [shelf]'s block.
  static TrackerRowsView of(TrackerShelf shelf) => switch (shelf) {
    TrackerShelf.backlog => backlog,
    TrackerShelf.deferred => deferred,
    TrackerShelf.archive => archive,
    TrackerShelf.working => working,
  };
}

/// The filter of [shelf]'s block of [list]'s tracker (tasks 82, 125 and
/// 425): the kinds and the periods of its date fields [layout] keeps for
/// it, none of the latter in the Archive ([trackerPeriodsOf]), the tags and
/// words [book] keeps till the window quits. The periods are counted from
/// [today], the machine's moment when null. With [words], those typed look
/// for a release by the name its row says.
TrackerFilter trackerFilterOf(
  WindowLayout layout,
  TrackerBook book,
  TrackerList list, {
  TrackerShelf shelf = TrackerShelf.backlog,
  DateTime? today,
  AppLocalizations? words,
}) => TrackerFilter(
  hiddenTypes: layout.trackerHiddenTypes[shelf.keyOf(list.project)] ?? const {},
  tags: book.tags(list.project, shelf: shelf),
  search: book.search(list.project, shelf: shelf),
  hiddenPeriods: trackerPeriodsOf(
    layout.trackerHiddenPeriods,
    list.project,
    shelf,
  ),
  dates: TrackerDateFields.of(list.workflow),
  workflow: list.workflow,
  today: today,
  releaseName: words == null
      ? null
      : (release) => trackerReleaseName(words, release),
);

/// The order of [shelf]'s block of [project]'s tracker (tasks 136 and 425):
/// by the date field [layout] keeps for it, else the Archive by number or by
/// the time closed as it keeps, the other blocks by number.
TrackerRowOrder trackerRowOrderOf(
  WindowLayout layout,
  String project,
  TrackerShelf shelf,
) => switch (layout.trackerRowOrder[shelf.keyOf(project)]) {
  final key? => TrackerRowOrderByDay(key),
  null when shelf != TrackerShelf.archive => TrackerRowOrder.byNumber,
  null =>
    layout.trackerArchiveByNumber.contains(project)
        ? TrackerRowOrder.byNumber
        : TrackerRowOrder.byClosed,
};

/// A project's task tracker as rows of the panel, in one of its views
/// ([view]). The Backlog's, the Deferred's and the Archive's stand by number
/// ([trackerRowEntries]): the tasks in no epic and the epics' sections,
/// each in the place of its number; an epic's section folds
/// ([WindowLayout.trackerFolded]) and says how many of its tasks are done,
/// live and archived, whatever the filter shows ([TrackerList.epicCount]).
/// The block's filter ([trackerFilterOf]) says which tasks stand. The releases' view has each open release as a section
/// of its heading alone, with its count of tasks and its stage, its card
/// ([TrackerReleaseCard]) where the owner accepts it.
///
/// A task says its status in words on a pill beside the first line of its
/// title ([TrackerPill]), and under the title who holds it and the stage it
/// stands at; an epic, its lead and its stage. The stage has no room on the
/// pill: «строка статуса в панели трекера иногда слишком длинная, не
/// вмещается в строку. иногда из-за это название задачи уходит на
/// следующую строку» (the owner, 2026-12-02); its card's pill says it. The «+» of an
/// epic's card opens the tab of a new task in it ([onAdd]). A press opens
/// the task or the epic ([onOpen]); nothing is carried: «убирай перенос,
/// эпик — в карточке» (the owner, 2026-12-04). An archived task's row and
/// an archived epic's heading hand no card: lit under the pointer, a press
/// opens its tab.
///
/// Neither a task's row nor an epic's heading has a button: under the pointer
/// it lights and hands the panel its card ([onHover]). A task's
/// ([TrackerTaskCard]) has every button the task has — ▶, open, Finder,
/// rename, delete — and the statuses the owner sets; an epic's
/// ([TrackerEpicCard]) ▶, «+», open, Finder, rename, close or open, delete,
/// and ⋯ with its mode and its session (the owner, 2026-11-30 01:57: «при
/// наведении на задачу или эпик показывать карточку. все нужные кнопки
/// внутри карточки»). The card follows the book while it is open and closes
/// as its row goes.
///
/// With the window's sessions ([TrackerBook.sessions]), ▶ in the card of an
/// open epic and of an open task outside an epic starts it in a session: the
/// console of the live session that holds it when the window has one, grey
/// with the session's name when it is live elsewhere; otherwise a new session
/// for the epic, and for the task the choice of the session the centre shows
/// ([onSend]) or a new one. An epic that works on its own says so beside its
/// lead. See «▶ в окне» of
/// `docs/records/2026-11-21-tracker-sessions-design.md`.
///
/// A change the helper refuses says why in a line over the rows. A task
/// whose number two folders carry, or whose header cannot be read, says so
/// under its words, and its card sets no status: the helper refuses to write
/// to either.
class TrackerRows extends StatefulWidget {
  const TrackerRows({
    super.key,
    required this.project,
    required this.book,
    required this.window,
    required this.onOpen,
    this.view = TrackerRowsView.backlog,
    this.closedReleases = false,
    this.onAdd,
    this.onSend,
    this.onHover,
    this.cardFor,
    this.onCardChanged,
    this.onCloseCard,
    this.onOpenItem,
    this.onAddress,
  });

  /// The project's folder, or one of its worktrees: the book tells its main
  /// checkout.
  final String project;
  final TrackerBook book;

  /// Where the folds of the epics are kept.
  final WindowController window;

  /// Opens the task or epic of a number, live or archived.
  final void Function(int number) onOpen;

  /// What the rows draw: the Backlog's, the Deferred's, the Archive's, the
  /// In progress block's, or the releases.
  final TrackerRowsView view;

  /// Whether the releases' rows add the closed releases of the archive's
  /// index under the open ones, newest first ([TrackerRowsView.releases]).
  final bool closedReleases;

  /// Opens the tab of a new task in the epic of a number: the «+» of an
  /// epic's card. Without it the card has no «+».
  final void Function(int epic)? onAdd;

  /// Takes a task to the session the centre shows
  /// ([ShownProject.send]): «To the current session» of a task's ▶. When
  /// null, ▶ has no menu and starts a new session at once (task 157).
  final TaskSend? onSend;

  /// The panel's card beside a task's row or an epic's heading, as on the
  /// rows of the worktrees: the row's id ([rowId], [epicId]), its card and its
  /// buttons while the pointer is on it, null as it leaves. Not while a row is
  /// carried.
  final void Function(
    String? id,
    Rect row,
    WidgetBuilder? card,
    RowCardActions? actions,
  )?
  onHover;

  /// The id of the row whose card is open: that row stays lit.
  final String? cardFor;

  /// The book changed while a card of these rows is open: draw it again.
  final VoidCallback? onCardChanged;

  /// Closes the card: before a dialog or a field its button opens, as a carry
  /// starts, and as its row goes.
  final VoidCallback? onCloseCard;

  /// Opens the tab of item [number] of [project], another project's among
  /// them: the task «A task for later» made of an offer in another project
  /// (task 167).
  final void Function(String project, int number)? onOpenItem;

  /// Opens a page of the web a field's value links (task 492).
  final ValueChanged<Uri>? onAddress;

  /// The id of the card of the task in [folder], drawn in [view]'s block.
  /// Each view has ids of its own: the blocks share the panel, and a block
  /// closes and lights only the cards it handed (critical 1 of the final
  /// review of task 82).
  static String rowId(
    String folder, [
    TrackerRowsView view = TrackerRowsView.backlog,
  ]) => '${_TrackerRowsState._prefix('tracker', view)}$folder';

  /// The id of the card of the epic in [folder], drawn in [view]'s block.
  static String epicId(
    String folder, [
    TrackerRowsView view = TrackerRowsView.backlog,
  ]) => '${_TrackerRowsState._prefix('tracker-epic', view)}$folder';

  /// The id of the card of the release in [folder], drawn in [view]'s block.
  static String releaseId(
    String folder, [
    TrackerRowsView view = TrackerRowsView.backlog,
  ]) => '${_TrackerRowsState._prefix('tracker-release', view)}$folder';

  @override
  State<TrackerRows> createState() => _TrackerRowsState();
}

/// The sign of the button of a card or a page whose item a live session
/// holds: a press opens that session's console and starts nothing, which ▶
/// promised (the owner's task 157).
const trackerHolderSign = AgentSign.cup;

/// The card of a task, an epic or a release as the tracker's block opens it
/// beside its row: the card, and the buttons the row hands it.
typedef TrackerCardParts = ({WidgetBuilder card, RowCardActions actions});

/// What answers for the cards of a project's items by number
/// ([TrackerHeldCards]).
abstract interface class TrackerCardsOf {
  /// The parts of item [number] of [project], the project's folder or one of
  /// its worktrees; none for another project or an item not in its list.
  TrackerCardParts? partsOf(String project, int number);

  /// The buttons of item [number]'s card of [project] but the one that
  /// opens its page, for its page to stand: «во вкладку задачи добавь все
  /// недостающие кнопки из карточки Задачи» (the owner's task 115,
  /// 2026-12-05). None for another project or an item not in its list.
  List<Widget> pageButtons(BuildContext context, String project, int number);
}

/// The cards of [project]'s tasks for the plates over a session's
/// Conversation, which opens one over the line of a task the session holds:
/// the same card as its row's on the tracker's block, buttons and all, made
/// by the same code ([_TrackerCardMaking]) whether the block stands or not —
/// «я рассчитывал, что это будет одна и та же карточка», «сделай кнопки
/// всегда» (the owner's task 74, 2026-12-04). A change the helper refuses
/// says why under the card, there being no rows to say it over. [builder]
/// is handed the cards, none without a book or a project.
class TrackerHeldCards extends StatefulWidget {
  const TrackerHeldCards({
    super.key,
    required this.book,
    required this.project,
    this.onSend,
    this.onAdd,
    this.onOpenItem,
    this.onAddress,
    required this.builder,
  });

  final TrackerBook? book;

  /// The folder of the session whose summary it is.
  final String? project;

  /// «To the current session» of a task's ▶ ([TrackerRows.onSend]).
  final TaskSend? onSend;

  /// Opens the tab of a new task in [epic] of the main checkout [project]:
  /// the «+» of an epic's card.
  final void Function(String project, int epic)? onAdd;

  /// Opens the tab of item [number] of [project] ([TrackerRows.onOpenItem]).
  final void Function(String project, int number)? onOpenItem;

  /// Opens a page of the web a field's value links ([TrackerRows.onAddress]).
  final ValueChanged<Uri>? onAddress;

  final Widget Function(BuildContext context, TrackerCardsOf? cards) builder;

  @override
  State<TrackerHeldCards> createState() => _TrackerHeldCardsState();
}

class _TrackerHeldCardsState extends State<TrackerHeldCards>
    with _TrackerCardMaking<TrackerHeldCards>
    implements TrackerCardsOf {
  /// The last book and folder given: a card may stand a moment past the
  /// session it was of, and its presses that ask first change nothing once
  /// the cards are of another ([_still]).
  TrackerBook? _lastBook;
  String? _lastProject;

  @override
  TrackerBook get _book => widget.book ?? _lastBook!;

  @override
  String get _project => widget.project ?? _lastProject!;

  void _keepGiven() {
    _lastBook = widget.book ?? _lastBook;
    _lastProject = widget.project ?? _lastProject;
  }

  @override
  void initState() {
    super.initState();
    _keepGiven();
  }

  /// The main checkout of [_project], which the tabs are named by.
  String get _main => _book.list(_project)?.project ?? _project;

  @override
  TaskSend? get _send => widget.onSend;

  @override
  void Function(int epic)? get _add => switch (widget.onAdd) {
    final add? => (epic) {
      // The rows show the whole tracker again, as the block's «+» has them.
      _book.setTags(_project, const {});
      add(_main, epic);
    },
    null => null,
  };

  /// No card of the panel's to close: a plate's goes as the pointer
  /// leaves it for the dialog.
  @override
  VoidCallback? get _closeCard => null;

  @override
  ValueChanged<int>? get _openTask => null;

  @override
  ValueChanged<Uri>? get _onAddress => widget.onAddress;

  @override
  void Function(String project, int number)? get _openItem => widget.onOpenItem;

  @override
  (TrackerBook, String)? get _of => switch ((widget.book, widget.project)) {
    (final book?, final project?) => (book, project),
    _ => null,
  };

  /// The cards opened so far, each card's mark the count as it opened: a
  /// refusal is said under the card it came from, and no other.
  int _opened = 0;

  /// The mark of the card standing now; none between cards.
  int? _standing;

  /// Why the helper refused the last press, and the mark of the card it was
  /// pressed in, for that card to say: the plate is not built again for
  /// it.
  final _said = ValueNotifier<({int card, String refused})?>(null);

  /// A card opens: its mark.
  int _open() => _standing = ++_opened;

  /// The card marked [card] goes.
  void _gone(int card) {
    if (_standing == card) _standing = null;
  }

  /// Under the card standing, or, with none — the card went as the pointer
  /// left it for a dialog, the answer came after — as the project's problem,
  /// which the tracker's block says over its rows until a change goes
  /// through ([TrackerBook.noteRefusal]). A card opened later does not say
  /// an old refusal.
  @override
  void _sayRefused(String? refused) {
    _refused = refused;
    final card = _standing;
    _said.value = refused == null || card == null
        ? null
        : (card: card, refused: refused);
    if (refused != null && card == null) {
      if (_of case (final book, final project)) {
        book.noteRefusal(project, refused);
      }
    }
  }

  @override
  void didUpdateWidget(TrackerHeldCards old) {
    super.didUpdateWidget(old);
    _keepGiven();
    if (old.project != widget.project || !identical(old.book, widget.book)) {
      // The cards of another project are other cards, marked anew.
      _refused = null;
      _cardMenus.clear();
    }
  }

  @override
  void dispose() {
    _said.dispose();
    super.dispose();
  }

  @override
  TrackerCardParts? partsOf(String project, int number) {
    if (widget.book == null || widget.project == null) return null;
    final parts = _cardParts(project, number);
    if (parts == null) return null;
    return (
      card: (context) => _HeldCard(
        // Another task's card, or one of another session's folder, is
        // another card: an old refusal is not its to say.
        key: ValueKey((widget.project, number)),
        cards: this,
        card: parts.card(context),
      ),
      actions: parts.actions,
    );
  }

  @override
  List<Widget> pageButtons(BuildContext context, String project, int number) {
    if (!mounted || widget.book == null || widget.project == null) {
      return const [];
    }
    final list = _book.list(_project);
    // The book keeps one list for a project and all its worktrees.
    if (list == null || !identical(list, _book.list(project))) {
      return const [];
    }
    final item = list.items.where((item) => item.number == number).firstOrNull;
    if (item == null) return const [];
    final folder = item.folder;
    if (item.isRelease) {
      return _releaseCardButtons(context, folder);
    }
    if (item.isEpic) return _epicCardButtons(context, folder, card: false);
    return _cardButtons(context, folder, card: false);
  }

  /// Why the helper refused the last press in the card, in the line the rows
  /// say it in, on a card's ground of its own.
  Widget _refusal(BuildContext context, String refused) {
    final theme = Theme.of(context);
    return HoverCardSurface(
      children: [
        Text(
          refused,
          key: const ValueKey('tracker-held-refused'),
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.error,
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final cards = widget.book == null || widget.project == null ? null : this;
    return TrackerCardsScope(
      cards: cards,
      send: widget.onSend,
      child: Builder(builder: (context) => widget.builder(context, cards)),
    );
  }
}

/// The cards of [TrackerHeldCards] for all under it: the plate of
/// a task held, a task's tab and its page's title open the same card, «при
/// наведении на задачу во вкладке Задачи и на таб Задачи показывать
/// карточку задачи» (the owner's task 115, 2026-12-05).
final class TrackerCardsScope extends InheritedWidget {
  const TrackerCardsScope({
    super.key,
    required this.cards,
    this.send,
    required super.child,
  });

  final TrackerCardsOf? cards;

  /// «To the current session» the cards give now ([TrackerHeldCards.onSend]).
  /// The same [cards] hand a new one when the centre shows another console,
  /// and a task's page built before kept the old one's ▶ in its bar: the
  /// owner's words went to a console not shown (the review of task 157,
  /// finding 1). A new one tells those under it, as new cards do.
  final TaskSend? send;

  /// The cards over [context]; none without a book or a project, or with
  /// no [TrackerHeldCards] over it.
  static TrackerCardsOf? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<TrackerCardsScope>()?.cards;

  @override
  bool updateShouldNotify(TrackerCardsScope old) =>
      !identical(old.cards, cards) || !identical(old.send, send);
}

/// A card of [TrackerHeldCards] over a plate of the Conversation's, with why the
/// helper refused a press in it under it.
class _HeldCard extends StatefulWidget {
  const _HeldCard({super.key, required this.cards, required this.card});

  final _TrackerHeldCardsState cards;
  final Widget card;

  @override
  State<_HeldCard> createState() => _HeldCardState();
}

class _HeldCardState extends State<_HeldCard> {
  late final int _mark;

  @override
  void initState() {
    super.initState();
    _mark = widget.cards._open();
  }

  @override
  void dispose() {
    widget.cards._gone(_mark);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: widget.cards._said,
    builder: (context, said, card) => said == null || said.card != _mark
        ? card!
        : Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [card!, widget.cards._refusal(context, said.refused)],
          ),
    child: widget.card,
  );
}

/// The cards of a project's tasks, epics and releases, and every press in
/// them: what the rows hand the panel beside a row, and what the plates over
/// a session's Conversation open over the one of a task the session holds
/// ([TrackerHeldCards]) — «я рассчитывал, что это будет одна и та же
/// карточка» (the owner's task 74, 2026-12-04). A change the helper refuses
/// says why through [_sayRefused].
mixin _TrackerCardMaking<T extends StatefulWidget> on State<T> {
  /// The tracker the cards are of.
  TrackerBook get _book;

  /// The project's folder, or one of its worktrees.
  String get _project;

  /// Takes a task to the session the centre shows: «To the current session»
  /// of a task's ▶ ([TrackerRows.onSend]).
  TaskSend? get _send;

  /// Opens the tab of a new task in the epic of a number
  /// ([TrackerRows.onAdd]).
  void Function(int epic)? get _add;

  /// Closes the card before a dialog or a field its button opens
  /// ([TrackerRows.onCloseCard]).
  VoidCallback? get _closeCard;

  /// Opens the tab of a task by its number, a waiting task's card linking
  /// what it waits on (task 135); none, its numbers are no links.
  ValueChanged<int>? get _openTask;

  /// Opens a page of the web a field's value links ([TrackerRows.onAddress]).
  ValueChanged<Uri>? get _onAddress;

  /// Opens the tab of item [number] of [project], another project's among
  /// them ([TrackerRows.onOpenItem]).
  void Function(String project, int number)? get _openItem;

  /// Opens the tab of item [number] at its first open offer, where its
  /// decisions are: its offers pill pressed (task 167); or at [question],
  /// which its card's «Answer first» names (task 267).
  void _openOffers(int number, {int? question}) {
    final main = _book.list(_project)?.project ?? _project;
    _book.askOffers(
      trackerTabPath(main, TrackerNumber(number)),
      question: question,
    );
    final open = _openTask;
    if (open != null) {
      open(number);
    } else {
      _openItem?.call(main, number);
    }
  }

  /// The tracker and the project the cards are of now; none when there are
  /// none. A press that asks first makes its change only if they are still
  /// the same after the dialog ([_still]): the plates' cards follow the
  /// session the centre shows, which may change while it stands.
  (TrackerBook, String)? get _of;

  /// Whether the cards are still of [at], as they were before a dialog.
  bool _still((TrackerBook, String)? at) => mounted && at != null && _of == at;

  /// Says why the helper refused a change, or nothing once one goes
  /// through.
  void _sayRefused(String? refused) => setState(() => _refused = refused);

  /// The app's words, kept for a change made after a dialog: a session
  /// hears of the owner's change in them ([TrackerBook.change]).
  AppLocalizations? _words;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _words = AppLocalizations.of(context);
  }

  /// Why the last change was refused, until one goes through.
  String? _refused;

  /// The menus of the cards, ▶'s of a task, the Finder's of two folders and
  /// ⋯ of an epic or of a task outside one, one per kind and folder: while one is open its card stays
  /// ([RowCardActions.keepsOpen]). Asked of the controller, not kept by
  /// onOpen and onClose: a menu whose anchor goes as the book changes or the
  /// card turns to another row is closed without its onClose.
  final _cardMenus = <String, MenuController>{};

  /// The card of item [number] of [project] and the buttons its row hands
  /// it, as the rows open it beside the row; none for another project, or
  /// before the list is read. Of the list as it is now: the parts are asked
  /// each time the card is built.
  TrackerCardParts? _cardParts(String project, int number) {
    if (!mounted) return null;
    final list = _book.list(_project);
    // The book keeps one list for a project and all its worktrees.
    if (list == null || !identical(list, _book.list(project))) {
      return null;
    }
    final item = list.items.where((item) => item.number == number).firstOrNull;
    if (item == null) return null;
    final folder = item.folder;
    if (item.isRelease) {
      return (
        card: (context) => _releaseCard(folder),
        actions: _cardActions(
          folder,
          (context) => _releaseCardButtons(context, folder),
        ),
      );
    }
    if (item.isEpic) {
      return (
        card: (context) => _epicCard(folder),
        actions: _cardActions(
          folder,
          (context) => _epicCardButtons(context, folder),
        ),
      );
    }
    return (
      card: (context) => _card(folder),
      actions: _cardActions(folder, (context) => _cardButtons(context, folder)),
    );
  }

  /// The menu of [kind] in the card of the task or epic in [folder].
  MenuController _cardMenu(String kind, String folder) =>
      _cardMenus.putIfAbsent('$kind:$folder', MenuController.new);

  /// Whether a menu of the card of the task or epic in [folder] is open.
  bool _cardMenuOpen(String folder) => [
    'play',
    'more',
    'return',
    'release',
    'found-in',
    'epic',
  ].any((kind) => _cardMenus['$kind:$folder']?.isOpen ?? false);

  /// The task, or with [epic] the epic, in [folder] as the book has it now,
  /// if it is still there and the rows are.
  TrackerItem? _itemIn(String folder, {bool epic = false}) => !mounted
      ? null
      : _book
            .list(_project)
            ?.items
            .where(
              (item) =>
                  item.isEpic == epic &&
                  !item.isRelease &&
                  item.folder == folder,
            )
            .firstOrNull;

  /// The open release in [folder] as the book has it now, if it is still
  /// there and the rows are.
  TrackerItem? _releaseIn(String folder) => !mounted
      ? null
      : _book
            .list(_project)
            ?.releases()
            .where((release) => release.folder == folder)
            .firstOrNull;

  /// Makes [change]; a refusal stays over the rows until a change goes
  /// through. True when it went through. The session that holds the item
  /// hears of it in the app's words ([TrackerBook.change]).
  Future<bool> _change(TrackerChange change) async {
    // Comments on the task's changes not sent yet are asked about before
    // all, the card gone before the question (task 382).
    final of = _of;
    final comments = trackerSendCommentsFirst(
      context,
      book: _book,
      project: _project,
      change: change,
    );
    if (comments != null) {
      _closeCard?.call();
      if (!await comments || !_still(of)) return false;
    }
    if (!mounted) return false;
    // A close that open offers hold asks for their decisions first, the
    // card gone before the question, and goes once each is decided; one to
    // be fixed here keeps the task, said over the rows (task 167).
    if (_book.list(_project) case final list?
        when trackerOffersHolding(list, change).isNotEmpty) {
      _closeCard?.call();
      final at = _of;
      final book = _book;
      final project = _project;
      final openTask = _openTask;
      final openItem = _openItem;
      final decided = await trackerDecideOffersFirst(
        context,
        book: book,
        project: project,
        change: change,
        openMade: (task, other) => switch ((other, openTask)) {
          (null, final open?) => open(task),
          _ => openItem?.call(
            other ?? book.list(project)?.project ?? project,
            task,
          ),
        },
      );
      if (!_still(at)) return false;
      switch (decided) {
        case TrackerOffersFirst.close:
          break;
        case TrackerOffersFirst.fixing:
          _sayRefused(_words?.trackerOffersFixStays);
          return false;
        case TrackerOffersFirst.left:
          return false;
      }
    }
    try {
      await _book.change(_project, change, words: _words);
    } on Object catch (error) {
      if (mounted) _sayRefused(trackerRefusalSaid(_words, error));
      return false;
    }
    if (mounted && _refused != null) _sayRefused(null);
    return true;
  }

  /// Makes [changes] one after another, as one press; the first refused
  /// stops the rest, and says why over the rows ([_change]).
  Future<void> _changeAll(List<TrackerChange> changes) async {
    for (final change in changes) {
      if (!await _change(change)) return;
    }
  }

  /// The card of the release in [folder], as the book has it as the card is
  /// built ([_bookChanged]): the archive's rows read since redraw it, and its
  /// composition is known once they are read whole
  /// ([trackerReleaseComposition]). With releases off, or a folder the
  /// helper does not write to, it offers no press.
  Widget _releaseCard(String folder, {Color? tint, Color? ground}) {
    final list = _book.list(_project);
    final release = _releaseIn(folder);
    if (list == null || release == null) return const SizedBox.shrink();
    final lead = _holderOf(release);
    final writes =
        (list.workflow?.releasesOn ?? false) &&
        !release.duplicate &&
        !release.headerBroken;
    return TrackerReleaseCard(
      tint: tint,
      ground: ground,
      release: release,
      count: list.releaseCount(release.number),
      leadName: lead?.name,
      leadVendor: lead?.vendor,
      leadRow: lead?.rowId,
      leadOpen: lead?.open,
      workflow: list.workflow,
      composition: trackerReleaseComposition(
        list,
        release.number,
        _book.archive(_project),
      ),
      unfinished: trackerReleaseUnfinished(list, release.number),
      // The press carries the stage, the wait and the composition of the
      // release the card is drawn from ([trackerStageActions]).
      onChange: writes ? (change) => unawaited(_change(change)) : null,
      onMoves: writes ? (changes) => unawaited(_changeAll(changes)) : null,
      returnMenu: _cardMenu('return', folder),
    );
  }

  /// The buttons of the card of the release in [folder], as an epic's: ▶,
  /// for one the helper writes to; open; delete, asked first, for an open
  /// one with no task, live or archived — one made by mistake (the final
  /// review of releases, finding 1). Whether it has none is known once the
  /// archive is read whole ([trackerReleaseComposition]): no delete before;
  /// the helper refuses one with tasks too, leaving none naming a release
  /// gone. No Finder, as on an epic's card ([_epicCardButtons]). None with
  /// releases off: the helper refuses every change of a release then.
  List<Widget> _releaseCardButtons(BuildContext context, String folder) {
    final list = _book.list(_project);
    final release = _releaseIn(folder);
    if (list == null || release == null) return const [];
    if (!(list.workflow?.releasesOn ?? false)) return const [];
    final words = AppLocalizations.of(context)!;
    final writable = !release.duplicate && !release.headerBroken;
    final empty =
        trackerReleaseComposition(
          list,
          release.number,
          _book.archive(_project),
        )?.isEmpty ??
        false;
    return [
      if (writable) ?_play(context, words, list, release),
      if (writable && release.closed == null && empty)
        _deleteButton(
          context,
          list,
          release,
          'tracker-card-release-remove',
          words.trackerReleaseDelete,
        ),
    ];
  }

  /// The ⋯ of [epic]'s card, with what is wanted seldom (the owner,
  /// 2026-11-30): its mode, for an open epic; «Release the session» while a
  /// session leads it; «End the session» where the window can. Its menu keeps
  /// the card open while it is. None for a number two folders carry or a
  /// header that cannot be read: the helper writes to neither. None when it
  /// would hold nothing.
  Widget? _epicMore(
    BuildContext context,
    AppLocalizations words,
    TrackerList list,
    TrackerItem epic, {
    bool mode = true,
  }) {
    if (epic.duplicate || epic.headerBroken) return null;
    final theme = Theme.of(context);
    final item = panelMenuItemStyle(theme);
    final items = <Widget>[
      // Its page sets the mode in its «Mode ▾» (task 115).
      if (mode && epic.closed == null)
        MenuItemButton(
          key: ValueKey('tracker-epic-mode-item-${epic.number}'),
          style: item,
          onPressed: () => unawaited(
            _change(
              TrackerSetMode(
                number: epic.number,
                mode: epic.mode == TrackerMode.auto
                    ? TrackerMode.interactive
                    : TrackerMode.auto,
              ),
            ),
          ),
          child: Text(
            epic.mode == TrackerMode.auto
                ? words.trackerWorkWithMe
                : words.trackerWorkOnItsOwn,
          ),
        ),
      if (epic.session != null)
        MenuItemButton(
          key: ValueKey('tracker-epic-release-${epic.number}'),
          style: item,
          onPressed: () => unawaited(_change(TrackerLetGo(epic: epic.number))),
          child: Text(words.trackerReleaseSession),
        ),
      if (_book.canEnd(list.project, epic.number))
        MenuItemButton(
          key: ValueKey('tracker-epic-end-${epic.number}'),
          style: item,
          onPressed: () => _book.endSession(list.project, epic.number),
          child: Text(
            _book.wrappingUp(list.project, epic.number)
                ? words.trackerEndSessionNow
                : words.trackerEndSession,
          ),
        ),
    ];
    if (items.isEmpty) return null;
    return MenuAnchor(
      // Its own per epic: the card turned to another keeps no menu of this.
      key: ValueKey('tracker-card-more-menu-${epic.folder}'),
      controller: _cardMenu('more', epic.folder),
      style: panelMenuStyle(theme),
      menuChildren: items,
      builder: (context, menu, _) => RowAction.sign(
        sign: AgentMark(
          AgentSign.more,
          key: ValueKey('tracker-epic-more-${epic.folder}'),
          color: theme.colorScheme.onSurfaceVariant,
        ),
        tooltip: words.trackerMore,
        act: null,
        onPressed: () => menu.isOpen ? menu.close() : menu.open(),
      ),
    );
  }

  /// The ▶ of [epic]'s card, or of a release's: the console of its live lead
  /// in the window, grey for a lead live elsewhere, otherwise a new session
  /// to lead it, the mode the owner chooses written first; its dialog asks
  /// with the card gone. A release's lead is asked to lead the release
  /// ([AppLocalizations.trackerLeadReleasePrompt]) by its name. None without
  /// the window's sessions.
  Widget? _play(
    BuildContext context,
    AppLocalizations words,
    TrackerList list,
    TrackerItem epic,
  ) {
    final sessions = _book.sessions;
    if (sessions == null) return null;
    final release = epic.isRelease;
    return _playSign(
      context,
      key: ValueKey(
        release
            ? 'tracker-release-play-${epic.folder}'
            : 'tracker-epic-play-${epic.folder}',
      ),
      sessions: sessions,
      holder: epic.session,
      process: epic.sessionProcess,
      open: release ? words.trackerOpenReleaseLead : words.trackerOpenLead,
      outside: release
          ? words.trackerReleaseLeadOutside
          : words.trackerLeadOutside,
      start: release ? words.trackerStartRelease : words.trackerStartEpic,
      starting: _book.starting(list.project, epic.number)
          ? words.trackerSessionStarting(release ? 'release' : 'epic')
          : null,
      onPressed: () => _pressPlay(
        sessions,
        epic.session,
        process: epic.sessionProcess,
        item: epic.number,
        otherwise: () {
          // The session launched before has not taken it yet.
          if (_book.starting(list.project, epic.number)) return;
          act(
            Act(OwnerAction.itemSession, item: epic.number, what: ActOf.toNew),
          );
          _closeCard?.call();
          sessions.start(
            _startFor(
              list,
              epic,
              release
                  ? words.trackerLeadReleasePrompt
                  : words.trackerLeadEpicPrompt,
              title: release ? trackerReleaseName(words, epic) : null,
            ),
          );
        },
      ),
    );
  }

  /// The ▶ of [item]'s card, a task outside an epic: the console of the live
  /// session that holds it in the window, grey for one live elsewhere,
  /// otherwise the menu of «To the current session» and «To a new
  /// session…», which keeps the card open while it is open; with no
  /// session shown to take it ([_send] null), «To a new session…» at once,
  /// no menu (task 157). None without the window's sessions.
  Widget? _cardPlay(
    BuildContext context,
    AppLocalizations words,
    TrackerList list,
    TrackerItem item,
  ) {
    final sessions = _book.sessions;
    if (sessions == null) return null;
    final key = ValueKey('tracker-play-${item.number}');
    final theme = Theme.of(context);
    final style = panelMenuItemStyle(theme);
    final send = _send;
    final starting = _book.starting(list.project, item.number);
    // A deferred task goes back into the plan first, whichever session
    // takes it (task 157).
    final deferred = item.status == TrackerStatus.deferred;
    final start = deferred
        ? words.trackerStartDeferredTask
        : words.trackerStartTask;
    // No session of the project shown beside it — a task's own tab, the
    // console of another project's session: «To the current session»
    // would be grey always, and ▶ opens the new session's dialog at once
    // (task 157, requirement 2).
    if (send == null) {
      return _playSign(
        context,
        key: key,
        sessions: sessions,
        holder: item.session,
        process: item.sessionProcess,
        open: words.trackerOpenHolder,
        outside: words.trackerHolderOutside,
        start: start,
        starting: starting ? words.trackerSessionStarting('task') : null,
        onPressed: () => _pressPlay(
          sessions,
          item.session,
          process: item.sessionProcess,
          item: item.number,
          otherwise: () {
            // The session launched before has not taken it yet.
            if (_book.starting(list.project, item.number)) return;
            act(
              Act(
                OwnerAction.itemSession,
                item: item.number,
                what: ActOf.toNew,
              ),
            );
            _closeCard?.call();
            sessions.start(_startFor(list, item, words.trackerDoTaskPrompt));
          },
        ),
      );
    }
    return MenuAnchor(
      // Its own per task: the card turned to another keeps no menu of this.
      key: ValueKey('tracker-card-play-menu-${item.folder}'),
      controller: _cardMenu('play', item.folder),
      style: panelMenuStyle(theme),
      menuChildren: [
        Tooltip(
          message: (keysAreLinux
              ? words.trackerToCurrentSessionHintLinux
              : words.trackerToCurrentSessionHint),
          child: MenuItemButton(
            key: ValueKey('tracker-play-current-${item.number}'),
            style: style,
            onPressed: acted(
              Act(
                OwnerAction.itemSession,
                item: item.number,
                what: ActOf.toCurrent,
              ),
              () async {
                // ⌘ puts it into the prompt to finish.
                final now = !primaryHeld();
                final typed = words.trackerDoTaskPrompt(
                  item.number,
                  item.title,
                );
                if (deferred && !await _backInPlan(item)) return;
                if (!send(now ? typed : '$typed\n', send: now)) {
                  unawaited(SystemSound.play(SystemSoundType.alert));
                }
              },
            ),
            child: Text(words.trackerToCurrentSession),
          ),
        ),
        _startingHint(
          starting ? words.trackerSessionStarting('task') : null,
          MenuItemButton(
            key: ValueKey('tracker-play-new-${item.number}'),
            style: style,
            // The session launched before has not taken it yet.
            onPressed: acted(
              Act(
                OwnerAction.itemSession,
                item: item.number,
                what: ActOf.toNew,
              ),
              starting
                  ? null
                  : () {
                      // The new session's dialog asks first: the card goes
                      // before it.
                      _closeCard?.call();
                      sessions.start(
                        _startFor(list, item, words.trackerDoTaskPrompt),
                      );
                    },
            ),
            child: Text(words.trackerToNewSession),
          ),
        ),
      ],
      builder: (context, menu, _) => _playSign(
        context,
        key: key,
        sessions: sessions,
        holder: item.session,
        process: item.sessionProcess,
        open: words.trackerOpenHolder,
        outside: words.trackerHolderOutside,
        start: start,
        onPressed: () => _pressPlay(
          sessions,
          item.session,
          process: item.sessionProcess,
          item: item.number,
          otherwise: () => menu.isOpen ? menu.close() : menu.open(),
        ),
      ),
    );
  }

  /// How a ▶ looks for an item [holder] holds, running in [process] when
  /// known, as the window's sessions are at the build: the open console of
  /// a live holder in the window, or the grey row of one asleep, which a
  /// press brings back (task 277), grey with [outside] for one live
  /// elsewhere, all with [trackerHolderSign] in place of ▶; grey with
  /// [starting] while a session launched for it has not taken it,
  /// otherwise [start].
  Widget _playSign(
    BuildContext context, {
    required Key key,
    required TrackerSessions sessions,
    required String? holder,
    required TrackerProcess? process,
    required String Function(String name) open,
    required String Function(String name) outside,
    required String start,
    required VoidCallback onPressed,
    String? starting,
  }) {
    final theme = Theme.of(context);
    final live = holder != null && sessions.liveOf(holder, process)
        ? holder
        : null;
    final name = live == null ? null : sessions.name(live) ?? live;
    final away =
        live != null &&
        !sessions.asleep(live, process) &&
        sessions.consoleOf(live, process) == null;
    final waits = name == null && starting != null;
    final grey = away || waits;
    final tooltip = switch (name) {
      null => starting ?? start,
      _ when away => outside(name),
      _ => open(name),
    };
    // A button of the card's column, as the worktrees' are. Held by a live
    // session it opens that session and starts nothing: not ▶ then, «она
    // делает не то, что ожидаешь от значка» (the owner's task 157).
    return RowAction.sign(
      sign: AgentMark(
        live == null ? AgentSign.play : trackerHolderSign,
        key: key,
        // Task 265: under a plate's theme ([trackerCardTheme]) the plate's
        // quiet colour, let through.
        color: grey ? theme.disabledColor : theme.colorScheme.onSurfaceVariant,
      ),
      tooltip: tooltip,
      act: null,
      onPressed: onPressed,
    );
  }

  /// [child] with [hint] over it, when there is one.
  static Widget _startingHint(String? hint, Widget child) =>
      hint == null ? child : Tooltip(message: hint, child: child);

  /// A press on a ▶ of an item [holder] holds, running in [process] when
  /// known, the sessions asked anew: the rows do not hear of the agents'
  /// rows, and a lead come since the build is opened, not given a second.
  /// The console of a live holder in the window is shown, not another
  /// process's row of the same conversation (task 179); one asleep is its
  /// grey row pressed, which brings it back and shows it (task 277); one
  /// live elsewhere has nothing the window can show; with none live,
  /// [otherwise].
  static void _pressPlay(
    TrackerSessions sessions,
    String? holder, {
    required TrackerProcess? process,
    required int item,
    required VoidCallback otherwise,
  }) {
    if (holder != null && sessions.liveOf(holder, process)) {
      act(Act(OwnerAction.itemSession, item: item, what: ActOf.open));
      if (sessions.asleep(holder, process)) {
        if (sessions.rowIdOf(holder, process) case final row?) {
          sessions.open(row);
        }
        return;
      }
      sessions.consoleOf(holder, process)?.open();
      return;
    }
    otherwise();
  }

  /// [item], a deferred task, back in the plan before a session is given
  /// it: no session takes a deferred task, and the owner's ▶ means it now
  /// («▶ у отложенной пусть возвращает её в план и запускает», task 157).
  Future<bool> _backInPlan(TrackerItem item) => _change(
    TrackerSetStatus(number: item.number, status: TrackerStatus.open),
  );

  /// A new session for [item] in the project of [list], with the prompt
  /// [prompt] makes of its number and title: the dialog offers the mode
  /// that holds for [item], its epic's for a task in an epic's folder, and
  /// the one the owner chooses is written where it holds before the
  /// session starts; once it is
  /// launched [item]'s ▶ starts no second until it takes it
  /// ([TrackerBook.starting]). [title] names it in the prompt and the
  /// dialog, its own title when none.
  NewSessionForTracker _startFor(
    TrackerList list,
    TrackerItem item,
    String Function(int number, String title) prompt, {
    String? title,
  }) {
    // The mode that holds for [item]: a task of an epic works in the
    // epic's, so the dialog says the epic's and writes the epic's.
    final rules = item.isEpic ? item : trackerEpicOf(list, item) ?? item;
    final named = title ?? item.title;
    return NewSessionForTracker(
      folder: list.project,
      name: item.sessionName ?? trackerSessionName(list.project, item.number),
      prompt: prompt(item.number, named),
      title: named,
      mode: rules.mode,
      kind: TrackerWorkflowRef.kindOf(item),
      onChosen: (mode) =>
          _change(TrackerSetMode(number: rules.number, mode: mode)),
      beforeLaunch: item.status == TrackerStatus.deferred
          ? () => _backInPlan(item)
          : null,
      onLaunched: () => _book.noteStarting(list.project, item.number),
    );
  }

  /// Deletes [item], a task, an epic or an empty release, asked first; an
  /// epic with tasks, live or archived, asks whether they go with it. A
  /// release is asked of by its name ([trackerReleaseName]). The tracker's
  /// own git keeps what goes, unless git does not let the tracker keep a
  /// history.
  Future<void> _delete(TrackerList list, TrackerItem item) async {
    final words = AppLocalizations.of(context)!;
    // The archived ones by the list's counts, which come with every list:
    // the rows of the archive may be unread, half read or refused.
    final archived = switch (list.archivedCounts[item.number]) {
      (:final done, :final dropped) => done + dropped,
      null => 0,
    };
    final hasTasks =
        item.isEpic && (list.tasksOf(item.number).isNotEmpty || archived > 0);
    final kept = list.git == TrackerGitState.ok ? 'yes' : 'no';
    final at = _of;
    // Null is no delete; else whether the epic's tasks go with it.
    final withTasks = await showAppDialog<bool>(
      dialog: ActOf.itemDelete,
      context: context,
      builder: (context) => AppDialog(
        title: words.trackerDeleteTitle(
          item.isEpic
              ? 'epic'
              : item.isRelease
              ? 'release'
              : 'task',
          item.number,
          item.isRelease ? trackerReleaseName(words, item) : item.title,
        ),
        actions: [
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.of(context).pop(),
            child: Text(words.stopCancel),
          ),
          if (!hasTasks)
            FilledButton(
              key: const Key('tracker-remove-confirm'),
              onPressed: () => Navigator.of(context).pop(false),
              child: Text(words.trackerDeleteConfirm),
            )
          else ...[
            TextButton(
              key: const Key('tracker-remove-epic-all'),
              onPressed: () => Navigator.of(context).pop(true),
              child: Text(words.trackerDeleteEpicAll),
            ),
            FilledButton(
              key: const Key('tracker-remove-epic-only'),
              onPressed: () => Navigator.of(context).pop(false),
              child: Text(words.trackerDeleteEpicOnly),
            ),
          ],
        ],
        children: [
          Text(
            hasTasks
                ? words.trackerDeleteEpicBody(kept)
                : words.trackerDeleteBody(kept),
          ),
        ],
      ),
    );
    if (withTasks == null || !_still(at)) return;
    await _change(TrackerRemove(ref: item.ref, withTasks: withTasks));
  }

  /// Who holds [item]: its program, the name the window's sessions give it,
  /// the id of its row on the panel and the press of its name. The name is a
  /// link while the session is live and has a row, as a card's name of a
  /// session (`sessionNameSpan`): the owner's word of 2026-11-30, «сделай имя
  /// держателя в задаче ссылкой на сессию, как в карточках». None when nobody
  /// holds it.
  ({AgentVendor vendor, String name, String? rowId, VoidCallback? open})?
  _holderOf(TrackerItem item) {
    final holder = item.session;
    final parts = holder == null ? null : trackerHolderOf(holder);
    if (holder == null || parts == null) return null;
    final sessions = _book.sessions;
    // The row of the holder's process, as its ▶ opens (the fifth review of
    // task 179): another row of the conversation is another process.
    final process = item.sessionProcess;
    final rowId = sessions?.rowIdOf(holder, process);
    return (
      vendor: parts.vendor == 'codex' ? AgentVendor.codex : AgentVendor.claude,
      name: sessions?.name(holder) ?? parts.id,
      rowId: rowId,
      open:
          sessions != null && rowId != null && sessions.liveOf(holder, process)
          ? acted(
              Act(OwnerAction.sessionOpen, row: rowId),
              () => sessions.open(rowId),
            )
          : null,
    );
  }

  /// Whether the session holding [item] lives, as the window's sessions
  /// judge it; so taken while the window has none to ask.
  bool _heardLive(TrackerItem item) => trackerHeardLive(item, _book.sessions);

  /// The [buttons] the row or the heading of [folder] hands its card, read
  /// as the card builds; the card stays open while a menu of one is open.
  RowCardActions _cardActions(
    String folder,
    List<Widget> Function(BuildContext) buttons,
  ) => RowCardActions(buttons, keepsOpen: () => _cardMenuOpen(folder));

  /// The card of the epic in [folder], as the book has it as the card is
  /// built ([_bookChanged]). A closed epic says no lead, as its heading.
  Widget _epicCard(String folder, {Color? tint, Color? ground}) {
    final list = _book.list(_project);
    final epic = _itemIn(folder, epic: true);
    if (list == null || epic == null) return const SizedBox.shrink();
    final lead = epic.closed == null ? _holderOf(epic) : null;
    final writes = !epic.duplicate && !epic.headerBroken;
    return TrackerEpicCard(
      onAddress: _onAddress,
      tint: tint,
      ground: ground,
      onOffers: writes
          ? () {
              _closeCard?.call();
              _openOffers(epic.number);
            }
          : null,
      onQuestion: writes
          ? (question) {
              _closeCard?.call();
              _openOffers(epic.number, question: question);
            }
          : null,
      epic: epic,
      tasks: trackerTasksIn(list, epic),
      count: list.epicCount(epic.number),
      leadName: lead?.name,
      leadVendor: lead?.vendor,
      leadRow: lead?.rowId,
      leadOpen: lead?.open,
      workflow: list.workflow,
      // The press carries the stage and the wait of the epic the card is
      // drawn from ([trackerStageActions]).
      onChange: writes ? (change) => unawaited(_change(change)) : null,
      returnMenu: _cardMenu('return', folder),
    );
  }

  /// The buttons of the card of the epic in [folder], as column Б of the
  /// fourth mock has them (2026-11-30): ▶, for an open epic the helper writes
  /// to; «+», for an open one but of two folders, which opens the tab of a
  /// new task in it ([TrackerRows.onAdd]); open; close or open and delete,
  /// unless two folders carry the number or the header does not read; ⋯ with
  /// what is wanted seldom ([_epicMore]). One that asks first or opens a tab
  /// closes the card before it does. The close is grey while a task of the
  /// epic is neither done, dropped nor on review, and says how many are.
  /// Finder and rename went, as from a task's card ([_cardButtons]): «убери
  /// эти кнопки и у эпика» (the owner, task 51 of the tracker, 2026-12-02).
  /// Not in a [card], on the item's page, there is no ⋯: the page has its
  /// «Mode ▾» (task 115).
  List<Widget> _epicCardButtons(
    BuildContext context,
    String folder, {
    bool card = true,
  }) {
    final list = _book.list(_project);
    final epic = _itemIn(folder, epic: true);
    if (list == null || epic == null) return const [];
    final words = AppLocalizations.of(context)!;
    final inCard = Theme.of(context).colorScheme.onSurfaceVariant;
    final isOpen = epic.closed == null;
    final writable = !epic.duplicate && !epic.headerBroken;
    // Tasks on review close with the epic: the helper closes them (the
    // owner's word of 2026-11-23).
    final going = trackerTasksIn(list, epic)
        .where(
          (task) =>
              !trackerIsClosed(task) &&
              task.status != TrackerStatus.review &&
              task.status != TrackerStatus.deferred &&
              task.status != TrackerStatus.waiting,
        )
        .length;
    // A waiting one too, said as waiting: nobody works on it (the codex
    // review of task 135, finding M7).
    final waiting = trackerTasksIn(
      list,
      epic,
    ).where((task) => task.status == TrackerStatus.waiting).length;
    // A deferred task keeps its epic open too, as the helper has it (task
    // 76); the tick says so once no task is under way.
    final deferred = trackerTasksIn(
      list,
      epic,
    ).where((task) => task.status == TrackerStatus.deferred).length;
    final add = _add;
    return [
      if (isOpen && writable) ?_play(context, words, list, epic),
      if (isOpen && !epic.duplicate && add != null)
        RowAction.sign(
          sign: AgentMark(
            AgentSign.plus,
            key: ValueKey('tracker-epic-add-${epic.folder}'),
            color: inCard,
          ),
          tooltip: words.trackerAddToEpic,
          act: Act(OwnerAction.itemNew, what: ActOf.task, item: epic.number),
          onPressed: () {
            _closeCard?.call();
            add(epic.number);
          },
        ),
      if (writable)
        RowAction.sign(
          key: ValueKey('tracker-card-epic-tick-${epic.folder}'),
          sign: AgentMark(AgentSign.tick, color: inCard),
          tooltip: !isOpen
              ? words.trackerOpenEpic
              : going > 0
              ? words.trackerEpicCantClose(going)
              : waiting > 0
              ? words.trackerEpicCantCloseWaiting(waiting)
              : deferred > 0
              ? words.trackerEpicCantCloseDeferred(deferred)
              : words.trackerCloseEpic,
          // Closed, it goes into the archive, and its card with it
          // ([_closeCardOfHidden]).
          act: null,
          onPressed: isOpen && going + waiting + deferred > 0
              ? null
              : () => unawaited(
                  isOpen
                      ? _closeEpic(list, epic)
                      : _change(
                          TrackerSetStatus(
                            number: epic.number,
                            status: TrackerStatus.open,
                          ),
                        ),
                ),
        ),
      if (writable)
        _deleteButton(
          context,
          list,
          epic,
          'tracker-card-epic-remove',
          words.trackerDeleteEpic,
        ),
      ?_epicMore(context, words, list, epic, mode: card),
    ];
  }

  /// [pill] of a waiting [item], a press on it opening the first task it
  /// waits on rather than the item (task 135): «ЖДЁТ #10» links #10 in the
  /// list as in the card and the tab. Any other's as it is.
  Widget _waitsOpen(TrackerItem item, Widget pill) {
    if (item.status != TrackerStatus.waiting ||
        item.waits.isEmpty ||
        _openTask == null) {
      return pill;
    }
    return PlainPress(
      key: ValueKey('tracker-pill-open-${item.number}'),
      act: null,
      onPressed: () => _openTask?.call(item.waits.first),
      child: pill,
    );
  }

  /// The card of the task in [folder], as the book has it as the card is
  /// built: the card stays open for a while, and a session changes the task
  /// under it ([_bookChanged]).
  Widget _card(String folder, {Color? tint, Color? ground}) {
    final item = _itemIn(folder);
    if (item == null) return const SizedBox.shrink();
    final holder = _holderOf(item);
    final writes = !item.duplicate && !item.headerBroken;
    final list = _book.list(_project);
    return TrackerTaskCard(
      onAddress: _onAddress,
      tint: tint,
      ground: ground,
      item: item,
      holderName: holder?.name,
      holderVendor: holder?.vendor,
      holderRow: holder?.rowId,
      holderOpen: holder?.open,
      heardLive: _heardLive(item),
      onStatus: writes ? (status) => unawaited(_setStatus(item, status)) : null,
      // The tags the rows of its block show, as the panel draws them
      // ([_narrowed]).
      shownTags: _book.tags(_project, shelf: _shelfOf(item)),
      onTag: (tag) => _showTag(tag, _shelfOf(item)),
      workflow: list?.workflow,
      // The press carries the stage and the wait of the task the card is
      // drawn from ([trackerStageActions]).
      onChange: writes ? (change) => unawaited(_change(change)) : null,
      returnMenu: _cardMenu('return', folder),
      releases: list == null
          ? null
          : TrackerTaskReleases.of(list, _book.archive(_project)),
      onNewRelease: writes ? () => unawaited(_newRelease(item)) : null,
      releaseMenu: _cardMenu('release', folder),
      foundInMenu: _cardMenu('found-in', folder),
      epics: list == null ? null : trackerOpenEpics(list),
      epicMenu: _cardMenu('epic', folder),
      onOpenTask: switch (_openTask) {
        final open? => (number) {
          _closeCard?.call();
          open(number);
        },
        null => null,
      },
      // A number two folders hold, or a broken header, takes no decision:
      // nothing to go to (codex review of task 167, round 3, P3-1).
      onOffers: writes
          ? () {
              _closeCard?.call();
              _openOffers(item.number);
            }
          : null,
      onQuestion: writes
          ? (question) {
              _closeCard?.call();
              _openOffers(item.number, question: question);
            }
          : null,
    );
  }

  /// «New release…» of [item]'s card: closes the card, asks the release's
  /// name, makes it and moves the task into it; a refusal stays over the
  /// rows ([_change]), and a refused release moves nothing.
  Future<void> _newRelease(TrackerItem item) async {
    _closeCard?.call();
    final at = _of;
    final title = await trackerAskReleaseName(context);
    if (title == null || !_still(at)) return;
    try {
      final list = _book.list(_project);
      await _book.moveToNewRelease(
        _project,
        item.number,
        title,
        words: _words,
        beside:
            list != null &&
            trackerNewReleaseAdds(
              item,
              TrackerTaskReleases.of(list, _book.archive(_project)),
            ),
      );
    } on Object catch (error) {
      if (mounted) {
        _sayRefused(trackerRefusalSaid(_words, error));
      }
      return;
    }
    if (mounted && _refused != null) _sayRefused(null);
  }

  /// The buttons of the card of the task in [folder]: ▶, only for an open
  /// task outside an epic the helper writes to; open; delete, unless two
  /// folders carry the number or the header does not read; ⋯ with its mode,
  /// for the same tasks as ▶ but whether or not the window starts sessions
  /// ([_taskMore]). One that asks first closes the
  /// card before it asks. No Finder and no rename: «убрать "Показать в
  /// Finder" и "Переименовать папку"» (the owner, task 51 of the tracker,
  /// 2026-12-01); the folder is renamed in the task's tab. Not in a [card],
  /// on the task's page, there is no ⋯ (task 115).
  List<Widget> _cardButtons(
    BuildContext context,
    String folder, {
    bool card = true,
  }) {
    final list = _book.list(_project);
    final item = _itemIn(folder);
    if (list == null || item == null) return const [];
    final words = AppLocalizations.of(context)!;
    // A task of an epic has none: its lead hands it out. A waiting one has
    // none either: no session takes it until its wait ends (the codex
    // review of task 135, finding M2).
    final play =
        item.epic == null && _open(item) && item.status != TrackerStatus.waiting
        ? _cardPlay(context, words, list, item)
        : null;
    return [
      ?play,
      if (!item.duplicate && !item.headerBroken)
        _deleteButton(
          context,
          list,
          item,
          'tracker-card-remove',
          words.trackerDeleteTask,
        ),
      // A task of an epic works in the epic's mode, changed on the epic.
      // Its page sets the mode in its «Mode ▾» and has no ⋯ (task 115).
      if (card && item.epic == null && _open(item))
        _taskMore(context, words, item),
    ];
  }

  /// The ⋯ of [item]'s card, a task outside an epic, as an epic's
  /// ([_epicMore]): its mode, which before only the dialog of ▶ set (task 78
  /// of the tracker). Its menu keeps the card open while it is open.
  Widget _taskMore(
    BuildContext context,
    AppLocalizations words,
    TrackerItem item,
  ) {
    final theme = Theme.of(context);
    final auto = item.mode == TrackerMode.auto;
    return MenuAnchor(
      // Its own per task: the card turned to another keeps no menu of this.
      key: ValueKey('tracker-card-more-menu-${item.folder}'),
      controller: _cardMenu('more', item.folder),
      style: panelMenuStyle(theme),
      menuChildren: [
        MenuItemButton(
          key: ValueKey('tracker-task-mode-item-${item.number}'),
          style: panelMenuItemStyle(theme),
          onPressed: () => unawaited(
            _change(
              TrackerSetMode(
                number: item.number,
                mode: auto ? TrackerMode.interactive : TrackerMode.auto,
              ),
            ),
          ),
          child: Text(
            auto ? words.trackerWorkWithMe : words.trackerWorkOnItsOwn,
          ),
        ),
      ],
      builder: (context, menu, _) => RowAction.sign(
        sign: AgentMark(
          AgentSign.more,
          key: ValueKey('tracker-task-more-${item.number}'),
          color: theme.colorScheme.onSurfaceVariant,
        ),
        tooltip: words.trackerMore,
        act: null,
        onPressed: () => menu.isOpen ? menu.close() : menu.open(),
      ),
    );
  }

  /// The key of [item]'s card button named [key]: by the folder for an
  /// epic or a release, by the number for a task.
  ValueKey<String> _cardKey(TrackerItem item, String key) => ValueKey(
    '$key-${item.isEpic || item.isRelease ? item.folder : item.number}',
  );

  /// The button of [item]'s card that deletes it, said by [tip]: it closes
  /// the card before it asks.
  Widget _deleteButton(
    BuildContext context,
    TrackerList list,
    TrackerItem item,
    String key,
    String tip,
  ) => RowAction.sign(
    key: _cardKey(item, key),
    sign: AgentMark(
      AgentSign.bin,
      color: Theme.of(context).colorScheme.onSurfaceVariant,
    ),
    tooltip: tip,
    act: null,
    onPressed: () {
      _closeCard?.call();
      unawaited(_delete(list, item));
    },
  );

  /// Sets [item]'s [status] from its card. Closing one a session works on
  /// asks first, the card gone before the question. One that waits to be
  /// shown closes at once: the owner closes it once they have seen it, the
  /// owner's word in task 37 of the tracker (2026-11-30).
  Future<void> _setStatus(TrackerItem item, TrackerStatus status) async {
    // «Waits on…» asks for the tasks first, the refusal under its field
    // (task 135).
    if (status == TrackerStatus.waiting) {
      _closeCard?.call();
      final book = _book;
      final project = _project;
      final words = _words;
      return trackerAskWaits(context, item, (waits) async {
        try {
          await book.change(
            project,
            TrackerSetWaits(number: item.number, waits: waits),
            words: words,
          );
        } on Object catch (error) {
          return trackerRefusalSaid(words, error);
        }
        return null;
      });
    }
    final closes =
        status == TrackerStatus.done || status == TrackerStatus.dropped;
    final at = _of;
    final workflow = _book.list(_project)?.workflow;
    final underWay = closes && item.status == TrackerStatus.working;
    final lapsing = item.askedQuestions.length;
    // Done off the last stage of the workflow is asked of first, in one
    // question with a session at work on it; a dropped task is off it by
    // nature.
    if (status == TrackerStatus.done && trackerClosesOffLast(item, workflow)) {
      _closeCard?.call();
      final stage = trackerStageName(item, workflow) ?? '';
      final asked = await trackerCloseAtStage(
        context,
        item,
        stage,
        underWay: underWay,
        lapsing: lapsing,
      );
      if (!asked || !_still(at)) return;
    } else if (underWay) {
      _closeCard?.call();
      if (!await trackerCloseUnderWay(context, item, lapsing: lapsing)) return;
      if (!_still(at)) return;
    }
    await _change(TrackerSetStatus(number: item.number, status: status));
  }

  /// Closes [epic] of [list]. Its tasks on review close with it; when some
  /// of them stand off their last stage, the owner is asked first with
  /// them named. The press always says every task on review the window
  /// saw, none too ([TrackerSetStatus.seen]): the helper refuses it once
  /// another has come to review since, so that one reaching a gate after
  /// the list was drawn is not closed without the question. A helper that
  /// says no workflow is from before `seen` and refuses a key it does not
  /// know: it is sent none.
  Future<void> _closeEpic(TrackerList list, TrackerItem epic) async {
    final workflow = list.workflow;
    final onReview = [
      for (final task in trackerTasksIn(list, epic))
        if (task.status == TrackerStatus.review) task,
    ]..sort(trackerByOrder);
    final offLast = [
      for (final task in onReview)
        if (trackerClosesOffLast(task, workflow)) task,
    ];
    final seen = workflow == null
        ? null
        : ([for (final task in onReview) task.number]..sort());
    final change = TrackerSetStatus(
      number: epic.number,
      status: TrackerStatus.done,
      seen: seen,
    );
    if (offLast.isNotEmpty) {
      _closeCard?.call();
      final at = _of;
      final closes = await trackerCloseEpicOffLast(
        context,
        offLast,
        (task) => trackerStageName(task, workflow) ?? '',
        lapsing: trackerQuestionsLapsing(list, change),
      );
      if (!closes || !_still(at)) return;
    }
    await _change(change);
  }

  /// A press on [tag] ticks only it in the filter of [shelf]'s block, and a
  /// press on the only one ticked clears it ([TrackerBook.pressTag]).
  void _showTag(String tag, TrackerShelf shelf) {
    _closeCard?.call();
    _book.pressTag(_project, tag, shelf: shelf);
  }

  /// The block of the tracker the rows draw, when they draw one: a tag of a
  /// task there goes to its filter while it holds the task ([_shelfOf]).
  TrackerShelf? get _drawnIn => null;

  /// The block whose filter a tag of [item] goes to: the one that holds it
  /// ([TrackerPlacing]), the Backlog's for one in In progress (tasks 125
  /// and 168). The Archive's for a closed task of an epic not closed drawn
  /// there, which its epic's block holds too (task 136).
  TrackerShelf _shelfOf(TrackerItem item) => switch (_book.list(_project)) {
    final list? => switch (TrackerPlacing.of(list)) {
      final placing
          when _drawnIn == TrackerShelf.archive &&
              placing.holds(TrackerShelf.archive, item) =>
        TrackerShelf.archive,
      final placing => placing.shelfOf(item) ?? TrackerShelf.backlog,
    },
    null => TrackerShelf.backlog,
  };
}

class _TrackerRowsState extends State<TrackerRows>
    with _TrackerCardMaking<TrackerRows> {
  @override
  TrackerBook get _book => widget.book;

  @override
  (TrackerBook, String)? get _of => (widget.book, widget.project);

  @override
  String get _project => widget.project;

  @override
  TaskSend? get _send => widget.onSend;

  @override
  void Function(int epic)? get _add => widget.onAdd;

  @override
  VoidCallback? get _closeCard => widget.onCloseCard;

  @override
  ValueChanged<int>? get _openTask => widget.onOpen;

  @override
  ValueChanged<Uri>? get _onAddress => widget.onAddress;

  @override
  void Function(String project, int number)? get _openItem => widget.onOpenItem;

  /// The folder of the task row under the pointer.
  String? _hovered;

  /// The folders of the task rows and of the epic headings drawn last: the
  /// card of one no longer drawn — gone to the archive or elsewhere, or a
  /// task under an epic folded — closes ([_closeCardOfHidden]).
  var _drawn = <String>{};
  var _drawnEpics = <String>{};

  /// The rows the lazy window built, by the entry each shows: in it the
  /// rows drawn are these, not the ones [_rows] went through (task 82).
  final _built = <State, TrackerRowEntry>{};

  /// Whether the rows stand in a block's lazy window ([FitRows.slivers]).
  var _lazy = false;

  /// The lazy window's scrolling, which brings a new task into view.
  final _scroll = ScrollController();

  /// The new task ([TrackerBook.justAdded]) being brought into view, not to
  /// start again as the rows are built meanwhile ([_seekNew]).
  int? _seeking;

  /// The row of the new task in the In progress block, to bring into view
  /// ([_seekWorking]).
  final _addedRow = GlobalKey();
  var _drawnReleases = <String>{};
  var _checkingCard = false;

  /// The folder of the epic or release heading under the pointer, lit when
  /// there is no panel to hand a card to. By the folder: two epic folders
  /// may carry one number.
  String? _epicHovered;

  /// The folds of the epics, which the rows follow, not the rest of the
  /// window's layout.
  late ValueListenable<Map<String, Set<int>>> _folds = _watchFolds();

  ValueListenable<Map<String, Set<int>>> _watchFolds() =>
      widget.window.watch((layout) => layout.trackerFolded);

  /// The epics whose groups of tasks the owner unfolded (tasks 168 and 525),
  /// which the rows follow too.
  late ValueListenable<Map<String, Set<int>>> _groupsShown =
      _watchGroupsShown();

  ValueListenable<Map<String, Set<int>>> _watchGroupsShown() =>
      widget.window.watch((layout) => layout.trackerGroupsShown);

  /// What the block of [project] folds: its epics and their groups.
  TrackerEpicFolds _epicFolds(String project) {
    final block = _groupBlock(project);
    Set<int> shown(TrackerEpicGroup group) =>
        _groupsShown.value[WindowLayout.trackerGroupKey(block, group)] ??
        const {};
    return TrackerEpicFolds(
      epics: _folds.value[_block(project)] ?? const {},
      workingShown: shown(TrackerEpicGroup.working),
      pendingShown: shown(TrackerEpicGroup.pending),
      closedShown: shown(TrackerEpicGroup.closed),
    );
  }

  /// The kinds of task the owner hid from the rows ([trackerFilterOf]),
  /// which they follow too.
  late ValueListenable<Map<String, Set<TrackerTypeKey?>>> _hiddenTypes =
      _watchHiddenTypes();

  ValueListenable<Map<String, Set<TrackerTypeKey?>>> _watchHiddenTypes() =>
      widget.window.watch((layout) => layout.trackerHiddenTypes);

  /// The periods of the date fields the owner hid from the rows
  /// ([trackerFilterOf], task 425), which they follow too.
  late ValueListenable<Map<String, Map<String, Set<TrackerDatePeriod>>>>
  _hiddenPeriods = _watchHiddenPeriods();

  ValueListenable<Map<String, Map<String, Set<TrackerDatePeriod>>>>
  _watchHiddenPeriods() =>
      widget.window.watch((layout) => layout.trackerHiddenPeriods);

  /// Whether the In progress block keeps only those waiting for the owner,
  /// which its rows follow.
  late ValueListenable<bool> _waitingOnly = _watchWaitingOnly();

  /// The projects whose Archive stands by number (task 136), which its rows
  /// follow.
  late ValueListenable<Set<String>> _archiveByNumber = _watchArchiveByNumber();

  ValueListenable<Set<String>> _watchArchiveByNumber() =>
      widget.window.watch((layout) => layout.trackerArchiveByNumber);

  /// The date field each block stands its rows by (task 425), which its
  /// rows follow.
  late ValueListenable<Map<String, String>> _rowOrder = _watchRowOrder();

  ValueListenable<Map<String, String>> _watchRowOrder() =>
      widget.window.watch((layout) => layout.trackerRowOrder);

  ValueListenable<bool> _watchWaitingOnly() =>
      widget.window.watch((layout) => layout.trackerWaitingOnly);

  /// Whether a task's row drawn last has a kind, or an epic stands among
  /// them with its peak (task 245): then every task's row has the column of
  /// its sign (task 76).
  var _typed = false;

  @override
  void initState() {
    super.initState();
    widget.book.addListener(_bookChanged);
    unawaited(widget.book.watch(widget.project));
  }

  @override
  void didUpdateWidget(TrackerRows oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.book, widget.book)) {
      oldWidget.book.removeListener(_bookChanged);
      widget.book.addListener(_bookChanged);
    }
    if (!identical(oldWidget.window, widget.window)) {
      _folds = _watchFolds();
      _groupsShown = _watchGroupsShown();
      _hiddenTypes = _watchHiddenTypes();
      _hiddenPeriods = _watchHiddenPeriods();
      _waitingOnly = _watchWaitingOnly();
      _archiveByNumber = _watchArchiveByNumber();
      _rowOrder = _watchRowOrder();
    }
    if (oldWidget.project != widget.project ||
        !identical(oldWidget.book, widget.book)) {
      unawaited(widget.book.watch(widget.project));
      _refused = null;
      _hovered = null;
      _epicHovered = null;
    }
  }

  @override
  void dispose() {
    // The rows go while their card is open — the helper went, the project
    // has none — and so does the card, not to light a row under the pointer
    // far away once they are back (minor 2 of the final review of the
    // redesign, 2026-11-30). After the frame: the panel sets its state, and
    // the tree is locked as it is taken down.
    final close = widget.onCloseCard;
    if (close != null && _ownCard(widget.cardFor)) {
      WidgetsBinding.instance.addPostFrameCallback((_) => close());
    }
    widget.book.removeListener(_bookChanged);
    _scroll.dispose();
    super.dispose();
  }

  /// Reviewer focus 4 of the redesign plan (2026-11-30): the card of a task
  /// or an epic lives with the book. A session changes it while its card is
  /// open, and the card is drawn again; the row goes, and its card closes
  /// ([_closeCardOfHidden]).
  void _bookChanged() {
    if (!_ownCard(widget.cardFor)) return;
    // Not in the middle of a build: the panel is told to set its state.
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _bookChanged();
      });
      return;
    }
    widget.onCardChanged?.call();
  }

  /// The start of the ids of [kind]'s cards in [view]'s block: the Backlog
  /// keeps the ids the one tracker block had before the other blocks came.
  static String _prefix(String kind, TrackerRowsView view) =>
      view == TrackerRowsView.backlog ? '$kind:' : '$kind@${view.name}:';

  /// The block these rows stand in ([TrackerRowsView.shelf]), the Backlog
  /// for the releases, whose rows have no filter.
  TrackerShelf get _shelf => widget.view.shelf ?? TrackerShelf.backlog;

  @override
  TrackerShelf? get _drawnIn => widget.view.shelf;

  /// The key the folds of the epics in this block of [project] are kept by
  /// ([TrackerShelf.keyOf]): In progress shares the Backlog's (task 168).
  String _block(String project) =>
      (_shelf == TrackerShelf.working ? TrackerShelf.backlog : _shelf).keyOf(
        project,
      );

  /// The key the folds of the groups of an epic's tasks in this block of
  /// [project] are kept by: In progress has its own, though its epics fold
  /// with the Backlog's ([_block])
  /// («Свёртку каждой группы окно помнит отдельно для каждого эпика
  /// и блока», the requirements of task 245).
  String _groupBlock(String project) => _shelf.keyOf(project);

  String get _cardPrefix => _prefix('tracker', widget.view);
  String get _epicCardPrefix => _prefix('tracker-epic', widget.view);
  String get _releaseCardPrefix => _prefix('tracker-release', widget.view);

  /// Whether [id] is the id of a card these rows handed, a task's, an
  /// epic's or a release's; not of the same task's row in another block.
  bool _ownCard(String? id) =>
      id != null &&
      (id.startsWith(_cardPrefix) ||
          id.startsWith(_epicCardPrefix) ||
          id.startsWith(_releaseCardPrefix));

  /// After the rows are drawn: the card of a task whose row is not among
  /// them closes, and of an epic whose heading is not. Its task went from the
  /// book, into the archive or elsewhere, or its epic folded (minor 3 of the
  /// review of task 6, 2026-11-30); the epic went: a card stays only beside
  /// a row.
  void _closeCardOfHidden() {
    if (_checkingCard) return;
    _checkingCard = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checkingCard = false;
      if (!mounted) return;
      final id = widget.cardFor;
      if (id == null) return;
      if (_lazy) {
        _drawn = {
          for (final entry in _built.values)
            if (entry
                case TrackerLooseTaskEntry(:final item) ||
                    TrackerEpicTaskEntry(:final item))
              item.folder,
        };
        // The row of a group of an epic's tasks hands the epic's card too
        // (the comparison of reviewers, N7).
        _drawnEpics = {
          for (final entry in _built.values)
            if (entry
                case TrackerEpicEntry(:final epic) ||
                    TrackerGroupFoldEntry(:final epic))
              epic.folder,
        };
      }
      if (id.startsWith(_cardPrefix)) {
        if (_drawn.contains(id.substring(_cardPrefix.length))) return;
      } else if (id.startsWith(_epicCardPrefix)) {
        if (_drawnEpics.contains(id.substring(_epicCardPrefix.length))) return;
      } else if (id.startsWith(_releaseCardPrefix)) {
        final folder = id.substring(_releaseCardPrefix.length);
        if (_drawnReleases.contains(folder)) return;
      } else {
        return;
      }
      widget.onCloseCard?.call();
    });
  }

  /// The number of the task [entry] shows, if it shows a live one.
  static int? _taskNumber(TrackerRowEntry entry) => switch (entry) {
    TrackerLooseTaskEntry(:final item) ||
    TrackerEpicTaskEntry(:final item) => item.number,
    _ => null,
  };

  /// The task the window just added ([TrackerBook.justAdded]) brought into
  /// the lazy window («Новая задача на виду» of
  /// `docs/records/2026-12-04-tracker-blocks-and-filters-design.md`): an
  /// epic folded over it unfolds, and its group folded (task 245), then its
  /// row is scrolled to ([_reveal]). One the filter hides is the block's to
  /// say. [unfolded] lays the rows out with nothing folded.
  void _seekNew(
    TrackerList list,
    List<TrackerRowEntry> entries,
    List<TrackerRowEntry> Function() unfolded,
  ) {
    final number = widget.book.justAdded(widget.project);
    if (number == null || _seeking == number) return;
    final added = list.items.where((item) => item.number == number).firstOrNull;
    // Another block's task: that block brings it into view.
    if (added != null && !TrackerPlacing.of(list).holds(_shelf, added)) {
      return;
    }
    // Folded away, or standing alone under a fold as the task of the tab
    // shown, which the window may show before these rows are built anew:
    // what folds it unfolds first, and its row is sought again.
    if (unfolded()
            .whereType<TrackerEpicTaskEntry>()
            .where((entry) => entry.item.number == number)
            .firstOrNull
        case final entry? when _unfoldFor(list, entry)) {
      return;
    }
    final at = entries.indexWhere((entry) => _taskNumber(entry) == number);
    if (at >= 0) {
      _seeking = number;
      _reveal(number, at, entries.length);
    }
  }

  /// Unfolds what folds the new task of [entry] away in this block: its
  /// epic, its group ([TrackerEpicGroup]); its row is sought again once
  /// the rows are built anew. Whether anything folded it.
  bool _unfoldFor(TrackerList list, TrackerEpicTaskEntry entry) {
    final number = entry.item.number;
    final epic = entry.epic.number;
    final group = trackerEpicGroupOf(entry.item);
    final folds = _epicFolds(list.project);
    if (!folds.epics.contains(epic) && !folds.folded(group, epic)) {
      return false;
    }
    // Not in the middle of a build: the window tells its listeners.
    _seeking = number;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _seeking = null;
      if (!mounted) return;
      widget.window.setTrackerFolded(_block(list.project), epic, folded: false);
      widget.window.setTrackerGroupFolded(
        _groupBlock(list.project),
        group,
        epic,
        folded: false,
      );
    });
    return true;
  }

  /// The new task ([TrackerBook.justAdded]) the In progress block shows,
  /// such as one added from the card of an epic here (task 168): its
  /// section, folded, unfolds, and its group folded (task 245); its row,
  /// built, comes into view, and the task is no longer new. One the person
  /// in the heading hides waits for the block to show it. [unfolded] lays
  /// the places out with nothing folded.
  void _seekWorking(
    TrackerList list,
    List<TrackerWorkingPlace> places,
    List<TrackerWorkingPlace> Function() unfolded,
  ) {
    final number = widget.book.justAdded(widget.project);
    if (number == null || _seeking == number) return;
    bool holds(TrackerWorkingPlace place) =>
        place.entries.any((entry) => _taskNumber(entry) == number) ||
        (place.item.number == number &&
            !place.item.isEpic &&
            !place.item.isRelease);
    // Folded away, or alone under a fold as the task of the tab shown:
    // what folds it unfolds first ([_seekNew]).
    for (final place in unfolded()) {
      if (place.entries
              .whereType<TrackerEpicTaskEntry>()
              .where((entry) => entry.item.number == number)
              .firstOrNull
          case final entry?) {
        if (_unfoldFor(list, entry)) return;
        break;
      }
    }
    final at = places.indexWhere(holds);
    if (at >= 0) {
      _seeking = number;
      _revealWorking(number, at, places.length);
    }
  }

  /// [_reveal] for the In progress block: after the frame, the row of the
  /// new task [number], in the place [at] of [count], built, comes into
  /// view; not built yet, the window jumps by the estimate of the places
  /// over it and looks again, a few times at most.
  void _revealWorking(int number, int at, int count, [int tries = 0]) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _seeking != number) return;
      void done() {
        _seeking = null;
        widget.book.dropJustAdded(widget.project, number);
      }

      if (widget.book.justAdded(widget.project) != number) {
        _seeking = null;
        return;
      }
      final row = _addedRow.currentContext;
      if (row != null) {
        unawaited(Scrollable.ensureVisible(row, alignment: 0.5));
        done();
        return;
      }
      if (tries >= 4 || !_scroll.hasClients) {
        done();
        return;
      }
      final position = _scroll.position;
      final whole = position.maxScrollExtent + position.viewportDimension;
      position.jumpTo(
        (whole * at / count - position.viewportDimension / 2).clamp(
          position.minScrollExtent,
          position.maxScrollExtent,
        ),
      );
      _revealWorking(number, at, count, tries + 1);
      SchedulerBinding.instance.ensureVisualUpdate();
    });
  }

  /// After the frame, brings the row of task [number], the entry [at] of
  /// [count], into the lazy window: built, exactly, in the middle of the
  /// window; not built yet, the window jumps by the estimate of the rows
  /// over it, which builds the rows there, and looks again after the next
  /// frame, a few times at most. The task is then no longer new.
  void _reveal(int number, int at, int count, [int tries = 0]) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _seeking != number) return;
      void done() {
        _seeking = null;
        widget.book.dropJustAdded(widget.project, number);
      }

      if (widget.book.justAdded(widget.project) != number) {
        _seeking = null;
        return;
      }
      final row = [
        for (final MapEntry(key: row, value: entry) in _built.entries)
          if (row.mounted && _taskNumber(entry) == number) row,
      ].firstOrNull;
      if (row != null) {
        unawaited(Scrollable.ensureVisible(row.context, alignment: 0.5));
        done();
        return;
      }
      if (tries >= 4 || !_scroll.hasClients) {
        done();
        return;
      }
      final position = _scroll.position;
      final whole = position.maxScrollExtent + position.viewportDimension;
      position.jumpTo(
        (whole * at / count - position.viewportDimension / 2).clamp(
          position.minScrollExtent,
          position.maxScrollExtent,
        ),
      );
      _reveal(number, at, count, tries + 1);
      SchedulerBinding.instance.ensureVisualUpdate();
    });
  }

  /// A row of the lazy window was built to show [entry].
  void _rowBuilt(State row, TrackerRowEntry entry) => _built[row] = entry;

  /// A row of the lazy window went, scrolled away: its card goes with it.
  void _rowGone(State row) {
    _built.remove(row);
    if (_ownCard(widget.cardFor)) _closeCardOfHidden();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      widget.book,
      widget.window.trackerHere,
      widget.window.trackerShown,
      _folds,
      _groupsShown,
      _hiddenTypes,
      _hiddenPeriods,
      _waitingOnly,
      _archiveByNumber,
      _rowOrder,
    ]),
    builder: (context, _) =>
        TrackerFound(typed: _typedWords, child: _rows(context)),
  );

  /// The words typed into the search of the block the rows stand in: the
  /// releases' has none.
  String get _typedWords => switch (widget.view.shelf) {
    final shelf? => _book.search(_project, shelf: shelf),
    null => '',
  };

  Widget _rows(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final list = widget.book.list(widget.project);
    // No list, no row: the card goes too.
    _drawn = {};
    _drawnEpics = {};
    _drawnReleases = {};
    if (_ownCard(widget.cardFor)) _closeCardOfHidden();
    final problem =
        _refused ??
        switch (widget.book.problem(widget.project)) {
          final error? => trackerRefusalSaid(words, error),
          null => null,
        };
    final problemLine = problem == null
        ? null
        : Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(
              problem,
              key: const ValueKey('tracker-problem'),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          );
    if (list == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [?problemLine],
      );
    }
    // In a block of a side the rows are built as they show, and the line
    // of a refusal stands over their window, with the heading (task 82).
    final slot = FitRows.lazySlotOf(context);
    _lazy = slot != null;
    if (slot != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          ?problemLine,
          FitRows.slivers(
            key: const ValueKey('tracker-rows-window'),
            slot: slot,
            controller: _scroll,
            slivers: switch (widget.view) {
              TrackerRowsView.backlog ||
              TrackerRowsView.deferred ||
              TrackerRowsView.archive => _trackerSlivers(context, words, list),
              TrackerRowsView.working => [
                SliverList.list(children: _workingRows(context, words, list)),
              ],
              TrackerRowsView.releases => [
                SliverList.list(children: _releaseRows(context, words, list)),
              ],
            },
          ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ?problemLine,
        ...switch (widget.view) {
          TrackerRowsView.backlog ||
          TrackerRowsView.deferred ||
          TrackerRowsView.archive => _trackerRows(context, words, list),
          TrackerRowsView.working => _workingRows(context, words, list),
          TrackerRowsView.releases => _releaseRows(context, words, list),
        },
      ],
    );
  }

  /// The rows of the tracker block: [trackerRowEntries] under the block's
  /// filter ([trackerFilterOf]), an epic's heading and its tasks on its
  /// section's ground. Nothing to show says so: that the filter hides every
  /// task while it narrows, that there is none otherwise.
  List<Widget> _trackerRows(
    BuildContext context,
    AppLocalizations words,
    TrackerList list,
  ) {
    final (:entries, :none, unfolded: _) = _trackerEntries(words, list);
    if (none != null) return [none];
    return [
      for (final piece in _pieces(entries))
        switch (piece) {
          _RowPiece(:final entry) => _entryRow(context, words, list, entry),
          _SectionPiece(:final key, :final epic, :final entries) => _section(
            context,
            key: key,
            tint: _epicTint(context, list.project, epic),
            here: _isHere(list.project, epic),
            number: epic,
            taskLast: _taskLast(entries),
            children: [
              for (final entry in entries)
                _entryRow(
                  context,
                  words,
                  list,
                  entry,
                  section: _epicTint(context, list.project, epic),
                ),
            ],
          ),
        },
    ];
  }

  /// The rows of the In progress block ([trackerWorkingPlaces]) under its
  /// filter and in its order (task 448), by number those waiting for the
  /// owner first: a task's row, a release's heading, and an
  /// epic's section as the Backlog's: its heading folds as there, the fold
  /// kept with the Backlog's (task 168), and under it its tasks by group,
  /// each folding under its own row ([TrackerGroupFoldEntry], task 245).
  List<Widget> _workingRows(
    BuildContext context,
    AppLocalizations words,
    TrackerList list,
  ) {
    List<TrackerWorkingPlace> places(TrackerEpicFolds folds) =>
        trackerWorkingPlaces(
          list,
          waitingOnly: _waitingOnly.value,
          heardLive: _heardLive,
          archive: widget.book.archive(widget.project)?.rows ?? const [],
          folds: folds,
          here: _shownHere(list.project),
          filter: trackerFilterOf(
            widget.window.layout,
            widget.book,
            list,
            shelf: _shelf,
            words: words,
          ),
          order: trackerRowOrderOf(widget.window.layout, list.project, _shelf),
          today: clock.now(),
        );
    final folds = _epicFolds(list.project);
    final shown = places(folds);
    _typed = shown.any(
      (place) =>
          place.entries.any(
            (entry) => switch (entry) {
              TrackerEpicTaskEntry(:final item) => item.type != null,
              TrackerArchivedTaskEntry(:final row) =>
                row.type != null || row.isRoutine,
              _ => false,
            },
          ) ||
          place.item.isEpic ||
          (!place.item.isRelease && place.item.type != null),
    );
    _seekWorking(list, shown, () => places(const TrackerEpicFolds.none()));
    final added = widget.book.justAdded(widget.project);
    final ground = _groundTint(context);
    Widget task(TrackerItem item, Color tint) {
      final row = _task(
        context,
        words,
        list,
        item,
        tint: tint,
        said: widget.view.says,
      );
      return item.number == added
          ? KeyedSubtree(key: _addedRow, child: row)
          : row;
    }

    Widget entryRow(TrackerRowEntry entry, Color tint) {
      final row = _entryRow(context, words, list, entry, section: tint);
      return added != null && _taskNumber(entry) == added
          ? KeyedSubtree(key: _addedRow, child: row)
          : row;
    }

    return [
      for (final (:item, :entries) in shown)
        if (item.isRelease)
          _releaseRow(context, words, list, item, tint: ground)
        else if (item.isEpic)
          _section(
            context,
            key: 'tracker-epic-${item.folder}',
            tint: _epicTint(context, list.project, item.number),
            here: _isHere(list.project, item.number),
            number: item.number,
            taskLast: _taskLast(entries),
            children: [
              _epicRow(
                context,
                words,
                list,
                item,
                folded: folds.epics.contains(item.number),
                tint: _epicTint(context, list.project, item.number),
              ),
              for (final entry in entries)
                entryRow(entry, _epicTint(context, list.project, item.number)),
            ],
          )
        else
          task(item, ground),
    ];
  }

  /// The rows of the Releases block: the open releases, the next one first
  /// («Окно» of `docs/records/2026-11-30-tracker-stages-design.md`), and
  /// with [TrackerRows.closedReleases] the closed ones of the archive's
  /// index under them, newest first ([trackerArchiveNewestFirst]).
  List<Widget> _releaseRows(
    BuildContext context,
    AppLocalizations words,
    TrackerList list,
  ) => [
    for (final release in list.releases())
      _release(context, words, list, release),
    if (widget.closedReleases)
      for (final row in trackerArchiveNewestFirst([
        for (final row
            in widget.book.archive(widget.project)?.rows ??
                const <TrackerArchiveRow>[])
          if (row.isRelease) row,
      ]))
        _archivedRelease(context, words, row, tint: _groundTint(context)),
  ];

  /// [_trackerRows] in the block's lazy window: a sliver list of each run of
  /// rows outside the sections and of each section, its rows built as they
  /// show (task 82).
  List<Widget> _trackerSlivers(
    BuildContext context,
    AppLocalizations words,
    TrackerList list,
  ) {
    final (:entries, :none, :unfolded) = _trackerEntries(words, list);
    if (none != null) return [SliverToBoxAdapter(child: none)];
    _seekNew(list, entries, unfolded);
    Widget built(List<TrackerRowEntry> entries, {Color? section}) {
      // Each row by what it shows, so a row keeps its element as rows come
      // and go over it: built by its place, the place's row stood where the
      // row before it had, and a card open beside it went on standing over
      // another task (the review of task 427).
      final keys = [for (final entry in entries) _rowKey(entry)];
      final at = {for (final (place, key) in keys.indexed) key: place};
      final keyed = at.length == keys.length;
      return SliverList.builder(
        itemCount: entries.length,
        findChildIndexCallback: keyed
            ? (key) => key is ValueKey<Object> ? at[key.value] : null
            : null,
        itemBuilder: (context, place) => _BuiltRow(
          key: keyed ? ValueKey<Object>(keys[place]) : null,
          entry: entries[place],
          onBuilt: _rowBuilt,
          onGone: _rowGone,
          child: _entryRow(
            context,
            words,
            list,
            entries[place],
            section: section,
          ),
        ),
      );
    }

    final slivers = <Widget>[];
    var loose = <TrackerRowEntry>[];
    void closeLoose() {
      if (loose.isEmpty) return;
      slivers.add(built(loose));
      loose = [];
    }

    for (final piece in _pieces(entries)) {
      switch (piece) {
        case _RowPiece(:final entry):
          loose.add(entry);
        case _SectionPiece(:final key, :final epic, :final entries):
          closeLoose();
          final tint = _epicTint(context, list.project, epic);
          slivers.add(
            _sectionSliver(
              context,
              key: key,
              tint: tint,
              here: _isHere(list.project, epic),
              number: epic,
              taskLast: _taskLast(entries),
              sliver: built(entries, section: tint),
            ),
          );
      }
    }
    closeLoose();
    return slivers;
  }

  /// The rows of the tracker block: [trackerRowEntries] under the block's
  /// filter ([trackerFilterOf]); or, with none to show, the line saying so:
  /// that the filter hides every task while it narrows, that there is none
  /// otherwise. [unfolded] lays them out with nothing folded.
  ({
    List<TrackerRowEntry> entries,
    Widget? none,
    List<TrackerRowEntry> Function() unfolded,
  })
  _trackerEntries(AppLocalizations words, TrackerList list) {
    final filter = trackerFilterOf(
      widget.window.layout,
      widget.book,
      list,
      shelf: _shelf,
    );
    final archive = widget.book.archive(widget.project)?.rows ?? const [];
    List<TrackerRowEntry> entriesFor(TrackerEpicFolds folds) =>
        trackerRowEntries(
          list: list,
          archive: archive,
          shelf: _shelf,
          filter: filter,
          folds: folds,
          here: _shownHere(list.project),
          order: trackerRowOrderOf(widget.window.layout, list.project, _shelf),
          today: clock.now(),
        );
    final entries = entriesFor(_epicFolds(list.project));
    List<TrackerRowEntry> unfolded() =>
        entriesFor(const TrackerEpicFolds.none());
    _typed = entries.any(
      (entry) => switch (entry) {
        TrackerLooseTaskEntry(:final item) ||
        TrackerEpicTaskEntry(:final item) => item.type != null,
        // A closed periodic task wears its alarm clock in the column
        // (task 324).
        TrackerArchivedTaskEntry(:final row) =>
          row.type != null || row.isRoutine,
        // An epic wears its peak in the column: the numbers stand in one
        // (task 245).
        TrackerEpicEntry() || TrackerArchivedEpicEntry() => true,
        TrackerGroupFoldEntry() => false,
      },
    );
    if (entries.isEmpty) {
      final placing = TrackerPlacing.of(list);
      final some =
          list.items.any((item) => placing.holds(_shelf, item)) ||
          archive.any((row) => placing.holdsArchived(_shelf, row));
      return (
        entries: entries,
        none: BlockNote(
          filter.narrows && some
              ? words.trackerAllHidden
              : words.trackerNoTasks,
        ),
        unfolded: unfolded,
      );
    }
    return (entries: entries, none: null, unfolded: unfolded);
  }

  /// [entries] as the block draws them: a row outside the sections, or an
  /// epic's section, its heading first. A task of an epic with no heading
  /// before it is not drawn.
  List<_Piece> _pieces(List<TrackerRowEntry> entries) {
    final pieces = <_Piece>[];
    _SectionPiece? section;
    for (final entry in entries) {
      switch (entry) {
        case TrackerLooseTaskEntry():
          section = null;
          pieces.add(_RowPiece(entry));
        case TrackerEpicTaskEntry() || TrackerGroupFoldEntry():
          section?.entries.add(entry);
        case TrackerArchivedTaskEntry(inEpic: true):
          section?.entries.add(entry);
        case TrackerArchivedTaskEntry() ||
            TrackerEpicEntry(alone: true) ||
            TrackerArchivedEpicEntry(alone: true):
          // A heading alone stands as a row of no section (task 136).
          section = null;
          pieces.add(_RowPiece(entry));
        case TrackerEpicEntry(:final epic):
          pieces.add(
            section = _SectionPiece(
              'tracker-epic-${epic.folder}',
              epic.number,
              [entry],
            ),
          );
        case TrackerArchivedEpicEntry(:final row):
          pieces.add(
            section = _SectionPiece(
              'tracker-archived-epic-${row.number}',
              row.number,
              [entry],
            ),
          );
      }
    }
    return pieces;
  }

  /// The row of [entry]: a task's, an archived task's, an epic's heading or
  /// an archived epic's. [section], the colour of the epic's section it
  /// stands in ([_epicTint]); none for a row of no section, on the block's
  /// ground.
  Widget _entryRow(
    BuildContext context,
    AppLocalizations words,
    TrackerList list,
    TrackerRowEntry entry, {
    Color? section,
  }) {
    // On its epic's section in its colour, or on the block's ground.
    final tint = section ?? _groundTint(context);
    return switch (entry) {
      TrackerLooseTaskEntry(:final item) => _task(
        context,
        words,
        list,
        item,
        tint: tint,
        said: widget.view.says,
      ),
      TrackerEpicTaskEntry(:final item, :final under) => _task(
        context,
        words,
        list,
        item,
        tint: tint,
        said: under?.says,
        inEpic: true,
      ),
      TrackerArchivedTaskEntry(:final row, :final inEpic, :final under) =>
        _archivedTask(
          context,
          words,
          row,
          tint: tint,
          said: under?.says,
          inEpic: inEpic,
        ),
      // A heading alone, a row of no section (task 136), wears the frame
      // «here» itself; in a section the section's ground does.
      TrackerEpicEntry(:final epic, :final folded, :final alone) =>
        switch (_epicRow(
          context,
          words,
          list,
          epic,
          folded: folded,
          foldable: !alone,
          tint: tint,
        )) {
          final row when alone => _here(
            Theme.of(context),
            list.project,
            epic.number,
            row,
          ),
          final row => row,
        },
      TrackerArchivedEpicEntry(:final row, :final alone) => _archivedEpicHead(
        context,
        words,
        row,
        tint: tint,
        alone: alone,
      ),
      TrackerGroupFoldEntry(
        :final epic,
        :final group,
        :final count,
        :final open,
        :final found,
      ) =>
        _groupFold(
          context,
          words,
          list,
          epic,
          group,
          count: count,
          open: open,
          found: found,
          tint: tint,
        ),
    };
  }

  /// The colour of the ground the rows of no section stand on: their
  /// block's ([TrackerRowsView.block], [blockPaint]). The words on it are
  /// written as a row's in a section of that colour on the Agents block
  /// ([trackerName], [trackerQuiet]): «цвета текста нужно везде поправить
  /// по тому же принципу, как в агентах», «везде! не только в плашках
  /// задач» (the owner, 2026-12-10 17:00, task 260).
  Color _groundTint(BuildContext context) =>
      _tintOf(context, blockPaint(context, widget.view.block));

  /// The paints the rows' colours came from ([_groundTint], [_epicTint],
  /// a release's), by the colour: a row is handed its colour alone, and its
  /// cells of stages ([TrackerStageCells]) draw by its paint (task 245).
  final _paints = <Color, SectionPaint>{};

  /// [paint]'s colour, the paint kept for it ([_paintOf]).
  Color _tintOf(BuildContext context, SectionPaint paint) {
    final tint = paint.colour(Theme.of(context).brightness);
    _paints[tint] = paint;
    return tint;
  }

  /// The paint colour [tint] came from; the block's for one not kept.
  SectionPaint _paintOf(BuildContext context, Color tint) =>
      _paints[tint] ?? blockPaint(context, widget.view.block);

  /// The colour of the section of epic [number] of [project], live or
  /// archived: that of the block it stands in ([trackerItemBlock],
  /// [blockPaint]) a step on, as the Agents block paints a section inside
  /// another with no colour of its own ([SectionPaint.nested],
  /// [paintSections]): the block wears the ground of a section at the top
  /// there (task 268). Grey with no colour chosen for the block or no block
  /// known. Its words and those of its tasks, rows on its ground, are written
  /// in it as [_groundTint]'s: «в панели трекера в блоках сделай тоже самое.
  /// сейчас эпик там всегда серый» (the owner, 2026-12-10 18:02, task 260).
  Color _epicTint(BuildContext context, String project, int number) => _tintOf(
    context,
    blockPaint(
      context,
      trackerItemBlock(
        widget.book,
        trackerTabPath(project, TrackerNumber(number)),
      ),
    ).nested,
  );

  /// The row of [epic]'s section that folds the [count] tasks of its
  /// [group] ([TrackerGroupFoldEntry], tasks 168, 245 and 525): «In progress
  /// · N», «Pending · N» or «Done · N» and the fold mark at the right, as the
  /// epic's heading has it; a press anywhere on it folds or unfolds them,
  /// for the Backlog and In progress alike. Under the pointer it hands its
  /// epic's card, as the heading does: the row stands between the heading
  /// and the tasks, and a row handing none put a gap in the pointer's walk
  /// down the section, the card going and coming again (the second review
  /// of task 260). The closed ones' row keeps its key of before the groups.
  /// [found], the tasks are shown whatever is folded, and the row has no mark
  /// and takes no press.
  Widget _groupFold(
    BuildContext context,
    AppLocalizations words,
    TrackerList list,
    TrackerItem epic,
    TrackerEpicGroup group, {
    required int count,
    required bool open,
    required bool found,
    required Color tint,
  }) {
    final theme = Theme.of(context);
    final quiet = trackerQuiet(theme, tint);
    return GestureDetector(
      key: ValueKey(
        group == TrackerEpicGroup.closed
            ? 'tracker-closed-fold-${epic.folder}'
            : 'tracker-group-fold-${group.name}-${epic.folder}',
      ),
      behavior: HitTestBehavior.opaque,
      onTap: found
          ? null
          : acted(
              Act(
                OwnerAction.blockFold,
                what: group,
                item: epic.number,
                on: open,
              ),
              () {
                widget.window.setTrackerGroupFolded(
                  _groupBlock(list.project),
                  group,
                  epic.number,
                  folded: open,
                );
              },
            ),
      child: Builder(
        builder: (hover) => MouseRegion(
          cursor: found ? MouseCursor.defer : SystemMouseCursors.click,
          onEnter: (_) => _handCard(
            hover,
            TrackerRows.epicId(epic.folder, widget.view),
            (context) => _epicCard(
              epic.folder,
              tint: tint,
              ground: tintedGround(theme, tint, depth: 1),
            ),
            (context) => _epicCardButtons(context, epic.folder),
            epic.folder,
          ),
          onExit: (_) => _left(hover),
          child: Row(
            children: [
              Expanded(
                child: Padding(
                  padding: trackerWordsPadding(
                    context,
                    theme.textTheme.bodySmall,
                  ),
                  child: Text(
                    switch (group) {
                      TrackerEpicGroup.working => words.trackerWorkingFold(
                        count,
                      ),
                      TrackerEpicGroup.pending => words.trackerPendingFold(
                        count,
                      ),
                      TrackerEpicGroup.closed => words.trackerClosedFold(count),
                    },
                    style: smaller(
                      theme,
                      theme.textTheme.bodySmall,
                    )?.copyWith(color: quiet),
                  ),
                ),
              ),
              SizedBox(
                width: WindowMeasure.of(context)(rowMarkWidth),
                height: WindowMeasure.of(context)(rowActionHeight),
                child: Center(
                  child: found
                      ? null
                      : BlockFoldMark(
                          folded: !open,
                          color: quiet,
                          centred: true,
                        ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// An epic's section of the block keyed [key], on its ground in its
  /// colour [tint] ([_sectionGround]): its heading, then, unless it is
  /// folded, its tasks. The hover that lights the heading and hands its
  /// card belongs to the heading alone: a task inside is its own. While
  /// the centre is at the epic, item [number] ([here]), the whole section
  /// wears the frame «here» ([_sectionGround]).
  Widget _section(
    BuildContext context, {
    required String key,
    required Color tint,
    required bool here,
    required int number,
    required bool taskLast,
    required List<Widget> children,
  }) => Padding(
    key: ValueKey('$key-slot'),
    padding: EdgeInsets.only(top: WindowMeasure.of(context).gap(6)),
    child: _hereKeyed(
      here: here,
      number: number,
      DecoratedBox(
        key: ValueKey(key),
        decoration: _sectionGround(Theme.of(context), tint, here: here),
        child: Padding(
          padding: _sectionInside(taskLast: taskLast),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: children,
          ),
        ),
      ),
    ),
  );

  /// [_section] in the lazy window: the ground under the [sliver] of its
  /// rows, built as they show (task 82).
  Widget _sectionSliver(
    BuildContext context, {
    required String key,
    required Color tint,
    required bool here,
    required int number,
    required bool taskLast,
    required Widget sliver,
  }) => SliverPadding(
    key: ValueKey('$key-slot'),
    padding: EdgeInsets.only(top: WindowMeasure.of(context).gap(6)),
    sliver: _hereKeyed(
      here: here,
      number: number,
      DecoratedSliver(
        key: ValueKey(key),
        decoration: _sectionGround(Theme.of(context), tint, here: here),
        sliver: SliverPadding(
          padding: _sectionInside(taskLast: taskLast),
          sliver: sliver,
        ),
      ),
    ),
  );

  /// [section], a box or a sliver, keyed as a row in the frame «here»
  /// ([_here]) while [here].
  static Widget _hereKeyed(
    Widget section, {
    required bool here,
    required int number,
  }) => here
      ? KeyedSubtree(key: ValueKey('tracker-here-$number'), child: section)
      : section;

  /// The room inside an epic's section round its rows. A task last on it
  /// ([taskLast]) stands as far from the bottom as from the sides
  /// ([sectionInset]), so that its frame «here» stands clear of the
  /// section's edge all round; the heading or the fold of the closed tasks,
  /// two.
  static EdgeInsets _sectionInside({required bool taskLast}) =>
      EdgeInsets.fromLTRB(4, 3, 4, taskLast ? sectionInset : 2);

  /// Whether the last of an epic's section's [entries] is a task, live or
  /// archived, not the epic's heading or the fold of its closed tasks.
  static bool _taskLast(List<TrackerRowEntry> entries) =>
      switch (entries.lastOrNull) {
        TrackerEpicTaskEntry() => true,
        TrackerArchivedTaskEntry(:final inEpic) => inEpic,
        _ => false,
      };

  /// A section's corners, as the Agents block rounds its own.
  static const _sectionCorners = BorderRadius.all(Radius.circular(6));

  /// The ground of a section of the block — an epic's, a release's — in its
  /// colour [tint] ([_epicTint]), as the Agents block lays a section inside
  /// another: a step stronger than the block's own ([tintedGround], depth
  /// 1). No line round it, nor round the tasks on it: in the tracker's
  /// blocks a line is the frame «here» ([_here]) — «должны выделяться только
  /// задачи и эпики, открытые в текущей вкладке … и эпик или задачи, взятые
  /// в работу сессией, на вкладке которой я нахожусь» (the owner, 2026-12-11,
  /// task 268). In a line of the epic's colour before (task 260), a task in
  /// a blue block read as that frame.
  ///
  /// While the centre is at the section's item ([here]) the whole section
  /// wears the frame «here», as a row does ([HereRowGround]): its faint blue
  /// over the ground, fainter than the Agents block's ([trackerHereTint],
  /// task 301), its line round it; the words keep their
  /// colours. «хочу, чтобы выделялся весь эпик целиком, а не только его
  /// шапка» (the owner, 2026-12-12, task 268).
  static BoxDecoration _sectionGround(
    ThemeData theme,
    Color tint, {
    bool here = false,
  }) {
    final ground = tintedGround(theme, tint, depth: 1);
    return BoxDecoration(
      color: here ? Color.alphaBlend(trackerHereTint(theme), ground) : ground,
      border: here ? Border.all(color: hereFrame(theme)) : null,
      borderRadius: _sectionCorners,
    );
  }

  /// The room of a task's words in its epic's section: in from the row's
  /// sides, where its frame «here» runs ([sectionInset]); two under them, as
  /// a row of no section. One row stands right under another, as sessions in
  /// a section of the Agents block: the pointer walking down an epic's tasks
  /// is on a row all the way, and the card open beside one does not go and
  /// come again at the next (the second review of task 260).
  static EdgeInsets _inEpicRoom(BuildContext context) =>
      _rowRoom(context) + const EdgeInsets.symmetric(horizontal: sectionInset);

  /// The air of a row over its words and under them, by the owner's density.
  static EdgeInsets _rowRoom(BuildContext context) {
    final measure = WindowMeasure.of(context);
    return EdgeInsets.only(
      top: measure.rowAirAbove,
      bottom: measure.rowAirBelow,
    );
  }

  /// The heading of [epic], laid out as a task's row: its number, its title
  /// with the state on a pill beside the first line and the lead session under
  /// it (no word «lead»), the fold mark on the right; under them the bar of its
  /// progress with the count of the tasks done of all but the dropped, live
  /// and archived ([TrackerList.epicCount]), to its right, in the pill's type
  /// (the owner, 2026-11-30); neither with no task counted. No button stands on
  /// it: under the pointer it hands the panel its card ([_handCard]) and is
  /// lit while the card is open, as a task's row. A press opens it. An epic
  /// whose number two folders carry, or whose header cannot be read, says
  /// so; the helper writes to neither, so it does not close or open. Not
  /// [foldable], the room of the fold mark stays empty: the Archive by
  /// number, whose epics stand apart from their tasks (task 136).
  Widget _epicRow(
    BuildContext context,
    AppLocalizations words,
    TrackerList list,
    TrackerItem epic, {
    required bool folded,
    required Color tint,
    bool foldable = true,
  }) {
    final theme = Theme.of(context);
    final (:done, :total) = list.epicCount(epic.number);
    _drawnEpics.add(epic.folder);
    final shown = _isLit(
      TrackerRows.epicId(epic.folder, widget.view),
      hoveredHere: _epicHovered == epic.folder,
    );
    final project = list.project;
    // A closed one is a row as any other, its pill dimmed («Панель» of
    // `docs/records/2026-11-30-tracker-archive-design.md`).
    final title = trackerName(
      theme,
      tint,
    )?.copyWith(fontWeight: FontWeight.w600);
    final quiet = trackerQuiet(theme, tint);
    return Builder(
      builder: (hover) => MouseRegion(
        key: ValueKey('tracker-epic-head-${epic.folder}'),
        onEnter: (_) {
          _hover(() => _epicHovered = epic.folder);
          _handCard(
            hover,
            TrackerRows.epicId(epic.folder, widget.view),
            (context) => _epicCard(
              epic.folder,
              tint: tint,
              ground: tintedGround(theme, tint, depth: 1),
            ),
            (context) => _epicCardButtons(context, epic.folder),
            epic.folder,
          );
        },
        onExit: (_) {
          if (_epicHovered == epic.folder) _hover(() => _epicHovered = null);
          _left(hover);
        },
        child: DecoratedBox(
          decoration: trackerLitRow(theme, lit: shown),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: _RowPress(
                      onTap: () => widget.onOpen(epic.number),
                      child: Padding(
                        padding: trackerWordsPadding(context, title),
                        child: TrackerNumbered(
                          number: epic.number,
                          style: title,
                          tint: tint,
                          epic: tint,
                          child: _epicBody(
                            context,
                            words,
                            epic,
                            title,
                            tint: tint,
                          ),
                        ),
                      ),
                    ),
                  ),
                  SizedBox(
                    width: WindowMeasure.of(context)(rowMarkWidth),
                    height: WindowMeasure.of(context)(rowActionHeight),
                    child: !foldable
                        ? null
                        : PlainPress(
                            key: ValueKey('tracker-fold-${epic.folder}'),
                            act: Act(
                              OwnerAction.blockFold,
                              what: ActOf.epic,
                              item: epic.number,
                              on: !folded,
                            ),
                            onPressed: () {
                              widget.window.setTrackerFolded(
                                _block(project),
                                epic.number,
                                folded: !folded,
                              );
                            },
                            child: Center(
                              child: BlockFoldMark(
                                folded: folded,
                                color: quiet,
                                centred: true,
                              ),
                            ),
                          ),
                  ),
                ],
              ),
              if (total > 0)
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 3, 4, 2),
                  child: Row(
                    children: [
                      Expanded(
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(1),
                          child: LinearProgressIndicator(
                            key: ValueKey('tracker-epic-bar-${epic.folder}'),
                            value: done / total,
                            minHeight: 2,
                            color: trackerBarDone(theme, tint),
                            backgroundColor: tintedOutline(tint),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        words.trackerEpicCount(done, total),
                        key: ValueKey('tracker-epic-count-${epic.folder}'),
                        style: theme.textTheme.bodySmall
                            ?.merge(trackerPillStyle)
                            .copyWith(color: quiet),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// The title of [epic] with its state on a pill beside the first line, and
  /// under it its lead and its stage (an open epic only), «on its own» after
  /// them for an epic in auto mode, and what is wrong with its folder.
  Widget _epicBody(
    BuildContext context,
    AppLocalizations words,
    TrackerItem epic,
    TextStyle? title, {
    required Color tint,
  }) {
    final theme = Theme.of(context);
    final says = trackerEpicPillText(words, epic);
    // The block's heading said it already, as of a task ([_taskBody]).
    final said =
        !trackerEpicWaits(epic) &&
        switch (trackerEpicState(epic)) {
          TrackerEpicState.open => widget.view.says == TrackerStatus.open,
          TrackerEpicState.working => widget.view.says == TrackerStatus.working,
          TrackerEpicState.closed => false,
        };
    // A closed epic says no stage, as a closed task.
    final stage = epic.closed != null
        ? null
        : trackerStageName(epic, widget.book.list(widget.project)?.workflow);
    final auto = epic.mode == TrackerMode.auto
        ? _autoMark(context, words, epic, tint: tint)
        : null;
    // An open epic's stages as cells, then «on its own»; a closed one says
    // none of them. Its lead is in its card alone (task 245).
    final lead = epic.closed != null
        ? null
        : _underTitle(
            _stageThenAuto(_stageCells(context, epic, stage, tint: tint), auto),
          );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (said)
          TrackerLeadTitle(text: epic.title, style: title)
        else
          Builder(
            builder: (context) => TrackerFirstLineBeside(
              text: epic.title,
              style: title,
              besideWidth: trackerPillWidth(context, says),
              beside: TrackerPill.epic(
                theme,
                words,
                epic,
                onPlate: true,
                tint: tint,
                key: ValueKey('tracker-epic-pill-${epic.number}'),
              ),
            ),
          ),
        ?lead,
        ?_fieldLine(
          context,
          words,
          epic.number,
          null,
          epic.fields,
          tint: tint,
          closed: epic.closed != null,
          epic: true,
        ),
        // Its own open offers wait for the owner, as a task's do: the epic
        // does not close until each is decided (task 167).
        if (epic.waitingOffers.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: TrackerOffersPill(
              key: ValueKey('tracker-epic-offers-pill-${epic.number}'),
              count: trackerToDecide(
                epic,
                _book.list(_project)?.workflow,
                heardLive: _heardLive(epic),
              ),
              onPressed: epic.duplicate || epic.headerBroken
                  ? null
                  : () => _openOffers(epic.number),
            ),
          ),
        if (epic.duplicate)
          _flagLine(
            context,
            words.trackerTwoFolders,
            ValueKey('tracker-two-folders-${epic.folder}'),
          ),
        if (epic.headerBroken)
          _flagLine(
            context,
            words.trackerHeaderBroken,
            ValueKey('tracker-header-broken-${epic.folder}'),
          ),
      ],
    );
  }

  /// [release] as a section of the releases' view, on the ground of an
  /// epic's section: its heading alone. Its tasks stand in their places, loose or in their
  /// epics, and its card lists them where the owner accepts them; a release
  /// only gathers them («Выпуск» of
  /// `docs/records/2026-11-30-tracker-stages-design.md`). It neither folds
  /// nor is carried.
  Widget _release(
    BuildContext context,
    AppLocalizations words,
    TrackerList list,
    TrackerItem release,
  ) {
    final theme = Theme.of(context);
    // The colour of the block of releases a step on, as an epic's section
    // takes its block's ([_epicTint]): a grey section in a coloured block
    // read foreign (task 265).
    final tint = _tintOf(
      context,
      blockPaint(context, widget.view.block).nested,
    );
    final here = _isHere(list.project, release.number);
    return Padding(
      padding: EdgeInsets.only(top: WindowMeasure.of(context).gap(6)),
      child: _hereKeyed(
        here: here,
        number: release.number,
        DecoratedBox(
          key: ValueKey('tracker-release-${release.folder}'),
          decoration: _sectionGround(theme, tint, here: here),
          child: Padding(
            padding: _sectionInside(taskLast: false),
            child: _releaseRow(
              context,
              words,
              list,
              release,
              tint: tint,
              depth: 1,
              framed: false,
            ),
          ),
        ),
      ),
    );
  }

  /// The heading of [release], laid out as an epic's: its number, its name
  /// ([trackerReleaseName]) with its state on a pill beside the first line —
  /// «waits for you» at a gate — and under it its lead, how many tasks it has
  /// ([TrackerList.releaseCount]) and its stage, the stage cut first when
  /// the line is short. With releases off the stage gives way to
  /// «releases off». No button stands on it: under the pointer it hands the
  /// panel its card ([_releaseCard]), on the ground the row stands on, the
  /// block's or its section's ([depth]); a press opens it. In the frame
  /// «here» of its own unless its section wears it ([framed]).
  Widget _releaseRow(
    BuildContext context,
    AppLocalizations words,
    TrackerList list,
    TrackerItem release, {
    required Color tint,
    int depth = 0,
    bool framed = true,
  }) {
    final theme = Theme.of(context);
    _drawnReleases.add(release.folder);
    final shown = _isLit(
      TrackerRows.releaseId(release.folder, widget.view),
      hoveredHere: _epicHovered == release.folder,
    );
    final title = trackerName(
      theme,
      tint,
    )?.copyWith(fontWeight: FontWeight.w600);
    return _here(
      theme,
      list.project,
      framed ? release.number : null,
      Builder(
        builder: (hover) => MouseRegion(
          key: ValueKey('tracker-release-head-${release.folder}'),
          onEnter: (_) {
            _hover(() => _epicHovered = release.folder);
            _handCard(
              hover,
              TrackerRows.releaseId(release.folder, widget.view),
              (context) => _releaseCard(
                release.folder,
                tint: tint,
                ground: tintedGround(theme, tint, depth: depth),
              ),
              (context) => _releaseCardButtons(context, release.folder),
              release.folder,
            );
          },
          onExit: (_) {
            if (_epicHovered == release.folder) {
              _hover(() => _epicHovered = null);
            }
            _left(hover);
          },
          child: DecoratedBox(
            decoration: trackerLitRow(theme, lit: shown),
            child: _RowPress(
              onTap: () => widget.onOpen(release.number),
              child: Padding(
                padding: trackerWordsPadding(context, title),
                child: TrackerNumbered(
                  number: release.number,
                  style: title,
                  tint: tint,
                  // Beside tasks wearing their signs in In progress, its
                  // number in their column (the review of task 245,
                  // finding 5); the Releases block has none.
                  typed: _typed,
                  child: _releaseBody(
                    context,
                    words,
                    list,
                    release,
                    title,
                    tint: tint,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// The name of [release] with its pill beside the first line, then its
  /// lead, its count of tasks and its stage, and what is wrong with its
  /// folder.
  Widget _releaseBody(
    BuildContext context,
    AppLocalizations words,
    TrackerList list,
    TrackerItem release,
    TextStyle? title, {
    required Color tint,
  }) {
    final theme = Theme.of(context);
    final on = list.workflow?.releasesOn ?? false;
    final quiet = smaller(
      theme,
      theme.textTheme.bodySmall,
    )?.copyWith(color: trackerQuiet(theme, tint));
    final stage = trackerStageName(release, list.workflow);
    final (:done, :total) = list.releaseCount(release.number);
    // Its stages as cells, then its count and, releases off, «releases
    // off» in place of the cells: the cells keep their room, the words
    // after them are cut first (task 245; its lead no longer stands here).
    final cells = on ? _stageCells(context, release, stage, tint: tint) : null;
    final count = Text(
      cells == null
          ? words.trackerReleaseCount(total)
          : '· ${words.trackerReleaseCount(total)}',
      key: ValueKey('tracker-release-count-${release.number}'),
      maxLines: 1,
      softWrap: false,
      overflow: TextOverflow.ellipsis,
      style: quiet,
    );
    const gap = 6.0;
    final line = LayoutBuilder(
      builder: (context, constraints) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          // The cells take what they need of the line, the words after them
          // what is left.
          if (cells != null) ...[
            ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: constraints.maxWidth.isFinite
                    ? max(0, constraints.maxWidth - gap)
                    : double.infinity,
              ),
              child: cells,
            ),
            const SizedBox(width: gap),
          ],
          Flexible(child: count),
          if (!on) ...[
            const SizedBox(width: gap),
            Flexible(
              child: Text(
                '· ${words.trackerReleasesOff}',
                key: ValueKey('tracker-release-off-${release.number}'),
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.ellipsis,
                style: quiet,
              ),
            ),
          ],
        ],
      ),
    );

    final says = trackerEpicPillText(words, release);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Builder(
          builder: (context) => TrackerFirstLineBeside(
            text: trackerReleaseName(words, release),
            style: title,
            besideWidth: trackerPillWidth(context, says),
            beside: TrackerPill.epic(
              theme,
              words,
              release,
              onPlate: true,
              tint: tint,
              key: ValueKey('tracker-release-pill-${release.number}'),
            ),
          ),
        ),
        _underTitle(line)!,
        if (release.duplicate)
          _flagLine(
            context,
            words.trackerTwoFolders,
            ValueKey('tracker-two-folders-${release.folder}'),
          ),
        if (release.headerBroken)
          _flagLine(
            context,
            words.trackerHeaderBroken,
            ValueKey('tracker-header-broken-${release.folder}'),
          ),
      ],
    );
  }

  /// The row of [item]: its number and its words, which a press opens. No
  /// button stands on it: under the pointer it hands the panel its card
  /// ([_handCard]) and is lit while the card is open. [inEpic], it stands
  /// in its epic's section, on its ground in [tint].
  Widget _task(
    BuildContext context,
    AppLocalizations words,
    TrackerList list,
    TrackerItem item, {
    required Color tint,
    required TrackerStatus? said,
    bool inEpic = false,
  }) {
    _drawn.add(item.folder);
    final theme = Theme.of(context);
    final lit = _isLit(
      TrackerRows.rowId(item.folder, widget.view),
      hoveredHere: _hovered == item.folder,
    );
    // A closed one is a row as any other, its pill dimmed («Панель» of
    // `docs/records/2026-11-30-tracker-archive-design.md`).
    final title = trackerName(theme, tint);
    final row = DecoratedBox(
      decoration: trackerLitRow(theme, lit: lit),
      child: Padding(
        padding: inEpic ? _inEpicRoom(context) : _rowRoom(context),
        child: _RowPress(
          key: ValueKey('tracker-words-${item.number}'),
          onTap: () => widget.onOpen(item.number),
          child: Padding(
            padding: trackerWordsPadding(context, title),
            child: TrackerNumbered(
              number: item.number,
              style: title,
              typed: _typed,
              type: item.type,
              workflow: _book.list(_project)?.workflow,
              tint: tint,
              child: _taskBody(
                context,
                words,
                item,
                title,
                tint: tint,
                said: said,
              ),
            ),
          ),
        ),
      ),
    );
    final placed = _here(theme, list.project, item.number, row);
    return Builder(
      // By the folder: two folders may carry one number.
      key: ValueKey('tracker-task-slot-${item.folder}'),
      builder: (hover) => MouseRegion(
        key: ValueKey('tracker-row-${item.folder}'),
        onEnter: (_) {
          _hover(() => _hovered = item.folder);
          _handCard(
            hover,
            TrackerRows.rowId(item.folder, widget.view),
            (context) => _card(
              item.folder,
              tint: tint,
              ground: tintedGround(theme, tint, depth: inEpic ? 1 : 0),
            ),
            (context) => _cardButtons(context, item.folder),
            item.folder,
          );
        },
        onExit: (_) {
          if (_hovered == item.folder) _hover(() => _hovered = null);
          _left(hover);
        },
        child: placed,
      ),
    );
  }

  /// The title of [item] with its status pill on the title's first line, and
  /// under it who holds it and the stage it stands at (an open task only),
  /// then «on its own» for one outside an epic in auto mode ([_autoMark]),
  /// and what is wrong with its folder. A closed task is not struck out: its
  /// number, title and pill are dimmed (owner, 2026-11-30).
  ///
  /// With the status [said] by the heading over it, the block's or its
  /// group's, it has no pill: «если задача находится в отложенных, то нет
  /// смысла ставить ей плашку "Отложена". тоже самое с бэклогом, и в работе»
  /// (the owner, task 525). An open task that may go on ([trackerMayGoOn])
  /// says more than its status, and keeps it.
  Widget _taskBody(
    BuildContext context,
    AppLocalizations words,
    TrackerItem item,
    TextStyle? title, {
    required Color tint,
    required TrackerStatus? said,
  }) {
    final theme = Theme.of(context);
    final status = item.shownStatus;
    final closed = trackerIsClosed(item);
    final workflow = widget.book.list(widget.project)?.workflow;
    // A closed task says no stage: its status is the last word.
    final stage = closed ? null : trackerStageName(item, workflow);
    final accepted = trackerAcceptedLast(
      item,
      workflow,
      heardLive: _heardLive(item),
    );
    // A loose task on its own says so, as an epic does; a task of an epic
    // works in the epic's mode, which the epic's row says (task 78 of the
    // tracker). A closed one says no mode: none holds it any more.
    final auto = !closed && item.epic == null && item.mode == TrackerMode.auto
        ? _autoMark(context, words, item, tint: tint)
        : null;
    // Its stages as cells, then «on its own»; the session that holds it is
    // in its card alone (task 245).
    final under = closed
        ? null
        : _underTitle(
            _stageThenAuto(_stageCells(context, item, stage, tint: tint), auto),
          );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (status == null || status == said && !trackerMayGoOn(item))
          TrackerLeadTitle(text: item.title, style: title)
        else
          Builder(
            builder: (context) => TrackerFirstLineBeside(
              text: item.title,
              style: title,
              besideWidth: trackerPillWidth(
                context,
                trackerMayGoOn(item)
                    ? words.trackerMayGoOnPill
                    : trackerPillWords(
                        words,
                        status,
                        accepted: accepted,
                        waits: item.waits,
                      ),
              ),
              // A task whose wait ended with nobody to hear it calls the
              // owner, as one on review does (task 135).
              beside: trackerMayGoOn(item)
                  ? TrackerPill(
                      key: ValueKey('tracker-pill-${item.number}'),
                      words: words.trackerMayGoOnPill,
                      colour: markCalling(theme.brightness),
                      onPlate: true,
                    )
                  : _waitsOpen(
                      item,
                      TrackerPill.status(
                        theme,
                        words,
                        status,
                        accepted: accepted,
                        waits: item.waits,
                        onPlate: true,
                        tint: tint,
                        key: ValueKey('tracker-pill-${item.number}'),
                      ),
                    ),
            ),
          ),
        ?under,
        // The values of its fields marked `row`, on a line of their own
        // over its tags (task 425).
        ?_fieldLine(
          context,
          words,
          item.number,
          item.type,
          item.fields,
          tint: tint,
          closed: item.closed != null,
        ),
        // The review the app runs of it, in a word (task 390); nobody left
        // to run it calls the owner.
        if (trackerReviewRowLine(words, item.reviewRun) case final line?)
          Text(
            line.text,
            key: ValueKey('tracker-review-row-${item.number}'),
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.ellipsis,
            style: smaller(theme, theme.textTheme.bodySmall)?.copyWith(
              color: line.calling
                  ? theme.colorScheme.error
                  : trackerQuiet(theme, tint),
            ),
          ),
        // Its open offers wait for the owner (task 167).
        if (item.waitingOffers.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: TrackerOffersPill(
              key: ValueKey('tracker-offers-pill-${item.number}'),
              count: trackerToDecide(
                item,
                _book.list(_project)?.workflow,
                heardLive: _heardLive(item),
              ),
              onPressed: item.duplicate || item.headerBroken
                  ? null
                  : () => _openOffers(item.number),
            ),
          ),
        ?_tags(context, item.number, item.tags, _shelfOf(item), tint: tint),
        if (item.duplicate)
          _flagLine(
            context,
            words.trackerTwoFolders,
            ValueKey('tracker-two-folders-${item.number}'),
          ),
        if (item.headerBroken)
          _flagLine(
            context,
            words.trackerHeaderBroken,
            ValueKey('tracker-header-broken-${item.number}'),
          ),
      ],
    );
  }

  /// The stages of [item] under its title, [stage] the one it stands on:
  /// every stage of its cycle a cell, as the compact view draws them
  /// ([TrackerStageCells]), the stage now named after them, small as the
  /// row's lines under the title; the stage now calls the owner as the
  /// row's pill does. Why a stage was skipped is read once the pointer
  /// comes over them ([TrackerHeldStages.onPointer]). Cells wider than the
  /// line are cut at its right. None without a stage now; [_stageWord] for
  /// a stage of no cycle, or gone from it (task 245).
  Widget? _stageCells(
    BuildContext context,
    TrackerItem item,
    String? stage, {
    required Color tint,
  }) {
    if (stage == null) return null;
    final workflow = widget.book.list(widget.project)?.workflow;
    final cycle = workflow?.cycleOf(item);
    // A stage gone from the cycle, as when the workflow or the task's kind
    // changed, has no cell: the row names it in a word, as it did before
    // the cells (the review of task 245, finding 3).
    if (cycle == null ||
        cycle.isEmpty ||
        !cycle.any((each) => each.id == item.stage)) {
      return _stageWord(context, item, stage, tint: tint);
    }
    final theme = Theme.of(context);
    final key = item.isEpic
        ? 'tracker-epic-stage-${item.number}'
        : item.isRelease
        ? 'tracker-release-stage-${item.number}'
        : 'tracker-stage-${item.number}';
    final cells = TrackerHeldStages(
      book: widget.book,
      project: widget.project,
      cycle: cycle,
      item: item,
      onPointer: true,
      builder: (reasons) => TrackerStageCells(
        cycle: cycle,
        item: item,
        paint: _paintOf(context, tint),
        plate: tintedGround(theme, tint, depth: 1),
        keyPrefix: key,
        reasons: reasons,
        calling: trackerWaitsForOwner(
          item,
          workflow,
          heardLive: _heardLive(item),
        ),
        nameStyle: smaller(theme, theme.textTheme.bodySmall),
      ),
    );
    // The cells alone, the stage now's two, the gaps between them and the
    // one before the name (the review of task 245, finding 4).
    return TrackerStageCells.cut(cycle.length, cells, key: ValueKey(key));
  }

  /// The [stage] [item] stands at, a quiet word under its title, where its
  /// workflow has no cycle for it to draw as cells ([_stageCells]).
  Widget _stageWord(
    BuildContext context,
    TrackerItem item,
    String stage, {
    required Color tint,
  }) {
    final theme = Theme.of(context);
    return Text(
      stage,
      key: ValueKey(
        item.isEpic
            ? 'tracker-epic-stage-${item.number}'
            : item.isRelease
            ? 'tracker-release-stage-${item.number}'
            : 'tracker-stage-${item.number}',
      ),
      maxLines: 1,
      softWrap: false,
      overflow: TextOverflow.ellipsis,
      style: smaller(
        theme,
        theme.textTheme.bodySmall,
      )?.copyWith(color: trackerQuiet(theme, tint)),
    );
  }

  /// The quiet «on its own» of the row of [item], an epic or a loose task
  /// whose session works on its own, with what that mode means on hover.
  Widget _autoMark(
    BuildContext context,
    AppLocalizations words,
    TrackerItem item, {
    required Color tint,
  }) {
    final theme = Theme.of(context);
    return Tooltip(
      message: words.trackerModeAutoTip,
      child: Text(
        words.trackerModeAutoMark,
        key: ValueKey(
          item.isEpic
              ? 'tracker-epic-mode-${item.folder}'
              : 'tracker-task-mode-${item.number}',
        ),
        maxLines: 1,
        softWrap: false,
        overflow: TextOverflow.ellipsis,
        style: smaller(
          theme,
          theme.textTheme.bodySmall,
        )?.copyWith(color: trackerQuiet(theme, tint)),
      ),
    );
  }

  /// The stage a row [said], then its [auto] «on its own»; either alone
  /// when the other is not there, none without both. The mark is as wide
  /// as its word and the stage has the rest, cut first when short of room;
  /// the mark is cut only on a line too narrow for it alone. Two halves cut
  /// a stage with room left after the short mark: «Провер… сама» on the
  /// panel, task 78's trial.
  Widget? _stageThenAuto(Widget? said, Widget? auto) {
    if (said == null || auto == null) return said ?? auto;
    const gap = 6.0;
    return LayoutBuilder(
      builder: (context, constraints) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(child: said),
          const SizedBox(width: gap),
          ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: constraints.maxWidth.isFinite
                  ? max(0, constraints.maxWidth - gap)
                  : double.infinity,
            ),
            child: auto,
          ),
        ],
      ),
    );
  }

  /// [said] on a line of its own under a title: the stages and «on its
  /// own»; none without it.
  Widget? _underTitle(Widget? said) => said == null
      ? null
      : Padding(
          padding: const EdgeInsets.only(top: 1),
          child: Align(alignment: Alignment.centerLeft, child: said),
        );

  /// What is wrong with a task's folder, on a line under its title.
  Widget _flagLine(BuildContext context, String says, Key key) {
    final theme = Theme.of(context);
    return Text(
      says,
      key: key,
      style: smaller(
        theme,
        theme.textTheme.bodySmall,
      )?.copyWith(color: theme.colorScheme.error),
    );
  }

  /// The row of the item [number] of [project] in the frame «here» while
  /// the centre is at it ([WindowController.trackerHere]), as a session's
  /// row at the Agents (task 125).
  Widget _here(ThemeData theme, String project, int? number, Widget row) =>
      number != null && _isHere(project, number)
      ? HereRowGround(
          key: ValueKey('tracker-here-$number'),
          frame: hereFrame(theme),
          around: true,
          strength: trackerHereTintStrength,
          child: row,
        )
      : row;

  /// Whether the centre is at the item [number] of [project]
  /// ([WindowController.trackerHere]).
  bool _isHere(String project, int number) => widget.window.trackerHere.value
      .contains(trackerTabPath(project, TrackerNumber(number)));

  /// The number of the task of [project] whose tab or page the centre shows
  /// ([WindowController.trackerShown]), which a fold keeps in sight (task
  /// 245); none for another project's or none shown.
  Set<int> _shownHere(String project) {
    final shown = widget.window.trackerShown.value;
    final tab = shown == null ? null : trackerTabOf(shown);
    return switch (tab) {
      (project: final at, ref: TrackerNumber(:final value))
          when at == project =>
        {value},
      _ => const {},
    };
  }

  /// [_here] round the row of archived [row], on its ground lit.
  Widget Function(Widget lit) _archivedHere(
    ThemeData theme,
    TrackerArchiveRow row,
  ) =>
      (lit) => _here(
        theme,
        widget.book.list(widget.project)?.project ?? widget.project,
        row.number,
        lit,
      );

  /// Whether the row or the heading whose card is [id] is lit: the one of
  /// the card open beside the panel ([TrackerRows.cardFor]); with no panel
  /// to hand a card to, under the pointer ([hoveredHere]).
  bool _isLit(String id, {required bool hoveredHere}) {
    if (widget.onHover == null) return hoveredHere;
    return widget.cardFor == id;
  }

  /// Makes [change] to the row or the heading under the pointer: drawn
  /// again only with no panel to hand a card to, the one case it lights by
  /// ([_isLit]); with one, every row of the list was built anew for nothing
  /// on every crossing.
  void _hover(VoidCallback change) =>
      widget.onHover == null ? setState(change) : change();

  /// The pointer came onto [row], the row of a task or the heading of an
  /// epic in [folder]: the panel is handed its [card] as [id] and its
  /// [buttons].
  void _handCard(
    BuildContext row,
    String id,
    WidgetBuilder card,
    List<Widget> Function(BuildContext) buttons,
    String folder,
  ) => widget.onHover?.call(
    id,
    hoverBounds(row),
    card,
    _cardActions(folder, buttons),
  );

  /// The pointer left [row], a task's row or an epic's heading: the panel
  /// is told, and lets the pointer walk to the card.
  void _left(BuildContext row) =>
      widget.onHover?.call(null, hoverBounds(row), null, null);

  /// The [tags] of task [number] under its title, a step smaller, the ones
  /// ticked in the filter of [shelf]'s block lit, each pressed to tick only
  /// it there ([_showTag]); none when it has none.
  Widget? _tags(
    BuildContext context,
    int number,
    List<String> tags,
    TrackerShelf shelf, {
    required Color tint,
  }) {
    if (tags.isEmpty) return null;
    final theme = Theme.of(context);
    return Padding(
      key: ValueKey('tracker-tags-$number'),
      padding: const EdgeInsets.only(top: 1),
      child: TrackerTags(
        tags: tags,
        style: smaller(theme, theme.textTheme.bodySmall),
        colour: trackerQuiet(theme, tint),
        shownColour: theme.colorScheme.primary,
        shown: widget.book.tags(widget.project, shelf: shelf),
        onTag: (tag) => _showTag(tag, shelf),
        keyOf: (tag) => ValueKey('tracker-tag-$number-$tag'),
      ),
    );
  }

  /// The values of the important fields of task [number] of [type] (tasks
  /// 425 and 599), among [values], in the order its type declares them, a
  /// ` · ` between: under its title, as small and quiet as its tags, on as
  /// many lines as they take, so that every one the owner marked shows; a
  /// number among them that opens a page takes a press ([TrackerFieldLine]), the rest is the row's. A value that does
  /// not do for its field stands as written, quieter, after a warning. None
  /// when none has a value: the row is as it was.
  Widget? _fieldLine(
    BuildContext context,
    AppLocalizations words,
    int number,
    TrackerTypeKey? type,
    Map<String, String> values, {
    required Color tint,
    required bool closed,
    bool epic = false,
  }) {
    final shown = trackerFieldsWithValues(
      _book.list(_project)?.workflow,
      type,
      values,
      importantOnly: true,
      epic: epic,
    );
    if (shown.isEmpty) return null;
    final theme = Theme.of(context);
    final style = smaller(
      theme,
      theme.textTheme.bodySmall,
    )?.copyWith(color: trackerQuiet(theme, tint));
    final quiet = trackerQuiet(theme, tint);
    final today = clock.now();
    final search = TrackerSearch(_typedWords);
    return Padding(
      padding: const EdgeInsets.only(top: 1),
      child: TrackerFieldLine(
        textKey: ValueKey('tracker-fields-$number'),
        onAddress: widget.onAddress,
        closed: closed,
        style: style,
        spans: (linked) => [
          for (final (index, (:field, :reading)) in shown.indexed) ...[
            if (index > 0) const TextSpan(text: ' · '),
            if (reading is TrackerFieldBad) ...[
              WidgetSpan(
                alignment: PlaceholderAlignment.middle,
                child: Padding(
                  padding: const EdgeInsets.only(right: 2),
                  child: AgentMark(
                    AgentSign.warning,
                    size: (style?.fontSize ?? 11) - 1,
                    color: quiet,
                  ),
                ),
              ),
              TextSpan(
                style: TextStyle(color: quiet.withValues(alpha: 0.75)),
                children: trackerFoundSpans(
                  reading.raw,
                  search.inField(field, reading.raw, raw: true),
                  brightness: theme.brightness,
                  ink: theme.colorScheme.onSurface,
                ),
              ),
            ] else
              ...linked(
                field,
                trackerFieldShown(
                  field,
                  reading,
                  locale: words.localeName,
                  today: today,
                ),
              ),
          ],
        ],
      ),
    );
  }

  /// The open and closed releases the rows of the archive name, read once
  /// for the list and the archive they are of, not again for every row.
  ({
    TrackerList list,
    TrackerArchiveRows? archive,
    TrackerTaskReleases releases,
  })?
  _releasesRead;

  /// [TrackerTaskReleases.of] [list] and the project's archive.
  TrackerTaskReleases _taskReleases(TrackerList list) {
    final archive = _book.archive(_project);
    if (_releasesRead case final read?
        when identical(read.list, list) && identical(read.archive, archive)) {
      return read.releases;
    }
    final releases = TrackerTaskReleases.of(list, archive);
    _releasesRead = (list: list, archive: archive, releases: releases);
    return releases;
  }

  /// The releases archived task [row] is in, quiet under its title:
  /// «Release: 0.4.0, 0.5.0» (task 420, review 1, finding 3, the owner's
  /// answer to its question 9: every archived task in a release). None in
  /// none, or with releases off.
  Widget? _archivedReleases(
    BuildContext context,
    AppLocalizations words,
    TrackerArchiveRow row, {
    required Color tint,
  }) {
    if (row.releases.isEmpty || row.isRelease) return null;
    final list = _book.list(_project);
    if (list == null || !(list.workflow?.releasesOn ?? false)) return null;
    final theme = Theme.of(context);
    return Padding(
      key: ValueKey('tracker-archived-releases-${row.number}'),
      padding: const EdgeInsets.only(top: 1),
      child: Text(
        words.trackerBarRelease(
          _taskReleases(list).listNames(words, row.releases),
        ),
        style: smaller(
          theme,
          theme.textTheme.bodySmall,
        )?.copyWith(color: trackerQuiet(theme, tint)),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    );
  }

  /// The row of archived task [row] (task 82): its kind's sign, its number
  /// and its title with its pill dimmed, as a closed task's row, and its
  /// releases and its tags. It hands no card: lit under the pointer, a press opens its tab,
  /// where it is put back in the plan or deleted from the archive.
  /// [inEpic] and [said] as a task's ([_task]).
  Widget _archivedTask(
    BuildContext context,
    AppLocalizations words,
    TrackerArchiveRow row, {
    required Color tint,
    required TrackerStatus? said,
    bool inEpic = false,
  }) {
    final theme = Theme.of(context);
    final title = trackerName(theme, tint);
    final status = row.status;
    return _TrackerArchivedRow(
      key: ValueKey('tracker-archived-row-${row.number}'),
      onTap: () => widget.onOpen(row.number),
      inEpic: inEpic,
      placed: _archivedHere(theme, row),
      child: Padding(
        padding: trackerWordsPadding(context, title),
        child: TrackerNumbered(
          number: row.number,
          style: title,
          typed: _typed,
          type: row.type,
          workflow: _book.list(_project)?.workflow,
          tint: tint,
          routine: row.isRoutine
              ? trackerRoutineColour(theme.brightness)
              : null,
          routineKind: row.routineKind,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (status == null || status == said)
                TrackerLeadTitle(text: row.title, style: title)
              else
                Builder(
                  builder: (context) => TrackerFirstLineBeside(
                    text: row.title,
                    style: title,
                    besideWidth: trackerPillWidth(
                      context,
                      trackerPillWords(words, status),
                    ),
                    beside: TrackerPill.status(
                      theme,
                      words,
                      status,
                      onPlate: true,
                      tint: tint,
                      key: ValueKey('tracker-pill-${row.number}'),
                    ),
                  ),
                ),
              ?_fieldLine(
                context,
                words,
                row.number,
                row.type,
                row.fields,
                tint: tint,
                closed: true,
              ),
              ?_archivedReleases(context, words, row, tint: tint),
              ?_tags(
                context,
                row.number,
                row.tags,
                TrackerShelf.archive,
                tint: tint,
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// The heading of closed release [row] (task 82): its number and its
  /// name, quiet, with the pill of a closed release. It hands no card: lit
  /// under the pointer, a press opens its tab, which only reads.
  Widget _archivedRelease(
    BuildContext context,
    AppLocalizations words,
    TrackerArchiveRow row, {
    required Color tint,
  }) {
    final theme = Theme.of(context);
    final title = theme.textTheme.bodySmall?.copyWith(
      fontWeight: FontWeight.w600,
      color: trackerQuiet(theme, tint),
    );
    final says = trackerEpicPillWords(words, TrackerEpicState.closed);
    return Padding(
      padding: EdgeInsets.only(top: WindowMeasure.of(context).gap(6)),
      child: _TrackerArchivedRow(
        key: ValueKey('tracker-archived-release-${row.number}'),
        onTap: () => widget.onOpen(row.number),
        placed: _archivedHere(theme, row),
        child: Padding(
          padding: trackerWordsPadding(context, title),
          child: TrackerNumbered(
            number: row.number,
            style: title,
            tint: tint,
            child: Builder(
              builder: (context) => TrackerFirstLineBeside(
                text: trackerReleaseName(words, row.toItem()),
                style: title,
                besideWidth: trackerPillWidth(context, says),
                beside: TrackerPill(
                  key: ValueKey('tracker-release-pill-${row.number}'),
                  words: says,
                  colour: trackerEpicColour(theme, TrackerEpicState.closed),
                  dim: true,
                  onPlate: true,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// The heading of archived epic [row] (task 82): its number and its title,
  /// quiet, with the pill of a closed epic. It hands no card: lit under the
  /// pointer, a press opens its tab.
  Widget _archivedEpicHead(
    BuildContext context,
    AppLocalizations words,
    TrackerArchiveRow row, {
    required Color tint,
    bool alone = false,
  }) {
    final theme = Theme.of(context);
    final title = theme.textTheme.bodySmall?.copyWith(
      fontWeight: FontWeight.w600,
      color: trackerQuiet(theme, tint),
    );
    final says = trackerEpicPillWords(words, TrackerEpicState.closed);
    return _TrackerArchivedRow(
      key: ValueKey('tracker-archived-epic-head-${row.number}'),
      // Alone, a row of no section (task 136), it wears the frame «here»
      // itself; in its section the section's ground does.
      placed: alone ? _archivedHere(theme, row) : null,
      onTap: () => widget.onOpen(row.number),
      child: Padding(
        padding: trackerWordsPadding(context, title),
        child: TrackerNumbered(
          number: row.number,
          style: title,
          tint: tint,
          // The peak in its section's colour, as a live epic's and an
          // archived task's sign of its kind (the review of task 245,
          // finding 6).
          epic: tint,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Builder(
                builder: (context) => TrackerFirstLineBeside(
                  text: row.title,
                  style: title,
                  besideWidth: trackerPillWidth(context, says),
                  beside: TrackerPill(
                    key: ValueKey('tracker-epic-pill-${row.number}'),
                    words: says,
                    colour: trackerEpicColour(theme, TrackerEpicState.closed),
                    dim: true,
                    onPlate: true,
                  ),
                ),
              ),
              ?_fieldLine(
                context,
                words,
                row.number,
                null,
                row.fields,
                tint: tint,
                closed: true,
                epic: true,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The press on a row's words, live or archived, which opens its item
/// ([onTap]): a button to VoiceOver, all its words its name (task 513).
class _RowPress extends StatelessWidget {
  const _RowPress({super.key, required this.onTap, required this.child});

  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    button: true,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: child,
    ),
  );
}

/// A row that hands no card (task 82), an archived task's, an archived
/// epic's heading or a closed release's: lit under the pointer as a task's row is while its card
/// is open, a press opens it ([onTap]).
class _TrackerArchivedRow extends StatefulWidget {
  const _TrackerArchivedRow({
    super.key,
    required this.onTap,
    this.inEpic = false,
    this.placed,
    required this.child,
  });

  final VoidCallback onTap;

  /// Whether it is an archived task's in its epic's section: its words a
  /// section's inset in ([_TrackerRowsState._inEpicRoom]).
  final bool inEpic;

  /// Round its ground lit: its frame «here».
  final Widget Function(Widget lit)? placed;
  final Widget child;

  @override
  State<_TrackerArchivedRow> createState() => _TrackerArchivedRowState();
}

class _TrackerArchivedRowState extends State<_TrackerArchivedRow> {
  var _lit = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final lit = DecoratedBox(
      decoration: trackerLitRow(theme, lit: _lit),
      child: Padding(
        padding: widget.inEpic
            ? _TrackerRowsState._inEpicRoom(context)
            : _TrackerRowsState._rowRoom(context),
        child: widget.child,
      ),
    );
    return MouseRegion(
      onEnter: (_) => setState(() => _lit = true),
      onExit: (_) => setState(() => _lit = false),
      child: _RowPress(
        onTap: widget.onTap,
        child: widget.placed?.call(lit) ?? lit,
      ),
    );
  }
}

/// Whether [item] is open and the helper writes to it.
bool _open(TrackerItem item) =>
    !trackerIsClosed(item) && !item.duplicate && !item.headerBroken;

/// A piece of the tracker block's rows ([_TrackerRowsState._pieces]).
sealed class _Piece {}

/// A row outside the sections.
final class _RowPiece extends _Piece {
  _RowPiece(this.entry);

  final TrackerRowEntry entry;
}

/// An epic's section keyed [key], of the epic numbered [epic], live or
/// archived: its heading, then its rows.
final class _SectionPiece extends _Piece {
  _SectionPiece(this.key, this.epic, this.entries);

  final String key;
  final int epic;
  final List<TrackerRowEntry> entries;
}

/// What a row of the lazy window shows, as the key it is built under.
Object _rowKey(TrackerRowEntry entry) => switch (entry) {
  TrackerLooseTaskEntry(:final item) => ('task', item.folder),
  TrackerEpicTaskEntry(:final item) => ('task', item.folder),
  TrackerEpicEntry(:final epic) => ('epic', epic.folder),
  TrackerArchivedEpicEntry(:final row) => ('archived epic', row.path),
  TrackerArchivedTaskEntry(:final row) => ('archived', row.path),
  TrackerGroupFoldEntry(:final epic, :final group) => (
    'group',
    epic.folder,
    group,
  ),
};

/// A row of the lazy window, which tells the rows it was built and went:
/// the card of a row scrolled away goes (task 82).
class _BuiltRow extends StatefulWidget {
  const _BuiltRow({
    super.key,
    required this.entry,
    required this.onBuilt,
    required this.onGone,
    required this.child,
  });

  final TrackerRowEntry entry;
  final void Function(State row, TrackerRowEntry entry) onBuilt;
  final void Function(State row) onGone;
  final Widget child;

  @override
  State<_BuiltRow> createState() => _BuiltRowState();
}

class _BuiltRowState extends State<_BuiltRow> {
  @override
  Widget build(BuildContext context) {
    widget.onBuilt(this, widget.entry);
    return widget.child;
  }

  @override
  void dispose() {
    widget.onGone(this);
    super.dispose();
  }
}
