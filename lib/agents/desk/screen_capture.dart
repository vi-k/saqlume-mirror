import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:flutter/services.dart';

import '../../core/model/window_values.dart';

import '../../core/platform/places.dart';
import 'owner_only.dart';

/// Where an agent's pictures of the screen are kept: beside the helper's own
/// directories, in a folder only the owner can open.
///
/// The agent does not choose it. A path an agent could name is a path it
/// could point at anything of the owner's, and the window would be writing
/// there with his rights.
String captureDirectoryPath({
  Map<String, String>? environment,
  PlacesSystem? system,
}) => Places.of(environment: environment, system: system).captures;

/// The picture could not be taken. The agent hears `capture_failed`; the
/// reason is for the journal.
final class CaptureFailure implements Exception {
  const CaptureFailure(this.reason);

  final String reason;

  @override
  String toString() => 'The capture failed: $reason';
}

/// A picture on disk, and what it is a picture of.
final class CaptureResult {
  const CaptureResult({
    required this.path,
    required this.width,
    required this.height,
    required this.takenAt,
  });

  /// Absolute, inside the captures directory.
  final String path;

  /// In pixels: the logical size times the scale asked for.
  final int width;
  final int height;
  final DateTime takenAt;
}

/// What an agent asked to be pictured: the main display, or one window of
/// an app, found before the owner is asked so the plaque can name it.
sealed class CaptureSubject {
  const CaptureSubject();
}

/// The display with the menu bar. The owner's word was one monitor.
final class ScreenSubject extends CaptureSubject {
  const ScreenSubject();
}

/// The very window the plaque names, by the window server's number: one
/// that closes in between is a failure, never another window of that app.
final class WindowSubject extends CaptureSubject {
  const WindowSubject({required this.id, required this.app, this.title});

  final int id;

  /// The app's name, as the menu bar shows it.
  final String app;

  /// What the title bar says, when it says anything.
  final String? title;
}

/// A window asked for but not looked for: without the right to record the
/// screen macOS tells no titles, and the plaque that says the right is
/// missing names the window as the agent did. Never taken.
final class SoughtWindow extends CaptureSubject {
  const SoughtWindow({required this.app, this.title});

  final String app;
  final String? title;
}

/// Saqlume may not record the screen: the owner grants it in System
/// Settings, and the app starts again before the grant is seen. The agent
/// hears `screen_recording_needed`.
final class ScreenRecordingNeeded implements Exception {
  const ScreenRecordingNeeded();

  @override
  String toString() => 'Saqlume may not record the screen';
}

/// Pictures of the screen, or of one window of any app, for an agent of the
/// owner's: see `docs/records/2026-10-20-screen-capture-design.md`.
///
/// The host takes them through ScreenCaptureKit; this side names the files,
/// keeps the newest [keep] and takes one picture at a time.
final class ScreenCapture {
  ScreenCapture({
    required this._recordingAllowed,
    required this._findWindow,
    required this._picture,
    required this._directory,
    required this._now,
    this._patience = const Duration(seconds: 4),
    this._values = WindowValues.defaults,
    Future<void> Function(File file, Uint8List bytes)? writeBytes,
  }) : _writeBytes = writeBytes ?? _writeFlushed;

  /// The host's `screenRecordingAllowed`.
  final Future<bool> Function() _recordingAllowed;

  /// The host's `findWindow`: `{id, app, title}` of the topmost window of
  /// [app] whose title has [title] in it, or null.
  final Future<Map<Object?, Object?>?> Function(String app, String? title)
  _findWindow;

  /// The host's `capturePng`: the window numbered so, or the main display
  /// when there is no number.
  final Future<Uint8List?> Function(int? windowId, int scale) _picture;
  final Directory _directory;
  final DateTime Function() _now;

  /// How long the host may take over one picture, counted from the moment
  /// the agent asked for it, the wait behind another capture included. Less
  /// than the helper's five seconds, so a capture that hangs — the host never
  /// answering — is told as a failure while the agent still waits, and the
  /// next capture is not held behind it.
  final Duration _patience;

  /// How a picture's bytes reach the disk: a test's disk as slow as it needs,
  /// to see that the write is not under [_patience].
  final Future<void> Function(File file, Uint8List bytes) _writeBytes;

  static Future<void> _writeFlushed(File file, Uint8List bytes) =>
      file.writeAsBytes(bytes, flush: true);

