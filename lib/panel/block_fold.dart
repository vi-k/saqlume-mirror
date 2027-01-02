import 'package:flutter/widgets.dart';

import '../app/action_log.dart';
import '../window/panel_tab.dart';
import 'block_arrangement.dart' show CompactBlockKind;
import 'blocks/agent_marks.dart';

/// Whether the block under it folds, and whether it is folded now: given by
/// the side that draws the block, taken by the heading of the first
/// `CompactBlock` under it.
///
/// Every block of the right panel's tabs folds, new ones included, by the
/// owner's word of 2026-11-06: «надо сделать все блоки в правых панелях
/// сворачиваемыми. знак сворачивания впереди … это будет касаться и всех
/// новых блоков». So the fold is the side's to give and the heading's to
/// draw, and a block of its own says nothing about it. Folded, the block
/// keeps its heading — with whatever count the heading says — and nothing
/// under it.
class BlockFold extends InheritedWidget {
  const BlockFold({
    super.key,
    required this.folded,
    required this.onFold,
    this.onHover,
    this.cardOpen = false,
    this.onCardChanged,
    this.sign,
    this.kind,
    this.tall = false,
    this.sideTall = false,
    this.onTall,
    required super.child,
  });

  /// Below a heading that took the fold already, so that a block inside the
  /// block does not fold as well.
  const BlockFold.none({super.key, required super.child})
    : folded = false,
      onFold = null,
      onHover = null,
      cardOpen = false,
      onCardChanged = null,
      sign = null,
      kind = null,
      tall = false,
      sideTall = false,
      onTall = null;

  /// Whether the block is drawn as its heading alone: the owner folded it,
  /// or another block of the side is tall.
  final bool folded;

  /// Whether the block has the whole height of its side, the others their
  /// headings alone; and whether a block of the side has it, this or
  /// another. The owner's word of 2026-12-25 of folding the others by hand
  /// (task 521): «бывает тесно. постоянно делаю вручную». Nobody's fold
  /// changes meanwhile, so every block comes back as it stood.
  final bool tall;
  final bool sideTall;

  /// Makes the block tall, or brings the others back; null where it would
  /// give no room, with no other block on the side.
  final void Function({required bool tall})? onTall;

  /// The pointer came onto the block's heading, or left it: where the
  /// heading stands, and the card that stands beside the side for it — the
  /// block's name and what its ⋯ offered. The owner's word of 2026-11-09:
  /// «меню появляется при наведении как карточка в других местах». The card
  /// reads the block as it was last drawn, so one open across a change says
  /// what the block says.
  final void Function(bool inside, Rect heading, WidgetBuilder? card)? onHover;

  /// Whether the side has the block's card open now.
  final bool cardOpen;

  /// The block was drawn again while its card is open, and the card with it.
  final VoidCallback? onCardChanged;

  /// The block's own sign before its name, as a folder's before a section's.
  final AgentSign? sign;

  /// Which block it is, whose colour the heading wears: see `blockPaint`.
  /// None for a block outside the panel's arrangement, which wears grey.
  final CompactBlockKind? kind;

  /// Folds the block, or opens it, as `folded` says.
  final void Function({required bool folded})? onFold;

  /// The fold of the block under [context], if its side gives it one.
  static BlockFold? take(BuildContext context) {
    final fold = context.dependOnInheritedWidgetOfExactType<BlockFold>();
    return fold?.onFold == null ? null : fold;
  }

  /// The press of the heading or of the mark at its end: turns the fold
  /// over, or, while a block of the side is tall, makes this one tall
  /// instead of it, and brings the others back from the tall one itself.
  void turn() {
    if (sideTall) return turnTall();
    act(Act(OwnerAction.blockFold, what: kind, on: !folded));
    onFold?.call(folded: !folded);
  }

  /// The press of the button that makes the block tall or brings the others
  /// back.
  void turnTall() {
    act(Act(OwnerAction.blockTall, what: kind, on: !tall));
    onTall?.call(tall: !tall);
  }

  /// The block's rows are wanted in sight, by a press on a sign of its
  /// heading: folded it opens, or becomes the tall one of its side.
  void bringIn() {
    if (!folded) return;
    if (sideTall) {
      onTall?.call(tall: true);
    } else {
      onFold?.call(folded: false);
    }
  }

  @override
  bool updateShouldNotify(BlockFold oldWidget) =>
      folded != oldWidget.folded ||
      onFold != oldWidget.onFold ||
      onHover != oldWidget.onHover ||
      cardOpen != oldWidget.cardOpen ||
      onCardChanged != oldWidget.onCardChanged ||
      sign != oldWidget.sign ||
      kind != oldWidget.kind ||
      tall != oldWidget.tall ||
      sideTall != oldWidget.sideTall ||
      onTall != oldWidget.onTall;
}

/// Whether the blocks under it name the project they show.
///
/// The Source Control and Tracker tabs stand by the console of that project,
/// and the name there says what the console has said already. Elsewhere —
/// in Health, or on the left — a block of a project (Backlog, Worktree, Git)
/// names it. The owner's word of 2026-11-06: «название проекта в них
/// указывать только, если блоки находятся в панели Системы, а не в панели
/// Проекта. это будет касаться и всех новых блоков».
class BlockNamesProject extends InheritedWidget {
  const BlockNamesProject({
    super.key,
    required this.names,
    required super.child,
  });

  final bool names;

  /// Whether a block under [context] names its project; yes outside any
  /// panel, as every block did before.
  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<BlockNamesProject>()?.names ??
      true;

  @override
  bool updateShouldNotify(BlockNamesProject oldWidget) =>
      names != oldWidget.names;
}

/// The tab of the right panel a block under it stands in, none on the left:
/// a block at home goes by its short name, «Archive», and by its full one,
/// «Task Archive», anywhere else, where its neighbours do not say whose it is
/// (task 522).
class BlockTab extends InheritedWidget {
  const BlockTab({super.key, required this.tab, required super.child});

  final SidePanel? tab;

  /// The panel [context] is in: null on the left side, and outside any.
  static SidePanel? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<BlockTab>()?.tab;

  /// Whether the block of [kind] under [context] stands in its own tab; yes
  /// outside any panel.
  static bool isHome(BuildContext context, CompactBlockKind kind) {
    final here = context.dependOnInheritedWidgetOfExactType<BlockTab>();
    return here == null || here.tab == PanelTab.homeOf(kind);
  }

  @override
  bool updateShouldNotify(BlockTab oldWidget) => tab != oldWidget.tab;
}
