import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show clampDouble, listEquals;
import 'package:material_ui/material_ui.dart';

import '../../app/action_log.dart';
import '../../app/app_controller.dart';
import '../../app/app_scope.dart';
import '../../app/dashboard_section.dart';
import '../../app/formatting.dart';
import '../../console/terminal_row.dart';
import '../../core/model/agent_session.dart';
import '../../core/model/own_rules.dart';
import '../../core/model/settings.dart';
import '../../core/model/shortcut.dart';
import '../../core/model/window_values.dart';
import '../../core/platform/platform_keys.dart';
import '../../l10n/app_localizations.dart';
import '../../launch/launch_login.dart';
import '../../launch/new_session_rules.dart';
import '../../project/worktree_list.dart' show RepoHost;
import '../../shared/folder_labels.dart';
import '../../shared/path_cut_text.dart';
import '../../shared/window_measure.dart';
import '../../tracker/tracker_pill.dart' show TrackerPill;
import '../../window/panel_blocks_menu.dart';
import '../../window/session_decisions.dart' show SessionDecision;
import '../block_arrangement.dart';
import '../block_menu.dart';
import '../compact_block.dart';
import '../hover_card.dart';
import '../panel_host.dart';
import '../session_presses.dart';
import 'agent_marks.dart';
import 'agent_sections.dart';
import 'section_colours.dart';
import 'section_palette.dart';
import 'session_sections.dart';
import 'vendor_mark.dart';

export '../../core/model/own_rules.dart' show hasNoConsole, inForeignTerminal;

/// How much of the agents block is in sight: the control in its heading
/// shows every session or puts away the ones he stopped watching. Three views
/// from 2026-10-14 to 2026-11-09, when the owner took the third away: «убери
/// третий вид».
///
/// [PanelFold.agentsNotWatched] stands for the second; an `agents_at_work`
/// fold an older panel saved says nothing more.
enum AgentsView {
  /// Every session.
  all,

  /// Without the sessions he stopped watching and the sections he hid.
  watched;

  /// The view the folds stand for.
  static AgentsView of(Set<String> folded) =>
      folded.contains(PanelFold.agentsNotWatched.id)
      ? AgentsView.watched
      : AgentsView.all;
}

/// Who is working, and which of them is waiting for the owner.
///
/// One line per agent and two facts about state, said on two axes so that
/// neither drowns the other. The mark before the name says what the session is
/// doing, and only the marks that need him are drawn in a colour; the colour of
/// the name answers whether anything is still moving. Everything else about a
/// session — how long, how much processor, what it said — is what the detail
/// window is for, and none of it fits a column this narrow anyway.
///
/// Every state the panel can name wears a sign, by the owner's word
/// (2026-09-14). An empty mark column is therefore an answer too, and the only
/// one it gives: the helper sent a state word this build cannot name.
///
/// Place says nothing of the state: every row stands by its name, by his word
/// of 2026-10-19 — «пусть все агенты сортируются по имени (не выноси
/// призывающие и неотслеживаемые отдельно)». See [orderedByName]. A call stood
/// at the top until then, and stepped down when he had seen it.
///
/// And the rows stand by folder, by his word of 2026-10-12: a folder that holds
/// two of his sessions or more is a section on a ground of its own, inside the
/// section of the folder above it — see [AgentSectionTree]. What none of them
/// holds stands in a section of the block's own folder beside them: by his
/// word of 2026-10-14 no session with a folder stands outside one. Sections do
/// not move.
///
/// Inside a folder the owner makes sections of his own and puts sessions in
/// them, his word of the same day — see [AgentPlaces]. A folder with one of his
/// sessions in a section of his gets a heading even with one session, so that
/// the section has somewhere to stand.
class AgentsBlock extends StatefulWidget {
  const AgentsBlock({
    super.key,
    required this.agents,
    this.now,
    this.muted = const {},
    this.mutedSince = const {},
    this.folded = const {},
    this.sections = const [],
    this.pinnedFolders = const {},
    this.placements = const {},
    this.order = const [],
    this.colours = const [],
    this.ownerTerminal,
    this.consoleJob,
    this.consoleTty,
    this.consoleRow,
    this.consoleTerminals,
    this.windowTerminals,
    this.fallback = false,
    this.hasFinished = _unfinished,
    this.decisionsOf = _nothingToDecide,
    this.onAcknowledge,
    this.onSetTracking,
    this.onMakeOwn,
    this.onActivate,
    this.onHover,
    this.onStop,
    this.onRemove,
    this.onUnload,
    this.logins = const [],
    this.onWakeUnder,
    this.onFold,
    this.onView,
    this.onMove,
    this.onNewSection,
    this.onPinFolder,
    this.projectShown,
    this.keepsTracker,
    this.repoHostOf,
    this.onShowProject,
    this.onOrder,
    this.onColour,
    this.sectionSides = const EdgeInsets.symmetric(horizontal: 5),
    this.onNewSession,
    this.terminals = const [],
    this.terminalShown,
    this.onNewTerminal,
    this.onShowTerminal,
    this.onCloseTerminal,
    this.onNewTerminalBeside,
    this.onNewTerminalIn,
    this.onRevealTerminal,
    this.onRevealFolder,
    this.onOpenInEditor,
    this.editorName,
    this.onHoverTerminal,
    this.terminalCardFor,
    this.onHoverSection,
    this.sectionCardFor,
    this.onCardChanged,
    this.cardFor,
    this.onShowCard,
    this.onMenuClosed,
  });

  final List<AgentSession> agents;

  /// The session whose card the panel has open, by id, and nothing while no
  /// card of this block's rows is open. The pointer can be on the card rather
  /// than on the row, and the row is still the one it is about: it stays lit.
  ///
  /// Not the row the pointer last came onto. On its way to a button low in the
  /// card the pointer crosses the rows under the card's own, and the card does
  /// not follow it there.
  final String? cardFor;

  /// Opens the card on the row of a session, in place of [onActivate], and
  /// says whether it could. A press on the row of the session in front of
  /// him while its card is closed asks for it: the session is there already.
  /// The owner's word of 2026-10-21, «кнопка на активной сессии - вызов
  /// карточки, если она закрыта», and then «зачем кнопка? просто нажатие
  /// на ряд».
  final bool Function(AgentSession session)? onShowCard;

  /// The menu of sections closed. It was opened from a button in the card,
  /// and kept the card open while it stood; the card may now stand over
  /// nothing, and whoever draws it looks again where the pointer is.
  final VoidCallback? onMenuClosed;

  /// The moment the rows are read against — the snapshot's own, so «waits for
  /// 12 minutes» belongs to the data on screen rather than to when it was drawn.
  final DateTime? now;

  /// The sessions the owner stopped watching. Carried in the settings the same
  /// snapshot brings, so this block is told rather than deciding.
  final Set<String> muted;

  /// When each of [muted] was silenced, from the same settings: a silenced
  /// row says how long it has gone unwatched. A silence the helper kept no
  /// time for is not here.
  final Map<String, DateTime> mutedSince;

  /// What he has folded away, by the names the settings keep, from the same
  /// settings and for the same reason: a fold outlives the window it was made
  /// in, and both windows read one answer.
  ///
  /// Five kinds of name reach this block: a folder's ([agentsFolderFold]), a
  /// section of his
  /// ([ownerSectionFold]), what a program started
  /// ([PanelFold.agentsByProgram]) — each of them again under
  /// [hiddenPlaceFold] when he hid the section rather than folded it — and
  /// the one the control in the block's heading turns:
  /// [PanelFold.agentsNotWatched], which folded puts out of sight the sessions
  /// he stopped watching and the sections he hid. See [AgentsView].
  final Set<String> folded;

  /// The owner folded something away, or opened it again, by its name. Nothing
  /// means folding is not offered: the headings stay, and press nothing.
  final void Function(String name, {required bool folded})? onFold;

  /// The owner turned the block to the other view with the control in its
  /// heading. Whoever placed the block turns it into its fold. Nothing means
  /// the control is not offered.
  final void Function(AgentsView next)? onView;

  /// The sections the owner made, each inside its folder, from the same
  /// settings. One with no session of his in it is not drawn, and is kept.
  final List<AgentSectionChoice> sections;

  /// The folders the owner pinned as sections, from the same settings: each
  /// stands as a section with one session in it or none, and one with none
  /// shows a row that starts a new session in it. See
  /// [AgentSectionTree.of].
  final Set<String> pinnedFolders;

  /// The owner pinned a folder as a section or let it go: the pin in the
  /// card of a folder's section — his word of 2026-11-20, «булавку в
  /// карточке ряда убери, хватит в разделе» — and «Make it a section» in the
  /// card of a lone session under another folder's heading, which has no
  /// section of its own to pin from (task 41, choice Г1). Nothing means
  /// neither.
  final void Function(String folder, {required bool pinned})? onPinFolder;

  /// The folder of the project whose page the centre shows, as the snapshot
  /// writes it: its row in its section wears the frame «here». Task 41.
  final String? projectShown;

  /// Whether a folder, as the snapshot writes it, keeps a tracker: a
  /// section of it where a family works is a project's (task 41). Nothing
  /// means none does.
  final bool Function(String folder)? keepsTracker;

  /// Who keeps the repository of a folder, as the snapshot writes it, on
  /// the web: its project's row wears the host's mark. Nothing, or null,
  /// means none known (task 41).
  final RepoHost? Function(String folder)? repoHostOf;

  /// The owner pressed a project's row: its page in the centre. Nothing
  /// means no project rows. Task 41, choice А1.
  final void Function(String folder)? onShowProject;

  /// The section each session stands in, by the id of the session a family
  /// came out of. A section that is gone, or is of a folder the session no
  /// longer works in, is not read.
  final Map<String, String> placements;

  /// The owner's order over neighbouring places, by their fold names: his
  /// first, as they stand here; the rest after, as they are laid.
  final List<String> order;

  /// The colour of each section as the settings keep it, by its fold name:
  /// the owner's, and the one the panel gave a section at the top. See
  /// [paintSections].
  final List<SectionColourEntry> colours;

  /// The terminal the owner is sitting in, from the same snapshot, and nothing
  /// when what is in front of him is not a terminal. The row whose own terminal
  /// this is stands on a ground of its own — by his word, 2026-09-09. See
  /// `docs/records/2026-09-09-owner-terminal-highlight-design.md`.
  final String? ownerTerminal;

  /// What the console in the centre shows: its job, and the terminal its
  /// viewer runs on. The row of either stands on the same ground as the row
  /// of [ownerTerminal] — the console is where the owner is. By the job at
  /// once, with no helper needed; by the terminal once `←` took the console
  /// to another conversation or to the list.
  final String? consoleJob;
  final String? consoleTty;

  /// The row of the launch the console in the centre holds before it has a
  /// job: on the same ground, until the job takes over. Or the row of the
  /// codex conversation the terminal in the centre resumes, until its
  /// window's row comes.
  final String? consoleRow;

  /// The terminals the app's own consoles run on, every one of them, and
  /// nothing before the window has said. A tab of conversations in a
  /// terminal not among them is in another program's window and stands
  /// hatched: see [isHatched].
  final Set<String>? consoleTerminals;

  /// The terminals the window's own terminals run on, and nothing before the
  /// window has said: a codex window in one of them may be made Saqlume's
  /// ([whyNotOwn]).
  final Set<String>? windowTerminals;

  /// Whether [agents] are Claude Code's own list, standing in for the
  /// helper's before it has said anything: each row says the word Claude
  /// Code gave its turn, and nothing the helper works out.
  final bool fallback;

  /// Whether a session has finished
  /// (`PanelHost.hasFinished`): its row says «finished» in place of its
  /// share of a core.
  final bool Function(AgentSession session) hasFinished;

  static bool _unfinished(AgentSession session) => false;

  /// What a session waits for the owner's decision on
  /// (`PanelHost.decisionsOf`): its row says how many, before its load.
  final List<SessionDecision> Function(AgentSession session) decisionsOf;

  static List<SessionDecision> _nothingToDecide(AgentSession session) =>
      const [];

  /// The owner has seen that this session waits for him.
  final void Function(String sessionId)? onAcknowledge;

  /// The owner stops watching this session, or watches it again.
  final void Function(String sessionId, {required bool muted})? onSetTracking;

  /// The owner makes this session Saqlume's: the whole session, for the job
  /// the press opens the console on. Once and for good: there is no way
  /// back, by the owner's word of 2026-10-24, «давай уберём кнопку "Сделать
  /// чужой". будет делать только своей. один раз и навсегда».
  final void Function(AgentSession session)? onMakeOwn;

  /// The owner clicked the row: take him to the session.
  final void Function(AgentSession session)? onActivate;

  /// The pointer came over a row, or left every row. What is shown about it is
  /// the panel's to decide: the card stands beside the side, outside this
  /// block. [RowCardActions] are the row's buttons for that card, when the row
  /// hands them over, and [tint] is the colour of the section the row stands
  /// in, which its words lean to. [ground] is the ground the row stands on,
  /// which the card is drawn on: the owner's word of 2026-10-21, «сделай
  /// карточку сессий цвета раздела».
  final void Function(
    AgentSession? session,
    Rect row,
    RowCardActions? actions,
    Color? tint,
    Color? ground,
  )?
  onHover;

  /// The owner asks to stop this session. The two-step conversation belongs to
  /// whoever placed this block; the row only asks for it.
  final void Function(AgentSession session)? onStop;

  /// The owner asks Claude Code to delete this conversation, `claude rm`, at
  /// work or unloaded. As with a stop, the asking belongs to whoever placed
  /// this block.
  final void Function(AgentSession session)? onRemove;

  /// The owner asks Claude Code to unload this conversation at work,
  /// `claude stop`, and keep it.
  final void Function(AgentSession session)? onUnload;

  /// The logins of the window's new session dialog: what a row of Saqlume's
  /// can be moved to ([loginsToSwitchTo]).
  final List<LaunchLogin> logins;

  /// The owner picked a login for this conversation of Saqlume's: an
  /// unloaded one wakes under it, and one with its process is unloaded and
  /// woken under it. Nothing means the cards offer no logins.
  final void Function(AgentSession session, LaunchLogin login)? onWakeUnder;

  /// The owner put a session into a section of its folder, or out of the one
  /// it was in with a section of `null`. Nothing means the rows offer no move.
  final void Function(String sessionId, String? sectionId)? onMove;

  /// The owner asked for a new section for this session, in its folder: the
  /// naming happens in the big window. Nothing means the menu does not offer
  /// it.
  final void Function(String folder, String sessionId)? onNewSection;

  /// The owner moved a section past its neighbour: the fold names of the
  /// whole run of neighbours, in his new order. Nothing means the headings
  /// offer no arrows.
  final void Function(List<String> names)? onOrder;

  /// The owner picked a section's colour on the circle of its heading, by
  /// its fold name, or took his pick away — `null`; and whether the helper
  /// took it. With the folder of a section that is one. Nothing means the
  /// headings offer no circle.
  final Future<bool> Function(String fold, SectionHue? hue, {String? path})?
  onColour;

  /// The room a section at the top leaves at either edge of the block, on
  /// top of the point [agentsSectionReach] leaves: six points seen on both
  /// sides by default, and see [CompactBlock.sectionSides].
  final EdgeInsets sectionSides;

  /// The owner asked for a new session, and where it starts: «+» in the
  /// block's heading from home, «+» on a section's heading in its folder,
  /// «+» on a row like that session. Nothing means no «+» anywhere.
  final void Function(NewSessionStart start)? onNewSession;

  /// The window's terminals with no agent, in the order they were opened:
  /// a row each at the top of the block, over its sections, in every view.
  /// A terminal asks nothing of the owner and works for nobody, so no view
  /// puts it away. See
  /// `docs/records/2026-10-22-terminals-without-an-agent-design.md`.
  final List<TerminalRow> terminals;

  /// The terminal the centre shows, by id: its row stands on the ground of
  /// the one in front of the owner.
  final String? terminalShown;

  /// The button with the terminal's sign beside «+»: a new terminal. Nothing
  /// means no button.
  final VoidCallback? onNewTerminal;

  /// A press on a terminal's row: it comes into the centre.
  final void Function(String id)? onShowTerminal;

  /// The bin in a terminal's card. Nothing means no bin.
  final void Function(String id)? onCloseTerminal;

  /// «+» in a terminal's card: another terminal in its folder. Nothing means
  /// no «+».
  final void Function(String id)? onNewTerminalBeside;

  /// The terminal on a folder's heading, and on a section of his: a
  /// terminal in that folder (`docs/backlog.md`, «Терминалы»: «+ терминал»
  /// на заголовке раздела-папки). Nothing means none.
  final void Function(String folder)? onNewTerminalIn;

  /// The folder in a terminal's card: its folder in the Finder. Nothing
  /// means no button.
  final void Function(String id)? onRevealTerminal;

  /// The folder in a session's card and on a section's heading: that folder
  /// in the Finder. The owner's words of 2026-10-22: «кнопка "Открыть
  /// в Finder" будет полезна и для сессий» and «"Открыть в Finder" и разделам
  /// тоже!». Nothing means no button.
  final void Function(String folder)? onRevealFolder;

  /// </> in a session's card: its folder in a code editor, by the owner's
  /// word of 2026-10-24, «нужна кнопка в карточке». Nothing means no button:
  /// the Mac has no editor to open it with.
  final void Function(String folder)? onOpenInEditor;

  /// The editor </> opens with, for its tooltip; nothing when the owner will
  /// be asked which.
  final String? editorName;

  /// The pointer came onto a terminal's row, or left it — null: the row,
  /// where it stands, the buttons it hands its card and the colour of the
  /// section it stands in, as [onHover] says them of a session's.
  final void Function(
    TerminalRow? terminal,
    Rect bounds,
    RowCardActions? actions,
    Color? tint,
  )?
  onHoverTerminal;

  /// The terminal whose card the panel has open, by id: its row stays lit
  /// while the pointer is on the card.
  final String? terminalCardFor;

  /// The pointer came onto a section's heading, or left it — null: the
  /// section by id, where its heading stands, its card and the buttons it
  /// hands the card. Both read the section as the block last drew it, so a
  /// card open across a change says what the block says. His word of
  /// 2026-10-23: «оставь плюс на заголовке, остальное в карточку».
  final void Function(
    String? section,
    Rect heading,
    WidgetBuilder? card,
    RowCardActions? actions,
  )?
  onHoverSection;

  /// The section whose card the panel has open, by id: its set of colours
  /// stays open only while it does.
  final String? sectionCardFor;

  /// The block changed the open card itself — opened the set of colours on
  /// it — and the panel draws it again.
  final VoidCallback? onCardChanged;

  @override
  State<AgentsBlock> createState() => _AgentsBlockState();
}

/// The cards of the window's sessions for its line of state, which opens
/// one over the session's name: the same card as its row's on the Agents
/// block, buttons and all, made by the same code
/// ([_SessionCardMaking], [SessionPresses]) and asked of nothing the block
/// holds but which rows get a «+» like them ([SessionSections.likeable]) —
/// «сделай кнопки всегда, и у карточки сессии тоже», «сделай так же, как с
/// трекером» (the owner's task 74, 2026-12-04). Handed down to the plates
/// through [SessionCardsScope].
class SessionHeldCards extends StatefulWidget {
  const SessionHeldCards({
    super.key,
    required this.controller,
    required this.host,
    required this.child,
  });

  final AppController controller;
  final PanelHost host;
  final Widget child;

  @override
  State<SessionHeldCards> createState() => _SessionHeldCardsState();
}

