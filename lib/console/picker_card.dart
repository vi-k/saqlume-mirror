import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app/action_log.dart';
import '../core/model/pending_picker.dart';
import '../core/platform/platform_keys.dart';
import '../l10n/app_localizations.dart';
import '../markdown/md_glyphs.dart' show timeColour;
import '../shared/whole_commands.dart' show wholeCommands;
import '../tracker/tracker_feed.dart' show TrackerActionWord, trackerLitGround;
import '../tracker/tracker_grid.dart';
import 'console_caret.dart';
import 'console_font.dart';
import 'console_palette.dart';
import 'console_tabs.dart';
import 'drawer_colour.dart';
import 'drawer_line.dart';
import 'field_choice.dart';
import 'held_sends.dart';
import 'picker_check.dart';
import 'picker_drafts.dart';
import 'prompt_rule.dart';

/// The picker a Claude Code session waits on, at the foot of its
/// conversation, answered from there: the owner's word of 2026-12-02,
/// «можем мы ловить вопросы пикера с вариантами ответов и показывать сами
/// в Беседе?», then «заведи задачу: показ и ответ пикера в беседе». See
/// `docs/records/2026-12-02-picker-in-conversation-design.md`.
///
/// It stands as Claude Code's own picker does, on the console's grid and
/// the page's ground, between two rules in the teal of the picker's
/// questions on the page (the owner's task 209, 2026-12-08): the question
/// after `?`, its options a line each ([PickerRow]), ○● for one choice and
/// [PickerCheck] for several, a description quieter under each, and last the field
/// for an answer of the owner's own words, an item too, marked while it
/// holds words. `❯` stands before the item the keys are on, the item lit
/// as «Submit» is with the keys.
///
/// The keys go as in Claude Code's picker: ↑/↓ over the items, no further
/// than the ends; ←/→ and Tab over the tabs, in the field only while it is
/// empty, its words taking them else; Enter or Space picks the item — of
/// one choice it marks it and goes on to the next question, of several it
/// turns the mark; Command-Enter sends as «Submit» does. One question of
/// one choice is answered by Enter or a click at once.
///
/// Several questions stand on tabs ([ConsoleTabs]): «сейчас у нас
/// показываются все вопросы сразу, а в claude они идут вкладками» (the
/// owner's task 74, 2026-12-03). A tab a question, its header or its
/// number after a [PickerCheck], on once it has an answer, and the last «Submit», where
/// each question stands with its answer on a line, «question: answer»,
/// over the button «Submit». The button takes the keys as its tab opens,
/// lit, and sends with a question or all of them unanswered, as the
/// terminal's «Submit» does: «вот здесь я ошибся ... сейчас она НЕ
/// активна, а должна быть активна и должна отправлять» (the owner,
/// 2026-12-10). One question of several choices has its button under the
/// field. Sending takes the card off the page at once. Esc while the
/// answers are held, or a send that did not reach the helper, brings
/// it back with the same marks and words.
///
/// Esc takes the question back from the session, as Esc in Claude Code's
/// terminal does: the turn stops and the session waits for the owner's
/// prompt (the owner's task 209). The window hands Esc to the card
/// ([PickerKeys.decline]) once a menu over the page took none of it, from
/// wherever the card has the keys, but from its field while an input method
/// composes there. The card stands quiet till the helper says; taken, or
/// the picker gone already, it goes; not delivered, it is back as it was,
/// the pointer where it stood, with a red line at its foot.
///
/// What is marked and typed is kept in [drafts] as it changes, and is back
/// on the card shown again — after the window's restart, or another
/// session's page — with the tab it showed, the item the pointer stood on
/// in each question, the keys in the field that had them, the cursor where
/// it stood: «после рестарта текст сохранился, но курсора на месте не было»
/// (the owner, 2026-12-02). The field has the console's cursor
/// ([ConsoleCaret]).
class PickerCard extends StatefulWidget {
  const PickerCard({
    super.key,
    required this.picker,
    required this.onAnswer,
    this.onDecline,
    this.onFold,
    this.drafts,
    this.draftFor,
    this.draftNames,
    this.onBackUnseen,
    this.keys,
    this.heldFor,
  });

  final PendingPicker picker;

  /// The row (`AgentSession.id`) whose Conversation the card stands in: its
  /// answers are held a few seconds there before they go ([heldSends]),
  /// Esc in the Conversation meanwhile giving the card back as it was
  /// (the owner's task 258). None, they go at once.
  final String? heldFor;

  /// Asks it to take the keys ([PickerKeys.take]).
  final PickerKeys? keys;

  /// Whether the keys are in a card's field: a console that takes the keys
  /// on its own when it comes up ([ConsoleView.takesKeys]) leaves them
  /// there. After the window's restart the console comes up under a card
  /// already given the keys back, «курсор оказался в консоли, а не
  /// в карточке» (the owner, 2026-12-02).
  static bool holdsKeys() {
    final context = FocusManager.instance.primaryFocus?.context;
    return context != null &&
        context.mounted &&
        context.findAncestorWidgetOfExactType<PickerCard>() != null;
  }

  /// The picker whose card stands hidden, its answers held or on their
  /// way: with the prompt hidden under it too, the offers under them draw
  /// their own upper rule ([ConversationOffers.ruled]).
  static ValueListenable<String?> get hidden => _hiddenPicker;

  /// Whether the answers to the picker [id] are held or on their way.
  static bool sends(String id) => _pickerSends.containsKey(id);

  /// Where the card keeps what the owner marked and typed; none, it is
  /// lost with the card.
  final PickerDrafts? drafts;

  /// What [drafts] keep them by; none, the session, which waits on one
  /// picker at a time. Codex asks more while its first questions stand, and
  /// each has a draft of its own.
  final String? draftFor;

  /// What each question's part of the draft goes by, in their order; none,
  /// its text. A draft of more questions gives these their own: codex lets
  /// go of those answered in its console, and the rest stand on.
  final List<String>? draftNames;

