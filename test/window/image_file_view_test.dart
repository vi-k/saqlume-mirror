import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/project/folder_watcher.dart';
import 'package:saqlume/window/image_file_view.dart';

/// The owner's word of 2026-11-18: «Делай: Cmd-клик открывает картинку во
/// вкладке, без новых пакетов».
void main() {
  // 3 × 2, its left column transparent.
  final small = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAMAAAACCAYAAACddGYaAAAAFElEQVR4nGP4z8DAAMT/QZgB'
    'mQMAfJ0J90j7VrwAAAAASUVORK5CYII=',
  );
  // 5 × 4.
  final larger = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAUAAAAECAYAAABGM/VAAAAAEUlEQVR4nGNgYPj/HxNTJAgA'
    'YkYn2egt98gAAAAASUVORK5CYII=',
  );
  // 800 × 4.
  final wide = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAyAAAAAECAYAAAB2pVvVAAAAL0lEQVR42u3XoQEAAAjDsJ3O5+wH'
    'BCoiD9Q1mSwAAMALEQAAAAMCAAAYEAAAgKsC84y0j0zsGDcAAAAASUVORK5CYII=',
  );

  late Directory room;
  late String path;
  late _Watcher watcher;

  setUp(() {
    room = Directory.systemTemp.createTempSync('image-file-view');
    path = '${room.path}/shot.png';
    watcher = _Watcher();
  });
  tearDown(() {
    watcher.close();
    if (room.existsSync()) room.deleteSync(recursive: true);
  });

  /// Shows the view of [path] and lets it read the file.
  Future<void> show(
    WidgetTester tester, {
    Matrix4? place,
    ValueChanged<Matrix4>? onPlace,
    Future<void> Function()? meanwhile,
  }) async {
    tester.view
      ..physicalSize = const Size(400, 300)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: localizationDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Material(
            child: ImageFileView(
              path: path,
              watcher: watcher,
              settle: Duration.zero,
              place: place,
              onPlace: onPlace,
            ),
          ),
        ),
      );
      await meanwhile?.call();
      await _read(tester);
    });
    await tester.pump();
  }

  /// Tells the view its file changed and lets it read it again.
  Future<void> change(WidgetTester tester) async {
    final ended = tester
        .state<ImageFileViewState>(find.byType(ImageFileView))
        .readsEnded;
    await tester.runAsync(() async {
      watcher.tell(path);
      await _read(tester, ended: ended);
    });
    await tester.pump();
  }

  String? size() => find
      .byKey(const ValueKey('image-file-size'))
      .evaluate()
      .map((element) => (element.widget as Text).data)
      .firstOrNull;

  String? zoom() => find
      .byKey(const ValueKey('image-file-zoom'))
      .evaluate()
      .map((element) => (element.widget as Text).data)
      .firstOrNull;

  String? place() => find
      .byKey(const ValueKey('image-file-place'))
      .evaluate()
      .map((element) => (element.widget as Text).data)
      .firstOrNull;

  String? note() => find
      .byKey(const ValueKey('image-file-note'))
      .evaluate()
      .map((element) => (element.widget as Text).data)
      .firstOrNull;

  testWidgets('shows the picture and its size in pixels', (tester) async {
    File(path).writeAsBytesSync(small);
    await show(tester);
    expect(find.byKey(const ValueKey('image-file-picture')), findsOneWidget);
    expect(size(), '3 × 2');
    expect(note(), isNull);
    expect(watcher.folders, [room.path]);
  });

  testWidgets('a small picture is shown at its own size, not stretched', (
    tester,
  ) async {
    File(path).writeAsBytesSync(small);
    await show(tester);
    expect(
      tester.getSize(find.byKey(const ValueKey('image-file-picture'))),
      const Size(3, 2),
    );
  });

  testWidgets('a picture overwritten under its name is read again', (
    tester,
  ) async {
    File(path).writeAsBytesSync(small);
    await show(tester);
    File(path).writeAsBytesSync(larger);
    await change(tester);
    expect(size(), '5 × 4');
  });

  testWidgets('a picture gone keeps the last one read under a note', (
    tester,
  ) async {
    File(path).writeAsBytesSync(small);
    await show(tester);
    File(path).deleteSync();
    await change(tester);
    expect(find.byKey(const ValueKey('image-file-picture')), findsOneWidget);
    expect(note(), 'The file is gone; this is what was read last');
    File(path).writeAsBytesSync(larger);
    await change(tester);
    expect(note(), isNull);
    expect(size(), '5 × 4');
  });

  testWidgets('the file is read once its watch hears: what changed before '
      'is not lost (task 210, review round 3)', (tester) async {
    File(path).writeAsBytesSync(small);
    watcher.holdReady = true;
    await show(
      tester,
      meanwhile: () async {
        // The read at once, of the picture before the change.
        await _read(tester);
        // Before the watch's first look, told by no event.
        File(path).writeAsBytesSync(larger);
        watcher.heard!.complete();
        await _read(tester, ended: 1);
      },
    );
    expect(size(), '5 × 4');
  });

  testWidgets('the picture is shown before its watch hears: a busy '
      'fseventsd held the watch\'s start for seconds', (tester) async {
    File(path).writeAsBytesSync(small);
    watcher.holdReady = true;
    await show(tester);
    expect(note(), isNull);
    expect(size(), '3 × 2');
  });

  testWidgets('the same picture read again once its watch hears says the '
      'pictures beside it come meanwhile (codex review, round 1)', (
    tester,
  ) async {
    File(path).writeAsBytesSync(small);
    watcher.holdReady = true;
    await show(tester);
    expect(size(), '3 × 2');
    expect(place(), isNull);
    await tester.runAsync(() async {
      File('${room.path}/after.png').writeAsBytesSync(small);
      watcher.heard!.complete();
      await _read(tester, ended: 1);
    });
    await tester.pump();
    expect(place(), '2 of 2 · ');
  });

  testWidgets('the read at once shows the picture though the read once the '
      'watch hears began meanwhile (codex review, round 3)', (tester) async {
    File(path).writeAsBytesSync(small);
    watcher.holdReady = true;
    final reads = <Completer<Uint8List>>[];
    final outside = Zone.current;
    Future<void> until(bool Function() done) async {
      for (var i = 0; i < 2500 && !done(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 2));
      }
      expect(done(), isTrue);
    }

    ImageFileViewState view() =>
        tester.state<ImageFileViewState>(find.byType(ImageFileView));
    tester.view
      ..physicalSize = const Size(400, 300)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.runAsync(
      () => IOOverrides.runZoned(
        () async {
          await tester.pumpWidget(
            MaterialApp(
              locale: const Locale('en'),
              localizationsDelegates: localizationDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: Material(
                child: ImageFileView(
                  path: path,
                  watcher: watcher,
                  settle: Duration.zero,
                ),
              ),
            ),
          );
          await until(() => reads.length == 1);
          // The watch hears while the read at once is under way, as a watch
          // kept from before hears at once.
          watcher.heard!.complete();
          await until(() => reads.length == 2);
          reads[0].complete(small);
          await until(() => view().readsEnded == 1);
        },
        createFile: (name) => name == path
            ? _HeldFile(name, reads)
            : outside.run(() => File(name)),
      ),
    );
    await tester.pump();
    expect(size(), '3 × 2');
    await tester.runAsync(() async {
      reads[1].complete(small);
      await until(() => view().readsEnded == 2);
    });
  });

  testWidgets('no file says so', (tester) async {
    await show(tester);
    expect(note(), 'The picture is not there');
    expect(find.byKey(const ValueKey('image-file-picture')), findsNothing);
  });

  testWidgets('bytes no codec takes say what is shown', (tester) async {
    File(path).writeAsStringSync('not a picture');
    await show(tester);
    expect(note(), contains('PNG, JPEG, GIF, WebP and BMP'));
    expect(find.byKey(const ValueKey('image-file-picture')), findsNothing);
  });

  /// Command with [key], as the owner presses it.
  Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyEvent(key);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.pump();
  }

  ImageFileViewState view(WidgetTester tester) =>
      tester.state<ImageFileViewState>(find.byType(ImageFileView));

  testWidgets('Command with + and - zooms it, 9 fits it again', (tester) async {
    File(path).writeAsBytesSync(small);
    await show(tester);
    await press(tester, LogicalKeyboardKey.equal);
    expect(view(tester).scale, closeTo(1.25, 1e-9));
    await press(tester, LogicalKeyboardKey.minus);
    await press(tester, LogicalKeyboardKey.minus);
    expect(view(tester).scale, closeTo(0.8, 1e-9));
    await press(tester, LogicalKeyboardKey.digit9);
    expect(view(tester).scale, 1);
    for (var i = 0; i < 20; i++) {
      await press(tester, LogicalKeyboardKey.minus);
    }
    expect(view(tester).scale, ImageFileView.minScale);
  });

  // The owner's word of 2026-11-18: «Сделай как в Просмотре: ⌘0 — реальный
  // размер, ⌘9 — вписать».
  testWidgets('Command-0 shows a large picture at its actual size', (
    tester,
  ) async {
    File(path).writeAsBytesSync(wide);
    await show(tester);
    final picture = find.byKey(const ValueKey('image-file-picture'));
    // 800 pixels fitted into 400.
    expect(tester.getSize(picture).width, 400);
    await tester.pump();
    expect(zoom(), '50% · ');
    await press(tester, LogicalKeyboardKey.digit0);
    expect(view(tester).scale, closeTo(2, 1e-9));
    expect(tester.getRect(picture).width, closeTo(800, 1e-6));
    expect(tester.getRect(picture).center.dx, closeTo(200, 1e-6));
    expect(zoom(), '100% · ');
    await press(tester, LogicalKeyboardKey.equal);
    expect(zoom(), '125% · ');
    await press(tester, LogicalKeyboardKey.digit9);
    expect(tester.getRect(picture).width, closeTo(400, 1e-6));
    expect(zoom(), '50% · ');
  });

  testWidgets('Command-0 leaves a small picture as it is', (tester) async {
    File(path).writeAsBytesSync(small);
    await show(tester);
    await press(tester, LogicalKeyboardKey.equal);
    await press(tester, LogicalKeyboardKey.digit0);
    expect(view(tester).scale, 1);
  });

  // Task 24 of the tracker: «при переходе с вкладки на вкладку сейчас
  // теряется масштаб и позиция картинок».
  testWidgets('says each zoom and move, and opens at the one it is given', (
    tester,
  ) async {
    File(path).writeAsBytesSync(wide);
    Matrix4? told;
    await show(tester, onPlace: (place) => told = place);
    expect(told, isNull);
    await press(tester, LogicalKeyboardKey.digit0);
    expect(told!.getMaxScaleOnAxis(), closeTo(2, 1e-9));
    final kept = told!;

    // A view of the same picture made anew, as a tab shown again makes it.
    await tester.pumpWidget(const SizedBox.shrink());
    told = null;
    await show(tester, place: kept, onPlace: (place) => told = place);
    final picture = find.byKey(const ValueKey('image-file-picture'));
    expect(view(tester).scale, closeTo(2, 1e-9));
    expect(tester.getRect(picture).width, closeTo(800, 1e-6));
    expect(tester.getRect(picture).center.dx, closeTo(200, 1e-6));
    // The line says the zoom a frame after the layout finds the fit.
    await tester.pump();
    expect(zoom(), '100% · ');
    // Opening there is not a move of the owner's.
    expect(told, isNull);
    // What it was given is the centre's, not the view's to change.
    await press(tester, LogicalKeyboardKey.digit9);
    expect(kept.getMaxScaleOnAxis(), closeTo(2, 1e-9));
    expect(told!.getMaxScaleOnAxis(), 1);
  });

  testWidgets('the line under it says its keys and size', (tester) async {
    File(path).writeAsBytesSync(small);
    await show(tester);
    expect(
      find.text(
        '← → Previous, Next · Esc Back · ⌘0 Actual Size · ⌘9 Zoom to Fit · ⌘+ ⌘− Zoom',
      ),
      findsOneWidget,
    );
    await tester.pump();
    expect(zoom(), '100% · ');
    expect(size(), '3 × 2');
  });

  // The owner's word of 2026-11-20: «при просмотре картинок дать
  // возможность листать по стрелкам влево/вправо картинки, находящиеся
  // рядом».
  testWidgets('the arrows go through the pictures of its folder', (
    tester,
  ) async {
    for (final name in ['shot-10.png', 'shot-2.png', 'Shot-1.png']) {
      File('${room.path}/$name').writeAsBytesSync(small);
    }
    File('${room.path}/notes.md').writeAsStringSync('not a picture');
    var shown = '${room.path}/shot-2.png';
    tester.view
      ..physicalSize = const Size(400, 300)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    late StateSetter host;
    await tester.runAsync(() async {
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: localizationDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Material(
            child: StatefulBuilder(
              builder: (context, setState) {
                host = setState;
                // A new view for every path, as the centre's tab makes it.
                return ImageFileView(
                  key: ValueKey(shown),
                  path: shown,
                  watcher: watcher,
                  settle: Duration.zero,
                  onStep: (to) => host(() => shown = to),
                );
              },
            ),
          ),
        ),
      );
      await _read(tester);
    });
    await tester.pump();
    String place() => tester
        .widget<Text>(find.byKey(const ValueKey('image-file-place')))
        .data!;
    Future<void> arrow(LogicalKeyboardKey key) async {
      await tester.runAsync(() async {
        await tester.sendKeyEvent(key);
        await tester.pump();
        await _read(tester);
      });
      await tester.pump();
    }

    // Finder's order: the case aside, 2 before 10.
    expect(place(), '2 of 3 · ');
    await arrow(LogicalKeyboardKey.arrowRight);
    expect(shown, '${room.path}/shot-10.png');
    expect(place(), '3 of 3 · ');
    // The last goes no further.
    await arrow(LogicalKeyboardKey.arrowRight);
    expect(shown, '${room.path}/shot-10.png');
    await arrow(LogicalKeyboardKey.arrowLeft);
    await arrow(LogicalKeyboardKey.arrowLeft);
    expect(shown, '${room.path}/Shot-1.png');
    expect(place(), '1 of 3 · ');
    await arrow(LogicalKeyboardKey.arrowLeft);
    expect(shown, '${room.path}/Shot-1.png');
  });

  test('a picture alone in its folder has no neighbours', () {
    File(path).writeAsBytesSync(small);
    expect(picturesBeside(path), [path]);
    expect(picturesBeside('${room.path}/gone/x.png'), [
      '${room.path}/gone/x.png',
    ]);
  });
}

