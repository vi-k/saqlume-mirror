import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:scopo/scopo.dart' show ListenableSelector;

import '../../app/action_log.dart';
import '../../app/formatting.dart';
import '../../l10n/app_localizations.dart';
import '../../panel/compact_block.dart' show flaggedColour;
import '../../shared/path_names.dart';
import '../../tracker/tracker_book.dart';
import '../../tracker/tracker_directory.dart';
import '../../tracker/tracker_model.dart';
import '../../tracker/tracker_page_shown.dart';
import '../../tracker/tracker_short_name.dart';
import '../../tracker/tracker_workflow_view.dart';

/// The room at the sides of a link of the project's page: its words stand
/// under those above them, the room to the left.
const projectPageLinkRoom = 8.0;

/// The short name of the project in [project], under its name on its page
/// (task 533): a button with the name, or a link that sets one, and the field
/// in its place once pressed. «слишком много места занимает такая простая
/// вещь, как короткое имя» (the owner, 2026-12-26, of a card of its own).
/// Nothing where the project has no tracker, or the helper is one of before.
///
/// Give it a key of the project: what is typed is the project's.
class ProjectShortName extends StatelessWidget {
  const ProjectShortName({
    super.key,
    required this.project,
    required this.tracker,
    required this.home,
  });

  /// The project's folder, whole.
  final String project;

  final TrackerBook tracker;

  /// The owner's home, for another project's folder to be written `~/…`.
  final String home;

  @override
  Widget build(BuildContext context) => ListenableSelector(
    listenable: tracker,
    selector: (tracker) => projectTrackerShown(tracker, project),
    builder: (context, _, _, _) {
      final list = tracker.hasFolder(project) ? tracker.list(project) : null;
      final workflow = list?.workflow;
      if (list == null || workflow?.sessionFields == null) {
        return const SizedBox.shrink();
      }
      return _ShortName(
        book: tracker,
        list: list,
        workflow: workflow!,
        home: home,
        enabled:
            tracker.connected &&
            list.git != TrackerGitState.missing &&
            list.git != TrackerGitState.inProjectGit,
      );
    },
  );
}

class _ShortName extends StatefulWidget {
  const _ShortName({
    required this.book,
    required this.list,
    required this.workflow,
    required this.home,
    required this.enabled,
  });

  final TrackerBook book;
  final TrackerList list;
  final TrackerWorkflowRef workflow;

  /// The owner's home, for a project's folder to be written `~/…`.
  final String home;
  final bool enabled;

  @override
  State<_ShortName> createState() => _ShortNameState();
}

class _ShortNameState extends State<_ShortName> {
  /// The name the field was last given: the list's, or the one just saved
  /// till the list says it.
  late String _known = widget.workflow.shortName ?? '';
  late final _text = TextEditingController(text: _known);
  final _focus = FocusNode();

  /// Whether the field stands in place of the name.
  var _editing = false;
  var _saving = false;
  String? _refusal;

  String get _typed => _text.text.trim();
  bool get _changed => _typed != _known;

  @override
  void initState() {
    super.initState();
    _focus.addListener(_left);
  }

  /// A field left with nothing changed in it goes.
  void _left() {
    if (_focus.hasFocus || !_editing || _saving || _changed) return;
    setState(() => _editing = false);
  }

  @override
  void didUpdateWidget(_ShortName old) {
    super.didUpdateWidget(old);
    if (old.workflow.shortName == widget.workflow.shortName) return;
    // Changed outside, or saved here: what the owner is typing stays.
    final kept = _changed;
    _known = widget.workflow.shortName ?? '';
    if (!kept) _text.text = _known;
  }

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _open() {
    _text.selection = TextSelection(
      baseOffset: 0,
      extentOffset: _text.text.length,
    );
    setState(() => _editing = true);
    _focus.requestFocus();
  }

  void _back() => setState(() {
    _editing = false;
    _text.text = _known;
    _refusal = null;
  });

  Future<void> _save() async {
    final name = _typed;
    final fits = name.isEmpty || trackerShortNameFits(name);
    if (_saving || !widget.enabled || !fits) return;
    if (!_changed) return _back();
    act(
      const Act(
        OwnerAction.workflowPress,
        what: ActOf.shortName,
        place: ActOf.project,
      ),
    );
    final words = AppLocalizations.of(context)!;
    setState(() {
      _saving = true;
      _refusal = null;
    });
    String? refusal;
    try {
      await widget.book.workflow(
        widget.list.project,
        'short_name',
        fields: {'name': name.isEmpty ? null : name},
      );
    } on Object catch (error) {
      refusal = trackerWorkflowRefusal(
        words,
        error,
        TrackerWorkflowScope.project,
      );
    }
    if (!mounted) return;
    setState(() {
      _saving = false;
      _refusal = refusal;
      if (refusal == null) {
        _editing = false;
        _known = name;
        _text.text = name;
      }
    });
    // Off while it was being saved, the field lost the keys.
    if (refusal != null) _focus.requestFocus();
  }

  /// The project, not this one, that goes by [name] too, as links read
  /// names: whatever their case.
  TrackerNeighbour? _twin(String name) {
    final lower = name.toLowerCase();
    return widget.book.directory?.projects
        .where(
          (other) =>
              other.project != widget.list.project &&
              other.names.any((taken) => taken.toLowerCase() == lower),
        )
        .firstOrNull;
  }

