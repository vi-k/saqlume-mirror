import 'package:flutter/widgets.dart';
import 'package:scopo/scopo.dart';

import 'app_controller.dart';

/// The controller as the widgets under it reach it: a [ScopeNotifier] over
/// it, and [select] for each value a widget shows.
///
/// The controller notifies on every word of the helper — a snapshot, an
/// answer about the phones, a hook's state — and a widget that listened to
/// all of it was rebuilt for each, whatever it showed. One that selects is
/// rebuilt only when what it selected compares otherwise than before.
abstract final class AppScope {
  /// A scope of [controller] over what [builder] builds. The controller is
  /// not its own: it is let go of by whoever made it.
  static Widget over(
    AppController controller, {
    required WidgetBuilder builder,
  }) => ScopeNotifier<AppController>.value(value: controller, builder: builder);

  /// The controller, without a subscription: for its methods.
  static AppController of(BuildContext context) =>
      ScopeNotifier.of<AppController>(context, listen: false);

  /// One value of the controller; [context] is rebuilt when it changes.
  ///
  /// Compared with `==`: a list or a map read from the controller is a new
  /// one at every reading, so it goes in a [Same].
  static V select<V>(
    BuildContext context,
    V Function(AppController controller) selector,
  ) => ScopeNotifier.select<AppController, V>(context, selector);
}

/// A widget that selects [select] of the controller above it and builds
/// [builder] with it, rebuilt only when the selection changes.
///
/// [builder] is meant to read the controller through what it is handed, and
/// nothing else of it but its methods: a value read past the selection is
/// drawn as it stood at the last change of the selection.
class AppSelector<V> extends StatelessWidget {
  const AppSelector({super.key, required this.select, required this.builder});

  final V Function(AppController controller) select;
  final Widget Function(BuildContext context, V selected) builder;

  @override
  Widget build(BuildContext context) =>
      builder(context, AppScope.select(context, select));
}

/// [value] compared by what it holds: a list, a set or a map by their
/// elements, deep down, and anything else by its own `==`.
///
/// The controller builds its lists anew at every reading, so two readings of
/// the same rows are two lists, and `==` alone would call every one a change.
@immutable
final class Same<T> {
  const Same(this.value);

  final T value;

  @override
  bool operator ==(Object other) =>
      other is Same<T> && sameDeep(value, other.value);

  @override
  int get hashCode => _hashDeep(value);

  @override
  String toString() => 'Same($value)';
}

/// Whether [a] and [b] hold the same: lists element by element, sets and maps
/// by their members, deep down; anything else by `==`.
bool sameDeep(Object? a, Object? b) {
  if (identical(a, b)) return true;
  switch ((a, b)) {
    case (final List<Object?> a, final List<Object?> b):
      if (a.length != b.length) return false;
      for (var i = 0; i < a.length; i++) {
        if (!sameDeep(a[i], b[i])) return false;
      }
      return true;
    case (final Set<Object?> a, final Set<Object?> b):
      return a.length == b.length && a.containsAll(b);
    case (final Map<Object?, Object?> a, final Map<Object?, Object?> b):
      if (a.length != b.length) return false;
      for (final MapEntry(:key, :value) in a.entries) {
        if (!b.containsKey(key) || !sameDeep(value, b[key])) return false;
      }
      return true;
  }
  return a == b;
}

int _hashDeep(Object? value) => switch (value) {
  final List<Object?> list => Object.hashAll(list.map(_hashDeep)),
  final Set<Object?> set => Object.hashAllUnordered(set),
  final Map<Object?, Object?> map => Object.hashAllUnordered(
    map.entries.map((entry) => Object.hash(entry.key, _hashDeep(entry.value))),
  ),
  _ => value.hashCode,
};
