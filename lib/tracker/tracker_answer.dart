import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../console/console_caret.dart';
import '../console/console_font.dart';
import '../console/console_palette.dart';
import '../console/drawer_colour.dart';
import '../console/drawer_line.dart';
import '../console/field_choice.dart';
import '../core/platform/platform_keys.dart';
import '../l10n/app_localizations.dart';
import '../markdown/md_glyphs.dart' show timeColour;
import 'tracker_book.dart';
import 'tracker_feed.dart' show TrackerActionWord, trackerLitGround;
import 'tracker_grid.dart';
import 'tracker_offers.dart' show trackerOfferTipped;
import 'tracker_questions.dart';

// The owner's answer to a session's question (task 267): the answers the
// session offers, each a press on lines of its own, and under them a line
// to write one's own. The feed draws it over the blank last lines of the
// question's card, the Conversation at the foot of the question's tab.

/// What the owner types as their own answer to one question: kept in the
/// item's draft ([TrackerBook.keepAnswer]), so that its feed and the
/// Conversation show the same words, and a restart brings them back.
final class TrackerAnswerTyped {
  const TrackerAnswerTyped({
    required this.changes,
    required this.read,
    required this.keep,
  });

  /// That of question [question] of the item of [tab], in [book].
  factory TrackerAnswerTyped.of(TrackerBook book, String tab, int question) =>
      TrackerAnswerTyped(
        changes: book.answersTyped,
        read: () => book.answerDraft(tab, question),
        keep: (text) => book.keepAnswer(tab, question, text),
      );

  /// Tells that some answer typed changed.
  final Listenable changes;
  final String Function() read;
  final ValueChanged<String> keep;
}

/// The owner's answer: [option] of the question pressed, counted from 1,
/// whose words [said] are, or [said] alone, their own.
typedef TrackerAnswered = void Function(int? option, String said);

/// The answers to press under [question], numbered [number], and the field
/// for the owner's own, as [trackerQuestionPresses] lays them out [columns]
/// cells wide.
///
/// An answer pressed with Command held does not go: its words go into the
/// field in place of the words there, to be corrected and sent (the owner's
/// task 345, «по нажатию Cmd-click вставлять текст ответа в поле своего
/// ответа»).
class TrackerQuestionAnswers extends StatefulWidget {
  const TrackerQuestionAnswers({
    super.key,
    required this.number,
    required this.question,
    required this.columns,
    required this.typed,
    required this.onAnswer,
    this.answering = false,
    this.lit,
    this.focusNode,
    this.onUp,
    this.onEscape,
    this.onTapOutside,
    this.onPut,
  });

  final int number;

  /// None while its note is not read: the field alone.
  final TrackerQuestion? question;
  final int columns;
  final TrackerAnswerTyped typed;
  final TrackerAnswered onAnswer;

  /// Whether an answer is on its way: nothing takes a second press.
  final bool answering;

  /// The option the keys are on, counted from 1.
  final int? lit;

  /// The field's keys; its own when none.
  final FocusNode? focusNode;

  /// The arrow up and Escape in the field; with no [onEscape] Escape lets
  /// the keys go.
  final VoidCallback? onUp;
  final VoidCallback? onEscape;

  /// A press past the field while it has the keys; with none it lets them
  /// go.
  final VoidCallback? onTapOutside;

  /// An answer's words put into the field by a press with Command held: the
  /// feed brings the field into sight, which the field taking the keys does
  /// not there — its layer stands beside the feed's scroll, not in it (the
  /// codex review of task 345, round 1, finding 1).
  final VoidCallback? onPut;

  @override
  State<TrackerQuestionAnswers> createState() => _QuestionAnswersState();
}

class _QuestionAnswersState extends State<TrackerQuestionAnswers> {
  final _field = GlobalKey<_TrackerAnswerFieldState>();

  /// Whether Command was held as the button went down on an answer: the
  /// press goes as it comes up, and Command let go a moment before it
  /// would send what the owner meant to correct (the review of the design
  /// of task 345, finding 1).
  var _command = false;

  void _press(int option, String said) {
    // A question only an option answers has no field to put words into.
    if (!_command || widget.question?.byButton == true) {
      widget.onAnswer(option, said);
      return;
    }
    _command = false;
    _field.currentState?.put(said);
    widget.onPut?.call();
  }

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final grid = TrackerGrid.of(ConsoleFont.of(context));
    final question = widget.question;
    final number = widget.number;
    final laid = trackerQuestionPresses(question, widget.columns);
    final options = question?.options ?? const <String>[];
    return SizedBox(
      width: grid.across(math.max(1, widget.columns)),
      height: laid.lines * grid.cell.height,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final press in laid.presses)
            SizedBox(
              height: press.lines.length * grid.cell.height,
              child: Listener(
                onPointerDown: (_) => _command = primaryHeld(),
                child: trackerOfferTipped(
                  trackerQuestionPressTip(words, question, press.option),
                  TrackerActionWord(
                    key: ValueKey('tracker-question-$number-${press.option}'),
                    word: press.lines.join('\n'),
                    lines: press.lines.length,
                    judged: question?.verdict != null,
                    lit: widget.lit == press.option,
                    onPressed: widget.answering
                        ? null
                        : () => _press(press.option, options[press.option - 1]),
                  ),
                ),
              ),
            ),
          if (question?.byButton == true)
            SizedBox(
              height: grid.cell.height,
              child: Text(
                words.trackerBarQuestionByButton,
                key: ValueKey('tracker-question-$number-by-button'),
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.ellipsis,
                style: DefaultTextStyle.of(context).style.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            )
          else
            KeyedSubtree(
              key: ValueKey('tracker-question-$number-own'),
              child: TrackerAnswerField(
                key: _field,
                typed: widget.typed,
                answering: widget.answering,
                focusNode: widget.focusNode,
                onSend: (said) => widget.onAnswer(null, said),
                onUp: widget.onUp,
                onEscape: widget.onEscape,
                onTapOutside: widget.onTapOutside,
              ),
            ),
        ],
      ),
    );
  }
}

