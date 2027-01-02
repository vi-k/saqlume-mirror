import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:scopo/scopo.dart' show ListenableSelector;

import '../app/action_log.dart';
import '../app/app_scope.dart' show Same;
import '../core/model/agent_session.dart';
import '../core/model/pending_picker.dart' show PickerQuestion;
import '../core/platform/platform_keys.dart';
import '../l10n/app_localizations.dart';
import '../launch/new_session_rules.dart' show launchedCodexRow, launchedRow;
import '../markdown/md_glyphs.dart' show timeColour;
import '../markdown/md_grid_view.dart' show MdGridChosen, QuotePlace;
import '../marks/marked_picture.dart';
import '../marks/marked_words.dart';
import '../shared/app_buttons.dart' show PlainPress;
import '../shared/picture_intake.dart';
import '../shared/undo_apart.dart';
import '../shared/waiting_pictures.dart';
import '../tracker/tracker_feed.dart' show TrackerPictureSizes;
import '../tracker/tracker_grid.dart';
import '../window/edit_menu.dart' show MenuPasteIntent;
import '../window/file_drop.dart';
import 'chosen_ways.dart';
import 'console_caret.dart';
import 'console_font.dart';
import 'console_over.dart';
import 'console_palette.dart';
import 'console_session.dart' show ConsoleState;
import 'dragged_files.dart';
import 'drawer_colour.dart';
import 'drawer_line.dart';
import 'field_choice.dart';
import 'held_sends.dart';
import 'pasted_paths.dart';
import 'prompt_drafts.dart';
import 'prompt_pictures.dart';
import 'prompt_rule.dart';
import 'quoting.dart';
import 'sent_prompts.dart' show isCommand;
import 'ways_blocked.dart';

/// What was written in History's own prompt and not sent, with where its
/// cursor stood, by [promptDraftKey], for as long as the window lives;
/// handed to the disk as it quits, and read from there, where the prompt is
/// given [ConversationPrompt.drafts], once the window starts again
/// ([PromptDraftBook]).
final conversationPromptDrafts = PromptDraftBook();

/// The words a prompt held came back to with a refusal (task 258), by its
/// draft's key ([promptDraftKey]), while no field showed that
/// conversation: the field built again for it says the refusal, as long as
/// it holds the same words.
final _refusedAway = <String, _Refusal>{};

/// A prompt refused: the [words] it left in the field, and [why].
typedef _Refusal = ({String words, _Refused why});

/// Why a prompt did not go.
enum _Refused {
  /// Its session did not take it, or never typed it.
  session,

  /// The session asks something in its terminal instead of taking it (task
  /// 346).
  asks,

  /// The frames of its remarks could not be drawn: the picture is too large
  /// with them, has no room among the others, or was not written (task 647).
  tooLarge,
  tooMany,
  unwritten;

  static _Refused of(MarkRefusal refusal) => switch (refusal) {
    MarkRefusal.tooLarge => tooLarge,
    MarkRefusal.pictures => tooMany,
    _ => unwritten,
  };
}

/// All the owner sent [session] and it has not got yet, back where it was
/// sent from: what the window holds a few seconds ([heldSends]) and what its
/// console keeps while it comes up ([ChosenWays.takeBackPrompts]; task
/// 572). The last pressed first, whichever of the two holds it: each goes
/// back before the words put back already, and they read in the order sent
/// (the review of task 572, round 2, finding 5). False with none.
bool takeBackSends(String session) {
  var any = false;
  for (final send in heldSends.of(session).reversed) {
    if (chosenWays.takeBackPrompts(session, after: send.turn)) any = true;
    if (heldSends.undo(session, send)) any = true;
  }
  return chosenWays.takeBackPrompts(session) || any;
}

/// [text], a way pressed under the console of [session] and never typed
/// there, back in its Conversation's prompt, before what is written there
/// ([_backToDraft]).
void wayBackToPrompt(
  AgentSession session,
  String text, {
  bool refused = false,
  bool asks = false,
}) => _backToDraft(
  conversationPromptDrafts.keyNow(promptDraftKey(session)),
  PromptDraft.atEnd(text.trimRight()),
  refused: !refused
      ? null
      : asks
      ? _Refused.asks
      : _Refused.session,
);

/// [text] back in the prompt of the conversation whose draft goes by [key]
/// ([promptDraftKey]), as [wayBackToPrompt] puts it.
void wordsBackToPrompt(String key, String text) => _backToDraft(
  conversationPromptDrafts.keyNow(key),
  PromptDraft.atEnd(text.trimRight()),
  refused: null,
);

/// [sent] put before the draft of [key], where a field showing it hears it
/// ([PromptDraftBook.listen]); said there as [refused], with one, until it is
/// written again ([_refusedAway]).
void _backToDraft(String key, PromptDraft sent, {required _Refused? refused}) {
  final book = conversationPromptDrafts;
  // The one the last run kept too: no field may have read it yet (the
  // review of task 572, round 1, finding 1).
  final back = _sentBefore(sent, book.find(key));
  if (refused != null) _refusedAway[key] = (words: back.text, why: refused);
  book.put(key, back);
}

/// [sent] before what is written since, [draft]: as it was, its cursor
/// where it stood, where no words are; the cursor after both else. The
/// pictures and the frames of both either way.
PromptDraft _sentBefore(PromptDraft sent, PromptDraft? draft) {
  if (draft == null) return sent;
  final joined = sent.words.before(draft.words, _wordsBefore);
  return draft.text.trim().isEmpty
      ? PromptDraft(
          sent.text,
          base: sent.base,
          extent: sent.extent,
          images: joined.images,
          marked: joined.marked,
        )
      : PromptDraft.atEnd(
          joined.text,
          images: joined.images,
          marked: joined.marked,
        );
}

/// [sent]'s words, then [written] under them; either alone.
String _wordsBefore(String sent, String written) =>
    switch ((sent.trim(), written.trim())) {
      (final text, '') => text,
      ('', final written) => written,
      (final text, final written) => '$text\n$written',
    };

/// What [session]'s draft goes by: its conversation, as its agent names it,
/// where the helper says — the window's restart ends the process of an agent
/// in a terminal of the window, and the conversation resumed has a new one,
/// the same conversation; its process else. An unloaded conversation's row
/// goes by the conversation its job goes on with, or by its codex thread,
/// which is the conversation of the process that wakes it: «после
/// восстановления сессии из выгруженных через несколько секунд очищается
/// промпт» (the owner's task 408).
///
/// A window of codex resuming a thread names it a cycle or more after the
/// helper shows it: until then it goes by the thread its terminal of the
/// window resumes ([codexResumedOnTty]), the conversation shown before it
/// (the second review of task 408, finding 1).
String promptDraftKey(AgentSession session) =>
    session.conversationId ??
    session.unloaded?.conversationId ??
    session.unloaded?.threadId ??
    _resumedOn(session) ??
    session.id;

/// The codex thread each of the window's terminals resumes while codex is
/// in it, by the terminal's tty: the window tells it as it tells its
/// terminals ([promptDraftKey]).
var codexResumedOnTty = const <String, String>{};

