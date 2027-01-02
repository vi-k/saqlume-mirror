import 'dart:async';
import 'dart:io';

import 'package:clock/clock.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:scopo/scopo.dart' show ListenableSelector;

import '../app/formatting.dart';
import '../app/localized_app.dart' show saqlumeDarkTheme, saqlumeTheme;
import '../core/model/agent_session.dart';
import '../core/model/routine_task.dart' show RoutineKind;
import '../core/platform/platform_keys.dart';
import '../l10n/app_localizations.dart';
import '../markdown/md_grid_view.dart';
import '../panel/block_arrangement.dart' show CompactBlockKind;
import '../panel/blocks/agents_block.dart'
    show agentStateColour, isCalling, panelLabel, sessionMark;
import '../panel/blocks/section_colours.dart' show defaultSectionPaint;
import '../panel/blocks/session_sections.dart';
import '../panel/blocks/vendor_mark.dart';
import '../panel/compact_block.dart'
    show CardActions, hereGround, loudIn, quietIn, tintedGround;
import '../panel/hover_card.dart'
    show AgentHoverCard, HoverCardButtons, HoverCardSurface, cardQuietColour;
import '../project/git_watch.dart';
import '../shared/anchored_card.dart';
import '../shared/charts/metric_chart.dart' show MetricChart;
import '../shared/sign_beside.dart';
import '../shared/whole_commands.dart';
import '../shared/window_measure.dart';
import '../tracker/tracker_fields.dart' show TrackerFieldWords;
import '../tracker/tracker_model.dart'
    show TrackerItem, TrackerStageMark, TrackerTypeKey, TrackerWorkflowRef;
import 'console_palette.dart';
import 'conversation_view.dart' show historyTaskWords;
import 'drawer_colour.dart' show trackerTaskPaint;
import 'held_plates.dart' show HeldMeasures;
import 'session_heading.dart';
import 'task_files.dart';
import 'words_selection.dart';

/// The sign before what a session recommends: a way to go on under its
/// console and in History, and the decision on its offer in a tracker
/// task's feed and in the dialog of a close (task 185), one sign for all.
const recommendedSign = '★';

/// The tracker's tasks, epics and releases the agent in the centre holds,
/// and those it closed, at the top of its Conversation over its page
/// ([HeldTasks.board]): «первой строкой над "Задачей" поместить задачу
/// трекера с её состоянием и этапом. подобрать цвет из палитры. по нажатию
/// открывать задачу» (the owner's task 80, 2026-12-04). Plates since task
/// 237, as the panel draws them, on the board of the tab «In progress»,
/// with the tasks it closed at the foot (task 567). The tooltips over the
/// board's titles and stages are its own.
///
/// Till task 614 the session's own summary stood under them: its task, the
/// owner's latest prompts and how many answers it gave since. What went up
/// past the page's top stands there now, in the page's own header
/// (`ConversationPins`): «у нас был рабочий код сводки в Беседе, когда
/// уходящие наверх цели, шаги, промпты и ответы вставали в шапку беседы.
/// надо вернуть его вместо нынешней сводки» (the owner, 2026-12-29).
///
/// The session's name and its facts are not here: they are its line of state
/// at the bottom of the centre ([SessionStatusLine]).
final class SessionWordsField extends StatelessWidget {
  const SessionWordsField({super.key, this.selection, this.held});

  /// What it draws; none, nothing.
  final HeldTasks? held;

  /// Where the words chosen in the field go, its console's; none chosen
  /// without it.
  final WordsSelection? selection;

  /// Rebuilt as the words of [held] change: a task taken or let go. Its board
  /// hears of the rest itself ([HeldTasks.board]). Of one shape with tasks
  /// held or none: another would mount the field's selection anew, and the
  /// console's Command-C would copy the words chosen in the one gone
  /// ([WordsSelection]).
  @override
  Widget build(BuildContext context) => ListenableSelector(
    listenable: held ?? const _NoTasks(),
    selector: (_) => held?.said ?? '',
    builder: (context, _, board, _) {
      final brightness = Theme.of(context).brightness;
      return ColoredBox(
        key: const ValueKey('session-words'),
        // On the side panels' ground: «фон у сводки верни как был» (the
        // owner, 2026-11-26).
        color: panelGround(brightness),
        child: ChosenWords(
          selection: selection,
          said: board,
          child: SizedBox(
            width: double.infinity,
            // In the mock's room ([HeldMeasures.inset]), as much under the
            // plates as over them: «под плашкой задачи/эпика не хватает
            // воздуха», and of six points, «отступ теперь большой. сделай
            // как сверху» (the owner, 2026-12-29).
            child: board.isEmpty
                ? const SizedBox.shrink()
                : held?.board(
                    context,
                    padding: HeldMeasures.inset.copyWith(
                      bottom: HeldMeasures.inset.top,
                    ),
                  ),
          ),
        ),
      );
    },
  );
}

/// What a tracker's item a session holds is: a task, an epic or a release.
enum HeldKind { task, epic, release }

