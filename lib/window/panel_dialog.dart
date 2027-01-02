import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app/action_log.dart';
import '../app/app_dialog.dart';
import '../l10n/app_localizations.dart';
import '../panel/blocks/run_place.dart' show folderName;
import '../tracker/tracker_type_dialog.dart' show TrackerTypeChoiceCell;
import 'own_panel.dart';
import 'panel_blocks_menu.dart' show panelBlockName;
import 'panel_tab.dart';
import 'window_controller.dart';
import 'window_layout.dart';

/// What the owner said of a panel in its dialog.
typedef _PanelAnswer = ({PanelLook look, bool everywhere});

/// Asks for the name and the sign of a new panel and whether it is seen in every
/// project, and makes it (task 663).
Future<void> makePanel(BuildContext context, WindowController window) async {
  final place = window.layout.blocksPlace;
  final answer = await _ask(context, window, project: place);
  if (answer == null) return;
  // The centre may have gone to another project under the dialog: the panel is
  // for the one it named.
  window.makePanel(answer.look, onlyIn: answer.everywhere ? null : place);
}

Future<void> changePanel(
  BuildContext context,
  WindowController window,
  OwnPanel panel,
) async {
  final answer = await _ask(context, window, panel: panel);
  if (answer != null) window.changePanel(panel, answer.look);
}

Future<_PanelAnswer?> _ask(
  BuildContext context,
  WindowController window, {
  OwnPanel? panel,
  String? project,
}) => showAppDialog<_PanelAnswer>(
  context: _wide(context),
  dialog: ActOf.ownPanel,
  answered: (_) => Act(
    panel == null ? OwnerAction.panelMake : OwnerAction.panelChange,
    what: ActOf.ownPanel,
  ),
  builder: (context) =>
      _PanelDialog(window: window, panel: panel, project: project),
);

/// Deletes [panel]: at once when it is empty, else once the owner agreed to
/// what the dialog says: the blocks that go back to their home tabs, and that it
/// goes from the other projects too.
Future<void> deletePanel(
  BuildContext context,
  WindowController window,
  OwnPanel panel,
) async {
  final layout = window.layout;
  final look = layout.own[panel];
  if (look == null) return;
  const gone = Act(OwnerAction.panelRemove, what: ActOf.ownPanel);
  if (layout.tabs[panel]!.isEmpty) {
    act(gone);
    return window.deletePanel(panel);
  }
  final words = AppLocalizations.of(context)!;
  final back = [
    for (final kind in layout.blocksOnlyOn(panel))
      words.panelDeleteBlock(
        panelBlockName(words, kind),
        tabName(words, PanelTab.homeOf(kind)),
      ),
  ];
  final elsewhere = _elsewhere(words, layout, panel);
  final agreed = await showAppDialog<bool>(
    context: _wide(context),
    dialog: ActOf.ownPanel,
    answered: (yes) => yes
        ? gone
        : const Act(OwnerAction.dialogAnswer, what: ActOf.ownPanel, on: false),
    builder: (context) => AppDialog(
      title: words.panelDeleteTitle(look.name),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(words.stopCancel),
        ),
        FilledButton(
          key: const Key('panel-delete'),
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(words.panelDeleteButton),
        ),
      ],
      children: [
        Text(
          back.isEmpty
              ? words.panelDeleteNoneBack
              : words.panelDeleteBack(back.join(', ')),
        ),
        if (elsewhere != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(elsewhere),
          ),
      ],
    ),
  );
  if (agreed ?? false) window.deletePanel(panel);
}

/// That [panel] goes from other projects too, by name when it is one; null when
/// it is seen in none.
String? _elsewhere(
  AppLocalizations words,
  WindowLayout layout,
  OwnPanel panel,
) {
  final scope = layout.scopeOf(panel);
  if (scope.everywhere) return words.panelDeleteElsewhere;
  return switch ([
    ...scope.except.difference({layout.blocksPlace}),
  ]) {
    [] => null,
    [final project] when project != noProjectPlace => words.panelDeleteAlsoIn(
      folderName(project),
    ),
    _ => words.panelDeleteElsewhere,
  };
}

