/// The sections of the agents block: the folders the owner's sessions work in,
/// as far as they tell his sessions apart.
///
/// By his word of 2026-10-12: «по умолчанию - по папке», and a tree rather than
/// a list — three projects in `my` open a section `my`, and a second session in
/// one of them opens that project's section inside it. What a folder is called,
/// when it gets a heading and where a session stands is worked out here, from
/// paths alone, so that the block draws and the cases test one answer. See
/// `docs/records/2026-10-12-sections-in-the-agents-block-design.md`.
library;

import 'dart:math';

import '../../core/model/settings.dart';
import '../../shared/fnv.dart';

/// The name the settings keep a folder's fold, its place in the owner's order
/// and its colour under — the block's own folder's too. From 2026-10-18 that
/// one went by a name of its own, `agents_top:`, and one folder had two places
/// in his order, by whether a session elsewhere made it a section; his word of
/// 2026-10-23: «сделай единый механизм, чтобы не было разных мест в разных
/// случаях». The helper reads the old name as this one
/// (`Settings.placeName`).
///
/// Not the path itself: the helper takes fold names of letters, digits and
/// `-_.:` only, up to 256 of them (`HelperRouteDecoding.identifierValue`), and a
/// path has slashes, a tilde and spaces. And not `String.hashCode`: that one is
/// free to change between builds, and a fold the owner made has to read the
/// same after an update.
String agentsFolderFold(String path) => 'agents_folder:${fnv1a64(path)}';

/// The name the settings keep a folder's choice to stand apart from the
/// sections inside it under: one more name among the folds, as a hidden
/// section's is. By the owner's word of 2026-10-23, «нужна кнопка, по которой
/// родительскую папку можно сделать самостоятельной (отделить от дочерних), и
/// кнопка - вернуть обратно». Named by the folder, not by its fold, which
/// changes when the folder becomes the block's own.
String agentsApartFold(String path) => 'agents_apart:${fnv1a64(path)}';

/// The name the settings keep a fold of one of the owner's sections under,
/// and the name his order of sections calls it by. The id is the big
/// window's, and short enough for the whole name to be one the helper takes.
/// The helper spells it too (`Settings.agentSectionFold`), to forget the name
/// with the section: the two spellings change together.
String ownerSectionFold(String id) => 'agents_section:$id';

/// The id of the section of the window's terminals with no agent, and the
/// name it folds, is coloured and is ordered by among the folders at the top
/// of the block. One for the window: a terminal follows its shell from folder
/// to folder, and works for no project.
const agentsTerminalsPlace = 'terminals';
const agentsTerminalsFold = 'agents_terminals';

/// The name the settings keep a hidden section under, out of the name its
/// fold goes by: a folder's, a section of his, or what a program started.
///
/// One more name among the folds, by his word of 2026-10-13 — «надо сделать
/// возможность прятать весь раздел» — because it is the same kind of thing: a
/// choice about the panel that outlives the window it was made in, and that
/// the helper stores and does not read. Folded and hidden are two choices,
/// and a section he brings back is folded or open as he left it.
String hiddenPlaceFold(String fold) => 'agents_hidden:$fold';

/// One heading of the agents block: a folder that holds two sessions or more,
/// or the block's own folder, over what no other heading holds.
class AgentSection {
  const AgentSection({
    required this.path,
    required this.label,
    required this.parent,
    required this.depth,
  });

  /// The folder, in the form the snapshot carries it: `~/development/my`.
  final String path;

  /// What the heading calls it: the last folder of [path], or as much of the
  /// path as tells it from a neighbour of the same name.
  final String label;

  /// The section it stands in, by path, and nothing at the top of the block.
  final String? parent;

  /// How many sections it stands inside: zero at the top of the block.
  final int depth;
}

/// The folders of the agents block that earn a heading, worked out from where
/// each family of sessions works.
class AgentSectionTree {
  AgentSectionTree._(
    this._under,
    this._segments,
    this._parents,
    this.top, [
    this._folders = const [],
    this._inside = const {},
    this._apart = const {},
  ]);

