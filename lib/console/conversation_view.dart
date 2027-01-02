import 'dart:async';
import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart'
    show listEquals, mapEquals, setEquals, visibleForTesting;
import 'package:flutter/gestures.dart'
    show
        Drag,
        GestureBinding,
        HitTestResult,
        PointerDeviceKind,
        PointerPanZoomEndEvent,
        PointerPanZoomStartEvent,
        PointerScrollEvent,
        PointerSignalEvent,
        computeHitSlop,
        kPrimaryMouseButton;
import 'package:flutter/rendering.dart' show BoxHitTestResult, RenderProxyBox;
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart' show HardwareKeyboard, KeyEvent;
import 'package:material_ui/material_ui.dart';

import '../app/action_log.dart';
import '../app/formatting.dart';
import '../app/localized_app.dart' show saqlumeDarkTheme, saqlumeTheme;
import '../core/model/agent_session.dart';
import '../core/model/codex_question.dart';
import '../core/model/conversation.dart';
import '../core/model/pending_picker.dart';
import '../core/model/picker_questions.dart';
import '../core/native/native_control.dart';
import '../core/platform/platform_keys.dart';
import '../l10n/app_localizations.dart';
import '../markdown/md_ansi.dart' show MdAnsiColour, mdAnsiInk;
import '../markdown/md_doc.dart';
import '../markdown/md_find_bar.dart' show MdFindBar;
import '../markdown/md_glyphs.dart';
import '../markdown/md_grid_view.dart';
import '../markdown/md_inline.dart' show MdInk, MdRange;
import '../markdown/md_map.dart';
import '../markdown/md_text.dart';
import '../panel/blocks/agents_block.dart'
    show agentStateColour, callingWords, isCalling, sessionMark;
import '../panel/blocks/session_sections.dart' show SessionSectionsScope;
import '../panel/hover_card.dart' show sessionWaitWords;
import '../shared/app_buttons.dart' show PlainPress;
import '../shared/entry_pictures.dart';
import '../shared/whole_commands.dart' show wholeCommands;
import '../tracker/tracker_feed.dart'
    show TrackerActionWord, TrackerPictureSizes;
import '../tracker/tracker_model.dart' show TrackerRef;
import '../tracker/tracker_numbers.dart';
import '../tracker/tracker_page.dart'
    show trackerPictureColumns, trackerPictureFill;
import 'chosen_ways.dart';
import 'codex_question_foot.dart';
import 'console_font.dart';
import 'console_link.dart';
import 'console_palette.dart';
import 'conversation_pins.dart';
import 'drawer_colour.dart' show questionPaint, tasksPaint;
import 'drawer_line.dart' show DrawerLine, DrawerLineColours, drawerLineColours;
import 'header_line.dart' show HeaderLineHold, HeaderLineScope;
import 'held_sends.dart';
import 'permission_presses.dart';
import 'picker_card.dart';
import 'picker_drafts.dart';
import 'sent_prompts.dart';
import 'session_words.dart' show HeldTasks, recommendedSign;
import 'ways_blocked.dart';
import 'words_selection.dart';

/// A session's own conversation, the page of the «История» tab beside its
/// console: the owner's prompts and the agent's answers one after another,
/// in the console's type on its ground, as one markdown text on the grid
/// ([MdGridView]) — chosen, copied and opened as an answer is. The owner's
/// word of 2026-11-12: «сделать свою собственную историю переписки.
/// отдельная живая страница шрифтом консоли. ответы и промпты друг за
/// другом». See `docs/records/2026-11-12-conversation-history-design.md`.
///
/// Live: read again whenever the row's conversation grows
/// ([AgentSession.conversation]), and kept at its end while it is there.
///
/// A page shorter than its place rests on the bottom, the latest entry
/// where a long page keeps it, the room above empty: «пока история
/// небольшая, пусть она прижимается к низу, а не к верху» (the owner's
/// TODO.md, 2026-11-13).
class ConversationView extends StatefulWidget {
  const ConversationView({
    super.key,
    required this.session,
    required this.read,
    required this.links,
    this.place,
    this.onPlace,
    this.ground,
    this.edge,
    this.colours,
    this.tasks,
    this.filter = HistoryFilter.all,
    this.onWhole,
    this.lit,
    this.findAsked,
    this.chosen,
    this.trackerTasks,
    this.heldTasks,
    this.onAnswerPicker,
    this.onDeclinePicker,
    this.onAnswerCodex,
    this.onCodexAnswersBack,
    this.onKeysToPrompt,
    this.pickerDrafts,
    this.pickerKeys,
    this.sent,
    this.tabs,
    this.onConsole,
    this.onAnswerPermission,
    this.onOpenFile,
  });

  final AgentSession session;

  /// Opens a picture of a prompt pressed on the page beside the console, as
  /// the feed of a task opens one (task 405). None, and a press does
  /// nothing.
  final void Function(String path)? onOpenFile;

  /// What hangs from the page's top edge over its text, at its right end,
  /// [DrawerLine.inset] in as the terminal's handle under it: History's
  /// filters, «переверни вкладки верх ногами, что бы они были направлены
  /// в беседу. пустую строку для этого не надо. пусть накладываются на
  /// текст беседы» (the owner's task 225, 2026-12-08). They stood in a row
  /// of their own at the foot of its header till then. Under the find bar
  /// while it is open, its buttons at the same end. The text goes on under
  /// them; at the page's start its blank line over the first entry
  /// ([MdGridView.startLines]), a console's line, is room enough for them.
  /// A match found under them is brought out ([MdGridView.covered]), and a
  /// wheel or a trackpad over them scrolls the page; a press is theirs.
  final Widget? tabs;

  /// Where the prompts the window sent the session wait for the helper to
  /// bring them; [sentPrompts] when not told.
  final SentPrompts? sent;

  /// A press on the question of permission the session waits on, the
  /// page's last entry ([ConversationEntryKind.permission]): shows its
  /// console, as a press on the console's tab does, where the owner answers
  /// it. None, and the press does nothing. The owner's task 195.
  final VoidCallback? onConsole;

  /// Sends the owner's answer to the question of permission the session
  /// waits on, the one at its number among the answers the helper offers
  /// ([PermissionAsk.options]), drawn under the question
  /// ([ConversationEntryKind.permissionAnswers]): whether the guard took
  /// it, null when it did not reach the helper ([AppController
  /// .answerPermission]). None, and the answers are not shown: the
  /// question is answered in the console. The owner on the trial of task
  /// 195: «список с ответом из Беседы, как у пикера».
  final Future<bool?> Function(PermissionAsk ask, int option)?
  onAnswerPermission;

  /// Sends the owner's answers to the picker the session waits on
  /// ([AgentSession.picker]), shown at the foot of the page
  /// ([PickerCard]), null for a question left unanswered; whether the
  /// picker took them, null when they did not reach it. None, and the
  /// picker is not shown.
  final Future<bool?> Function(PendingPicker picker, List<String?> answers)?
  onAnswerPicker;

  /// Takes the picker the session waits on back from it, the owner's Esc on
  /// its card ([PickerCard.onDecline]); whether the picker took it, null
  /// when it did not reach it. None, and Esc does nothing to the card.
  final Future<bool?> Function(PendingPicker picker)? onDeclinePicker;

  /// Sends the owner's answers to a question codex asked while it works on
  /// ([CodexQuestionFoot.onAnswer]). None, codex runs in no terminal of the
  /// window, and its question is only told of.
  final Future<bool?> Function(CodexQuestion question, List<String?> answers)?
  onAnswerCodex;

  /// Has such answers taken back after their card went
  /// ([CodexQuestionFoot.onBack]).
  final bool Function(CodexQuestion question, List<String?> answers)?
  onCodexAnswersBack;

  /// Gives the keys to the prompt under the page, a question of codex's
  /// folded or answered.
  final VoidCallback? onKeysToPrompt;

  /// Where the picker's card keeps what the owner marked and typed over a
  /// restart of the window ([PickerCard.drafts]).
  final PickerDrafts? pickerDrafts;

  /// Asks the picker's card to take the keys ([PickerCard.keys]).
  final PickerKeys? pickerKeys;

  /// The tasks of the tracker of the session's project: a task's number
  /// the agent or the owner wrote, `#12`, stands as a link to its tab, ⌘-clicked, the
  /// number alone, read by the page's own Markdown ([MdNumberLinks]).
  /// None, and `#12` stays as it is.
  final ConversationTasks? trackerTasks;

  /// The tracker's tasks the session holds: a file's name the agent wrote
  /// alone, as `requirements.md` after `put_file`, is read from their
  /// folders ([MdGridView.taskFolders]) before the session's folder. The
  /// owner's task 86: «сессия может в своём ответе сослаться на файл из
  /// своей задачи. но этот файл не открывается по нажатию».
  final HeldTasks? heldTasks;

  /// Which entries the page shows: «добавить в Историю фильтрацию» (the
  /// owner's TODO.md, 2026-11-16).
  final HistoryFilter filter;

  /// A click on an entry of a page that shows only some: told where it
  /// stands in the source of the whole conversation's page, for its holder
  /// to show it there; a picker's answer pressed in the header, with its
  /// question and the other answers. «при нажатии открывать это место в Истории»
  /// (the owner, 2026-11-16). A double click chooses a word, as anywhere:
  /// the click waits out the Mac's own wait of one
  /// ([NativeControl.doubleClickInterval]), none when it is not told.
  final ValueChanged<MdRange>? onWhole;

  /// Where the entry to light up as the page opens stands, in the source of
  /// the page: the one [onWhole] of a filtered page opened it at, lit
  /// as an entry the map takes the page to. «из minimap загорается, а если
  /// нажать из Промптов, то не загорается» (the owner, 2026-11-18). Taken
  /// as the page is made; a later one lights nothing.
  final MdRange? lit;

  /// Set when the page is to open its find bar: Command-F in the console
  /// under it, through the History drawer. The page lets it go as it opens
  /// the bar, as soon as it has entries to find in: a page just opened
  /// reads them first.
  final ValueNotifier<bool>? findAsked;

  /// Where what the page chooses goes ([MdGridView.chosen]): set, the page
  /// takes no keys, and the console under it copies what it has chosen.
  final MdGridChosen? chosen;

  /// The colour of the map's stroke under the pointer, when its holder
  /// says: the History drawer's line. Otherwise the console's text. It
  /// framed the part in sight too, until the map took the window of the
  /// History 2 of then, «окно в карте сделай как в истории 2» (the owner,
  /// 2026-11-26).
  final Color? edge;

  /// History's colours, from its menu: a prompt's band and words.
  /// Otherwise the panels' ground and the console's words.
  final DrawerLineColours? colours;

  /// The colours of the tasks and their steps, from History's menu:
  /// their words on the page, duller ([historyTaskWords]), and their
  /// strokes on the map: «в
  /// обычной истории цвета Задач и Сейчас и разделительной линии сделай как
  /// в Истории 2 из настройки», then «убери жирный. добавь цвета фона.
  /// сделай цвета как в Истории 2. это касается задачи, сейчас и промптов.
  /// ответы не трогай» (the owner, 2026-11-23). The palette's green with
  /// none ([tasksPaint]), since task 115.
  final DrawerLineColours? tasks;

  /// What the page is drawn on, when its holder says: the History drawer's
  /// own, the window status bar's. Otherwise the console's ground.
  final Color? ground;

  /// The conversation the helper keeps under a key; null when it could not
  /// say.
  final Future<List<ConversationEntry>?> Function(String key) read;

  final ConsoleLinks links;

  /// Where the owner left the page scrolled up: the source offset at its
  /// top, from [onPlace]; null for a page at its end, which follows it.
  final int? place;

  /// Told the source offset at the top while the page is scrolled up, and
  /// null when it is at its end again. The owner's word of 2026-11-12:
  /// «если история сдвинута наверх, то сохранять позицию в истории».
  final ValueChanged<int?>? onPlace;

  @override
  State<ConversationView> createState() => _ConversationViewState();
}

/// The tasks of a tracker, for a conversation's page to link by number
/// ([ConversationView.trackerTasks]); told when the numbers it knows may
/// have changed.
abstract interface class ConversationTasks implements Listenable {
  /// Which numbers the tracker knows now: another value when one comes or
  /// goes, the archive's read too, not when a title changes; null before
  /// the tracker is read.
  Object? get revision;

  /// The title of task [number], live or archived, or null for a number
  /// the tracker does not have.
  String? titleOf(int number);

  /// The names a number or a routine's key may stand after: the tracker's
  /// own project and the others the helper knows (task 527).
  List<MdLinkName> get names;

  /// Opens the tab of [item], of the project at the path [project] when a
  /// link names one ([trackerItemOfAddress]).
  void open(TrackerRef item, {String? project});

  /// Whether the tracker has a routine of [key], live or closed (task 426).
  bool knowsRoutine(String key);
}

class _ConversationViewState extends State<ConversationView> {
  /// The conversations read last, by their keys, the newest last: a page
  /// opened again shows what it showed at once, while it reads again.
  static final _readLast = <String, List<ConversationEntry>>{};

  /// How many conversations [_readLast] keeps.
  static const _kept = 6;

  late var _entries =
      _readLast[widget.session.conversation?.key] ??
      const <ConversationEntry>[];

  /// Where [sentPrompts] keeps the prompts sent to the session.
  String get _sentKey => sentKeyOf(widget.session);

  /// The sends at the foot of the page. A picker's entries stay in place
  /// after delivery until the transcript brings an answered question.
  List<ConversationEntry> get _held => [
    for (final send in heldSends.sentPickers(widget.session.id))
      ..._entriesOf(send),
    for (final send in heldSends.of(widget.session.id)) ..._entriesOf(send),
  ];

  Timer? _heldTimer;
  Map<ConversationEntry, String> _pageHeld = const {};

  /// The digit each counting send's count line shows now, by its entry
  /// ([_heldAside]): drawn over the page's own `3` ([MdGridView.swaps]),
  /// the page not made anew each second.
  Map<ConversationEntry, int> _heldDigits = const {};

  /// [_heldDigits] at their offsets in the page shown.
  Map<int, String> _swaps = const {};

  /// Each send has its own deadline. Wake only at the next change of
  /// digit or expiry of an answer still ahead of the transcript.
  Map<ConversationEntry, String> _heldAside(AppLocalizations words) {
    _heldTimer?.cancel();
    _heldDigits = const {};
    if (widget.filter == HistoryFilter.tasks) return const {};
    final labels = Map<ConversationEntry, String>.identity();
    final digits = Map<ConversationEntry, int>.identity();
    final now = heldSends.clock();
    DateTime? next;
    void wake(DateTime at) {
      if (next == null || at.isBefore(next!)) next = at;
    }

    for (final send in heldSends.of(widget.session.id)) {
      final String label;
      switch (heldSends.stateOf(send)) {
        case HeldState.waiting:
          label = words.agentStateCompacting;
        case HeldState.counting:
          final digit = send.digit(now);
          // Always 3 in the page's text: the digit of now is drawn over it.
          label = '3';
          digits[_entriesOf(send).last] = digit;
          if (digit > 1) wake(send.due.subtract(send.step * (digit - 1)));
        case null:
          continue;
      }
      // Quiet all; the count and Esc right under the last of them, the
      // answer of a picker's pair: «счётчик слишком далеко. его не видно.
      // нужно ровно под отправленным текстом. и тогда лучше дописать про
      // Esc, чтобы они вместе были» (the owner, task 330's trial).
      final entries = _entriesOf(send);
      for (final entry in entries) {
        labels[entry] = identical(entry, entries.last)
            ? words.conversationHeldUnder(label)
            : '';
      }
    }
    for (final send in heldSends.sentPickers(widget.session.id)) {
      wake(send.due.add(HeldSends.pickerKept));
    }
    _heldDigits = digits;
    if (next case final at?) {
      // Timers truncate to milliseconds. Round up so a fractional third
      // never wakes the page just before the digit changes.
      final micros = at.difference(now).inMicroseconds;
      _heldTimer = Timer(
        Duration(milliseconds: (micros + 999) ~/ 1000),
        _sentChanged,
      );
    }
    return labels;
  }

  SentPrompts get _book => widget.sent ?? sentPrompts;

  /// [_entries] with the window's ways to go on after an error that ended a
  /// turn ([_given]), after them the prompts the window sent the session
  /// that the helper has not brought yet ([sentPrompts]): «ставь сразу, а
  /// потом уже проверяй» (the owner's task 99), and last the question of
  /// permission it waits on ([_permission]). [_given]'s entries themselves with
  /// none sent and no question.
  ///
  /// The sends held a few seconds ([_held]) stand after the ones sent:
  /// sent at their time, each is where it stood.
  List<ConversationEntry> get _all {
    final given = _given.entries;
    final sent = _book.of(_sentKey);
    final held = _held;
    final asked = _permission;
    final answers = asked == null ? null : _permissionAnswers?.entry;
    if (sent.isEmpty && held.isEmpty && asked == null) return given;
    if (!identical(_allOf, given) ||
        !identical(_allSent, sent) ||
        !listEquals(_allHeld, held) ||
        !identical(_allAsked, asked) ||
        !identical(_allAnswers, answers)) {
      _allOf = given;
      _allSent = sent;
      _allHeld = held;
      _allAsked = asked;
      _allAnswers = answers;
      _allEntries = List.unmodifiable([
        ...withSent(given, [for (final each in sent) each.entry]),
        ...held,
        ?asked,
        ?answers,
      ]);
    }
    return _allEntries;
  }

  List<ConversationEntry> _allHeld = const [];

  /// The words of the answers to a question of permission, in the page's
  /// language, set as it is built; none before the first build.
  PermissionAnswerWords? _answerWords;

  /// The answers to the question of permission the session waits on, as
  /// the page's entry under it ([permissionAnswersLines]), and how they
  /// look: none while the question has none to give — the guard does not
  /// hold it, or no press on them stays —, or with no way to send them.
  /// Made again only when the question, the press on it or the words
  /// change.
  ({ConversationEntry entry, PermissionAnswersLook look})?
  get _permissionAnswers {
    final ask = widget.session.permissionAsk;
    final words = _answerWords;
    if (ask == null ||
        words == null ||
        widget.onAnswerPermission == null ||
        widget.session.picker != null) {
      return null;
    }
    final press = permissionPresses.of(widget.session.id, ask);
    final options = ask.options ?? press?.options;
    if (options == null) return null;
    if (_answersOf != ask ||
        !identical(_answersPress, press) ||
        _answersBy != words) {
      _answersOf = ask;
      _answersPress = press;
      _answersBy = words;
      final look = (
        chosen: switch (press?.outcome) {
          PermissionPressOutcome.sent ||
          PermissionPressOutcome.taken => press!.chosen,
          _ => null,
        },
        // Pressed again only while the helper offers them, and none is
        // chosen: «первый ответ выигрывает».
        pressable: ask.options != null && !(press?.settled ?? false),
        note: switch (press?.outcome) {
          PermissionPressOutcome.late => words.late,
          PermissionPressOutcome.failed => words.notSent,
          _ => null,
        },
        failed: press?.outcome == PermissionPressOutcome.failed,
      );
      _answersMade = (
        entry: ConversationEntry(
          kind: ConversationEntryKind.permissionAnswers,
          text: permissionAnswersLines(options, words).join('\n'),
          at: ask.at,
        ),
        look: look,
      );
    }
    return _answersMade;
  }

  PermissionAsk? _answersOf;
  PermissionPress? _answersPress;
  PermissionAnswerWords? _answersBy;
  ({ConversationEntry entry, PermissionAnswersLook look})? _answersMade;
  ConversationEntry? _allAnswers;

  /// How the page draws the answers to the question of permission: by
  /// their entry, the one of [_permissionAnswers].
  Map<ConversationEntry, PermissionAnswersLook> get _answersLooks {
    final made = _allAnswers == null ? null : _answersMade;
    return made == null || !identical(made.entry, _allAnswers)
        ? const {}
        : {made.entry: made.look};
  }

  void _pressesChanged() {
    if (mounted) setState(() {});
  }

  /// The words of the question of permission's line, in the page's
  /// language, set as it is built; none before the first build.
  String Function(String tool)? _askWords;

  /// The question of permission the session waits on, as the page's entry
  /// ([permissionAskText]): none while none stands, and none while the
  /// picker's card stands under the page — its question is the card's.
  /// Made again only when the question or its words change.
  ConversationEntry? get _permission {
    final ask = widget.session.permissionAsk;
    final words = _askWords;
    if (ask == null || words == null || widget.session.picker != null) {
      return null;
    }
    if (_askedOf != ask || _askedBy != words) {
      _askedOf = ask;
      _askedBy = words;
      _askedEntry = ConversationEntry(
        kind: ConversationEntryKind.permission,
        text: permissionAskText(ask, words),
        at: ask.at,
      );
    }
    return _askedEntry;
  }

  PermissionAsk? _askedOf;
  String Function(String tool)? _askedBy;
  ConversationEntry? _askedEntry;

  /// The words of the window's ways to go on after an error, in the page's
  /// language, set as it is built: «продолжи», recommended, and «повтори»;
  /// and what it says of a turn Claude Code cut ([turnCutsInPlace]), on a
  /// refused permission and on anything else of its own. None before the
  /// first build, and no ways.
  ({String goOn, String again, String cutByPermission, String cutByClaude})?
  _failureWords;

  /// [_entries] with each turn Claude Code cut said in the page's language
  /// ([turnCutsInPlace]), and with the window's ways to go on under each
  /// error that ended a turn, and which entries those are ([failureWaysIn]),
  /// the session's latest list under the error it was given after; made
  /// again only when the entries, the words or that list change: in another
  /// language, the cuts read before say it in its words too (task 344).
  ({
    List<ConversationEntry> entries,
    Map<ConversationEntry, List<String>> windowWays,
  })
  get _given {
    final words = _failureWords;
    if (words == null) return (entries: _entries, windowWays: const {});
    final latest = latestWaysOf(widget.session);
    if (!identical(_givenOf, _entries) ||
        _givenBy != words ||
        _givenLatest?.at != latest?.at ||
        !listEquals(_givenLatest?.ways, latest?.ways)) {
      _givenOf = _entries;
      _givenBy = words;
      _givenLatest = latest;
      _givenWays = failureWaysIn(
        turnCutsInPlace(
          _entries,
          words: (kind) => kind == turnCutByPermission
              ? words.cutByPermission
              : words.cutByClaude,
        ),
        ways: [words.goOn, words.again],
        recommended: [words.goOn],
        latest: latest,
      );
    }
    return _givenWays;
  }

  List<ConversationEntry>? _givenOf;
  ({String goOn, String again, String cutByPermission, String cutByClaude})?
  _givenBy;
  LatestWays? _givenLatest;
  ({
    List<ConversationEntry> entries,
    Map<ConversationEntry, List<String>> windowWays,
  })
  _givenWays = (entries: const [], windowWays: const {});

  /// Which of the ways to go on of [entry] wear a star and which a pencil
  /// ([waySigns]).
  ({List<String> recommended, List<String> drafts}) _signsOf(
    ConversationEntry entry,
  ) {
    final summary = widget.session.summary;
    return waySigns(
      entry,
      windowWays: _given.windowWays,
      recommended: summary?.recommended ?? const [],
      drafts: summary?.drafts ?? const [],
    );
  }

  List<ConversationEntry>? _allOf;
  List<SentPrompt>? _allSent;
  ConversationEntry? _allAsked;
  List<ConversationEntry> _allEntries = const [];

  /// Wakes the page when a prompt sent is due to be said lost
  /// ([SentPrompts.lost]).
  Timer? _lostTimer;

  /// When the last read the page took up began ([_read]), and of which
  /// place in [sentPrompts]: the helper's word of that moment of that
  /// conversation. A prompt sent is said lost only by a read of its own
  /// conversation begun once it was due ([_freshFor]): one process of codex
  /// goes from thread to thread under one page.
  DateTime? _readAt;
  String? _readKey;

  /// How many reads [_read] has asked and not had answered: while one is
  /// out, the page waits for it before it asks again for the prompts sent
  /// ([_wakeForLost]).
  var _reading = 0;

  /// After a read that failed, no read for the prompts sent before this
  /// ([_lostRetry]).
  DateTime? _retryAt;

  /// How soon the page reads again for the prompts sent after a read that
  /// failed.
  static const _lostRetry = Duration(seconds: 5);

  /// [ConversationView.lit] as the page was made.
  late final _litOnOpen = widget.lit;

