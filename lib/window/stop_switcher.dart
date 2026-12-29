import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../panel/compact_block.dart' show HereRowGround, hereFrame, quieted;
import '../panel/hover_card.dart';
import '../shared/window_measure.dart';

/// One row of [StopSwitcher]: a stop of Control-Tab as the list says it,
/// its name in [colour] or in the panel's words where it has none, and
/// after it, quieter, the tab of the place the stop shows, as its tab is
/// named on the bar; none for a page itself (task 293). [stop]
/// is what the row stands for: a press hands it back, and it keys the row,
/// so that a row closed under the pointer takes its press away with it
/// rather than giving it to the row that comes into its place.
typedef SwitcherRow = ({
  Object stop,
  Widget sign,
  String name,
  Color? colour,
  String? tab,
  String? where,
});

/// The whole of Control-Tab's round, shown while Control is held: «можем по
/// какому-то сочетанию клавиш показывать весь стек?» (the owner, task 166),
/// and his choice of a list under the held Control, as ⌘Tab shows the apps.
///
/// The rows in the round's order, the one the centre stands on framed as
/// the panel frames the row in front of the owner ([HereRowGround]). A
/// press on a row picks it. Keys are the window's: this only shows.
class StopSwitcher extends StatefulWidget {
  const StopSwitcher({
    super.key,
    required this.rows,
    required this.at,
    required this.onPick,
  });

  final List<SwitcherRow> rows;

  /// Which row the centre stands on; none when below zero.
  final int at;

  /// A press on a row: its [SwitcherRow.stop].
  final void Function(Object stop) onPick;

  /// How high one row stands, for the list to scroll the framed one into
  /// sight: a row of the panel's.
  static const rowHeight = 22.0;

  /// The side of a row's sign: the panel's marks'.
  static const signSide = 14.0;

  @override
  State<StopSwitcher> createState() => _StopSwitcherState();
}

class _StopSwitcherState extends State<StopSwitcher> {
  /// The narrowest the list stands, over names of a letter or two: a card
  /// still, not a strip.
  static const _least = 120.0;

  final _scroll = ScrollController();

  @override
  void didUpdateWidget(StopSwitcher old) {
    super.didUpdateWidget(old);
    if (old.at != widget.at) _keepInSight();
  }

  @override
  void initState() {
    super.initState();
    _keepInSight();
  }