/// The window's own context: the sides are as narrow as the panel was to the
/// theme, and a dialog of theirs would stack its buttons.
BuildContext _wide(BuildContext context) =>
    Navigator.of(context, rootNavigator: true).context;

class _PanelDialog extends StatefulWidget {
  const _PanelDialog({required this.window, this.panel, this.project});

  final WindowController window;

  /// The panel changed; null for a new one.
  final OwnPanel? panel;

  /// The project in the centre, for a new one; null otherwise.
  final String? project;

  @override
  State<_PanelDialog> createState() => _PanelDialogState();
}

class _PanelDialogState extends State<_PanelDialog> {
  late final PanelLook? _was = widget.window.layout.own[widget.panel];
  late final _name = TextEditingController(text: _was?.name);
  late PanelSign _sign = _was?.sign ?? PanelSign.dashboard;
  bool _everywhere = true;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  /// The name of another panel that is the one written, but for the case.
  String? _taken(AppLocalizations words) {
    final name = _name.text.trim().toLowerCase();
    final own = widget.window.layout.own;
    return [
      for (final tab in PanelTab.values) tabName(words, tab),
      for (final MapEntry(key: panel, value: look) in own.entries)
        if (panel != widget.panel) look.name,
    ].where((other) => other.toLowerCase() == name).firstOrNull;
  }

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final project = widget.project;
    final taken = _taken(words);
    final name = _name.text.trim();
    void answer() {
      // As written now: Enter may come before the last letter is drawn.
      final name = _name.text.trim();
      if (name.isEmpty || _taken(words) != null) return;
      Navigator.of(context).pop((
        // A sign of a later build stays unless another is chosen.
        look: _was != null && _was.sign == _sign
            ? _was.named(name)
            : PanelLook(name: name, sign: _sign),
        everywhere: _everywhere,
      ));
    }

    Widget label(String text) => Padding(
      padding: const EdgeInsets.only(top: 12, bottom: 4),
      child: Text(text),
    );
    return AppDialog(
      title: widget.panel == null
          ? words.panelNewTitle
          : words.panelChangeTitle,
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(words.stopCancel),
        ),
        FilledButton(
          key: const Key('panel-dialog-done'),
          onPressed: name.isEmpty || taken != null ? null : answer,
          child: Text(
            widget.panel == null ? words.panelCreate : words.panelSave,
          ),
        ),
      ],
      children: [
        TextField(
          key: const Key('panel-dialog-name'),
          controller: _name,
          autofocus: true,
          decoration: InputDecoration(hintText: words.panelNameHint),
          inputFormatters: [
            LengthLimitingTextInputFormatter(PanelLook.longestName),
          ],
          onChanged: (_) => setState(() {}),
          onSubmitted: (_) => answer(),
        ),
        if (taken != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              words.panelNameTaken(taken),
              style: TextStyle(color: theme.colorScheme.error),
            ),
          ),
        label(words.panelSignLabel),
        // Eight to a row, as they are ordered: three rows.
        for (final row in [0, 8, 16])
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 4,
              children: [
                for (final sign in PanelSign.values.skip(row).take(8))
                  TrackerTypeChoiceCell(
                    key: Key('panel-sign-${sign.name}'),
                    chosen: sign == _sign,
                    tooltip: words.panelSignName(sign.name),
                    act: null,
                    onPressed: () => setState(() => _sign = sign),
                    child: Icon(
                      sign.icon,
                      size: 18,
                      color: theme.colorScheme.onSurface,
                    ),
                  ),
              ],
            ),
          ),
        if (project != null && project != noProjectPlace) ...[
          label(words.panelSeenLabel),
          SegmentedButton<bool>(
            key: const Key('panel-dialog-seen'),
            showSelectedIcon: false,
            segments: [
              ButtonSegment(value: true, label: Text(words.railEverywhere)),
              ButtonSegment(
                value: false,
                label: Text(words.panelSeenOnlyIn(folderName(project))),
              ),
            ],
            selected: {_everywhere},
            onSelectionChanged: (chosen) =>
                setState(() => _everywhere = chosen.single),
          ),
        ],
      ],
    );
  }
}