  /// [_litOnOpen] until its entry is brought to the top ([_placeLit]), a
  /// few frames: the page lays out what is near sight first.
  late int? _litToPlace = widget.lit?.start;
  var _litPlaces = 3;

  /// Whether the conversation has been read since the view was made: till
  /// then the page is of the entries last read of it, which may be others.
  var _readDone = false;

  /// Whether the last read came back with nothing to say: the helper went
  /// away under it. The next snapshot reads it again ([didUpdateWidget]).
  var _readFailed = false;

  /// The entries [ConversationView.filter] shows, of [_shownOf].
  List<ConversationEntry> _shown = const [];
  List<ConversationEntry>? _shownOf;
  HistoryFilter? _shownBy;

  /// The prompts of [entries] the agent answered the prompt before them, or
  /// asked a picker's question after it: a page that leaves the agent's
  /// words out keeps them apart.
  static Set<ConversationEntry> _answeredIn(List<ConversationEntry> entries) {
    final answered = Set<ConversationEntry>.identity();
    var since = false;
    for (final entry in entries) {
      switch (entry.kind) {
        case ConversationEntryKind.answer ||
            ConversationEntryKind.interim ||
            ConversationEntryKind.aside ||
            ConversationEntryKind.message ||
            ConversationEntryKind.question ||
            ConversationEntryKind.unanswered ||
            ConversationEntryKind.failure ||
            ConversationEntryKind.cut:
          since = true;
        case ConversationEntryKind.prompt:
          if (since) answered.add(entry);
          since = false;
        case ConversationEntryKind.decision ||
            ConversationEntryKind.task ||
            ConversationEntryKind.now ||
            ConversationEntryKind.suggestions ||
            ConversationEntryKind.permission ||
            ConversationEntryKind.permissionAnswers:
          break;
      }
    }
    return answered;
  }

  List<ConversationEntry> _filtered() {
    final filter = widget.filter;
    final all = _all;
    if (!identical(_shownOf, all) || _shownBy != filter) {
      _shownOf = all;
      _shownBy = filter;
      _shown = filter == HistoryFilter.all
          ? all
          : [
              for (final entry in all)
                if (filter.shows(entry.kind)) entry,
            ];
    }
    return _shown;
  }

  /// The page of [_entries], made again only when they change or the day
  /// does: a long conversation's took a good part of a frame, and the page
  /// is built again with each snapshot of the session.
  ({String text, List<MdFrame> frames})? _made;
  List<ConversationEntry>? _pageOf;
  DateTime? _pageDay;
  Locale? _pageLocale;

  /// The ways to go on the page was made with: chosen, and whether the
  /// agent was at work ([conversationPage]).
  Set<String>? _pageChosen;
  Set<String> _pageBlocked = const {};
  bool? _pageWorking;
  List<String>? _pageRecommended;
  List<String>? _pageDrafts;
  List<String>? _pageLatest;

  /// The tasks' [ConversationTasks.revision] the grid was last given.
  Object? _gridTasks;

  /// The prompts sent the page was made saying lost.
  List<ConversationEntry>? _pageLost;

  /// Counts the layouts of a page that says prompts lost, or said them
  /// before: the tips at their marks ([_lostTips]) stand where its lines
  /// do once it is laid out.
  final _lostLaid = ValueNotifier(0);

  /// Where a place in the page before [_made] stands in it, for the grid
  /// to keep what is at its top ([MdGridView.moved]).
  int Function(int source)? _carry;

  /// The place told [ConversationView.onPlace] last; null at the end, or
  /// before any was told.
  int? _told;

  /// Where each conversation's page was left scrolled up, by its key and
  /// filter, as [_told] and the place it was in that page: opened again at
  /// that place, the page finds the same words in what it is now, its
  /// signs changed meanwhile ([_placeOpened]).
  static final _placesLeft =
      <(String, HistoryFilter), ({int told, ConversationPlace place})>{};

  /// How many pages [_placesLeft] keeps, the last left: the window keeps a
  /// place for each conversation, and one past these opens at the offset
  /// alone.
  static const _placesKept = 32;

  /// [ConversationView.place] in the page the grid is made with
  /// ([_placeOpened]), once found.
  int? _openedAt;
  var _openFound = false;

  /// Whether the grid has told a place, or the end, since the page opened:
  /// [ConversationView.place] is then in the page as it is now.
  var _placeTold = false;

  /// [ConversationView.place] in [page], the page of [shown]: where the
  /// page left there ([_placesLeft]) has the same words now.
  int? _placeOpened(
    ({String text, List<MdFrame> frames}) page,
    List<ConversationEntry> shown,
  ) {
    if (_placeTold) return widget.place;
    if (_openFound) return _openedAt;
    _openFound = true;
    final place = widget.place;
    final key = widget.session.conversation?.key;
    final left = key == null ? null : _placesLeft[(key, widget.filter)];
    return _openedAt = place != null && left != null && left.told == place
        ? conversationPlaceIn(_cameIn(left.place), page, shown) ?? place
        : place;
  }

  /// [place] at the helper's prompt that brought the sent one it stood on,
  /// or stood under ([SentPrompts.cameAs]).
  ConversationPlace _cameIn(ConversationPlace place) => (
    entry: _book.cameAs(place.entry) ?? place.entry,
    above: switch (place.above) {
      final above? => _book.cameAs(above) ?? above,
      null => null,
    },
    index: place.index,
    words: place.words,
    at: place.at,
  );

  /// Which `#N` of [page] its Markdown makes a link, while the tracker is
  /// read: a number the tracker knows, to its task's tab, in the agent's
  /// words, its tasks and its steps, and in the owner's prompts and the
  /// ways to go on but for a command, `!echo '#12'` ([conversationPage]'s
  /// `numbered`, the owner's tasks 295 and 622). Its key is
  /// the tracker's, its numbers' and the page's: the same answer for the
  /// same key.
  MdNumberLinks? _numbersOf(String page) =>
      _numberLinks(page, within: _numberedRange(_madeNumbered));

  /// The links to the tasks the tracker knows, in the words of [page], those
  /// [within] gives a range, a project's name its number's alone; null
  /// before the tracker is read.
  MdNumberLinks? _numberLinks(
    Object? page, {
    (int, int)? Function(int source)? within,
  }) => switch (widget.trackerTasks) {
    final tasks? => switch (tasks.revision) {
      final known? => MdNumberLinks(
        (number) =>
            tasks.titleOf(number) == null ? null : trackerTaskAddress(number),
        routine: (key) =>
            tasks.knowsRoutine(key) ? trackerRoutineAddress(key) : null,
        names: tasks.names,
        at: within == null ? null : (source) => within(source) != null,
        together: within == null
            ? null
            : (name, number) => within(name) == within(number),
        key: (tasks, known, page),
      ),
      null => null,
    },
    null => null,
  };

  /// Whether [address] is a task's or a routine's, for [_openTask] to open;
  /// null with no tracker.
  bool Function(String address)? get _ownsAddress => widget.trackerTasks == null
      ? null
      : (address) => trackerItemOfAddress(address) != null;

  void _openTask(String address) {
    if (trackerItemOfAddress(address) case (:final item, :final project)?) {
      widget.trackerTasks?.open(item, project: project);
    }
  }

  /// The ranges [conversationPage] said the numbers link in, the made
  /// page's.
  List<(int, int)> _madeNumbered = const [];

