import 'package:material_ui/material_ui.dart';

import '../core/model/held_view.dart';

/// The turn of a board's plates from one view to another, those in sight at
/// once and the rest over the frames after.
///
/// A project's epics keep hundreds of plates, and to build them all took up to
/// a second with nothing on the screen meanwhile: «на большом кол-ве задач
/// кнопки нажимаются с задержкой» (the owner, 2026-12-29, task 619). A plate
/// that waits stands as it was in the view before, so that the board keeps its
/// length and what the plate read stays read.
///
/// One of a board, kept in its state.
class TrackerPlateTurns {
  /// How many plates turn in a frame after the first.
  static const _atOnce = 40;

  final _waiting = <_TrackerPlateTurnState>{};
  var _last = 0;
  var _ticking = false;

  /// Begins a build of the board: its plates count from the top again.
  void begin() => _last = 0;

  /// The place of the next plate from the top.
  int next() => _last++;

  void _wait(_TrackerPlateTurnState plate) {
    _waiting.add(plate);
    if (_ticking) return;
    _ticking = true;
    WidgetsBinding.instance.addPostFrameCallback(_tick);
  }

  void _tick(Duration _) {
    _ticking = false;
    final waiting = _waiting.toList()
      ..sort((a, b) => a.widget.order.compareTo(b.widget.order));
    for (final plate in waiting.take(_atOnce)) {
      plate._turn();
    }
    if (_waiting.isEmpty) return;
    _ticking = true;
    WidgetsBinding.instance.addPostFrameCallback(_tick);
  }
}

/// One plate of a board, [child] in [view]. It turns with the board when it is
/// in sight or over it, and else waits for its [turns].
///
/// Its key is the item's: what waits is of the same item as what comes.
class TrackerPlateTurn extends StatefulWidget {
  const TrackerPlateTurn({
    required super.key,
    required this.turns,
    required this.order,
    required this.view,
    required this.child,
  });

  final TrackerPlateTurns turns;

  /// Its place from the top of the board.
  final int order;
  final HeldView view;
  final Widget child;

  @override
  State<TrackerPlateTurn> createState() => _TrackerPlateTurnState();
}

class _TrackerPlateTurnState extends State<TrackerPlateTurn> {
  // Set as the state begins: a value made at its first reading, in
  // [didUpdateWidget], would be the new one.
  late HeldView _view;
  late Widget _shown;

  @override
  void initState() {
    super.initState();
    _take();
  }

  @override
  void didUpdateWidget(TrackerPlateTurn old) {
    super.didUpdateWidget(old);
    if (old.turns != widget.turns) old.turns._waiting.remove(this);
    if (widget.view == _view || _isInSight) {
      _take();
    } else {
      widget.turns._wait(this);
    }
  }

  @override
  void dispose() {
    widget.turns._waiting.remove(this);
    super.dispose();
  }

  void _take() {
    widget.turns._waiting.remove(this);
    _view = widget.view;
    _shown = widget.child;
  }

  void _turn() => setState(_take);

  /// No plate is lower than this, with the room under it, in points.
  static const _least = 20.0;

  /// About how high a plate stands, or a row of them in the line, and how many
  /// there are in a row.
  static (double, int) _usual(HeldView view) => switch (view) {
    HeldView.full => (34, 1),
    HeldView.compact => (26, 1),
    HeldView.line => (26, 6),
  };

  /// Whether the plate may stand in sight after the turn, or over what does.
  ///
  /// At the top of the board a guess does: a plate missed turns a frame later
  /// where it stands. Scrolled down, one missed over the edge would move what
  /// the owner reads as it turned, so there it is counted by the lowest plate,
  /// and in the line, where a row holds no one knows how many, all turn.
  bool get _isInSight {
    final position = Scrollable.maybeOf(context, axis: Axis.vertical)?.position;
    if (position == null ||
        !position.hasPixels ||
        !position.hasViewportDimension) {
      return true;
    }
    final room = position.viewportDimension;
    if (position.pixels <= 0) {
      final (height, inRow) = _usual(widget.view);
      return widget.order <= room / height * inRow;
    }
    return widget.view == HeldView.line ||
        widget.order <= (position.pixels + room) / _least;
  }

  @override
  Widget build(BuildContext context) => _shown;
}
