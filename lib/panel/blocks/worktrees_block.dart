import 'dart:async';

import 'package:clock/clock.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/action_log.dart';
import '../../app/formatting.dart';
import '../../core/model/agent_session.dart';
import '../../core/model/window_values.dart';
import '../../core/platform/platform_keys.dart';
import '../../l10n/app_localizations.dart';
import '../../project/worktree_list.dart';
import '../../project/worktree_watch.dart';
import '../../shared/dialogs/worktree_remove_dialog.dart';
import '../../window/shown_project.dart';
import '../block_arrangement.dart' show CompactBlockKind;
import '../block_fold.dart' show BlockNamesProject;
import '../compact_block.dart';
import '../hover_card.dart';
import 'agent_marks.dart';
import 'agents_block.dart' show markMoving, panelLabel;
import 'vendor_mark.dart';

/// What in a checkout wants the owner's hand, which the row and the card say
/// in the yellow the panel flags by: work nobody is doing, and a checkout
/// stuck. The owner's word of 2026-11-05, «и в карточке, и на ряду, делай».
///
/// - [ahead]: commits of its own not in the main checkout's branch, with no
///   session in it — a branch left unmerged.
/// - [changes]: edits with no session in it — work left uncommitted.
/// - [operation]: a rebase or a merge stopped half way with no session in it.
/// - [conflicts] and [missing] whoever is there: a conflict stops the work,
///   and a folder gone leaves its entry for `git worktree prune`.
///
/// The main checkout's own commits and edits are the owner's, and are not
/// flagged.
typedef WorktreeFlags = ({
  bool ahead,
  bool changes,
  bool operation,
  bool conflicts,
  bool missing,
});

WorktreeFlags worktreeFlags(
  Worktree worktree,
  WorktreeFacts facts,
  List<AgentSession> agents,
) {
  final left = !worktree.isMain && agents.isEmpty && !worktree.missing;
  final changes = facts.changes;
  return (
    ahead: left && (facts.commits?.ahead ?? 0) > 0,
    changes: left && changes != null && !changes.isClean,
    operation: agents.isEmpty && facts.operation != null,
    conflicts: changes != null && changes.conflicted > 0,
    missing: worktree.missing,
  );
}

/// Whether git moved in [worktree] less than [WindowNumber.worktreeFreshFor]
/// ago: it stands among the rows and has no bin. One just added, or one a
/// session has just merged, says «merged» and nothing else, as one long done
/// with does, while the session in it may still be on its way.
bool isFreshWorktree(Worktree worktree, WindowValues values) {
  final touched = worktree.touched;
  return touched != null &&
      clock.now().difference(touched) <
          values.time(WindowNumber.worktreeFreshFor);
}

/// The checkouts of the project whose console is in the centre
/// ([ShownProject.project]), as `git worktree list` names them: the main
/// checkout first, then each worktree wherever its folder is.
///
/// A row says the folder's name, the branch when the name does not say it,
/// the marks of the sessions working there, `+N` of its own commits or
/// «merged» against the main checkout's branch (`↑N` unpushed for the main
/// checkout), and `✎N` of its changes or the word of what git is in the
/// middle of. Worktrees with nothing to say — merged, clean, no session, no
/// lock, no move of git in the last hour — stand last, under a line named
/// «Merged». A row's card has a terminal and the Finder in its folder, and for a worktree known to have nothing to
/// lose, the bin. See `docs/records/2026-11-05-worktrees-block-design.md` and
/// `docs/records/2026-11-05-worktree-actions-design.md`.
///
/// The block keeps its own [WorktreeWatch], which asks git only while the
/// block is there.
class WorktreesBlock extends StatefulWidget {
  const WorktreesBlock({
    super.key,
    required this.shown,
    required this.sessions,
    required this.home,
    this.onHover,
    this.cardFor,
    this.onCardChanged,
    this.onNewTerminalIn,
    this.onRevealFolder,
    this.onOpenInEditor,
    this.editorName,
    this.onCloseCard,
    this.sessionLink,
    this.watch,
    this.repository,
  });

  /// Whose project is in the centre.
  final ShownProject shown;

  /// The sessions whose folders are matched to the checkouts.
  final List<AgentSession> sessions;

