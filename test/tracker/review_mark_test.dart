import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/core/model/window_values.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/panel/blocks/agent_marks.dart';
import 'package:saqlume/project/review_answer.dart';
import 'package:saqlume/project/review_link.dart';
import 'package:saqlume/project/review_states.dart';
import 'package:saqlume/shared/cut_line.dart';
import 'package:saqlume/shared/window_measure.dart';
import 'package:saqlume/tracker/review_mark.dart';
import 'package:saqlume/tracker/tracker_field_line.dart';
import 'package:saqlume/tracker/tracker_fields.dart';

import '../support/host_doubles.dart';
import '../support/tracker_workflow_fixture.dart';

final _field = TrackerTypeFieldDecl.fromJson(
  trackerFieldJson(
    'mr',
    'text',
    links: {
      '!{n}': 'https://gitlab.com/shop/app/-/merge_requests/{n}',
      'TT-{n}': 'https://j.example/{n}',
    },
  ),
)!;

HostDouble _host({String ci = 'SUCCESS', String state = 'opened'}) =>
    HostDouble(
      (_, _) async => hostSaid(
        jsonEncode({
          'data': {
            'project': {
              'mergeRequest': {
                'title': 'Pay by card',
                'state': state,
                'draft': false,
                'conflicts': true,
                'detailedMergeStatus': 'CONFLICT',
                'approved': false,
                'approvalsRequired': 2,
                'approvalsLeft': 1,
                'approvedBy': {
                  'nodes': [
                    {'id': 1},
                  ],
                },
                'headPipeline': {'status': ci},
                'resolvableDiscussionsCount': 3,
                'resolvedDiscussionsCount': 1,
              },
            },
          },
        }),
      ),
    )..tools.logins['gitlab.com'] = 'glpat-FAKE';

