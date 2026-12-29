import 'package:flutter/widgets.dart';
import 'package:scopo/scopo.dart';

import '../app/app_controller.dart';
import '../app/app_scope.dart';
import 'tracker_book.dart';

/// The window's book of the trackers as the widgets under it reach it, as
/// [AppScope] is for the controller: it notifies at every word of any
/// project's tracker, and a widget selects of it what it shows
/// ([TrackerSelector]).
abstract final class TrackerScope {
  /// A scope of [book] over what [builder] builds; with no book, what it
  /// builds alone. The book is not the scope's own.
  static Widget over(TrackerBook? book, {required WidgetBuilder builder}) =>
      switch (book) {
        final book? => ScopeNotifier<TrackerBook>.value(
          value: book,
          builder: builder,
        ),
        null => Builder(builder: builder),
      };

  /// The book, without a subscription; none with no scope above.
  static TrackerBook? maybeOf(BuildContext context) =>
      ScopeNotifier.maybeOf<TrackerBook>(context, listen: false);
}

/// A widget that selects [select] of the controller and the book of the
/// trackers above it and builds [builder] with it, rebuilt only when the
/// selection changes, whichever of the two told of it.
///
/// Both, because much of what a tracker shows is not in it: whether the
/// session that heard of an item lives, and what it does now, change with
/// the sessions, without a word of the book. For the same reason [select]
/// gives what is shown, the outcome of the function it is drawn from, and
/// not a list of what that function reads: one left out of such a list stands
/// still on the screen, and nothing says so.
class TrackerSelector<V> extends StatelessWidget {
  const TrackerSelector({
    super.key,
    required this.select,
    required this.builder,
  });

  final V Function(AppController controller, TrackerBook? book) select;
  final Widget Function(BuildContext context, V selected) builder;

  @override
  Widget build(BuildContext context) {
    final book = TrackerScope.maybeOf(context);
    final selected = AppScope.select(
      context,
      (controller) => select(controller, book),
    );
    if (book != null) {
      final controller = AppScope.of(context);
      ScopeNotifier.select<TrackerBook, V>(
        context,
        (book) => select(controller, book),
      );
    }
    return builder(context, selected);
  }
}
