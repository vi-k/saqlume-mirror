import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/app_localizations.dart';
import 'mark_mode.dart';
import 'mark_place.dart';
import 'marked_words.dart';

/// The field of a remark, by the place it is of (task 647): under it, where
/// the remark goes, or why it cannot.
///
/// Enter adds it, Shift-Enter breaks the line; one with no words is not
/// added. What is written lives in [mode]: the field comes back with it.
class MarkNote extends StatefulWidget {
  const MarkNote({
    super.key,
    required this.mode,
    required this.place,
    required this.source,
    required this.onAdd,
  });

  final MarkMode mode;
  final MarkPlace place;

  /// The file the remark is on; null for a shot of a page, a picture of its
  /// own each time ([MarkPlace.refusal]).
  final String? source;

  /// Enter, with words written and nothing in their way: these words.
  final ValueChanged<String> onAdd;

  static const width = 222.0;

  @override
  State<MarkNote> createState() => _MarkNoteState();
}

class _MarkNoteState extends State<MarkNote> {
  late final _text = TextEditingController.fromValue(_atEnd(widget.mode.words));
  late final _keys = FocusNode(debugLabel: 'mark-note', onKeyEvent: _key);

  /// [value] with a cursor: a field given the keys places none of its own.
  static TextEditingValue _atEnd(TextEditingValue value) =>
      value.selection.isValid
      ? value
      : value.copyWith(
          selection: TextSelection.collapsed(offset: value.text.length),
        );

  /// The place the field was last given the keys for.
  late MarkSpot? _spot = widget.mode.spot;

  @override
  void initState() {
    super.initState();
    _text.addListener(_keep);
    _keys.requestFocus();
  }

  @override
  void didUpdateWidget(MarkNote old) {
    super.didUpdateWidget(old);
    final other = !identical(old.mode, widget.mode);
    if (other) _text.value = _atEnd(widget.mode.words);
    // Another place chosen: the press was no press of the field's.
    if (other || _spot != widget.mode.spot) {
      _spot = widget.mode.spot;
      _keys.requestFocus();
    }
  }

  @override
  void dispose() {
    _text.dispose();
    _keys.dispose();
    super.dispose();
  }

  void _keep() => widget.mode.write(_text.value);

  MarkRefusal? get _refusal =>
      widget.mode.failed ?? widget.place.refusal(source: widget.source);

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final enter =
        event.logicalKey == LogicalKeyboardKey.enter ||
        event.logicalKey == LogicalKeyboardKey.numpadEnter;
    if (!enter && event.logicalKey != LogicalKeyboardKey.escape) {
      return KeyEventResult.ignored;
    }
    // An input method's: it ends or wipes what it composes, and the field
    // stays.
    if (_text.value.composing.isValid) {
      return KeyEventResult.skipRemainingHandlers;
    }
    if (!enter) return KeyEventResult.ignored;
    final held = HardwareKeyboard.instance;
    if (held.isMetaPressed || held.isControlPressed) {
      return KeyEventResult.ignored;
    }
    if (widget.mode.adding) return KeyEventResult.handled;
    if (held.isShiftPressed || held.isAltPressed) {
      final TextEditingValue(:text, :selection) = _text.value;
      _text.value = TextEditingValue(
        text: '${selection.textBefore(text)}\n${selection.textAfter(text)}',
        selection: TextSelection.collapsed(offset: selection.start + 1),
      );
      return KeyEventResult.handled;
    }
    final words = _text.text.trim();
    // One that failed is tried again: only what the place says holds it.
    if (event is KeyDownEvent &&
        words.isNotEmpty &&
        widget.place.refusal(source: widget.source) == null) {
      widget.onAdd(words);
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    OutlineInputBorder border(Color colour) => OutlineInputBorder(
      borderRadius: BorderRadius.circular(6),
      borderSide: BorderSide(color: colour, width: 1.5),
    );
    return ListenableBuilder(
      listenable: Listenable.merge([widget.mode, widget.place]),
      builder: (context, _) {
        final refusal = _refusal;
        return Material(
          key: const ValueKey('mark-note'),
          elevation: 6,
          color: scheme.surfaceContainerHigh,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
            side: BorderSide(color: scheme.outlineVariant),
          ),
          child: SizedBox(
            width: MarkNote.width,
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Flexible(
                    child: TextField(
                      key: const ValueKey('mark-note-field'),
                      controller: _text,
                      focusNode: _keys,
                      readOnly: widget.mode.adding,
                      // A press on the picture chooses another place, and the
                      // field goes there with the keys.
                      onTapOutside: (_) {},
                      minLines: 1,
                      maxLines: 8,
                      style: theme.textTheme.bodyMedium,
                      decoration: InputDecoration(
                        isDense: true,
                        visualDensity: VisualDensity.standard,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 7,
                        ),
                        hintText: words.markHint,
                        enabledBorder: border(scheme.outline),
                        focusedBorder: border(scheme.primary),
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    refusal == null
                        ? words.markGoes(widget.place.label(words))
                        : markRefusalSaid(words, refusal),
                    key: const ValueKey('mark-note-goes'),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: refusal == null
                          ? scheme.onSurfaceVariant
                          : scheme.error,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Why a remark is not taken, under its field.
String markRefusalSaid(AppLocalizations words, MarkRefusal refusal) =>
    switch (refusal) {
      MarkRefusal.command => words.markCommandThere,
      MarkRefusal.pictures => words.markPicturesFull,
      MarkRefusal.tooLarge => words.markTooLarge,
      MarkRefusal.unwritten => words.markUnwritten,
      MarkRefusal.unshot => words.markUnshot,
      MarkRefusal.editing => words.markEditingThere,
      MarkRefusal.gone => words.markTaskGone,
    };

/// Stands the field by the place it is of, [spotOf] the view: at its right;
/// with no room there, under it or over it, and at its left last, where it
/// would hide what stands in the same row. Never past the view's edge.
final class MarkNotePlace extends SingleChildLayoutDelegate {
  const MarkNotePlace(this.spotOf, {super.relayout});

  /// The place in the view now, asked at each layout.
  final Rect Function() spotOf;

  static const _apart = 10.0;
  static const _edge = 6.0;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints.loose(
        Size(
          math.max(0, constraints.maxWidth - _edge * 2),
          math.max(0, constraints.maxHeight - _edge * 2),
        ),
      );

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final spot = spotOf();
    final right = spot.right + _apart;
    final left = spot.left - _apart - childSize.width;
    final under = spot.bottom + _apart;
    final over = spot.top - _apart - childSize.height;
    final at = right + childSize.width + _edge <= size.width
        ? Offset(right, spot.top)
        : under + childSize.height + _edge <= size.height
        ? Offset(spot.left, under)
        : over >= _edge
        ? Offset(spot.left, over)
        : left >= _edge
        ? Offset(left, spot.top)
        : Offset(spot.left, under);
    double kept(double at, double length, double room) =>
        at.clamp(_edge, math.max(_edge, room - length - _edge)).toDouble();
    return Offset(
      kept(at.dx, childSize.width, size.width),
      kept(at.dy, childSize.height, size.height),
    );
  }

  @override
  bool shouldRelayout(MarkNotePlace old) => true;
}
