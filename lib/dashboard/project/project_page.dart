import 'package:material_ui/material_ui.dart';

import '../../l10n/app_localizations.dart';
import '../../shared/section_page.dart';

/// The page of a project in the centre (task 41): its name with a button for
/// a new session in it, and where it is. What else it shows is to be thought
/// of later, by the owner's word of 2026-12-10: «пока убери задачи и сессии.
/// о наполнении подумаем потом … данные git тоже не надо». The right panel
/// shows the project meanwhile: its tracker, To Do, git and files.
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
              onPressed: onNewSession,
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