/// The stages of a held item, for its plate to draw (task 237): its
/// workflow's [cycle] and the [item] as its list has it, which say where
/// each stage stands ([trackerStageStates]), and [read], which builds what
/// it is given with why a stage was skipped, the task read for it
/// (`TrackerHeldStages`): the pills of the full view, the cells of the
/// compact one or the stage now alone.
typedef HeldStages = ({
  List<TrackerStageMark> cycle,
  TrackerItem item,
  Widget Function(Widget Function(Map<String, String> reasons) build) read,
});

/// A task, an epic or a release of the tracker as a plate or a section
/// draws it (`HeldTaskPlate`, `HeldItemSection`):
/// its [kind]; [type], a task's kind, none yet or none at all; its
/// [number]; [ref], the address it is written by, `#80`, a routine's
/// `@key`; its [title]; [state], its state in words,
/// for speech; [pill], the panel's pill of its state, drawn for a plate
/// in the colour it is handed, a grey state's leaning to it (task 265);
/// [calling], whether it waits for the owner — a task on review not
/// accepted or stopped at a limit, an epic at a gate — its stage now in
/// the calling colour then; [plainWork], whether its state says no more
/// than that it is at work, its pill left out where the view is short;
/// [routine], whether a task is a periodic one, which wears an alarm clock
/// for its kind's sign and has no kind to turn (task 324);
/// [lineState], its state where the stage stands in a line, flush with
/// the plate, for an item with no stage now (task 261), alike; [block], the panel's block it stands in, whose colour it wears; [open]
/// opens its tab; [onAddress] the page a number of its fields names;
/// [stages], none with no cycle; [progress], an epic's tasks
/// done of all, none for a task, a release or an epic with none counted.
///
/// No longer a line of the console's in the palette's sky: «этапы —
/// плашками, как состояние на панели», three views and a button (the
/// owner's task 237, 2026-12-09). It was from «первой строкой над
/// "Задачей" поместить задачу трекера» (task 80) and «только цвет возьми
/// небесный, как у Задачи» (task 115) till then.
typedef HeldTask = ({
  HeldKind kind,
  TrackerTypeKey? type,

  /// The workflow of the task's project, whose types say how its kind
  /// looks (task 424).
  TrackerWorkflowRef? workflow,
  bool routine,

  /// What starts the routine, by which its sign is.
  RoutineKind routineKind,
  int number,
  String ref,

  /// The values of its important fields, between its number and its title,
  /// `TT-3279 !2409`; null for none (task 599).
  List<TrackerFieldWords>? fields,
  String title,
  String state,
  Widget Function(Color tint) pill,
  Widget Function(Color tint) lineState,
  bool calling,
  bool plainWork,
  CompactBlockKind? block,
  VoidCallback open,

  /// Opens the page a number of its [fields] names (task 602).
  ValueChanged<Uri> onAddress,
  HeldStages? stages,
  ({int done, int total})? progress,
});

/// A task closed, as a chip names it in short (`HeldClosedChip`): its
/// [project] and [number], which name it together; whether it is [done] or
/// dropped; its [title], shown over it; [open] opens its tab.
typedef ClosedTask = ({
  String project,
  int number,
  bool done,
  String title,
  VoidCallback open,
});

/// The tracker's tasks, epics and releases a session holds, and those it
/// closed, for its summary to name first; told when they may have changed.
abstract interface class HeldTasks implements Listenable {
  /// The board they stand on, the one of the tab «In progress»
  /// (`TrackerBoard`, task 567), [padding] round it. It builds itself again as
  /// what stands on it changes: it is asked for only as [said] does.
  Widget board(BuildContext context, {required EdgeInsets padding});

  /// The words of the board that may be chosen, and its view, as one string:
  /// another lets the words chosen go. Empty with nothing on the board.
  String get said;

  /// The folders of the tasks held, absolute, with their numbers, in their
  /// tabs' order, a task whose list is not read yet left out: where
  /// `put_file` lays a task's files, which the session's conversation names
  /// by their names alone. After them, the folders of the tasks it held
  /// before: those it let go of, and those it closed, in their snapshots
  /// (task 182, the owner's offer 1 of task 86).
  List<MdTaskFolder> get folders;

  /// Done once the folders of the tasks it held before that [folders]
  /// still waits for, the snapshots the helper is laying out, are told or
  /// refused; null when it waits for none. A Command-click or the right
  /// button on a file named alone waits for it before it chooses the
  /// folder: the first opened the session's file of the name, the second
  /// the snapshot's (the second review of task 182, finding 1), and the
  /// right button's menu left the snapshot out (the third review).
  Future<void>? get foldersPending;
}

/// No tasks held, ever: what to listen to where there are none.
final class _NoTasks implements Listenable {
  const _NoTasks();

  @override
  void addListener(VoidCallback listener) {}

  @override
  void removeListener(VoidCallback listener) {}
}

