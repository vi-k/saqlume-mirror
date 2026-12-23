/// How a changed picture is shown (task 457): the word of each is what the
/// window's layout keeps.
enum PictureView {
  /// As it is now, quieted but for the places that differ.
  diff,

  /// What it was beside what it is.
  side,

  /// What it was left of an edge that is dragged, what it is right of it.
  curtain,

  /// One in the place of the other, by a click.
  swap,

  /// One through the other.
  mix;

  /// Whether a click or the space shows the other side.
  bool get turns => this == diff || this == swap;
}
