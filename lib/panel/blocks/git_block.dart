import 'dart:async';
import 'dart:io' show Platform;

import 'package:clock/clock.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/action_log.dart';
import '../../app/app_controller.dart';
import '../../app/formatting.dart';
import '../../core/model/agent_session.dart';
import '../../core/model/window_values.dart';
import '../../l10n/app_localizations.dart';
import '../../project/commit_pulls.dart';
import '../../project/git_watch.dart';
import '../../project/worktree_facts.dart';
import '../../project/worktree_list.dart';
import '../../window/shown_project.dart';
import '../block_fold.dart';
import '../compact_block.dart';
import '../hover_card.dart';
import '../lazy_tail.dart';
import 'agent_marks.dart';
import 'agents_block.dart' show markMoving;

/// The gap between the paragraphs of a commit's message in its card, and of
/// the owner's message under a console, as a share of the line. A third: half
/// a line read too wide, «расстояние между абзацами можно сделать меньше. если
/// оно такое же, как в коммитах, то заодно и в коммитах уменьшить» (the
/// owner, 2026-11-07).
const gitCardParagraphGap = 1 / 3;

/// [text] that does not break across lines: a number with its words, a date.
String _whole(String text) => text.replaceAll(' ', '\u00a0');

/// Where the session of the console in the centre works: its row's folder
/// when the helper has one for the console's job, otherwise the folder the
/// console read; null with no console of a project.
String? gitFolderOf(ShownProject shown, List<AgentSession> rows, String home) {
  if (shown.project == null) return null;
  final job = shown.job;
  if (job != null) {
    for (final session in rows) {
      if (session.jobId != job || session.parentSessionId != null) continue;
      if (session.cwd case final cwd?) {
        return cwd == '~' || cwd.startsWith('~/')
            ? '$home${cwd.substring(1)}'
            : cwd;
      }
    }
  }
  return shown.folder ?? shown.project;
}

/// Whether [git] knows a main checkout beside the one the session in the
/// centre works in ([GitWatch.mainBeside]): it follows the session's folder
/// ([gitFolderOf]) as the blocks do, and is asked.
bool mainFilesBeside(
  GitWatch git,
  ShownProject shown,
  AppController controller,
) {
  git.follow(
    gitFolderOf(
      shown,
      controller.agentRows,
      Platform.environment['HOME'] ?? '',
    ),
  );
  return git.mainBeside != null;
}

/// What [gitFolderOf] reads of [rows], whichever console is shown: the
/// folder of each session with one.
List<Object?> gitFolderRows(List<AgentSession> rows) => [
  for (final session in rows)
    if (session.jobId case final job? when session.parentSessionId == null)
      (job, session.cwd),
];

/// The checkout the session of the console in the centre is in, in depth:
/// its branch, how that stands against the main checkout's branch and its
/// upstream, what git is in the middle of, the project's stash and the
/// branch's commits, all of them, a page read at a time as the list nears
/// its end ([GitWatch.moreCommits], [LazyTail]). The changed paths are a
/// block of their own: [ChangesBlock].
///
/// The folder is the session's as the helper says it ([AgentSession.cwd] of
/// the row of the console's job): after `EnterWorktree` it is the
/// worktree's. Until the helper knows the session, the console's own folder
/// ([ShownProject.folder]). See
/// `docs/records/2026-11-06-git-block-design.md`.
///
/// The block keeps its own [GitWatch], which asks git only while the block
/// is there, unless the window hands it its own ([shared]).
class GitBlock extends StatefulWidget {
  const GitBlock({
    super.key,
    required this.shown,
    required this.sessions,
    required this.home,
    this.onHover,
    this.cardFor,
    this.onCardChanged,
    this.onOpenUrl,
    this.watch,
    this.shared,
    this.pulls,
  });

  /// Whose console is in the centre, and its folder and job.
  final ShownProject shown;

  /// The helper's rows: the one of the console's job says where its session
  /// works now.
  final List<AgentSession> sessions;

  /// The owner's home, what a session's folder given as `~/…` stands for.
  final String home;

  /// The panel's card beside a row, as the Worktree block's.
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

  /// A page in the browser: a commit's on GitHub or GitLab.
  final void Function(String url)? onOpenUrl;

