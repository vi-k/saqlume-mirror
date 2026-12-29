import 'package:material_ui/material_ui.dart';

import '../app/action_log.dart';
import '../app/app_dialog.dart';
import '../console/console_font.dart';
import '../l10n/app_localizations.dart';
import '../panel/block_menu.dart' show panelMenuItemStyle, panelMenuStyle;
import '../shared/window_measure.dart';
import 'tracker_bar.dart';
import 'tracker_feed.dart' show TrackerActionWord;
import 'tracker_grid.dart';
import 'tracker_model.dart';
import 'tracker_pill.dart';
import 'tracker_search.dart' show trackerArchiveNewestFirst;
import 'tracker_stage_actions.dart' show TrackerReleaseTask;

// A task's release, one rule for its card on the panel and its tab:
// «Release ▾» moves it into an open release, a new one or out of its own,
// «Found in release ▾» says which closed release its bug was found in; and
// what a closed release shipped, as its `## Composition` says. See
// «Перенос» and «Сопровождение» of
// `docs/records/2026-11-30-tracker-stages-design.md`.

/// The releases a task chooses among: the [open] ones, the next first, and
/// the [closed] ones, the newest first. With releases off ([on] false) it
/// chooses none: the helper refuses every move and `found_in` then.
final class TrackerTaskReleases {
  const TrackerTaskReleases({
    required this.open,
    required this.closed,
    required this.on,
  });

  /// The open releases of [list] ([TrackerList.releases]) and the closed
  /// ones among [archive]'s rows, in the order the helper searches them
  /// ([trackerArchiveNewestFirst]); none closed while no row is read.
  factory TrackerTaskReleases.of(
    TrackerList list,
    TrackerArchiveRows? archive,
  ) => TrackerTaskReleases(
    open: list.releases(),
    closed: trackerArchiveNewestFirst([
      for (final row in archive?.rows ?? const <TrackerArchiveRow>[])
        if (row.isRelease) row,
    ]),
    on: list.workflow?.releasesOn ?? false,
  );

  final List<TrackerItem> open;
  final List<TrackerArchiveRow> closed;
  final bool on;

  /// Release [number], open or closed; null for one neither has.
  TrackerItem? _release(int number) {
    for (final release in open) {
      if (release.number == number) return release;
    }
    for (final row in closed) {
      if (row.number == number) return row.toItem();
    }
    return null;
  }

  /// Release [number] as words after «Release:» say it: its name
  /// ([trackerReleaseTitled]), else its number, `9`; `#9` for one neither
  /// list has.
  String _shortName(int number) => switch (_release(number)) {
    final release? when trackerReleaseTitled(release) => release.title,
    _? => '$number',
    null => '#$number',
  };

  /// Release [number] as a list of a task's releases names it (task 420):
  /// «next» for the next one, else as [_shortName] does.
  String _listName(AppLocalizations words, int number) =>
      (_release(number)?.next ?? false)
      ? words.trackerReleaseNextInList
      : _shortName(number);

  /// The releases of [task], more than one, by name, comma between.
  String? _names(AppLocalizations words, TrackerItem task) =>
      task.releases.length < 2
      ? null
      : [for (final n in task.releases) _listName(words, n)].join(', ');

  /// Releases [numbers] by name as a list of a task's releases names them,
  /// comma between: the archive's row says them so (task 420).
  String listNames(AppLocalizations words, List<int> numbers) =>
      [for (final number in numbers) _listName(words, number)].join(', ');

  /// Whether [number] is an open release.
  bool isOpen(int number) => open.any((release) => release.number == number);

  /// The «Release: … ▾» of [task]: «next» in the next release, and for an
  /// open task in none, which goes into the next one once done (the
  /// design's «Выпуск: следующий ▾»); «none» for a closed task in none;
  /// else the release's name, or its number; every one of them, comma
  /// between, for a task in more than one (task 420).
  String releaseLabel(AppLocalizations words, TrackerItem task) {
    if (_names(words, task) case final names?) {
      return words.trackerReleaseOfTask(names);
    }
    final number = task.release;
    if (number == null) {
      return trackerStatusClosed(task.status)
          ? words.trackerReleaseOfTaskNone
          : words.trackerReleaseOfTaskNext;
    }
    if (_release(number)?.next ?? false) return words.trackerReleaseOfTaskNext;
    return words.trackerReleaseOfTask(_shortName(number));
  }