class _SessionHeldCardsState extends State<SessionHeldCards>
    with SessionPresses<SessionHeldCards>, _SessionCardMaking<SessionHeldCards>
    implements SessionCardsOf {
  @override
  AppController get sessionsController => widget.controller;

  @override
  PanelHost get sessionsHost => widget.host;

  /// No card of the panel's to close: the line's goes as the pointer
  /// leaves it for the dialog.
  @override
  void closeSessionCard() {}

  @override
  Set<String> get _likeable =>
      SessionSectionsScope.teller(context)?.likeable ?? const {};

  @override
  Map<String, String> get _sectionable =>
      SessionSectionsScope.teller(context)?.sectionable ?? const {};

  /// The Agents block as the panel configures it, for what the card's
  /// buttons read and call (`CompactPanel`).
  @override
  AgentsBlock get _block {
    final controller = widget.controller;
    final host = widget.host;
    final fallback = controller.fallbackRows.isNotEmpty;
    return AgentsBlock(
      agents: fallback ? controller.fallbackRows : controller.agentRows,
      fallback: fallback,
      muted: controller.settings.mutedSessions.toSet(),
      sections: controller.settings.agentSections,
      placements: controller.placements,
      consoleJob: controller.centreShows.job,
      consoleTty: controller.centreShows.tty,
      consoleRow: controller.centreShows.row,
      consoleTerminals: controller.consoleTerminals,
      windowTerminals: controller.windowTerminals,
      onAcknowledge: controller.acknowledgeSession,
      onSetTracking: trackSession,
      onMakeOwn: (session) => unawaited(makeSessionOwn(session)),
      onStop: stopSession,
      onRemove: (session) => unawaited(removeSession(session)),
      onUnload: (session) => unawaited(unloadSession(session)),
      logins: host.shownLogins,
      onWakeUnder: (session, login) =>
          unawaited(wakeSessionUnder(session, login)),
      onMove: (id, section) =>
          unawaited(controller.setSessionSection(id, section)),
      // «Make it a section» in this card too (task 41).
      onPinFolder: (folder, {required pinned}) =>
          unawaited(controller.setFolderPin(folder, pinned: pinned)),
      onNewSection: (folder, session) => host.openSection(
        DashboardSection.settings,
        anchor: DashboardAnchor.agentSections,
        folder: folder,
        session: session,
      ),
      onNewSession: host.newSession,
      onRevealFolder: host.revealFolder,
      onOpenInEditor: openSessionFolderInEditor,
      editorName: host.codeEditors.without?.name,
    );
  }

  @override
  SessionCardParts? partsOf(String session) {
    if (!mounted) return null;
    final rows = _ordered();
    final row = rows.where((row) => row.id == session).firstOrNull;
    if (row == null) return null;
    return (
      actions: _handedOver(row),
      commonRoot: commonDirectoryRoot([for (final row in rows) ?row.cwd]),
      finished: widget.host.hasFinished(row),
      decisions: widget.host.decisionsOf(row),
      started: startedSessions(session, rows, muted: _block.muted),
    );
  }

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onWorld);
  }

  @override
  void didUpdateWidget(SessionHeldCards old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller.removeListener(_onWorld);
      widget.controller.addListener(_onWorld);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onWorld);
    super.dispose();
  }

  /// A menu of a session that has gone goes with it, as on the block: the
  /// window does not build this again on a snapshot, so it listens itself.
  void _onWorld() {
    if (_menu case final menu?
        when !_ordered().any((row) => row.id == menu.session)) {
      setState(_closeMenu);
    }
  }

  @override
  Widget build(BuildContext context) {
    return OverlayPortal(
      controller: _overlay,
      overlayChildBuilder: _menuOver,
      child: SessionCardsScope(cards: this, child: widget.child),
    );
  }
}

/// The buttons of a session's card and the menus they open, of sections and
/// of logins: what the Agents block hands the panel's card beside a row, and
/// what the window's line of state opens over the session's name
/// ([SessionHeldCards]) — «сделай кнопки всегда, и у карточки сессии тоже»,
/// «сделай так же, как с трекером» (the owner's task 74, 2026-12-04). Both
/// make them of [_block]: the block of itself, the summary of the block as
/// the panel would configure it.
mixin _SessionCardMaking<T extends StatefulWidget> on State<T> {
  /// The block the buttons are of: the rows, the owner's choices and what a
  /// press calls.
  AgentsBlock get _block;

  /// The rows a «+» like the session is offered on, by session id.
  Set<String> get _likeable;

  /// The rows «Make it a section» is offered on, by session id, with the
  /// folder it pins.
  Map<String, String> get _sectionable;

  /// The menu of sections, over the whole window while it is open.
  final _overlay = OverlayPortalController();

  /// The row whose menu is open — the session, its folder, and its button in
  /// the overlay's coordinates — and nothing while none is.
  ///
  /// It closes on a pick, on a press beside it, when the pointer leaves the
  /// window, and when the session ends.
  ///
  /// With [logins] it is the menu of logins the conversation can be woken
  /// under rather than of sections.
  ({
    String session,
    String folder,
    String? project,
    Rect from,
    List<LaunchLogin>? logins,
  })?
  _menu;

  /// Opens the menu of sections for [session], under its button at [from] —
  /// a button in the card, which stays open under the menu: see
  /// [RowCardActions.keepsOpen].
  void _openMenu(AgentSession session, Rect from, {List<LaunchLogin>? logins}) {
    final folder = session.cwd;
    if (folder == null) return;
    final overlay = Overlay.maybeOf(context)?.context.findRenderObject();
    final local = overlay is RenderBox
        ? Rect.fromPoints(
            overlay.globalToLocal(from.topLeft),
            overlay.globalToLocal(from.bottomRight),
          )
        : from;
    setState(() {
      _menu = (
        session: session.id,
        folder: folder,
        project: session.project,
        from: local,
        logins: logins,
      );
    });
    _overlay.show();
  }

  /// Closes the menu.
  void _closeMenu() {
    if (_menu == null) return;
    _menu = null;
    // Not at once: this can be a build — a snapshot without the session — and
    // an overlay is not hidden during one. Until the frame is over it draws
    // nothing.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _menu == null) _overlay.hide();
    });
    _block.onMenuClosed?.call();
  }

  /// A section picked in the menu, or none.
  void _move(String sessionId, String? sectionId) {
    setState(_closeMenu);
    _block.onMove!(sessionId, sectionId);
  }

  /// A login picked in the menu of logins.
  void _wakeUnder(String sessionId, LaunchLogin login) {
    setState(_closeMenu);
    final session = _block.agents
        .where((session) => session.id == sessionId)
        .firstOrNull;
    if (session != null) _block.onWakeUnder?.call(session, login);
  }

  /// «New tag…» picked in the menu.
  void _newSection(String folder, String sessionId) {
    setState(_closeMenu);
    _block.onNewSection!(folder, sessionId);
  }

  /// The buttons [session]'s row hands its card, and nothing for a row that
  /// has none: Claude Code's own list, a tab that shows conversations, and a
  /// launch the helper does not know yet — every button there would ask the
  /// helper about a session it has never seen.
  ///
  /// By id rather than by the session as it is now: the card is open for a
  /// while, the list can move under it meanwhile, and a press in it is for
  /// this session and no other.
  RowCardActions? _handedOver(AgentSession session) {
    if (_block.fallback ||
        session.viewer != null ||
        session.state == AgentSessionState.launching) {
      return null;
    }
    final id = session.id;
    return RowCardActions(
      (context) => _cardActions(context, id),
      keepsOpen: () => _menu != null,
    );
  }

  /// The buttons of the session [sessionId] as the block has it now — muted
  /// or not, calling or not, where it stands — rather than as it was when the
  /// pointer came onto its row: the card stays open across snapshots and
  /// presses, and a button the last one took away must go.
  List<Widget> _cardActions(BuildContext context, String sessionId) {
    // Once: the summary's [_block] is made anew at every call.
    final block = _block;
    final rows = _ordered();
    final session = rows.where((row) => row.id == sessionId).firstOrNull;
    if (session == null ||
        block.fallback ||
        session.viewer != null ||
        session.state == AgentSessionState.launching) {
      return const [];
    }
    final byId = panelSessionsById(rows);
    final byProgram = panelFamilyGroup(session, byId, muted: block.muted) >= 2;
    // A move is offered on the row a family is named by, which is what stands
    // in a section, when it works in a folder a section can be of. Not on what
    // a program started: that stands apart whatever folder it ran in.
    final movable =
        !byProgram &&
        panelFamilyRoot(session, byId).id == session.id &&
        session.cwd != null;
    final starts = block.fallback ? null : block.onNewSession;
    final logins = block.onWakeUnder == null
        ? const <LaunchLogin>[]
        : loginsToSwitchTo(session, block.logins);
    final centre = (
      job: block.consoleJob,
      tty: block.consoleTty,
      row: block.consoleRow,
    );
    return _sessionButtons(
      context,
      session: session,
      isMuted: block.muted.contains(session.id),
      unseen: isCalling(session, muted: block.muted),
      onAcknowledge: block.onAcknowledge,
      onSetTracking: block.onSetTracking,
      // Only on a foreign row, and not on one that is Saqlume's through the
      // session it came out of: it has no mark of its own to give.
      onMakeOwn:
          block.onMakeOwn == null ||
              session.own != false ||
              byId[session.parentSessionId]?.own == true
          ? null
          : block.onMakeOwn,
      ownRefusal: session.own == false
          ? whyNotOwn(
              session,
              block.consoleTerminals,
              windowTerminals: block.windowTerminals,
            )
          : null,
      // A job of Claude Code is unloaded and deleted by Claude Code, at work
      // or not, and the stop of the tree is for the rest: the owner's choice
      // of 2026-10-19, «призрак + корзина». A conversation with no process
      // has nothing to unload, and a thread of codex's server none to stop.
      // A window of codex deletes as a job does ([isCodexWindow]).
      onStop: stopsWithItsTree(session) ? block.onStop : null,
      // A codex thread no window shows has no unload either: codex's archive
      // takes it out of codex's own list, which is not what an unload is
      // (the owner's word of 2026-10-23), and the server lets it go by
      // itself. Nor has a window of one: closed, its conversation stays
      // loaded on the server for half an hour, and the owner's word of
      // 2026-10-26, 10:20, «если мы не можем выгрузить и сделать неактивной,
      // то и кнопка эта не нужна».
      onUnload: session.unloaded == null && session.jobId != null
          ? block.onUnload
          : null,
      // A codex thread no window shows has its bin too: codex deletes it, the
      // owner's choice of 2026-10-23; and so has a window of one.
      onRemove: switch (block.onRemove) {
        final remove?
            when session.jobId != null ||
                session.isThreadRow ||
                isCodexWindow(session) =>
          remove,
        _ => null,
      },
      // Both dead, in their places, while the centre shows another session:
      // task 395, «запрет на выгрузку и удаление сессии, если она сейчас не
      // в центре».
      endsRefused: endsOnlyInCentre(
        session,
        centre: centre,
        consoleTerminals: block.consoleTerminals,
        windowTerminals: block.windowTerminals,
      ),
      onMove: movable && block.onMove != null
          ? (from) => _openMenu(session, from)
          : null,
      onWakeUnder: logins.isEmpty || session.cwd == null
          ? null
          : (from) => _openMenu(session, from, logins: logins),
      wakesUnderNow: switchesLoginNow(session),
      onNewSession: starts != null && _likeable.contains(session.id)
          ? () => starts(NewSessionLike(session))
          : null,
      onMakeSection: switch ((block.onPinFolder, _sectionable[session.id])) {
        (final pin?, final folder?) => () => pin(folder, pinned: true),
        _ => null,
      },
      onReveal: switch ((block.onRevealFolder, session.cwd)) {
        (final reveal?, final cwd?) => () => reveal(cwd),
        _ => null,
      },
      onOpenInEditor: switch ((block.onOpenInEditor, session.cwd)) {
        (final open?, final cwd?) => () => open(cwd),
        _ => null,
      },
      editorName: block.editorName,
      keysOpenFolder: showsInCentre(
        session,
        job: centre.job,
        row: centre.row,
        tty: centre.tty,
      ),
    );
  }

  /// The rows to draw, in their order.
  List<AgentSession> _ordered() =>
      orderedByName(_block.agents, consoleTerminals: _block.consoleTerminals);

  Widget _menuOver(BuildContext context) {
    final menu = _menu;
    if (menu == null) return const SizedBox.shrink();
    final sections = [
      for (final section in _block.sections)
        if (sameAgentFolder(section.folder, menu.folder) ||
            (menu.project != null &&
                sameAgentFolder(section.folder, menu.project!)))
          section,
    ];
    final placed = _block.placements[menu.session];
    final current = sections.any((section) => section.id == placed)
        ? placed
        : null;
    void closeBeside(Offset at) => setState(_closeMenu);

    return MouseRegion(
      onExit: (_) {
        if (!mounted || _menu == null) return;
        setState(_closeMenu);
      },
      child: Stack(
        fit: StackFit.expand,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (details) => closeBeside(details.globalPosition),
            onSecondaryTapDown: (details) =>
                closeBeside(details.globalPosition),
          ),
          CustomSingleChildLayout(
            delegate: _UnderTheButton(menu.from),
            child: switch (menu.logins) {
              final logins? => _LoginMenu(
                logins: logins,
                onPick: actedOn(
                  (login) => Act(
                    OwnerAction.sessionLogin,
                    row: menu.session,
                    on: true,
                  ),
                  (login) => _wakeUnder(menu.session, login),
                )!,
              ),
              null => _SectionMenu(
                sections: sections,
                current: current,
                onPick: actedOn(
                  (section) => Act(
                    OwnerAction.sessionSection,
                    row: menu.session,
                    on: section != null,
                  ),
                  (section) => _move(menu.session, section),
                )!,
                onNew: _block.onNewSection == null
                    ? null
                    : () => _newSection(
                        menu.project ?? menu.folder,
                        menu.session,
                      ),
              ),
            },
          ),
        ],
      ),
    );
  }
}