  /// The owner's home, written `~` on the card, and what a session's folder
  /// given as `~/…` stands for.
  final String home;

  /// The panel's card beside a row, as `onHoverSection` of the agents block:
  /// the id ([rowId]) while the pointer is on the row, null as it leaves.
  final void Function(
    String? id,
    Rect row,
    WidgetBuilder? card,
    RowCardActions? actions,
  )?
  onHover;

  /// The id of the row whose card is open: that row stays lit.
  final String? cardFor;

  /// Git answered while a card of this block is open: draw it again.
  final VoidCallback? onCardChanged;

  /// A terminal in a checkout's folder, as on a section of the agents.
  final void Function(String folder)? onNewTerminalIn;

  /// A checkout's folder in the Finder.
  final void Function(String folder)? onRevealFolder;

  /// A checkout's folder in the code editor, as </> on a session's card;
  /// null while the Mac has none.
  final void Function(String folder)? onOpenInEditor;

  /// The editor [onOpenInEditor] opens with, for its tooltip; null while
  /// Settings ask each time.
  final String? editorName;

  /// Closes the card before the bin asks: what it describes may be about to
  /// go.
  final VoidCallback? onCloseCard;

  /// The way the card reaches the rows of the sessions it names: see
  /// [sessionNameSpan].
  final SessionRowLink? sessionLink;

  /// Makes the block's watch; the window's own by default, a double in the
  /// tests.
  final WorktreeWatch Function()? watch;

  /// Tells that a repository was made or taken away where the project or the
  /// session is ([GitPresence]): the watch asks nobody outside git.
  final Listenable? repository;

  /// The id of the card of the checkout at [path].
  static String rowId(String path) => 'worktree:$path';

  @override
  State<WorktreesBlock> createState() => _WorktreesBlockState();
}

class _WorktreesBlockState extends State<WorktreesBlock> {
  late final WorktreeWatch _watch = (widget.watch ?? WorktreeWatch.new)()
    ..addListener(_answered);

  /// Wakes the block as the freshest worktree stops being fresh.
  Timer? _fading;
  DateTime? _fadesAt;

  @override
  void initState() {
    super.initState();
    widget.repository?.addListener(_watch.again);
  }

  @override
  void didUpdateWidget(WorktreesBlock old) {
    super.didUpdateWidget(old);
    if (old.repository == widget.repository) return;
    old.repository?.removeListener(_watch.again);
    widget.repository?.addListener(_watch.again);
  }

  void _answered() {
    if (widget.cardFor?.startsWith('worktree:') == true) {
      widget.onCardChanged?.call();
    }
  }

  @override
  void dispose() {
    _fading?.cancel();
    widget.repository?.removeListener(_watch.again);
    _watch
      ..removeListener(_answered)
      ..dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([widget.shown, _watch]),
    builder: (context, _) {
      // Told while building: [WorktreeWatch.follow] reads the list at once
      // and tells nobody until git answers.
      _watch.follow(widget.shown.project);
      return _block(context);
    },
  );

  Widget _block(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final project = _watch.project;
    final worktrees = _watch.worktrees;
    if (project == null) {
      return CompactBlock(
        title: words.blockWorktrees,
        empty: words.blockNoConsole,
        rows: const [],
      );
    }
    final name = _name(project);
    if (worktrees == null) {
      return CompactBlock(
        title: words.blockWorktrees,
        empty: words.worktreesNotGit(name),
        rows: const [],
      );
    }
    final agents = _agentsBy(worktrees);
    final values = WindowValues.of(context);
    final loud = <Worktree>[];
    final quiet = <Worktree>[];
    for (final worktree in worktrees) {
      final isQuiet = _isQuiet(worktree, agents[worktree.path]!, values);
      (isQuiet ? quiet : loud).add(worktree);
    }
    _wakeAsFreshnessEnds(worktrees, values);
    return CompactBlock(
      // By the project's console the name is the console's to say: see
      // [BlockNamesProject].
      title: BlockNamesProject.of(context)
          ? words.worktreesBlockProject(name, worktrees.length)
          : words.worktreesBlockCount(worktrees.length),
      empty: '',
      rows: [
        for (final worktree in loud)
          _row(context, worktree, worktrees.first, agents[worktree.path]!),
        // Always in sight, under a line that says what they are. The owner's
        // word of 2026-11-09: «влитые worktree не сворачивать. название
        // влитых перенести на сам разделитель».
        for (final (place, worktree) in quiet.indexed)
          _row(
            context,
            worktree,
            worktrees.first,
            agents[worktree.path]!,
            startsGroup: place == 0,
          ),
      ],
    );
  }