  /// The release [task] is in as the bar of its tab's heading shows it
  /// beside its rocket (task 261): none for the next one, and for an open
  /// task in none, which goes into it once done; `—` for a closed task in
  /// none; else the release's name, or its number; every one of them for a
  /// task in more than one (task 420).
  String? releaseValue(AppLocalizations words, TrackerItem task) {
    if (_names(words, task) case final names?) return names;
    final number = task.release;
    if (number == null) return trackerStatusClosed(task.status) ? '—' : null;
    if (_release(number)?.next ?? false) return null;
    return _shortName(number);
  }

  /// What the bar's tip says of the release [task] is in, as
  /// [releaseLabel] says it, without ▾.
  String releaseTip(AppLocalizations words, TrackerItem task) {
    if (_names(words, task) case final names?) {
      return words.trackerBarRelease(names);
    }
    final number = task.release;
    if (number == null) {
      return trackerStatusClosed(task.status)
          ? words.trackerBarReleaseNone
          : words.trackerBarReleaseNext;
    }
    if (_release(number)?.next ?? false) return words.trackerBarReleaseNext;
    return words.trackerBarRelease(_shortName(number));
  }

  /// Release [number] as an item of the release menu names it: its name,
  /// open or closed ([trackerReleaseName]), else its number.
  String nameOf(AppLocalizations words, int number) =>
      switch (_release(number)) {
        final release? => trackerReleaseName(words, release),
        null => '#$number',
      };

  /// The release a bug was [found] in as the bar shows it after its
  /// magnifier: its name or number, none while none is set.
  String? foundInValue(int? found) => found == null ? null : _shortName(found);

  /// What the bar's tip says of the release a bug was [found] in.
  String foundInTip(AppLocalizations words, int? found) => found == null
      ? words.trackerBarFoundInNone
      : words.trackerBarFoundIn(_shortName(found));

  /// The «Found in release ▾» of a task found in release [found]: the
  /// release's name, or its number, once one is set.
  String foundInLabel(AppLocalizations words, int? found) => found == null
      ? words.trackerFoundIn
      : words.trackerReleaseFoundInOf(_shortName(found));
}

/// Whether «New release…» of [task] puts it there beside the releases it
/// is in (task 420): it is in more than one, or in a closed one alone, which
/// keeps it; else it moves there, as before.
bool trackerNewReleaseAdds(TrackerItem task, TrackerTaskReleases releases) {
  final mine = task.releases;
  return mine.length > 1 || (mine.length == 1 && !releases.isOpen(mine[0]));
}

/// «Release: … ▾» and «Found in release ▾» of [task], as [releases] has
/// them; nothing with releases off, nor for an epic or a release.
///
/// «Release ▾» lists the open releases, the one the task is in not to be
/// pressed, then «New release…», which hands the naming to [onNewRelease],
/// and «Take out of the release» while the task is in one; the button says
/// the release as [TrackerTaskReleases.releaseLabel] does. «Found in
/// release ▾» lists the closed releases, the newest first, and «In no
/// release» once one is set ([TrackerTaskReleases.foundInLabel]). With no
/// closed release and none set, it is not there.
///
/// [keyPrefix] starts the keys: `<keyPrefix>-release`, `-release-to-<n>`,
/// `-release-new`, `-release-take-out`, `-found-in`, `-found-in-<n>`,
/// `-found-in-none`. On a card they are the panel's small buttons; [onGrid],
/// in a task's tab, the console's words ([TrackerActionWord]); on the [bar]
/// of a tab's heading (task 261) a rocket and a magnifier with their values
/// ([trackerBarReleaseButton], [trackerBarFoundInButton]), side by side.
/// There [readOnly] shows them with no menu, the release only when the task
/// is in one and «found in» only when it is set, and [narrow] cuts their
/// names shorter, for a narrow tab; the two wrap when they do not fit on a
/// line, and a name too long for one is cut with an ellipsis. [releaseMenu]
/// and [foundInMenu] are the menus' controllers, for one who must know
/// whether they are open; none, their own.
class TrackerTaskReleaseButtons extends StatefulWidget {
  const TrackerTaskReleaseButtons({
    super.key,
    required this.task,
    required this.releases,
    required this.onChange,
    required this.onNewRelease,
    required this.keyPrefix,
    this.onGrid = false,
    this.bar,
    this.readOnly = false,
    this.narrow = false,
    this.releaseMenu,
    this.foundInMenu,
    this.adding = true,
    this.foundInReadOnly = false,
  });

