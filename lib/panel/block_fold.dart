import 'package:flutter/widgets.dart';

import '../app/action_log.dart';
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
      kind = null;

  final bool folded;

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

  /// The press that turns the fold over.
  void turn() {
    act(Act(OwnerAction.blockFold, what: kind, on: !folded));
    onFold?.call(folded: !folded);
  }

  @override
  bool updateShouldNotify(BlockFold oldWidget) =>
      folded != oldWidget.folded ||
      onFold != oldWidget.onFold ||
      onHover != oldWidget.onHover ||
      cardOpen != oldWidget.cardOpen ||
      onCardChanged != oldWidget.onCardChanged ||
      sign != oldWidget.sign ||
      kind != oldWidget.kind;
}

/// Whether the blocks under it name the project they show.
///
/// The Source Control and To Do tabs stand by the console of that project,
/// and the name there says what the console has said already. Elsewhere —
/// in Health, or on the left — a block of a project (To Do, Worktree, Git)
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
