import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/app/localized_app.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/panel/blocks/agents_block.dart'
    show markCalling, markMoving;
import 'package:saqlume/panel/blocks/section_colours.dart';
import 'package:saqlume/panel/compact_block.dart'
    show headingBand, tintedGround;
import 'package:saqlume/tracker/tracker_model.dart';
import 'package:saqlume/tracker/tracker_pill.dart';

import '../support/contrast.dart';

TrackerItem _epic({String? closed, String? session, String? atGate}) =>
    TrackerItem(
      number: 1,
      folder: '1-epic',
      isEpic: true,
      epic: null,
      title: 'Epic',
      status: null,
      order: 0,
      created: null,
      closed: closed,
      entries: 0,
      images: 0,
      headerBroken: false,
      duplicate: false,
      session: session,
      atGate: atGate,
    );

Widget _host(Widget child, {double width = 200}) => MaterialApp(
  home: Scaffold(
    body: Align(
      alignment: Alignment.topLeft,
      child: SizedBox(width: width, child: child),
    ),
  ),
);

// Ahem, the test font, is a square per glyph: pin the size and the spacing.
const _style = TextStyle(fontSize: 12, letterSpacing: 0);

Widget _beside(String text, String words) => Builder(
  builder: (context) => TrackerFirstLineBeside(
    text: text,
    style: _style,
    beside: TrackerPill(words: words, colour: Colors.green),
    besideWidth: trackerPillWidth(context, words),
  ),
);

/// The title's texts: the first line, then the rest if there is one.
List<Text> _titleTexts(WidgetTester tester) => tester
    .widgetList<Text>(
      find.descendant(
        of: find.byType(TrackerFirstLineBeside),
        matching: find.byType(Text),
      ),
    )
    .where((text) => text.style?.fontSize != trackerPillStyle.fontSize)
    .toList();

BuildContext pillContext(WidgetTester tester) =>
    tester.element(find.byType(TrackerPill));

