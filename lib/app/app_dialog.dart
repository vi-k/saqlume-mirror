import 'package:material_ui/material_ui.dart';

import '../shared/button_shape.dart';
import '../shared/whole_commands.dart' show CopiedAsWritten, wholeCommands;
import 'action_log.dart';

/// Shows a dialog of the app and writes the owner's answer into the journal
/// of their actions as [dialog]: yes or no for an answer that is one, yes for
/// any other, and neither for a dialog put away. Never what the answer holds:
/// a name may be in it. [answered] says it in other words where the answer
/// is an action of its own.
///
/// Every dialog goes through here, and no other place calls [showDialog].
Future<T?> showAppDialog<T>({
  required BuildContext context,
  required Enum dialog,
  required WidgetBuilder builder,
  bool useSafeArea = true,
  Act Function(T answer)? answered,
}) async {
  final answer = await showDialog<T>(
    context: context,
    useSafeArea: useSafeArea,
    builder: builder,
  );
  act(
    answer != null && answered != null
        ? answered(answer)
        : Act(
            OwnerAction.dialogAnswer,
            what: dialog,
            on: switch (answer) {
              null => null,
              final bool yes => yes,
              _ => true,
            },
          ),
  );
  return answer;
}

/// Dialogs share their content and actions across both windows. The dashboard
/// arranges actions in a row; the narrow panel keeps full-width stacked actions.
class AppDialog extends StatelessWidget {
  const AppDialog({
    super.key,
    required this.title,
    required this.actions,
    required this.children,
  });

  /// As wide as a line that still reads in one sweep. The insets were set for
  /// the narrow panel, and in the one window a paragraph spread a dialog to its
  /// edges.
  static const maxWidth = 480.0;

  /// Past this the body scrolls rather than the dialog reaching the bottom of
  /// the window.
  static const maxHeight = 600.0;

  final String title;

  /// The body, laid out top to bottom. It scrolls: a dialog taller than the
  /// panel used to fall off the bottom of it.
  final List<Widget> children;

  /// Actions keep the supplied order, with the way out first.
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final desktop =
        theme.visualDensity == VisualDensity.compact &&
        MediaQuery.sizeOf(context).width >= 500;
    final compact = ButtonStyle(
      shape: WidgetStatePropertyAll(buttonShape),
      padding: const WidgetStatePropertyAll(
        EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      ),
      minimumSize: const WidgetStatePropertyAll(Size(0, 28)),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      textStyle: WidgetStatePropertyAll(theme.textTheme.bodySmall),
    );
    // The buttons stay out of the selection: a drag that starts on one is a
    // press, and «Cancel» is not part of what the owner copies.
    final buttons = [
      for (final action in actions) SelectionContainer.disabled(child: action),
    ];
    // Every word of a dialog can be selected and copied, title and body in one
    // sweep, as the words of the panel's cards can — the owner's word of
    // 2026-11-06, «добавь выделение текста во всех диалоговых окнах».
    // Copied as written: without the joiners that keep a command whole as
    // drawn (the owner's task 257).
    return SelectionArea(
      child: CopiedAsWritten(
        child: Theme(
          data: theme.copyWith(
            textButtonTheme: TextButtonThemeData(style: compact),
            filledButtonTheme: FilledButtonThemeData(style: compact),
            outlinedButtonTheme: OutlinedButtonThemeData(style: compact),
          ),
          child: AlertDialog(
            insetPadding: const EdgeInsets.symmetric(
              horizontal: 10,
              vertical: 12,
            ),
            // The framework's own floor of 280 stays: the panel is narrower than
            // that, and there the inset wins anyway.
            constraints: const BoxConstraints(
              minWidth: 280,
              maxWidth: maxWidth,
              maxHeight: maxHeight,
            ),
            titlePadding: const EdgeInsets.fromLTRB(12, 12, 12, 6),
            contentPadding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            actionsPadding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
            title: Text(
              wholeCommands(title),
              style: desktop
                  ? theme.textTheme.titleMedium
                  : theme.textTheme.titleSmall,
            ),
            content: SingleChildScrollView(
              child: DefaultTextStyle.merge(
                style: theme.textTheme.bodySmall,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: children,
                ),
              ),
            ),
            actions: desktop
                ? buttons
                : [
                    // One column, full width: a row of three buttons does not fit 246
                    // points, and Flutter's overflow layout only rescues the ones that
                    // already ran out of room.
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final action in buttons)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 4),
                            child: action,
                          ),
                      ],
                    ),
                  ],
          ),
        ),
      ),
    );
  }
}
