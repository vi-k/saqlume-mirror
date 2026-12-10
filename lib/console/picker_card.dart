import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/model/pending_picker.dart';
import '../l10n/app_localizations.dart';
import '../markdown/md_glyphs.dart' show timeColour;
import '../tracker/tracker_feed.dart' show TrackerActionWord, trackerLitGround;
import '../tracker/tracker_grid.dart';
import 'console_caret.dart';
import 'console_font.dart';
import 'console_palette.dart';
import 'drawer_colour.dart';
import 'drawer_line.dart';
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
/// ☐☑ for several, a description quieter under each, and last the field
/// for an answer of the owner's own words, an item too, marked while it
/// holds words. `❯` stands before the item the keys are on, the item lit
/// as «Submit» is with the keys.
///
/// The keys go as in Claude Code's picker: ↑/↓ over the items, no further
/// than the ends; ←/→ and Tab over the tabs, in the field only while it is
/// empty, its words taking them else; Enter or Space picks the item — of
/// one choice it marks it and goes on to the next question, of several it
/// turns the mark; Command-Enter sends with every question answered. One
/// question of one choice is answered by Enter or a click at once.
///
/// Several questions stand on tabs ([PickerTabs]): «сейчас у нас
/// показываются все вопросы сразу, а в claude они идут вкладками» (the
/// owner's task 74, 2026-12-03). A tab a question, its header or its
/// number marked ☐ or ☒ as it has an answer, and the last «Submit», where
/// each question stands with its answer on a line, «question: answer»,
/// over the button «Submit». The button takes the keys as its tab opens,
/// lit; quieter while a question has no answer, when Enter on it goes to
/// the first such. One question of several choices has its button under
/// the field. Sent, the card stands quiet until the picker leaves the
/// session's row; refused — the terminal answered first — it goes at once,
/// and the conversation's line says what was answered.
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
    this.drafts,
    this.keys,
  });

  final PendingPicker picker;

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

  /// Where the card keeps what the owner marked and typed; none, it is
  /// lost with the card.
  final PickerDrafts? drafts;

  /// Sends the answers, one a question in its order; whether the picker
  /// took them, and null when they did not reach it.
  final Future<bool?> Function(List<String> answers) onAnswer;

  @override
  State<PickerCard> createState() => _PickerCardState();
}

/// Gives the keys to the card shown ([PickerCard.keys]): History's own
/// prompt stands hidden under it, and the keys it would have go there.
final class PickerKeys {
  PickerKeys({this.onRefused});

  bool Function()? _take;

  /// Told the id of the picker whose card is gone, its answers refused:
  /// the prompt hidden under it comes back, the card's keys with it.
  final void Function(String picker)? onRefused;

  /// The keys to the card's tab shown; false with no card to take them.
  bool take() => _take?.call() ?? false;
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

  /// The answers sent, standing quiet; nothing before.
  List<String>? _sent;

  /// Whether the picker did not take them: the card is gone.
  var _refused = false;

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

  /// The texts of the picker's questions, which its draft is kept with.
  List<String> get _texts => [
    for (final question in _questions) question.question,
  ];

