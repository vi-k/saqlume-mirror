import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app/action_log.dart';
import '../l10n/app_localizations.dart';
import '../panel/search_frame.dart';
import 'button_shape.dart';

/// A search field of the Mac in a [SearchFrame]: what is typed goes to
/// [onChanged] at once, Enter to [onEnter], the up and down arrows to
/// [onMove], Esc to [onClose]. The Files block's filter over its tree and
/// the tracker archive's search over its rows are this field.
///
/// With [onClose] a cross stands beside the frame, outside it, and empties
/// and closes the field, as Esc does: the owner on 2026-11-30 of the
/// filter, «пусть крестик будет не для очистки, а для очистки и закрытия
/// поля». Without, the field stays, and a cross at its end inside the
/// frame, while something is typed, only empties it.
///
/// With [takesKeys] as it opens it takes the keys, and gives them back as
/// it closes or a press elsewhere comes, to whoever had them before; without,
/// it waits for a press, as a field does.
///
/// Its parts are keyed by [name]: `<name>-frame`, `<name>-field`,
/// `<name>-close` and `<name>-clear`.
class SearchField extends StatefulWidget {
  const SearchField({
    super.key,
    required this.name,
    required this.style,
    required this.onChanged,
    this.hint,
    this.onEnter,
    this.onMove,
    this.onClose,
    this.takesKeys = true,
    this.initial = '',
  });

  final String name;
  final TextStyle? style;
  final ValueChanged<String> onChanged;

  /// The quiet words of the field while nothing is typed.
  final String? hint;
  final VoidCallback? onEnter;

  /// A step down the things found, 1, or up, -1.
  final ValueChanged<int>? onMove;
  final VoidCallback? onClose;
  final bool takesKeys;

  /// What the field holds as it opens: words searched before it was last
  /// built, which a search may keep past it. Another one later goes into the
  /// field too: one search may have a field on either side of the window (task
  /// 662).
  final String initial;

  @override
  State<SearchField> createState() => _SearchFieldState();
}

class _SearchFieldState extends State<SearchField> {
  late final _text = TextEditingController(text: widget.initial);
  late final _focus = FocusNode(debugLabel: widget.name);
  FocusNode? _before;

  /// Whether it took the keys as it opened, whatever it is built with since.
  late final bool _took;

  @override
  void initState() {
    super.initState();
    _took = widget.takesKeys;
    if (!_took) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _before = FocusManager.instance.primaryFocus;
      _focus.requestFocus();
    });
  }

  @override
  void didUpdateWidget(SearchField old) {
    super.didUpdateWidget(old);
    final words = widget.initial;
    if (words == old.initial || words == _text.text) return;
    _text.value = TextEditingValue(
      text: words,
      selection: TextSelection.collapsed(offset: words.length),
    );
  }

  @override
  void dispose() {
    giveKeysBack(_focus, _before);
    _focus.dispose();
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final onMove = widget.onMove;
    final onClose = widget.onClose;
    final field = TextField(
      key: ValueKey('${widget.name}-field'),
      controller: _text,
      focusNode: _focus,
      style: widget.style,
      maxLines: 1,
      cursorHeight: SearchFrame.cursorHeight(widget.style),
      decoration: SearchFrame.decoration(
        hint: widget.hint,
        hintStyle: widget.style?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
      onChanged: widget.onChanged,
      // A press elsewhere gives the keys back to whoever had them and
      // leaves what is typed as it is.
      onTapOutside: _took ? (_) => giveKeysBack(_focus, _before) : null,
      onEditingComplete: () {},
      onSubmitted: (_) => widget.onEnter?.call(),
    );
    // The frame across the row, the magnifier and the caret inside it. The
    // owner on 2026-11-30: «справа очень большой отступ. крестик, наоборот,
    // прижат слишком к правому краю. курсор выходит за границы поля. хотя
    // поле можно было бы расширить - внизу ещё есть место».
    final frame = SearchFrame(
      key: ValueKey('${widget.name}-frame'),
      child: onClose != null
          ? field
          : Row(
              children: [
                Expanded(child: field),
                _clear(theme),
              ],
            ),
    );
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): ?onClose,
        if (onMove != null) ...{
          const SingleActivator(LogicalKeyboardKey.arrowDown): () => onMove(1),
          const SingleActivator(LogicalKeyboardKey.arrowUp): () => onMove(-1),
        },
      },
      child: onClose == null
          ? frame
          : Row(
              children: [
                Expanded(child: frame),
                const SizedBox(width: 4),
                _close(theme, onClose),
              ],
            ),
    );
  }

  /// The cross beside the frame, outside it: it empties the field and
  /// closes it, as Esc does, and the keys go back where they were. The
  /// owner on 2026-11-30: «скорее всего, тогда лучше крестик вынести за
  /// поле».
  Widget _close(ThemeData theme, VoidCallback onClose) => TextFieldTapRegion(
    child: _cross(
      theme,
      key: ValueKey('${widget.name}-close'),
      tooltip: AppLocalizations.of(context)!.filesFilterClose,
      onPressed: acted(
        const Act(OwnerAction.searchToggle, on: false),
        onClose,
      )!,
    ),
  );

  /// The cross at the end of a field that stays, while something is typed
  /// there: the owner on 2026-11-30, «в фильтре нужна кнопка удаления
  /// фильтра». It empties the field, and the keys stay in it.
  Widget _clear(ThemeData theme) => ListenableBuilder(
    listenable: _text,
    builder: (context, _) => _text.text.isEmpty
        ? const SizedBox.shrink()
        // Inside the field's region: a press on it is no press elsewhere,
        // which would give the keys away.
        : TextFieldTapRegion(
            child: Padding(
              padding: const EdgeInsets.only(left: 4),
              child: _cross(
                theme,
                key: ValueKey('${widget.name}-clear'),
                tooltip: AppLocalizations.of(context)!.searchFieldClear,
                onPressed: () {
                  _text.clear();
                  widget.onChanged('');
                  _focus.requestFocus();
                },
              ),
            ),
          ),
  );

  Widget _cross(
    ThemeData theme, {
    required Key key,
    required String tooltip,
    required VoidCallback onPressed,
  }) => IconButton(
    key: key,
    tooltip: tooltip,
    iconSize: 12,
    visualDensity: VisualDensity.compact,
    padding: EdgeInsets.zero,
    style: smallIconButtonStyle,
    constraints: const BoxConstraints.tightFor(width: 14, height: 14),
    color: theme.colorScheme.onSurfaceVariant,
    onPressed: onPressed,
    icon: const Icon(Icons.close),
  );
}

/// Gives the keys back to [before], who had them before [field] took them,
/// when the field has them still or nobody took them from it: a press on a
/// row takes no keys, and they would stay nowhere.
void giveKeysBack(FocusNode field, FocusNode? before) {
  if (before == null || before.context == null) return;
  if (field.hasFocus || FocusManager.instance.primaryFocus is FocusScopeNode) {
    before.requestFocus();
  }
}
