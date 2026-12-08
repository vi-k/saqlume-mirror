import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

/// Where the world is kept between runs. It takes the world as its JSON map
/// and gives it back as the JSON text, and does not look inside: whoever
/// reads it decides what a bad one means.
abstract interface class WorldStore {
  /// The saved world as JSON text, or `null` when none is saved.
  Future<String?> read();

  /// Saves [world], a world's JSON map, replacing the one before. The map
  /// is taken before the first await: it may hold the world's own lists,
  /// which the next step changes.
  Future<void> write(Map<String, Object?> world);

  /// Forgets the saved world.
  Future<void> clear();

  /// Puts the saved world away unread, so that it is not lost, and returns
  /// where it went; `null` when none is saved. Afterwards [read] finds no
  /// world.
  Future<String?> setAside();

  /// Copies the saved world away as it is, where [setAside] would put it,
  /// and returns where the copy went; `null` when none is saved. The saved
  /// world stays: for one read only in part, which goes on and will be
  /// written over.
  Future<String?> copyAside();
}

/// Keeps the world in one gzip file. A write goes to `<path>.tmp` first and
/// is renamed over [path], so a write cut short leaves the old world whole.
///
/// The world's JSON is 1.1 to 1.3 MB and was written every 30 s, about
/// 3.5 GB a day; gzip makes it 8.5 times smaller. The text is made and
/// packed on an isolate of its own: on the UI isolate `jsonEncode` alone
/// took 10 to 17 ms, a frame of the page each time, and now the page waits
/// for the map's copy, 2 to 4 ms.
final class FileWorldStore implements WorldStore {
  FileWorldStore(this.path, {this.before});

  /// The gzip file of the world.
  final String path;

  /// Where builds before 2026-10-28 kept the world, as plain JSON: read
  /// while [path] is missing, set aside or copied as [path] would be, and
  /// deleted once [path] is written.
  final String? before;

  /// The saved file and whether it is packed: [path], else [before].
  Future<(File, {bool packed})?> _saved() async {
    if (await File(path).exists()) return (File(path), packed: true);
    if (before case final plain? when await File(plain).exists()) {
      return (File(plain), packed: false);
    }
    return null;
  }

  @override
  Future<String?> read() async {
    final saved = await _saved();
    if (saved == null) return null;
    final (file, :packed) = saved;
    if (!packed) return file.readAsString();
    // A file that is not gzip, or not UTF-8 inside, reads as no JSON at all:
    // the runner sets it aside as it would any unreadable world.
    try {
      return utf8.decode(gzip.decode(await file.readAsBytes()));
    } on FormatException {
      return '';
    } on IOException {
      return '';
    }
  }

  @override
  Future<void> write(Map<String, Object?> world) async {
    // Before any await: the spawn copies the map as it is now.
    final packing = Isolate.run(
      () => gzip.encode(utf8.encode(jsonEncode(world))),
    );
    final bytes = await packing;
    final file = File(path);
    await file.parent.create(recursive: true);
    final temp = File('$path.tmp');
    try {
      await temp.writeAsBytes(bytes, flush: true);
      await temp.rename(path);
    } catch (_) {
      if (await temp.exists()) await temp.delete();
      rethrow;
    }
    if (before case final plain? when await File(plain).exists()) {
      await File(plain).delete();
    }
  }

  @override
  Future<void> clear() async {
    for (final name in [path, ?before]) {
      final file = File(name);
      if (await file.exists()) await file.delete();
    }
  }

  @override
  Future<String?> setAside() async {
    final saved = await _saved();
    if (saved == null) return null;
    final (file, :packed) = saved;
    final target = await _asideTarget(packed: packed);
    await file.rename(target);
    return target;
  }

  @override
  Future<String?> copyAside() async {
    final saved = await _saved();
    if (saved == null) return null;
    final (file, :packed) = saved;
    final target = await _asideTarget(packed: packed);
    await file.copy(target);
    return target;
  }

  /// A dated name beside [path] for a world put away, not taken yet, with
  /// `.gz` after a packed one.
  Future<String> _asideTarget({required bool packed}) async {
    final now = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    final stamp =
        '${now.year.toString().padLeft(4, '0')}${two(now.month)}${two(now.day)}'
        '-${two(now.hour)}${two(now.minute)}${two(now.second)}';
    final directory = File(path).parent.path;
    final end = packed ? '.json.gz' : '.json';
    var target = '$directory/world-unreadable-$stamp$end';
    for (var n = 2; await File(target).exists(); n++) {
      target = '$directory/world-unreadable-$stamp-$n$end';
    }
    return target;
  }
}

/// Keeps the world in memory, for tests and for a window that must not touch
/// the disk.
final class MemoryWorldStore implements WorldStore {
  MemoryWorldStore([this._json]);

  String? _json;

  @override
  Future<String?> read() async => _json;

  @override
  Future<void> write(Map<String, Object?> world) async =>
      _json = jsonEncode(world);

  @override
  Future<void> clear() async => _json = null;

  @override
  Future<String?> setAside() async {
    if (_json == null) return null;
    _json = null;
    return 'memory-unreadable';
  }

  /// What [copyAside] copied last, or `null`.
  String? copied;

  @override
  Future<String?> copyAside() async {
    if (_json == null) return null;
    copied = _json;
    return 'memory-unreadable';
  }
}

/// Where the world file lies: beside the helper's own directories.
String worldPath([Map<String, String>? environment]) =>
    '${_worldDirectory(environment)}/world.json.gz';

/// Where builds before 2026-10-28 kept the world, as plain JSON: the
/// [FileWorldStore.before] of the one at [worldPath].
String plainWorldPath([Map<String, String>? environment]) =>
    '${_worldDirectory(environment)}/world.json';

String _worldDirectory(Map<String, String>? environment) {
  final home = (environment ?? Platform.environment)['HOME'] ?? '';
  return '$home/Library/Application Support/Saqlume/world';
}
