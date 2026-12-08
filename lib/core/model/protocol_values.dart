/// A closed vocabulary the helper spells the way Swift spells its cases.
///
/// One place rather than a `switch` per enumeration: the wire name is the case
/// name on both sides, and writing that agreement out by hand twenty times is
/// twenty chances to mistype it.
T? enumFromWireName<T extends Enum>(Object? value, List<T> values) {
  if (value is! String) return null;
  for (final candidate in values) {
    if (candidate.name == value) return candidate;
  }
  return null;
}
