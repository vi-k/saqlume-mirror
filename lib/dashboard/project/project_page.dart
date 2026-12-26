import 'package:material_ui/material_ui.dart';

import '../../app/action_log.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/section_page.dart';

/// The page of a project in the centre (task 41): its name with a button for
/// a new session in it, and where it is. The first of the page's tabs; its
/// tasks in progress and how the work of its tracker goes stand on two of
/// their own (task 532). Its sessions, To Do, git and files are the right
/// panel's.
class ProjectPage extends StatelessWidget {
  const ProjectPage({
    super.key,
    required this.name,
    required this.folder,
    this.onNewSession,
  });

  /// The project's name, its folder's last part: the page's heading.
  final String name;

  /// Where the project is, as the panel writes a folder (`~/…`).
  final String folder;

  /// A new session in the project's folder; null hides the button.
  final VoidCallback? onNewSession;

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
      children: [
        SelectableText(
          folder,
          maxLines: 1,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}
