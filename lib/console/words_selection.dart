import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app/action_log.dart';
import '../core/native/native_control.dart';
import '../core/platform/platform_keys.dart';
import '../shared/whole_commands.dart' show CopiedAsWritten;
import 'console_palette.dart';

/// The words chosen in the fields of [ChosenWords] over a console, held by
/// it: Command-C there copies them, and a choice in one lets the others' go.
/// «давай автоматическое копирование уберём, но при Cmd+C будет копировать
/// из сводки, если там есть выделенное. а при выделении в консоли будем
/// снимать выделение в сводке, и наоборот» (the owner, 2026-11-12); the
/// words went to the clipboard on the button's release for a few minutes
/// before. Two fields have it: the plates of the tracker's tasks over the
/// Conversation and the header over its page (task 614).
final class WordsSelection {
  WordsSelection({required this.onChosen});

  /// Called as the fields' words are chosen: the console lets its own
  /// selection go.
  final VoidCallback onChosen;

  final _fields = <_ChosenWordsState>{};

  /// The field whose words are chosen; null with none.
  _ChosenWordsState? _chosen;
  String _text = '';

  /// The words chosen, a line apart; empty with none.
  String get text => _text;

  /// Lets the fields' selection go: the console chose its own.
  void letGo() => _chosen?._letGo();

  /// Command-C, with Shift or Option too, while words are chosen: they go
  /// to the clipboard, and the key goes no further. Null for any other key,
  /// or with none chosen: the console's own way then.
  KeyEventResult? copyOn(KeyEvent event) {
    final down = HardwareKeyboard.instance;
    if (_text.isEmpty ||
        event.logicalKey != LogicalKeyboardKey.keyC ||
        !consoleCommandHeld(down)) {
      return null;
    }
    if (event is KeyDownEvent) {
      act(
        const Act(OwnerAction.copyPress, by: ActBy.key, what: ActOf.selection),
      );
      copy();
    }
    return KeyEventResult.handled;
  }

  /// «Edit → Copy»: the words chosen go to the clipboard; false with none.
  bool copy() {
    if (_text.isEmpty) return false;
    unawaited(Clipboard.setData(ClipboardData(text: _text)));
    return true;
  }

  void _hear(_ChosenWordsState field) => _fields.add(field);

  /// Forgets [field], its words with it.
  void _forget(_ChosenWordsState field) {
    _fields.remove(field);
    if (_chosen == field) _none();
  }

  void _none() {
    _chosen = null;
    _text = '';
  }

  /// Takes [text], chosen in [field] now; empty, its selection went.
  void _take(_ChosenWordsState field, String text) {
    if (text.isEmpty) {
      if (_chosen == field) _none();
      return;
    }
    final before = _chosen;
    _chosen = field;
    _text = text;
    if (before == field) return;
    before?._letGo();
    onChosen();
  }
}

/// Hands the console's [selection] down to the page over it, whose header
/// has words to choose too.
final class WordsSelectionScope extends InheritedWidget {
  const WordsSelectionScope({
    super.key,
    required this.selection,
    required super.child,
  });

  final WordsSelection? selection;

  static WordsSelection? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<WordsSelectionScope>()
      ?.selection;

  @override
  bool updateShouldNotify(WordsSelectionScope old) =>
      !identical(old.selection, selection);
}

/// Lets [selection]'s words go as the mouse drags over [child], a console:
/// its program may hear the mouse and select by itself, as Claude Code
/// does, where the terminal's own selection never comes. «есть выделение
/// в сводке. выделяю в консоли, выделение в сводке не пропадает» (the
/// owner, 2026-11-12). So does a second press soon after the first, near
/// it, a double or a triple click choosing a word or a line: «двойной/
/// тройной щелчок в консоли не снимают выделение в сводке». A plain click
/// keeps them: it may be the way to Command-C.
///
/// Nothing in it is set for one Mac: «это приложение для публикации. под
/// меня не надо подстраивать» (the owner, 2026-11-12). The wait of a double
/// click is the one the Mac's own owner set, which the host tells
/// ([NativeControl.doubleClickInterval]); with none told, no double click
/// is heard. How far is a drag, and how near a second press, are Flutter's
/// for a mouse.
final class WordsLetGoOnDrag extends StatefulWidget {
  const WordsLetGoOnDrag({
    super.key,
    required this.selection,
    this.alsoLetGo,
    required this.child,
  });

