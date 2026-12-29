import 'package:flutter/foundation.dart' show precisionErrorTolerance;
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/app_localizations.dart';
import '../panel/blocks/agent_marks.dart';
import '../panel/blocks/section_colours.dart' show SectionPaint;
import '../panel/compact_block.dart' show loudIn, tintedGround, tintedOutline;
import '../shared/app_buttons.dart' show PlainPress;
import '../shared/window_measure.dart';
import 'tracker_model.dart' show TrackerMode;
import 'tracker_pill.dart' show trackerPillInk;
import 'tracker_row_parts.dart' show trackerQuiet;
import 'tracker_stage_pills.dart' show trackerPlateType;

// The bar of properties along the bottom of a plate in a tracker tab's
// heading (task 261): the folder, the tags, the kind, the epic, the
// release, «found in», the mode, each a sign with its value, the value in
// the tip, a press opening the same menu or field as before. «Выбран В ·
// Полоса» (the owner, 2026-12-11 08:53).

/// How high a button of the bar stands.
const trackerBarHeight = 20.0;

/// The size of a value on the bar.
const trackerBarValueSize = 12.0;

/// The colours of a bar on a plate in its block's paint: the plate's
/// [colour], the block's [words], the [loud] words of a row on the plate's
/// ground as the Agents block writes them ([loudIn]) and the plate's
/// [quiet] ones ([trackerQuiet]), the ground of a [field] on it, and the
/// type of a [value].
final class TrackerBarLook {
  TrackerBarLook._({
    required this.colour,
    required this.words,
    required this.loud,
    required this.quiet,
    required this.field,
    required this.value,
  });

  /// The look on a plate in [paint] whose ground lies [depth] steps in
  /// ([tintedGround]).
  factory TrackerBarLook.of(
    ThemeData theme,
    SectionPaint paint, {
    int depth = 0,
  }) {
    final brightness = theme.brightness;
    final colour = paint.colour(brightness);
    final small = theme.textTheme.bodySmall;
    final loud =
        loudIn(theme, small, colour)?.color ?? theme.colorScheme.onSurface;
    return TrackerBarLook._(
      colour: colour,
      words: paint.words(brightness),
      loud: loud,
      quiet: trackerQuiet(theme, colour),
      field: tintedGround(theme, colour, depth: depth + 1),
      value: trackerPlateType(theme, trackerBarValueSize).copyWith(color: loud),
    );
  }

  final Color colour;
  final Color words;
  final Color loud;
  final Color quiet;

  /// The ground of a field the bar opens — the folder's name, the tags — a
  /// step in from the plate's, as a section inside another: the panel's
  /// ground there was a dark square on a coloured plate (task 265).
  final Color field;

  final TextStyle value;
}

/// A button of the bar: [children] in a row [trackerBarHeight] high, lit
/// under the pointer and while [lit], [tip] over it after half a second,
/// ▾ after them when it opens a [menu]. With no [onTap] it takes no press,
/// is never lit and has no ▾: an archived task or another's only shows
/// («Архивная и чужая задача только показывает: без ▾», the design of
/// task 261).
class TrackerBarButton extends StatefulWidget {
  const TrackerBarButton({
    super.key,
    required this.children,
    required this.tip,
    this.menu = false,
    this.lit = false,
    this.grows = false,
    this.onTap,
    this.quiet,
  });

  final List<Widget> children;
  final String tip;
  final bool menu;
  final bool lit;

  /// Whether it stands as high as its words need, for a value given whole
  /// over several lines; else a line of the bar.
  final bool grows;
  final VoidCallback? onTap;

  /// The colour of the ▾.
  final Color? quiet;

  @override
  State<TrackerBarButton> createState() => _TrackerBarButtonState();
}

