import 'package:flutter/widgets.dart';

import '../markdown/md_grid_view.dart' show MdGridChosen;
import 'conversation_offers.dart' show ConversationOffers;
import 'conversation_view.dart' show WindowWays;
import 'session_words.dart' show HeldTasks, SessionWordsField;

/// History, handed down from the window's centre to the frame round the
/// agent, which lays it over the whole agent while its tab is shown
/// ([full]): «беседу сделать отдельной вкладкой
/// наравне с Консолью» (the owner's task 74, 2026-12-03). Round the frame
/// with its tab not shown too. It stood under the console as a drawer as
/// well, over the bottom terminal's strip, its height taken from the
/// agent, from «перемести историю вниз между сводкой и терминалом» (the
/// owner, 2026-11-26) until «убери Беседу из Консоли» (2026-12-04).
final class HistorySlot extends InheritedWidget {
  const HistorySlot({
    super.key,
    this.full = false,
    this.chosen,
    this.rule,
    this.prompt,
    this.offers,
    this.held,
    this.page,
    this.header,
    this.headerLines,
    this.onHeaderLines,
    this.headersBeside,
    this.windowWays,
    required this.ground,
    required super.child,
  });

  /// Whether its tab is shown: History over the whole agent, its console
  /// unseen under it: «нужна возможность быстрого открытия истории на всю
  /// высоту - т.е. закрывая консоль полностью» (the owner, 2026-11-27).
  final bool full;

  /// What its page has chosen, for the console under it to copy with
  /// Command-C and to let go as it chooses its own: the page takes no keys
  /// ([MdGridView.chosen]).
  final MdGridChosen? chosen;

  /// The line between the plates and History's page under them: «сводка
  /// пусть отделяется полосой от шапки, где эпик и задача» (the owner's
  /// task 614, 2026-12-29). None, none drawn.
  final Color? rule;

  /// Its own prompt, at its foot under its page ([ConversationPrompt]):
  /// «беседе нужно собственное поле для ввода промпта прям из Беседы» (the
  /// owner's task 74, 2026-12-03).
  final Widget? prompt;

  /// The offers waiting for the owner on the tasks the session holds or
  /// leads, under its prompt ([ConversationOffers], task 219): no higher
  /// than [offersShare] of History's height ([footIn]).
  final Widget? offers;

  /// The most of History's height the offers under its prompt take: «Список
  /// не выше трети высоты Беседы» (task 219, requirement 12).
  static const offersShare = 1 / 3;

  /// What stands at the foot of History's page, History [height] high: its
  /// own [prompt], and the [offers] under it, no higher than
  /// [offersShare] of it. Together they take what they are given at most:
  /// what the prompt says over its field gives way before the field goes
  /// past the edge (task 481).
  Widget footIn(double height) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      if (prompt case final prompt?) Flexible(child: prompt),
      if (offers case final offers?)
        ConstrainedBox(
          key: const ValueKey('history-offers'),
          constraints: BoxConstraints(maxHeight: height * offersShare),
          child: offers,
        ),
    ],
  );

  /// The tracker's tasks the session holds, whose plates stand over
  /// its page ([SessionWordsField.held]); none, none stand.
  final HeldTasks? held;

  /// Its page while its tab is shown, its filters over its top
  /// (`ConversationView.tabs`); none else. The filters stood in a row of
  /// their own at the foot of its header, on its [rule], from «вкладки
  /// Фильтров перенеси в шапку отдельной строкой» (the owner's task 74,
  /// 2026-12-04) till «и убери освободившуюся строку в шапке Беседы»
  /// (task 225, 2026-12-08); on the terminal's strip before that.
  final Widget? page;

  /// Wraps the plates standing over its page while its tab is shown: a
  /// press there leaves its own [prompt] the keys, which copy the words
  /// chosen in it with Command-C, as a press on its [page] does (the
  /// owner's task 381). None, the plates stand as they are.
  final Widget Function(Widget plates)? header;

  /// The most the plates take, in rows of the console's type, as the owner
  /// dragged the line under them (task 629); none, as high as they need,
  /// half of History at most.
  final int? headerLines;

  /// Told the owner dragged that line, or, with none, gave the plates the
  /// height they need again. None, the line is not taken hold of.
  final ValueChanged<int?>? onHeaderLines;

  /// The [headerLines] of the window's other sessions, asked for while the
  /// line is dragged: a faint line stands at each.
  final Iterable<int> Function()? headersBeside;

  /// The window's own ways to go on under the error the session's last
  /// turn ended on, when its conversation ends with them
  /// (`windowWaysLast`): the terminal's strip,
  /// offers them in place of the session's, as History's page does under
  /// the error. None else, or while its tab is shown.
  final WindowWays? windowWays;

  /// Its page's ground: what the terminal's strip under the page stands on
  /// while it is shown.
  final Color ground;

  static HistorySlot? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<HistorySlot>();

  @override
  bool updateShouldNotify(HistorySlot old) => true;
}

/// [child] with History laid over it while its tab is shown, where no
/// bottom terminal stands: an agent with no job yet. With no [HistorySlot]
/// over it, the child alone.
final class HistoryUnder extends StatelessWidget {
  const HistoryUnder({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final slot = HistorySlot.maybeOf(context);
    if (slot == null) return child;
    final page = slot.page;
    // In a stack always: the child keeps its place as the tab comes and
    // goes.
    return Stack(
      children: [
        Column(children: [Expanded(child: child)]),
        if (slot.full && page != null)
          Positioned.fill(
            child: HistoryOver(
              ground: slot.ground,
              child: LayoutBuilder(
                builder: (context, box) => Column(
                  children: [
                    Expanded(child: page),
                    ConstrainedBox(
                      constraints: BoxConstraints(maxHeight: box.maxHeight),
                      child: slot.footIn(box.maxHeight),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// History over the whole agent ([HistorySlot.full]), on its [ground]: it
/// takes every press, none goes through to the console it hides. No line
/// along its top: the line under the tabs over it wears History's colour
/// while its tab is shown (`FileTabsBar.line`), «разделительную полосу
/// цвета вкладки верни» (the owner's task 115, 2026-12-05), after a morning
/// with none. One stood here from «а раскрытой беседе показывай верхнюю
/// разделительную полосу. сейчас её не видно» (2026-11-28) till «у Беседы
/// убери верхнюю разделительную линию» (2026-12-04).
final class HistoryOver extends StatelessWidget {
  const HistoryOver({super.key, required this.ground, required this.child});

  final Color ground;
  final Widget child;

  @override
  Widget build(BuildContext context) => Listener(
    key: const ValueKey('history-over'),
    behavior: HitTestBehavior.opaque,
    child: ColoredBox(color: ground, child: child),
  );
}