  /// A worktree with nothing to say: merged, clean, nobody in it, no lock,
  /// its folder there, git still in it for a while ([isFreshWorktree]). Before git answers it counts as quiet, so that the
  /// first showing does not stand all of them above the line only to move
  /// them under it a second later; the ones with something to say come out as git says it.
  /// Without git nothing is known to be quiet, and every row stands.
  bool _isQuiet(
    Worktree worktree,
    List<AgentSession> agents,
    WindowValues values,
  ) {
    if (worktree.isMain ||
        worktree.missing ||
        worktree.locked != null ||
        agents.isNotEmpty ||
        isFreshWorktree(worktree, values) ||
        !_watch.gitFound) {
      return false;
    }
    final facts = _watch.factsOf(worktree.path);
    return (facts.commits?.ahead ?? 0) == 0 &&
        (facts.changes?.isClean ?? true) &&
        facts.operation == null;
  }

  /// Draws the block again as the first fresh worktree stops being fresh:
  /// no file changes then, and nothing else would.
  void _wakeAsFreshnessEnds(List<Worktree> worktrees, WindowValues values) {
    DateTime? next;
    for (final worktree in worktrees) {
      if (worktree.isMain || !isFreshWorktree(worktree, values)) continue;
      final ends = worktree.touched!.add(
        values.time(WindowNumber.worktreeFreshFor),
      );
      if (next == null || ends.isBefore(next)) next = ends;
    }
    if (next == _fadesAt) return;
    _fading?.cancel();
    _fadesAt = next;
    if (next == null) return;
    _fading = Timer(next.difference(clock.now()), () {
      _fadesAt = null;
      if (!mounted) return;
      setState(() {});
      // The card of a row that has just stopped being fresh gains its bin.
      _answered();
    });
  }

  /// The sessions in each checkout: a session goes to the longest checkout
  /// its folder is in, as the worktrees under `.claude/worktrees` lie in the
  /// main checkout. A session started by another stands with its parent
  /// rather than beside it.
  Map<String, List<AgentSession>> _agentsBy(List<Worktree> worktrees) {
    final by = {
      for (final worktree in worktrees) worktree.path: <AgentSession>[],
    };
    for (final session in widget.sessions) {
      if (session.parentSessionId != null) continue;
      final cwd = session.cwd;
      if (cwd == null) continue;
      final folder = cwd == '~' || cwd.startsWith('~/')
          ? '${widget.home}${cwd.substring(1)}'
          : cwd;
      Worktree? owner;
      for (final worktree in worktrees) {
        if ((folder == worktree.path ||
                folder.startsWith('${worktree.path}/')) &&
            (owner == null || worktree.path.length > owner.path.length)) {
          owner = worktree;
        }
      }
      if (owner != null) by[owner.path]!.add(session);
    }
    return by;
  }

