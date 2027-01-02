import 'dart:async';
import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app/action_log.dart';
import '../app/formatting.dart';
import '../app/phrases.dart';
import '../console/terminal_row.dart';
import '../core/model/adb_facts.dart';
import '../core/model/agent_session.dart';
import '../core/model/device_lease.dart';
import '../core/model/hook_state.dart';
import '../core/model/incident.dart';
import '../core/model/ios_facts.dart';
import '../core/model/load_desk.dart';
import '../core/model/load_pause.dart';
import '../core/model/snapshot.dart';
import '../core/model/window_values.dart';
import '../core/platform/platform_keys.dart';
import '../l10n/app_localizations.dart';
import '../shared/sign_beside.dart';
import '../shared/whole_commands.dart' show wholeCommands;
import '../shared/window_measure.dart';
import '../window/session_decisions.dart';
import 'blocks/agent_marks.dart';
import 'blocks/agents_block.dart';
import 'blocks/load_desk_rows.dart' show loadCores, loadMemory, loadShareMemory;
import 'blocks/session_sections.dart' show sessionNameColour;
import 'blocks/vendor_mark.dart';
import 'compact_block.dart';

/// The surface every hover card in the panel shares.
///
/// A card of the panel's own rather than a [Tooltip]: that one is painted by
/// Material's tooltip theme and knows neither the panel's ground nor its
/// typography.
///
/// The surface is the whole of the card, edge to edge: the card stands beside
/// its side with only the divider between them, and air around the surface
/// would be a strip the pointer crosses on its way that belongs to nothing.
class HoverCardSurface extends StatelessWidget {
  const HoverCardSurface({super.key, required this.children, this.ground});

  final List<Widget> children;

  /// The ground the card's row stands on, when it stands in a section: the
  /// card is then on that ground. See [tintedGround].
  final Color? ground;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final buttons = context
        .dependOnInheritedWidgetOfExactType<HoverCardButtons>();
    // Nearer the line than the far edge: the line already parts the facts
    // from the buttons, and air on top of it kept them far apart.
    final facts = Padding(
      padding: switch (buttons?.atLeft) {
        null => const EdgeInsets.fromLTRB(12, 10, 12, 10),
        true => const EdgeInsets.fromLTRB(8, 10, 12, 10),
        false => const EdgeInsets.fromLTRB(12, 10, 8, 10),
      },
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: children,
      ),
    );
    return Material(
      // Opaque, by the owner's word 2026-09-29: the rows the card stands
      // over no longer show through it.
      color: switch (ground) {
        final ground? => ground,
        null => theme.colorScheme.surfaceContainerHighest,
      },
      borderRadius: BorderRadius.circular(10),
      elevation: 8,
      child: switch (buttons) {
        null => facts,
        final buttons => _BesideFacts(
          atLeft: buttons.atLeft,
          children: [
            buttons.buttons,
            ColoredBox(
              key: const ValueKey('card-buttons-divider'),
              color: panelRule(theme),
            ),
            facts,
          ],
        ),
      },
    );
  }
}

/// The buttons, a line, and the facts beside them, the line as tall as the
/// taller of the two: «разделитель на всю высоту карточки», the owner's word
/// of 2026-10-19.
///
/// Its own layout rather than a [Row] in an [IntrinsicHeight]: the buttons
/// are read while the card is laid out (see [HoverCardButtons]), and what is
/// read then cannot be asked its height beforehand. A column with no buttons
/// in it gets no line.
class _BesideFacts extends MultiChildRenderObjectWidget {
  const _BesideFacts({required this.atLeft, required super.children})
    : assert(children.length == 3);

  final bool atLeft;

  @override
  _RenderBesideFacts createRenderObject(BuildContext context) =>
      _RenderBesideFacts(atLeft);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderBesideFacts renderObject,
  ) {
    renderObject.atLeft = atLeft;
  }
}

class _BesideParentData extends ContainerBoxParentData<RenderBox> {}

class _RenderBesideFacts extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _BesideParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _BesideParentData> {
  _RenderBesideFacts(this._atLeft);

  bool get atLeft => _atLeft;
  bool _atLeft;
  set atLeft(bool value) {
    if (value == _atLeft) return;
    _atLeft = value;
    markNeedsLayout();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _BesideParentData) {
      child.parentData = _BesideParentData();
    }
  }

  @override
  void performLayout() {
    final buttons = firstChild!;
    final line = childAfter(buttons)!;
    final facts = childAfter(line)!;
    final width = constraints.maxWidth;
    buttons.layout(
      BoxConstraints(maxWidth: width, maxHeight: constraints.maxHeight),
      parentUsesSize: true,
    );
    final buttonsWidth = buttons.size.width;
    final lineWidth = buttonsWidth > 0 ? 1.0 : 0.0;
    final factsWidth = math.max(0.0, width - buttonsWidth - lineWidth);
    facts.layout(
      BoxConstraints.tightFor(width: factsWidth)
          .copyWith(maxHeight: constraints.maxHeight),
      parentUsesSize: true,
    );
    final height = constraints.constrainHeight(
      math.max(buttons.size.height, facts.size.height),
    );
    line.layout(BoxConstraints.tightFor(width: lineWidth, height: height));
    _place(buttons, atLeft ? 0 : width - buttonsWidth);
    _place(line, atLeft ? buttonsWidth : factsWidth);
    _place(facts, atLeft ? buttonsWidth + lineWidth : 0);
    size = constraints.constrain(Size(width, height));
  }

  void _place(RenderBox child, double x) =>
      (child.parentData! as _BesideParentData).offset = Offset(x, 0);

  @override
  void paint(PaintingContext context, Offset offset) =>
      defaultPaint(context, offset);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);
}

/// The buttons of the row the card is about, and the edge of the card they
/// stand along: the one that faces the side, where the hand comes from the
/// row. Along that edge rather than under the facts by the owner's word of
/// 2026-10-19, «кнопки далеко. не удобно».
///
/// Handed down rather than to each card, because the card does not choose
/// them — the row's block does, and the panel draws them.
class HoverCardButtons extends InheritedWidget {
  const HoverCardButtons({
    super.key,
    required this.buttons,
    required this.atLeft,
    required super.child,
  });

  final Widget buttons;

  /// Whether the buttons stand along the card's left edge rather than its
  /// right: a card right of its side faces it with its left edge.
  final bool atLeft;

  @override
  bool updateShouldNotify(HoverCardButtons oldWidget) =>
      buttons != oldWidget.buttons || atLeft != oldWidget.atLeft;
}

/// The air between two groups of lines in a card.
///
/// One of three steps, and the card says what it means by how much of it there
/// is: none at all says the line belongs to the one above — a tail that wrapped,
/// a path under its name — [_factGap] says a new fact, and this says a new
/// group.
///
/// Three rather than two, by the owner's word 2026-09-12. With only none and
/// this, a line that had wrapped looked exactly like the next fact: he read
/// «model» standing alone at the end of a line as a fact of its own, because a
/// model's name is longer than the room left beside the word.
const double _groupGap = 6;

/// The air between two lines of one group: enough to say the line is a new fact
/// and not the tail of the one above, and half the step that says the group
/// changed, so the two do not read alike.
const double _factGap = 3;

/// The lines of one group, a step apart.
///
/// Built here rather than written out beside each line, because what a card
/// says about a session is what it happens to know: the step belongs between
/// whichever lines there turn out to be, not after any particular one.
List<Widget> _factsApart(List<Widget> facts) => [
  for (final (index, fact) in facts.indexed) ...[
    if (index > 0) const SizedBox(height: _factGap),
    fact,
  ],
];

/// The colour a card says its quiet lines in: the numbers at its foot, and the
/// paths under the names they belong to.
///
/// One quiet per card rather than two. A path is read only when the name above
/// it is not enough, and the card already had a colour for a line that is not
/// the answer — so the path took it, by the owner's word 2026-09-12.
Color cardQuietColour(ThemeData theme) => theme.colorScheme.onSurfaceVariant;

/// The theme a card about a row in a section is drawn in: its quiet colour
/// is the quiet words' of that row, which lean to the section's colour
/// [tint] (see [quietIn]), and [theme] itself with none. His word of
/// 2026-10-21: «тихий цвет в карточках как тихий цвет в рядах (0.1)».
ThemeData cardTheme(ThemeData theme, Color? tint) {
  if (tint == null) return theme;
  final quiet = quietIn(theme, theme.textTheme.bodySmall, tint)?.color;
  if (quiet == null) return theme;
  return theme.copyWith(
    colorScheme: theme.colorScheme.copyWith(onSurfaceVariant: quiet),
  );
}

/// A path as a card draws it: a step smaller than the lines around it, in the
/// card's quiet colour.
TextStyle? cardPathStyle(ThemeData theme) => smaller(
  theme,
  theme.textTheme.bodySmall,
)?.copyWith(color: cardQuietColour(theme));

/// The cards' own yellow, for the one part of a line that answers what the line
/// is about: whose a process is, which session it came out of, which model a
/// session runs, which program started it.
///
/// Two colours rather than a token of the scheme: the dark one is the yellow the
/// owner's terminal draws, and the light one is that hue taken down until it
/// reads as text on a light ground.
Color cardLabelColour(ThemeData theme) => flaggedColour(theme);

/// One sentence with one part of it coloured apart from the rest.
///
/// The sentence is cut around the value rather than assembled from pieces: a
/// language puts the value where it puts it — Kazakh, while it shipped, opened
/// with the name of the model where Russian ends with it — and one sentence per
/// language stays one sentence to translate. The cut is made on a character the value cannot
/// contain: the helper refuses a session name or a model with a control
/// character in it, which is what makes this safe.
///
/// [wordsStyle] dresses the words of the sentence and [valueStyle] the thing it
/// is about; either may be left plain. A translation that dropped the
/// placeholder has nothing to divide, and the whole sentence is then drawn
/// plain rather than half-coloured at a guess.
TextSpan sentenceAround(
  String Function(String) sentence,
  String value, {
  TextStyle? wordsStyle,
  TextStyle? valueStyle,
  InlineSpan? valueSpan,
}) {
  const mark = '\u0000';
  final framed = sentence(mark);
  final parts = framed.split(mark);
  if (parts.length != 2) {
    return TextSpan(text: framed.replaceAll(mark, value));
  }
  return TextSpan(
    children: [
      if (parts.first.isNotEmpty)
        TextSpan(text: parts.first, style: wordsStyle),
      valueSpan ?? TextSpan(text: value, style: valueStyle),
      if (parts.last.isNotEmpty) TextSpan(text: parts.last, style: wordsStyle),
    ],
  );
}

/// What [decisions] are of, in words, for the card: `question #642, acceptance
/// #640`. The same of one item are said once with their number; past four
/// the rest are counted.
String sessionDecisionsSaid(
  AppLocalizations words,
  List<SessionDecision> decisions,
) {
  final counts = <SessionDecision, int>{};
  for (final decision in decisions) {
    counts.update(decision, (count) => count + 1, ifAbsent: () => 1);
  }
  final said = [
    for (final MapEntry(key: decision, value: count) in counts.entries.take(4))
      switch ((decision.kind, decision.item?.written ?? '')) {
        (SessionDecisionKind.asked, _) => words.sessionDecisionAsked,
        (SessionDecisionKind.permission, _) => words.sessionDecisionPermission,
        (SessionDecisionKind.question, final item) =>
          words.sessionDecisionQuestion(count, item),
        (SessionDecisionKind.finding, final item) =>
          words.sessionDecisionFinding(count, item),
        (SessionDecisionKind.acceptance, final item) =>
          words.sessionDecisionAcceptance(item),
        (SessionDecisionKind.edit, final item) => words.sessionDecisionEdit(
          item,
        ),
      },
  ].join(', ');
  final rest = counts.values.skip(4).fold(0, (sum, count) => sum + count);
  return rest == 0 ? said : words.sessionDecisionsMore(said, rest);
}

/// Everything the panel knows about one session, and the things the owner does
/// to it, whose buttons the panel stands along the card's edge.
///
/// It stands in the window's overlay beside the side the row is in, level with
/// the row, so that it covers no row and the pointer can walk onto it to press
/// a button.
class AgentHoverCard extends StatelessWidget {
  const AgentHoverCard({
    super.key,
    required this.session,
    required this.now,
    required this.commonRoot,
    this.onTypeRename,
    this.tint,
    this.ground,
    this.finished = false,
    this.decisions = const [],
    this.started,
  });

  final AgentSession session;
  final DateTime? now;

  /// Whether the session has finished (`PanelHost.hasFinished`): the card
  /// says where to end it or keep it.
  final bool finished;

  /// What it waits for the owner's decision on (`PanelHost.decisionsOf`):
  /// the card says of what its row says how many.
  final List<SessionDecision> decisions;

  /// The sessions it started, which have no rows; null when it started none.
  final StartedSessions? started;

  /// The colour of the section the session's row stands in.
  final Color? tint;

  /// The ground the row stands on: see [HoverCardSurface.ground].
  final Color? ground;

  /// Types the `/rename` that gives back the name Claude Code lost into the
  /// app's console on the session, by the owner's word of 2026-10-20: «мы
  /// можем сделать это ссылкой, чтобы сразу вставить в терминал?». Null where
  /// the console cannot show the session: the command is then plain text, and
  /// the copy button beside it is all there is.
  final VoidCallback? onTypeRename;

