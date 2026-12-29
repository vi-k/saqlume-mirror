import 'package:material_ui/material_ui.dart';

import '../app/action_log.dart';
import '../shared/window_measure.dart';

/// A desktop toggle with the standard switch's input and accessibility support.
class DesktopSwitch extends StatelessWidget {
  const DesktopSwitch({
    super.key,
    required this.value,
    required this.act,
    required this.onChanged,
  });

  final bool value;

  /// What the journal of the owner's actions says of a value chosen; null
  /// where what takes it writes it down, or where it is a field of a form.
  final Act Function(bool on)? act;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: WindowMeasure.of(context)(34),
    height: WindowMeasure.of(context)(22),
    child: FittedBox(
      child: Switch(value: value, onChanged: actedOn(act, onChanged)),
    ),
  );
}

/// A labelled toggle whose whole row can be activated.
class DesktopSwitchTile extends StatelessWidget {
  const DesktopSwitchTile({
    super.key,
    required this.value,
    required this.act,
    required this.onChanged,
    required this.title,
    this.subtitle,
    this.secondary,
    this.contentPadding,
  });

  final bool value;

  /// [DesktopSwitch.act].
  final Act Function(bool on)? act;
  final ValueChanged<bool>? onChanged;
  final Widget title;
  final Widget? subtitle;
  final Widget? secondary;
  final EdgeInsetsGeometry? contentPadding;

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: ListTile(
      enabled: onChanged != null,
      contentPadding: contentPadding,
      leading: secondary,
      title: title,
      subtitle: subtitle,
      trailing: ExcludeFocus(
        child: DesktopSwitch(value: value, act: act, onChanged: onChanged),
      ),
      onTap: switch (actedOn(act, onChanged)) {
        final press? => () => press(!value),
        null => null,
      },
    ),
  );
}

/// Single-choice segments sized to their labels, including translated labels.
class DesktopSegments<T> extends StatelessWidget {
  const DesktopSegments({
    super.key,
    required this.segments,
    required this.selected,
    required this.act,
    required this.onSelectionChanged,
    this.reselects = false,
    this.width,
  });

  final List<ButtonSegment<T>> segments;
  final Set<T> selected;

  /// What the journal of the owner's actions says of a value chosen; null
  /// where what takes it writes it down, or where it is a field of a form.
  final Act Function(T value)? act;
  final ValueChanged<Set<T>> onSelectionChanged;

  /// Whether a press on the segment already selected is told too: where the
  /// selection shown is only a default, pressing it is a choice of its own.
  final bool reselects;

  /// The row's width when the caller knows it, null to take what the
  /// parent gives. A dialog asks its body how big it would be, and the
  /// parent's width can only be learned once laid out.
  final double? width;

  /// The room each label gets, the same for all of them.
  ///
  /// Not an equal share: «Sleep» and «Never sleep» left most of theirs empty
  /// while the long one beside them broke onto a second line in a window that
  /// had room for all three on one. So the labels that fit are given what they
  /// ask for, and what they leave goes to the rest. Only when the whole row
  /// does not fit does a long label wrap, and then only the long ones do.
  ///
  /// A label that is not a plain [Text] cannot be measured here; then the row
  /// is shared equally, as it was.
  double _labelRoom(BuildContext context, double width, TextStyle? style) {
    const padding = 16.0;
    final borders = segments.length + 1.0;
    final equal = (width - borders) / segments.length;
    final asked = <double>[];
    for (final segment in segments) {
      final label = segment.label;
      if (label is! Text || label.data == null) return equal;
      final painter = TextPainter(
        text: TextSpan(text: label.data, style: style?.merge(label.style)),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
        maxLines: 1,
      )..layout();
      // Rounded up: a label laid out a fraction wider than it was measured
      // wraps its last word.
      asked.add(painter.width.ceilToDouble() + padding);
      painter.dispose();
    }
    asked.sort();
    var left = width - borders;
    for (final (index, room) in asked.indexed) {
      final rest = asked.length - index;
      if (room * rest > left) return left / rest;
      left -= room;
    }
    return double.infinity;
  }

  @override
  Widget build(BuildContext context) {
    final width = this.width;
    if (width != null) return _row(context, width);
    return LayoutBuilder(
      builder: (context, constraints) => _row(context, constraints.maxWidth),
    );
  }

  Widget _row(BuildContext context, double width) {
    final theme = Theme.of(context);
    return ToggleButtons(
      isSelected: [
        for (final segment in segments) selected.contains(segment.value),
      ],
      onPressed: (index) {
        final value = segments[index].value;
        if (reselects || !selected.contains(value)) {
          if (act case final action?) actionLog.acted(action(value));
          onSelectionChanged({value});
        }
      },
      constraints: BoxConstraints(
        minHeight: MediaQuery.textScalerOf(context).scale(24),
        minWidth: 0,
        maxWidth: _labelRoom(
          context,
          width,
          theme.textTheme.labelLarge,
        ).clamp(0, double.infinity),
      ),
      borderRadius: BorderRadius.circular(4),
      color: theme.colorScheme.onSurface,
      selectedColor: theme.colorScheme.onPrimaryContainer,
      fillColor: theme.colorScheme.primaryContainer,
      borderColor: theme.colorScheme.outline,
      selectedBorderColor: theme.colorScheme.outline,
      textStyle: theme.textTheme.labelLarge,
      children: [
        for (final segment in segments)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            child: segment.label,
          ),
      ],
    );
  }
}

/// A dropdown entry without the standard 48-point touch minimum.
/// The dropdown uses intrinsic item heights to position and scroll the menu.
class DesktopMenuItem<T> extends DropdownMenuItem<T> {
  const DesktopMenuItem({
    super.key,
    required super.value,
    required super.child,
  });

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    child: ConstrainedBox(
      constraints: BoxConstraints(
        minHeight: MediaQuery.textScalerOf(context).scale(28),
      ),
      child: Align(alignment: AlignmentDirectional.centerStart, child: child),
    ),
  );
}