class _AgentsBlockState extends State<AgentsBlock>
    with _SessionCardMaking<AgentsBlock> {
  @override
  AgentsBlock get _block => widget;

  /// The window's sections this block last told its rows of «+» to: taken
  /// back when the block goes.
  SessionSections? _teller;

  @override
  void dispose() {
    if (_teller case final teller? when identical(teller.likeable, _likeable)) {
      teller.likeable = const {};
    }
    super.dispose();
  }

  /// The row under the pointer, by session id, and nothing while the pointer
  /// is on no row.
  String? _pointedAt;

  /// The terminal whose row the pointer is on: its ground.
  String? _terminalPointed;

  /// The rows a «+» like this session is offered on, by session id, as the
  /// last build worked them out: where a row stands, and so whether its
  /// folder is already its section's, is the build's to say.
  @override
  var _likeable = <String>{};

  @override
  var _sectionable = <String, String>{};

  /// Whether the owner pinned [folder] as a section, a trailing slash aside.
  bool _isPinned(String folder) =>
      widget.pinnedFolders.any((pinned) => sameAgentFolder(pinned, folder));

  /// The place whose heading is under the pointer, which is where its «+»
  /// stands — and nothing while the pointer is on no heading.
  String? _headingFor;

  /// The section whose set of colours is open in its card, and nothing while
  /// none is. It closes on a pick, on a second press of the circle and with
  /// the card.
  String? _pickerFor;

  /// The card of each section as this build drew it, and the buttons it
  /// hands the card, by the section's id: what the panel's card reads.
  final _sectionCards =
      <String, ({WidgetBuilder card, List<Widget> Function() buttons})>{};

  /// The owner's picks this panel wrote and the helper has not yet sent
  /// back, by fold name — `null` for a pick he took away — drawn meanwhile so
  /// that a section does not flash its old colour.
  final _pendingColours = <String, SectionHue?>{};

  /// What the settings keep of his picks, with what this panel wrote over
  /// them.
  List<SectionColourEntry> get _colours => [
    for (final entry in widget.colours)
      if (!_pendingColours.containsKey(entry.name)) entry,
    for (final MapEntry(key: fold, value: hue) in _pendingColours.entries)
      if (hue != null) SectionColourEntry(name: fold, colour: hue.name),
  ];

  @override
  void didUpdateWidget(AgentsBlock old) {
    super.didUpdateWidget(old);
    // A colour the settings now say as this panel wrote it is theirs again.
    _pendingColours.removeWhere(
      (fold, hue) =>
          widget.colours.any(
            (entry) => entry.name == fold && entry.colour == hue?.name,
          ) ||
          (hue == null && !widget.colours.any((entry) => entry.name == fold)),
    );
    final menu = _menu;
    if (menu != null &&
        !widget.agents.any((session) => session.id == menu.session)) {
      _closeMenu();
    }
  }

  /// A section dropped among its neighbours: [names] is the run of them under
  /// [parent] in the order he asked for.
  void _order(String? parent, List<String> names) {
    widget.onOrder!(names);
  }

  /// The heading's controls: the view control while there are rows to put
  /// away, then «+», which stands with rows or none and over Claude Code's
  /// own list too: a launch needs no helper; last the ⋯ of the blocks of the
  /// left side, whose title this heading is.
  Widget? _headingActions(
    AppLocalizations words, {
    required Widget? viewControl,
  }) {
    final onNewSession = widget.onNewSession;
    final plus = onNewSession == null
        ? null
        : BlockAction.sign(
            key: const Key('agents-new-session'),
            sign: const AgentMark(AgentSign.plus, size: 12),
            tooltip: withKeys(
              words.agentsNewSession,
              WindowValues.of(context).keys(WindowAction.newSession),
            ),
            act: Act(OwnerAction.sessionNew, place: CompactBlockKind.agents),
            onPressed: () => onNewSession(const NewSessionAtHome()),
          );
    final onNewTerminal = widget.onNewTerminal;
    final terminal = onNewTerminal == null
        ? null
        : BlockAction.sign(
            key: const Key('agents-new-terminal'),
            sign: const AgentMark(AgentSign.shell, size: 12),
            tooltip: withKeys(
              words.agentsNewTerminal,
              WindowValues.of(context).keys(WindowAction.newTerminal),
            ),
            act: Act(OwnerAction.terminalNew, place: CompactBlockKind.agents),
            onPressed: onNewTerminal,
          );
    final actions = [
      ?viewControl,
      ?terminal,
      ?plus,
      if (PanelBlocksMenu.of(context) != null) const PanelMenuButton(),
    ];
    if (actions.length < 2) return actions.firstOrNull;
    return Row(mainAxisSize: MainAxisSize.min, children: actions);
  }

  /// The row of a window's terminal: its sign, quiet at the prompt and lit
  /// while its shell runs something, its name and what it runs; under
  /// the pointer, the ground of a row under the pointer and its card. The bin
  /// stood on the row, under the pointer since the owner's word of
  /// 2026-10-22, «корзина на ряду пусть появляется только, когда указатель
  /// над рядом», and went into the card with its other buttons.
  CompactRow _terminalRow(
    AppLocalizations words,
    ThemeData theme,
    TerminalRow terminal, {
    required AgentSectionTree tree,
    Color? tint,
  }) {
    final here = terminal.id == widget.terminalShown;
    final pointed =
        _terminalPointed == terminal.id ||
        widget.terminalCardFor == terminal.id;
    final small = theme.textTheme.bodySmall;
    final quiet = quieted(theme, small);
    final onShow = widget.onShowTerminal;
    return CompactRow(
      key: ValueKey('terminal-${terminal.id}'),
      label: terminal.name,
      // Its name begins with its folder; what follows, the number that tells
      // two in one folder apart, stays quiet.
      loudPart: namedByFolder(terminal)
          ? folderIn(terminal.folder, tree.namedDepthOf(terminal.folder))
          : null,
      here: here,
      tint: tint,
      lit: pointed,
      // Running something, solid in the colour of work with the working
      // robot's lamp; at its prompt, an outline in the colour of a mark that
      // asks nothing: the owner's word of 2026-10-23, «неработающий значок
      // приглушённого цвета. работающий - сплошной значок с фонарём». Asleep
      // since the window's start it is the same, «спящий значок тоже не
      // нужен»; it wore a window with `Zz` in it before.
      mark: terminal.running != null
          ? AgentMark(
              AgentSign.shellLit,
              key: Key('shell-${terminal.id}'),
              color: markMoving(theme.brightness),
              accent: markLamp(theme.brightness),
            )
          : AgentMark(
              AgentSign.shell,
              key: Key('shell-${terminal.id}'),
              color: quietIn(theme, small, tint, further: true)?.color,
            ),
      trailing: switch (terminal.running) {
        final running? => ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 96),
          child: Text(
            running,
            style: quiet,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        null => null,
      },
      onHover: (inside, bounds) {
        widget.onHoverTerminal?.call(
          inside ? terminal : null,
          bounds,
          inside ? _terminalActions(terminal.id) : null,
          inside ? tint : null,
        );
        if (!mounted) return;
        setState(() {
          if (inside) {
            _terminalPointed = terminal.id;
          } else if (_terminalPointed == terminal.id) {
            _terminalPointed = null;
          }
        });
      },
      onTap: acted(
        Act(OwnerAction.terminalOpen, row: terminal.id),
        onShow == null ? null : () => onShow(terminal.id),
      ),
    );
  }

  /// The buttons a terminal's row hands its card: another terminal in its
  /// folder, the folder in the Finder, and the bin in the red of a session's,
  /// as what it does is not undone either. By id: the card stays open while
  /// the list changes under it.
  RowCardActions? _terminalActions(String id) {
    final beside = widget.onNewTerminalBeside;
    final reveal = widget.onRevealTerminal;
    final close = widget.onCloseTerminal;
    if (beside == null && reveal == null && close == null) return null;
    return RowCardActions((context) {
      if (!widget.terminals.any((terminal) => terminal.id == id)) {
        return const [];
      }
      final words = AppLocalizations.of(context)!;
      final theme = Theme.of(context);
      return [
        if (beside != null)
          RowAction.sign(
            key: Key('terminal-beside-$id'),
            sign: AgentMark(
              AgentSign.plus,
              color: theme.colorScheme.onSurfaceVariant,
            ),
            tooltip: words.rowActionNewTerminalHere,
            act: Act(OwnerAction.terminalNew, what: ActOf.beside, row: id),
            onPressed: () => beside(id),
          ),
        if (reveal != null)
          RowAction.sign(
            key: Key('terminal-reveal-$id'),
            sign: AgentMark(
              finderSign(theme.brightness),
              color: theme.colorScheme.onSurfaceVariant,
            ),
            tooltip: (keysAreLinux
                ? words.rowActionRevealInFinderLinux
                : words.rowActionRevealInFinder),
            act: Act(OwnerAction.folderReveal, row: id),
            onPressed: () => reveal(id),
          ),
        if (close != null)
          RowAction.sign(
            key: Key('terminal-close-$id'),
            sign: AgentMark(AgentSign.bin, color: theme.colorScheme.error),
            tooltip: words.rowActionCloseTerminal,
            act: Act(OwnerAction.terminalClose, row: id),
            onPressed: () => close(id),
          ),
      ];
    });
  }

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final sessions = _ordered();
    // Not the id alone: it is not always one row. See
    // `distinctSessionIdentities` for what happens when it is not.
    final keys = [
      for (final identity in distinctSessionIdentities(sessions))
        ValueKey('row-$identity'),
    ];
    // Where each session stands, worked out once for the block: which family
    // it is of, and which part of the list that family belongs to. Both are
    // about the list rather than the row.
    final byId = panelSessionsById(sessions);
    final placed = [
      for (final (index, session) in sessions.indexed)
        _Placed(
          session: session,
          key: keys[index],
          started: panelStartedBy(session.id, sessions, byId).length,
          family: panelFamilyRoot(session, byId),
          group: panelFamilyGroup(session, byId, muted: widget.muted),
        ),
    ];
    // The rows: a session that came out of another has none, whatever it
    // does, and its parent's row says how many there are. The owner's word of
    // 2027-01-02, task 674: «каждый из них мне ни к чему. только место
    // занимают. достаточно показать их кол-во», «дочерних не показывай
    // никогда, даже если зовут». By the parent it names rather than by the
    // row of it: the window takes a row it deletes off at once, and the
    // children of it would stand up for the seconds the helper still has them.
    final rows = [
      for (final row in placed)
        if (row.session.parentSessionId == null) row,
    ];
    // How much of the block the control in its heading leaves in sight.
    final view = AgentsView.of(widget.folded);
    // His own work, the sessions he stopped watching among it whether they
    // are in sight or not: what the folders are worked out from. They were
    // worked out from the rows in sight until his word of 2026-10-13 — «если
    // есть неотслеживаемые раздел показывать, даже если нет активных или одна
    // активная» — and a folder lost its heading the moment he put them away.
    final own = [
      for (final row in rows)
        if (!row.byProgram) row,
    ];
    final program = [
      for (final row in rows)
        if (row.byProgram) row,
    ];
    String? sectionOf(String family) => widget.placements[family];

    // The folder a family stands in: its own, or the checkout its folder is a
    // worktree of. Until 2026-11-06 a family in a worktree stood in the
    // checkout only while it wore a section of his made there (his word of
    // 2026-10-21, «сейчас TT-2740 работает в worktree и из-за этого
    // не получает ярлыки»), and the worktrees of one checkout made a folder
    // «worktrees» under it; then his word, «сесии, работающие в worktrees
    // не объединять в папке worktrees в панели. пусть остаются в основной».
    // A section made in the worktree's own folder still keeps it there.
    String? standsIn(AgentSession family) {
      final project = family.project;
      final cwd = family.cwd;
      if (project == null) return cwd;
      final section = sectionOf(family.id);
      if (cwd != null &&
          section != null &&
          widget.sections.any(
            (choice) =>
                choice.id == section && sameAgentFolder(choice.folder, cwd),
          )) {
        return cwd;
      }
      return project;
    }

    String? folderOf(_Placed row) => standsIn(row.family);
    // The folders where a family of his stands in a section of his: each keeps
    // a heading, which his section stands under.
    final kept = <String>{
      for (final row in own)
        if ((folderOf(row), sectionOf(row.family.id)) case (
          final folder?,
          final section?,
        ))
          if (widget.sections.any(
            (choice) =>
                choice.id == section && sameAgentFolder(choice.folder, folder),
          ))
            folder,
    };
    final tree = AgentSectionTree.of(
      {for (final row in own) row.family.id: folderOf(row)}.values,
      kept: kept,
      pinned: widget.pinnedFolders,
      apart: (path) => widget.folded.contains(agentsApartFold(path)),
    );
    final terminalsHeading = widget.terminals.isEmpty
        ? null
        : words.agentsTerminals;
    final places = AgentPlaces.of(
      tree: tree,
      sections: widget.sections,
      order: widget.order,
      terminals: terminalsHeading,
    );
    final calling = {
      for (final session in sessions)
        if (isCalling(session, muted: widget.muted))
          panelFamilyRoot(session, byId).id,
    };
    // Of the sessions with no row too: their names wear the section's colour
    // elsewhere in the window.
    final placeOf = {
      for (final row in placed)
        if (!row.byProgram)
          row: places.placeOf(
            standsIn(row.family),
            section: sectionOf(row.family.id),
          ),
    };
    // Every place takes its colour, at the top in the order they stand, his
    // own at the bottom after them: one answer from one snapshot, whatever
    // the view puts out of sight.
    final top = [
      for (final place in places.under(null)) place.fold,
      if (program.isNotEmpty) PanelFold.agentsByProgram.id,
    ];
    final parentOf = <String, String>{};
    void nest(AgentPlace place) {
      for (final child in places.under(place.id)) {
        parentOf[child.fold] = place.fold;
        nest(child);
      }
    }

    places.under(null).forEach(nest);
    final paints = paintSections(
      top: top,
      parentOf: parentOf,
      stored: _colours,
    );
    _tellSections(context, {
      for (final row in placed)
        if (row.byProgram
                ? (paints[PanelFold.agentsByProgram.id], 0)
                : switch (places.at(placeOf[row] ?? '')) {
                    final at? => (paints[at.fold], at.depth),
                    null => (null, 0),
                  }
            case (final paint?, final depth))
          row.session.id: (paint: paint, depth: depth),
    }, muted: widget.muted);

    // How many sessions the control in the heading puts out of sight: the
    // ones he stopped watching, and every one standing in a section he hid.
    final programHidden = widget.folded.contains(
      hiddenPlaceFold(PanelFold.agentsByProgram.id),
    );
    bool putAway(_Placed row) =>
        row.muted ||
        (row.byProgram
            ? programHidden
            : _hiddenAbove(places, placeOf[row], null));
    final away = rows.where(putAway).length;
    final block = CompactBlock(
      title: words.sectionAgents,
      headsPanel: true,
      // «No agents» is a claim about the machine, and with every session
      // put out of sight it would be a false one: they are there, and the
      // control beside the heading says how many.
      empty: rows.isEmpty
          ? words.compactNoAgents
          : switch (view) {
              AgentsView.all => words.compactNoAgents,
              AgentsView.watched => words.compactOnlyHidden,
            },
      // Less air below than a block has: the Sleep line stands right under
      // it, by the owner's word of 2026-10-19, «панель размести ближе
      // к блоку агентов».
      padding: const EdgeInsets.fromLTRB(
        panelSidePadding - 1,
        6,
        panelSidePadding - 1,
        2,
      ),
      // His word of 2026-10-14: «увеличь общие боковые паддинги везде,
      // кроме разделов агентов».
      sectionReach: agentsSectionReach,
      sectionSides: widget.sectionSides,
      titleAction: _headingActions(
        words,
        // With nobody to put away the second view is the first one over
        // again, and a press that changed nothing on the screen would read
        // as one that did not land: the control is offered once there is.
        viewControl:
            widget.onView == null ||
                rows.isEmpty ||
                (view == AgentsView.all && away == 0)
            ? null
            : _ViewControl(
                view: view,
                notWatched: away,
                onPressed: acted(
                  Act(OwnerAction.sessionsView, on: view == AgentsView.watched),
                  () => widget.onView!(switch (view) {
                    AgentsView.all => AgentsView.watched,
                    AgentsView.watched => AgentsView.all,
                  }),
                )!,
              ),
      ),
      rows: _drawn(
        context,
        words,
        theme,
        places: places,
        tree: tree,
        paints: paints,
        placeOf: placeOf,
        own: own,
        program: program,
        calling: calling,
        view: view,
        worked: {for (final row in own) row: folderOf(row)},
      ),
    );
    return OverlayPortal(
      controller: _overlay,
      overlayChildBuilder: _menuOver,
      child: block,
    );
  }

  /// The menu of sections over the whole window: what stands beside it is a
  /// ground that closes it on a press and asks nothing.

  /// What a session's row says at its right edge: the share of a core it
  /// takes, when the helper measured it, and nothing else. How many processes
  /// it holds stood after it from 2026-11-09 until the owner's word of
  /// 2026-12-13: «убрать из панели агентов кол-во процессов… оставить только
  /// проценты» (task 281); the card under the pointer still counts them.
  ///
  /// The block is built again only when [AgentSession.unmeasured] changes,
  /// and the share changes with nearly every snapshot: the cell selects it
  /// of the controller itself, and is the only thing built again for a new
  /// reading. Whether there is a cell at all is the block's, keyed on
  /// whether the session has a share.
  Widget? _load(AgentSession session, TextStyle? quiet) {
    if (session.cpuCores == null) return null;
    return AppSelector<double?>(
      key: Key('row-load-${session.id}'),
      select: (controller) {
        for (final row in controller.agentRows) {
          if (row.id == session.id) return row.cpuCores;
        }
        return session.cpuCores;
      },
      builder: (context, cores) => Text(
        cores == null ? '' : formatCoreShare(cores),
        style: quiet,
        overflow: TextOverflow.ellipsis,
      ),
    );
  }

  /// [rest] of the right edge of [session]'s row with the number of sessions
  /// that came out of it before it, `›9`, and nothing more for none: they have
  /// no rows of their own (task 674).
  Widget? _withStarted(
    AgentSession session,
    int started,
    TextStyle? quiet,
    Widget? rest,
  ) {
    if (started == 0) return rest;
    final count = Text(
      '$_descentMark$started',
      key: Key('row-started-${session.id}'),
      semanticsLabel: AppLocalizations.of(context)!
          .sessionStartedCount(started),
      style: quiet,
    );
    if (rest == null) return count;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        count,
        const SizedBox(width: 6),
        Flexible(child: rest),
      ],
    );
  }

  /// [rest] of the right edge of [session]'s row with the number of
  /// decisions it waits for before it, on the plate the tracker says «to
  /// decide» on: the owner's pick, «#643 А» (2026-12-31). The number stands
  /// for one too, and stays while the owner has seen the row and answered
  /// nothing. On a row they stopped watching it is in the row's own quiet
  /// colour, [muted].
  Widget? _withDecisions(
    AgentSession session,
    ThemeData theme,
    Widget? rest, {
    required Color? muted,
  }) {
    final count = widget.decisionsOf(session).length;
    if (count == 0) return rest;
    final sign = Semantics(
      label: AppLocalizations.of(context)!.sessionDecisionsCount(count),
      excludeSemantics: true,
      child: TrackerPill(
        key: Key('row-decisions-${session.id}'),
        words: count > 99 ? '99+' : '$count',
        colour: muted ?? markCalling(theme.brightness),
        onPlate: true,
      ),
    );
    if (rest == null) return sign;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        sign,
        const SizedBox(width: 6),
        Flexible(child: rest),
      ],
    );
  }

  /// Tells the window the section every session stands in, for what wears
  /// their colours elsewhere: see [SessionSections]. After the frame, as
  /// telling while building would rebuild the ones listening in the middle
  /// of it.
  static void _tellSections(
    BuildContext context,
    Map<String, SessionSection> sections, {
    required Set<String> muted,
  }) {
    final teller = SessionSectionsScope.teller(context);
    if (teller == null) return;
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => teller.take(sections, muted: muted),
    );
  }

  /// Whether [place] or a place it stands in, up to and not counting [below],
  /// is one he hid. With nothing for [below] the whole way up is asked.
  bool _hiddenAbove(AgentPlaces places, String? place, String? below) {
    for (var at = place; at != null && at != below;) {
      final standing = places.at(at);
      if (standing == null) return false;
      if (widget.folded.contains(hiddenPlaceFold(standing.fold))) return true;
      at = standing.parent;
    }
    return false;
  }

  /// The rows the block draws, in their sections: the rows of the top of the
  /// block first, then its sections, and at the bottom what a program started,
  /// on a ground of its own.
  ///
  /// Every section is drawn once, under the key of its place, and every row
  /// once, in the section of his it stands in or else the deepest section that
  /// holds its family's folder — counted rather than read off the order, which
  /// is what this was before and what took the panel down. While the pointer
  /// rests on the block a session that arrives waits at the end and one the
  /// helper stops keeping silent keeps its place; a heading written at every
  /// change of kind was then written twice, and two siblings under one key take
  /// the whole panel down with «Duplicate keys found» — the owner met it twice,
  /// 2026-09-22 15:16 and 15:35.
  ///
  /// [own] and [program] are every row, in sight or not. In the second [view]
  /// the sessions he stopped watching are not drawn and the sections he hid
  /// are drawn only for what calls in them. The headings count them apart.
  List<CompactEntry> _drawn(
    BuildContext context,
    AppLocalizations words,
    ThemeData theme, {
    required AgentPlaces places,
    required AgentSectionTree tree,
    required Map<String, SectionPaint> paints,
    required Map<_Placed, String?> placeOf,
    required List<_Placed> own,
    required List<_Placed> program,
    required Set<String> calling,
    required AgentsView view,
    Map<_Placed, String?> worked = const {},
  }) {
    final tucked = view != AgentsView.all;
    bool hidden(String fold) => widget.folded.contains(hiddenPlaceFold(fold));
    bool calls(_Placed row) => calling.contains(row.family.id);
    // The hatched rows of a place stand after its own rows and over the
    // sections inside it, by the owner's word of 2026-10-23: «подними чужие
    // сессии над разделами». From 2026-10-20 they stood under them, by his
    // «пусть заштрихованные будут ниже дочерних разделов».
    bool hatched(_Placed row) => isHatched(row.family, widget.consoleTerminals);
    // A session he stopped watching is not drawn while the control in the
    // heading puts them away. It is counted all the same.
    bool inSight(_Placed row) => !(tucked && row.muted);
    // «+» on a heading and on a row needs the helper's folders: over Claude
    // Code's own list the block's heading keeps the one «+» it has.
    final starts = widget.fallback ? null : widget.onNewSession;
    // «+» on a row starts a session like that one, with no picker: on the
    // root of a family of Claude Code or codex, the programs a launch
    // starts, standing under a heading of another folder than its own. A row
    // in its own folder has the heading's «+»; a descendant stands under its
    // parent wherever it works, and the family is the sample.
    bool likeable(_Placed row) {
      final session = row.session;
      final cwd = session.cwd;
      if (row.byProgram ||
          row.family.id != session.id ||
          cwd == null ||
          session.vendor == AgentVendor.agy ||
          session.viewer != null) {
        return false;
      }
      final place = switch (placeOf[row]) {
        final id? => places.at(id),
        null => null,
      };
      return place == null || !sameAgentFolder(place.folder, cwd);
    }

    // The rows «+» stands on in the card, worked out with the places of this
    // build: the card reads them when it is laid out, after the block built,
    // and so does the card over the session's name in the window's line of
    // state ([SessionSections.likeable]).
    _likeable = {
      for (final row in own)
        if (likeable(row)) row.session.id,
    };
    // «Make it a section» (task 41, Г1): on the root of a family that stands
    // under a heading of another folder than its project's, which the pin
    // makes a section of its own; not on what a program started.
    _sectionable = {
      for (final row in own)
        if (!row.byProgram && row.family.id == row.session.id)
          if (worked[row] case final folder?)
            if (!_isPinned(folder) &&
                switch (placeOf[row]) {
                  final id? => switch (places.at(id)) {
                    final at? => !sameAgentFolder(at.folder, folder),
                    null => true,
                  },
                  null => true,
                })
              row.session.id: folder,
    };
    _teller = SessionSectionsScope.teller(context)
      ?..likeable = _likeable
      ..sectionable = _sectionable;

    // Faded in a section he hid — and never a call, which is the one row such
    // a section is in sight for.
    // [tint] is the colour of the section it is drawn in, which its card
    // takes.
    CompactRow drawn(
      _Placed row, {
      bool faded = false,
      Color? tint,
      Color? ground,
    }) {
      return _row(
        context,
        words,
        theme,
        row.session,
        row.key,
        started: row.started,
        faded: faded && !calls(row),
        tint: tint,
        ground: ground ?? (tint == null ? null : tintedGround(theme, tint)),
      );
    }

    /// How many of a heading's rows are put away, which it writes after its
    /// name; none while the control shows them all. The rows in sight are not
    /// counted: his word of 2026-10-20, «убери кол-во сессий из заголовка
    /// раздела. показывай только кол-во скрытых».
    int apart(List<_Placed> rows, bool Function(_Placed row) putAway) =>
        tucked ? rows.where(putAway).length : 0;

    // The headings that answer to the pointer in this build: the one it was
    // last on may have left the block without the pointer leaving it.
    final pointable = <String>{};
    _sectionCards.clear();
    // The quiet colour of a card's buttons, as a row's card has them.
    final inCard = theme.colorScheme.onSurfaceVariant;

    /// What the heading of the section [id] does with the pointer: «+» on it
    /// while the pointer is there, and the section's card beside the side.
    void Function(bool inside, Rect heading) pointedAt(String id) {
      pointable.add(id);
      return (inside, heading) {
        widget.onHoverSection?.call(
          inside ? id : null,
          heading,
          inside
              ? (context) =>
                    _sectionCards[id]?.card(context) ?? const SizedBox.shrink()
              : null,
          inside
              ? RowCardActions(
                  (_) => _sectionCards[id]?.buttons() ?? const <Widget>[],
                )
              : null,
        );
        if (!mounted) return;
        setState(() {
          if (inside) {
            _headingFor = id;
          } else if (_headingFor == id) {
            _headingFor = null;
          }
        });
      };
    }

    /// The button that hides a section, or brings back one he hid. His word of
    /// 2026-10-13: «надо сделать возможность прятать весь раздел - сессии
    /// внутри него при этом остаются такими как были».
    Widget hiding(String id, String fold, {required bool isHidden}) =>
        RowAction.sign(
          key: Key(isHidden ? 'section-unhide-$id' : 'section-hide-$id'),
          sign: AgentMark(
            isHidden ? AgentSign.eye : AgentSign.eyeShut,
            color: inCard,
          ),
          tooltip: isHidden
              ? words.compactSectionUnhide
              : words.compactSectionHide,
          act: Act(OwnerAction.sectionChange, what: ActOf.hide, on: !isHidden),
          onPressed: () =>
              widget.onFold!(hiddenPlaceFold(fold), folded: !isHidden),
        );

    /// The button that sets a folder apart from the sections of the folders
    /// inside it, or takes them back inside: his word of 2026-10-23, «нужна
    /// кнопка, по которой родительскую папку можно сделать самостоятельной
    /// (отделить от дочерних), и кнопка - вернуть обратно». Set apart, they
    /// stand right after it in the order they stood in it — «сначала
    /// родитель, затем дети, как они были внутри родителя» — and taken back,
    /// they keep their order among themselves, which his order already holds.
    Widget? apartness(AgentPlace place) {
      if (place.owners || place.folder.isEmpty) return null;
      if (tree.partsOf(place.folder).isEmpty) return null;
      final isApart = tree.isApart(place.folder);
      final name = agentsApartFold(place.folder);
      return RowAction.sign(
        key: Key(
          isApart ? 'section-inside-${place.id}' : 'section-apart-${place.id}',
        ),
        sign: AgentMark(
          isApart ? AgentSign.sectionsInside : AgentSign.sectionsApart,
          color: inCard,
        ),
        tooltip: isApart
            ? words.compactSectionInside
            : words.compactSectionApart,
        act: Act(OwnerAction.sectionChange, what: ActOf.apart, on: !isApart),
        onPressed: () {
          widget.onFold!(name, folded: !isApart);
          if (isApart || widget.onOrder == null) return;
          _order(place.parent, [
            for (final sibling in places.under(place.parent)) ...[
              sibling.fold,
              if (sibling.id == place.id)
                for (final part in places.under(place.id))
                  if (!part.owners) part.fold,
            ],
          ]);
        },
      );
    }

    /// The pin in the card of a folder's section: the section stays with one
    /// session in it or none, by his word of 2026-11-20 — «нужно сделать
    /// возможность зафиксировать раздел проекта, даже когда в нём одна сессия
    /// или даже нет сессий».
    Widget? pinning(AgentPlace place) {
      final onPin = widget.onPinFolder;
      if (onPin == null || place.owners || place.folder.isEmpty) return null;
      final pinned = _isPinned(place.folder);
      return RowAction.sign(
        key: Key(
          pinned ? 'section-unpin-${place.id}' : 'section-pin-${place.id}',
        ),
        sign: AgentMark(
          pinned ? AgentSign.pinned : AgentSign.pin,
          color: inCard,
        ),
        tooltip: pinned ? words.compactSectionUnpin : words.compactSectionPin,
        act: Act(OwnerAction.sectionChange, what: ActOf.pin, on: !pinned),
        onPressed: () => onPin(
          // The folder as he pinned it, so that the helper lets that one go.
          pinned
              ? widget.pinnedFolders.firstWhere(
                  (folder) => sameAgentFolder(folder, place.folder),
                )
              : place.folder,
          pinned: !pinned,
        ),
      );
    }

    /// «+» on a section's heading: the picker in its folder, and a section of
    /// his carried along, which the new session is put in once it is there.
    Widget newSessionIn(AgentPlace place) => BlockAction.sign(
      key: Key('section-new-session-${place.id}'),
      sign: const AgentMark(AgentSign.plus, size: 12),
      tooltip: words.agentsNewSessionHere,
      act: const Act(OwnerAction.sessionNew, place: ActOf.section),
      onPressed: () => starts!(
        NewSessionInFolder(
          place.folder,
          sectionId: place.owners
              ? place.id.substring('section:'.length)
              : null,
        ),
      ),
    );

    /// The terminal on a section's heading, beside its «+»: a terminal in
    /// its folder, the folder a section of his lives in for his.
    Widget newTerminalIn(AgentPlace place) => BlockAction.sign(
      key: Key('section-new-terminal-${place.id}'),
      sign: const AgentMark(AgentSign.shell, size: 12),
      tooltip: words.rowActionNewTerminalHere,
      act: const Act(OwnerAction.terminalNew, place: ActOf.section),
      onPressed: () => widget.onNewTerminalIn!(place.folder),
    );

    /// The folder in a section's card: its folder in the Finder, the folder
    /// a section of his lives in for his.
    Widget revealing(AgentPlace place) => RowAction.sign(
      key: Key('section-reveal-${place.id}'),
      sign: AgentMark(finderSign(theme.brightness), color: inCard),
      tooltip: (keysAreLinux
          ? words.rowActionRevealInFinderLinux
          : words.rowActionRevealInFinder),
      act: const Act(OwnerAction.folderReveal, what: ActOf.section),
      onPressed: () => widget.onRevealFolder!(place.folder),
    );

    List<_Placed> within(AgentPlace place) => [
      for (final row in own)
        if (places.isWithin(placeOf[row], place.id)) row,
    ];

    /// Whether [place] is drawn at all: it has a row, and it is not one he
    /// hid that the control puts away with nobody calling in it. A heading
    /// over rows put away stands, by his word of 2026-10-13.
    bool standing(AgentPlace place) {
      // In every view: a terminal asks nothing and works for nobody, so no
      // view of the sessions puts it away.
      if (place.id == agentsTerminalsPlace) return widget.terminals.isNotEmpty;
      final rows = within(place);
      if (rows.isEmpty) {
        // One he pinned stands with nobody in it, unless he hid it and the
        // control puts it away: then nothing in it calls.
        if (!place.owners && _isPinned(place.folder)) {
          return !(tucked && hidden(place.fold));
        }
        // One holding a section that stands with nobody in it — one he
        // pinned — frames it: the frame is what holds that section, and a
        // folder taken back inside by the button of its sections would go
        // with both of its pinned projects otherwise (task 409).
        //
        // A folder set apart holds none of its sections, and with nobody of
        // its own it stands nowhere: they carry the button that takes them
        // back. His word of 2026-12-18 (task 409), «раздел без своих рядов,
        // где только вложенные, не показывай». Until then it headed them
        // with nothing under the heading but the button.
        if (places.under(place.id).any(standing)) {
          return !(tucked && hidden(place.fold));
        }
        return false;
      }
      if (tucked && hidden(place.fold)) return rows.any(calls);
      return true;
    }

    /// The buttons in the card of a folder's section that take it back inside
    /// each folder set apart above it that stands nowhere for nobody of its
    /// own, nearest first: his answer of 2026-12-18 (task 409), «Кнопка в
    /// карточке вложенного раздела». A press takes back every section that
    /// folder held, as the button on its heading would.
    List<Widget> backInside(AgentPlace place) {
      if (place.owners || place.folder.isEmpty) return const [];
      final buttons = <Widget>[];
      // Up to the first that stands: its heading carries its own button, and
      // the button of every one above it, if any, is in its card.
      for (
        var holder = tree.holderOf(place.folder);
        holder != null && tree.isApart(holder);
        holder = tree.holderOf(holder)
      ) {
        final at = places.at('folder:$holder');
        if (at == null || standing(at)) break;
        buttons.add(
          RowAction.sign(
            key: Key('section-inside-${at.id}-from-${place.id}'),
            sign: AgentMark(AgentSign.sectionsInside, color: inCard),
            tooltip: words.compactSectionInsideOf(at.label),
            act: const Act(
              OwnerAction.sectionChange,
              what: ActOf.apart,
              on: false,
            ),
            onPressed: () =>
                widget.onFold!(agentsApartFold(at.folder), folded: false),
          ),
        );
      }
      return buttons;
    }

    /// The sections of his standing anywhere inside [place], as they are laid.
    Iterable<AgentPlace> hisInside(String place) sync* {
      for (final child in places.under(place)) {
        if (child.owners) {
          yield child;
        } else {
          yield* hisInside(child.id);
        }
      }
    }

    /// The colour a section is drawn in, by its fold name: its frame, the band
    /// under its heading, its name and its sign. His word of
    /// 2026-10-21: «не только заголовку, а всему разделу».
    SectionPaint? paintOf(String fold) => paints[fold];
    Color? tintOf(String fold) => paintOf(fold)?.colour(theme.brightness);

    /// The one row of a section he pinned with no session in it: the picker
    /// in its folder, as the «+» on its heading opens it.
    CompactRow newSessionRow(AgentPlace place, {bool faded = false}) =>
        CompactRow(
          key: Key('pinned-new-session-${place.id}'),
          label: words.agentsNewSessionRow,
          mark: const AgentMark(AgentSign.plus, size: 12),
          faded: faded,
          tint: tintOf(place.fold),
          onTap: acted(
            const Act(OwnerAction.sessionNew, place: ActOf.section),
            () => starts!(NewSessionInFolder(place.folder)),
          ),
        );

    Color? wordsOf(String fold) => paintOf(fold)?.words(theme.brightness);

    // The row of a section's project, first in it (task 41, choice А1): in
    // a section of a folder he pinned, or of one where a family of his works
    // itself that is a project, the main checkout of a repository or a
    // folder with a tracker; not one that only holds the folders of others,
    // and not a folder such as the home one.
    CompactRow? projectRow(AgentPlace place, {bool faded = false}) {
      final show = widget.onShowProject;
      if (show == null || place.owners || place.folder == '') return null;
      final families = [
        for (final MapEntry(key: row, value: folder) in worked.entries)
          if (folder != null && sameAgentFolder(folder, place.folder))
            row.family,
      ];
      final project =
          _isPinned(place.folder) ||
          families.any(
            (family) => switch (family.project) {
              final main? => sameAgentFolder(main, place.folder),
              null => false,
            },
          ) ||
          (families.isNotEmpty &&
              (widget.keepsTracker?.call(place.folder) ?? false));
      if (!project) return null;
      return CompactRow(
        key: Key('project-row-${place.id}'),
        label: words.agentsProjectRow,
        // The host's mark, «i» for a project on none, in the colour of the
        // section's name, as its heading's folder: the owner's word of
        // 2026-12-11, «цвет Б. для значка можем взять значок GitHub/GitLab
        // для GitHub/GitLab проектов, и 5 для остальных».
        mark: AgentMark(
          switch (widget.repoHostOf?.call(place.folder)) {
            RepoHost.gitHub => AgentSign.github,
            RepoHost.gitLab => AgentSign.gitlab,
            null => AgentSign.info,
          },
          size: 12,
          color: wordsOf(place.fold),
        ),
        // Level with the middle of the letters, as a session's robot: in the
        // middle of the row the mark stood above them, the owner's word of
        // 2026-12-11, «значки надо выровнять. сейчас они уходят наверх».
        markBesideWords: true,
        here: switch (widget.projectShown) {
          final shown? => sameAgentFolder(shown, place.folder),
          null => false,
        },
        faded: faded,
        tint: tintOf(place.fold),
        onTap: acted(
          const Act(OwnerAction.pageOpen, what: ActOf.project),
          () => show(place.folder),
        ),
      );
    }

    /// The ground the rows of the place [id] stand on: its own section's, in
    /// its colour — see [tintedGround].
    Color? groundOf(String id) {
      final at = places.at(id);
      if (at == null) return null;
      return switch (tintOf(at.fold)) {
        final tint? => tintedGround(theme, tint, depth: at.depth),
        null => null,
      };
    }

    /// The circle in the card of the section [id]: see [sectionColourAction].
    Widget colouring(String id, String fold) => sectionColourAction(
      context,
      id: id,
      paint: paintOf(fold),
      onPressed: () {
        setState(() => _pickerFor = _pickerFor == id ? null : id);
        widget.onCardChanged?.call();
      },
    );

    /// The set of colours in the card of the section [id] while it is open
    /// ([sectionPalette]). A pick is drawn at once.
    Widget? picker(String id, String fold, {String? path}) {
      final onColour = widget.onColour;
      if (_pickerFor != id || onColour == null) return null;
      final name = fold;
      void pick(SectionHue? hue) {
        setState(() {
          _pickerFor = null;
          _pendingColours[name] = hue;
        });
        widget.onCardChanged?.call();
        // A pick the helper refused is not his colour: the banner says why,
        // and the section goes back to what the settings keep.
        unawaited(
          onColour(name, hue, path: path).then((took) {
            if (took || !mounted) return;
            if (!_pendingColours.containsKey(name)) return;
            if (_pendingColours[name] != hue) return;
            setState(() => _pendingColours.remove(name));
          }),
        );
      }

      return sectionPalette(
        context,
        id: id,
        paint: paintOf(fold),
        onPick: pick,
      );
    }

    /// The card of the section [place] and its buttons, kept for the panel
    /// to read: see [_sectionCards]. [count] is how many it holds.
    void carded(
      AgentPlace place, {
      required int count,
      required Widget mark,
      bool terminals = false,
      bool isHidden = false,
      List<Widget> Function()? buttons,
    }) {
      final tint = tintOf(place.fold);
      _sectionCards[place.id] = (
        card: (context) => SectionHoverCard(
          label: place.label,
          mark: mark,
          folder: place.folder.isEmpty ? null : place.folder,
          count: count,
          terminals: terminals,
          hidden: isHidden,
          picker: picker(
            place.id,
            place.fold,
            path: place.fold == agentsFolderFold(place.folder)
                ? place.folder
                : null,
          ),
          tint: tint,
          ground: tint == null
              ? null
              : tintedGround(theme, tint, depth: place.depth),
        ),
        buttons: buttons ?? () => const [],
      );
    }

    /// What carries the heading of [place] among its neighbours that are
    /// drawn, when he can order them.
    SectionCarry? carry(AgentPlace place) => widget.onOrder == null
        ? null
        : _carry(
            place,
            [
              for (final sibling in places.under(place.parent))
                if (standing(sibling)) sibling,
            ],
            all: places.under(place.parent),
            heads: (sibling) =>
                sibling.owners ||
                    sibling.folder.isEmpty ||
                    !tree.isApart(sibling.folder)
                ? const {}
                : {
                    for (final part in tree.partsOf(sibling.folder))
                      'folder:$part',
                  },
          );

    /// What kind of section a place is, before its name and in its colour:
    /// a folder's a folder, his own a tag. The owner's word of 2026-10-13:
    /// «разделам/папкам дай значок папки (как в кнопке). предложи значок
    /// пользовательским разделам», and of the tag he took: «ярлык, но сделай
    /// его тоньше, чтобы по высоте он соответствовал папке».
    Widget kindOf(AgentPlace place) => AgentMark(
      place.owners ? AgentSign.tag : AgentSign.folder,
      color: wordsOf(place.fold),
    );

    /// What a place keeps in sight while its rows are not, folded or hidden:
    /// the calls. A section is folded so that its quiet rows stop taking room,
    /// and a call is the one row the panel is for.
    ///
    /// The calls of the folders inside it stand bare, as rows of its own. The
    /// calls of a section of his stand under its name, by his word of
    /// 2026-10-13: «если сессия в пользовательском разделе, то раздел
    /// показывать всегда, даже когда родительский раздел свёрнут и сессия
    /// призывает» — a folder's name is where the session works, which its row
    /// already says, and his section's name is what he sorted it by. The name
    /// and nothing more: the fold that keeps the rest away is the parent's.
    /// Rows first, then the hatched rows, then sections, as [inside] lays
    /// them.
    List<CompactEntry> callsOf(AgentPlace place) {
      final inHis = {for (final his in hisInside(place.id)) his.id};
      bool bare(_Placed row) => calls(row) && !inHis.contains(placeOf[row]);
      return [
        for (final row in within(place))
          if (bare(row) && !hatched(row))
            drawn(row, tint: tintOf(place.fold), ground: groundOf(place.id)),
        for (final row in within(place))
          if (bare(row) && hatched(row))
            drawn(row, tint: tintOf(place.fold), ground: groundOf(place.id)),
        for (final his in hisInside(place.id))
          if (within(his) case final rows when rows.any(calls))
            CompactSection(
              id: his.id,
              label: his.label,
              putAway: apart(rows, (row) => !inSight(row)),
              colour: wordsOf(his.fold),
              tint: tintOf(his.fold),
              mark: kindOf(his),
              depth: place.depth + 1,
              byOwner: paintOf(his.fold)?.byOwner ?? false,
              folds: false,
              faded: hidden(his.fold),
              entries: [
                for (final row in rows)
                  if (calls(row))
                    drawn(
                      row,
                      tint: tintOf(his.fold),
                      ground: groundOf(his.id),
                    ),
              ],
            ),
      ];
    }

    // The rows standing directly in a place, then its hatched rows, then the
    // places inside it.
    late final List<CompactEntry> Function(String? place, {bool faded}) inside;

    /// A place's section, and nothing when it has no row at all — its
    /// sessions all ended and left, or it is a section of his he has not put
    /// anyone in yet — or when he hid it and nobody in it calls.
    ///
    /// A section whose rows are all put away is drawn, a heading over
    /// nothing: his word of 2026-10-13, «если есть неотслеживаемые раздел
    /// показывать, даже если нет активных или одна активная».
    ///
    /// Folded, the calls stay in sight under the heading, and the heading
    /// counts every other row inside it, nested sections included. Open, it
    /// counts the rows the control in the block's heading puts away.
    ///
    /// One he hid is in sight in two cases, and faded in both. While the
    /// control in the block's heading shows what is put away, it stands where
    /// it stood, with a button that brings it back. While the control puts
    /// them away, it comes back for a call and as a call's worth: its name
    /// and the rows that call — «при появлении призыва - раздел показывать».
    /// [faded] is a place it stands in being hidden, which fades it too.
    /// The section of the window's terminals, moved among the folders at
    /// the top as they are, folded and coloured as they are, with «+» for
    /// another terminal; it is never hidden, as it never calls.
    CompactSection terminalsSection(AgentPlace place) {
      final folded = widget.folded.contains(place.fold);
      final pointed = _headingFor == place.id;
      final onNew = widget.onNewTerminal;
      final mark = AgentMark(AgentSign.shellSolid, color: wordsOf(place.fold));
      carded(
        place,
        count: widget.terminals.length,
        mark: mark,
        terminals: true,
        buttons: () => [
          if (widget.onColour != null) colouring(place.id, place.fold),
        ],
      );
      return CompactSection(
        id: place.id,
        label: place.label,
        putAway: folded ? widget.terminals.length : 0,
        colour: wordsOf(place.fold),
        tint: tintOf(place.fold),
        mark: mark,
        folded: folded,
        onTap: acted(
          Act(OwnerAction.blockFold, what: ActOf.section, on: !folded),
          widget.onFold == null
              ? null
              : () => widget.onFold!(place.fold, folded: !folded),
        ),
        onHover: pointedAt(place.id),
        carry: carry(place),
        actions: [
          if (pointed && onNew != null)
            BlockAction.sign(
              key: const Key('section-new-terminal'),
              sign: const AgentMark(AgentSign.plus, size: 12),
              tooltip: withKeys(
                words.agentsNewTerminal,
                WindowValues.of(context).keys(WindowAction.newTerminal),
              ),
              act: const Act(OwnerAction.terminalNew, place: ActOf.section),
              onPressed: onNew,
            ),
        ],
        entries: folded
            ? const []
            : [
                // By folder, so a row whose shell went to another folder
                // moves to its place there: see [inFolderOrder].
                for (final terminal in inFolderOrder(widget.terminals))
                  _terminalRow(
                    words,
                    theme,
                    terminal,
                    tree: tree,
                    tint: tintOf(place.fold),
                  ),
              ],
      );
    }

    CompactSection? section(AgentPlace place, {bool faded = false}) {
      if (!standing(place)) return null;
      if (place.id == agentsTerminalsPlace) return terminalsSection(place);
      final rows = within(place);
      final isHidden = hidden(place.fold);
      // In sight for its calls and not by its own fold.
      final called = tucked && isHidden;
      final folded = widget.folded.contains(place.fold);
      final pointed = _headingFor == place.id;
      carded(
        place,
        count: rows.length,
        mark: kindOf(place),
        isHidden: isHidden,
        buttons: () => [
          if (widget.onColour != null) colouring(place.id, place.fold),
          ?pinning(place),
          if (widget.onFold != null) ?apartness(place),
          if (widget.onFold != null) ...backInside(place),
          if (widget.onFold != null)
            hiding(place.id, place.fold, isHidden: isHidden),
          if (widget.onRevealFolder != null && place.folder != '')
            revealing(place),
        ],
      );
      return CompactSection(
        id: place.id,
        label: place.label,
        // Folded, every row but the calls under the heading is out of sight,
        // and all of them are counted: his word of 2026-10-21, «закрытый
        // раздел пусть показывает кол-во скрытых сессий».
        putAway: folded && !called
            ? rows.where((row) => !calls(row)).length
            : apart(
                rows,
                (row) =>
                    !inSight(row) ||
                    _hiddenAbove(places, placeOf[row], place.id),
              ),
        colour: wordsOf(place.fold),
        tint: tintOf(place.fold),
        mark: kindOf(place),
        depth: place.depth,
        byOwner: paintOf(place.fold)?.byOwner ?? false,
        folded: folded,
        folds: !called,
        faded: faded || isHidden,
        onTap: acted(
          Act(OwnerAction.blockFold, what: ActOf.section, on: !folded),
          widget.onFold == null
              ? null
              : () => widget.onFold!(place.fold, folded: !folded),
        ),
        onHover: pointedAt(place.id),
        carry: called ? null : carry(place),
        actions: [
          if (pointed && widget.onNewTerminalIn != null && place.folder != '')
            newTerminalIn(place),
          if (pointed && starts != null) newSessionIn(place),
        ],
        entries: called || folded
            ? callsOf(place)
            : [
                if (projectRow(place, faded: faded || isHidden) case final row?)
                  row
                else if (rows.isEmpty &&
                    starts != null &&
                    _isPinned(place.folder))
                  newSessionRow(place, faded: faded || isHidden),
                ...inside(place.id, faded: faded || isHidden),
              ],
      );
    }

    inside = (place, {faded = false}) {
      final tint = switch (place) {
        final id? => switch (places.at(id)) {
          final at? => tintOf(at.fold),
          null => null,
        },
        null => null,
      };
      final ground = switch (place) {
        final id? => groundOf(id),
        null => null,
      };
      return [
        for (final row in own)
          if (placeOf[row] == place && inSight(row) && !hatched(row))
            drawn(row, faded: faded, tint: tint, ground: ground),
        for (final row in own)
          if (placeOf[row] == place && inSight(row) && hatched(row))
            drawn(row, faded: faded, tint: tint, ground: ground),
        for (final child in places.under(place)) ?section(child, faded: faded),
      ];
    };

    final byProgram = PanelFold.agentsByProgram;
    final programFolded = widget.folded.contains(byProgram.id);
    final programHidden = hidden(byProgram.id);
    // A program started them: a gear, by the owner's word of 2026-10-13,
    // «Служебные - 3, только полегче/потоньше».
    final programMark = AgentMark(AgentSign.gear, color: wordsOf(byProgram.id));
    _sectionCards['program'] = (
      card: (context) => SectionHoverCard(
        label: byProgram.label(words),
        mark: programMark,
        count: program.length,
        hidden: programHidden,
        picker: picker('program', byProgram.id),
        tint: tintOf(byProgram.id),
        ground: switch (tintOf(byProgram.id)) {
          final tint? => tintedGround(theme, tint, depth: 0),
          null => null,
        },
      ),
      buttons: () => [
        if (widget.onColour != null) colouring('program', byProgram.id),
        if (widget.onFold != null)
          hiding('program', byProgram.id, isHidden: programHidden),
      ],
    );
    final entries = [
      ...inside(null),
      // What a program started stays apart from his own work, at the bottom,
      // whatever folder it ran in: the owner asked for it apart, and none of it
      // is ever waiting for him — so one he hid has nothing to come back for.
      if (program.isNotEmpty && !(tucked && programHidden))
        CompactSection(
          id: 'program',
          label: byProgram.label(words),
          // Folded, nothing of it is in sight: see `section`.
          putAway: programFolded
              ? program.length
              : apart(program, (row) => !inSight(row)),
          colour: wordsOf(byProgram.id),
          tint: tintOf(byProgram.id),
          mark: programMark,
          folded: programFolded,
          faded: programHidden,
          onTap: acted(
            Act(
              OwnerAction.blockFold,
              what: ActOf.programs,
              on: !programFolded,
            ),
            widget.onFold == null
                ? null
                : () => widget.onFold!(byProgram.id, folded: !programFolded),
          ),
          onHover: pointedAt('program'),
          entries: programFolded
              ? const []
              : [
                  for (final row in program)
                    if (inSight(row))
                      drawn(
                        row,
                        faded: programHidden,
                        tint: tintOf(byProgram.id),
                      ),
                ],
        ),
    ];
    // A heading that left the block from under the pointer never said the
    // pointer left it, and would come back with its buttons showing.
    if (!pointable.contains(_headingFor)) _headingFor = null;
    // The set of colours is the card's, and goes with it.
    if (_pickerFor != widget.sectionCardFor) _pickerFor = null;
    // The card stands outside the block and reads what this build drew:
    // drawn again after it, whatever told the block to build.
    if (widget.sectionCardFor != null) widget.onCardChanged?.call();
    return entries;
  }

  /// What lets the owner carry the heading of [place] among the [siblings]
  /// that are drawn, and drop it before or after one of them: nothing for a
  /// section with no neighbour to pass.
  ///
  /// [all] is every place standing there, drawn or not, and the order sent
  /// keeps the ones not drawn where they were: a folder set apart, which
  /// [heads] the sections after it by their ids, goes on right before the
  /// first of them,
  /// the rest after the place that stood before it. Sent without them, his
  /// order put them last, and a folder set apart with nobody of its own came
  /// back after everything once a session of its own came (task 409).
  SectionCarry? _carry(
    AgentPlace place,
    List<AgentPlace> siblings, {
    required List<AgentPlace> all,
    required Set<String> Function(AgentPlace) heads,
  }) {
    if (siblings.length < 2 ||
        !siblings.any((sibling) => sibling.id == place.id)) {
      return null;
    }
    // The run with [moved] put before [place] or after it; none where it
    // would stand where it stood, next to itself on either side.
    List<String>? moving(String moved, {required bool before}) {
      final run = [...siblings];
      final from = run.indexWhere((sibling) => sibling.id == moved);
      if (from < 0) return null;
      final carried = run.removeAt(from);
      final at = run.indexWhere((sibling) => sibling.id == place.id);
      run.insert(before ? at : at + 1, carried);
      if (listEquals(
        [for (final sibling in run) sibling.fold],
        [for (final sibling in siblings) sibling.fold],
      )) {
        return null;
      }
      final drawn = {for (final sibling in siblings) sibling.id};
      for (var index = 0; index < all.length; index++) {
        final unseen = all[index];
        if (drawn.contains(unseen.id)) continue;
        final parts = heads(unseen);
        final first = run.indexWhere((sibling) => parts.contains(sibling.id));
        if (first >= 0) {
          run.insert(first, unseen);
          continue;
        }
        final prior = index == 0 ? null : all[index - 1].id;
        final after = prior == null
            ? -1
            : run.indexWhere((sibling) => sibling.id == prior);
        run.insert(after + 1, unseen);
      }
      return [for (final sibling in run) sibling.fold];
    }

    return SectionCarry(
      among: place.parent,
      fits: (moved, {required before}) => moving(moved, before: before) != null,
      onDrop: (moved, {required before}) {
        if (moving(moved, before: before) case final names?) {
          act(
            const Act(
              OwnerAction.sectionChange,
              by: ActBy.drag,
              what: ActOf.move,
            ),
          );
          _order(place.parent, names);
        }
      },
    );
  }

  CompactRow _row(
    BuildContext context,
    AppLocalizations words,
    ThemeData theme,
    AgentSession session,
    Key key, {
    required int started,
    bool faded = false,
    Color? tint,
    Color? ground,
  }) {
    final isMuted = widget.muted.contains(session.id);
    // A job left behind asks for him too, but only once the helper says it has
    // held long enough: while the episode is young it carries no attention at
    // all, and the mark below stays quiet.
    //
    // And only his own work asks at all. A session a program started stops
    // between its turns like any other — the file Claude Code keeps says `idle`
    // the moment one ends, and `idle` is read as «the next move is his» — but
    // at that row the next move is the program's, and a mark in the colour of a
    // call is a light he can do nothing about. The order and the banner have
    // always known whose session it is: such a row is in the last band and no
    // banner goes out for it. The mark did not, and the observer sessions of
    // claude-mem hung in the panel calling him for nothing (2026-09-12).
    final unseen = isCalling(session, muted: widget.muted);
    // Its own terminal, never the one it was started from: a session started
    // by another runs in that other one's tab, but the session he is driving
    // there is the one that owns the tab. The same rule already decides
    // whether an episode is born seen.
    //
    // Not by the owner's terminal when it is one of the window's own: the
    // centre says which of those is in front at once, and the owner's
    // terminal comes back from the helper a snapshot later. Until then the
    // row he left stood lit beside the one he went to, the owner's word of
    // 2026-10-24: «при выделении новой сесии выделение прошлой сессии
    // сохраняется на какое-то время. видно два выделенных ряда».
    final owners = widget.ownerTerminal;
    final here =
        (owners != null &&
            session.tty == owners &&
            !(widget.consoleTerminals?.contains(owners) ?? false) &&
            !(widget.windowTerminals?.contains(owners) ?? false)) ||
        showsInCentre(
          session,
          job: widget.consoleJob,
          row: widget.consoleRow,
          tty: widget.consoleTty,
        );
    // The right edge leans to its section's colour: see [quietIn]. His own
    // row's too, in a frame on the panel's ground since the owner's word of
    // 2026-11-09, «убери синий фон».
    final quiet = quietIn(theme, theme.textTheme.bodySmall, tint);
    // The mark of a row that asks nothing — one he stopped watching, one that
    // ended — in the colour of the quietest word on it, which leans to its
    // section's: his word of 2026-10-21, «можем такой же цвет сделать у всех
    // неактивных значков».
    final still = quietIn(
      theme,
      theme.textTheme.bodySmall,
      tint,
      further: true,
    )?.color;
    final dimmed =
        !(session.state.isAlive || session.state == AgentSessionState.viewer) ||
        isMuted;
    return CompactRow(
      key: key,
      label: panelLabel(session),
      tint: tint,
      // The plugin that started the session, before its word and in the
      // yellow a process row names its session in, `claude-mem: observer-…`:
      // the owner took a plugin's sessions for Claude's own, by his word of
      // 2026-10-19 — «чтобы сразу было понятно, что это запускает сторонний
      // плагин».
      lead: session.parentPlugin,
      // The name Claude Code lost, in yellow: the card says why.
      flagged: session.forgottenName != null,
      // Which of his logins the session signs in with, by his word of
      // 2026-09-26: he moves a project between them when a limit runs out, and
      // `/status` inside the session names whichever wrote last.
      tag: session.accountSlot,
      // The program it runs in, right before the name, on every row of a
      // session that has a sign: see [VendorMark]. While the row is bright, Claude's spark in its own colour and
      // OpenAI's knot halfway from the name's colour to the tag's, as codex
      // draws it white itself — the owner's word of 2026-10-24, «значок
      // кодекса в оригинале белый. давай попробуем его сделать цветом
      // громкого текста», and seeing it so, «теперь видно, что надо
      // тусклее»; his own row alike, in a frame on the panel's ground since
      // his word of 2026-11-09, «убери синий фон». Once the row is quiet,
      // both are like the tag. Agy has no sign, and its name stands where
      // the sign would.
      nameMark: VendorMark.draws(session.vendor)
          ? VendorMark(
              session.vendor,
              color: switch ((session.vendor, dimmed)) {
                (AgentVendor.claude, false) => claudeColour,
                (_, false) => Color.lerp(
                  loudIn(theme, theme.textTheme.bodySmall, tint)!.color,
                  quietIn(theme, theme.textTheme.bodySmall, tint)!.color,
                  0.5,
                )!,
                (_, true) => quietIn(
                  theme,
                  theme.textTheme.bodySmall,
                  tint,
                  further: true,
                )!.color!,
              },
            )
          : null,
      foreign: isHatched(session, widget.consoleTerminals),
      // While he has not seen it — the row a banner was sent about — the mark
      // says that the agent waits, in a colour of its own. One sign for both
      // waits, by the owner's word: a raised hand used to stand for a
      // permission and a bubble for a question, but which of the two a session
      // reports is not something it decides — it is whichever hook its harness
      // happened to send, and one that sends `stop` after a permission prompt
      // reports a question. Two signs for a difference the panel cannot see
      // reliably asked the owner to read something into their absence. What it
      // waits for is still said in words, under the pointer. Once seen it is a
      // pause again, the owner's choice: only that it waits still matters.
      // Work going on out of sight, which is what the row is actually about:
      // a clock, by the owner's word (2026-09-14), and before it an hourglass
      // of his choosing (2026-09-08). It used to be a question mark, meaning
      // that the panel could not tell a build that would come back from a
      // process nobody would ever collect — but a sign that says «I do not
      // know» asks the reader a question instead of telling him what happened,
      // and what it does not know is still said in words under the pointer.
      // What the row is about is time passing on somebody else's work, and a
      // clock face says that as plainly as the glass did while laying down
      // less ink: the glass was the heaviest mark left in this column.
      //
      // It stands for as long as the job does — quiet while the job is young,
      // in the colour of a call once it has held past the helper's patience.
      // One sign in two colours rather than two signs: the difference is
      // loudness, not another fact.
      // A session he stopped watching wears what he pressed rather than what
      // it is doing, by his word of 2026-10-12: it no longer stands under a
      // heading of its own but last in its section, among rows that call him,
      // and the sign is what tells it from them at a glance. The sign of the
      // button he pressed, so the row says back what he did. What it is doing
      // is still said in words under the pointer.
      //
      // The robot at work, crossed out — the cup at work before it, by his
      // word of 2026-10-13, and a bell with a line through it before that. The line a step louder than the cup, at the
      // loudness of the row's name, by his word of 2026-10-14: «сделай
      // неотслеживаемой черту ярче».
      mark: sessionMark(
        session,
        theme,
        isMuted: isMuted,
        unseen: unseen,
        still: still,
        mutedAccent: quietIn(theme, theme.textTheme.bodySmall, tint)?.color,
      ),
      // Level with the letters and the spark beside them: in the middle of
      // the row, the robot stood above both, its antenna giving it height the
      // letters do not have — the owner's word of 2026-11-09, «сейчас они
      // как будто выше, чем надо. хоть в выделенном ряду, хоть в обычном».
      markBesideWords: true,
      // Quiet, not gone: an idle or finished session stays on the list because
      // its name is what the owner reads the panel for, and it stops competing
      // for his eye by going grey rather than by leaving. A session he stopped
      // watching goes the same grey for the same reason. A tab that
      // shows conversations is as bright as they are, by the owner's word of
      // 2026-10-19, «сделай ряд ярким, а не фоновым».
      dimmed: dimmed,
      // A row of a section he hid, in sight all the same — and at full
      // strength under the pointer, where he reads it, and while its card is
      // open, where he reaches its buttons.
      faded: faded && _pointedAt != session.id && widget.cardFor != session.id,
      // The row the card beside the side is about looks hovered, wherever
      // the pointer is: on the row, on its way, or on the card.
      lit: widget.cardFor == session.id,
      here: here,
      // The right edge says how hard the session is working — as a share of
      // one core, the way the processes block says it — on every row that
      // has it, the waiting, the sleeping, the finished and the unwatched
      // included. No time: «убери в Агентах время в рядах сессий. пусть там
      // будет только процент загрузки, если он есть» (the owner,
      // 2026-11-09). How long a row has been what it is stood here from
      // 2026-10-24; the card says it now, with since when. How many
      // processes it holds stood after the share until 2026-12-13 (task
      // 281); the card counts them too. The state itself is under the
      // pointer, in his language.
      //
      // A tab that shows conversations has nothing to stop, to stop watching
      // or to move: its row is its tab and nothing else. It says the one word
      // `viewerWord` gives it.
      //
      // How many sessions came out of it stands before all of that.
      trailing: _withStarted(
        session,
        started,
        quiet,
        session.viewer != null
            ? switch (viewerWord(words, session.viewer!)) {
                final word? => Text(
                  word,
                  style: quiet,
                  overflow: TextOverflow.ellipsis,
                ),
                null => null,
              }
            // Claude Code's own list, before the helper has said anything: the
            // word it gives the turn, under the pointer too. No number is known,
            // and nothing the helper keeps can be done to the row.
            : widget.fallback
            ? switch (fallbackWord(words, session.stateName)) {
                final word? => Text(
                  word,
                  style: quiet,
                  overflow: TextOverflow.ellipsis,
                ),
                null => null,
              }
            // A launch the helper does not know yet: every button on the row
            // would ask the helper about a session it has never seen. It says
            // what it is doing, under the pointer too.
            : session.state == AgentSessionState.launching
            ? Text(
                words.agentStateLaunching,
                style: quiet,
                overflow: TextOverflow.ellipsis,
              )
            // How many decisions of the owner's it waits for (task 643),
            // before what stands there without them.
            : _withDecisions(
                session,
                theme,
                muted: isMuted ? still : null,
                // One whose work is over, which the owner may end (tasks 530
                // and 583).
                widget.hasFinished(session)
                    ? Text(
                        words.sessionFinished,
                        key: Key('row-finished-${session.id}'),
                        style: quiet,
                        overflow: TextOverflow.ellipsis,
                      )
                    // A conversation with no process has no number to show and says
                    // nothing: «слово "выгружена" не надо. об этом будет говорить
                    // отсутствие какого-либо текста» (the owner, 2026-11-09). How long
                    // ago it was unloaded stood here from 2026-10-24, and the word
                    // before that; the card says both.
                    : session.unloaded != null
                    ? null
                    : _load(session, quiet),
              ),
      ),
      // The buttons are the card's, beside the side, and the row says under
      // the pointer what it says without it. The pointer walks to the card
      // along a path that keeps it open, so the way to a button does not
      // change the card under the hand.
      onHover: (inside, bounds) {
        widget.onHover?.call(
          inside ? session : null,
          bounds,
          inside ? _handedOver(session) : null,
          inside ? tint : null,
          inside ? ground : null,
        );
        if (!mounted) return;
        setState(() {
          if (inside) {
            _pointedAt = session.id;
          } else if (_pointedAt == session.id) {
            _pointedAt = null;
          }
        });
      },
      onTap: acted(
        Act(OwnerAction.sessionOpen, session: session),
        widget.onActivate == null
            ? null
            : () {
                if (here &&
                    widget.cardFor != session.id &&
                    (widget.onShowCard?.call(session) ?? false)) {
                  return;
                }
                widget.onActivate!(session);
              },
      ),
    );
  }
}