  /// The sections of the folders handed in, one folder per family — the folder
  /// of the session it all came out of, since a child stands under its parent
  /// wherever it works itself. A family with no folder stands at the top.
  ///
  /// Four rules, in the owner's words of 2026-10-12 and the record's:
  ///
  /// 1. A section is a folder with two families or more under it. A folder
  ///    with one family is not one: its row stands in the nearest section
  ///    above.
  /// 2. A section stands inside the nearest section above it, the block's
  ///    own folder — the deepest one holding every family — too: his word of
  ///    2026-10-23, «пусть по умолчанию внутренние папки становятся разделами
  ///    внутри». Until then the block's own folder stood beside the sections
  ///    under it. A folder he set apart — [apart] says which — stands so
  ///    now: the sections inside it stand right after it, in the order they
  ///    stood in it. With no folder all of them share, a family no section holds is
  ///    headed by its own folder. No session with a folder stands outside one,
  ///    by his word of 2026-10-14: «любая сессия должна показываться в своей
  ///    папке. и без папки не должно быть сессий».
  /// 3. A chain with no fork in it is one section, named by its last folder:
  ///    `tez` holds nothing but `tez-taxi-monorepo`, and two headings one
  ///    inside the other would say one thing twice.
  /// 4. Two neighbours of one name are called by their paths from the section
  ///    they stand in: `x/app` and `y/app`.
  ///
  /// Counted in families rather than rows: a session and what it started are
  /// one piece of work, and a parent with its child is not two projects.
  ///
  /// A folder in [kept] has a section of the owner's in use, and gets a
  /// heading with one family in it too — his section has to stand somewhere —
  /// and keeps it rather than giving it to a child that holds as many. The
  /// block's own folder needs no keeping: a family in a section of his there
  /// works in it, and no section under it holds that family.
  ///
  /// A folder in [pinned] is one the owner pinned: it has a heading with one
  /// family in it or none, by his word of 2026-11-20 — «нужно сделать
  /// возможность зафиксировать раздел проекта, даже когда в нём одна сессия
  /// или даже нет сессий». It counts as one more family working in it, so
  /// that it stands where a project with a session would: three pinned
  /// projects in `my` open a section `my` as three projects at work do.
  factory AgentSectionTree.of(
    Iterable<String?> folders, {
    Set<String> kept = const {},
    Set<String> pinned = const {},
    bool Function(String path)? apart,
  }) {
    final placed = [
      for (final folder in folders)
        if (folder != null && folder.isNotEmpty) _segmentsOf(folder),
      for (final folder in pinned)
        if (folder.isNotEmpty) _segmentsOf(folder),
    ];
    if (placed.isEmpty) return AgentSectionTree._({}, {}, {}, null);
    var top = placed.first.length;
    for (final segments in placed.skip(1)) {
      var common = 0;
      while (common < top &&
          common < segments.length &&
          segments[common] == placed.first[common]) {
        common++;
      }
      top = common;
    }
    final topPath = top == 0 ? null : _pathOf(placed.first.sublist(0, top));
    final held = {
      for (final folder in {...kept, ...pinned})
        if (folder.isNotEmpty) _pathOf(_segmentsOf(folder)),
    };
    final count = <String, int>{};
    final segmentsOf = <String, List<String>>{};
    for (final segments in placed) {
      for (var depth = max(top, 1); depth <= segments.length; depth++) {
        final prefix = segments.sublist(0, depth);
        final path = _pathOf(prefix);
        count[path] = (count[path] ?? 0) + 1;
        segmentsOf[path] = prefix;
      }
    }
    final headed = [
      for (final MapEntry(key: path, value: families) in count.entries)
        if (held.contains(path) ||
            families >= 2 &&
                !count.entries.any(
                  (child) =>
                      child.value == families &&
                      segmentsOf[child.key]!.length ==
                          segmentsOf[path]!.length + 1 &&
                      _startsWith(segmentsOf[child.key]!, segmentsOf[path]!),
                ))
          path,
    ];
    // What no section holds would stand at the top of the block, in no folder.
    final alone = [
      for (final segments in placed)
        if (!headed.any((path) => _startsWith(segments, segmentsOf[path]!)))
          segments,
    ];
    if (alone.isNotEmpty && topPath != null) {
      headed.add(topPath);
      segmentsOf[topPath] = placed.first.sublist(0, top);
    } else {
      // With no folder all of them share, each by its own.
      for (final segments in alone) {
        if (!headed.contains(_pathOf(segments))) headed.add(_pathOf(segments));
      }
    }
    final standsApart = {
      if (apart != null)
        for (final path in headed)
          if (apart(path)) path,
    };
    // The section each one stands in by its folders, before his choices.
    final inside = <String, String?>{};
    for (final path in headed) {
      String? parent;
      var parentLength = -1;
      for (final other in headed) {
        final length = segmentsOf[other]!.length;
        if (length < segmentsOf[path]!.length &&
            length > parentLength &&
            _startsWith(segmentsOf[path]!, segmentsOf[other]!)) {
          parent = other;
          parentLength = length;
        }
      }
      inside[path] = parent;
    }
    // And where it stands: a folder he set apart hands what it holds to the
    // section it stands in itself.
    final parents = <String, String?>{};
    for (final path in headed) {
      var parent = inside[path];
      while (parent != null && standsApart.contains(parent)) {
        parent = inside[parent];
      }
      parents[path] = parent;
    }
    int depthOf(String path) {
      var depth = 0;
      for (var above = parents[path]; above != null; above = parents[above]) {
        depth++;
      }
      return depth;
    }

    String last(String path) => _lastOf(segmentsOf[path]!);
    int byName(String left, String right) {
      final byName = last(left)
          .toLowerCase()
          .compareTo(last(right).toLowerCase());
      if (byName != 0) return byName;
      final byExactName = last(left).compareTo(last(right));
      return byExactName != 0 ? byExactName : left.compareTo(right);
    }

    final within = <String?, List<String>>{};
    for (final path in headed) {
      within.putIfAbsent(inside[path], () => []).add(path);
    }
    for (final paths in within.values) {
      paths.sort(byName);
    }
    // The sections standing in [parent] by his choices: each one, and right
    // after one set apart what it holds, as it stood in it.
    Iterable<String> standing(String? parent) sync* {
      for (final path in within[parent] ?? const <String>[]) {
        yield path;
        if (standsApart.contains(path)) yield* standing(path);
      }
    }

    final siblings = <String?, List<String>>{
      for (final parent in {null, ...headed})
        if (!standsApart.contains(parent) && within.containsKey(parent))
          parent: standing(parent).toList(),
    };
    final under = <String?, List<AgentSection>>{};
    for (final MapEntry(key: parent, value: paths) in siblings.entries) {
      // From the section it stands in, and the block's own folder, which
      // stands in nothing it could be spelled from, by its last folder.
      String spelled(String path) {
        final from = parent == null ? top : segmentsOf[parent]!.length;
        final segments = segmentsOf[path]!;
        return segments.length > from
            ? segments.sublist(from).join('/')
            : last(path);
      }

      final sections = [
        for (final path in paths)
          AgentSection(
            path: path,
            label: paths.where((other) => last(other) == last(path)).length > 1
                ? spelled(path)
                : last(path),
            parent: parent,
            depth: depthOf(path),
          ),
      ];
      under[parent] = sections;
    }
    return AgentSectionTree._(
      under,
      {for (final path in headed) path: segmentsOf[path]!},
      parents,
      topPath,
      placed,
      {
        for (final MapEntry(key: path, value: paths) in within.entries)
          ?path: List.unmodifiable(paths),
      },
      standsApart,
    );
  }