  /// Makes the block's watch; the window's own by default, a double in the
  /// tests.
  final GitWatch Function()? watch;

  /// A watch the window owns and keeps: the block follows with it and reads
  /// it, and neither makes nor disposes one, so that the number on the
  /// Source Control button and the block read the same facts. With none, the
  /// block makes its own by [watch].
  final GitWatch? shared;

  /// Asks which pull request a commit came in by, when its card has been
  /// open [pullAskDelay]; none asks nothing.
  final CommitPulls? pulls;

  @override
  State<GitBlock> createState() => _GitBlockState();
}

class _GitBlockState extends State<GitBlock> {
  late final GitWatch _watch = widget.shared ?? (widget.watch ?? GitWatch.new)()
    ..addListener(_answered);

  void _answered() {
    if (widget.cardFor?.startsWith('git:') == true) {
      widget.onCardChanged?.call();
    }
  }

  /// The hash a commit's card copied last, for a moment: its button wears
  /// a tick meanwhile, as a [CopyButton] does.
  final _copied = ValueNotifier<String?>(null);
  Timer? _copiedFades;

  @override
  void dispose() {
    _watch.removeListener(_answered);
    if (widget.shared == null) _watch.dispose();
    _copiedFades?.cancel();
    _copied.dispose();
    super.dispose();
  }

  Future<void> _copy(String hash) async {
    await Clipboard.setData(ClipboardData(text: hash));
    if (!mounted) return;
    _copiedFades?.cancel();
    _copied.value = hash;
    _copiedFades = Timer(const Duration(milliseconds: 1500), () {
      if (mounted) _copied.value = null;
    });
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([widget.shown, _watch]),
    builder: (context, _) {
      // Told while building: [GitWatch.follow] reads the files at once and
      // tells nobody until git answers.
      _watch.follow(gitFolderOf(widget.shown, widget.sessions, widget.home));
      return _block(context);
    },
  );

  Widget _block(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final folder = _watch.folder;
    if (folder == null) {
      return CompactBlock(
        title: words.blockGit,
        empty: words.blockNoConsole,
        rows: const [],
      );
    }
    final checkout = _watch.checkout;
    final main = _watch.main;
    if (checkout == null || main == null) {
      return CompactBlock(
        title: words.blockGit,
        empty: words.worktreesNotGit(_name(folder)),
        rows: const [],
      );
    }
    final theme = Theme.of(context);
    final facts = _watch.facts;
    final loud = loudIn(theme, theme.textTheme.bodySmall, null);
    final quiet = quietIn(theme, theme.textTheme.bodySmall, null);
    final flagged = loud?.copyWith(color: flaggedColour(theme));
    final conflicts =
        facts.status?.where((entry) => entry.conflicted).length ?? 0;
    return CompactBlock(
      // The main checkout's name is the project's, and by the project's
      // console that is the console's to say: see [BlockNamesProject]. A
      // worktree's name says which of them the session works in.
      title: checkout.path == main.path && !BlockNamesProject.of(context)
          ? words.blockGit
          : words.gitBlockTitle(_name(checkout.path)),
      empty: '',
      rows: [
        _branchRow(context, checkout, facts, loud, quiet),
        ?_againstRow(context, checkout, main, facts, loud, quiet),
        if (facts.operation case final operation?)
          CompactRow(
            key: const ValueKey('git-operation'),
            label: switch (facts.step) {
              (:final done, :final all) =>
                '${operationWord(operation)} $done/$all',
              null => operationWord(operation),
            },
            markColumn: false,
            trailing: conflicts > 0
                ? Text(words.gitBlockConflicts(conflicts), style: flagged)
                : null,
            flagged: true,
            lit: widget.cardFor == 'git:operation',
            onHover: _hover(
              'git:operation',
              (context) => _OperationCard(
                operation: operation,
                step: facts.step,
                conflicts: conflicts,
              ),
            ),
          )
        else if (conflicts > 0)
          CompactRow(
            key: const ValueKey('git-conflicts'),
            label: words.gitBlockConflicts(conflicts),
            markColumn: false,
            flagged: true,
          ),
        if (!_watch.gitFound)
          CompactRow(
            key: const ValueKey('git-no-git'),
            label: words.worktreeCardNoGit,
            markColumn: false,
            dimmed: true,
            wraps: true,
          ),
        // Over the commits, which have no end.
        if (facts.stash > 0)
          CompactRow(
            key: const ValueKey('git-stash'),
            label: words.gitBlockStash(facts.stash),
            markColumn: false,
            dimmed: true,
            startsGroup: true,
          ),
        if (_watch.gitFound) ..._commitRows(context, facts.commits, facts.page),
      ],
      // In the rows' window, which is what scrolls them.
      tail: switch (facts.commits) {
        final commits? when _watch.gitFound && !facts.allCommits => LazyTail(
          length: commits.length,
          onNear: _watch.moreCommits,
        ),
        _ => null,
      },
    );
  }