  /// The directory prefix every session on screen shares, which is written in a
  /// quieter colour so the part that tells them apart is the part that reads.
  final String commonRoot;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = cardTheme(Theme.of(context), tint);
    final quiet = theme.textTheme.bodySmall?.copyWith(
      color: cardQuietColour(theme),
    );
    return Theme(data: theme, child: _card(words, theme, quiet));
  }

  /// The session's name with its program's sign before it, set as its row
  /// sets them: in a square as wide as the spark at the name's size, three
  /// points before the name, level with its letters. «добавь в карточку
  /// значок claude/codex» (the owner, 2026-11-09). Claude's spark in its
  /// own colour, OpenAI's knot between the card's words and its quiet ones,
  /// as every card draws them; agy has no sign. The name keeps its colour.
  ///
  /// The conversation's id at the right of the line, quiet, its end alone
  /// and the whole of it under the button beside it: «а вот id сессии
  /// добавь, чтобы оно было во всех сессиях (можно прям в строку
  /// с названием, прижать вправо)» (the owner, 2026-11-09).
  Widget _title(ThemeData theme, TextStyle? quiet) {
    final named = _named(theme);
    final id = session.conversationId ?? session.jobId ?? session.threadId;
    if (id == null) return named;
    return Row(
      children: [
        Expanded(child: named),
        const SizedBox(width: 8),
        Text(
          shortConversationId(id),
          key: const ValueKey('agent-card-id'),
          style: quiet,
        ),
        CopyButton(
          key: const ValueKey('agent-card-id-copy'),
          text: id,
          flushEnd: true,
        ),
      ],
    );
  }

  Widget _named(ThemeData theme) {
    final style = theme.textTheme.titleSmall;
    final name = Text(
      panelLabel(session),
      style: style,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
    final vendor = session.vendor;
    if (!VendorMark.draws(vendor)) return name;
    final size = style?.fontSize;
    final scale = VendorMark.scaleBeside(size);
    final text = style?.color ?? theme.colorScheme.onSurface;
    return Row(
      children: [
        SignBeside(
          key: const ValueKey('agent-card-mark'),
          style: style,
          width: VendorMark.sideOf(AgentVendor.claude) * scale,
          child: VendorMark(
            vendor,
            size: VendorMark.sideOf(vendor) * scale,
            color: programMarkColour(theme, vendor, text: text),
          ),
        ),
        const SizedBox(width: 3),
        Flexible(child: name),
      ],
    );
  }

  Widget _card(AppLocalizations words, ThemeData theme, TextStyle? quiet) {
    return HoverCardSurface(
      ground: ground,
      children: [
        _title(theme, quiet),
        // A line of its own, by the owner's word: it is the longest thing the
        // card says and the one he came for. Right under the name, with nothing
        // between them: what the session is called and where it works answer one
        // question together.
        _Directory(
          path: session.cwd ?? session.cwdBasename,
          commonRoot: session.cwd == null ? '' : commonRoot,
        ),
        const SizedBox(height: _groupGap),
        // What this session is, all on one line: whose agent it is and which
        // model it runs. One question — what am I looking at — so one line, by
        // the owner's word 2026-09-12; the parts are divided the way the card
        // divides parts of a line everywhere else. What it is doing stood here
        // too, until it went down to the lives with its time: «строку "фоновая
        // задача" (и другие) вместе с беседой и процессом» (2026-11-09). A
        // conversation with no process and a tab of conversations keep it
        // here: theirs is what they are, not a state with a time.
        //
        // Which model, and — in the quiet colour, in parentheses after it —
        // which of the two answers that is: «модель opus · по умолчанию - не
        // понятно, что "по умолчанию" относится к модели. может в скобки
        // взять?» (the owner, 2026-11-09). The setting is the weaker claim of
        // the two, because a model chosen inside a session changes what it
        // asks and leaves the setting alone, and a card that passed the two
        // off as one fact would be right most of the time and silent about
        // when it is not.
        //
        // The name of the model is what that part is about, so it wears the
        // card's yellow and the word around it is left plain — the owner's word
        // 2026-09-12, and the same division the card of a process makes.
        Text.rich(
          TextSpan(
            children: [
              TextSpan(text: vendorLabel(words, session.vendor)),
              // Which version of it, right after its name — `Claude
              // 2.1.312` — and quiet: it
              // answers a question the owner asks now and then, not each time
              // he looks. The owner's question of 2026-10-28, «можно
              // показывать в карточке, на какой версии cli работает сессия?».
              if (session.cliVersion case final version?)
                TextSpan(text: ' $version', style: quiet),
              // Which of his logins, beside the vendor it is a login to: he
              // moves a project between them when a limit runs out, and
              // `/status` inside the session names whichever wrote last. The
              // word is what the line is about, so it wears the card's yellow,
              // like the model.
              if (session.accountSlot case final account?) ...[
                const TextSpan(text: ' · '),
                sentenceAround(
                  words.sessionAccount,
                  account,
                  valueStyle: TextStyle(color: cardLabelColour(theme)),
                ),
              ],
              if (!_livesState)
                TextSpan(
                  text:
                      ' · '
                      '${agentSessionStateLabel(words, session)}',
                  style: quiet,
                ),
              // And for a conversation with no process, Claude Code's own word
              // about the turn it was left in: one that waited for the owner's
              // answer waits for it still.
              if (_lastTurn(words) case final turn?)
                TextSpan(text: ' · $turn', style: quiet),
              // And for a tab that shows conversations, the word its row says:
              // stopped, or in a conversation nobody can name. In its list it
              // is just the list.
              if (session.viewer case final viewer?)
                if (viewerWord(words, viewer) case final word?)
                  TextSpan(text: ' · $word', style: quiet),
              if (session.model case final model?) ...[
                const TextSpan(text: ' · '),
                sentenceAround(
                  words.sessionModel,
                  model,
                  valueStyle: TextStyle(color: cardLabelColour(theme)),
                ),
                if (_modelSource(words) case final source?)
                  TextSpan(text: ' ($source)', style: quiet),
              ],
            ],
          ),
          style: theme.textTheme.bodySmall,
        ),
        // What it is eating — a share of a core, memory, processes — right
        // under what it is, above what a job says of itself: «строка
        // с процентом, памятью и кол-вом процессов пуст будет выше detail»
        // (the owner, 2026-11-09). The row says the share and the processes
        // too; this is where the card answers first.
        if (_measurements(words) case final measurements?) ...[
          const SizedBox(height: _factGap),
          Text(
            measurements,
            key: const ValueKey('agent-card-load'),
            style: quiet,
          ),
        ],
        // The process and its terminal on a line of their own, «pid и ttys
        // отдельно одной строкой», under its load and above the detail too:
        // «подними pid и ttys выше detail» (the owner, 2026-11-09).
        if (_where(words) case final where?) ...[
          const SizedBox(height: _factGap),
          Text(where, key: const ValueKey('agent-card-where'), style: quiet),
        ],
        // The sessions it started, whose load the line above already counts:
        // they have no rows, and its own says only how many there are (task
        // 674). One that calls is said here alone.
        if (started case final started?) ...[
          const SizedBox(height: _factGap),
          Text(
            _startedSaid(words, started),
            key: const ValueKey('agent-card-started'),
            style: theme.textTheme.bodySmall,
          ),
        ],
        // Over what the session says of its work: that it has finished, and
        // where the owner is asked whether to end it (tasks 530 and 583).
        if (session.ending case final ending? when finished) ...[
          const SizedBox(height: _groupGap),
          _SaidFrame(
            frameKey: 'agent-card-finished',
            label: switch (ending.finishedNumber) {
              final number? => words.sessionFinishedItem(number),
              null => words.sessionFinishedAsked,
            },
            text: words.sessionEndAsks,
          ),
        ],
        // What the session says of its work, its task and its step, each in
        // a frame of the card's rule colour under its label, the field's
        // words under the console: «в карточке сессии показывай блоки Задача
        // и Сейчас вместо detail» (the owner's TODO.md, 2026-11-15). The
        // words are the session's, not the panel's, and the frame says so.
        if (_said(session, words, now) case final said when said.isNotEmpty)
          for (final (key, label, text) in said) ...[
            const SizedBox(height: _groupGap),
            _SaidFrame(frameKey: key, label: label(words), text: text),
          ]
        // What a background job says about itself, all of it, for a session
        // that says nothing of its own: before the summary took its place
        // the card's only words of a job's (the owner, 2026-11-06, «убери
        // detail из панели. в карточке обведи детали контуром»; «убери из
        // сводки detail, верни его в карточку»).
        else if (session.jobDetail case final detail?) ...[
          const SizedBox(height: _groupGap),
          _SaidFrame(frameKey: 'agent-card-job-detail', text: detail),
        ],
        // And the name Claude Code lost, for a session renamed in its window
        // before it went to the background: the row goes by that name in
        // yellow, and the card says why and what to type. Claude Code calls it
        // by the job's digits until a `/rename` inside the session writes the
        // name into the job.
        if (session.renameCommand case final command?) ...[
          const SizedBox(height: _groupGap),
          // Codex keeps every name it is given: the one it lacks is the
          // name «New Session» asked for and the window could not type.
          Text(
            session.vendor == AgentVendor.codex
                ? words.forgottenNameHowCodex
                : words.forgottenNameHow(session.jobId ?? session.name ?? ''),
            style: theme.textTheme.bodySmall,
          ),
          // A line of its own: the card is narrow, and a command broken
          // across two lines is one nobody types.
          _RenameCommand(
            command: command,
            onType: onTypeRename,
            tooltip: session.vendor == AgentVendor.codex
                ? words.forgottenNameTypeTerminalTooltip
                : words.forgottenNameTypeTooltip,
          ),
        ],
        // And how a stopped tab comes back, for an owner who pressed Ctrl+Z in
        // passing and then saw the word on its row. The owner asked on
        // 2026-10-16 whether the card should say it was Ctrl+Z; the helper
        // sees the state and not the signal, so it says «as after».
        if (session.viewer?.stopped ?? false) ...[
          const SizedBox(height: _groupGap),
          Text(words.viewerStoppedHow, style: theme.textTheme.bodySmall),
        ],
        // Who started a session the owner did not. The name alone would not
        // answer it — `bun` is a runtime and says nothing about whose daemon it
        // is running — so the path stands under it, the way a process's path
        // stands under its name.
        //
        // Its own group, with air above it: what the session is and what it runs
        // is one answer, who started it is another. By the owner's word
        // 2026-09-12.
        //
        // The name of the program is what the line is about, so it wears the
        // card's yellow and the words around it are left plain — the same
        // division the model above it and the session below it already make.
        //
        // A plugin of Claude Code is named as one, by its own name rather than
        // by the runtime it runs on: «started by bun» left the owner taking
        // claude-mem's sessions for Claude's own, by his word of 2026-10-19.
        if (session.parentName case final program?) ...[
          const SizedBox(height: _groupGap),
          Text.rich(
            sentenceAround(
              session.parentPlugin == null
                  ? words.startedByProgram
                  : words.startedByPlugin,
              session.parentPlugin ?? program,
              valueStyle: TextStyle(color: cardLabelColour(theme)),
            ),
            style: theme.textTheme.bodySmall,
          ),
          if (session.parentPath case final path?) _ElidedPath(path: path),
        ],
        // And the session this one came out of, which is the same question
        // asked of a session rather than of a program: a session started from
        // another has no terminal of its own, and until this line the card said
        // nothing at all about where it came from. The name and no more, by the
        // owner's word 2026-09-12 — it is the word that session's own row goes
        // by, and the row is on the same screen.
        //
        // The name is what the line is about, so it wears the card's yellow and
        // stands without quotation marks around it: the colour already tells it
        // from the words, and the marks were saying the same thing twice. The
        // owner's word, after he saw them drawn.
        //
        // The air belongs to whichever of the two lines comes first, so a
        // session with both keeps one group rather than opening a second.
        if (session.parentSessionName case final parent?) ...[
          SizedBox(height: session.parentName == null ? _groupGap : _factGap),
          Builder(
            builder: (context) => Text.rich(
              sentenceAround(
                words.startedFromSession,
                parent,
                valueStyle: TextStyle(color: cardLabelColour(theme)),
                valueSpan: sessionNameSpan(
                  context,
                  name: parent,
                  id: session.parentSessionId,
                  link: null,
                  style: theme.textTheme.bodySmall,
                  key: 'parent-session',
                ),
              ),
              style: theme.textTheme.bodySmall,
            ),
          ),
        ],
        // And the numbers are the third group: how long it has run, what it is
        // eating, which terminal it is in. The air is the group's rather than
        // the first line's, so a session with no starting time still keeps it.
        if (_tail(words, theme, quiet) case final tail
            when tail.isNotEmpty) ...[
          const SizedBox(height: _groupGap),
          ...tail,
        ],
      ],
    );
  }

  /// The numbers at the foot of the card, together because the air above them
  /// belongs to all three rather than to whichever one happens to be first.
  ///
  /// How long it has been waiting is not among them: the row the pointer is on
  /// says it at its right edge, and that is the number the owner reads the panel
  /// for. The card answers what the row cannot.
  List<Widget> _tail(
    AppLocalizations words,
    ThemeData theme,
    TextStyle? quiet,
  ) => _factsApart([
    // A conversation with no process has no numbers: when it was unloaded,
    // and the commands that bring it back, with its job or its thread.
    if (session.unloaded case final unloaded?) ...[
      if (unloaded.unloadedAt case final at?)
        Text(
          words.unloadedFor(
            formatDuration(words, _since(at, now)),
            _clockOrDay(words, at, now),
          ),
          style: quiet,
        ),
    ],
    // What it is doing, how long the conversation and the process have gone,
    // each how long and since when, a line each: «добавь туда время беседы и
    // процесса», then «строку "фоновая задача" (и другие) вместе с беседой и
    // процессом. добавь в ней время (сколько) и с какого времени. все три
    // отдельной строкой» (the owner, 2026-11-09). The state in the colour the
    // console's line of state says it in: «цвет "работает" такой же, как в
    // статусе». Since when at the left, how long at the right edge: «время
    // работы по шаблону: беседа с 10:49. а время 11 мин прижатым вправо».
    if (_livesState)
      _life(
        'agent-card-state',
        agentSessionStateLabel(words, session),
        agentSessionShownSince(session),
        words,
        switch (agentStateColour(
          agentSessionShownState(session),
          theme.brightness,
        )) {
          final colour? => quiet?.copyWith(color: colour),
          null => quiet,
        },
      ),
    if (decisions.isNotEmpty)
      Text(
        words.sessionDecisions(sessionDecisionsSaid(words, decisions)),
        key: const ValueKey('agent-card-decisions'),
        style: quiet?.copyWith(color: callingWords(theme.brightness)),
      ),
    if (session.conversationStartedAt case final since?)
      _life(
        'agent-card-conversation',
        words.sessionWordsConversation(
          words.cardSince(_clockOrDay(words, since, now)),
        ),
        null,
        words,
        quiet,
        lasted: since,
      ),
    if (session.startedAt case final since?)
      _life(
        'agent-card-process',
        words.sessionWordsProcess(
          words.cardSince(_clockOrDay(words, since, now)),
        ),
        null,
        words,
        quiet,
        lasted: since,
      ),
  ]);

  /// Whether what the session is doing stands among its lives, with its
  /// time, rather than on the first line: for a session with a process.
  bool get _livesState => session.unloaded == null && session.viewer == null;

  /// A line of the lives: [what] and since when at the left, keyed [key],
  /// and how long at the right edge, keyed `[key]-for`. The state says since
  /// when after its own word, [since]; the conversation and the process have
  /// it in their words already and give only what [lasted] from.
  Widget _life(
    String key,
    String what,
    DateTime? since,
    AppLocalizations words,
    TextStyle? style, {
    DateTime? lasted,
  }) {
    final from = lasted ?? since;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        Expanded(
          child: Text(
            [
              what,
              if (since != null)
                words.cardSince(_clockOrDay(words, since, now)),
            ].join(' '),
            key: ValueKey(key),
            style: style,
          ),
        ),
        if (from != null) ...[
          const SizedBox(width: 8),
          Text(
            formatDuration(words, _since(from, now)),
            key: ValueKey('$key-for'),
            style: style,
          ),
        ],
      ],
    );
  }

  String? _where(AppLocalizations words) {
    final parts = [
      if (session.pid case final pid?) words.pidLabel('$pid'),
      ?session.tty,
    ];
    return parts.isEmpty ? null : parts.join(' · ');
  }

  /// Claude Code's word about the last turn of a conversation it unloaded, in
  /// the owner's language. Nothing for a row that is a process, and nothing
  /// for a word this build does not know: a guess at it would be the card's
  /// word rather than Claude Code's.
  String? _lastTurn(AppLocalizations words) =>
      switch (session.unloaded?.jobState) {
        'done' => words.unloadedTurnDone,
        'blocked' => words.unloadedTurnBlocked,
        'failed' => words.unloadedTurnFailed,
        'working' => words.unloadedTurnWorking,
        _ => null,
      };

  /// Where the word about the model came from, in the owner's language. Nothing
  /// from a helper that sent a model without saying: the model is then shown as
  /// it stands, which is what every card did before the source existed.
  String? _modelSource(AppLocalizations words) => switch (session.modelSource) {
    ModelSource.reported => words.modelSourceReported,
    ModelSource.configured => words.modelSourceConfigured,
    null => null,
  };

  static String _startedSaid(AppLocalizations words, StartedSessions started) {
    final programs = [
      for (final (vendor, count) in started.programs.value)
        '${agentVendorToJson(vendor)} × $count',
    ];
    return [
      words.sessionStarted(programs.join(', ')),
      if (started.working > 0) words.sessionStartedWorking(started.working),
      if (started.calling > 0) words.sessionStartedCalling(started.calling),
    ].join(' · ');
  }

  String? _measurements(AppLocalizations words) {
    final parts = [
      if (session.cpuCores case final cores?)
        words.ofACore(formatCoreShare(cores)),
      if (session.memoryBytes case final memory?) formatBytes(words, memory),
      if (session.processCount case final count?)
        words.agentProcessCount(count),
    ];
    return parts.isEmpty ? null : parts.join(' · ');
  }
}

