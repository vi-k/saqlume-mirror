import 'dart:async';
import 'dart:io';

import 'package:clock/clock.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/agents/desk/screen_capture.dart';
import 'package:saqlume/core/model/window_values.dart';
import 'package:saqlume/core/platform/places.dart';

/// `0600` and `0700`: Dart has no octal literals.
const _fileMode = 0x180;
const _directoryMode = 0x1C0;

void main() {
  late Directory root;
  late Directory captures;
  late DateTime moment;

  setUp(() {
    root = Directory.systemTemp.createTempSync('saqlume-captures-');
    captures = Directory('${root.path}/captures');
    moment = DateTime.utc(2026, 10, 19, 12, 34, 56, 789);
  });
  tearDown(() => root.deleteSync(recursive: true));

  DateTime clock() {
    final now = moment;
    moment = moment.add(const Duration(seconds: 1));
    return now;
  }

  ScreenCapture captureOf({
    Future<Map<Object?, Object?>?> Function(String app, String? title)?
    findWindow,
    Future<Uint8List?> Function(int? windowId, int scale)? picture,
    Duration patience = const Duration(seconds: 4),
    Future<bool> Function()? recordingAllowed,
    Future<void> Function(File file, Uint8List bytes)? writeBytes,
    WindowValues Function() values = WindowValues.defaults,
  }) => ScreenCapture(
    recordingAllowed: recordingAllowed ?? () async => true,
    findWindow: findWindow ?? (_, _) async => null,
    picture: picture ?? (_, _) async => _pngHeader(1512, 982),
    directory: captures,
    now: clock,
    patience: patience,
    writeBytes: writeBytes,
    values: values,
  );

  test('the screen is written as the host drew it', () async {
    final asked = <(int?, int)>[];
    final png = _pngHeader(3024, 1964);
    final capture = captureOf(
      picture: (window, scale) async {
        asked.add((window, scale));
        return png;
      },
    );

    final taken = await capture.take(const ScreenSubject(), scale: 2);

    expect(asked, [(null, 2)]);
    expect((taken.width, taken.height), (3024, 1964));
    expect(taken.takenAt, DateTime.utc(2026, 10, 19, 12, 34, 56, 789));
    expect(taken.path, startsWith('${captures.path}/'));
    expect(taken.path, endsWith('-screen.png'));
    expect(File(taken.path).readAsBytesSync(), png);
    expect(File(taken.path).statSync().mode & 0x1FF, _fileMode);
    expect(captures.statSync().mode & 0x1FF, _directoryMode);
    // Nothing half-written is left beside it.
    expect(captures.listSync().map((entry) => entry.path), [taken.path]);
  });

  test('a folder left open to everyone is narrowed to the owner', () async {
    captures.createSync();
    Process.runSync('/bin/chmod', ['755', captures.path]);

    final taken = await captureOf().take(const ScreenSubject(), scale: 1);

    expect(captures.statSync().mode & 0x1FF, _directoryMode);
    expect(File(taken.path).statSync().mode & 0x1FF, _fileMode);
  });

  test('a folder that cannot be narrowed is a failure, not a picture '
      'everyone can read', () async {
    captures.createSync();
    Process.runSync('/bin/chmod', ['755', captures.path]);
    // Immutable: chmod is refused with EPERM, as for a folder not the
    // owner's.
    Process.runSync('/usr/bin/chflags', ['uchg', captures.path]);
    addTearDown(
      () => Process.runSync('/usr/bin/chflags', ['nouchg', captures.path]),
    );

    await expectLater(
      captureOf().take(const ScreenSubject(), scale: 1),
      throwsA(
        isA<CaptureFailure>().having(
          (failure) => failure.reason,
          'reason',
          startsWith('no captures directory: chmod 700 failed'),
        ),
      ),
    );
    expect(captures.listSync(), isEmpty);
    expect(captures.statSync().mode & 0x1FF, 0x1ED);
  }, tags: 'macos');

  test('the folder is the owner\'s own, under his home', () {
    expect(
      captureDirectoryPath(
        environment: {'HOME': '/Users/owner'},
        system: PlacesSystem.macos,
      ),
      '/Users/owner/Library/Application Support/Saqlume/captures',
    );
    expect(
      captureDirectoryPath(
        environment: {'HOME': '/home/owner'},
        system: PlacesSystem.linux,
      ),
      '/home/owner/.local/share/saqlume/captures',
    );
  });

  test('a window is the very window that was found', () async {
    final asked = <(String, String?)>[];
    final pictured = <int?>[];
    final capture = captureOf(
      findWindow: (app, title) async {
        asked.add((app, title));
        return {'id': 42, 'app': 'Simulator', 'title': 'iPhone 16'};
      },
      picture: (window, scale) async {
        pictured.add(window);
        return _pngHeader(400, 800);
      },
    );

    final found = await capture.find(app: 'simulator', title: 'iphone');
    final taken = await capture.take(found!, scale: 1);

    expect(asked, [('simulator', 'iphone')]);
    expect((found.id, found.app, found.title), (42, 'Simulator', 'iPhone 16'));
    expect(pictured, [42]);
    expect(taken.path, endsWith('-window.png'));
  });

  test(
    'no window found is nothing, and an untitled one has no title',
    () async {
      final answers = <Map<Object?, Object?>?>[
        null,
        {'id': 7, 'app': 'Finder', 'title': null},
      ];
      final capture = captureOf(
        findWindow: (_, _) async => answers.removeAt(0),
      );

      expect(await capture.find(app: 'Simulator'), isNull);
      final untitled = await capture.find(app: 'Finder');
      expect((untitled!.id, untitled.app, untitled.title), (7, 'Finder', null));
    },
  );

  test(
    'without the right to record the screen, the host\'s word is kept',
    () async {
      PlatformException refusal() => PlatformException(
        code: 'screen_recording_needed',
        message: 'Saqlume may not record the screen.',
      );
      final capture = captureOf(
        findWindow: (_, _) async => throw refusal(),
        picture: (_, _) async => throw refusal(),
      );

      await expectLater(
        capture.find(app: 'Simulator'),
        throwsA(isA<ScreenRecordingNeeded>()),
      );
      await expectLater(
        capture.take(const ScreenSubject(), scale: 1),
        throwsA(isA<ScreenRecordingNeeded>()),
      );
    },
  );

  test('the host says whether Saqlume may record the screen', () async {
    expect(
      await captureOf(recordingAllowed: () async => false).mayRecord(),
      isFalse,
    );
    expect(
      await captureOf(recordingAllowed: () async => true).mayRecord(),
      isTrue,
    );
  });

  // A host that cannot say leaves the word to the capture itself, which asks
  // macOS again and says `screen_recording_needed` if it must.
  test('a host that cannot say is taken as yes', () async {
    for (final failure in [
      PlatformException(code: 'unknown'),
      MissingPluginException(),
    ]) {
      final capture = captureOf(recordingAllowed: () async => throw failure);
      expect(await capture.mayRecord(), isTrue);
    }
  });

  test('a host that drew nothing, not a PNG, or failed is a failure', () async {
    for (final answer in <Future<Uint8List?> Function()>[
      () async => null,
      () async => Uint8List.fromList([1, 2, 3]),
      () async => throw PlatformException(code: 'capture_failed'),
      () async => throw MissingPluginException(),
    ]) {
      final capture = captureOf(picture: (_, _) => answer());

      await expectLater(
        capture.take(const ScreenSubject(), scale: 1),
        throwsA(isA<CaptureFailure>()),
      );
    }
    final lost = captureOf(
      findWindow: (_, _) async => throw MissingPluginException(),
    );
    await expectLater(
      lost.find(app: 'Simulator'),
      throwsA(isA<CaptureFailure>()),
    );
  });

  test('a scale nobody offers is refused before the host is asked', () async {
    var asked = 0;
    final capture = captureOf(
      picture: (_, _) async {
        asked += 1;
        return _pngHeader(1, 1);
      },
    );

    await expectLater(
      capture.take(const ScreenSubject(), scale: 3),
      throwsA(isA<CaptureFailure>()),
    );
    expect(asked, 0);
  });

  test('the twenty-first picture deletes the oldest', () async {
    final capture = captureOf();

    final paths = <String>[];
    for (var i = 0; i < 21; i += 1) {
      paths.add((await capture.take(const ScreenSubject(), scale: 1)).path);
    }

    final kept = captures.listSync().map((entry) => entry.path).toSet();
    expect(kept, hasLength(20));
    expect(kept, isNot(contains(paths.first)));
    expect(kept, containsAll(paths.skip(1)));
  });

  test('agents.pictures_kept: as many are kept as it says', () async {
    var values = WindowValues.fromJson({'agents.pictures_kept': 3})!;
    final capture = captureOf(values: () => values);
    Future<int> after(int more) async {
      for (var i = 0; i < more; i += 1) {
        await capture.take(const ScreenSubject(), scale: 1);
      }
      return captures.listSync().length;
    }

    expect(await after(5), 3);
    values = WindowValues.fromJson({'agents.pictures_kept': 1})!;
    expect(await after(1), 1);
  });

  test('a picture whose name sorts before twenty older ones is kept', () async {
    captures.createSync();
    final later = [
      for (var i = 0; i < 20; i += 1)
        '${captures.path}/20261020T0000${i.toString().padLeft(2, '0')}'
            '.000000Z-screen.png',
    ];
    for (final path in later) {
      File(path).writeAsBytesSync(const [0]);
    }
    // The clock stepped back: the new name sorts first of all.
    final taken = await captureOf().take(const ScreenSubject(), scale: 1);

    expect(File(taken.path).existsSync(), isTrue);
    expect(captures.listSync(), hasLength(20));
    expect(File(later.first).existsSync(), isFalse);
    expect(later.skip(1).every((path) => File(path).existsSync()), isTrue);
  });

  test('pictures of the window and the icon before 2026-10-20 age out with '
      'the rest', () async {
    captures.createSync();
    final old = [
      '${captures.path}/20261019T000000.000000Z-window.png',
      '${captures.path}/20261019T000001.000000Z-menu_bar_icon.png',
    ];
    for (final path in old) {
      File(path).writeAsBytesSync(const [0]);
    }
    final capture = captureOf();

    for (var i = 0; i < 19; i += 1) {
      await capture.take(const ScreenSubject(), scale: 1);
    }

    expect(captures.listSync(), hasLength(20));
    expect(File(old.first).existsSync(), isFalse);
    expect(File(old.last).existsSync(), isTrue);
  });

  test('a file of another shape is neither counted nor removed', () async {
    captures.createSync();
    final foreign = [
      '${captures.path}/x.png',
      '${captures.path}/.x.png.tmp',
      '${captures.path}/20261019T000000Z-screen.png',
    ];
    for (final path in foreign) {
      File(path).writeAsBytesSync(const [0]);
    }
    final capture = captureOf();

    final ours = <String>[];
    for (var i = 0; i < 20; i += 1) {
      ours.add((await capture.take(const ScreenSubject(), scale: 1)).path);
    }

    expect(foreign.every((path) => File(path).existsSync()), isTrue);
    expect(ours.every((path) => File(path).existsSync()), isTrue);
  });

  test(
    'a capture that never finishes fails, and the next one is taken',
    () async {
      var asked = 0;
      final capture = captureOf(
        picture: (_, _) {
          asked += 1;
          return asked == 1
              ? Completer<Uint8List?>().future
              : Future.value(_pngHeader(22, 22));
        },
        // The patience covers the second take too, its write to disk with
        // it: 50 ms ran out under the whole suite's load on 2026-10-21.
        patience: const Duration(milliseconds: 500),
      );

      await expectLater(
        capture.take(const ScreenSubject(), scale: 1),
        throwsA(isA<CaptureFailure>()),
      );
      final next = await capture
          .take(const ScreenSubject(), scale: 1)
          .timeout(const Duration(seconds: 2));

      expect(File(next.path).existsSync(), isTrue);
    },
  );

  test('a capture asked behind a hung one answers within the patience it '
      'was asked with', () async {
    var asked = 0;
    final capture = captureOf(
      picture: (_, _) {
        asked += 1;
        return asked == 1
            ? Completer<Uint8List?>().future
            : Future.delayed(
                const Duration(milliseconds: 500),
                () => _pngHeader(22, 22),
              );
      },
      patience: const Duration(milliseconds: 400),
    );
    final clock = Stopwatch()..start();

    final first = capture.take(const ScreenSubject(), scale: 1);
    final second = capture.take(const ScreenSubject(), scale: 1);

    await expectLater(first, throwsA(isA<CaptureFailure>()));
    await expectLater(second, throwsA(isA<CaptureFailure>()));
    // Its own patience after the queue's would be 400 and 500 more.
    expect(clock.elapsed, lessThan(const Duration(milliseconds: 750)));
  });

  test('a picture that comes in time is kept, however long its write takes, '
      'not failed over', () async {
    const patience = Duration(milliseconds: 200);
    final capture = captureOf(
      picture: (_, _) async => _pngHeader(22, 22),
      patience: patience,
      // Only the wait for the host is bounded: a deadline that also covered
      // the write fires halfway through this one, its timer set first and
      // due first.
      writeBytes: (file, bytes) async {
        await Future<void>.delayed(patience * 2);
        await file.writeAsBytes(bytes);
      },
    );

    // A clock held still: the machine's load spends none of the patience
    // before the host is asked.
    final taken = await withClock(
      Clock.fixed(moment),
      () => capture.take(const ScreenSubject(), scale: 1),
    );

    expect(File(taken.path).existsSync(), isTrue);
  });

  test('a picture that comes too late is written nowhere', () async {
    final arrived = Completer<void>();
    final capture = captureOf(
      picture: (_, _) => Future.delayed(const Duration(milliseconds: 300), () {
        arrived.complete();
        return _pngHeader(22, 22);
      }),
      patience: const Duration(milliseconds: 100),
    );

    await expectLater(
      capture.take(const ScreenSubject(), scale: 1),
      throwsA(isA<CaptureFailure>()),
    );
    await arrived.future;
    await Future<void>.delayed(const Duration(milliseconds: 100));

    expect(captures.existsSync() ? captures.listSync() : const [], isEmpty);
  });

  test('the names sort as the moments they were taken at', () async {
    final capture = captureOf();
    final moments = [
      DateTime.utc(2026, 10, 19, 9, 0, 0, 5),
      DateTime.utc(2026, 10, 19, 9, 0, 0, 5, 1),
      DateTime.utc(2026, 10, 19, 10),
    ];
    final names = <String>[];
    for (final at in moments) {
      moment = at;
      final taken = await capture.take(const ScreenSubject(), scale: 1);
      names.add(taken.path.split('/').last);
    }

    expect([...names]..sort(), names);
    expect(names.first, startsWith('20261019T090000.005000Z'));
  });
}

/// The signature and the `IHDR` of a PNG of this size: all the capture reads
/// of what the host hands it.
Uint8List _pngHeader(int width, int height) {
  final data = ByteData(33);
  const signature = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];
  for (var i = 0; i < signature.length; i += 1) {
    data.setUint8(i, signature[i]);
  }
  data.setUint32(8, 13);
  for (final (i, letter) in 'IHDR'.codeUnits.indexed) {
    data.setUint8(12 + i, letter);
  }
  data.setUint32(16, width);
  data.setUint32(20, height);
  data.setUint8(24, 8);
  data.setUint8(25, 6);
  return data.buffer.asUint8List();
}