  /// The branch, or the commit of a detached head, and the upstream's
  /// counts at its end.
  CompactRow _branchRow(
    BuildContext context,
    Worktree checkout,
    GitFacts facts,
    TextStyle? loud,
    TextStyle? quiet,
  ) {
    final words = AppLocalizations.of(context)!;
    final upstream = facts.upstream;
    return CompactRow(
      key: const ValueKey('git-branch'),
      label:
          checkout.branch ??
          checkout.commit?.substring(0, 7) ??
          words.gitBlockNoBranch,
      markColumn: false,
      lit: widget.cardFor == 'git:branch',
      onHover: _hover(
        'git:branch',
        (context) => _BranchCard(
          checkout: checkout,
          main: _watch.main ?? checkout,
          facts: _watch.facts,
          home: widget.home,
        ),
      ),
      trailing: switch (upstream) {
        null || (ahead: 0, behind: 0) => null,
        (:final ahead, :final behind) => Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 6,
          children: [
            if (ahead > 0) Text('↑$ahead', style: loud),
            if (behind > 0) Text('↓$behind', style: quiet),
          ],
        ),
      },
    );
  }

  /// A worktree's own commits against the main checkout's branch, and how
  /// far that has gone on since: `+1 −3`, or «merged» in the green of the
  /// Worktree block. None for the main checkout, and before git answered.
  CompactRow? _againstRow(
    BuildContext context,
    Worktree checkout,
    Worktree main,
    GitFacts facts,
    TextStyle? loud,
    TextStyle? quiet,
  ) {
    final words = AppLocalizations.of(context)!;
    final base = main.branch ?? main.commit?.substring(0, 7);
    final counts = facts.base;
    if (checkout.isMain || base == null || counts == null) return null;
    final theme = Theme.of(context);
    return CompactRow(
      key: const ValueKey('git-against'),
      label: words.gitBlockAgainst(base),
      markColumn: false,
      dimmed: true,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 6,
        children: [
          if (counts.ahead > 0)
            Text('+${counts.ahead}', style: loud)
          else
            Text(
              words.worktreeMerged,
              style: loud?.copyWith(color: markMoving(theme.brightness)),
            ),
          if (counts.behind > 0) Text('−${counts.behind}', style: quiet),
        ],
      ),
    );
  }

  List<CompactRow> _commitRows(
    BuildContext context,
    List<GitCommit>? commits,
    RepoPage? page,
  ) {
    final words = AppLocalizations.of(context)!;
    if (commits == null) return const [];
    return [
      CompactRow(
        key: const ValueKey('git-commits'),
        label: commits.isEmpty
            ? words.gitBlockNoCommits
            : words.gitBlockCommits,
        markColumn: false,
        dimmed: commits.isEmpty,
        startsGroup: true,
      ),
      for (final commit in commits)
        CompactRow(
          key: ValueKey('git-commit-${commit.hash}'),
          // The subject alone, the whole width: the hash and the age are
          // the card's (the owner's word of 2026-11-06).
          label: commit.subject,
          small: true,
          markColumn: false,
          lit: widget.cardFor == 'git:commit:${commit.hash}',
          onHover: _hover(
            'git:commit:${commit.hash}',
            (context) => _CommitCard(
              commit: commit,
              page: page,
              pulls: widget.pulls,
              onOpenUrl: widget.onOpenUrl,
            ),
            _commitActions(commit, page),
          ),
        ),
    ];
  }

  /// The buttons of a commit's card, along its edge as every card of the
  /// panel has them (the owner's word of 2026-11-09, «копирование в хэш
  /// и открыть в GitHub сделать кнопками карточки (сбоку)»): one copies
  /// the whole hash, one opens the commit's page where [page] is. The pull
  /// requests the commit is in are lines of the card itself ([_PullLine]).
  RowCardActions _commitActions(GitCommit commit, RepoPage? page) =>
      RowCardActions((context) {
        final words = AppLocalizations.of(context)!;
        final inCard = Theme.of(context).colorScheme.onSurfaceVariant;
        final open = widget.onOpenUrl;
        return [
          RowAction.sign(
            key: Key('copy:${commit.hash}'),
            sign: ValueListenableBuilder(
              valueListenable: _copied,
              builder: (context, copied, _) => AgentMark(
                copied == commit.hash ? AgentSign.tick : AgentSign.copy,
                color: inCard,
              ),
            ),
            tooltip: words.gitCardCopyHash,
            act: const Act(OwnerAction.copyPress, what: ActOf.commit),
            onPressed: () => unawaited(_copy(commit.hash)),
          ),
          if (page != null && open != null)
            RowAction.sign(
              key: Key('page:${commit.hash}'),
              sign: AgentMark(AgentSign.globe, color: inCard),
              tooltip: switch (page.host) {
                RepoHost.gitHub => words.gitCardOpenOnGitHub,
                RepoHost.gitLab => words.gitCardOpenOnGitLab,
              },
              act: const Act(OwnerAction.webOpen, what: ActOf.commit),
              onPressed: () => open(commitPage(page, commit.hash)),
            ),
        ];
      });

  void Function(bool inside, Rect row)? _hover(
    String id,
    WidgetBuilder card, [
    RowCardActions? actions,
  ]) {
    final hover = widget.onHover;
    if (hover == null) return null;
    return (inside, row) => hover(
      inside ? id : null,
      row,
      inside ? card : null,
      inside ? actions : null,
    );
  }
}

