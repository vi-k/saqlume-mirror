import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/app/localized_app.dart';
import 'package:saqlume/core/model/agent_session.dart';
import 'package:saqlume/core/model/rate_limits.dart';
import 'package:saqlume/core/model/window_values.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/panel/blocks/vendor_mark.dart';
import 'package:saqlume/panel/card_beside.dart' show cardWidth;
import 'package:saqlume/panel/hover_card.dart'
    show HoverCardSurface, cardLabelColour, cardQuietColour;
import 'package:saqlume/shared/charts/metric_chart.dart';
import 'package:saqlume/shared/shorter_beside.dart';
import 'package:saqlume/shared/sign_beside.dart';
import 'package:saqlume/window/status_bar.dart' show statusBarQuiet;
import 'package:saqlume/window/status_bar_limits.dart';

import '../support/selected_words.dart';

/// Six in the evening of the day the limits came to the bar, on the case's
/// clock: `TZ=UTC`, so the times below read as they are written.
final now = DateTime.utc(2026, 12, 3, 18);

RateLimitWindow window(double percent, DateTime? resetsAt) =>
    RateLimitWindow(usedPercentage: percent, resetsAt: resetsAt);

LoginRateLimits login(
  String? slot, {
  RateLimitWindow? fiveHour,
  RateLimitWindow? sevenDay,
  DateTime? receivedAt,
  DateTime? checkedAt,
  PolledLimits? polled,
}) => LoginRateLimits(
  accountSlot: slot,
  windows: {
    RateLimitWindowKind.fiveHour: ?fiveHour,
    RateLimitWindowKind.sevenDay: ?sevenDay,
  },
  receivedAt: receivedAt ?? DateTime.utc(2026, 12, 3, 17, 40),
  checkedAt: checkedAt,
  polled: polled,
);

/// A poll's words of Fable's own limit, used [percent].
PolledLimits fable(double percent, {DateTime? at, DateTime? resetsAt}) =>
    PolledLimits(
      at: at ?? DateTime.utc(2026, 12, 3, 17, 50),
      models: [
        ModelLimit(
          name: 'Fable',
          limit: window(percent, resetsAt ?? DateTime.utc(2026, 12, 5, 15)),
        ),
      ],
    );

/// A five hours' window that resets at seven tonight, used [percent].
RateLimitWindow tonight(double percent) =>
    window(percent, DateTime.utc(2026, 12, 3, 19));

/// A week's window that resets the day after tomorrow, used [percent].
RateLimitWindow inTwoDays(double percent) =>
    window(percent, DateTime.utc(2026, 12, 5, 15));

/// A window whose reset passed an hour ago.
RateLimitWindow passed(double percent) =>
    window(percent, DateTime.utc(2026, 12, 3, 17));