  /// The framed row in sight, the list scrolled no further than it needs.
  void _keepInSight() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients || widget.at < 0) return;
      final position = _scroll.position;
      final row = WindowMeasure.of(context)(StopSwitcher.rowHeight);
      final top = widget.at * row;
      final bottom = top + row;
      final shown = position.pixels;
      final seen = shown + position.viewportDimension;
      if (top < shown) {
        _scroll.jumpTo(top);
      } else if (bottom > seen) {
        _scroll.jumpTo(bottom - position.viewportDimension);
      }
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // The panel's small type, as its rows write it, and measured in it: the
    // style around the card is no Material's, and measured in that the list
    // stood nearly as wide as the screen over names a few letters long
    // (the owner, task 166: «панель растягивается почти на всю ширину
    // экрана, хотя тексты в ней гораздо уже», «размер шрифта надо уменьшить
    // - сделай как в других панелях»).
    final theme = Theme.of(context);
    final style = theme.textTheme.bodySmall;
    final quiet = quieted(theme, style);
    final scale = MediaQuery.textScalerOf(context);
    final measure = WindowMeasure.of(context);
    double wide(String text, TextStyle? style) {
      final painter = TextPainter(
        text: TextSpan(text: text, style: style),
        textDirection: TextDirection.ltr,
        textScaler: scale,
        maxLines: 1,
      )..layout();
      final width = painter.width;
      painter.dispose();
      return width;
    }

    // The name and, after a colon, the tab, as the tabs' groups write
    // theirs: «во вкладках группах давай двоеточие использовать вместо
    // средней точки» (the owner, task 125).
    double named(SwitcherRow row) =>
        wide(row.name, style) +
        switch (row.tab) {
          final tab? => wide(': $tab', quiet),
          null => 0.0,
        };

    // As wide as its widest row: sign, gaps, name, tab and where, the card's
    // own air and the frame's on both sides; no narrower than [_least], and
    // no wider than the window leaves it.
    var widest = 0.0;
    for (final row in widget.rows) {
      final where = row.where == null ? 0.0 : 12 + wide(row.where!, quiet);
      final width = measure(StopSwitcher.signSide) + 6 + named(row) + where;
      if (width > widest) widest = width;
    }
    final want = widest + 2 * 8 + 2 * 12 + 2;
    return LayoutBuilder(
      builder: (context, room) => Center(
        child: SizedBox(
          width: want.clamp(
            _least,
            room.maxWidth - 32 < _least ? _least : room.maxWidth - 32,
          ),
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: room.maxHeight * 0.7),
            child: HoverCardSurface(
              children: [
                Flexible(
                  child: ListView.builder(
                    controller: _scroll,
                    shrinkWrap: true,
                    itemCount: widget.rows.length,
                    itemExtent: measure(StopSwitcher.rowHeight),
                    itemBuilder: (context, index) {
                      final row = widget.rows[index];
                      final line = InkWell(
                        key: ValueKey('switcher-row-$index'),
                        borderRadius: BorderRadius.circular(6),
                        onTap: () => widget.onPick(row.stop),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          child: Row(
                            children: [
                              SizedBox.square(
                                dimension: measure(StopSwitcher.signSide),
                                child: FittedBox(child: row.sign),
                              ),
                              const SizedBox(width: 6),
                              // The name first: both whole while they fit;
                              // when they do not, the project gives way, down
                              // to half the room, and ends in an ellipsis
                              // rather than running off the card (the review
                              // of task 166). Even halves cut a long name
                              // beside a short project with room to spare
                              // (its second review).
                              Expanded(
                                child: LayoutBuilder(
                                  builder: (context, box) {
                                    final room = box.maxWidth;
                                    final where = row.where;
                                    final placed = where == null
                                        ? 0.0
                                        : 12 + wide(where, quiet);
                                    final name = math.min(
                                      named(row).ceilToDouble(),
                                      math.max(room - placed, room / 2),
                                    );
                                    final nameStyle = switch (row.colour) {
                                      final colour? => style?.copyWith(
                                        color: colour,
                                      ),
                                      null => style,
                                    };
                                    // The tab keeps its room and the
                                    // place's name gives way first, down to
                                    // half: two tabs of one place told apart
                                    // under a long name (the review of task
                                    // 293).
                                    final tab = row.tab;
                                    final tabWide = tab == null
                                        ? 0.0
                                        : wide(': $tab', quiet).ceilToDouble();
                                    final tabRoom = math.min(
                                      tabWide,
                                      math.max(
                                        name -
                                            wide(
                                              row.name,
                                              style,
                                            ).ceilToDouble(),
                                        name / 2,
                                      ),
                                    );
                                    return Row(
                                      children: [
                                        SizedBox(
                                          width: name - tabRoom,
                                          child: Text(
                                            row.name,
                                            style: nameStyle,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                        if (tab != null)
                                          SizedBox(
                                            width: tabRoom,
                                            child: Text(
                                              ': $tab',
                                              style: quiet,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ),
                                        if (where != null) ...[
                                          const SizedBox(width: 12),
                                          Expanded(
                                            child: Text(
                                              where,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: quiet,
                                            ),
                                          ),
                                        ],
                                      ],
                                    );
                                  },
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                      // The whole row's height inside the frame: its stack
                      // lets a child be as low as it likes, and the row stood
                      // its words at the top, «сейчас выделенный ряд уходит
                      // наверх» (the owner at task 166's trial).
                      // Keyed by its stop: a row closed under the pointer
                      // takes the press with it.
                      return KeyedSubtree(
                        key: ValueKey(row.stop),
                        child: index == widget.at
                            ? HereRowGround(
                                key: const ValueKey('switcher-here'),
                                frame: hereFrame(theme),
                                around: true,
                                child: SizedBox.expand(child: line),
                              )
                            : line,
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