  @override
  void initState() {
    super.initState();
    widget.keys?._take = _take;
    for (final (index, focus) in _focus.indexed) {
      focus.addListener(_fieldListeners[index]);
    }
    final draft = widget.drafts?.of(widget.picker.sessionId, _texts);
    if (draft != null) _restore(draft);
    _tab = draft?.tab ?? _keys ?? _firstUnanswered();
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
          if (mounted) _focus[focus].requestFocus();
        });
      });
    }
  }

  @override
  void didUpdateWidget(PickerCard old) {
    super.didUpdateWidget(old);
    if (identical(old.keys, widget.keys)) return;
    if (old.keys?._take == _take) old.keys?._take = null;
    widget.keys?._take = _take;
  }

  /// The keys to the tab shown: the item its pointer is on, or «Submit».
  /// Not on a card sent and standing quiet, nor on one gone.
  bool _take() {
    if (_refused || _sent != null) return false;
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
    if (widget.keys?._take == _take) widget.keys?._take = null;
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
  /// is not: the card stands quiet till the picker goes.
  void _keep() {
    if (_sent != null) return;
    widget.drafts?.keep(widget.picker.sessionId, _draft);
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
    );
  }

  /// The answer to question [index] as it stands: the owner's own words,
  /// or the options marked in their order joined as the picker joins
  /// them; nothing yet.
  String? _answer(int index) {
    final own = _own[index].text.trim();
    if (own.isNotEmpty) return own;
    final options = _questions[index].options;
    final picked = [
      for (final (at, option) in options.indexed)
        if (_picked[index].contains(at)) option.label,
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

  List<String>? get _answers {
    final answers = <String>[];
    for (var index = 0; index < _questions.length; index++) {
      final answer = _answer(index);
      if (answer == null) return null;
      answers.add(answer);
    }
    return answers;
  }

  Future<void> _send(List<String> answers) async {
    if (_sent != null) return;
    setState(() => _sent = answers);
    // Dropped as the answers go, not when the helper's word comes back: a
    // word come late took the draft of the picker the session asked next
    // (codex's review of 2026-12-03, finding 5).
    widget.drafts?.drop(widget.picker.sessionId);
    final taken = await widget.onAnswer(answers);
    if (!mounted || taken == true) return;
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
    setState(() => _sent = null);
    _keep();
  }

  /// Option [option] of [question] picked, by Enter, Space or a click:
  /// of one choice marked and on to the next question, of several its mark
  /// turned; one question of one choice answered at once.
  void _press(int question, int option) {
    if (_sent != null) return;
    if (_atOnce) {
      _send([_questions.single.options[option].label]);
      return;
    }
    setState(() {
      _at[question] = option;
      final picked = _picked[question];
      if (_questions[question].multiSelect) {
        if (!picked.remove(option)) picked.add(option);
      } else {
        picked
          ..clear()
          ..add(option);
      }
      _own[question].clear();
    });
    _keep();
    // Chosen, on to the next.
    if (_tabbed && !_questions[question].multiSelect) _go(question + 1);
  }

  /// A click on option [option] of [question]: the pointer there, the keys
  /// on the options, and the option picked as Enter picks it.
  void _click(int question, int option) {
    if (_sent != null) return;
    _at[question] = option;
    _listKeys.requestFocus();
    _press(question, option);
  }

  /// Enter in the field of question [index] with words in it: of several
  /// questions, the next tab; of one, its answer sent, or, of several
  /// choices, the keys on «Submit» under it.
  void _submitOwn(int index) {
    if (_own[index].text.trim().isEmpty) return;
    if (_tabbed) {
      _go(index + 1);
      return;
    }
    if (_questions[index].multiSelect) {
      _sendKeys.requestFocus();
      return;
    }
    final answers = _answers;
    if (answers != null) _send(answers);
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
    });
  }

  /// The pointer of question [index] to item [to], the keys with it: the
  /// field's for the field, the options' else.
  void _point(int index, int to) {
    setState(() => _at[index] = to);
    _keep();
    (to == _questions[index].options.length ? _focus[index] : _listKeys)
        .requestFocus();
  }

  /// Command-Enter, wherever the keys are on the card: sent with every
  /// question answered.
  bool _sendAll() {
    if (_answers case final answers?) _send(answers);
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
        _sent != null ||
        _tab >= _questions.length) {
      return KeyEventResult.ignored;
    }
    final index = _tabbed ? _tab : 0;
    final question = _questions[index];
    final count = question.options.length;
    final at = _at[index].clamp(0, count);
    final key = event.logicalKey;
    final keys = HardwareKeyboard.instance;
    if (_isEnter(key) && keys.isMetaPressed) return _handled(_sendAll());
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
    if (!_down(event) || _sent != null) return KeyEventResult.ignored;
    final own = _own[index];
    if (own.value.composing.isValid) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final keys = HardwareKeyboard.instance;
    final empty = own.text.isEmpty;
    if (_isEnter(key) && keys.isMetaPressed) return _handled(_sendAll());
    if (_tabKey(key)) return KeyEventResult.handled;
    final count = _questions[index].options.length;
    if (key == LogicalKeyboardKey.arrowUp) {
      if (count > 0) _point(index, count - 1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      if (!_tabbed && _questions[index].multiSelect) _sendKeys.requestFocus();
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

  /// The keys on «Submit»: Enter or Space sends, every question answered,
  /// or goes to the first with no answer.
  KeyEventResult _sendKey(FocusNode node, KeyEvent event) {
    if (!_down(event) || _sent != null) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (_isEnter(key) || key == LogicalKeyboardKey.space) {
      if (_answers case final answers?) {
        _send(answers);
      } else if (_tabbed) {
        _go(_firstUnanswered());
      } else {
        _point(0, _at[0]);
      }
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

  @override
  Widget build(BuildContext context) {
    if (_refused) return const SizedBox.shrink();
    final words = AppLocalizations.of(context)!;
    final brightness = Theme.of(context).brightness;
    final ink = _Ink.of(brightness, TrackerGrid.of(ConsoleFont.of(context)));
    final answers = _answers;
    final onSend = !_tabbed || _tab == _questions.length;
    return Opacity(
      opacity: _sent == null ? 1 : 0.5,
      child: IgnorePointer(
        ignoring: _sent != null,
        child: Column(
          key: const ValueKey('picker-card'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            PromptRule(grid: ink.grid, colour: ink.question),
            if (_tabbed) ...[
              PickerTabs(
                grid: ink.grid,
                labels: [
                  for (final (index, question) in _questions.indexed)
                    '${_answer(index) == null ? '☐' : '☒'} '
                        '${question.header ?? words.pickerQuestionTab(index + 1)}',
                  '✔ ${words.pickerSendTab}',
                ],
                keys: [
                  for (var index = 0; index < _questions.length; index++)
                    '$index',
                  'send',
                ],
                shown: _tab,
                onTap: _go,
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
                        enabled: answers != null,
                        onPressed: answers == null
                            ? null
                            : () => _send(answers),
                      ),
                      if (_sendKeys.hasFocus && answers != null) ...[
                        SizedBox(width: ink.grid.across(PromptFrame.lead)),
                        Text('↩', style: ink.quiet, strutStyle: ink.strut),
                      ],
                    ],
                  ),
                ),
              ),
            PromptRule(grid: ink.grid, colour: ink.question),
          ],
        ),
      ),
    );
  }

  List<Widget> _question(int index, _Ink ink, AppLocalizations words) {
    final question = _questions[index];
    final count = question.options.length;
    // The pointer where the keys are, or where they will come back to: not
    // while «Submit» has them.
    final pointing = !_sendKeys.hasFocus && _sent == null;
    final at = _at[index].clamp(0, count);
    String mark(bool on) =>
        question.multiSelect ? (on ? '☑' : '☐') : (on ? '●' : '○');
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
              question.question,
              style: ink.asked,
              strutStyle: ink.strut,
            ),
          ),
        ],
      ),
      for (final (option, item) in question.options.indexed)
        PickerRow(
          key: ValueKey('picker-option-$index-$option'),
          grid: ink.grid,
          pointer: pointing && at == option,
          mark: mark(
            _picked[index].contains(option) ||
                _sent != null && _sent![index] == item.label,
          ),
          label: item.label,
          description: item.description,
          onTap: () => _click(index, option),
        ),
      PickerRow(
        key: ValueKey('picker-own-row-$index'),
        grid: ink.grid,
        pointer: pointing && at == count,
        mark: mark(own.text.trim().isNotEmpty),
        field: _ownField(index, ink, words, lit: pointing && at == count),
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
              if (own.text.trim().isNotEmpty) _picked[index].clear();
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
                  text: '${question.header ?? question.question}: ',
                  style: ink.type.copyWith(color: ink.question),
                ),
                TextSpan(
                  text: answer,
                  style: ink.type.copyWith(color: ink.prompt),
                ),
              ],
              null => [
                TextSpan(
                  text:
                      '${question.header ?? question.question}: '
                      '${words.pickerNoAnswer}',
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

  /// A question, in its teal and bold, as Claude Code asks it.
  late final asked = grid.bold.copyWith(color: question);

  late final lit = trackerLitGround(brightness);
}

/// An item of a picker's question on the console's grid: `❯` in the first
/// two cells while the [pointer] is on it, its [mark] in the next two, and
/// its [label] with its [description] quieter under it, or the [field] of
/// the owner's own words. Under the pointer the label is lit, as «Submit»
/// is with the keys ([trackerLitGround]); its words keep their colour. A
/// press on it does what Enter does ([onTap]).
final class PickerRow extends StatelessWidget {
  const PickerRow({
    super.key,
    required this.grid,
    required this.pointer,
    required this.mark,
    this.label,
    this.description,
    this.field,
    this.onTap,
  });

  final TrackerGrid grid;
  final bool pointer;
  final String mark;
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
        SizedBox(
          width: lead,
          child: Text(
            mark,
            style: grid.sign(type),
            strutStyle: grid.strut,
            maxLines: 1,
            softWrap: false,
          ),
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
                      label ?? '',
                      style: type,
                      strutStyle: grid.strut,
                    ),
                  ),
                  if (description case final description?)
                    Text(description, style: quiet, strutStyle: grid.strut),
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

/// The tabs of a picker's questions and «Submit» on the console's grid,
/// as Claude Code's: the one [shown] filled with the questions' teal, its
/// word bold in the page's ground; the others quiet. «Вкладки — Т-А» (the
/// owner's task 209, 2026-12-10). A press opens one ([onTap]).
final class PickerTabs extends StatelessWidget {
  const PickerTabs({
    super.key,
    required this.grid,
    required this.labels,
    required this.keys,
    required this.shown,
    required this.onTap,
  });

  final TrackerGrid grid;
  final List<String> labels;

  /// The tabs' keys, `picker-tab-<key>`.
  final List<String> keys;
  final int shown;
  final ValueChanged<int> onTap;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final console = consoleTheme(brightness);
    final teal = drawerLineColours(brightness, questionPaint).line;
    final quiet = grid.text.copyWith(
      color: timeColour(brightness, console.foreground),
    );
    final open = grid.bold.copyWith(color: console.background);
    return Padding(
      // Each tab a cell wider either side: its words in the column of the
      // question's.
      padding: EdgeInsets.only(
        left: grid.across(PromptFrame.lead) - grid.cell.width,
      ),
      child: Wrap(
        children: [
          for (final (at, label) in labels.indexed)
            MouseRegion(
              cursor: SystemMouseCursors.click,
              child: GestureDetector(
                key: ValueKey('picker-tab-${keys[at]}'),
                behavior: HitTestBehavior.opaque,
                onTap: () => onTap(at),
                child: ColoredBox(
                  color: at == shown ? teal : const Color(0x00000000),
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: grid.cell.width),
                    child: Text(
                      label,
                      style: at == shown ? open : quiet,
                      strutStyle: grid.strut,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
