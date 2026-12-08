import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/model/pending_picker.dart';
import '../l10n/app_localizations.dart';
import '../tracker/tracker_feed.dart' show TrackerActionWord;
import 'console_caret.dart';
import 'console_font.dart';
import 'console_palette.dart';
import 'picker_drafts.dart';

/// The picker a Claude Code session waits on, at the foot of its
/// conversation, answered from there: the owner's word of 2026-12-02,
/// «можем мы ловить вопросы пикера с вариантами ответов и показывать сами
/// в Беседе?», then «заведи задачу: показ и ответ пикера в беседе». See
/// `docs/records/2026-12-02-picker-in-conversation-design.md`.
///
/// Each question under its header, its options a line each with their
/// description quieter under them, and a field for an answer of the
/// owner's own, as the picker's «Type something». One question of one
/// option is answered by a click on it, as Enter answers it in the picker;
/// otherwise the clicks mark and «Ответить» sends once every
/// question has its answer.
///
/// Several questions stand on tabs, as in Claude Code's picker: «сейчас
/// у нас показываются все вопросы сразу, а в claude они идут вкладками»
/// (the owner's task 74, 2026-12-03). A tab a question, its header or its
/// number marked ☐ or ☒ as it has an answer, and the last «Отправить»,
/// where the answers stand together over «Ответить». One question is shown;
/// an option chosen of one, or the owner's own words entered, goes on to
/// the next tab. Shown again, the card opens at the question whose field
/// had the keys, else at the first with no answer, at «Отправить» with all
/// answered: the draft keeps no tab. Sent, the card stands quiet until the picker
/// leaves the session's row; refused — the terminal answered first — it
/// goes at once, and the conversation's line says what was answered.
///
/// What is marked and typed is kept in [drafts] as it changes, and is back
/// on the card shown again — after the window's restart, or another
/// session's page — with the keys in the field that had them, the cursor
/// where it stood: «после рестарта текст сохранился, но курсора на месте
/// не было» (the owner, 2026-12-02). The field has the console's cursor ([ConsoleCaret]).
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

  /// The keys on «Отправить», where Enter answers.
  final _sendKeys = FocusNode(debugLabel: 'picker-send');

  /// The answers sent, standing quiet; nothing before.
  List<String>? _sent;

  /// Whether the picker did not take them: the card is gone.
  var _refused = false;

  List<PickerQuestion> get _questions => widget.picker.questions;

  /// Whether a click on an option answers at once.
  bool get _atOnce => _questions.length == 1 && !_questions.single.multiSelect;

  /// Whether the questions stand on tabs: more than one.
  bool get _tabbed => _questions.length > 1;

  /// The tab shown: a question's index, or the questions' count for
  /// «Отправить».
  var _tab = 0;

  /// The texts of the picker's questions, which its draft is kept with.
  List<String> get _texts => [
    for (final question in _questions) question.question,
  ];

  @override
  void initState() {
    super.initState();
    widget.keys?._take = _take;
    for (final focus in _focus) {
      focus.addListener(_focusMoved);
    }
    final draft = widget.drafts?.of(widget.picker.sessionId, _texts);
    if (draft != null) _restore(draft);
    _tab = _keys ?? _firstUnanswered();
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
    }
    if (draft.focus case final focus?) {
      _keys = focus;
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

  /// The keys to the tab shown: its question's field, or «Отправить». Not
  /// on a card sent and standing quiet, nor on one gone.
  bool _take() {
    if (_refused || _sent != null) return false;
    final node = _tab < _questions.length ? _focus[_tab] : _sendKeys;
    if (node.context == null) return false;
    if (!node.hasPrimaryFocus) node.requestFocus();
    return true;
  }

  @override
  void dispose() {
    if (widget.keys?._take == _take) widget.keys?._take = null;
    for (final own in _own) {
      own.dispose();
    }
    for (final focus in _focus) {
      // Not a focus the owner moved: the card going keeps the one it had.
      focus
        ..removeListener(_focusMoved)
        ..dispose();
    }
    _sendKeys.dispose();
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

  /// The keys moved. Not when Flutter parks them on its root: it does so
  /// while the window is not the key window and while the app is away
  /// (`View`, `FocusManager`), and gives them back on return. The window's
  /// quit is such a time, «курсор в карточку не вернулся» (the owner,
  /// 2026-12-02).
  void _focusMoved() {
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

  /// What is marked and typed as it stands.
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

  /// The first question with no answer; the questions' count, «Отправить»,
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

  void _press(int question, int option) {
    if (_sent != null) return;
    if (_atOnce) {
      _send([_questions.single.options[option].label]);
      return;
    }
    setState(() {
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

  /// Enter in the field of question [index]: of one, its answer sent; of
  /// several, the next tab with words written.
  void _submitOwn(int index) {
    if (_tabbed) {
      if (_own[index].text.trim().isNotEmpty) _go(index + 1);
      return;
    }
    final answers = _answers;
    if (answers != null) _send(answers);
  }

  /// Tab [at] shown, the keys going with it when the card had them, as in
  /// Claude Code's own picker: in its question's field, or on «Отправить».
  void _go(int at) {
    final keys = _sendKeys.hasFocus || _focus.any((node) => node.hasFocus);
    setState(() => _tab = at);
    if (!keys) return;
    // Its field is built in the frame to come.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _tab != at) return;
      (at < _questions.length ? _focus[at] : _sendKeys).requestFocus();
    });
  }

  /// Enter on «Отправить»: the answers sent, or, one missing, the first
  /// question with none.
  KeyEventResult _sendKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent ||
        (event.logicalKey != LogicalKeyboardKey.enter &&
            event.logicalKey != LogicalKeyboardKey.numpadEnter)) {
      return KeyEventResult.ignored;
    }
    if (_answers case final answers?) {
      _send(answers);
    } else {
      _go(_firstUnanswered());
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    if (_refused) return const SizedBox.shrink();
    final words = AppLocalizations.of(context)!;
    final brightness = Theme.of(context).brightness;
    final console = consoleTheme(brightness);
    // Each letter in its cell, as the page's: the theme's 0.25 off.
    final type = ConsoleFont.of(context)
        .toTextStyle(color: console.foreground)
        .copyWith(letterSpacing: 0);
    final quiet = type.copyWith(
      color: console.foreground.withValues(alpha: 0.6),
    );
    final ground = promptGround(brightness);
    final answers = _answers;
    return Opacity(
      opacity: _sent == null ? 1 : 0.5,
      child: IgnorePointer(
        ignoring: _sent != null,
        child: DecoratedBox(
          key: const ValueKey('picker-card'),
          decoration: BoxDecoration(
            color: ground,
            border: Border(
              top: BorderSide(color: console.foreground.withValues(alpha: 0.2)),
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (!_tabbed)
                  ..._question(0, _questions.single, type, quiet, ground, words)
                else ...[
                  _tabs(type, quiet, words),
                  const SizedBox(height: 8),
                  if (_tab < _questions.length)
                    ..._question(
                      _tab,
                      _questions[_tab],
                      type,
                      quiet,
                      ground,
                      words,
                    )
                  else
                    Focus(
                      focusNode: _sendKeys,
                      onKeyEvent: _sendKey,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        mainAxisSize: MainAxisSize.min,
                        children: _together(type, quiet, words),
                      ),
                    ),
                ],
                if (!_atOnce && (!_tabbed || _tab == _questions.length))
                  Align(
                    alignment: Alignment.centerRight,
                    // The Conversation's own button: a word on the grid, lit
                    // under the pointer, as the owner asked on 2026-12-02,
                    // «кнопку "Ответить" надо сделать в консольном виде».
                    child: TrackerActionWord(
                      key: const ValueKey('picker-answer'),
                      word: words.pickerAnswer,
                      onPressed: answers == null ? null : () => _send(answers),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _question(
    int index,
    PickerQuestion question,
    TextStyle type,
    TextStyle quiet,
    Color ground,
    AppLocalizations words,
  ) => [
    // On its tab, of several.
    if (question.header case final header? when !_tabbed)
      Text(header, style: quiet, maxLines: 1, overflow: TextOverflow.ellipsis),
    Text(question.question, style: type.copyWith(fontWeight: FontWeight.bold)),
    const SizedBox(height: 4),
    for (final (at, option) in question.options.indexed)
      _option(index, at, option, question, type, quiet),
    Padding(
      padding: const EdgeInsets.only(left: 24, top: 2),
      child: ConsoleCaret(
        focusNode: _focus[index],
        ground: ground,
        hint: words.pickerOwnAnswer,
        hintStyle: quiet,
        field: TextField(
          key: ValueKey('picker-own-$index'),
          controller: _own[index],
          focusNode: _focus[index],
          style: type,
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
          cursorWidth: _cell(type),
          onChanged: (_) {
            setState(() {
              if (_own[index].text.trim().isNotEmpty) _picked[index].clear();
            });
            _keep();
          },
          // Of several, Enter keeps the keys for the next question
          // ([_go]): the field would let them go before [_submitOwn].
          onEditingComplete: _tabbed ? _own[index].clearComposing : null,
          onSubmitted: (_) => _submitOwn(index),
          decoration: InputDecoration.collapsed(
            hintText: words.pickerOwnAnswer,
            hintStyle: quiet,
          ),
        ),
      ),
    ),
  ];

  /// The tabs of several questions and «Отправить» after them, the one
  /// shown on a quiet ground, its word bold; in rows as room allows.
  Widget _tabs(TextStyle type, TextStyle quiet, AppLocalizations words) {
    final shownGround = (type.color ?? const Color(0xFF808080)).withValues(
      alpha: 0.12,
    );
    Widget tab(Object key, String label, int at) {
      final shown = _tab == at;
      return MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          key: ValueKey('picker-tab-$key'),
          behavior: HitTestBehavior.opaque,
          onTap: () => _go(at),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
            decoration: BoxDecoration(
              color: shown ? shownGround : null,
              borderRadius: BorderRadius.circular(3),
            ),
            child: Text(
              label,
              style: shown ? type.copyWith(fontWeight: FontWeight.bold) : quiet,
            ),
          ),
        ),
      );
    }

    return Wrap(
      spacing: 4,
      runSpacing: 4,
      children: [
        for (final (index, question) in _questions.indexed)
          tab(
            index,
            '${_answer(index) == null ? '☐' : '☒'} '
            '${question.header ?? words.pickerQuestionTab(index + 1)}',
            index,
          ),
        tab('send', words.pickerSendTab, _questions.length),
      ],
    );
  }

  /// «Отправить»: each question with its answer as it stands under it, or
  /// that it has none yet.
  List<Widget> _together(
    TextStyle type,
    TextStyle quiet,
    AppLocalizations words,
  ) => [
    for (final (index, question) in _questions.indexed) ...[
      if (index > 0) const SizedBox(height: 4),
      Text(question.question, style: quiet),
      Padding(
        padding: const EdgeInsets.only(left: 24),
        child: switch (_answer(index)) {
          final answer? => Text(answer, style: type),
          null => Text(words.pickerNoAnswer, style: quiet),
        },
      ),
    ],
    const SizedBox(height: 4),
  ];

  /// A cell of the console's grid in [type]: the width of a space.
  static double _cell(TextStyle type) {
    final probe = TextPainter(
      text: TextSpan(text: ' ', style: type),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();
    final width = probe.width;
    probe.dispose();
    return width;
  }

  Widget _option(
    int question,
    int at,
    PickerOption option,
    PickerQuestion of,
    TextStyle type,
    TextStyle quiet,
  ) {
    final picked =
        _picked[question].contains(at) ||
        _sent != null && _sent![question] == option.label;
    final mark = _atOnce
        ? '›'
        : of.multiSelect
        ? (picked ? '☑' : '☐')
        : (picked ? '●' : '○');
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        key: ValueKey('picker-option-$question-$at'),
        behavior: HitTestBehavior.opaque,
        onTap: () => _press(question, at),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(width: 24, child: Text(mark, style: type)),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(option.label, style: type),
                    if (option.description case final description?)
                      Text(description, style: quiet),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