/// The last part of [path]: the name a checkout goes by.
String _name(String path) {
  final parts = path.split('/').where((part) => part.isNotEmpty);
  return parts.isEmpty ? path : parts.last;
}

/// What git calls [operation]: its own word, in either language.
String operationWord(WorktreeOperation operation) => switch (operation) {
  WorktreeOperation.rebase => 'rebase',
  WorktreeOperation.merge => 'merge',
  WorktreeOperation.cherryPick => 'cherry-pick',
  WorktreeOperation.revert => 'revert',
  WorktreeOperation.bisect => 'bisect',
};

/// The checkout under the pointer on its branch: where it is, what it
/// stands on, and how that stands against the main checkout's branch and
/// the upstream.
class _BranchCard extends StatelessWidget {
  const _BranchCard({
    required this.checkout,
    required this.main,
    required this.facts,
    required this.home,
  });

  final Worktree checkout;
  final Worktree main;
  final GitFacts facts;
  final String home;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final plain = theme.textTheme.bodySmall;
    final quiet = plain?.copyWith(color: cardQuietColour(theme));
    final base = main.branch ?? main.commit?.substring(0, 7);
    final against = facts.base;
    return HoverCardSurface(
      children: [
        Text(_name(checkout.path), style: theme.textTheme.titleSmall),
        const SizedBox(height: 6),
        Text(formatHomePath(checkout.path, home: home), style: quiet),
        if (checkout.isMain) Text(words.worktreeCardMain, style: quiet),
        if (checkout.branch case final branch?)
          Text(words.worktreeCardBranch(branch), style: plain)
        else if (checkout.commit case final commit?)
          Text(
            words.worktreeCardDetached(commit.substring(0, 7)),
            style: plain,
          ),
        if (!checkout.isMain && against != null && base != null) ...[
          if (against.ahead > 0)
            Text(words.worktreeCardAhead(base, against.ahead), style: plain)
          else
            Text(
              words.worktreeCardMerged(base),
              style: plain?.copyWith(color: markMoving(theme.brightness)),
            ),
          if (against.behind > 0)
            Text(words.worktreeCardBehind(base, against.behind), style: quiet),
        ],
        ...switch (facts.upstream) {
          null => [Text(words.worktreeCardNoUpstream, style: quiet)],
          (ahead: 0, behind: 0) => [
            Text(words.worktreeCardInStep, style: plain),
          ],
          (:final ahead, :final behind) => [
            if (ahead > 0)
              Text(words.worktreeCardUnpushed(ahead), style: plain),
            if (behind > 0)
              Text(words.worktreeCardUnpulled(behind), style: plain),
          ],
        },
      ],
    );
  }
}

