import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app/action_log.dart';
import '../l10n/app_localizations.dart';
import '../markdown/md_glyphs.dart' show timeColour;
import '../shared/dialogs/session_held_lines.dart';
import '../tracker/tracker_grid.dart';
import 'console_font.dart';
import 'console_palette.dart';
import 'drawer_colour.dart';
import 'drawer_line.dart';
import 'picker_card.dart' show PickerRow;
import 'prompt_rule.dart';

/// What the window asks the owner of a session that has finished (task 583),
/// as things stand now.
final class SessionEndAsk {
  const SessionEndAsk({
    required this.onEnd,
    required this.onKeep,
    this.number,
    this.codex = false,
    this.drafted = false,
    this.busy = false,
    this.held,
    this.problem,
  });

  /// The number of the item it finished; null for a session that offered its
  /// end, and for a lead the owner ends.
  final int? number;

  /// Codex deletes the conversation, not Claude Code.
  final bool codex;

  /// Words of the owner's not sent yet stand in the session's prompt: it
  /// cannot be ended with them.
  final bool drafted;

  /// The owner has answered, and it is being carried out.
  final bool busy;

  /// What it holds in the trackers, let go with it.
  final SessionHeld? held;

  /// Why the owner's «Keep» was not saved.
  final String? problem;

  final void Function(ActBy? by) onEnd, onKeep;
}

/// «End the session?» at the foot of its Conversation, over History's own
/// prompt, in the look of a picker of Claude Code's (task 583). The prompt
/// keeps the keys: ↑ in it while it is empty brings them here, on «Keep»;
/// ↑ and ↓ walk, Enter chooses, Escape, ↓ past the last answer or a letter
/// give them back.
class SessionEndCard extends StatefulWidget {
  const SessionEndCard({
    super.key,
    required this.ask,
    required this.focusNode,
    required this.onLeave,
  });

  final SessionEndAsk ask;

  /// The card's keys, the drawer's.
  final FocusNode focusNode;

  /// The keys go back to the prompt, with what was typed, if anything.
  final void Function(String? typed) onLeave;

  @override
  State<SessionEndCard> createState() => _SessionEndCardState();
}

class _SessionEndCardState extends State<SessionEndCard> {
  static const _end = 0;
  static const _keep = 1;

  /// The answer under the pointer, and the one the keys stand on.
  int? _over;
  var _at = _keep;

  @override
  void initState() {
    super.initState();
    widget.focusNode.addListener(_keysMoved);
  }

  @override
  void didUpdateWidget(SessionEndCard old) {
    super.didUpdateWidget(old);
    if (old.focusNode == widget.focusNode) return;
    old.focusNode.removeListener(_keysMoved);
    widget.focusNode.addListener(_keysMoved);
  }

  @override
  void dispose() {
    widget.focusNode.removeListener(_keysMoved);
    super.dispose();
  }

  /// The keys come to «Keep», wherever they stood before.
  void _keysMoved() {
    if (mounted) setState(() => _at = _keep);
  }

  void _choose(int answer, {ActBy? by}) {
    final ask = widget.ask;
    if (ask.busy) return;
    if (answer == _keep) return ask.onKeep(by);
    if (!ask.drafted) ask.onEnd(by);
  }

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final keys = HardwareKeyboard.instance;
    if (keys.isMetaPressed || keys.isControlPressed) {
      return KeyEventResult.ignored;
    }
    switch (key) {
      case LogicalKeyboardKey.arrowUp:
        setState(() => _at = _end);
      case LogicalKeyboardKey.arrowDown when _at == _end:
        setState(() => _at = _keep);
      case LogicalKeyboardKey.arrowDown || LogicalKeyboardKey.escape:
        widget.onLeave(null);
      case LogicalKeyboardKey.enter || LogicalKeyboardKey.numpadEnter:
        // One held down chooses nothing: it may be of the prompt before.
        if (event is KeyDownEvent) _choose(_at, by: ActBy.key);
      default:
        final typed = event.character;
        if (typed == null || typed.isEmpty || typed.codeUnitAt(0) < 0x20) {
          return KeyEventResult.ignored;
        }
        widget.onLeave(typed);
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final brightness = Theme.of(context).brightness;
    final grid = TrackerGrid.of(ConsoleFont.of(context));
    final console = consoleTheme(brightness);
    final teal = drawerLineColours(brightness, questionPaint).line;
    final question = grid.text.copyWith(color: teal);
    final quiet = grid.text.copyWith(
      color: timeColour(brightness, console.foreground),
    );
    final ask = widget.ask;
    final lead = grid.across(PromptFrame.lead);
    final at = _over ?? (widget.focusNode.hasFocus ? _at : null);
    Widget answer(int index, String label, String? what) => MouseRegion(
      onEnter: (_) => setState(() => _over = index),
      onExit: (_) => setState(() => _over = null),
      child: PickerRow(
        key: ValueKey(index == _end ? 'session-end-yes' : 'session-end-keep'),
        grid: grid,
        pointer: at == index,
        mark: '○',
        label: label,
        description: what,
        onTap: () => _choose(index),
      ),
    );
    Widget under(Widget line, {int leads = 2}) => Padding(
      padding: EdgeInsets.only(left: lead * leads),
      child: line,
    );
    return Focus(
      focusNode: widget.focusNode,
      onKeyEvent: _key,
      child: Column(
        key: const ValueKey('session-end-card'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          PromptRule(grid: grid, colour: teal),
          under(
            leads: 1,
            Text(
              switch (ask.number) {
                final number? => words.sessionFinishedItem(number),
                null => words.sessionFinishedAsked,
              },
              style: quiet,
              strutStyle: grid.strut,
            ),
          ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: lead,
                child: Text(
                  '?',
                  style: grid.sign(question),
                  strutStyle: grid.strut,
                ),
              ),
              Expanded(
                child: Text(
                  words.sessionEndQuestion,
                  style: question,
                  strutStyle: grid.strut,
                ),
              ),
            ],
          ),
          Opacity(
            opacity: ask.busy ? 0.5 : 1,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Opacity(
                  opacity: ask.drafted ? 0.5 : 1,
                  child: answer(
                    _end,
                    words.sessionEndYes,
                    ask.drafted
                        ? null
                        : ask.codex
                        ? words.removeCodexDialogBody
                        : words.removeDialogBody,
                  ),
                ),
                // Why it cannot be pressed, at full strength.
                if (ask.drafted)
                  under(
                    Text(
                      words.sessionEndDraft,
                      style: quiet,
                      strutStyle: grid.strut,
                    ),
                  ),
                if (ask.held case final held?)
                  ListenableBuilder(
                    listenable: held.changes,
                    builder: (context, _) => switch (sessionHeldBriefly(
                      words,
                      held.items(),
                      letGo: true,
                    )) {
                      final said? => under(
                        Text(
                          said,
                          key: const ValueKey('session-held-lines'),
                          style: quiet,
                          strutStyle: grid.strut,
                        ),
                      ),
                      null => const SizedBox.shrink(),
                    },
                  ),
                answer(_keep, words.sessionEndKeep, words.sessionEndKeepBody),
              ],
            ),
          ),
          if (ask.problem case final problem?)
            under(
              leads: 1,
              Text(
                problem,
                key: const ValueKey('session-end-problem'),
                style: grid.text.copyWith(color: console.red),
                strutStyle: grid.strut,
              ),
            ),
        ],
      ),
    );
  }
}
