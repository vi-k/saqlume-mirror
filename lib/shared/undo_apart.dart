import 'package:flutter/widgets.dart';

/// [child], a text field of [controller]'s words, with what Command-Z takes
/// back and Shift-Command-Z brings again kept for [of] alone: another [of]
/// begins with the words it shows and no steps before them.
///
/// For a field that stands for several texts in turn — the prompts of every
/// session, a comment and the entry edited in its place. Its own history has
/// the words of them all, and Command-Z in one brought another's into it
/// (task 362).
///
/// Another [of]'s history is another widget, so that what was typed just
/// before, which waits half a second to be kept, goes with the one it
/// waited in. The field is moved under it, not built anew: its keys, its
/// choice and what it composes go on.
final class UndoApart extends StatefulWidget {
  const UndoApart({
    super.key,
    required this.of,
    required this.controller,
    required this.focusNode,
    required this.child,
  });

  /// What the words are, by its `==`.
  final Object of;
  final TextEditingController controller;

  /// The field's.
  final FocusNode focusNode;
  final Widget child;

  @override
  State<UndoApart> createState() => _UndoApartState();
}

final class _UndoApartState extends State<UndoApart> {
  final _field = GlobalKey(debugLabel: 'undo-apart');

  void _put(TextEditingValue value) {
    final field = widget.focusNode.context;
    if (field == null || !field.mounted) return;
    field
        .findAncestorStateOfType<EditableTextState>()
        ?.userUpdateTextEditingValue(value, SelectionChangedCause.keyboard);
  }

  /// As [EditableText] asks of its own history, which gives way to this
  /// one: its actions are overridable.
  static bool _step(TextEditingValue? was, TextEditingValue now) =>
      now.selection.isValid &&
      (was == null ||
          now.composing.isCollapsed &&
              (was.text != now.text || was.composing != now.composing));

  @override
  Widget build(BuildContext context) => UndoHistory<TextEditingValue>(
    key: ValueKey(widget.of),
    value: widget.controller,
    focusNode: widget.focusNode,
    onTriggered: _put,
    shouldChangeUndoStack: _step,
    child: KeyedSubtree(key: _field, child: widget.child),
  );
}
