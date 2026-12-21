import 'dart:io';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';

import '../core/native/native_control.dart';

/// The kinds of file taken as a picture where the field takes them by
/// themselves, by their extension: what a feed shows and what the agents
/// read as a picture.
const pictureKinds = {'png', 'jpg', 'jpeg', 'gif', 'webp'};

/// The kinds of picture file the host writes as a picture: a TIFF made a
/// PNG, a HEIC copied (`NativeControlChannel.write`). A snapshot of an
/// iPhone, or a TIFF of the Finder, is a picture all the same, not a file.
const hostPictureKinds = {'heic', 'tiff', 'tif'};

/// The extension of [path], lower case; empty with none.
String pictureKindOf(String path) {
  final name = path.substring(path.lastIndexOf('/') + 1);
  final dot = name.lastIndexOf('.');
  return dot < 0 ? '' : name.substring(dot + 1).toLowerCase();
}

/// The largest picture a field takes: what the tracker's helper takes,
/// and what an agent reads at once.
const largestPicture = ClipboardImageTooLarge.limit;

/// What a paste or a drop gave a field of pictures.
@immutable
final class PicturesTaken {
  const PicturesTaken({
    this.pictures = const [],
    this.others = const [],
    this.tooLarge = const [],
    this.tooMany = 0,
    this.unwritten = false,
  });

  /// The pictures taken, each a copy of its own in the folder of pastes.
  final List<String> pictures;

  /// The paths that are no picture: a file of another kind, a folder, or
  /// what is not there. The field says what it makes of them.
  final List<String> others;

  /// The pictures refused as too large, by where they are: a file's path,
  /// or null for the clipboard's own. «Make it smaller» makes them smaller.
  final List<String?> tooLarge;

  /// How many pictures were not taken: the field held as many as it takes.
  final int tooMany;

  /// Whether a picture could not be written: said under the field rather
  /// than lost without a word.
  final bool unwritten;

  /// Whether the field is to say something of it: a picture taken or
  /// refused.
  bool get touchesPictures =>
      pictures.isNotEmpty || tooLarge.isNotEmpty || tooMany > 0 || unwritten;
}

/// How a field takes pictures: pasted with Command-V, or dropped from the
/// Finder. The comment of a task and History's own prompt take them alike
/// (task 282): each picture a copy of its own in [folder], never the
/// owner's file, at most [largestPicture] each and [room] of them.
///
/// A file of [pictureKinds] — the field's own, by [isPicture] — is copied;
/// one of [hostPictureKinds] the host writes, a TIFF as PNG; another file,
/// a folder, or what is not there, is one of [PicturesTaken.others].
final class PictureIntake {
  const PictureIntake({
    required this.folder,
    required this.room,
    this.isPicture = _isPictureKind,
    this.native = const NativeControl(),
  });

  final String folder;

  /// How many more pictures the field takes.
  final int room;

  /// Whether the file at a path is a picture the field copies itself.
  final bool Function(String path) isPicture;

  final NativeControl native;

  static bool _isPictureKind(String path) =>
      pictureKinds.contains(pictureKindOf(path));

  /// What the clipboard gives at Command-V: the files it holds, all of
  /// them, as dropped ones are; else the picture it holds; null where it
  /// holds neither, for the field to paste its text.
  ///
  /// Files first: the Finder puts a copied file's icon beside it as a
  /// picture, which is not the file; and of three files copied in the
  /// Finder the host's own picture took the first alone.
  Future<PicturesTaken?> clipboard() async {
    final files = await native.clipboardFiles();
    if (files != null && files.isNotEmpty) return this.files(files);
    switch (await native.clipboardImageToFile(folder, keepRefused: true)) {
      case ClipboardImageFile(:final path):
        if (room <= 0) {
          deletePicture(path);
          return const PicturesTaken(tooMany: 1);
        }
        return _sized(path, source: null);
      case ClipboardImageTooLarge(:final kept):
        // Made smaller by the copy the host kept, if it kept one.
        return PicturesTaken(tooLarge: [kept]);
      case ClipboardImageUnwritten():
        return const PicturesTaken(unwritten: true);
      case null:
        return null;
    }
  }

