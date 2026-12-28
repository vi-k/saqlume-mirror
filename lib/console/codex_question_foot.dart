import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app/action_log.dart';
import '../core/model/agent_session.dart';
import '../core/model/codex_question.dart';
import '../l10n/app_localizations.dart';
import '../markdown/md_glyphs.dart' show timeColour;
import '../shared/app_buttons.dart';
import '../tracker/tracker_grid.dart';
import 'console_font.dart';
import 'console_palette.dart';
import 'drawer_colour.dart';
import 'drawer_line.dart';
import 'held_sends.dart';
import 'picker_card.dart';
import 'picker_drafts.dart';
import 'prompt_rule.dart';

/// The questions codex asked while its turn goes on, at the foot of its
/// session's Conversation, over the prompt's field: a line each time it
/// asked, which says the first of them, and, pressed, the card Claude Code's
/// picker has ([PickerCard]). The field stays under them: codex works on
/// while it asks, and the owner may write to it and answer nothing (the
/// owner's task 518). Escape in the card folds it into its line, what was
/// marked and written kept; opening another folds it too.
class CodexQuestionFoot extends StatefulWidget {
  const CodexQuestionFoot({
    super.key,
    required this.session,
    required this.onAnswer,
    this.onBack,
    this.drafts,
    this.onKeysBack,
  });

  /// The session, with one question of codex's at least
  /// ([AgentSession.codexQuestions]).
  final AgentSession session;

  /// Sends the answers to the question, null for one left unanswered, as
  /// [PickerCard.onAnswer] does: null where they did not go, false where
  /// codex asks no more. None, codex runs in no terminal of the window: the
  /// line says to answer where it does, and takes no press.
  final Future<bool?> Function(CodexQuestion question, List<String?> answers)?
  onAnswer;

  /// Has the answers the owner took back once their card was gone, the
  /// question closed while they were held; whether it kept them. Left with
  /// the card alone, they were lost (the review of task 518, finding 5).
  final bool Function(CodexQuestion question, List<String?> answers)? onBack;

  final PickerDrafts? drafts;

  /// The keys back to the prompt's field, the card folded or answered.
  final VoidCallback? onKeysBack;

  /// The most lines shown at once; more of them scroll.
  static const mostLines = 5;

  @override
  State<CodexQuestionFoot> createState() => _CodexQuestionFootState();
}

/// How the owner left a question of codex's.
enum _Left {
  /// Its card open, or hidden while its answers are held a few seconds or
  /// on their way.
  open,

  /// Its answers taken, till the helper has heard of them.
  answered,
}

class _CodexQuestionFootState extends State<CodexQuestionFoot> {
  /// The questions the owner opened, by their picker's id: a page shown
  /// again has its card as it was left.
  static final _left = <String, _Left>{};

  /// The keys of each card shown, by its picker's id.
  final _keys = <String, PickerKeys>{};

  /// The questions whose answers did not go, till they are sent again.
  final _failed = <String>{};

  /// A question answered in part in the console stands under another id: its
  /// card open stays open, with what was written to the rest (the review of
  /// task 518, finding 6).
  @override
  void didUpdateWidget(CodexQuestionFoot old) {
    super.didUpdateWidget(old);
    final asked = widget.session.codexQuestions;
    for (final was in old.session.codexQuestions) {
      final id = was.picker.id;
      if (_left[id] != _Left.open ||
          PickerCard.sends(id) ||
          asked.any((each) => each.picker.id == id)) {
        continue;
      }
      _left.remove(id);
      for (final each in asked) {
        if (each.draftKey == was.draftKey) _left[each.picker.id] = _Left.open;
      }
    }
  }

  PickerKeys _keysOf(String id) => _keys[id] ??= PickerKeys(
    onSent: () {
      setState(() => _failed.remove(id));
      _keysBack();
    },
    onRefused: (_) => _keysBack(),
    // The prompt has them since: a late failure leaves them there.
    canResume: () => false,
  );

  void _keysBack() => widget.onKeysBack?.call();

  void _open(String id) {
    setState(() {
      _left
        // One whose answers are not gone yet waits for them to come back.
        ..removeWhere(
          (each, left) => left == _Left.open && !PickerCard.sends(each),
        )
        ..[id] = _Left.open;
      _failed.clear();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _keys[id]?.take();
    });
  }

  void _fold(String id) {
    setState(() {
      _left.remove(id);
      _failed.remove(id);
    });
    _keysBack();
  }

  Future<bool?> _answer(CodexQuestion question, List<String?> answers) async {
    final id = question.picker.id;
    final taken = await widget.onAnswer!(question, answers);
    switch (taken) {
      case true:
        _left[id] = _Left.answered;
      case false:
        _left.remove(id);
      case null:
        _left[id] = _Left.open;
        _failed.add(id);
    }
    if (mounted) setState(() {});
    return taken;
  }