/// The words of a tracker's task in the palette's sky as is, a tracker's
/// task's ([trackerTaskPaint]), a feature's sign's: the title on the
/// task's page and in the form of a new one. The top of the
/// Conversation drew its tasks in it too, till they became plates in their
/// blocks' colours (task 237). «небесный цвет задачи не совпадает с цветом
/// значка», «дай посмотреть на А» (the owner's task 126, 2026-12-05): till
/// then brought
/// as near the console's ground as the session's task is to its green
/// ([historyTaskWords]), from its words brightened on the dark ground.
Color heldTaskWords(Brightness brightness) =>
    trackerTaskPaint.colour(brightness);

/// The session's line of state, in the window's status bar
/// ([WindowStatusBar]) since 2026-11-11: its name with its program's sign,
/// then what the owner wants at hand. Its settings open from the bar's menu.
/// Once the heading of the field over the strip, it is a line
/// of its own by the owner's word of 2026-11-09: «линию заголовка сделай
/// самостоятельной: перенеси в самый низ (ниже Терминала), шрифт меньше. она
/// станет строкой состояния, а не заголовком».
///
/// The name stands on the blue ground the panel gives the row of the
/// session the owner is working in ([hereGround]), with the row's name and
/// sign colours on it: «попробуй каким-то образом выделить название.
/// добавить яркий фон?». It is that session whose console is in the centre.
///
/// The name came first by the owner's word of 2026-11-06, «первой строчкой
/// название сессии со значком», and after it what he wants at hand, «давай
/// первые три»: its state and how long it has been in it, its folder — the
/// main checkout's for a worktree — and its branch with what is not pushed,
/// as the Git block says it. One line, whatever the width: a fact that does
/// not fit at the end is left out, and the name, which may take half of the
/// line, ends in an ellipsis.
///
/// The branch comes from a [GitWatch] of the line's own, following the
/// session's folder while the line is there.
final class SessionStatusLine extends StatefulWidget {
  const SessionStatusLine({
    super.key,
    required this.session,
    this.watch,
    this.repository,
  });

  /// The line's height at the window's usual font size in its status bar
  /// ([WindowStatusBar]),
  /// which draws the ground and the line over it.
  static const height = 20.0;

  final AgentSession session;

  /// Makes the line's watch; the window's own by default, a double in the
  /// tests.
  final GitWatch Function()? watch;

  /// Tells that a repository was made or taken away where the project or the
  /// session is ([GitPresence]): the watch asks nobody outside git.
  final Listenable? repository;

  @override
  State<SessionStatusLine> createState() => _SessionStatusLineState();
}

final class _SessionStatusLineState extends State<SessionStatusLine> {
  late final GitWatch _watch = (widget.watch ?? GitWatch.new)();

  @override
  void initState() {
    super.initState();
    widget.repository?.addListener(_watch.again);
  }

  @override
  void didUpdateWidget(SessionStatusLine old) {
    super.didUpdateWidget(old);
    if (old.repository == widget.repository) return;
    old.repository?.removeListener(_watch.again);
    widget.repository?.addListener(_watch.again);
  }

  @override
  void dispose() {
    widget.repository?.removeListener(_watch.again);
    _watch.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _watch,
    builder: (context, _) {
      // Told while building, as the Git block tells its own.
      _watch.follow(_folder(widget.session.cwd));
      return _SessionStatus(session: widget.session, git: _watch);
    },
  );

  /// The session's folder whole: the helper writes the owner's home `~`.
  static String? _folder(String? cwd) {
    if (cwd == null) return null;
    if (cwd != '~' && !cwd.startsWith('~/')) return cwd;
    final home = Platform.environment['HOME'];
    return home == null ? null : '$home${cwd.substring(1)}';
  }
}

final class _SessionStatus extends StatelessWidget {
  const _SessionStatus({required this.session, required this.git});

  final AgentSession session;
  final GitWatch git;

  /// The side of the line's type: the terminal strip's, smaller than the
  /// field's 12, «шрифт меньше».
  static const _size = 11.0;