  final TrackerItem task;
  final TrackerTaskReleases releases;
  final void Function(TrackerChange change) onChange;
  final VoidCallback? onNewRelease;
  final String keyPrefix;
  final bool onGrid;
  final TrackerBarLook? bar;
  final bool readOnly;
  final bool narrow;
  final MenuController? releaseMenu;
  final MenuController? foundInMenu;

  /// Whether «Add to release ▸» is there: not in the form of a new task,
  /// which keeps one release (task 420).
  final bool adding;

  /// Whether «Found in ▾» is shown with no menu, only when it is set, while
  /// «Release ▾» takes a press: on the tab of a done task in the archive,
  /// whose row the helper moves between releases but whose «found in» it
  /// does not change (task 420, review 1, finding 4).
  final bool foundInReadOnly;

  @override
  State<TrackerTaskReleaseButtons> createState() =>
      _TrackerTaskReleaseButtonsState();
}

class _TrackerTaskReleaseButtonsState extends State<TrackerTaskReleaseButtons> {
  MenuController? _ownRelease;
  MenuController? _ownFoundIn;

  MenuController get _releaseMenu =>
      widget.releaseMenu ?? (_ownRelease ??= MenuController());

  MenuController get _foundInMenu =>
      widget.foundInMenu ?? (_ownFoundIn ??= MenuController());

  Widget _button(String key, String label, VoidCallback onPressed) {
    if (widget.onGrid) {
      return TrackerActionWord(
        key: ValueKey(key),
        word: label,
        onPressed: onPressed,
      );
    }
    final theme = Theme.of(context);
    return TextButton(
      key: ValueKey(key),
      style: TextButton.styleFrom(
        minimumSize: Size.zero,
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        visualDensity: VisualDensity.compact,
        side: BorderSide(color: theme.colorScheme.outlineVariant),
      ),
      onPressed: onPressed,
      child: Text(label, style: theme.textTheme.bodySmall),
    );
  }

  /// An item of a menu; [ticked], one the task is in (task 420), with a
  /// tick before it, and room for one before every item of the release
  /// menu, so that their words stand in one column.
  Widget _item(
    String key,
    String label,
    VoidCallback? onPressed, {
    bool ticked = false,
    bool room = false,
  }) => MenuItemButton(
    key: ValueKey(key),
    style: panelMenuItemStyle(Theme.of(context)),
    leadingIcon: ticked || room
        ? SizedBox(width: 14, child: ticked ? const Text('✓') : null)
        : null,
    onPressed: onPressed,
    child: Text(label),
  );

