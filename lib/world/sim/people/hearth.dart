/// The hearth on a cell (`People.hearthAt`), as it is drawn and told.
enum Hearth {
  /// None: no camp, or the camp of a tribe that makes no fire, a patch of
  /// trodden earth alone.
  none,

  /// A ring of stones round the ash: at the camp of a tribe that makes
  /// fire but whose hearth does not burn, at an empty settlement, where
  /// dwellings were left.
  cold,

  /// The ring with fire in it and smoke over it (`Tribe.lit`).
  lit,
}
