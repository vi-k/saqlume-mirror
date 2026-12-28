import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../console/console_link.dart';
import '../project/folder_watcher.dart';
import '../shared/path_names.dart';
import '../tracker/tracker_image_scale.dart';
import 'md_grid_view.dart' show mdLinkPath;

/// The largest file shown as a picture, 20 MB, as a task's feed has it.
const mdLargestPicture = 20 * 1024 * 1024;

/// A picture as its file was read: [size] in points, a Retina screenshot's
/// at half its pixels ([trackerImageScale]). Two of one file unchanged are
/// equal, and a file written over makes another: Flutter's cache of images,
/// keyed by it, does not show the old one.
@immutable
final class MdPictureFile {
  const MdPictureFile({
    required this.path,
    required this.modified,
    required this.length,
    required this.size,
    this.scale = 1,
  });

  final String path;
  final DateTime modified;
  final int length;
  final Size size;

  /// Its pixels a point; 1 for an SVG, which has none.
  final double scale;

  /// Its own size on a screen of [ratio] pixels a point. One that names no
  /// density is a pixel of the screen for each of its own, as the tab it
  /// opens in has it: at a point for each it came out twice as large there,
  /// and blurred (the owner's answer of 2026-12-28, task 517).
  Size sizeOn(double ratio) =>
      isSvg || scale > 1 ? size : size / math.max(1, ratio);

  bool get isSvg => _isSvg(path);

  @override
  bool operator ==(Object other) =>
      other is MdPictureFile &&
      other.path == path &&
      other.modified == modified &&
      other.length == length;

  @override
  int get hashCode => Object.hash(path, modified, length);

  @override
  String toString() => 'MdPictureFile($path, $size)';
}

bool _isSvg(String path) => path.toLowerCase().endsWith('.svg');

/// A raster picture's image, kept by the file as it was read, and no wider
/// than [across] pixels.
///
/// It is made smaller here and not by the decoder ([ResizeImage]), which
/// blends four neighbouring points for each pixel and, more than twice
/// smaller, drops the rest: a sheet six times smaller lost strokes of its
/// words.
final class MdPictureImage extends FileImage {
  MdPictureImage(this.picture, {this.across}) : super(File(picture.path));

  final MdPictureFile picture;
  final int? across;

  @override
  ImageStreamCompleter loadImage(FileImage key, ImageDecoderCallback decode) =>
      super.loadImage(key, (buffer, {getTargetSize}) async {
        final codec = await decode(buffer, getTargetSize: getTargetSize);
        final across = this.across;
        // The frames of one that moves are shown as they are, one at a time.
        return across == null || codec.frameCount > 1
            ? codec
            : _SmallerCodec(codec, across);
      });

  @override
  bool operator ==(Object other) =>
      other is MdPictureImage &&
      other.picture == picture &&
      other.across == across;

  @override
  int get hashCode => Object.hash(picture, across);
}

/// The one frame of [_whole], drawn [_across] pixels wide.
final class _SmallerCodec implements ui.Codec {
  const _SmallerCodec(this._whole, this._across);

  final ui.Codec _whole;
  final int _across;

  @override
  int get frameCount => _whole.frameCount;

  @override
  int get repetitionCount => _whole.repetitionCount;

  @override
  Future<ui.FrameInfo> getNextFrame() async {
    final frame = await _whole.getNextFrame();
    final whole = frame.image;
    if (whole.width <= _across) return frame;
    final down = math.max(1, (whole.height * _across / whole.width).round());
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder).drawImageRect(
      whole,
      Offset.zero & Size(whole.width.toDouble(), whole.height.toDouble()),
      Offset.zero & Size(_across.toDouble(), down.toDouble()),
      ui.Paint()..filterQuality = FilterQuality.medium,
    );
    final drawing = recorder.endRecording();
    try {
      return _SmallerFrame(
        frame.duration,
        await drawing.toImage(_across, down),
      );
    } finally {
      drawing.dispose();
      whole.dispose();
    }
  }

  @override
  void dispose() => _whole.dispose();
}

final class _SmallerFrame implements ui.FrameInfo {
  const _SmallerFrame(this.duration, this.image);

  @override
  final Duration duration;

  @override
  final ui.Image image;
}

/// An SVG's loader, kept by the file as it was read.
final class MdPictureSvg extends SvgLoader<void> {
  const MdPictureSvg(this.path, this.modified, this.length);

  MdPictureSvg.of(MdPictureFile file)
    : this(file.path, file.modified, file.length);

  final String path;
  final DateTime modified;
  final int length;

  @override
  String provideSvg(void message) =>
      utf8.decode(File(path).readAsBytesSync(), allowMalformed: true);

