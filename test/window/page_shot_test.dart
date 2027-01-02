import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/window/html_page_view.dart';
import 'package:saqlume/window/page_marks_script.dart';
import 'package:saqlume/window/page_shot.dart';

import '../support/page_host_fixture.dart';

// The owner's task 647: the picture a remark on a page goes with.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('a picture of a place shows', () {
    const view = Size(1200, 900);

    test('what is around it', () {
      expect(
        shotAround(const Rect.fromLTWH(400, 300, 300, 200), view),
        const Rect.fromLTRB(240, 140, 860, 660),
      );
    });

    test('no less than can be read, a small place in its middle', () {
      expect(
        shotAround(const Rect.fromLTWH(590, 440, 20, 20), view),
        const Rect.fromLTWH(360, 280, 480, 340),
      );
    });

    test('nothing past the edge, and as much of the page by it', () {
      expect(
        shotAround(const Rect.fromLTWH(0, 0, 20, 20), view),
        const Rect.fromLTWH(0, 0, 480, 340),
      );
      expect(
        shotAround(const Rect.fromLTWH(1180, 880, 20, 20), view),
        const Rect.fromLTWH(720, 560, 480, 340),
      );
      expect(shotAround(Offset.zero & view, view), Offset.zero & view);
      expect(
        shotAround(const Rect.fromLTWH(10, 10, 20, 20), const Size(300, 200)),
        const Rect.fromLTWH(0, 0, 300, 200),
      );
    });
  });

  group('of a page', () {
    late FakePageHost host;
    late HtmlPages pages;

    setUp(() {
      host = FakePageHost();
      pages = HtmlPages(host: host)..listen(open: (_) {});
      // The script, and its token with it, is on the page.
      pages.run(
        'a',
        pages.marksScript((on: true, hover: true, marks: [], chosen: null)),
      );
      host.ran.clear();
    });
    tearDown(() => pages.dispose());

    Future<PageShot?> shoot({Duration answer = const Duration(seconds: 2)}) =>
        shootPage(
          (
            run: (script) => pages.run('a', script),
            shoot: () => host.shoot('a'),
            said: pages.marksOf('a'),
          ),
          apart: Duration.zero,
          answer: answer,
        );

    Future<(Image, int Function(double x, double y))> read(
      PageShot shot,
    ) async {
      final codec = await instantiateImageCodec(shot.png);
      final image = (await codec.getNextFrame()).image;
      final data = (await image.toByteData())!;
      return (
        image,
        (double x, double y) =>
            data.getUint32((y.floor() * image.width + x.floor()) * 4) >>> 8,
      );
    }

    for (final (what, late, scale) in [
      ('a page that keeps up', 0, 2.0),
      ('a page some pictures late', 3, 2.0),
      ('a page on a screen of another scale', 1, 1.25),
    ]) {
      test('$what: the place in its pixels, no stamp on it', () async {
        host
          ..late = late
          ..scale = scale
          ..element = const Rect.fromLTWH(40, 20, 100, 40);
        final shot = (await shoot())!;
        final (image, colourAt) = await read(shot);
        // 480 wide at the least, and 160 over and under the frame's 46; the
        // corner is on it, where the stamp was.
        expect(
          (image.width, image.height),
          ((480 * scale).round(), (366 * scale).round()),
        );
        expect(shot.place, Rect.fromLTRB(37, 17, 143, 63) * scale);
        for (var square = 0; square < pageStampSquares; square++) {
          expect(
            colourAt((square + 0.5) * 6 * scale, 3 * scale),
            0xFFFFFF,
            reason: 'square $square',
          );
        }
        expect(colourAt(90 * scale, 40 * scale), 0x0000FF);
        expect(host.kinds, ['stamp', 'hide', 'show']);
      });
    }

    test('whose stamp never shows, or never goes, there is none', () async {
      host.late = 1000;
      expect(await shoot(), isNull);
      expect(host.shots, 15);
      expect(host.kinds, ['stamp', 'show'], reason: 'the frames are back');
    });

    test('some of whose pictures never came out, the next one is it', () async {
      host.lost = 4;
      expect(await shoot(), isNotNull);
    });

    test('whose element is out of it there is none', () async {
      host.element = null;
      expect(await shoot(), isNull);
      expect(host.kinds, ['stamp', 'hide', 'show']);
    });

    test('that does not answer there is none', () async {
      host.hears = false;
      expect(await shoot(answer: const Duration(milliseconds: 20)), isNull);
      expect(host.shots, 0);
    });
  });

  group('what a page says', () {
    PageMarksSaid? of(String line) => PageMarksSaid.of(line, 't');

    test('is heard with the token of its script alone', () {
      expect(of('{"kind":"esc","token":"t"}'), isA<PageMarksEsc>());
      expect(of('{"kind":"esc","token":"u"}'), isNull);
      expect(of('{"kind":"esc"}'), isNull);
      // Before the script is there, a page is ready without one.
      expect(of('{"kind":"ready"}'), isA<PageMarksReady>());
    });

    test('is a chosen element only whole, its words of no great length', () {
      String chosen(String rest) =>
          '{"kind":"chosen","token":"t","id":"1","view":[800,600],$rest}';
      final heard =
          of(
                chosen(
                  '"rect":[1,2,3,4],"selector":"#a","trace":null,'
                  '"element":"b#a","said":"${'x' * 401}"',
                ),
              )!
              as PageMarksChosen;
      expect(heard.place, (
        rect: const Rect.fromLTWH(1, 2, 3, 4),
        view: const Size(800, 600),
      ));
      expect(heard.spot.selector, '#a');
      expect(heard.spot.element, 'b#a');
      expect(heard.spot.said, isEmpty);
      for (final rect in [
        'null', '[1,2,3]', '[1,2,0,4]', '[1,2,-3,4]', '[1,2,"3",4]', //
        '{"x":1}',
      ]) {
        expect(of(chosen('"rect":$rect')), isNull, reason: rect);
      }
    });

    test('is nothing where it is no line of the script', () {
      for (final line in ['', 'x', '[]', '7', '{"kind":"other","token":"t"}']) {
        expect(of(line), isNull, reason: line);
      }
    });
  });
}

extension on Rect {
  Rect operator *(double by) =>
      Rect.fromLTRB(left * by, top * by, right * by, bottom * by);
}
