import 'package:flutter/widgets.dart';

/// Told up the tree as the owner chooses words in a field of the
/// Conversation: what the console under it, the page or what is over it
/// has chosen lets go, and Command-C is the field's, as a choice in each lets
/// the others' go ([ConsoleView], [ShellView]). A field there that does not
/// tell it copies the page's words in place of its own (task 362).
final class FieldChose extends Notification {
  const FieldChose(this.letGo) : cameWith = false;

  const FieldChose._cameWith(this.letGo) : cameWith = true;

  /// Whether the field came with the choice, a draft's given back, and the
  /// owner chose nothing now: see [tellAfterFrame].
  final bool cameWith;

  /// Lets the field's choice go: something chosen elsewhere. Does nothing
  /// once the field is gone.
  final VoidCallback letGo;

  /// Tells, the frame drawn, of the choice [field] came with, if it is there
  /// still with one: a draft goes into it as the tree is built, where the
  /// console can let nothing go, and maybe into another console's than the
  /// last told (the review of task 362).
  static void tellAfterFrame(
    State field,
    TextEditingController controller,
    VoidCallback letGo,
  ) => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (field.mounted && isChoice(controller.selection)) {
      FieldChose._cameWith(letGo).dispatch(field.context);
    }
  });

  /// Whether [selection] has anything chosen.
  static bool isChoice(TextSelection selection) =>
      selection.isValid && !selection.isCollapsed;
}

/// The fields with a choice, as a console round them hears ([FieldChose]):
/// the one that chose last, and those that came with theirs since.
final class FieldChosen {
  final _letGo = <VoidCallback>{};

  /// [told]'s field chose: the others' choice goes.
  void take(FieldChose told) {
    _letGo.remove(told.letGo);
    letGo();
    _letGo.add(told.letGo);
  }

  /// [told]'s field came with its choice: it takes nobody's, and goes
  /// itself with something chosen [elsewhere], on the page or in the
  /// summary, where the owner chose it.
  void come(FieldChose told, {required bool elsewhere}) =>
      elsewhere ? told.letGo() : _letGo.add(told.letGo);

  /// The page or what is over it chose: the fields' choice goes.
  /// Kept, it could be chosen again with nothing changed, and nothing told.
  void letGo() {
    final fields = [..._letGo];
    _letGo.clear();
    for (final field in fields) {
      field();
    }
  }
}

/// Round [child], a field of [controller]'s words in the Conversation:
/// [FieldChose] told with each change of what is chosen in it, and of what
/// it came with. Outside the Conversation, in the tracker's feed, nobody hears it. History's own
/// prompt tells it by itself.
final class FieldChoice extends StatefulWidget {
  const FieldChoice({super.key, required this.controller, required this.child});

  final TextEditingController controller;
  final Widget child;

  @override
  State<FieldChoice> createState() => _FieldChoiceState();
}

final class _FieldChoiceState extends State<FieldChoice> {
  /// Read as the field comes: read first as it changes, it was the choice
  /// to tell of.
  late TextSelection _was;

  @override
  void initState() {
    super.initState();
    _listen();
  }

  @override
  void didUpdateWidget(FieldChoice old) {
    super.didUpdateWidget(old);
    if (identical(old.controller, widget.controller)) return;
    old.controller.removeListener(_moved);
    _listen();
  }

  void _listen() {
    final controller = widget.controller;
    _was = controller.selection;
    controller.addListener(_moved);
    if (FieldChose.isChoice(_was)) {
      FieldChose.tellAfterFrame(this, controller, _letGo);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_moved);
    super.dispose();
  }

  void _moved() {
    final selection = widget.controller.selection;
    if (selection == _was) return;
    _was = selection;
    if (FieldChose.isChoice(selection)) {
      FieldChose(_letGo).dispatch(context);
    }
  }

  void _letGo() {
    if (!mounted) return;
    final selection = widget.controller.selection;
    if (!FieldChose.isChoice(selection)) return;
    widget.controller.selection = TextSelection.collapsed(
      offset: selection.extentOffset,
    );
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