/// Whether [session] is what the centre shows: the console of [job], the
/// launch or codex thread of the row [row], or the terminal on [tty] with no
/// other job in it. See [AgentsBlock.consoleJob].
bool showsInCentre(
  AgentSession session, {
  String? job,
  String? row,
  String? tty,
}) =>
    (job != null && session.jobId == job) ||
    (row != null && session.id == row) ||
    (tty != null &&
        session.tty == tty &&
        (session.jobId == null || session.jobId == job));

/// Whether the unload and the bin of [session] are refused now, task 395: it
/// waits for the centre ([endsFromCentreOnly]) and [centre] shows another.
/// The card dims them by it and the press asks it again, at the moment of
/// the press.
bool endsOnlyInCentre(
  AgentSession session, {
  required ({String? job, String? tty, String? row}) centre,
  Set<String>? consoleTerminals,
  Set<String>? windowTerminals,
}) =>
    endsFromCentreOnly(
      session,
      consoleTerminals: consoleTerminals,
      windowTerminals: windowTerminals,
    ) &&
    !showsInCentre(session, job: centre.job, row: centre.row, tty: centre.tty);

/// The mark of [session]'s row: what it is doing, as the mark column of the
/// agents block draws it, and the tracker's rows on a task taken to it. Null for
/// a state word this build cannot name. [still] is the colour of the
/// quietest word on the row, and [mutedAccent] the line of one he stopped
/// watching, both leaning to the row's section.
AgentMark? sessionMark(
  AgentSession session,
  ThemeData theme, {
  required bool isMuted,
  required bool unseen,
  Color? still,
  Color? mutedAccent,
}) {
  final holdsJob = session.state == AgentSessionState.backgroundJob;
  return isMuted
      ? AgentMark(
          AgentSign.unwatched,
          key: Key('muted-${session.id}'),
          color: still,
          accent: mutedAccent,
        )
      // The robot at work in the waiting sign's window, its lamp lit and
      // blinking, by the owner's word of 2026-10-18: «фоновая задача -
      // жёлтый огонёк и анимация моргания». The cup at work stood there
      // from his word of 2026-10-14, and a cezve on a burner before it,
      // which from across the room was an axe over blood, in his words.
      // A job calling him wears the calling robot, rings and all, in that
      // window — the calling cup did, by his word of 2026-10-14:
      // «призывающая фоновая задача - внутри пусть будет чашка с волнами».
      : holdsJob
      ? AgentMark(
          unseen && !isMuted ? AgentSign.windowedRinging : AgentSign.windowed,
          key: Key('background-${session.id}'),
          // Grey once he has seen it, by his word (2026-09-08): a job he
          // knows about is a row that is working, and a mark in the colour
          // of a call on a row that is merely busy is a light he learns to
          // ignore. It stays visible — the fact that a job holds the
          // session is still worth reading — but at the weight of the small
          // print rather than at the weight of an ask.
          //
          // On a row he stopped watching, a step quieter still, by his word
          // (2026-09-09): that row draws its own name at the quiet step, so
          // a mark at the same step arrives as part of the name rather than
          // as a mark. The colour on a row he is still watching is the one
          // he asked to leave alone.
          color: isMuted
              ? still
              : unseen
              ? markCalling(theme.brightness)
              : markMoving(theme.brightness),
          // Its lamp is the working robot's, and the rings of a call the
          // calling robot's.
          accent: isMuted
              ? null
              : unseen
              ? markRings(theme.brightness)
              : markLamp(theme.brightness),
          // A calling one keeps the lamp as well, by his word of
          // 2026-10-18: «сделай жёлтый фонарик у призывающего».
          lamp: isMuted ? null : markLamp(theme.brightness),
          // The steam of the windowed cup, under the cups; the robot
          // does not read it.
          steam: isMuted ? null : markSteam(theme.brightness),
        )
      // A turn ended on the review the app runs (task 390): what the
      // session waits for is the review, its state is said in the colour
      // of work, and so its row wears the robot at work — whatever the
      // agent's last word, which no branch below reads as work. The column
      // went empty at such a row, the owner's word of 2026-12-18:
      // «почему-то стали пропадать значки у некоторых сессий».
      // One that said it waits for something of its own wears it too. Either
      // calls once the limit it set has passed (task 529). So does one that
      // goes on by itself after an error (task 642).
      : session.goesOnUnasked && !unseen
      ? _workingMark(session, theme, isMuted: isMuted, still: still)
      // A wait after a turn an API error ended: the calling and the waiting
      // robot in red, their eyes crossed out — the owner's word of
      // 2026-12-06 on task 130, «для ряда нарисуй свой знак», and his pick
      // off the sheet, «не увидено - как сейчас, только красный, глаза как
      // у Е / увидено - Е». A turn Claude Code cut itself too, and not one
      // another session stopped on purpose (task 189).
      : turnEndIsAFailure(session.turnFailure) && session.isWaitingForOwner
      ? AgentMark(
          unseen ? AgentSign.failedRinging : AgentSign.failed,
          key: Key('failed-${session.id}'),
          color: unseen
              ? markFailed(theme.colorScheme)
              : markFailedSeen(theme.colorScheme),
          accent: unseen
              ? markFailedRings(theme.colorScheme)
              : markDrop(theme.brightness),
          lamp: unseen ? markLamp(theme.brightness) : null,
        )
      : unseen
      ? AgentMark(
          // The robot ringing, the rings flashing twice and resting, by
          // the owner's pick of 2026-10-18 — the cup ringing before it,
          // by his word of 2026-10-14, a bell on a counter before that,
          // and a bubble drawn as a line before that. The call is carried
          // by the colour, which no other mark in the column wears.
          AgentSign.ringing,
          key: Key('unseen-${session.id}'),
          color: markCalling(theme.brightness),
          accent: markRings(theme.brightness),
          // The lamp of the robot at work, by his word of 2026-10-18:
          // «сделай жёлтый фонарик у призывающего».
          lamp: markLamp(theme.brightness),
        )
      // The robot with its antenna bent, swinging it across now and then,
      // its knob in the drop's colour: the owner's pick of 2026-10-18,
      // «ждёт - сделай анимацию: антена справа налево, через время
      // обратно. без наклона». The cup upside down with its drop before
      // it, by his word of 2026-10-14, and the cup solid before that.
      : session.isWaitingForOwner
      ? AgentMark(
          AgentSign.waiting,
          key: Key('waiting-${session.id}'),
          // Quieter than its name, on a row he stopped watching: a bright
          // mark on a grey row asked for attention the row was meant to
          // stop asking for, and a mark in the name's own colour stopped
          // being a mark at all. By his word, 2026-09-08 and 2026-09-09.
          color: isMuted ? still : markWaitingSeen(theme.brightness),
          // The knob in a colour of its own; on a quiet row the robot's.
          accent: isMuted ? null : markDrop(theme.brightness),
        )
      // A session the helper saw no work in for long enough to call it
      // idle: the waiting robot, as a waiting row, by the owner's word of
      // 2026-10-24, «спящий агент тоже самое, что ждущий». It wore the
      // waiting robot with its eyes shut in a duller colour from
      // 2026-10-14, «у спящей тоже самое, что у ждущей, только более
      // тусклое», and that sign went to the unloaded row below.
      : session.state == AgentSessionState.idleInferred
      ? AgentMark(
          AgentSign.waiting,
          key: Key('idle-${session.id}'),
          // Grey on a row he stopped watching, by the rule of the waiting
          // row above.
          color: isMuted ? still : markWaitingSeen(theme.brightness),
          accent: isMuted ? null : markDrop(theme.brightness),
        )
      // The end of the road, beside the sleep above it: both mean nothing
      // will move here again by itself, and the row is grey all through for
      // either. The stop says which — asleep and gone are one colour and
      // two different things to do about them.
      //
      // The robot with its eyes shut and its antenna broken off to a stub,
      // off the owner's sheet of 2026-10-18; the cup upside down before
      // it, by his word of 2026-10-13, and a stop in a circle before that.
      : session.state == AgentSessionState.ended
      ? AgentMark(
          AgentSign.ended,
          key: Key('ended-${session.id}'),
          // One colour for the muted row and the plain one, by the rule of
          // the sleeping row above: a session that has ended is not alive,
          // so its name is drawn at the quiet step either way.
          color: still,
        )
      // A conversation Claude Code keeps with no process: the sleeping
      // robot, in the dull colour of sleep, on a quiet row, by the
      // owner's word of 2026-10-24, «выгруженную сессию сделай как сейчас
      // спящий - и значок, и цвет текста». A solid ghost of the robot
      // stood here from 2026-10-17, «его можно использовать для
      // выгруженных», on a bright row; the ended row's cup before it. One
      // the owner stopped from the panel is no longer watched and wears
      // the crossed robot above. See
      // `docs/records/2026-10-15-every-claude-background-session-in-the-panel-design.md`.
      : session.state == AgentSessionState.unloaded
      ? AgentMark(
          AgentSign.asleep,
          key: Key('unloaded-${session.id}'),
          color: markSleeping(theme.brightness),
          accent: markDropAsleep(theme.brightness),
        )
      // A tab that shows conversations and holds none — `claude agents`,
      // `claude attach` — in its list or in a conversation nobody can
      // name: a window with a list in it, by the owner's pick of
      // 2026-10-15 off the forty-fourth sheet. In the blue his own
      // sections are named in, by his word of 2026-10-19, «значок у claude
      // agents сделай синим»; it stood in the quiet of the cup above, then
      // in the colour of a name.
      : session.state == AgentSessionState.viewer
      ? AgentMark(
          AgentSign.viewer,
          key: Key('viewer-${session.id}'),
          color: headingByTheOwner(theme.brightness),
        )
      // The helper's patience with a session that reported nothing has run
      // out and it says so. Rare — no vendor sends the event today — but a
      // word the panel can name, and a word it can name wears a sign.
      //
      // The robot with its antenna hooked into a question, its picture
      // breaking up now and then as a set losing its signal: the owner's
      // «завис - анимация: периодически рябь как на старых телевизорах».
      // A question before it, by his word of 2026-10-13, and a circled
      // exclamation before that.
      : session.state == AgentSessionState.possiblyStuck
      ? AgentMark(
          AgentSign.stuck,
          key: Key('stuck-${session.id}'),
          // At the weight of the small print, not of a call: the panel is
          // reporting a suspicion, and nothing is being asked of him. The
          // muted row takes the further step, by the clock's rule.
          color: isMuted ? still : markMoving(theme.brightness),
          steam: isMuted ? null : markSteam(theme.brightness),
        )
      // Work going on, which until now was the one thing the column said by
      // saying nothing. By the owner's word (2026-09-14) it says it out
      // loud: an empty mark column is worth more as «the panel cannot name
      // this state» than as «the ordinary case».
      //
      // One sign for three states — the agent's own word that it is
      // working, its word that it has subagents out, and the helper's guess
      // from the load when the agent said nothing at all. What he does at
      // such a row is the same for all three, and which of them it is is
      // still said in words under the pointer.
      //
      // The robot of the Sleep block's «Не спать, пока агенты работают»,
      // blinking both eyes now and then, a yellow lamp on its antenna: the
      // owner's pick of 2026-10-18, «работает - вариант с обоими
      // моргающими глазами. только добавь жёлтый фонарик на антене». The
      // cup of the app's own icon before it, by his word of 2026-10-13,
      // and a runner before that.
      //
      // A launch the helper has not shown yet wears it too, keyed apart:
      // `claude --bg` is at work starting it. See
      // `docs/records/2026-10-18-launching-row-design.md`.
      : session.state == AgentSessionState.launching
      ? AgentMark(
          AgentSign.cup,
          key: Key('launching-${session.id}'),
          color: markMoving(theme.brightness),
          accent: markSteam(theme.brightness),
          steam: markSteam(theme.brightness),
        )
      : session.state == AgentSessionState.working ||
            session.state == AgentSessionState.runningSubagents ||
            session.state == AgentSessionState.activeInferred
      ? _workingMark(session, theme, isMuted: isMuted, still: still)
      // Nothing at all, and now that is a claim of its own: a state word
      // from a helper newer than this build. The helper is registered out
      // of the bundle and outlives the app that put it there, so a word
      // this side cannot name is a thing that happens on this machine — and
      // it is the only thing an empty mark column means.
      : null;
}