/// The thread [session]'s terminal of the window resumes, where it is a
/// window of codex naming no conversation yet.
String? _resumedOn(AgentSession session) =>
    session.vendor == AgentVendor.codex &&
        session.pid != null &&
        session.conversationId == null &&
        session.threadId == null
    ? codexResumedOnTty[session.tty]
    : null;

/// What was written in the Conversation of the window's launch [launch]
/// ([LaunchingSession.id]) and not sent goes on in the helper's row of it,
/// [row], as the window learns it is that row: its draft, after the row's
/// own, a refusal no field has said yet, and the sends still held, which
/// Esc on the row takes back. A field showing neither hears it as it shows
/// the row: «начал писать промпт в Беседе, через несколько секунд экран
/// моргнул и мой введённый текст исчез» (the owner's task 384).
void carryLaunchPrompt(String launch, AgentSession row) {
  final to = promptDraftKey(row);
  final book = conversationPromptDrafts;
  final early = book[launch];
  book.carry(launch, to, early == null ? null : _joinedDrafts(book[to], early));
  if (_refusedAway.remove(launch) case final refusal?) {
    _refusedAway[to] = refusal;
  }
  heldSends.rename(launch, row.id);
}

/// The sends still held for the rows of unloaded conversations the
/// snapshot before listed, [before], go on held for the row of the process
/// that woke each in [rows]: claude's by its job, codex's by its thread.
/// The process's Conversation shows them waiting, and Esc there takes them
/// back (task 408). What was written needs no carrying: both rows go by the
/// conversation ([promptDraftKey]).
///
/// A codex thread comes back as the row of its shared server's thread
/// before its window's row names it, and the window hides that row once its
/// window's does (the first review of task 408, finding 3): the sends go to
/// the window's row where it is there, to the thread's else, and the
/// thread's row holding them is returned, to be looked at with the next
/// snapshot as [before] again until its window's row comes or they go.
List<AgentSession> carryWokenSends(
  Iterable<AgentSession> before,
  List<AgentSession> rows,
) {
  final again = <AgentSession>[];
  for (final was in before) {
    final woken = [
      for (final row in rows)
        if (row.id != was.id && row.unloaded == null && _woke(was, row)) row,
    ];
    final woke =
        woken.where((row) => !_threadsRow(row)).firstOrNull ??
        (_threadsRow(was) ? null : woken.firstOrNull);
    if (woke == null) {
      if (_threadsRow(was) && heldSends.holds(was.id)) again.add(was);
      continue;
    }
    heldSends.rename(was.id, woke.id);
    if (_threadsRow(woke) && heldSends.holds(woke.id)) again.add(woke);
  }
  return again;
}

/// Whether [row] is the row of a codex thread its shared server holds, no
/// window showing it, rather than an unloaded thread's.
bool _threadsRow(AgentSession row) => row.unloaded == null && row.isThreadRow;

/// Whether [row], a process's, goes on with the unloaded conversation of
/// [was].
bool _woke(AgentSession was, AgentSession row) =>
    switch ((was.jobId, was.threadId)) {
      (final job?, _) => row.jobId == job,
      (null, final thread?) =>
        row.threadId == thread || promptDraftKey(row) == thread,
      _ => false,
    };

/// [first]'s words, then [then]'s, the cursor after them; either alone
/// where the other is none or the same words, with its own cursor. The
/// pictures of both, [first]'s first, each once, whatever the words: two
/// drafts of the same words, or of none, keep the pictures of both. Their
/// frames are numbered on, [then]'s after [first]'s; drafts of the same words
/// have the same lines, and one's frames go with them.
PromptDraft? _joinedDrafts(PromptDraft? first, PromptDraft? then) {
  if (first == null) return then;
  if (then == null) return first;
  if (then.text == first.text) {
    return PromptDraft(
      then.text,
      base: then.base,
      extent: then.extent,
      images: List.unmodifiable({...first.images, ...then.images}),
      marked: then.marked.isEmpty ? first.marked : then.marked,
    );
  }
  final joined = first.words.before(
    then.words,
    (first, then) => switch ((first.trim(), then.trim())) {
      ('', _) => then,
      (_, '') => first,
      _ => '${first.trimRight()}\n$then',
    },
  );
  return PromptDraft.atEnd(
    joined.text,
    images: joined.images,
    marked: joined.marked,
  );
}

/// The pictures a prompt of History's takes at most: as many as a comment
/// of a task (task 282).
const promptMostPictures = 64;

/// History's own prompt at the foot of its tab over the whole console:
/// «беседе нужно собственное поле для ввода промпта прям из Беседы.
/// подсказки вносят текст в это поле» (the owner's task 74, 2026-12-03).
///
/// Enter sends what is written to the session's console as the owner's
/// prompt ([ChosenWays.sendPrompt]), Shift-Enter starts a new line. The
/// field empties at once; a prompt the console refuses stays, one it never
/// types comes back before what is written since, and either says it was
/// not sent until it is written again: «Отклик на нажатие» in
/// docs/conventions.md. It takes the session's ways to go on pressed
/// on the page ([ChosenWays.offer]): a way goes into it, alone where it is
/// empty, on a line of its own after what is written otherwise, and one
/// pressed to be sent — a plain click, not a draft — goes with what is
/// written at once, as the console sends one: «при нажатии на подсказку
/// без Cmd должно сразу отправлять промпт» (the owner, 2026-12-04). While
/// it [holds], it takes none: hidden, it could neither show one nor send
/// it.
///
/// It takes pictures as the comment of a task does: Command-V, «Edit →
/// Paste» and a file let go over it put a copy of each in the folder of
/// pastes ([promptPasteFolder]), a thumbnail over the words with its ×.
/// They go before the words, as the agent takes them: a picture is a path
/// pasted alone (task 282).
/// What History's prompt says of its session's console asking the owner a
/// question where its input line was, one no hook names: Claude Code's
/// question as it resumes a long conversation, a menu of its own (task
/// 411). The owner answers it in the console first: until then nothing
/// reaches the session, and what was pressed meanwhile waits.
final class ConsoleQuestion {
  const ConsoleQuestion({
    required this.changed,
    required this.asks,
    this.questions = const [],
    this.waits = _none,
    this.wakes = _none,
    this.takesBack = _none,
    this.held = _nothing,
    this.over,
    this.again,
    this.open,
  });

  /// Rings when [asks] or [waits] may have changed.
  final Listenable changed;

  /// Whether the console asks now.
  final bool Function() asks;

  /// What the console asks, when the helper read it (task 481): shown
  /// under the line while it [asks], to be answered in the console.
  final List<PickerQuestion> questions;

  /// Whether the window keeps the owner's words for it till the question
  /// goes: an answer or a decision on a task pressed meanwhile.
  final bool Function() waits;

  /// Whether the session is still coming up, its input line never drawn
  /// yet: what is sent it waits for that, and the line says so while
  /// anything does (task 572).
  final bool Function() wakes;

  /// Whether Escape in the Conversation takes back what the console keeps:
  /// what was given while its session came up.
  final bool Function() takesBack;

  /// The words of the owner's prompts the console keeps till the question
  /// goes, the first first: shown under the line, quiet, that they are not
  /// lost; and alone while it keeps them after the question went, a moment
  /// more or while the session compacts.
  final List<String> Function() held;