/// The end of a conversation's id, which tells it from its neighbours: the
/// last eight characters. A codex thread's id begins with the time it was
/// made, alike for threads of one day, and Claude Code's is random
/// throughout; a job's eight digits stand whole.
String shortConversationId(String id) =>
    id.length <= 8 ? id : id.substring(id.length - 8);

/// How long something has been running, counted from the snapshot's own moment
/// rather than from the machine's clock: the card is read beside numbers taken
/// at that moment, and two clocks in one card disagree by whatever the panel
/// waited.
Duration _since(DateTime moment, DateTime? now) {
  if (now == null) return Duration.zero;
  final age = now.difference(moment);
  return age.isNegative ? Duration.zero : age;
}

/// The day in front of the clock for anything that did not start today, by the
/// same rule the card in the main window follows.
/// What a run that stands [by] these reasons waits for, as
/// `loadCardStandsTill` names it: all of them, for it goes on once the last is
/// gone. The owner's hand lets go of every one.
String _standsTill(List<LoadPauseBy> by) => by.isEmpty
    ? 'place'
    : by.contains(LoadPauseBy.owner)
    ? LoadPauseBy.owner.name
    : by.map((why) => why.name).join('_');

String _clockOrDay(AppLocalizations words, DateTime moment, DateTime? now) {
  if (now == null) return formatClockTime(words, moment);
  final started = moment.toLocal();
  final reading = now.toLocal();
  final today =
      started.year == reading.year &&
      started.month == reading.month &&
      started.day == reading.day;
  return today
      ? formatClockTime(words, moment)
      : formatDayAndTime(words, moment);
}

/// How many lines of a card a path may take.
///
/// Four, by the owner's word, and settled after he watched the cutting at one
/// line and at two: at 246 points nearly every path fits in four and is then
/// read whole, which is worth more than the room. What does not fit even then
/// is cut by [elidedPath].
const int pathLines = 4;

/// A path too long for the room, cut in its middle.
///
/// Both ends of a path answer something: the tail says which `node` this is,
/// the head says where it lives. [TextOverflow.ellipsis] takes the tail, and
/// dropping components from the front reads as the same loss from the other
/// side — `/…/SkyLight.framework/Resources/WindowServer` leaves the owner
/// asking where that is. So components go from the middle, one at a time and
/// from whichever side is longer, until what is left fits.
///
/// Measured rather than guessed: [fits] is the caller's own measurement against
/// the width the card actually has. A last component that does not fit alone is
/// returned as it is — there the [Text] cuts it, and there is nothing better to
/// do.
String elidedPath(String path, bool Function(String) fits) {
  if (fits(path)) return path;
  final parts = path.split('/');
  if (parts.length < 3) return path;
  var head = parts.length ~/ 2;
  var tail = parts.length - head;
  while (head + tail > 2) {
    if (head > tail) {
      head -= 1;
    } else {
      tail -= 1;
    }
    final candidate = [
      ...parts.take(head),
      '…',
      ...parts.skip(parts.length - tail),
    ].join('/');
    if (fits(candidate)) return candidate;
  }
  return parts.last;
}

/// The path of a process, drawn in the room the card has for it.
/// The command that gives a session back the name Claude Code lost, or the
/// one codex never got: a link that types it in the app's console or
/// terminal where [onType] is given, and a button
/// beside it that copies it, for an owner who would rather type it where the
/// session is. The button says back that it copied.
class _RenameCommand extends StatelessWidget {
  const _RenameCommand({
    required this.command,
    required this.onType,
    required this.tooltip,
  });

  final String command;
  final VoidCallback? onType;

