import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/model/agent_session.dart';
import '../l10n/app_localizations.dart';
import '../markdown/md_grid_view.dart' show MdGridChosen;
import 'chosen_ways.dart';
import 'console_caret.dart';
import 'console_font.dart';
import 'console_palette.dart';
import 'prompt_drafts.dart';

/// What was written in History's own prompt and not sent, with where its
/// cursor stood, by [promptDraftKey], for as long as the window lives;
/// handed to the disk as it quits, and read from there, where the prompt is
/// given [ConversationPrompt.drafts], once the window starts again
/// ([PromptDraftBook]).
final conversationPromptDrafts = PromptDraftBook();

/// What [session]'s draft goes by: its conversation, as its agent names it,
/// where the helper says — the window's restart ends the process of an agent
/// in a terminal of the window, and the conversation resumed has a new one,
/// the same conversation; its process else.
String promptDraftKey(AgentSession session) =>
    session.conversationId ?? session.id;

/// Told up the tree as the owner chooses words in History's own prompt:
/// what the console under it, the summary or the page has chosen lets go,
/// and Command-C is the field's, as a choice in each lets the others' go
/// ([ConsoleView]).
final class ConversationPromptChose extends Notification {
  const ConversationPromptChose();
}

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
final class ConversationPrompt extends StatefulWidget {
  const ConversationPrompt({
    super.key,
    required this.session,
    required this.focusNode,
    this.chosen,
    this.holds = false,
    this.drafts,
    this.keeps,
  });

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
  late final _text = TextEditingController.fromValue(
    _valueOf(_draftFor(widget.session)),
  );

  /// What the draft of the session shown goes by ([promptDraftKey]).
  String get _draftKey => promptDraftKey(widget.session);

  /// The draft by [key]: this run's, else the one the last kept on disk.
  PromptDraft? _draftOf(String key) {
    final book = conversationPromptDrafts;
    if (book.knows(key)) return book[key];
    final kept = widget.drafts?.of(key);
    book.read(key, kept);
    return kept;
  }

  /// The draft of [session]: its conversation's ([_draftOf]). Words
  /// written under another key before the conversation was named — the
  /// session's own id before the helper said it, or, [from], the
  /// conversation the session had before — come with it, after the
  /// conversation's own, and that key's draft goes: «Беседа, названная
  /// позже, забирает черновик сессии с собой», and the conversation's own
  /// is not lost to an empty field (the review of task 119, finding 1).
  PromptDraft? _draftFor(AgentSession session, {String? from}) {
    final key = promptDraftKey(session);
    final own = _draftOf(key);
    final earlier = from ?? session.id;
    if (earlier == key) return own;
    final book = conversationPromptDrafts;
    final early = book[earlier];
    if (early == null) return own;
    final joined = _joined(own, early);
    book
      ..put(earlier, null)
      ..put(key, joined);
    return joined;
  }

  /// [first]'s words, then [then]'s, the cursor after them; either alone
  /// where the other is none or the same words, with its own cursor.
  static PromptDraft? _joined(PromptDraft? first, PromptDraft? then) {
    if (first == null) return then;
    if (then == null) return first;
    if (then.text == first.text) return then;
    return PromptDraft.atEnd('${first.text.trimRight()}\n${then.text}');
  }