void main() {
  setUpAll(initializeDateFormatting);

  group('limitsInSight', () {
    final c1 = login(
      'c1',
      fiveHour: tonight(32),
      receivedAt: DateTime.utc(2026, 12, 3, 17),
    );
    final c2 = login(
      'c2',
      sevenDay: inTwoDays(57),
      receivedAt: DateTime.utc(2026, 12, 3, 17, 30),
    );

    /// «лимиты cluade показывать всегда для всех аккаунтов» (the owner,
    /// 2026-12-08, task 232): no session asked of the centre.
    test('takes every login in the helper\'s order', () {
      final shared = login(null, sevenDay: inTwoDays(10));
      expect(limitsInSight([shared, c1, c2], now), [
        same(shared),
        same(c1),
        same(c2),
      ]);
      expect(limitsInSight([], now), isEmpty);
    });

    /// «если данные не обновлялись больше суток, не показывать» (the
    /// owner, 2026-12-08).
    test('leaves out a login whose numbers changed more than a day '
        'ago', () {
      final day = login(
        'c2',
        sevenDay: inTwoDays(57),
        receivedAt: now.subtract(const Duration(days: 1)),
      );
      final older = login(
        'c3',
        sevenDay: inTwoDays(57),
        receivedAt: now.subtract(const Duration(days: 1, seconds: 1)),
      );
      expect(limitsInSight([c1, day, older], now), [same(c1), same(day)]);
    });

    test('never takes a login whose every window has reset', () {
      final over = login(
        'c2',
        fiveHour: passed(80),
        sevenDay: window(57, now.subtract(resetGrace)),
        receivedAt: DateTime.utc(2026, 12, 3, 17, 50),
      );
      expect(limitsInSight([c1, over], now), [same(c1)]);
    });

    test('keeps a window for a minute past its reset, and one not '
        'begun', () {
      final justOver = login(
        'c2',
        sevenDay: window(57, now.subtract(const Duration(seconds: 59))),
      );
      final idle = login('c3', fiveHour: window(0, null));
      expect(limitsInSight([justOver, idle], now), [
        same(justOver),
        same(idle),
      ]);
    });

    test('goes by when the numbers were checked, not changed', () {
      final checked = login(
        'c1',
        sevenDay: inTwoDays(57),
        receivedAt: now.subtract(const Duration(days: 2)),
        checkedAt: now.subtract(const Duration(minutes: 3)),
      );
      expect(limitsInSight([checked], now), [same(checked)]);
      expect(limitsFaded(checked, now), isFalse);
    });
  });

  /// «если данным больше часа, то показывать тусклым цветом» (the owner,
  /// 2026-12-08).
  test('limits.dim_after and limits.gone_after set both', () {
    final checked = login(
      'c1',
      sevenDay: inTwoDays(57),
      checkedAt: now.subtract(const Duration(hours: 3)),
    );
    final values = WindowValues.fromJson({
      'limits.dim_after': 240,
      'limits.gone_after': 120,
    })!;
    expect(limitsFaded(checked, now), isTrue);
    expect(limitsFaded(checked, now, values), isFalse);
    expect(limitsInSight([checked], now), hasLength(1));
    expect(limitsInSight([checked], now, values), isEmpty);
  });

  group('limitsFaded', () {
    test('fades numbers that changed more than an hour ago', () {
      LoginRateLimits changed(Duration ago) =>
          login('c1', sevenDay: inTwoDays(57), receivedAt: now.subtract(ago));
      expect(limitsFaded(changed(Duration.zero), now), isFalse);
      expect(limitsFaded(changed(const Duration(hours: 1)), now), isFalse);
      expect(
        limitsFaded(changed(const Duration(hours: 1, seconds: 1)), now),
        isTrue,
      );
      expect(
        limitsFaded(changed(const Duration(minutes: -5)), now),
        isFalse,
        reason: 'a moment ahead of the window\'s clock is fresh',
      );
    });
  });

  group('limitsNextChange', () {
    test('is the first of a login\'s fade, its leaving and its windows\' '
        'resets', () {
      const tick = Duration(microseconds: 1);
      // Changed at 17:40: it fades just past 18:40 and leaves just past
      // 17:40 tomorrow; its five hours reset at 19:00.
      final c1 = login('c1', fiveHour: tonight(32), sevenDay: inTwoDays(57));
      expect(
        limitsNextChange([c1], now),
        DateTime.utc(2026, 12, 3, 18, 40).add(tick),
      );
      final faded = DateTime.utc(2026, 12, 3, 18, 40).add(tick);
      final over = DateTime.utc(2026, 12, 3, 19).add(resetGrace);
      expect(limitsNextChange([c1], faded), over);
      expect(
        limitsNextChange([c1], over),
        DateTime.utc(2026, 12, 4, 17, 40).add(tick),
        reason: 'the five hours reset, the week runs on to Saturday',
      );
      // The earliest of several logins.
      final c2 = login(
        'c2',
        sevenDay: inTwoDays(10),
        receivedAt: DateTime.utc(2026, 12, 3, 17, 10),
      );
      expect(
        limitsNextChange([c1, c2], now),
        DateTime.utc(2026, 12, 3, 18, 10).add(tick),
      );
      expect(limitsNextChange([], now), isNull);
    });

    test('is a model\'s reset, its forecast\'s before the minute it stands '
        'past it, or the poll\'s hour when they come first', () {
      const tick = Duration(microseconds: 1);
      final c1 = login(
        'c1',
        sevenDay: inTwoDays(57),
        checkedAt: now,
        polled: fable(82, resetsAt: DateTime.utc(2026, 12, 3, 18, 20)),
      );
      final over = DateTime.utc(2026, 12, 3, 18, 20);
      final reset = over.add(resetGrace);
      expect(limitsNextChange([c1], now), over);
      expect(limitsNextChange([c1], over), reset);
      expect(
        limitsNextChange([c1], reset),
        DateTime.utc(2026, 12, 3, 18, 50).add(tick),
      );
    });

    test('is the end of a forecast that comes first', () {
      // 88% at 17:40: the rest in half an hour, said as 18:10.
      final c1 = login('c1', fiveHour: tonight(88));
      expect(limitsNextChange([c1], now), DateTime.utc(2026, 12, 3, 18, 10));
    });

    test('takes the next moment strictly after now', () {
      final c1 = login(
        'c1',
        sevenDay: inTwoDays(57),
        receivedAt: now.subtract(const Duration(hours: 1, microseconds: 1)),
      );
      expect(
        limitsNextChange([c1], now),
        now.add(const Duration(hours: 23)),
        reason:
            'it fades at now itself, which is not after it: its leaving '
            'next',
      );
    });
  });

  group('limitColour', () {
    test('is the bar\'s quiet grey under 75, orange from 75, red from 90', () {
      final theme = saqlumeDarkTheme;
      expect(limitColour(theme, 0), statusBarQuiet(theme));
      expect(limitColour(theme, 74), statusBarQuiet(theme));
      expect(limitColour(theme, 75), MetricChart.warmColour);
      expect(limitColour(theme, 89), MetricChart.warmColour);
      expect(limitColour(theme, 90), MetricChart.hotColour);
      expect(limitColour(theme, 100), MetricChart.hotColour);
    });
  });

  group('StatusBarLimits', () {
    Future<void> draw(
      WidgetTester tester,
      LoginRateLimits login, {
      Locale locale = const Locale('ru'),
      ThemeData? theme,
      Alignment where = Alignment.center,
      bool present = true,
      bool pace = true,
      DateTime? at,
      double? width,
    }) => tester.pumpWidget(
      MaterialApp(
        theme: theme ?? saqlumeDarkTheme,
        locale: locale,
        localizationsDelegates: localizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Align(
            alignment: where,
            child: present
                ? SizedBox(
                    width: width,
                    child: StatusBarLimits(
                      login: login,
                      now: at ?? now,
                      pace: pace,
                    ),
                  )
                : const SizedBox(),
          ),
        ),
      ),
    );

    final item = find.byKey(const ValueKey('status-bar-limits'));

    /// The item's words, the whole ones first where it has shorter ones too.
    final words = find.descendant(of: item, matching: find.byType(Text));

    String said(WidgetTester tester) =>
        tester.widget<Text>(words.first).textSpan!.toPlainText();

    /// The colour of the run of the item's words that holds [piece].
    Color? colourOf(WidgetTester tester, String piece) {
      final text = tester.widget<Text>(words.first);
      Color? found;
      text.textSpan!.visitChildren((span) {
        if (span is TextSpan && (span.text?.contains(piece) ?? false)) {
          found = span.style?.color;
          return false;
        }
        return true;
      });
      return found;
    }

    /// What the item says to VoiceOver of its card: the card's lines in
    /// reading order, a window's number and then its reset.
    String spoken(WidgetTester tester) => tester
        .widget<Semantics>(
          find.ancestor(
            of: item,
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is Semantics && widget.properties.tooltip != null,
            ),
          ),
        )
        .properties
        .tooltip!;

    final card = find.byKey(const ValueKey('status-bar-limits-card'));

    /// Rests a mouse on the item until its card opens.
    Future<TestGesture> rest(WidgetTester tester) async {
      final pointer = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await pointer.addPointer(location: Offset.zero);
      addTearDown(pointer.removePointer);
      await pointer.moveTo(tester.getCenter(item));
      await tester.pump(const Duration(milliseconds: 300));
      return pointer;
    }

    testWidgets('says one login\'s windows, its numbers rounded, after '
        'Claude\'s spark', (tester) async {
      final c1 = login(
        'c1',
        fiveHour: tonight(32.4),
        sevenDay: inTwoDays(56.6),
      );
      await draw(tester, c1);
      expect(said(tester), 'c1 5ч 32% · 7д 57%');
      await draw(tester, c1, locale: const Locale('en'));
      expect(said(tester), 'c1 5h 32% · 7d 57%');

      final spark = find.descendant(
        of: find.descendant(of: item, matching: find.byType(SignBeside)),
        matching: find.byType(VendorMark),
      );
      expect(spark, findsOneWidget);
      expect(tester.widget<VendorMark>(spark).vendor, AgentVendor.claude);
      expect(tester.widget<VendorMark>(spark).color, claudeColour);
      expect(
        tester.getRect(spark).right,
        lessThan(
          tester
              .getRect(find.descendant(of: item, matching: find.byType(Text)))
              .left,
        ),
      );
    });

    /// «название аккаунта сразу после значка claude» (the owner,
    /// 2026-12-08, task 232).
    testWidgets('names the login right after the spark, in the bar\'s quiet '
        'grey', (tester) async {
      final c1 = login('c1', fiveHour: tonight(32), sevenDay: inTwoDays(57));
      await draw(tester, c1);
      expect(said(tester), 'c1 5ч 32% · 7д 57%');
      expect(spoken(tester), startsWith('аккаунт c1\n'));
      expect(
        colourOf(tester, 'c1'),
        isNull,
        reason: 'the run takes the whole text\'s quiet style',
      );
      expect(
        tester
            .widget<Text>(
              find.descendant(of: item, matching: find.byType(Text)),
            )
            .style
            ?.color,
        statusBarQuiet(Theme.of(tester.element(item))),
      );
      final shared = login(null, sevenDay: inTwoDays(10));
      await draw(tester, shared);
      expect(said(tester), 'общий 7д 10%');
      expect(spoken(tester), startsWith('аккаунт общий\n'));
      await draw(tester, shared, locale: const Locale('en'));
      expect(said(tester), 'shared 7d 10%');
    });

    /// «если данным больше часа, то показывать тусклым цветом (и текст,
    /// и значок)» (the owner, 2026-12-08).
    testWidgets('fades the spark and the words alike once its numbers are '
        'older than an hour, its card in full', (tester) async {
      Finder fade() => find.ancestor(
        of: find.byType(VendorMark),
        matching: find.byType(Opacity),
      );
      final fresh = login(
        'c1',
        sevenDay: inTwoDays(57),
        receivedAt: now.subtract(const Duration(hours: 1)),
      );
      await draw(tester, fresh);
      expect(fade(), findsNothing);

      final stale = login(
        'c1',
        sevenDay: inTwoDays(57),
        receivedAt: now.subtract(const Duration(hours: 1, minutes: 1)),
      );
      await draw(tester, stale);
      expect(fade(), findsOneWidget);
      // The fade of the panel's blocks the helper no longer refreshes, said
      // here apart from the constant the item takes.
      expect(tester.widget<Opacity>(fade()).opacity, 0.45);
      expect(
        find.descendant(
          of: fade(),
          matching: find.descendant(of: item, matching: find.byType(Text)),
        ),
        findsOneWidget,
        reason: 'the words under the same fade as the spark',
      );

      final pointer = await rest(tester);
      expect(card, findsOneWidget);
      expect(
        find.ancestor(of: card, matching: find.byType(Opacity)),
        findsNothing,
      );
      await pointer.moveTo(Offset.zero);
      await tester.pump(const Duration(milliseconds: 300));
    });

    testWidgets('says only the windows that have not reset', (tester) async {
      final week = login('c1', sevenDay: inTwoDays(39));
      await draw(tester, week);
      expect(said(tester), 'c1 7д 39%');

      final over = login('c1', fiveHour: passed(80), sevenDay: inTwoDays(39));
      await draw(tester, over);
      expect(said(tester), 'c1 7д 39%');
      expect(spoken(tester), isNot(contains('80%')));
    });

    testWidgets('colours each number by its own percent, the dot '
        'quiet', (tester) async {
      final c1 = login('c1', fiveHour: tonight(80), sevenDay: inTwoDays(92));
      await draw(tester, c1);
      expect(said(tester), 'c1 5ч 80%, до ~18:35 · 7д 92%');
      final theme = Theme.of(tester.element(item));
      expect(colourOf(tester, '80%'), MetricChart.warmColour);
      expect(colourOf(tester, '92%'), MetricChart.hotColour);
      expect(colourOf(tester, '·'), statusBarQuiet(theme));

      final c2 = login('c2', sevenDay: inTwoDays(10));
      await draw(tester, c2);
      expect(colourOf(tester, '10%'), statusBarQuiet(theme));
    });

    testWidgets('colours a number by the percent it shows', (tester) async {
      final edge = login(
        'c1',
        fiveHour: tonight(74.4),
        sevenDay: inTwoDays(74.5),
      );
      await draw(tester, edge);
      expect(said(tester), 'c1 5ч 74% · 7д 75%');
      final theme = Theme.of(tester.element(item));
      expect(colourOf(tester, '74%'), statusBarQuiet(theme));
      expect(colourOf(tester, '75%'), MetricChart.warmColour);

      final high = login(
        'c1',
        fiveHour: tonight(89.4),
        sevenDay: inTwoDays(89.5),
      );
      await draw(tester, high);
      expect(said(tester), 'c1 5ч 89%, до ~18:05 · 7д 90%');
      expect(colourOf(tester, '89%'), MetricChart.warmColour);
      expect(colourOf(tester, '90%'), MetricChart.hotColour);
    });

    /// The card's line that says [words].
    Finder line(String words) =>
        find.descendant(of: card, matching: find.text(words));

    testWidgets('says to VoiceOver the login\'s windows with their resets '
        'and when its numbers changed', (tester) async {
      final c1 = login('c1', fiveHour: tonight(32), sevenDay: inTwoDays(57));
      await draw(tester, c1);
      expect(
        spoken(tester),
        'аккаунт c1\n'
        '5ч: 32%\n'
        'сброс сегодня в 19:00\n'
        'к сбросу будет занято примерно 44%\n'
        '7д: 57%\n'
        'сброс 5 дек. в 15:00\n'
        'к сбросу будет занято примерно 78%\n'
        'обновились в 17:40',
      );

      final shared = login(
        null,
        sevenDay: window(39, DateTime.utc(2026, 12, 4, 15)),
        receivedAt: DateTime.utc(2026, 12, 2, 20, 15),
      );
      await draw(tester, shared);
      expect(
        spoken(tester),
        'аккаунт общий\n'
        '7д: 39%\n'
        'сброс завтра в 15:00\n'
        'обновились вчера 20:15',
      );
      await draw(tester, c1, locale: const Locale('en'));
      expect(
        spoken(tester),
        'account c1\n'
        '5h: 32%\n'
        'resets today at 19:00\n'
        'about 44% used by reset\n'
        '7d: 57%\n'
        'resets Dec 5 at 15:00\n'
        'about 78% used by reset\n'
        'updated at 17:40',
      );
    });

    /// «давай сделаем не тултипом, а в виде небольшой карточки серого
    /// цвета» (the owner, 2026-12-04).
    testWidgets('opens a small grey card of the panel over itself, not a '
        'tooltip, after the panel\'s wait', (tester) async {
      // One window: its lines fit a card of the panel even in the test's
      // type, whose every letter is as wide as the type is high.
      final c1 = login('c1', sevenDay: inTwoDays(57));
      await draw(tester, c1);
      expect(find.byType(Tooltip), findsNothing);
      final pointer = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await pointer.addPointer(location: Offset.zero);
      addTearDown(pointer.removePointer);

      // Crossing the item on the way elsewhere opens nothing.
      await pointer.moveTo(tester.getCenter(item));
      await tester.pump(const Duration(milliseconds: 100));
      expect(card, findsNothing);
      await pointer.moveTo(Offset.zero);
      await tester.pump(const Duration(milliseconds: 400));
      expect(card, findsNothing);

      // Resting on it does: the panel's card, on the panel's grey, over the
      // item with its middle over the item's, and no wider than it needs.
      await pointer.moveTo(tester.getCenter(item));
      await tester.pump(const Duration(milliseconds: 300));
      expect(card, findsOneWidget);
      final surface = find.descendant(
        of: card,
        matching: find.byType(HoverCardSurface),
      );
      expect(surface, findsOneWidget);
      expect(
        tester
            .widget<Material>(
              find.descendant(of: surface, matching: find.byType(Material)),
            )
            .color,
        saqlumeDarkTheme.colorScheme.surfaceContainerHighest,
      );
      final at = tester.getRect(card);
      expect(at.bottom, moreOrLessEquals(tester.getRect(item).top));
      expect(at.center.dx, moreOrLessEquals(tester.getCenter(item).dx));
      expect(at.width, lessThan(400), reason: 'as wide as its words');

      // The pointer goes up onto the card, and it stays.
      await pointer.moveTo(at.center);
      await tester.pump(const Duration(milliseconds: 300));
      expect(card, findsOneWidget);

      // Off both, it closes.
      await pointer.moveTo(Offset.zero);
      await tester.pump(const Duration(milliseconds: 300));
      expect(card, findsNothing);
    });

    // Task 363: the card's words ran on into one line.
    testWidgets('its card is copied as it stands, row by row', (tester) async {
      final c1 = login('c1', fiveHour: tonight(32), sevenDay: inTwoDays(57));
      await draw(tester, c1, locale: const Locale('en'));
      final pointer = await rest(tester);
      expect(
        await copiedWhole(tester, find.byType(HoverCardSurface)),
        'account c1\n'
        '5h: 32% 7d: 57%\n'
        'resets today at 19:00 resets Dec 5 at 15:00\n'
        '~44% used by reset ~78% used by reset\n'
        'updated at 17:40',
      );
      await pointer.moveTo(Offset.zero);
      await tester.pump(const Duration(milliseconds: 300));
    });

    // Task 648: «к сбросу будет занято ~84%» broke over two lines in a card
    // of the panel's width.
    testWidgets('its card grows wider than a card of the panel for two '
        'windows', (tester) async {
      final c1 = login('c1', fiveHour: tonight(32), sevenDay: inTwoDays(57));
      await draw(tester, c1);
      final pointer = await rest(tester);
      expect(tester.getSize(card).width, greaterThan(cardWidth));
      await pointer.moveTo(Offset.zero);
      await tester.pump(const Duration(milliseconds: 300));
    });

    testWidgets('its card goes under the item where there is no room above '
        'it, and keeps inside the window', (tester) async {
      final c1 = login('c1', sevenDay: inTwoDays(57));
      await draw(tester, c1, where: Alignment.topRight);
      final pointer = await rest(tester);
      final at = tester.getRect(card);
      expect(at.top, moreOrLessEquals(tester.getRect(item).bottom));
      expect(at.right, moreOrLessEquals(800 - 8), reason: 'the cards\' margin');
      await pointer.moveTo(Offset.zero);
      await tester.pump(const Duration(milliseconds: 300));
    });

    testWidgets('its card takes the light panel\'s grey and yellow in the '
        'light theme', (tester) async {
      final c1 = login('c1', sevenDay: inTwoDays(57));
      await draw(tester, c1, theme: saqlumeTheme);
      final pointer = await rest(tester);
      final surface = find.descendant(
        of: card,
        matching: find.byType(HoverCardSurface),
      );
      expect(
        tester
            .widget<Material>(
              find.descendant(of: surface, matching: find.byType(Material)),
            )
            .color,
        saqlumeTheme.colorScheme.surfaceContainerHighest,
      );
      Color? login1;
      tester.widget<Text>(line('аккаунт c1')).textSpan?.visitChildren((span) {
        if (span is TextSpan && span.text == 'c1') {
          login1 = span.style?.color;
          return false;
        }
        return true;
      });
      expect(login1, cardLabelColour(saqlumeTheme));
      await pointer.moveTo(Offset.zero);
      await tester.pump(const Duration(milliseconds: 300));
    });

    testWidgets('its card goes with the item when the limits leave the bar '
        'under it', (tester) async {
      final c1 = login('c1', sevenDay: inTwoDays(57));
      await draw(tester, c1);
      await rest(tester);
      expect(card, findsOneWidget);
      await draw(tester, c1, present: false);
      expect(card, findsNothing);
      // No timer of the card outlives it.
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.takeException(), isNull);
    });

    /// «тултип сделай в колонку: c1 / 7д: 0% / сброс ... / обновились ...
    /// 5-часовой и недельный в одной строке», «c1 замени на "аккаунт c1" как
    /// в карточке агентов» (the owner, 2026-12-04).
    testWidgets('its card stands in a column: the account over its windows '
        'side by side, each reset under its number and the forecast under '
        'it', (tester) async {
      final c1 = login('c1', fiveHour: tonight(32), sevenDay: inTwoDays(57));
      await draw(tester, c1);
      final pointer = await rest(tester);

      Rect at(String words) => tester.getRect(line(words));
      final name = at('аккаунт c1');
      final five = at('5ч: 32%');
      final week = at('7д: 57%');
      final fiveResets = at('сброс сегодня в 19:00');
      final weekResets = at('сброс 5 дек. в 15:00');
      final fivePace = at('к сбросу будет занято ~44%');
      final weekPace = at('к сбросу будет занято ~78%');
      final changed = at('обновились в 17:40');
      expect(five.top, moreOrLessEquals(name.bottom));
      expect(five.left, moreOrLessEquals(name.left));
      expect(week.top, moreOrLessEquals(five.top), reason: 'one line');
      expect(week.left, greaterThan(fiveResets.right));
      expect(fiveResets.left, moreOrLessEquals(five.left));
      expect(fiveResets.top, moreOrLessEquals(five.bottom));
      expect(weekResets.left, moreOrLessEquals(week.left));
      expect(weekResets.top, moreOrLessEquals(week.bottom));
      expect(changed.left, moreOrLessEquals(name.left));
      expect(
        fivePace.topLeft,
        within(distance: 0.01, from: fiveResets.bottomLeft),
      );
      expect(
        weekPace.topLeft,
        within(distance: 0.01, from: weekResets.bottomLeft),
      );
      expect(changed.top, moreOrLessEquals(fivePace.bottom));

      // The account as the card of an agent names it: the word plain, the
      // login in the cards' yellow.
      final theme = saqlumeDarkTheme;
      Color? colourOf(String words, String piece) {
        Color? found;
        tester.widget<Text>(line(words)).textSpan?.visitChildren((span) {
          if (span is TextSpan && span.text == piece) {
            found = span.style?.color;
            return false;
          }
          return true;
        });
        return found;
      }

      expect(colourOf('аккаунт c1', 'c1'), cardLabelColour(theme));
      expect(
        tester.widget<Text>(line('5ч: 32%')).style?.color,
        theme.textTheme.bodySmall?.color,
        reason: 'under 75 the card\'s own words',
      );
      expect(
        tester.widget<Text>(line('сброс сегодня в 19:00')).style?.color,
        cardQuietColour(theme),
      );
      for (final quiet in [
        'к сбросу будет занято ~44%',
        'обновились в 17:40',
      ]) {
        expect(
          tester.widget<Text>(line(quiet)).style?.color,
          cardQuietColour(theme),
        );
      }

      // VoiceOver reads the very lines the card shows, «~» as a word; only
      // their order differs, a number before its reset.
      final shownLines = [
        for (final text in tester.widgetList<Text>(
          find.descendant(of: card, matching: find.byType(Text)),
        ))
          (text.data ?? text.textSpan!.toPlainText()).replaceFirst(
            '~',
            'примерно ',
          ),
      ]..sort();
      expect(shownLines, spoken(tester).split('\n')..sort());
      await pointer.moveTo(Offset.zero);
      await tester.pump(const Duration(milliseconds: 300));
    });

    /// Task 79: codex's limits, one account the helper knows, with OpenAI's
    /// knot in the bar's quiet colour and no account word; the card and
    /// VoiceOver name codex where Claude's name the login.
    testWidgets('says codex\'s windows after OpenAI\'s knot, with no account, '
        'and its card names codex', (tester) async {
      final codex = login(null, sevenDay: inTwoDays(34));
      await tester.pumpWidget(
        MaterialApp(
          theme: saqlumeDarkTheme,
          locale: const Locale('ru'),
          localizationsDelegates: localizationDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Center(
              child: StatusBarLimits(
                login: codex,
                now: now,
                vendor: AgentVendor.codex,
              ),
            ),
          ),
        ),
      );
      final codexItem = find.byKey(const ValueKey('status-bar-codex-limits'));
      expect(item, findsNothing);
      expect(
        tester
            .widget<Text>(
              find.descendant(of: codexItem, matching: find.byType(Text)),
            )
            .textSpan!
            .toPlainText(),
        '7д 34%',
      );
      final knot = tester.widget<VendorMark>(
        find.descendant(of: codexItem, matching: find.byType(VendorMark)),
      );
      expect(knot.vendor, AgentVendor.codex);
      expect(knot.color, statusBarQuiet(saqlumeDarkTheme));
      final spoken = tester
          .widget<Semantics>(
            find.ancestor(
              of: codexItem,
              matching: find.byWidgetPredicate(
                (widget) =>
                    widget is Semantics && widget.properties.tooltip != null,
              ),
            ),
          )
          .properties
          .tooltip!;
      expect(spoken.split('\n').first, 'Codex');

      final pointer = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await pointer.addPointer(location: Offset.zero);
      addTearDown(pointer.removePointer);
      await pointer.moveTo(tester.getCenter(codexItem));
      await tester.pump(const Duration(milliseconds: 300));
      expect(line('Codex'), findsOneWidget);
      expect(line('7д: 34%'), findsOneWidget);
      expect(find.textContaining('аккаунт'), findsNothing);
      await pointer.moveTo(Offset.zero);
      await tester.pump(const Duration(milliseconds: 300));
    });

    /// «И в полосе, когда он от 75%» (the owner, 2026-12-22, task 385).
    testWidgets('says a model\'s own limit from 75%, in its colour', (
      tester,
    ) async {
      await draw(
        tester,
        login('c1', sevenDay: inTwoDays(61), polled: fable(74.4)),
      );
      expect(said(tester), 'c1 7д 61%');
      expect(spoken(tester), contains('Fable: 74%\nсброс 5 дек. в 15:00'));

      await draw(
        tester,
        login('c1', sevenDay: inTwoDays(61), polled: fable(82)),
      );
      expect(said(tester), 'c1 7д 61% · Fable 82%, до ~пт');
      expect(colourOf(tester, 'Fable'), MetricChart.warmColour);
    });

    /// «Б. В карточке и в строке, но с возможностью выключить в строке
    /// для тех, у кого места мало» (the owner, 2027-01-02, task 648).
    testWidgets('says when a limit runs out from 75%, in the quiet colour, '
        'and only the soonest', (tester) async {
      // 74% and 75% of the five hours, both out before the reset.
      await draw(tester, login('c1', fiveHour: tonight(74)));
      expect(said(tester), 'c1 5ч 74%');
      expect(spoken(tester), contains('кончится примерно 18:55'));
      await draw(tester, login('c1', fiveHour: tonight(76)));
      expect(said(tester), 'c1 5ч 76%, до ~18:50');
      expect(
        colourOf(tester, '18:50'),
        statusBarQuiet(Theme.of(tester.element(item))),
      );

      // Fable's goes tomorrow, the week's the day after would be its reset's.
      await draw(
        tester,
        login('c1', sevenDay: inTwoDays(80), polled: fable(90)),
      );
      expect(said(tester), 'c1 7д 80% · Fable 90%, до ~пт');
      await draw(
        tester,
        login('c1', sevenDay: inTwoDays(95), polled: fable(90)),
      );
      expect(said(tester), 'c1 7д 95%, до ~пт · Fable 90%');

      // It lasts: the card alone says how much.
      await draw(
        tester,
        login('c1', sevenDay: window(76, DateTime.utc(2026, 12, 3, 23))),
      );
      expect(said(tester), 'c1 7д 76%');
      expect(spoken(tester), contains('к сбросу будет занято примерно 78%'));
    });

    testWidgets('switched off it says no forecast, and its card does', (
      tester,
    ) async {
      await draw(tester, login('c1', fiveHour: tonight(80)), pace: false);
      expect(said(tester), 'c1 5ч 80%');
      expect(spoken(tester), contains('кончится примерно 18:35'));
    });

    testWidgets('says no forecast on numbers that stand faded', (tester) async {
      await draw(
        tester,
        login('c1', sevenDay: inTwoDays(92)),
        at: DateTime.utc(2026, 12, 3, 18, 41),
      );
      expect(said(tester), 'c1 7д 92%');
      expect(spoken(tester), isNot(contains('кончится')));
    });

    testWidgets('leaves the forecast out whole where it has no room', (
      tester,
    ) async {
      final c1 = login('c1', fiveHour: tonight(80));
      await draw(tester, c1);
      final whole = tester.getSize(item).width;
      await draw(tester, c1, width: whole - 1);
      final row = tester.renderObject<RenderShorterBeside>(
        find.byType(ShorterBeside),
      );
      String shown() => [
        for (final text
            in find
                .descendant(of: item, matching: find.byType(Text))
                .evaluate())
          if (row.paintsChild(text.findRenderObject()! as RenderBox))
            (text.widget as Text).textSpan!.toPlainText(),
      ].join('|');
      expect(shown(), 'c1 5ч 80%');
      expect(tester.takeException(), isNull);
      await draw(tester, c1, width: whole);
      expect(shown(), 'c1 5ч 80%, до ~18:35');
    });

    testWidgets('says nothing of a poll older than an hour', (tester) async {
      await draw(
        tester,
        login(
          'c1',
          sevenDay: inTwoDays(61),
          checkedAt: now,
          polled: PolledLimits(
            at: now.subtract(const Duration(minutes: 61)),
            models: fable(82).models,
            credits: const CreditBalance(amount: 5),
          ),
        ),
      );
      expect(said(tester), 'c1 7д 61%');
      expect(spoken(tester), isNot(contains('Fable')));
      expect(spoken(tester), isNot(contains('кредиты')));
    });

    for (final theme in [saqlumeTheme, saqlumeDarkTheme]) {
      testWidgets(
        'its card says a limit not begun, a model\'s and the credits, '
        'a line each, ${theme.brightness.name}',
        (tester) async {
          final c1 = login(
            'c1',
            fiveHour: window(0, null),
            sevenDay: inTwoDays(61),
            checkedAt: DateTime.utc(2026, 12, 3, 17, 55),
            polled: PolledLimits(
              at: DateTime.utc(2026, 12, 3, 17, 55),
              models: fable(82).models,
              credits: const CreditBalance(amount: 12.4, currency: 'USD'),
              resetCredits: 1,
            ),
          );
          await draw(tester, c1, theme: theme);
          final pointer = await rest(tester);
          Rect at(String words) => tester.getRect(line(words));
          const model = 'Fable: 82%  сброс 5 дек. в 15:00';
          expect(
            at('отсчёт не начат').top,
            moreOrLessEquals(at('5ч: 0%').bottom),
          );
          // The week's forecast, with none under the five hours'.
          final pace = at('к сбросу будет занято ~83%');
          expect(pace.top, moreOrLessEquals(at('отсчёт не начат').bottom));
          expect(at(model).top, moreOrLessEquals(pace.bottom));
          final out = at('кончится ~завтра');
          expect(out.top, moreOrLessEquals(at(model).bottom));
          expect(at(r'кредиты: 12.40 $').top, moreOrLessEquals(out.bottom));
          expect(
            at('кредитов сброса: 1').top,
            moreOrLessEquals(at(r'кредиты: 12.40 $').bottom),
          );
          expect(
            at('обновились в 17:55').top,
            moreOrLessEquals(at('кредитов сброса: 1').bottom),
          );
          final spans = (tester.widget<Text>(line(model)).textSpan! as TextSpan)
              .children!;
          expect(
            spans.first.style?.color,
            MetricChart.warmWords(theme.brightness),
          );
          expect(spans.last.style?.color, cardQuietColour(theme));
          expect(tester.takeException(), isNull);
          expect(
            spoken(tester),
            'аккаунт c1\n5ч: 0%\nотсчёт не начат\n7д: 61%\n'
            'сброс 5 дек. в 15:00\nк сбросу будет занято примерно 83%\n'
            'Fable: 82%\nсброс 5 дек. в 15:00\nкончится примерно завтра\n'
            'кредиты: 12.40 \$\nкредитов сброса: 1\nобновились в 17:55',
          );
          await pointer.moveTo(Offset.zero);
          await tester.pump(const Duration(milliseconds: 300));
        },
      );
    }

    testWidgets('words each kind of credits, and none for none', (
      tester,
    ) async {
      Future<String> of(CreditBalance? credits, {int? resets}) async {
        await draw(
          tester,
          login(
            'c1',
            sevenDay: inTwoDays(61),
            polled: PolledLimits(
              at: now,
              credits: credits,
              resetCredits: resets,
            ),
          ),
        );
        final lines = spoken(tester).split('\n');
        // After the account, the week, its reset and its forecast.
        return lines.sublist(4, lines.length - 1).join('|');
      }

      expect(await of(const CreditBalance(amount: 250)), 'кредиты: 250');
      expect(
        await of(const CreditBalance(amount: 3, currency: 'SEK')),
        'кредиты: 3.00 SEK',
      );
      expect(
        await of(const CreditBalance(unlimited: true)),
        'кредиты: без ограничения',
      );
      expect(await of(null, resets: 0), '');
    });

    testWidgets('its card colours a number as the bar does', (tester) async {
      final hot = login('c1', fiveHour: tonight(80), sevenDay: inTwoDays(92));
      await draw(tester, hot);
      final pointer = await rest(tester);
      Color? colour(String words) =>
          tester.widget<Text>(line(words)).style?.color;
      expect(colour('5ч: 80%'), MetricChart.warmColour);
      expect(colour('7д: 92%'), MetricChart.hotColour);
      await pointer.moveTo(Offset.zero);
      await tester.pump(const Duration(milliseconds: 300));
    });
  });
}
