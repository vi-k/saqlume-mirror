import 'package:flutter/widgets.dart';

/// How wide the console lies under the changes the centre shows: as wide as
/// it is without them ([WindowLayout.consoleWidth]), whatever the list in the
/// right panel takes, so that a look at the changes sends its program no new
/// size. Null while the centre shows none.
class ConsoleWidth extends InheritedWidget {
  const ConsoleWidth({super.key, required this.width, required super.child});

  final double? width;

  static double? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ConsoleWidth>()?.width;

  @override
  bool updateShouldNotify(ConsoleWidth old) => old.width != width;
}