/// The robot at work on [session]'s row: see [sessionMark].
AgentMark _workingMark(
  AgentSession session,
  ThemeData theme, {
  required bool isMuted,
  Color? still,
}) => AgentMark(
  AgentSign.cup,
  key: Key('working-${session.id}'),
  // At the weight of the small print. This is the sign most rows wear, and
  // a column of bright marks is a column of none: the ones that call keep
  // their own colour and stand out of it.
  color: isMuted ? still : markMoving(theme.brightness),
  // The lamp is yellow; on a quiet row the robot is one colour all through.
  accent: isMuted ? null : markLamp(theme.brightness),
  // Grey over the cup, as the owner asked; the robot ignores it.
  steam: isMuted ? null : markSteam(theme.brightness),
);

/// A row of the block with everything about where it stands, worked out once.
class _Placed {
  const _Placed({
    required this.session,
    required this.key,
    required this.started,
    required this.family,
    required this.group,
  });

  final AgentSession session;
  final Key key;

  /// How many sessions came out of this one, and out of those in turn.
  final int started;

  /// The session the row's family came out of: its folder is the family's.
  final AgentSession family;

  /// [panelGroup] of the family.
  final int group;

  /// Whether a program started the family: it stands in the service section.
  bool get byProgram => group >= 2;