/// What git is in the middle of, how far a rebase has gone, and the
/// conflicts it stopped on.
class _OperationCard extends StatelessWidget {
  const _OperationCard({
    required this.operation,
    required this.step,
    required this.conflicts,
  });

  final WorktreeOperation operation;
  final ({int done, int all})? step;
  final int conflicts;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final plain = theme.textTheme.bodySmall;
    return HoverCardSurface(
      children: [
        Text(
          words.worktreeCardOperation(operationWord(operation)),
          style: plain,
        ),
        if (step case (:final done, :final all))
          Text(words.gitCardStep(done, all), style: plain),
        if (conflicts > 0)
          Text(
            words.worktreeCardConflicts(conflicts),
            style: plain?.copyWith(color: cardLabelColour(theme)),
          ),
      ],
    );
  }
}

/// One commit, laid out as the code editor's card of a commit is (the
/// owner's word of 2026-11-06, «посмотри, как карточки коммита выглядит в
/// vscode»): its short hash first (his word of 2026-11-09, «сам хэш сделать
/// первой строке в карточке»), who made it and when, its co-authors, its
/// whole message, what it changed, and the branches and tags on it. Its
/// buttons stand along its edge ([_GitBlockState._commitActions]).
///
/// Open [pullAskDelay], it asks [pulls] which pull request it came in by,
/// and shows the one named under the date.
class _CommitCard extends StatefulWidget {
  const _CommitCard({
    required this.commit,
    this.page,
    this.pulls,
    this.onOpenUrl,
  });

  final GitCommit commit;
  final RepoPage? page;
  final CommitPulls? pulls;

  /// Opens a pull request's page; none leaves its line a line.
  final void Function(String url)? onOpenUrl;

  @override
  State<_CommitCard> createState() => _CommitCardState();
}

/// How long a commit's card stays open before it asks for its pull request:
/// a card the pointer only passes over asks nothing (the owner's word of
/// 2026-11-09, «с задержкой только наверное?»).
const pullAskDelay = Duration(milliseconds: 400);

class _CommitCardState extends State<_CommitCard> {
  Timer? _ask;

  @override
  void initState() {
    super.initState();
    _askSoon();
  }

  @override
  void didUpdateWidget(_CommitCard old) {
    super.didUpdateWidget(old);
    if (old.commit.hash != widget.commit.hash ||
        old.page != widget.page ||
        old.pulls != widget.pulls) {
      _ask?.cancel();
      _askSoon();
    }
  }

  void _askSoon() {
    final (page, pulls, hash) = (widget.page, widget.pulls, widget.commit.hash);
    if (page == null || pulls == null || pulls.knows(page, hash)) return;
    _ask = Timer(pullAskDelay, () => unawaited(pulls.ask(page, hash)));
  }