  /// Has the answers held that the owner took back, no card of the picker
  /// left to have them again ([heldFor]).
  final void Function(List<String?> answers)? onBackUnseen;

  /// Sends the answers, one a question in its order, null for a question
  /// left unanswered; whether the picker took them, and null when they did
  /// not reach it.
  final Future<bool?> Function(List<String?> answers) onAnswer;

  /// Takes the question back from the session, the owner's Esc; whether
  /// the picker took it — false when it no longer waited —, and null when
  /// it did not reach it. None, and Esc does nothing.
  final Future<bool?> Function()? onDecline;

  /// Puts the card away, the owner's Esc, with nothing told to the session
  /// and what was marked and written kept: a question codex works on over
  /// ([CodexQuestionFoot]). In place of [onDecline]. With no answer at all
  /// there is nothing to send codex: «Submit» shows the first question then.
  final VoidCallback? onFold;

  @override
  State<PickerCard> createState() => _PickerCardState();
}

/// The answers to a picker held a few seconds ([heldSends]) and, once they
/// go, the helper's word on them, by the picker's id: a card built again
/// meanwhile — its session shown again — stands as the one that sent
/// them, and hears what becomes of them (task 258).
final class _PickerSend extends ChangeNotifier {
  _PickerSend(this.draft);

  /// What was marked and typed as they went: back in the drafts, and on a
  /// card built while they were on their way, when the helper is not
  /// reached (the review of task 258, round 1, finding 2).
  final PickerDraft draft;

  /// Taken back: the card is as it was.
  var back = false;

  /// The helper's word once they went ([PickerCard.onAnswer]); [answered]
  /// once it came.
  bool? taken;
  var answered = false;

  void _tell() => notifyListeners();

  /// Whether a card of the picker hears it.
  bool get _heard => hasListeners;
}

/// See [_PickerSend].
final _pickerSends = <String, _PickerSend>{};

/// See [PickerCard.hidden].
final _hiddenPicker = ValueNotifier<String?>(null);

/// Gives the keys to the card shown ([PickerCard.keys]): History's own
/// prompt stands hidden under it, and the keys it would have go there.
final class PickerKeys {
  PickerKeys({this.onRefused, this.onSent, this.canResume});

  /// Keeps the keys in the Conversation while both card and prompt are
  /// hidden, so Escape can still take the answers back.
  final VoidCallback? onSent;

  /// Whether the Conversation still has the keys it took on delivery.
  /// A late failure must leave a new field its keys.
  final bool Function()? canResume;

  bool Function()? _take;
  bool Function()? _decline;

  /// Told the id of the picker whose card is gone, its answers refused:
  /// the prompt hidden under it comes back, the card's keys with it.
  final void Function(String picker)? onRefused;

  /// The keys to the card's tab shown; false with no card to take them.
  bool take() => _take?.call() ?? false;

  /// The owner's Esc to the card shown: the question taken back from the
  /// session ([PickerCard.onDecline]). False when the card takes none of
  /// it — none shown, none to send it to, one already sent, or
  /// an input method composing in its field —, and the key goes on.
  bool decline() => _decline?.call() ?? false;
}

class _PickerCardState extends State<PickerCard> {
  late final List<Set<int>> _picked = [
    for (final _ in widget.picker.questions) <int>{},
  ];
  late final List<TextEditingController> _own = [
    for (final _ in widget.picker.questions) TextEditingController(),
  ];
  late final List<FocusNode> _focus = [
    for (final _ in widget.picker.questions) FocusNode(),
  ];

  late final List<VoidCallback> _fieldListeners = [
    for (var index = 0; index < widget.picker.questions.length; index++)
      () => _fieldKeys(index),
  ];

  /// The keys on a question's options, the pointer on one of them.
  late final _listKeys = FocusNode(debugLabel: 'picker-list')
    ..addListener(_keysMoved);

  /// The keys on «Submit», where Enter answers.
  late final _sendKeys = FocusNode(debugLabel: 'picker-send')
    ..addListener(_keysMoved);

  /// Sent directly or taken by the helper, awaiting the next snapshot.
  var _sent = false;

  /// Only the send by picker id spans both the delay and delivery.
  bool get _hidden => _sent || _sending != null;

  /// Whether the picker did not take them: the card is gone.
  var _refused = false;

  /// Whether the owner's Esc is on its way, the card standing quiet.
  var _declining = false;

  /// Whether the last Esc did not reach the helper: the red line at the
  /// card's foot, till the next Esc or the answers sent.
  var _undelivered = false;

  /// Whether the card waits on the helper's word, its answers sent or its
  /// Esc. Neither takes another press.
  bool get _busy => _hidden || _declining;

  /// The answers sent and held or on their way ([_pickerSends]), heard.
  _PickerSend? _sending;

  /// Hears [send], the card's answers held or on their way.
  void _hear(_PickerSend send) {
    _sending?.removeListener(_sendChanged);
    _sending = send..addListener(_sendChanged);
  }

  /// What became of the answers held changed: taken back, the card is as
  /// it was, the keys on it; gone, it waits for the helper's word, as
  /// [_send] says.
  void _sendChanged() {
    final send = _sending;
    if (send == null || !mounted) return;
    if (!send.back && !send.answered) return;
    _sending = null;
    send.removeListener(_sendChanged);
    if (send.back) {
      _bringBack(undo: true);
    } else {
      _answered(send.taken);
    }
  }

