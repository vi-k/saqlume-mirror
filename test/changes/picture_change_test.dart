import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/action_log.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/changes/picture_change.dart';
import 'package:saqlume/changes/picture_diff.dart';
import 'package:saqlume/changes/picture_place.dart';
import 'package:saqlume/changes/picture_view.dart';
import 'package:saqlume/changes/task_changes_book.dart';
import 'package:saqlume/dashboard/dashboard_theme.dart';
import 'package:saqlume/l10n/app_localizations.dart';

const hole = Rect.fromLTWH(200, 100, 48, 48);
const blue = Color(0xFF2040C0), red = Color(0xFFC02020);

/// A picture [width] by [height] of [ground] with [patches] over it, the
/// clear ones cut out.
Future<Uint8List> png(
  int width,
  int height, {
  Color ground = blue,
  Map<Rect, Color> patches = const {},
}) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder)..drawColor(ground, BlendMode.src);
  for (final MapEntry(:key, :value) in patches.entries) {
    canvas.drawRect(
      key,
      Paint()
        ..color = value
        ..blendMode = BlendMode.src
        ..isAntiAlias = false,
    );
  }
  final image = await recorder.endRecording().toImage(width, height);
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return bytes!.buffer.asUint8List();
}

void main() {
  late PictureStand stand;
  late ValueNotifier<PictureView> view;
  late int touched;
  late Future<PictureDiff> Function(PicturePoints, PicturePoints) compare;
  Finder key(String name) =>
      find.byKey(ValueKey('changes-picture-$name'), skipOffstage: false);
  String said(WidgetTester tester, String name) =>
      tester.widget<Text>(key(name)).data!;

  setUp(() {
    stand = PictureStand();
    view = ValueNotifier(PictureView.diff);
    touched = 0;
    compare = pictureDiffAway;
  });

  /// Lets the engine and the isolate answer.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      await tester.pump();
    }
  }

  Future<void> show(
    WidgetTester tester,
    ChangedPicture picture, {
    Size size = const Size(824, 650),
    double ratio = 1,
  }) async {
    tester.view
      ..physicalSize = size * ratio
      ..devicePixelRatio = ratio;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: dashboardLightTheme,
        localizationsDelegates: localizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Material(
          child: RepaintBoundary(
            key: const ValueKey('shot'),
            child: ValueListenableBuilder(
              valueListenable: view,
              builder: (context, shown, _) => PictureChangeView(
                picture: picture,
                stand: stand,
                view: shown,
                onView: (chosen) => view.value = chosen,
                onTouched: () => touched++,
                compare: compare,
                actOf: (what, {by}) =>
                    Act(OwnerAction.changesPress, what: what, by: by),
              ),
            ),
          ),
        ),
      ),
    );
    await settle(tester);
  }

  /// The colours of the points of the window drawn now.
  Future<Color Function(Offset at)> shot(WidgetTester tester) async {
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(const ValueKey('shot')),
    );
    final (width, data) = (await tester.runAsync(() async {
      final image = await boundary.toImage();
      return (image.width, (await image.toByteData())!);
    }))!;
    return (at) {
      final i = (at.dy.floor() * width + at.dx.floor()) * 4;
      return Color.fromARGB(
        data.getUint8(i + 3),
        data.getUint8(i),
        data.getUint8(i + 1),
        data.getUint8(i + 2),
      );
    };
  }

  /// Where the point [x], [y] of the pictures is on the screen, both of them
  /// [width] by [height] and seen whole at their own size.
  Offset at(WidgetTester tester, double x, double y, Size picture) =>
      tester.getCenter(key('shown')) -
      picture.center(Offset.zero) +
      Offset(x, y);

  Future<ChangedPicture> pair(
    WidgetTester tester, {
    Map<Rect, Color> was = const {},
    Map<Rect, Color> then = const {},
    Size size = const Size(400, 300),
    Size? grown,
  }) async => (await tester.runAsync(() async {
    final after = grown ?? size;
    return (
      old: await png(size.width.toInt(), size.height.toInt(), patches: was),
      now: await png(after.width.toInt(), after.height.toInt(), patches: then),
    );
  }))!;

  const size = Size(400, 300);

  testWidgets('what differs keeps its colour, the rest is quieted', (
    tester,
  ) async {
    await show(
      tester,
      await pair(tester, then: {const Rect.fromLTWH(200, 104, 40, 40): red}),
    );
    expect(said(tester, 'said'), 'After · differences: 1');
    expect(said(tester, 'sizes'), startsWith('400 × 300 · '));
    final colour = await shot(tester);
    expect(colour(at(tester, 220, 120, size)), red);
    final quiet = colour(at(tester, 40, 250, size));
    expect(quiet, isNot(blue));
    expect(quiet.r, greaterThan(blue.r));

    // A click, and what was there is in the same outline.
    await tester.tapAt(at(tester, 40, 250, size));
    await tester.pump();
    expect(stand.before, isTrue);
    expect(said(tester, 'said'), 'Before · differences: 1');
    expect((await shot(tester))(at(tester, 220, 120, size)), blue);
    expect(touched, 1);
  });

  testWidgets('a drag moves the picture and does not turn it', (tester) async {
    await show(
      tester,
      await pair(tester, then: {const Rect.fromLTWH(200, 104, 40, 40): red}),
    );
    await tester.drag(
      key('shown'),
      const Offset(60, 30),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
    expect(stand.before, isFalse);
    expect(stand.place, isNotNull);
    expect(stand.place!.centre.dx, lessThan(200));
  });

  testWidgets('the place looked at is kept from one way to another', (
    tester,
  ) async {
    final picture = await pair(
      tester,
      then: {const Rect.fromLTWH(200, 104, 40, 40): red},
    );
    stand.place = const PicturePlace(scale: 3, centre: Offset(220, 124));
    await show(tester, picture);
    for (final next in [...PictureView.values, PictureView.diff]) {
      view.value = next;
      await tester.pump();
      expect(stand.place!.scale, closeTo(3, 1e-6), reason: '$next');
      expect(stand.place!.centre.dx, closeTo(220, 1e-6), reason: '$next');
      expect(stand.place!.centre.dy, closeTo(124, 1e-6), reason: '$next');
    }
    expect((await shot(tester))(tester.getCenter(key('shown'))), red);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the curtain parts them, and its edge moves no picture', (
    tester,
  ) async {
    view.value = PictureView.curtain;
    await show(tester, await pair(tester, then: {Offset.zero & size: red}));
    var colour = await shot(tester);
    expect(colour(at(tester, 100, 150, size)), blue);
    expect(colour(at(tester, 300, 150, size)), red);

    await tester.drag(
      key('edge'),
      const Offset(-150, 0),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
    expect(stand.place, isNull);
    colour = await shot(tester);
    expect(colour(at(tester, 40, 150, size)), blue);
    expect(colour(at(tester, 100, 150, size)), red);

    // Dragged far out, it stays within reach.
    await tester.drag(
      key('edge'),
      const Offset(-2000, 0),
      kind: PointerDeviceKind.mouse,
    );
    expect(stand.edge, 0);
  });

  testWidgets('at the ends of the overlay only one of them is there', (
    tester,
  ) async {
    final picture = await pair(
      tester,
      was: {const Rect.fromLTWH(40, 40, 40, 40): red},
      then: {hole: const Color(0x00000000)},
    );
    view.value = PictureView.swap;
    await show(tester, picture);
    final places = [
      for (final (x, y) in [(60.0, 60.0), (220.0, 120.0), (229.0, 129.0)])
        at(tester, x, y, size),
    ];
    var colour = await shot(tester);
    final after = places.map(colour).toList();
    stand.turn();
    await tester.pump();
    colour = await shot(tester);
    final before = places.map(colour).toList();
    expect(after, isNot(before));

    view.value = PictureView.mix;
    stand.mix = 1;
    await tester.pump();
    colour = await shot(tester);
    expect(places.map(colour), after);
    stand.mix = 0;
    await tester.pump();
    colour = await shot(tester);
    expect(places.map(colour), before);

    // Between them what is alike in both is as it is.
    stand.mix = 0.5;
    await tester.pump();
    final alike = (await shot(tester))(at(tester, 350, 250, size));
    expect(alike.r, closeTo(blue.r, 0.01));
    expect(alike.b, closeTo(blue.b, 0.01));
  });

  testWidgets('the same points are said to be the same', (tester) async {
    final bytes = (await tester.runAsync(() => png(400, 300)))!;
    // As written by another program: a comment after the picture's end.
    final again = Uint8List.fromList([...bytes, 0, 0, 0, 0]);
    await show(tester, (old: bytes, now: again));
    expect(
      said(tester, 'said'),
      'After · the same picture, only the file changed',
    );
    final colour = await shot(tester);
    expect(colour(at(tester, 200, 150, size)), blue);
  });

  testWidgets('a picture grown says both sizes and outlines what came', (
    tester,
  ) async {
    await show(tester, await pair(tester, grown: const Size(400, 340)));
    expect(said(tester, 'sizes'), startsWith('400 × 300 → 400 × 340 · '));
    expect(said(tester, 'said'), 'After · differences: 1');
    final colour = await shot(tester);
    expect(colour(at(tester, 200, 320, const Size(400, 340))), blue);
    expect(colour(at(tester, 200, 100, const Size(400, 340))), isNot(blue));
  });

  testWidgets('the way is chosen by its word, or in a menu where it is '
      'narrow', (tester) async {
    final picture = await pair(
      tester,
      then: {const Rect.fromLTWH(200, 104, 40, 40): red},
    );
    await show(tester, picture);
    await tester.tap(key('view-side'));
    await tester.pump();
    expect(view.value, PictureView.side);
    expect(key('old'), findsOneWidget);
    expect(key('now'), findsOneWidget);

    await show(tester, picture, size: const Size(400, 500));
    expect(key('view-mix'), findsNothing);
    await tester.tap(key('views'));
    await tester.pumpAndSettle();
    await tester.tap(key('view-mix'));
    await tester.pumpAndSettle();
    expect(view.value, PictureView.mix);
    expect(key('view-mix'), findsNothing);
    expect(key('mix'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('one that does not read is beside the other, with no choice', (
    tester,
  ) async {
    final bytes = (await tester.runAsync(() => png(40, 20)))!;
    await show(tester, (old: Uint8List.fromList([1, 2, 3]), now: bytes));
    expect(key('old'), findsOneWidget);
    expect(find.textContaining('cannot be shown'), findsOneWidget);
    expect(key('view-diff'), findsNothing);
    expect(key('views'), findsNothing);
  });

  testWidgets('what was found of the picture before is not said of the next', (
    tester,
  ) async {
    await show(
      tester,
      await pair(tester, then: {const Rect.fromLTWH(200, 104, 40, 40): red}),
    );
    expect(said(tester, 'said'), 'After · differences: 1');
    final next = await pair(
      tester,
      then: {
        const Rect.fromLTWH(200, 104, 40, 40): red,
        const Rect.fromLTWH(40, 200, 40, 40): red,
      },
    );
    await show(tester, next);
    expect(said(tester, 'said'), 'After · differences: 2');
    expect(tester.takeException(), isNull);
  });

  testWidgets('it is on the screen while the two are compared, and an answer '
      'of the picture before is dropped', (tester) async {
    final answers = <Completer<PictureDiff>>[];
    compare = (_, _) => (answers..add(Completer())).last.future;
    final then = {const Rect.fromLTWH(200, 104, 40, 40): red};
    await show(tester, await pair(tester, then: then));
    final colour = await shot(tester);
    expect(colour(at(tester, 40, 250, size)), blue);
    expect(said(tester, 'said'), 'After');
    await tester.pump(const Duration(milliseconds: 400));
    expect(said(tester, 'said'), 'After · looking for differences…');

    await show(tester, await pair(tester, then: {...then, hole: red}));
    expect(answers, hasLength(2));
    answers.first.complete(PictureDiff.of(_dot(0), _dot(0)));
    await settle(tester);
    expect(said(tester, 'said'), 'After');
    answers.last.complete(PictureDiff.of(_dot(0), _dot(255)));
    await settle(tester);
    expect(said(tester, 'said'), 'After · differences: 1');
  });

  testWidgets('a failure to compare leaves the picture shown', (tester) async {
    compare = (_, _) => throw const OutOfMemoryError();
    await show(tester, await pair(tester, then: {hole: red}));
    await tester.pump(const Duration(milliseconds: 400));
    expect(said(tester, 'said'), 'After');
    expect((await shot(tester))(at(tester, 40, 250, size)), blue);
  });

  testWidgets('of too many points it says so, and the other ways work', (
    tester,
  ) async {
    // Small themselves, and large together.
    final picture = await pair(
      tester,
      size: const Size(8000, 1),
      grown: const Size(1, 8000),
    );
    compare = (_, _) => fail('compared');
    await show(tester, picture);
    expect(said(tester, 'said'), 'After · too large to look for differences');
    view.value = PictureView.curtain;
    await tester.pump();
    expect(said(tester, 'before'), 'Before');
    expect(tester.takeException(), isNull);
  });

  testWidgets('one that moves stands still but beside the other', (
    tester,
  ) async {
    final moves = File('test/changes/fixtures/moves.gif').readAsBytesSync();
    await show(tester, (
      old: moves,
      now: (await tester.runAsync(() => png(40, 20)))!,
    ));
    expect(said(tester, 'said'), 'After · differences: 1 · first frame');
    view.value = PictureView.mix;
    await tester.pump();
    expect(said(tester, 'still'), 'first frame');
    expect(key('before'), findsNothing);
    view.value = PictureView.side;
    await tester.pump();
    expect(
      find.descendant(of: key('old'), matching: find.byType(Image)),
      findsOneWidget,
    );
    expect(find.textContaining('first frame'), findsNothing);
  });
}

PicturePoints _dot(int value) => (
  bytes: Uint8List.fromList([value, value, value, 255]),
  width: 1,
  height: 1,
);