  /// Whether he stopped watching the family: the control in the heading
  /// counts it and hides it.
  bool get muted => group == 1 || group == 3;
}

/// The control at the right of the block's heading that turns it between its
/// two views, and beside it how many sessions the second keeps out of sight:
/// the ones he stopped watching and the ones in the sections he hid, under
/// the robot crossed out.
///
/// His word of 2026-10-12: «где-то заголовке блока добавить кнопку», and «убираем
/// только не отслеживаемые». In the heading rather than on a section of their
/// own, because they no longer have one — each stands by its name in its own
/// folder.
///
/// His choice of 2026-10-13, when he asked for whole sections to be hidden:
/// one control for both, rather than a second one beside it. A section he hid
/// is out of sight for the reason a session he stopped watching is, and one
/// press brings back both — the sections faded, each with a button that makes
/// the return last.
///
/// From 2026-10-14 a third press put away the sessions at work as well, and a
/// cup counted them; on 2026-11-09 he took that view away: «убери третий вид».
/// The button is the robot crossed out to put them away and the robot to
/// bring them back, both grey and still, by his word of the same night:
/// «кнопку поменяй - робот/зачеркнутый робот - только оба серые и без
/// анимации». It was the graphs' and the processes' a size smaller and a size
/// larger before. Beside it, while they are away, the number of the sessions
/// he stopped watching — and no 0, by his word of 2026-10-14.
class _ViewControl extends StatelessWidget {
  const _ViewControl({
    required this.view,
    required this.notWatched,
    required this.onPressed,
  });

  final AgentsView view;

  /// How many sessions the second view puts away.
  final int notWatched;

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final words = AppLocalizations.of(context)!;
    final style = quieted(theme, theme.textTheme.labelSmall);
    final grey = theme.colorScheme.onSurfaceVariant;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (view == AgentsView.watched && notWatched > 0)
          Padding(
            key: const Key('agents-away-not-watched'),
            padding: const EdgeInsets.only(right: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                // The sign the rows it counts wear.
                AgentMark(AgentSign.unwatched, size: 12, color: style?.color),
                const SizedBox(width: 2),
                Text('$notWatched', style: style),
              ],
            ),
          ),
        BlockAction.sign(
          key: const Key('agents-view'),
          // Grey to the line through it, and still: no lamp lit, no blink.
          sign: SignMotion.still(
            child: AgentMark(
              view == AgentsView.watched ? AgentSign.cup : AgentSign.unwatched,
              size: 12,
              color: grey,
              accent: grey,
              lamp: grey,
            ),
          ),
          tooltip: switch (view) {
            AgentsView.all => words.compactHideNotWatched,
            AgentsView.watched => words.compactShowAll,
          },
          act: null,
          onPressed: onPressed,
        ),
      ],
    );
  }
}

