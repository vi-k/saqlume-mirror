import 'package:clock/clock.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/rendering.dart' show RenderEditable;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/app_controller.dart';
import 'package:saqlume/app/formatting.dart' show formatDay, formatDayWithYear;
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/console/console_caret.dart';
import 'package:saqlume/console/console_palette.dart'
    show consoleTheme, panelGround;
import 'package:saqlume/console/drawer_colour.dart'
    show DrawerColour, historyPaint;
import 'package:saqlume/console/drawer_line.dart' show drawerLineColours;
import 'package:saqlume/console/prompt_rule.dart';
import 'package:saqlume/core/ipc/helper_client.dart';
import 'package:saqlume/core/model/routine_event.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/launch/launch_login.dart';
import 'package:saqlume/markdown/md_glyphs.dart' show timeColour;
import 'package:saqlume/panel/block_arrangement.dart' show CompactBlockKind;
import 'package:saqlume/panel/block_colour.dart' show BlockColoursScope;
import 'package:saqlume/panel/blocks/agent_marks.dart'
    show AgentMark, AgentSign;
import 'package:saqlume/panel/blocks/section_colours.dart'
    show SectionHue, defaultSectionPaint, sectionHueColour;
import 'package:saqlume/tracker/routine_rule_choice.dart'
    show RoutineChoices, RoutineRuleKind, routineWeekdays, routineWorkdays;
import 'package:saqlume/tracker/tracker_book.dart';
import 'package:saqlume/tracker/tracker_feed.dart' show TrackerActionWord;
import 'package:saqlume/tracker/tracker_item_block.dart' show trackerItemBlock;
import 'package:saqlume/tracker/tracker_model.dart';
import 'package:saqlume/tracker/tracker_new_view.dart';
import 'package:saqlume/tracker/tracker_offers.dart' show trackerRefusalSaid;
import 'package:saqlume/tracker/tracker_pill.dart' show trackerPillWords;
import 'package:saqlume/tracker/tracker_routine_tab.dart'
    show RoutineSettingsFields, RoutineSettingsForm;
import 'package:saqlume/tracker/tracker_row_parts.dart'
    show trackerRoutineColour;

import '../support/fake_helper.dart';
import '../support/hand_ticker.dart';
import '../support/snapshot_fixtures.dart';
import '../support/tracker_workflow_fixture.dart';

const _project = '/Users/owner/dev/app';

/// The tracker's list at [revision], nothing in it but [items], its
/// [workflow] and the [archive]'s version when given.
Map<String, Object?> _list({
  int revision = 1,
  List<Map<String, Object?>> items = const [],
  List<Map<String, Object?>> routines = const [],
  List<Map<String, Object?>> routineArchive = const [],
  Map<String, Object?>? workflow,
  String? archive,
}) => {
  'project': _project,
  'exists': true,
  'revision': revision,
  'items': items,
  'routines': routines,
  'routine_archive': routineArchive,
  'aliases': <String, Object?>{},
  'notes': null,
  'workflow': ?workflow,
  if (archive != null)
    'archive': {
      'version': archive,
      'writable': true,
      'epics': <String, Object?>{},
    },
};

/// Item [number] of the list: a task open, or an epic or a release.
Map<String, Object?> _row(
  int number,
  String title, {
  bool isEpic = false,
  bool isRelease = false,
  bool next = false,
}) => {
  'number': number,
  'folder': '$number-x',
  'is_epic': isEpic,
  'is_release': isRelease,
  'epic': null,
  'title': title,
  'status': isEpic || isRelease ? null : 'open',
  'order': 1024 * number,
  'created': '2026-11-19T15:40:00+05:00',
  'closed': null,
  'entries': 0,
  'images': 0,
  'header_broken': false,
  'duplicate': false,
  if (isRelease) ...{
    'marked': true,
    'stage': 'changes',
    'entered': ['changes'],
    'next': next,
  },
};

/// A workflow with releases [on].
Map<String, Object?> _workflow({bool on = true}) => {
  'origin': 'standard',
  'problems': <Object?>[],
  'cycles': {
    'task': [
      {'id': 'build', 'name': 'Build'},
    ],
    'epic': <Object?>[],
    'release': [
      {'id': 'changes', 'name': 'Changes'},
    ],
  },
  'releases': on,
};

Finder _key(String key) => find.byKey(ValueKey(key));