  /// [written], a copy the host wrote, if it is no larger than the field
  /// takes; refused by [source] else.
  PicturesTaken _sized(String written, {required String? source}) {
    final file = File(written);
    if (!file.existsSync() || file.lengthSync() <= largestPicture) {
      return PicturesTaken(pictures: [written]);
    }
    deletePicture(written);
    return PicturesTaken(tooLarge: [source]);
  }

  /// What [paths], dropped from the Finder or copied there, give: see
  /// [PictureIntake].
  Future<PicturesTaken> files(List<String> paths) async {
    final pictures = <String>[];
    final others = <String>[];
    final tooLarge = <String?>[];
    var tooMany = 0;
    var unwritten = false;
    for (final path in paths) {
      final kind = pictureKindOf(path);
      final copied = isPicture(path);
      final written = !copied && hostPictureKinds.contains(kind);
      if ((!copied && !written) || !FileSystemEntity.isFileSync(path)) {
        others.add(path);
        continue;
      }
      if (pictures.length >= room) {
        tooMany++;
        continue;
      }
      if (written) {
        switch (await native.pictureFileToFile(folder, source: path)) {
          case ClipboardImageFile(path: final copy):
            final sized = _sized(copy, source: path);
            pictures.addAll(sized.pictures);
            tooLarge.addAll(sized.tooLarge);
          case ClipboardImageTooLarge():
            tooLarge.add(path);
          case ClipboardImageUnwritten():
            unwritten = true;
          case null:
            others.add(path);
        }
        continue;
      }
      final file = File(path);
      if (file.lengthSync() > largestPicture) {
        tooLarge.add(path);
        continue;
      }
      try {
        await Directory(folder).create(recursive: true);
        final copy =
            '$folder/drop-${clock.now().microsecondsSinceEpoch}'
            '-${pictures.length}.$kind';
        await file.copy(copy);
        pictures.add(copy);
      } on FileSystemException {
        unwritten = true;
      }
    }
    return PicturesTaken(
      pictures: List.unmodifiable(pictures),
      others: List.unmodifiable(others),
      tooLarge: List.unmodifiable(tooLarge),
      tooMany: tooMany,
      unwritten: unwritten,
    );
  }

  /// [sources], refused as too large (see [PicturesTaken.tooLarge]), made
  /// smaller by the host: the copies made, and the sources that could not
  /// be.
  Future<({List<String> made, List<String?> failed})> shrink(
    List<String?> sources,
  ) async {
    final made = <String>[];
    final failed = <String?>[];
    for (final source in sources) {
      final path = await native.shrinkPictureToFile(folder, source: source);
      if (path == null) {
        failed.add(source);
      } else {
        made.add(path);
      }
    }
    return (made: made, failed: failed);
  }
}

/// Deletes the copy of a picture at [path]; one gone already is fine.
/// How the Mac host names the copy it keeps of a picture it refused
/// ([ClipboardImageTooLarge.kept]).
const refusedPicturePrefix = 'refused-';

/// The copies among [sources] the Mac host kept in [folder] of pictures it
/// refused, deleted: their field offers no «Make smaller» of them any more.
/// Each was a picture of 20 MB and more, and the folder's sweep takes them
/// only a month on (review of task 416, round 2). A file of the owner's,
/// dropped from elsewhere, is never one.
void letGoRefusals(Iterable<String?> sources, String folder) {
  final trimmed = folder.endsWith('/') && folder.length > 1
      ? folder.substring(0, folder.length - 1)
      : folder;
  for (final source in sources) {
    if (source == null) continue;
    final cut = source.lastIndexOf('/');
    if (cut < 0 || source.substring(0, cut) != trimmed) continue;
    if (!source.substring(cut + 1).startsWith(refusedPicturePrefix)) continue;
    deletePicture(source);
  }
}

void deletePicture(String path) {
  try {
    File(path).deleteSync();
  } on FileSystemException {
    // Gone already: nothing waits on it.
  }
}