  @override
  Widget build(BuildContext context) {
    final task = widget.task;
    final releases = widget.releases;
    if (!releases.on || task.isEpic || task.isRelease) {
      return const SizedBox.shrink();
    }
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final prefix = widget.keyPrefix;
    final onChange = widget.onChange;
    final number = task.number;
    final current = task.release;
    final found = task.foundIn;
    void toggle(MenuController menu) =>
        menu.isOpen ? menu.close() : menu.open();
    final bar = widget.bar;
    Widget releaseButton(MenuController? menu) => bar != null
        ? trackerBarReleaseButton(
            key: ValueKey('$prefix-release'),
            look: bar,
            name: releases.releaseValue(words, task),
            tip: menu == null
                ? releases.releaseTip(words, task)
                : words.trackerBarChoose(releases.releaseTip(words, task)),
            lit: menu?.isOpen ?? false,
            onTap: menu == null ? null : () => toggle(menu),
            narrow: widget.narrow,
          )
        : _button(
            '$prefix-release',
            releases.releaseLabel(words, task),
            () => toggle(menu!),
          );
    Widget foundInButton(MenuController? menu) => bar != null
        ? trackerBarFoundInButton(
            key: ValueKey('$prefix-found-in'),
            look: bar,
            name: releases.foundInValue(found),
            tip: menu == null
                ? releases.foundInTip(words, found)
                : words.trackerBarChoose(releases.foundInTip(words, found)),
            lit: menu?.isOpen ?? false,
            onTap: menu == null ? null : () => toggle(menu),
            narrow: widget.narrow,
          )
        : _button(
            '$prefix-found-in',
            releases.foundInLabel(words, found),
            () => toggle(menu!),
          );
    if (bar != null && widget.readOnly) {
      return Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (current != null) releaseButton(null),
          if (found != null) foundInButton(null),
        ],
      );
    }
    // The task's releases (task 420): none or one open moves as before;
    // more than one, or a closed one alone, which keeps it, are shown
    // ticked, and the open ones are taken out one by one.
    final mine = task.releases;
    final moves =
        mine.isEmpty || (mine.length == 1 && releases.isOpen(mine[0]));
    final addable = [
      for (final release in releases.open)
        if (!mine.contains(release.number)) release,
    ];
    final buttons = <Widget>[
      MenuAnchor(
        controller: _releaseMenu,
        style: panelMenuStyle(theme),
        menuChildren: WindowSized.all([
          if (moves)
            for (final release in releases.open)
              _item(
                '$prefix-release-to-${release.number}',
                trackerReleaseName(words, release),
                release.number == current
                    ? null
                    : () => onChange(
                        TrackerMoveToRelease(
                          number: number,
                          release: release.number,
                        ),
                      ),
                ticked: release.number == current,
                room: true,
              )
          else ...[
            for (final release in mine)
              _item(
                '$prefix-release-in-$release',
                releases.nameOf(words, release),
                null,
                ticked: true,
                room: true,
              ),
            const Divider(height: 9),
          ],
          if (widget.adding && addable.isNotEmpty)
            SubmenuButton(
              key: ValueKey('$prefix-release-add'),
              style: panelMenuItemStyle(theme),
              menuStyle: panelMenuStyle(theme),
              leadingIcon: const SizedBox(width: 14),
              menuChildren: [
                for (final release in addable)
                  _item(
                    '$prefix-release-add-${release.number}',
                    trackerReleaseName(words, release),
                    () => onChange(
                      TrackerMoveToRelease(
                        number: number,
                        release: release.number,
                        add: true,
                      ),
                    ),
                    room: true,
                  ),
              ],
              child: Text(words.trackerReleaseAddTo),
            ),
          _item(
            '$prefix-release-new',
            words.trackerReleaseNew,
            widget.onNewRelease,
            room: true,
          ),
          if (moves && current != null)
            _item(
              '$prefix-release-take-out',
              words.trackerReleaseTakeOut,
              () =>
                  onChange(TrackerMoveToRelease(number: number, release: null)),
              room: true,
            )
          else if (!moves) ...[
            if (mine.any(releases.isOpen)) const Divider(height: 9),
            for (final release in mine)
              if (releases.isOpen(release))
                _item(
                  '$prefix-release-take-out-$release',
                  words.trackerReleaseTakeOutOf(
                    releases.nameOf(words, release),
                  ),
                  () => onChange(
                    TrackerMoveToRelease(
                      number: number,
                      release: null,
                      from: release,
                    ),
                  ),
                  room: true,
                ),
          ],
        ]),
        builder: (context, menu, _) => releaseButton(menu),
      ),
      if (widget.foundInReadOnly) ...[
        if (found != null && bar != null) foundInButton(null),
      ] else if (releases.closed.isNotEmpty || found != null)
        MenuAnchor(
          controller: _foundInMenu,
          style: panelMenuStyle(theme),
          menuChildren: WindowSized.all([
            for (final row in releases.closed)
              _item(
                '$prefix-found-in-${row.number}',
                trackerReleaseName(words, row.toItem()),
                row.number == found
                    ? null
                    : () => onChange(
                        TrackerSetFoundIn(number: number, release: row.number),
                      ),
              ),
            if (found != null)
              _item(
                '$prefix-found-in-none',
                words.trackerReleaseFoundInNone,
                () =>
                    onChange(TrackerSetFoundIn(number: number, release: null)),
              ),
          ]),
          builder: (context, menu, _) => foundInButton(menu),
        ),
    ];
    if (bar != null) {
      return Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        children: buttons,
      );
    }
    final gap = widget.onGrid
        ? TrackerGrid.of(ConsoleFont.of(context)).across(2)
        : 4.0;
    return Wrap(
      spacing: gap,
      runSpacing: widget.onGrid ? 0 : 4,
      children: buttons,
    );
  }
}

