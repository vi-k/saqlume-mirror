import 'package:material_ui/material_ui.dart';

import '../app/action_log.dart';
import '../core/model/held_view.dart';
import '../l10n/app_localizations.dart';
import '../panel/blocks/agent_marks.dart';
import '../panel/compact_block.dart' show HoverGround;
import '../shared/app_buttons.dart' show PlainPress;
import '../shared/row_parts.dart';
import '../shared/window_measure.dart';
import 'console_palette.dart';

/// The views of the tasks held and in progress as tabs, all three in sight and
/// the one in force lit: «переключение режимов Полностью, Компактно, В строку
/// сделай в виде вкладок» (the owner, 2026-12-29, task 619). One button went
/// round them till then (task 237).
///
/// At the right of the bar of tabs, over a Conversation and over «In
/// progress», they are as the tabs of a file's look; on an epic's page, with
/// its [band], as its «Tasks» and «Conversation». Signs alone, the name in the
/// tooltip: «набор А, только значки» (2026-12-29). They are as wide whichever
/// is lit, so none leaves the pointer.
///
/// A press on the one lit is told too: the view is the owner's from then on
/// and follows the setting no more ([HeldPlace]).
///
/// The one pressed is lit in a frame of its own, and [onView] is called after
/// it: a long board scrolled down turns whole, and the press would show no
/// sooner than that («кнопки нажимаются с задержкой», 2026-12-29).
class HeldViewTabs extends StatefulWidget {
  const HeldViewTabs({
    super.key,
    required this.view,
    required this.onView,
    this.band,
    this.tight = false,
  });

  final HeldView view;
  final ValueChanged<HeldView> onView;

  /// The words of an epic's band and its quiet ones; null in the bar of tabs.
  final ({Color words, Color quiet})? band;

  /// Whether the room round the signs is given up, in a bar with no room.
  final bool tight;

  /// These, [tight] or not.
  HeldViewTabs drawn({required bool tight}) => HeldViewTabs(
    key: key,
    view: view,
    onView: onView,
    band: band,
    tight: tight,
  );

  static double _side({required bool tight}) => tight ? 3 : 8;

  /// How wide they stand, in points.
  static double widthOf(BuildContext context, {required bool tight}) =>
      HeldView.values.length *
      (WindowMeasure.of(context)(rowMarkWidth) + _side(tight: tight) * 2);

  static AgentSign signOf(HeldView view) => switch (view) {
    HeldView.full => AgentSign.heldFull,
    HeldView.compact => AgentSign.heldCompact,
    HeldView.line => AgentSign.heldLine,
  };

  static String nameOf(AppLocalizations words, HeldView view) => switch (view) {
    HeldView.full => words.heldViewFull,
    HeldView.compact => words.heldViewCompact,
    HeldView.line => words.heldViewLine,
  };

  @override
  State<HeldViewTabs> createState() => _HeldViewTabsState();
}

class _HeldViewTabsState extends State<HeldViewTabs> {
  /// The one pressed, till [HeldViewTabs.onView] has it.
  HeldView? _pressed;

  void _press(HeldView view) {
    final waits = _pressed != null;
    setState(() => _pressed = view);
    if (waits) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final pressed = _pressed!;
      setState(() => _pressed = null);
      widget.onView(pressed);
    });
  }

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [for (final each in HeldView.values) _tab(context, each)],
  );

  Widget _tab(BuildContext context, HeldView each) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final measure = WindowMeasure.of(context);
    final on = each == (_pressed ?? widget.view);
    final name = HeldViewTabs.nameOf(AppLocalizations.of(context)!, each);
    final HeldViewTabs(:band, :tight) = widget;
    final act = Act(
      OwnerAction.conversationView,
      what: ActOf.heldItem,
      to: each,
    );
    void press() => _press(each);
    return Tooltip(
      message: name,
      excludeFromSemantics: true,
      child: Semantics(
        button: true,
        selected: on,
        label: name,
        onTap: acted(act, press),
        excludeSemantics: true,
        child: PlainPress(
          key: ValueKey('held-view-${each.name}'),
          act: act,
          onPressed: press,
          child: HoverGround(
            child: Container(
              height: measure(band == null ? 22 : 26),
              padding: EdgeInsets.symmetric(
                horizontal: HeldViewTabs._side(tight: tight),
              ),
              decoration: band == null
                  ? BoxDecoration(
                      color: on
                          ? consoleTheme(theme.brightness).background
                          : null,
                    )
                  : BoxDecoration(
                      border: Border(
                        bottom: BorderSide(
                          width: 2,
                          color: on ? band.words : Colors.transparent,
                        ),
                      ),
                    ),
              child: SizedBox(
                width: measure(rowMarkWidth),
                child: Center(
                  child: AgentMark(
                    HeldViewTabs.signOf(each),
                    size: 15,
                    color: switch (band) {
                      final band? => on ? band.words : band.quiet,
                      null => on ? scheme.onSurface : scheme.onSurfaceVariant,
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
