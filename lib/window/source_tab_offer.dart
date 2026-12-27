import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../app/action_log.dart';
import '../app/app_controller.dart';
import '../changes/lost_comments.dart';
import '../console/project_history.dart';
import '../l10n/app_localizations.dart';
import '../project/git_presence.dart';
import '../project/repository_start.dart';
import '../project/worktree_facts.dart';
import '../tracker/tracker_book.dart';
import 'shown_project.dart';
import 'tab_offer.dart';

/// The Git tab of a project outside git, in place of its blocks: that there
/// is no repository, and the button that makes one ([startRepository]). By
/// the owner's word of 2026-12-27, «тоже самое надо сделать с вкладкой Git»
/// (task 593). Where none is to be made it says why, and with no session's
/// console in the centre it says that alone.
class SourceTabOffer extends StatelessWidget {
  const SourceTabOffer({
    super.key,
    required this.shown,
    required this.controller,
    required this.tracker,
    required this.repository,
    this.findGit = _findGitHere,
    this.runner = gitRunner,
  });

  final ShownProject shown;

  /// Whose sessions the comments never sent are looked for by.
  final AppController controller;

  /// Where a project's own folders end ([TrackerBook.canKeep]), and the
  /// comments never sent.
  final TrackerBook tracker;

  /// Told once the repository is made.
  final GitPresence repository;

  final String? Function() findGit;
  final GitRunner Function(String git) runner;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: shown,
    builder: (context, _) => switch (shown.project) {
      null => TabOfferSaid(title: AppLocalizations.of(context)!.blockNoConsole),
      final project => _Offer(
        key: ValueKey(project),
        project: project,
        tab: this,
      ),
    },
  );
}

String? _findGitHere() => findGit();

class _Offer extends StatefulWidget {
  const _Offer({super.key, required this.project, required this.tab});

  final String project;
  final SourceTabOffer tab;

  @override
  State<_Offer> createState() => _OfferState();
}

class _OfferState extends State<_Offer> {
  /// Looked for as the tab is opened and again at the press.
  late String? _git = widget.tab.findGit();
  bool _starting = false;

  /// Why the last start was refused, until the next press.
  RepositoryRefusal? _refusal;

  /// The way to the comments never sent: the Changes block, which has it
  /// too, does not stand here.
  late final _lost = LostComments(widget.tab.tracker.lostComments);

  @override
  void dispose() {
    _lost.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    if (_starting) return;
    final repository = widget.tab.repository;
    final git = _git = widget.tab.findGit();
    setState(() {
      _refusal = null;
      _starting = git != null;
    });
    if (git == null) return;
    final refusal = await startRepository(
      widget.project,
      widget.tab.runner(git),
    );
    // The blocks take the place of this at once.
    repository.again();
    if (!mounted) return;
    setState(() {
      _starting = false;
      _refusal = refusal;
    });
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_lost, widget.tab.controller]),
    builder: (context, _) {
      final words = AppLocalizations.of(context)!;
      _lost.look(projectOf(widget.project), [
        for (final session in widget.tab.controller.agentRows)
          ?session.changesKey,
      ]);
      return TabOfferSaid(
        title: words.repositoryNone,
        children: [
          if (!widget.tab.tracker.canKeep(widget.project))
            TabOfferLine(
              projectOf(widget.project) == '/'
                  ? words.repositoryNotAtRoot
                  : words.repositoryNotAtHome,
            )
          else ...[
            TabOfferLine(words.repositoryNoneWhat),
            const SizedBox(height: 14),
            FilledButton.tonal(
              key: const Key('source-tab-start'),
              style: tabOfferButton(context),
              onPressed: _git == null || _starting
                  ? null
                  : acted(
                      const Act(OwnerAction.repositoryStart),
                      () => unawaited(_start()),
                    ),
              child: Text(words.repositoryStart),
            ),
            if (_git == null)
              TabOfferLine(words.repositoryNoGit)
            else if (_refusal case (:final said))
              TabOfferLine(
                words.repositoryStartFailed(said ?? words.repositoryNoFolder),
                key: const Key('source-tab-refused'),
                failed: true,
              ),
          ],
          if (_lost.count > 0) ...[
            const SizedBox(height: 14),
            TextButton(
              key: const Key('source-tab-lost-comments'),
              style: tabOfferButton(context),
              onPressed: acted(
                const Act(OwnerAction.itemOpen, what: ActOf.lineComments),
                () => unawaited(_lost.show(context)),
              ),
              child: Text(words.lineCommentsLost(_lost.count)),
            ),
          ],
        ],
      );
    },
  );
}