  /// The focus nodes are attached again only once the card is drawn.
  void _bringBack({bool undo = false}) {
    setState(() => _sent = false);
    _keep();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || widget.keys?._take != _take) return;
      if (undo || (widget.keys?.canResume?.call() ?? true)) _take();
    });
  }

  List<PickerQuestion> get _questions => widget.picker.questions;

  /// Whether Enter or a click on an option answers at once.
  bool get _atOnce => _questions.length == 1 && !_questions.single.multiSelect;

  /// Whether the questions stand on tabs: more than one.
  bool get _tabbed => _questions.length > 1;

  /// The tab shown: a question's index, or the questions' count for
  /// «Submit».
  var _tab = 0;

  /// The item the pointer stands on, by question: an option's index, or
  /// the options' count for the field of the owner's own words.
  late final List<int> _at = [for (final _ in _questions) 0];

  /// The rows of each question, its options' and its field's last, by the
  /// item's index: brought into sight as the pointer comes to one.
  late final List<List<GlobalKey>> _rows = [
    for (final question in _questions)
      [for (var at = 0; at <= question.options.length; at++) GlobalKey()],
  ];

  /// What the keys came to brought into sight in the frame to come: the
  /// card stands in a scroll no higher than most of the Conversation, and
  /// the pointer went past its edge (review of task 209, finding 3).
  /// [down], the way they went; null, either.
  void _reveal(BuildContext? Function() target, {bool? down}) {
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        if (mounted) _show(target(), down: down);
      })
      ..ensureVisualUpdate();
  }

  static void _show(BuildContext? target, {bool? down}) {
    if (target == null || !target.mounted) return;
    for (final policy in [
      if (down ?? true) ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      if (!(down ?? false)) ScrollPositionAlignmentPolicy.keepVisibleAtStart,
    ]) {
      unawaited(
        Scrollable.ensureVisible(
          target,
          alignmentPolicy: policy,
          duration: Duration.zero,
        ),
      );
    }
  }

  /// The row of item [at] of question [index].
  BuildContext? _rowOf(int index, int at) => _rows[index][at].currentContext;

  /// Where the keys are on tab [at]: «Submit», or its question's row the
  /// pointer is on.
  BuildContext? _placeOf(int at) => at >= _questions.length
      ? _sendKeys.context
      : _rowOf(at, _at[at].clamp(0, _questions[at].options.length));

  /// See [PickerCard.draftFor].
  String get _draftFor => widget.draftFor ?? widget.picker.sessionId;

  /// What the picker's draft is kept with, by question: its text, or see
  /// [PickerCard.draftNames].
  List<String> get _texts =>
      widget.draftNames ??
      [for (final question in _questions) question.question];

  @override
  void initState() {
    super.initState();
    widget.keys?._take = _take;
    widget.keys?._decline = _decline;
    for (final (index, focus) in _focus.indexed) {
      focus.addListener(_fieldListeners[index]);
    }
    // A new page can arrive after the book let go and before the
    // helper replied. The send still carries the draft dropped on delivery.
    if (widget.heldFor != null) {
      final send = _pickerSends[widget.picker.id];
      if (send != null) _hear(send);
    }
    final draft =
        _sending?.draft ??
        widget.drafts?.of(
          _draftFor,
          _texts,
          since: widget.picker.since,
          part: widget.draftNames != null,
        );
    if (draft != null) _restore(draft);
    // One question has no tabs, «Submit» none: a draft of the build before
    // them, or one kept on «Submit», would lock the keys out of its options
    // (review of task 209, finding 2).
    _tab = _tabbed ? draft?.tab ?? _keys ?? _firstUnanswered() : 0;
    // Shown again, the card's scroll starts at the top, and the pointer
    // its draft kept may stand past the edge, Enter choosing an item out
    // of sight (review 2 of task 209, finding 1). Not on [_take]: the keys
    // come back to the card from under a file too.
    if (draft != null) _reveal(() => _placeOf(_tab));
    _values = [for (final own in _own) own.value];
    for (final (index, own) in _own.indexed) {
      own.addListener(() => _ownMoved(index));
    }
  }

  void _restore(PickerDraft draft) {
    for (var index = 0; index < _questions.length; index++) {
      final question = _questions[index];
      final marks = [
        for (final (at, option) in question.options.indexed)
          if (draft.picked[index].contains(option.label)) at,
      ];
      // Several marks on a question that takes one are none of them.
      if (question.multiSelect || marks.length <= 1) {
        _picked[index].addAll(marks);
      }
      _own[index].text = draft.own[index];
      // An item past those the picker asked again has is its field.
      if (draft.at case final at?) {
        _at[index] = at[index].clamp(0, question.options.length);
      }
    }
    if (draft.focus case final focus?) {
      _keys = focus;
      _at[focus] = _questions[focus].options.length;
      _own[focus].selection = switch (draft.selection) {
        (:final base, :final extent) => TextSelection(
          baseOffset: base,
          extentOffset: extent,
        ),
        null => TextSelection.collapsed(offset: _own[focus].text.length),
      };
      // Last in its frame: a console built with the card after the
      // window's restart asks for the keys after it ([holdsKeys]).
      WidgetsBinding.instance.addPostFrameCallback((_) {
        scheduleMicrotask(() {
          if (mounted && !_busy) _focus[focus].requestFocus();
        });
      });
    }
  }

  @override
  void didUpdateWidget(PickerCard old) {
    super.didUpdateWidget(old);
    if (identical(old.keys, widget.keys)) return;
    if (old.keys?._take == _take) old.keys?._take = null;
    if (old.keys?._decline == _decline) old.keys?._decline = null;
    widget.keys?._take = _take;
    widget.keys?._decline = _decline;
  }

  /// The keys to the tab shown: the item its pointer is on, or «Submit».
  /// Only a card still waiting for an answer takes the keys.
  bool _take() {
    if (_refused || _busy) return false;
    final node = _nodeOf(_tab);
    if (node.context == null) return false;
    if (!node.hasPrimaryFocus) node.requestFocus();
    return true;
  }

  /// Where the keys go on tab [at]: «Submit», a question's field with
  /// the pointer on it, or its options.
  FocusNode _nodeOf(int at) {
    if (at >= _questions.length) return _sendKeys;
    return _at[at] == _questions[at].options.length ? _focus[at] : _listKeys;
  }

  @override
  void dispose() {
    _tellHidden(false);
    _sending?.removeListener(_sendChanged);
    if (widget.keys?._take == _take) widget.keys?._take = null;
    if (widget.keys?._decline == _decline) widget.keys?._decline = null;
    for (final own in _own) {
      own.dispose();
    }
    // Not a focus the owner moved: the card going keeps the one it had.
    for (final (index, focus) in _focus.indexed) {
      focus
        ..removeListener(_fieldListeners[index])
        ..dispose();
    }
    _listKeys
      ..removeListener(_keysMoved)
      ..dispose();
    _sendKeys
      ..removeListener(_keysMoved)
      ..dispose();
    super.dispose();
  }

  /// The question whose field has the keys, as the owner left them: none
  /// when they went elsewhere in the window.
  int? _keys;

  /// The fields' words and cursors as last seen.
  late final List<TextEditingValue> _values;

  /// A field's words or cursor changed. The cursor moved in the field with
  /// the keys is kept; the words typed are kept by `onChanged`, with the
  /// marks they clear.
  void _ownMoved(int index) {
    final value = _own[index].value;
    final before = _values[index];
    _values[index] = value;
    if (value.text != before.text || value.selection == before.selection) {
      return;
    }
    if (_focus[index].hasFocus) _keep();
  }

  /// The keys came to or left question [index]'s field: come, the pointer
  /// is on it, as a click on it puts it there.
  void _fieldKeys(int index) {
    if (!mounted) return;
    if (_focus[index].hasFocus) {
      _at[index] = _questions[index].options.length;
    }
    _keysMoved();
  }

  /// The keys moved. Not when Flutter parks them on its root: it does so
  /// while the window is not the key window and while the app is away
  /// (`View`, `FocusManager`), and gives them back on return. The window's
  /// quit is such a time, «курсор в карточку не вернулся» (the owner,
  /// 2026-12-02).
  void _keysMoved() {
    if (!mounted) return;
    // The pointer shows where the keys are: not while «Submit» has them.
    setState(() {});
    final at = _focus.indexWhere((node) => node.hasFocus);
    final keys = FocusManager.instance.primaryFocus;
    if (at < 0 && (keys == null || keys == FocusManager.instance.rootScope)) {
      return;
    }
    _keys = at < 0 ? null : at;
    _keep();
  }

  /// What is marked and typed, kept for the card shown again. Sent, it
  /// is not: the send has its own copy of the draft.
  void _keep() {
    if (_busy) return;
    widget.drafts?.keep(_draftFor, _draft);
  }

  /// What is marked and typed as it stands, and where the card stands.
  PickerDraft get _draft {
    final focus = _keys;
    final selection = focus == null ? null : _own[focus].selection;
    return PickerDraft(
      questions: _texts,
      picked: [
        for (final (index, marks) in _picked.indexed)
          {for (final at in marks) _questions[index].options[at].label},
      ],
      own: [for (final own in _own) own.text],
      focus: focus,
      selection: selection != null && selection.isValid
          ? (base: selection.baseOffset, extent: selection.extentOffset)
          : null,
      tab: _tab,
      at: List.of(_at),
      since: widget.picker.since,
    );
  }

  /// The answer to question [index] as it stands: of one choice, the
  /// owner's own words or the option marked; of several, the options marked
  /// in their order and his own words after them, joined as the picker
  /// joins them, «в вопросе, где несколько вариантов, все варианты
  /// стираются, когда я пишу свой вариант. так не должно быть» (the owner,
  /// 2026-12-10); nothing yet.
  String? _answer(int index) {
    final own = _own[index].text.trim();
    final question = _questions[index];
    if (own.isNotEmpty && !question.multiSelect) return own;
    final picked = [
      for (final (at, option) in question.options.indexed)
        if (_picked[index].contains(at)) option.label,
      if (own.isNotEmpty) own,
    ];
    return picked.isEmpty ? null : picked.join(', ');
  }

  /// The first question with no answer; the questions' count, «Submit»,
  /// when all have one.
  int _firstUnanswered() {
    for (var index = 0; index < _questions.length; index++) {
      if (_answer(index) == null) return index;
    }
    return _questions.length;
  }

  /// The answers as they stand, one a question, null for one with none.
  List<String?> get _answers => [
    for (var index = 0; index < _questions.length; index++) _answer(index),
  ];

  /// The answers leave the card at once. The book holds them for the
  /// page and the send keeps their draft until the helper replies.
  ///
  /// [option], from 1, is the one pressed where one press answers, and 0
  /// the owner's own words: the journal tells of it, never of the words.
  void _send(List<String?> answers, {int? option}) {
    if (_busy) return;
    if (widget.onFold != null && answers.every((answer) => answer == null)) {
      return _go(0);
    }
    act(
      Act(
        OwnerAction.questionAnswer,
        row: widget.picker.sessionId,
        option: option,
        count: _questions.length,
      ),
    );
    widget.keys?.onSent?.call();
    final row = widget.heldFor;
    if (row == null) {
      unawaited(_deliver(answers));
      return;
    }
    _keep();
    final picker = widget.picker;
    final drafts = widget.drafts;
    final draftFor = _draftFor;
    final onAnswer = widget.onAnswer;
    final onBackUnseen = widget.onBackUnseen;
    final send = _pickerSends[picker.id] = _PickerSend(_draft);
    setState(() {
      _hear(send);
      _undelivered = false;
    });
    heldSends.hold(
      row,
      HeldSend(
        kind: HeldKind.picker,
        picker: picker.id,
        questions: picker.questions,
        answers: answers,
        go: () {
          // Dropped as the answers go, as [_deliver] does.
          drafts?.drop(draftFor);
          unawaited(
            onAnswer(answers).then((taken) {
              _pickerSends.remove(picker.id);
              if (taken != true) heldSends.pickerFailed(row, picker.id);
              // Not reached: the question still waits, and the owner's
              // words wait with it, the card shown or not.
              if (taken == null) drafts?.keep(draftFor, send.draft);
              send
                ..taken = taken
                ..answered = true
                .._tell();
            }),
          );
        },
        back: () {
          _pickerSends.remove(picker.id);
          final heard = send._heard;
          send
            ..back = true
            .._tell();
          if (!heard) onBackUnseen?.call(answers);
        },
      ),
    );
  }

  /// The answers to the helper at once.
  Future<void> _deliver(List<String?> answers) async {
    setState(() {
      _sent = true;
      _undelivered = false;
    });
    // Dropped as the answers go, not when the helper's word comes back: a
    // word come late took the draft of the picker the session asked next
    // (codex's review of 2026-12-03, finding 5).
    widget.drafts?.drop(_draftFor);
    final taken = await widget.onAnswer(answers);
    if (!mounted) return;
    _answered(taken);
  }

  /// The helper's word on the answers sent.
  void _answered(bool? taken) {
    if (!mounted) return;
    if (taken == true) {
      _sent = true;
      return;
    }
    if (taken == false) {
      // The terminal was first: the card goes. Told while the card has the
      // keys still, for them to go on.
      widget.keys?.onRefused?.call(widget.picker.id);
      setState(() => _refused = true);
      return;
    }
    // Not sent: no helper, or the words refused. The card is back as it
    // was, its draft with it, and the window says what failed; gone, the
    // owner's words were lost while the picker still waited (codex's
    // review of 2026-12-03, finding 4).
    _bringBack();
  }

  /// The owner's Esc, from wherever the card has the keys: the question
  /// taken back from the session. Not while an input method composes in a
  /// field: Esc is its own then. The card stands quiet till the helper
  /// says. The draft is dropped as the Esc goes, and kept again if it
  /// comes back.
  bool _decline() {
    final fold = widget.onFold;
    final decline = widget.onDecline;
    if (decline == null && fold == null || _refused || _busy) return false;
    for (final (index, focus) in _focus.indexed) {
      if (focus.hasFocus && _own[index].value.composing.isValid) return false;
    }
    if (fold != null) {
      act(
        Act(
          OwnerAction.questionFold,
          by: ActBy.key,
          on: true,
          row: widget.picker.sessionId,
          count: _questions.length,
        ),
      );
      fold();
      return true;
    }
    act(
      Act(
        OwnerAction.questionDecline,
        by: ActBy.key,
        row: widget.picker.sessionId,
      ),
    );
    setState(() {
      _declining = true;
      _undelivered = false;
    });
    widget.drafts?.drop(_draftFor);
    unawaited(_declined(decline!()));
    return true;
  }

  /// The helper's word on the owner's Esc: taken, or the picker gone
  /// already, the card goes, the prompt hidden under it back with the keys;
  /// not delivered, the card is back with its draft and a red line.
  Future<void> _declined(Future<bool?> answer) async {
    final taken = await answer;
    if (!mounted) return;
    if (taken != null) {
      widget.keys?.onRefused?.call(widget.picker.id);
      setState(() => _refused = true);
      return;
    }
    setState(() {
      _declining = false;
      _undelivered = true;
    });
    _keep();
  }

  /// Option [option] of [question] picked, by Enter, Space or a click:
  /// of one choice marked and on to the next question, of several its mark
  /// turned; one question of one choice answered at once.
  void _press(int question, int option) {
    if (_busy) return;
    if (_atOnce) {
      // Mark the choice before sending so it comes back marked on Esc.
      setState(() {
        _at[question] = option;
        _picked[question]
          ..clear()
          ..add(option);
        _own[question].clear();
      });
      _send([_questions.single.options[option].label], option: option + 1);
      return;
    }
    act(
      Act(
        OwnerAction.questionOption,
        row: widget.picker.sessionId,
        count: question + 1,
        option: option + 1,
      ),
    );
    setState(() {
      _at[question] = option;
      final picked = _picked[question];
      if (_questions[question].multiSelect) {
        if (!picked.remove(option)) picked.add(option);
      } else {
        picked
          ..clear()
          ..add(option);
        // Of one choice, an option chosen in place of his own words.
        _own[question].clear();
      }
    });
    _keep();
    // Chosen, on to the next.
    if (_tabbed && !_questions[question].multiSelect) _go(question + 1);
  }

  /// A click on option [option] of [question]: the pointer there, the keys
  /// on the options, and the option picked as Enter picks it.
  void _click(int question, int option) {
    if (_busy) return;
    _at[question] = option;
    _listKeys.requestFocus();
    _press(question, option);
  }

  /// Enter in the field of question [index] with words in it: of several
  /// questions, the next tab; of one, its answer sent, or, of several
  /// choices, the keys on «Submit» under it.
  void _submitOwn(int index) {
    if (_own[index].text.trim().isEmpty) return;
    if (_tabbed || _questions[index].multiSelect) {
      act(
        Act(
          OwnerAction.questionOption,
          row: widget.picker.sessionId,
          count: index + 1,
          option: 0,
        ),
      );
    }
    if (_tabbed) {
      _go(index + 1);
      return;
    }
    if (_questions[index].multiSelect) {
      _toSend();
      return;
    }
    _send(_answers, option: 0);
  }

  /// Tab [at] shown, the keys going with it when the card had them, as in
  /// Claude Code's own picker: on its question's item the pointer is on,
  /// or on «Submit».
  void _go(int at) {
    if (at < 0 || at > _questions.length || !_tabbed) return;
    final keys =
        _sendKeys.hasFocus ||
        _listKeys.hasFocus ||
        _focus.any((node) => node.hasFocus);
    setState(() => _tab = at);
    _keep();
    if (!keys) return;
    // Its items are built in the frame to come.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _tab != at) return;
      _nodeOf(at).requestFocus();
      _show(_placeOf(at));
    });
  }

  /// The pointer of question [index] to item [to], the keys with it: the
  /// field's for the field, the options' else.
  void _point(int index, int to) {
    final down = to > _at[index];
    setState(() => _at[index] = to);
    _keep();
    (to == _questions[index].options.length ? _focus[index] : _listKeys)
        .requestFocus();
    _reveal(() => _rowOf(index, to), down: down);
  }

  /// The keys on «Submit» under the one question, in sight.
  void _toSend() {
    _sendKeys.requestFocus();
    _reveal(() => _sendKeys.context, down: true);
  }

  /// Command-Enter, wherever the keys are on the card: sent as «Submit»
  /// sends, a question unanswered or all of them. Not on one question
  /// answered at once, which has no «Submit»: nothing chosen there is
  /// nothing to send.
  bool _sendAll() {
    if (!_atOnce || _answer(0) != null) _send(_answers);
    return true;
  }

  static bool _down(KeyEvent event) =>
      event is KeyDownEvent || event is KeyRepeatEvent;

  static bool _isEnter(LogicalKeyboardKey key) =>
      key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter;

  /// A tab key: Tab and Shift-Tab go to the next and the previous tab.
  bool _tabKey(LogicalKeyboardKey key) {
    if (key != LogicalKeyboardKey.tab || !_tabbed) return false;
    _go(_tab + (HardwareKeyboard.instance.isShiftPressed ? -1 : 1));
    return true;
  }

  /// The keys on a question's options.
  KeyEventResult _listKey(FocusNode node, KeyEvent event) {
    // Not the keys of the field under it, come up from there.
    if (!node.hasPrimaryFocus ||
        !_down(event) ||
        _busy ||
        _tab >= _questions.length) {
      return KeyEventResult.ignored;
    }
    final index = _tabbed ? _tab : 0;
    final question = _questions[index];
    final count = question.options.length;
    final at = _at[index].clamp(0, count);
    final key = event.logicalKey;
    final keys = HardwareKeyboard.instance;
    if (_isEnter(key) && primaryHeld(keys)) return _handled(_sendAll());
    if (_tabKey(key)) return KeyEventResult.handled;
    if (key == LogicalKeyboardKey.arrowUp) {
      if (at > 0) _point(index, at - 1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      if (at < count) _point(index, at + 1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft) {
      _go(_tab - 1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      _go(_tab + 1);
      return KeyEventResult.handled;
    }
    if ((_isEnter(key) || key == LogicalKeyboardKey.space) && at < count) {
      _press(index, at);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  static KeyEventResult _handled(bool _) => KeyEventResult.handled;

  /// The keys in question [index]'s field, before the field's own: ←/→
  /// are the field's while it holds words, as an input method's keys are
  /// while it composes.
  KeyEventResult _fieldKey(int index, KeyEvent event) {
    if (!_down(event) || _busy) return KeyEventResult.ignored;
    final own = _own[index];
    if (own.value.composing.isValid) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final keys = HardwareKeyboard.instance;
    final empty = own.text.isEmpty;
    if (_isEnter(key) && primaryHeld(keys)) return _handled(_sendAll());
    if (_tabKey(key)) return KeyEventResult.handled;
    final count = _questions[index].options.length;
    if (key == LogicalKeyboardKey.arrowUp) {
      if (count > 0) _point(index, count - 1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      if (!_tabbed && _questions[index].multiSelect) _toSend();
      return KeyEventResult.handled;
    }
    if (empty && key == LogicalKeyboardKey.arrowLeft) {
      _go(_tab - 1);
      return KeyEventResult.handled;
    }
    if (empty && key == LogicalKeyboardKey.arrowRight) {
      _go(_tab + 1);
      return KeyEventResult.handled;
    }
    if (_isEnter(key)) {
      // Shift-Enter does nothing: the field is one line.
      if (!keys.isShiftPressed) _submitOwn(index);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  /// The keys on «Submit»: Enter, Command-Enter or Space sends, a
  /// question unanswered or all of them, as the terminal's «Submit» does
  /// (the owner, 2026-12-10), and the keys do not go to the first question
  /// unanswered: «при нажатии на Enter на последней вкладке, перекидывает
  /// на первую вкладку» (the owner, 2026-12-10).
  KeyEventResult _sendKey(FocusNode node, KeyEvent event) {
    if (!_down(event) || _busy) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (_isEnter(key) || key == LogicalKeyboardKey.space) {
      _send(_answers);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.tab && _tabbed) {
      if (HardwareKeyboard.instance.isShiftPressed) _go(_tab - 1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft) {
      _go(_questions.length - 1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      // Under the field of one question: back to it.
      if (!_tabbed) _point(0, _questions.single.options.length);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight ||
        key == LogicalKeyboardKey.arrowDown) {
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  /// Tells [PickerCard.hidden] after the frame: not while building.
  void _tellHidden(bool hidden) {
    final id = widget.picker.id;
    if ((_hiddenPicker.value == id) == hidden) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (hidden && mounted) {
        _hiddenPicker.value = id;
      } else if (!hidden && _hiddenPicker.value == id) {
        _hiddenPicker.value = null;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    _tellHidden(_hidden && !_refused);
    if (_refused || _hidden) return const SizedBox.shrink();
    final words = AppLocalizations.of(context)!;
    final brightness = Theme.of(context).brightness;
    final ink = _Ink.of(brightness, TrackerGrid.of(ConsoleFont.of(context)));
    final onSend = !_tabbed || _tab == _questions.length;
    final quiet = _busy ? 0.5 : 1.0;
    return Column(
      key: const ValueKey('picker-card'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Opacity(
          opacity: quiet,
          child: IgnorePointer(
            ignoring: _busy,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                PromptRule(grid: ink.grid, colour: ink.question),
                if (_tabbed) ...[
                  ConsoleTabs(
                    grid: ink.grid,
                    name: 'picker-tab',
                    fill: ink.question,
                    labels: [
                      for (final (index, question) in _questions.indexed)
                        question.header ?? words.pickerQuestionTab(index + 1),
                      '✔ ${words.pickerSendTab}',
                    ],
                    checks: [
                      for (var index = 0; index < _questions.length; index++)
                        _answer(index) != null,
                      null,
                    ],
                    keys: [
                      for (var index = 0; index < _questions.length; index++)
                        '$index',
                      'send',
                    ],
                    shown: _tab,
                    onTap: (to) {
                      act(
                        Act(
                          OwnerAction.conversationView,
                          what: ActOf.question,
                          option: to + 1,
                        ),
                      );
                      _go(to);
                    },
                  ),
                  SizedBox(height: ink.grid.cell.height),
                ],
                if (!_tabbed || _tab < _questions.length)
                  Focus(
                    focusNode: _listKeys,
                    onKeyEvent: _listKey,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      mainAxisSize: MainAxisSize.min,
                      children: _question(_tabbed ? _tab : 0, ink, words),
                    ),
                  )
                else
                  ..._together(ink, words),
                if (!_atOnce && onSend)
                  Padding(
                    padding: EdgeInsets.only(
                      left: ink.grid.across(PromptFrame.lead),
                    ),
                    child: Focus(
                      focusNode: _sendKeys,
                      onKeyEvent: _sendKey,
                      child: Row(
                        children: [
                          // The Conversation's own button: a word on the grid,
                          // lit under the pointer, as the owner asked on
                          // 2026-12-02, «кнопку "Ответить" надо сделать
                          // в консольном виде»; «Submit», as its tab, and lit
                          // with the keys on it (task 209).
                          TrackerActionWord(
                            key: const ValueKey('picker-answer'),
                            word: words.pickerSendTab,
                            lit: _sendKeys.hasFocus,
                            onPressed: () => _send(_answers),
                          ),
                          if (_sendKeys.hasFocus) ...[
                            SizedBox(width: ink.grid.across(PromptFrame.lead)),
                            Text('↩', style: ink.quiet, strutStyle: ink.strut),
                          ],
                        ],
                      ),
                    ),
                  ),
                // Esc that did not reach the helper, inside the rules as the
                // prompt's refusal is (the design of task 209, scene 12).
                if (_undelivered)
                  Padding(
                    padding: EdgeInsets.only(
                      left: ink.grid.across(PromptFrame.lead),
                    ),
                    child: Text(
                      words.pickerDeclineNotSent,
                      key: const ValueKey('picker-decline-not-sent'),
                      style: ink.refused,
                      strutStyle: ink.strut,
                    ),
                  ),
              ],
            ),
          ),
        ),
        Opacity(
          opacity: quiet,
          child: PromptRule(grid: ink.grid, colour: ink.question),
        ),
      ],
    );
  }

  List<Widget> _question(int index, _Ink ink, AppLocalizations words) {
    final question = _questions[index];
    final count = question.options.length;
    // The pointer where the keys are, or where they will come back to: not
    // while «Submit» has them.
    final pointing = !_sendKeys.hasFocus;
    final at = _at[index].clamp(0, count);
    // Of several, a check drawn in place of the character.
    String? mark(bool on) => question.multiSelect ? null : (on ? '●' : '○');
    final own = _own[index];
    return [
      // On its tab, of several.
      if (question.header case final header? when !_tabbed)
        Padding(
          padding: EdgeInsets.only(left: ink.grid.across(PromptFrame.lead)),
          child: Text(
            header,
            style: ink.quiet,
            strutStyle: ink.strut,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      Row(
        key: ValueKey('picker-question-$index'),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: ink.grid.across(PromptFrame.lead),
            child: Text(
              '?',
              style: ink.grid.sign(ink.asked),
              strutStyle: ink.strut,
            ),
          ),
          Expanded(
            child: Text(
              wholeCommands(question.question),
              style: ink.asked,
              strutStyle: ink.strut,
            ),
          ),
        ],
      ),
      for (final (option, item) in question.options.indexed)
        KeyedSubtree(
          key: _rows[index][option],
          child: PickerRow(
            key: ValueKey('picker-option-$index-$option'),
            grid: ink.grid,
            pointer: pointing && at == option,
            mark: mark(_picked[index].contains(option)),
            on: _picked[index].contains(option),
            label: item.label,
            description: item.description,
            onTap: () => _click(index, option),
          ),
        ),
      KeyedSubtree(
        key: _rows[index][count],
        child: PickerRow(
          key: ValueKey('picker-own-row-$index'),
          grid: ink.grid,
          pointer: pointing && at == count,
          mark: mark(own.text.trim().isNotEmpty),
          on: own.text.trim().isNotEmpty,
          field: FieldChoice(
            controller: own,
            child: _ownField(index, ink, words, lit: pointing && at == count),
          ),
        ),
      ),
    ];
  }

  /// The field of question [index]'s own answer; [lit], its words lit as
  /// an item under the pointer, and the cell of the cursor after them, its
  /// hint while it is empty.
  Widget _ownField(
    int index,
    _Ink ink,
    AppLocalizations words, {
    required bool lit,
  }) {
    final own = _own[index];
    final ground = lit ? Color.alphaBlend(ink.lit, ink.ground) : ink.ground;
    final field = ConsoleCaret(
      focusNode: _focus[index],
      ground: ground,
      hint: words.pickerOwnAnswer,
      hintStyle: ink.quiet,
      field: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onKeyEvent: (_, event) => _fieldKey(index, event),
        child: TextField(
          key: ValueKey('picker-own-$index'),
          controller: own,
          focusNode: _focus[index],
          style: ink.type,
          strutStyle: ink.strut,
          maxLines: 1,
          // No more than the helper takes: past it the answer was refused.
          inputFormatters: [
            LengthLimitingTextInputFormatter(PickerQuestion.longestAnswer),
          ],
          // A field given the keys back keeps the cursor where it was: on
          // the desktop a one-line field selects all on focus, «текст
          // сохранился, но почему-то оказался выделенным» (the owner,
          // 2026-12-02).
          selectAllOnFocus: false,
          showCursor: false,
          // Not drawn: the room past the last letter for the block.
          cursorWidth: ink.grid.cell.width,
          onChanged: (_) {
            setState(() {
              // Of one choice, his own words in place of the option; of
              // several, beside the options marked.
              if (own.text.trim().isNotEmpty &&
                  !_questions[index].multiSelect) {
                _picked[index].clear();
              }
            });
            _keep();
          },
          // Of several, Enter keeps the keys for the next question
          // ([_go]): the field would let them go before [_submitOwn].
          onEditingComplete: own.clearComposing,
          onSubmitted: (_) => _submitOwn(index),
          decoration: InputDecoration.collapsed(
            hintText: words.pickerOwnAnswer,
            hintStyle: ink.quiet,
          ),
        ),
      ),
    );
    // One shape lit or not: another would build the field anew, and its
    // keys would go.
    return LayoutBuilder(
      builder: (context, box) {
        if (!lit) {
          return Align(
            alignment: Alignment.centerLeft,
            child: SizedBox(
              width: box.maxWidth,
              child: ColoredBox(color: const Color(0x00000000), child: field),
            ),
          );
        }
        final empty = own.text.isEmpty;
        final shown = TextPainter(
          text: TextSpan(
            text: empty ? words.pickerOwnAnswer : own.text,
            style: empty ? ink.quiet : ink.type,
          ),
          textDirection: TextDirection.ltr,
          maxLines: 1,
        )..layout();
        final width = (shown.width + (empty ? 0 : ink.grid.cell.width)).clamp(
          0.0,
          box.maxWidth,
        );
        shown.dispose();
        return Align(
          alignment: Alignment.centerLeft,
          child: SizedBox(
            width: width,
            child: ColoredBox(color: ink.lit, child: field),
          ),
        );
      },
    );
  }

  /// «Submit»: each question with its answer as it stands, a line each,
  /// «question: answer», or that it has none yet; a blank line under them.
  List<Widget> _together(_Ink ink, AppLocalizations words) => [
    for (final (index, question) in _questions.indexed)
      Padding(
        key: ValueKey('picker-together-$index'),
        padding: EdgeInsets.only(left: ink.grid.across(PromptFrame.lead)),
        child: Text.rich(
          TextSpan(
            children: switch (_answer(index)) {
              final answer? => [
                TextSpan(
                  text: wholeCommands(
                    '${question.header ?? question.question}: ',
                  ),
                  style: ink.type.copyWith(color: ink.question),
                ),
                TextSpan(
                  // After the question's space, as if one string: an answer
                  // starting with a command breaks before it.
                  text: wholeCommands(' $answer').substring(1),
                  style: ink.type.copyWith(color: ink.prompt),
                ),
              ],
              null => [
                TextSpan(
                  text: wholeCommands(
                    '${question.header ?? question.question}: '
                    '${words.pickerNoAnswer}',
                  ),
                  style: ink.quiet,
                ),
              ],
            },
          ),
          strutStyle: ink.strut,
        ),
      ),
    SizedBox(height: ink.grid.cell.height),
  ];
}

/// The colours and the type of a picker's card, on the console's grid.
final class _Ink {
  _Ink._(this.grid, this.brightness);

  factory _Ink.of(Brightness brightness, TrackerGrid grid) =>
      _Ink._(grid, brightness);

  final TrackerGrid grid;
  final Brightness brightness;

  late final _console = consoleTheme(brightness);
  StrutStyle get strut => grid.strut;
  Color get ground => _console.background;
  late final type = grid.text.copyWith(color: _console.foreground);
  late final quiet = grid.text.copyWith(
    color: timeColour(brightness, _console.foreground),
  );

  /// The picker's questions' teal, as the page's ([questionPaint]).
  late final question = drawerLineColours(brightness, questionPaint).line;

  /// The owner's prompts' orange, as the page's ([historyPaint]).
  late final prompt = drawerLineColours(brightness, historyPaint).line;

  /// A question, in its teal, as Claude Code asks it; of the console's
  /// plain weight, «жирный вопрос не понравился» (the owner, 2026-12-10).
  late final asked = grid.text.copyWith(color: question);

  late final lit = trackerLitGround(brightness);

  /// A word that did not reach the helper, in the console's red, as the
  /// prompt's refusal ([ConversationPrompt]).
  late final refused = type.copyWith(color: _console.red);
}

/// An item of a picker's question on the console's grid: `❯` in the first
/// two cells while the [pointer] is on it, its [mark] in the next two, a
/// [PickerCheck] that is [on] or not where it has none, and its [label] with its [description] quieter under it, or the [field] of
/// the owner's own words. Under the pointer the label is lit, as «Submit»
/// is with the keys ([trackerLitGround]); its words keep their colour. A
/// press on it does what Enter does ([onTap]).
final class PickerRow extends StatelessWidget {
  const PickerRow({
    super.key,
    required this.grid,
    required this.pointer,
    required this.mark,
    this.on = false,
    this.label,
    this.description,
    this.field,
    this.onTap,
  });

  final TrackerGrid grid;
  final bool pointer;
  final String? mark;
  final bool on;
  final String? label;
  final String? description;
  final Widget? field;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final console = consoleTheme(brightness);
    final type = grid.text.copyWith(color: console.foreground);
    final quiet = grid.text.copyWith(
      color: timeColour(brightness, console.foreground),
    );
    final teal = drawerLineColours(brightness, questionPaint).line;
    final lead = grid.across(PromptFrame.lead);
    final row = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: lead,
          child: Text(
            pointer ? '❯' : '',
            key: pointer ? const ValueKey('picker-pointer') : null,
            style: grid.sign(type.copyWith(color: teal)),
            strutStyle: grid.strut,
            maxLines: 1,
            softWrap: false,
          ),
        ),
        if (mark case final mark?)
          SizedBox(
            width: lead,
            child: Text(
              mark,
              style: grid.sign(type),
              strutStyle: grid.strut,
              maxLines: 1,
              softWrap: false,
            ),
          )
        else
          PickerCheck(
            grid: grid,
            on: on,
            fill: teal,
            tick: console.background,
            edge: quiet.color!,
          ),
        Expanded(
          child:
              field ??
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  ColoredBox(
                    color: pointer
                        ? trackerLitGround(brightness)
                        : const Color(0x00000000),
                    child: Text(
                      wholeCommands(label ?? ''),
                      style: type,
                      strutStyle: grid.strut,
                    ),
                  ),
                  if (description case final description?)
                    Text(
                      wholeCommands(description),
                      style: quiet,
                      strutStyle: grid.strut,
                    ),
                ],
              ),
        ),
      ],
    );
    if (field != null || onTap == null) return row;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: row,
      ),
    );
  }
}
