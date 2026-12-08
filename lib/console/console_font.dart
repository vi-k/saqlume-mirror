import 'package:flutter/widgets.dart';
import 'package:xterm2/xterm.dart';

import 'console_palette.dart';

/// The style the consoles, the terminals and the markdown grid below are
/// drawn in: the console's own, in the family the owner chose in Settings.
class ConsoleFont extends InheritedWidget {
  const ConsoleFont({required this.style, required super.child, super.key});

  final TerminalStyle style;

  /// The style above [context], or the console's default where none is.
  static TerminalStyle of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ConsoleFont>()?.style ??
      consoleTextStyle;

  @override
  bool updateShouldNotify(ConsoleFont oldWidget) => oldWidget.style != style;
}