  @override
  bool operator ==(Object other) =>
      other is MdPictureSvg &&
      other.path == path &&
      other.modified == modified &&
      other.length == length;

  @override
  int get hashCode => Object.hash(path, modified, length);
}

/// The pictures of one markdown file, by their addresses as it writes them:
/// each file's size read, and the file followed (task 517). A picture not
/// there, not read or from the net is none ([of]), and the text shows its
/// caption.
///
/// An address is read as a Command-click reads it, from the file's [folder]
/// ([mdLinkPath], [ConsoleLinks.target]). One with a scheme other than
/// `file:` is never read: nothing goes to the net.
///
/// The sizes read are remembered for the window ([forget]): a tab opened
/// again lays its text out with them at once, and they are looked at anew
/// after.
class MdPictureBook extends ChangeNotifier {
  MdPictureBook({
    required this.folder,
    required this.links,
    FolderWatcher? watcher,
    this.settle = const Duration(milliseconds: 150),
    this.rewatch = const Duration(seconds: 2),
  }) : _watcher = watcher ?? FolderWatcher.shared;

  /// The folder of the markdown file.
  final String folder;
  final ConsoleLinks links;
  final FolderWatcher _watcher;

  /// How long a file is left alone after an event of it before it is read:
  /// one written in pieces is read once.
  final Duration settle;

  /// How long a folder whose watch ended twice waits to be watched again.
  final Duration rewatch;

  /// How many files are read at a time.
  static const _most = 4;

  /// How long a picture read waits for the others under way to be told with
  /// it: a page of ten is laid out once and not ten times.
  static const _together = Duration(milliseconds: 100);

  final _shown = <String, _Shown>{};
  final _folders = <String, _Folder>{};
  final _queue = <_Shown>[];
  var _reading = 0;
  Timer? _telling;
  var _changed = false;
  var _disposed = false;

  /// The folders whose watch ended once.
  final _lost = <String>{};
  final _rereads = <Timer>{};

  /// How many reads have ended: what a case where nothing is to change waits
  /// for.
  @visibleForTesting
  int get reads => _reads;
  int _reads = 0;

  /// The folders watched.
  @visibleForTesting
  Set<String> get watched => {..._folders.keys};

  /// The picture at [address], or none while it is not to be shown.
  MdPictureFile? of(String address) => _shown[address]?.file;

  /// Whether every picture asked for has been looked at, or is remembered:
  /// whether the lines kept for them now are the lines they take.
  bool get known =>
      _shown.values.every((shown) => shown.file != null || shown.taken > 0);

  /// Follows the pictures at [addresses], and no others.
  void show(Set<String> addresses) {
    _shown.removeWhere((address, shown) {
      if (addresses.contains(address)) return false;
      _unfollow(shown);
      _queue.remove(shown);
      return true;
    });
    for (final address in addresses) {
      if (_shown.containsKey(address) || !_isLocal(address)) continue;
      final shown = _shown[address] = _Shown(address);
      final path = _Memory.paths[(folder, address)];
      if (path != null) shown.file = _Memory.files[path]?.file;
      _read(shown);
    }
  }