  CompactRow _row(
    BuildContext context,
    Worktree worktree,
    Worktree main,
    List<AgentSession> agents, {
    bool startsGroup = false,
  }) {
    final theme = Theme.of(context);
    final words = AppLocalizations.of(context)!;
    final facts = _watch.factsOf(worktree.path);
    final name = _name(worktree.path);
    final loud = loudIn(theme, theme.textTheme.bodySmall, null);
    final quiet = quietIn(theme, theme.textTheme.bodySmall, null);
    final commits = facts.commits;
    final changes = facts.changes;
    final id = WorktreesBlock.rowId(worktree.path);
    // What wants the owner's hand, in the yellow the panel flags by
    // ([worktreeFlags]).
    final flags = worktreeFlags(worktree, facts, agents);
    final flagged = loud?.copyWith(color: flaggedColour(theme));
    final signs = <Widget>[
      // The one part that gives way: the numbers say what the checkout
      // holds, and a row too narrow for both keeps them.
      if (agents.isNotEmpty)
        Flexible(
          child: _AgentSigns(
            agents: agents,
            sign: (session) => _agentSign(theme, session),
            countStyle: quiet,
          ),
        ),
      if (worktree.locked != null)
        AgentMark(
          AgentSign.padlock,
          key: Key('worktree-locked-${worktree.path}'),
          color: quiet?.color,
          size: 12,
        ),
      if (worktree.missing)
        Text(words.worktreeMissing, style: flagged)
      else ...[
        if (commits != null && worktree.isMain && commits.ahead > 0)
          Text('↑${commits.ahead}', style: loud),
        if (commits != null && !worktree.isMain)
          commits.ahead > 0
              ? Text('+${commits.ahead}', style: flags.ahead ? flagged : loud)
              : Text(
                  words.worktreeMerged,
                  style: loud?.copyWith(color: markMoving(theme.brightness)),
                ),
        if (facts.operation case final operation?)
          Text(
            _operationWord(operation),
            style: flags.operation ? flagged : loud,
          )
        else if (changes != null && changes.conflicted > 0)
          Text('conflict', style: flagged)
        else if (changes != null && !changes.isClean)
          Text('✎${changes.paths}', style: flags.changes ? flagged : loud),
      ],
    ];
    return CompactRow(
      key: ValueKey('worktree-${worktree.path}'),
      label: name,
      tag: _branchTag(worktree, name),
      markColumn: false,
      startsGroup: startsGroup,
      groupLabel: startsGroup ? words.worktreesQuiet : null,
      dimmed: worktree.missing,
      lit: widget.cardFor == id,
      trailing: signs.isEmpty
          ? null
          : Row(mainAxisSize: MainAxisSize.min, spacing: 6, children: signs),
      onHover: widget.onHover == null
          ? null
          : (inside, row) {
              if (inside) _watch.ask(worktree.path);
              widget.onHover!(
                inside ? id : null,
                row,
                inside
                    ? (context) => _WorktreeCard(
                        worktree: worktree,
                        main: main,
                        facts: _watch.factsOf(worktree.path),
                        gitFound: _watch.gitFound,
                        agents:
                            _agentsBy(
                              _watch.worktrees ?? [worktree],
                            )[worktree.path] ??
                            const [],
                        home: widget.home,
                        link: widget.sessionLink,
                      )
                    : null,
                inside ? _actions(worktree.path) : null,
              );
            },
    );
  }

  /// The buttons a row hands its card: a terminal, the Finder and the code
  /// editor in its folder, and the bin for one that may go. By path, and read as the card
  /// builds: git answers while it is open, and a row it has just found
  /// removable shows its bin then. A row whose folder is gone has only its
  /// bin, which forgets the record and nothing else.
  RowCardActions _actions(String path) => RowCardActions((context) {
    final worktrees = _watch.worktrees;
    final worktree = worktrees?.where((each) => each.path == path).firstOrNull;
    if (worktrees == null || worktree == null) return const [];
    final theme = Theme.of(context);
    final words = AppLocalizations.of(context)!;
    final inCard = theme.colorScheme.onSurfaceVariant;
    if (worktree.missing) {
      return [
        RowAction.sign(
          key: Key('worktree-forget-$path'),
          sign: AgentMark(AgentSign.bin, color: inCard),
          tooltip: words.worktreeForget,
          act: const Act(OwnerAction.worktreeRemove, what: ActOf.forget),
          onPressed: () => _forget(worktree),
        ),
      ];
    }
    final terminal = widget.onNewTerminalIn;
    final reveal = widget.onRevealFolder;
    final editor = widget.onOpenInEditor;
    return [
      if (terminal != null)
        RowAction.sign(
          key: Key('worktree-terminal-$path'),
          sign: AgentMark(AgentSign.shell, color: inCard),
          tooltip: words.rowActionNewTerminalHere,
          act: Act(OwnerAction.terminalNew, place: CompactBlockKind.worktrees),
          onPressed: () => terminal(path),
        ),
      if (reveal != null)
        RowAction.sign(
          key: Key('worktree-reveal-$path'),
          sign: AgentMark(finderSign(theme.brightness), color: inCard),
          tooltip: (keysAreLinux
              ? words.rowActionRevealInFinderLinux
              : words.rowActionRevealInFinder),
          act: Act(OwnerAction.folderReveal, place: CompactBlockKind.worktrees),
          onPressed: () => reveal(path),
        ),
      // The owner's word of 2026-11-05: «в карточку worktree добавь кнопку
      // открыть в редакторе».
      if (editor != null)
        RowAction.sign(
          key: Key('worktree-editor-$path'),
          sign: AgentMark(codeSign(theme.brightness), color: inCard),
          tooltip: switch (widget.editorName) {
            final name? => words.worktreeOpenInEditor(name),
            null => words.worktreeOpenInCodeEditor,
          },
          act: Act(OwnerAction.folderEdit, place: CompactBlockKind.worktrees),
          onPressed: () => editor(path),
        ),
      if (_removable(worktree, _agentsBy(worktrees)[path]!))
        RowAction.sign(
          key: Key('worktree-remove-$path'),
          sign: AgentMark(AgentSign.bin, color: theme.colorScheme.error),
          tooltip: words.worktreeRemove,
          act: const Act(OwnerAction.worktreeRemove),
          onPressed: () => _remove(worktree, worktrees.first),
        ),
    ];
  });