/// What the owner can do to a session, in its card: each button its sign and
/// its word, in the order they stood on the row — the one that adds a row
/// first, the red ones last.
List<Widget> _sessionButtons(
  BuildContext context, {
  required AgentSession session,
  required bool isMuted,
  required bool unseen,
  void Function(String sessionId)? onAcknowledge,
  void Function(String sessionId, {required bool muted})? onSetTracking,
  void Function(AgentSession session)? onMakeOwn,

  /// Why «Make it Saqlume's» is dead on this row, when it is: its tooltip.
  OwnRefusal? ownRefusal,
  void Function(AgentSession session)? onStop,
  void Function(AgentSession session)? onUnload,
  void Function(AgentSession session)? onRemove,

  /// Whether [onUnload]'s and [onRemove]'s buttons are dead, with what to do
  /// instead: the session waits for the centre, which shows another
  /// ([endsOnlyInCentre]).
  bool endsRefused = false,

  /// The menu of sections, opened under the button at this place on screen.
  void Function(Rect from)? onMove,

  /// The menu of logins the conversation can be moved to, opened under the
  /// button at this place on screen.
  void Function(Rect from)? onWakeUnder,

  /// Whether [onWakeUnder]'s button takes a press now ([switchesLoginNow]):
  /// dead while the conversation is at work.
  bool wakesUnderNow = true,

  /// A new session like this one, in its folder.
  VoidCallback? onNewSession,

  /// Its project's folder kept as a section, with it inside (task 41, Г1).
  VoidCallback? onMakeSection,

  /// Its folder in the Finder.
  VoidCallback? onReveal,

  /// Its folder in a code editor, named [editorName] when it is known.
  VoidCallback? onOpenInEditor,
  String? editorName,

  /// Whether the shortcuts of the folder, ⌥⌘R and ⌘O by default, open this
  /// session's, and the tooltips of [onReveal]'s and [onOpenInEditor]'s
  /// buttons name them: they open the folder of what the centre shows (task
  /// 595).
  bool keysOpenFolder = false,
}) {
  final theme = Theme.of(context);
  final words = AppLocalizations.of(context)!;
  final values = WindowValues.of(context);
  return [
    // First: the one action that adds a row rather than changes this one.
    if (onNewSession != null)
      RowAction.sign(
        key: Key('row-new-session-${session.id}'),
        sign: AgentMark(
          AgentSign.plus,
          color: theme.colorScheme.onSurfaceVariant,
        ),
        tooltip: words.agentsNewSessionLike,
        act: Act(OwnerAction.sessionNew, session: session),
        onPressed: onNewSession,
      ),
    // Next to it: a section rather than a row, made of its project.
    if (onMakeSection != null)
      RowAction.sign(
        key: Key('row-make-section-${session.id}'),
        sign: AgentMark(
          AgentSign.pin,
          color: theme.colorScheme.onSurfaceVariant,
        ),
        tooltip: words.agentsMakeSection,
        act: Act(OwnerAction.sectionChange, what: ActOf.make, session: session),
        onPressed: onMakeSection,
      ),
    // A person: the login picked in the menu it opens is the
    // conversation's — at once for one with its process, and at its next
    // wake for an unloaded one.
    if (onWakeUnder != null)
      Builder(
        builder: (context) => RowAction.sign(
          key: Key('row-wake-under-${session.id}'),
          sign: AgentMark(
            AgentSign.login,
            color: theme.colorScheme.onSurfaceVariant,
          ),
          tooltip: session.unloaded != null
              ? words.rowActionChangeLogin
              : wakesUnderNow
              ? words.rowActionRestartUnder
              : words.rowActionRestartUnderBusy,
          act: Act(OwnerAction.sessionLogin, session: session),
          onPressed: wakesUnderNow
              ? () {
                  final box = context.findRenderObject();
                  if (box is! RenderBox || !box.hasSize) return;
                  onWakeUnder(box.localToGlobal(Offset.zero) & box.size);
                }
              : null,
        ),
      ),
    if (onMove != null)
      Builder(
        builder: (context) => RowAction.sign(
          key: Key('row-move-${session.id}'),
          sign: AgentMark(
            AgentSign.tag,
            color: theme.colorScheme.onSurfaceVariant,
          ),
          tooltip: words.rowActionTag,
          act: Act(OwnerAction.sessionSection, session: session),
          onPressed: () {
            final box = context.findRenderObject();
            if (box is! RenderBox || !box.hasSize) return;
            onMove(box.localToGlobal(Offset.zero) & box.size);
          },
        ),
      ),
    if (onReveal != null)
      RowAction.sign(
        key: Key('row-reveal-${session.id}'),
        sign: AgentMark(
          finderSign(theme.brightness),
          color: theme.colorScheme.onSurfaceVariant,
        ),
        tooltip: revealFolderLabel(
          words,
          keys: keysOpenFolder ? values.keys(WindowAction.revealFolder) : null,
        ),
        act: Act(OwnerAction.folderReveal, session: session),
        onPressed: onReveal,
      ),
    if (onOpenInEditor != null)
      RowAction.sign(
        key: Key('row-editor-${session.id}'),
        sign: AgentMark(
          codeSign(theme.brightness),
          color: theme.colorScheme.onSurfaceVariant,
        ),
        tooltip: openInEditorLabel(
          words,
          editorName,
          keys: keysOpenFolder ? values.keys(WindowAction.openInEditor) : null,
        ),
        act: Act(OwnerAction.folderEdit, session: session),
        onPressed: onOpenInEditor,
      ),
    if (unseen && onAcknowledge != null)
      RowAction.sign(
        key: Key('row-seen-${session.id}'),
        sign: AgentMark(
          AgentSign.tick,
          color: theme.colorScheme.onSurfaceVariant,
        ),
        tooltip: words.rowActionSeen,
        act: Act(OwnerAction.sessionSeen, session: session),
        onPressed: () => onAcknowledge(session.id),
      ),
    // The sign the row will wear once it is pressed: the crossed cup it
    // stands under while he does not watch it, and the cup to give it back.
    if (onSetTracking != null)
      RowAction.sign(
        key: Key('row-tracking-${session.id}'),
        sign: AgentMark(
          isMuted ? AgentSign.cup : AgentSign.unwatched,
          color: theme.colorScheme.onSurfaceVariant,
        ),
        tooltip: isMuted ? words.compactWatch : words.compactStopWatching,
        act: Act(OwnerAction.sessionWatch, session: session, on: isMuted),
        onPressed: () => onSetTracking(session.id, muted: !isMuted),
      ),
    // The plug of a phone on its cable: the session plugged into Saqlume.
    if (onMakeOwn != null)
      RowAction.sign(
        key: Key('row-own-${session.id}'),
        sign: AgentMark(
          AgentSign.plug,
          color: theme.colorScheme.onSurfaceVariant,
        ),
        // Dead, with what to do instead, where the session cannot move
        // into the app's console: the owner's word of 2026-10-20,
        // «кнопку делать не активной с тултипом, что нужно сделать,
        // чтобы сделать своей».
        tooltip: switch (ownRefusal) {
          null => words.rowActionMakeOwn,
          OwnRefusal.inAnotherTerminal => words.rowActionOwnInAnotherTerminal,
          OwnRefusal.notInBackground => words.rowActionOwnNotInBackground,
          OwnRefusal.codexElsewhere => words.rowActionOwnCodexElsewhere,
          OwnRefusal.notClaude => words.rowActionOwnNotClaude,
        },
        act: Act(OwnerAction.sessionOwn, session: session),
        onPressed: ownRefusal == null ? () => onMakeOwn(session) : null,
      ),
    // The power sign in the hand of the cup, in red, as Material's was.
    if (onStop != null)
      RowAction.sign(
        key: Key('row-stop-${session.id}'),
        sign: AgentMark(AgentSign.power, color: theme.colorScheme.error),
        tooltip: words.rowActionStopSession,
        act: Act(OwnerAction.sessionStop, session: session),
        onPressed: () => onStop(session),
      ),
    // The stop of a player, in the red of the power sign: it takes the
    // process away mid-turn. By the owner's words of 2026-10-19, «если
    // да, то надо его красным» and «давай не призрака, значок stop.
    // сделаем не по состоянию, а по действию» — a sign of what the
    // press does, not of the row it leaves.
    if (onUnload != null)
      RowAction.sign(
        key: Key('row-unload-${session.id}'),
        sign: AgentMark(AgentSign.stop, color: theme.colorScheme.error),
        tooltip: endsRefused
            ? words.rowActionUnloadNotInCentre
            : words.rowActionUnload,
        act: Act(OwnerAction.sessionUnload, session: session),
        onPressed: endsRefused ? null : () => onUnload(session),
      ),
    // The bin the owner chose for deleting a section, in the stop's red:
    // what it does is not undone either.
    if (onRemove != null)
      RowAction.sign(
        key: Key('row-remove-${session.id}'),
        sign: AgentMark(AgentSign.bin, color: theme.colorScheme.error),
        tooltip: endsRefused
            ? words.rowActionRemoveNotInCentre
            : words.rowActionRemove,
        act: Act(OwnerAction.sessionRemove, session: session),
        onPressed: endsRefused ? null : () => onRemove(session),
      ),
  ];
}

/// The menu the move button opens: the sections of the session's folder, the
/// one it is in marked, then «no section» and «new section».
///
/// Every section of the folder, the empty ones too: a section with nobody in
/// it is not drawn in the list, and this is where it is still there to pick.
class _SectionMenu extends StatelessWidget {
  const _SectionMenu({
    required this.sections,
    required this.current,
    required this.onPick,
    this.onNew,
  });

  final List<AgentSectionChoice> sections;