  final Map<String?, List<AgentSection>> _under;
  final Map<String, List<String>> _segments;
  final Map<String, String?> _parents;

  /// The folders the tree was built from, cut at their slashes.
  final List<List<String>> _folders;

  /// The sections inside each one by its folders, by name, whether it holds
  /// them or set them apart.
  final Map<String, List<String>> _inside;

  /// The sections he set apart from what they hold.
  final Set<String> _apart;

  /// The sections inside [path] by its folders, by name: what it holds, or
  /// what stands after it when it stands apart. Empty for one that holds no
  /// section of a folder, and for a folder with no heading.
  List<String> partsOf(String path) =>
      _inside[_pathOf(_segmentsOf(path))] ?? const [];

  /// Whether the section of [path] stands apart from the sections inside it.
  bool isApart(String path) => _apart.contains(_pathOf(_segmentsOf(path)));

  /// The section that holds [path] among its parts ([partsOf]) by its
  /// folders, whether it stands apart from them or not: nothing for one at
  /// the top of the block, and for a folder with no heading.
  String? holderOf(String path) {
    final key = _pathOf(_segmentsOf(path));
    for (final MapEntry(key: holder, value: parts) in _inside.entries) {
      if (parts.contains(key)) return holder;
    }
    return null;
  }

  /// The block's own folder: the deepest one holding every family that has a
  /// folder at all. Nothing when none has one, or when they share no folder —
  /// one side of the disk and the other.
  final String? top;

  /// The heading of [path], and nothing for a folder that has none.
  AgentSection? at(String path) {
    final normal = _pathOf(_segmentsOf(path));
    if (!_parents.containsKey(normal)) return null;
    for (final section in under(_parents[normal])) {
      if (section.path == normal) return section;
    }
    return null;
  }

  /// The sections standing directly in [parent] — nothing for the top of the
  /// block — in the order they are drawn.
  List<AgentSection> under(String? parent) => _under[parent] ?? const [];