/// Asks the owner the name of a new release: a version or a word, such as
/// «hotfix 0.5.1». Null when cancelled or left empty; else the name,
/// trimmed.
Future<String?> trackerAskReleaseName(BuildContext context) async {
  final named = await showAppDialog<String>(
    dialog: ActOf.releaseName,
    context: context,
    builder: (context) => const _ReleaseNameDialog(),
  );
  final title = named?.trim();
  return title == null || title.isEmpty ? null : title;
}

class _ReleaseNameDialog extends StatefulWidget {
  const _ReleaseNameDialog();

  @override
  State<_ReleaseNameDialog> createState() => _ReleaseNameDialogState();
}

class _ReleaseNameDialogState extends State<_ReleaseNameDialog> {
  final _field = TextEditingController();

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    void make() => Navigator.of(context).pop(_field.text);
    return AppDialog(
      title: words.trackerReleaseNewTitle,
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(words.stopCancel),
        ),
        FilledButton(onPressed: make, child: Text(words.trackerNewCreate)),
      ],
      children: [
        TextField(
          key: const ValueKey('tracker-release-name-field'),
          controller: _field,
          autofocus: true,
          decoration: InputDecoration(hintText: words.trackerReleaseNewHint),
          onSubmitted: (_) => make(),
        ),
      ],
    );
  }
}

/// The heading of the section of a release's request that lists its
/// composition, in English as the feed's notes are
/// (`TrackerComposition.heading` of the helper).
const trackerCompositionHeading = '## Composition';

/// A line of the section: `- #<number> <title>`, the commit of the task's
/// snapshot after the number once the release is closed. A task with no
/// title has no space after it (`- #5`), as an editor trimming the ends of
/// lines leaves `- #5 `; the helper's pattern is the same
/// (`TrackerComposition`).
final _compositionLine = RegExp(r'^- #(\d+)(?: @([0-9a-f]{7,40}))?(?: (.*))?$');

/// Whether [line] belongs to the section it follows: blank, or a task's.
bool _inComposition(String line) =>
    line.trim().isEmpty || line.startsWith('- #');

/// The tasks a release's request [body] lists in its `## Composition`, as
/// the helper reads them (`TrackerComposition.parse`): the blank lines and
/// those starting `- #` after the heading, up to any other line; one not of
/// the shape of a task is left out. A closed release is what this section
/// says it shipped. Null when the body has no such section.
List<TrackerReleaseTask>? trackerShippedComposition(String body) {
  var found = false;
  final tasks = <TrackerReleaseTask>[];
  for (final raw in body.split('\n')) {
    final line = raw.endsWith('\r') ? raw.substring(0, raw.length - 1) : raw;
    if (line == trackerCompositionHeading) {
      found = true;
      tasks.clear();
      continue;
    }
    if (!found) continue;
    if (!_inComposition(line)) break;
    final match = _compositionLine.firstMatch(line);
    final number = int.tryParse(match?[1] ?? '');
    if (match == null || number == null || number <= 0) continue;
    tasks.add((number: number, title: match[3] ?? ''));
  }
  return found ? tasks : null;
}

/// [body] without its section `## Composition`: a release's request as the
/// owner reads it, its tasks listed apart.
String trackerWithoutComposition(String body) {
  final kept = <String>[];
  var inSection = false;
  for (final raw in body.split('\n')) {
    final line = raw.endsWith('\r') ? raw.substring(0, raw.length - 1) : raw;
    if (line == trackerCompositionHeading) {
      inSection = true;
      continue;
    }
    if (inSection) {
      if (_inComposition(line)) continue;
      inSection = false;
    }
    kept.add(raw);
  }
  return kept.join('\n');
}