void main() {
  testWidgets(
    'the first line stops before the pill and the rest takes the whole width',
    (tester) async {
      const text =
          'перенести настройки свёрток в профиль окна, чтобы '
          'переживали перезапуск';
      await tester.pumpWidget(_host(_beside(text, 'ОТКРЫТА')));
      final texts = _titleTexts(tester);
      final first = texts[0].data!;
      final rest = texts[1].data!;
      expect('$first $rest', text);
      final firstBox = tester.getRect(find.text(first));
      final restBox = tester.getRect(find.text(rest));
      final pillBox = tester.getRect(find.byType(TrackerPill));
      expect(restBox.left, firstBox.left);
      expect(firstBox.right, lessThan(pillBox.left));
      // The pill is flush right and the first line has the whole room.
      expect(pillBox.right, 200);
      expect(
        pillBox.left,
        200 - trackerPillWidth(pillContext(tester), 'ОТКРЫТА'),
      );
      expect(firstBox.width, greaterThan(100));
    },
  );

  testWidgets('a word longer than the room goes whole to the second line', (
    tester,
  ) async {
    const text = 'непрочитанного бейджа';
    await tester.pumpWidget(_host(_beside(text, 'ЖДЁТ ПОКАЗА'), width: 90));
    final texts = _titleTexts(tester);
    expect(texts[0].data, '');
    expect(texts[1].data, text);
    expect(tester.takeException(), isNull);
    final pillBox = tester.getRect(find.byType(TrackerPill));
    expect(pillBox.right, lessThanOrEqualTo(90));
  });

  testWidgets('an empty title has the pill and nothing below it', (
    tester,
  ) async {
    await tester.pumpWidget(_host(_beside('', 'ОТКРЫТА')));
    expect(tester.takeException(), isNull);
    expect(_titleTexts(tester), hasLength(1));
    expect(find.byType(TrackerPill), findsOneWidget);
  });

  testWidgets('a short title is one line beside the pill', (tester) async {
    await tester.pumpWidget(_host(_beside('Правка', 'ОТКРЫТА')));
    final texts = _titleTexts(tester);
    expect(texts[0].data, 'Правка');
    expect(texts, hasLength(1));
  });

  testWidgets("the pill says the status in the app's language", (tester) async {
    Future<AppLocalizations> words(String code) async {
      late AppLocalizations found;
      await tester.pumpWidget(
        MaterialApp(
          locale: Locale(code),
          localizationsDelegates: localizationDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Builder(
            builder: (context) {
              found = AppLocalizations.of(context)!;
              return const SizedBox();
            },
          ),
        ),
      );
      return found;
    }

    final ru = await words('ru');
    expect(trackerPillWords(ru, TrackerStatus.working), 'В РАБОТЕ');
    expect(trackerPillWords(ru, TrackerStatus.dropped), 'СНЯТА');
    expect(trackerEpicPillWords(ru, TrackerEpicState.closed), 'ЗАКРЫТ');
    final en = await words('en');
    expect(trackerPillWords(en, TrackerStatus.working), 'IN PROGRESS');
    expect(trackerPillWords(en, TrackerStatus.dropped), 'CANCELLED');
    expect(trackerEpicPillWords(en, TrackerEpicState.closed), 'CLOSED');
    // Task 76: a deferred task's pill is a quiet tint without the contour
    // an open one has, nor dimmed as a closed one is.
    expect(trackerPillWords(ru, TrackerStatus.deferred), 'ОТЛОЖЕНА');
    expect(trackerPillWords(en, TrackerStatus.deferred), 'DEFERRED');
    final deferred = TrackerPill.status(
      ThemeData(),
      ru,
      TrackerStatus.deferred,
    );
    expect(deferred.outlined, isFalse);
    expect(deferred.dim, isFalse);
    expect(deferred.colour, ThemeData().colorScheme.onSurfaceVariant);
    expect(ru.trackerTaskType('debt'), 'Техдолг');
    expect(en.trackerTaskType('debt'), 'Tech debt');

    // A task the owner accepted on its last stage waits for its session,
    // not for the owner: its own words, in the colour of work.
    expect(trackerPillWords(ru, TrackerStatus.review), 'ЖДЁТ ТЕБЯ');
    expect(
      trackerPillWords(ru, TrackerStatus.review, accepted: true),
      'ПРИНЯТА',
    );
    expect(
      trackerPillWords(en, TrackerStatus.review, accepted: true),
      'ACCEPTED',
    );
    expect(
      trackerPillWords(ru, TrackerStatus.working, accepted: true),
      'В РАБОТЕ',
      reason: 'only a task on review says it',
    );
    final theme = ThemeData();
    final accepted = TrackerPill.status(
      theme,
      ru,
      TrackerStatus.review,
      accepted: true,
    );
    expect(accepted.words, 'ПРИНЯТА');
    expect(accepted.colour, markMoving(theme.brightness));
    expect(accepted.outlined, isFalse);
    expect(accepted.dim, isFalse);
    expect(
      TrackerPill.status(theme, ru, TrackerStatus.review).colour,
      markCalling(theme.brightness),
    );
  });

  group('the stage after the status', () {
    Widget staged({required String stage, required double width}) => _host(
      Builder(
        builder: (context) => TrackerFirstLineBeside(
          text: 'Pills that say the stage',
          style: _style,
          beside: TrackerPill(
            words: 'IN PROGRESS',
            stage: stage,
            colour: Colors.green,
          ),
          besideWidth: trackerPillWidth(context, 'IN PROGRESS', stage: stage),
          besideAtLeast: trackerPillWidth(context, 'IN PROGRESS'),
        ),
      ),
      width: width,
    );

    /// How wide [text] is in the pill's type, whole.
    double whole(WidgetTester tester, String text) {
      final painter = TextPainter(
        text: TextSpan(
          text: text,
          style: DefaultTextStyle.of(pillContext(tester)).style
              .merge(trackerPillStyle),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final width = painter.width;
      painter.dispose();
      return width;
    }

    testWidgets('the pill says the status, a dot and the stage', (
      tester,
    ) async {
      await tester.pumpWidget(staged(stage: 'Build', width: 600));
      expect(find.text('IN PROGRESS'), findsOneWidget);
      expect(find.text(' · Build'), findsOneWidget);
      expect(
        tester.getSize(find.text(' · Build')).width,
        moreOrLessEquals(whole(tester, ' · Build'), epsilon: 0.5),
        reason: 'a wide row has the whole stage',
      );
      expect(
        trackerPillWidth(pillContext(tester), 'IN PROGRESS', stage: 'Build'),
        greaterThan(trackerPillWidth(pillContext(tester), 'IN PROGRESS')),
      );
    });

    testWidgets('in a narrow row the stage is cut before the status', (
      tester,
    ) async {
      const stage = 'Implementation of the whole thing';
      await tester.pumpWidget(staged(stage: stage, width: 300));
      expect(tester.takeException(), isNull);
      final status = tester.getSize(find.text('IN PROGRESS')).width;
      expect(
        status,
        moreOrLessEquals(whole(tester, 'IN PROGRESS'), epsilon: 0.5),
        reason: 'the status stays whole',
      );
      expect(
        tester.getSize(find.text(' · $stage')).width,
        lessThan(whole(tester, ' · $stage')),
        reason: 'the stage is cut',
      );
      final pill = tester.getRect(find.byType(TrackerPill));
      expect(pill.right, lessThanOrEqualTo(300));
      // The title keeps half the row: the stage does not push it out.
      expect(pill.width, lessThanOrEqualTo(150 + 0.5));
      expect(
        tester.getSize(find.text(' · $stage')).width,
        greaterThan(0),
        reason: 'what room is left beside the status is the stage\'s',
      );
    });

    testWidgets('a status alone when there is no stage', (tester) async {
      await tester.pumpWidget(
        _host(const TrackerPill(words: 'OPEN', colour: Colors.green)),
      );
      expect(
        find.descendant(
          of: find.byType(TrackerPill),
          matching: find.byType(Text),
        ),
        findsOneWidget,
      );
    });
  });

  /// The pill's fill and the colour of its words, as it is drawn.
  ({Color? fill, Color? words, Color? border}) drawn(WidgetTester tester) {
    final box = tester.widget<Container>(
      find.descendant(
        of: find.byType(TrackerPill),
        matching: find.byType(Container),
      ),
    );
    final decoration = box.decoration! as BoxDecoration;
    final text = tester.widget<Text>(
      find.descendant(
        of: find.byType(TrackerPill),
        matching: find.byType(Text),
      ),
    );
    return (
      fill: decoration.color,
      words: text.style?.color,
      border: (decoration.border! as Border).top.color,
    );
  }

  /// [pill] in [theme], in English, on [plate].
  Future<void> pumpOn(
    WidgetTester tester,
    ThemeData theme,
    Color plate,
    Widget Function(BuildContext context) pill,
  ) => tester.pumpWidget(
    MaterialApp(
      theme: theme,
      localizationsDelegates: localizationDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: ColoredBox(
        color: plate,
        child: Align(
          alignment: Alignment.topLeft,
          child: Builder(builder: pill),
        ),
      ),
    ),
  );

  // The state pills on a task's plate and an epic's band in the
  // Conversation's header sank into it: «плашки "В работе" и "Ждёт тебя"
  // плохо видно» (the owner, 2026-12-09 22:03); of the four ways of the
  // sixth mock the owner took A, all solid in the state's colour, «#237 А,
  // проект принимаю» (22:25).
  for (final theme in [saqlumeDarkTheme, saqlumeTheme]) {
    final brightness = theme.brightness;
    testWidgets('on a plate a pill is solid in its colour and its words '
        'read on it, in every colour of the palette, in the '
        '${brightness.name} theme', (tester) async {
      final calling = markCalling(brightness);
      final moving = markMoving(brightness);
      for (final hue in SectionHue.values) {
        final colour = SectionPaint(
          hue: hue,
          step: 0,
          byOwner: true,
        ).colour(brightness);
        final plates = {
          'task of an epic': tintedGround(theme, colour, depth: 2),
          'task of no epic': tintedGround(theme, colour),
          "epic's band": headingBand(theme, colour),
        };
        for (final MapEntry(key: where, value: plate) in plates.entries) {
          final pills = <String, (Color, Widget Function(BuildContext))>{
            'waits for you': (
              calling,
              (context) => TrackerPill.status(
                Theme.of(context),
                AppLocalizations.of(context)!,
                TrackerStatus.review,
                onPlate: true,
              ),
            ),
            'in progress': (
              moving,
              (context) => TrackerPill.status(
                Theme.of(context),
                AppLocalizations.of(context)!,
                TrackerStatus.working,
                onPlate: true,
              ),
            ),
            'epic waits for you': (
              calling,
              (context) => TrackerPill.epic(
                Theme.of(context),
                AppLocalizations.of(context)!,
                _epic(session: 'claude 1', atGate: 'design'),
                onPlate: true,
              ),
            ),
          };
          for (final MapEntry(key: state, value: (fill, pill))
              in pills.entries) {
            await pumpOn(tester, theme, plate, pill);
            final reason = '$state on the $where, ${hue.name}';
            final seen = drawn(tester);
            expect(seen.fill, fill, reason: reason);
            expect(seen.fill!.a, 1.0, reason: reason);
            expect(
              contrast(seen.words!, seen.fill!),
              greaterThanOrEqualTo(4.4),
              reason: reason,
            );
          }
        }
      }
      // The two words, as the sixth mock counted them.
      final words = brightness == Brightness.dark
          ? (working: 4.41, calling: 7.16)
          : (working: 4.53, calling: 5.62);
      expect(
        contrast(trackerPillInk(theme, moving), moving),
        closeTo(words.working, 0.01),
      );
      expect(
        contrast(trackerPillInk(theme, calling), calling),
        closeTo(words.calling, 0.01),
      );
    });

    // The panel, its cards and an epic's heading are not plates: the pill
    // stays as the owner approved it there (2026-11-30).
    testWidgets('off a plate a pill is the tint it was, in the '
        '${brightness.name} theme', (tester) async {
      final ground = theme.colorScheme.surface;
      final pills = <String, (Color, Widget Function(BuildContext))>{
        'waits for you': (
          markCalling(brightness),
          (context) => TrackerPill.status(
            Theme.of(context),
            AppLocalizations.of(context)!,
            TrackerStatus.review,
          ),
        ),
        'in progress': (
          markMoving(brightness),
          (context) => TrackerPill.status(
            Theme.of(context),
            AppLocalizations.of(context)!,
            TrackerStatus.working,
          ),
        ),
        'epic waits for you': (
          markCalling(brightness),
          (context) => TrackerPill.epic(
            Theme.of(context),
            AppLocalizations.of(context)!,
            _epic(session: 'claude 1', atGate: 'design'),
          ),
        ),
      };
      for (final MapEntry(key: state, value: (colour, pill)) in pills.entries) {
        await pumpOn(tester, theme, ground, pill);
        final seen = drawn(tester);
        expect(seen.fill, colour.withValues(alpha: 0.18), reason: state);
        expect(seen.words, colour, reason: state);
        expect(seen.border, const Color(0x00000000), reason: state);
      }
    });
  }

  test("an epic's state: closed, led, or open", () {
    expect(
      trackerEpicState(_epic(closed: '2026-11-30T10:00:00Z', session: 'x 1')),
      TrackerEpicState.closed,
    );
    expect(
      trackerEpicState(_epic(session: 'claude 1')),
      TrackerEpicState.working,
    );
    expect(trackerEpicState(_epic()), TrackerEpicState.open);
  });
}