  /// The deepest section [folder] lies in, and nothing for the top of the
  /// block: no folder, or one outside every heading.
  ///
  /// Asked of folders the tree was not built from too: under the pointer the
  /// tree holds still, and a session that arrives meanwhile goes to the end of
  /// the deepest section that is already there for it.
  String? sectionOf(String? folder) {
    if (folder == null || folder.isEmpty) return null;
    final segments = _segmentsOf(folder);
    String? deepest;
    var deepestLength = -1;
    for (final MapEntry(key: path, value: prefix) in _segments.entries) {
      if (prefix.length > deepestLength &&
          prefix.length <= segments.length &&
          _startsWith(segments, prefix)) {
        deepest = path;
        deepestLength = prefix.length;
      }
    }
    return deepest;
  }

  /// How many folders of [folder], from its start, spell the deepest folder
  /// the block knows that holds it — a section's, the block's own, or one a
  /// session works in — and every one of them when none does: what a
  /// terminal's row says loud.
  ///
  /// A session's folder counts with no section of its own: the owner's word
  /// of 2026-10-22, «~/development/my/enarche - выделено my, хотя у нас есть
  /// выгруженная сессия enarche».
  int namedDepthOf(String folder) {
    final segments = _segmentsOf(folder);
    var deepest = 0;
    void consider(List<String> prefix) {
      if (prefix.length > deepest && _startsWith(segments, prefix)) {
        deepest = prefix.length;
      }
    }

    _segments.values.forEach(consider);
    _folders.forEach(consider);
    if (top case final top?) consider(_segmentsOf(top));
    return deepest == 0 ? segments.length : deepest;
  }

  /// Whether [section] is [ancestor] or stands somewhere inside it. The top of
  /// the block, nothing, is inside no section.
  bool isWithin(String? section, String ancestor) {
    for (var at = section; at != null; at = _parents[at]) {
      if (at == ancestor) return true;
    }
    return false;
  }
}

/// A path cut at its slashes, with the empty pieces a doubled or trailing
/// slash leaves taken out — all but the first, which is the root of the disk
/// in a path that starts there.
List<String> _segmentsOf(String path) {
  final parts = path.split('/');
  return [
    parts.first,
    for (final part in parts.skip(1))
      if (part.isNotEmpty) part,
  ];
}

/// The path a run of segments spells, with the root of the disk spelled `/`
/// rather than as nothing.
String _pathOf(List<String> segments) =>
    segments.length == 1 && segments.first.isEmpty ? '/' : segments.join('/');

/// The last folder of a path, and `/` for the root of the disk.
String _lastOf(List<String> segments) =>
    segments.last.isEmpty ? '/' : segments.last;

bool _startsWith(List<String> segments, List<String> prefix) {
  if (prefix.length > segments.length) return false;
  for (var at = 0; at < prefix.length; at++) {
    if (segments[at] != prefix[at]) return false;
  }
  return true;
}

/// Whether two folders are one, a trailing slash aside.
bool sameAgentFolder(String left, String right) =>
    _pathOf(_segmentsOf(left)) == _pathOf(_segmentsOf(right));

/// One place a family can stand in the agents block: a folder with a heading,
/// or a section of the owner's inside one.
class AgentPlace {
  const AgentPlace({
    required this.id,
    required this.label,
    required this.depth,
    required this.fold,
    required this.folder,
    required this.owners,
    required this.parent,
  });

  /// `folder:<path>`, `section:<id>` or [agentsTerminalsPlace] — the id of
  /// the `CompactSection` that draws it.
  final String id;

  /// What the heading says.
  final String label;

  /// How many places it stands inside: zero at the top of the block.
  final int depth;

  /// The name its fold is stored by, and his order calls it by.
  final String fold;

  /// The folder it is, or the folder the section of his lives in; empty for
  /// the terminals', which is no folder's.
  final String folder;

  /// Whether the owner made it, rather than his folders.
  final bool owners;

  /// The place it stands in, and nothing at the top of the block.
  final String? parent;
}

/// The places of the agents block: the folder tree, the owner's sections laid
/// into it, and his order over both.
///
/// By his word of 2026-10-12: «внутри одной папки уже можно создать свой
/// пользовательский раздел» and «хорошо бы иметь возможность их менять
/// местами, чтобы не сортировать по имени».
class AgentPlaces {
  AgentPlaces._(this._tree, this._sections, this._under, this._places);