  /// What the field shows of [draft]: its text, and the cursor where it
  /// stood.
  static TextEditingValue _valueOf(PromptDraft? draft) => draft == null
      ? TextEditingValue.empty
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
          )
        : PromptDraft.atEnd(value.text);
  }

  /// What the field held as its prompt was refused or came back: the
  /// refusal is said while it holds the same.
  String? _refused;

  @override
  void initState() {
    super.initState();
    _text.addListener(_keep);
    if (!widget.holds) chosenWays.offer(widget.session.id, _take);
    widget.chosen?.addListener(_pageChose);
  }

  /// Whether the field has words chosen, as it last told.
  var _chose = false;

  /// The page chose: the field's choice lets go.
  void _pageChose() {
    final selection = _text.selection;
    if (!selection.isValid || selection.isCollapsed) return;
    _text.selection = TextSelection.collapsed(offset: selection.extentOffset);
  }

  @override
  void didUpdateWidget(ConversationPrompt old) {
    super.didUpdateWidget(old);
    if (!identical(old.chosen, widget.chosen)) {
      old.chosen?.removeListener(_pageChose);
      widget.chosen?.addListener(_pageChose);
    }
    final id = widget.session.id;
    if (old.session.id != id || old.holds != widget.holds) {
      chosenWays.withdraw(old.session.id, _take);
      if (!widget.holds) chosenWays.offer(id, _take);
    }
    final was = promptDraftKey(old.session);
    if (old.session.id == id) {
      // The same session, its conversation named now or anew: what is
      // written goes with it, after the conversation's own.
      if (was != _draftKey) {
        _put(_valueOf(_draftFor(widget.session, from: was)));
      }
      return;
    }
    _refused = null;
    _put(_valueOf(_draftFor(widget.session)));
  }

  @override
  void dispose() {
    widget.chosen?.removeListener(_pageChose);
    chosenWays.withdraw(widget.session.id, _take);
    _text.dispose();
    super.dispose();
  }

  /// Keeps what is written with its conversation, and where the cursor
  /// stands; written again, the refusal goes.
  void _keep() {
    final text = _text.text;
    conversationPromptDrafts.put(_draftKey, _held);
    if (_refused != null && _refused != text) setState(() => _refused = null);
    final selection = _text.selection;
    final chose = selection.isValid && !selection.isCollapsed;
    if (chose && !_chose) const ConversationPromptChose().dispatch(context);
    _chose = chose;
  }

  /// A way to go on pressed on History's page: into the field after what
  /// is written, and, [send], sent with it. Chosen of its [list], the
  /// session's latest with none, as a console marks one it takes.
  void _take(String text, {required bool send, Object? list}) {
    final session = widget.session;
    final way = text.trim();
    if (way.isEmpty) return;
    chosenWays.choose(
      session.id,
      way,
      list: list ?? session.summary?.suggestionsAt,
    );
    final written = _text.text.trimRight();
    final joined = written.trim().isEmpty ? way : '$written\n$way';
    _put(
      TextEditingValue(
        text: joined,
        selection: TextSelection.collapsed(offset: joined.length),
      ),
    );
    widget.focusNode.requestFocus();
    if (send) _send();
  }

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key != LogicalKeyboardKey.enter &&
        key != LogicalKeyboardKey.numpadEnter) {
      return KeyEventResult.ignored;
    }
    // An input method's Enter ends what it composes.
    if (_text.value.composing.isValid) return KeyEventResult.ignored;
    final keys = HardwareKeyboard.instance;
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
  void _newLine() {
    final value = _text.value;
    final selection = value.selection.isValid
        ? value.selection
        : TextSelection.collapsed(offset: value.text.length);
    _put(value.replaced(selection, '\n'));
  }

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
      final field = widget.focusNode.context;
      final selection = _text.selection;
      if (field == null || !field.mounted || !selection.isValid) return;
      field.findAncestorStateOfType<EditableTextState>()?.bringIntoView(
        selection.extent,
      );
    }, debugLabel: 'ConversationPrompt.reveal');
  }

  /// What is written, to the session's console; left in the field where no
  /// console takes it, and back in it where the console never types it.
  void _send() {
    final text = _text.text.trim();
    if (text.isEmpty) return;
    final id = widget.session.id;
    final key = _draftKey;
    if (chosenWays.sendPrompt(id, text, onDropped: () => _back(key, text))) {
      _text.clear();
    } else {
      setState(() => _refused = _text.text);
    }
  }

  /// [text], sent to a console and never typed there, back before what is
  /// written since: in the field while it shows the conversation of [key],
  /// in its draft else (the review of task 119, finding 3: two rows of one
  /// conversation share its draft).
  void _back(String key, String text) {
    String before(String? written) => switch (written?.trim()) {
      null || '' => text,
      final written => '$text\n$written',
    };
    if (!mounted || _draftKey != key) {
      final book = conversationPromptDrafts;
      book.put(key, PromptDraft.atEnd(before(book[key]?.text)));
      return;
    }
    final back = before(_text.text);
    _put(
      TextEditingValue(
        text: back,
        selection: TextSelection.collapsed(offset: back.length),
      ),
    );
    setState(() => _refused = back);
  }

  @override
  Widget build(BuildContext context) {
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
    return DecoratedBox(
      key: const ValueKey('conversation-prompt'),
      decoration: BoxDecoration(
        color: ground,
        border: Border(
          top: BorderSide(color: console.foreground.withValues(alpha: 0.2)),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (_refused != null)
              Text(
                words.conversationPromptRefused,
                key: const ValueKey('conversation-prompt-refused'),
                style: quiet.copyWith(color: console.red),
              ),
            _field(words, type, quiet, ground),
          ],
        ),
      ),
    );
  }

  /// The sign of the owner's prompts and the field after it.
  Widget _field(
    AppLocalizations words,
    TextStyle type,
    TextStyle quiet,
    Color ground,
  ) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      // The sign of the owner's prompts on the page.
      Text('❯ ', style: quiet),
      Expanded(
        child: ConsoleCaret(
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
              },
              child: TextField(
                key: const ValueKey('conversation-prompt-field'),
                controller: _text,
                focusNode: widget.focusNode,
                style: type,
                minLines: 1,
                maxLines: 8,
                keyboardType: TextInputType.multiline,
                selectAllOnFocus: false,
                showCursor: false,
                // Not drawn: the room past the last letter for the
                // block.
                cursorWidth: _cell(type),
                decoration: InputDecoration.collapsed(
                  hintText: words.conversationPrompt,
                  hintStyle: quiet,
                ),
              ),
            ),
          ),
        ),
      ),
    ],
  );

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
