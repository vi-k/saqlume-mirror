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
import 'package:saqlume/panel/blocks/tracker_backlog_block.dart';
import 'package:saqlume/panel/blocks/tracker_working_block.dart';
import 'package:saqlume/panel/compact_block.dart' show panelSidePadding;
import 'package:saqlume/project/git_ignore_offers.dart';
import 'package:saqlume/tracker/tracker_book.dart';
import 'package:saqlume/tracker/tracker_filter.dart' show TrackerShelf;
import 'package:saqlume/tracker/tracker_model.dart' show TrackerTypeKey;
import 'package:saqlume/window/shown_project.dart';
import 'package:saqlume/window/window_controller.dart';

import '../support/fake_helper.dart';
import '../support/hand_ticker.dart';
import '../support/list_memory.dart';
import '../support/snapshot_fixtures.dart';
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
  late ShownProject shownProject;
  late WindowController window;
  late GitIgnoreOffers ignore;

  setUp(() {
    root = Directory.systemTemp.createTempSync('tracker_head_width_test');
    // The project's name as the panel names it: this one's own.
    final named = Directory('${root.path}/saqlume')..createSync();
    project = named.resolveSymbolicLinksSync();
    Directory('$project/.git').createSync();
    Directory('$project/.tracker').createSync();
    shownProject = ShownProject();
    addTearDown(shownProject.dispose);
    window = WindowController(memory: ListMemory());
    ignore = GitIgnoreOffers.off();
    addTearDown(ignore.dispose);
  });

  tearDown(() {
    window.dispose();
    root.deleteSync(recursive: true);
  });

  /// Twelve open tasks, three of them bugs: the bugs hidden, the heading
  /// says «скрыто 3», and every sign of the heading stands.
  /// The heading of a block [width] points wide, less its sides unless
  /// said. [working], the In progress block's: all twelve at work but the
  /// three, which wait for the owner.
  Future<TrackerBook> pumpHeading(
    WidgetTester tester,
    Locale locale, {
    double width = 260.0 - 2 * panelSidePadding,
    bool offersTall = false,
    bool working = false,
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
            'status': !working
                ? 'open'
                : number <= 3
                ? 'review'
                : 'working',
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
    shownProject.show(project);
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
                        sign: blockSign(
                          working
                              ? CompactBlockKind.trackerWorking
                              : CompactBlockKind.trackerBacklog,
                        ),
                        onTall: offersTall ? ({required tall}) {} : null,
                        child: working
                            ? TrackerWorkingBlock(
                                shown: shownProject,
                                window: window,
                                links: links,
                                tracker: tracker,
                              )
                            : TrackerBacklogBlock(
                                shown: shownProject,
                                window: window,
                                ignore: ignore,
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
    return tracker;
  }

  // Task 596: a count by the magnifier or a cross of its own pushed the
  // block's name out of a panel of 260 points, so words typed light the
  // magnifier and move nothing.
  for (final locale in AppLocalizations.supportedLocales) {
    testWidgets('the heading of In progress fits 260 points, words typed or '
        'not, ${locale.languageCode}', (tester) async {
      final tracker = await pumpHeading(tester, locale, working: true);
      final words = lookupAppLocalizations(locale);
      final waiting = find.text(words.trackerWorkingWaiting(3));
      final name = find.text(words.trackerWorkingBlock(12));
      final signs = [
        find.byKey(const Key('tracker-search@working')),
        find.byKey(const Key('tracker-working-waiting')),
        find.byKey(const ValueKey('block-fold')),
      ];
      List<Rect> places() => [
        for (final one in [name, waiting, ...signs]) tester.getRect(one),
      ];
      final before = places();
      for (final said in [name, waiting]) {
        final paragraph = tester.renderObject<RenderParagraph>(said);
        expect(
          paragraph.size.width,
          greaterThanOrEqualTo(paragraph.getMaxIntrinsicWidth(0)),
        );
      }
      expect(before[1].right, lessThanOrEqualTo(before[2].left));

      tracker.setSearch(project, 'Task 1', shelf: TrackerShelf.working);
      await tester.pumpAndSettle();
      expect(places(), before);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
  }

  // Task 521: a side of 260 points has room for the button that makes the
  // block tall beside the others; on a narrower left it stands on the
  // block's own sign, and nothing of the heading moves on either.
  for (final locale in AppLocalizations.supportedLocales) {
    for (final width in [260.0, 220.0]) {
      testWidgets('the button of the height moves no other sign at $width '
          'points, ${locale.languageCode}', (tester) async {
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

        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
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
        if (width < 260.0) {
          expect(sign, findsNothing);
          expect(at.center.dx, moreOrLessEquals(signAt.center.dx));
        } else {
          expect(sign, findsOneWidget);
          expect(at.left, greaterThanOrEqualTo(tester.getRect(hidden).right));
          expect(at.right, lessThanOrEqualTo(before.first));
        }
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
    }
  }

  for (final locale in AppLocalizations.supportedLocales) {
    testWidgets('the heading with 3 hidden fits the panel at 260 points, '
        '${locale.languageCode}', (tester) async {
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
      final paragraph = tester.renderObject<RenderParagraph>(find.text(title));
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
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
  }
}