  /// The names of the fields a session is named by, quoted: by the types of
  /// the project, a key none of them has standing for itself.
  String? _fields(AppLocalizations words) {
    final keys = widget.workflow.sessionFields ?? const [];
    if (keys.isEmpty) return null;
    final names = {
      for (final type in widget.workflow.types ?? const <TrackerTypeInfo>[])
        for (final field in type.fields) field.key: field.name,
    };
    return keys
        .map((key) => words.projectPageQuoted(names[key] ?? key))
        .reduce(words.projectPageOr);
  }

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    return Padding(
      padding: EdgeInsets.only(top: _editing ? 6 : 2),
      child: _editing ? _field(context, words) : _name(context, words),
    );
  }

  /// The name as a button that opens its field, or the link that sets one.
  Widget _name(BuildContext context, AppLocalizations words) {
    final onPressed = widget.enabled ? _open : null;
    const key = Key('project-page-short-name-open');
    final twin = _known.isEmpty ? null : _twin(_known);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Tooltip(
          message: words.projectPageShortNameText,
          child: _known.isEmpty
              ? Transform.translate(
                  offset: const Offset(-projectPageLinkRoom, 0),
                  child: TextButton(
                    key: key,
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(
                        horizontal: projectPageLinkRoom,
                      ),
                    ),
                    onPressed: onPressed,
                    child: Text(words.projectPageShortNameSet),
                  ),
                )
              : OutlinedButton.icon(
                  key: key,
                  style: OutlinedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                  ),
                  onPressed: onPressed,
                  iconAlignment: IconAlignment.end,
                  icon: const Icon(Icons.edit_outlined, size: 14),
                  label: Text(_known),
                ),
        ),
        if (twin != null) _taken(words, _known, twin, gap: 4),
      ],
    );
  }

  Widget _taken(
    AppLocalizations words,
    String name,
    TrackerNeighbour twin, {
    double gap = 0,
  }) => ProjectPageLine(
    words.projectPageShortNameTaken(
      name,
      formatHomePath(twin.project, home: widget.home),
    ),
    gap: gap,
    flagged: true,
  );

  Widget _field(BuildContext context, AppLocalizations words) {
    final folder = pathBaseName(widget.list.project);
    final able = widget.enabled && !_saving;
    return ListenableBuilder(
      listenable: _text,
      builder: (context, _) {
        final name = _typed;
        final bad = name.isNotEmpty && !trackerShortNameFits(name);
        final twin = name.isEmpty || bad ? null : _twin(name);
        final theme = Theme.of(context);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SizedBox(
                  width: 220,
                  child: CallbackShortcuts(
                    bindings: {
                      if (!_saving)
                        const SingleActivator(LogicalKeyboardKey.escape): _back,
                    },
                    child: TextField(
                      key: const Key('project-page-short-name'),
                      controller: _text,
                      focusNode: _focus,
                      enabled: able,
                      autocorrect: false,
                      enableSuggestions: false,
                      onSubmitted: (_) => unawaited(_save()),
                      // A name that does not do keeps the keys after Enter.
                      onEditingComplete: () {},
                      decoration: InputDecoration(
                        hintText: folder,
                        isDense: true,
                        border: const OutlineInputBorder(),
                        enabledBorder: bad ? _red(theme, 1) : null,
                        focusedBorder: bad ? _red(theme, 2) : null,
                      ),
                    ),
                  ),
                ),
                FilledButton.tonal(
                  key: const Key('project-page-short-name-save'),
                  onPressed: able && !bad ? () => unawaited(_save()) : null,
                  child: Text(words.projectPageShortNameSave),
                ),
              ],
            ),
            if (bad)
              ProjectPageLine.failed(words.projectPageShortNameBad)
            else
              ProjectPageLine(
                name.isEmpty
                    ? words.projectPageShortNameUnset(folder)
                    : words.projectPageShortNameUsed(name),
              ),
            if (_fields(words) case final fields?)
              ProjectPageLine(words.projectPageShortNameFields(fields), gap: 0),
            if (twin != null) _taken(words, name, twin),
            if (_refusal case final refusal?)
              ProjectPageLine.failed(refusal, gap: 0),
          ],
        );
      },
    );
  }

  static OutlineInputBorder _red(ThemeData theme, double width) =>
      OutlineInputBorder(
        borderSide: BorderSide(color: theme.colorScheme.error, width: width),
      );
}

/// A line under what the page holds: quiet, of a warning, or of a refusal.
class ProjectPageLine extends StatelessWidget {
  const ProjectPageLine(
    this.text, {
    super.key,
    this.gap = 6,
    this.flagged = false,
  }) : failed = false;

  const ProjectPageLine.failed(this.text, {super.key, this.gap = 6})
    : failed = true,
      flagged = false;

  final String text;

  /// The room above it.
  final double gap;
  final bool flagged;
  final bool failed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.only(top: gap),
      child: Text(
        text,
        style: theme.textTheme.bodySmall?.copyWith(
          color: failed
              ? theme.colorScheme.error
              : flagged
              ? flaggedColour(theme)
              : theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}
