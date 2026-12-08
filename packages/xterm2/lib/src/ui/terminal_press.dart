import 'package:xterm2_core/xterm2_core.dart';

/// A host's say over presses of the primary mouse button.
///
/// Saqlume: the console chooses cells of a drawn table the way its Markdown
/// view does. A press [down] takes belongs to the host to its release: it
/// selects no text, reaches no program, and no tap is told for it. A press
/// [down] lets go is the terminal's, but its moves are told to [move], which
/// may take it on: the program then hears the button let go there. Until
/// then the program hears its moves and its release where [heardAt] says.
/// Cells are buffer cells, as [RenderTerminal.getCellOffset] gives them.
abstract interface class TerminalPress {
  /// The primary button went down over [cell]; true takes the press.
  bool down(CellOffset cell);

  /// The pointer of a press moved over [cell]: of a taken one, or of one
  /// let go and still held, which true takes from here on.
  bool move(CellOffset cell);

  /// Where the program hears the pointer of a press let go and still
  /// held, moved over [cell] or let go there: [cell], or another cell its
  /// own selection is to reach.
  CellOffset heardAt(CellOffset cell);

  /// A taken press was let go over [cell].
  void up(CellOffset cell);

  /// A taken press was cancelled.
  void cancel();
}
