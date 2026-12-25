import 'package:flutter/widgets.dart';

/// How the reader left the list of the changes, and where the keys of both
/// their sides go: kept with their book, as the list goes with the right
/// panel folded, or turned to another of its tabs, and comes back as it was
/// (task 483, requirement 16).
final class ChangesStand {
  /// How far down the list of the parts and that of the files are read.
  double partsAt = 0, filesAt = 0;

  /// The file last brought into sight in the list: one that is another as
  /// the list comes back is brought there again.
  String? fileSeen;

  /// The runs of messages without edits unfolded, by their earliest.
  final unfolded = <int>{};

  /// The file's own place for the keys, which a press in the list gives them
  /// to: a picture has no text to hold them, and this one stays whichever
  /// file is on.
  final keys = FocusNode(debugLabel: 'task changes', skipTraversal: true);

  /// Gives the file the keys after a press beside it, unless it has them or
  /// the owner types somewhere.
  void takeKeys() {
    if (keys.hasFocus) return;
    final typed = FocusManager.instance.primaryFocus?.context;
    if (typed?.findAncestorStateOfType<EditableTextState>() != null) return;
    keys.requestFocus();
  }

  void dispose() => keys.dispose();
}