  /// How the console ended, closed or never opened, while it shows no
  /// viewer: said with the button its own page has ([again]), since nothing
  /// written here reaches the session then (task 565).
  final ConsoleState? Function()? over;

  /// Connects it again.
  final VoidCallback? again;

  /// Shows the console, as a press on its tab does; none, the line is not
  /// pressed.
  final VoidCallback? open;

  static bool _none() => false;
  static List<String> _nothing() => const [];
}

/// Types into the field shown what was typed elsewhere over it, with the keys
/// on their way back to it ([ConversationPrompt.typing]).
final class PromptTyping {
  void Function(String text)? _type;

  void type(String text) => _type?.call(text);
}

final class ConversationPrompt extends StatefulWidget {
  const ConversationPrompt({
    super.key,
    required this.session,
    required this.focusNode,
    this.chosen,
    this.holds = false,
    this.drafts,
    this.keeps,
    this.colours,
    this.question,
    this.typing,
  });

  /// Where the field takes letters typed over it.
  final PromptTyping? typing;

  /// Whether the session's console asks a question where its input line
  /// was, said over the field (task 411); none, nothing said.
  final ConsoleQuestion? question;

  /// The colours of the owner's prompts on the page: its rules wear their
  /// line, its sign the quieter colour of the ways to go on. History's own
  /// ([historyPaint]) when none.
  final DrawerLineColours? colours;

  /// Whether a press outside the field leaves it its keys: one on History's
  /// page, which takes none of its own. A mouse's press anywhere else lets
  /// them go, as a text field's does on the desktop; its menu goes at
  /// either.
  final bool Function(PointerDownEvent press)? keeps;

  final AgentSession session;

  /// Where what is written and not sent was kept over the last restart of
  /// the window ([PromptDrafts]), read where this run has no draft of the
  /// conversation; none read where none.
  final PromptDrafts? drafts;

  /// Whether it holds what is written, hidden and taking no ways: the
  /// picker's card stands over it, and Claude Code takes no paste then.
  final bool holds;

  /// What the page over it has chosen ([HistorySlot.chosen]): chosen
  /// there, what the field had chosen lets go.
  final MdGridChosen? chosen;

  /// The field's keys, the drawer's: it gives them to the field as its tab
  /// shows and as its page is pressed.
  final FocusNode focusNode;

  @override
  State<ConversationPrompt> createState() => _ConversationPromptState();
}

final class _ConversationPromptState extends State<ConversationPrompt> {
  late final _text = TextEditingController.fromValue(_took(_draftOnOpen));

  /// The draft the field opens with, read once.
  late final _draftOnOpen = _draftFor(widget.session);

  /// The pictures waiting to go before the words, by the paths of their
  /// copies, the first first.
  List<String> _images = const [];

  /// Those of them remarks were made on, and those whose remarks were wiped
  /// ([PromptDraft.marked]).
  List<MarkedPicture> _marked = const [];

  /// The pictures' sizes, read from their files once.
  final _sizes = TrackerPictureSizes();

  /// The last picture pasted was too large: said over the field until the
  /// words change from [_tooLargeAt], or a picture goes. What they were,
  /// for «Make it smaller»: a file's path, or null for the clipboard's.
  var _tooLargeShown = false;
  bool get _tooLarge => _tooLargeShown;

  /// The offer gone, so are the copies the host kept for it.
  set _tooLarge(bool shown) {
    _tooLargeShown = shown;
    if (shown) return;
    if (_intake case final intake?) {
      letGoRefusals(_tooLargeSources, intake.folder);
    }
    _tooLargeSources = const [];
  }

  var _tooLargeAt = '';
  List<String?> _tooLargeSources = const [];
  var _shrinking = false;
  var _shrinkFailed = false;

  /// Pictures past [promptMostPictures] were not taken.
  var _tooMany = false;

  /// A picture could not be written to the disk.
  var _unwritten = false;

  /// Return was pressed, and a remark is on its way into the draft.
  var _waits = false;

  /// [draft]'s value for the field, its pictures taken as the field's.
  TextEditingValue _took(PromptDraft? draft) {
    _images = draft?.images ?? const [];
    _marked = draft?.marked ?? const [];
    return _valueOf(draft);
  }

  /// The remarks of the prompts' drafts; none without a disk for them, in
  /// tests.
  MarkedDrafts<String>? get _marks => switch (widget.drafts) {
    final drafts? => promptMarksIn(
      conversationPromptDrafts,
      drafts,
      most: promptMostPictures,
    ),
    null => null,
  };

  /// Draws the frames anew where the words have other lines than they show:
  /// one wiped or come back, or the window quit before they were drawn.
  void _drawMarks() {
    if (_marked.isEmpty || !_held.words.isStale) return;
    unawaited(_marks?.refresh(_keptBy));
  }

  /// The key [_heard] listens to: [_draftKey] as the field last took it.
  late String _listened;

  /// What the draft of the session shown goes by ([promptDraftKey]).
  String get _draftKey => promptDraftKey(widget.session);

  /// What the field's draft is kept by. A launch's row the window has
  /// carried on to the helper's row of it ([carryLaunchPrompt]) and the
  /// field not yet shown it: what is typed meanwhile goes on there, not
  /// twice (the second review of task 384, finding 1). A launch's key is
  /// never moved by a field, so the way is the window's alone.
  String get _keptBy => widget.session.state == AgentSessionState.launching
      ? conversationPromptDrafts.keyNow(_draftKey)
      : _draftKey;

  /// The draft by [key]: this run's, else the one the last kept on disk.
  PromptDraft? _draftOf(String key) {
    final book = conversationPromptDrafts;
    if (book.knows(key)) return book[key];
    return book.find(key, disk: widget.drafts);
  }

  /// The draft of [session]: its conversation's ([_draftOf]). Words
  /// written under another key before the conversation was named — the
  /// session's own id before the helper said it, or, [from], the
  /// conversation the session had before — come with it, after the
  /// conversation's own, and that key's draft goes: «Беседа, названная
  /// позже, забирает черновик сессии с собой», and the conversation's own
  /// is not lost to an empty field (the review of task 119, finding 1).
  /// That key's draft kept on the disk too, and the one of the row its
  /// unloaded conversation stood as ([_unloadedRowKey]): such a row went by
  /// its own id before task 408, and a draft written there is found by the
  /// process that woke it, its Conversation opened first there (the first
  /// review of task 408, finding 1).
  PromptDraft? _draftFor(AgentSession session, {String? from}) {
    final key = promptDraftKey(session);
    var draft = _draftOf(key);
    final book = conversationPromptDrafts;
    for (final earlier in {from ?? session.id, ?_unloadedRowKey(session)}) {
      if (earlier == key) continue;
      final early = _draftOf(earlier);
      if (early == null) continue;
      draft = _joinedDrafts(draft, early);
      book.move(earlier, key, draft, by: this);
    }
    return draft;
  }

  /// The id of the row [session]'s conversation stands as while unloaded,
  /// as the helper names it: the row's own, or, for the row of a process
  /// of the same user, its job's of Claude Code or its codex thread's.
  /// Null where it has none.
  static String? _unloadedRowKey(AgentSession session) {
    if (session.unloaded != null) return session.id;
    final user = _processUser.firstMatch(session.id)?.group(1);
    if (user == null) return null;
    return switch ((session.vendor, session.jobId)) {
      (AgentVendor.claude, final job?) => 'job-claude-$user-$job',
      (AgentVendor.codex, _) => switch (session.threadId ??
          session.conversationId ??
          _resumedOn(session)) {
        final thread? => 'thread-codex-$user-$thread',
        null => null,
      },
      _ => null,
    };
  }

