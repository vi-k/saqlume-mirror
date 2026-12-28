import 'package:material_ui/material_ui.dart';

import '../../app/action_log.dart';
import '../../core/model/shortcut.dart';
import '../../core/model/window_values.dart';
import '../../l10n/app_localizations.dart';
import '../../project/worktree_list.dart' show RepoHost;
import '../../shared/folder_labels.dart';
import '../../shared/section_page.dart';
import 'project_short_name.dart' show projectPageLinkRoom;

/// The page of a project in the centre (task 41): its name with a button for
/// a new session in it, its [shortName], where it is, with links there, and
/// [cards], those of its tracker (task 533). The first of the page's tabs; its
/// tasks in progress and how the work of its tracker goes stand on two of
/// their own (task 532). Its sessions, tasks, git and files are the right
/// panel's.
class ProjectPage extends StatelessWidget {
  const ProjectPage({
    super.key,
    required this.name,
    required this.folder,
    this.onNewSession,
    this.shortName,
    this.onReveal,
    this.onEditor,
    this.editorName,
    this.repo,
    this.onOpenRepo,
    this.cards,
  });

  /// The project's name, its folder's last part: the page's heading.
  final String name;

  /// Where the project is, as the panel writes a folder (`~/…`).
  final String folder;

  /// A new session in the project's folder; null hides the button.
  final VoidCallback? onNewSession;

  /// What stands right under the name.
  final Widget? shortName;

  /// Shows the folder in the Finder; null hides the link.
  final VoidCallback? onReveal;

  /// Opens the folder in a code editor, null with none on this computer, and
  /// the editor it opens with, null when the owner is asked: «добавь кнопку
  /// открытия проекта в редакторе» (the owner, 2026-12-26).
  final VoidCallback? onEditor;
  final String? editorName;

  /// Who keeps the project's repository on the web, null for no one the app
  /// knows, and what opens its page there.
  final RepoHost? repo;
  final VoidCallback? onOpenRepo;

  /// What stands under the links.
  final Widget? cards;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    return SectionPage(
      key: ValueKey('project-page:$folder'),
      title: name,
      trailing: onNewSession == null
          ? null
          : FilledButton.tonalIcon(
              key: const Key('project-page-new-session'),
              onPressed: acted(
                const Act(OwnerAction.sessionNew, place: ActOf.project),
                onNewSession,
              ),
              icon: const Icon(Icons.add, size: 18),
              label: Text(words.projectPageNewSession),
            ),
      under: shortName,
      children: [
        SelectableText(
          folder,
          maxLines: 1,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        if (onReveal != null || onEditor != null || repo != null) ...[
          const SizedBox(height: 4),
          // The words of the first link under the folder's, its button's
          // room to the left of them.
          Transform.translate(
            offset: const Offset(-projectPageLinkRoom, 0),
            child: Wrap(
              spacing: 4,
              children: [
                if (onReveal != null)
                  _link(
                    const Key('project-page-reveal'),
                    Icons.folder_open,
                    // The page's folder is the centre's, and the keys open
                    // it (task 595).
                    revealFolderLabel(
                      words,
                      keys: WindowValues.of(context)
                          .keys(WindowAction.revealFolder),
                    ),
                    acted(
                      const Act(OwnerAction.folderReveal, place: ActOf.project),
                      onReveal,
                    ),
                  ),
                if (onEditor != null)
                  _link(
                    const Key('project-page-editor'),
                    Icons.code,
                    openInEditorLabel(
                      words,
                      editorName,
                      keys: WindowValues.of(context)
                          .keys(WindowAction.openInEditor),
                    ),
                    acted(
                      const Act(OwnerAction.folderEdit, place: ActOf.project),
                      onEditor,
                    ),
                  ),
                if (repo case final repo?)
                  _link(
                    const Key('project-page-repo'),
                    Icons.public,
                    switch (repo) {
                      RepoHost.gitHub => words.gitCardOpenOnGitHub,
                      RepoHost.gitLab => words.gitCardOpenOnGitLab,
                    },
                    acted(
                      const Act(
                        OwnerAction.webOpen,
                        what: ActOf.project,
                        place: ActOf.project,
                      ),
                      onOpenRepo,
                    ),
                  ),
              ],
            ),
          ),
        ],
        if (cards case final cards?) ...[const SizedBox(height: 12), cards],
      ],
    );
  }

  static Widget _link(
    Key key,
    IconData icon,
    String label,
    VoidCallback? onPressed,
  ) => TextButton.icon(
    key: key,
    style: TextButton.styleFrom(
      visualDensity: VisualDensity.compact,
      padding: const EdgeInsets.symmetric(horizontal: projectPageLinkRoom),
    ),
    onPressed: onPressed,
    icon: Icon(icon, size: 16),
    label: Text(label),
  );
}