  @override
  void dispose() {
    _ask?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final commit = widget.commit;
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final plain = theme.textTheme.bodySmall;
    final quiet = plain?.copyWith(color: cardQuietColour(theme));
    final name = plain?.copyWith(fontWeight: FontWeight.w600);
    final iconSize = (plain?.fontSize ?? 12) + 2;
    final iconColour = cardQuietColour(theme);
    // The panel's own signs, not Material's glyphs: the app wears none of
    // those. The time goes without: the panel's clock means stale data.
    Widget icon(AgentSign sign) => Padding(
      padding: const EdgeInsets.only(right: 4),
      child: AgentMark(sign, size: iconSize, color: iconColour),
    );
    final stat = commit.stat;
    final when = commit.at;
    final body = unwrapMessage(withoutCoAuthors(commit.body));
    return HoverCardSurface(
      children: [
        // Who made it, its short hash across from the name at the right
        // edge; under the names, with nothing between, the day and the time,
        // and at the right how long ago, without «ago» (the owner's word of
        // 2026-11-09: «сделай хэш напротив имени, прижатым вправо. время -
        // строкой ниже, без пробела: сначала дата без скобок затем время без
        // "назад", прижатое вправо»).
        Row(
          children: [
            icon(AgentSign.person),
            Expanded(
              child: Text(
                commit.author,
                style: name,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 8),
            icon(AgentSign.commit),
            Text(commit.short, style: quiet),
          ],
        ),
        // The co-authors right under the author, the time below them all
        // (the owner's word of 2026-11-09, «пусть соавтор будет рядом
        // с автором, а время ниже»).
        for (final coAuthor in coAuthorsOf(commit.body))
          Row(
            children: [
              icon(AgentSign.person),
              Flexible(
                child: Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(text: coAuthor, style: name),
                      TextSpan(
                        text: ' ${words.gitCardCoAuthor}',
                        style: quiet?.copyWith(fontStyle: FontStyle.italic),
                      ),
                    ],
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        // The date at the card's left edge, under the signs: «прижми дату
        // влево» (the owner, 2026-11-09).
        Row(
          children: [
            Expanded(
              child: Text(
                DateFormat.yMMMMd(words.localeName)
                    .add_Hm()
                    .format(when.toLocal()),
                style: quiet,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 8),
            Text(
              formatDuration(words, clock.now().difference(when)),
              style: quiet,
            ),
          ],
        ),
        // The pull requests the commit is in, once the host has answered: a
        // line each, the full words under the pointer and a press opening
        // it, and a line saying so when there is none (the owner's word of
        // 2026-11-09, «давай несколько. при наведении - полный текст в
        // тултипе. и открывать ко клику на нём. т.е. без кнопок. если нет
        // PR/MR - писать об этом»).
        if ((widget.page, widget.pulls) case (final page?, final pulls?))
          ValueListenableBuilder(
            valueListenable: pulls.of(page, commit.hash),
            builder: (context, found, _) {
              final sign = icon(AgentSign.pullRequest);
              final italic = quiet?.copyWith(fontStyle: FontStyle.italic);
              return switch (found) {
                null => const SizedBox.shrink(),
                [] => Row(
                  children: [
                    sign,
                    Flexible(
                      child: Text(switch (page.host) {
                        RepoHost.gitHub => words.gitPullsNone,
                        RepoHost.gitLab => words.gitMergesNone,
                      }, style: italic),
                    ),
                  ],
                ),
                final found => Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final pull in found.take(pullLinesMost))
                      _PullLine(
                        pull: pull,
                        host: page.host,
                        sign: sign,
                        plain: plain,
                        quiet: quiet,
                        italic: italic,
                        onOpen: widget.onOpenUrl,
                      ),
                    if (found.length > pullLinesMost)
                      Padding(
                        padding: EdgeInsetsDirectional.only(
                          start: iconSize + 4,
                        ),
                        child: Text(
                          words.gitPullsMore(found.length - pullLinesMost),
                          style: italic,
                        ),
                      ),
                  ],
                ),
              };
            },
          ),
        // The whole message as its author wrote it; a long one is cut rather
        // than let run past the screen. Paragraphs stand apart by half a
        // line, not the blank line git keeps between them: «сделай отступ
        // вместо пустой строки» (the owner, 2026-11-06). The gap is the
        // blank line itself, in a type half the size. It stands in a frame
        // of the panel's rule, and the parts of the card have no line
        // between them (his word of 2026-11-09, «пусть описание коммита
        // будет в рамке. линии разделения убери»).
        _MessageFrame(
          child: Text.rich(
            TextSpan(
              children: [
                for (final (index, paragraph) in [
                  commit.subject,
                  if (body.isNotEmpty) ...body.split('\n\n'),
                ].indexed) ...[
                  if (index > 0) ...[
                    const TextSpan(text: '\n'),
                    TextSpan(
                      text: '\n',
                      style: TextStyle(
                        fontSize: (plain?.fontSize ?? 12) * gitCardParagraphGap,
                      ),
                    ),
                  ],
                  TextSpan(text: paragraph),
                ],
              ],
            ),
            style: plain,
            maxLines: WindowValues.of(context)[WindowNumber.commitLines],
            overflow: TextOverflow.ellipsis,
          ),
        ),
        // What git --shortstat says, in the owner's language, a line each
        // with nothing between them (his word of 2026-11-09, «строки
        // изменений пусть будут каждая отдельной строкой без пробела между
        // ними»): the files quiet, what was added in green, what was taken
        // away in red. A number stays with its words: «не разрывай» (the
        // owner, 2026-11-06).
        if (stat != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _whole(words.gitCardFilesChanged(stat.files)),
                  style: quiet,
                ),
                if (stat.insertions > 0)
                  Text(
                    _whole(words.gitCardInsertions(stat.insertions)),
                    style: plain?.copyWith(color: markMoving(theme.brightness)),
                  ),
                if (stat.deletions > 0)
                  Text(
                    _whole(words.gitCardDeletions(stat.deletions)),
                    style: plain?.copyWith(color: theme.colorScheme.error),
                  ),
              ],
            ),
          ),
        if (commit.refs.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Wrap(
              spacing: 8,
              runSpacing: 2,
              children: [
                for (final ref in commit.refs)
                  _RefChip(ref: ref, style: quiet, iconSize: iconSize),
              ],
            ),
          ),
      ],
    );
  }
}