class _TrackerBarButtonState extends State<TrackerBarButton> {
  var _over = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final onTap = widget.onTap;
    final active = onTap != null;
    final lit = active && (widget.lit || _over);
    final height = WindowMeasure.of(context)(trackerBarHeight);
    return Tooltip(
      message: widget.tip,
      child: Semantics(
        button: active,
        child: MouseRegion(
          cursor: active ? SystemMouseCursors.click : MouseCursor.defer,
          onEnter: (_) => setState(() => _over = true),
          onExit: (_) => setState(() => _over = false),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onTap,
            child: Container(
              height: widget.grows ? null : height,
              constraints: widget.grows
                  ? BoxConstraints(minHeight: height)
                  : null,
              padding: const EdgeInsets.symmetric(horizontal: 4),
              decoration: BoxDecoration(
                color: lit
                    ? theme.colorScheme.onSurface.withValues(alpha: 0.10)
                    : null,
                borderRadius: BorderRadius.circular(4),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ...widget.children,
                  if (widget.menu && active)
                    Icon(Icons.expand_more, size: 12, color: widget.quiet),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The thin line between two groups of the bar, in its [quiet] words.
Widget trackerBarSeparator(Color quiet) =>
    TrackerBarSeparator(colour: quiet.withValues(alpha: 0.35));

/// A line 1 pt wide and 12 high, 4 pt clear on each side, in [colour]:
/// what stands between two groups of a [TrackerBarWrap], which shows it
/// only between two of its children on one line.
class TrackerBarSeparator extends LeafRenderObjectWidget {
  const TrackerBarSeparator({super.key, required this.colour});

  final Color colour;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderBarSeparator(colour);

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) {
    (renderObject as _RenderBarSeparator).colour = colour;
  }
}

class _RenderBarSeparator extends RenderBox {
  _RenderBarSeparator(this._colour);

  static const _line = 1.0;
  static const _clear = 4.0;
  static const _size = Size(_line + 2 * _clear, 12);

  Color _colour;

  set colour(Color value) {
    if (value == _colour) return;
    _colour = value;
    markNeedsPaint();
  }

  @override
  double computeMinIntrinsicWidth(double height) => _size.width;

  @override
  double computeMaxIntrinsicWidth(double height) => _size.width;

  @override
  double computeMinIntrinsicHeight(double width) => _size.height;

  @override
  double computeMaxIntrinsicHeight(double width) => _size.height;

  @override
  Size computeDryLayout(covariant BoxConstraints constraints) =>
      constraints.constrain(_size);

  @override
  double? computeDryBaseline(
    covariant BoxConstraints constraints,
    TextBaseline baseline,
  ) => null;

  @override
  void performLayout() {
    size = constraints.constrain(_size);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    // Hidden at the edge of a line, it stands at no size.
    if (size.isEmpty) return;
    context.canvas.drawRect(
      Rect.fromCenter(
        center: offset + size.center(Offset.zero),
        width: _line,
        height: size.height,
      ),
      Paint()..color = _colour,
    );
  }
}

/// The bar's [children] in lines as a [Wrap] lays them, [runSpacing]
/// apart, each child centred on its line; a [TrackerBarSeparator] among
/// them stands only between two children on one line. One that would
/// begin a line or end it, or follow another, takes no room and shows
/// nothing: a group that went to the next line began it with its thin
/// line (the trial of task 425). The separator must be a child itself, not
/// inside one.
class TrackerBarWrap extends MultiChildRenderObjectWidget {
  const TrackerBarWrap({super.key, this.runSpacing = 2, super.children});

  final double runSpacing;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderBarWrap(
    runSpacing: runSpacing,
    textDirection: Directionality.of(context),
  );

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) {
    (renderObject as _RenderBarWrap)
      ..runSpacing = runSpacing
      ..textDirection = Directionality.of(context);
  }
}

class _BarWrapData extends ContainerBoxParentData<RenderBox> {}

/// The children of a line of a [_RenderBarWrap], how wide it is, how high.
final class _BarLine {
  final children = <RenderBox>[];
  final sizes = <Size>[];
  var width = 0.0;
  var height = 0.0;

  void add(RenderBox child, Size size) {
    children.add(child);
    sizes.add(size);
    width += size.width;
    if (size.height > height) height = size.height;
  }
}

class _RenderBarWrap extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _BarWrapData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _BarWrapData> {
  _RenderBarWrap({required this._runSpacing, required this._textDirection});

  double _runSpacing;

  set runSpacing(double value) {
    if (value == _runSpacing) return;
    _runSpacing = value;
    markNeedsLayout();
  }

  TextDirection _textDirection;

  set textDirection(TextDirection value) {
    if (value == _textDirection) return;
    _textDirection = value;
    markNeedsLayout();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _BarWrapData) child.parentData = _BarWrapData();
  }

  /// The children in lines no wider than [constraints] allow, each sized
  /// by [layout]; the separators that stand between none are given to
  /// [hide].
  List<_BarLine> _lines(
    BoxConstraints constraints,
    ChildLayouter layout,
    void Function(RenderBox separator) hide,
  ) {
    final limit = constraints.maxWidth;
    final loose = BoxConstraints(maxWidth: limit);
    final lines = <_BarLine>[];
    var line = _BarLine();
    // The separator after the line's last child, waiting for the next.
    (RenderBox, Size)? waiting;
    for (var child = firstChild; child != null; child = childAfter(child)) {
      if (child is _RenderBarSeparator) {
        if (waiting == null) {
          waiting = (child, layout(child, loose));
        } else {
          hide(child);
        }
        continue;
      }
      final size = layout(child, loose);
      if (line.children.isEmpty) {
        if (waiting != null) hide(waiting.$1);
      } else if (line.width + (waiting?.$2.width ?? 0) + size.width <=
          limit + precisionErrorTolerance) {
        if (waiting != null) line.add(waiting.$1, waiting.$2);
      } else {
        if (waiting != null) hide(waiting.$1);
        lines.add(line);
        line = _BarLine();
      }
      waiting = null;
      line.add(child, size);
    }
    if (waiting != null) hide(waiting.$1);
    if (line.children.isNotEmpty) lines.add(line);
    return lines;
  }

  Size _sizeOf(BoxConstraints constraints, List<_BarLine> lines) {
    var width = 0.0;
    var height = 0.0;
    for (final line in lines) {
      if (line.width > width) width = line.width;
      height += line.height;
    }
    if (lines.length > 1) height += _runSpacing * (lines.length - 1);
    return constraints.constrain(Size(width, height));
  }

  @override
  Size computeDryLayout(covariant BoxConstraints constraints) => _sizeOf(
    constraints,
    _lines(constraints, ChildLayoutHelper.dryLayoutChild, (_) {}),
  );

  @override
  double? computeDryBaseline(
    covariant BoxConstraints constraints,
    TextBaseline baseline,
  ) {
    final lines = _lines(constraints, ChildLayoutHelper.dryLayoutChild, (_) {});
    final childConstraints = BoxConstraints(maxWidth: constraints.maxWidth);
    double? highest;
    var top = 0.0;
    for (final line in lines) {
      for (final (i, child) in line.children.indexed) {
        final below = child.getDryBaseline(childConstraints, baseline);
        if (below == null) continue;
        final at = top + (line.height - line.sizes[i].height) / 2 + below;
        if (highest == null || at < highest) highest = at;
      }
      top += line.height + _runSpacing;
    }
    return highest;
  }

  @override
  void performLayout() {
    final lines = _lines(constraints, ChildLayoutHelper.layoutChild, (
      separator,
    ) {
      separator.layout(const BoxConstraints.tightFor(width: 0, height: 0));
      (separator.parentData! as _BarWrapData).offset = Offset.zero;
    });
    size = _sizeOf(constraints, lines);
    var top = 0.0;
    for (final line in lines) {
      var left = 0.0;
      for (final (i, child) in line.children.indexed) {
        final childSize = line.sizes[i];
        final x = switch (_textDirection) {
          TextDirection.ltr => left,
          TextDirection.rtl => size.width - left - childSize.width,
        };
        (child.parentData! as _BarWrapData).offset = Offset(
          x,
          top + (line.height - childSize.height) / 2,
        );
        left += childSize.width;
      }
      top += line.height + _runSpacing;
    }
  }

  @override
  double computeMinIntrinsicWidth(double height) {
    var width = 0.0;
    for (var child = firstChild; child != null; child = childAfter(child)) {
      if (child is _RenderBarSeparator) continue;
      final own = child.getMinIntrinsicWidth(double.infinity);
      if (own > width) width = own;
    }
    return width;
  }

  @override
  double computeMaxIntrinsicWidth(double height) => _lines(
    const BoxConstraints(),
    (child, constraints) =>
        Size(child.getMaxIntrinsicWidth(double.infinity), 0),
    (_) {},
  ).fold(0.0, (width, line) => width + line.width);

  @override
  double computeMinIntrinsicHeight(double width) =>
      computeDryLayout(BoxConstraints(maxWidth: width)).height;

  @override
  double computeMaxIntrinsicHeight(double width) =>
      computeMinIntrinsicHeight(width);

  @override
  double? computeDistanceToActualBaseline(TextBaseline baseline) =>
      defaultComputeDistanceToHighestActualBaseline(baseline);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);

  @override
  void paint(PaintingContext context, Offset offset) {
    defaultPaint(context, offset);
  }
}

/// The epic's button of the bar: its peak and number in the epic's colour
/// [epicColour], a grey peak alone for a task in none (task 245: «Да, тем
/// же знаком», the diamond having gone for the ◆ of the Conversation);
/// [tip] over it. A press opens [onTap]'s menu.
Widget trackerBarEpicButton({
  Key? key,
  required TrackerBarLook look,
  required int? epic,
  required Color? epicColour,
  required String tip,
  VoidCallback? onTap,
  bool lit = false,
}) {
  final colour = epic == null ? look.quiet : (epicColour ?? look.words);
  return TrackerBarButton(
    key: key,
    tip: tip,
    menu: true,
    quiet: look.quiet,
    lit: lit,
    onTap: onTap,
    children: [
      AgentMark(
        AgentSign.peak,
        key: const ValueKey('tracker-bar-epic-sign'),
        size: 10,
        color: colour,
      ),
      if (epic != null) ...[
        const SizedBox(width: 3),
        Text(
          '$epic',
          style: look.value.copyWith(
            color: colour,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    ],
  );
}

/// A release's [name] on the bar: up to 200 pt (130 in a [narrow] tab)
/// with an ellipsis, as the folder's; the tip says it whole (the review of
/// task 261, finding 1).
Widget _releaseName(TrackerBarLook look, String name, {required bool narrow}) =>
    ConstrainedBox(
      constraints: BoxConstraints(maxWidth: narrow ? 130 : 200),
      child: Text(
        name,
        maxLines: 1,
        softWrap: false,
        overflow: TextOverflow.ellipsis,
        style: look.value,
      ),
    );

/// The release's button of the bar: a rocket and the release's [name],
/// the rocket alone for the next one; [narrow] in a narrow tab.
Widget trackerBarReleaseButton({
  Key? key,
  required TrackerBarLook look,
  required String? name,
  required String tip,
  VoidCallback? onTap,
  bool lit = false,
  bool narrow = false,
}) => TrackerBarButton(
  key: key,
  tip: tip,
  menu: true,
  quiet: look.quiet,
  lit: lit,
  onTap: onTap,
  children: [
    Icon(Icons.rocket_launch_outlined, size: 12, color: look.quiet),
    if (name != null) ...[
      const SizedBox(width: 3),
      _releaseName(look, name, narrow: narrow),
    ],
  ],
);

/// «Found in release» on the bar: a magnifier and the release's [name],
/// the magnifier alone while none is set; [narrow] in a narrow tab.
Widget trackerBarFoundInButton({
  Key? key,
  required TrackerBarLook look,
  required String? name,
  required String tip,
  VoidCallback? onTap,
  bool lit = false,
  bool narrow = false,
}) => TrackerBarButton(
  key: key,
  tip: tip,
  menu: true,
  quiet: look.quiet,
  lit: lit,
  onTap: onTap,
  children: [
    AgentMark(AgentSign.magnifier, size: 11, color: look.quiet),
    if (name != null) ...[
      const SizedBox(width: 3),
      _releaseName(look, name, narrow: narrow),
    ],
  ],
);

/// The mode on the bar, two segments: with me, a person; on its own, a
/// robot. The one [mode] says filled in the block's words, a press on the
/// other gives it to [onChoose]; with no [onChoose] neither takes a press.
/// Keyed `<keyPrefix>-mode`, the segments `<keyPrefix>-mode-<mode>`.
class TrackerModeToggle extends StatelessWidget {
  const TrackerModeToggle({
    super.key,
    required this.mode,
    required this.look,
    required this.keyPrefix,
    this.onChoose,
  });

  final TrackerMode mode;
  final TrackerBarLook look;
  final String keyPrefix;
  final ValueChanged<TrackerMode>? onChoose;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final fill = look.words;
    final ink = trackerPillInk(theme, fill);
    final choose = onChoose;
    Widget segment(TrackerMode of, AgentSign sign, String tip) {
      final on = of == mode;
      final press = on || choose == null ? null : () => choose(of);
      return Tooltip(
        message: tip,
        child: Semantics(
          button: press != null,
          selected: on,
          label: tip,
          // Speech presses it as a pointer does: the press of what it holds
          // goes with what this says, as `HeldViewButton`'s.
          onTap: press,
          excludeSemantics: true,
          child: PlainPress(
            key: ValueKey('$keyPrefix-mode-${of.name}'),
            // The tracker's book writes it down.
            act: null,
            onPressed: press,
            child: Container(
              width: WindowMeasure.of(context)(24),
              height: WindowMeasure.of(context)(18),
              alignment: Alignment.center,
              color: on ? fill : null,
              child: AgentMark(sign, size: 11, color: on ? ink : look.quiet),
            ),
          ),
        ),
      );
    }

    return Container(
      key: ValueKey('$keyPrefix-mode'),
      decoration: BoxDecoration(
        border: Border.all(color: tintedOutline(look.colour)),
        borderRadius: BorderRadius.circular(4),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(3),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            segment(
              TrackerMode.interactive,
              AgentSign.person,
              words.trackerWorkWithMe,
            ),
            segment(
              TrackerMode.auto,
              AgentSign.robot,
              words.trackerWorkOnItsOwn,
            ),
          ],
        ),
      ),
    );
  }
}