  /// Inside each place, its subfolders by name and then the owner's sections
  /// in the order he made them; over that, the names in [order] first, as
  /// they stand there. A section of his stands under the heading of its
  /// folder, the block's own folder too, and nowhere when its folder has no
  /// heading — no session of it is in it.
  ///
  /// [terminals], when given, is the heading of the window's terminals: a
  /// place at the top of the block, first until his order puts it elsewhere,
  /// moved among the folders there as they are. The owner's word of
  /// 2026-10-22: «все самостоятельные терминалы объединить в раздел, который
  /// также можно будет свободно перемещать».
  factory AgentPlaces.of({
    required AgentSectionTree tree,
    List<AgentSectionChoice> sections = const [],
    List<String> order = const [],
    String? terminals,
  }) {
    final under = <String?, List<AgentPlace>>{};
    if (terminals != null) {
      under[null] = [
        AgentPlace(
          id: agentsTerminalsPlace,
          label: terminals,
          depth: 0,
          fold: agentsTerminalsFold,
          folder: '',
          owners: false,
          parent: null,
        ),
      ];
    }
    void lay(String? parentPath) {
      for (final section in tree.under(parentPath)) {
        final place = AgentPlace(
          id: 'folder:${section.path}',
          label: section.label,
          depth: section.depth,
          fold: agentsFolderFold(section.path),
          folder: section.path,
          owners: false,
          parent: parentPath == null ? null : 'folder:$parentPath',
        );
        under.putIfAbsent(place.parent, () => []).add(place);
        lay(section.path);
      }
    }

    lay(null);
    for (final choice in sections) {
      final section = tree.at(choice.folder);
      if (section == null) continue;
      final parent = 'folder:${section.path}';
      under
          .putIfAbsent(parent, () => [])
          .add(
            AgentPlace(
              id: 'section:${choice.id}',
              label: choice.name,
              depth: section.depth + 1,
              fold: ownerSectionFold(choice.id),
              folder: choice.folder,
              owners: true,
              parent: parent,
            ),
          );
    }
    final rank = <String, int>{};
    for (var index = 0; index < order.length; index++) {
      rank.putIfAbsent(order[index], () => index);
    }
    // An order he made before there were terminals leaves them out: they
    // stand first then, not after every name in it.
    rank.putIfAbsent(agentsTerminalsFold, () => -1);
    // His names first, by where he put them; the rest after, as they stood.
    List<AgentPlace> inHisOrder(List<AgentPlace> places) {
      final standing = [
        for (var index = 0; index < places.length; index++)
          (at: index, place: places[index]),
      ];
      standing.sort((left, right) {
        final leftRank = rank[left.place.fold];
        final rightRank = rank[right.place.fold];
        if (leftRank != null && rightRank != null) {
          return leftRank.compareTo(rightRank);
        }
        if (leftRank != null) return -1;
        if (rightRank != null) return 1;
        return left.at.compareTo(right.at);
      });
      return List.unmodifiable([for (final entry in standing) entry.place]);
    }

    final ordered = {
      for (final MapEntry(key: parent, value: places) in under.entries)
        parent: inHisOrder(places),
    };
    return AgentPlaces._(tree, sections, ordered, {
      for (final places in ordered.values)
        for (final place in places) place.id: place,
    });
  }

  final AgentSectionTree _tree;
  final List<AgentSectionChoice> _sections;
  final Map<String?, List<AgentPlace>> _under;
  final Map<String, AgentPlace> _places;

  /// The places standing directly in [parent] — nothing for the top of the
  /// block — in the order they are drawn.
  List<AgentPlace> under(String? parent) => _under[parent] ?? const [];

  /// The place of that id, if it stands anywhere.
  AgentPlace? at(String id) => _places[id];

  /// Where a family working in [folder] stands: in [section], when that is a
  /// section of his of this very folder and it stands in the block; and
  /// otherwise in the deepest heading of its folder, or at the top.
  ///
  /// A section of another folder is not read — the session changed folder
  /// since he moved it — and the helper leaves it to be forgotten.
  String? placeOf(String? folder, {String? section}) {
    if (section != null && folder != null) {
      final place = _places['section:$section'];
      if (place != null &&
          place.owners &&
          sameAgentFolder(place.folder, folder)) {
        return place.id;
      }
    }
    final path = _tree.sectionOf(folder);
    return path == null ? null : 'folder:$path';
  }

  /// Whether [place] is [ancestor] or stands somewhere inside it. The top of
  /// the block, nothing, is inside no place.
  bool isWithin(String? place, String ancestor) {
    for (var at = place; at != null; at = _places[at]?.parent) {
      if (at == ancestor) return true;
    }
    return false;
  }

  /// Every section of his in [folder], empty or not, in the order he made
  /// them: what the menu offers a session working there.
  List<AgentSectionChoice> sectionsOf(String folder) => [
    for (final section in _sections)
      if (sameAgentFolder(section.folder, folder)) section,
  ];
}
