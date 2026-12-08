import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

/// The frame every section of the dashboard shares: one heading, one scrolling
/// column, the same margins.
class SectionPage extends StatefulWidget {
  const SectionPage({
    super.key,
    required this.title,
    required this.children,
    this.trailing,
    this.scrollKey,
  });

  final String title;
  final List<Widget> children;

  /// Shown beside the heading — a count, a state, anything that qualifies the
  /// whole section rather than one row of it.
  final Widget? trailing;

  /// Given a key, the page comes back scrolled where it was left, kept in the
  /// page storage under it: the owner's word of 2026-11-01, for the Settings
  /// and the Overview, «сделай сохранение состояния скролла … у Происшествий
  /// не надо». Without one it opens at its top.
  final Key? scrollKey;

  @override
  State<SectionPage> createState() => _SectionPageState();
}

class _SectionPageState extends State<SectionPage> {
  ScrollController? _scroll;

  /// Where the page was left, while it has not been reached yet.
  ///
  /// A page comes back shorter than it was left: on its first frames the
  /// cards that ask the helper have not been answered and draw nothing. The
  /// scroll view's own keeping cut the place to that shorter end and kept the
  /// cut one — the owner's «состояние сбросилось» of 2026-11-01. So the place
  /// is kept here, and gone back to as the page grows, until it is reached or
  /// the owner scrolls himself.
  double? _wanted;

  /// Whether the change being told is this page's own going back.
  var _going = false;

  @override
  void initState() {
    super.initState();
    final key = widget.scrollKey;
    if (key == null) return;
    final left = PageStorage.maybeOf(context)
        ?.readState(context, identifier: key);
    _wanted = left is double ? left : null;
    _scroll = ScrollController(
      initialScrollOffset: _wanted ?? 0,
      keepScrollOffset: false,
    );
  }

  @override
  void dispose() {
    _scroll?.dispose();
    super.dispose();
  }

  void _keep(double offset) =>
      PageStorage.maybeOf(context)
          ?.writeState(context, offset, identifier: widget.scrollKey);

  /// The page has a new length: back to where it was left, as far as it
  /// reaches now.
  bool _measured(ScrollMetricsNotification note) {
    final wanted = _wanted;
    final scroll = _scroll;
    if (note.depth != 0) return false;
    if (wanted == null || scroll == null || !scroll.hasClients) return false;
    final metrics = note.metrics;
    if (metrics.pixels == wanted && wanted <= metrics.maxScrollExtent) {
      _wanted = null;
      return false;
    }
    final reach = wanted.clamp(
      metrics.minScrollExtent,
      metrics.maxScrollExtent,
    );
    if (reach == metrics.pixels) return false;
    _going = true;
    try {
      scroll.jumpTo(reach);
    } finally {
      _going = false;
    }
    if (reach == wanted) _wanted = null;
    return false;
  }

  bool _scrolled(ScrollNotification note) {
    // A field or a list inside a card scrolls too, and tells it here.
    if (note.depth != 0) return false;
    switch (note) {
      case UserScrollNotification(:final direction)
          when direction != ScrollDirection.idle:
        _wanted = null;
      // Set off from inside the page: a card the panel asked for coming into
      // view, a key pressed. Pulled back from beyond the end is the page's.
      case ScrollStartNotification(:final metrics)
          when !_going && _wanted != null && !metrics.outOfRange:
        _wanted = null;
      case ScrollUpdateNotification(:final metrics, :final scrollDelta?)
          when !_going && _wanted != null:
        // Pulled back from beyond the shorter end: the page's doing, not the
        // owner's. Moved from inside the page, by anything else: his.
        final before = metrics.pixels - scrollDelta;
        if (before <= metrics.maxScrollExtent + precisionErrorTolerance &&
            before >= metrics.minScrollExtent - precisionErrorTolerance) {
          _wanted = null;
        }
      default:
    }
    if (_wanted == null && note is ScrollUpdateNotification) {
      _keep(note.metrics.pixels);
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    // One column that is laid out whole, not a list that builds what shows.
    // A section is a page — a screen or three of cards already built as widgets
    // — so laziness saves nothing worth having, and it costs the thing the
    // compact panel needs: a place a screen down has no context to scroll to
    // until something has drawn it, and nothing does until it is scrolled to.
    final page = SingleChildScrollView(
      key: widget.scrollKey,
      controller: _scroll,
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  widget.title,
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
              ),
              ?widget.trailing,
            ],
          ),
          const SizedBox(height: 12),
          ...widget.children,
        ],
      ),
    );
    if (_scroll == null) return page;
    return NotificationListener<ScrollMetricsNotification>(
      onNotification: _measured,
      child: NotificationListener<ScrollNotification>(
        onNotification: _scrolled,
        child: page,
      ),
    );
  }
}

/// What a section says when it has nothing to show, which is not the same as
/// having nothing to say.
class EmptySectionNote extends StatelessWidget {
  const EmptySectionNote(this.message, {super.key});

  final String message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: theme.visualDensity == VisualDensity.compact
          ? const EdgeInsets.symmetric(vertical: 20, horizontal: 12)
          : const EdgeInsets.symmetric(vertical: 32, horizontal: 20),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: theme.colorScheme.outlineVariant),
      ),
      child: Text(
        message,
        textAlign: TextAlign.center,
        style: theme.textTheme.bodyMedium?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}