  /// What the link says it does: where it types the command.
  final String tooltip;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = theme.textTheme.bodySmall;
    final command = this.command;
    Text drawn(TextStyle? style) => Text(
      command,
      style: style,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
    return Row(
      children: [
        if (onType case final type?)
          Flexible(
            child: Tooltip(
              message: tooltip,
              child: MouseRegion(
                cursor: SystemMouseCursors.click,
                child: GestureDetector(
                  onTap: type,
                  // The hand over the words too: in a card's selection area
                  // a text wears the text cursor of its own ([linkCursor]).
                  child: linkCursor(
                    // In the command's own style rather than merged round
                    // it: a style the text names wins over the one around
                    // it, and the link read as plain text.
                    drawn(
                      style?.copyWith(
                        color: theme.colorScheme.primary,
                        decoration: TextDecoration.underline,
                        decorationColor: theme.colorScheme.primary,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          )
        else
          Flexible(child: drawn(style)),
        CopyButton(key: const Key('rename-copy'), text: command),
      ],
    );
  }
}

/// The button beside a command that copies it, and says back that it did for
/// a moment: the panel has no banner, and a press that changes nothing on the
/// screen reads as one that missed.
///
/// Copies [text], which may be more than the card shows beside it: a commit's
/// whole hash beside its short one.
/// The square a [CopyButton] takes, and the mark in it.
const copyButtonSize = 20.0;
const copyMarkSize = 14.0;

/// How far in from the button's edge the sheets of its mark are seen: the
/// air round the mark in the button, and the air round the sheets in the
/// mark, their outer edges at 19 of the sign's 168 from either side.
const copyMarkAir =
    (copyButtonSize - copyMarkSize) / 2 + copyMarkSize * 19 / 168;

class CopyButton extends StatefulWidget {
  const CopyButton({
    super.key,
    required this.text,
    this.tooltip,
    this.flushEnd = false,
  });

  final String text;

  /// Whether the button ends where its sheets are seen, so that a line which
  /// ends in it ends at the edge every other line of the card ends at, by
  /// the owner's word of 2026-11-09: «сделай, чтобы она выравнивалась
  /// не по невидимому краю кнопки, а по видимому краю значка». The square
  /// stands past it into the card's margin, drawn whole.
  final bool flushEnd;

  /// What the button says under the pointer; «Copy the command» when null.
  final String? tooltip;

  @override
  State<CopyButton> createState() => _CopyButtonState();
}

class _CopyButtonState extends State<CopyButton> {
  bool _copied = false;
  Timer? _copiedFade;

  @override
  void dispose() {
    _copiedFade?.cancel();
    super.dispose();
  }

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: widget.text));
    if (!mounted) return;
    _copiedFade?.cancel();
    setState(() => _copied = true);
    _copiedFade = Timer(const Duration(milliseconds: 1500), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    // The size of the card's other signs: the owner's word of 2026-11-06,
    // «кнопки копирования в буффер сделай побольше», after his word of
    // 2026-10-24, «сделай кнопку копирования меньше», had made it 16 points
    // with a mark of 10.
    final measure = WindowMeasure.of(context);
    final side = measure(copyButtonSize);
    final Widget button = SizedBox.square(
      dimension: side,
      child: IconButton(
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints(),
        onPressed: acted(
          const Act(OwnerAction.copyPress, what: ActOf.card),
          () => unawaited(_copy()),
        ),
        // Its own size: a mark does not read the button's icon size.
        icon: AgentMark(
          _copied ? AgentSign.tick : AgentSign.copy,
          color: cardQuietColour(Theme.of(context)),
          size: copyMarkSize,
        ),
      ),
    );
    return Tooltip(
      message:
          widget.tooltip ?? AppLocalizations.of(context)!.copyCommandTooltip,
      child: widget.flushEnd
          ? SizedBox(
              width: side - copyMarkAir * measure.scale,
              height: side,
              child: OverflowBox(
                alignment: AlignmentDirectional.centerStart,
                minWidth: side,
                maxWidth: side,
                child: button,
              ),
            )
          : button,
    );
  }
}

class _ElidedPath extends StatelessWidget {
  const _ElidedPath({required this.path});

  final String path;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = cardPathStyle(theme);
    return LayoutBuilder(
      builder: (context, constraints) => Text(
        elidedPath(path, (candidate) {
          final painter = TextPainter(
            text: TextSpan(text: candidate, style: style),
            maxLines: pathLines,
            textDirection: Directionality.of(context),
            textScaler: MediaQuery.textScalerOf(context),
          )..layout(maxWidth: constraints.maxWidth);
          final exceeded = painter.didExceedMaxLines;
          painter.dispose();
          return !exceeded;
        }),
        style: style,
        maxLines: pathLines,
        overflow: TextOverflow.ellipsis,
      ),
    );
  }
}

/// The vendor and where it works, with the shared prefix quieted rather than
/// cut.
///
/// Cutting it would make the line jump: the set of sessions changes every five
/// seconds, and one session started elsewhere would turn `my` into
/// `development/my` on every other row without anything about those rows having
/// changed. Quieting it says the same thing and holds still.
class _Directory extends StatelessWidget {
  const _Directory({required this.path, required this.commonRoot});

  final String path;
  final String commonRoot;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // The whole line is a path and goes in the card's quiet colour; the shared
    // root goes a step quieter still, so the part that tells one session from
    // another is the part that reads. Two steps rather than one because the
    // line lost the colour of plain text: the distinction had to survive that.
    final body = cardPathStyle(theme);
    final quiet = quieted(theme, body);
    final shared = path.startsWith(commonRoot) && commonRoot.isNotEmpty
        ? commonRoot
        : '';
    return Text.rich(
      TextSpan(
        children: [
          if (shared.isNotEmpty) TextSpan(text: shared, style: quiet),
          TextSpan(text: path.substring(shared.length), style: body),
        ],
      ),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
    );
  }
}

/// One process of a row's card, as the newest snapshot has it, and whether the
/// machine no longer has it. Its row is held under the pointer, so the card
/// outlives it — and then it says so instead of showing the last numbers it
/// happened to see, which would go stale where they stand and say nothing
/// about it.
typedef CardProcess = ({TopConsumer process, bool ended});

/// What the row of a process says when the pointer rests on it.
///
/// Mostly its name: the panel is 246 points wide and cuts «Google Chrome Helper
/// (Renderer)» in the middle. What else crosses the wire about a process is a
/// load and whose it is, and both are said here in full words rather than as a
/// number at the edge.
///
/// A row can stand for several processes of one program in one session, `node
/// ×3`, and its card then says what they share once and the rest of each one
/// on its own: the owner's word of 2026-11-06, «будем писать x3, а в карточке
/// отдельно по каждой».
class ConsumerHoverCard extends StatelessWidget {
  const ConsumerHoverCard({
    super.key,
    required this.processes,
    this.now,
    this.sessionIsGone = false,
    this.link,
    this.sessionId,
  }) : assert(processes.length > 0);

  /// The processes of the row, in the row's order: one, or the several of one
  /// program in one session the row counts.
  final List<CardProcess> processes;

  /// The way to the row of the session the process came out of: its name as
  /// [sessionNameSpan] says it.
  final SessionRowLink? link;

  /// The moment the snapshot was taken, so an age here counts from the same
  /// clock the numbers beside it were read with.
  final DateTime? now;

  /// Whether the session this process came out of is no longer one of the
  /// sessions on screen. Answered by the panel, which holds both lists, rather
  /// than by the helper: the process carries which session claimed it, and
  /// whether that session is still there is a fact the panel already has.
  final bool sessionIsGone;

  /// The row the session's name links to, as the panel found it; the id the
  /// process carries when null. The two part when the session the helper
  /// filed the process under has left the panel and its conversation goes on
  /// under its name in another row: see the panel's `_sessionOfProcess`.
  final String? sessionId;

  TopConsumer get _lead => processes.first.process;

  /// What every process of the row says alike, and nothing when one of them
  /// says otherwise: said once above them, or by each under its own.
  T? _shared<T>(T? Function(TopConsumer process) fact) {
    final first = fact(_lead);
    for (final (:process, ended: _) in processes.skip(1)) {
      if (fact(process) != first) return null;
    }
    return first;
  }

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final quiet = theme.textTheme.bodySmall?.copyWith(
      color: cardQuietColour(theme),
    );
    // The card's own yellow, the one word of a line that says where a process
    // came from: whose it is, and whose session it came out of.
    final label = cardLabelColour(theme);
    final several = processes.length > 1;
    final parent = _shared((process) => process.parentName);
    return HoverCardSurface(
      children: [
        if (several)
          // The count as the row has it, `×3`: low, small and in the yellow
          // the row says it in.
          Text.rich(
            TextSpan(
              children: [
                TextSpan(text: processNameOf(words, _lead)),
                WidgetSpan(
                  alignment: PlaceholderAlignment.baseline,
                  baseline: TextBaseline.alphabetic,
                  child: Padding(
                    padding: const EdgeInsetsDirectional.only(start: 1),
                    child: Subscript(
                      '×${processes.length}',
                      style: theme.textTheme.titleSmall?.copyWith(
                        color: flaggedColour(theme),
                      ),
                      beside: theme.textTheme.titleSmall,
                    ),
                  ),
                ),
              ],
            ),
            style: theme.textTheme.titleSmall,
          )
        else
          Text(processNameOf(words, _lead), style: theme.textTheme.titleSmall),
        // The path answers what the name cannot: which `node` this is. A row
        // without one is a process whose executable could not be resolved, and
        // an empty line would say that worse than no line at all. Right under
        // the name, the way a session's directory stands under its own.
        if (_shared((process) => process.programPath) case final path?)
          _ElidedPath(path: path),
        const SizedBox(height: _groupGap),
        // Where the process came from, all on one line: whose it is, what ran
        // it, and whose work it was. One question with three answers to it, so
        // one line, divided the way the card divides parts of a line everywhere
        // else — the owner's word 2026-09-12, and the same shape the card of a
        // session now has.
        //
        // The session is the part he reads to know which window to go to. A
        // process nobody claimed says nothing about one, rather than leaving an
        // empty place that raises the question.
        Text.rich(
          TextSpan(
            children: [
              _whose(words, label, parent),
              if (_lead.sessionName case final name?) ...[
                const TextSpan(text: ' · '),
                _session(context, words, name, label),
              ],
            ],
          ),
          style: theme.textTheme.bodySmall,
        ),
        // What the row's quiet word means, said whole: the word is all the row
        // has room for, and the card is where the owner asks what it is. A
        // build daemon is waited for by the next build, whoever its parent is.
        if (_lead.buildDaemon != null || _lead.orphaned) ...[
          const SizedBox(height: _factGap),
          Text(
            _lead.buildDaemon != null
                ? words.processBuildDaemonFact
                : keysAreLinux
                ? words.processOrphanedFactLinux
                : words.processOrphanedFact,
            style: quiet,
          ),
        ],
        // Why the row has no stop: one process the helper never stops is
        // enough, and the row says the first one's reason (task 535).
        if (processes
                .where((shown) => !shown.ended)
                .map((shown) => shown.process.stopProtection)
                .nonNulls
                .firstOrNull
            case final protection?) ...[
          const SizedBox(height: _factGap),
          Text(switch (protection) {
            StopProtection.saqlume => words.processNeverStoppedSaqlume,
            StopProtection.helper => words.processNeverStoppedHelper,
            StopProtection.terminal => words.processNeverStoppedTerminal,
            StopProtection.service => words.processNeverStoppedService,
          }, style: quiet),
        ],
        // The numbers are their own group, the way they are in the card of a
        // session: what the process is, where it came from and what it is doing
        // are three answers, and the air says so. The owner's word 2026-09-12.
        // Several processes are a group each: the numbers of one are not the
        // numbers of the next. A process's own two lines stand with no air
        // between them, so the air marks where one process ends — the owner's
        // word of 2026-11-06, «между pid и работает убери пробел, чтобы ряды
        // процессов сразу было видно».
        for (final (:process, :ended) in processes) ...[
          const SizedBox(height: _groupGap),
          if (several) ...[
            Text(
              _pidAnd(
                words,
                process,
                ended ? words.processEnded : _load(words, process),
              ),
              style: quiet,
            ),
            if (!ended)
              if (_running(words, process, startedFrom: parent == null)
                  case final running?)
                Text(running, style: quiet),
          ] else if (ended)
            Text(words.processEnded, style: quiet)
          else
            ..._factsApart([
              Text(_load(words, process), style: quiet),
              if (_age(words, process) case final age?) Text(age, style: quiet),
            ]),
        ],
      ],
    );
  }

  /// Whose the process is and what started it: one line, because together they
  /// answer one question — where this came from. [parent] is what started
  /// every process of the row, and nothing when they were started from
  /// different ones: each then says its own.
  TextSpan _whose(AppLocalizations words, Color originColour, String? parent) {
    final origin = switch (_lead.origin) {
      ProcessOrigin.owner => words.originYours,
      ProcessOrigin.system => words.originSystem,
    };
    return TextSpan(
      children: [
        TextSpan(
          text: origin,
          style: TextStyle(color: originColour),
        ),
        if (parent != null) TextSpan(text: ' · ${words.startedFrom(parent)}'),
      ],
    );
  }

  /// Which session the process came out of: the name in the card's yellow and
  /// the words around it plain, without quotation marks. The name is what the
  /// line is about — the same division the card of a session makes in every
  /// line of its own that carries a name, and the owner asked for one way
  /// rather than two, 2026-09-12. The marks went with the colour: they were
  /// telling the name from the words a second time.
  ///
  /// The sentence is cut around the name by [sentenceAround], which is where the
  /// reason for cutting rather than assembling is written down.
  TextSpan _session(
    BuildContext context,
    AppLocalizations words,
    String name,
    Color label,
  ) => sentenceAround(
    sessionIsGone ? words.fromSessionThatIsGone : words.inSession,
    name,
    valueStyle: TextStyle(color: label),
    valueSpan: sessionNameSpan(
      context,
      name: name,
      id: sessionId ?? _lead.sessionId,
      link: link,
      live: !sessionIsGone,
      style: Theme.of(context).textTheme.bodySmall,
      key: 'process-session',
    ),
  );

  /// Both axes of the load. The panel draws a memory chart and named nobody in
  /// it; this is the other half of «who is eating the machine».
  String _load(AppLocalizations words, TopConsumer process) {
    final cores = words.ofACore(formatCoreShare(process.cpuCores));
    final memory = process.residentBytes;
    return memory == null ? cores : '$cores · ${formatBytes(words, memory)}';
  }

  /// One process of several, first by which it is: its pid is what tells it
  /// from the others, so it leads the line rather than ending another.
  String _pidAnd(AppLocalizations words, TopConsumer process, String rest) =>
      process.pid == null
      ? rest
      : '${words.pidLabel('${process.pid}')} · $rest';

  /// How long one process of several has been running, and what started it
  /// when the processes of the row were started from different ones.
  String? _running(
    AppLocalizations words,
    TopConsumer process, {
    required bool startedFrom,
  }) {
    final startedAt = process.startedAt;
    final running = startedAt == null
        ? null
        : words.runningFor(
            formatDuration(words, _since(startedAt, now)),
            _clockOrDay(words, startedAt, now),
          );
    final parent = startedFrom ? process.parentName : null;
    final from = parent == null ? null : words.startedFrom(parent);
    return switch ((running, from)) {
      (final running?, final from?) => '$running · $from',
      (final running?, null) => running,
      (null, final from?) => from,
      (null, null) => null,
    };
  }

  /// How long it has been running and which process it is. Nothing at all from
  /// a helper too old to say either.
  String? _age(AppLocalizations words, TopConsumer process) {
    final pid = process.pid == null ? null : words.pidLabel('${process.pid}');
    final startedAt = process.startedAt;
    if (startedAt == null) return pid;
    final running = words.runningFor(
      formatDuration(words, _since(startedAt, now)),
      _clockOrDay(words, startedAt, now),
    );
    return pid == null ? running : '$running · $pid';
  }
}

/// What the line of a pinned program with nothing of it running says when the
/// pointer rests on it.
///
/// The line has no process behind it, so there is nothing to say about a load
/// or whose it is: only the name and why it stands there. The card exists for
/// its button — the pin that put the line in the list is the way back out, and
/// since 2026-10-19 a row's buttons are in its card rather than on the row.
class PinnedProgramHoverCard extends StatelessWidget {
  const PinnedProgramHoverCard({super.key, required this.program});

  final String program;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    return HoverCardSurface(
      children: [
        Text(program, style: theme.textTheme.titleSmall),
        const SizedBox(height: _groupGap),
        Text(
          words.cardPinnedNotRunning,
          style: theme.textTheme.bodySmall?.copyWith(
            color: cardQuietColour(theme),
          ),
        ),
      ],
    );
  }
}

/// The card of a section of the Agents block: its sign and its whole name,
/// the folder it stands for, how many it holds, and the set of colours while
/// the owner picks one. Its buttons are the section's, along the card's edge:
/// his word of 2026-10-23, «оставь плюс на заголовке, остальное в карточку».
/// See `docs/records/2026-10-23-section-card-design.md`.
class SectionHoverCard extends StatelessWidget {
  const SectionHoverCard({
    super.key,
    required this.label,
    required this.count,
    this.mark,
    this.folder,
    this.terminals = false,
    this.hidden = false,
    this.picker,
    this.tint,
    this.ground,
  });

  /// The section's name, which its heading may cut.
  final String label;

  /// How many sessions it holds, or terminals for [terminals].
  final int count;

  /// The sign its heading wears before the name.
  final Widget? mark;

  /// The folder it stands for, or the one a section of his lives in.
  final String? folder;

  /// Whether it is the section of the window's terminals.
  final bool terminals;

  /// Whether the owner hid it.
  final bool hidden;

  /// The set of colours, while it is open.
  final Widget? picker;

  /// The section's colour, which the card's quiet words lean to, and the
  /// ground it stands on: see [cardTheme] and [HoverCardSurface.ground].
  final Color? tint;
  final Color? ground;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = cardTheme(Theme.of(context), tint);
    return Theme(
      data: theme,
      child: HoverCardSurface(
        ground: ground,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (mark case final mark?) ...[
                SizedBox(width: 14, child: mark),
                const SizedBox(width: 6),
              ],
              Flexible(
                child: Text(
                  label,
                  style: theme.textTheme.titleSmall,
                  maxLines: pathLines,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          if (folder case final folder?)
            Text(
              folder,
              style: cardPathStyle(theme),
              maxLines: pathLines,
              overflow: TextOverflow.ellipsis,
            ),
          const SizedBox(height: _groupGap),
          ..._factsApart([
            Text(
              terminals
                  ? words.sectionCardTerminals(count)
                  : words.sectionCardSessions(count),
              style: theme.textTheme.bodySmall,
            ),
            if (hidden)
              Text(words.sectionCardHidden, style: theme.textTheme.bodySmall),
          ]),
          if (picker case final picker?) ...[
            const SizedBox(height: _groupGap),
            picker,
          ],
        ],
      ),
    );
  }
}