  /// A process's row id, `process-<vendor>-<uid>-<pid>-<start>`, and the
  /// user in it.
  static final _processUser = RegExp(r'^process-[a-z]+-(\d+)-');

  /// What the field shows of [draft]: its text, and the cursor where it
  /// stood. With none a cursor too: Command-Z goes back to what the field
  /// held with one alone ([UndoApart]), and a quote may come before the keys
  /// ever do.
  static TextEditingValue _valueOf(PromptDraft? draft) => draft == null
      ? const TextEditingValue(selection: TextSelection.collapsed(offset: 0))
      : TextEditingValue(
          text: draft.text,
          selection: TextSelection(
            baseOffset: draft.base,
            extentOffset: draft.extent,
          ),
        );

  /// What the field holds now, as a draft.
  PromptDraft get _held {
    final value = _text.value;
    final selection = value.selection;
    return selection.isValid
        ? PromptDraft(
            value.text,
            base: selection.baseOffset,
            extent: selection.extentOffset,
            images: _images,
            marked: _marked,
          )
        : PromptDraft.atEnd(value.text, images: _images, marked: _marked);
  }

  /// What the field held as its prompt was refused or came back: the
  /// refusal is said while it holds the same.
  _Refusal? _refused;

  @override
  void initState() {
    super.initState();
    _text.addListener(_keep);
    conversationPromptDrafts.listen(_listened = _draftKey, _heard);
    widget.typing?._type = _insert;
    chosenWays
      ..offerPut(widget.session.id, _putWords)
      ..offerQuotes(widget.session.id, _quotePlace);
    if (!widget.holds) _offer();
    _tellWrittenSoon();
    widget.chosen?.addListener(_letChoiceGo);
    _refused = _refusalAway();
    _tellRestored();
    _drawMarks();
    WidgetsBinding.instance.addPostFrameCallback((_) => _takeTyping());
  }

  /// A field built anew under the keys its node already holds: History's
  /// prompt goes with the console it stands in, and another session's
  /// console builds it again, its node the same. The field before it let
  /// the Mac's typing go as it went, and a field opens its own only as the
  /// keys come to it: Command-V pasted, letters typed went nowhere till a
  /// press in it. «при перевлючении между Беседами по Ctrl-Tab теряется
  /// фокус и надо заново в поле промпта» (the owner, task 380). After the
  /// frame, the field before it gone.
  ///
  /// Nor does it place the cursor, as a field taking the keys does: a field
  /// without a draft has no place for the letters, and the caret is drawn
  /// at none. «фокус сораняется, но курсора в поле промпта нет» (the owner,
  /// task 380). At the end of its words, as a field taking the keys puts it.
  /// And shown: the field begins at its first lines, and a draft longer
  /// than it had its cursor below them, as [_put] shows it.
  void _takeTyping() {
    if (!mounted || !widget.focusNode.hasFocus) return;
    if (!_text.selection.isValid) {
      _text.selection = TextSelection.collapsed(offset: _text.text.length);
    }
    final editable = _editable;
    editable?.requestKeyboard();
    editable?.bringIntoView(_text.selection.extent);
  }

  /// A refusal of the conversation shown that came while no field showed
  /// it, said while the field holds its words; taken out of [_refusedAway]
  /// once said.
  _Refusal? _refusalAway() {
    final refusal = _refusedAway[_draftKey];
    if (refusal == null || refusal.words != _text.text) return null;
    _refusedAway.remove(_draftKey);
    return refusal;
  }

  /// The draft of the key shown changed, put by another: a prompt come
  /// back to a field gone, or written in a second row of the conversation.
  /// The field takes it rather than wipe it with its next letter.
  void _heard(Object? by) {
    if (identical(by, this) || !mounted) return;
    final draft = conversationPromptDrafts[_draftKey];
    final value = _took(draft);
    setState(() {});
    // The pictures alone, as a frame is drawn: what an input method composes
    // in the same words goes on.
    if (value.text != _text.text || value.selection != _text.selection) {
      _restore(value);
    }
    _tellWritten();
    _drawMarks();
    if (_refusalAway() case final refusal?) {
      setState(() => _refused = refusal);
    }
  }

  /// Whether the field has words chosen, as it last told.
  var _chose = false;

  /// [value], a draft's, into the field. The owner chose nothing in it now,
  /// and the tree may be being built: what it has chosen is told after the
  /// frame, and takes no choice from the page or what is over it.
  void _restore(TextEditingValue value) {
    _chose = FieldChose.isChoice(value.selection);
    _put(value);
    _tellRestored();
  }

  void _tellRestored() {
    if (FieldChose.isChoice(_text.selection)) {
      FieldChose.tellAfterFrame(this, _text, _letChoiceGo);
    }
  }

  /// The page or what is over it chose: the field's choice lets go.
  void _letChoiceGo() {
    if (!mounted) return;
    final selection = _text.selection;
    if (!FieldChose.isChoice(selection)) return;
    _text.selection = TextSelection.collapsed(offset: selection.extentOffset);
  }

  @override
  void didUpdateWidget(ConversationPrompt old) {
    super.didUpdateWidget(old);
    if (!identical(old.chosen, widget.chosen)) {
      old.chosen?.removeListener(_letChoiceGo);
      widget.chosen?.addListener(_letChoiceGo);
    }
    if (!identical(old.typing, widget.typing)) {
      if (old.typing?._type == _insert) old.typing?._type = null;
      widget.typing?._type = _insert;
    }
    final id = widget.session.id;
    if (old.session.id != id) {
      chosenWays
        ..withdrawPut(old.session.id, _putWords)
        ..offerPut(id, _putWords)
        ..withdrawQuotes(old.session.id, _quotePlace)
        ..offerQuotes(id, _quotePlace);
    }
    if (old.session.id != id || old.holds != widget.holds) {
      chosenWays.withdraw(old.session.id, _take);
      if (!widget.holds) _offer();
      _tellWrittenSoon();
    }
    // The key listened to: a window of codex's changes with its terminal's
    // thread too ([codexResumedOnTty]), its row the same.
    final was = _listened;
    if (was != _draftKey) {
      _tellWrittenSoon();
      conversationPromptDrafts
        ..unlisten(was, _heard)
        ..listen(_listened = _draftKey, _heard);
    }
    if (old.session.id == id || _launchBecame(old.session, widget.session)) {
      // The same session, its conversation named now or anew, or the
      // helper's row of the launch that stood in its place: what is
      // written goes with it, after the conversation's own. «начал писать
      // промпт в Беседе, через несколько секунд экран моргнул и мой
      // введённый текст исчез» (the owner, 2026-12-16).
      if (was != _draftKey) {
        _restore(_took(_draftFor(widget.session, from: was)));
        _drawMarks();
      }
      return;
    }
    _refused = null;
    _forgetRefusals();
    // The same conversation in another process is written on as it was.
    if (was != _draftKey) _history++;
    _restore(_took(_draftFor(widget.session)));
    _drawMarks();
    _refused = _refusalAway();
  }