  /// Told by the view that [file] does not decode, though its header reads:
  /// its caption is shown until the file changes.
  Future<void> spoiled(MdPictureFile file) async {
    final now = await _stamp(file.path);
    if (now?.modified == file.modified && now?.length == file.length) {
      _Memory.keep(_Memory.files, file.path, (
        modified: file.modified,
        length: file.length,
        file: null,
      ));
    }
    for (final shown in [..._shown.values]) {
      if (shown.file == file) _read(shown);
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _telling?.cancel();
    for (final timer in _rereads) {
      timer.cancel();
    }
    for (final watched in _folders.values) {
      watched.stop();
    }
    _folders.clear();
    _shown.clear();
    _queue.clear();
    super.dispose();
  }

  /// Lets go of every size remembered.
  @visibleForTesting
  static void forget() {
    _Memory.files.clear();
    _Memory.paths.clear();
  }

  static bool _isLocal(String address) {
    if (address.isEmpty || address.startsWith('#')) return false;
    return !consoleLinkHasScheme(address) ||
        address.toLowerCase().startsWith('file:');
  }

  bool _isHere(_Shown shown) =>
      !_disposed && identical(_shown[shown.address], shown);

  /// Reads [shown] in its turn, once however often it is asked before that.
  void _read(_Shown shown) {
    if (!_isHere(shown) || _queue.contains(shown)) return;
    _queue.add(shown);
    // Not at once: [show] is called as the view is built, and looking for a
    // file asks the disk.
    if (_reading == 0) scheduleMicrotask(_next);
  }

  void _next() {
    while (_reading < _most && _queue.isNotEmpty && !_disposed) {
      _reading++;
      unawaited(
        _readNow(_queue.removeAt(0)).whenComplete(() {
          _reading--;
          _reads++;
          if (_disposed) return;
          _next();
          if (_reading == 0) _tell(Duration.zero);
        }),
      );
    }
  }

  Future<void> _readNow(_Shown shown) async {
    final number = ++shown.asked;
    final place = _locate(shown.address);
    // Before the file is read: what changes in it from here on is heard.
    _follow(shown, place.folder);
    shown.path = place.path;
    final path = place.path;
    final file = path == null ? null : await _fileAt(path);
    // One that ended after a later one is let go.
    if (!_isHere(shown) || number < shown.taken) return;
    shown.taken = number;
    if (path != null) {
      _Memory.keep(_Memory.paths, (folder, shown.address), path);
    }
    if (shown.file == file) return;
    shown.file = file;
    _changed = true;
    _tell(_together);
  }

  /// Tells of the pictures that changed, [within] this time.
  void _tell(Duration within) {
    if (!_changed || _disposed) return;
    if (_telling != null && within > Duration.zero) return;
    _telling?.cancel();
    _telling = Timer(within, () {
      _telling = null;
      _changed = false;
      notifyListeners();
    });
  }

  /// Where the picture at [address] is, none while it is nowhere, and the
  /// folder to watch for it: its own, or the nearest one there over it.
  ({String? path, String folder}) _locate(String address) {
    final text = mdLinkPath(address, folder: folder);
    var target = links.target(text, folder: folder);
    if (target != null && !target.isScheme('file')) target = null;
    final path = target?.toFilePath();
    var over = pathParent(path ?? _wanted(text));
    while (over != '/' && !Directory(over).existsSync()) {
      over = pathParent(over);
    }
    return (path: path, folder: over);
  }

  /// The path [text] names once its file is there: no place after the name,
  /// its `%XX` turned back.
  String _wanted(String text) {
    if (consoleLinkHasScheme(text)) {
      try {
        return Uri.parse(text).toFilePath();
      } on FormatException {
        return '$folder/';
      } on UnsupportedError {
        // An address of another machine.
        return '$folder/';
      }
    }
    var name = text.split(RegExp('[?#]')).first;
    try {
      name = Uri.decodeComponent(name);
    } on ArgumentError {
      // A `%` of the name's own.
    }
    return name.startsWith('~') ? '${links.home}${name.substring(1)}' : name;
  }

  void _follow(_Shown shown, String folder) {
    if (shown.folder == folder) return;
    _unfollow(shown);
    shown.folder = folder;
    final watched = _folders[folder] ??= _watch(folder);
    watched.shown.add(shown);
  }

  void _unfollow(_Shown shown) {
    final watched = _folders[shown.folder];
    shown.folder = null;
    if (watched == null) return;
    watched.shown.remove(shown);
    watched.due.remove(shown);
    if (watched.shown.isNotEmpty) return;
    watched.stop();
    _folders.remove(watched.path);
  }

  _Folder _watch(String folder) {
    final watched = _Folder(folder);
    watched.watch = _watcher
        .watch(folder)
        .listen(
          (event) => _heard(watched, event),
          onError: (Object _, StackTrace _) => _ended(watched),
          onDone: () => _ended(watched),
        );
    unawaited(
      _watcher.ready(folder).then((_) {
        // What changed between a read and the watch's start is told by none.
        if (identical(_folders[folder], watched)) {
          watched.shown.forEach(_read);
        }
      }),
    );
    return watched;
  }

  /// Something changed in a folder: a picture of that name is read again,
  /// and one that is nowhere is looked for again.
  void _heard(_Folder watched, FolderEvent event) {
    final names = {
      pathBaseName(event.path),
      if (event.destination case final to?) pathBaseName(to),
    };
    watched.due.addAll(
      watched.shown.where((shown) {
        final path = shown.path;
        return path == null || names.contains(pathBaseName(path));
      }),
    );
    if (watched.due.isEmpty) return;
    // A folder never quiet is still read, once a second.
    final since = watched.since ??= clock.now();
    if (watched.settling != null &&
        clock.now().difference(since) > const Duration(seconds: 1)) {
      return;
    }
    watched.settling?.cancel();
    watched.settling = Timer(settle, () {
      final due = [...watched.due];
      watched
        ..due.clear()
        ..settling = null
        ..since = null;
      due.forEach(_read);
    });
  }

  /// A folder's watch ended: it went, or the system stopped it. Its pictures
  /// are looked for again, and followed where they are then.
  void _ended(_Folder watched) {
    if (_disposed || !identical(_folders[watched.path], watched)) return;
    watched.stop();
    _folders.remove(watched.path);
    final shown = [...watched.shown];
    for (final picture in shown) {
      picture.folder = null;
    }
    late final Timer timer;
    timer = Timer(_lost.add(watched.path) ? settle : rewatch, () {
      _rereads.remove(timer);
      shown.forEach(_read);
    });
    _rereads.add(timer);
  }

  static Future<({DateTime modified, int length})?> _stamp(String path) async {
    try {
      final stat = await File(path).stat();
      return stat.type == FileSystemEntityType.file
          ? (modified: stat.modified, length: stat.size)
          : null;
    } on FileSystemException {
      return null;
    }
  }

  /// The picture at [path], its size as remembered when the file is as it
  /// was, else read; none for one that cannot be shown.
  static Future<MdPictureFile?> _fileAt(String path) async {
    final stamp = await _stamp(path);
    if (stamp == null || stamp.length == 0 || stamp.length > mdLargestPicture) {
      return null;
    }
    final known = _Memory.files[path];
    if (known != null &&
        known.modified == stamp.modified &&
        known.length == stamp.length) {
      return known.file;
    }
    final scale = _isSvg(path) ? 1.0 : trackerImageScale(File(path));
    final Size? size;
    try {
      size = _isSvg(path)
          ? await _svgSize(MdPictureSvg(path, stamp.modified, stamp.length))
          : await _rasterSize(path);
      // Whatever a codec or a parser throws at a broken file, an error of
      // the parser's own among it (`StateError` for no SVG): it is no
      // picture.
      // ignore: avoid_catches_without_on_clauses
    } catch (_) {
      return null;
    }
    if (size == null || size.isEmpty || !size.isFinite) return null;
    final file = MdPictureFile(
      path: path,
      modified: stamp.modified,
      length: stamp.length,
      size: size / scale,
      scale: scale,
    );
    _Memory.keep(_Memory.files, path, (
      modified: stamp.modified,
      length: stamp.length,
      file: file,
    ));
    return file;
  }

  static Future<Size> _rasterSize(String path) async {
    final buffer = await ui.ImmutableBuffer.fromFilePath(path);
    try {
      final descriptor = await ui.ImageDescriptor.encoded(buffer);
      try {
        return Size(descriptor.width.toDouble(), descriptor.height.toDouble());
      } finally {
        descriptor.dispose();
      }
    } finally {
      buffer.dispose();
    }
  }

  /// An SVG's own size, or its `viewBox`'s; none for one `flutter_svg` would
  /// draw wrong and say nothing: with a style sheet or HTML in it, or with a
  /// picture of another address, which it leaves out.
  static Future<Size?> _svgSize(MdPictureSvg loader) async {
    final text = utf8.decode(
      await File(loader.path).readAsBytes(),
      allowMalformed: true,
    );
    if (_svgBeyond.hasMatch(text) ||
        _svgImage
            .allMatches(text)
            .any((image) => _svgOutside.hasMatch(image[0]!))) {
      return null;
    }
    final info = await vg.loadPicture(loader, null);
    try {
      return info.size;
    } finally {
      info.picture.dispose();
    }
  }

  static final _svgBeyond = RegExp(
    r'<(?:[\w.-]+:)?(?:style|foreignObject)[\s>/]',
  );
  static final _svgImage = RegExp(r'<(?:[\w.-]+:)?image\s[^>]*>');
  static final _svgOutside = RegExp('href\\s*=\\s*["\']\\s*(?!data:)');
}

/// The sizes the window's books read last.
abstract final class _Memory {
  static const _most = 500;