/// What the row of a window's terminal says when the pointer rests on it: its
/// folder whole, which the row cuts; the shell, and the project and branch
/// the folder is in; what the shell runs and for how long, or that it waits;
/// the command that ran last; when it was opened and how many commands the
/// project's history holds. Its buttons — another terminal here, the folder
/// in the Finder, and the bin — stand along the edge, as a session's do. The
/// owner's word of 2026-10-22: «делай».
class TerminalHoverCard extends StatelessWidget {
  const TerminalHoverCard({
    super.key,
    required this.terminal,
    required this.now,
    this.tint,
  });

  final TerminalRow terminal;
  final DateTime now;

  /// The colour of the section the terminal's row stands in.
  final Color? tint;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = cardTheme(Theme.of(context), tint);
    final quiet = theme.textTheme.bodySmall?.copyWith(
      color: cardQuietColour(theme),
    );
    final label = TextStyle(color: cardLabelColour(theme));
    final facts = terminal.facts;
    final running = terminal.running;
    return Theme(
      data: theme,
      child: HoverCardSurface(
        children: [
          // Its name is its folder, which the row cuts: here it is whole.
          Text(
            terminal.name,
            style: theme.textTheme.titleSmall,
            maxLines: pathLines,
            overflow: TextOverflow.ellipsis,
          ),
          // A routine's says its title there.
          if (!namedByFolder(terminal))
            Text(
              terminal.folder,
              style: quiet,
              maxLines: pathLines,
              overflow: TextOverflow.ellipsis,
            ),
          if (facts != null) ...[
            const SizedBox(height: _groupGap),
            Text.rich(
              TextSpan(
                children: [
                  TextSpan(text: facts.shell),
                  if (facts.project case final project?) ...[
                    const TextSpan(text: ' · '),
                    sentenceAround(
                      words.terminalCardProject,
                      project,
                      valueStyle: label,
                    ),
                  ],
                  if (facts.branch case final branch?) ...[
                    const TextSpan(text: ' · '),
                    sentenceAround(
                      words.terminalCardBranch,
                      branch,
                      valueStyle: label,
                    ),
                  ],
                ],
              ),
              style: theme.textTheme.bodySmall,
            ),
          ],
          const SizedBox(height: _groupGap),
          ..._factsApart([
            switch ((running, facts?.runningSince)) {
              (final running?, final since?) => Text.rich(
                sentenceAround(
                  (command) => words.terminalCardRunning(
                    command,
                    formatDuration(words, _since(since, now)),
                  ),
                  running,
                  valueStyle: label,
                ),
                style: theme.textTheme.bodySmall,
              ),
              (final running?, null) => Text.rich(
                sentenceAround(
                  words.terminalCardRunningNow,
                  running,
                  valueStyle: label,
                ),
                style: theme.textTheme.bodySmall,
              ),
              (null, _) when terminal.asleep => Text(
                words.terminalCardAsleep,
                style: quiet,
              ),
              (null, _) => Text(words.terminalCardAtPrompt, style: quiet),
            },
            if (facts?.last case final last?) _last(words, theme, quiet, last),
          ]),
          if (facts != null) ...[
            const SizedBox(height: _groupGap),
            ..._factsApart([
              if (facts.openedAt case final opened?)
                Text(
                  words.terminalCardOpened(
                    formatDuration(words, _since(opened, now)),
                    _clockOrDay(words, opened, now),
                  ),
                  style: quiet,
                ),
              if (facts.commands case final commands? when commands > 0)
                Text(words.terminalCardCommands(commands), style: quiet),
            ]),
          ],
        ],
      ),
    );
  }

  /// The command that ran last, in the quiet colour, and its status in red
  /// when it failed: a line read for whether it worked.
  Widget _last(
    AppLocalizations words,
    ThemeData theme,
    TextStyle? quiet,
    ({String command, int? status, DateTime endedAt}) last,
  ) => Text.rich(
    TextSpan(
      children: [
        if (last.command.isNotEmpty)
          TextSpan(text: words.terminalCardLast(last.command)),
        if (last.status case final status?) ...[
          if (last.command.isNotEmpty) const TextSpan(text: ' · '),
          TextSpan(
            text: words.terminalCardStatus(status),
            style: status == 0
                ? null
                : TextStyle(color: theme.colorScheme.error),
          ),
        ],
        if (last.command.isNotEmpty || last.status != null)
          const TextSpan(text: ' · '),
        TextSpan(
          text: words.terminalCardEnded(
            formatDuration(words, _since(last.endedAt, now)),
            _clockOrDay(words, last.endedAt, now),
          ),
        ),
      ],
    ),
    style: quiet,
    maxLines: 3,
    overflow: TextOverflow.ellipsis,
  );
}

/// What the row of a phone says when the pointer rests on it.
///
/// The row is a name, how the phone is reached and a button: at 197 points of
/// room an address in it wrapped onto a second line, and with an age under it
/// one phone took three. So the address and the serial are here, where a card
/// is as wide as it needs to be — the same bargain the rows of processes and
/// sessions made first.
///
/// Built from whichever of the two the panel found under the pointer: a device
/// the adb server sees, or an address it remembers. Both are the same phone
/// under two names — on the cable the server calls it by its serial, on the
/// network by its address — which is why the card takes one or the other rather
/// than a phone with both.
class DeviceHoverCard extends StatelessWidget {
  const DeviceHoverCard({
    super.key,
    required this.device,
    this.lease,
    this.waiting = const [],
    this.journal = const [],
    this.holderLink,
  }) : remembered = null,
       now = null,
       stoppedAvd = null;

  const DeviceHoverCard.remembered({
    super.key,
    required RememberedAdbAddress this.remembered,
    required this.now,
    this.lease,
    this.waiting = const [],
    this.journal = const [],
    this.holderLink,
  }) : device = null,
       stoppedAvd = null;

  /// The card of a leased AVD no emulator runs: its name, «emulator ·
  /// stopped», and the lease. See `StoppedEmulatorOnRow`.
  const DeviceHoverCard.stopped({
    super.key,
    required String this.stoppedAvd,
    this.lease,
    this.waiting = const [],
    this.journal = const [],
    this.holderLink,
  }) : device = null,
       remembered = null,
       now = null;

  final AdbDevice? device;
  final RememberedAdbAddress? remembered;

  /// The AVD of a stopped emulator, `Medium_Phone_API_36.1`, for the card of
  /// its row.
  final String? stoppedAvd;

  /// Who holds the phone, and nothing for a free one. See [LeaseFacts].
  final DeviceLease? lease;

  /// Who waits for it while nobody holds it: it is not there, and any one of
  /// several will do for them (task 549).
  final List<LeaseWaiterView> waiting;

  /// What was done to this phone with no lease on it, newest first; the card
  /// shows the newest few. See [LeaseJournal].
  final List<DeviceLeaseJournalEntry> journal;

  /// The way to the row of the session holding the phone: see [LeaseFacts].
  final SessionRowLink? holderLink;

  /// The moment the panel is drawing, for the age of a remembered address. An
  /// address is a promise that ages: yesterday's may belong to another phone
  /// today, so the age is shown rather than implied.
  final DateTime? now;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final name =
        device?.name ??
        remembered?.name ??
        stoppedAvd?.replaceAll('_', ' ') ??
        '';
    // An emulator is the build's, and the build answers «Google» for every
    // AVD: the maker would stand before a name that is no phone of theirs.
    final maker = (device?.isEmulator ?? false)
        ? null
        : device?.manufacturer ?? remembered?.manufacturer;
    // What names the phone: the serial printed on it, and where it answers. It
    // goes under the name in the card's quiet colour, where a process keeps its
    // path and a session its directory — it answers the same question, which of
    // them this is.
    //
    // Both, and in that order, because they answer it over different lengths of
    // time. Two phones of one model differ only by the serial, and the block's
    // row shows the end of it when they meet; the address is where this one is
    // today, which is what a press connects to. A set rather than a list: on the
    // cable the two are the same string, and the card would be saying it twice.
    final identity = <String>{
      if (device case final device?) ...[
        ?device.avdName,
        ?device.phoneSerial,
        device.address ?? device.serial,
      ],
      if (remembered case final remembered?) ...[
        remembered.serial,
        remembered.address,
      ],
      ?stoppedAvd,
    }..remove(name);
    return HoverCardSurface(
      children: [
        Text(
          _withMaker(maker, name),
          style: theme.textTheme.titleSmall,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        // Nothing when the name is already those words: a phone the server
        // prints no model for goes by its serial, and a card saying it twice
        // says nothing the second time.
        //
        // In the style a path wears here — quiet, a step smaller — because it
        // answers the same question a path does: which of them this is. By the
        // owner's rule of 2026-09-12, one quiet per card rather than two.
        if (identity.isNotEmpty)
          Text(identity.join(' · '), style: cardPathStyle(theme)),
        const SizedBox(height: _groupGap),
        Text(_state(words), style: theme.textTheme.bodySmall),
        if (_what(words, name) case final what?)
          Text(what, style: theme.textTheme.bodySmall),
        if (lease case final lease?)
          LeaseFacts(lease, link: holderLink)
        else if (LeaseWaiting.shows(waiting))
          Padding(
            padding: const EdgeInsets.only(top: _groupGap),
            child: LeaseWaiting(waiting, link: holderLink),
          ),
        if (journal.isNotEmpty) LeaseJournal(journal, link: holderLink),
      ],
    );
  }

  /// What the phone is: the model the server prints and the Android it runs —
  /// by the owner's word of 2026-10-14, «берём имя и версию». One question,
  /// one line, the way the card of an iPhone says its model and its iOS. Its
  /// own line rather than the end of the one above: that one says how the
  /// phone is reached and whether it answers, which changes while the card is
  /// open, and this does not.
  ///
  /// No model where the heading already is the model — a phone that gave no
  /// name of its own — and nothing at all for a phone that said nothing and
  /// whose model is already the heading.
  String? _what(AppLocalizations words, String name) {
    final model = device?.model ?? remembered?.model;
    final release = device?.androidRelease ?? remembered?.androidRelease;
    final sdk = device?.androidSdk ?? remembered?.androidSdk;
    final parts = [
      if (model != null && model != name) model,
      if (release != null) words.deviceAndroidVersion(release),
      if (sdk != null) words.deviceAndroidApi('$sdk'),
    ];
    return parts.isEmpty ? null : parts.join(' · ');
  }

  /// The phone as it is named aloud: who made it, then the name — by the
  /// owner's word of 2026-10-14, «в устройствах у Андроидов хорошо бы
  /// в карточке писать вендора». A model alone can say nothing to a person:
  /// «24117RN76O» stood in his block as a phone's whole name. The maker is
  /// said here only, and not on the row — his word of the same day: «вендора
  /// только в карточку».
  ///
  /// The maker as the phone says it, with its first letter raised — Samsung
  /// answers «samsung», and this line is a name. Nothing more is done to it:
  /// no table of makers ships anywhere. And no maker where the name already
  /// begins with it, or the line says it twice.
  static String _withMaker(String? maker, String name) {
    if (maker == null || maker.isEmpty) return name;
    if (name.toLowerCase().startsWith(maker.toLowerCase())) return name;
    return '${maker[0].toUpperCase()}${maker.substring(1)} $name';
  }

  /// How the phone is reached and what state it is in, on one line: one
  /// question — what am I looking at — so one line, the way the card of a
  /// session says vendor, state and model together.
  ///
  /// For a remembered address the state is its age: what the panel knows about
  /// a phone it cannot see is when it last answered.
  String _state(AppLocalizations words) {
    if (device case final device?) {
      final link = deviceLinkLabel(words, device);
      final state = device.state == AdbDeviceState.device
          ? words.deviceStateReady
          : deviceDetailLabel(words, device);
      return '$link · $state';
    }
    if (stoppedAvd != null) {
      return '${words.deviceLinkEmulator} · ${words.deviceStateStopped}';
    }
    final age = formatAge(words, _since(remembered!.rememberedAt, now));
    return '${words.deviceLinkWasWifi} · $age';
  }
}

/// What the row of an iOS device says when the pointer rests on it.
///
/// A card of its own rather than a third shape of [DeviceHoverCard]: an iPhone
/// and an Android phone answer «which of them is this» with different things —
/// one has a name its owner gave it and a UDID it cannot change, the other a
/// model, a serial and an address it keeps losing — and a card holding both
/// vocabularies would be two cards sharing a build method.
///
/// The row is a name and a mark, so everything else is here: the UDID under the
/// name, where a process keeps its path, and on one line how it is attached,
/// what it is and which iOS it runs. The phone says all three itself; nothing
/// here is assembled from a table.
///
/// Built from whichever of the three the panel found under the pointer, the
/// way [DeviceHoverCard] is: a phone `usbmuxd` has attached, one the helper
/// remembers — and then the first word is that it is not attached — or a
/// simulator, leased like a phone since 2026-11-06, whose first words are
/// that it is one and whether it runs.
class IosDeviceHoverCard extends StatelessWidget {
  const IosDeviceHoverCard({
    super.key,
    required IosDevice this.device,
    this.lease,
    this.waiting = const [],
    this.journal = const [],
    this.holderLink,
  }) : remembered = null,
       simulator = null;

