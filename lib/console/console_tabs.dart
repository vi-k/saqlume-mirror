import 'package:material_ui/material_ui.dart';

import '../markdown/md_glyphs.dart' show timeColour;
import '../tracker/tracker_grid.dart';
import 'console_palette.dart';
import 'picker_check.dart';
import 'prompt_rule.dart';

/// Tabs on the console's grid, as Claude Code's picker draws them: the one
/// [shown] filled with [fill], its word bold in the page's ground; the
/// others quiet. A press opens one ([onTap]). The picker's questions stand
/// on them in the teal of its questions, «Вкладки — Т-А» (the owner's task
/// 209, 2026-12-10), and the offers under History's prompt in the colour
/// that calls the owner (task 219, «В-А»): one part for both, «одна
/// общая часть, одна правка меняет обе».
final class ConsoleTabs extends StatelessWidget {
  const ConsoleTabs({
    super.key,
    required this.grid,
    required this.labels,
    required this.keys,
    required this.shown,
    required this.onTap,
    required this.fill,
    required this.name,
    this.checks,
  });

  final TrackerGrid grid;
  final List<String> labels;

  /// The tabs' keys, `<name>-<key>`.
  final List<String> keys;
  final String name;
  final int shown;
  final ValueChanged<int> onTap;

  /// A [PickerCheck] before each tab's word, on or not, none where null: the
  /// picker's questions answered (task 628). On the tab [shown] it wears the
  /// page's ground, on the others [fill].
  final List<bool?>? checks;

  /// The ground of the tab [shown].
  final Color fill;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final console = consoleTheme(brightness);
    final quiet = grid.text.copyWith(
      color: timeColour(brightness, console.foreground),
    );
    final open = grid.bold.copyWith(color: console.background);
    return Padding(
      // Each tab a cell wider either side: its words in the column of the
      // words under it.
      padding: EdgeInsets.only(
        left: grid.across(PromptFrame.lead) - grid.cell.width,
      ),
      child: Wrap(
        children: [
          for (final (at, label) in labels.indexed)
            MouseRegion(
              cursor: SystemMouseCursors.click,
              child: GestureDetector(
                key: ValueKey('$name-${keys[at]}'),
                behavior: HitTestBehavior.opaque,
                onTap: () => onTap(at),
                child: ColoredBox(
                  color: at == shown ? fill : const Color(0x00000000),
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: grid.cell.width),
                    child: _word(
                      Text(
                        label,
                        style: at == shown ? open : quiet,
                        strutStyle: grid.strut,
                      ),
                      switch (checks?[at]) {
                        final on? => PickerCheck(
                          grid: grid,
                          on: on,
                          fill: at == shown ? console.background : fill,
                          tick: at == shown ? fill : console.background,
                          edge: at == shown ? console.background : quiet.color!,
                        ),
                        null => null,
                      },
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// [word] after its [check], where it has one.
  static Widget _word(Widget word, PickerCheck? check) => check == null
      ? word
      : Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            check,
            Flexible(child: word),
          ],
        );
}