  /// Escape in the card of [id], wherever on it the keys are. A send held a
  /// few seconds is taken back first, as anywhere in the Conversation.
  KeyEventResult _key(String id, KeyEvent event) =>
      event is KeyDownEvent &&
          event.logicalKey == LogicalKeyboardKey.escape &&
          !heldSends.holds(widget.session.id) &&
          (_keys[id]?.decline() ?? false)
      ? KeyEventResult.handled
      : KeyEventResult.ignored;

  @override
  Widget build(BuildContext context) {
    final asked = widget.session.codexQuestions;
    final shown = {for (final each in asked) each.picker.id};
    _keys.removeWhere((id, _) => !shown.contains(id));
    final grid = TrackerGrid.of(ConsoleFont.of(context));
    final lines = <Widget>[];
    final cards = <Widget>[];
    for (final question in asked) {
      final id = question.picker.id;
      switch (widget.onAnswer == null ? null : _left[id]) {
        case _Left.answered:
          break;
        case _Left.open:
          cards.add(_card(context, grid, question));
        case null:
          lines.add(_line(context, grid, question));
      }
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        ...cards,
        if (lines.isNotEmpty) ...[
          PromptRule(
            grid: grid,
            colour: drawerLineColours(
              Theme.of(context).brightness,
              questionPaint,
            ).line,
          ),
          if (lines.length > CodexQuestionFoot.mostLines)
            SizedBox(
              height: grid.down(CodexQuestionFoot.mostLines),
              child: ListView(padding: EdgeInsets.zero, children: lines),
            )
          else
            ...lines,
        ],
      ],
    );
  }

  Widget _card(BuildContext context, TrackerGrid grid, CodexQuestion question) {
    final picker = question.picker;
    final drafts = widget.drafts;
    return Column(
      key: ValueKey(('codex-question', picker.id)),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Focus(
          canRequestFocus: false,
          skipTraversal: true,
          onKeyEvent: (_, event) => _key(picker.id, event),
          child: PickerCard(
            key: ValueKey(picker.id),
            picker: picker,
            drafts: widget.drafts,
            draftFor: question.draftKey,
            draftNames: question.names,
            keys: _keysOf(picker.id),
            heldFor: widget.session.id,
            onFold: () => _fold(picker.id),
            onAnswer: (answers) => _answer(question, answers),
            onBackUnseen: switch (widget.onBack) {
              final back? => (answers) {
                if (back(question, answers)) drafts?.drop(question.draftKey);
              },
              null => null,
            },
          ),
        ),
        if (_failed.contains(picker.id))
          Padding(
            padding: EdgeInsets.only(left: grid.across(PromptFrame.lead)),
            child: Text(
              AppLocalizations.of(context)!.codexQuestionNotSent,
              key: const ValueKey('codex-question-not-sent'),
              style: grid.text.copyWith(
                color: consoleTheme(Theme.of(context).brightness).red,
              ),
              strutStyle: grid.strut,
            ),
          ),
      ],
    );
  }

  Widget _line(BuildContext context, TrackerGrid grid, CodexQuestion question) {
    final words = AppLocalizations.of(context)!;
    final brightness = Theme.of(context).brightness;
    final console = consoleTheme(brightness);
    final teal = drawerLineColours(brightness, questionPaint).line;
    final type = grid.text.copyWith(color: console.foreground);
    final lead = grid.across(PromptFrame.lead);
    final questions = question.picker.questions;
    final answers = widget.onAnswer != null;
    final says = questions.first.question
        .split('\n')
        .map((line) => line.trim())
        .firstWhere((line) => line.isNotEmpty, orElse: () => '');
    return PlainPress(
      key: ValueKey(('codex-question-line', question.picker.id)),
      act: Act(
        OwnerAction.questionFold,
        on: false,
        row: widget.session.id,
        count: questions.length,
      ),
      onPressed: answers ? () => _open(question.picker.id) : null,
      child: Row(
        children: [
          SizedBox(
            width: lead,
            child: Text(
              '?',
              style: grid.sign(grid.text.copyWith(color: teal)),
              strutStyle: grid.strut,
            ),
          ),
          Expanded(
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: words.codexQuestionAsks,
                    style: type.copyWith(color: teal),
                  ),
                  TextSpan(text: ' $says', style: type),
                ],
              ),
              strutStyle: grid.strut,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          SizedBox(width: lead),
          Text(
            !answers
                ? words.codexQuestionElsewhere
                : questions.length > 1
                ? words.codexQuestionAnswerOf(questions.length)
                : words.codexQuestionAnswer,
            key: const ValueKey('codex-question-answer'),
            style: answers
                ? type.copyWith(color: teal)
                : grid.text.copyWith(
                    color: timeColour(brightness, console.foreground),
                  ),
            strutStyle: grid.strut,
            maxLines: 1,
          ),
        ],
      ),
    );
  }
}