void main() {
  late FakeHelper helper;
  final words = lookupAppLocalizations(const Locale('en'));

  setUp(() => helper = FakeHelper());

  /// A book of [_project], the helper answering its list, [list] when given.
  Future<TrackerBook> bookOf(
    WidgetTester tester, {
    Map<String, Object?>? list,
    List<LaunchLogin> logins = const [],
    Future<String?> Function(String startingAt)? chooseFile,
  }) async {
    helper.reply('tracker_list', list ?? _list());
    final controller = AppController(
      client: HelperClient(
        transport: helper,
        delay: helper.waitBeforeReconnect,
      ),
      clock: () => DateTime.parse(fixedCapturedAt),
      ticker: noTicker,
    );
    addTearDown(controller.dispose);
    final book = TrackerBook(
      controller,
      logins: () => logins,
      chooseFile: chooseFile,
    );
    addTearDown(book.dispose);
    await tester.runAsync(() async {
      await controller.start();
      await book.watch(_project);
      await pumpEventQueue();
    });
    return book;
  }

  /// The tab of [path] over [book], or [instead] in its place; the numbers
  /// made go to [made], the keys of routines made to [madeRoutines], and a
  /// press on «close» answers into [closes]
  /// whether the tab may close ([trackerNewTabMayClose]).
  Widget app(
    TrackerBook book,
    String path, {
    List<int>? made,
    List<String>? madeRoutines,
    List<bool>? closes,
    Widget? instead,
    Brightness? brightness,
  }) => MaterialApp(
    theme: brightness == null ? null : ThemeData(brightness: brightness),
    locale: const Locale('en'),
    localizationsDelegates: localizationDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Material(
      child: Column(
        children: [
          Builder(
            builder: (context) => TextButton(
              key: const ValueKey('close'),
              onPressed: () async {
                closes?.add(await trackerNewTabMayClose(context, book, path));
              },
              child: const Text('close'),
            ),
          ),
          Expanded(
            child:
                instead ??
                TrackerNewView(
                  key: ValueKey(path),
                  book: book,
                  path: path,
                  onMade: (ref) => switch (ref) {
                    TrackerNumber(:final value) => made?.add(value),
                    TrackerRoutineKey(:final value) => madeRoutines?.add(value),
                  },
                ),
          ),
        ],
      ),
    ),
  );

  /// The change the helper was last asked to make.
  Map<String, Object?> lastChange() =>
      helper.requests
              .lastWhere((request) => request.type == 'tracker_change')
              .payload['change']!
          as Map<String, Object?>;

  int changes() =>
      helper.requests.where((r) => r.type == 'tracker_change').length;

  /// The changes the helper was asked to make, in order.
  List<Map<String, Object?>> changeList() => [
    for (final request in helper.requests)
      if (request.type == 'tracker_change')
        (request.payload['change']! as Map).cast<String, Object?>(),
  ];

  /// Return on the keyboard, with Shift when [shift].
  Future<void> enter(WidgetTester tester, {bool shift = false}) async {
    if (shift) {
      await tester.sendKeyDownEvent(
        LogicalKeyboardKey.shiftLeft,
        platform: 'macos',
      );
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.enter, platform: 'macos');
    if (shift) {
      await tester.sendKeyUpEvent(
        LogicalKeyboardKey.shiftLeft,
        platform: 'macos',
      );
    }
    await tester.pumpAndSettle();
  }

  /// Picks [item] of the menu under [anchor].
  Future<void> pick(WidgetTester tester, String anchor, String item) async {
    await tester.tap(_key(anchor));
    await tester.pumpAndSettle();
    await tester.tap(_key(item));
    await tester.pumpAndSettle();
  }

  TrackerActionWord create(WidgetTester tester) =>
      tester.widget<TrackerActionWord>(_key('tracker-new-create'));

  /// Picks [type] in «Type ▾» (task 160).
  Future<void> chooseType(WidgetTester tester, String type) async {
    await tester.tap(_key('tracker-new-type'));
    await tester.pumpAndSettle();
    await tester.tap(_key('tracker-new-type-to-$type'));
    await tester.pumpAndSettle();
  }

  group('a periodic task (task 84)', () {
    /// The tab of a new periodic task, as the + of the Periodic block opens
    /// it (task 323), with [title] typed.
    Future<({TrackerBook book, String path, List<String> made})> routineTab(
      WidgetTester tester, {
      RoutineKind kind = RoutineKind.periodic,
      String title = 'Mail',
      List<LaunchLogin> logins = const [],
      Future<String?> Function(String startingAt)? chooseFile,
      Map<String, Object?>? list,
    }) async {
      final book = await bookOf(
        tester,
        list: list,
        logins: logins,
        chooseFile: chooseFile,
      );
      final path = trackerNewTabPath(
        _project,
        book.newDraftId(),
        routine: kind,
      );
      helper.reply('tracker_change', _list(revision: 2)..['made'] = 'mail');
      final made = <String>[];
      await tester.pumpWidget(app(book, path, madeRoutines: made));
      await tester.pumpAndSettle();
      await tester.enterText(_key('tracker-new-title'), title);
      await tester.pumpAndSettle();
      return (book: book, path: path, made: made);
    }

    Future<void> press(WidgetTester tester, String key) async {
      await tester.ensureVisible(_key(key));
      await tester.tap(_key(key));
      await tester.pumpAndSettle();
    }

    /// The limit chosen in its list, by its minutes.
    Future<void> chooseLimit(WidgetTester tester, int minutes) async {
      await press(tester, 'periodic-settings-limit');
      // The open menu's item: its row hit-tests through the menu's own
      // semantics wrapper, which the tap's check does not take for it.
      await tester.tap(
        _key('periodic-settings-limit-$minutes').last,
        warnIfMissed: false,
      );
      await tester.pumpAndSettle();
    }

    const claudeW = LaunchLogin(directory: '/Users/owner/.claude-w');

    testWidgets('one run by a command is made with its settings, once at '
        'the first whole hour an hour on unless chosen else', (tester) async {
      await withClock(Clock.fixed(DateTime(2026, 12, 20, 14, 20)), () async {
        final (:book, :path, :made) = await routineTab(
          tester,
          kind: RoutineKind.once,
        );
        // Its violet sign where a task's form has its kind (task 324): the
        // alarm clock of the rule chosen, one time (task 393).
        final sign = tester.widget<AgentMark>(
          _key('tracker-new-periodic-sign'),
        );
        expect(sign.sign, AgentSign.alarm);
        expect(sign.color, trackerRoutineColour(Brightness.light));
        // A periodic task has no kind, epic, release, tags or status.
        expect(_key('tracker-new-type-line'), findsNothing);
        expect(_key('tracker-new-status'), findsNothing);
        expect(_key('tracker-new-tag-line'), findsNothing);

        await tester.enterText(
          _key('periodic-settings-command'),
          'tool/mail.sh',
        );
        await chooseLimit(tester, 15);
        await tester.enterText(_key('tracker-new-body'), 'Check the mail.');
        await tester.pump();
        await tester.tap(_key('tracker-new-create'));
        await tester.pumpAndSettle();

        expect(lastChange(), {
          'kind': 'add_routine',
          'key': 'mail',
          'title': 'Mail',
          'body': 'Check the mail.',
          'settings': {
            'rule': 'once 2026-12-20 16:00',
            'runner': 'command',
            'command': 'tool/mail.sh',
            'limit': 900,
          },
        });
        expect(changes(), 1, reason: 'no release to move it into');
        expect(made, ['mail']);
        expect(book.newDraft(path), isNull);
      });
    });

    // Task 522: «соответственно, при создании уже нет выбора».
    for (final (kind, sign, rule) in [
      (RoutineKind.manual, AgentSign.person, 'manual'),
      (RoutineKind.once, AgentSign.alarm, 'once 2026-12-20 16:00'),
      (RoutineKind.periodic, AgentSign.repeat, 'every 30m'),
      (RoutineKind.event, AgentSign.bolt, 'on low_disk_space:began'),
    ]) {
      testWidgets('one of the block «${kind.name}» is of its kind, with no '
          'other to choose', (tester) async {
        await withClock(Clock.fixed(DateTime(2026, 12, 20, 14, 20)), () async {
          await routineTab(tester, kind: kind);
          expect(
            tester.widget<AgentMark>(_key('tracker-new-periodic-sign')).sign,
            sign,
          );
          for (final offered in RoutineRuleKind.values) {
            expect(
              _key('periodic-settings-rule-${offered.name}'),
              kind == RoutineKind.periodic &&
                      offered.starts == RoutineKind.periodic
                  ? findsOneWidget
                  : findsNothing,
              reason: offered.name,
            );
          }
          expect(
            _key('periodic-settings-once-date'),
            kind == RoutineKind.once ? findsOneWidget : findsNothing,
          );
          await tester.enterText(
            _key('periodic-settings-command'),
            'tool/x.sh',
          );
          await tester.pump();
          await press(tester, 'tracker-new-create');
          expect((lastChange()['settings']! as Map)['rule'], rule);
        });
      });
    }

    group('the form of a routine on events (task 383)', () {
      Future<RoutineSettingsForm> shown(
        WidgetTester tester, {
        RoutineChoices choices = const RoutineChoices(),
        double width = 420,
        Locale locale = const Locale('en'),
      }) async {
        final form = RoutineSettingsForm(made: RoutineKind.event);
        addTearDown(form.dispose);
        await tester.pumpWidget(
          MaterialApp(
            locale: locale,
            localizationsDelegates: localizationDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Material(
              child: Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                  width: width,
                  child: SingleChildScrollView(
                    child: RoutineSettingsFields(form: form, choices: choices),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        return form;
      }

      Future<void> choose(
        WidgetTester tester,
        String dropdown,
        String said,
      ) async {
        await press(tester, dropdown);
        await tester.tap(find.text(said).last);
        await tester.pumpAndSettle();
      }

      testWidgets('takes events, their moments and the least between runs', (
        tester,
      ) async {
        final form = await shown(tester);
        expect(form.rule.text, 'on low_disk_space:began');
        // One event alone is not taken off.
        expect(_key('periodic-settings-event-0-off'), findsNothing);

        await press(tester, 'periodic-settings-event-0-ended');
        expect(form.rule.text, 'on low_disk_space:began,ended');

        // The moments the other kind has stay, those it lacks go.
        await press(tester, 'periodic-settings-event-0-worse');
        await choose(tester, 'periodic-settings-event-0', 'Low Power Mode');
        expect(form.rule.text, 'on low_power_mode:began,ended');
        expect(_key('periodic-settings-event-0-worse'), findsNothing);

        await press(tester, 'periodic-settings-event-more');
        expect(
          form.rule.text,
          'on low_power_mode:began,ended low_disk_space:began',
        );
        await press(tester, 'periodic-settings-event-0-off');
        expect(form.rule.text, 'on low_disk_space:began');

        await choose(tester, 'periodic-settings-apart', '1 h');
        expect(form.rule.text, 'on low_disk_space:began apart 1h');
        await choose(
          tester,
          'periodic-settings-apart',
          'as in the settings, 5 min',
        );
        expect(form.rule.text, 'on low_disk_space:began');
      });

      testWidgets('an event with no moment marked says so', (tester) async {
        final form = await shown(tester);
        await press(tester, 'periodic-settings-event-0-began');
        expect(
          tester.widget<Text>(_key('periodic-settings-bad')).data,
          'Mark at least one: began, ended.',
        );
        expect(form.choice?.complete, isFalse);
      });

      testWidgets('an event that never comes as things stand is marked', (
        tester,
      ) async {
        await shown(
          tester,
          choices: const RoutineChoices(
            deaf: {
              'low_disk_space': RoutineDeafness.off,
              'lid_hold_ending': RoutineDeafness.notHere,
            },
          ),
        );
        expect(
          tester.widget<Text>(_key('periodic-settings-event-0-deaf')).data,
          startsWith('Will not come, off in the settings: '),
        );
        await choose(tester, 'periodic-settings-event-0', 'Low Power Mode');
        expect(_key('periodic-settings-event-0-deaf'), findsNothing);
      });

      for (final language in ['en', 'ru']) {
        testWidgets('fits a narrow form, $language', (tester) async {
          final form = await shown(
            tester,
            width: 300,
            locale: Locale(language),
            choices: const RoutineChoices(
              deaf: {'low_disk_space': RoutineDeafness.off},
            ),
          );
          for (final kind in routineEventKinds.keys) {
            form.changeChoice(
              (now) => now.copyWith(
                events: [
                  RoutineEventChoice(kind, {...routineEventKinds[kind]!}),
                  for (final other in routineEventKinds.keys.take(2))
                    if (other != kind)
                      RoutineEventChoice(other, const {RoutineMoment.began}),
                ],
              ),
            );
            await tester.pump();
            expect(tester.takeException(), isNull, reason: kind);
          }
        });
      }
    });

    // Codex review of task 522, round 1, finding 5: the time typed was gone,
    // `every 30m` in its place.
    testWidgets('a draft of a build whose form chose any kind opens as its '
        "rule's kind, whatever its tab's path says", (tester) async {
      await withClock(Clock.fixed(DateTime(2026, 12, 20, 14, 20)), () async {
        final book = await bookOf(tester);
        final path = 'tracker-new:$_project#${book.newDraftId()}@routine';
        book.keepNewDraft(
          path,
          title: 'Mail',
          body: '',
          routine: (
            runner: RoutineRunner.command,
            agent: 'claude',
            rule: 'once 2027-01-05 09:00',
            command: 'tool/x.sh',
            login: '',
            model: '',
            limit: '',
            away: false,
            onReturn: null,
            place: RoutinePlace.background,
          ),
        );
        helper.reply('tracker_change', _list(revision: 2)..['made'] = 'mail');
        await tester.pumpWidget(app(book, path));
        await tester.pumpAndSettle();
        expect(
          tester.widget<AgentMark>(_key('tracker-new-periodic-sign')).sign,
          AgentSign.alarm,
        );
        expect(_key('periodic-settings-once-date'), findsOneWidget);
        expect(
          trackerItemBlock(book, path),
          CompactBlockKind.trackerRoutineOnce,
        );
        await press(tester, 'tracker-new-create');
        expect(lastChange()['settings'], {
          'rule': 'once 2027-01-05 09:00',
          'runner': 'command',
          'command': 'tool/x.sh',
        });
      });
    });

    // Task 426, Т10: the folder's field is the routine's key.
    group('its key', () {
      Map<String, Object?> live(String key) => {
        'number': 0,
        'key': key,
        'folder': 'routines/$key',
        'is_epic': false,
        'epic': null,
        'title': 'Mail',
        'status': null,
        'order': 0,
        'created': '2026-11-19T15:40:00+05:00',
        'closed': null,
        'entries': 0,
        'images': 0,
        'header_broken': false,
        'is_routine': true,
        'routine': {
          'status': 'open',
          'rule': 'every 30m',
          'next': '2026-12-14T09:30:00+05:00',
          'runner': 'command',
          'command': 'tool/mail.sh',
          'runs': 0,
        },
      };
      final taken = _list(
        routines: [live('mail')],
        routineArchive: const [
          {'key': 'bills', 'title': 'Bills', 'status': 'done'},
        ],
        // A task of the runs of a routine forgotten since (the second
        // review of task 426, finding 1).
        items: [_row(5, 'Found')..['routine_origin'] = 'news'],
      );
      String field(WidgetTester tester) => tester
          .widget<EditableText>(
            find.descendant(
              of: _key('tracker-new-folder'),
              matching: find.byType(EditableText),
            ),
          )
          .controller
          .text;
      bool creates(WidgetTester tester) =>
          tester
              .widget<TrackerActionWord>(_key('tracker-new-create'))
              .onPressed !=
          null;
      String? problem(WidgetTester tester) {
        final found = _key('tracker-new-key-problem');
        return found.evaluate().isEmpty
            ? null
            : tester.widget<Text>(found).data;
      }

      testWidgets('follows the title from its first letter, and goes as '
          'typed', (tester) async {
        await routineTab(tester, title: '2 Check the mail');
        expect(field(tester), 'check-the-mail');
        expect(problem(tester), isNull);
        expect(creates(tester), isTrue);
        await tester.enterText(_key('tracker-new-folder'), 'post');
        await tester.pumpAndSettle();
        await tester.tap(_key('tracker-new-create'));
        await tester.pumpAndSettle();
        expect(lastChange()['key'], 'post');
      });

      for (final (title, code) in [
        ('Mail', 'tracker_routine_key_taken'),
        ('Bills', 'tracker_routine_key_taken'),
        ('Task', 'tracker_routine_key_reserved'),
        ('News', 'tracker_routine_key_taken'),
      ]) {
        testWidgets('«$title» is said at once, and Create waits', (
          tester,
        ) async {
          await routineTab(tester, title: title, list: taken);
          expect(problem(tester), words.trackerRoutineRefused(code, 5));
          expect(creates(tester), isFalse);
          await tester.enterText(_key('tracker-new-folder'), 'mail-2');
          await tester.pumpAndSettle();
          expect(problem(tester), isNull);
          expect(creates(tester), isTrue);
        });
      }

      testWidgets('a title with no letter leaves the key empty, unsaid till '
          'typed: Create waits', (tester) async {
        await routineTab(tester, title: '7', list: taken);
        expect(field(tester), '');
        expect(problem(tester), isNull);
        expect(creates(tester), isFalse);
      });

      // The first review of task 426, finding 12: a key typed goes as typed
      // or not at all, and an emptied field does not take the title's.
      for (final typed in [
        'Check_Mail',
        'mail--now',
        'mail-',
        'a${'b' * 40}',
      ]) {
        testWidgets('«$typed» typed is said as no key, not made one: Create '
            'waits', (tester) async {
          await routineTab(tester, title: 'Check the mail', list: taken);
          await tester.enterText(_key('tracker-new-folder'), typed);
          await tester.pumpAndSettle();
          // Let go, it stays as typed.
          await tester.tap(_key('tracker-new-title'));
          await tester.pumpAndSettle();
          expect(field(tester), typed);
          expect(
            problem(tester),
            words.trackerRoutineRefused('tracker_routine_bad_key', 5),
          );
          expect(creates(tester), isFalse);
        });
      }

      testWidgets('an emptied key stays empty, the title\'s not taken back: '
          'Create waits', (tester) async {
        await routineTab(tester, title: 'Check the mail', list: taken);
        await tester.enterText(_key('tracker-new-folder'), '');
        await tester.pumpAndSettle();
        await tester.tap(_key('tracker-new-title'));
        await tester.pumpAndSettle();
        expect(field(tester), '');
        expect(problem(tester), isNull);
        expect(creates(tester), isFalse);
        await tester.enterText(_key('tracker-new-title'), 'Check the post');
        await tester.pumpAndSettle();
        expect(field(tester), '', reason: 'the owner emptied it');
        expect(creates(tester), isFalse);
      });

      testWidgets('one letter is no key: Create waits', (tester) async {
        await routineTab(tester, list: taken);
        await tester.enterText(_key('tracker-new-folder'), 'a');
        await tester.pumpAndSettle();
        expect(
          problem(tester),
          words.trackerRoutineRefused('tracker_routine_bad_key', 5),
        );
        expect(creates(tester), isFalse);
      });
    });

    testWidgets('an interval chosen over the one time untouched is every 30 '
        'minutes, with its arrows (task 393)', (tester) async {
      await routineTab(tester);
      await press(tester, 'periodic-settings-rule-every');
      expect(
        tester.widget<AgentMark>(_key('tracker-new-periodic-sign')).sign,
        AgentSign.repeat,
      );
      await tester.enterText(_key('periodic-settings-command'), 'tool/x.sh');
      await tester.tap(_key('tracker-new-create'));
      await tester.pumpAndSettle();
      expect((lastChange()['settings']! as Map)['rule'], 'every 30m');
    });

    testWidgets('an interval is a count and a unit chosen, not words typed '
        '(the trial of task 84)', (tester) async {
      await routineTab(tester);
      await press(tester, 'periodic-settings-rule-every');
      await tester.enterText(_key('periodic-settings-every-count'), '2');
      await press(tester, 'periodic-settings-unit-h');
      await tester.enterText(_key('periodic-settings-command'), 'tool/x.sh');
      await tester.tap(_key('tracker-new-create'));
      await tester.pumpAndSettle();

      expect(lastChange()['settings'], {
        'rule': 'every 2h',
        'runner': 'command',
        'command': 'tool/x.sh',
      });
    });

    testWidgets('every day is a choice of its own, a time of day with no '
        'days to mark, and no zone, the helper\'s Mac zone (the trial of task '
        '393: «если нужно каждый день можно вручную поставить все дни '
        'недели. но это странно»)', (tester) async {
      await routineTab(tester);
      await press(tester, 'periodic-settings-rule-daily');
      expect(_key('periodic-settings-at-time'), findsOneWidget);
      expect(_key('periodic-settings-day-mon'), findsNothing);
      expect(
        tester.widget<AgentMark>(_key('tracker-new-periodic-sign')).sign,
        AgentSign.repeat,
      );
      await tester.enterText(_key('periodic-settings-command'), 'tool/x.sh');
      await tester.tap(_key('tracker-new-create'));
      await tester.pumpAndSettle();
      expect((lastChange()['settings']! as Map)['rule'], 'at 09:00 daily');
    });

    testWidgets('days of the week start on Monday to Friday, all seven '
        'marked go as every day (task 393)', (tester) async {
      await routineTab(tester);
      await press(tester, 'periodic-settings-rule-at');
      bool marked(String day) => tester
          .widget<FilterChip>(_key('periodic-settings-day-$day'))
          .selected;
      expect(
        [for (final day in routineWeekdays) marked(day)],
        [
          true, true, true, true, true, false, false, //
        ],
      );
      await press(tester, 'periodic-settings-day-sat');
      await press(tester, 'periodic-settings-day-sun');
      await tester.enterText(_key('periodic-settings-command'), 'tool/x.sh');
      await tester.tap(_key('tracker-new-create'));
      await tester.pumpAndSettle();
      expect((lastChange()['settings']! as Map)['rule'], 'at 09:00 daily');
    });

    testWidgets('a time of day on some days says them, chosen in the '
        'picker (the trial of task 84)', (tester) async {
      await routineTab(tester);
      await press(tester, 'periodic-settings-rule-at');
      for (final day in ['tue', 'thu', 'fri']) {
        await press(tester, 'periodic-settings-day-$day');
      }
      await press(tester, 'periodic-settings-at-time');
      // The picker's own input: typed hour and minute, then OK.
      await tester.tap(find.byIcon(Icons.keyboard_outlined));
      await tester.pumpAndSettle();
      final fields = find.descendant(
        of: find.byType(TimePickerDialog),
        matching: find.byType(TextField),
      );
      await tester.enterText(fields.at(0), '10');
      await tester.enterText(fields.at(1), '05');
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      await tester.enterText(_key('periodic-settings-command'), 'tool/x.sh');
      await tester.tap(_key('tracker-new-create'));
      await tester.pumpAndSettle();
      expect((lastChange()['settings']! as Map)['rule'], 'at 10:05 mon,wed');
    });

    // «не вмещается» (the owner at the trial of task 393): five kinds as
    // equal segments broke «промежуток» in a form as narrow as the window's.
    testWidgets('the kinds of When fit a narrow form in Russian, each on one '
        'line, going onto a second line together (task 393)', (tester) async {
      final form = RoutineSettingsForm();
      addTearDown(form.dispose);
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('ru'),
          localizationsDelegates: localizationDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Material(
            child: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 420,
                child: SingleChildScrollView(
                  child: RoutineSettingsFields(form: form),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final kinds = [
        for (final kind in RoutineRuleKind.values)
          _key('periodic-settings-rule-${kind.name}'),
      ];
      final line = tester.getSize(kinds.first).height;
      for (final kind in kinds) {
        expect(tester.getSize(kind).height, line, reason: '$kind');
        expect(tester.getBottomRight(kind).dx, lessThanOrEqualTo(420));
      }
      final rows = {for (final kind in kinds) tester.getTopLeft(kind).dy};
      expect(rows.length, greaterThan(1), reason: 'too wide for one line');
      // What runs was cut in its third of the form (the trial of task 383).
      for (final kind in RoutineRunner.values) {
        final runner = _key('periodic-settings-runner-${kind.wire}');
        expect(tester.getSize(runner).height, line, reason: '$kind');
        expect(tester.getBottomRight(runner).dx, lessThanOrEqualTo(420));
      }
    });

    testWidgets('one time is a date and a time an hour or more on, with the '
        'Mac\'s zone; a time of today gone is said, and nothing goes (task '
        '393)', (tester) async {
      await withClock(Clock.fixed(DateTime(2026, 12, 20, 14, 20)), () async {
        await routineTab(tester, kind: RoutineKind.once);
        expect(_key('periodic-settings-once-date'), findsOneWidget);
        expect(
          tester.widget<AgentMark>(_key('tracker-new-periodic-sign')).sign,
          AgentSign.alarm,
          reason: 'one time chosen, the form wears the alarm clock',
        );
        expect(_key('periodic-settings-day-mon'), findsNothing);
        expect(_key('periodic-settings-bad'), findsNothing);
        await press(tester, 'periodic-settings-at-time');
        await tester.tap(find.byIcon(Icons.keyboard_outlined));
        await tester.pumpAndSettle();
        final fields = find.descendant(
          of: find.byType(TimePickerDialog),
          matching: find.byType(TextField),
        );
        await tester.enterText(fields.at(0), '14');
        await tester.enterText(fields.at(1), '00');
        await tester.tap(find.text('OK'));
        await tester.pumpAndSettle();
        expect(
          tester.widget<Text>(_key('periodic-settings-bad')).data,
          words.trackerRoutineOncePast,
        );
        final said = tester.getTopLeft(_key('periodic-settings-bad')).dy;
        expect(
          said,
          greaterThan(
            tester.getTopLeft(_key('periodic-settings-once-date')).dy,
          ),
        );
        expect(
          said,
          lessThan(tester.getTopLeft(_key('periodic-settings-runner')).dy),
          reason: 'said under its date and time, as the mock has it',
        );
        expect(
          find.descendant(
            of: _key('periodic-settings-once-date'),
            matching: find.text(formatDay(words, DateTime(2026, 12, 20))),
          ),
          findsOneWidget,
          reason: 'this year\'s day has no year',
        );
        await tester.enterText(_key('periodic-settings-command'), 'tool/x.sh');
        await tester.tap(_key('tracker-new-create'));
        await tester.pumpAndSettle();
        expect(changes(), 0);

        await press(tester, 'periodic-settings-at-time');
        await tester.tap(find.byIcon(Icons.keyboard_outlined));
        await tester.pumpAndSettle();
        await tester.enterText(fields.at(0), '18');
        await tester.enterText(fields.at(1), '30');
        await tester.tap(find.text('OK'));
        await tester.pumpAndSettle();
        expect(_key('periodic-settings-bad'), findsNothing);
        await tester.tap(_key('tracker-new-create'));
        await tester.pumpAndSettle();
        expect(lastChange()['settings'], {
          'rule': 'once 2026-12-20 18:30',
          'runner': 'command',
          'command': 'tool/x.sh',
        });
      });
    });

    testWidgets('a day of one time in a year ahead says its year (the trial '
        'of task 393)', (tester) async {
      await withClock(Clock.fixed(DateTime(2026, 12, 20, 14, 20)), () async {
        final form = RoutineSettingsForm.ofText((
          runner: RoutineRunner.command,
          agent: 'claude',
          rule: 'once 2027-01-05 09:00',
          command: 'tool/x.sh',
          login: '',
          model: '',
          limit: '',
          away: false,
          onReturn: null,
          place: RoutinePlace.background,
        ));
        addTearDown(form.dispose);
        await tester.pumpWidget(
          MaterialApp(
            locale: const Locale('ru'),
            localizationsDelegates: localizationDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Material(
              child: SingleChildScrollView(
                child: RoutineSettingsFields(form: form),
              ),
            ),
          ),
        );
        final ru = lookupAppLocalizations(const Locale('ru'));
        final day = DateTime(2027, 1, 5);
        final said = formatDayWithYear(ru, day, now: clock.now());
        expect(said, isNot(formatDay(ru, day)));
        expect(
          find.descendant(
            of: _key('periodic-settings-once-date'),
            matching: find.text(said),
          ),
          findsOneWidget,
        );
      });
    });

    testWidgets('a time of day on no day is said, and nothing goes', (
      tester,
    ) async {
      await routineTab(tester);
      await press(tester, 'periodic-settings-rule-at');
      for (final day in routineWorkdays) {
        await press(tester, 'periodic-settings-day-$day');
      }
      expect(
        tester.widget<Text>(_key('periodic-settings-bad')).data,
        words.trackerRoutineNoDays,
      );
      await tester.enterText(_key('periodic-settings-command'), 'tool/x.sh');
      await tester.tap(_key('tracker-new-create'));
      await tester.pumpAndSettle();
      expect(changes(), 0);
      expect(
        tester.widget<Text>(_key('tracker-new-problem')).data,
        words.trackerRoutineNoDays,
      );
    });

    testWidgets('once a month is a day chosen and the time of the rule before '
        'it, a short month said beside a day it may lack (task 335)', (
      tester,
    ) async {
      await routineTab(tester);
      await press(tester, 'periodic-settings-rule-month');
      expect(_key('periodic-settings-day-mon'), findsNothing);
      expect(_key('periodic-settings-month-short'), findsNothing);

      String short() =>
          tester.widget<Text>(_key('periodic-settings-month-short')).data!;
      for (final (day, said) in [
        (28, null),
        (29, 'In a month without the 29th, it runs on the last day.'),
        (30, 'In a month without the 30th, it runs on the last day.'),
        (
          31,
          'The last day of the month: the 28th, 29th or 30th in a short one.',
        ),
      ]) {
        tester
            .widget<DropdownButton<int>>(_key('periodic-settings-month-day'))
            .onChanged!(day);
        await tester.pumpAndSettle();
        if (said == null) {
          expect(_key('periodic-settings-month-short'), findsNothing);
        } else {
          expect(short(), said);
        }
      }
      expect(
        tester
            .widget<DropdownButton<int>>(_key('periodic-settings-month-day'))
            .items!
            .map((item) => item.value),
        [for (var day = 1; day <= 31; day++) day],
      );
      // Another field, and another rule and back, keep the day chosen.
      await press(tester, 'periodic-settings-rule-at');
      await press(tester, 'periodic-settings-day-mon');
      await press(tester, 'periodic-settings-rule-month');
      expect(
        tester
            .widget<DropdownButton<int>>(_key('periodic-settings-month-day'))
            .value,
        31,
      );
      await tester.enterText(_key('periodic-settings-command'), 'tool/x.sh');
      await tester.tap(_key('tracker-new-create'));
      await tester.pumpAndSettle();
      expect((lastChange()['settings']! as Map)['rule'], 'at 09:00 monthly 31');
    });

    testWidgets('a command\'s file is chosen in a panel opened on the '
        'project, quoted for the shell (the trial of task 84)', (tester) async {
      final starts = <String>[];
      await routineTab(
        tester,
        chooseFile: (startingAt) async {
          starts.add(startingAt);
          return '$_project/tool/my check.sh';
        },
      );
      await press(tester, 'periodic-settings-command-file');
      expect(starts, [_project]);
      expect(
        tester
            .widget<TextField>(_key('periodic-settings-command'))
            .controller
            ?.text,
        "'$_project/tool/my check.sh'",
      );
    });

    testWidgets('the shared login chosen as such is sent as such, and the '
        'project\'s as none (review round 1)', (tester) async {
      await routineTab(tester, logins: const [LaunchLogin.shared, claudeW]);
      await press(tester, 'periodic-settings-runner-agent');
      await press(tester, 'periodic-settings-login-$routineSharedLogin');
      await tester.tap(_key('tracker-new-create'));
      await tester.pumpAndSettle();
      expect(lastChange()['settings'], containsPair('login', 'shared'));
    });

    testWidgets('a login left as a new session\'s here sends none', (
      tester,
    ) async {
      await routineTab(tester, logins: const [LaunchLogin.shared, claudeW]);
      await press(tester, 'periodic-settings-runner-agent');
      await press(tester, 'periodic-settings-login-${claudeW.key}');
      await press(tester, 'periodic-settings-login-project');
      await tester.tap(_key('tracker-new-create'));
      await tester.pumpAndSettle();
      expect((lastChange()['settings'] as Map).containsKey('login'), isFalse);
    });

    testWidgets('one run by codex says its model and no login', (tester) async {
      await routineTab(tester, logins: const [LaunchLogin.shared, claudeW]);
      await press(tester, 'periodic-settings-rule-every');
      await press(tester, 'periodic-settings-runner-agent');
      expect(_key('periodic-settings-command'), findsNothing);
      await press(tester, 'periodic-settings-login-${claudeW.key}');
      await press(tester, 'periodic-settings-agent-codex');
      // Codex has no logins of the window's, nor models of its aliases.
      expect(_key('periodic-settings-login'), findsNothing);
      expect(_key('periodic-settings-model-opus'), findsNothing);
      await tester.enterText(_key('periodic-settings-model'), 'gpt-6-luna');
      await tester.tap(_key('tracker-new-create'));
      await tester.pumpAndSettle();

      expect(lastChange()['settings'], {
        'rule': 'every 30m',
        'runner': 'agent',
        'agent': 'codex',
        'model': 'gpt-6-luna',
      });
    });

    testWidgets('one run by a command, then an agent, has both: a login of '
        'the window\'s and a model of Claude Code\'s chosen', (tester) async {
      await routineTab(tester, logins: const [LaunchLogin.shared, claudeW]);
      await press(tester, 'periodic-settings-rule-every');
      await press(tester, 'periodic-settings-runner-command_then_agent');
      await tester.enterText(_key('periodic-settings-command'), 'tool/x.sh');
      await press(tester, 'periodic-settings-login-${claudeW.key}');
      await press(tester, 'periodic-settings-model-sonnet');
      await tester.tap(_key('tracker-new-create'));
      await tester.pumpAndSettle();

      expect(lastChange()['settings'], {
        'rule': 'every 30m',
        'runner': 'command_then_agent',
        'command': 'tool/x.sh',
        'agent': 'claude',
        'login': claudeW.directory,
        'model': 'sonnet',
      });
    });

    testWidgets('a rule too often is refused in the owner\'s words, and '
        'the draft keeps the settings', (tester) async {
      final (:book, :path, :made) = await routineTab(tester);
      helper.refuse(
        'tracker_change',
        code: 'routine_rule_too_often',
        message: 'The routine does not take that (routine_rule_too_often).',
      );
      await press(tester, 'periodic-settings-rule-every');
      await tester.enterText(_key('periodic-settings-every-count'), '1');
      await tester.enterText(_key('periodic-settings-command'), 'tool/x.sh');
      await tester.tap(_key('tracker-new-create'));
      await tester.pumpAndSettle();

      expect(made, isEmpty);
      expect(
        tester.widget<Text>(_key('tracker-new-problem')).data,
        words.trackerRoutineRefused('routine_rule_too_often', 5),
      );
      expect(book.newDraft(path)?.routine?.rule, 'every 1m');
      expect(book.newDraft(path)?.routine?.command, 'tool/x.sh');
    });

    // «из бэклога и отложенных создание периодических убрать. в окне
    // создания задачи выбор нет между одной и другой» (task 323).
    testWidgets('a task\'s tab has no choice of a periodic task, and a '
        'periodic one opens with its settings', (tester) async {
      final book = await bookOf(tester);
      final task = trackerNewTabPath(_project, book.newDraftId());
      await tester.pumpWidget(app(book, task));
      await tester.pumpAndSettle();
      expect(_key('tracker-new-kind'), findsNothing);
      expect(find.text('Periodic'), findsNothing);
      expect(_key('periodic-settings-rule-kind'), findsNothing);
      expect(_key('tracker-new-type-line'), findsOneWidget);
      expect(_key('tracker-new-status'), findsOneWidget);

      final routine = trackerNewTabPath(
        _project,
        book.newDraftId(),
        routine: RoutineKind.periodic,
      );
      await tester.pumpWidget(app(book, routine));
      await tester.pumpAndSettle();
      expect(_key('tracker-new-kind'), findsNothing);
      expect(_key('tracker-new-periodic-sign'), findsOneWidget);
      expect(_key('periodic-settings-rule-kind'), findsOneWidget);
      expect(_key('tracker-new-type-line'), findsNothing);
      // Nothing typed: the tab closes without a word.
      expect(book.hasNewDraftText(routine), isFalse);
    });

    testWidgets('its settings survive switching tabs', (tester) async {
      final (:book, :path, made: _) = await routineTab(tester);
      await press(tester, 'periodic-settings-rule-every');
      await tester.enterText(_key('periodic-settings-every-count'), '2');
      await press(tester, 'periodic-settings-unit-h');
      await press(tester, 'periodic-settings-runner-agent');
      expect(book.hasNewDraftText(path), isTrue);

      await tester.pumpWidget(
        app(book, path, instead: const SizedBox.shrink()),
      );
      await tester.pumpWidget(app(book, path));
      await tester.pumpAndSettle();
      expect(_key('tracker-new-periodic-sign'), findsOneWidget);
      expect(
        tester
            .widget<TextField>(_key('periodic-settings-every-count'))
            .controller
            ?.text,
        '2',
      );
      expect(book.newDraft(path)?.routine?.rule, 'every 2h');
      expect(_key('periodic-settings-agent'), findsOneWidget);
    });

    testWidgets('its condition survives switching tabs (task 152)', (
      tester,
    ) async {
      final (:book, :path, made: _) = await routineTab(tester);
      await tester.ensureVisible(_key('periodic-settings-away'));
      await press(tester, 'periodic-settings-away');
      expect(book.newDraft(path)?.routine?.away, isTrue);

      await tester.pumpWidget(
        app(book, path, instead: const SizedBox.shrink()),
      );
      await tester.pumpWidget(app(book, path));
      await tester.pumpAndSettle();
      expect(
        tester.widget<Checkbox>(_key('periodic-settings-away')).value,
        isTrue,
      );
    });
  });

  testWidgets("a new task is of its project's default type till another is "
      'chosen, and its draft keeps none (task 424)', (tester) async {
    final book = await bookOf(
      tester,
      list: _list(
        workflow: {
          ..._workflow(),
          'types': [
            trackerTypeJson('post', name: 'Post'),
            trackerTypeJson('feature', name: 'Feature'),
          ],
          'default_type': 'post',
        },
      ),
    );
    final path = trackerNewTabPath(_project, book.newDraftId());
    helper.reply('tracker_change', _list(revision: 2)..['made'] = 15);
    await tester.pumpWidget(app(book, path, made: []));
    await tester.pumpAndSettle();

    expect(_key('tracker-new-sign-post'), findsOneWidget);
    // «Type ▾» offers the project's types alone, by their names.
    expect(find.text(words.trackerTypeOfTask('Post')), findsOneWidget);
    await tester.tap(_key('tracker-new-type'));
    await tester.pumpAndSettle();
    expect(_key('tracker-new-type-to-feature'), findsOneWidget);
    expect(_key('tracker-new-type-to-post'), findsOneWidget);
    for (final kind in ['bug', 'debt']) {
      expect(_key('tracker-new-type-to-$kind'), findsNothing, reason: kind);
    }
    expect(
      find.descendant(
        of: _key('tracker-new-type-to-feature'),
        matching: find.text('Feature'),
      ),
      findsOneWidget,
    );
    await tester.tapAt(Offset.zero);
    await tester.pumpAndSettle();
    await tester.enterText(_key('tracker-new-title'), 'Out today');
    await tester.pump();
    expect(book.newDraft(path)?.type, isNull);
    await tester.tap(_key('tracker-new-create'));
    await tester.pumpAndSettle();
    expect(lastChange(), {
      'kind': 'add_task',
      'title': 'Out today',
      'type': 'post',
    });
  });

  // A draft of a type the owner then took away was refused by the helper.
  testWidgets('a draft of a type taken away is of the default one '
      '(task 534)', (tester) async {
    Map<String, Object?> of(int revision, {required bool offered}) => _list(
      revision: revision,
      workflow: {
        ..._workflow(),
        'types': [
          trackerTypeJson('feature', name: 'Feature'),
          trackerTypeJson('post', name: 'Post', offered: offered),
        ],
        'default_type': 'feature',
      },
    );
    final book = await bookOf(tester, list: of(1, offered: true));
    final path = trackerNewTabPath(_project, book.newDraftId());
    await tester.pumpWidget(app(book, path, made: []));
    await tester.pumpAndSettle();
    await tester.tap(_key('tracker-new-type'));
    await tester.pumpAndSettle();
    await tester.tap(_key('tracker-new-type-to-post'));
    await tester.pumpAndSettle();
    await tester.enterText(_key('tracker-new-title'), 'Out today');
    await tester.pump();
    expect(find.text(words.trackerTypeOfTask('Post')), findsOneWidget);

    helper
      ..reply('tracker_list', of(2, offered: false))
      ..reply('tracker_change', of(3, offered: false)..['made'] = 15);
    await tester.runAsync(() async {
      helper.publish({
        ...snapshotJson(),
        'trackers': [
          {'project': _project, 'revision': 2},
        ],
      });
      await pumpEventQueue();
    });
    await tester.pumpAndSettle();
    expect(find.text(words.trackerTypeOfTask('Feature')), findsOneWidget);
    await tester.tap(_key('tracker-new-create'));
    await tester.pumpAndSettle();
    expect(lastChange(), {
      'kind': 'add_task',
      'title': 'Out today',
      'type': 'feature',
    });
  });

  testWidgets('a new task of a project that offers no type is not made: '
      'in place of «Create», which file to mend (task 424)', (tester) async {
    final book = await bookOf(
      tester,
      list: _list(
        workflow: {
          ..._workflow(),
          'types': [trackerTypeJson('post', offered: false, stages: null)],
          'default_type': null,
        },
      ),
    );
    final path = trackerNewTabPath(_project, book.newDraftId());
    helper.reply('tracker_change', _list(revision: 2)..['made'] = 15);
    await tester.pumpWidget(app(book, path, made: []));
    await tester.pumpAndSettle();
    await tester.enterText(_key('tracker-new-title'), 'Out today');
    await tester.pump();
    expect(_key('tracker-new-create'), findsNothing);
    expect(
      tester.widget<Text>(_key('tracker-new-no-type')).data,
      words.trackerNewNoType,
    );
    expect(words.trackerNewNoType, contains('.saqlume/tracker/workflow.md'));
    expect(
      lookupAppLocalizations(const Locale('ru')).trackerNewNoType,
      contains('.saqlume/tracker/types'),
    );
    // Return, which presses «Create», makes none either.
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(changes(), 0);
  });

  testWidgets('creates with title and body and becomes the task\'s tab', (
    tester,
  ) async {
    final book = await bookOf(tester);
    final path = trackerNewTabPath(_project, book.newDraftId());
    helper.reply('tracker_change', _list(revision: 2)..['made'] = 15);
    final made = <int>[];
    await tester.pumpWidget(app(book, path, made: made));
    await tester.pumpAndSettle();

    expect(find.text(words.trackerNewCreate), findsOneWidget);
    expect(create(tester).onPressed, isNull, reason: 'no title yet');
    await tester.enterText(_key('tracker-new-title'), '  Pay by card ');
    await tester.enterText(
      _key('tracker-new-body'),
      'Take cards.\nRefunds too.',
    );
    await tester.pump();
    expect(create(tester).onPressed, isNotNull);
    await tester.tap(_key('tracker-new-create'));
    await tester.pumpAndSettle();

    expect(lastChange(), {
      'kind': 'add_task',
      'title': 'Pay by card',
      'body': 'Take cards.\nRefunds too.',
      'type': 'feature',
    });
    expect(made, [15]);
    expect(book.newDraft(path), isNull);
    expect(book.hasNewDraftText(path), isFalse);
  });

  // «Задача заводится по Enter в любом поле или кнопкой «Завести».
  // Cmd-Enter убрать» (task 160). A field of one line hands its Return to
  // the app as its action; what needs doing, of many, as a key.
  for (final field in ['title', 'folder', 'tags', 'body']) {
    testWidgets('Return in the $field creates as the button does', (
      tester,
    ) async {
      final book = await bookOf(tester);
      final path = trackerNewTabPath(_project, book.newDraftId());
      helper.reply('tracker_change', _list(revision: 2)..['made'] = 16);
      final made = <int>[];
      await tester.pumpWidget(app(book, path, made: made));
      await tester.pumpAndSettle();

      await tester.enterText(_key('tracker-new-title'), 'Short');
      if (field == 'tags') {
        await tester.tap(_key('tracker-new-tags-edit'));
        await tester.pumpAndSettle();
        await tester.enterText(_key('tracker-new-tags'), 'ui');
      } else {
        await tester.tap(_key('tracker-new-$field'));
      }
      await tester.pump();
      expect(
        tester
            .widget<TextField>(_key('tracker-new-$field'))
            .focusNode!
            .hasFocus,
        isTrue,
      );
      if (field == 'body') {
        await tester.enterText(_key('tracker-new-body'), 'Take cards.');
        await enter(tester);
      } else {
        await tester.testTextInput.receiveAction(TextInputAction.done);
      }
      await tester.pumpAndSettle();

      expect(lastChange(), {
        'kind': 'add_task',
        'title': 'Short',
        if (field == 'body') 'body': 'Take cards.',
        if (field == 'tags') 'tags': ['ui'],
        'type': 'feature',
      });
      expect(made, [16]);
    });
  }

  testWidgets('Shift-Return in what needs doing breaks its line, and '
      'Command-Return creates nothing', (tester) async {
    final book = await bookOf(tester);
    final path = trackerNewTabPath(_project, book.newDraftId());
    helper.reply('tracker_change', _list(revision: 2)..['made'] = 16);
    await tester.pumpWidget(app(book, path));
    await tester.pumpAndSettle();
    await tester.enterText(_key('tracker-new-title'), 'Short');
    await tester.tap(_key('tracker-new-body'));
    await tester.enterText(_key('tracker-new-body'), 'one');
    await tester.pump();

    await enter(tester, shift: true);
    String body() =>
        tester.widget<TextField>(_key('tracker-new-body')).controller!.text;
    expect(body(), 'one\n');
    await tester.sendKeyDownEvent(
      LogicalKeyboardKey.metaLeft,
      platform: 'macos',
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.enter, platform: 'macos');
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft, platform: 'macos');
    await tester.pumpAndSettle();
    expect(changes(), 0);
    // «Create» says its key: Return alone.
    expect(find.text('⌘↩'), findsNothing);
    expect(find.text('↩'), findsOneWidget);
  });

  testWidgets('Return with no title creates nothing and goes to the title', (
    tester,
  ) async {
    final book = await bookOf(tester);
    final path = trackerNewTabPath(_project, book.newDraftId());
    await tester.pumpWidget(app(book, path));
    await tester.pumpAndSettle();
    await tester.tap(_key('tracker-new-body'));
    await tester.enterText(_key('tracker-new-body'), 'Only the words.');
    await tester.pump();
    await enter(tester);
    expect(changes(), 0);
    expect(
      tester.widget<TextField>(_key('tracker-new-body')).controller!.text,
      'Only the words.',
    );
    expect(
      tester.widget<TextField>(_key('tracker-new-title')).focusNode!.hasFocus,
      isTrue,
    );
  });

  testWidgets('create stays disabled while sending', (tester) async {
    final book = await bookOf(tester);
    final path = trackerNewTabPath(_project, book.newDraftId());
    helper
      ..reply('tracker_change', _list(revision: 2)..['made'] = 15)
      ..hold('tracker_change');
    final made = <int>[];
    await tester.pumpWidget(app(book, path, made: made));
    await tester.pumpAndSettle();
    await tester.enterText(_key('tracker-new-title'), 'Pay by card');
    await tester.tap(_key('tracker-new-tags-edit'));
    await tester.pumpAndSettle();
    await tester.enterText(_key('tracker-new-tags'), 'ui');
    await tester.pump();

    await tester.tap(_key('tracker-new-create'));
    await tester.pump();
    expect(create(tester).onPressed, isNull);
    for (final key in [
      'tracker-new-title',
      'tracker-new-folder',
      'tracker-new-tags',
      'tracker-new-body',
    ]) {
      expect(tester.widget<TextField>(_key(key)).readOnly, isTrue, reason: key);
    }
    await tester.tap(_key('tracker-new-create'));
    await tester.sendKeyEvent(LogicalKeyboardKey.enter, platform: 'macos');
    await tester.pump();
    expect(changes(), 1);
    expect(made, isEmpty);

    helper.letGo('tracker_change');
    await tester.pumpAndSettle();
    expect(changes(), 1);
    expect(made, [15]);
  });

  // Codex's review of task 160, round 2: what was given when «Create» was
  // pressed tells of the task made, though the view is built again with
  // another while it makes it.
  testWidgets('the number goes where it was to go when create was pressed', (
    tester,
  ) async {
    final book = await bookOf(tester);
    final path = trackerNewTabPath(_project, book.newDraftId());
    helper
      ..reply('tracker_change', _list(revision: 2)..['made'] = 15)
      ..hold('tracker_change');
    final first = <int>[];
    final second = <int>[];
    await tester.pumpWidget(app(book, path, made: first));
    await tester.pumpAndSettle();
    await tester.enterText(_key('tracker-new-title'), 'Pay by card');
    await tester.pump();
    await tester.tap(_key('tracker-new-create'));
    await tester.pump();
    await tester.pumpWidget(app(book, path, made: second));
    await tester.pump();

    helper.letGo('tracker_change');
    await tester.pumpAndSettle();
    expect(first, [15]);
    expect(second, isEmpty);
  });

  testWidgets('a refusal keeps the draft', (tester) async {
    final book = await bookOf(tester);
    final path = trackerNewTabPath(_project, book.newDraftId(), epic: 8);
    helper.refuse(
      'tracker_change',
      code: 'tracker_closed',
      message: 'Epic 8 is closed.',
    );
    final made = <int>[];
    await tester.pumpWidget(app(book, path, made: made));
    await tester.pumpAndSettle();
    await tester.enterText(_key('tracker-new-title'), 'Pay by card');
    await tester.enterText(_key('tracker-new-body'), 'Take cards.');
    await tester.pump();

    await tester.tap(_key('tracker-new-create'));
    await tester.pumpAndSettle();

    expect(made, isEmpty);
    expect(
      tester.widget<Text>(_key('tracker-new-problem')).data,
      words.trackerRefused('tracker_closed'),
    );
    expect(book.newDraft(path), (
      title: 'Pay by card',
      body: 'Take cards.',
      folder: null,
      tags: '',
      type: null,
      deferred: false,
      epic: 8,
      release: null,
      foundIn: null,
      routine: null,
    ));
    expect(create(tester).onPressed, isNotNull, reason: 'it may go again');
    expect(find.text('Pay by card'), findsOneWidget);
    expect(find.text('Take cards.'), findsOneWidget);
  });

  testWidgets('closing with text asks', (tester) async {
    final book = await bookOf(tester);
    final path = trackerNewTabPath(_project, book.newDraftId());
    final closes = <bool>[];
    await tester.pumpWidget(app(book, path, closes: closes));
    await tester.pumpAndSettle();
    await tester.enterText(_key('tracker-new-body'), 'Only the words.');
    await tester.pump();
    expect(book.hasNewDraftText(path), isTrue);

    await tester.tap(_key('close'));
    await tester.pumpAndSettle();
    expect(find.text(words.trackerNewDiscardAsk), findsOneWidget);
    await tester.tap(find.text(words.stopCancel));
    await tester.pumpAndSettle();
    expect(closes, [false]);
    expect(book.newDraft(path)?.body, 'Only the words.');

    await tester.tap(_key('close'));
    await tester.pumpAndSettle();
    await tester.tap(_key('tracker-new-discard'));
    await tester.pumpAndSettle();
    expect(closes, [false, true]);
    expect(book.newDraft(path), isNull);
  });

  // While «Create» is under way the item will be made whatever the owner
  // answers: the tab stays, without asking, until the helper answers, and
  // then becomes the item's.
  testWidgets('closing while creating keeps the tab', (tester) async {
    final book = await bookOf(tester);
    final path = trackerNewTabPath(_project, book.newDraftId());
    helper
      ..reply('tracker_change', _list(revision: 2)..['made'] = 15)
      ..hold('tracker_change');
    final made = <int>[];
    final closes = <bool>[];
    await tester.pumpWidget(app(book, path, made: made, closes: closes));
    await tester.pumpAndSettle();
    await tester.enterText(_key('tracker-new-title'), 'Pay by card');
    await tester.pump();
    await tester.tap(_key('tracker-new-create'));
    await tester.pump();

    await tester.tap(_key('close'));
    await tester.pumpAndSettle();
    expect(find.text(words.trackerNewDiscardAsk), findsNothing);
    expect(closes, [false]);
    expect(trackerNewTabClosesAtOnce(book, path), isFalse);

    helper.letGo('tracker_change');
    await tester.pumpAndSettle();
    expect(made, [15]);
    expect(trackerNewTabClosesAtOnce(book, path), isTrue);
  });

  testWidgets('closing empty does not ask', (tester) async {
    final book = await bookOf(tester);
    final path = trackerNewTabPath(_project, book.newDraftId());
    final closes = <bool>[];
    await tester.pumpWidget(app(book, path, closes: closes));
    await tester.pumpAndSettle();
    // Spaces alone are no text to lose.
    await tester.enterText(_key('tracker-new-title'), '   ');
    await tester.pump();

    await tester.tap(_key('close'));
    await tester.pumpAndSettle();

    expect(find.text(words.trackerNewDiscardAsk), findsNothing);
    expect(closes, [true]);
  });

  testWidgets('the draft survives switching tabs', (tester) async {
    final book = await bookOf(tester);
    final path = trackerNewTabPath(_project, book.newDraftId());
    final other = trackerNewTabPath(_project, book.newDraftId(), isEpic: true);
    expect(other, isNot(path));
    await tester.pumpWidget(app(book, path));
    await tester.pumpAndSettle();
    await tester.enterText(_key('tracker-new-title'), 'Pay by card');
    await tester.enterText(_key('tracker-new-body'), 'Take cards.');
    await tester.pump();

    await tester.pumpWidget(app(book, path, instead: const SizedBox.shrink()));
    expect(find.byType(TrackerNewView), findsNothing);
    await tester.pumpWidget(app(book, other));
    await tester.pumpAndSettle();
    expect(find.text('Pay by card'), findsNothing);
    await tester.pumpWidget(app(book, path));
    await tester.pumpAndSettle();

    expect(find.text('Pay by card'), findsOneWidget);
    expect(find.text('Take cards.'), findsOneWidget);
    expect(create(tester).onPressed, isNotNull);
  });

  testWidgets('from an epic the task goes into it', (tester) async {
    final book = await bookOf(tester);
    final path = trackerNewTabPath(_project, book.newDraftId(), epic: 8);
    helper.reply('tracker_change', _list(revision: 2)..['made'] = 21);
    final made = <int>[];
    await tester.pumpWidget(app(book, path, made: made));
    await tester.pumpAndSettle();
    await tester.enterText(_key('tracker-new-title'), 'Refunds');
    await tester.enterText(_key('tracker-new-folder'), 'money-back');
    await tester.tap(_key('tracker-new-tags-edit'));
    await tester.pumpAndSettle();
    await tester.enterText(_key('tracker-new-tags'), 'bank');
    await tester.pump();

    await tester.tap(_key('tracker-new-create'));
    await tester.pumpAndSettle();

    // No console of the epic's holder in this window: the helper leaves
    // the note. The change sent so keeps the folder and the tags.
    expect(lastChange(), {
      'kind': 'add_task',
      'epic': 8,
      'title': 'Refunds',
      'slug': 'money-back',
      'tags': ['bank'],
      'type': 'feature',
      'delivered': false,
    });
    expect(made, [21]);
  });

  testWidgets('a new epic takes a body', (tester) async {
    final book = await bookOf(tester);
    final path = trackerNewTabPath(_project, book.newDraftId(), isEpic: true);
    helper.reply('tracker_change', _list(revision: 2)..['made'] = 30);
    final made = <int>[];
    await tester.pumpWidget(app(book, path, made: made));
    await tester.pumpAndSettle();
    // Its field's hint fits an epic as a task, and is the request's own in
    // a task's feed (codex review of task 217).
    expect(find.text(words.trackerNewBodyHint), findsOneWidget);
    expect(words.trackerNewBodyHint, isNot(contains('task')));
    expect(words.trackerNewBodyHint, words.trackerRequestHint);
    await tester.enterText(_key('tracker-new-title'), 'Payments');
    await tester.enterText(_key('tracker-new-body'), 'Cards and refunds.');
    await tester.pump();

    await tester.tap(_key('tracker-new-create'));
    await tester.pumpAndSettle();

    expect(lastChange(), {
      'kind': 'add_epic',
      'title': 'Payments',
      'body': 'Cards and refunds.',
    });
    expect(made, [30]);
  });

  // «окно новой задачи должно быть похоже на окно задачи», «размер поля
  // при создании - три строки минимум» (the owner, 2026-12-01, task 50);
  // «Поле «Что надо сделать» стоит под разделительной полосой и выглядит
  // как промпт — так, как это поле (запрос задачи) выглядит сейчас в ленте
  // Задачи» (task 160), and as History's own prompt after task 209: its
  // rules over and under it, ❯ and the words in the colour of the owner's
  // words; «Create» right under the lower rule.
  testWidgets('what needs doing stands under the rule as the request in a '
      'task\'s feed, «Create» a line under it', (tester) async {
    final book = await bookOf(tester);
    final path = trackerNewTabPath(_project, book.newDraftId());
    await tester.pumpWidget(app(book, path));
    await tester.pumpAndSettle();

    final line = tester.getSize(_key('tracker-new-title')).height;
    Rect at(String key) => tester.getRect(_key(key));
    final heading = at('tracker-new-heading');
    expect(at('tracker-new-title').top, heading.top);
    expect(at('tracker-new-folder').top, closeTo(heading.top + line, 0.01));
    expect(
      at('tracker-new-tag-line').top,
      closeTo(at('tracker-new-folder').top, 0.01),
    );
    // Its kind on a line of its own under the folder's, its epic on the
    // next, as a task's tab has them (task 160): «тип отдельной строкой
    // над эпиком»; the heading ends there. No «Task | Periodic» between
    // (task 323).
    expect(
      at('tracker-new-type-line').top,
      closeTo(heading.top + 2 * line, 0.01),
    );
    expect(at('tracker-new-epic').top, closeTo(heading.top + 3 * line, 0.01));
    expect(heading.bottom, closeTo(heading.top + 4 * line, 0.01));
    final rule = at('tracker-new-rule');
    expect(rule.top, closeTo(heading.bottom, 0.01));
    final body = at('tracker-new-body');
    // Its upper rule where the blank line stood, a line of the field
    // (task 209: «от одной строки до восьми»).
    expect(body.top, closeTo(rule.bottom + line, 0.01));
    expect(body.height, closeTo(line, 0.01));
    // In the column of words, as the folder's name over it.
    expect(body.left, closeTo(at('tracker-new-folder').left, 0.01));
    // ❯ in the column of signs, on its first line.
    final mark = at('tracker-new-mark');
    expect(mark.left, closeTo(heading.left, 0.01));
    expect(mark.top, closeTo(body.top, 0.01));
    expect(tester.widget<Text>(_key('tracker-new-mark')).data, '❯');
    // The rules, all the tab's width, a line over and under the field.
    final prompt = at('tracker-new-prompt');
    expect(prompt.left, closeTo(heading.left, 0.01));
    expect(prompt.right, closeTo(heading.right, 0.01));
    expect(prompt.top, closeTo(rule.bottom, 0.01));
    expect(prompt.bottom, closeTo(body.bottom + line, 0.01));
    // «Create» right under the lower rule: the rule is its line down.
    expect(at('tracker-new-create').top, closeTo(prompt.bottom, 0.01));
    expect(find.text(words.trackerTagsAdd), findsOneWidget);
  });

  for (final brightness in Brightness.values) {
    testWidgets('what needs doing wears the colours of the request in a '
        'task\'s feed (${brightness.name})', (tester) async {
      final book = await bookOf(tester);
      final path = trackerNewTabPath(_project, book.newDraftId());
      await tester.pumpWidget(app(book, path, brightness: brightness));
      await tester.pumpAndSettle();
      // The owner's words as the feed draws them: History's line's colour
      // on the side panels' ground (`conversationInks`,
      // `conversationPageInks`).
      final said = drawerLineColours(brightness, historyPaint).line;
      // ❯ in the quieter colour, as History's own prompt has it (task 209).
      expect(
        tester.widget<Text>(_key('tracker-new-mark')).style!.color,
        timeColour(brightness, said),
      );
      expect(
        tester.widget<TextField>(_key('tracker-new-body')).style!.color,
        said,
      );
      // No ground of its own: rules in the owner's colour.
      final prompt = _key('tracker-new-prompt');
      expect(
        find.descendant(
          of: prompt,
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is ColoredBox && widget.color == panelGround(brightness),
          ),
        ),
        findsNothing,
      );
      for (final rule in tester.widgetList<PromptRule>(
        find.descendant(of: prompt, matching: find.byType(PromptRule)),
      )) {
        expect(rule.colour, said);
      }
      // Round it, the feed's ground.
      expect(
        tester.widget<ColoredBox>(_key('tracker-new-under')).color,
        consoleTheme(brightness).background,
      );
    });
  }

  // «следующая строка для названия папки. в начале пустое. но при вводе
  // названия мы уже можем показывать имя папки без номера» (the owner,
  // 2026-12-01, task 50).
  testWidgets('the folder\'s name follows the title till the owner\'s own', (
    tester,
  ) async {
    final book = await bookOf(tester);
    final path = trackerNewTabPath(_project, book.newDraftId());
    helper.reply('tracker_change', _list(revision: 2)..['made'] = 15);
    await tester.pumpWidget(app(book, path));
    await tester.pumpAndSettle();
    String folder() =>
        tester.widget<TextField>(_key('tracker-new-folder')).controller!.text;

    expect(folder(), isEmpty);
    expect(find.text(words.trackerFolderHint), findsOneWidget);
    await tester.enterText(_key('tracker-new-title'), 'Pay by card');
    await tester.pump();
    expect(folder(), 'pay-by-card');
    // Following the title, the folder sends nothing: the helper makes the
    // same name of the title.
    expect(book.newDraft(path)?.folder, isNull);

    await tester.enterText(_key('tracker-new-folder'), 'Cards Only');
    await tester.pump();
    expect(book.newDraft(path)?.folder, 'Cards Only');
    // Let go, it stands as the slug the helper makes, and the title no
    // longer moves it.
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(folder(), 'cards-only');
    await tester.enterText(_key('tracker-new-title'), 'Pay by card or cash');
    await tester.pump();
    expect(folder(), 'cards-only');
    expect(book.newDraft(path)?.folder, 'cards-only');

    await tester.tap(_key('tracker-new-create'));
    await tester.pumpAndSettle();
    expect(lastChange(), {
      'kind': 'add_task',
      'title': 'Pay by card or cash',
      'slug': 'cards-only',
      'type': 'feature',
    });
  });

  testWidgets('a folder\'s name emptied follows the title again', (
    tester,
  ) async {
    final book = await bookOf(tester);
    final path = trackerNewTabPath(_project, book.newDraftId());
    await tester.pumpWidget(app(book, path));
    await tester.pumpAndSettle();
    String folder() =>
        tester.widget<TextField>(_key('tracker-new-folder')).controller!.text;

    await tester.enterText(_key('tracker-new-title'), 'Pay');
    await tester.enterText(_key('tracker-new-folder'), 'mine');
    await tester.enterText(_key('tracker-new-folder'), '');
    await tester.pump();
    // Emptied, it stays empty to be written again.
    expect(folder(), isEmpty);
    await tester.enterText(_key('tracker-new-title'), 'Pay by card');
    await tester.pump();
    expect(folder(), 'pay-by-card');

    // Nothing of it left for a slug: the title's again.
    await tester.enterText(_key('tracker-new-folder'), '!!!');
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(folder(), 'pay-by-card');
    expect(book.newDraft(path)?.folder, isNull);
  });

  // «Tab и Enter переводят к названию папки с возможностью
  // редактирования», «дальше Tab и Enter переводят к полю "Что надо
  // сделать"» (the owner, 2026-12-01, task 50); Return creates since task
  // 160, Tab goes on.
  testWidgets('Tab goes from the title to the folder, then to the body', (
    tester,
  ) async {
    final book = await bookOf(tester);
    final path = trackerNewTabPath(_project, book.newDraftId());
    await tester.pumpWidget(app(book, path));
    await tester.pumpAndSettle();
    FocusNode focusOf(String key) =>
        tester.widget<TextField>(_key(key)).focusNode!;

    expect(focusOf('tracker-new-title').hasFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(focusOf('tracker-new-folder').hasFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(focusOf('tracker-new-body').hasFocus, isTrue);
  });

  // History's own prompt's frame (the owner's task 287, 2026-12-13): a
  // press on the rules of what needs doing or its sign is one on the field.
  testWidgets('a press on the rules of what needs doing or its sign keeps '
      'the keys in it, and brings them from the title', (tester) async {
    final book = await bookOf(tester);
    final path = trackerNewTabPath(_project, book.newDraftId());
    await tester.pumpWidget(app(book, path));
    await tester.pumpAndSettle();
    FocusNode focusOf(String key) =>
        tester.widget<TextField>(_key(key)).focusNode!;
    final rules = find.descendant(
      of: _key('tracker-new-prompt'),
      matching: find.byType(PromptRule),
    );

    for (final at in [rules.first, rules.last, _key('tracker-new-mark')]) {
      focusOf('tracker-new-title').requestFocus();
      await tester.pump();
      await tester.tap(at, kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      expect(focusOf('tracker-new-body').hasFocus, isTrue, reason: '$at');
      await tester.tap(at, kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      expect(focusOf('tracker-new-body').hasFocus, isTrue, reason: '$at');
    }
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  // «теги можно добавить сразу при создании» (the owner, 2026-12-01,
  // task 50), on a press, as a task's (2026-12-02).
  testWidgets('tags are added on a press and go with «Create»', (tester) async {
    final book = await bookOf(tester);
    final path = trackerNewTabPath(_project, book.newDraftId());
    helper.reply('tracker_change', _list(revision: 2)..['made'] = 15);
    await tester.pumpWidget(app(book, path));
    await tester.pumpAndSettle();
    await tester.enterText(_key('tracker-new-title'), 'Pay by card');
    await tester.pump();

    expect(_key('tracker-new-tags'), findsNothing);
    await tester.tap(_key('tracker-new-tags-edit'));
    await tester.pumpAndSettle();
    final field = tester.widget<TextField>(_key('tracker-new-tags'));
    expect(field.focusNode!.hasFocus, isTrue);
    await tester.enterText(_key('tracker-new-tags'), ' ui,, db ');
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();

    // On the line, «edit» after them; Tab went on to the body.
    expect(_key('tracker-new-tags'), findsNothing);
    expect(_key('tracker-new-tag-ui'), findsOneWidget);
    expect(_key('tracker-new-tag-db'), findsOneWidget);
    expect(find.text(words.trackerActionEdit), findsOneWidget);
    expect(
      tester.widget<TextField>(_key('tracker-new-body')).focusNode!.hasFocus,
      isTrue,
    );
    expect(book.newDraft(path)?.tags, 'ui, db');

    // Esc lets an edit go as the tags were.
    await tester.tap(_key('tracker-new-tags-edit'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(_key('tracker-new-tags')).controller!.text,
      'ui, db',
    );
    await tester.enterText(_key('tracker-new-tags'), 'other');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(_key('tracker-new-tag-ui'), findsOneWidget);
    expect(_key('tracker-new-tag-other'), findsNothing);

    await tester.tap(_key('tracker-new-create'));
    await tester.pumpAndSettle();
    expect(lastChange(), {
      'kind': 'add_task',
      'title': 'Pay by card',
      'tags': ['ui', 'db'],
      'type': 'feature',
    });
  });

  testWidgets('the folder and the tags stay with the draft', (tester) async {
    final book = await bookOf(tester);
    final path = trackerNewTabPath(_project, book.newDraftId());
    final closes = <bool>[];
    await tester.pumpWidget(app(book, path, closes: closes));
    await tester.pumpAndSettle();
    await tester.tap(_key('tracker-new-tags-edit'));
    await tester.pumpAndSettle();
    await tester.enterText(_key('tracker-new-tags'), 'ui');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    // Tags alone are words to lose.
    expect(book.hasNewDraftText(path), isTrue);
    await tester.enterText(_key('tracker-new-folder'), 'cards');
    await tester.pump();

    await tester.pumpWidget(app(book, path, instead: const SizedBox.shrink()));
    await tester.pumpWidget(app(book, path, closes: closes));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(_key('tracker-new-folder')).controller!.text,
      'cards',
    );
    expect(_key('tracker-new-tag-ui'), findsOneWidget);
    expect(book.newDraft(path), (
      title: '',
      body: '',
      folder: 'cards',
      tags: 'ui',
      type: null,
      deferred: false,
      epic: null,
      release: null,
      foundIn: null,
      routine: null,
    ));

    await tester.tap(_key('close'));
    await tester.pumpAndSettle();
    expect(closes, isEmpty);
    expect(find.text(words.trackerNewDiscardAsk), findsOneWidget);
  });

  testWidgets('a new epic has its folder and no tags', (tester) async {
    final book = await bookOf(tester);
    final path = trackerNewTabPath(_project, book.newDraftId(), isEpic: true);
    helper.reply('tracker_change', _list(revision: 2)..['made'] = 30);
    await tester.pumpWidget(app(book, path));
    await tester.pumpAndSettle();
    expect(_key('tracker-new-tag-line'), findsNothing);

    await tester.enterText(_key('tracker-new-title'), 'Payments');
    await tester.enterText(_key('tracker-new-folder'), 'pay');
    await tester.pump();
    await tester.tap(_key('tracker-new-create'));
    await tester.pumpAndSettle();
    expect(lastChange(), {
      'kind': 'add_epic',
      'title': 'Payments',
      'slug': 'pay',
    });
  });

  // «сейчас при добавлении новой строки в "Что надо сделать" поле не
  // скроллится» (the owner, 2026-12-01, task 50).
  testWidgets('what needs doing grows to the room, then scrolls to the end', (
    tester,
  ) async {
    final book = await bookOf(tester);
    final path = trackerNewTabPath(_project, book.newDraftId());
    await tester.pumpWidget(app(book, path));
    await tester.pumpAndSettle();
    final line = tester.getSize(_key('tracker-new-title')).height;

    await tester.enterText(_key('tracker-new-body'), 'one\ntwo\nthree\nfour');
    await tester.pumpAndSettle();
    expect(
      tester.getSize(_key('tracker-new-body')).height,
      closeTo(4 * line, 0.01),
    );

    await tester.enterText(
      _key('tracker-new-body'),
      [for (var i = 0; i < 200; i++) 'line $i'].join('\n'),
    );
    await tester.pumpAndSettle();
    // Whole lines, «Create» still in the tab.
    final body = tester.getSize(_key('tracker-new-body')).height / line;
    expect(body, closeTo(body.roundToDouble(), 0.01));
    expect(
      tester.getBottomLeft(_key('tracker-new-create')).dy,
      lessThanOrEqualTo(
        tester.getSize(find.byType(TrackerNewView)).height +
            tester.getTopLeft(find.byType(TrackerNewView)).dy,
      ),
    );
    final editable = tester
        .state<EditableTextState>(
          find.descendant(
            of: _key('tracker-new-body'),
            matching: find.byType(EditableText),
          ),
        )
        .renderEditable;
    expect(editable.offset.pixels, greaterThan(0));
    final caret = editable.getLocalRectForCaret(editable.selection!.extent);
    expect(caret.bottom, lessThanOrEqualTo(editable.size.height + 0.01));
  });

  testWidgets('tags typed and not let go stay with the draft', (tester) async {
    final book = await bookOf(tester);
    final path = trackerNewTabPath(_project, book.newDraftId());
    final closes = <bool>[];
    await tester.pumpWidget(app(book, path, closes: closes));
    await tester.pumpAndSettle();
    await tester.tap(_key('tracker-new-tags-edit'));
    await tester.pumpAndSettle();
    await tester.enterText(_key('tracker-new-tags'), 'ui, db');
    await tester.pump();
    // Still in their field, they are words to lose.
    expect(book.hasNewDraftText(path), isTrue);

    // The tab let go with the field open.
    await tester.pumpWidget(
      app(book, path, closes: closes, instead: const SizedBox.shrink()),
    );
    await tester.pumpWidget(app(book, path, closes: closes));
    await tester.pumpAndSettle();
    expect(_key('tracker-new-tag-ui'), findsOneWidget);
    expect(_key('tracker-new-tag-db'), findsOneWidget);

    await tester.tap(_key('close'));
    await tester.pumpAndSettle();
    expect(closes, isEmpty);
    expect(find.text(words.trackerNewDiscardAsk), findsOneWidget);
  });

  testWidgets('a folder written as the title\'s follows it again', (
    tester,
  ) async {
    final book = await bookOf(tester);
    final path = trackerNewTabPath(_project, book.newDraftId());
    await tester.pumpWidget(app(book, path));
    await tester.pumpAndSettle();
    String folder() =>
        tester.widget<TextField>(_key('tracker-new-folder')).controller!.text;

    await tester.enterText(_key('tracker-new-title'), 'Pay by card');
    await tester.enterText(_key('tracker-new-folder'), 'Pay by card');
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(folder(), 'pay-by-card');
    expect(book.newDraft(path)?.folder, isNull);

    await tester.enterText(_key('tracker-new-title'), 'Pay by cash');
    await tester.pump();
    expect(folder(), 'pay-by-cash');
  });

  // The block stands a cell past the last letter: the field must have the
  // room, as wide as its words or scrolling them.
  testWidgets('the cursor past the last letter stands whole', (tester) async {
    final book = await bookOf(tester);
    final path = trackerNewTabPath(_project, book.newDraftId());
    await tester.pumpWidget(app(book, path));
    await tester.pumpAndSettle();
    RenderEditable editableOf(String key) => tester
        .state<EditableTextState>(
          find.descendant(of: _key(key), matching: find.byType(EditableText)),
        )
        .renderEditable;
    void expectWhole(String key) {
      final editable = editableOf(key);
      final painter = editable.foregroundPainter! as ConsoleCaretPainter;
      final block = painter.blockOf(editable)!;
      expect(editable.selection!.extentOffset, editable.plainText.length);
      expect(block.letter, isNull);
      expect(block.rect.left, greaterThanOrEqualTo(-0.01), reason: key);
      expect(
        block.rect.right,
        lessThanOrEqualTo(editable.size.width + 0.01),
        reason: key,
      );
    }

    // The title running past the tab's width, scrolled to its end.
    await tester.enterText(_key('tracker-new-title'), 'Pay ' * 100);
    await tester.pumpAndSettle();
    expectWhole('tracker-new-title');

    // The folder's name, as wide as it is.
    await tester.enterText(_key('tracker-new-title'), 'Pay by card');
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(_key('tracker-new-folder')).focusNode!.hasFocus,
      isTrue,
    );
    expectWhole('tracker-new-folder');
  });

  testWidgets(
    'a tab lower than two lines of what needs doing shows what fits',
    (tester) async {
      final book = await bookOf(tester);
      final path = trackerNewTabPath(_project, book.newDraftId());
      await tester.pumpWidget(app(book, path));
      await tester.pumpAndSettle();
      await tester.enterText(_key('tracker-new-body'), 'one\ntwo\nthree');
      await tester.pumpAndSettle();
      final line = tester.getSize(_key('tracker-new-title')).height;
      final body = tester.getRect(_key('tracker-new-body'));
      final under =
          tester.getRect(_key('tracker-new-create')).bottom - body.bottom;

      // Room for a line and a half of it, over its lower rule.
      await tester.binding.setSurfaceSize(
        Size(800, body.top + 1.5 * line + under),
      );
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(
        tester.getRect(_key('tracker-new-body')).bottom,
        closeTo(body.top + 1.5 * line, 0.5),
      );
      expect(
        tester.getRect(_key('tracker-new-prompt')).bottom,
        closeTo(body.top + 2.5 * line, 0.5),
      );
      expect(_key('tracker-new-create'), findsOneWidget);
    },
  );

  test('draft ids are new in the run, and a draft is kept by its tab', () {
    final book = TrackerBook(
      AppController(
        client: HelperClient(transport: FakeHelper()),
        ticker: noTicker,
      ),
    );
    addTearDown(book.dispose);
    final first = book.newDraftId();
    final second = book.newDraftId();
    expect([first, second], ['d1', 'd2']);
    final a = trackerNewTabPath(_project, first);
    final b = trackerNewTabPath(_project, second, epic: 8);

    book
      ..keepNewDraft(a, title: 'A', body: '')
      ..keepNewDraft(b, title: '', body: 'b');
    expect(book.newDraft(a), (
      title: 'A',
      body: '',
      folder: null,
      tags: '',
      type: null,
      deferred: false,
      epic: null,
      release: null,
      foundIn: null,
      routine: null,
    ));
    expect([a, b].where(book.hasNewDraftText), [a, b]);

    book.keepNewDraft(a, title: '', body: '');
    expect(book.newDraft(a), isNull);
    // A tab closed takes its draft along, as a comment's.
    book.keepDraftsOf((tab) => tab == a);
    expect(book.newDraft(b), isNull);

    book.keepNewDraft(a, title: 'A', body: '');
    book.dropNewDraft(a);
    expect(book.newDraft(a), isNull);
    expect(book.hasNewDraftText(a), isFalse);
  });

  group('the kind of a new task and deferring it (task 76)', () {
    testWidgets('made with its kind and deferred, both kept in the draft', (
      tester,
    ) async {
      final book = await bookOf(tester);
      final path = trackerNewTabPath(_project, book.newDraftId());
      helper.reply('tracker_change', _list(revision: 2)..['made'] = 15);
      await tester.pumpWidget(app(book, path));
      await tester.pumpAndSettle();
      // «ОТКРЫТА» or «ОТЛОЖЕНА» in the heading, a press turns it (task 125).
      final open = trackerPillWords(words, TrackerStatus.open);
      final deferred = trackerPillWords(words, TrackerStatus.deferred);
      expect(
        find.descendant(
          of: _key('tracker-new-status'),
          matching: find.text(open),
        ),
        findsOneWidget,
      );
      expect(find.byTooltip(words.trackerNewStatusTip('open')), findsOneWidget);

      await tester.enterText(_key('tracker-new-title'), 'Pay by card');
      await chooseType(tester, 'bug');
      await tester.tap(_key('tracker-new-status'));
      await tester.pump();
      expect(book.newDraft(path)?.type, TrackerTypeKey.bug);
      expect(book.newDraft(path)?.deferred, isTrue);
      expect(find.text(deferred), findsOneWidget);

      // Away and back: the kind and the pill come back with the words.
      await tester.pumpWidget(
        app(book, path, instead: const SizedBox.shrink()),
      );
      await tester.pumpWidget(app(book, path));
      await tester.pumpAndSettle();
      expect(find.text(deferred), findsOneWidget);

      await tester.tap(_key('tracker-new-create'));
      await tester.pumpAndSettle();
      expect(lastChange(), {
        'kind': 'add_task',
        'title': 'Pay by card',
        'type': 'bug',
        'deferred': true,
      });
    });

    // «цвет значков задачи не соответствует тому, что в панели», «это
    // должны быть цвета из палитры», then «тогда оставляй как сейчас» (the
    // owner's task 126, 2026-12-05): in either theme each kind's sign in
    // the palette's colour of its kind and the title in the sky the task's
    // page gives it once sent, neither brightened on the dark ground nor
    // brought near it.
    for (final brightness in Brightness.values) {
      testWidgets("a new task wears the palette's colours as is in the "
          '${brightness.name} theme', (tester) async {
        final book = await bookOf(tester);
        final path = trackerNewTabPath(_project, book.newDraftId());
        await tester.pumpWidget(app(book, path, brightness: brightness));
        await tester.pumpAndSettle();
        expect(
          Theme.of(tester.element(_key('tracker-new-title'))).brightness,
          brightness,
        );
        // The sign before the title, and each in the menu of «Type ▾».
        expect(
          tester
              .widget<AgentMark>(
                find.descendant(
                  of: _key('tracker-new-sign-feature'),
                  matching: find.byType(AgentMark),
                ),
              )
              .color,
          sectionHueColour(SectionHue.sky, brightness),
        );
        await tester.tap(_key('tracker-new-type'));
        await tester.pumpAndSettle();
        for (final (type, hue) in [
          ('feature', SectionHue.sky),
          ('bug', SectionHue.red),
          ('debt', SectionHue.yellow),
        ]) {
          expect(
            tester
                .widget<AgentMark>(
                  find.descendant(
                    of: _key('tracker-new-type-to-$type'),
                    matching: find.byType(AgentMark),
                  ),
                )
                .color,
            sectionHueColour(hue, brightness),
            reason: type,
          );
        }
        expect(
          tester.widget<TextField>(_key('tracker-new-title')).style!.color,
          sectionHueColour(SectionHue.sky, brightness),
        );
      });
    }

    testWidgets('a new task is a feature until another kind is chosen', (
      tester,
    ) async {
      final book = await bookOf(tester);
      final path = trackerNewTabPath(_project, book.newDraftId());
      helper.reply('tracker_change', _list(revision: 2)..['made'] = 16);
      await tester.pumpWidget(app(book, path));
      await tester.pumpAndSettle();
      expect(_key('tracker-new-sign-feature'), findsOneWidget);
      expect(
        find.descendant(
          of: _key('tracker-new-type'),
          matching: find.text(
            words.trackerTypeOfTask(words.trackerTaskType('feature')),
          ),
        ),
        findsOneWidget,
      );
      // The kind it starts with alone is no draft.
      expect(book.newDraft(path), isNull);

      await tester.enterText(_key('tracker-new-title'), 'Short');
      await tester.pump();
      await tester.tap(_key('tracker-new-create'));
      await tester.pumpAndSettle();
      expect(lastChange(), {
        'kind': 'add_task',
        'title': 'Short',
        'type': 'feature',
      });
    });

    testWidgets('the chosen kind is not to be chosen, the pill turned back', (
      tester,
    ) async {
      final book = await bookOf(tester);
      final path = trackerNewTabPath(_project, book.newDraftId());
      helper.reply('tracker_change', _list(revision: 2)..['made'] = 15);
      await tester.pumpWidget(app(book, path));
      await tester.pumpAndSettle();
      bool? chosen(String type) =>
          tester
              .widget<MenuItemButton>(_key('tracker-new-type-to-$type'))
              .onPressed ==
          null;

      await tester.tap(_key('tracker-new-type'));
      await tester.pumpAndSettle();
      expect(chosen('feature'), isTrue);
      expect(chosen('debt'), isFalse);
      await tester.tap(_key('tracker-new-type'));
      await tester.pumpAndSettle();
      expect(book.newDraft(path), isNull);
      await tester.enterText(_key('tracker-new-title'), 'Short');
      await chooseType(tester, 'debt');
      // The sign before the title turned with it, at once.
      expect(_key('tracker-new-sign-debt'), findsOneWidget);
      await tester.tap(_key('tracker-new-type'));
      await tester.pumpAndSettle();
      expect(chosen('debt'), isTrue);
      await tester.tap(_key('tracker-new-type'));
      await tester.pumpAndSettle();
      await tester.tap(_key('tracker-new-status'));
      await tester.pump();
      await tester.tap(_key('tracker-new-status'));
      await tester.pump();
      expect(book.newDraft(path)?.type, TrackerTypeKey.debt);
      // Nothing goes to the helper before «Create».
      expect(changes(), 0);
      await tester.tap(_key('tracker-new-create'));
      await tester.pumpAndSettle();
      expect(lastChange(), {
        'kind': 'add_task',
        'title': 'Short',
        'type': 'debt',
      });
    });

    testWidgets('only another kind or the pill alone is a draft too', (
      tester,
    ) async {
      final book = await bookOf(tester);
      final path = trackerNewTabPath(_project, book.newDraftId());
      await tester.pumpWidget(app(book, path));
      await tester.pumpAndSettle();
      await chooseType(tester, 'bug');
      expect(book.newDraft(path)?.type, TrackerTypeKey.bug);
      await chooseType(tester, 'feature');
      expect(book.newDraft(path), isNull);
      await tester.tap(_key('tracker-new-status'));
      await tester.pump();
      expect(book.newDraft(path)?.deferred, isTrue);
      await tester.tap(_key('tracker-new-status'));
      await tester.pump();
      expect(book.newDraft(path), isNull);
    });

    // «+ в отложенных создаёт отложенную» (the owner's task 125).
    testWidgets('a draft the Deferred made starts DEFERRED', (tester) async {
      final book = await bookOf(tester);
      final path = trackerNewTabPath(_project, book.newDraftId());
      book.keepNewDraft(path, title: '', body: '', deferred: true);
      await tester.pumpWidget(app(book, path));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: _key('tracker-new-status'),
          matching: find.text(trackerPillWords(words, TrackerStatus.deferred)),
        ),
        findsOneWidget,
      );
      expect(
        find.byTooltip(words.trackerNewStatusTip('deferred')),
        findsOneWidget,
      );
    });

    testWidgets('a new epic has neither', (tester) async {
      final book = await bookOf(tester);
      final path = trackerNewTabPath(_project, book.newDraftId(), isEpic: true);
      await tester.pumpWidget(app(book, path));
      await tester.pumpAndSettle();
      expect(_key('tracker-new-type'), findsNothing);
      expect(_key('tracker-new-type-line'), findsNothing);
      expect(_key('tracker-new-sign-feature'), findsNothing);
      expect(_key('tracker-new-status'), findsNothing);
    });
  });

  // «Новая задача — привести в соответствие с окном Задачи» (task 160).
  group('a new task stands as a task\'s tab (task 160)', () {
    // «Нижняя разделительная полоса небесная, как в Задаче, а не
    // оранжевая»: its tab's colour, which is the colour of the block the
    // item will stand in, the Backlog (task 238, requirement 12).
    for (final brightness in Brightness.values) {
      testWidgets("the line under the heading wears its tab's colour, its "
          "block's (${brightness.name})", (tester) async {
        final book = await bookOf(tester);
        final path = trackerNewTabPath(_project, book.newDraftId());
        Color rule() => tester
            .widget<ColoredBox>(
              find.descendant(
                of: _key('tracker-new-rule'),
                matching: find.byType(ColoredBox),
              ),
            )
            .color;
        await tester.pumpWidget(app(book, path, brightness: brightness));
        await tester.pumpAndSettle();
        expect(rule(), defaultSectionPaint.colour(brightness));
        expect(rule(), isNot(drawerLineColours(brightness, historyPaint).line));
        await tester.pumpWidget(
          BlockColoursScope(
            chosen: const {
              CompactBlockKind.trackerBacklog: DrawerColour.hue(
                SectionHue.green,
              ),
            },
            onChoose: (_, _) {},
            session: null,
            child: app(book, path, brightness: brightness),
          ),
        );
        await tester.pumpAndSettle();
        expect(rule(), sectionHueColour(SectionHue.green, brightness));
      });
    }

    // A new periodic task's tab wears the Periodic block's colour, where
    // it will stand (task 323).
    testWidgets("a periodic task's line wears the Periodic block's colour", (
      tester,
    ) async {
      final book = await bookOf(tester);
      final path = trackerNewTabPath(
        _project,
        book.newDraftId(),
        routine: RoutineKind.periodic,
      );
      await tester.pumpWidget(
        BlockColoursScope(
          chosen: const {
            CompactBlockKind.trackerBacklog: DrawerColour.hue(SectionHue.green),
            CompactBlockKind.trackerRoutine: DrawerColour.hue(
              SectionHue.orange,
            ),
          },
          onChoose: (_, _) {},
          session: null,
          child: app(book, path),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<ColoredBox>(
              find.descendant(
                of: _key('tracker-new-rule'),
                matching: find.byType(ColoredBox),
              ),
            )
            .color,
        sectionHueColour(SectionHue.orange, Brightness.light),
      );
    });

    // «Вместо ромбика — значок типа задачи; тип выбирается тем же списком,
    // что в п. 1».
    testWidgets('the sign of its kind stands before the title, no diamond', (
      tester,
    ) async {
      final book = await bookOf(tester);
      final path = trackerNewTabPath(_project, book.newDraftId());
      await tester.pumpWidget(app(book, path));
      await tester.pumpAndSettle();
      expect(find.text('◆'), findsNothing);
      final sign = tester.getRect(_key('tracker-new-sign-feature'));
      final title = tester.getRect(_key('tracker-new-title'));
      expect(sign.right, lessThanOrEqualTo(title.left));
      expect(sign.center.dy, inInclusiveRange(title.top, title.bottom));
      // It takes no press: «Type ▾» sets the kind.
      await tester.tap(_key('tracker-new-sign-feature'));
      await tester.pumpAndSettle();
      expect(_key('tracker-new-sign-feature'), findsOneWidget);
      // «Type ▾» on a line of its own, under the folder's and over the
      // epic's, in their column: «тип отдельной строкой над эпиком»
      // (task 160).
      final type = tester.getRect(_key('tracker-new-type'));
      final folder = tester.getRect(_key('tracker-new-folder'));
      final epic = tester.getRect(_key('tracker-new-epic'));
      expect(type.top, closeTo(folder.bottom, 0.01));
      expect(type.bottom, closeTo(epic.top, 0.01));
      expect(type.left, closeTo(epic.left, 0.01));
      expect(type.left, closeTo(folder.left, 0.01));
      expect(
        tester.getRect(_key('tracker-new-tags-edit')).top,
        closeTo(folder.top, 0.01),
      );
      await chooseType(tester, 'bug');
      expect(_key('tracker-new-sign-bug'), findsOneWidget);
      expect(
        find.text(words.trackerTypeOfTask(words.trackerTaskType('bug'))),
        findsOneWidget,
      );
    });

    testWidgets('a new epic has no sign and no diamond, as an epic\'s tab', (
      tester,
    ) async {
      final book = await bookOf(tester);
      final path = trackerNewTabPath(_project, book.newDraftId(), isEpic: true);
      await tester.pumpWidget(app(book, path));
      await tester.pumpAndSettle();
      expect(find.text('◆'), findsNothing);
      expect(find.byType(AgentMark), findsNothing);
    });

    // «Плашка состояния стоит у края, как в Задаче, без сдвига влево».
    testWidgets('the pill stands at the heading\'s edge', (tester) async {
      final book = await bookOf(tester);
      final path = trackerNewTabPath(_project, book.newDraftId());
      await tester.pumpWidget(app(book, path));
      await tester.pumpAndSettle();
      expect(
        tester.getRect(_key('tracker-new-status')).right,
        closeTo(tester.getRect(_key('tracker-new-heading')).right, 0.01),
      );
    });

    // «Есть выбор эпика и выпуска, как в Задаче (новая задача заводится
    // сразу в выбранный эпик/выпуск)».
    testWidgets("the epic is chosen as a task's, and the task is made in it", (
      tester,
    ) async {
      final book = await bookOf(
        tester,
        list: _list(
          items: [
            _row(8, 'Payments', isEpic: true),
            _row(9, 'Feeds', isEpic: true),
          ],
        ),
      );
      final path = trackerNewTabPath(_project, book.newDraftId(), epic: 8);
      helper.reply('tracker_change', _list(revision: 2)..['made'] = 21);
      final made = <int>[];
      await tester.pumpWidget(app(book, path, made: made));
      await tester.pumpAndSettle();
      expect(find.text(words.trackerEpicOfTask('#8 Payments')), findsOneWidget);
      // Under the folder's line, as a task's tab has it.
      expect(
        tester.getTopLeft(_key('tracker-new-epic')).dy,
        greaterThan(tester.getTopLeft(_key('tracker-new-folder')).dy),
      );

      await pick(tester, 'tracker-new-epic', 'tracker-new-epic-to-9');
      expect(find.text(words.trackerEpicOfTask('#9 Feeds')), findsOneWidget);
      expect(book.newDraft(path)?.epic, 9);
      // Away and back: the epic chosen comes back with the draft.
      await tester.pumpWidget(
        app(book, path, instead: const SizedBox.shrink()),
      );
      await tester.pumpWidget(app(book, path, made: made));
      await tester.pumpAndSettle();
      expect(find.text(words.trackerEpicOfTask('#9 Feeds')), findsOneWidget);
      // Nothing goes to the helper before «Create».
      expect(changes(), 0);

      await tester.enterText(_key('tracker-new-title'), 'Refunds');
      await tester.pump();
      await tester.tap(_key('tracker-new-create'));
      await tester.pumpAndSettle();
      expect(changeList(), [
        {
          'kind': 'add_task',
          'epic': 9,
          'title': 'Refunds',
          'type': 'feature',
          'delivered': false,
        },
      ]);
      expect(made, [21]);
    });

    testWidgets('a task begun in an epic may be made outside epics', (
      tester,
    ) async {
      final book = await bookOf(
        tester,
        list: _list(items: [_row(8, 'Payments', isEpic: true)]),
      );
      final path = trackerNewTabPath(_project, book.newDraftId(), epic: 8);
      helper.reply('tracker_change', _list(revision: 2)..['made'] = 21);
      await tester.pumpWidget(app(book, path));
      await tester.pumpAndSettle();

      await pick(tester, 'tracker-new-epic', 'tracker-new-epic-out');
      expect(find.text(words.trackerEpicOfTaskNone), findsOneWidget);
      // Outside epics, chosen, is a draft of its own.
      expect(book.newDraft(path)?.epic, isNull);
      expect(book.newDraft(path), isNotNull);

      await tester.enterText(_key('tracker-new-title'), 'Refunds');
      await tester.pump();
      await tester.tap(_key('tracker-new-create'));
      await tester.pumpAndSettle();
      expect(lastChange(), {
        'kind': 'add_task',
        'title': 'Refunds',
        'type': 'feature',
      });
    });

    testWidgets('a new epic chooses neither an epic nor a release', (
      tester,
    ) async {
      final book = await bookOf(
        tester,
        list: _list(
          items: [_row(20, 'release', isRelease: true, next: true)],
          workflow: _workflow(),
        ),
      );
      final path = trackerNewTabPath(_project, book.newDraftId(), isEpic: true);
      await tester.pumpWidget(app(book, path));
      await tester.pumpAndSettle();
      expect(_key('tracker-new-epic'), findsNothing);
      expect(_key('tracker-new-release'), findsNothing);
    });

    testWidgets("the release is chosen as a task's, and the task made goes "
        'into it', (tester) async {
      final list = _list(
        items: [
          _row(20, 'release', isRelease: true, next: true),
          _row(21, '0.7', isRelease: true),
        ],
        workflow: _workflow(),
      );
      final book = await bookOf(tester, list: list);
      final path = trackerNewTabPath(_project, book.newDraftId());
      helper.reply('tracker_change', {...list, 'revision': 2, 'made': 22});
      final made = <int>[];
      await tester.pumpWidget(app(book, path, made: made));
      await tester.pumpAndSettle();
      expect(find.text(words.trackerReleaseOfTaskNext), findsOneWidget);
      expect(
        tester.getTopLeft(_key('tracker-new-release')).dy,
        greaterThan(tester.getTopLeft(_key('tracker-new-folder')).dy),
      );

      await pick(tester, 'tracker-new-release', 'tracker-new-release-to-21');
      expect(find.text(words.trackerReleaseOfTask('0.7')), findsOneWidget);
      expect(book.newDraft(path)?.release, 21);
      // «New release…» makes a release at once, before the task is made:
      // a draft does not offer it.
      await tester.tap(_key('tracker-new-release'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<MenuItemButton>(_key('tracker-new-release-new'))
            .onPressed,
        isNull,
      );
      await tester.tap(_key('tracker-new-release'));
      await tester.pumpAndSettle();
      expect(changes(), 0);

      await tester.enterText(_key('tracker-new-title'), 'Login');
      await tester.pump();
      await tester.tap(_key('tracker-new-create'));
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();
      // The helper makes a task in no release: it goes into the one
      // chosen as soon as it has its number.
      expect(changeList(), [
        {'kind': 'add_task', 'title': 'Login', 'type': 'feature'},
        {'kind': 'move_to_release', 'number': 22, 'release': 21},
      ]);
      expect(made, [22]);
      expect(book.newDraft(path), isNull);
    });

    // The release chosen closes while the form is open: the form shows the
    // next one in its place, whose menu moves, and the task made goes into
    // none (review 1 of 420, finding 5).
    testWidgets('a release chosen that closes meanwhile is no choice any '
        'more', (tester) async {
      final list = _list(
        items: [
          _row(20, 'release', isRelease: true, next: true),
          _row(21, '0.7', isRelease: true),
        ],
        workflow: _workflow(),
      );
      final book = await bookOf(tester, list: list);
      final path = trackerNewTabPath(_project, book.newDraftId());
      final made = <int>[];
      await tester.pumpWidget(app(book, path, made: made));
      await tester.pumpAndSettle();
      await pick(tester, 'tracker-new-release', 'tracker-new-release-to-21');
      expect(find.text(words.trackerReleaseOfTask('0.7')), findsOneWidget);

      final closed = _list(
        revision: 2,
        items: [_row(20, 'release', isRelease: true, next: true)],
        workflow: _workflow(),
      );
      helper.reply('tracker_change', closed);
      await tester.runAsync(() async {
        await book.change(
          _project,
          const TrackerSetFoundIn(number: 7, release: null),
          pressed: false,
        );
        await pumpEventQueue();
      });
      await tester.pumpAndSettle();
      expect(find.text(words.trackerReleaseOfTaskNext), findsOneWidget);
      await tester.tap(_key('tracker-new-release'));
      await tester.pumpAndSettle();
      expect(_key('tracker-new-release-to-20'), findsOneWidget);
      await tester.tap(_key('tracker-new-release'));
      await tester.pumpAndSettle();

      helper.reply('tracker_change', {...closed, 'revision': 3, 'made': 22});
      await tester.enterText(_key('tracker-new-title'), 'Login');
      await tester.pump();
      await tester.tap(_key('tracker-new-create'));
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();
      expect(changeList().last, {
        'kind': 'add_task',
        'title': 'Login',
        'type': 'feature',
      });
      expect(made, [22]);
    });

    testWidgets('a move refused once the task is made is said in the '
        'tracker, and the tab becomes the task\'s', (tester) async {
      final list = _list(
        items: [
          _row(20, 'release', isRelease: true, next: true),
          _row(21, '0.7', isRelease: true),
        ],
        workflow: _workflow(),
      );
      final book = await bookOf(tester, list: list);
      final path = trackerNewTabPath(_project, book.newDraftId());
      helper
        ..reply('tracker_change', {...list, 'revision': 2, 'made': 22})
        ..refuseIf(
          'tracker_change',
          (payload) => (payload['change']! as Map)['kind'] == 'move_to_release',
          code: 'tracker_closed',
          message: 'Release 21 is closed.',
        );
      final made = <int>[];
      await tester.pumpWidget(app(book, path, made: made));
      await tester.pumpAndSettle();
      await pick(tester, 'tracker-new-release', 'tracker-new-release-to-21');
      await tester.enterText(_key('tracker-new-title'), 'Login');
      await tester.pump();
      await tester.tap(_key('tracker-new-create'));
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();
      expect(made, [22]);
      expect(
        trackerRefusalSaid(words, book.problem(_project)!),
        words.trackerRefused('tracker_closed'),
      );
    });

    // The two are each their own: the release closed meanwhile keeps the
    // task out of it, not from the release it was found in, and each
    // refusal is said, the one made after the other not clearing it
    // (codex's review of task 160, finding 1).
    for (final both in [false, true]) {
      testWidgets(
        both
            ? 'both refused once the task is made are said in the tracker'
            : 'a move refused still lets the release it was found in be set',
        (tester) async {
          helper.replyBy(
            'tracker_archive',
            (payload) => {
              'version': payload['version'],
              'rows': [
                {
                  'number': 5,
                  'kind': 'release',
                  'status': 'closed',
                  'title': '0.5',
                  'epic': null,
                  'release': null,
                  'path': '5-v',
                  'created': '2026-11-19T15:40:00+05:00',
                  'closed': '2026-11-30T14:02:11+05:00',
                  'commit': 'c0ffee12',
                },
              ],
              'next': null,
            },
          );
          final list = _list(
            items: [
              _row(20, 'release', isRelease: true, next: true),
              _row(21, '0.7', isRelease: true),
            ],
            workflow: _workflow(),
            archive: 'v1',
          );
          final book = await bookOf(tester, list: list);
          final path = trackerNewTabPath(_project, book.newDraftId());
          helper
            ..reply('tracker_change', {...list, 'revision': 2, 'made': 22})
            ..refuseIf(
              'tracker_change',
              (payload) =>
                  (payload['change']! as Map)['kind'] == 'move_to_release',
              code: 'tracker_closed',
              message: 'Release 21 is closed.',
            );
          if (both) {
            helper.refuseIf(
              'tracker_change',
              (payload) =>
                  (payload['change']! as Map)['kind'] == 'set_found_in',
              code: 'tracker_no_such_item',
              message: 'There is no release 5.',
            );
          }
          final made = <int>[];
          await tester.pumpWidget(app(book, path, made: made));
          await tester.runAsync(pumpEventQueue);
          await tester.pumpAndSettle();
          await pick(
            tester,
            'tracker-new-release',
            'tracker-new-release-to-21',
          );
          await pick(tester, 'tracker-new-found-in', 'tracker-new-found-in-5');
          await chooseType(tester, 'bug');
          await tester.enterText(_key('tracker-new-title'), 'Crash');
          await tester.pump();
          await tester.tap(_key('tracker-new-create'));
          await tester.runAsync(pumpEventQueue);
          await tester.pumpAndSettle();
          expect(changeList(), [
            {'kind': 'add_task', 'title': 'Crash', 'type': 'bug'},
            {'kind': 'move_to_release', 'number': 22, 'release': 21},
            {'kind': 'set_found_in', 'number': 22, 'release': 5},
          ]);
          expect(made, [22]);
          expect(
            trackerRefusalSaid(words, book.problem(_project)!),
            [
              words.trackerRefused('tracker_closed'),
              if (both) words.trackerRefused('tracker_no_such_item'),
            ].join('\n'),
          );
          expect(book.newDraft(path), isNull);
        },
      );
    }

    testWidgets("«Found in release ▾» is chosen as a task's, and set once "
        'the task is made', (tester) async {
      helper.replyBy(
        'tracker_archive',
        (payload) => {
          'version': payload['version'],
          'rows': [
            {
              'number': 5,
              'kind': 'release',
              'status': 'closed',
              'title': '0.5',
              'epic': null,
              'release': null,
              'path': '5-v',
              'created': '2026-11-19T15:40:00+05:00',
              'closed': '2026-11-30T14:02:11+05:00',
              'commit': 'c0ffee12',
            },
          ],
          'next': null,
        },
      );
      final list = _list(
        items: [_row(20, 'release', isRelease: true, next: true)],
        workflow: _workflow(),
        archive: 'v1',
      );
      final book = await bookOf(tester, list: list);
      final path = trackerNewTabPath(_project, book.newDraftId());
      helper.reply('tracker_change', {...list, 'revision': 2, 'made': 22});
      final made = <int>[];
      await tester.pumpWidget(app(book, path, made: made));
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();

      await pick(tester, 'tracker-new-found-in', 'tracker-new-found-in-5');
      expect(find.text(words.trackerReleaseFoundInOf('0.5')), findsOneWidget);
      expect(book.newDraft(path)?.foundIn, 5);

      await chooseType(tester, 'bug');
      await tester.enterText(_key('tracker-new-title'), 'Crash');
      await tester.pump();
      await tester.tap(_key('tracker-new-create'));
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();
      expect(changeList(), [
        {'kind': 'add_task', 'title': 'Crash', 'type': 'bug'},
        {'kind': 'set_found_in', 'number': 22, 'release': 5},
      ]);
      expect(made, [22]);
    });

    testWidgets('with releases off there is no «Release ▾»', (tester) async {
      final book = await bookOf(
        tester,
        list: _list(
          items: [_row(20, 'release', isRelease: true, next: true)],
          workflow: _workflow(on: false),
        ),
      );
      final path = trackerNewTabPath(_project, book.newDraftId());
      await tester.pumpWidget(app(book, path));
      await tester.pumpAndSettle();
      expect(_key('tracker-new-release'), findsNothing);
    });
  });
}