  /// How many pictures are kept. Each is a few hundred kilobytes, and an agent
  /// that looks after every change it makes would otherwise fill the disk.
  int get keep => _values()[WindowNumber.agentPicturesKept];
  final WindowValues Function() _values;

  static const scales = {1, 2};

  static const _pngSignature = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];

  /// The capture in progress. Pictures are taken one at a time, so two
  /// agents asking at once cannot prune each other's file or race for a name.
  Future<void> _last = Future<void>.value();

  /// Whether macOS lets Saqlume record the screen. A host that cannot say
  /// is taken at yes: the capture asks macOS again, and its refusal is
  /// [ScreenRecordingNeeded] all the same.
  Future<bool> mayRecord() async {
    try {
      return await _recordingAllowed();
    } on PlatformException {
      return true;
    } on MissingPluginException {
      return true;
    }
  }

  /// The window [find] names, or null when no window on the screen is one.
  Future<WindowSubject?> find({required String app, String? title}) async {
    final Map<Object?, Object?>? found;
    try {
      found = await _findWindow(app, title);
    } on PlatformException catch (error) {
      throw _hostFailure(error);
    } on MissingPluginException catch (error) {
      throw CaptureFailure('the host finds no windows: $error');
    }
    if (found == null) return null;
    return switch (found) {
      {'id': final int id, 'app': final String app} => WindowSubject(
        id: id,
        app: app,
        title: found['title'] is String ? found['title']! as String : null,
      ),
      _ => throw CaptureFailure('the host found $found'),
    };
  }

  Future<CaptureResult> take(CaptureSubject subject, {required int scale}) {
    // The zone's clock, which a test can hold still.
    final asked = clock.stopwatch()..start();
    final turn = _last.then(
      (_) => _take(subject, scale, () => _patience - asked.elapsed),
    );
    _last = turn.then<void>((_) {}, onError: (Object _) {});
    return turn;
  }

  /// Keeps a picture taken another way — Linux's window drawing itself, or
  /// KDE's dialog (task 112) — as [take] keeps the host's: named by the
  /// moment and [kind] (`screen` or `window`), written whole, the folder
  /// pruned, one at a time with the host's pictures.
  Future<CaptureResult> keepPicture(Uint8List bytes, {required String kind}) {
    final turn = _last.then((_) async {
      final takenAt = _now().toUtc();
      final (width, height) = _pngSize(bytes);
      final path = await _write(bytes, '${_stamp(takenAt)}-$kind.png');
      await _prune(keeping: path);
      return CaptureResult(
        path: path,
        width: width,
        height: height,
        takenAt: takenAt,
      );
    });
    _last = turn.then<void>((_) {}, onError: (Object _) {});
    return turn;
  }

  /// Only the wait for the host is bounded by [left]. A picture that came in
  /// time is written whole and the folder pruned before the next capture
  /// starts: a deadline that fell mid-write would report a failure over a
  /// picture left on disk, and let the next capture prune beside this one.
  Future<CaptureResult> _take(
    CaptureSubject subject,
    int scale,
    Duration Function() left,
  ) async {
    if (!scales.contains(scale)) {
      throw CaptureFailure('no scale of $scale');
    }
    final takenAt = _now().toUtc();
    final (windowId, kind) = switch (subject) {
      ScreenSubject() => (null, 'screen'),
      WindowSubject(:final id) => (id, 'window'),
      SoughtWindow(:final app) => throw CaptureFailure('$app never looked for'),
    };
    // Spent in the queue already: the host is not asked for a picture
    // nobody will wait for.
    final patience = left();
    if (patience <= Duration.zero) throw _tooLong;
    final Uint8List? bytes;
    try {
      // `timeout` stops the waiting, not the host: a picture that arrives
      // after it is dropped rather than written for nobody.
      bytes = await _picture(
        windowId,
        scale,
      ).timeout(patience, onTimeout: () => throw _tooLong);
    } on PlatformException catch (error) {
      throw _hostFailure(error);
    } on MissingPluginException catch (error) {
      throw CaptureFailure('the host took no picture: $error');
    }
    if (bytes == null) throw const CaptureFailure('the host took no picture');
    final (width, height) = _pngSize(bytes);
    final path = await _write(bytes, '${_stamp(takenAt)}-$kind.png');
    await _prune(keeping: path);
    return CaptureResult(
      path: path,
      width: width,
      height: height,
      takenAt: takenAt,
    );
  }

  static const _tooLong = CaptureFailure('the picture took too long');

  static Exception _hostFailure(PlatformException error) =>
      error.code == 'screen_recording_needed'
      ? const ScreenRecordingNeeded()
      : CaptureFailure(error.message ?? error.code);

  /// The size an `IHDR` chunk states, which is the first chunk of every PNG.
  static (int, int) _pngSize(Uint8List bytes) {
    var isPng =
        bytes.length >= 24 && String.fromCharCodes(bytes, 12, 16) == 'IHDR';
    for (var i = 0; isPng && i < _pngSignature.length; i += 1) {
      isPng = bytes[i] == _pngSignature[i];
    }
    if (!isPng) throw const CaptureFailure('the picture is not a PNG');
    final header = ByteData.sublistView(bytes);
    return (header.getUint32(16), header.getUint32(20));
  }

  /// Writes under a name nobody reads, then renames: an agent told the path
  /// never opens half a file. The mode is set before the rename, so the file
  /// is never under its real name readable by anyone else.
  Future<String> _write(Uint8List bytes, String name) async {
    await _ensureDirectory();
    final temporary = File('${_directory.path}/.$name.tmp');
    try {
      await _writeBytes(temporary, bytes);
      await keepOwnerOnly(ownerOnlyFileMode, temporary.path);
      return (await temporary.rename('${_directory.path}/$name')).path;
    } on OwnerOnlyFailure catch (failure) {
      await _remove(temporary);
      throw CaptureFailure(failure.reason);
    } on FileSystemException catch (error) {
      await _remove(temporary);
      throw CaptureFailure(
        'the picture could not be written: ${error.message}',
      );
    }
  }

  /// What the screen shows is the owner's own, and nobody else on the
  /// machine is to read it off a file: see `keepOwnerOnlyDirectory`.
  Future<void> _ensureDirectory() async {
    try {
      await keepOwnerOnlyDirectory(_directory);
    } on OwnerOnlyFailure catch (failure) {
      throw CaptureFailure('no captures directory: ${failure.reason}');
    }
  }

  /// Keeps the [keep] newest pictures, the one just written among them. Their
  /// names begin with the moment they were taken, written so that a name
  /// sorts as its moment does; a clock that stepped back can still put the
  /// new one first, and it is not the one to go. A file left half-written by
  /// a window that quit mid-capture goes too: captures are taken one at a
  /// time, so none is being written now. Only names of this shape are ever
  /// counted or removed: anything else in the folder is not ours.
  Future<void> _prune({required String keeping}) async {
    final List<File> files;
    try {
      files = (await _directory.list().toList()).whereType<File>().toList();
    } on FileSystemException {
      return;
    }
    String name(File file) => file.uri.pathSegments.last;
    final pictures =
        files
            .where(
              (file) =>
                  file.path != keeping && _pictureName.hasMatch(name(file)),
            )
            .toList()
          ..sort((a, b) => name(a).compareTo(name(b)));
    final stale = [
      ...pictures.take(math.max(0, pictures.length - (keep - 1))),
      ...files.where((file) => _temporaryName.hasMatch(name(file))),
    ];
    for (final file in stale) {
      await _remove(file);
    }
  }

  /// The names [_stamp] and [_write] give, and no others. `menu_bar_icon`
  /// is a name of the pictures before 2026-10-20, kept so they age out.
  static final _pictureName = RegExp(
    r'^\d{8}T\d{6}\.\d{6}Z-(screen|window|menu_bar_icon)\.png$',
  );
  static final _temporaryName = RegExp(
    r'^\.\d{8}T\d{6}\.\d{6}Z-(screen|window|menu_bar_icon)\.png\.tmp$',
  );

  static Future<void> _remove(File file) async {
    try {
      await file.delete();
    } on FileSystemException {
      // Gone already, or not ours to remove: either way the next prune tries.
    }
  }

  /// `20261019T123456.789012Z`: fixed width to the microsecond, so names sort
  /// as their moments do. `toIso8601String` drops the microseconds when they
  /// are zero, and then a later moment can sort before an earlier one.
  static String _stamp(DateTime moment) {
    String pad(int value, int width) => value.toString().padLeft(width, '0');
    final fraction = moment.millisecond * 1000 + moment.microsecond;
    return '${pad(moment.year, 4)}${pad(moment.month, 2)}${pad(moment.day, 2)}'
        'T${pad(moment.hour, 2)}${pad(moment.minute, 2)}${pad(moment.second, 2)}'
        '.${pad(fraction, 6)}Z';
  }
}