  /// By the file's path; no picture for one that does not decode.
  static final files =
      <String, ({DateTime modified, int length, MdPictureFile? file})>{};

  /// Where an address of a folder's file was found, so that a tab opened
  /// again asks the disk nothing before it is drawn.
  static final paths = <(String folder, String address), String>{};

  static void keep<K, V>(Map<K, V> memory, K key, V value) {
    memory.remove(key);
    memory[key] = value;
    if (memory.length > _most) memory.remove(memory.keys.first);
  }
}

/// A picture the book follows.
final class _Shown {
  _Shown(this.address);

  final String address;
  MdPictureFile? file;

  /// Where its file was found last; null while it is nowhere.
  String? path;

  /// The folder watched for it.
  String? folder;

  /// The reads begun, and the last one taken in, by number.
  var asked = 0, taken = 0;
}

/// A folder watched for the pictures in it.
final class _Folder {
  _Folder(this.path);

  final String path;
  final shown = <_Shown>{};
  StreamSubscription<FolderEvent>? watch;

  /// The pictures to read once it is quiet, and since when they wait.
  final due = <_Shown>{};
  Timer? settling;
  DateTime? since;

  void stop() {
    settling?.cancel();
    settling = null;
    unawaited(watch?.cancel());
    watch = null;
  }
}
