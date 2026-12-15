import 'package:material_ui/material_ui.dart';

import '../../app/action_log.dart';
import '../../app/app_dialog.dart';
import '../../core/native/native_control.dart';
import '../../l10n/app_localizations.dart';

/// The editor the owner picked, and whether to open with it from now on
/// without asking.
typedef CodeEditorChoice = ({CodeEditor editor, bool remember});

/// Asks which of [editors] to open with. Nothing when the owner put the
/// question aside.
Future<CodeEditorChoice?> showCodeEditorChoice(
  BuildContext context,
  List<CodeEditor> editors,
) => showAppDialog<CodeEditorChoice>(
  dialog: ActOf.codeEditor,
  context: Navigator.of(context, rootNavigator: true).context,
  builder: (context) => _CodeEditorDialog(editors: editors),
);

/// A Cmd-click on a text file outside the conversation's folder: true to
/// open it in the code editor, false with the system, nothing when the owner
/// put the question aside.
Future<bool?> showOutsideFileQuestion(BuildContext context, String path) =>
    showAppDialog<bool>(
      dialog: ActOf.outsideFile,
      context: Navigator.of(context, rootNavigator: true).context,
      builder: (context) {
        final words = AppLocalizations.of(context)!;
        return AppDialog(
          title: words.outsideFileTitle,
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(words.stopCancel),
            ),
            TextButton(
              key: const Key('outside-file-system'),
              onPressed: () => Navigator.of(context).pop(false),
              child: Text(words.outsideFileSystem),
            ),
            FilledButton(
              key: const Key('outside-file-editor'),
              autofocus: true,
              onPressed: () => Navigator.of(context).pop(true),
              child: Text(words.outsideFileEditor),
            ),
          ],
          children: [Text(words.outsideFileBody(path))],
        );
      },
    );

class _CodeEditorDialog extends StatefulWidget {
  const _CodeEditorDialog({required this.editors});

  final List<CodeEditor> editors;

  @override
  State<_CodeEditorDialog> createState() => _CodeEditorDialogState();
}

class _CodeEditorDialogState extends State<_CodeEditorDialog> {
  var _remember = false;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    return AppDialog(
      title: words.codeEditorChoiceTitle,
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(words.stopCancel),
        ),
      ],
      children: [
        // Each editor is its own button: one press picks it and opens.
        for (final (index, editor) in widget.editors.indexed)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: SizedBox(
              width: double.infinity,
              child: OutlinedButton(
                key: Key('code-editor-${editor.id}'),
                autofocus: index == 0,
                style: OutlinedButton.styleFrom(
                  alignment: Alignment.centerLeft,
                ),
                onPressed: () =>
                    Navigator.of(context)
                        .pop((editor: editor, remember: _remember)),
                child: Text(editor.name),
              ),
            ),
          ),
        CheckboxListTile(
          key: const Key('code-editor-remember'),
          value: _remember,
          dense: true,
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          title: Text(words.codeEditorRemember),
          subtitle: Text(words.codeEditorRememberWhere),
          onChanged: (value) => setState(() => _remember = value ?? false),
        ),
      ],
    );
  }
}
