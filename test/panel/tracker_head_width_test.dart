// The SF font is read from macOS's own fonts: a Linux runner has none.
@Tags(['macos'])
library;

import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/app_controller.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/app/localized_app.dart' show saqlumeTheme;
import 'package:saqlume/console/console_link.dart';
import 'package:saqlume/core/ipc/helper_client.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/panel/block_arrangement.dart';
import 'package:saqlume/panel/block_fold.dart';
import 'package:saqlume/panel/block_menu.dart';
import 'package:saqlume/panel/blocks/todo_block.dart';
import 'package:saqlume/panel/compact_block.dart' show panelSidePadding;
import 'package:saqlume/todo/todo_book.dart';
import 'package:saqlume/todo/todo_pane.dart' show TodoChooser;
import 'package:saqlume/tracker/tracker_book.dart';
import 'package:saqlume/tracker/tracker_model.dart' show TrackerTypeKey;
import 'package:saqlume/window/window_controller.dart';
import 'package:saqlume/window/window_layout.dart';

import '../support/fake_helper.dart';
import '../support/hand_ticker.dart';
import '../support/list_memory.dart';
import '../support/snapshot_fixtures.dart';
import '../support/todo_io.dart';
import '../support/window_consoles.dart';

/// SF itself, the face the window sets its words in, under the names the
/// framework's macOS text asks for: whether the tracker's heading fits the
/// panel is a matter of this face's widths, which the test font's squares
/// would not tell (task 82, «ширину шапки мерить настоящим шрифтом в панели
/// на 260 точек»).
final _sf = File('/System/Library/Fonts/SFNS.ttf');

const _families = [
  'FlutterTest',
  'Roboto',
  'CupertinoSystemText',
  'CupertinoSystemDisplay',
  '.SF Pro Text',
  '.SF Pro Display',
  '.AppleSystemUIFont',
];