  /// The section the session stands in, and nothing for none.
  final String? current;
  final void Function(String? sectionId) onPick;
  final VoidCallback? onNew;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final words = AppLocalizations.of(context)!;
    return Material(
      key: const Key('section-menu'),
      color: theme.colorScheme.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(8),
      elevation: 8,
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 140),
          child: IntrinsicWidth(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final section in sections)
                  _MenuItem(
                    key: Key('section-menu-item-${section.id}'),
                    mark: section.id == current ? AgentSign.tick : null,
                    label: section.name,
                    onTap: () => onPick(section.id),
                  ),
                if (sections.isNotEmpty) panelMenuDivider(theme),
                _MenuItem(
                  key: const Key('section-menu-none'),
                  mark: current == null ? AgentSign.tick : null,
                  label: words.compactSectionNone,
                  onTap: () => onPick(null),
                ),
                if (onNew != null)
                  _MenuItem(
                    key: const Key('section-menu-new'),
                    mark: AgentSign.plus,
                    label: words.compactSectionNew,
                    onTap: acted(
                      const Act(OwnerAction.sectionChange, what: ActOf.make),
                      onNew!,
                    )!,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The menu the button of logins opens: the logins an unloaded conversation
/// can be woken under, each by the word its rows say, the shared one by its
/// own word.
class _LoginMenu extends StatelessWidget {
  const _LoginMenu({required this.logins, required this.onPick});

  final List<LaunchLogin> logins;
  final void Function(LaunchLogin login) onPick;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final words = AppLocalizations.of(context)!;
    return Material(
      key: const Key('login-menu'),
      color: theme.colorScheme.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(8),
      elevation: 8,
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 140),
          child: IntrinsicWidth(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final login in logins)
                  _MenuItem(
                    key: Key('login-menu-item-${login.key}'),
                    mark: null,
                    label: login.word ?? words.loginShared,
                    onTap: () => onPick(login),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// One line of [_SectionMenu]: a mark, then the words, at the height of a
/// line of small print with room for the pointer.
class _MenuItem extends StatelessWidget {
  const _MenuItem({
    super.key,
    required this.mark,
    required this.label,
    required this.onTap,
  });

  final AgentSign? mark;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = theme.textTheme.bodySmall;
    return InkWell(
      onTap: onTap,
      child: SizedBox(
        height: WindowMeasure.of(context)(24),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Row(
            children: [
              SizedBox(
                width: WindowMeasure.of(context)(14),
                child: mark == null
                    ? null
                    : AgentMark(mark!, size: 12, color: style?.color),
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label,
                  style: style,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Where the menu stands: under its button, its right edge at the button's,
/// over the button when there is no room under it, and inside the window by a
/// margin either way.
class _UnderTheButton extends SingleChildLayoutDelegate {
  const _UnderTheButton(this.button);

  final Rect button;

  static const _margin = 8.0;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints.loose(
        Size(
          math.max(0, constraints.maxWidth - 2 * _margin),
          math.max(0, constraints.maxHeight - 2 * _margin),
        ),
      );

  @override
  Offset getPositionForChild(Size size, Size child) {
    final x = clampDouble(
      button.right - child.width,
      _margin,
      math.max(_margin, size.width - _margin - child.width),
    );
    final y = button.bottom + child.height <= size.height - _margin
        ? button.bottom
        : button.top - child.height;
    return Offset(
      x,
      clampDouble(
        y,
        _margin,
        math.max(_margin, size.height - _margin - child.height),
      ),
    );
  }

  @override
  bool shouldRelayout(_UnderTheButton old) => old.button != button;
}

/// The name the agent gave itself, and the directory when it never gave one:
/// that is what the owner recognises a session by. This is the word the card
/// carries at its head, and the word a session lends to the row of anything it
/// started. A name the owner gave and Claude Code lost comes first: the name
/// Claude Code goes by then is the job's digits, and the owner never gave it.
String panelLabel(AgentSession session) =>
    session.forgottenName ?? session.name ?? session.cwdBasename;

/// The mark of descent: what it stands before came out of the session whose
/// row it is on. It opened the row of every child until task 674 took those
/// rows away, and now stands before how many there are. No word in it, so
/// nothing to translate.
const String _descentMark = '›';

/// What the questions that end a session name it by (task 395): [panelLabel]
/// of one the owner started, and of one that came out of another what tells it
/// from its parent — the name he typed into `/rename`, or its vendor when he
/// typed none, spelled the short way of the wire and the command line. Its own
/// directory he never chose, and it would answer a question he did not ask:
/// his word of 2026-09-14, in
/// `docs/records/2026-09-14-a-family-of-sessions-holds-together-design.md`.
String panelRowName(AgentSession session) => session.parentSessionId == null
    ? panelLabel(session)
    : session.name ?? agentVendorToJson(session.vendor);

/// What separates two children of one parent, which is what their rows show:
/// the name he typed, or the vendor when he typed none. The vendor in the
/// spelling of the protocol rather than of the panel, because ordering rows is
/// no place to need the dictionaries — and the three sort the same way in both.
String _panelSortSecondWord(AgentSession session) =>
    session.name ?? agentVendorToJson(session.vendor);

/// The sessions of one family, from the one it all came out of down to this
/// row, by identifier.
///
/// Bounded rather than trusting: the list comes off the wire, and a chain that
/// pointed at itself would hang the panel rather than mis-sort it. Eight steps
/// is deeper than anything a person watches at once.
List<String> panelLineage(
  AgentSession session,
  Map<String, AgentSession> byId,
) {
  final line = <String>[session.id];
  var row = session;
  for (var step = 0; step < 8; step++) {
    final parent = byId[row.parentSessionId];
    if (parent == null || line.contains(parent.id)) break;
    line.insert(0, parent.id);
    row = parent;
  }
  return line;
}

/// Every session by its identifier, first row of a repeated one winning — the
/// helper can hand the same identifier to two rows, and which of the two a
/// child is hung under changes nothing about where the family stands.
Map<String, AgentSession> panelSessionsById(List<AgentSession> sessions) {
  final byId = <String, AgentSession>{};
  for (final session in sessions) {
    byId.putIfAbsent(session.id, () => session);
  }
  return byId;
}

/// The session a family is named by: the one it all came out of.
AgentSession panelFamilyRoot(
  AgentSession session,
  Map<String, AgentSession> byId,
) => byId[panelLineage(session, byId).first] ?? session;

/// The sessions that came out of the one with [id], and out of those in turn.
List<AgentSession> panelStartedBy(
  String id,
  List<AgentSession> sessions,
  Map<String, AgentSession> byId,
) => [
  for (final session in sessions)
    if (session.id != id &&
        session.parentSessionId != null &&
        panelLineage(session, byId).contains(id))
      session,
];

/// What a session's card says of the sessions it started, which have no rows
/// (task 674): how many of each program, the most first, how many of them are
/// at work and how many call the owner.
typedef StartedSessions = ({
  Same<List<(AgentVendor, int)>> programs,
  int working,
  int calling,
});

/// [StartedSessions] of the session with [id] among [sessions]; null when it
/// started none.
StartedSessions? startedSessions(
  String id,
  List<AgentSession> sessions, {
  required Set<String> muted,
}) {
  final started = panelStartedBy(id, sessions, panelSessionsById(sessions));
  if (started.isEmpty) return null;
  int count(bool Function(AgentSession session) test) =>
      started.where(test).length;
  final programs = [
    for (final vendor in AgentVendor.values)
      if (count((session) => session.vendor == vendor) case final many
          when many > 0)
        (vendor, many),
  ];
  // The vendor's own place settles a tie, so that two of one number do not
  // change places between two snapshots.
  programs.sort((left, right) {
    final byCount = right.$2.compareTo(left.$2);
    return byCount != 0 ? byCount : left.$1.index.compareTo(right.$1.index);
  });
  return (
    programs: Same(programs),
    working: count(isAtWork),
    calling: count((session) => isCalling(session, muted: muted)),
  );
}

/// Which part of the list a row stands in — and the answer belongs to its
/// family, not to the row.
///
/// A session Claude Code starts in print mode says `sdk-cli` of itself and is
/// therefore «what a program started», even when the program is the owner's own
/// session two rows up. Asked of the row, the line was drawn straight through a
/// family: the owner watched `saqlume-d5` stand under `saqlume` with a border
/// above it, reading as a section of one row. Asked of the family, the line
/// falls where the list actually changes hands. See
/// `docs/records/2026-09-14-a-family-of-sessions-holds-together-design.md`.
int panelFamilyGroup(
  AgentSession session,
  Map<String, AgentSession> byId, {
  required Set<String> muted,
}) => panelGroup(panelFamilyRoot(session, byId), muted: muted);

/// Whether a session is the owner's own work as far as this block is concerned:
/// he started it, and he has not told the panel to stop watching it.
bool isOwnWork(AgentSession session, {required Set<String> muted}) =>
    session.startedBy == AgentSessionOrigin.owner &&
    !muted.contains(session.id);

/// What a tab that shows conversations says of itself, at the right edge of
/// its row and in its card: that it is stopped, as Ctrl+Z stops it; that it
/// is in a conversation nobody can name; nothing in its list. Stopped comes
/// first, for a stopped tab shows a shell whatever it was in. The owner chose
/// the word on the right on 2026-10-16, for «Ctrl+Z - отдельным видом».
String? viewerWord(AppLocalizations words, ViewerSession viewer) =>
    viewer.stopped
    ? words.viewerStopped
    : viewer.inConversation
    ? words.viewerInConversation
    : null;

/// What a row of Claude Code's own list says of its turn, by the word Claude
/// Code gave it: at work, waiting for the owner, done, failed. A word this
/// build does not know is left unsaid. Section 7 of
/// `docs/records/2026-10-16-saqlume-becomes-one-window-design.md`.
String? fallbackWord(AppLocalizations words, String state) => switch (state) {
  'working' => words.agentStateWorking,
  'blocked' => words.fallbackStateBlocked,
  'done' => words.fallbackStateDone,
  'failed' => words.unloadedTurnFailed,
  _ => null,
};

/// Whether a row is a session that is not Saqlume's, as the helper said: its
/// row stands hatched, in a terminal or in none, and sinks under the own ones
/// of its section ([orderedByName]). The hatch said «in a terminal none of
/// the app's consoles runs on» until the owner's word of 2026-10-19, «пусть
/// все чужие сессии, не только со своим терминалом, становятся
/// заштрихованными»; an own row is clean in any terminal. A row the helper
/// said nothing of is not hatched. See
/// `docs/records/2026-10-19-own-sessions-design.md`.
bool isForeign(AgentSession session) => session.own == false;

/// Whether a row stands hatched: a session not Saqlume's ([isForeign]), or a
/// tab of conversations in a terminal none of the app's consoles runs on. A
/// tab is no session and the helper says nothing of it, so it is the app's
/// where the app runs it, as every row was before 2026-10-19; the owner,
/// 2026-10-20, of one in another terminal: «claude agents стала
/// незаштрихованной».
bool isHatched(AgentSession session, Set<String>? consoleTerminals) =>
    session.viewer != null
    ? inForeignTerminal(session, consoleTerminals)
    : isForeign(session);

/// Whether a session is calling the owner: his own work, waiting for him,
/// holding a job past the helper's patience, asking a question while its
/// work goes on (tasks 403 and 434), or waiting for its own past the limit it
/// set (task 529), and not yet seen — the row a banner went
/// out for. While the episode of a job is young it carries no
/// attention at all, so it does not call.
bool isCalling(AgentSession session, {required Set<String> muted}) =>
    isOwnWork(session, muted: muted) &&
    (session.isWaitingForOwner ||
        session.state == AgentSessionState.backgroundJob ||
        session.askedMidTurnSince != null ||
        session.isWaitOverdue) &&
    session.attention == SessionAttention.unseen;

/// Whether a session is at work as the mark column reads it: the cup, or the
/// cup in a window while a job holds it. A state this build cannot name wears
/// the cup too.
bool isAtWork(AgentSession session) =>
    session.goesOnUnasked || _stateAtWork(session.state);

/// Whether [state] is at work as the mark column reads it.
bool _stateAtWork(AgentSessionState state) => switch (state) {
  AgentSessionState.working ||
  AgentSessionState.runningSubagents ||
  AgentSessionState.backgroundJob ||
  AgentSessionState.activeInferred ||
  AgentSessionState.launching ||
  AgentSessionState.unknown => true,
  AgentSessionState.waitingPermission ||
  AgentSessionState.waitingInput ||
  AgentSessionState.idleInferred ||
  AgentSessionState.ended ||
  AgentSessionState.possiblyStuck ||
  AgentSessionState.unloaded ||
  AgentSessionState.viewer => false,
};

/// The colours of the mark column, which between them answer one question —
/// whose move is next — on a ladder of loudness.
///
/// Written out per ground rather than taken from the colour scheme. Two reasons,
/// both measured on 2026-09-14. Every tone the scheme offers is a shade of the
/// green the app is seeded with, and three of these four have to be told apart
/// at fourteen points by an eye running down a column. And a near-white ground
/// and a near-black one need different numbers to sound alike: the call used to
/// be one orange on both, and against the light surface it measured 2.2 — the
/// faintest thing in the column, under a plain grey working mark at 8.9. In the
/// light theme the panel shouted about work and whispered the call.
///
/// Contrast to the panel's own surface, and the ladder they made until
/// 2026-11-13:
///
/// | whose move    | light     |     | dark      |     |
/// | ------------- | --------- | --- | --------- | --- |
/// | yours, now    | `#93430A` | 6.6 | `#FF8C1A` | 7.2 |
/// | yours, seen   | `#6D5BA6` | 5.4 | `#B8952F` | 5.9 |
/// | the agent's   | `#76977C` | 3.1 | `#638A74` | 4.3 |
/// | nobody's      | [quietedFurther] | 1.7 | | 2.2 |
///
/// How far apart two of them read has to be measured on the mark as drawn, not
/// on the colours themselves. At fourteen points a stroke is about a pixel and a
/// half, antialiasing mixes it with the ground, and most of the chroma goes with
/// it: a slate and a green standing 37.6 apart in CIELAB came out 30.7 apart
/// once drawn, and averaged over the whole cell the two marks arrive as #D0DBDD
/// and #D2E2D6 — chroma 4 and 9 out of thirty.
///
/// Which is why the light theme's seen wait is violet and not the blue it was
/// for an hour: blue and green are neighbours on the wheel, two chromatic marks
/// of like lightness are told apart by hue alone, and a stroke this thin has
/// little hue left to spend. The owner refused that pair three times, the last
/// at 50 drawn, and violet — 121° further round — reads at once.
///
/// And the same measure says nothing at all about the dark theme, which is the
/// second thing 2026-09-14 taught. There the owner asked for the yellow back
/// over the violet, and the yellow stands 32 from the call's orange where the
/// violet stood 96 — a third of the distance of a pair he had refused on the
/// other ground. Marks are drawn dark on a near-white surface and light on a
/// near-black one, and a thin light stroke on a dark ground keeps its colour
/// where a thin dark stroke on a light one loses it. The number is a net
/// against two tiers collapsing into one, not a verdict on whether they read
/// apart; that verdict is his.
/// See `docs/records/2026-09-14-a-sign-for-every-state-the-panel-can-name-design.md`.
///
/// The one a light is meant to be looked at: warm, and the same family as the
/// orange light the bot puts before its sentence.
///
/// Since 2026-11-13 the light theme's robots wear the dark theme's hues, an
/// orange call and a yellow wait, at the owner's word, «я хочу, чтобы цвета
/// были схожими: сделай оранжевый и желтый», and his pick off the sheet, «3
/// на форме Б, текст оставь глубоким»: #E8730C at 2.9 from the light surface,
/// the wait's #D4A40A at 2.2, the work's green at 3.6. The ladder of loudness
/// gives way to the hue there; the robot drawn in outline over a wash of its
/// colour carries it. The words of a calling state keep the deep orange,
/// [callingWords].
Color markCalling(Brightness ground) => ground == Brightness.dark
    ? const Color(0xFFFF8C1A)
    : const Color(0xFFE8730C);

/// The robot calling after a turn an API error ended: the theme's red, the
/// one the kill button and a critical incident wear. The owner's word of
/// 2026-12-06 off the sheet of task 130, «нежун красный цвет», then «не
/// увидено - как сейчас, только красный, глаза как у Е».
Color markFailed(ColorScheme scheme) => scheme.error;

/// The same robot once he has seen it: the red a step towards the ground, as
/// the seen wait's yellow is quieter than the call's orange. «увидено - Е»
/// off the same sheet.
Color markFailedSeen(ColorScheme scheme) =>
    Color.lerp(scheme.error, scheme.surface, 0.3)!;

/// The rings of the calling red robot, mixed from its red as [markRings] is
/// from the orange: half white and taken back towards the dark ground, and
/// on the light ground the red lightened.
Color markFailedRings(ColorScheme scheme) =>
    scheme.brightness == Brightness.dark
    ? Color.lerp(
        Color.lerp(scheme.error, const Color(0xFFFFFFFF), 0.5),
        scheme.surface,
        0.45,
      )!
    : Color.lerp(scheme.error, const Color(0xFFFFFFFF), 0.45)!;

/// The calling colour a state is said in, in words rather than in a mark:
/// the light theme's deep orange, #93430A at 6.6 from the surface, that the
/// marks wore until 2026-11-13. The owner kept it on the words when the marks
/// went bright, «текст оставь глубоким»: the marks' orange stands 2.9 from
/// the light surface, too faint for a line of text.
Color callingWords(Brightness ground) => ground == Brightness.dark
    ? const Color(0xFFFF8C1A)
    : const Color(0xFF93430A);

/// The same stop, once he has taken the mark off it. A hue to each ground, by
/// the owner's word of 2026-09-14: on the dark one the yellow is «better and
/// clearer» than the violet, and on the light one the violet is what finally
/// parted this tier from the agent's green. On the light one too a yellow
/// since 2026-11-13, #D4A40A, by his word that evening (see [markCalling]).
Color markWaitingSeen(Brightness ground) => ground == Brightness.dark
    ? const Color(0xFFB8952F)
    : const Color(0xFFD4A40A);

/// A session asleep: the waiting cup's colour gone dull, by the owner's word
/// of 2026-10-14 — «давай спящую сделаем обычной чашкой без пара, но
/// тускло-жёлтого цвета», and then «только более тусклое, чем сейчас». The
/// yellow he saw first (#8A7230 and #A08A45, 3.6 and 3.2 from the ground)
/// taken a quarter of the way on to the ground: 2.6 from the dark surface
/// (the wait 5.9, the work 4.4) and 2.3 from the light one (the work 3.5),
/// over the resting grey of an ended row at 2.2 and 1.7.
///
/// On the light ground the wait is violet, and so the sleep is a dull violet
/// there: the owner's word of 2026-10-14, «я подразумевал, что спящая это
/// тусклая ждущая». The wait's violet taken 45% of the way on to the light
/// surface, 2.3 from it as the yellow that stood here before. Since the wait
/// went yellow on the light ground, 2026-11-13, the sleep is its yellow taken
/// the same 45% of the way: #E3CB73, 1.5 from the surface, as the owner saw
/// it on the sheet he picked from.
Color markSleeping(Brightness ground) => ground == Brightness.dark
    ? const Color(0xFF6F5D2C)
    : const Color(0xFFE3CB73);

/// The drop falling from the waiting cup, turned over: a cream, the owner's
/// pick of 2026-10-14 off the thirty-seventh sheet, «К5». White before it, by
/// his word «сделай каплю в тёмной теме белой», and then «сделай каплю
/// тусклее и у ждущей, и соответственно у спящей». On the light ground the
/// same cream gone dark; a coffee brown stood there before it. A quarter of
/// the way back to white since the wait went yellow on the light ground,
/// #A99B80 over #8C7A55, by the owner's word of 2026-11-13: «каплю у желтого
/// чуть светлее».
Color markDrop(Brightness ground) => ground == Brightness.dark
    ? const Color(0xFFD9CDB0)
    : const Color(0xFFA99B80);

/// The rings going up from the calling cup: white and the calling orange half
/// and half, the owner's pick of 2026-10-14 off the thirty-seventh sheet,
/// «В3», after «у призыва вместо белого сделай смесь белого и оранжевого».
/// White before it, by his word «у призыва тоже поправь волны - сделай
/// белыми». On the light ground white would be the ground itself, so there it
/// is the light theme's calling colour taken 30% of the way to white, 3.4 from
/// the surface under the cup's 6.6: lighter than the cup, as on the dark
/// ground, by his word of 2026-10-14, «волны у призыва в светлой теме сделай
/// светлее». Half and half, as on the dark ground, stood 2.2 from the surface,
/// as quiet as the sleeping cup. The panel's near-black and the calling
/// colour half and half stood here before, at 11. Since 2026-11-13 the
/// bright orange taken 20% of the way to white, #EC8F3D: 30% stood there
/// first, #EF9D55, until the owner's «волны у оранжевого сделай чуть
/// темнее». Since 2026-11-21 both a step back towards the panel's surface,
/// once the signs stood still and the rings stayed lit: «сделай у
/// призывающего значка волны чуть тусклее», then off the sheet «темная Г
/// светлая Б» — #FFC68C taken 48% of the way from #1E1E1E on the dark
/// ground, #EC8F3D 72% of the way from the light surface on the light one.
Color markRings(Brightness ground) => ground == Brightness.dark
    ? const Color(0xFF8A6F53)
    : const Color(0xFFEFAD70);

/// The same drop under the sleeping cup, dull as the cup is: the cream gone
/// dull on both grounds, off the same sheet.
Color markDropAsleep(Brightness ground) => ground == Brightness.dark
    ? const Color(0xFF948A74)
    : const Color(0xFFBDB197);

/// Work going on, and the job left running under a turn that ended: saqlume's
/// own green, muted, at one loudness in both themes. Nothing is wanted of him
/// at such a row, and the colour says so by staying under the two above it.
///
/// Muted twice on the owner's word of 2026-09-14, chroma 40 down to 20 — half
/// the colour it had. What pays for it is the pair below: a working row and a
/// sleeping one now stand 25 apart drawn where they stood 36, and what tells
/// them apart is mostly that one of them has any colour at all. The lever left,
/// if that ever reads as one, is the resting mark rather than this one —
/// [quietedFurther] is drawn nowhere but this column.
///
/// One colour on both grounds since the cup took the runner's place, by his
/// word of 2026-10-13: first «цвет чашки кофе такой же, как сейчас цвета фона
/// значка программы», and then, shown the icon's own #2F6F4E beside a lighter
/// step of the same hue and the green before it, «цвет: #51906D». The icon's
/// own would have stood 2.8 from the dark surface, a breath above a sleeping
/// row, and on the light one louder than a seen wait; this step stands 4.4 and
/// 3.6, under the two above it on both.
Color markMoving(Brightness ground) => const Color(0xFF51906D);

/// The colour a session's state is said in, beside its name in the console's
/// line of state and in its card: the calling colour of words while it waits
/// for the owner ([callingWords]), the moving one while it works, nothing —
/// the words' own — at rest.
/// «цвет "работает" такой же, как в статусе» (the owner, 2026-11-09).
Color? agentStateColour(AgentSessionState state, Brightness ground) =>
    switch (state) {
      AgentSessionState.waitingInput ||
      AgentSessionState.waitingPermission => callingWords(ground),
      AgentSessionState.working ||
      AgentSessionState.runningSubagents ||
      AgentSessionState.backgroundJob ||
      AgentSessionState.activeInferred => markMoving(ground),
      _ => null,
    };

/// The lamp on the antenna of the robot at work: yellow, the owner's «добавь
/// жёлтый фонарик на антене» of 2026-10-18, in the two yellows of the robots'
/// sheet he picked it off. The calling robot wears it too, by his word of the
/// same morning: «сделай жёлтый фонарик у призывающего».
Color markLamp(Brightness ground) => ground == Brightness.dark
    ? const Color(0xFFF5C842)
    : const Color(0xFFE0A800);

/// The steam over the cup at work: grey, by the owner's word of 2026-10-14 —
/// «пар у чашки сделай серым». The grey of a quiet name on each ground, the
/// panel's own `quieted` small print: 4.7 from the dark surface and 3.3 from
/// the light one, at the cup's loudness and in no colour of its own.
///
/// Before it the yellow of the app icon's own steam, #F4C95D, by his word of
/// 2026-10-13 — «работающей чашке добавь жёлтый пар», — and on the light
/// ground that hue brought down to #674F00, «у работающей чашки в светлой
/// теме сделать пар тёмным».
Color markSteam(Brightness ground) => ground == Brightness.dark
    ? const Color(0xFF888888)
    : const Color(0xFF878C87);

/// Which kind of row this is: his own work, the work of his he stopped
/// watching, what a program started, and what a program started that he
/// stopped watching. It says where a row goes and whether it hides, not where
/// it stands among the others: that is the name's, [orderedByName].
///
/// The last is a kind of its own because the row of a program's session has
/// the same button, and a press there means what it means on his: the row
/// hides with the others. His word of 2026-10-12 22:31: «в Служебных
/// не прячет неотслеживаемые».
int panelGroup(AgentSession session, {required Set<String> muted}) =>
    switch ((session.startedBy, muted.contains(session.id))) {
      (AgentSessionOrigin.owner, false) => 0,
      (AgentSessionOrigin.owner, true) => 1,
      (AgentSessionOrigin.program, false) => 2,
      (AgentSessionOrigin.program, true) => 3,
    };

/// Every session by its name, by the owner's word of 2026-10-19: «пусть все
/// агенты сортируются по имени (не выноси призывающие и неотслеживаемые
/// отдельно). сортировка по алфавиту и номеру (TT-2 перед TT-10)».
///
/// Nothing rises and nothing sinks: a call, a wait he has seen, a session he
/// stopped watching and one nothing moves in any more all stand where their
/// names put them. Which of them asks for him is said by the mark. The order
/// this replaces, from his word of 2026-09-04, put the calls at the top as a
/// queue, the waits he had seen under them, his muted sessions last and the
/// quiet ones under the moving.
///
/// What a program started still comes after his own: it stands in a section of
/// its own, «Service», and the rows are cut into sections in this order. A
/// tab that shows conversations, `claude agents`, stands after the own rows of
/// its section, by the owner's word of the same day: «ряд claude agents
/// вынеси в конец раздела». Every hatched family ([isHatched]) — a session not
/// Saqlume's, and a tab in another terminal — stands under all of them, the
/// hatched ones together by name: his words of 2026-10-19, «сделай, чтобы все
/// чужие уходили вниз, как сейчас уходит claude agents», and of 2026-10-20,
/// «сортируй все заштрихованные вместе по алфавиту». The block puts them under
/// the sections inside theirs too.
///
/// All of that is asked of a **family** rather than of a row: a session and
/// everything it started stand together, under the name of the session it all
/// came out of, and inside a family that session comes first. See
/// `docs/records/2026-09-14-a-family-of-sessions-holds-together-design.md`.
///
/// The dashboard keeps its own order — oldest first — because a card there is
/// read one at a time rather than scanned down a column.
List<AgentSession> orderedByName(
  List<AgentSession> sessions, {
  required Set<String>? consoleTerminals,
}) {
  final byId = panelSessionsById(sessions);
  final lineageOf = {
    for (final session in sessions) session.id: panelLineage(session, byId),
  };
  AgentSession rootOf(AgentSession session) =>
      byId[lineageOf[session.id]!.first] ?? session;

  final ordered = [...sessions];
  ordered.sort((left, right) {
    final leftRoot = rootOf(left);
    final rightRoot = rootOf(right);
    if (leftRoot.id != rightRoot.id) {
      // Whose work it is is answered once for the family, by the session it all
      // came out of: what that session started is of a piece with it, wherever
      // the agent's own file says the child came from.
      final byOrigin = leftRoot.startedBy.index.compareTo(
        rightRoot.startedBy.index,
      );
      if (byOrigin != 0) return byOrigin;
      // A tab that shows conversations goes after the own ones, and every
      // hatched family under both, the hatched ones by name among themselves:
      // the owner's words of 2026-10-19, «ряд claude agents вынеси в конец
      // раздела», and of 2026-10-20, «сортируй все заштрихованные вместе
      // по алфавиту».
      final bySinking = _sinking(
        leftRoot,
        consoleTerminals,
      ).compareTo(_sinking(rightRoot, consoleTerminals));
      if (bySinking != 0) return bySinking;
      final byName = comparePanelNames(
        panelLabel(leftRoot),
        panelLabel(rightRoot),
      );
      return byName != 0 ? byName : leftRoot.id.compareTo(rightRoot.id);
    }
    // Inside one family: the session it came out of first, then what came out
    // of it, each under its own parent.
    final leftLine = lineageOf[left.id]!;
    final rightLine = lineageOf[right.id]!;
    for (
      var step = 0;
      step < leftLine.length && step < rightLine.length;
      step++
    ) {
      if (leftLine[step] == rightLine[step]) continue;
      final leftFork = byId[leftLine[step]]!;
      final rightFork = byId[rightLine[step]]!;
      final byWord = comparePanelNames(
        _panelSortSecondWord(leftFork),
        _panelSortSecondWord(rightFork),
      );
      return byWord != 0 ? byWord : leftFork.id.compareTo(rightFork.id);
    }
    return leftLine.length.compareTo(rightLine.length);
  });
  return ordered;
}

int _sinking(AgentSession session, Set<String>? consoleTerminals) =>
    isHatched(session, consoleTerminals)
    ? 2
    : session.state == AgentSessionState.viewer
    ? 1
    : 0;

/// Two names in the order the owner reads them: an uppercase letter is not a
/// different letter, and a number is a number, so `TT-2` stands before `TT-10`
/// — his example of 2026-10-19. Leading zeros make no number larger: `07`
/// stands with `7`. The raw comparison after everything else only keeps two
/// names that differ by case or by zeros alone from trading places.
int comparePanelNames(String left, String right) {
  final leftParts = [
    for (final part in _nameParts.allMatches(left.toLowerCase())) part[0]!,
  ];
  final rightParts = [
    for (final part in _nameParts.allMatches(right.toLowerCase())) part[0]!,
  ];
  for (
    var index = 0;
    index < leftParts.length && index < rightParts.length;
    index++
  ) {
    final leftPart = leftParts[index];
    final rightPart = rightParts[index];
    final int byPart;
    if (_isNumber(leftPart) && _isNumber(rightPart)) {
      // By length once the zeros are off, then digit by digit: no number is
      // too long for that, as it would be for a parse into an int.
      final leftDigits = leftPart.replaceFirst(_leadingZeros, '');
      final rightDigits = rightPart.replaceFirst(_leadingZeros, '');
      final byLength = leftDigits.length.compareTo(rightDigits.length);
      byPart = byLength != 0 ? byLength : leftDigits.compareTo(rightDigits);
    } else {
      byPart = leftPart.compareTo(rightPart);
    }
    if (byPart != 0) return byPart;
  }
  final byCount = leftParts.length.compareTo(rightParts.length);
  return byCount != 0 ? byCount : left.compareTo(right);
}

/// A name cut into runs of digits and runs of everything else.
final _nameParts = RegExp(r'\d+|\D+');

/// The zeros in front of a number, all but its last digit.
final _leadingZeros = RegExp(r'^0+(?=\d)');

bool _isNumber(String part) => _digit.hasMatch(part);
final _digit = RegExp(r'^\d');

extension on AgentSessionState {
  /// Whether anything is still moving in the session.
  ///
  /// Waiting counts as alive: the agent stopped on purpose and goes on the
  /// moment the owner answers, so a waiting row carries the mark and keeps its
  /// colour. A session the helper saw no work in for long enough to call it
  /// idle counts the same way, by the owner's word of 2026-10-24, «спящий
  /// агент тоже самое, что ждущий». One the owner stopped from the panel is
  /// no longer watched, and is quiet for that. A conversation Claude Code
  /// unloaded for its time is quiet as the sleeping row was, by the same
  /// word: «выгруженную сессию сделай как сейчас спящий - и значок, и цвет
  /// текста»; it stood bright as a waiting one from 2026-10-18. The process
  /// gone is quiet too. A tab that shows conversations holds none, and is as
  /// quiet as they are.
  bool get isAlive =>
      this != AgentSessionState.unloaded &&
      this != AgentSessionState.ended &&
      this != AgentSessionState.viewer;
}
