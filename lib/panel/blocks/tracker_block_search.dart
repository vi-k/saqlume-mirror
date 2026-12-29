import 'package:material_ui/material_ui.dart';

import '../../app/action_log.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/search_field.dart';
import '../../tracker/tracker_book.dart';
import '../../tracker/tracker_filter.dart';
import '../block_fold.dart' show BlockFold;
import '../compact_block.dart';
import 'agent_marks.dart';

/// The search of a block of the tracker, [shelf]'s (tasks 82 and 596): the
/// magnifier of its heading and the line it opens under the heading. The
/// block's state keeps one, asks [shown] in each build, and draws [sign] and
/// [line] by what it answered. The words are the book's to keep, till the
/// window quits ([TrackerBook.search]).
class TrackerBlockSearch {
  TrackerBlockSearch(this.shelf, this._setState);

  final TrackerShelf shelf;

  /// Builds the block again.
  final void Function(VoidCallback change) _setState;

  /// The trackers, by their main copies, whose search line the magnifier
  /// opened or the owner typed in: the line of each stays till it is closed,
  /// emptied by the keys too. It stands as well while the block's search
  /// keeps words, which outlive the block.
  final _opened = <String>{};

  /// The tracker whose line takes the keys as it is built: the magnifier has
  /// just opened it. For that one build: brought back by a press elsewhere,
  /// by a fold or by the session of another project, the line would take the
  /// keys from whoever has them.
  String? _takesKeys;

  /// Whether the line stands in the block of [project]'s tracker, folded by
  /// [fold] or not.
  bool shown(TrackerBook book, String project, BlockFold? fold) {
    if (fold?.folded ?? false) _takesKeys = null;
    return _opened.contains(project) ||
        book.search(project, shelf: shelf).isNotEmpty;
  }

  /// Empties the search and takes the line away.
  void close(TrackerBook book, String project) {
    book.setSearch(project, '', shelf: shelf);
    _setState(() => _opened.remove(project));
  }

  /// The magnifier. Folded, the block shows no line, and the magnifier opens
  /// it rather than closes, the words kept. [colour] lights it.
  Widget sign(
    AppLocalizations words,
    TrackerBook book,
    String project,
    BlockFold? fold, {
    Color? colour,
  }) {
    final open = shown(book, project, fold) && !(fold?.folded ?? false);
    return BlockAction.sign(
      key: ValueKey(shelf.keyOf('tracker-search')),
      sign: AgentMark(AgentSign.magnifier, size: 12, color: colour),
      tooltip: words.trackerSearchTip,
      act: Act(OwnerAction.searchToggle, what: shelf, on: !open),
      onPressed: () {
        if (open) return close(book, project);
        fold?.bringIn();
        _setState(() {
          _opened.add(project);
          _takesKeys = project;
        });
      },
    );
  }

  /// The line under the heading.
  Widget line(
    BuildContext context,
    AppLocalizations words,
    TrackerBook book,
    String project,
  ) {
    final takesKeys = _takesKeys == project;
    if (takesKeys) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _takesKeys = null);
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: SearchField(
        key: ValueKey(shelf.keyOf('tracker-search-$project')),
        name: shelf.keyOf('tracker-search'),
        style: Theme.of(context).textTheme.bodySmall,
        hint: words.trackerSearchHint,
        initial: book.search(project, shelf: shelf),
        takesKeys: takesKeys,
        onChanged: (typed) {
          _opened.add(project);
          book.setSearch(project, typed, shelf: shelf);
        },
        onClose: () => close(book, project),
      ),
    );
  }
}