  /// The one of [ranges] that holds an offset of the page.
  static (int, int)? Function(int source) _numberedRange(
    List<(int, int)> ranges,
  ) => (source) {
    var low = 0;
    var high = ranges.length;
    while (low < high) {
      final middle = (low + high) >> 1;
      if (ranges[middle].$2 <= source) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    return low < ranges.length && ranges[low].$1 <= source ? ranges[low] : null;
  };

  void _tasksChanged() {
    if (mounted && widget.trackerTasks?.revision != _gridTasks) {
      setState(() {});
    }
  }

  void _chose() {
    if (!mounted) return;
    if (_chosenNow() != _pageChosen ||
        !setEquals(_blockedNow(), _pageBlocked)) {
      setState(() {});
    }
    // Under a still pointer a spent way, drawn alike blocked or not, may
    // take a press no longer, or again.
    _readUnderAgain();
  }

  /// The ways of the page's lists, spent or not, that take no press now,
  /// with Command neither ([waysBlocked]): drawn fainter than the chosen
  /// ones ([MdInk.off]). They change as the field is written into first or
  /// emptied, not with each letter.
  Set<String> _blockedNow() {
    final blocked = waysBlocked(widget.session.id);
    if (blocked == WaysBlocked.none) return const {};
    return {
      for (final entry in _all)
        if (entry.kind == ConversationEntryKind.suggestions)
          for (final way in entry.text.split('\n'))
            if (blocked.blocks(way)) way.trim(),
    };
  }

  /// The list [ways], an entry of ways to go on, is of, as [chosenWays]
  /// keys them: the error's under it for the window's own ways
  /// ([windowWaysList]); for the session's, its latest list's time
  /// (`SessionSummary.suggestionsAt`), as the field under the console keys
  /// it, when they are that list ([_ofLatestList]), and their own time
  /// else ([_sessionWaysList]): a way of a list spent long since, chosen
  /// with Command, left the same words of the latest list quiet (the review
  /// of task 208).
  Object? _listOf(ConversationEntry ways) {
    if (_given.windowWays.containsKey(ways)) return windowWaysList(ways.at);
    final summary = widget.session.summary;
    final latest = summary?.suggestionsAt;
    return latest != null && _ofLatestList(ways, summary!.suggestions)
        ? latest
        : _sessionWaysList(ways.at);
  }

  /// Whether the session's ways [ways] are its latest list, [latest]: the
  /// conversation keeps no list's time, the entry has the time of the answer
  /// it stands under, said before or after the list was given. They are when
  /// they are the session's last ways, the window's left aside, after the
  /// owner's last prompt, and say [latest]'s words. Any ways before them are
  /// a list of their own, in the same words too: taken for the latest, a way
  /// of a list of the turn before chosen with Command left the latest's
  /// quiet (the review of task 208, round 2), and so did one of a turn the
  /// scheduler fired, whose prompt the conversation leaves out (round 3).
  bool _ofLatestList(ConversationEntry ways, List<String> latest) {
    List<String> said(Iterable<String> lines) => [
      for (final line in lines)
        if (line.trim().isNotEmpty) line.trim(),
    ];
    final words = said(latest);
    if (words.isEmpty) return false;
    final all = _all;
    final window = _given.windowWays;
    for (var index = all.length - 1; index >= 0; index--) {
      final each = all[index];
      if (_spendsWays(each)) return false;
      if (each.kind != ConversationEntryKind.suggestions ||
          window.containsKey(each)) {
        continue;
      }
      return identical(each, ways) &&
          listEquals(said(each.text.split('\n')), words);
    }
    return false;
  }

  /// The ways chosen of the latest ways to go on, the only ones to be
  /// chosen ([waysSpent]): of the window's under an error, their own, not
  /// those chosen under an error before (the review of task 208, finding
  /// 1: both lists were the session's, its latest, and the fresh one stood
  /// chosen already).
  Set<String> _chosenNow() =>
      chosenWays.of(widget.session.id, list: _shownList());

  /// The list whose chosen ways the page shows ([_chosenNow]), as
  /// [chosenWays] keys them.
  Object? _shownList() {
    final all = _all;
    for (var index = all.length - 1; index >= 0; index--) {
      // Past the owner's prompt every list is spent: whose chosen ways
      // the page is given does not matter.
      if (_spendsWays(all[index])) break;
      if (all[index].kind == ConversationEntryKind.suggestions) {
        return _listOf(all[index]);
      }
    }
    return widget.session.summary?.suggestionsAt;
  }

  /// The list a way of [ways] pressed on the page is chosen of: [_listOf],
  /// kept apart as spent ([spentWaysList]) unless the page or the field
  /// under the console shows its chosen ways. Four ways of spent lists
  /// chosen with Command pushed the one chosen under an error out of the
  /// lists kept, and it stood fresh again (the review of task 208, round
  /// 2).
  Object? _pressedListOf(ConversationEntry ways) {
    final list = _listOf(ways);
    return list == _shownList() || list == widget.session.summary?.suggestionsAt
        ? list
        : spentWaysList(list);
  }

  /// The latest question asked: an answer to an earlier one that comes
  /// after it is let go.
  var _asked = 0;

  /// Whether nothing but the room under the agent's state is out of sight
  /// under the page ([MdGridView.onRoomEnd]): no button to take it down.
  late var _atRoomEnd = widget.place == null;

  final _grid = GlobalKey<MdGridViewState>();

  /// Counts the page's scrolls, for its map to follow them.
  final _moved = ValueNotifier(0);

  /// Where the page's text ended as the agent's state was placed last.
  ({double top, double bottom, Size cell})? _stateUnder;

  /// Whether [_placeState] is asked for the end of this frame.
  var _stateAsked = false;

  /// Asks for the agent's state to be placed again after this frame, if the
  /// text ends elsewhere than it was placed by. The state is built with the
  /// page, before the grid is laid out: a page drawn anew has no layout
  /// then, and one of as many lines as before moves nothing that would tell.
  /// The tracker's list come after the conversation, whose `#80` became a
  /// link, left no state on the page till the session's next change.
  void _placeState() {
    if (_stateAsked) return;
    _stateAsked = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _stateAsked = false;
      if (mounted && _grid.currentState?.textBottom != _stateUnder) {
        _moved.value++;
      }
    });
  }

  /// How the prompts' pictures are laid out (task 405): [_pictureFit] the
  /// columns of the page and the lines a picture stands in at most, as last
  /// laid out, null before; [_pageFit] what the page was made for; and
  /// where each prompt's pictures stand on it, by its place.
  final _pictureLayout = EntryPictureLayout(TrackerPictureSizes());
  ({int columns, int tallest})? _pictureFit;
  ({int columns, int tallest})? _pageFit;
  var _pagePictures = <int, ({int columns, int rows})>{};

  /// The page dragged by a trackpad's pan over a picture.
  Drag? _panning;

  /// Whether the grid's find bar is open: an entry brought to the top
  /// stands under it.
  final _finding = ValueNotifier(false);

  /// How far down [ConversationView.tabs] hang: under the find bar where it
  /// stands over them, at the page's top; from the top else, a short page's
  /// bar standing over its text, lower ([_placeTabs]).
  final _tabsTop = ValueNotifier(0.0);

  /// The header each entry of the whole conversation has over it, the
  /// entries it was made of, and each one's place among them.
  var _sections = ConversationSections.empty;
  List<ConversationEntry>? _sectionsOf;
  var _places = Map<ConversationEntry, int>.identity();

  /// The header's words as wide as the page; null before it is laid out.
  ConversationPinWords? _pinWords;

  /// The header stuck over the page now ([conversationStuck]).
  final _pins = ValueNotifier(_noPins);
  static const _Pins _noPins = (
    words: null,
    stuck: ConversationStuck.none,
    rows: [],
  );

  /// Whether its rule is dragged: its rows stay as they were till it is let
  /// go. The page grows and shrinks at its top meanwhile, other entries come
  /// there, and with a row more or less the rule left the pointer.
  var _pinsHeld = false;

  /// [hold], with the header's rows held for as long as its rule is dragged.
  HeaderLineHold _holdPins(HeaderLineHold hold) {
    void letGo() {
      if (!mounted || !_pinsHeld) return;
      _pinsHeld = false;
      _placeTabsLater();
    }

    return (
      onStart: ({double below = 0}) {
        _pinsHeld = true;
        // The page begins right under the plates' line.
        final found = _finding.value ? MdFindBar.height : 0.0;
        hold.onStart(below: below + found + _pinsTall);
      },
      onMove: hold.onMove,
      onEnd: (moved) {
        letGo();
        hold.onEnd(moved);
      },
      onCancel: () {
        letGo();
        hold.onCancel();
      },
      onReset: hold.onReset,
    );
  }

  /// How tall the header stands now, its rule with it.
  double get _pinsTall => _pins.value.rows.isEmpty
      ? 0
      : _pins.value.rows.fold(
          ConversationPins.ruleHeight,
          (sum, row) => sum + row.left,
        );

  void _takeSections() {
    final all = _all;
    if (identical(all, _sectionsOf)) return;
    _sectionsOf = all;
    _sections = ConversationSections.of(
      all,
      answered: (index) => _pickedAt(all, index),
    );
    _places = Map.identity();
    for (final (index, entry) in all.indexed) {
      _places[entry] = index;
    }
  }

  /// Where the entries of [page] from the [first] to the [last] stand in its
  /// source.
  static MdRange _rangeIn(
    ({String text, List<MdFrame> frames}) page,
    int first,
    int last,
  ) => (
    start: page.frames[first].start,
    end: last + 1 < page.frames.length
        ? page.frames[last + 1].start
        : page.text.length,
  );

  /// The header with the page's top [by] points further down than it is.
  _Pins _pinsAt([double by = 0]) {
    final grid = _grid.currentState;
    final frames = _made?.frames;
    final shown = _pageOf;
    final words = _pinWords;
    final view = grid?.map(const [])?.view;
    if (grid == null ||
        frames == null ||
        shown == null ||
        words == null ||
        view == null ||
        !identical(words.sections, _sections)) {
      return _noPins;
    }
    // The find bar stands over the text, in the view.
    final shift = (_finding.value ? MdFindBar.height : 0) + by;
    // One not counted yet is above all that are: the page counts up from
    // its end.
    double? top(int entry) => grid.counted(frames[entry].start)
        ? switch (grid.linesBetween(frames[entry].start, frames[entry].start)) {
            final lines? => lines.top - shift,
            null => null,
          }
        : null;
    int? lastAbove(double line) {
      var low = 0, high = frames.length - 1;
      int? last;
      while (low <= high) {
        final middle = (low + high) ~/ 2;
        final y = top(middle);
        if (y == null || y < line) {
          last = middle;
          low = middle + 1;
        } else {
          high = middle - 1;
        }
      }
      return last;
    }

    final (:stuck, :rows) = conversationStuck(
      count: math.min(frames.length, shown.length),
      held: (entry) => words.fit(_sections.at(_places[shown[entry]] ?? -1)),
      top: top,
      lastAbove: lastAbove,
      line: words.cell.height,
      reach: view,
      end: switch (grid.textBottom) {
        final text? => text.bottom - shift,
        null => null,
      },
    );
    return (words: words, stuck: stuck, rows: rows);
  }

  /// Takes the header the page has now; the same as it was builds nothing.
  void _placePins() {
    if (_pinsHeld) return;
    final was = _pins.value, now = _pinsAt();
    if (identical(was.words, now.words) &&
        was.stuck == now.stuck &&
        listEquals(was.rows, now.rows)) {
      return;
    }
    _pins.value = now;
  }

  /// [ConversationView.tabs] as laid out, for their height.
  final _tabsKey = GlobalKey();

  /// What hides the page's text, in points from the top left of its view: a
  /// match found under it is brought into sight. The [corner] under
  /// [ConversationView.tabs] ([MdGridView.covered]), null with none or
  /// before the page is laid out; and as far [down] as the header stands
  /// ([MdGridView.coveredDown]), and with its rows [whole]
  /// ([MdGridView.coveredWhole]). It [rides] when the owner's scroll moved
  /// it ([MdGridView.coverRides]).
  final _covered = ValueNotifier<_Cover>((
    corner: null,
    down: 0,
    whole: 0,
    rides: false,
  ));

  /// Whether the page was scrolled since [_placeTabs] took what hides it,
  /// and not moved by its own layout.
  var _scrolled = false;

  /// The page under [ConversationView.tabs], which a wheel or a trackpad
  /// over them scrolls ([_scrollThrough]).
  final _underTabs = GlobalKey();

  /// What lies under the tabs where a trackpad's pan over them began, by
  /// its pointer, for the rest of the pan ([_scrollThrough]).
  final _pansUnder = <int, HitTestResult>{};

  /// A [_placeTabs] is asked for the end of this frame.
  var _tabsAsked = false;

  /// Asks [_placeTabs] for the end of this frame, once: where the find bar
  /// stands, and the text under the tabs, is known once the page is laid
  /// out. Shut, the tabs go back up at once.
  void _askTabs() {
    _placePins();
    if (!_finding.value) _tabsTop.value = _pinsTall;
    _placeTabsLater();
  }

  /// Asks [_placeTabs] for the end of this frame, once, and nothing else:
  /// called while the page is laid out as well.
  void _placeTabsLater() {
    if (_tabsAsked) return;
    _tabsAsked = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _tabsAsked = false;
      if (!mounted) return;
      _placePins();
      _placeTabs();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  /// Hangs [ConversationView.tabs] from under the header and the find bar,
  /// if it stands where they would, else from the page's top, and tells the
  /// grid what of its text they and the header hide there ([_covered]).
  void _placeTabs() {
    final rides = _scrolled;
    _scrolled = false;
    final view = context.findRenderObject();
    final bar = _grid.currentContext?.findRenderObject();
    final grid = _grid.currentState;
    if (view is! RenderBox ||
        bar is! RenderBox ||
        grid == null ||
        !bar.attached ||
        !bar.hasSize) {
      return;
    }
    final tall = _pinsTall;
    final found = _finding.value ? MdFindBar.height : 0.0;
    final down = tall == 0
        ? 0.0
        : math.max(
            0.0,
            grid
                    .textRectOf(
                      view.localToGlobal(Offset(0, found + tall)) & Size.zero,
                    )
                    ?.bottom ??
                0,
          );
    Rect? corner;
    if (_tabsKey.currentContext?.findRenderObject() case final RenderBox tabs
        when tabs.hasSize) {
      // The grid's top is its bar's while it is open.
      final top = bar.localToGlobal(Offset.zero, ancestor: view).dy;
      final hang = _tabsTop.value = _finding.value && top < tabs.size.height
          ? top + found + tall
          : tall;
      // Where they hang from now, which the frame to come shows.
      final left = tabs.localToGlobal(Offset.zero, ancestor: view).dx;
      corner = grid.textRectOf(
        view.localToGlobal(Offset(left, hang)) & tabs.size,
      );
    }
    final pins = _pins.value;
    final line = pins.words?.cell.height ?? 0;
    final whole =
        down + pins.rows.fold(0.0, (sum, row) => sum + line - row.left);
    final was = _covered.value;
    if (was.corner == corner && was.down == down && was.whole == whole) return;
    _covered.value = (corner: corner, down: down, whole: whole, rides: rides);
  }

  /// Hands [event], a wheel's or a trackpad's over [ConversationView.tabs],
  /// to the page under them, as the window would were they not there: the
  /// page scrolls under them, and a press is theirs alone. A trackpad's pan
  /// goes on to what it began over, as the window's own pans do.
  void _scrollThrough(PointerEvent event) {
    final HitTestResult under;
    if (event is PointerPanZoomStartEvent || event is PointerSignalEvent) {
      final page = _underTabs.currentContext?.findRenderObject();
      if (page is! RenderBox || !page.attached) return;
      final result = BoxHitTestResult()
        ..addWithPaintTransform(
          transform: page.getTransformTo(null),
          position: event.position,
          hitTest: (result, local) => page.hitTest(result, position: local),
        );
      under = result;
      if (event is PointerPanZoomStartEvent) _pansUnder[event.pointer] = under;
    } else {
      final kept = event is PointerPanZoomEndEvent
          ? _pansUnder.remove(event.pointer)
          : _pansUnder[event.pointer];
      if (kept == null) return;
      under = kept;
    }
    for (final entry in under.path) {
      entry.target.handleEvent(event.transformed(entry.transform), entry);
    }
  }

  /// The colours of the tasks and their steps ([ConversationView.tasks]).
  DrawerLineColours _tasks(Brightness brightness) =>
      widget.tasks ?? drawerLineColours(brightness, tasksPaint);

  /// The page's frames' colours.
  MdFrameInks _inks(Brightness brightness) => conversationInks(
    brightness,
    history: widget.colours,
    tasks: _tasks(brightness),
  );

  /// A [_placeLit] is asked for the end of this frame.
  var _litAsked = false;

  /// Asks [_placeLit] for the end of this frame, once, while there is an
  /// entry to bring to the top: where the entries stand is known once the
  /// page is laid out.
  void _askLit() {
    if (_litAsked || _litToPlace == null) return;
    _litAsked = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _litAsked = false;
      if (mounted) _placeLit();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  /// Brings the entry a filtered page opened «Всё» at, or a press on the
  /// header named ([_goPin]), to the page's first line under the header it
  /// finds there ([_overLit]), a few frames running; far up a long
  /// conversation, once its lines are counted up to it. The first under the
  /// find bar when it is open, the text's view standing under it. To its second under
  /// [ConversationView.tabs], as the first entry stands at the page's
  /// start ([MdGridView.startLines]): the tabs over the first would hide
  /// its end (the owner's task 225, 2026-12-08). The bar's height taken
  /// off as well stood it that much lower (the review of task 225). Near
  /// the page's end, and on a short page, it stands where the scroll lets
  /// it.
  void _placeLit() {
    final grid = _grid.currentState;
    final page = _made;
    final lit = _litToPlace;
    if (grid == null || page == null || lit == null || !_readDone) return;
    if (!page.frames.any((frame) => frame.start == lit)) {
      _litToPlace = null;
      return;
    }
    grid.count(lit);
    final at = grid.map([lit])?.at.single;
    // Not laid out yet: asked again as it is ([_moved]).
    if (at == null) return;
    if (--_litPlaces <= 0) _litToPlace = null;
    grid.scrollTo(at - _overLit(at));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _askLit();
    });
  }

  /// How far under the page's top the entry [at] points down the text
  /// stands clear of what hangs there: the header it finds over it, no row
  /// of it on its way out, and a line for the tabs.
  double _overLit(double at) {
    final tabs = widget.tabs == null ? 0.0 : _lineHeight(context);
    final top = _grid.currentState?.map(const [])?.top;
    final cell = _pinWords?.cell.height;
    if (top == null || cell == null) return tabs;
    double under(int lines) =>
        tabs + (lines == 0 ? 0 : lines * cell + ConversationPins.ruleHeight);
    // The least that is room enough: with less, an entry stands in the
    // header itself, or under rows the entries before it push out yet. As
    // much of a row as the rule is thick is none of its words.
    const gone = ConversationPins.ruleHeight + 0.5;
    final most = ConversationPin.values.fold(0, (sum, pin) => sum + pin.most);
    for (var lines = 0; lines < most; lines++) {
      final over = under(lines);
      final rows = _pinsAt(at - over - top).rows;
      if (rows.length <= lines &&
          rows.every((row) => row.left < gone || row.left > cell - 0.5)) {
        return over;
      }
    }
    return under(most);
  }

  /// A line of the page, as its map counts them ([_HistoryMap.widthOf]).
  static double _lineHeight(BuildContext context) => MdGlyphs.cellFor(
    MdPaint.of(context, claudeLinks: true),
    MediaQuery.textScalerOf(context),
  ).height;

  /// Where a click on a filtered page went down, until it moves or lets
  /// go; null for any other press.
  Offset? _pressFrom;

  /// The wait for a second click after a click on an entry.
  Timer? _pressWait;

  /// The wait of a double click the host told last; null before it has.
  Duration? _doubleClick;

  /// Asks the host the wait again: its owner may change it any time.
  void _askWait() => unawaited(
    const NativeControl().doubleClickInterval().then((wait) {
      if (mounted) _doubleClick = wait;
    }),
  );

  void _pressDown(PointerDownEvent event) {
    final second = _pressWait?.isActive ?? false;
    _pressWait?.cancel();
    _pressWait = null;
    // A picture's press is its own: it opens the picture, not the entry
    // under it (the review of task 405, stage review, round 1, finding 7).
    if (_onPicture) {
      _onPicture = false;
      _pressFrom = null;
      return;
    }
    final keys = HardwareKeyboard.instance;
    final plain =
        event.kind == PointerDeviceKind.mouse &&
        event.buttons == kPrimaryMouseButton &&
        !keys.isMetaPressed &&
        !keys.isShiftPressed &&
        !keys.isControlPressed &&
        !keys.isAltPressed;
    _pressFrom = plain && !second ? event.position : null;
    if (_pressFrom != null) _askWait();
  }

  bool _farFrom(Offset from, Offset to) =>
      (to - from).distance >
      computeHitSlop(
        PointerDeviceKind.mouse,
        MediaQuery.maybeGestureSettingsOf(context),
      );

  void _pressMove(PointerMoveEvent event) {
    final from = _pressFrom;
    if (from != null && _farFrom(from, event.position)) _pressFrom = null;
  }

  void _pressUp(PointerUpEvent event) {
    final from = _pressFrom;
    _pressFrom = null;
    if (from == null || _farFrom(from, event.position)) return;
    // An answer to the question of permission answers it, as on the whole
    // page; no double click waited for.
    if (_answerAt(from) case final answer?) {
      _pressWait?.cancel();
      _pressWait = null;
      _answer(answer.option);
      return;
    }
    final source = _grid.currentState?.sourceAt(from);
    if (source == null) return;
    _afterDoubleClick(() => _openWhole(source));
  }

  /// Does [press] once no second click may come after it ([_pressDown]); at
  /// once when the host did not tell how long that is.
  void _afterDoubleClick(VoidCallback press) {
    final wait = _doubleClick;
    if (wait == null || wait <= Duration.zero) {
      press();
    } else {
      _pressWait = Timer(wait, press);
    }
  }

  /// The index of the entry of the page at [source]; null outside them.
  int? _entryAt(int source) {
    final page = _made;
    final shown = _pageOf;
    if (page == null || shown == null) return null;
    var index = -1;
    for (final (at, frame) in page.frames.indexed) {
      if (frame.start > source) break;
      index = at;
    }
    return index < 0 || index >= shown.length ? null : index;
  }

  /// Where the pointer is over a filtered page, a point on the screen; null
  /// off it.
  final _hover = ValueNotifier<Offset?>(null);

  /// Where the entry under [_hover] stands in the grid, in points from its
  /// top; null with none.
  ({double top, double bottom})? _lit() {
    final at = _hover.value;
    final grid = _grid.currentState;
    final page = _made;
    if (at == null || grid == null || page == null) return null;
    final source = grid.sourceAt(at);
    final index = source == null ? null : _entryAt(source);
    if (index == null) return null;
    // Lit only where a press does something: the question of permission
    // with a console to show, any other entry with the whole page to open;
    // the answers to it one by one ([_answerLit]).
    final kind = _pageOf?[index].kind;
    if (kind == ConversationEntryKind.permissionAnswers) return null;
    final asked = kind == ConversationEntryKind.permission;
    if (asked ? widget.onConsole == null : widget.onWhole == null) return null;
    final next = index + 1 < page.frames.length
        ? page.frames[index + 1].start
        : null;
    return grid.linesBetween(page.frames[index].start, next);
  }

  /// The owner's messages after which the session changed something, by
  /// their numbers in the conversation, and what opens each
  /// ([ConsoleLinks.sessionChangedAfter]).
  Map<int, int> _changedAfter = const {};
  var _changedAsked = 0;

  /// The helper could not say it: asked again as the pointer comes.
  var _changedFailed = false;

  Future<void> _askChanged() async {
    final asked = ++_changedAsked;
    final ask = widget.links.sessionChangedAfter;
    final key = widget.session.changesKey;
    // Nothing is kept of a session before its first boundary.
    if (ask == null || key == null || widget.session.changes == null) {
      _changedAfter = const {};
      _changedFailed = false;
      return;
    }
    Map<int, int>? after;
    try {
      after = await ask(key);
    } on Object {
      after = null;
    }
    if (!mounted || asked != _changedAsked) return;
    _changedFailed = after == null;
    if (after == null || mapEquals(after, _changedAfter)) return;
    _changedAfter = after;
    _moved.value++;
  }

  /// Where the pointer is over the page, for the word under a message
  /// ([_changesWord]); null off it and while a drag selects.
  final _overMessage = ValueNotifier<Offset?>(null);
  Offset? _messageFrom;

  /// [page] with «Edits» in the blank line under the owner's message under
  /// the pointer, as the feed of a task has it under an entry: only after
  /// which the session changed something (task 453). The line of a packet of
  /// the owner's comments on those changes opens the first of them.
  Widget _withChanges(Widget page) => MouseRegion(
    onEnter: (event) {
      _overMessage.value = event.position;
      if (_changedFailed) unawaited(_askChanged());
    },
    onHover: (event) => _overMessage.value = event.position,
    onExit: (_) => _overMessage.value = null,
    child: Listener(
      onPointerDown: (event) => _messageFrom = event.position,
      onPointerMove: (event) {
        if (_messageFrom case final from? when _farFrom(from, event.position)) {
          _overMessage.value = null;
        }
      },
      onPointerUp: (_) => _messageFrom = null,
      onPointerCancel: (_) => _messageFrom = null,
      child: Stack(
        children: [
          page,
          Positioned.fill(
            child: ListenableBuilder(
              listenable: Listenable.merge([_overMessage, _moved]),
              builder: (context, _) => _changesWord(context),
            ),
          ),
        ],
      ),
    ),
  );

  Widget _changesWord(BuildContext context) {
    const none = SizedBox.shrink();
    final at = _overMessage.value;
    final view = _grid.currentState;
    final pitch = view?.linePitch;
    final column = view?.columnPitch;
    final page = _made;
    final shown = _pageOf;
    final key = widget.session.changesKey;
    if (at == null ||
        view == null ||
        pitch == null ||
        column == null ||
        page == null ||
        shown == null ||
        key == null) {
      return none;
    }
    final source = view.sourceAt(at);
    final near = source == null ? null : _entryAt(source);
    final box = view.context.findRenderObject();
    if (near == null || box is! RenderBox || !box.hasSize) return none;
    final y = box.globalToLocal(at).dy;
    // The blank line under a message may be read as the next entry's.
    for (final index in [near, near - 1]) {
      if (index < 0 || index >= page.frames.length) continue;
      final entry = shown[index];
      final from = _changedAfter[entry.place];
      final packet = widget.links.sessionChanges == null
          ? null
          : entry.commentsPacket;
      if (from == null && packet == null ||
          entry.kind != ConversationEntryKind.prompt) {
        continue;
      }
      final span = view.linesBetween(
        page.frames[index].start,
        index + 1 < page.frames.length ? page.frames[index + 1].start : null,
      );
      if (span == null || y < span.top || y >= span.bottom + pitch) continue;
      return Stack(
        children: [
          if (packet != null)
            Positioned(
              left: MdFrame.lead * column,
              top: span.top,
              width:
                  AppLocalizations.of(context)!
                      .lineCommentsPacket(packet.count)
                      .length *
                  column,
              height: pitch,
              child: _passing(
                PlainPress(
                  key: ValueKey('conversation-packet-${entry.place}'),
                  act: const Act(
                    OwnerAction.itemOpen,
                    place: ActOf.entry,
                    what: ActOf.lineComments,
                  ),
                  onPressed: () => widget.links.sessionChanges?.call(
                    key,
                    packet: (record: packet.record, number: packet.number),
                  ),
                  child: const SizedBox.expand(),
                ),
              ),
            ),
          if (from != null)
            Positioned(
              left: MdFrame.lead * column,
              top: span.bottom,
              height: pitch,
              child: _passing(
                TrackerActionWord(
                  key: ValueKey('conversation-changes-${entry.place}'),
                  word: AppLocalizations.of(context)!.changesOfEntry,
                  onPressed: acted(
                    const Act(
                      OwnerAction.itemOpen,
                      place: ActOf.entry,
                      what: ActOf.changes,
                    ),
                    () => widget.links.sessionChanges?.call(key, from: from),
                  ),
                ),
              ),
            ),
        ],
      );
    }
    return none;
  }

  /// The way to go on under the pointer, where it is on the screen and in
  /// the page's box; null off them, or with no console to take them.
  final _overWay = ValueNotifier<({Offset global, Offset local})?>(null);

  /// Where the pointer last hovered over the page, on the screen and in
  /// its box; null off it. Command pressed or let go there lights a spent
  /// way under it or puts it out ([_metaChanged]).
  ({Offset global, Offset local})? _hovered;

  /// Where a press on the page went down, until it moves or lets go.
  Offset? _wayFrom;

  /// The way to go on at [global], a point on the screen, trimmed, its
  /// entry's index on the page and its source offsets on the page, [from]
  /// up to [to]; null off them. Only over its words, not
  /// the rest of the line: «сделай подсказки кнопками не на всю ширину. я
  /// часто нажимаю на пустое пространство, чтобы вернуть консоли фокус, и
  /// случайно нажимаю на них» (the owner, 2026-11-29). And only the latest,
  /// not spent ([waysSpent]): «прошлые варианты подсказок пусть остаются,
  /// но не будут кнопками» (the same day), unless [spent] lets them: with
  /// Command held they go into the prompt, «нажимать старые подсказки
  /// через Cmd-click» (the owner, 2026-12-01).
  ({String way, int entry, int from, int to})? _wayAt(
    Offset global, {
    bool spent = false,
  }) {
    final view = _grid.currentState;
    final source = view?.sourceAt(global);
    final index = source == null ? null : _entryAt(source);
    final page = _made;
    final shown = _pageOf;
    if (view == null ||
        source == null ||
        index == null ||
        page == null ||
        shown == null) {
      return null;
    }
    final entry = shown[index];
    if (entry.kind != ConversationEntryKind.suggestions) return null;
    if (!spent &&
        waysSpent(
          shown,
          index,
          working: agentAtWork(widget.session),
          latest: widget.session.summary?.suggestions ?? const [],
        )) {
      return null;
    }
    var at = page.frames[index].start;
    final (:recommended, :drafts) = _signsOf(entry);
    final ways = entry.text.split('\n');
    final signed = waysSigned(ways, recommended: recommended, drafts: drafts);
    for (final way in ways) {
      final written = wayWritten(
        way,
        recommended: recommended,
        drafts: drafts,
        signed: signed,
      );
      if (source <= at + written.length) {
        if (source < at || way.trim().isEmpty) return null;
        final words = view.wordsAcross(global, at, at + written.length);
        if (words == null ||
            global.dx < words.left ||
            global.dx >= words.right) {
          return null;
        }
        return (
          way: way.trim(),
          entry: index,
          from: at,
          to: at + written.length,
        );
      }
      // Broken with two spaces ([conversationPage]).
      at += written.length + 3;
    }
    return null;
  }

  /// The words of the way to go on under the pointer, on each of its
  /// lines, a long one's wrapped lines too: one button, lit whole (the
  /// owner's task 223), in points from the grid's top left; or of the
  /// answer to the question of permission under it ([_answerLit]); none off
  /// them.
  List<_LitLine> _wayLit() {
    final over = _overWay.value;
    if (over == null) return const [];
    final way = _wayUnder(over.global);
    if (way == null) return _answerLit(over.global);
    return _wordsLit(over.global, way.from, way.to);
  }

  /// Whether Command counts as held: as it was when the press that has not
  /// let go yet went down, for the grid took it so too. Let go a moment
  /// before the button, it sent the way whose number was pressed (the
  /// review of task 622).
  bool get _metaHeld => _pressMeta ?? primaryHeld();

  /// Whether Command was held when the press on the page went down; null
  /// with none.
  bool? _pressMeta;

  /// The way a press at [global] takes, as the keys held now say: a spent
  /// one too with Command held. Over a link or a path in its words too:
  /// they are no links there ([MdFrame.links]). Null with Command over a
  /// task's number, which the click opens: «в подсказки надо вернуть ссылки
  /// на задачи» (the owner's task 622, 2026-12-29). Null for a way blocked by
  /// what is written or on its way, with Command too ([waysBlocked]).
  ({String way, int entry, int from, int to})? _wayUnder(Offset global) {
    final meta = _metaHeld;
    if (meta && (_grid.currentState?.numberAt(global) ?? false)) return null;
    final under = _wayAt(global, spent: meta);
    return under == null || waysBlocked(widget.session.id).blocks(under.way)
        ? null
        : under;
  }

  void _overWayAt(Offset global, Offset local) {
    _hovered = (global: global, local: local);
    _overWay.value =
        chosenWays.takes(widget.session.id) && _wayUnder(global) != null ||
            _answerAt(global) != null
        ? (global: global, local: local)
        : null;
    _overAsk.value = _askAt(global);
  }

  /// Whether what is under the still pointer is read again after this frame
  /// ([_readUnderAgain]).
  var _underAsked = false;

  /// Reads again what a still pointer stands over, once the frame has laid
  /// the page out: scrolled, or its ways spent, it had kept the hand till
  /// the pointer moved (task 489). Not under a press, whose drag scrolls.
  void _readUnderAgain() {
    if (_underAsked || _hovered == null) return;
    _underAsked = true;
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        _underAsked = false;
        if (!mounted || _wayPressed) return;
        if (_hovered case final over?) _overWayAt(over.global, over.local);
      })
      ..ensureVisualUpdate();
  }

  /// Whether a press on the page has not let go yet.
  var _wayPressed = false;

  void _leftWays() {
    _hovered = null;
    _overWay.value = null;
    _overAsk.value = false;
  }

  /// The answer to the question of permission at [global], a point on the
  /// screen: its number and its source offsets on the page, [from] up to
  /// [to]; null off its words on the line under [global], as off a way's
  /// words ([_wayAt]), and while a press does not answer
  /// ([PermissionAnswersLook.pressable]).
  ({int option, int from, int to})? _answerAt(Offset global) {
    if (widget.onAnswerPermission == null) return null;
    final view = _grid.currentState;
    final source = view?.sourceAt(global);
    final index = source == null ? null : _entryAt(source);
    final page = _made;
    final shown = _pageOf;
    if (view == null ||
        source == null ||
        index == null ||
        page == null ||
        shown == null) {
      return null;
    }
    final entry = shown[index];
    if (entry.kind != ConversationEntryKind.permissionAnswers) return null;
    final look = _answersLooks[entry];
    if (look == null || !look.pressable) return null;
    var at = page.frames[index].start;
    for (final (option, label) in entry.text.split('\n').indexed) {
      final written = permissionAnswerWritten(
        option,
        label,
        chosen: look.chosen,
      );
      if (source <= at + written.length) {
        if (source < at) return null;
        final words = view.wordsAcross(global, at, at + written.length);
        if (words == null ||
            global.dx < words.left ||
            global.dx >= words.right) {
          return null;
        }
        return (option: option, from: at, to: at + written.length);
      }
      // Broken with two spaces ([conversationPage]).
      at += written.length + 3;
    }
    return null;
  }

  /// The words of the answer to the question of permission at [global],
  /// on each of its lines, a long one's wrapped lines too (the owner's
  /// mock of task 195), in points from the grid's top left; none off them.
  List<_LitLine> _answerLit(Offset global) {
    final answer = _answerAt(global);
    if (answer == null) return const [];
    return _wordsLit(global, answer.from, answer.to);
  }

  /// The words of source offsets [from] up to [to] on the page, on each of
  /// the lines that draw any of them, in points from the grid's top left;
  /// [global] is a point on the screen over the grid, which tells where
  /// its box stands. None before the page is laid out.
  List<_LitLine> _wordsLit(Offset global, int from, int to) {
    final grid = _grid.currentState;
    final box = _grid.currentContext?.findRenderObject();
    if (grid == null || box is! RenderBox || !box.hasSize) return const [];
    // The box's left on the screen.
    final origin = global.dx - box.globalToLocal(global).dx;
    return [
      for (final line in grid.wordsDown(from, to))
        (
          top: line.top,
          bottom: line.bottom,
          left: line.left - origin,
          right: line.right - origin,
        ),
    ];
  }

  /// Presses the answer at [option] to the question of permission the
  /// session waits on ([permissionPresses]).
  void _answer(int option) {
    final ask = widget.session.permissionAsk;
    final answer = widget.onAnswerPermission;
    if (ask == null || answer == null) return;
    act(
      Act(
        OwnerAction.permissionAnswer,
        session: widget.session,
        option: option + 1,
      ),
    );
    unawaited(permissionPresses.press(widget.session.id, ask, option, answer));
  }

  /// Whether the pointer is over the question of permission, which a press
  /// takes to the console ([ConversationView.onConsole]).
  final _overAsk = ValueNotifier(false);

  /// Whether [global], a point on the screen, is on the question of
  /// permission, with the console to take a press there.
  bool _askAt(Offset global) {
    if (widget.onConsole == null) return false;
    final source = _grid.currentState?.sourceAt(global);
    final index = source == null ? null : _entryAt(source);
    final shown = _pageOf;
    return index != null &&
        shown != null &&
        shown[index].kind == ConversationEntryKind.permission;
  }

  /// Command pressed or let go with the pointer still: a spent way under
  /// it lights up or goes out, as one under a pointer moved there would.
  bool _metaChanged(KeyEvent event) {
    final key = event.logicalKey;
    if (isPrimaryKey(key)) {
      if (_hovered case final over?) _overWayAt(over.global, over.local);
    }
    return false;
  }

  void _wayDown(PointerDownEvent event) {
    // A press says where the pointer is as a hover does: one that came
    // with no move before it is lit or put out here.
    _pressMeta = primaryHeld();
    _overWayAt(event.position, event.localPosition);
    _wayPressed = true;
    final keys = HardwareKeyboard.instance;
    final plain =
        event.kind == PointerDeviceKind.mouse &&
        event.buttons == kPrimaryMouseButton &&
        !keys.isShiftPressed &&
        // Control on Linux is Command's: a Ctrl-click takes a way.
        !otherHeld(keys) &&
        !keys.isAltPressed;
    _wayFrom = plain ? event.position : null;
  }

  void _wayMove(PointerMoveEvent event) {
    // A drag is no hover, but leaves the pointer elsewhere all the same:
    // Command pressed after it lights what is under it now.
    _hovered = (global: event.position, local: event.localPosition);
    final from = _wayFrom;
    if (from != null && _farFrom(from, event.position)) _wayFrom = null;
  }

  void _wayLetGo() {
    _wayFrom = null;
    _wayPressed = false;
    _pressMeta = null;
    _readUnderAgain();
  }

  /// A click on a way to go on hands it to the session's console, as the
  /// field under it does: sent, or put into its prompt with Command held
  /// or when the session marked it one to finish. A spent way takes only
  /// the click with Command, into the prompt.
  void _wayUp(PointerUpEvent event) {
    final from = _wayFrom;
    final meta = _metaHeld;
    final under = from == null ? null : _wayUnder(from);
    _wayLetGo();
    if (from == null || _farFrom(from, event.position)) return;
    if (_answerAt(from) case final answer?) {
      _answer(answer.option);
      return;
    }
    final shown = _pageOf;
    // The question of permission is answered in the console: a press on
    // it goes there, one with Command opens what it names as anywhere.
    if (under == null && !meta && _askAt(from)) {
      widget.onConsole?.call();
      return;
    }
    if (under == null || shown == null) return;
    final way = under.way;
    final ways = shown[under.entry];
    final draft = _signsOf(ways).drafts.contains(way);
    final send = !draft && !meta;
    chosenWays.press(
      widget.session.id,
      send ? way : '$way\n',
      send: send,
      list: _pressedListOf(ways),
    );
  }

  /// [grid], whose ways to go on are pressed as the field under the
  /// console's are, lit up under the pointer.
  Widget _waysPressed(Widget grid) {
    // Built again, the page or the session is another.
    _readUnderAgain();
    return _waysUnder(grid);
  }

  Widget _waysUnder(Widget grid) => MouseRegion(
    // Entered too when the page comes under a pointer standing still, a
    // session's page taking another's place.
    onEnter: (event) => _overWayAt(event.position, event.localPosition),
    onHover: (event) => _overWayAt(event.position, event.localPosition),
    onExit: (_) => _leftWays(),
    child: Listener(
      onPointerDown: _wayDown,
      onPointerMove: _wayMove,
      onPointerUp: _wayUp,
      onPointerCancel: (_) => _wayLetGo(),
      child: Stack(
        children: [
          grid,
          Positioned.fill(
            child: ListenableBuilder(
              listenable: Listenable.merge([_overWay, _overAsk]),
              builder: (context, _) => MouseRegion(
                opaque: false,
                hitTestBehavior: HitTestBehavior.translucent,
                cursor: _overWay.value == null && !_overAsk.value
                    ? MouseCursor.defer
                    : SystemMouseCursors.click,
                child: IgnorePointer(
                  child: CustomPaint(
                    key: const ValueKey('conversation-way-lit'),
                    painter: _LitPainter(
                      lit: _wayLit,
                      colour: consoleTheme(Theme.of(context).brightness)
                          .foreground
                          .withValues(alpha: _LitPainter.alpha),
                      repaint: Listenable.merge([_overWay, _moved]),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );

  /// Tells the holder where the entry at [source] of the page starts in the
  /// whole conversation's; the question of permission goes to the console
  /// ([ConversationView.onConsole]), where it is answered.
  void _openWhole(int source) {
    final shown = _pageOf;
    final index = _entryAt(source);
    if (!mounted || shown == null || index == null) return;
    final entry = shown[index];
    if (entry.kind == ConversationEntryKind.permission) {
      widget.onConsole?.call();
      return;
    }
    // Pressed beside an answer to it: nothing to open.
    if (entry.kind == ConversationEntryKind.permissionAnswers) return;
    _openEntry(entry);
  }

  /// Tells the holder where [entry] stands in the whole conversation's
  /// page, up to the end of [last], if given.
  void _openEntry(ConversationEntry entry, {ConversationEntry? last}) {
    final onWhole = widget.onWhole;
    if (onWhole == null) return;
    final all = _all;
    int placeOf(ConversationEntry entry) =>
        all.indexWhere((each) => identical(each, entry));
    final whole = placeOf(entry);
    if (whole < 0) return;
    final end = last == null ? whole : math.max(whole, placeOf(last));
    // Where an entry starts does not hang on its time, but does on the
    // signs of the ways to go on before it, as the whole page writes them,
    // and on the words in place of a picker's answer not sent.
    final summary = widget.session.summary;
    final page = conversationPage(
      all,
      time: (_) => '',
      unanswered: AppLocalizations.of(context)!.conversationPickerUnanswered,
      recommended: summary?.recommended ?? const [],
      drafts: summary?.drafts ?? const [],
      windowWays: _given.windowWays,
      packet: AppLocalizations.of(context)!.lineCommentsPacket,
    );
    onWhole(_rangeIn(page, whole, end));
  }

  @override
  void dispose() {
    widget.findAsked?.removeListener(_takeFind);
    chosenWays.removeListener(_chose);
    permissionPresses.removeListener(_pressesChanged);
    _book.removeListener(_sentChanged);
    heldSends.removeListener(_sentChanged);
    _lostTimer?.cancel();
    _heldTimer?.cancel();
    HardwareKeyboard.instance.removeHandler(_metaChanged);
    widget.trackerTasks?.removeListener(_tasksChanged);
    _pressWait?.cancel();
    _hover.dispose();
    _overMessage.dispose();
    _overWay.dispose();
    _overAsk.dispose();
    _moved.dispose();
    _lostLaid.dispose();
    _finding.dispose();
    _tabsTop.dispose();
    _pins.dispose();
    _covered.dispose();
    _leavePlace();
    super.dispose();
  }

  /// Keeps the place told last with what is there ([_placesLeft]), for the
  /// page opened again at it. One never told leaves what was kept: the page
  /// was opened at it and not moved.
  void _leavePlace() {
    final key = widget.session.conversation?.key;
    final told = _told;
    final page = _made;
    final shown = _pageOf;
    if (key == null || told == null || page == null || shown == null) return;
    final place = conversationPlaceOf(page, shown, told);
    if (place == null) return;
    _placesLeft
      ..remove((key, widget.filter))
      ..[(key, widget.filter)] = (told: told, place: place);
    if (_placesLeft.length > _placesKept) {
      _placesLeft.remove(_placesLeft.keys.first);
    }
  }

  void _ended(bool end) {
    if (end) {
      _told = null;
      _placeTold = true;
      if (widget.session.conversation?.key case final key?) {
        _placesLeft.remove((key, widget.filter));
      }
      widget.onPlace?.call(null);
    }
  }

  void _roomEnded(bool end) {
    if (end == _atRoomEnd) return;
    // A scroll the layout makes is said while the frame is drawn.
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() => _atRoomEnd = end);
      });
    } else {
      setState(() => _atRoomEnd = end);
    }
  }

  @override
  void initState() {
    super.initState();
    widget.findAsked?.addListener(_takeFind);
    chosenWays.addListener(_chose);
    permissionPresses.addListener(_pressesChanged);
    _book.addListener(_sentChanged);
    heldSends.addListener(_sentChanged);
    // A row's prompts sent before it had a thread or a conversation, while
    // no page of it was open, go to their place now.
    if (widget.session.jobId == null &&
        _sentKey != sentKeyOfRow(widget.session)) {
      _book.move(sentKeyOfRow(widget.session), _sentKey);
    }
    _seen();
    HardwareKeyboard.instance.addHandler(_metaChanged);
    widget.trackerTasks?.addListener(_tasksChanged);
    _moved.addListener(_askLit);
    _moved.addListener(_askTabs);
    _moved.addListener(_readUnderAgain);
    _finding.addListener(_askTabs);
    _askTabs();
    _read();
    unawaited(_askChanged());
  }

  void _sentChanged() {
    if (mounted) setState(() {});
  }

  /// Tells [sentPrompts] whether the agent is in its turn: a prompt sent
  /// waits for its hook while it is, asking leave to go on or a question
  /// too ([AgentSession.askingSince]).
  void _seen() => _book.seen(_sentKey, atWork: _inTurn(widget.session));

  static bool _inTurn(AgentSession session) =>
      agentAtWork(session) ||
      session.state == AgentSessionState.waitingPermission ||
      session.askingSince != null;

  @override
  void didUpdateWidget(ConversationView old) {
    super.didUpdateWidget(old);
    if (old.findAsked != widget.findAsked) {
      old.findAsked?.removeListener(_takeFind);
      widget.findAsked?.addListener(_takeFind);
    }
    if (old.trackerTasks != widget.trackerTasks) {
      old.trackerTasks?.removeListener(_tasksChanged);
      widget.trackerTasks?.addListener(_tasksChanged);
    }
    final book = old.sent ?? sentPrompts;
    if (book != _book) {
      book.removeListener(_sentChanged);
      _book.addListener(_sentChanged);
    }
    // A row's prompts sent before it had a conversation go with it to the
    // conversation's place.
    if (old.session.id == widget.session.id &&
        sentKeyOf(old.session) == sentKeyOfRow(old.session)) {
      _book.move(sentKeyOfRow(old.session), _sentKey);
    }
    _seen();
    // Read again when the conversation moves on, and with the next
    // snapshot after a read that failed: the helper's place was taken by
    // another under the first read of a window just started, the new one
    // said the same conversation, and History over the whole agent stood
    // empty until it was taken down and made anew: «при полностью
    // раскрытой беседе после рестарта saqlume история не загрузилась.
    // после уменьшения беседы - текст появился» (the owner, 2026-11-27).
    if (old.session.changesKey != widget.session.changesKey ||
        old.session.changes != widget.session.changes ||
        // A turn over: what its message changed is known whole.
        agentAtWork(old.session) && !agentAtWork(widget.session)) {
      if (old.session.changesKey != widget.session.changesKey) {
        _changedAfter = const {};
      }
      unawaited(_askChanged());
    }
    if (old.session.conversation != widget.session.conversation ||
        (_readFailed && !identical(old.session, widget.session))) {
      _read();
    }
  }

  /// Opens the grid's find bar when [ConversationView.findAsked] says so
  /// and the grid is there; a page with no entries yet keeps the ask.
  void _takeFind() {
    final asked = widget.findAsked;
    final grid = _grid.currentState;
    if (!mounted || asked == null || !asked.value || grid == null) return;
    asked.value = false;
    grid.openFind();
  }

  /// Reads the conversation; whether this read is the page's now, the
  /// latest asked and answered.
  Future<bool> _read() async {
    final asked = ++_asked;
    final key = _sentKey;
    final at = _book.clock();
    final mark = widget.session.conversation;
    if (mark == null) {
      _readFailed = false;
      _readAs(key, at);
      // Rebuilt for the prompts sent too: none of them is brought here.
      if (_entries.isNotEmpty || _book.of(key).isNotEmpty) {
        setState(() => _entries = const []);
      }
      return true;
    }
    _reading++;
    final List<ConversationEntry>? read;
    try {
      read = await widget.read(mark.key);
    } finally {
      _reading--;
    }
    if (!mounted) return false;
    if (asked != _asked) {
      // Overtaken, and the last read out: the newer one's page found this
      // one still out and set no wake for what is due ([_wakeForLost]); it
      // is set now (codex review of task 190). For what waits on the page
      // now: a codex page goes from thread to thread (the second round).
      if (_reading == 0 && _book.of(_sentKey).isNotEmpty) setState(() {});
      return false;
    }
    _readFailed = read == null;
    if (read == null) {
      // The commands due go all the same: the helper says nothing of them,
      // and one it did bring comes with the next read that answers (codex
      // review of task 190).
      _book.expire(key, by: at);
      // Asked again for the prompts sent a little later, not at once.
      if (_book.of(key).isNotEmpty) {
        setState(() => _retryAt = _book.clock().add(_lostRetry));
      }
      return false;
    }
    // What it brought of the prompts sent goes from them, in the same frame
    // as it comes ([sentPrompts]).
    _book.confirm(key, read);
    _readAs(key, at);
    // Each picker's answer under its question, on every page alike: the
    // whole one a filtered page opens ([_openWhole]) as well. A prompt the
    // window sent with pictures, which the helper brought with none of its
    // own yet, shows the window's (task 405).
    final entries = turnTextsInPlace(
      pickerAnswersInPlace([
        for (final entry in read)
          switch (entry.kind == ConversationEntryKind.prompt &&
                  entry.pictures.isEmpty
              ? _book.picturesOf(key, entry)
              : const <String>[]) {
            final pictures when pictures.isNotEmpty => entry.withPictures(
              pictures,
            ),
            _ => entry,
          },
      ]),
    );
    if (heldSends.sentPickers(widget.session.id).isNotEmpty) {
      for (var i = entries.length - 1; i > 0; i--) {
        if (_answersAt(entries, i) ||
            entries[i].kind == ConversationEntryKind.unanswered) {
          heldSends.confirmPickers(widget.session.id, entries[i].at);
          break;
        }
      }
    }
    if (!_readDone) {
      _readDone = true;
      _askLit();
    }
    _readLast
      ..remove(mark.key)
      ..[mark.key] = entries;
    if (_readLast.length > _kept) _readLast.remove(_readLast.keys.first);
    // The same as shown: the page stays as it is, but for what it says of
    // the prompts sent.
    // Pictures are no part of what an entry is: codex's come to their
    // prompt read before, and the page is made again for them (task 405).
    if (listEquals(entries, _entries) && _samePictures(entries, _entries)) {
      if (_book.of(key).isNotEmpty) setState(() {});
      return true;
    }
    setState(() => _entries = entries);
    return true;
  }

  /// Takes a read of [key]'s conversation begun [at]: the helper's word of
  /// then, by which the commands due go ([SentPrompts.expire]).
  void _readAs(String key, DateTime at) {
    _readAt = at;
    _readKey = key;
    _retryAt = null;
    _book.expire(key, by: at);
  }

  /// Whether the page has read its conversation since [at]: what it shows
  /// of a prompt due then is the helper's word, not a read of before the
  /// hook came. A row with no conversation has nothing to read.
  bool _freshFor(DateTime at) =>
      _readKey == _sentKey && _readAt != null && !_readAt!.isBefore(at);

  /// Wakes the page when the first of [sent] not said lost yet is due to be
  /// ([SentPrompts.lostAt]), a command to go ([SentPrompts.expire]), to read
  /// the conversation first ([_checkLost]); not before [_retryAt]. No
  /// prompt while the agent is [working], which keeps them waiting, and
  /// nothing while a read is out: its answer builds the page again. A
  /// command goes in its time all the same ([SentPrompt.command]).
  void _wakeForLost(
    String key,
    List<SentPrompt> sent, {
    required bool working,
  }) {
    _lostTimer?.cancel();
    _lostTimer = null;
    if (_reading > 0) return;
    final now = _book.clock();
    final retry = _retryAt;
    DateTime? next;
    for (final each in sent) {
      if (_book.held(each) || working && !each.command) continue;
      final due = _book.lostAt(key, each);
      if (!due.isAfter(now) && _freshFor(due)) continue;
      var at = due.isBefore(now) ? now : due;
      if (retry != null && retry.isAfter(at)) at = retry;
      if (next == null || at.isBefore(next)) next = at;
    }
    if (next != null) _lostTimer = Timer(next.difference(now), _checkLost);
  }

  /// Reads the conversation: its answer says lost what is due and nothing
  /// brought, and lets due commands go ([_readAs]).
  Future<void> _checkLost() async {
    if (mounted) await _read();
  }

  @override
  Widget build(BuildContext context) {
    // Asked before the grid was there: it is, after this frame, if the page
    // has entries.
    if (widget.findAsked?.value ?? false) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _takeFind());
    }
    final words = AppLocalizations.of(context)!;
    final brightness = Theme.of(context).brightness;
    final console = consoleTheme(brightness);
    final now = clock.now();
    // Yesterday's «вчера» ([formatTimeNear]): the page is made again at
    // midnight ([_pageDay]).
    String time(DateTime at) => formatTimeNear(words, at, now: now);

    final day = DateTime(now.year, now.month, now.day);
    final locale = Localizations.localeOf(context);
    // Sent to the session as the owner's own words, in the window's
    // language, as everything the window types into a session is.
    _failureWords = (
      goOn: words.conversationFailureGoOn,
      again: words.conversationFailureAgain,
      cutByPermission: turnEndBanner(words, turnCutByPermission),
      cutByClaude: turnEndBanner(words, turnCutByClaude),
    );
    _askWords = words.conversationPermissionAsked;
    _answerWords = (
      allow: words.conversationPermissionAllow,
      rule: words.conversationPermissionRule,
      directory: words.conversationPermissionDirectory,
      acceptEdits: words.conversationPermissionAcceptEdits,
      read: words.conversationPermissionRead,
      deny: words.conversationPermissionDeny,
      late: words.conversationPermissionLate,
      notSent: words.conversationPermissionNotSent,
    );
    final shown = _filtered();
    _takeSections();
    final chosen = _chosenNow();
    final blocked = _blockedNow();
    final working = agentAtWork(widget.session);
    final inTurn = _inTurn(widget.session);
    final recommended = widget.session.summary?.recommended ?? const [];
    final drafts = widget.session.summary?.drafts ?? const [];
    final latest = widget.session.summary?.suggestions ?? const <String>[];
    final sentKey = _sentKey;
    final sent = _book.of(sentKey);
    // Lost only once the page has read what the helper keeps now: one opened
    // again shows what it read before, a prompt sent since missing in it.
    // Said lost by a fresh read on a page that shows prompts, it stays so
    // ([SentPrompts.hold]).
    final showsPrompts = widget.filter.shows(ConversationEntryKind.prompt);
    final lost = <ConversationEntry>[];
    for (final each in sent) {
      if (_book.held(each) ||
          _book.lost(sentKey, each) && _freshFor(_book.lostAt(sentKey, each))) {
        if (showsPrompts) _book.hold(each);
        lost.add(each.entry);
      }
    }
    _wakeForLost(sentKey, sent, working: inTurn);
    final heldAside = _heldAside(words);
    final before = _made;
    final was = _pageOf;
    final page =
        _made != null &&
            identical(_pageOf, shown) &&
            _pageDay == day &&
            _pageLocale == locale &&
            identical(_pageChosen, chosen) &&
            setEquals(_pageBlocked, blocked) &&
            _pageWorking == working &&
            identical(_pageRecommended, recommended) &&
            identical(_pageDrafts, drafts) &&
            listEquals(_pageLatest, latest) &&
            mapEquals(_pageHeld, heldAside) &&
            listEquals(_pageLost, lost) &&
            _pageFit == _pictureFit
        ? _made!
        : _made = conversationPage(
            shown,
            numbered: _madeNumbered = [],
            columns: _pictureFit?.columns ?? 0,
            pictureRows: _pictureFit == null ? null : _pictureRows,
            pictured: _pagePictures = {},
            time: time,
            answered: _answeredIn(_all),
            sent: Set.identity()..addAll(sent.map((each) => each.entry)),
            heldAside: heldAside,
            lost: Set.identity()..addAll(lost),
            lostAside: words.conversationPromptLost,
            unanswered: words.conversationPickerUnanswered,
            ways: widget.filter == HistoryFilter.all,
            chosen: chosen,
            blocked: blocked,
            working: working,
            recommended: recommended,
            drafts: drafts,
            latestWays: latest,
            windowWays: _given.windowWays,
            answerLooks: _answersLooks,
            packet: words.lineCommentsPacket,
          );
    if (before != null && was != null && !identical(page, before)) {
      // A sent prompt its hook brought is where it stood: the reader on it
      // stays on it, not on what the agent answered meanwhile.
      final came = [for (final entry in was) _book.cameAs(entry) ?? entry];
      _carry = (source) =>
          conversationPlaceCarried(before, came, page, shown, source);
    }
    // The prompts' pictures too stand where the page laid out puts them.
    if (!identical(page, before) &&
        (lost.isNotEmpty ||
            (_pageLost?.isNotEmpty ?? false) ||
            _pagePictures.isNotEmpty)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _lostLaid.value++;
      });
    }
    _swaps = _swapsIn(page, shown, words);
    _pageOf = shown;
    _gridTasks = widget.trackerTasks?.revision;
    _pageLost = lost;
    _pageHeld = heldAside;
    _pageDay = day;
    _pageLocale = locale;
    _pageChosen = chosen;
    _pageBlocked = blocked;
    _pageWorking = working;
    _pageRecommended = recommended;
    _pageDrafts = drafts;
    _pageLatest = latest;
    _pageFit = _pictureFit;
    // The marks of the map: the session's task and steps, the prompts, and
    // the errors that ended a turn, as `marked` below picks them. A step
    // said beside its task is marked so: the map leaves it out where their
    // strokes would run together.
    bool isTask(int index) =>
        index >= 0 &&
        index < shown.length &&
        shown[index].kind == ConversationEntryKind.task;
    List<_Mark> marksOf(bool Function(ConversationEntryKind kind) marked) {
      final marks = <_Mark>[];
      for (final (index, frame) in page.frames.indexed) {
        final kind = shown[index].kind;
        if (!marked(kind)) continue;
        marks.add((
          start: frame.start,
          next: index + 1 < page.frames.length
              ? page.frames[index + 1].start
              : null,
          kind: kind,
          beside:
              kind == ConversationEntryKind.now &&
              (isTask(index - 1) || isTask(index + 1)),
        ));
      }
      return marks;
    }

    // The prompts with the tasks and the steps: «добавим туда линии
    // промптов» (the owner, 2026-11-26). Before, a conversation's prompts
    // were drawn only while it said neither: «если по каким-то причинам нет
    // ни Задач, ни Сейчас, показывай Промпты» (the owner, 2026-11-15).
    // No answers: «убери с карты ответы» (the owner, 2026-11-26), where
    // each was a faint band under the steps; nor any other words of the
    // agent's, a picker's question or the ways to go on. The error that
    // ended a turn is: «добавь заодно красную линию в карту Беседы размером
    // как Шаг» (the owner's task 196, 2026-12-08).
    final marks = marksOf(
      (kind) => switch (kind) {
        ConversationEntryKind.task ||
        ConversationEntryKind.now ||
        ConversationEntryKind.prompt ||
        ConversationEntryKind.failure ||
        ConversationEntryKind.cut => true,
        // Nor the question of permission and its answers: they stand at
        // the page's end while it is asked, and go with the answer. Nor
        // the word that a picker's question went unanswered: no prompt.
        ConversationEntryKind.answer ||
        ConversationEntryKind.interim ||
        ConversationEntryKind.aside ||
        ConversationEntryKind.message ||
        ConversationEntryKind.question ||
        ConversationEntryKind.unanswered ||
        ConversationEntryKind.suggestions ||
        ConversationEntryKind.permission ||
        ConversationEntryKind.decision ||
        ConversationEntryKind.permissionAnswers => false,
      },
    );
    _askLit();
    return ColoredBox(
      color: widget.ground ?? console.background,
      child: _withPicker(_withTabs(_body(shown, page, marks, words))),
    );
  }

  /// [page] with [ConversationView.tabs] over its top, under the find bar
  /// where it stands there ([_tabsTop]); over an empty page's words too, so
  /// that a filter that shows nothing can be left.
  Widget _withTabs(Widget page) {
    final tabs = widget.tabs;
    // Laid out again, at another width too, they stand elsewhere over the
    // text with no scroll and no line wrapped to tell it: what they hide is
    // told the grid again (the review of task 225, round 2).
    return LayoutBuilder(
      builder: (context, place) {
        _placeTabsLater();
        _wordsFor(context, place);
        return Stack(
          fit: StackFit.expand,
          children: [
            KeyedSubtree(key: _underTabs, child: page),
            _pinned(),
            if (tabs != null)
              ValueListenableBuilder(
                valueListenable: _tabsTop,
                builder: (context, top, _) => Positioned(
                  top: top,
                  right: DrawerLine.inset,
                  // A wheel and a trackpad over them scroll the page: «над
                  // вкладками не работает колесо» (the review of the owner's
                  // task 225).
                  child: Listener(
                    onPointerSignal: _scrollThrough,
                    onPointerPanZoomStart: _scrollThrough,
                    onPointerPanZoomUpdate: _scrollThrough,
                    onPointerPanZoomEnd: _scrollThrough,
                    child: KeyedSubtree(key: _tabsKey, child: tabs),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  /// Takes the header's words as wide as [place] has the page.
  void _wordsFor(BuildContext context, BoxConstraints place) {
    final words = AppLocalizations.of(context)!;
    final paint = MdPaint.of(context, claudeLinks: true);
    final scaler = MediaQuery.textScalerOf(context);
    final cell = MdGlyphs.cellFor(paint, scaler);
    final width = place.maxWidth - _HistoryMap.roomOf(context);
    // On a low page a line is left clear under the find bar, the header and
    // the tabs, for a match found to be brought out from under them.
    final most = math.min(
      place.maxHeight / 2,
      place.maxHeight -
          MdFindBar.height -
          (widget.tabs == null ? 0 : DrawerLine.handleHeight) -
          cell.height,
    );
    final style = ConsoleFont.of(context)
        .toTextStyle()
        .copyWith(letterSpacing: 0);
    // The page's day: at midnight both say «вчера» ([_pageDay]).
    final now = clock.now();
    final day = DateTime(now.year, now.month, now.day);
    // No command is in the header, where a number is as typed.
    final numbers = _numberLinks(null);
    final was = _pinWords;
    if (was != null &&
        identical(was.sections, _sections) &&
        was.numbers == numbers &&
        was.width == width &&
        was.most == most &&
        was.day == day &&
        was.locale == words.localeName &&
        was.style == style &&
        was.cell == cell) {
      return;
    }
    final waiting = Set<ConversationEntry>.identity()
      ..addAll(_book.of(_sentKey).map((each) => each.entry))
      ..addAll(_held);
    _pinWords = ConversationPinWords(
      entries: _all,
      sections: _sections,
      numbers: numbers,
      picture: words.trackerPicture,
      quiet: waiting.contains,
      time: (at) => formatTimeNear(words, at, now: now),
      day: day,
      locale: words.localeName,
      style: style,
      cell: cell,
      width: width,
      most: most,
    );
  }

  /// The header stuck over the page's top, under the find bar.
  Widget _pinned() => Positioned(
    left: 0,
    right: _HistoryMap.roomOf(context),
    top: 0,
    child: Listener(
      onPointerSignal: _scrollThrough,
      onPointerPanZoomStart: _scrollThrough,
      onPointerPanZoomUpdate: _scrollThrough,
      onPointerPanZoomEnd: _scrollThrough,
      child: ListenableBuilder(
        listenable: Listenable.merge([_pins, _finding]),
        builder: (context, _) {
          final pins = _pins.value;
          // Its rows are places in the conversation they were counted in:
          // a page of another one is laid out before they are counted anew.
          final counted = pins.words, now = _pinWords;
          final words =
              counted == null || identical(counted.sections, now?.sections)
              ? now
              : counted;
          if (words == null || pins.rows.isEmpty) {
            return const SizedBox.shrink();
          }
          final brightness = Theme.of(context).brightness;
          final inks = _inks(brightness);
          final ground = panelGround(brightness);
          return Padding(
            padding: EdgeInsets.only(
              top: _finding.value ? MdFindBar.height : 0,
            ),
            child: ConversationPins(
              stuck: pins.stuck,
              rows: pins.rows,
              words: words,
              paint: MdPaint(
                brightness,
                font: ConsoleFont.of(context),
                claudeLinks: true,
                frameInks: inks,
              ),
              inks: inks,
              links: widget.links,
              folder: widget.session.cwd,
              held: widget.heldTasks,
              ownsAddress: _ownsAddress,
              onAddress: _openTask,
              ground: ground,
              rule: widget.edge ?? inks.said,
              selection: WordsSelectionScope.maybeOf(context),
              onDown: _pressDown,
              onMove: _pressMove,
              onUp: _pinUp,
              onCancel: () => _pressFrom = null,
              hold: switch (HeaderLineScope.maybeOf(context)) {
                final hold? => _holdPins(hold),
                null => null,
              },
            ),
          );
        },
      ),
    ),
  );

  /// The press on the header's [row] let go: brings its entry, unless it
  /// was dragged over the words or a second press soon after chooses one, as
  /// on a filtered page ([_pressUp]).
  void _pinUp(int row, PointerUpEvent event) {
    final from = _pressFrom;
    _pressFrom = null;
    if (from == null || _farFrom(from, event.position)) return;
    final entries = _pins.value.words?.entries;
    if (entries == null || row >= entries.length) return;
    final entry = entries[row];
    _afterDoubleClick(() => _goPin(entry));
  }

  /// Brings [entry], one of the header's, under the header it finds there
  /// and lights it up, a picker's answer with its question and the other
  /// answers; a page that leaves it out opens the whole one at it.
  void _goPin(ConversationEntry entry) {
    final grid = _grid.currentState;
    final page = _made;
    final shown = _pageOf;
    final all = _all;
    // The conversation may have been read anew since the press.
    final row = _places[entry] ?? all.indexOf(entry);
    if (!mounted || grid == null || page == null || shown == null || row < 0) {
      return;
    }
    final run = _sections.runs[row];
    final from = run != null && _answersAt(all, row) ? row - 1 : row;
    final to = run?.last ?? row;
    int indexOf(int place) =>
        shown.indexWhere((each) => identical(each, all[place]));
    var first = indexOf(from);
    if (first < 0) first = indexOf(row);
    if (first < 0) {
      _openEntry(all[from], last: all[to]);
      return;
    }
    act(const Act(OwnerAction.conversationView, what: ActOf.entry));
    final range = _rangeIn(page, first, math.max(first, indexOf(to)));
    _litToPlace = range.start;
    _litPlaces = 3;
    _askLit();
    grid.light(range);
  }

  /// [page] with the picker the session waits on under it, in sight
  /// whatever the page's scroll. Keep the card state mounted while it
  /// hides its contents so it hears an undo or a failed delivery even
  /// after the book has let go of the answers.
  Widget _withPicker(Widget page) {
    final picker = widget.session.picker;
    final answer = widget.onAnswerPicker;
    if (picker == null || answer == null) {
      if (widget.session.codexQuestions.isEmpty) return page;
      return _withFoot(
        page,
        CodexQuestionFoot(
          key: ValueKey('codex-question-${widget.session.id}'),
          session: widget.session,
          onAnswer: widget.onAnswerCodex,
          onBack: widget.onCodexAnswersBack,
          drafts: widget.pickerDrafts,
          onKeysBack: widget.onKeysToPrompt,
        ),
      );
    }
    return _withFoot(
      page,
      PickerCard(
        key: ValueKey(picker.id),
        picker: picker,
        drafts: widget.pickerDrafts,
        keys: widget.pickerKeys,
        heldFor: widget.session.id,
        onAnswer: (answers) => answer(picker, answers),
        onDecline: switch (widget.onDeclinePicker) {
          final decline? => () => decline(picker),
          null => null,
        },
      ),
    );
  }

  /// [page] with [foot] under it, no higher than most of the place.
  Widget _withFoot(Widget page, Widget foot) {
    return LayoutBuilder(
      builder: (context, place) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: page),
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: place.maxHeight * 0.7),
            // No spring: the card would bounce whole under the page, «при
            // скролле пружинит всё окно ответов, а не текст. и это
            // некрасиво» (the owner, 2026-12-02).
            child: SingleChildScrollView(
              physics: const ClampingScrollPhysics(),
              child: foot,
            ),
          ),
        ],
      ),
    );
  }

  Widget _body(
    List<ConversationEntry> shown,
    ({String text, List<MdFrame> frames}) page,
    List<_Mark> marks,
    AppLocalizations words,
  ) {
    final console = consoleTheme(Theme.of(context).brightness);
    return shown.isEmpty
        ? Center(
            child: Text(
              _entries.isEmpty
                  ? words.conversationEmpty
                  : words.historyFilterEmpty,
              style: ConsoleFont.of(
                context,
              ).toTextStyle(color: console.foreground.withValues(alpha: 0.6)),
            ),
          )
        : Stack(
            children: [
              LayoutBuilder(
                builder: (context, box) => Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      // Laid out again at another width, the page moves
                      // under its map with no scroll.
                      child: NotificationListener<ScrollMetricsNotification>(
                        onNotification: (_) {
                          _moved.value++;
                          return false;
                        },
                        // Not told of a match its layout brings into sight.
                        child: NotificationListener<ScrollUpdateNotification>(
                          onNotification: (_) {
                            _scrolled = true;
                            return false;
                          },
                          child: _page(page),
                        ),
                      ),
                    ),
                    _HistoryMap(
                      grid: _grid,
                      marks: marks,
                      moved: _moved,
                      inks: _inks(Theme.of(context).brightness),
                      taskLine: _tasks(Theme.of(context).brightness).line,
                    ),
                  ],
                ),
              ),
              if (!_atRoomEnd)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 8,
                  child: Center(
                    child: ConversationToEnd(
                      label: words.conversationToEnd,
                      onPressed: () {
                        act(
                          const Act(
                            OwnerAction.conversationView,
                            what: ActOf.end,
                          ),
                        );
                        _grid.currentState?.toEnd();
                      },
                    ),
                  ),
                ),
            ],
          );
  }

  /// The entry of [page] starting at [_litOnOpen], whole; null with none.
  MdRange? _flashOf(({String text, List<MdFrame> frames}) page) {
    final lit = _litOnOpen;
    if (lit == null || !page.frames.any((frame) => frame.start == lit.start)) {
      return null;
    }
    return (start: lit.start, end: math.min(lit.end, page.text.length));
  }

  Widget _page(({String text, List<MdFrame> frames}) page) => LayoutBuilder(
    builder: (context, place) {
      final state = _AgentStateWords.of(
        context,
        widget.session,
        width: place.maxWidth,
      );
      _placeState();
      return _fitPictures(context, place, _pageOver(page, place, state));
    },
  );

  /// [page] laid out in [place], with the agent's [state] under its text.
  Widget _pageOver(
    ({String text, List<MdFrame> frames}) page,
    BoxConstraints place,
    _AgentStateWords state,
  ) => Align(
    alignment: Alignment.bottomCenter,
    child: _pressed(
      Stack(
        children: [
          ValueListenableBuilder(
            valueListenable: _covered,
            builder: (context, covered, _) =>
                _gridOf(page, place, covered, state),
          ),
          Positioned.fill(
            child: ListenableBuilder(
              listenable: Listenable.merge([_moved, _lostLaid, _finding]),
              builder: (context, _) => _picturesOver(page),
            ),
          ),
          Positioned.fill(
            child: ListenableBuilder(
              listenable: Listenable.merge([_moved, _lostLaid, _finding]),
              builder: (context, _) => _lostTips(page),
            ),
          ),
          // The agent's state in the page, a blank line under its last
          // entry, as its row on the panel says it: «верни состояние
          // агента в беседу» (the owner, 2026-11-27). It stood there from
          // «состояние пусть будет прям в истории. но добавь пустую
          // строку перед ним» till «убери состояние и истории» (both
          // 2026-11-26).
          Positioned.fill(
            child: IgnorePointer(
              child: ListenableBuilder(
                listenable: _moved,
                builder: (context, _) {
                  // Where it stood, for the frame the page has no layout.
                  final end = _stateUnder =
                      _grid.currentState?.textBottom ?? _stateUnder;
                  if (end == null) return const SizedBox.shrink();
                  // Cut at the find bar, as the page's own lines are: on a
                  // low page the words go up past it.
                  return Padding(
                    padding: EdgeInsets.only(top: end.top),
                    child: Stack(
                      children: [
                        Positioned(
                          left: 0,
                          right: 0,
                          top: end.bottom - end.top + end.cell.height,
                          height: state.lines * end.cell.height,
                          child: _AgentState(
                            session: widget.session,
                            words: state,
                            cell: end.cell,
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    ),
  );

  /// [child], the page laid out in [place], after what it tells the
  /// prompts' pictures: the columns they have and the lines they stand in
  /// at most, as a task's feed has them (task 405). Changed, the page is
  /// made again after this frame, if it has pictures.
  Widget _fitPictures(
    BuildContext context,
    BoxConstraints place,
    Widget child,
  ) {
    final cell = MdGlyphs.cellFor(
      MdPaint.of(context, claudeLinks: true),
      MediaQuery.textScalerOf(context),
    );
    final fit = (
      columns: math.max(1, (place.maxWidth / cell.width).floor()),
      tallest: EntryPictureLayout.tallestIn(place.maxHeight, cell),
    );
    _pictureLayout.cell = cell;
    if (fit != _pictureFit) {
      _pictureFit = fit;
      _pictureLayout.tallest = fit.tallest;
      if ((_pageOf ?? const []).any((each) => each.pictures.isNotEmpty)) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) setState(() {});
        });
      }
    }
    return child;
  }

  /// How many lines the pictures at [paths] stand in, [columns] wide: none
  /// when no picture's size reads, its file gone, and its words with their
  /// marks say it, as in the feed.
  int _pictureRows(List<String> paths, int columns) {
    final drawn = _drawn(paths);
    return drawn.isEmpty ? 0 : _pictureLayout.rowsOf(drawn, columns);
  }

  List<String> _drawn(List<String> paths) => [
    for (final path in paths)
      if (_pictureLayout.sizes.pointsOf(path) case final size?
          when !size.isEmpty)
        path,
  ];

  /// Whether each entry of [a] has the pictures of the one in its place in
  /// [b]: lists equal by [ConversationEntry.==].
  static bool _samePictures(
    List<ConversationEntry> a,
    List<ConversationEntry> b,
  ) {
    for (var i = 0; i < a.length && i < b.length; i++) {
      if (!listEquals(a[i].pictures, b[i].pictures)) return false;
    }
    return true;
  }

  /// The pictures of the prompts of [page] in sight, in the room over
  /// their words ([MdFrame.room]), under the find bar: a press opens one
  /// beside the console ([ConversationView.onOpenFile]); a wheel or a
  /// trackpad over one scrolls the page.
  Widget _picturesOver(({String text, List<MdFrame> frames}) page) {
    final shown = _pageOf;
    final grid = _grid.currentState;
    final pitch = grid?.linePitch;
    final box = _grid.currentContext?.findRenderObject();
    if (_pagePictures.isEmpty ||
        shown == null ||
        grid == null ||
        pitch == null ||
        box is! RenderBox ||
        !box.hasSize) {
      return const SizedBox.shrink();
    }
    final above = _finding.value ? MdFindBar.height : 0.0;
    final cell = _pictureLayout.cell;
    final children = <Widget>[];
    for (final MapEntry(key: index, value: laid) in _pagePictures.entries) {
      if (index >= shown.length || index >= page.frames.length) continue;
      final span = grid.linesBetween(
        page.frames[index].start,
        index + 1 < page.frames.length ? page.frames[index + 1].start : null,
      );
      if (span == null) continue;
      final height = laid.rows * pitch;
      if (span.top + height < above || span.top > box.size.height) continue;
      final paths = _drawn(shown[index].pictures);
      if (paths.isEmpty) continue;
      children.add(
        Positioned(
          left: MdFrame.lead * cell.width,
          top: span.top - above,
          width: laid.columns * cell.width,
          height: height,
          child: Align(
            alignment: Alignment.topLeft,
            child: _passing(
              EntryPictures(
                paths: paths,
                names: [for (final path in paths) path.split('/').last],
                columns: laid.columns,
                layout: _pictureLayout,
                keys: 'conversation',
                id: index,
                onOpen: widget.onOpenFile,
              ),
            ),
          ),
        ),
      );
    }
    return Padding(
      padding: EdgeInsets.only(top: above),
      child: ClipRect(
        child: Stack(clipBehavior: Clip.hardEdge, children: children),
      ),
    );
  }

  /// Whether the press going down came to a picture first: the page's own
  /// listener, under it, hears the same press next.
  bool _onPicture = false;

  /// [child], standing over the page, passing the wheel and the trackpad
  /// on to it, as the feed's pictures do.
  Widget _passing(Widget child) => Listener(
    onPointerDown: (_) => _onPicture = true,
    // Heard before the page's: on a page that does not listen, as the whole
    // conversation, the mark goes with the press.
    onPointerUp: (_) => _onPicture = false,
    onPointerCancel: (_) => _onPicture = false,
    onPointerSignal: (event) {
      if (event is! PointerScrollEvent) return;
      GestureBinding.instance.pointerSignalResolver.register(event, (event) {
        final grid = _grid.currentState;
        final top = grid?.map(const [])?.top;
        if (grid == null || top == null || event is! PointerScrollEvent) {
          return;
        }
        grid.scrollTo(top + event.scrollDelta.dy);
      });
    },
    onPointerPanZoomStart: (event) {
      _panning?.cancel();
      _panning = _grid.currentState?.drag(
        DragStartDetails(globalPosition: event.position, kind: event.kind),
        () => _panning = null,
      );
    },
    onPointerPanZoomUpdate: (event) => _panning?.update(
      DragUpdateDetails(
        globalPosition: event.position,
        delta: Offset(0, event.panDelta.dy),
        primaryDelta: event.panDelta.dy,
      ),
    ),
    onPointerPanZoomEnd: (_) {
      _panning?.end(DragEndDetails(primaryVelocity: 0));
      _panning = null;
    },
    child: child,
  );

  /// A tip at the red mark of each prompt of [page] said lost, under the
  /// pointer as the window's buttons have theirs: what is known of it.
  /// «стрелка у сообщения красная, т.е. есть какая-то ошибка. но нигде нет
  /// информации, какая» (the owner, task 205; task 314). The window knows
  /// only that the session's hook has not brought it for [SentPrompts.patience]
  /// ([SentPrompts.lost]), never why: the tip names no reason. The page
  /// under the mark takes the pointer there as anywhere ([_SeeThrough]).
  Widget _lostTips(({String text, List<MdFrame> frames}) page) {
    final lost = _pageLost;
    final shown = _pageOf;
    final grid = _grid.currentState;
    final box = _grid.currentContext?.findRenderObject();
    if (lost == null ||
        lost.isEmpty ||
        shown == null ||
        grid == null ||
        box is! RenderBox ||
        !box.hasSize) {
      return const SizedBox.shrink();
    }
    final tip = AppLocalizations.of(context)!
        .conversationPromptLostTip(SentPrompts.patience.inSeconds);
    // The find bar stands over the text's first lines.
    final above = _finding.value ? MdFindBar.height : 0.0;
    final origin = box.localToGlobal(Offset.zero).dx;
    return Stack(
      children: [
        for (final entry in lost)
          if (shown.indexWhere((each) => identical(each, entry))
              case final index when index >= 0 && index < page.frames.length)
            if (grid.markOf(page.frames[index].start) case final mark?
                when mark.top >= above &&
                    mark.bottom <= box.size.height &&
                    mark.right > mark.left)
              Positioned(
                key: ObjectKey(entry),
                left: mark.left - origin,
                top: mark.top,
                width: mark.right - mark.left,
                height: mark.bottom - mark.top,
                child: _SeeThrough(
                  child: Tooltip(message: tip, child: const SizedBox.expand()),
                ),
              ),
      ],
    );
  }

  /// Where in [page], made of [shown], each digit of [_heldDigits] stands:
  /// the `3` of its count line under its entry.
  Map<int, String> _swapsIn(
    ({String text, List<MdFrame> frames}) page,
    List<ConversationEntry> shown,
    AppLocalizations words,
  ) {
    if (_heldDigits.isEmpty) return const {};
    final under = '  \n${_escaped(words.conversationHeldUnder('3'))}';
    final digitAt =
        3 + _escaped(words.conversationHeldUnder('\u0000')).indexOf('\u0000');
    final swaps = <int, String>{};
    for (final (index, entry) in shown.indexed) {
      final digit = _heldDigits[entry];
      if (digit == null || index >= page.frames.length) continue;
      final start = page.frames[index].start;
      final end = index + 1 < page.frames.length
          ? page.frames[index + 1].start
          : page.text.length;
      final at = page.text.lastIndexOf(under, end - under.length);
      if (at < start) continue;
      swaps[at + digitAt] = '$digit';
    }
    return swaps;
  }

  Widget _gridOf(
    ({String text, List<MdFrame> frames}) page,
    BoxConstraints place,
    _Cover covered,
    _AgentStateWords state,
  ) => MdGridView(
    key: _grid,
    text: page.text,
    frames: page.frames,
    numbers: _numbersOf(page.text),
    look: MdLook.text,
    claudeLinks: true,
    frameInks: conversationPageInks(
      _inks(Theme.of(context).brightness),
      Theme.of(context).brightness,
    ),
    links: widget.links,
    folder: widget.session.cwd,
    taskFolders: () => widget.heldTasks?.folders ?? const [],
    taskFoldersPending: () => widget.heldTasks?.foldersPending,
    pageKey: widget.session.conversation?.key,
    swaps: _swaps,
    quoteTo: () => chosenWays.quoteFor(widget.session.id),
    // A way to go on under a Command-click goes into the prompt, and the
    // grid lets it be; a task's number in it is the grid's ([_wayUnder]).
    commandTaken: (global) =>
        chosenWays.takes(widget.session.id) && _wayUnder(global) != null,
    maxHeight: place.maxHeight,
    followEnd: true,
    endHolds: true,
    // A blank line under the text, the agent's state's ([_AgentState]),
    // and room under it, always: «внизу истории всегда должна быть пустая
    // строка», and no scroll past it, «скролл истории сделай до границ
    // содержимого - т.е. не поднимай историю выше нижней границы» (the
    // owner, 2026-11-26). Before, the page scrolled on until its last line
    // stood at the top, as a file's tab does. A short page gives up the
    // room before the state goes over its top.
    // A blank line over the first entry: «наверху сделай оступ в одну
    // строку - и в беседе, и в задаче» (the owner, 2026-11-29).
    startLines: 1,
    endLines: 1 + state.lines + _AgentState.room,
    endRoom: _AgentState.room,
    // A match found under the tabs or the header is brought out of them.
    covered: covered.corner,
    coveredDown: covered.down,
    coveredWhole: covered.whole,
    coverRides: covered.rides,
    // The map's window shows where the page stands.
    scrollbar: false,
    findable: true,
    // Read back from the last words: «поиска в беседе и задачах веди снизу
    // вверх. т.е. 1-я найденная в самом низу» (the owner, 2026-11-30).
    findsUp: true,
    ownsAddress: _ownsAddress,
    onAddress: _openTask,
    chosen: widget.chosen,
    onFinding: (finding) => _finding.value = finding,
    place: _placeOpened(page, _pageOf ?? const []),
    flash: _flashOf(page),
    onEnd: _ended,
    onRoomEnd: _roomEnded,
    onPlace: (place) {
      _moved.value++;
      if (!(_grid.currentState?.atEnd ?? true)) {
        _told = place;
        _placeTold = true;
        widget.onPlace?.call(place);
      }
    },
    moved: _carry,
  );

  /// [grid], whose clicks open their entries in the whole conversation
  /// when the page shows only some of them.
  Widget _pressed(Widget grid) => _withChanges(_pressable(grid));

  Widget _pressable(Widget grid) => widget.filter == HistoryFilter.all
      ? _waysPressed(grid)
      : widget.onWhole == null &&
            widget.onConsole == null &&
            widget.onAnswerPermission == null
      ? grid
      : MouseRegion(
          // The entry under the pointer lit up, to say a press opens it:
          // «в фильтрах выделяй строку при ведении мышью. чтобы было видно,
          // что на неё можно нажать» (the owner, 2026-11-16).
          onHover: (event) => _hover.value = event.position,
          onExit: (_) => _hover.value = null,
          child: Listener(
            onPointerDown: _pressDown,
            onPointerMove: _pressMove,
            onPointerUp: _pressUp,
            onPointerCancel: (_) => _pressFrom = null,
            child: Stack(
              children: [
                grid,
                Positioned.fill(
                  child: IgnorePointer(
                    child: CustomPaint(
                      key: const ValueKey('conversation-lit'),
                      painter: _LitPainter(
                        lit: () => switch (_lit()) {
                          final span? => [
                            (
                              top: span.top,
                              bottom: span.bottom,
                              left: null,
                              right: null,
                            ),
                          ],
                          null => switch (_hover.value) {
                            final at? => _answerLit(at),
                            null => const [],
                          },
                        },
                        colour: consoleTheme(Theme.of(context).brightness)
                            .foreground
                            .withValues(alpha: _LitPainter.alpha),
                        repaint: Listenable.merge([_hover, _moved]),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
}

/// A stroke of the map: where its entry starts, where the next starts, its
/// kind, and, for a step, whether it was said beside its task and the mark of
/// the task History stands it right under, to which a press on it goes.
typedef _Mark = ({
  int start,
  int? next,
  ConversationEntryKind kind,
  bool beside,
});

/// What hides the page's text ([_ConversationViewState._covered]).
typedef _Cover = ({Rect? corner, double down, double whole, bool rides});

/// The rows of the page's header, and the words they are places in.
typedef _Pins = ({
  ConversationPinWords? words,
  ConversationStuck stuck,
  List<ConversationPinned> rows,
});

/// The map's strokes where the map draws them, whether each is drawn, the
/// part of the page in sight, and where the page stands on the map.
typedef _Scaled = ({
  List<double> marks,
  List<double> heights,
  List<bool> shown,
  MdMapFrame frame,
});

/// The map of History on its right: the session's task and step
/// (`set_summary`), each prompt and each error that ended a turn a stroke
/// where they stand in the page, and the part of the page in sight. A press
/// takes the part in sight's middle there, a drag takes the part in sight
/// along; under the pointer, an outline of the window where a press there
/// takes the part in sight.
/// TODO.md, the owner's, 2026-11-15: «у истории сделать mini-map справа.
/// задача: быстро переходить по промптам и сводкам из set_summary». Nothing
/// on it while the page fits.
///
/// The map draws the page at one scale, two lines of the page a point, as
/// History 2's map drew its page ([MdMapFrame]): «в истории 2 видимая
/// часть карты ограничена. давай сделаем также в истории» (the owner,
/// 2026-11-26). A page drawn shorter than the map stands at its bottom,
/// a longer one slides under it as the page scrolls.
class _HistoryMap extends StatelessWidget {
  const _HistoryMap({
    required this.grid,
    required this.marks,
    required this.moved,
    required this.inks,
    required this.taskLine,
  });

  final GlobalKey<MdGridViewState> grid;
  final List<_Mark> marks;
  final Listenable moved;

  /// The page's colours: each stroke in its entry's band on the page,
  /// a prompt's, a task's and a step's: «цвета линий приведи
  /// в соответствие с цветами в истории» (the owner, 2026-11-26).
  final MdFrameInks inks;

  /// A task's stroke: the line down its band on the page, brighter than its
  /// ground: «сделай линию Задачи на карте ярче» (the owner, 2026-11-26),
  /// where it was the band's ground.
  final Color taskLine;

  /// What the map takes from the page's width, its line with it.
  static double roomOf(BuildContext context) =>
      widthOf(context) + MdPageMap.rule;

  /// How wide the map is: a character of the page, «ширину minimap
  /// выровняй по ширине символов истории» (the owner, 2026-11-15), «сделай
  /// карту шириной в 1 символ» (2026-11-26), where it was two.
  static double widthOf(BuildContext context) => MdGlyphs.cellFor(
    MdPaint.of(context, claudeLinks: true),
    MediaQuery.textScalerOf(context),
  ).width;

  /// Whether a stroke of [kind] is as high as all its entry's lines: a
  /// prompt, «сделай все строки промпта» (the owner, 2026-11-26), and since
  /// the owner's task 196 every mark of the map, «если ошибка занимает
  /// несколько строк, то пусть это будет видно в карте. проверь и цели
  /// с шагами - это общий принцип» (2026-12-08).
  static bool banded(ConversationEntryKind kind) => switch (kind) {
    ConversationEntryKind.prompt ||
    ConversationEntryKind.task ||
    ConversationEntryKind.now ||
    ConversationEntryKind.failure ||
    ConversationEntryKind.cut => true,
    ConversationEntryKind.answer ||
    ConversationEntryKind.interim ||
    ConversationEntryKind.aside ||
    ConversationEntryKind.message ||
    ConversationEntryKind.question ||
    ConversationEntryKind.unanswered ||
    ConversationEntryKind.suggestions ||
    ConversationEntryKind.permission ||
    ConversationEntryKind.decision ||
    ConversationEntryKind.permissionAnswers => false,
  };

  /// A step's stroke on the map: the answers' grey with half its task's
  /// band in it, «"Сейчас" сделай чуть поярче» (the owner, 2026-11-26).
  static Color stepOf(Brightness brightness, Color task) =>
      historyStepGround(brightness, task);

  /// How many lines of the page a point of the map takes: «сожми карту
  /// вдвое» (the owner, 2026-11-26), where it took one.
  static const _linesAPoint = 2;

  /// The page as the map draws it, [height] high: where each stroke is,
  /// where the part in sight starts and how high it is; null while the page
  /// fits its place or is not laid out.
  _Scaled? _scaled(double height, double line) {
    final map = grid.currentState?.map(
      [for (final mark in marks) mark.start],
      ends: [
        for (final mark in marks)
          if (_HistoryMap.banded(mark.kind)) mark.next,
      ],
    );
    if (map == null || map.whole <= map.view + 1 || height <= 0) return null;
    final frame = MdMapFrame(
      whole: map.whole,
      view: map.view,
      top: map.top,
      height: height,
      scale: 1 / (line * _linesAPoint),
    );
    // A mark whose line is not counted yet is left off the map, not put
    // at its top: the layout counts up from the end a bit at a time.
    final counted = [for (final at in map.at) at != null];
    final at = [for (final at in map.at) frame.mapY(at ?? 0)];
    // A mark as high as all its lines: «полоса промпта показывает сейчас
    // только первую строку. сделай все строки промпта» (the owner,
    // 2026-11-26), the task, the steps and the errors too since task 196
    // ([banded]). A point for its first line and the map's
    // scale for each line after it, so that an entry of two lines stands
    // taller than one of a line: at the scale alone two lines came to
    // a point, as high as one line's stroke. The stroke so reaches a line
    // of the page past its entry's last: over the blank line before the
    // next entry to that one's top, and half a point into a step that
    // stands right under its task or its step with no blank line. Strokes
    // of entries one after another so run together below ([apart]), tall
    // or not, as strokes of a line each always did.
    final heights = <double>[];
    var banded = 0;
    for (final (index, mark) in marks.indexed) {
      heights.add(
        _HistoryMap.banded(mark.kind)
            ? 1 +
                  math.max(
                        0.0,
                        map.till[banded++] - (map.at[index] ?? 0) - line,
                      ) *
                      frame.scale
            : 1.0,
      );
    }
    // On the map: counted, and partly in its height at the least. A stroke
    // of the page slid off the map is not drawn, and is no neighbour to
    // leave another out by: a step past the map's bottom hid a tall step
    // above it that the map showed whole. One partly on it is drawn, cut at
    // its edge, and is a neighbour as any.
    final onMap = [
      for (final (index, y) in at.indexed)
        counted[index] && y + heights[index] > 0 && y < height,
    ];
    // A step beside its task is left out only where their lines, a point
    // each, would run together: «линию Сейчас под Задача убирай только
    // в том случае, если она в miniMap сливается с Задачей. если между
    // ними есть хотя бы 1 pt, то оставляй» (the owner, 2026-11-15).
    // Between two strokes as high as their lines, the room from the one
    // above's bottom to the other's top: under a point, they run together,
    // and a tall stroke that reaches the next one's top runs into it.
    // Counted on the page, not on the map, and a hair short of a point is a
    // point: the map's shift by a scroll of a fraction of a point took 1 pt
    // to 0.9999… and hid a step (codex's review of task 196, round 2).
    bool apart(int upper, int lower) =>
        ((map.at[lower] ?? 0) - (map.at[upper] ?? 0)) * frame.scale -
            heights[upper] >=
        1 - 1e-6;
    bool runsInto(int index, int other) =>
        other >= 0 &&
        other < marks.length &&
        onMap[other] &&
        marks[other].kind == ConversationEntryKind.task &&
        !(other < index ? apart(other, index) : apart(index, other));
    final shown = [
      for (final (index, mark) in marks.indexed)
        onMap[index] &&
            (!mark.beside ||
                !(runsInto(index, index - 1) || runsInto(index, index + 1))),
    ];
    // Of steps one after another on the map, one is left out the same way,
    // the later kept: «двойные Сейчас показывай также как Задачу и Сейчас
    // - только если между ними есть 1 pt» (the owner, 2026-11-15). Walked
    // up from the end, a step is set against the step drawn below it. An
    // error between them is passed by and never left out: drawn over the
    // steps, it is seen whatever stands by it.
    int? below;
    for (var index = marks.length - 1; index >= 0; index--) {
      final kind = marks[index].kind;
      if (kind == ConversationEntryKind.task) {
        below = null;
      } else if (kind != ConversationEntryKind.now || !shown[index]) {
        continue;
      } else if (below != null && !apart(index, below)) {
        shown[index] = false;
      } else {
        below = index;
      }
    }
    // The part in sight stays on the map when the page goes past its end
    // and springs back: «при скролле вниз за нижнюю границы окно сейчас
    // выходит за пределы окна истории» (the owner, 2026-11-16).
    return (marks: at, heights: heights, shown: shown, frame: frame);
  }

  /// The strokes on [canvas], a map of [size]: a prompt's and a step's in
  /// their band's colour on the page ([inks]), a task's in the line down its
  /// band ([taskLine]), and an error's that ended a turn in the red of its ∷
  /// on the page ([MdPaint.failure]), as long as a step's and where a step's
  /// stands, «добавь заодно красную линию в карту Беседы размером как Шаг»
  /// (the owner's task 196, 2026-12-08), and as high as all its lines, as
  /// every mark ([banded]).
  void _strokes(Canvas canvas, Size size, _Scaled map, Color failure) {
    final stroke = strokeOf(size.width);
    // «в minimap текущее окно очено плохо видно. сейчас в minimap Задача
    // и Сейчас не отличить», then «окно выделяй цветом блока истории без
    // заливки. пункты тонкой линией» (the owner, 2026-11-15): the part in
    // sight framed in the History's colour, the session's task a thin line
    // across the map; its step a line on the left, a prompt one on the
    // right: «добавим туда линии промптов (прижаты вправо, размер у всех
    // линий одинаковый)», «сейчас прижми к левому краю без отступа» (the
    // owner, 2026-11-26), where a step was a dot in the middle; each in its
    // entry's band on the page, «цвета линий приведи в соответствие
    // с цветами в истории» (2026-11-26), where a task and a step were the
    // tasks' line's green and a prompt the page's words'.
    for (final (index, y) in map.marks.indexed) {
      if (!map.shown[index]) continue;
      final kind = marks[index].kind;
      if (kind.brokeATurn) continue;
      canvas.drawRect(
        switch (kind) {
          ConversationEntryKind.now => Rect.fromLTWH(
            0,
            y,
            stroke,
            map.heights[index],
          ),
          ConversationEntryKind.prompt => Rect.fromLTWH(
            size.width - stroke,
            y,
            stroke,
            map.heights[index],
          ),
          _ => Rect.fromLTWH(0, y, size.width, map.heights[index]),
        },
        Paint()
          ..color = switch (kind) {
            ConversationEntryKind.prompt => inks.saidGround,
            ConversationEntryKind.now => inks.stepGround,
            _ => taskLine,
          },
      );
    }
    // The errors last, over a step or a task a point by them: a step's
    // stroke run into one hid its red.
    final red = Paint()..color = failure;
    for (final (index, y) in map.marks.indexed) {
      if (map.shown[index] && marks[index].kind.brokeATurn) {
        canvas.drawRect(Rect.fromLTWH(0, y, stroke, map.heights[index]), red);
      }
    }
  }

  /// How far a step's stroke stands off a prompt's at the least.
  static const gap = 1.0;

  /// How long a step's and a prompt's stroke are, on a map [width] wide:
  /// all one length, «размер у всех линий одинаковый» (the owner,
  /// 2026-11-26).
  static double strokeOf(double width) => math.max(1.0, (width - gap) / 2);

  @override
  Widget build(BuildContext context) {
    final failure = MdPaint.of(context, claudeLinks: true).failure;
    return MdPageMap(
      name: 'conversation-map',
      grid: grid,
      width: widthOf(context),
      moved: moved,
      page: (height, line) => switch (_scaled(height, line)) {
        final map? => (
          frame: map.frame,
          strokes: (canvas, size) => _strokes(canvas, size, map, failure),
        ),
        null => null,
      },
    );
  }
}

/// A step's stroke on History's map, under its task's [task] one: the
/// answers' grey with half the task's in it, «"Сейчас" сделай чуть поярче»
/// (the owner, 2026-11-26).
Color historyStepGround(Brightness brightness, Color task) =>
    Color.lerp(answerGround(brightness), task, 0.5)!;

/// The words of History's tasks and steps, on the page and in its header:
/// the tasks' [words] a third of the way to the console's ground, «у Задач
/// цвет должен быть тусклее» (the owner, 2026-11-27).
Color historyTaskWords(Brightness brightness, Color words) =>
    Color.lerp(words, consoleTheme(brightness).background, 0.2)!;

/// The words of History's steps («Сейчас»), there and there: as the
/// steps' times were, the tasks' words of before (0.35 of the way to the
/// ground) at 0.7 over it. «сделай "Сейчас" как сейчас время у Сейчас»
/// (the owner, 2026-11-27).
Color historyStepWords(Brightness brightness, Color words) =>
    Color.lerp(words, consoleTheme(brightness).background, 0.545)!;

/// The words of [_AgentState], and how many lines of the page they take:
/// the grid keeps that many under its text, and is told before it is laid
/// out.
///
/// The state in its colour, and after it, quiet, what the session says it
/// waits for and till when, in the words of its card: «можем Ждёт из
/// карточки перенести и в Беседу? рядом с состоянием?» (the owner's task
/// 636, 2026-12-30). Those are the session's own, up to 300 characters, and
/// go on to as many lines as they need under the state's first letter; the
/// state alone is one line, cut where the page is too narrow.
final class _AgentStateWords {
  const _AgentStateWords._({
    required this.said,
    required this.strut,
    required this.width,
    required this.lines,
  });

  factory _AgentStateWords.of(
    BuildContext context,
    AgentSession session, {
    required double width,
  }) {
    final words = AppLocalizations.of(context)!;
    final brightness = Theme.of(context).brightness;
    final scaler = MediaQuery.textScalerOf(context);
    // Each letter in its cell of the page, as the grid draws them: no
    // spacing but the type's own, where the text took Material's 0.25
    // from the theme: «в состоянии буквы должны быть в своих ячейках.
    // сейчас строка шире, чем должна быть» (the owner, 2026-11-27).
    final quiet = ConsoleFont.of(context)
        .toTextStyle(
          color: consoleTheme(brightness).foreground.withValues(alpha: 0.6),
        )
        .copyWith(letterSpacing: 0);
    final waits = sessionWaitWords(words, session, now: clock.now());
    final said = TextSpan(
      children: [
        TextSpan(
          text: agentSessionStateLabel(words, session),
          style: TextStyle(
            color: agentStateColour(
              agentSessionShownState(session),
              brightness,
            ),
          ),
        ),
        if (waits != null) TextSpan(text: ' · ${wholeCommands(waits)}'),
      ],
    );
    final cell = MdGlyphs.cellFor(
      MdPaint.of(context, claudeLinks: true),
      scaler,
    );
    // To the edge the page's own text ends at, and a hair over it: a line
    // that fills its cells is not to wrap for a rounding.
    final columns = (width / cell.width).floor() - _AgentState.indent;
    final room = math.max(columns, 1) * cell.width + 0.01;
    final styled = TextSpan(style: quiet, children: [said]);
    if (waits == null) {
      return _AgentStateWords._(
        said: styled,
        strut: null,
        width: room,
        lines: 1,
      );
    }
    // Measured in the style [Text] draws them in, the theme's under theirs.
    final style = DefaultTextStyle.of(context).style.merge(quiet);
    // Every line as tall as the page's: a letter of another font, an emoji,
    // would make its own taller.
    final strut = StrutStyle.fromTextStyle(style, forceStrutHeight: true);
    final painter = TextPainter(
      text: TextSpan(style: style, children: [said]),
      textDirection: TextDirection.ltr,
      textScaler: scaler,
      strutStyle: strut,
    )..layout(maxWidth: room);
    final lines = painter.computeLineMetrics().length;
    painter.dispose();
    return _AgentStateWords._(
      said: styled,
      strut: strut,
      width: room,
      lines: lines,
    );
  }

  final TextSpan said;

  /// What keeps their lines the page's height when they say what the session
  /// waits for; null when they do not, and are one line.
  final StrutStyle? strut;

  /// The room they wrap in.
  final double width;

  final int lines;

  Widget get text => switch (strut) {
    final strut? => SizedBox(
      width: width,
      child: Text.rich(said, strutStyle: strut),
    ),
    null => Text.rich(
      said,
      maxLines: 1,
      softWrap: false,
      overflow: TextOverflow.ellipsis,
    ),
  };
}

/// The agent's state at the end of History's page, as its row on the panel
/// says it: the row's sign in the column of the entries' marks, and its
/// [words] where an entry's words start, as the session's status line has
/// them.
class _AgentState extends StatelessWidget {
  const _AgentState({
    required this.session,
    required this.words,
    required this.cell,
  });

  final AgentSession session;

  final _AgentStateWords words;

  /// The page's cell: the line's height, and a mark's column.
  final Size cell;

  /// The columns before its words: two characters in, «сделай у состояние
  /// отступ в два символа» (the owner, 2026-11-26), and the sign's two.
  static const indent = 4;

  /// The blank lines under it the page ends in: «вместо 7 строк сделай 5
  /// строк» (the owner, 2026-11-27), after «после состояния агента
  /// в беседе пространство в 10 строк» and «сделай 7 строк вместо 10»
  /// that day; one till then.
  static const room = 5;

  /// The side of the sign at the most, the status line's.
  static const _markSize = 12.0;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final still = consoleTheme(brightness).foreground.withValues(alpha: 0.6);
    final muted = SessionSectionsScope.mutedOf(context);
    final mark = sessionMark(
      session,
      brightness == Brightness.dark ? saqlumeDarkTheme : saqlumeTheme,
      isMuted: muted.contains(session.id),
      unseen: isCalling(session, muted: muted),
      still: still,
      mutedAccent: still,
    );
    final side = math.min(_markSize, cell.height);
    return Row(
      key: const ValueKey('conversation-agent-state'),
      crossAxisAlignment: words.strut == null
          ? CrossAxisAlignment.center
          : CrossAxisAlignment.start,
      children: [
        SizedBox(width: 2 * cell.width),
        SizedBox(
          width: 2 * cell.width,
          // Beside the first line of the words.
          height: cell.height,
          child: mark == null
              ? null
              : Align(
                  alignment: Alignment.centerLeft,
                  child: SizedBox.square(
                    dimension: side,
                    child: FittedBox(child: mark),
                  ),
                ),
        ),
        Flexible(child: words.text),
      ],
    );
  }
}

/// The entry of a filtered page under the pointer, lit up across the page.
/// How much of the console's text colour lights up what the pointer is
/// on: an entry, a way to go on, a word under an entry of a task's feed.
const conversationLitAlpha = 0.08;

/// Lines lit up, in points from the grid's top left: all of its width
/// unless [left] and [right] say.
typedef _LitLine = ({double top, double bottom, double? left, double? right});

class _LitPainter extends CustomPainter {
  _LitPainter({required this.lit, required this.colour, super.repaint});

  /// How much of the console's text colour lights an entry up.
  static const alpha = conversationLitAlpha;

  /// What it lights up: an entry's lines, a way's words on its line, an
  /// answer's words on each of its lines.
  final List<_LitLine> Function() lit;
  final Color colour;

  @override
  void paint(Canvas canvas, Size size) {
    for (final span in lit()) {
      final top = span.top.clamp(0.0, size.height);
      final bottom = span.bottom.clamp(0.0, size.height);
      final left = (span.left ?? 0).clamp(0.0, size.width);
      final right = (span.right ?? size.width).clamp(0.0, size.width);
      if (bottom <= top || right <= left) continue;
      canvas.drawRect(
        Rect.fromLTRB(left, top, right, bottom),
        Paint()..color = colour,
      );
    }
  }

  @override
  bool shouldRepaint(_LitPainter old) => old.colour != colour;
}

/// [child], hit by the pointer as any other, without standing in the way
/// of what is drawn under it: the page under a tip at a lost prompt's mark
/// ([_ConversationViewState._lostTips]) takes its presses, its selection
/// and its hover there as anywhere.
final class _SeeThrough extends SingleChildRenderObjectWidget {
  const _SeeThrough({required super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderSeeThrough();
}

final class _RenderSeeThrough extends RenderProxyBox {
  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    super.hitTest(result, position: position);
    return false;
  }
}

/// The way down of a page scrolled up, as Claude Code offers it under its
/// conversation: «Jump to bottom», in the window's words. It casts
/// Material's shadow of a raised tooltip, to stand off the page under it:
/// «кнопке "Перейти вниз" добавь тень» (the owner, 2026-11-13).
class ConversationToEnd extends StatelessWidget {
  const ConversationToEnd({
    super.key,
    required this.label,
    required this.onPressed,
  });

  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final console = consoleTheme(brightness);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onPressed,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: promptGround(brightness),
            borderRadius: BorderRadius.circular(4),
            boxShadow: kElevationToShadow[4],
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            child: Text(
              label,
              style: ConsoleFont.of(context)
                  .toTextStyle(color: console.foreground),
            ),
          ),
        ),
      ),
    );
  }
}

/// [entries] as one markdown page, each in a frame of its own ([MdFrame]),
/// as Claude Code draws its messages: the owner's words behind its pointer
/// `❯` on the prompt's ground, the agent's answer behind its dot `⏺`, a
/// fence it left open closed so that it does not take what comes after, and
/// a picker's question, with its ways, as an answer behind `?`: «сейчас
/// в беседе мы показываем только ответы. нужен вопрос» (the owner's task
/// 75, 2026-12-03); the session's task behind `◆` on its band in its words
/// ([MdInk.accent]), and
/// what it does now behind `◇` on a quieter one ([MdGround]), as «История
/// 2» draws them. Each one's [time]
/// on the right of its first line, and lines broken where they were
/// written. The owner's word of
/// 2026-11-12: «ответы начинаются с большой круглой точки как в claude»,
/// «промпты с какой-то специальной стрелки вправо как в claude. фон как
/// сейчас у промпта в сводке», «ещё нужно добавить Сейчас и Задача», and
/// after it «давай добавим задаче и сейчас значки», «цвет сделаем зеленым
/// цветом приложения», «без слова "Задача". у задачи вся строка жирным»,
/// «давай сделаем у "Сейчас" контурный ромбик».
///
/// No line of the session's state after them: «убери из истории текущее
/// состояние» (the owner, 2026-11-13); the console's line of state says it.
///
/// A prompt right after a prompt stands under it, one ground, unless it is
/// one of [answered]: the agent answered between them, or asked a picker's
/// question, on a page that leaves its words out. A picker's answer and
/// the prompts beside it stand apart all the same ([_pickedAt]).
///
/// A picker's question stands behind `?`, as the agent's words, with its
/// ways a list, or, not [ways], only its name and itself: «но тут без
/// вариантов ответов. только название, вопрос и мой ответ» (the owner's
/// task 75, 2026-12-03, of the Prompts). The owner's answer to it, a prompt
/// of the same moment ([pickerAnswersInPlace]), stands right under it with
/// no time, and a question after it, of the same picker, without one too:
/// the picker's time once, by its first question. A question sent with no
/// answer has in its answer's place [unanswered], the page's words for it
/// (a dash on a page given none), behind the answer's `❯`, quiet, mark and
/// all, its words in italics, as nobody types them: «нужно что-то явно
/// написать» (the owner's task 209, 2026-12-10).
///
/// The ways to go on the session gave stand behind `›`, a line each, with
/// no time: «добавь подсказки в
/// историю. после выбора подсказки помечай тусклым. когда агент уйдёт
/// работать, все помечай тусклым, но не удаляй из истории» (the owner,
/// 2026-11-26). A way [chosen] is quiet; all of them once the agent is
/// [working], or the owner's prompt or the session's next ways came after
/// them: the ways stand under each answer they go with, and only the
/// latest are to be chosen. One the session
/// [recommended] wears a star before it, one of its [drafts] a pencil, as
/// the field had them: «как будто у подсказок пропали звездочки
/// у рекомендуемых» (the owner, 2026-11-27). The entry keeps the ways
/// alone: the session's latest say which. The window's own ways after an
/// error, [windowWays] ([failureWaysIn]), say theirs themselves, and are
/// never drafts.
///
/// A packet of the owner's comments on what the session changed is one line,
/// [packet]'s, which opens them (task 453).
({String text, List<MdFrame> frames}) conversationPage(
  List<ConversationEntry> entries, {
  required String Function(DateTime at) time,
  Set<ConversationEntry> answered = const {},
  Set<ConversationEntry> sent = const {},
  Map<ConversationEntry, String> heldAside = const {},
  Set<ConversationEntry> lost = const {},
  String lostAside = '',
  String unanswered = '—',
  Set<String> chosen = const {},
  Set<String> blocked = const {},
  bool working = false,
  List<String> recommended = const [],
  List<String> drafts = const [],
  List<String>? latestWays,
  Map<ConversationEntry, List<String>> windowWays = const {},
  Map<ConversationEntry, PermissionAnswersLook> answerLooks = const {},
  bool ways = true,
  List<(int, int)>? numbered,
  int columns = 0,
  int Function(List<String> paths, int columns)? pictureRows,
  Map<int, ({int columns, int rows})>? pictured,
  String Function(int count)? packet,
}) {
  bool answers(int index) => _answersAt(entries, index);
  final text = StringBuffer();
  final frames = <MdFrame>[];
  for (final (index, entry) in entries.indexed) {
    if (index > 0) text.write('\n\n');
    final start = text.length;
    // A held send's: quiet, and its count and Esc, if any, under it.
    final label = heldAside[entry];
    final aside = time(entry.at);
    final under = label == null || label.isEmpty ? null : _escaped(label);
    switch (entry.kind) {
      case ConversationEntryKind.decision || ConversationEntryKind.prompt:
        final answer = answers(index);
        // A picker answer's questions bold: «в истории и сводке в строке
        // после пикера сделай вопрос со стрелкой другим цветом», at last
        // «верни обычный цвет промпта, но сделай жирным» (the owner,
        // 2026-11-13); a line a question, broken as markdown breaks one.
        // A command the owner ran with `!` as he typed it, no picker's, its
        // `!` the mark: «команды пиши не как "> !ls", а как "! ls"» (the
        // owner, 2026-11-28).
        final command = !answer && entry.text.startsWith('!');
        final comments = packet == null ? null : entry.commentsPacket;
        final said = comments != null
            ? (
                text: packet!(comments.count),
                questions: const <({int start, int end})>[],
              )
            : command
            ? (
                text: _typed(
                  entry.text.substring(1).replaceFirst(_leadingSpaces, ''),
                ),
                questions: const <({int start, int end})>[],
              )
            : pickerLines(
                unmarkQuestions(
                  // A fence left open closed, as an answer's is: else the
                  // page read all under it as code, the agent's answers and
                  // the owner's next prompts (the review of task 295).
                  conversationLinesBroken(
                    pickerColons(conversationFenceClosed(entry.text)),
                  ),
                ),
                lineBreak: '  \n',
              );
        // The pictures sent with it in the room over its words, as a task's
        // feed has an entry's (task 405), left of its time; none for a
        // command. A message of pictures alone has a blank line for its
        // last line, as the feed's: its frame needs words.
        final hasPictures = !command && entry.pictures.isNotEmpty;
        final missed = lost.contains(entry);
        final shownAside = answer
            ? null
            : missed
            ? lostAside
            : aside;
        final across = trackerPictureColumns(columns, shownAside ?? '');
        final rows = hasPictures && pictureRows != null
            ? pictureRows(entry.pictures, across)
            : 0;
        if (rows > 0) pictured?[index] = (columns: across, rows: rows);
        var room = rows;
        if (hasPictures && said.text.isEmpty) {
          text.write(trackerPictureFill);
          if (room > 0) room--;
        } else {
          text.write(said.text);
        }
        final underAt = under == null ? null : text.length + 3;
        if (under != null) text.write('  \n$under');
        // A task's number links in the owner's words too: «номер задачи
        // в промпте в Беседе должен открывать задачу по Cmd-click как
        // в ленте Беседы» (the owner's task 295). Not in a command, which
        // is as typed (codex's review of task 159, finding 1).
        if (!command && numbered != null) {
          numbered.add((start, start + said.text.length));
        }
        // On the panels' ground ([conversationPageInks]): «промптам
        // добавь фон как у сводки» (the owner, 2026-11-29), where the ways
        // to go on, in the same colour, were taken for prompts. On no
        // ground from 2026-11-27, «сделай в беседе вид промптов как
        // в сводке», on History's band before.
        // A prompt sent that the hook has not brought yet quiet, as a way
        // to go on spent; one that did not get there, it seems, with its
        // mark red and that said where its time stands (the owner's task
        // 99: «приглушённым, с пометкой "не дошло"»).
        // A held send is quiet, its countdown in place of the time.
        frames.add(
          MdFrame(
            start: start,
            room: room,
            unsaid: [
              if (hasPictures && said.text.isEmpty)
                (start: start, end: start + trackerPictureFill.length),
              if (underAt != null) (start: underAt, end: text.length),
            ],
            mark: command ? '!' : '❯',
            ink: sent.contains(entry) || label != null
                ? MdInk.said | MdInk.quiet
                : MdInk.said,
            markInk: missed ? _lostInk : 0,
            ground: MdGround.said,
            aside: shownAside,
            // Right under the prompt before it, one block, when the agent
            // did not answer between them: «в фильтре промптов соединяй
            // промпты, идущие друг за другом», «я имел в виду промпты,
            // между которыми нет ответов агента» (the owner, 2026-11-16).
            // Neither under a picker's answer nor it under a prompt
            // ([_pickedAt]): «обычные промпты к ответам не приклеивай» (the
            // owner, 2026-12-03).
            close:
                answer ||
                index > 0 &&
                    (entries[index - 1].kind == ConversationEntryKind.prompt ||
                        entries[index - 1].kind ==
                            ConversationEntryKind.decision) &&
                    !_pickedAt(entries, index - 1) &&
                    !_pickedAt(entries, index) &&
                    !answered.contains(entry),
            spans: [
              if (comments != null)
                (start: start, end: start + said.text.length, ink: MdInk.link),
              for (final question in said.questions)
                (
                  start: start + question.start,
                  end: start + question.end,
                  ink: MdInk.question,
                ),
              // In italics, as no words of the owner's are.
              if (underAt != null)
                (
                  start: underAt,
                  end: underAt + under!.length,
                  ink: MdInk.italic,
                ),
            ],
          ),
        );
      // In place of the answer to a picker's question sent unanswered, as
      // the answer stands: right under its question, behind `❯`, on the
      // prompt's ground, with no time. Quiet as the ways spent, mark and
      // all, its words in italics, as no words of the owner's are: «ответа
      // нет, но это не сразу видно. нужно что-то явно написать» (the
      // owner's task 209, 2026-12-10).
      case ConversationEntryKind.unanswered:
        final written = _escaped(unanswered);
        text.write(written);
        final underAt = under == null ? null : text.length + 3;
        if (under != null) text.write('  \n$under');
        frames.add(
          MdFrame(
            start: start,
            mark: '❯',
            ink: MdInk.said | MdInk.quiet,
            ground: MdGround.said,
            close: true,
            unsaid: [(start: start, end: text.length)],
            // The words in italics, the mark upright as the answer's.
            spans: [
              (start: start, end: start + written.length, ink: MdInk.italic),
              if (underAt != null)
                (
                  start: underAt,
                  end: underAt + under!.length,
                  ink: MdInk.italic,
                ),
            ],
          ),
        );
      // A text between the agent's tool calls ([turnTextsInPlace]): an
      // answer's mark, words and time, quiet as the ways spent: «Тише,
      // серым, как отработанные подсказки» (the owner's answer on task
      // 340, 2026-12-14), «время у серых ставь» (the owner on its trial).
      // A fence it left open closed as an answer's is.
      case ConversationEntryKind.aside:
        final said = conversationLinesBroken(
          conversationFenceClosed(entry.text),
        );
        text.write(said);
        frames.add(
          MdFrame(
            start: start,
            mark: '⏺',
            markInk: MdInk.quiet,
            spans: [(start: start, end: start + said.length, ink: MdInk.quiet)],
            aside: aside,
          ),
        );
      case ConversationEntryKind.answer ||
          ConversationEntryKind.interim ||
          ConversationEntryKind.message ||
          ConversationEntryKind.question:
        final asked = entry.kind == ConversationEntryKind.question;
        final said = asked
            ? _questionNamesMarked(ways ? entry.text : _withoutWays(entry.text))
            : entry.text;
        // A question's short name in the questions' colour, not bold
        // ([MdInk.question]): «сами названия вопросов, которые сейчас
        // жирным. жирный можно будет тогда убрать» (the owner's task 100,
        // 2026-12-04).
        final broken = conversationLinesBroken(conversationFenceClosed(said));
        final named = asked
            ? unmarkQuestions(broken)
            : (text: broken, questions: const <({int start, int end})>[]);
        text.write(named.text);
        frames.add(
          MdFrame(
            start: start,
            mark: asked ? '?' : '⏺',
            ink: label == null ? 0 : MdInk.quiet,
            // The `?` in the questions' colour too, and bold: «знак вопроса
            // от пикера в Беседе сделать тоже бирюзовым», «и сделай знак
            // вопроса жирным» (the owner's task 120, 2026-12-05).
            markInk: asked ? MdInk.question | MdInk.bold : 0,
            spans: [
              for (final name in named.questions)
                (
                  start: start + name.start,
                  end: start + name.end,
                  ink: MdInk.question,
                ),
              // Its ways grey, as the ways to go on once spent: «в
              // вопросах Пикера в Беседе ответы показывай серым, как
              // подсказки» (the owner's task 123, 2026-12-05).
              if (asked)
                for (final way in _waysOf(named.text, named.questions))
                  (
                    start: start + way.start,
                    end: start + way.end,
                    ink: MdInk.quiet,
                  ),
            ],
            aside:
                asked &&
                    index > 0 &&
                    _pickerOf(entries, index - 1) &&
                    entries[index - 1].at == entry.at
                ? null
                : aside,
          ),
        );
      // The error that ended the turn, as Claude Code wrote it, all in the
      // console's red: its words, not the session's answer. A fence it
      // left open, cut short too, closed as an answer's is. Behind Claude
      // Code's own sign for it, not the answer's: «вот этот знак ∷ claude
      // ставит перед ошибкой вместо нашей большой средней точки ⏺️» (the
      // owner's task 196, 2026-12-08). The console's family may lack it, as
      // Menlo does; the fallback's monospace one (Monaco's) fills its cell.
      // A turn Claude Code cut the same, in the window's words of it
      // ([turnCutsInPlace], task 344).
      case ConversationEntryKind.failure || ConversationEntryKind.cut:
        text.write(
          conversationLinesBroken(conversationFenceClosed(entry.text)),
        );
        frames.add(
          MdFrame(
            start: start,
            mark: '∷',
            ink: MdInk.failure,
            markInk: MdInk.failure,
            aside: aside,
          ),
        );
      // The question of permission the session waits on, the window's own
      // entry: behind `?` in the colour of a session asking for the owner,
      // bold as a picker's, its tool and what it does as
      // [permissionAskText] writes them (the owner's task 195).
      case ConversationEntryKind.permission:
        text.write(entry.text);
        frames.add(
          MdFrame(
            start: start,
            mark: '?',
            markInk: MdInk.asking | MdInk.bold,
            aside: aside,
          ),
        );
      // The answers to the question of permission, a line each, behind
      // the ways' `›` and as they look: lit while a press answers, the one
      // pressed bold behind ✓ and the rest quiet two cells further in, all
      // quiet once the question is gone, a note under them in italics
      // ([PermissionAnswersLook]). Escaped words, no code: a rule in
      // backticks would stand bright among quiet ones (the owner's mock of
      // task 195).
      case ConversationEntryKind.permissionAnswers:
        final look = answerLooks[entry] ?? _answersShownOnly;
        final spans = <({int start, int end, int ink})>[];
        final labels = entry.text.split('\n');
        var at = start;
        for (final (option, label) in labels.indexed) {
          if (option > 0) {
            text.write('  \n');
            at += 3;
          }
          final written = permissionAnswerWritten(
            option,
            label,
            chosen: look.chosen,
          );
          text.write(written);
          spans.add((
            start: at,
            end: at + written.length,
            ink: option == look.chosen
                ? MdInk.said | MdInk.bold
                : look.pressable
                ? MdInk.said | MdInk.quiet
                : MdInk.quiet,
          ));
          at += written.length;
        }
        if (look.note case final note?) {
          text.write('  \n');
          at += 3;
          final written = permissionAnswerNote(note, chosen: look.chosen);
          text.write(written);
          spans.add((
            start: at,
            end: at + written.length,
            ink: look.failed
                ? MdInk.failure | MdInk.italic
                : MdInk.quiet | MdInk.italic,
          ));
        }
        frames.add(
          MdFrame(
            start: start,
            mark: '›',
            // Its lines' inks are their spans': the frame's own would
            // quiet the one chosen too.
            markInk: look.pressable ? 0 : MdInk.quiet,
            links: false,
            // A long one's words wrap under its words, not under its number
            // (the owner's mock of task 195).
            hang: permissionAnswerHang(labels.length, chosen: look.chosen),
            spans: spans,
          ),
        );
      // The tasks and their steps on no ground, in the tasks' colour:
      // «Задачи и Сейчас без фона - цвет букв из палитры для задач» (the
      // owner, 2026-11-27).
      case ConversationEntryKind.task:
        text.write(conversationLinesBroken(entry.text));
        frames.add(
          MdFrame(start: start, mark: '◆', ink: MdInk.accent, aside: aside),
        );
      case ConversationEntryKind.now:
        text.write(conversationLinesBroken(entry.text));
        // Right under its task and the steps before it: «строки "Сейчас"
        // прижми друг к другу и своей Задаче» (the owner, 2026-11-16).
        final under = index > 0 ? entries[index - 1].kind : null;
        frames.add(
          MdFrame(
            start: start,
            mark: '◇',
            ink: MdInk.accent | MdInk.step,
            aside: aside,
            close:
                under == ConversationEntryKind.task ||
                under == ConversationEntryKind.now,
          ),
        );
      case ConversationEntryKind.suggestions:
        // In History's colour quieted, as a time is, grey once chosen or
        // spent: «подсказки - цвет из палитры для истории. при нажатии
        // и после запуска - обычные серые» (the owner, 2026-11-27), «и
        // сделай их все приглушёнными. сейчас они всё ещё слабо
        // отличаются от промптов» (2026-11-29).
        final ways = entry.text.split('\n');
        final spent = waysSpent(
          entries,
          index,
          working: working,
          latest: latestWays,
        );
        final signs = waySigns(
          entry,
          windowWays: windowWays,
          recommended: recommended,
          drafts: drafts,
        );
        final quiet = <MdRange>[];
        final lit = <MdRange>[];
        final off = <MdRange>[];
        var at = start;
        // With one of them signed, the rest two cells further in, under
        // its words: «у подсказок - если есть хоть один со значком,
        // сдвигай все без значком на два символа вправо» (the owner,
        // 2026-11-27).
        final signed = waysSigned(
          ways,
          recommended: signs.recommended,
          drafts: signs.drafts,
        );
        for (final (line, way) in ways.indexed) {
          if (line > 0) {
            // Broken where it ends, as markdown breaks a line.
            text.write('  \n');
            at += 3;
          }
          final written = wayWritten(
            way,
            recommended: signs.recommended,
            drafts: signs.drafts,
            signed: signed,
          );
          text.write(written);
          final range = (start: at, end: at + written.length);
          // A task's number links in a way too (the owner's task 622), not
          // in a command run with `!`, as in the owner's prompt.
          if (!way.trimLeft().startsWith('!')) {
            var from = at;
            for (final path in _numberInPath.allMatches(written)) {
              numbered?.add((from, at + path.start));
              from = at + path.end;
            }
            numbered?.add((from, range.end));
          }
          if (blocked.contains(way.trim())) {
            off.add(range);
          } else if (!spent) {
            (chosen.contains(way.trim()) ? quiet : lit).add(range);
          }
          at += written.length;
        }
        frames.add(
          MdFrame(
            start: start,
            mark: '›',
            ink: spent ? MdInk.quiet : 0,
            // A press on a way is the way's, an address or a path in its
            // words or not: «в подсказках не открывать ссылки и файлы» (the
            // owner's task 66, 2026-12-02). Before, a Command-click on one
            // opened it. A task's number stays a link ([MdFrame.links]).
            links: false,
            // A long way's lines wrap under its words, past its sign or
            // the two cells of one with none, as a long answer to a
            // question of permission's do: one button (the owner's task
            // 223).
            hang: signed ? _wayIndent.length : 0,
            spans: [
              for (final range in quiet)
                (start: range.start, end: range.end, ink: MdInk.quiet),
              for (final range in off)
                (start: range.start, end: range.end, ink: MdInk.off),
              for (final range in lit)
                (
                  start: range.start,
                  end: range.end,
                  ink: MdInk.said | MdInk.quiet,
                ),
            ],
          ),
        );
    }
    // A task's number links in the agent's words, its tasks and steps; in
    // the owner's prompts and the ways, where they are written above.
    if (entry.kind
        case ConversationEntryKind.answer ||
            ConversationEntryKind.interim ||
            ConversationEntryKind.aside ||
            ConversationEntryKind.message ||
            ConversationEntryKind.question ||
            ConversationEntryKind.task ||
            ConversationEntryKind.now) {
      numbered?.add((start, text.length));
    }
  }
  return (text: '$text', frames: frames);
}

/// A place in a conversation's page ([conversationPage]) that the page
/// made again finds ([conversationPlaceIn]): [at] code units into [words],
/// the text of [entry], the page's entry [index], up to the next entry's;
/// [above] is the entry before it, none for the first.
typedef ConversationPlace = ({
  ConversationEntry entry,
  ConversationEntry? above,
  int index,
  String words,
  int at,
});

/// The place at [source] of [page], the page of [shown]; null on a page of
/// no entries.
ConversationPlace? conversationPlaceOf(
  ({String text, List<MdFrame> frames}) page,
  List<ConversationEntry> shown,
  int source,
) {
  final frames = page.frames;
  if (frames.isEmpty || frames.length != shown.length) return null;
  // The last entry starting at or before it.
  var low = 0;
  var high = frames.length - 1;
  while (low < high) {
    final middle = (low + high + 1) >> 1;
    if (frames[middle].start <= source) {
      low = middle;
    } else {
      high = middle - 1;
    }
  }
  final start = frames[low].start;
  final end = low + 1 < frames.length
      ? frames[low + 1].start
      : page.text.length;
  return (
    entry: shown[low],
    above: low > 0 ? shown[low - 1] : null,
    index: low,
    words: page.text.substring(start, end),
    at: (source - start).clamp(0, end - start),
  );
}

/// Where [place] stands in [page], the page of [shown]: at the same words
/// of its entry ([_carriedIn]); when it is gone, a picker's question
/// parted under its answers ([pickerAnswersInPlace]), where it stood: under
/// the entry above it; null when [page] has no entries.
int? conversationPlaceIn(
  ConversationPlace place,
  ({String text, List<MdFrame> frames}) page,
  List<ConversationEntry> shown,
) {
  final frames = page.frames;
  if (frames.isEmpty || frames.length != shown.length) return null;
  final index = _indexNear(shown, place.entry, place.index, place.above);
  if (index == null) {
    final above = place.above;
    final under = above == null
        ? 0
        : switch (_indexNear(shown, above, place.index - 1)) {
            final index? => index + 1,
            null => place.index,
          };
    return under < frames.length ? frames[under].start : page.text.length;
  }
  final start = frames[index].start;
  final end = index + 1 < frames.length
      ? frames[index + 1].start
      : page.text.length;
  return start +
      _carriedIn(place.words, page.text.substring(start, end), place.at);
}

/// Where [source], an offset in [before], the page of [was], stands in
/// [after], the page of [now] ([MdGridView.moved]): at the same words of
/// the same entry ([conversationPlaceIn]). The page writes a sign by each
/// way to go on as they are now ([conversationPage]), and a picker's
/// answer goes under its question:
/// the text above the reader's place grows and shrinks, and the place kept
/// at the same offset went off by as much: «возьми из бэклога сдвиг места
/// при смене названий задач и звёзд» (the owner's task 97, 2026-12-04).
int conversationPlaceCarried(
  ({String text, List<MdFrame> frames}) before,
  List<ConversationEntry> was,
  ({String text, List<MdFrame> frames}) after,
  List<ConversationEntry> now,
  int source,
) => switch (conversationPlaceOf(before, was, source)) {
  final place? => conversationPlaceIn(place, after, now) ?? source,
  null => source,
};

/// The index of [entry] in [entries] nearest [index]: entries came in
/// above it, or went; null when it is not there. [entry] itself first: two
/// prompts of the helper's alike, each bringing its own sent one
/// ([SentPrompts.cameAs]). Of entries equal to it, two answers of a picker
/// alike, the nearest under [above], the entry that was above it, first.
int? _indexNear(
  List<ConversationEntry> entries,
  ConversationEntry entry,
  int index, [
  ConversationEntry? above,
]) {
  bool same(int at) => entries[at] == entry;
  return _nearest(
        entries.length,
        index,
        (at) => identical(entries[at], entry),
      ) ??
      _nearest(
        entries.length,
        index,
        (at) => same(at) && (at > 0 ? entries[at - 1] == above : above == null),
      ) ??
      _nearest(entries.length, index, same);
}

/// The index below [length] nearest [index] that [test] takes, the earlier
/// of two as near; null when it takes none.
int? _nearest(int length, int index, bool Function(int at) test) {
  for (var step = 0; ; step++) {
    final earlier = index - step;
    final later = index + step;
    if (later >= length && earlier < 0) return null;
    if (earlier >= 0 && earlier < length && test(earlier)) return earlier;
    if (later >= 0 && later < length && test(later)) return later;
  }
}

/// Where [at], an offset in [before], stands in [after], the same words
/// with some changed: in the line of the same number when the change kept
/// the lines, at the same words before or after it in that line
/// ([_sameWords]). The line breaks they end with are the page's before the
/// next entry, which the last has none of: they are not the words.
int _carriedIn(String before, String after, int at) {
  if (before == after) return at;
  final words = _wordsEnd(before);
  final now = _wordsEnd(after);
  if (at >= words) return math.min(now + (at - words), after.length);
  final lines = _newlines(before, 0, words);
  if (lines != _newlines(after, 0, now)) {
    return _sameWords(before, 0, words, after, 0, now, at);
  }
  var start = at;
  while (start > 0 && before.codeUnitAt(start - 1) != _newline) {
    start--;
  }
  var end = at;
  while (end < words && before.codeUnitAt(end) != _newline) {
    end++;
  }
  var from = 0;
  for (var line = _newlines(before, 0, start); line > 0; line--) {
    from = after.indexOf('\n', from) + 1;
  }
  var to = after.indexOf('\n', from);
  if (to < 0 || to > now) to = now;
  return _sameWords(before, start, end, after, from, to, at);
}

/// Where [text]'s words end: before the line breaks it ends with.
int _wordsEnd(String text) {
  var end = text.length;
  while (end > 0 && text.codeUnitAt(end - 1) == _newline) {
    end--;
  }
  return end;
}

/// Where [at], in [before] from [from] to [to], stands in [after] from
/// [afterFrom] to [afterTo]: as far from the start as before when the
/// words up to it are the same, from the end when the words after it are;
/// where the changed words start when it is in them.
int _sameWords(
  String before,
  int from,
  int to,
  String after,
  int afterFrom,
  int afterTo,
  int at,
) {
  final most = math.min(to - from, afterTo - afterFrom);
  var same = 0;
  while (same < most &&
      before.codeUnitAt(from + same) == after.codeUnitAt(afterFrom + same)) {
    same++;
  }
  if (at - from <= same) return afterFrom + (at - from);
  var tail = 0;
  while (tail < most - same &&
      before.codeUnitAt(to - 1 - tail) ==
          after.codeUnitAt(afterTo - 1 - tail)) {
    tail++;
  }
  if (to - at <= tail) return afterTo - (to - at);
  return afterFrom + same;
}

/// How many line breaks [text] has from [from] to [to].
int _newlines(String text, int from, int to) {
  var count = 0;
  for (var index = from; index < to; index++) {
    if (text.codeUnitAt(index) == _newline) count++;
  }
  return count;
}

const _newline = 0x0A;

/// Whether the entry of [entries] at [index] is the owner's answer to the
/// picker's question right before it ([pickerAnswersInPlace]): a prompt of
/// the same moment.
bool _answersAt(List<ConversationEntry> entries, int index) =>
    index > 0 &&
    index < entries.length &&
    entries[index].kind == ConversationEntryKind.prompt &&
    entries[index - 1].kind == ConversationEntryKind.question &&
    entries[index - 1].at == entries[index].at;

/// Whether the entry at [index], one of [entries], is a picker's answer:
/// under its question ([_answersAt]), or marked as the helper marks the
/// answers with no question before it — a record from before the questions
/// were kept, a question the helper could not read or one cut off the
/// conversation's head. The owner's own prompts stand apart from it:
/// «обычные промпты к ответам не приклеивай» (the owner, 2026-12-03).
bool _pickedAt(List<ConversationEntry> entries, int index) =>
    _answersAt(entries, index) ||
    entries[index].kind == ConversationEntryKind.prompt &&
        entries[index].text.startsWith(pickerQuestionStart);

/// Whether the entry of [entries] at [index] is a picker's: a question,
/// the answer to one, or the word that it was sent with none.
bool _pickerOf(List<ConversationEntry> entries, int index) =>
    entries[index].kind == ConversationEntryKind.question ||
    entries[index].kind == ConversationEntryKind.unanswered ||
    _answersAt(entries, index);

/// A picker's [questions], a paragraph each, without their ways: each its
/// short name in bold, when it has one, and itself.
String _withoutWays(String questions) => [
  for (final question in questions.split('\n\n'))
    question
        .split('\n')
        .take(_questionName.hasMatch(question) ? 2 : 1)
        .join('\n'),
].join('\n\n');

/// A picker question's short name in bold, its first line.
final _questionName = RegExp(r'^\*\*.+\*\*(?:\n|$)');

/// Where the ways of a picker's [questions] stand, as the page writes them
/// with its [names] unmarked ([unmarkQuestions]): in each paragraph, the
/// lines of a list after the question, its short name, when a name starts
/// the paragraph, and itself (`HookSanitizer.pickerQuestions` of the
/// helper writes them so).
List<MdRange> _waysOf(String questions, List<({int start, int end})> names) {
  final named = {for (final name in names) name.start};
  final ways = <MdRange>[];
  var at = 0;
  // The lines of the paragraph so far, and how many of them come before its
  // ways.
  var line = 0, before = 1;
  for (final text in questions.split('\n')) {
    if (text.trim().isEmpty) {
      line = 0;
    } else {
      if (line == 0) before = named.contains(at) ? 2 : 1;
      if (line >= before && text.startsWith('- ')) {
        ways.add((start: at, end: at + text.trimRight().length));
      }
      line++;
    }
    at += text.length + 1;
  }
  return ways;
}

/// [questions], a picker's as the helper writes them, with each question's
/// short name, the bold first line, between the marks of a picker answer's
/// question ([pickerQuestionStart], [pickerQuestionEnd]) rather than in
/// bold, its marks escaped: for the page to draw it in [MdInk.question].
/// A task's number, `#` before a digit, stays as it is, for the page to
/// link it ([MdNumberLinks]): no `#` before a digit opens a
/// heading. The helper folds each line of a question, so no line of theirs
/// holds a mark of its own.
String _questionNamesMarked(String questions) => [
  for (final question in questions.split('\n\n'))
    question.replaceFirstMapped(
      _questionNameLine,
      (name) =>
          '$pickerQuestionStart'
          '${name[1]!.replaceAllMapped(_nameMark, (mark) => '\\${mark[0]}')}'
          '$pickerQuestionEnd',
    ),
].join('\n\n');

/// A picker question's short name in bold, its first line, the name alone.
final _questionNameLine = RegExp(r'^\*\*(.+)\*\*(?=\n|$)');

/// What [_questionNamesMarked] escapes in a question's name: every mark of
/// [_markdownMark] but the `#` of a task's number.
final _nameMark = RegExp(
  r'''[!"$%&'()*+,\-./:;<=>?@\[\\\]^_`{|}~]|#(?![1-9])''',
);

/// [entries] with each turn Claude Code cut ([ConversationEntryKind.cut])
/// an error that ended it ([ConversationEntryKind.failure]), red, in the
/// [words] the window says who cut it with, of the kind the helper kept:
/// «ход оборвался: отказ в разрешении», «ход оборвал Claude Code», as the
/// banner says them ([turnEndBanner]). «в истории Беседы на месте обрыва
/// остаётся запись с причиной», «запись на языке окна» (task 344). Done
/// for the page alone: where an entry stands in the helper's conversation
/// counts the entries as it keeps them, one for one.
///
/// [entries] itself when it has no cut.
List<ConversationEntry> turnCutsInPlace(
  List<ConversationEntry> entries, {
  required String Function(String kind) words,
}) {
  List<ConversationEntry>? said;
  for (final (index, entry) in entries.indexed) {
    if (entry.kind != ConversationEntryKind.cut) {
      said?.add(entry);
      continue;
    }
    (said ??= [...entries.take(index)]).add(
      ConversationEntry(
        kind: ConversationEntryKind.failure,
        text: words(entry.text),
        at: entry.at,
      ),
    );
  }
  return said == null ? entries : List.unmodifiable(said);
}

/// [entries] with the window's own ways to go on right under each error
/// that ended a turn ([ConversationEntryKind.failure], or a turn Claude
/// Code cut, [ConversationEntryKind.cut]), when the session
/// gave none of its own after it: [ways], a line each, of the error's
/// time. The owner's task 208: «после ошибок предлагать подсказку, чтобы
/// продолжить», «только "продолжи", а не "продолжай"» (2026-12-08).
///
/// An error ended its turn when nothing of the agent's comes after it
/// before the owner's next prompt: only the session's task and steps
/// ([ConversationEntryKind.task], [ConversationEntryKind.now]) may. The
/// session's own ways after it ([ConversationEntryKind.suggestions]) stand
/// in their place.
///
/// The window's ways are told apart from the session's by [windowWays]:
/// each of them, by identity, with those of its ways it recommends,
/// [recommended]. As the session's, they are spent once the owner's prompt
/// comes after them ([waysSpent]), and stay quiet in the conversation.
///
/// The session's [latest] list of ways ([latestWaysOf]) stands under the
/// error in their place when it was given after the error and before the
/// owner's next prompt: the helper writes a list into the conversation
/// with an answer alone, and one given by `set_summary` after the error
/// came with none (the review of task 208, round 4, finding 4). A list
/// of the error's own moment is of the turn it ended: the window's stand.
///
/// [entries] itself, and no [windowWays], when there is no such error.
({
  List<ConversationEntry> entries,
  Map<ConversationEntry, List<String>> windowWays,
})
failureWaysIn(
  List<ConversationEntry> entries, {
  required List<String> ways,
  required List<String> recommended,
  LatestWays? latest,
}) {
  List<ConversationEntry>? given;
  final windowWays = Map<ConversationEntry, List<String>>.identity();
  for (final (index, entry) in entries.indexed) {
    given?.add(entry);
    if (!entry.kind.brokeATurn) continue;
    final end = _turnEndAt(entries, index);
    if (end == null) continue;
    final next = end.prompt?.at;
    final theirs =
        latest != null &&
        latest.at.isAfter(entry.at) &&
        (next == null || next.isAfter(latest.at));
    final own = ConversationEntry(
      kind: ConversationEntryKind.suggestions,
      text: (theirs ? latest.ways : ways).join('\n'),
      at: theirs ? latest.at : entry.at,
    );
    if (!theirs) windowWays[own] = recommended;
    (given ??= [...entries.take(index + 1)]).add(own);
  }
  return given == null
      ? (entries: entries, windowWays: windowWays)
      : (entries: List.unmodifiable(given), windowWays: windowWays);
}

/// The session's latest list of ways to go on and when it was given
/// (`SessionSummary.suggestionsAt`), which [failureWaysIn] puts under the
/// error it was given after.
typedef LatestWays = ({DateTime at, List<String> ways});

/// [session]'s latest list of ways ([LatestWays]); none while it has none.
LatestWays? latestWaysOf(AgentSession session) => switch (session.summary) {
  SessionSummary(suggestionsAt: final at?, :final suggestions)
      when suggestions.isNotEmpty =>
    (at: at, ways: suggestions),
  _ => null,
};

/// The list the window's own ways to go on under the error of [at] are of,
/// as [ChosenWays] keys the lists: its own, apart from those under another
/// error and from the session's, whose lists are keyed by their time
/// (`SessionSummary.suggestionsAt`). A way chosen under one error so leaves
/// the same way under the next one unchosen.
Object windowWaysList(DateTime at) => (windowWaysAfter: at);

/// The window's own ways to go on under an error ([failureWaysIn]): the
/// error's time, which keys their list ([windowWaysList]), the ways, those
/// of them recommended, and whether they are spent ([waysSpent]).
typedef WindowWays = ({
  DateTime at,
  List<String> ways,
  List<String> recommended,
  bool spent,
});

/// The window's own ways to go on [entries] end with, by the one rule of
/// [failureWaysIn]: those under the error the last turn ended on, while
/// nothing of the agent's and no prompt of the owner's came after them,
/// the session's task and steps aside. None else: the session's own ways,
/// or none, stand in their place, its [latest] list too when it was given
/// after the error. The field under the console offers them as the
/// conversation does: «продолжи» и «повтори» после ошибки «и в поле под
/// консолью» (the owner's word on the proposal of task 208, 2026-12-08).
///
/// A prompt the window [sent] the session after the error, which the
/// helper has not brought yet, takes them as the helper's prompt does:
/// History's page has it after them at once (the review of task 208,
/// round 4, finding 2). While the agent is [working], a turn the
/// scheduler fired with no prompt, they are spent as on the page
/// ([waysSpent]): a click with Command alone takes one.
WindowWays? windowWaysLast(
  List<ConversationEntry> entries, {
  required List<String> ways,
  required List<String> recommended,
  LatestWays? latest,
  Iterable<ConversationEntry> sent = const [],
  bool working = false,
}) {
  final given = failureWaysIn(
    entries,
    ways: ways,
    recommended: recommended,
    latest: latest,
  );
  final all = given.entries;
  for (var index = all.length - 1; index >= 0; index--) {
    final entry = all[index];
    switch (entry.kind) {
      case ConversationEntryKind.task ||
          ConversationEntryKind.now ||
          ConversationEntryKind.decision:
        continue;
      // A command by itself takes them no more than it spends them.
      case ConversationEntryKind.prompt when !_spendsWays(entry):
        continue;
      default:
        final own = given.windowWays[entry];
        if (own == null || _sentAfter(entry.at, sent).any(_spendsWays)) {
          return null;
        }
        return (
          at: entry.at,
          ways: ways,
          recommended: own,
          spent: waysSpent(all, index, working: working),
        );
    }
  }
  return null;
}

/// Whether the session's latest list of ways, given [at]
/// (`SessionSummary.suggestionsAt`), is spent on the field under the
/// console as History's page has its ways spent ([waysSpent]): the agent
/// [working], or a prompt the window [sent] after the list, which the
/// helper has not brought yet. The helper's prompt clears the list. A
/// plain click on the strip sent them in the agent's turn, where the page
/// takes a click with Command alone (task 208, after the review's round 4).
bool latestWaysSpent(
  DateTime? at, {
  Iterable<ConversationEntry> sent = const [],
  required bool working,
}) => waysSpent(
  [
    ConversationEntry(
      kind: ConversationEntryKind.suggestions,
      text: '',
      at: at ?? DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
    ),
    ..._sentAfter(at, sent),
  ],
  0,
  working: working,
);

/// The prompts of [sent] the window sent after [at]; all of them with no
/// [at].
Iterable<ConversationEntry> _sentAfter(
  DateTime? at,
  Iterable<ConversationEntry> sent,
) => at == null ? sent : sent.where((said) => said.at.isAfter(at));

/// The list the session's ways to go on of [at] are of, an entry of the
/// conversation that is not its latest list: their own, apart from the
/// latest's and from the window's.
Object _sessionWaysList(DateTime at) => (sessionWaysAt: at);

/// Which ways of the ways to go on [entry] wear a star and which a pencil
/// ([wayWritten]): those the window's own ways recommend, of [windowWays],
/// and none a draft; the session's [recommended] and [drafts] for the
/// session's.
({List<String> recommended, List<String> drafts}) waySigns(
  ConversationEntry entry, {
  required Map<ConversationEntry, List<String>> windowWays,
  required List<String> recommended,
  required List<String> drafts,
}) => switch (windowWays[entry]) {
  final own? => (recommended: own, drafts: const []),
  null => (recommended: recommended, drafts: drafts),
};

/// Whether the turn ended on the error of [entries] at [index], the session
/// giving no ways to go on after it ([failureWaysIn]): null when it did
/// not, else the owner's next prompt, none while the conversation ends
/// with the error.
({ConversationEntry? prompt})? _turnEndAt(
  List<ConversationEntry> entries,
  int index,
) {
  for (var after = index + 1; after < entries.length; after++) {
    switch (entries[after].kind) {
      case ConversationEntryKind.task ||
          ConversationEntryKind.now ||
          ConversationEntryKind.decision:
        continue;
      case ConversationEntryKind.prompt:
        return (prompt: entries[after]);
      case ConversationEntryKind.answer ||
          ConversationEntryKind.interim ||
          ConversationEntryKind.aside ||
          ConversationEntryKind.message ||
          ConversationEntryKind.question ||
          ConversationEntryKind.unanswered ||
          ConversationEntryKind.failure ||
          ConversationEntryKind.cut ||
          ConversationEntryKind.suggestions ||
          ConversationEntryKind.permission ||
          ConversationEntryKind.permissionAnswers:
        return null;
    }
  }
  return (prompt: null);
}

/// Whether [entry] is a prompt of the owner's that spends the ways to go on
/// before it ([waysSpent]): a command does not by itself, «сначала
/// `/rename`, потом „принимаю“» are two presses on one list (task 495).
bool _spendsWays(ConversationEntry entry) =>
    entry.kind == ConversationEntryKind.prompt && !isCommand(entry.text);

/// Whether the ways to go on of [entries] at [index] are spent: the agent
/// [working], or the owner's prompt or the session's next ways come after
/// them. A command the owner sent spends them only once anything of the
/// agent's comes after it: most go by with no turn of the agent's. Spent,
/// they are quiet and take only a press with Command, which puts one into
/// the prompt.
///
/// Given the session's [latest] list, the field's under the console, an
/// answer after them spends them too unless they say [latest]: a turn the
/// owner did not start ended on a report the session gave other ways or
/// none for (task 437, the review's finding 1). A quiet turn that kept its
/// ways keeps them.
bool waysSpent(
  List<ConversationEntry> entries,
  int index, {
  required bool working,
  List<String>? latest,
}) {
  if (working) return true;
  List<String> said(Iterable<String> lines) => [
    for (final line in lines)
      if (line.trim().isNotEmpty) line.trim(),
  ];
  var commanded = false;
  for (var after = index + 1; after < entries.length; after++) {
    switch (entries[after].kind) {
      case ConversationEntryKind.prompt when !_spendsWays(entries[after]):
        commanded = true;
      case ConversationEntryKind.prompt || ConversationEntryKind.suggestions:
        return true;
      case ConversationEntryKind.task ||
          ConversationEntryKind.now ||
          ConversationEntryKind.decision:
        continue;
      case _ when commanded:
        return true;
      case ConversationEntryKind.answer
          when latest != null &&
              !listEquals(said(entries[index].text.split('\n')), said(latest)):
        return true;
      default:
    }
  }
  return false;
}

/// A way to go on as History writes it: a star before it when the session
/// recommended it, a pencil when it is a draft, as the field wrote them.
///
/// With [signed], when another of its list wears a sign, one wearing none
/// stands two cells further in, under the others' words: two no-break
/// spaces, which markdown keeps at a line's start.
String wayWritten(
  String way, {
  required List<String> recommended,
  required List<String> drafts,
  bool signed = false,
}) {
  final trimmed = way.trim();
  final signs = [
    if (recommended.contains(trimmed)) recommendedSign,
    if (drafts.contains(trimmed)) '✎',
  ];
  if (signs.isEmpty) return signed ? '$_wayIndent$way' : way;
  return [...signs, way].join(' ');
}

/// A number inside a path or a file's name, `docs/report-#41.md`,
/// `#41/README.md`: words in a way to go on, as the path is, and no task's
/// (the review of task 622). `#41/42` and `#41/tez#42` are no path.
final _numberInPath = RegExp(
  r'''(?<=/[^\s`'"()<>\[\]{}|*,;#]*)#[1-9][0-9]*'''
  r'|#[1-9][0-9]*(?=[\p{L}\p{N}_\-]*(?:\.[A-Za-z0-9]|'
  r'/[\p{L}_.][\p{L}\p{N}_.\-/]*(?![\p{L}\p{N}_.\-/#])))',
  unicode: true,
);

/// Two no-break spaces: a sign and the space after it.
const _wayIndent = '\u00A0\u00A0';

/// The words of the answers to a question of permission, in the page's
/// language: an answer's line by its kind ([PermissionOptionKind]), with
/// the rule, the folder or the path it keeps; the note under them when a
/// press came too late ([late]) or did not get there ([notSent]).
typedef PermissionAnswerWords = ({
  String allow,
  String Function(String rule) rule,
  String Function(String directory) directory,
  String acceptEdits,
  String Function(String path) read,
  String deny,
  String late,
  String notSent,
});

/// How the answers to a question of permission look on the page: the one
/// pressed ([chosen]), none before a press or after one that did not get
/// there; whether a press answers ([pressable]); the note under them, the
/// console's red when the press [failed].
typedef PermissionAnswersLook = ({
  int? chosen,
  bool pressable,
  String? note,
  bool failed,
});

/// The answers of an entry the page was given no look of: shown, quiet,
/// not pressed.
const PermissionAnswersLook _answersShownOnly = (
  chosen: null,
  pressable: false,
  note: null,
  failed: false,
);

/// The lines of the answers [options] to a question of permission, in
/// their order, as the window words them: «Да», «Да, и больше не
/// спрашивать: rtk git *», «Нет». The entry's text, a line each
/// ([ConversationEntryKind.permissionAnswers]).
List<String> permissionAnswersLines(
  List<PermissionOption> options,
  PermissionAnswerWords words,
) => [
  for (final option in options)
    switch (option.kind) {
      PermissionOptionKind.allow => words.allow,
      PermissionOptionKind.rule => words.rule(option.text ?? ''),
      PermissionOptionKind.directory => words.directory(option.text ?? ''),
      PermissionOptionKind.acceptEdits => words.acceptEdits,
      PermissionOptionKind.read => words.read(option.text ?? ''),
      PermissionOptionKind.deny => words.deny,
    }.replaceAll('\n', ' '),
];

/// The answer [label] at [option] as the page writes it: numbered from 1,
/// the number's dot escaped so that markdown reads no list in it and runs
/// no next line into it, its words escaped so that none is code or a link.
/// Once one is [chosen], it behind ✓ and the rest two cells further in,
/// under its words.
String permissionAnswerWritten(int option, String label, {int? chosen}) {
  final sign = chosen == null
      ? ''
      : option == chosen
      ? '✓ '
      : _wayIndent;
  return '$sign${option + 1}\\. ${_escaped(label)}';
}

/// How many columns the words of each of [count] answers to a question of
/// permission stand past the start of its line ([permissionAnswerWritten]):
/// where a long one's lines wrap to ([MdFrame.hang]).
int permissionAnswerHang(int count, {int? chosen}) =>
    (chosen == null ? 0 : _wayIndent.length) + '$count. '.length;

/// The note [note] under the answers to a question of permission, under
/// their words: past the number, and past ✓ once one is [chosen].
String permissionAnswerNote(String note, {int? chosen}) =>
    '${chosen == null ? '' : _wayIndent}   ${_escaped(note)}';

/// [text] with every mark markdown may read escaped.
String _escaped(String text) =>
    text.replaceAllMapped(_markdownMark, (mark) => '\\${mark[0]}');

/// Whether any of [ways] wears a sign in [wayWritten].
bool waysSigned(
  Iterable<String> ways, {
  required List<String> recommended,
  required List<String> drafts,
}) => ways.any(
  (way) => recommended.contains(way.trim()) || drafts.contains(way.trim()),
);

/// The colours of the frames of a page drawn as the Conversation's: the
/// owner's words in [history]'s line, the console's words with none, a task
/// and a step in [tasks]', a picker's question in [questionPaint]'s line.
MdFrameInks conversationInks(
  Brightness brightness, {
  DrawerLineColours? history,
  required DrawerLineColours tasks,
}) => (
  // The prompt on no band, in History's line's colour, as the
  // summary of before task 614 drew it: «сделай в беседе вид промптов как в сводке» (the owner,
  // 2026-11-27). The band stays the map's.
  said: history?.line ?? consoleTheme(brightness).foreground,
  saidGround: history?.fill ?? promptGround(brightness),
  task: historyTaskWords(brightness, tasks.words),
  taskGround: tasks.fill,
  step: historyStepWords(brightness, tasks.words),
  // Brighter than the map's of before: «"Сейчас" сделай чуть поярче», «ты
  // сделал цвет "Сейчас" в истории чуть ярче? я не вижу» (the owner,
  // 2026-11-26), where it was the map's alone.
  stepGround: _HistoryMap.stepOf(brightness, tasks.fill),
  question: drawerLineColours(brightness, questionPaint).line,
  asking: callingWords(brightness),
);

/// The ink of the mark of a prompt sent that did not get there, it seems:
/// the console's red ([conversationPage]).
final _lostInk = mdAnsiInk((
  foreground: 1,
  background: MdAnsiColour.none,
  flags: 0,
));

/// [inks] as the page draws its frames: the owner's words on the ground
/// of the plates and the header over it, the side panels', «промптам добавь
/// фон как у сводки» (the owner, 2026-11-29). The map keeps [inks]' own,
/// History's band.
MdFrameInks conversationPageInks(MdFrameInks inks, Brightness brightness) => (
  said: inks.said,
  saidGround: panelGround(brightness),
  task: inks.task,
  taskGround: inks.taskGround,
  step: inks.step,
  stepGround: inks.stepGround,
  question: inks.question,
  asking: inks.asking,
);

/// [text] with each line that a line of words follows broken there, as it
/// was written, rather than run on into it; code in a fence, a quote's too,
/// and a table's rows as they are.
String conversationLinesBroken(String text) {
  final lines = text.split('\n');
  MdFence? fence;
  // How deep in a quote the block of code stands.
  var quotes = 0;
  for (var i = 0; i < lines.length; i++) {
    if (fence != null) {
      final bars = mdQuoteBars(lines[i], most: quotes);
      if (bars.count == quotes) {
        if (mdFenceCloses(fence, lines[i].substring(bars.end))) fence = null;
        continue;
      }
      // The quote ended, and its code with it.
      fence = null;
    }
    final bars = mdQuoteBars(lines[i]);
    fence = mdFenceOpened(lines[i].substring(bars.end));
    if (fence != null) {
      quotes = bars.count;
      continue;
    }
    if (i + 1 >= lines.length) continue;
    final line = lines[i].trimRight(), next = lines[i + 1].trim();
    if (line.trim().isEmpty || next.isEmpty) continue;
    if (line.trimLeft().startsWith('|') || next.startsWith('|')) continue;
    lines[i] = '$line  ';
  }
  return lines.join('\n');
}

/// [text] with a fence it leaves open closed by a line of its own marks, so
/// that the page's Markdown, which reads the entries as one text
/// ([readMarkdown]), takes the entries after it for words, not code.
String conversationFenceClosed(String text) => switch (mdFenceLeftOpen(text)) {
  final marks? => '$text\n$marks',
  null => text,
};

/// [command], one the owner ran in the session's console with `!`, as
/// markdown that shows it as typed: its marks escaped, each line a line, the
/// spaces a line starts with kept. The helper reads it from the agent's file
/// of its conversation, no hook tells of it: «делай, только команду» (the
/// owner, 2026-11-27). Claude Code and codex run any prompt that starts with
/// `!` as a command, so a prompt of words never starts so.
String _typed(String command) => command
    .split('\n')
    .map(
      (line) => line
          .replaceAllMapped(_markdownMark, (mark) => '\\${mark[0]}')
          .replaceAllMapped(
            _leadingSpaces,
            (spaces) => '\u00A0' * spaces[0]!.length,
          ),
    )
    .join('  \n');

/// What markdown may read as a mark: every punctuation of ASCII, which
/// CommonMark lets a backslash escape.
final _markdownMark = RegExp(r'''[!"#$%&'()*+,\-./:;<=>?@\[\\\]^_`{|}~]''');

/// The spaces a line starts with, which markdown takes away.
final _leadingSpaces = RegExp('^ +');

/// The question of permission [ask] as the Conversation writes it: [asked]
/// of its tool's name in bold, «Ждёт разрешения: **Bash**», and under it
/// what the tool is about to do in a block of code, fenced longer than any
/// run of backticks in it. The tool alone when the bridge named nothing.
String permissionAskText(
  PermissionAsk ask,
  String Function(String tool) asked,
) {
  final title = asked(
    '**${ask.tool.replaceAllMapped(_markdownMark, (mark) => '\\${mark[0]}')}**',
  );
  final what = ask.what;
  if (what == null || what.trim().isEmpty) return title;
  final longest = _backticks
      .allMatches(what)
      .fold(0, (most, run) => math.max(most, run[0]!.length));
  final fence = '`' * math.max(3, longest + 1);
  return '$title\n$fence\n$what\n$fence';
}

/// A run of backticks.
final _backticks = RegExp('`+');

/// The ground of the agent's messages: a grey over the console's own.
Color answerGround(Brightness brightness) {
  final console = consoleTheme(brightness);
  return Color.alphaBlend(
    console.foreground.withValues(alpha: 0.08),
    console.background,
  );
}

/// Stable entries for each press, including the frame in which a picker
/// goes from held to sent. Its questions and answers share one moment,
/// as after [pickerAnswersInPlace].
List<ConversationEntry> _entriesOf(HeldSend send) =>
    _heldEntries[send] ??= _makeEntries(send);

final _heldEntries = Expando<List<ConversationEntry>>('held send');

List<ConversationEntry> _makeEntries(HeldSend send) {
  ConversationEntry entry(ConversationEntryKind kind, String text) =>
      ConversationEntry(kind: kind, text: text, at: send.at);
  switch (send.kind) {
    case HeldKind.prompt:
      final text = sentText(withImageLabels(send.text, send.images.length));
      return [if (text != null) entry(ConversationEntryKind.prompt, text)];
    case HeldKind.offer:
      return [entry(ConversationEntryKind.decision, send.said)];
    case HeldKind.picker:
      return [
        for (final (index, question) in send.questions.indexed) ...[
          entry(ConversationEntryKind.question, _pickerQuestion(question)),
          switch (send.answers.elementAtOrNull(index)) {
            final answer? => entry(ConversationEntryKind.prompt, answer),
            null => entry(ConversationEntryKind.unanswered, ''),
          },
        ],
      ];
  }
}

/// The helper's question as written by HookSanitizer.pickerQuestions.
String _pickerQuestion(PickerQuestion question) => [
  if (question.header case final header? when header != question.question)
    '**$header**',
  question.question,
  for (final option in question.options)
    '- ${option.label}${option.description == null ? '' : ' — ${option.description}'}',
].join('\n');

/// [given] with [sent], the prompts the window sent that the conversation has
/// not brought yet, each last — «ставь сразу» (the owner's task 99) — but
/// before the first prompt of the owner's [given] brought that was sent
/// after it: the conversation has moved past it. A command no conversation
/// brings stood under the prompt sent after it otherwise, the owner's trial
/// of task 318 on 2026-12-14: «моё сообщение встало выше /compact».
@visibleForTesting
List<ConversationEntry> withSent(
  List<ConversationEntry> given,
  List<ConversationEntry> sent,
) {
  if (sent.isEmpty) return given;
  final all = [...given];
  final brought = Set<ConversationEntry>.identity()..addAll(given);
  for (final each in sent) {
    final after = all.indexWhere(
      (entry) =>
          brought.contains(entry) &&
          entry.kind == ConversationEntryKind.prompt &&
          entry.at.isAfter(each.at),
    );
    if (after < 0) {
      all.add(each);
    } else {
      all.insert(after, each);
    }
  }
  return all;
}