  /// The line height of the name on its ground: the panel's rows', as it
  /// was taken when the sign was set by hand, a point under the middle as
  /// on a row; [SignBeside] now sets it at any height. Read from the panel
  /// theme's type geometry, which
  /// [Theme.of] lays over its text theme: the text theme itself carries no
  /// heights. English and Russian are both of its English-like scripts.
  static final _nameHeight =
      saqlumeTheme.typography.englishLike.bodySmall!.height!;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final brightness = theme.brightness;
    // In the words of the panels the bar stands under, not in the section's:
    // «фон такой же как у панелей. цвета текста обычные (не из палитры
    // разделов)» (the owner, 2026-11-11). The theme is the panels' own: the
    // window hands it down to the bar.
    final body = theme.textTheme.bodySmall;
    final plain = TextStyle(
      fontSize: _size,
      color: loudIn(theme, body, null)?.color ?? theme.colorScheme.onSurface,
    );
    final quiet = plain.copyWith(
      color:
          quietIn(theme, body, null)?.color ??
          theme.colorScheme.onSurfaceVariant,
    );
    final facts = _facts(
      words,
      brightness,
      plain,
      quiet,
      SessionHeadingScope.of(context),
      _mark(context, quiet),
    );
    final high = WindowMeasure.of(context)(SessionStatusLine.height);
    Widget inLine(Widget child) => SizedBox(
      height: high,
      child: Center(widthFactor: 1, child: child),
    );
    // No button at the end: the bar's right button opens its menu, and the
    // settings are there, «кнопку настроек убрать. сделать меню по правой
    // кнопке. оттуда в настройки» (the owner, 2026-11-11).
    return SizedBox(
      height: high,
      child: Row(
        children: [
          Expanded(
            // The name takes what it needs, up to half the line, and the
            // facts all the rest. A Flexible name beside Expanded facts
            // halved the line whatever the name's length, and a short name
            // left the branch out of a line with room to spare: «почему это
            // не видно в статусбаре?» (the owner, 2026-11-15).
            child: LayoutBuilder(
              builder: (context, room) => Row(
                key: const ValueKey('session-status'),
                children: [
                  ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: room.maxWidth / 2),
                    child: _NameCard(
                      session: session,
                      child: _named(
                        context,
                        quiet,
                        sessionNameColour(context, session.id),
                      ),
                    ),
                  ),
                  Expanded(
                    // The facts that do not fit go to a second run, which
                    // the line's height leaves out of sight.
                    child: Wrap(
                      clipBehavior: Clip.hardEdge,
                      children: [
                        for (final (index, (fact, tip, card)) in facts.indexed)
                          inLine(
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                // A dot after the name as between the facts:
                                // «после названия сессии добавь среднюю точку»
                                // (the owner, 2026-11-11), now that the name
                                // has no ground of its own to end on.
                                Text(
                                  '  ·  ',
                                  key: index == 0
                                      ? const ValueKey(
                                          'session-status-first-dot',
                                        )
                                      : null,
                                  style: quiet,
                                ),
                                Flexible(
                                  child: _Explained(
                                    tip,
                                    card: card,
                                    of: session.id,
                                    child: Text.rich(
                                      fact,
                                      maxLines: 1,
                                      softWrap: false,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

extension on _SessionStatus {
  /// The side of the session's sign before its state.
  static const _markSize = 12.0;

  /// The sign of the session's state as its row on the Agents block wears
  /// it — the robot at work, waiting or calling, the cup of a launch, the
  /// crossed robot of one the owner stopped watching — before the state's
  /// words: «добавь в строку статуса значок состояния сессии (робота/чашку)»
  /// (the owner, 2026-11-09). None for a state this build cannot name, as
  /// the row has none.
  Widget? _mark(BuildContext context, TextStyle quiet) {
    final muted = SessionSectionsScope.mutedOf(context);
    final brightness = Theme.of(context).brightness;
    final mark = sessionMark(
      session,
      brightness == Brightness.dark ? saqlumeDarkTheme : saqlumeTheme,
      isMuted: muted.contains(session.id),
      unseen: isCalling(session, muted: muted),
      still: quiet.color,
      mutedAccent: quiet.color,
    );
    if (mark == null) return null;
    return Padding(
      key: const ValueKey('session-status-mark'),
      padding: const EdgeInsets.only(right: 4),
      child: SizedBox.square(
        dimension: WindowMeasure.of(context)(_markSize),
        child: FittedBox(child: mark),
      ),
    );
  }

  /// The session's name with its program's sign, on the bar's own ground in
  /// the colour of its section, [named]: «название сессии на обычном фоне,
  /// но цветом раздела (как названия сессий в карточках)» (the owner,
  /// 2026-11-11). Until then it stood on its row's blue, a block from the
  /// line's left edge. As its row on the panel sets them ([CompactRow]'s name
  /// mark): the sign in a square as wide as the spark at the name's size,
  /// three points before the name, in a line as tall as the row's
  /// ([_SessionStatus._nameHeight]).
  Widget _named(BuildContext context, TextStyle quiet, Color named) {
    final measure = WindowMeasure.of(context);
    const size = _SessionStatus._size;
    final vendor = session.vendor;
    final style = quiet.copyWith(
      color: named,
      fontWeight: FontWeight.w600,
      height: _SessionStatus._nameHeight,
    );
    final name = Text(
      panelLabel(session),
      maxLines: 1,
      softWrap: false,
      overflow: TextOverflow.ellipsis,
      style: style,
    );
    final scale = VendorMark.scaleBeside(size);
    return SizedBox(
      key: const ValueKey('session-status-name'),
      height: measure(SessionStatusLine.height),
      // As wide as the name, not as the room it may take.
      child: Align(
        widthFactor: 1,
        alignment: Alignment.centerLeft,
        child: !VendorMark.draws(vendor)
            ? name
            : Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SignBeside(
                    style: style,
                    width: measure(
                      VendorMark.sideOf(AgentVendor.claude) * scale,
                    ),
                    child: VendorMark(
                      vendor,
                      size: VendorMark.sideOf(vendor) * scale,
                      // In colour: Claude's spark in its own, «значок агента
                      // сделай цветным» (the owner, 2026-11-09). OpenAI's
                      // knot, white in the original, in the name's.
                      color: vendor == AgentVendor.claude
                          ? claudeColour
                          : named,
                    ),
                  ),
                  const SizedBox(width: 3),
                  Flexible(child: name),
                ],
              ),
      ),
    );
  }

  /// What stands after the name, in the order and with the parts the owner
  /// set in the settings ([SessionHeading]): «нужны настройки этой линии со
  /// всеми возможными параметрами, чтобы пользователь сам мог выбрать»
  /// (2026-11-07), each with what it means: «дай тултипы значениям заголовка
  /// сессии с объяснением: сейчас непонятно, почему в заголовке два раза
  /// saqlume» (the owner, 2026-11-07) — the session's name and its folder,
  /// which are often one word.
  ///
  /// Two lives beside the state's time, which says only how long this turn
  /// has gone: the process's, «покажи полное время жизни сессии
  /// в заголовке», and the conversation's, which a resumed session began
  /// before its process, «нужно и время от начала беседы». The branch and
  /// what it has against its upstream and main read as one, as the Git block
  /// says them, when they stand side by side.
  /// Stands for the time in the conversation's words while they are cut
  /// round it: no language writes it.
  static const _timeMark = '\u{1}';

  List<_Fact> _facts(
    AppLocalizations words,
    Brightness brightness,
    TextStyle plain,
    TextStyle quiet,
    SessionHeading heading,
    Widget? mark,
  ) {
    String time(DateTime since) => heading.exactTimes
        ? formatExactDuration(words, _since(since))
        : formatDuration(words, _since(since));
    final state = agentSessionStateLabel(words, session);
    final stateColour = agentStateColour(
      agentSessionShownState(session),
      brightness,
    );
    final checkout = git.checkout;
    final branch = checkout?.branch ?? checkout?.commit?.substring(0, 7);
    final upstream = git.facts.upstream;
    final base = git.facts.base;
    final spans = <_Fact>[];
    // Whether the last span is the branch's, which its marks join, and their
    // explanations with them.
    var onBranch = false;
    // Everything but the state in the quiet words: «тексты в статусе, кроме
    // текущего состояния, сделай тихими» (the owner, 2026-11-09).
    void add(
      String? text,
      String tip, {
      TextStyle? style,
      bool git = false,
      List<InlineSpan>? parts,
      WidgetBuilder? card,
    }) {
      if (text == null || text.isEmpty) return;
      if (parts != null) {
        spans.add((
          TextSpan(style: style ?? quiet, children: parts),
          tip,
          card,
        ));
      } else if (git && onBranch) {
        final (last, lastTip, _) = spans.removeLast();
        spans.add((
          TextSpan(text: '${last.text} $text', style: last.style),
          '$lastTip\n$tip',
          null,
        ));
      } else {
        spans.add((TextSpan(text: text, style: style ?? quiet), tip, card));
      }
      onBranch = git;
    }

    for (final part in heading.shown) {
      switch (part) {
        case SessionHeadingPart.state:
          final said = switch (agentSessionShownSince(session)) {
            final since? => '$state ${time(since)}',
            null => state,
          };
          final style = stateColour == null
              ? plain
              : plain.copyWith(color: stateColour);
          add(
            said,
            words.sessionTipState,
            style: style,
            parts: mark == null
                ? null
                : [
                    WidgetSpan(
                      alignment: PlaceholderAlignment.middle,
                      child: mark,
                    ),
                    TextSpan(text: said, style: style),
                  ],
          );
        case SessionHeadingPart.conversation:
          if (session.conversationStartedAt case final since?) {
            final said = words.sessionWordsConversation(time(since));
            final started = session.startedAt;
            if (started != null && since.isAfter(started)) {
              // Begun after its process: /clear, a new conversation, or a
              // first message a while after the start. A quiet ↻ before the
              // time says so, and its tip why: «беседа ↻ 25 мин», the owner's
              // pick of 2026-11-09 after «как может так получиться, что время
              // беседы меньше, чем время процесса?».
              final [before, after] = words
                  .sessionWordsConversation(_timeMark)
                  .split(_timeMark);
              add(
                said,
                '${words.sessionTipConversation}\n'
                '${words.sessionTipConversationLater}',
                parts: [
                  TextSpan(text: before),
                  TextSpan(text: '↻ ', style: quiet),
                  TextSpan(text: '${time(since)}$after'),
                ],
              );
            } else {
              add(said, words.sessionTipConversation);
            }
          }
        case SessionHeadingPart.process:
          if (session.startedAt case final since?) {
            add(
              words.sessionWordsProcess(time(since)),
              words.sessionTipProcess,
            );
          }
        case SessionHeadingPart.folder:
          add(
            _lastPart(session.project ?? session.cwd) ?? session.cwdBasename,
            words.sessionTipFolder,
          );
        case SessionHeadingPart.branch:
          add(branch, words.sessionTipBranch, git: true);
        case SessionHeadingPart.pushed:
          if (upstream case (:final ahead, :final behind)) {
            add(
              [if (ahead > 0) '↑$ahead', if (behind > 0) '↓$behind'].join(' '),
              words.sessionTipPushed,
              git: true,
            );
          }
        case SessionHeadingPart.againstMain:
          if (checkout?.isMain == false) {
            if (base case (:final ahead, behind: _)) {
              add(
                ahead > 0 ? '+$ahead' : words.worktreeMerged,
                words.sessionTipAgainstMain,
                git: true,
              );
            }
          }
        case SessionHeadingPart.context:
          // Claude Code's status line says it, and codex's file (task
          // 197); agy says none.
          if ((session.vendor, session.contextWindow) case (
            AgentVendor.claude || AgentVendor.codex,
            final context?,
          )) {
            // Rounded once, so that the colour and the number agree.
            final said = context.usedPercentage.roundToDouble();
            final shown = words.sessionWordsContext(formatWholePercent(said));
            final tokens = words.sessionContextTokens(
              formatTokens(context.totalInputTokens),
              formatTokens(context.contextWindowSize),
            );
            // Said only where the numbers show it: with auto-compact off
            // the share is of the whole window, and nothing compacts.
            // «показывай окно сжатия в карточке» (the owner, 2026-12-08,
            // task 94): where the percent tells it, about how many tokens.
            // codex's file says nothing of where it compacts.
            final compacts = switch (context.compactionWindow) {
              _ when session.vendor != AgentVendor.claude => null,
              final window? => words.sessionContextCompactsNear(
                formatTokens(window),
              ),
              null when context.ofTheCompaction => words.sessionContextCompacts,
              null => null,
            };
            add(
              shown,
              // What VoiceOver reads for the words: the card opens only
              // under a pointer.
              [shown, tokens, ?compacts].join('\n'),
              // The quiet words always carry a colour (see `build`).
              style: quiet.copyWith(
                color: MetricChart.usedColour(
                  said,
                  calm: quiet.color!,
                  ground: brightness,
                ),
              ),
              // «сделай карточку, а не тултип», «и покороче» (the owner,
              // 2026-12-07, task 94): the tokens of the window, and when
              // Claude Code compacts; the percent stands on the bar.
              card: (context) {
                final theme = Theme.of(context);
                final body = theme.textTheme.bodySmall;
                return HoverCardSurface(
                  children: [
                    Text(tokens, style: body),
                    if (compacts != null)
                      Text(
                        compacts,
                        style: body?.copyWith(color: cardQuietColour(theme)),
                      ),
                  ],
                );
              },
            );
          }
      }
    }
    return spans;
  }

  Duration _since(DateTime since) {
    final length = clock.now().difference(since);
    return length.isNegative ? Duration.zero : length;
  }

  static String? _lastPart(String? path) =>
      path?.split('/').where((part) => part.isNotEmpty).lastOrNull;
}

/// The outline of the answers' and the ways' boxes, whose words are
/// [colour].
Color _boxOutline(Color colour) => colour.withValues(alpha: 0.4);

/// The ways the session offers the owner to go on: a box each, in the
/// colours the answers' boxes had, whole and wrapped. A click sends its words to
/// the session, a Command-click only puts them into its prompt
/// (`AgentFrame.onSuggestion`): «сделай в подсказках Cmd-click вместо
/// долгого нажатия» (the owner's TODO.md, 2026-11-13); before, a long press
/// put them in, «подсказки при обычном нажатии отправляй сразу. долгое
/// нажатие - только вставка». What is put in ends with a new line, so a few
/// ways gathered go as one message, a line each: «в подсказках при нажатии
/// Cmd-click добавляй перевод строки, чтобы можно было за раз выбрать
/// несколько вариантов» (the owner's TODO.md, 2026-11-13). The box under the
/// pointer is brighter, as an answer's open box is.
///
/// [inLine]: on one line, [height] high, as the terminal's strip
/// carries them: «если сводка свернута, показывай подсказки на самой
/// строке, где стоит ручка сводки. шрифт такой же как у ручки» (the owner,
/// 2026-11-13). Each whole, and the line scrolled sideways when they do not
/// fit, by a trackpad or a wheel: «прижми к левому краю и не сокращай. если
/// не вмещаются, сделай скролл». Their keys are then
/// `strip-suggestion-<index>`.
///
/// A way the session [recommended] wears a star before its words: «агент сам
/// отмечает рекомендуемые. при показе их добавлять в начало звездочку» (the
/// owner in TODO.md, 2026-11-13). The order is the session's, «пусть решение
/// о порядке принимает агент», and a press sends the words without the star.
///
/// A way that is one of the session's [drafts] wears a pencil, and a click
/// on it only puts it into the prompt, as a Command-click does: «такой
/// промпт при нажатии не отправляется сразу, действует всегда как
/// Cmd-click» (the owner in TODO.md, 2026-11-13).
///
/// [spent] ways, as History's spent ones (`waysSpent`), are all quiet and
/// take a click with Command alone, which puts one into the prompt.
final class SessionSuggestions extends StatefulWidget {
  const SessionSuggestions(
    this.suggestions, {
    super.key,
    this.recommended = const [],
    this.drafts = const [],
    required this.style,
    this.onPressed,
    this.inLine = false,
    this.height,
    this.quiet = const {},
    this.spent = false,
  });

  final List<String> suggestions;
  final List<String> recommended;
  final List<String> drafts;

  /// The ways drawn quiet: chosen, or spent ([chosenWays]).
  final Set<String> quiet;

  /// Whether the ways are spent: see [SessionSuggestions].
  final bool spent;
  final TextStyle style;
  final void Function(String text, {required bool send})? onPressed;
  final bool inLine;
  final double? height;

  @override
  State<SessionSuggestions> createState() => _SessionSuggestionsState();
}

final class _SessionSuggestionsState extends State<SessionSuggestions> {
  int? _over;

  /// The line's, [SessionSuggestions.inLine].
  final _line = ScrollController();

  @override
  void dispose() {
    _line.dispose();
    super.dispose();
  }

  /// A wheel's turn, which goes up and down, moves the line sideways.
  void _wheel(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || !_line.hasClients) return;
    final delta = event.scrollDelta.dx != 0
        ? event.scrollDelta.dx
        : event.scrollDelta.dy;
    final position = _line.position;
    final to = (position.pixels + delta).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    if (to != position.pixels) _line.jumpTo(to);
  }

  Widget _box(BuildContext context, int index, String text) {
    final words = AppLocalizations.of(context)!;
    final colour = widget.style.color ?? const Color(0xFF808080);
    final pressed = widget.onPressed;
    final inLine = widget.inLine;
    final draft = widget.drafts.contains(text);
    final spent = widget.spent;
    return Tooltip(
      message: pressed == null || spent
          ? ''
          : draft
          ? words.sessionWordsDraftSuggestionTip
          : (keysAreLinux
                ? words.sessionWordsSuggestionTipLinux
                : words.sessionWordsSuggestionTip),
      child: MouseRegion(
        cursor: pressed == null ? MouseCursor.defer : SystemMouseCursors.click,
        onEnter: (_) => setState(() => _over = index),
        onExit: (_) => setState(() {
          if (_over == index) _over = null;
        }),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: pressed == null
              ? null
              : () {
                  final meta = primaryHeld();
                  if (spent && !meta) return;
                  final send = !draft && !meta;
                  pressed(send ? text : '$text\n', send: send);
                },
          child: Container(
            key: ValueKey(
              inLine
                  ? 'strip-suggestion-$index'
                  : 'session-words-suggestion-$index',
            ),
            height: widget.height,
            alignment: inLine ? Alignment.center : null,
            decoration: BoxDecoration(
              color: colour.withValues(
                alpha: pressed != null && !spent && _over == index ? 0.28 : 0.1,
              ),
              border: Border.all(color: _boxOutline(colour)),
              borderRadius: BorderRadius.circular(3),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 5),
            child: Text(
              // A command in it whole where it wraps (the owner's task
              // 257): drawn so only, sent and compared as written.
              wholeCommands(
                [
                  if (widget.recommended.contains(text)) recommendedSign,
                  if (draft) '✎',
                  text,
                ].join(' '),
              ),
              style: spent || widget.quiet.contains(text.trim())
                  ? widget.style.copyWith(
                      color: colour.withValues(alpha: _quietAlpha),
                    )
                  : widget.style,
              maxLines: inLine ? 1 : null,
              softWrap: !inLine,
            ),
          ),
        ),
      ),
    );
  }

  /// How much of the words' colour a quiet way keeps.
  static const _quietAlpha = 0.45;

  @override
  Widget build(BuildContext context) {
    final boxes = [
      for (final (index, text) in widget.suggestions.indexed)
        _box(context, index, text),
    ];
    if (widget.inLine) {
      // No bar: the strip has no room for one under the boxes.
      return Listener(
        onPointerSignal: _wheel,
        child: ScrollConfiguration(
          behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
          child: SingleChildScrollView(
            key: const ValueKey('strip-suggestions-line'),
            controller: _line,
            scrollDirection: Axis.horizontal,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final (index, box) in boxes.indexed) ...[
                  if (index > 0) const SizedBox(width: 4),
                  box,
                ],
              ],
            ),
          ),
        ),
      );
    }
    return Wrap(spacing: 4, runSpacing: 4, children: boxes);
  }
}

/// The quiet colour of [session]: the colour its row on the Agents block
/// writes its load and its count of processes in, the quiet words of a row
/// leaning to its section's colour ([quietIn]), in the panel's theme. For
/// a session the block has not placed, the default section's, as
/// [sessionNameColour] has it.
Color sessionQuietColour(BuildContext context, String session) {
  final (:panel, :tint) = _rowOf(context, session);
  return quietIn(panel, panel.textTheme.bodySmall, tint)!.color!;
}

/// The colour [session]'s name is written in on its row on the Agents
/// block while the row is bright: the row's words leaning to its section's
/// colour ([loudIn]), in the panel's theme; the default section's for
/// a session the block has not placed. Not [sessionNameColour], the words
/// of its section's heading.
Color sessionRowNameColour(BuildContext context, String session) {
  final (:panel, :tint) = _rowOf(context, session);
  return loudIn(panel, panel.textTheme.bodySmall, tint)!.color!;
}

/// The panel's theme and the colour of [session]'s section, which its row
/// on the Agents block leans its words to.
({ThemeData panel, Color tint}) _rowOf(BuildContext context, String session) {
  final brightness = Theme.of(context).brightness;
  final paint =
      SessionSectionsScope.of(context, session)?.paint ?? defaultSectionPaint;
  return (
    panel: brightness == Brightness.dark ? saqlumeDarkTheme : saqlumeTheme,
    tint: paint.colour(brightness),
  );
}

/// A part of the heading with what it means under the pointer, after the
/// wait the rows' buttons keep.
/// A fact of the session's line: its words, what it means — a tooltip, or
/// all VoiceOver reads of the words when a card says it — and the card, if
/// any.
typedef _Fact = (TextSpan, String, WidgetBuilder?);

final class _Explained extends StatelessWidget {
  const _Explained(this.says, {this.card, this.of, required this.child});

  final String says;

  /// A card that says it instead of the tooltip, over the words
  /// ([AnchoredCard]). VoiceOver reads [says] then in place of the words,
  /// which must say them too: macOS reads no tooltip of a label.
  final WidgetBuilder? card;

  /// Whose line the words are of: the card closes when it changes.
  final Object? of;

  final Widget child;

  @override
  Widget build(BuildContext context) => switch (card) {
    final card? => Semantics(
      container: true,
      label: says,
      excludeSemantics: true,
      child: AnchoredCard(
        of: of ?? '',
        region: const ValueKey('session-status-fact-card'),
        // Its lines are in the label already: read once.
        card: (context) => ExcludeSemantics(child: card(context)),
        fitsWords: true,
        child: child,
      ),
    ),
    null => Tooltip(message: says, child: child),
  };
}

/// The session's card over its name, as its row on the Agents block opens
/// it: «при наведении на название сессии в статусе открывать карточку как
/// в агентах» (the owner, 2026-11-09). The same card, on its section's
/// ground, with the buttons the row hands it, made by the same code as the
/// row's: the window holds the cards of the sessions over its line of
/// state (`SessionHeldCards`), and the card asks them ([SessionCardsScope]) —
/// «сделай кнопки всегда, и у карточки сессии тоже», «сделай так же, как с
/// трекером» (the owner's task 74, 2026-12-04). With none above it, the card
/// says what it says and has no buttons.
final class _NameCard extends StatelessWidget {
  const _NameCard({required this.session, required this.child});

  final AgentSession session;
  final Widget child;

  SessionCardParts? _parts(BuildContext context) =>
      SessionCardsScope.of(context)?.partsOf(session.id);

  @override
  Widget build(BuildContext context) => AnchoredCard(
    of: session.id,
    region: const ValueKey('session-status-card'),
    // A menu opened from one of the card's buttons still stands over the
    // window: the card waits for it, as the panel's does.
    keepsOpen: () => _parts(context)?.actions?.keepsOpen?.call() ?? false,
    card: _card,
    child: child,
  );

  Widget _card(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final panel = brightness == Brightness.dark
        ? saqlumeDarkTheme
        : saqlumeTheme;
    final section = SessionSectionsScope.of(context, session.id);
    final tint = section?.paint.colour(brightness);
    final parts = _parts(context);
    // Its words can be selected and copied, as in every card of the panel,
    // as written ([CopiedAsWritten]).
    final card = SelectionArea(
      child: CopiedAsWritten(
        child: AgentHoverCard(
          session: session,
          now: clock.now(),
          commonRoot: parts?.commonRoot ?? '',
          finished: parts?.finished ?? false,
          decisions: parts?.decisions ?? const [],
          started: parts?.started,
          tint: tint,
          ground: switch ((tint, section)) {
            (final tint?, final section?) => tintedGround(
              panel,
              tint,
              depth: section.depth,
            ),
            _ => null,
          },
        ),
      ),
    );
    final actions = parts?.actions;
    return actions == null
        ? card
        : HoverCardButtons(
            // Along the edge over the name, where the hand comes from.
            atLeft: true,
            // Read when the card is laid out, as the panel reads them:
            // the block's buttons as they are then.
            buttons: LayoutBuilder(
              builder: (context, _) => switch (actions.build(context)) {
                final List<Widget> buttons when buttons.isNotEmpty =>
                  CardActions(children: buttons),
                _ => const SizedBox.shrink(),
              },
            ),
            child: card,
          );
  }
}
