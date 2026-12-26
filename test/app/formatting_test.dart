import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:saqlume/app/formatting.dart';
import 'package:saqlume/core/model/agent_session.dart';
import 'package:saqlume/core/model/host_sample.dart';
import 'package:saqlume/core/model/incident.dart';
import 'package:saqlume/core/model/stop.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/panel/blocks/agents_block.dart'
    show isAtWork, isCalling;

import '../support/snapshot_fixtures.dart';

AgentSession session(AgentSessionState state, {AgentStateSource? source}) =>
    AgentSession(
      id: 'session-1',
      vendor: AgentVendor.claude,
      state: state,
      stateName: state.name,
      cwdBasename: 'saqlume',
      stateSource: source,
    );

void main() {
  // The catalogue rather than a locale: these say what the words are, and a case
  // that could not name the language would be testing whatever the machine has.
  final en = lookupAppLocalizations(const Locale('en'));
  final ru = lookupAppLocalizations(const Locale('ru'));

  /// Russian puts a noun after a number into one of three forms, and ICU is what
  /// chooses. Eleven and twenty-one are the exception of the second ten, which a
  /// naive rule reading the last digit alone gets wrong in exactly those places.
  test('durations decline the way Russian asks', () {
    expect(formatAge(ru, const Duration(minutes: 1)), '1 минуту назад');
    expect(formatAge(ru, const Duration(minutes: 2)), '2 минуты назад');
    expect(formatAge(ru, const Duration(minutes: 5)), '5 минут назад');
    expect(formatAge(ru, const Duration(minutes: 11)), '11 минут назад');
    expect(formatAge(ru, const Duration(minutes: 21)), '21 минуту назад');
    expect(formatAge(ru, const Duration(hours: 2)), '2 часа назад');
    expect(formatAge(ru, const Duration(days: 5)), '5 дней назад');
    expect(formatAge(ru, const Duration(seconds: 2)), 'только что');
  });

  test('a span reads as a span in both languages', () {
    expect(formatSpan(ru, const Duration(minutes: 1)), 'за последнюю минуту');
    expect(
      formatSpan(ru, const Duration(minutes: 58)),
      'за последние 58 минут',
    );
    expect(formatSpan(ru, const Duration(hours: 6)), 'за последние 6 часов');
  });

  /// Abbreviated, unlike the two above: this stands in a line of data, not in a
  /// sentence, and it is abbreviated in English for the same reason.
  test('a length is abbreviated in both languages', () {
    expect(formatDuration(ru, const Duration(seconds: 40)), '<1 мин');
    expect(formatDuration(ru, const Duration(minutes: 12)), '12 мин');
    expect(
      formatDuration(ru, const Duration(hours: 2, minutes: 41)),
      '2 ч 41 мин',
    );
    expect(formatDuration(ru, const Duration(days: 3, hours: 4)), '3 д 4 ч');
  });

  /// An incident of two minutes fifty-eight said «2 минуты» in Telegram and
  /// «2 мин» here, because both sides threw the seconds away. Both now say the
  /// nearest unit — the same owner reads the message and the card it is about,
  /// and two numbers for one stretch are how he came to ask what was wrong with
  /// the time.
  test('an almost whole unit is said as the nearest one', () {
    expect(
      formatDuration(ru, const Duration(minutes: 2, seconds: 58)),
      '3 мин',
    );
    expect(
      formatDuration(ru, const Duration(hours: 1, minutes: 59, seconds: 40)),
      '2 ч',
    );
    expect(
      formatAge(ru, const Duration(minutes: 2, seconds: 58)),
      '3 минуты назад',
    );
    expect(
      formatAge(ru, const Duration(minutes: 59, seconds: 45)),
      '1 час назад',
    );
    expect(
      formatSpan(ru, const Duration(minutes: 57, seconds: 40)),
      'за последние 58 минут',
    );
  });

  /// Rounding must not swallow what rounding is there to stop: a stretch under a
  /// minute is still said in words, however close to sixty seconds it runs.
  test('a stretch under a minute is still said in words', () {
    expect(formatDuration(ru, const Duration(seconds: 59)), '<1 мин');
    expect(
      formatSpan(ru, const Duration(seconds: 59)),
      'за последние несколько секунд',
    );
    expect(formatAge(ru, const Duration(seconds: 59)), '59 секунд назад');
  });

  /// The tile under «Процессор» used to spell its own noun, so it read «504
  /// processes» on a Russian page: a string built in the code has no plural rule
  /// and no translation. Pinned in both languages because the window it stands
  /// in cannot be read from here.
  test('the processor tile counts processes in both languages', () {
    expect(ru.tileProcessCount(504), '504 процесса');
    expect(ru.tileProcessCount(1), '1 процесс');
    expect(ru.tileProcessCount(5), '5 процессов');
    expect(en.tileProcessCount(504), '504 processes');
    expect(en.tileProcessCount(1), '1 process');
  });

  /// The owner's decision (`docs/conventions.md`): a point in any language.
  /// Intl's own default language is Russian here, and the point still stands.
  test('a fraction has a point in any language', () {
    final was = Intl.defaultLocale;
    addTearDown(() => Intl.defaultLocale = was);
    Intl.defaultLocale = 'ru';
    expect(formatDecimal(7.5), '7.5');
    expect(formatDecimal(16.0), '16');
    expect(formatDecimal(12.04), '12');
    expect(formatDecimal(12.0, keepNoughts: true), '12.0');
    expect(formatDecimal(6.94, keepNoughts: true), '6.9');
    expect(formatDecimal(-1.25, digits: 2), '-1.25');
    expect(formatDecimal(240.4, digits: 0), '240');
    expect(formatDecimal(12345.5), '12345.5', reason: 'no grouping either');
  });

  test('byte prefixes are written in the language\'s own letters', () {
    expect(formatBytes(en, 1536), '1.5 KB');
    expect(formatBytes(ru, 1536), '1.5 КБ');
  });

  /// The protocol's own words in both languages, and one that is not the
  /// protocol's: a value this build cannot name is shown as it arrived, because
  /// a reason nobody can account for is the one worth reading literally.
  test('the protocol\'s own words are named in both languages', () {
    // Stored the way it is said inside a sentence: that is where a level is said
    // most often, and a capital carried into the middle of one reads as a slip.
    expect(memoryPressureLabel(en, MemoryPressureLevel.warning), 'warning');
    expect(memoryPressureLabel(ru, MemoryPressureLevel.warning), 'повышенное');
    expect(thermalLabel(ru, ThermalLevel.serious), 'серьёзное');
    // No reading on Linux without thermal zones (task 109).
    expect(thermalLabel(ru, ThermalLevel.unknown), 'нет данных');
    expect(heatLabel(ru, ThermalLevel.unknown), 'нет данных');
    expect(heatLabel(en, ThermalLevel.unknown), 'no data');
    // The capital belongs to the position, and a tile is the one position that
    // has it.
    expect(
      capitalized(memoryPressureLabel(ru, MemoryPressureLevel.warning)),
      'Повышенное',
    );
    expect(capitalized(''), '');
    expect(
      severityLabel(ru, IncidentSeverity.critical, name: 'critical'),
      'Критично',
    );
    expect(
      stopExclusionLabel(ru, _excluded('otherUID')),
      'принадлежит другому пользователю',
    );
  });

  test('a value this build cannot name is shown as it arrived', () {
    expect(
      severityLabel(ru, IncidentSeverity.unknown, name: 'somethingNewer'),
      'somethingNewer',
    );
    expect(
      stopExclusionLabel(ru, _excluded('somethingNewer')),
      'somethingNewer',
    );
  });

  test('states processor use as a share of the whole machine', () {
    expect(formatMachineCPU(18.46), '18%');
    expect(formatMachineCPU(100), '100%');
  });

  test('says a share in whole percents, a half rounded up', () {
    expect(formatWholePercent(32.4), '32%');
    expect(formatWholePercent(74.5), '75%');
    expect(formatWholePercent(0), '0%');
    expect(formatWholePercent(100), '100%');
  });

  test('says a count of tokens as /context does', () {
    expect(formatTokens(0), '0');
    expect(formatTokens(850), '850');
    expect(formatTokens(1000), '1K');
    expect(formatTokens(1234), '1.2K');
    expect(formatTokens(9960), '10K', reason: 'no tenth past ten');
    expect(formatTokens(61234), '61K');
    expect(formatTokens(123000), '123K');
    expect(formatTokens(999400), '999K');
    expect(formatTokens(999600), '1M', reason: 'not a thousand thousands');
    expect(formatTokens(1000000), '1M');
    expect(formatTokens(1500000), '1.5M');
    expect(formatTokens(200000000), '200M');
  });

  test('scales byte counts to the unit that reads', () {
    expect(formatBytes(en, 0), '0 B');
    expect(formatBytes(en, 900), '900 B');
    expect(formatBytes(en, 1536), '1.5 KB');
    expect(formatBytes(en, 12 * 1024 * 1024 * 1024), '12.0 GB');
    expect(formatBytes(en, 240 * 1024 * 1024 * 1024), '240 GB');
  });

  test('says how old something is in one unit', () {
    expect(formatAge(en, const Duration(seconds: 2)), 'just now');
    expect(formatAge(en, const Duration(seconds: 42)), '42 seconds ago');
    expect(formatAge(en, const Duration(minutes: 1)), 'a minute ago');
    expect(formatAge(en, const Duration(minutes: 25)), '25 minutes ago');
    expect(formatAge(en, const Duration(hours: 1)), 'an hour ago');
    expect(formatAge(en, const Duration(hours: 5)), '5 hours ago');
    expect(formatAge(en, const Duration(days: 1)), 'a day ago');
    expect(formatAge(en, const Duration(days: 3)), '3 days ago');
  });

  /// The chart's axis is read against itself, so its unit does not change
  /// between one label and the next: it is chosen once from the scale, and
  /// every label on that scale takes it — including the nought, which on its
  /// own would be bytes.
  test('memory on an axis takes the unit of the scale, not of the label', () {
    const gigabyte = 1024 * 1024 * 1024;
    expect(formatBytesOnScale(en, 0, 32 * gigabyte), '0 GB');
    expect(formatBytesOnScale(en, 8 * gigabyte, 32 * gigabyte), '8 GB');
    expect(formatBytesOnScale(en, 32 * gigabyte, 32 * gigabyte), '32 GB');
    expect(formatBytesOnScale(ru, 8 * gigabyte, 32 * gigabyte), '8 ГБ');
    // A machine too small for the unit above still reads in its own.
    expect(
      formatBytesOnScale(en, 512 * 1024 * 1024, 512 * 1024 * 1024),
      '512 MB',
    );
  });

  /// A decimal where the number needs one, and none where it does not: an axis
  /// is read at a glance, and «8.0» says nothing «8» does not.
  test('an axis label carries a decimal only when it has to', () {
    const gigabyte = 1024 * 1024 * 1024;
    expect(formatBytesOnScale(en, 4608 * 1024 * 1024, 18 * gigabyte), '4.5 GB');
    expect(formatBytesOnScale(en, 9 * gigabyte, 18 * gigabyte), '9 GB');
  });

  /// The abbreviation is the locale's own, not one written by hand: a card
  /// read in Russian says «22 авг.», and a table of months here would be a
  /// second place for that to be wrong.
  test('names a day the way the language abbreviates it', () {
    // The application gets this from its localisation delegates; a unit test
    // has to ask for it, and without it every locale but the default throws.
    initializeDateFormatting();
    final moment = DateTime.utc(2026, 8, 22, 10);
    expect(
      formatDay(en, moment),
      DateFormat.MMMd('en').format(moment.toLocal()),
    );
    expect(
      formatDay(ru, moment),
      DateFormat.MMMd('ru').format(moment.toLocal()),
    );
  });

  /// The day an archived task was closed, as the mock of task 261 writes
  /// it: «сделана 30 нояб.»; the year for a day of another.
  test("names a day with its year when it is not this year's", () {
    initializeDateFormatting();
    final now = DateTime(2026, 12, 11, 12);
    final thisYear = DateTime(2026, 11, 30, 9);
    final lastYear = DateTime(2025, 11, 30, 9);
    expect(formatDayWithYear(ru, thisYear, now: now), '30 нояб.');
    expect(formatDayWithYear(en, thisYear, now: now), 'Nov 30');
    // The locale's own narrow no-break space before «г.».
    expect(formatDayWithYear(ru, lastYear, now: now), '30 нояб. 2025\u202fг.');
    expect(formatDayWithYear(en, lastYear, now: now), 'Nov 30, 2025');
  });

  /// The conversation's times: «вчера писать как "вчера"» (the owner,
  /// 2026-11-28), short in English as the day it stands for.
  test('names yesterday by its word, not by its date', () {
    initializeDateFormatting();
    final now = DateTime(2026, 11, 28, 2, 30);
    final today = DateTime(2026, 11, 28, 0, 5);
    final yesterday = DateTime(2026, 11, 27, 23, 50);
    final earlier = DateTime(2026, 11, 26, 23, 50);
    expect(formatTimeNear(ru, today, now: now), formatClockTime(ru, today));
    expect(formatTimeNear(ru, yesterday, now: now), 'вчера 23:50');
    expect(formatTimeNear(en, yesterday, now: now), 'yest. 23:50');
    expect(
      formatTimeNear(ru, earlier, now: now),
      formatDayAndTime(ru, earlier),
    );
    // Across a month's end, and ahead of the clock.
    expect(
      formatTimeNear(ru, DateTime(2026, 11, 30, 9), now: DateTime(2026, 12, 1)),
      'вчера 09:00',
    );
    final ahead = DateTime(2026, 11, 29, 1);
    expect(formatTimeNear(ru, ahead, now: now), formatDayAndTime(ru, ahead));
  });

  test('says the year of a moment in another year', () {
    initializeDateFormatting();
    final now = DateTime(2026, 12, 1, 12);
    final lastYear = DateTime(2025, 11, 30, 10);
    final thisYear = DateTime(2026, 11, 20, 10);
    expect(
      formatTimeNearWithYear(en, lastYear, now: now),
      DateFormat.yMMMd('en').add_Hm().format(lastYear),
    );
    expect(formatTimeNearWithYear(en, lastYear, now: now), contains('2025'));
    expect(
      formatTimeNearWithYear(ru, thisYear, now: now),
      formatTimeNear(ru, thisYear, now: now),
    );
    // Yesterday is «вчера», whatever its year.
    expect(
      formatTimeNearWithYear(
        ru,
        DateTime(2025, 12, 31, 23),
        now: DateTime(2026, 1, 1, 9),
      ),
      'вчера 23:00',
    );
    expect(
      formatTimeNearWithYear(
        en,
        DateTime(2027, 1, 2, 9),
        now: DateTime(2026, 12, 31, 9),
      ),
      contains('2027'),
      reason: 'ahead, in the next year',
    );
  });

  /// When a limit of Claude resets, in the status bar's tooltip: «при
  /// наведении на лимиты показывай дату сброса» (the owner, 2026-12-03),
  /// today and tomorrow by their words.
  test('says a moment ahead by today, tomorrow or its day', () {
    initializeDateFormatting();
    final now = DateTime(2026, 12, 3, 18);
    final today = DateTime(2026, 12, 3, 19);
    final tomorrow = DateTime(2026, 12, 4, 15);
    final later = DateTime(2026, 12, 5, 15);
    expect(formatTimeAhead(ru, today, now: now), 'сегодня в 19:00');
    expect(formatTimeAhead(ru, tomorrow, now: now), 'завтра в 15:00');
    expect(formatTimeAhead(ru, later, now: now), '5 дек. в 15:00');
    expect(formatTimeAhead(en, today, now: now), 'today at 19:00');
    expect(formatTimeAhead(en, tomorrow, now: now), 'tomorrow at 15:00');
    expect(formatTimeAhead(en, later, now: now), 'Dec 5 at 15:00');
    // The calendar's next day across a month's end.
    expect(
      formatTimeAhead(
        ru,
        DateTime(2026, 12, 1, 3),
        now: DateTime(2026, 11, 30, 22),
      ),
      'завтра в 03:00',
    );
  });

  test('says how long a session has been running', () {
    expect(formatDuration(en, const Duration(seconds: 40)), '<1 min');
    expect(formatDuration(en, const Duration(minutes: 12)), '12 min');
    expect(formatDuration(en, const Duration(hours: 2)), '2 h');
    expect(
      formatDuration(en, const Duration(hours: 2, minutes: 41)),
      '2 h 41 min',
    );
    expect(formatDuration(en, const Duration(days: 3)), '3 d');
    expect(formatDuration(en, const Duration(days: 3, hours: 4)), '3 d 4 h');
  });

  test('says how much of the past a chart covers', () {
    expect(formatSpan(en, const Duration(seconds: 20)), 'the last few seconds');
    expect(formatSpan(en, const Duration(minutes: 1)), 'the last minute');
    expect(formatSpan(en, const Duration(minutes: 58)), 'the last 58 minutes');
    // Nearest, not the hour already finished: an hour and forty minutes is
    // nearer two hours, and the same arithmetic says how long an incident
    // lasted.
    expect(formatSpan(en, const Duration(minutes: 100)), 'the last 2 hours');
    expect(formatSpan(en, const Duration(hours: 6)), 'the last 6 hours');
    expect(formatSpan(en, const Duration(days: 2)), 'the last 2 days');
  });

  /// Task 130: the thirteen kinds Claude Code 2.1.337 names for an API error
  /// go into four words, by what the owner does next; one it does not know
  /// yet is the connection's.
  test('a turn an API error ended says which of four kinds ended it', () {
    const kinds = {
      'server_error': 'connection lost, turn unfinished',
      'overloaded': 'connection lost, turn unfinished',
      'unknown': 'connection lost, turn unfinished',
      'a_kind_of_tomorrow': 'connection lost, turn unfinished',
      'rate_limit': 'usage limit',
      'authentication_failed': 'account sign-in',
      'oauth_org_not_allowed': 'account sign-in',
      'verification_required': 'account sign-in',
      'cloud_credential_error': 'account sign-in',
      'billing_error': 'account sign-in',
      'account_on_hold': 'account sign-in',
      'invalid_request': 'request refused',
      'model_not_found': 'request refused',
      'max_output_tokens': 'request refused',
    };
    for (final MapEntry(:key, :value) in kinds.entries) {
      expect(turnFailureLabel(en, key), value, reason: key);
    }
    expect(
      turnFailureLabel(ru, 'server_error'),
      'связь оборвалась, ход не дописан',
    );
    expect(turnFailureLabel(ru, 'rate_limit'), 'лимит');

    AgentSession failed(AgentSessionState state) => AgentSession(
      id: 'session-1',
      vendor: AgentVendor.claude,
      state: state,
      stateName: state.name,
      cwdBasename: 'saqlume',
      turnFailure: 'server_error',
    );
    expect(
      agentSessionStateLabel(ru, failed(AgentSessionState.waitingInput)),
      'ждёт ввода · связь оборвалась, ход не дописан',
    );
    // Nothing to say beside a state that does not wait, and nothing beside a
    // wait after a turn that ended as turns do.
    expect(
      agentSessionStateLabel(ru, failed(AgentSessionState.working)),
      agentStateLabel(ru, AgentSessionState.working, name: 'working'),
    );
    expect(
      agentSessionStateLabel(ru, session(AgentSessionState.waitingInput)),
      'ждёт ввода',
    );
    // A turn ended on the review the app runs says the review, in the colour
    // of work, and is no wait for the owner (task 390).
    final reviewing = AgentSession.fromJson({
      ...agentSessionJson(state: 'waitingInput', attention: 'unseen'),
      'reviewing': true,
    });
    expect(agentSessionStateLabel(ru, reviewing), 'идёт ревью');
    expect(agentSessionShownState(reviewing), AgentSessionState.working);
    expect(reviewing.isWaitingForOwner, isFalse);
    expect(isAtWork(reviewing), isTrue);
    expect(isCalling(reviewing, muted: const {}), isFalse);
    expect(
      AgentSession.fromJson(agentSessionJson(state: 'waitingInput')).reviewing,
      isFalse,
    );
    // A snapshot from a helper before task 130 has no field and reads as
    // none.
    expect(
      AgentSession.fromJson({
        'id': 's',
        'vendor': 'claude',
        'state': 'waitingInput',
        'cwd_basename': 'saqlume',
      }).turnFailure,
      isNull,
    );
    expect(
      AgentSession.fromJson({
        'id': 's',
        'vendor': 'claude',
        'state': 'waitingInput',
        'cwd_basename': 'saqlume',
        'turn_failure': 'rate_limit',
      }).turnFailure,
      'rate_limit',
    );
  });

  /// Task 189: a turn Claude Code cut itself is said as one an API error
  /// ended, by what cut it — a refused permission, anything else of its —,
  /// and another session's stop beside the wait as well.
  test('a turn cut by Claude Code or another session says who cut it', () {
    expect(
      turnFailureLabel(ru, 'interrupt.permission_denied'),
      'отказ в разрешении',
    );
    expect(turnFailureLabel(ru, 'interrupt.other'), 'ход оборвал Claude Code');
    expect(
      turnFailureLabel(ru, 'interrupt.a_kind_of_tomorrow'),
      'ход оборвал Claude Code',
    );
    expect(
      turnFailureLabel(ru, 'interrupt.session'),
      'ход остановила другая сессия',
    );
    expect(
      turnFailureLabel(en, 'interrupt.permission_denied'),
      'permission denied',
    );
    expect(turnFailureLabel(en, 'interrupt.other'), 'Claude Code cut the turn');
    expect(
      turnFailureLabel(en, 'interrupt.session'),
      'another session stopped the turn',
    );
    expect(
      agentSessionStateLabel(
        ru,
        AgentSession(
          id: 'session-1',
          vendor: AgentVendor.claude,
          state: AgentSessionState.waitingInput,
          stateName: 'waitingInput',
          cwdBasename: 'saqlume',
          turnFailure: 'interrupt.permission_denied',
        ),
      ),
      'ждёт ввода · отказ в разрешении',
    );
    // Another session stops a turn on purpose: no failure.
    expect(turnEndIsAFailure('interrupt.session'), isFalse);
    expect(turnEndIsAFailure(null), isFalse);
    for (final kind in [
      'interrupt.permission_denied',
      'interrupt.other',
      'server_error',
    ]) {
      expect(turnEndIsAFailure(kind), isTrue, reason: kind);
    }
  });

  // «сделай вместо статуса "работает"» (the owner on task 318, 2026-12-14).
  test('a compaction is said in place of the state', () {
    AgentSession row(
      AgentSessionState state, {
      bool owner = false,
      DateTime? since,
    }) => AgentSession(
      id: 'session-1',
      vendor: AgentVendor.claude,
      state: state,
      stateName: state.name,
      cwdBasename: 'saqlume',
      stateSince: since,
      compactingSince: owner ? DateTime.utc(2026, 12, 14, 11) : null,
      agentCompactingSince: owner ? null : DateTime.utc(2026, 12, 14, 11),
    );
    expect(
      agentSessionStateLabel(ru, row(AgentSessionState.working)),
      'сжимает контекст',
      reason: 'the agent\'s own',
    );
    expect(
      agentSessionStateLabel(
        ru,
        row(AgentSessionState.waitingInput, owner: true),
      ),
      'сжимает контекст',
      reason: 'the owner\'s, whatever the files made of the row',
    );
    expect(
      agentSessionStateLabel(en, row(AgentSessionState.working)),
      'compacting its context',
    );
    expect(
      agentSessionShownState(row(AgentSessionState.waitingInput, owner: true)),
      AgentSessionState.working,
      reason: 'in the colour of work',
    );
    // The review of task 318, round 1, finding 9: since the compaction's
    // start, not the turn's.
    final turn = DateTime.utc(2026, 12, 14, 10, 48);
    final quiet = AgentSession(
      id: 'session-1',
      vendor: AgentVendor.claude,
      state: AgentSessionState.working,
      stateName: 'working',
      cwdBasename: 'saqlume',
      stateSince: turn,
    );
    expect(agentSessionShownSince(quiet), turn);
    expect(
      agentSessionShownSince(row(AgentSessionState.working, since: turn)),
      DateTime.utc(2026, 12, 14, 11),
      reason: 'the agent\'s own',
    );
    expect(
      agentSessionShownSince(
        row(AgentSessionState.waitingInput, owner: true, since: turn),
      ),
      DateTime.utc(2026, 12, 14, 11),
      reason: 'the owner\'s',
    );
  });

  test('names every agent state, and whether the agent said it', () {
    for (final state in AgentSessionState.values) {
      expect(agentStateLabel(en, state, name: 'aWordFromLater'), isNotEmpty);
    }
    expect(
      agentStateLabel(en, AgentSessionState.waitingPermission, name: 'x'),
      'waiting for permission',
    );
    // A state this build has no word for is shown as the helper spelled it,
    // the way an unnamed rule and an unnamed severity are.
    expect(
      agentStateLabel(en, AgentSessionState.unknown, name: 'aWordFromLater'),
      'aWordFromLater',
    );
    expect(
      agentStateSourceLabel(en, session(AgentSessionState.working)),
      'Reported',
    );
    expect(
      agentStateSourceLabel(en, session(AgentSessionState.possiblyStuck)),
      'Reported',
    );
    expect(
      agentStateSourceLabel(en, session(AgentSessionState.idleInferred)),
      'Inferred',
    );
    expect(
      agentStateSourceLabel(en, session(AgentSessionState.activeInferred)),
      'Inferred',
    );
  });

  test('names the source of a state the helper spelled out', () {
    expect(
      agentStateSourceLabel(
        en,
        session(AgentSessionState.working, source: AgentStateSource.hook),
      ),
      'Reported',
    );
    expect(
      agentStateSourceLabel(
        en,
        session(
          AgentSessionState.waitingInput,
          source: AgentStateSource.agentFile,
        ),
      ),
      'Reported by Claude',
      reason: 'the agent published this about itself, no hook involved',
    );
    expect(
      agentStateSourceLabel(
        en,
        session(AgentSessionState.working, source: AgentStateSource.process),
      ),
      'Inferred',
      reason: 'a state read from processor use is a guess whatever it says',
    );
  });

  test('names every host level it can be handed', () {
    for (final level in MemoryPressureLevel.values) {
      expect(memoryPressureLabel(en, level), isNotEmpty);
    }
    for (final level in ThermalLevel.values) {
      expect(thermalLabel(en, level), isNotEmpty);
    }
    for (final vendor in AgentVendor.values) {
      expect(vendorLabel(en, vendor), isNotEmpty);
    }
    expect(vendorLabel(en, AgentVendor.codex), 'Codex');
    expect(vendorLabel(en, AgentVendor.claude), 'Claude');
    // The product's name rather than the command's: the owner asked for it that
    // way on 2026-09-13. `agy` stays the word on the wire and in its own files.
    expect(vendorLabel(en, AgentVendor.agy), 'Antigravity');
    expect(
      severityLabel(en, IncidentSeverity.critical, name: 'critical'),
      'Critical',
    );
  });

  /// The page of a new session writes a folder as the helper writes a row's:
  /// the same folder reads the same in both places.
  test('writes a path under the home from ~', () {
    const home = '/Users/owner';
    expect(
      formatHomePath('/Users/owner/work/panel', home: home),
      '~/work/panel',
    );
    expect(formatHomePath('/Users/owner', home: home), '~');
    expect(
      formatHomePath('/Users/owner2/work', home: home),
      '/Users/owner2/work',
    );
    expect(
      formatHomePath('/Volumes/disk/work', home: home),
      '/Volumes/disk/work',
    );
    expect(formatHomePath('/Users/owner/work', home: ''), '/Users/owner/work');
  });

  /// A stop of a process is refused and reported in words about it: none of
  /// them speaks of a session, in either language, whatever the reason. A
  /// session's keep their own words (task 535).
  test('a stop of a process speaks of no session', () {
    for (final (words, session) in [
      (en, 'session'),
      (lookupAppLocalizations(const Locale('ru')), 'сесси'),
    ]) {
      for (final of in [StopSubject.process, StopSubject.row]) {
        for (final said in [
          for (final reason in StopRefusalReason.values)
            if (reason != StopRefusalReason.sessionNotFound)
              stopRefusalLabel(words, reason, of: of),
          for (final reason in StopResultReason.values)
            stopResultReasonLabel(words, reason, of: of),
        ]) {
          expect(said.toLowerCase(), isNot(contains(session)));
        }
      }
      expect(
        stopRefusalLabel(
          words,
          StopRefusalReason.unsafeTarget,
          of: StopSubject.session,
        ).toLowerCase(),
        contains(session),
      );
    }
  });

  test('turns a stop exclusion into a sentence, or shows it unchanged', () {
    expect(
      stopExclusionLabel(en, _excluded('otherUID')),
      'owned by another user',
    );
    expect(
      stopExclusionLabel(en, _excluded('protectedRole')),
      'it has a protected role',
    );
    expect(
      stopExclusionLabel(en, _excluded('somethingThisBuildHasNeverHeardOf')),
      'somethingThisBuildHasNeverHeardOf',
      reason: 'an unreadable reason is still worth reading',
    );
  });
}

/// An exclusion carrying nothing but the word the helper used for it.
StopExclusion _excluded(String reason) => StopExclusion.fromJson({
  'identity': const {'pid': 1, 'start_time': 1, 'uid': 501},
  'reason': reason,
});
