import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/core/ipc/helper_client.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/tracker/tracker_offers.dart';

/// The helper's refusals as the window says them (task 361).
///
/// `protocol/fixtures/tracker-refusals.json` sorts every code the tracker
/// refuses with, and `TrackerRefusalCodeTests` on the Swift side holds it to
/// the code: `window` has the codes a press of the owner's may get, `session`
/// those only a session gets.
void main() {
  final en = lookupAppLocalizations(const Locale('en'));
  final ru = lookupAppLocalizations(const Locale('ru'));
  final codes = jsonDecode(
    File('protocol/fixtures/tracker-refusals.json').readAsStringSync(),
  ) as Map<String, Object?>;
  List<String> of(String who) => (codes[who]! as List<Object?>).cast<String>();

  const raw = 'The helper said so.';
  String said(AppLocalizations words, String code, [String message = raw]) =>
      trackerRefusalSaid(words, HelperProtocolException(code, message));

  test('a press is refused in the owner\'s words, each code in its own', () {
    for (final words in [ru, en]) {
      final unknown = words.trackerRoutineRefused('no such code', 5);
      final missed = <String>[
        for (final code in of('window'))
          if ([raw, unknown, _fallback(words)].contains(said(words, code)) ||
              identical(words, ru) &&
                  !RegExp('[а-я]{3}').hasMatch(said(words, code)))
            '$code -> ${said(words, code)}',
      ];
      expect(missed, isEmpty, reason: words.localeName);
    }
  });

  test('what only a session is refused stays as the helper says it', () {
    for (final code in of('session')) {
      expect(said(ru, code), raw, reason: code);
    }
  });

  test('a refusal says what did not come out and what to do', () {
    expect(
      said(
        ru,
        'tracker_release_unfinished',
        'Release 9 still has tasks not done: #14, #15. It is not accepted, '
            'published or closed with them: finish them, or ask the owner to '
            'move them to another release.',
      ),
      'В выпуске ещё есть несделанные задачи. Закончи их или перенеси '
      'в другой выпуск. Подробности: #14, #15',
    );
    // A move the window sent with no release to leave, its picture of the
    // task stale: the releases it is in (task 420).
    expect(
      said(
        ru,
        'tracker_release_ambiguous',
        'Task 7 is in more than one release: #3, #4. Say which one it leaves '
            'with from, or add it to another one beside them with add: true.',
      ),
      'Задача стоит в нескольких выпусках, и не сказано, из какого её '
      'вынуть. Посмотри на задачу ещё раз и выбери выпуск в её меню. '
      'Подробности: #3, #4',
    );
    expect(
      said(
        ru,
        'tracker_write_failed',
        'saqlume could not change the tracker folder: could not write '
            '7-pay/task.md.',
      ),
      'Не удалось записать на диск. Проверь, что папка доступна для записи '
      'и место на диске есть, и повтори. Подробности: 7-pay/task.md',
    );
    expect(
      said(
        ru,
        'tracker_write_failed',
        'saqlume could not change the tracker folder: could not move 7-pay '
            'aside.',
      ),
      'Не удалось записать на диск. Проверь, что папка доступна для записи '
      'и место на диске есть, и повтори. Подробности: 7-pay',
    );
    expect(
      said(
        ru,
        'tracker_write_failed',
        'saqlume could not change the tracker folder: could not create the '
            '.saqlume/tracker folder.',
      ),
      'Не удалось записать на диск. Проверь, что папка доступна для записи '
      'и место на диске есть, и повтори.',
    );
    // A new name that is in use: the disk has nothing to do with it.
    expect(
      said(
        ru,
        'tracker_write_failed',
        'saqlume could not change the tracker folder: 5-shop/7-pay already '
            'exists.',
      ),
      'В .saqlume/tracker уже есть 5-shop/7-pay. Выбери другое имя или убери то, что '
      'там лежит, и повтори.',
    );
    // The workflow file, whose write may meet an editor's.
    expect(
      said(
        ru,
        'tracker_write_failed',
        'saqlume could not change the workflow file: could not write '
            'workflow.md: Permission denied.',
      ),
      endsWith('и повтори. Подробности: workflow.md'),
    );
    expect(
      said(
        ru,
        'tracker_write_failed',
        'saqlume could not change the workflow file: the file saved meanwhile '
            'is at .workflow.md.ab12: No such file or directory.',
      ),
      'Не удалось записать файл порядка работы. То, что тем временем '
      'сохранил редактор, лежит рядом, в файле .workflow.md.ab12: перенеси '
      'правки руками.',
    );
    expect(
      said(
        ru,
        'tracker_write_failed',
        'saqlume could not change the workflow file: the volume of workflow.md '
            'cannot swap two files, and a write there could lose a save made '
            'meanwhile; edit workflow.md by hand.',
      ),
      'Диск, на котором лежит workflow.md, не даёт saqlume безопасно '
      'переписать этот файл. Поправь его руками.',
    );
    // A heading with a comment, which the helper does not rewrite: each
    // place that says so (review of task 534, finding 5).
    for (final (reason, file) in [
      (
        'the task heading of workflow.md holds a comment; take bug out of its '
            'types by hand',
        'workflow.md',
      ),
      (
        'the task heading of workflow.md holds a comment; put bug first in '
            'its types by hand',
        'workflow.md',
      ),
      (
        'the # heading of types/post.md holds a comment; change its sign and '
            'colour by hand',
        'types/post.md',
      ),
      (
        "the heading of the sessions' names in workflow.md holds a comment; "
            'change the name by hand',
        'workflow.md',
      ),
    ]) {
      expect(
        said(
          ru,
          'tracker_write_failed',
          'saqlume could not change the workflow file: $reason.',
        ),
        'В строке заголовка в файле $file есть комментарий, и saqlume её '
        'не переписывает. Перенеси комментарий на другую строку и повтори '
        'или поправь заголовок руками.',
        reason: reason,
      );
    }
    expect(
      said(
        ru,
        'tracker_place_taken',
        'Something is already at .saqlume/tracker/7-pay, so the item cannot go back '
            'there. Move it away, then try again.',
      ),
      'Папку задачи некуда вернуть: на её месте в .saqlume/tracker уже что-то лежит. '
      'Убери это и повтори. Подробности: .saqlume/tracker/7-pay',
    );
    expect(
      said(
        ru,
        'tracker_git_failed',
        "git refused to change the tracker's history: fatal: index.lock: "
            'File exists',
      ),
      'git не записал историю трекера. Повтори; если не выйдет снова, '
      'разберись с git в папке .saqlume. Подробности: fatal: index.lock: '
      'File exists',
    );
  });

  // The review of task 361, finding 11: of a list typed the owner is told
  // which number stands in the way, and why.
  test('a wait refused names the task in the way', () {
    String wait(AppLocalizations words, String reason) => said(
      words,
      'tracker_bad_wait',
      'Task 7 cannot wait on that: $reason. Name tasks of this tracker that '
          'are not closed, other than the task itself.',
    );
    for (final (reason, russian, english) in [
      (
        '#12 is closed',
        'Задача #12 уже закрыта, ждать её незачем. Убери её из списка.',
        'Task #12 is closed already: nothing to wait for. Take it off the '
            'list.',
      ),
      (
        'the tracker has no task #12',
        'Задачи #12 в этом трекере нет. Проверь номер.',
        'This tracker has no task #12. Check the number.',
      ),
      (
        '#12 is an epic, a release or a periodic task, not a task',
        '#12 — эпик, выпуск или сценарий, а ждать можно только '
            'обычную задачу. Назови другой номер.',
        '#12 is an epic, a release or a routine, and only a plain task '
            'can be waited on. Name another number.',
      ),
      (
        'a task does not wait on itself',
        'Задача не может ждать саму себя. Убери #7 из списка.',
        'A task cannot wait on itself. Take #7 off the list.',
      ),
    ]) {
      expect(wait(ru, reason), russian);
      expect(wait(en, reason), english);
    }
    // A reason the window does not know: what it can say of any.
    expect(wait(ru, 'no reason at all'), ru.trackerRefused('tracker_bad_wait'));
    const circle =
        'Task 7 cannot wait on #12: #12 waits on task 7 already, directly or '
        'through other tasks, and neither would ever open.';
    expect(
      said(ru, 'tracker_wait_cycle', circle),
      'Задача #12 уже ждёт #7, прямо или через другие, и ни одна из них '
      'не открылась бы. Убери её из списка.',
    );
    expect(
      said(en, 'tracker_wait_cycle', circle),
      'Task #12 waits on #7 already, directly or through others, and neither '
      'would ever open. Take it off the list.',
    );
  });

  // Task 382.
  test('too many comments at once say how many go', () {
    String many(AppLocalizations words, int fits) => said(
      words,
      'tracker_too_many_comments',
      'Too many comments on the changes of task 7 at once: the first $fits '
          'fit. Send them, then the rest.',
    );
    expect(
      many(ru, 12),
      'Столько комментариев за раз не отправить: уместятся 12 первых. '
      'Отправь их, потом остальные.',
    );
    expect(
      many(en, 1),
      'That many comments do not go at once: only the first one fits. Send '
      'it, then the rest.',
    );
    expect(many(ru, 0), ru.trackerRefused('tracker_too_many_comments'));
  });

  test('a stale press says so to an owner of either gender', () {
    expect(
      said(ru, 'tracker_stage_stale'),
      'С тех пор всё изменилось, и нажатие не прошло. Посмотри ещё раз '
      'и повтори, если нужно.',
    );
    expect(
      said(en, 'tracker_stage_stale'),
      'Things have changed since, and the press did not go through. Look '
      'again and repeat it if you still need to.',
    );
  });

  test('the helper gone, unready or of another version', () {
    expect(
      trackerRefusalSaid(ru, const HelperDisconnectedException()),
      ru.failureHelperDisconnected,
    );
    // Task 429: a helper the owner took off is not back in a few seconds.
    expect(
      trackerRefusalSaid(
        ru,
        const HelperDisconnectedException(why: HelperAbsence.withdrawn),
      ),
      ru.failureHelperWithdrawn,
    );
    expect(said(ru, 'runtime_unavailable'), ru.failureRuntimeUnavailable);
    expect(said(ru, 'request_failed'), ru.failureRequestFailed);
    expect(said(ru, 'invalid_request'), ru.failureInvalidRequest);
    expect(
      said(
        ru,
        'invalid_request',
        "A tracker is kept in a project's folder, not in the home folder or "
            'at the root of the disk.',
      ),
      startsWith('Это не папка проекта.'),
    );
    expect(
      trackerRefusalSaid(ru, const FormatException('not a list')),
      startsWith('Окно не смогло прочитать ответ helper.'),
    );
  });
}

/// What the window says of a code its words do not have.
String _fallback(AppLocalizations words) => words.localeName == 'ru'
    ? 'Helper не принял это изменение. Посмотри на задачу ещё раз и повтори.'
    : 'The helper did not take this change. Look at the task again and repeat.';