/// Real reads and decodes take real time.
/// Lets the view read its file, in real time: until it has ended more than
/// [ended] reads and every read begun, five seconds at the most. A fixed
/// 200 ms fell short under the full check's load (2026-11-30, 2026-12-04):
/// «Command-0 shows a large picture…» found no picture to measure. Every
/// read begun, not only one more: the file is read at once and again once
/// the watch hears, and a change waited for the second, of the bytes
/// before it, and looked before its own read ended.
Future<void> _read(WidgetTester tester, {int ended = 0}) async {
  final view = find.byType(ImageFileView);
  for (var i = 0; i < 250; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 20));
    final state = tester.state<ImageFileViewState>(view);
    if (state.readsEnded > ended && state.readsEnded == state.readsBegun) {
      return;
    }
  }
}

/// Tells the view of changes when the test says so.
class _Watcher extends FolderWatcher {
  final _changes = StreamController<FolderEvent>.broadcast();
  final folders = <String>[];

  @override
  Stream<FolderEvent> watch(String folder, {bool recursive = false}) {
    folders.add(folder);
    return _changes.stream;
  }

  void tell(String path) => _changes.add((path: path, destination: null));

  /// Whether [ready] waits for [heard]; it completes at once otherwise.
  bool holdReady = false;

  /// What [ready] waits for, made where the view asks: a completer made in
  /// the test's fake time would tell it only at a pump.
  Completer<void>? heard;

  @override
  Future<void> ready(String folder, {bool recursive = false}) =>
      holdReady ? (heard ??= Completer<void>()).future : Future.value();

  void close() => unawaited(_changes.close());
}

/// A file whose reads wait for the case: each read is a completer in
/// [reads], completed when the case says.
class _HeldFile implements File {
  _HeldFile(this.path, this.reads);

  @override
  final String path;
  final List<Completer<Uint8List>> reads;

  @override
  Future<Uint8List> readAsBytes() {
    final read = Completer<Uint8List>();
    reads.add(read);
    return read.future;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