  final WordsSelection selection;

  /// Lets go, with [selection], what else is chosen out of the console:
  /// History's page over it (`HistorySlot.chosen`).
  final VoidCallback? alsoLetGo;

  final Widget child;

  @override
  State<WordsLetGoOnDrag> createState() => _WordsLetGoOnDragState();
}

final class _WordsLetGoOnDragState extends State<WordsLetGoOnDrag> {
  /// Where the button went down, until the drag is heard or the button
  /// let go.
  Offset? _from;

  /// The last press, for a double click.
  ({Duration at, Offset where})? _pressed;

  /// The wait of a double click the host told last; null before it has.
  Duration? _doubleClick;

  @override
  void initState() {
    super.initState();
    _ask();
  }

  /// Asks the host the wait again: its owner may change it any time.
  void _ask() => unawaited(
    const NativeControl().doubleClickInterval().then((wait) {
      if (mounted) _doubleClick = wait;
    }),
  );

  void _down(PointerDownEvent event) {
    if (event.kind != PointerDeviceKind.mouse ||
        event.buttons != kPrimaryMouseButton) {
      _from = null;
      return;
    }
    _from = event.position;
    final last = _pressed;
    _pressed = (at: event.timeStamp, where: event.position);
    final wait = _doubleClick;
    _ask();
    if (last != null &&
        wait != null &&
        event.timeStamp - last.at <= wait &&
        (event.position - last.where).distance <= kDoubleTapSlop) {
      _letGo();
    }
  }

  void _letGo() {
    widget.selection.letGo();
    widget.alsoLetGo?.call();
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: _down,
    onPointerMove: (event) {
      final from = _from;
      final slop = computeHitSlop(
        PointerDeviceKind.mouse,
        MediaQuery.maybeGestureSettingsOf(context),
      );
      if (from == null || (event.position - from).distance <= slop) return;
      _from = null;
      _letGo();
    },
    onPointerUp: (_) => _from = null,
    onPointerCancel: (_) => _from = null,
    child: widget.child,
  );
}

/// The words of [child], to be dragged over as a page's are, told to
/// [selection] as they are chosen.
///
/// The selection never takes the keys: they stay the console's, which
/// copies the words on Command-C. Only a selection in the console lets them
/// go, or a press in the field: a press in the console on its way to
/// Command-C does not.
final class ChosenWords extends StatefulWidget {
  const ChosenWords({
    super.key,
    required this.selection,
    required this.said,
    required this.child,
  });

  final WordsSelection? selection;

  /// What the field says: another lets the selection go, which would
  /// otherwise stand on other words, «при изменении сводки убирай
  /// выделение - сейчас выделение смещается на другой текст» (the owner's
  /// TODO.md, 2026-11-15).
  final Object? said;

  final Widget child;

  @override
  State<ChosenWords> createState() => _ChosenWordsState();
}

final class _ChosenWordsState extends State<ChosenWords> {
  final _area = GlobalKey<SelectionAreaState>();
  final _keys = FocusNode(
    debugLabel: 'session words',
    canRequestFocus: false,
    skipTraversal: true,
  );

  @override
  void initState() {
    super.initState();
    widget.selection?._hear(this);
  }

  @override
  void didUpdateWidget(ChosenWords old) {
    super.didUpdateWidget(old);
    if (old.said != widget.said) _letGo();
    if (identical(old.selection, widget.selection)) return;
    old.selection?._forget(this);
    widget.selection?._hear(this);
  }

  @override
  void dispose() {
    widget.selection?._forget(this);
    _keys.dispose();
    super.dispose();
  }

  void _letGo() => _area.currentState?.selectableRegion.clearSelection();

  @override
  Widget build(BuildContext context) => DefaultSelectionStyle(
    // The console's.
    selectionColor: consoleTheme(Theme.of(context).brightness).selection,
    child: SelectionArea(
      key: _area,
      focusNode: _keys,
      onSelectionChanged: (content) =>
          widget.selection?._take(this, content?.plainText ?? ''),
      // Each line of the field on a line of its own, as it stands.
      child: CopiedAsWritten(child: widget.child),
    ),
  );
}