  /// A worktree known to have nothing to lose: quiet ([_isQuiet]), and
  /// with git's answer in, where the fold takes the unknown for quiet.
  bool _removable(Worktree worktree, List<AgentSession> agents) {
    if (!_isQuiet(worktree, agents, WindowValues.now(context))) return false;
    final facts = _watch.factsOf(worktree.path);
    return facts.commits != null && facts.changes != null;
  }

  /// No question first: the folder is gone already and the branch stays, so
  /// forgetting the record loses nothing. Git's refusal is said.
  void _forget(Worktree worktree) {
    widget.onCloseCard?.call();
    unawaited(
      runWorktreeForgetFlow(
        context,
        forget: () => _watch.forget(worktree.path),
      ),
    );
  }

  void _remove(Worktree worktree, Worktree main) {
    widget.onCloseCard?.call();
    final base = main.branch ?? main.commit?.substring(0, 7);
    if (base == null) return;
    unawaited(
      runWorktreeRemoveFlow(
        context,
        name: _name(worktree.path),
        path: formatHomePath(worktree.path, home: widget.home),
        branch: worktree.branch,
        base: base,
        remove: () => _watch.remove(worktree.path),
      ),
    );
  }

  Widget _agentSign(ThemeData theme, AgentSession session) {
    if (!VendorMark.draws(session.vendor)) {
      return Text('●', style: quietIn(theme, theme.textTheme.bodySmall, null));
    }
    return VendorMark(
      session.vendor,
      color: session.vendor == AgentVendor.claude
          ? claudeColour
          : Color.lerp(
              loudIn(theme, theme.textTheme.bodySmall, null)!.color,
              quietIn(theme, theme.textTheme.bodySmall, null)!.color,
              0.5,
            )!,
    );
  }
}

/// The sessions in a checkout, one sign to each program with how many of
/// its sessions are there: `✱×4 ⊗`. The owner's word of 2026-11-05,
/// «объедини сессии значок x 2»: a sign to each session ran the main
/// checkout of a busy project past the panel's edge, and a count of the
/// unseen ones said less than the signs it stood for.
///
/// The count is a subscript to its sign, low and small as a row of
/// processes counts its own (`node ×3`), in the quiet grey of the row's end:
/// the owner's word of 2026-11-06, «кол-во сессий в Woktree - надо subscript
/// и меньше шрифт, как в процессах, только цвет можно оставить серый».
///
/// The row's right end is bounded at half the row; a group that does not fit
/// gives way, from the last, to a count of the sessions left out.
class _AgentSigns extends StatelessWidget {
  const _AgentSigns({
    required this.agents,
    required this.sign,
    required this.countStyle,
  });

  final List<AgentSession> agents;
  final Widget Function(AgentSession session) sign;
  final TextStyle? countStyle;

  static const _gap = 6.0;

  /// Between a sign and its count.
  static const _countGap = 1.0;

  /// The programs in the order their groups stand.
  static const _order = [
    AgentVendor.claude,
    AgentVendor.codex,
    AgentVendor.agy,
  ];