/// A commit's message in a frame of the panel's rule, with its corners
/// eased as the card's buttons have theirs.
class _MessageFrame extends StatelessWidget {
  const _MessageFrame({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    margin: const EdgeInsets.only(top: 6),
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
    decoration: BoxDecoration(
      border: Border.all(color: panelRule(Theme.of(context))),
      borderRadius: BorderRadius.circular(6),
    ),
    child: child,
  );
}

/// A branch or a tag on a commit: its sign and its name, on no ground of
/// its own (the owner's word of 2026-11-09, «worktree пусть будут без
/// фона»).
class _RefChip extends StatelessWidget {
  const _RefChip({required this.ref, this.style, required this.iconSize});

  final GitRef ref;
  final TextStyle? style;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        AgentMark(
          ref.tag ? AgentSign.tag : AgentSign.branch,
          size: iconSize,
          color: cardQuietColour(theme),
        ),
        const SizedBox(width: 3),
        Flexible(
          child: Text(ref.name, style: style, overflow: TextOverflow.ellipsis),
        ),
      ],
    );
  }
}

/// The most pull requests a commit's card lists; the rest are a count.
const pullLinesMost = 3;

/// One pull request in a commit's card: its number, title and state in two
/// lines at most, the whole of them in a tooltip, its page on a press.
class _PullLine extends StatelessWidget {
  const _PullLine({
    required this.pull,
    required this.host,
    required this.sign,
    required this.plain,
    required this.quiet,
    required this.italic,
    required this.onOpen,
  });

  final CommitPull pull;
  final RepoHost host;
  final Widget sign;
  final TextStyle? plain;
  final TextStyle? quiet;
  final TextStyle? italic;
  final void Function(String url)? onOpen;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    // GitLab numbers its merge requests with «!».
    final number = switch (host) {
      RepoHost.gitHub => '#${pull.number}',
      RepoHost.gitLab => '!${pull.number}',
    };
    final state = pullStateWord(words, pull.state);
    final line = Row(
      // The sign by the first of the two lines.
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        sign,
        Flexible(
          child: Text.rich(
            TextSpan(
              children: [
                TextSpan(text: '$number ', style: quiet),
                TextSpan(text: pull.title, style: plain),
                TextSpan(text: ' $state', style: italic),
              ],
            ),
            // Two lines: in one, a title in a narrow card is gone behind
            // the number (the owner's word of 2026-11-09, «давай текст в две
            // строки, а то сейчас вообще ничего не видно»).
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
    final open = onOpen;
    return Tooltip(
      key: ValueKey('pull:${pull.url}'),
      message: '$number ${pull.title} ($state)',
      child: open == null
          ? line
          : MouseRegion(
              cursor: SystemMouseCursors.click,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: acted(
                  const Act(OwnerAction.webOpen, what: ActOf.pullRequest),
                  () => open(pull.url),
                ),
                // The hand over the words too: a card's words can be
                // selected, and wear the text cursor of their own.
                child: linkCursor(line),
              ),
            ),
    );
  }
}

/// Where a pull request stands, in a word of the card.
String pullStateWord(AppLocalizations words, PullState state) =>
    switch (state) {
      PullState.open => words.gitPullOpen,
      PullState.draft => words.gitPullDraft,
      PullState.merged => words.gitPullMerged,
      PullState.closed => words.gitPullClosed,
    };
