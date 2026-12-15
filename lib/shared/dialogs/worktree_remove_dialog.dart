import 'package:material_ui/material_ui.dart';

import '../../app/action_log.dart';
import '../../app/app_dialog.dart';
import '../../l10n/app_localizations.dart';
import '../../project/worktree_facts.dart';

/// The bin in the card of a merged, clean worktree: asks, has git remove the
/// worktree at [path] with its [branch], and says what came of it only when
/// something stayed. A worktree that went says nothing more: its row leaves
/// the block, and that is the answer.
///
/// [base] is the main checkout's branch, which the branch's work is in.
/// [remove] answers null when there was nothing to ask git: no git, or the
/// worktree gone from the list meanwhile.
Future<void> runWorktreeRemoveFlow(
  BuildContext context, {
  required String name,
  required String path,
  required String? branch,
  required String base,
  required Future<WorktreeRemoval?> Function() remove,
}) async {
  // Asked of the navigator, as the other flows are: it outlives the block.
  final navigator = Navigator.of(context, rootNavigator: true);
  final approved = await showAppDialog<bool>(
    dialog: ActOf.worktreeRemove,
    context: navigator.context,
    builder: (context) =>
        _AskDialog(name: name, path: path, branch: branch, base: base),
  );
  if (approved != true || !navigator.mounted) return;
  final removal = await remove();
  if (!navigator.mounted) return;
  final (String title, Widget said)? told = switch (removal) {
    WorktreeNotRemoved(:final said) => (
      AppLocalizations.of(navigator.context)!.worktreeRemoveFailedTitle,
      Text(said),
    ),
    WorktreeRemoved(:final branchLeft?) => (
      AppLocalizations.of(navigator.context)!.worktreeRemoveBranchLeftTitle,
      Text(
        AppLocalizations.of(navigator.context)!
            .worktreeRemoveBranchLeft(branchLeft, base),
      ),
    ),
    _ => null,
  };
  if (told == null) return;
  await showAppDialog<void>(
    dialog: ActOf.worktreeRemoveDone,
    context: navigator.context,
    builder: (context) => AppDialog(
      title: told.$1,
      actions: [
        TextButton(
          autofocus: true,
          onPressed: () => Navigator.of(context).pop(),
          child: Text(AppLocalizations.of(context)!.stopClose),
        ),
      ],
      children: [told.$2],
    ),
  );
}

/// The bin in the card of a worktree whose folder is gone: has git forget
/// the record, and says only what git refused. A record forgotten says
/// nothing more: its row leaves the block.
Future<void> runWorktreeForgetFlow(
  BuildContext context, {
  required Future<WorktreeRemoval?> Function() forget,
}) async {
  final navigator = Navigator.of(context, rootNavigator: true);
  final forgotten = await forget();
  if (!navigator.mounted) return;
  if (forgotten case WorktreeNotRemoved(:final said)) {
    await showAppDialog<void>(
      dialog: ActOf.worktreeForgetFailed,
      context: navigator.context,
      builder: (context) => AppDialog(
        title: AppLocalizations.of(context)!.worktreeForgetFailedTitle,
        actions: [
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.of(context).pop(),
            child: Text(AppLocalizations.of(context)!.stopClose),
          ),
        ],
        children: [Text(said)],
      ),
    );
  }
}

class _AskDialog extends StatelessWidget {
  const _AskDialog({
    required this.name,
    required this.path,
    required this.branch,
    required this.base,
  });

  final String name;
  final String path;
  final String? branch;
  final String base;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final scheme = Theme.of(context).colorScheme;
    return AppDialog(
      title: words.worktreeRemoveTitle(name),
      actions: [
        TextButton(
          // The way out has the focus: a folder deleted is not given back.
          autofocus: true,
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(words.stopCancel),
        ),
        FilledButton(
          key: const Key('worktree-remove-confirm'),
          style: FilledButton.styleFrom(
            backgroundColor: scheme.error,
            foregroundColor: scheme.onError,
          ),
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(words.worktreeRemoveAction),
        ),
      ],
      children: [
        Text(words.worktreeRemoveFolder(path)),
        if (branch case final branch?) ...[
          const SizedBox(height: 8),
          Text(words.worktreeRemoveBranch(branch, base)),
        ],
      ],
    );
  }
}
