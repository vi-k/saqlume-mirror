import 'package:material_ui/material_ui.dart';

import 'window_measure.dart';

/// The mark column and the room after it, as [CompactRow] has them.
const double rowMarkWidth = 16;

/// The room between the mark column and the words.
const double rowMarkGap = 4;

/// The comment field's caret, and the room the field keeps for it at the
/// end of each line: the caret's width and a point beside it, as
/// [RenderEditable] has them. The comment shown wraps short of its edge by
/// as much, so that it wraps where its field will.
const double caretWidth = 2;

/// The room a comment keeps at the end of each line for the caret.
const double caretRoom = caretWidth + 1;

/// How round a tab's corners, and the ground of its row, are.
const double rowTabRadius = 4;

/// One line of small print where the words of the rows start.
class BlockNote extends StatelessWidget {
  const BlockNote(this.says, {super.key});

  final String says;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(
      left: WindowMeasure.of(context)(rowMarkWidth) + rowMarkGap,
      bottom: 2,
    ),
    child: Text(says, style: Theme.of(context).textTheme.bodySmall),
  );
}