  @override
  Widget build(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    double wordWidth(String word, {bool subscript = false}) {
      final style = countStyle;
      final painter = TextPainter(
        text: TextSpan(
          text: word,
          style: subscript && style?.fontSize != null
              ? style!.copyWith(fontSize: style.fontSize! * Subscript.scale)
              : style,
        ),
        textDirection: TextDirection.ltr,
        textScaler: scaler,
        maxLines: 1,
      )..layout();
      final width = painter.width;
      painter.dispose();
      return width;
    }

    final groups = [
      for (final vendor in _order)
        if (agents.where((session) => session.vendor == vendor).toList()
            case final sessions when sessions.isNotEmpty)
          sessions,
    ];
    double groupWidth(List<AgentSession> sessions) {
      final vendor = sessions.first.vendor;
      final side = VendorMark.draws(vendor)
          ? VendorMark.sideOf(vendor)
          : wordWidth('●');
      return sessions.length == 1
          ? side
          : side +
                _countGap +
                wordWidth('×${sessions.length}', subscript: true);
    }

    final widths = [for (final sessions in groups) groupWidth(sessions)];
    int left(int shown) =>
        groups.skip(shown).fold(0, (sum, sessions) => sum + sessions.length);
    // What the first [shown] groups and the count of the rest take.
    double need(int shown) {
      final rest = left(shown);
      final parts = [...widths.take(shown), if (rest > 0) wordWidth('+$rest')];
      if (parts.isEmpty) return 0;
      return parts.reduce((a, b) => a + b) + _gap * (parts.length - 1);
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        var shown = groups.length;
        while (shown > 0 && need(shown) > constraints.maxWidth) {
          shown--;
        }
        final rest = left(shown);
        return Row(
          mainAxisSize: MainAxisSize.min,
          spacing: _gap,
          children: [
            for (final sessions in groups.take(shown))
              Row(
                key: ValueKey('worktree-signs-${sessions.first.vendor.name}'),
                mainAxisSize: MainAxisSize.min,
                spacing: _countGap,
                // Off the sign's foot, as a subscript stands off its name's.
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  sign(sessions.first),
                  if (sessions.length > 1)
                    Subscript(
                      '×${sessions.length}',
                      style: countStyle,
                      beside: countStyle,
                    ),
                ],
              ),
            if (rest > 0 && need(shown) <= constraints.maxWidth)
              Text('+$rest', style: countStyle, maxLines: 1),
          ],
        );
      },
    );
  }
}

/// The last part of [path]: the name a checkout goes by.
String _name(String path) {
  final parts = path.split('/').where((part) => part.isNotEmpty);
  return parts.isEmpty ? path : parts.last;
}

/// The branch beside a row's name, when the name does not say it already:
/// not for a branch named as its folder, nor for the `worktree-<name>` that
/// Claude Code's `EnterWorktree` gives one. A detached head says its commit.
/// Long ones are cut, as the tag never is by the row.
String? _branchTag(Worktree worktree, String name) {
  final branch = worktree.branch;
  final said = switch (branch) {
    null => worktree.commit?.substring(0, 7),
    _ when branch == name || branch == 'worktree-$name' => null,
    _ => branch,
  };
  if (said == null || said.length <= 16) return said;
  return '${said.substring(0, 15)}…';
}

/// What git calls [operation]: its own word, in either language.
String _operationWord(WorktreeOperation operation) => switch (operation) {
  WorktreeOperation.rebase => 'rebase',
  WorktreeOperation.merge => 'merge',
  WorktreeOperation.cherryPick => 'cherry-pick',
  WorktreeOperation.revert => 'revert',
  WorktreeOperation.bisect => 'bisect',
};

/// Everything known of one checkout: where it is, what it stands on, its
/// last commit, how it stands against the main checkout's branch, its
/// changes, its lock and the sessions in it.
class _WorktreeCard extends StatelessWidget {
  const _WorktreeCard({
    required this.worktree,
    required this.main,
    required this.facts,
    required this.gitFound,
    required this.agents,
    required this.home,
    this.link,
  });

  final Worktree worktree;
  final Worktree main;
  final WorktreeFacts facts;
  final bool gitFound;
  final List<AgentSession> agents;
  final String home;
  final SessionRowLink? link;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final quiet = theme.textTheme.bodySmall?.copyWith(
      color: cardQuietColour(theme),
    );
    final plain = theme.textTheme.bodySmall;
    Widget line(String says, {TextStyle? style}) =>
        Text(says, style: style ?? plain);
    const gap = SizedBox(height: 6);

