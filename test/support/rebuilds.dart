import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// Counts every widget built again, whatever it is: a new part of the window
/// is watched by the cases that read this without a word in them.
///
/// Only what was built before and is built once more is told by the framework
/// ([debugOnRebuildDirtyWidget]): the roots of a rebuild and all under them
/// that is not the same widget. What came to the tree anew is not.
class Rebuilds {
  Rebuilds._();

  /// Counting till the end of the case.
  factory Rebuilds.watch() {
    final before = debugOnRebuildDirtyWidget;
    final rebuilds = Rebuilds._();
    debugOnRebuildDirtyWidget = (element, _) {
      final type = element.widget.runtimeType;
      if (!_isScope(type)) {
        rebuilds.byType[type] = (rebuilds.byType[type] ?? 0) + 1;
      }
    };
    addTearDown(() => debugOnRebuildDirtyWidget = before);
    return rebuilds;
  }

  /// How many times a widget of each type was built again since [clear].
  final Map<Type, int> byType = {};

  int operator [](Type type) => byType[type] ?? 0;

  void clear() => byType.clear();

  /// A scope is what carries the news to those who selected of it: marked at
  /// each word, it builds nothing under it.
  static bool _isScope(Type type) => '$type'.startsWith('ScopeNotifier<');
}