  const IosDeviceHoverCard.remembered({
    super.key,
    required RememberedIosDevice this.remembered,
    this.lease,
    this.waiting = const [],
    this.journal = const [],
    this.holderLink,
  }) : device = null,
       simulator = null;

  const IosDeviceHoverCard.simulator({
    super.key,
    required IosSimulator this.simulator,
    this.lease,
    this.waiting = const [],
    this.journal = const [],
    this.holderLink,
  }) : device = null,
       remembered = null;

  final IosDevice? device;
  final RememberedIosDevice? remembered;
  final IosSimulator? simulator;

  /// Who holds the phone, and nothing for a free one. See [LeaseFacts].
  final DeviceLease? lease;

  /// Who waits for it while nobody holds it: it is not there, and any one of
  /// several will do for them (task 549).
  final List<LeaseWaiterView> waiting;

  /// What was done to this phone with no lease on it, newest first; the card
  /// shows the newest few. See [LeaseJournal].
  final List<DeviceLeaseJournalEntry> journal;

  /// The way to the row of the session holding the phone: see [LeaseFacts].
  final SessionRowLink? holderLink;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final udid = device?.udid ?? remembered?.udid ?? simulator!.udid;
    final name = device?.name ?? remembered?.name ?? simulator?.name;
    return HoverCardSurface(
      children: [
        Text(
          name ?? udid,
          style: theme.textTheme.titleSmall,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        // Nothing when the UDID is already the name: a phone that would not say
        // what it is called goes by it, and a card repeating it says nothing.
        if (name != null) Text(udid, style: cardPathStyle(theme)),
        const SizedBox(height: _groupGap),
        Text(_state(words), style: theme.textTheme.bodySmall),
        if (_xcode(words) case final said?)
          Text(said, style: theme.textTheme.bodySmall),
        if (lease case final lease?)
          LeaseFacts(lease, link: holderLink)
        else if (LeaseWaiting.shows(waiting))
          Padding(
            padding: const EdgeInsets.only(top: _groupGap),
            child: LeaseWaiting(waiting, link: holderLink),
          ),
        if (journal.isNotEmpty) LeaseJournal(journal, link: holderLink),
      ],
    );
  }

  /// What Xcode says, as `flutter run` would act on it — by the owner's word
  /// of 2026-09-26, the thing the row is for. Nothing without Xcode.
  String? _xcode(AppLocalizations words) {
    return switch ((device?.xcode ?? remembered?.xcode)?.readiness) {
      XcodeReadiness.ready => words.xcodeReady,
      XcodeReadiness.unpaired => words.xcodeUnpaired,
      XcodeReadiness.developerMode => words.xcodeDeveloperMode,
      XcodeReadiness.unreachable => words.xcodeUnreachable,
      XcodeReadiness.unlisted => words.xcodeUnlisted,
      null => null,
    };
  }

  /// How it is attached, what it is and which iOS it runs — one question, one
  /// line, as everywhere else in this panel. A device that gave nothing leaves
  /// only the first of the three, which is still an answer.
  String _state(AppLocalizations words) {
    if (simulator case final simulator?) {
      return [
        words.deviceLinkSimulator,
        simulator.booted ? words.deviceStateReady : words.deviceStateStopped,
        words.deviceSystemVersion(simulator.systemVersion),
      ].join(' · ');
    }
    final device = this.device;
    final remembered = this.remembered;
    return [
      if (device != null)
        switch (device.link) {
          IosDeviceLink.usb => words.deviceLinkCable,
          IosDeviceLink.network => words.deviceLinkWifi,
          _ => words.deviceStateReady,
        }
      else
        words.deviceStateNotAttached,
      ?(device?.model ?? remembered?.model),
      // Through the catalogue like every other word the owner reads, even
      // though every language spells it the same: it is a word on his screen,
      // and the guard that keeps them all in one place does not make
      // exceptions for the ones that happen to agree.
      if ((device?.systemVersion ?? remembered?.systemVersion)
          case final version?)
        words.deviceSystemVersion(version),
    ].join(' · ');
  }
}

/// What the row of a leased phone no list has says when the pointer rests on
/// it: the identity the lease goes by, that the phone is not attached, and
/// the lease. See `LeasedOnRow`.
///
/// A card of its own rather than a fourth shape of [DeviceHoverCard] or a
/// third of [IosDeviceHoverCard]: the lease is all the panel knows of this
/// phone, the same on either platform, and neither card has anything else to
/// add. [lease] is the one the snapshot has now, and nothing once it ended
/// under the pointer.
class LeasedDeviceHoverCard extends StatelessWidget {
  const LeasedDeviceHoverCard({
    super.key,
    required this.device,
    this.title,
    this.off = false,
    this.lease,
    this.waiting = const [],
    this.journal = const [],
    this.holderLink,
  });

  /// The phone's identity — `ro.serialno` or the UDID.
  final String device;

  /// The phone's name as the lease gives it — see [DeviceLease.title]. With
  /// it the card is headed by the name and says the identity under it.
  final String? title;

  /// See [DeviceQueue.off].
  final bool off;

  /// Who holds the phone, and nothing for one released under the pointer.
  /// See [LeaseFacts].
  final DeviceLease? lease;

  /// Who waits for it while nobody holds it: it is not there, and any one of
  /// several will do for them (task 549).
  final List<LeaseWaiterView> waiting;

  /// What was done to this phone with no lease on it, newest first. See
  /// [LeaseJournal].
  final List<DeviceLeaseJournalEntry> journal;

  /// The way to the row of the session holding the phone: see [LeaseFacts].
  final SessionRowLink? holderLink;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    return HoverCardSurface(
      children: [
        Text(
          title ?? device,
          style: theme.textTheme.titleSmall,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        if (title != null) Text(device, style: theme.textTheme.bodySmall),
        const SizedBox(height: _groupGap),
        Text(
          off ? words.deviceStateStopped : words.deviceStateNotAttached,
          style: theme.textTheme.bodySmall,
        ),
        if (lease case final lease?)
          LeaseFacts(lease, link: holderLink)
        else if (LeaseWaiting.shows(waiting))
          Padding(
            padding: const EdgeInsets.only(top: _groupGap),
            child: LeaseWaiting(waiting, link: holderLink),
          ),
        if (journal.isNotEmpty) LeaseJournal(journal, link: holderLink),
      ],
    );
  }
}

/// The card of a phone in the block of the device queues: what it is, who
/// holds it or that it is not there, and who waits for it until when. Nothing of how the phone is
/// reached: the helper is asked that only while the devices block is on screen.
class DeviceQueueHoverCard extends StatelessWidget {
  const DeviceQueueHoverCard(
    DeviceLease this.lease, {
    super.key,
    this.link,
    this.projectOf,
  }) : queue = null;

  const DeviceQueueHoverCard.away(
    DeviceQueue this.queue, {
    super.key,
    this.link,
    this.projectOf,
  }) : lease = null;

  /// The lease of a held phone, or the line for one that is not there.
  final DeviceLease? lease;
  final DeviceQueue? queue;

  /// See [LeaseFacts.projectOf].
  final String? Function(SessionHolder session)? projectOf;

  /// The way to the rows of the sessions: see [LeaseFacts].
  final SessionRowLink? link;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final device = lease?.device ?? queue!.device;
    final title = lease?.title ?? queue?.title;
    return HoverCardSurface(
      children: [
        Text(
          title ?? device,
          style: theme.textTheme.titleSmall,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        if (title != null) Text(device, style: cardPathStyle(theme)),
        if (lease case final lease?)
          LeaseFacts(lease, link: link, terms: true, projectOf: projectOf),
        if (queue case final queue?) ...[
          const SizedBox(height: _groupGap),
          Text(
            queue.off ? words.deviceStateStopped : words.deviceStateNotAttached,
            style: theme.textTheme.bodySmall,
          ),
          if (LeaseWaiting.shows(queue.waiting))
            LeaseWaiting(
              queue.waiting,
              link: link,
              terms: true,
              projectOf: projectOf,
            ),
        ],
      ],
    );
  }
}

/// Who waits for a device, on its card: by name on one line, or each on a line
/// of its own.
class LeaseWaiting extends StatelessWidget {
  const LeaseWaiting(
    this.line, {
    super.key,
    this.link,
    this.terms = false,
    this.projectOf,
  });

  final List<LeaseWaiterView> line;

  /// As [LeaseFacts.link], [LeaseFacts.terms] and [LeaseFacts.projectOf].
  final SessionRowLink? link;
  final bool terms;
  final String? Function(SessionHolder session)? projectOf;

  /// Whether [line] has anybody a card names. The owner is never in the line:
  /// his press takes a free phone and is answered «held» on a taken one, and
  /// never waits. One the helper put there all the same is not named by a word
  /// these cards do not have.
  static bool shows(List<LeaseWaiterView> line) =>
      line.any((waiter) => waiter.holder is SessionHolder);

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final style = theme.textTheme.bodySmall;
    final waiting = [
      for (final waiter in line)
        if (waiter.holder case final SessionHolder session)
          (
            name: leaseHolderName(words, session),
            id: session.rowId,
            live: session.live,
            until: waiter.until,
            among: waiter.among,
            project: _projectBeside(words, session, projectOf),
          ),
    ];
    // What else will do for one of them needs a line under its name.
    if (!terms && !waiting.any((each) => each.among.length > 1)) {
      return Text.rich(
        sentenceAround(
          words.leaseWaiting,
          waiting.map((each) => each.name).join(', '),
          valueSpan: sessionNamesSpan(
            context,
            [
              for (final each in waiting)
                (name: each.name, id: each.id, live: each.live),
            ],
            link: link,
            style: style,
            key: 'lease-waiting',
          ),
        ),
        style: style,
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(words.leaseWaitingTitle, style: style),
        for (final (index, each) in waiting.indexed) ...[
          Text.rich(
            sentenceAround(
              (who) => words.leaseWaitingUntil(
                index + 1,
                who,
                formatClockTimeAhead(words, each.until, now: clock.now()),
              ),
              each.name,
              valueStyle: TextStyle(color: sessionNameColour(context, each.id)),
              valueSpan: _inProject(
                sessionNameSpan(
                  context,
                  name: each.name,
                  id: each.id,
                  link: link,
                  live: each.live,
                  style: style,
                  key: 'lease-waiting',
                ),
                each.project,
              ),
            ),
            style: style,
          ),
          if (each.among.length > 1)
            Padding(
              padding: const EdgeInsets.only(left: 12),
              child: Text(
                words.leaseWaitingAnyOf(each.among.join(', ')),
                style: cardPathStyle(theme),
              ),
            ),
        ],
      ],
    );
  }
}

/// The project of [session] when its name does not end with it already: one
/// with no name of its own is called by its program and folder.
String? _projectBeside(
  AppLocalizations words,
  SessionHolder session,
  String? Function(SessionHolder session)? projectOf,
) {
  final project = projectOf?.call(session);
  return project == null ||
          leaseHolderName(words, session).endsWith(' · $project')
      ? null
      : project;
}

InlineSpan _inProject(InlineSpan name, String? project) => project == null
    ? name
    : TextSpan(
        children: [
          name,
          TextSpan(text: ' · $project'),
        ],
      );

/// What the card of a held phone says of its lease, a group of its own under
/// what the phone is: who holds it until when, whether that session is still
/// there, what it said it would install, and who waits behind it.
///
/// One for both cards, Android's and the iPhone's: a lease is the helper's,
/// and says the same of either. See
/// `docs/records/2026-11-04-device-lease-design.md`, «Панель».
class LeaseFacts extends StatelessWidget {
  const LeaseFacts(
    this.lease, {
    super.key,
    this.link,
    this.terms = false,
    this.projectOf,
  });

  final DeviceLease lease;

  /// The project a session is in, said beside its name: the row cuts it off
  /// first in a narrow side. None is said when left out.
  final String? Function(SessionHolder session)? projectOf;

  /// Whether each who waits stands on a line of its own, by its place, with
  /// the time it waits until: the card of the device queues, which is about the
  /// line.
  final bool terms;

