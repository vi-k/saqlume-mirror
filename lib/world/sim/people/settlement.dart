/// A camp a tribe lived at long in its dwellings (`People.settleYears`):
/// it holds the land of people round its camp ([land]) while the tribe
/// comes back to it, and gives it back when no one lived in it
/// `People.abandonYears` or its tribe died.
final class Settlement {
  Settlement({
    required this.cell,
    required this.tribe,
    required this.name,
    required this.founded,
    required this.lived,
    List<int>? land,
    this.fenceWork = 0,
    List<int>? fenced,
  }) : land = land ?? [],
       fenced = fenced ?? [];

  /// Reads a settlement written by [toJson].
  static Settlement fromJson(Map<String, Object?> json) => Settlement(
    cell: json['cell']! as int,
    tribe: json['tribe']! as int,
    name: json['name']! as String,
    founded: json['founded']! as int,
    lived: json['lived']! as int,
    land: [
      for (final c in json['land'] as List<Object?>? ?? const []) c! as int,
    ],
    fenceWork: (json['fenceWork'] as num?)?.toDouble() ?? 0,
    fenced: [
      for (final c in json['fenced'] as List<Object?>? ?? const []) c! as int,
    ],
  );

  /// The cell of the camp it grew from.
  final int cell;

  /// The id of the tribe that founded it (`Tribe.id`).
  final int tribe;

  /// The name of that tribe, to tell of the settlement when it is gone.
  final String name;

  /// The year of the world it was founded in.
  final int founded;

  /// The last year of the world its tribe stood at it.
  int lived;

  /// The cells of land people took for it (`Nature.takeLand`), in the
  /// order taken.
  final List<int> land;

  /// The trips of poles its tribe carried for its fence
  /// (`People.fenceNeed`).
  double fenceWork;

  /// The cells of [land] its fence closes to the animals
  /// (`Nature.fence`), in the order closed; none before the fence stands.
  final List<int> fenced;

  Map<String, Object?> toJson() => {
    'cell': cell,
    'tribe': tribe,
    'name': name,
    'founded': founded,
    'lived': lived,
    if (land.isNotEmpty) 'land': land,
    if (fenceWork > 0) 'fenceWork': fenceWork,
    if (fenced.isNotEmpty) 'fenced': fenced,
  };
}