  /// Whether [row] is the helper's row of the window's launch [launch]
  /// stood for ([LaunchingSession.asRow]), found as the window finds it:
  /// claude's by its job, codex's by its terminal.
  static bool _launchBecame(AgentSession launch, AgentSession row) {
    if (launch.state != AgentSessionState.launching) return false;
    final rows = [row];
    return switch ((launch.jobId, launch.tty)) {
      (final job?, _) => launchedRow(rows, job) != null,
      (null, final tty?) when launch.vendor == AgentVendor.codex =>
        launchedCodexRow(rows, tty) != null,
      _ => false,
    };
  }

  /// What is said of pictures not taken goes.
  void _forgetRefusals() {
    _tooLarge = false;
    _tooLargeSources = const [];
    _shrinkFailed = false;
    _tooMany = false;
    _unwritten = false;
  }

  @override
  void dispose() {
    conversationPromptDrafts.unlisten(_listened, _heard);
    widget.chosen?.removeListener(_letChoiceGo);
    if (widget.typing?._type == _insert) widget.typing?._type = null;
    chosenWays
      ..withdraw(widget.session.id, _take)
      ..withdrawPut(widget.session.id, _putWords)
      ..withdrawQuotes(widget.session.id, _quotePlace);
    // No offer stays to make them smaller.
    _tooLarge = false;
    _text.dispose();
    super.dispose();
  }

  /// Keeps what is written with its conversation, and where the cursor
  /// stands; written again, or the field left with no words and no
  /// pictures, the refusal goes.
  void _keep() {
    final text = _text.text;
    conversationPromptDrafts.put(_keptBy, _held, by: this);
    _tellWritten();
    _drawMarks();
    final empty = text.isEmpty && _images.isEmpty;
    if (_refused case final refused? when refused.words != text || empty) {
      setState(() => _refused = null);
    }
    if (_tooLarge && text != _tooLargeAt) setState(() => _tooLarge = false);
    final chose = FieldChose.isChoice(_text.selection);
    if (chose && !_chose) FieldChose(_letChoiceGo).dispatch(context);
    _chose = chose;
  }

  void _offer() =>
      chosenWays.offer(widget.session.id, _take, written: () => _written);

  /// What the field holds, as the ways to go on are blocked by it
  /// ([ChosenWays.writtenIn]): blank words are none.
  String? get _written {
    final text = _text.text.trim();
    return text.isEmpty && _images.isEmpty ? null : text;
  }

  /// What [_written] blocked as the page over the field was last told.
  WaysBlocked? _toldBlocked;