  /// The way to the rows of the holding and the waiting sessions. With it,
  /// their names are links with the sign of their program before them
  /// ([sessionNameSpan]) — the owner's word of 2026-11-05, «сделай само
  /// название сессии кнопкой-ссылкой и добавь состояние сессии в виде
  /// значка», and then the sign of the program in place of the state.
  final SessionRowLink? link;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final style = theme.textTheme.bodySmall;
    final until = formatClockTimeAhead(words, lease.until, now: clock.now());
    final holder = lease.holder;
    return Padding(
      padding: const EdgeInsets.only(top: _groupGap),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: _factsApart([
          switch (holder) {
            OwnerHolder() => Text(
              words.leaseHeldByYouUntil(until),
              style: style,
            ),
            // The session in its own colour, as everywhere the panel names
            // one. One sentence with the time in it rather than two glued
            // together: a language puts the end of a lease where it puts it.
            SessionHolder() => Text.rich(
              sentenceAround(
                (who) => words.leaseHeldUntil(who, until),
                leaseHolderName(words, holder),
                valueStyle: TextStyle(
                  color: sessionNameColour(context, holder.rowId),
                ),
                valueSpan: _holderSpan(context, holder, style),
              ),
              style: style,
            ),
          },
          // The lease stands until it runs out, and nobody is using the
          // phone: the one thing on this card that says the owner may free it
          // without taking it from anyone.
          if (holder case SessionHolder(live: false))
            Text(words.leaseSessionEnded, style: style),
          // The owner asked for the phone back: by when the holder is to
          // have finished, and whose it is then.
          if (lease.handover case final handover?)
            Text(
              switch (handover.to) {
                HandoverTarget.owner => words.leaseHandingOverToYou,
                HandoverTarget.queue => words.leaseHandingOverToNext,
              }(formatClockTimeAhead(words, handover.until, now: clock.now())),
              style: style,
            ),
          // What the holder said it would install, which another session may
          // install beside it; quiet, in the style a card names things by.
          if (lease.apps.isNotEmpty)
            Text(lease.apps.join(', '), style: cardPathStyle(theme)),
          if (LeaseWaiting.shows(lease.waiting))
            LeaseWaiting(
              lease.waiting,
              link: link,
              terms: terms,
              projectOf: projectOf,
            ),
        ]),
      ),
    );
  }

  /// The holder's name as [sessionNameSpan] says it, with its project; null,
  /// the plain name, when there is neither a way to its row nor a project.
  InlineSpan? _holderSpan(
    BuildContext context,
    SessionHolder holder,
    TextStyle? style,
  ) {
    final link = this.link;
    final id = holder.rowId;
    final words = AppLocalizations.of(context)!;
    final project = _projectBeside(words, holder, projectOf);
    if (project == null && (link == null || id == null)) return null;
    return _inProject(
      sessionNameSpan(
        context,
        name: leaseHolderName(words, holder),
        id: id,
        link: link,
        live: holder.live,
        style: style,
        key: 'lease-holder',
      ),
      project,
    );
  }
}

/// A session's name as a card says it: in [sessionNameColour], with the sign of
/// its program before it, Claude's or OpenAI's, and pressable — a press does
/// what a press on its row does. The owner's word of 2026-11-05: «все
/// существующие карточки, где есть имя сессии - сделай ссылкой со значком»,
/// and for the phones, whose link wore what the session was doing, «перемени
/// его на значок claude/codex».
///
/// The sign only while the panel has a row for the session ([link]'s
/// `markOf` answers); the link only while the session is [live] as well.
/// With no row, the name stands plain in its colour. The sign is keyed
/// `<key>-mark-<id>`, the link `<key>-link-<id>`.
InlineSpan sessionNameSpan(
  BuildContext context, {
  required String name,
  required String? id,
  required SessionRowLink? link,
  bool live = true,
  TextStyle? style,
  String key = 'session',
}) {
  final colour = sessionNameColour(context, id);
  final plain = TextSpan(
    text: name,
    style: TextStyle(color: colour),
  );
  if (link == null || id == null) return plain;
  final mark = link.markOf(context, id);
  if (mark == null) return plain;
  final named = style?.copyWith(color: colour) ?? TextStyle(color: colour);
  // One placeholder for the sign and the name, so that a line never breaks
  // between them: the owner's word of 2026-11-05, «значок на одной строке,
  // а название на другой. надо вместе».
  return WidgetSpan(
    alignment: PlaceholderAlignment.baseline,
    baseline: TextBaseline.alphabetic,
    child: SessionName(
      name: name,
      mark: mark,
      style: named,
      markKey: Key('$key-mark-$id'),
      linkKey: Key('$key-link-$id'),
      onPressed: acted(
        Act(OwnerAction.sessionOpen, place: ActOf.card, row: id),
        live ? () => link.open(id) : null,
      ),
    ),
  );
}

/// The colour of the sign of [vendor]'s program beside a session's name
/// where words of [text]'s colour stand: Claude's spark in its own
/// terracotta, OpenAI's knot halfway between the words and the card's quiet
/// ones. One rule for the sign wherever a session is named, whatever the
/// colour of its name: «цвет значка везде одинаковый. не зависит от цвета
/// сессии» (the owner, task 34 of the tracker, 2026-11-30). The knot moves
/// with the words and the card's quiet colour, and so with a card's tint.
Color programMarkColour(ThemeData theme, AgentVendor vendor, {Color? text}) =>
    vendor == AgentVendor.claude
    ? claudeColour
    : Color.lerp(
        text ?? theme.textTheme.bodySmall?.color ?? theme.colorScheme.onSurface,
        cardQuietColour(theme),
        0.5,
      )!;

/// A session's [name] in [style], the colour of its name in it, with [mark],
/// the sign of its program, before it, as a card says it ([sessionNameSpan])
/// and the tracker names who holds a task: one way to name a session beside
/// other words. The sign is as large as a row's beside a name of the row's
/// size, smaller beside a smaller one, level with the letters
/// ([SignBeside]), three points before the name. With [onPressed] the name
/// is a link.
class SessionName extends StatelessWidget {
  const SessionName({
    super.key,
    required this.name,
    required this.mark,
    required this.style,
    this.onPressed,
    this.markKey,
    this.linkKey,
    this.ellipsis = false,
  });

  final String name;
  final Widget mark;
  final TextStyle style;
  final VoidCallback? onPressed;
  final Key? markKey;
  final Key? linkKey;

  /// One line, cut with an ellipsis, rather than as many as the name takes.
  final bool ellipsis;

  @override
  Widget build(BuildContext context) {
    final onPressed = this.onPressed;
    final maxLines = ellipsis ? 1 : null;
    final overflow = ellipsis ? TextOverflow.ellipsis : null;
    final words = onPressed != null
        ? _HolderLink(
            key: linkKey,
            name: name,
            style: style,
            onPressed: onPressed,
            maxLines: maxLines,
            overflow: overflow,
          )
        : Text(name, style: style, maxLines: maxLines, overflow: overflow);
    // As large as a row's beside a name of the row's size, 12 beside 12
    // points, and smaller beside a smaller name. It was 14, a little over its
    // line, and stood too large: «в карточке процессов, как мне кажется,
    // размер значка у сессии больше, чем надо» (the owner, 2026-11-09).
    final size =
        VendorMark.sideOf(AgentVendor.claude) *
        VendorMark.scaleBeside(style.fontSize);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.only(right: 3),
          // Level with the letters, as on a row ([SignBeside]): in the
          // middle of the line it stood high, «проверь значок сессии
          // в карточках процессов. кажется, он выше, чем надо» (the owner,
          // 2026-11-09).
          child: SignBeside(
            style: style,
            child: SizedBox.square(
              key: markKey,
              dimension: WindowMeasure.of(context)(size),
              // The sign scaled from a row's square, not stretched to fill
              // this one: the knot takes 11 of a row's 12 and the spark all
              // of it ([VendorMark.sideOf]), and so here — «сейчас
              // в карточках значок codex выглядит больше».
              child: FittedBox(
                child: SizedBox.square(
                  dimension: VendorMark.sideOf(AgentVendor.claude),
                  child: Center(child: mark),
                ),
              ),
            ),
          ),
        ),
        Flexible(child: words),
      ],
    );
  }
}

/// Several sessions' names as [sessionNameSpan] says each, a comma between.
InlineSpan sessionNamesSpan(
  BuildContext context,
  List<({String name, String? id, bool live})> sessions, {
  required SessionRowLink? link,
  TextStyle? style,
  String key = 'session',
}) => TextSpan(
  children: [
    for (final (index, session) in sessions.indexed) ...[
      if (index > 0) const TextSpan(text: ', '),
      sessionNameSpan(
        context,
        name: session.name,
        id: session.id,
        link: link,
        live: session.live,
        style: style,
        key: key,
      ),
    ],
  ],
);

/// How a card reaches the session rows of the panel: the sign the row of the
/// session with that id wears now — null once the panel has no row for it —
/// and what a press on that row does.
typedef SessionRowLink = ({
  Widget? Function(BuildContext context, String id) markOf,
  void Function(String id) open,
});

/// A session's name as a link in a card's line: in the card's colour of
/// names, underlined, with the hand over it.
class _HolderLink extends StatelessWidget {
  const _HolderLink({
    super.key,
    required this.name,
    required this.style,
    required this.onPressed,
    this.maxLines,
    this.overflow,
  });

  final String name;
  final TextStyle? style;
  final VoidCallback onPressed;
  final int? maxLines;
  final TextOverflow? overflow;

  @override
  Widget build(BuildContext context) => MouseRegion(
    cursor: SystemMouseCursors.click,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onPressed,
      child: linkCursor(
        Text(
          name,
          maxLines: maxLines,
          overflow: overflow,
          style: style?.copyWith(
            decoration: TextDecoration.underline,
            decorationColor: style?.color,
          ),
        ),
      ),
    ),
  );
}

/// [link]'s words with the hand over them, still selectable. A card's words
/// can be selected ([SelectionArea]), and a text that can be selected wears
/// the text cursor over itself, nearer the pointer than the link's hand.
Widget linkCursor(Widget link) => DefaultSelectionStyle.merge(
  mouseCursor: SystemMouseCursors.click,
  child: link,
);

/// What the card of a phone says of the commands that touched it with no lease
/// on it: a group of its own, «Без аренды», under the lease facts — or in their
/// place on a free phone, which is where such commands land.
///
/// The newest [WindowNumber.leaseRows] of [entries], which the caller has already
/// narrowed to this phone and ordered newest first. One line each, not
/// pressable: the time, the command as the helper wrote it, the application
/// when it is known, and who ran it. See
/// `docs/records/2026-11-05-lease-journal-design.md`, «Панель».
class LeaseJournal extends StatelessWidget {
  const LeaseJournal(this.entries, {super.key, this.link});

  final List<DeviceLeaseJournalEntry> entries;

  /// The way to the rows of the sessions that ran the commands: each name
  /// as [sessionNameSpan] says it.
  final SessionRowLink? link;

  @override
  Widget build(BuildContext context) {
    if (entries.isEmpty) return const SizedBox.shrink();
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    // A step under the card's small print, at its heading's size: the owner's
    // word of 2026-11-06, «список последних действий с телефоном - сделай
    // шрифт меньше».
    final style = smaller(theme, theme.textTheme.bodySmall);
    return Padding(
      padding: const EdgeInsets.only(top: _groupGap),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: _factsApart([
          Text(words.leaseJournalTitle, style: cardPathStyle(theme)),
          for (final entry in entries.take(
            WindowValues.of(context)[WindowNumber.leaseRows],
          ))
            Text.rich(_line(context, words, entry, style), style: style),
        ]),
      ),
    );
  }

  /// The time, the command, the application and who ran it: the owner in
  /// words, a session by its name with the sign of its program.
  InlineSpan _line(
    BuildContext context,
    AppLocalizations words,
    DeviceLeaseJournalEntry entry,
    TextStyle? style,
  ) {
    final what = [formatClockTime(words, entry.at), entry.what, ?entry.app];
    return TextSpan(
      children: [
        TextSpan(text: '${what.join(' · ')} · '),
        switch (entry.holder) {
          OwnerHolder() => TextSpan(text: words.leaseHeldByYou),
          final SessionHolder session => sessionNameSpan(
            context,
            name: leaseHolderName(words, session),
            id: session.rowId,
            link: link,
            live: session.live,
            style: style,
            key: 'lease-journal',
          ),
        },
      ],
    );
  }
}

/// What the row of an incident says when the pointer rests on it. The same
/// surface as the agent's, so the panel has one kind of card rather than two.
///
/// The sentence is built here, the way the dashboard builds its own, rather than
/// shown as the helper stored it: what the helper stored is English, because
/// `incident.message` is the canonical record and does not move with the reader.
/// The panel was the last place still handing that record straight to the
/// screen. An incident written before reasons existed has only that record, and
/// it is shown as it stands.
///
/// The incident rather than a ready sentence, so that the record cannot be
/// handed to it again by mistake: the block gives it what it draws.
class IncidentHoverCard extends StatelessWidget {
  const IncidentHoverCard({super.key, required this.incident});

