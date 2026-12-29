import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../app/action_log.dart';
import '../l10n/app_localizations.dart';
import '../shared/app_buttons.dart';
import '../shared/window_measure.dart';

/// A row that takes a press, lit under the pointer and while [chosen].
class ChangesRow extends StatefulWidget {
  const ChangesRow({
    super.key,
    required this.act,
    required this.onTap,
    required this.child,
    this.chosen = false,
  });

  /// How tall a row stands: a button of the window's rows and the air of the
  /// owner's density.
  static double heightOf(WindowMeasure measure) =>
      measure(rowActionHeight) + measure.rowAirAbove + measure.rowAirBelow;

  static const padding = 6.0;

  final Act act;
  final VoidCallback? onTap;
  final bool chosen;
  final Widget child;

  @override
  State<ChangesRow> createState() => _ChangesRowState();
}

class _ChangesRowState extends State<ChangesRow> {
  var _over = false;

  @override
  Widget build(BuildContext context) {
    final on = Theme.of(context).colorScheme.onSurface;
    final takes = widget.onTap != null;
    return Semantics(
      button: takes,
      selected: widget.chosen,
      child: MouseRegion(
        onEnter: (_) => setState(() => _over = true),
        onExit: (_) => setState(() => _over = false),
        child: PlainPress(
          act: widget.act,
          onPressed: widget.onTap,
          child: Container(
            height: ChangesRow.heightOf(WindowMeasure.of(context)),
            padding: const EdgeInsets.symmetric(horizontal: ChangesRow.padding),
            decoration: BoxDecoration(
              color: widget.chosen
                  ? on.withValues(alpha: 0.12)
                  : _over && takes
                  ? on.withValues(alpha: 0.06)
                  : null,
              borderRadius: BorderRadius.circular(4),
            ),
            child: Align(
              alignment: Alignment.centerLeft,
              widthFactor: 1,
              child: widget.child,
            ),
          ),
        ),
      ),
    );
  }
}

/// A strip in place of a rule while what is shown is of before, and the
/// helper works out the changes as they are.
class ChangesAwaiting extends StatelessWidget {
  const ChangesAwaiting({super.key, required this.height});

  final double height;

  @override
  Widget build(BuildContext context) => SizedBox(
    key: const ValueKey('changes-awaiting'),
    height: height,
    child: Center(
      child: LinearProgressIndicator(
        minHeight: math.min(height, 2),
        semanticsLabel: AppLocalizations.of(context)!.changesReading,
      ),
    ),
  );
}