    // A worktree's commits are counted only against a branch or a commit
    // of the main checkout's, so a base is there whenever they are.
    final base = main.branch ?? main.commit?.substring(0, 7);
    final where = <Widget>[
      line(formatHomePath(worktree.path, home: home), style: quiet),
      if (worktree.isMain) line(words.worktreeCardMain, style: quiet),
      if (worktree.branch case final branch?)
        line(words.worktreeCardBranch(branch))
      else if (worktree.commit case final commit?)
        line(words.worktreeCardDetached(commit.substring(0, 7))),
      if (facts.last case final last?)
        line(
          words.worktreeCardLast(
            last.short,
            last.subject,
            formatAge(words, clock.now().difference(last.at)),
          ),
          style: quiet,
        ),
      if (worktree.touched case final touched?)
        line(
          words.worktreeCardTouched(
            formatAge(words, clock.now().difference(touched)),
          ),
          style: quiet,
        ),
      if (!worktree.isMain &&
          isFreshWorktree(worktree, WindowValues.of(context)))
        line(
          words.worktreeCardFresh(
            formatDuration(
              words,
              WindowValues.of(context).time(WindowNumber.worktreeFreshFor),
            ),
          ),
        ),
    ];
    final commits = facts.commits;
    final changes = facts.changes;
    final flags = worktreeFlags(worktree, facts, agents);
    final flagged = plain?.copyWith(color: cardLabelColour(theme));
    final git = <Widget>[
      if (worktree.missing)
        line(words.worktreeCardMissing, style: flagged)
      else if (!gitFound)
        line(words.worktreeCardNoGit, style: quiet)
      else if (changes == null)
        line(words.worktreeCardAsking, style: quiet)
      else ...[
        if (worktree.isMain)
          ...switch (commits) {
            null => [line(words.worktreeCardNoUpstream, style: quiet)],
            (ahead: 0, behind: 0) => [line(words.worktreeCardInStep)],
            final counts => [
              if (counts.ahead > 0)
                line(words.worktreeCardUnpushed(counts.ahead)),
              if (counts.behind > 0)
                line(words.worktreeCardUnpulled(counts.behind)),
            ],
          }
        else if (commits != null && base != null) ...[
          if (commits.ahead > 0)
            line(
              words.worktreeCardAhead(base, commits.ahead),
              style: flags.ahead ? flagged : null,
            )
          else
            line(
              words.worktreeCardMerged(base),
              style: plain?.copyWith(color: markMoving(theme.brightness)),
            ),
          if (commits.behind > 0)
            line(words.worktreeCardBehind(base, commits.behind), style: quiet),
        ],
        if (facts.operation case final operation?)
          line(
            words.worktreeCardOperation(_operationWord(operation)),
            style: flags.operation ? flagged : null,
          ),
        if (changes.conflicted > 0)
          line(words.worktreeCardConflicts(changes.conflicted), style: flagged),
        if (changes.isClean)
          line(words.worktreeCardClean, style: quiet)
        else if (changes.staged + changes.changed + changes.untracked > 0)
          line(
            words.worktreeCardChanges(
              changes.staged,
              changes.changed,
              changes.untracked,
            ),
            style: flags.changes ? flagged : null,
          ),
      ],
    ];
    final rest = <Widget>[
      if (worktree.locked case final reason?)
        line(
          reason.isEmpty
              ? words.worktreeCardLocked
              : words.worktreeCardLockedWhy(reason),
        ),
      if (agents.isNotEmpty)
        Text.rich(
          sentenceAround(
            words.worktreeCardAgents,
            agents.map(panelLabel).join(', '),
            valueSpan: sessionNamesSpan(
              context,
              [
                for (final agent in agents)
                  (name: panelLabel(agent), id: agent.id, live: true),
              ],
              link: link,
              style: plain,
              key: 'worktree-agent',
            ),
          ),
          style: plain,
        ),
    ];
    return HoverCardSurface(
      children: [
        Text(_name(worktree.path), style: theme.textTheme.titleSmall),
        gap,
        ...where,
        if (git.isNotEmpty) ...[gap, ...git],
        if (rest.isNotEmpty) ...[gap, ...rest],
      ],
    );
  }
}