/// The line to write one's own answer on: `❯` and a field one line high,
/// which scrolls aside as a long one is typed, so that nothing moves under
/// the hand. Enter sends it; what is not sent stays ([TrackerAnswerTyped]).
class TrackerAnswerField extends StatefulWidget {
  const TrackerAnswerField({
    super.key,
    required this.typed,
    required this.onSend,
    this.answering = false,
    this.focusNode,
    this.onUp,
    this.onEscape,
    this.onTapOutside,
  });

  final TrackerAnswerTyped typed;
  final ValueChanged<String> onSend;
  final bool answering;
  final FocusNode? focusNode;
  final VoidCallback? onUp;
  final VoidCallback? onEscape;
  final VoidCallback? onTapOutside;

  @override
  State<TrackerAnswerField> createState() => _TrackerAnswerFieldState();
}

class _TrackerAnswerFieldState extends State<TrackerAnswerField> {
  late final _text = TextEditingController(text: widget.typed.read());
  FocusNode? _ownFocus;
  FocusNode get _focus =>
      widget.focusNode ??
      (_ownFocus ??= FocusNode(debugLabel: 'tracker-answer'));

  @override
  void initState() {
    super.initState();
    widget.typed.changes.addListener(_typedElsewhere);
  }

  @override
  void didUpdateWidget(TrackerAnswerField old) {
    super.didUpdateWidget(old);
    if (!identical(old.typed.changes, widget.typed.changes)) {
      old.typed.changes.removeListener(_typedElsewhere);
      widget.typed.changes.addListener(_typedElsewhere);
    }
  }

  @override
  void dispose() {
    widget.typed.changes.removeListener(_typedElsewhere);
    _ownFocus?.dispose();
    _text.dispose();
    super.dispose();
  }

  /// The same answer typed in the question's other field, or sent.
  void _typedElsewhere() {
    final text = widget.typed.read();
    if (text != _text.text) _text.text = text;
  }

  /// [text] in place of the words there, the caret at its end and the keys
  /// here: an answer to correct (task 345). Kept as typed, the question's
  /// field elsewhere shows it too. Taking the keys, the field brings itself
  /// into sight in the Conversation's scroll; in the feed's,
  /// [TrackerQuestionAnswers.onPut] does.
  void put(String text) {
    _text.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    widget.typed.keep(text);
    _focus.requestFocus();
  }

  void _send() {
    final said = _text.text.trim();
    if (said.isEmpty || widget.answering) return;
    widget.onSend(said);
  }

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent || _text.value.composing.isValid) {
      return KeyEventResult.ignored;
    }
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      if (widget.onEscape case final escape?) {
        escape();
      } else {
        _focus.unfocus();
      }
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
      if (widget.onUp case final up?) {
        up();
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final grid = TrackerGrid.of(ConsoleFont.of(context));
    final brightness = Theme.of(context).brightness;
    final console = consoleTheme(brightness);
    final ground = Color.alphaBlend(
      trackerLitGround(brightness),
      console.background,
    );
    final quiet = grid.text.copyWith(
      color: timeColour(brightness, console.foreground),
    );
    return Container(
      height: grid.cell.height,
      color: ground,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: grid.across(2),
            child: Text(
              '❯',
              style: grid.sign(
                grid.text.copyWith(
                  color: drawerLineColours(brightness, historyPaint).line,
                ),
              ),
              strutStyle: grid.strut,
              maxLines: 1,
              softWrap: false,
            ),
          ),
          Expanded(
            child: FieldChoice(
              controller: _text,
              child: ConsoleCaret(
                focusNode: _focus,
                ground: ground,
                hint: words.trackerQuestionHint,
                hintStyle: quiet,
                field: Focus(
                  canRequestFocus: false,
                  skipTraversal: true,
                  onKeyEvent: _key,
                  child: TextField(
                    controller: _text,
                    focusNode: _focus,
                    style: grid.text.copyWith(color: console.foreground),
                    strutStyle: grid.strut,
                    maxLines: 1,
                    selectAllOnFocus: false,
                    showCursor: false,
                    // Not drawn: the room past the last letter for the block.
                    cursorWidth: grid.cell.width,
                    onChanged: widget.typed.keep,
                    // Enter keeps the keys: a refused answer is corrected
                    // where it stands.
                    onEditingComplete: _text.clearComposing,
                    onSubmitted: (_) => _send(),
                    onTapOutside: (_) {
                      if (widget.onTapOutside case final outside?) {
                        outside();
                      } else {
                        _focus.unfocus();
                      }
                    },
                    decoration: InputDecoration.collapsed(
                      hintText: words.trackerQuestionHint,
                      hintStyle: quiet,
                    ),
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
