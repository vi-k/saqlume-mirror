import 'package:material_ui/material_ui.dart';

import '../l10n/app_localizations.dart';
import '../panel/blocks/files_block.dart' show GitSign;
import '../panel/blocks/section_colours.dart';
import '../panel/compact_block.dart';
import 'task_changes.dart';

/// What became of [file] by the letter and the colour the tree of files
/// and VS Code give it (the owner at the trial of task 452: «давай как в
/// vscode буквами и цветом»; a word took the room of its name).
GitSign _signOf(ChangedFile file) => switch (file.change) {
  FileChange.added => GitSign.added,
  FileChange.deleted => GitSign.deleted,
  FileChange.renamed => GitSign.renamed,
  FileChange.modified => GitSign.modified,
};

/// [_signOf]'s colour; a deleted file's, which the tree leaves quiet, is
/// the red of its lines. Dimmed: here every file wears one, where in the
/// tree a few do («цвета файлов давай сделаем менее яркими», the owner at
/// the trial of task 452).
Color changedFileColour(ThemeData theme, ChangedFile file) => dimmedMark(
  theme,
  _signOf(file).colour(theme) ??
      sectionHueColour(SectionHue.red, theme.brightness),
);

/// [colour] on its way to the grey of the folders' names.
Color dimmedMark(ThemeData theme, Color colour) => Color.lerp(
  colour,
  quietIn(theme, theme.textTheme.bodySmall, null)?.color ?? colour,
  0.45,
)!;

/// [_signOf]'s letter, at the end of the file's row.
class ChangedFileSign extends StatelessWidget {
  const ChangedFileSign(this.file, {super.key});

  final ChangedFile file;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SizedBox(
      width: 18,
      child: Text(
        _signOf(file).letter,
        key: ValueKey('changes-sign-${file.key}'),
        textAlign: TextAlign.right,
        style: theme.textTheme.bodySmall?.copyWith(
          color: changedFileColour(theme, file),
        ),
      ),
    );
  }
}

/// The name of [file], and its folder quiet after it: the folder is what
/// gives way where both do not fit.
class ChangedFileName extends StatelessWidget {
  const ChangedFileName(this.file, {super.key});

  final ChangedFile file;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final small = theme.textTheme.bodySmall;
    final cut = file.path.lastIndexOf('/');
    return Text.rich(
      TextSpan(
        children: [
          TextSpan(
            text: file.path.substring(cut + 1),
            style: loudIn(
              theme,
              small,
              null,
            )?.copyWith(color: changedFileColour(theme, file)),
          ),
          if (cut > 0)
            TextSpan(
              text: '  ${file.path.substring(0, cut)}',
              style: quietIn(theme, small, null),
            ),
        ],
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
  }
}

/// [file]'s whole path and what became of it, for the tooltip over its name.
String changedFileHint(AppLocalizations words, ChangedFile file) => [
  file.path,
  if (file.change != FileChange.modified) words.changesFileIs(file.change.name),
  if (file.oldPath case final old?) words.changesRenamed(old),
].join('\n');