  final Incident incident;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    // The panel lists what is open, and an open incident is explained by what it
    // measures now. What a finished one says is the dashboard's question.
    return HoverCardSurface(
      children: [
        Text(
          incidentSentence(
            words,
            incident.reason,
            incident.measurements,
            incident.message,
          ),
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }
}

/// What a hook row in the alerts block stands for: the same sentence the
/// banner said, kept within reach after the banner has gone.
class HookHoverCard extends StatelessWidget {
  const HookHoverCard({super.key});

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    return HoverCardSurface(
      children: [
        Text(
          words.hookNotShownBanner,
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }
}

/// What the row of a folder of settings without saqlume's hooks stands for
/// (task 590): whose it is, the path whole, and what is missed there.
class HookFolderHoverCard extends StatelessWidget {
  const HookFolderHoverCard({
    super.key,
    required this.folder,
    required this.home,
  });

  final HookState folder;

  /// The owner's home, which the path is said from.
  final String home;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    return HoverCardSurface(
      children: [
        Text(
          words.hookFolderMeans(
            vendorLabel(words, folder.vendor),
            formatHomePath(folder.folder!, home: home),
          ),
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }
}

/// What the repair row in the alerts block stands for: the sentence the
/// settings page says about the bridge when the bridge is what is wrong, and
/// the banner's own otherwise.
class HookRepairHoverCard extends StatelessWidget {
  const HookRepairHoverCard({super.key, this.bridgeFault});

  final HookRepairReason? bridgeFault;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    return HoverCardSurface(
      children: [
        Text(
          hookBridgeSentence(words, bridgeFault) ?? words.hooksNeedRepairBanner,
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }
}

/// The longest directory prefix every session shares, ending at a separator.
///
/// Computed on this side because this side is the one that sees them all at
/// once; the helper answers about one session at a time.
String commonDirectoryRoot(Iterable<String> paths) {
  final list = paths.where((path) => path.isNotEmpty).toList();
  if (list.length < 2) return '';
  var shared = list.first;
  for (final path in list.skip(1)) {
    var length = 0;
    while (length < shared.length &&
        length < path.length &&
        shared.codeUnitAt(length) == path.codeUnitAt(length)) {
      length += 1;
    }
    shared = shared.substring(0, length);
    if (shared.isEmpty) return '';
  }
  final cut = shared.lastIndexOf('/');
  return cut <= 0 ? '' : shared.substring(0, cut + 1);
}

/// The task and the step [session] says of its work, by their keys and
/// labels, the task first, as the field under the console has them, and what
/// it waits for under them (task 529).
List<(String, String Function(AppLocalizations), String)> _said(
  AgentSession session,
  AppLocalizations words,
  DateTime? now,
) => [
  if (session.summary?.overall case final overall?)
    ('agent-card-overall', (w) => w.sessionWordsOverall, overall),
  if (session.summary?.now case final now?)
    ('agent-card-now', (w) => w.sessionWordsNow, now),
  if ((session.waiting, sessionWaitWords(words, session, now: now)) case (
    SessionWaiting(:final isOwn),
    final waits?,
  ))
    (
      'agent-card-waits',
      (w) => isOwn ? w.sessionWordsWaits : w.sessionWordsWaitsForYou,
      waits,
    ),
];

/// What [session] says it waits for, in its own words, and, with a limit,
/// when it is to call or that it was to; null when it says none (task 529).
/// For its card and for the end of its Conversation (task 636).
String? sessionWaitWords(
  AppLocalizations words,
  AgentSession session, {
  required DateTime? now,
}) => switch (session.waiting) {
  SessionWaiting(:final what?) && final waiting => switch (_waitLimit(
    waiting,
    words,
    now,
  )) {
    final limit? => '${_asSentence(what)} $limit',
    null => what,
  },
  _ => null,
};

/// [text] with a full stop, unless it ends a sentence already: the panel's
/// own follows it.
String _asSentence(String text) {
  final said = text.trimRight();
  return RegExp(r'[.!?…]$').hasMatch(said) ? said : '$said.';
}

/// When [waiting] is to call, or that it was to: a sentence of its own.
String? _waitLimit(
  SessionWaiting waiting,
  AppLocalizations words,
  DateTime? now,
) {
  final until = waiting.until;
  if (until == null) return null;
  final time = _clockOrDay(words, until, now);
  final day = time == formatClockTime(words, until) ? 'today' : 'other';
  return waiting.overdue
      ? words.sessionWaitLimitPassed(day, time)
      : words.sessionWaitCallsAfter(day, time);
}

/// Words the session says of itself, whole, in a frame of the card's rule
/// colour as wide as the card, however short they are: «расширь контур
/// detail на всю карточку» (the owner, 2026-11-06). With a [label], its
/// grey word over them.
final class _SaidFrame extends StatelessWidget {
  const _SaidFrame({required this.frameKey, required this.text, this.label});

  /// The key of the frame is `<frameKey>-frame`, of the words [frameKey].
  final String frameKey;
  final String? label;
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final small = theme.textTheme.bodySmall;
    return DecoratedBox(
      key: ValueKey('$frameKey-frame'),
      decoration: BoxDecoration(
        border: Border.all(color: panelRule(theme)),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
        child: SizedBox(
          width: double.infinity,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (label case final label?)
                Text(
                  label,
                  style: small?.copyWith(color: cardQuietColour(theme)),
                ),
              // A command in them whole where they wrap (the owner's
              // task 257); the card copies them as written.
              Text(wholeCommands(text), key: ValueKey(frameKey), style: small),
            ],
          ),
        ),
      ),
    );
  }
}

/// Where [run] stands: its place and since when, its pause, or its turn in the
/// line, of [places] places. For the card of the run in the Runs block and in
/// the Load block alike.
String loadRunStanding(
  AppLocalizations words,
  LoadRun run, {
  required int places,
  required DateTime now,
}) {
  String length(DateTime since) => formatDuration(words, now.difference(since));
  return switch (run) {
    // A place past the last one, taken when there were more, is not «3 of 2»
    // (task 558).
    LoadHolder(:final place, heldSince: null) =>
      place > places
          ? words.loadCardTakingPast(place)
          : words.loadCardTaking(place, places),
    LoadHolder(:final place, heldSince: final since?) =>
      place > places
          ? words.loadCardRunningPast(
              place,
              length(since),
              formatClockTime(words, since),
            )
          : words.loadCardRunning(
              place,
              places,
              length(since),
              formatClockTime(words, since),
            ),
    LoadStanding(:final by, :final stoodAt) =>
      (keysAreLinux ? words.loadCardStandsLinux : words.loadCardStands)(
        by.firstOrNull?.name ?? 'place',
        length(stoodAt),
        formatClockTime(words, stoodAt),
      ),
    LoadWaiter(:final position, :final since) => words.loadCardQueued(
      position,
      length(since),
      formatClockTime(words, since),
    ),
  };
}

/// Everything the runs block knows of one of its rows (task 151): a holder's
/// label and whole command, whose it is, where and how long, the share of
/// the machine its place gives; a waiter's place in the queue; what a place
/// outside the queue is. The stop stands along the card's edge, handed by
/// the block ([RowCardActions]).
class LoadRunHoverCard extends StatelessWidget {
  const LoadRunHoverCard({
    super.key,
    required this.row,
    required this.places,
    this.cpus,
    this.busy,
    this.waitsForHold = false,
    this.lowered = false,
    this.awayReturn = AwayReturn.lower,
    this.ofQueue = false,
    this.who,
    this.session,
    this.link,
    this.home = '',
    required this.now,
  });

  final LoadDeskRow row;
  final int places;

  /// The cores of this Mac, for what a run's tree uses (task 150).
  final int? cpus;

  /// Why the free place is not given to a waiter: the computer is busy with
  /// something else.
  final String? busy;

  /// Whether a waiter waits for the owner's hold while a place is free.
  final bool waitsForHold;

  /// Whether a periodic task's run goes lowered: the owner is at the Mac.
  final bool lowered;

  /// What a run for while the owner is away does once the owner is back.
  final AwayReturn awayReturn;

  /// Whether the row is a command in a project's queue (task 544), not a
  /// heavy run.
  final bool ofQueue;

  /// The session's name as the window calls it.
  final String? who;

  /// The session's row id, when the panel has its row: the name is a link.
  final String? session;
  final SessionRowLink? link;
  final String home;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final plain = theme.textTheme.bodySmall;
    final quiet = plain?.copyWith(color: cardQuietColour(theme));
    const gap = SizedBox(height: 6);
    Widget line(String says, {TextStyle? style}) =>
        Text(says, style: style ?? plain);
    // «Uses 690%: 6.9 of 14 cores, over the last 30 s» (task 150).
    String? uses(double? cores) => switch ((cores, cpus)) {
      (final cores?, final cpus?) => words.loadCardEats(
        formatCoreShare(cores),
        loadCores(context, cores),
        cpus,
      ),
      _ => null,
    };
    Widget whose(String? session, String? fallback) => Text.rich(
      sentenceAround(
        words.loadCardSession,
        who ?? fallback ?? words.loadRunUnknownSession,
        valueSpan: who == null
            ? null
            : sessionNameSpan(
                context,
                name: who!,
                id: this.session,
                link: link,
                style: plain,
                key: 'load-session',
              ),
      ),
      style: plain,
    );
    // What the idle class means (task 152). Only a periodic task's run for
    // while the owner is away minds them coming back; a run that asked for
    // the class by itself reads no presence. One that cannot stand ends
    // where another would pause.
    final stands = switch (row) {
      LoadHolder(:final pausable) => pausable,
      _ => true,
    };
    final idle = switch (row) {
      LoadRun(idle: true, :final routine) => [
        gap,
        line(words.loadCardIdle),
        line(
          stands ? words.loadCardIdlePauses : words.loadCardIdleNote,
          style: quiet,
        ),
        if (routine?.away == true)
          line(
            lowered
                ? (keysAreLinux
                      ? words.loadCardLoweredLinux
                      : words.loadCardLowered)
                : awayReturn == AwayReturn.pause && !stands
                ? (keysAreLinux
                      ? words.loadCardIdleAwayLinux
                      : words.loadCardIdleAway)
                : words.loadCardAwayReturn(awayReturn.wire),
            style: quiet,
          ),
      ],
      _ => const <Widget>[],
    };
    return HoverCardSurface(
      children: switch (row) {
        final LoadRun run => [
          Text(run.label, style: theme.textTheme.titleSmall),
          Text(run.command.join(' '), style: cardPathStyle(theme)),
          gap,
          // A periodic task's run is the task's, not a session's (task 152).
          switch (run.routine) {
            final routine? => line(
              words.loadCardRoutine(
                routine.key,
                routine.title,
                routine.run ?? '',
              ),
            ),
            null when ofQueue && who == null => line(
              run.foreign ? words.queueCardForeign : words.queueCardTerminal,
            ),
            null => whose(run.session, null),
          },
          line(formatHomePath(run.cwd, home: home), style: quiet),
          gap,
          ...switch (run) {
            LoadHolder(
              :final heldSince,
              :final stopping,
              :final cores,
              :final share,
            ) =>
              [
                line(loadRunStanding(words, run, places: places, now: now)),
                if (run.extra) line(words.loadCardExtra),
                if (heldSince != null && run.idle)
                  line(
                    words.loadCardWaited(
                      formatDuration(words, heldSince.difference(run.since)),
                    ),
                  ),
                if (stopping)
                  line(
                    run.yielding
                        ? words.loadRunYielding
                        : ofQueue
                        ? words.queueCardStopping
                        : words.loadCardStopping,
                    style: plain?.copyWith(color: theme.colorScheme.error),
                  ),
                // What the idle class means (task 152), before what the run
                // uses, as the mock-up has it.
                ...idle,
                // What the tree uses and the share of its place are one
                // group, apart from the place and its time.
                // A queue's wrapper gives its command no share.
                if (uses(cores) != null || share != null && !ofQueue) gap,
                if (uses(cores) case final uses?) line(uses),
                if (share != null && !ofQueue) ...[
                  line(
                    words.loadCardShare(
                      share.cpus,
                      loadShareMemory(words, share),
                    ),
                  ),
                  line(words.loadCardShareNote, style: quiet),
                ],
              ],
            LoadStanding(:final by, :final stopping, :final memoryMb) => [
              line(loadRunStanding(words, run, places: places, now: now)),
              if (stopping)
                line(
                  words.loadRunStopping,
                  style: plain?.copyWith(color: theme.colorScheme.error),
                )
              else ...[
                line(
                  memoryMb == null
                      ? words.loadCardStandsFree
                      : words.loadCardStandsMemory(loadMemory(words, memoryMb)),
                ),
                gap,
                // It waits for a place, and one is free: not that keeps it.
                if (busy case final busy? when by.isEmpty) ...[
                  line(busy),
                  line(words.loadCardBusyNote, style: quiet),
                ] else
                  line(
                    (keysAreLinux
                        ? words.loadCardStandsTillLinux
                        : words.loadCardStandsTill)(_standsTill(by)),
                    style: quiet,
                  ),
                if (run.routine != null)
                  line(words.loadCardStandsLimit, style: quiet),
              ],
            ],
            LoadWaiter() => [
              line(loadRunStanding(words, run, places: places, now: now)),
              if (waitsForHold) line(words.loadRunWaitsForHold),
              if (busy case final busy?) ...[
                gap,
                line(busy),
                line(words.loadCardBusyNote, style: quiet),
              ],
              ...idle,
            ],
          },
        ],
        LoadTakenPlace(:final place, :final label) => [
          Text(
            label ?? words.loadOutsideUnlabelled,
            style: theme.textTheme.titleSmall,
          ),
          gap,
          line(words.loadCardOutside(place)),
          line(
            ofQueue ? words.queueCardOutsideNote : words.loadCardOutsideNote,
            style: quiet,
          ),
        ],
        // A session's heavy run past the queue (task 150): what it runs,
        // whose, where, why, what it uses and how long; no buttons, as it
        // is stopped where the session is.
        LoadSessionRun(
          :final command,
          :final session,
          :final cwd,
          :final why,
          :final cores,
          :final since,
          :final noticedAt,
          :final told,
        ) =>
          [
            Text(
              command.join(' '),
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleSmall,
            ),
            Text(command.join(' '), style: cardPathStyle(theme)),
            gap,
            whose(session, null),
            line(formatHomePath(cwd, home: home), style: quiet),
            gap,
            line(switch (why) {
              LoadRunWhy.noWrapper => words.loadCardBypassNoWrapper,
              LoadRunWhy.sandbox => words.loadCardBypassSandbox,
              LoadRunWhy.notQueued => words.loadCardBypassNotQueued,
            }),
            if (why == LoadRunWhy.sandbox)
              line(words.loadCardBypassSandboxNote, style: quiet),
            // What it uses and how long are a group of their own.
            gap,
            if (uses(cores) case final uses?) line(uses),
            line(
              words.loadCardBypassTime(
                formatDuration(words, now.difference(since)),
                formatClockTime(words, since),
                formatClockTime(words, noticedAt),
              ),
            ),
            gap,
            if (told) line(words.loadCardBypassTold, style: quiet),
            line(words.loadCardBypassStop, style: quiet),
          ],
      },
    );
  }
}