/// The owner cancels every panel of a task file.
final TodoChooser _cancels = (
  file: (_) async => null,
  newFile: (_, _) async => null,
);

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final bytes = _sf.readAsBytesSync();
    for (final family in _families) {
      await (FontLoader(
        family,
      )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
    }
  });

  late Directory root;
  late String project;
  late TodoBook book;
  late WindowController window;

  setUp(() {
    root = Directory.systemTemp.createTempSync('tracker_head_width_test');
    // The project's name as the panel names it: this one's own.
    final named = Directory('${root.path}/saqlume')..createSync();
    project = named.resolveSymbolicLinksSync();
    Directory('$project/.git').createSync();
    Directory('$project/.tracker').createSync();
    book = TodoBook(settle: const Duration(hours: 1), finder: findTodoAtOnce);
    window = WindowController(memory: ListMemory());
  });

  tearDown(() {
    window.dispose();
    root.deleteSync(recursive: true);
  });

  /// Twelve open tasks, three of them bugs: the bugs hidden, the heading
  /// says «скрыто 3», and every sign of the heading stands.
  /// The heading of a block [width] points wide, less its sides unless
  /// said.
  Future<void> pumpHeading(
    WidgetTester tester,
    Locale locale, {
    double width = WindowLayout.rightMinimum - 2 * panelSidePadding,
    bool offersTall = false,
  }) async {
    final helper = FakeHelper();
    final list = {
      'project': project,
      'exists': true,
      'revision': 1,
      'items': [
        for (var number = 1; number <= 12; number++)
          {
            'number': number,
            'folder': '$number',
            'is_epic': false,
            'epic': null,
            'title': 'Task $number',
            'status': 'open',
            'order': number * 1024,
            'created': '2026-11-19 10:00',
            'closed': null,
            'entries': 0,
            'images': 0,
            'header_broken': false,
            'duplicate': false,
            'type': number <= 3 ? 'bug' : 'feature',
          },
      ],
      'aliases': <String, Object?>{},
      'notes': null,
    };
    helper
      ..reply('tracker_list', list)
      ..reply('tracker_change', list);
    final controller = AppController(
      client: HelperClient(
        transport: helper,
        delay: helper.waitBeforeReconnect,
      ),
      clock: () => DateTime.parse(fixedCapturedAt),
      ticker: noTicker,
    );
    addTearDown(controller.dispose);
    final tracker = TrackerBook(controller);
    addTearDown(tracker.dispose);
    await tester.runAsync(() async {
      await controller.start();
      await pumpEventQueue();
    });
    window.setTrackerTypeHidden(project, TrackerTypeKey.bug, hidden: true);
    book.showProject(project);
    final links = ConsoleLinks(
      opener: NoLinkOpener(),
      home: Directory.systemTemp.path,
      hostNames: const {},
      note: (_) {},
      beep: () {},
    )..tab = (path, {line, at}) => true;
    await tester.pumpWidget(
      MaterialApp(
        theme: saqlumeTheme,
        locale: locale,
        localizationsDelegates: localizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Material(
          child: BlockNamesProject(
            names: true,
            child: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: width,
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    BlockMenuSlot(
                      button: const SizedBox.shrink(),
                      child: BlockFold(
                        folded: false,
                        onFold: ({required folded}) {},
                        sign: blockSign(CompactBlockKind.todo),
                        onTall: offersTall ? ({required tall}) {} : null,
                        child: TodoBlock(
                          book: book,
                          window: window,
                          choose: _cancels,
                          links: links,
                          tracker: tracker,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  // Task 521: a side of 260 points has room for the button that makes the
  // block tall beside the others; on a narrower left it stands on the
  // block's own sign, and nothing of the heading moves on either.
  for (final locale in AppLocalizations.supportedLocales) {
    for (final width in [WindowLayout.rightMinimum, WindowLayout.leftMinimum]) {
      testWidgets('the button of the height moves no other sign at $width '
          'points, ${locale.languageCode}', (tester) async {
        await closingTodoBook(tester, () => book, () async {
          await pumpHeading(tester, locale, width: width, offersTall: true);
          final words = lookupAppLocalizations(locale);
          final hidden = find.text(words.trackerBlockHidden(3));
          final button = find.byKey(const ValueKey('block-tall'));
          final sign = find.byKey(const ValueKey('block-sign'));
          List<double> signs() => [
            for (final key in [
              'tracker-filter',
              'tracker-search',
              'tracker-filter-reset',
              'tracker-add',
            ])
              tester.getTopLeft(find.byKey(Key(key))).dx,
            tester.getTopLeft(find.byKey(const ValueKey('block-fold'))).dx,
          ];
          final before = signs();
          final signAt = tester.getRect(sign);
          expect(button, findsNothing);

          final mouse = await tester.createGesture(
            kind: PointerDeviceKind.mouse,
          );
          addTearDown(mouse.removePointer);
          await mouse.addPointer(location: tester.getCenter(hidden));
          await tester.pumpAndSettle();
          expect(button, findsOneWidget);
          expect(signs(), before);
          final paragraph = tester.renderObject<RenderParagraph>(hidden);
          expect(
            paragraph.size.width,
            greaterThanOrEqualTo(paragraph.getMaxIntrinsicWidth(0)),
          );
          final at = tester.getRect(button);
          if (width < WindowLayout.rightMinimum) {
            expect(sign, findsNothing);
            expect(at.center.dx, moreOrLessEquals(signAt.center.dx));
          } else {
            expect(sign, findsOneWidget);
            expect(at.left, greaterThanOrEqualTo(tester.getRect(hidden).right));
            expect(at.right, lessThanOrEqualTo(before.first));
          }
        });
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
    }
  }

  for (final locale in AppLocalizations.supportedLocales) {
    testWidgets('the heading with 3 hidden fits the panel at 260 points, '
        '${locale.languageCode}', (tester) async {
      await closingTodoBook(tester, () => book, () async {
        await pumpHeading(tester, locale);
        final words = lookupAppLocalizations(locale);
        // The name gives way to the count of the hidden: at the panel's
        // narrowest the project's name is cut, «· скрыто 3» never is.
        final named = words.trackerShelfBlockProjectCount(
          'backlog',
          'saqlume',
          12,
        );
        final title = words.trackerBlockHidden(3);

        // The ⋯ of a block that folds is in its heading's card, not in the
        // line.
        for (final key in [
          'tracker-filter',
          'tracker-search',
          'tracker-filter-reset',
          'tracker-add',
        ]) {
          expect(find.byKey(Key(key)), findsOneWidget, reason: key);
        }
        final paragraph = tester.renderObject<RenderParagraph>(
          find.text(title),
        );
        expect(
          paragraph.didExceedMaxLines,
          isFalse,
          reason:
              '«$title» is ${paragraph.getMaxIntrinsicWidth(0)} wide, '
              'the heading leaves it ${paragraph.size.width}',
        );
        expect(
          paragraph.size.width,
          greaterThanOrEqualTo(paragraph.getMaxIntrinsicWidth(0)),
        );
        expect(find.text(named), findsOneWidget);
        expect(
          tester.getTopRight(find.text(named)).dx,
          lessThanOrEqualTo(tester.getTopLeft(find.text(title)).dx),
          reason: 'the name stands before the count, cut where it must be',
        );
        expect(
          tester.getTopRight(find.text(title)).dx,
          lessThanOrEqualTo(
            tester.getTopLeft(find.byKey(const Key('tracker-filter'))).dx,
          ),
        );
      });
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
  }
}