void main() {
  late HostDouble host;
  late ReviewStates states;
  final pages = <Uri>[];

  setUp(() {
    host = _host();
    states = ReviewStates(asks: host.asks);
    pages.clear();
  });

  Future<void> pump(
    WidgetTester tester,
    Widget child, {
    bool shown = true,
    WindowValues values = const WindowValues(),
  }) => tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: localizationDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      builder: (context, child) => WindowValuesScope(
        values: values,
        child: WindowMeasured(values: values, child: child!),
      ),
      home: ReviewsScope(
        states: shown ? states : null,
        child: Scaffold(
          body: Align(alignment: Alignment.topLeft, child: child),
        ),
      ),
    ),
  );

  Widget line(String text, {bool closed = false, Key? key}) => TrackerFieldLine(
    textKey: key,
    onAddress: pages.add,
    closed: closed,
    spans: (linked) => linked(_field, text),
  );

  /// Time passes for the first look and its answer.
  Future<void> answer(WidgetTester tester) async {
    await tester.pump(ReviewStates.glanced);
    await tester.pump();
  }

  Finder sign(AgentSign sign) => find.byWidgetPredicate(
    (widget) => widget is AgentMark && widget.sign == sign,
  );

  Future<TestGesture> hover(WidgetTester tester, Offset at) async {
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(700, 500));
    addTearDown(mouse.removePointer);
    await mouse.moveTo(at);
    await tester.pump();
    return mouse;
  }

  void over() => addTearDown(() => states.dispose());

  testWidgets('a link to a request has the sign of its state, in a place '
      'that was there before the answer', (tester) async {
    over();
    await pump(tester, line('!2545, TT-7'));
    final before = tester.getSize(find.byType(RichText));
    expect(find.byType(ReviewMark), findsOneWidget);
    expect(find.byType(AgentMark), findsNothing);
    await answer(tester);
    expect(sign(AgentSign.cross), findsOneWidget);
    expect(tester.getSize(find.byType(RichText)), before);
    expect(host.asked, hasLength(1));
    expect(
      tester.getSemantics(find.byType(ReviewSignMark)).label,
      contains('CI failed or there is a conflict'),
    );
    await tester.tap(find.byType(ReviewMark));
    await tester.pump(kDoubleTapTimeout);
    expect(pages, [
      Uri.parse('https://gitlab.com/shop/app/-/merge_requests/2545'),
    ]);
    states.dispose();
  });

  testWidgets('off, there is no sign, no place for it and no ask', (
    tester,
  ) async {
    await pump(tester, line('!2545'), shown: false);
    final bare = tester.getSize(find.byType(RichText)).width;
    await tester.pump(const Duration(minutes: 1));
    expect(find.byType(ReviewMark), findsNothing);
    expect(host.asked, isEmpty);
    await pump(tester, line('!2545'));
    expect(
      tester.getSize(find.byType(RichText)).width,
      closeTo(bare + reviewMarkSize.width, 1),
    );
    states.dispose();
  });

  for (final size in [13, 18]) {
    testWidgets('a line is measured with the place of its signs, at $size '
        'points', (tester) async {
      late BuildContext inside;
      await pump(
        tester,
        Builder(
          builder: (context) {
            inside = context;
            return line('!2545, TT-7, !3');
          },
        ),
        values: WindowValues.fromJson({WindowNumber.fontSize.key: size})!,
      );
      expect(
        cutLineWidth(
          inside,
          TextSpan(
            children: TrackerFieldLinks.measured(inside, (_) {})(
              _field,
              '!2545, TT-7, !3',
            ),
          ),
        ),
        closeTo(tester.getSize(find.byType(RichText)).width, 1),
      );
      states.dispose();
    });
  }

  testWidgets('its card stands under the link once the pointer stayed there, '
      'goes with it, and over the sign as over the words', (tester) async {
    await withClock(Clock.fixed(DateTime(2027, 1, 2, 14, 5)), () async {
      await pump(tester, line('!2545'));
      await answer(tester);
      final at = tester.getRect(find.byType(RichText).first);
      final mouse = await hover(tester, at.centerLeft + const Offset(8, 0));
      await tester.pump(const Duration(milliseconds: 399));
      expect(find.byType(ReviewCard), findsNothing);
      await tester.pump(const Duration(milliseconds: 1));
      await tester.pump();
      expect(tester.getRect(find.byType(ReviewCard)).top, at.bottom + 4);
      for (final words in [
        'gitlab.com · shop/app !2545',
        'Pay by card',
        'CI passed',
        'conflicts with the target branch',
        'approvals: 1 of 2',
        'unresolved threads: 2',
        'updated 14:05',
      ]) {
        expect(find.text(words), findsOneWidget, reason: words);
      }
      await mouse.moveTo(tester.getCenter(find.byType(ReviewMark)));
      await tester.pump();
      expect(find.byType(ReviewCard), findsOneWidget);
      await mouse.moveTo(const Offset(700, 500));
      await tester.pump();
      await tester.pump();
      expect(find.byType(ReviewCard), findsNothing);
      states.dispose();
    });
  });

  testWidgets('the tooltip of a line cut short is silent over a link with a '
      'card, and the card stays', (tester) async {
    await pump(
      tester,
      SizedBox(
        width: 120,
        child: TrackerFieldLinks(
          onAddress: pages.add,
          builder: (linked) => CutLine(
            TextSpan(
              children: [
                ...linked(_field, '!2545'),
                const TextSpan(text: ' and the long words after it'),
              ],
            ),
          ),
        ),
      ),
    );
    await answer(tester);
    final tip = find.text('!2545 and the long words after it');
    final at = tester.getRect(find.byType(RichText).first);
    final mouse = await hover(tester, at.centerLeft + const Offset(8, 0));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(ReviewCard), findsOneWidget);
    expect(tip, findsNothing);
    await mouse.moveTo(at.centerRight - const Offset(8, 0));
    await tester.pump();
    await tester.pump();
    await mouse.moveTo(at.centerRight - const Offset(9, 0));
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(ReviewCard), findsNothing);
    expect(tip, findsOneWidget);
    states.dispose();
  });

  testWidgets('the card says what stands in the way first, and no conflict '
      'last', (tester) async {
    Future<List<String>> said(ReviewState state) async {
      await pump(
        tester,
        ReviewCard(
          link: reviewLink(
            Uri.parse('https://gitlab.com/a/b/-/merge_requests/7'),
          )!,
          seen: (state: state, at: null, trouble: null),
        ),
      );
      return [
        for (final text in tester.widgetList<Text>(
          find.descendant(
            of: find.byType(ReviewCard),
            matching: find.byType(Text),
          ),
        ))
          text.data!,
      ].sublist(2)..removeLast();
    }

    expect(
      await said(
        const ReviewState(
          title: 'Pay',
          stage: ReviewStage.open,
          ci: ReviewCi.passed,
          approved: true,
          approvedBy: 2,
          approvalsNeeded: 2,
          threads: 1,
          conflict: ReviewConflict.none,
        ),
      ),
      [
        'Approved, CI passed',
        'approvals: 2 of 2',
        'unresolved threads: 1',
        'no conflicts',
      ],
    );
    expect(
      await said(
        const ReviewState(
          title: 'Pay',
          stage: ReviewStage.open,
          conflict: ReviewConflict.conflict,
          approvedBy: 1,
        ),
      ),
      ['Open, no CI', 'conflicts with the target branch', 'approvals: 1'],
    );
    expect(
      await said(
        const ReviewState(
          title: 'Pay',
          stage: ReviewStage.draft,
          ci: ReviewCi.running,
        ),
      ),
      ['Draft, CI is running'],
    );
  });

  testWidgets('the card says how to sign in where there is no login', (
    tester,
  ) async {
    host.tools.logins.clear();
    final field = TrackerTypeFieldDecl.fromJson(
      trackerFieldJson(
        'mr',
        'text',
        links: {'!{n}': 'https://git.example.com/a/b/-/merge_requests/{n}'},
      ),
    )!;
    await pump(
      tester,
      TrackerFieldLine(
        onAddress: pages.add,
        spans: (linked) => linked(field, '!7'),
      ),
    );
    await answer(tester);
    expect(find.byType(AgentMark), findsNothing);
    await hover(tester, tester.getCenter(find.byType(ReviewMark)));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(find.text('no login for git.example.com'), findsOneWidget);
    expect(
      find.text('Sign in: glab auth login --hostname git.example.com'),
      findsOneWidget,
    );
    expect(host.asked, isEmpty);
    states.dispose();
  });

  testWidgets('a closed task asks by the card alone', (tester) async {
    host = _host(state: 'merged');
    states = ReviewStates(asks: host.asks);
    await pump(tester, line('!2545', closed: true));
    await tester.pump(const Duration(hours: 1));
    expect(host.asked, isEmpty);
    await hover(tester, tester.getCenter(find.byType(ReviewMark)));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    await tester.pump();
    expect(host.asked, hasLength(1));
    expect(sign(AgentSign.reviewMerged), findsNWidgets(2));
    states.dispose();
  });

  testWidgets('only the links in sight are asked of: not those scrolled '
      'away, nor of a tab not shown', (tester) async {
    Widget rows(int from) => SizedBox(
      height: 200,
      width: 300,
      child: SingleChildScrollView(
        child: Column(
          children: [
            for (var i = from; i < from + 10; i++)
              SizedBox(height: 100, child: line('!$i', key: ValueKey(i))),
          ],
        ),
      ),
    );
    Widget tabs(int shown) =>
        IndexedStack(index: shown, children: [rows(10), rows(30)]);
    Set<String> asked() => {
      for (final ask in host.asked)
        ((jsonDecode(ask.body!) as Map)['variables'] as Map)['number']
            as String,
    };
    await pump(tester, tabs(0));
    await answer(tester);
    expect(asked(), {'10', '11'});
    await tester.drag(
      find.byType(SingleChildScrollView).first,
      const Offset(0, -400),
    );
    await tester.pumpAndSettle();
    await answer(tester);
    expect(asked(), {'10', '11', '14', '15'});
    await pump(tester, tabs(1));
    await answer(tester);
    expect(asked(), {'10', '11', '14', '15', '30', '31'});
    states.dispose();
  });
}