  /// Tells the page over the field, when what is written blocks other ways
  /// than it did ([waysBlocked]): with the first letter, not each. After
  /// the frame while the tree is being built.
  void _tellWritten() {
    if (WaysBlocked.by([?_written]) == _toldBlocked) return;
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      return _tellWrittenSoon();
    }
    _toldBlocked = WaysBlocked.by([?_written]);
    if (_written == null) chosenWays.wiped(widget.session.id);
    chosenWays.writtenChanged();
  }

  /// [_tellWritten] after the frame, whatever was told before: the field is
  /// built, or shows another session.
  void _tellWrittenSoon() {
    _toldBlocked = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _tellWritten();
    }, debugLabel: 'ConversationPrompt.written');
  }

  /// A way to go on pressed on History's page: into the field after what
  /// is written, and, [send], sent with it. Chosen of its [list], the
  /// session's latest with none, as a console marks one it takes. Not one
  /// blocked by what is written or on its way ([waysBlocked]).
  void _take(String text, {required bool send, Object? list}) {
    final session = widget.session;
    final way = text.trim();
    if (way.isEmpty || waysBlocked(session.id).blocks(way)) return;
    // Chosen already, it was sent before: wiped now, it stays chosen.
    final of = list ?? session.summary?.suggestionsAt;
    if (!chosenWays.of(session.id, list: of).contains(way)) {
      chosenWays.put(session.id, [(list: of, way: way)]);
    }
    wayPressed(
      session,
      way,
      send: send,
      place: WayPlace.conversation,
      list: list,
    );
    _append(way);
    if (send) _send();
  }

  /// Words of the window's own put in for the owner to finish
  /// ([ChosenWays.putWords]).
  WordsPut _putWords(String text) {
    if (widget.holds || waysBlocked(widget.session.id) == WaysBlocked.all) {
      return WordsPut.refused;
    }
    _append(text);
    return WordsPut.taken;
  }

  /// Where a quote of the page goes ([ChosenWays.offerQuotes]): not into a
  /// command, which runs all that stands under it, `>` a file to a shell.
  QuotePlace _quotePlace() => QuotePlace(isCommand(_text.text) ? null : _quote);

  /// [quote] after what is written, the cursor on the line under it. The
  /// keys come to the field, or stay with the card it is hidden under.
  void _quote(String quote) {
    final joined = quotedInto(_text.text, quote);
    _put(
      TextEditingValue(
        text: joined,
        selection: TextSelection.collapsed(offset: joined.length),
      ),
    );
    if (!widget.holds) widget.focusNode.requestFocus();
  }

  /// [text] on a line of its own after what is written, the cursor and the
  /// keys at its end.
  void _append(String text) {
    final written = _text.text.trimRight();
    final joined = written.trim().isEmpty ? text : '$written\n$text';
    _put(
      TextEditingValue(
        text: joined,
        selection: TextSelection.collapsed(offset: joined.length),
      ),
    );
    widget.focusNode.requestFocus();
  }

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    final keys = HardwareKeyboard.instance;
    // Command-V, Control-V on Linux: files and a picture first.
    if (pastesInField(key, keys)) {
      if (event is KeyDownEvent) {
        act(
          Act(
            OwnerAction.consolePaste,
            by: ActBy.key,
            place: ActOf.prompt,
            session: widget.session,
          ),
        );
        unawaited(_paste());
      }
      return KeyEventResult.handled;
    }
    if (key != LogicalKeyboardKey.enter &&
        key != LogicalKeyboardKey.numpadEnter) {
      return KeyEventResult.ignored;
    }
    // An input method's Enter ends what it composes.
    if (_text.value.composing.isValid) return KeyEventResult.ignored;
    if (keys.isMetaPressed || keys.isControlPressed) {
      return KeyEventResult.ignored;
    }
    if (keys.isShiftPressed || keys.isAltPressed) {
      _newLine();
    } else {
      _send();
    }
    return KeyEventResult.handled;
  }

  /// A new line where the cursor is, what is selected taking its place.
  void _newLine() => _insert('\n');

  /// [value] into the field, and the line of its cursor shown once the
  /// field is laid out with it: words set into the controller do not ask
  /// the field to show it, as the owner's typing does — «большой промпт
  /// в Беседе не скроллится на новых строках: курсор уходит вниз, его
  /// не видно» (the owner's task 128, 2026-12-05).
  ///
  /// Not through the field's own action: called as the window builds
  /// ([didUpdateWidget]), it shows the field's selection handles at once,
  /// and the overlay over the build is asked to build again (the review of
  /// task 128, round 2). Each put asks for its own showing: one asked in
  /// the frame's own post-frame callbacks comes after the next layout,
  /// where a showing asked before it would be done on the layout of the
  /// words before (the review of task 128, round 3).
  void _put(TextEditingValue value) {
    if (value == _text.value) return;
    _text.value = value;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final selection = _text.selection;
      if (selection.isValid) _editable?.bringIntoView(selection.extent);
    }, debugLabel: 'ConversationPrompt.reveal');
  }

  /// The field's own state, while it stands.
  EditableTextState? get _editable {
    final field = widget.focusNode.context;
    return field == null || !field.mounted
        ? null
        : field.findAncestorStateOfType<EditableTextState>();
  }

  /// Which steps Command-Z has to take back ([UndoApart]): others with each
  /// other conversation shown, whose words the one field holds in turn. The
  /// session's conversation named anew keeps them, as the same conversation
  /// in another process does.
  var _history = 0;

  /// Where the pictures pasted are copied; none without a disk for the
  /// drafts, in tests.
  String? get _pasteFolder => switch (widget.drafts) {
    final drafts? => promptPasteFolder(drafts),
    null => null,
  };

  /// How the field takes pictures, room for as many as it has.
  PictureIntake? get _intake => switch (_pasteFolder) {
    final folder? => PictureIntake(
      folder: folder,
      room: math.max(0, promptMostPictures - _images.length),
    ),
    null => null,
  };

  /// Command-V and «Edit → Paste»: the files the clipboard holds, all of
  /// them, as dropped ones are; else its picture; else the text, as the
  /// field pastes it. A picture the disk refused is said, and no text goes
  /// in its place.
  Future<void> _paste() async {
    final intake = _intake;
    if (intake != null) {
      _sweepOnce(intake.folder);
      final taken = await intake.clipboard();
      if (!mounted) {
        taken?.pictures.forEach(deletePicture);
        return;
      }
      if (taken != null) return _tookPictures(taken);
    }
    final at = widget.focusNode.context;
    if (at == null || !at.mounted) return;
    Actions.maybeInvoke(
      at,
      const PasteTextIntent(SelectionChangedCause.keyboard),
    );
  }

  /// Files let go over the field, from the Finder or the Explorer.
  Future<void> _dropped(List<String> paths) async {
    if (paths.isEmpty) return;
    final intake = _intake;
    if (intake == null) return _insert(pastedPaths(paths));
    _sweepOnce(intake.folder);
    final taken = await intake.files(paths);
    if (!mounted) {
      taken.pictures.forEach(deletePicture);
      return;
    }
    _tookPictures(taken);
  }

  /// The folder of pastes swept once a run, with the first picture.
  void _sweepOnce(String folder) =>
      promptPicturesIn(folder)
          .sweepOnce(conversationPromptDrafts, widget.drafts);

  /// What a paste or a drop gave: the pictures wait over the words, what
  /// is no picture goes into them by its path, the agent to read.
  void _tookPictures(PicturesTaken taken) {
    if (taken.others.isNotEmpty) _insert(pastedPaths(taken.others));
    if (!taken.touchesPictures) return;
    setState(() {
      if (taken.pictures.isNotEmpty) {
        _images = [..._images, ...taken.pictures];
        _tooLarge = false;
      }
      if (taken.tooLarge.isNotEmpty) {
        if (_intake case final intake?) {
          letGoRefusals(
            _tooLargeSources.where(
              (source) => !taken.tooLarge.contains(source),
            ),
            intake.folder,
          );
        }
        _tooLarge = true;
        _tooLargeAt = _text.text;
        _tooLargeSources = taken.tooLarge;
        _shrinkFailed = false;
      }
      _tooMany = taken.tooMany > 0;
      _unwritten = taken.unwritten;
    });
    _keep();
    widget.focusNode.requestFocus();
  }

  /// [text] where the cursor is, what is selected taking its place.
  void _insert(String text) {
    final value = _text.value;
    final selection = value.selection.isValid
        ? value.selection
        : TextSelection.collapsed(offset: value.text.length);
    _put(value.replaced(selection, text));
  }

  /// The pictures refused as too large made smaller by the host and waiting
  /// as pasted ones do.
  Future<void> _shrink() async {
    final intake = _intake;
    final sources = _tooLargeSources;
    if (intake == null || _shrinking || sources.isEmpty) return;
    setState(() => _shrinking = true);
    final (:made, :failed) = await intake.shrink(sources);
    if (!mounted) {
      made.forEach(deletePicture);
      return;
    }
    final room = math.max(0, promptMostPictures - _images.length);
    made.skip(room).forEach(deletePicture);
    setState(() {
      _shrinking = false;
      if (made.length > room) _tooMany = true;
      if (made.isNotEmpty) _images = [..._images, ...made.take(room)];
      _tooLarge = failed.isNotEmpty;
      _tooLargeSources = List.unmodifiable(failed);
      _shrinkFailed = failed.isNotEmpty;
    });
    _keep();
    widget.focusNode.requestFocus();
  }

  /// [path], a picture waiting, let go by its ×: its copy goes at the next
  /// sweep, unless a draft still holds it. The lines of the remarks on it
  /// go with it, the owner's words under them stay.
  void _letGo(String path) {
    final left = _held.words.without(path);
    setState(() {
      _images = left.images;
      _marked = left.marked;
      _forgetRefusals();
    });
    PromptPictures.letGo([path]);
    if (left.text != _text.text) {
      // Told to the book as the words change.
      _put(
        TextEditingValue(
          text: left.text,
          selection: TextSelection.collapsed(offset: left.text.length),
        ),
      );
    } else {
      _keep();
    }
  }

  /// What is written, and the pictures before it, to the session's
  /// console, held [heldSendDelay] first: the field empties at once, Esc
  /// in the Conversation meanwhile puts it back ([HeldSends.undoAll]),
  /// and it goes at its time to the console shown now, bound to it
  /// ([ChosenWays.bindPrompt]) — after a change of session too (task 258).
  /// Left in the field where no console takes it, and back in it where the
  /// console refuses it at its time or never types it.
  ///
  /// Sent while the frames of its remarks are not drawn as the words say, it
  /// waits for that in the book, its words and session its own by then: the
  /// field is one for all the sessions. Not drawn, it comes back too. A
  /// remark still on its way into the draft is waited for, and goes too.
  void _send() {
    if (_waits) return;
    final kept = _keptBy;
    if (_marks?.coming(kept) case final coming?) {
      _waits = true;
      unawaited(
        coming.then((_) {
          _waits = false;
          // Another session's field by now: the words wait in their draft.
          if (mounted && _keptBy == kept) _send();
        }),
      );
      return;
    }
    final text = _text.text.trim();
    final images = _images;
    if (text.isEmpty && images.isEmpty) return;
    // That it was sent, and never a word of it.
    act(
      Act(
        OwnerAction.promptSend,
        session: widget.session,
        count: images.length,
      ),
    );
    final id = widget.session.id;
    final deliver = chosenWays.bindPrompt(id);
    if (deliver == null) {
      setState(() => _refused = (words: _text.text, why: _Refused.session));
      return;
    }
    final asks = chosenWays.bindAsks(id);
    final key = _draftKey;
    // As it goes back: its pictures as they were drawn for the sending.
    var was = _held;
    final marks = was.words.isStale ? _marks : null;
    // Out of every draft until it is typed or back: kept a day from now.
    PromptPictures.sent([for (final picture in was.marked) picture.clean]);
    _Refused? undrawn;
    final ways = chosenWays.sent(id);
    setState(() {
      _images = const [];
      _marked = const [];
      _forgetRefusals();
    });
    _text.clear();
    _keep();
    late final HeldSend send;
    heldSends.hold(
      id,
      send = HeldSend(
        kind: HeldKind.prompt,
        text: text,
        images: images,
        drawing: marks != null,
        busy: chosenWays.bindBusy(id),
        untyped: chosenWays.bindUntyped(id),
        go: () {
          void refused() {
            chosenWays.put(id, ways);
            _back(
              key,
              was,
              refused: asks?.call() ?? false ? _Refused.asks : _Refused.session,
            );
          }

          void takenBack() {
            chosenWays.put(id, ways);
            _back(key, was);
          }

          if (deliver(
            text,
            images: send.images,
            onDropped: refused,
            onTakenBack: takenBack,
            turn: send.turn,
          )) {
            // Kept a day from now: codex reads the file as it sends its
            // turn.
            PromptPictures.sent(send.images);
          } else {
            refused();
          }
        },
        back: () {
          chosenWays.put(id, ways);
          _back(key, was, refused: undrawn);
        },
      ),
    );
    if (marks == null) return;
    unawaited(
      marks.settle(was.words).then((settled) {
        was = was.withWords(settled.words);
        if (settled.refusal case final refusal?) {
          undrawn = _Refused.of(refusal);
          heldSends.giveBack(send);
        } else {
          heldSends.drawn(send, settled.words.images);
        }
      }),
    );
  }

  /// [sent], the field as its prompt was sent, back before what is written
  /// since: in the field while it shows the conversation of [key], in its
  /// draft else (the review of task 119, finding 3: two rows of one
  /// conversation share its draft), where a field showing it hears it
  /// ([PromptDraftBook.listen]). Into a field that is empty it comes as it
  /// was, its cursor where it stood, and the keys go to it.
  ///
  /// [refused]: why it did not go, said over the field until it is written
  /// again — by a field built again for [key] too ([_refusedAway]). Taken
  /// back by Esc, it says nothing.
  void _back(String key, PromptDraft sent, {_Refused? refused}) {
    // Sent from a launch's row, it comes back to the helper's row of it
    // ([carryLaunchPrompt]).
    key = conversationPromptDrafts.keyNow(key);
    if (!mounted || _draftKey != key) {
      return _backToDraft(key, sent, refused: refused);
    }
    final back = _sentBefore(sent, _held);
    setState(() => _took(back));
    _put(_valueOf(back));
    _keep();
    if (refused != null) {
      setState(() => _refused = (words: back.text, why: refused));
    } else {
      widget.focusNode.requestFocus();
    }
  }

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final brightness = Theme.of(context).brightness;
    final console = consoleTheme(brightness);
    final grid = TrackerGrid.of(ConsoleFont.of(context));
    final type = grid.text.copyWith(color: console.foreground);
    final quiet = grid.text.copyWith(
      color: timeColour(brightness, console.foreground),
    );
    final line =
        (widget.colours ?? drawerLineColours(brightness, historyPaint)).line;
    // The page's own ground: «серого фона нет ни у строки промпта, ни
    // у карточки пикера» (the owner's task 209, 2026-12-08).
    final ground = console.background;
    final lead = grid.across(PromptFrame.lead);
    final error = type.copyWith(color: console.red);
    // A third of the window at most: a low one keeps room for the page.
    final thumbsRows = math.min(
      WaitingPictures.thumbsRows,
      (MediaQuery.sizeOf(context).height / 3 / grid.cell.height).floor(),
    );
    final prompt = PromptFrame(
      key: const ValueKey('conversation-prompt'),
      grid: grid,
      rule: line,
      // In the colour of the ways to go on the page offers.
      sign: '❯',
      signColour: timeColour(brightness, line),
      signKey: const ValueKey('conversation-prompt-sign'),
      keys: widget.focusNode,
      over: [
        if (_images.isNotEmpty)
          Padding(
            padding: EdgeInsets.only(left: lead),
            child: WaitingPictures(
              grid: grid,
              prefix: 'conversation-prompt',
              sizes: _sizes,
              rows: thumbsRows,
              removeTip: words.conversationPromptRemoveImage,
              colour: console.foreground,
              quiet: quiet,
              groups: [
                (
                  'pictures',
                  [
                    for (final path in _images)
                      (
                        path: path,
                        name: path.split('/').last,
                        onRemove: () => _letGo(path),
                      ),
                  ],
                ),
              ],
            ),
          ),
        if (_tooLarge || _tooMany || _unwritten)
          Padding(
            padding: EdgeInsets.only(left: lead),
            child: PictureRefusals(
              grid: grid,
              prefix: 'conversation-prompt',
              error: error,
              quiet: quiet,
              accent: consoleAccent(brightness),
              tooLarge: !_tooLarge
                  ? null
                  : _shrinkFailed
                  ? words.trackerImageShrinkFailed
                  : words.conversationPromptImageTooLarge,
              shrink: words.trackerImageShrink,
              onShrink: _shrinkFailed || _tooLargeSources.isEmpty
                  ? null
                  : () => unawaited(_shrink()),
              shrinking: _shrinking,
              tooMany: _tooMany
                  ? words.conversationPromptTooManyPictures(promptMostPictures)
                  : null,
              unwritten: _unwritten ? words.pictureUnwritten : null,
            ),
          ),
        if (widget.question case final question?)
          ListenableSelector(
            listenable: question.changed,
            selector: (_) => question.over?.call(),
            builder: (context, _, state, _) {
              final over = switch (state) {
                final state? => consoleOverLine(words, state),
                null => null,
              };
              if (over == null) return const SizedBox.shrink();
              final said = Text(
                over.says,
                key: const ValueKey('conversation-console-over'),
                style: type.copyWith(color: console.red),
                strutStyle: grid.strut,
              );
              return Padding(
                padding: EdgeInsets.only(left: lead),
                child: Wrap(
                  spacing: 2 * grid.cell.width,
                  children: [
                    if (question.open case final open?)
                      PlainPress(act: null, onPressed: open, child: said)
                    else
                      said,
                    PlainPress(
                      act: null,
                      onPressed: question.again,
                      child: Text(
                        over.again,
                        key: const ValueKey('conversation-console-again'),
                        style: type.copyWith(color: consoleAccent(brightness)),
                        strutStyle: grid.strut,
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        if (widget.question case final question?)
          ListenableSelector(
            listenable: question.changed,
            selector: (_) => (
              asks: question.asks(),
              waits: question.waits(),
              held: Same(question.held()),
              wakes: question.wakes(),
              takesBack: question.takesBack(),
            ),
            builder: (context, _, now, _) {
              // What the window still keeps once the question went, a
              // moment after it or while the session compacts, is said
              // too: seen, that it is not written again (codex review of
              // task 411, rounds 1 and 2).
              final (
                :asks,
                :waits,
                held: Same(value: held),
                :wakes,
                :takesBack,
              ) = now;
              if (!asks && !waits && held.isEmpty) {
                return const SizedBox.shrink();
              }
              final asked = asks ? question.questions : const <Never>[];
              final state = !asks
                  ? wakes
                        ? words.conversationConsoleWakes
                        : words.conversationConsoleWaits
                  : waits
                  ? words.conversationConsoleAsksHeld
                  : asked.isEmpty
                  ? words.conversationConsoleAsks
                  : words.conversationConsoleAnswerThere;
              final said = Text(
                takesBack ? words.conversationHeldUnder(state) : state,
                key: const ValueKey('conversation-console-asks'),
                style: type.copyWith(color: console.yellow),
                strutStyle: grid.strut,
              );
              final line = asked.isEmpty
                  ? said
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        said,
                        Flexible(
                          child: _AskedInConsole(
                            questions: asked,
                            grid: grid,
                            question: type.copyWith(color: console.cyan),
                            option: type.copyWith(color: console.foreground),
                            quiet: quiet,
                          ),
                        ),
                      ],
                    );
              final open = question.open;
              // What it calls writes the press down.
              final pressed = open == null
                  ? line
                  : PlainPress(act: null, onPressed: open, child: line);
              // The questions alone give way in a low Conversation; the rest
              // is as high as it is, under any height.
              final gives = asked.isNotEmpty;
              final shown = Padding(
                padding: EdgeInsets.only(left: lead),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (gives) Flexible(child: pressed) else pressed,
                    for (final (index, words) in held.indexed)
                      Text(
                        '❯ ${words.trim()}',
                        key: ValueKey('conversation-console-held-$index'),
                        style: quiet,
                        strutStyle: grid.strut,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                      ),
                  ],
                ),
              );
              return gives ? Flexible(child: shown) : shown;
            },
          ),
        if (_refused case final refused?)
          Padding(
            padding: EdgeInsets.only(left: lead),
            child: Text(
              switch (refused.why) {
                _Refused.session => words.conversationPromptRefused,
                _Refused.asks => words.conversationPromptAsks,
                _Refused.tooLarge => words.conversationPromptImageTooLarge,
                _Refused.tooMany => words.conversationPromptTooManyPictures(
                  promptMostPictures,
                ),
                _Refused.unwritten => words.pictureUnwritten,
              },
              key: const ValueKey('conversation-prompt-refused'),
              style: type.copyWith(color: console.red),
              strutStyle: grid.strut,
            ),
          ),
      ],
      field: ConsoleCaret(
        focusNode: widget.focusNode,
        ground: ground,
        hint: words.conversationPrompt,
        hintStyle: quiet,
        field: Focus(
          canRequestFocus: false,
          skipTraversal: true,
          onKeyEvent: _key,
          child: Actions(
            actions: {
              EditableTextTapOutsideIntent: _PressOutside(
                (press) => widget.keeps?.call(press) ?? false,
              ),
              // «Edit → Paste» pastes as Command-V does: see
              // [MenuPasteIntent].
              MenuPasteIntent: CallbackAction<MenuPasteIntent>(
                onInvoke: (_) => unawaited(_paste()),
              ),
            },
            child: UndoApart(
              of: _history,
              controller: _text,
              focusNode: widget.focusNode,
              child: TextField(
                key: const ValueKey('conversation-prompt-field'),
                controller: _text,
                focusNode: widget.focusNode,
                style: type,
                strutStyle: grid.strut,
                minLines: 1,
                maxLines: 8,
                keyboardType: TextInputType.multiline,
                selectAllOnFocus: false,
                showCursor: false,
                // Not drawn: the room past the last letter for the block.
                cursorWidth: grid.cell.width,
                decoration: InputDecoration.collapsed(
                  hintText: words.conversationPrompt,
                  hintStyle: quiet,
                  // An empty field as high as its hint, one with words as
                  // high as they: a hint wrapped on a narrow page left a
                  // blank line under a line of words.
                  maintainHintSize: false,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    // A file let go over it, from the Finder or the Explorer, goes in as
    // a paste does; its thumbnails and words take no press that would
    // leave the field without its keys.
    return FileDrop(
      onDrop: (paths) => unawaited(_dropped(paths)),
      child: DragTarget<DraggedFiles>(
        onAcceptWithDetails: (details) {
          final paths = details.data.paths;
          act(
            Act(
              OwnerAction.consolePaste,
              by: ActBy.drag,
              place: ActOf.prompt,
              what: ActOf.files,
              count: paths.length,
            ),
          );
          unawaited(_dropped(paths));
        },
        builder: (context, carried, _) => DecoratedBox(
          key: const ValueKey('conversation-prompt-drop'),
          position: DecorationPosition.foreground,
          decoration: carried.isEmpty
              ? const BoxDecoration()
              : BoxDecoration(
                  border: Border.all(
                    color: Theme.of(context).colorScheme.primary,
                    width: 2,
                  ),
                ),
          child: TextFieldTapRegion(child: prompt),
        ),
      ),
    );
  }
}

/// A press outside History's own prompt: where it [keeps] its keys, only
/// its menu goes; anywhere else what a text field does by default
/// ([callingAction]). Its menu is the text fields' own, so a press on its
/// items is no press outside it.
///
/// History's page in the text fields' group instead kept the keys of any
/// field there, its find bar's and the filter's over the files, and
/// Command-C copied what they had chosen, not the page (the review of the
/// owner's task 124, 2026-12-05).
final class _PressOutside extends ContextAction<EditableTextTapOutsideIntent> {
  _PressOutside(this.keeps);

  final bool Function(PointerDownEvent press) keeps;

  @override
  void invoke(EditableTextTapOutsideIntent intent, [BuildContext? context]) {
    if (keeps(intent.pointerDownEvent)) {
      ContextMenuController.removeAny();
      return;
    }
    switch (callingAction) {
      case final ContextAction<EditableTextTapOutsideIntent> action:
        action.invoke(intent, context);
      case final action?:
        action.invoke(intent);
      case null:
        intent.focusNode.unfocus();
    }
  }
}

/// The questions the console asks, as its picker words them, to be read
/// here and answered there: a question after `?`, its options under it, the
/// description quieter. A third of the window at most, and no more than a
/// Conversation low over a raised terminal has left, scrolled past that.
final class _AskedInConsole extends StatelessWidget {
  const _AskedInConsole({
    required this.questions,
    required this.grid,
    required this.question,
    required this.option,
    required this.quiet,
  });

  final List<PickerQuestion> questions;
  final TrackerGrid grid;
  final TextStyle question;
  final TextStyle option;
  final TextStyle quiet;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: BoxConstraints(
      maxHeight: MediaQuery.sizeOf(context).height / 3,
    ),
    child: SingleChildScrollView(
      key: const ValueKey('conversation-console-questions'),
      primary: false,
      physics: const ClampingScrollPhysics(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final asked in questions) ...[
            Text(
              '? ${asked.question}',
              style: question,
              strutStyle: grid.strut,
            ),
            for (final one in asked.options)
              Text.rich(
                TextSpan(
                  text: '  · ${one.label}',
                  children: [
                    if (one.description case final description?)
                      TextSpan(text: ' — $description', style: quiet),
                  ],
                ),
                style: option,
                strutStyle: grid.strut,
              ),
          ],
        ],
      ),
    ),
  );
}
