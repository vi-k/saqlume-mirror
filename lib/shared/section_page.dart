import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import 'window_measure.dart';

/// The frame every section of the dashboard shares: one heading, one scrolling
/// column, the same margins.
class SectionPage extends StatefulWidget {
  const SectionPage({
    super.key,
    required this.title,
    required this.children,
    this.trailing,
    this.under,
    this.scrollKey,
  });

  final String title;
  final List<Widget> children;

  /// Shown beside the heading — a count, a state, anything that qualifies the
  /// whole section rather than one row of it.
  final Widget? trailing;

  /// Right under the heading, beside [trailing] and not below it.
  final Widget? under;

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
            crossAxisAlignment: widget.under == null
                ? CrossAxisAlignment.center
                : CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.title,
                      style: Theme.of(context).textTheme.headlineSmall,
                    ),
                    ?widget.under,
                  ],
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

/// One card of a [SectionPage]: a title, a sentence under it, and what it
/// holds below.
class SectionCard extends StatelessWidget {
  const SectionCard({
    super.key,
    required this.title,
    this.description,
    this.trailing,
    this.children = const [],
  });

  final String title;

  /// The sentence under the title, where the title does not say it all.
  final String? description;

  /// A control small enough to stand beside the words instead of under them —
  /// a switch, and nothing wider.
  ///
  /// Nothing wider, because a `Row` gives a child that is not flexible all the
  /// width it asks for and hands the words what is left. A three-way choice
  /// asks for a great deal: on the owner's screen the language card came out
  /// with its sentence in a column six lines deep, and the sleep card with its
  /// title reading one letter per line and the choice running off the edge.
  /// Anything that wide belongs under the words, at the card's full width,
  /// which is [children].
  final Widget? trailing;

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final measure = WindowMeasure.of(context);
    // A Material rather than a coloured box: the switches inside paint their
    // ink on the nearest Material, and a box between them and it would swallow
    // both the ink and the tile's own background.
    // Denser than it was, and nothing is hidden to get there: eleven cards on
    // one page, each with a title, a sentence and a control, and the air
    // between them was most of its length. What went is air — twenty pixels a
    // card, a third of a window over the page — not a word of the explanations.
    return Container(
      margin: EdgeInsets.only(bottom: measure.gap(8)),
      child: Material(
        color: theme.colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: measure.card(12),
            vertical: measure.card(10),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title, style: theme.textTheme.titleMedium),
                        if (description case final description?) ...[
                          const SizedBox(height: 2),
                          Text(
                            description,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (trailing case final trailing?) ...[
                    const SizedBox(width: 10),
                    trailing,
                  ],
                ],
              ),
              if (children.isNotEmpty) ...[
                SizedBox(height: measure.card(8)),
                ...children,
              ],
            ],
          ),
        ),
      ),
    );
  }
}
