import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/window/shown_project.dart';

void main() {
  late ShownProject shown;
  late int news;

  setUp(() {
    news = 0;
    shown = ShownProject()..addListener(() => news++);
    addTearDown(shown.dispose);
  });

  test('another project is news, the same one again is not', () {
    expect(shown.project, isNull);
    shown.show('/p');
    expect(shown.project, '/p');
    shown.show('/p');
    expect(news, 1);
    shown.show('/q');
    expect(shown.project, '/q');
    expect(news, 2);
  });

  test("the shown console's folder and job, for the Git block", () {
    shown.show('/p', folder: '/p/.claude/worktrees/w', job: 'a1b2c3d4');
    expect(shown.folder, '/p/.claude/worktrees/w');
    expect(shown.job, 'a1b2c3d4');
    shown.show('/p', folder: '/p', job: 'a1b2c3d4');
    expect(shown.folder, '/p');
    expect(news, 2, reason: 'another folder of the same project is news');
    shown.show(null, folder: '/p', job: 'a1b2c3d4');
    expect(shown.folder, isNull);
    expect(shown.job, isNull, reason: 'no session, no folder of one');
  });

  /// The owner's word of 2026-10-30, «ToDo должен показывать только
  /// из открытой сессии».
  test('no session shown is no project, and takes no task', () {
    final sent = <String>[];
    bool send(String task, {required bool send, void Function()? onDropped}) {
      sent.add(task);
      return true;
    }

    shown.show('/p', send: send);
    shown.send!('task', send: true);
    expect(sent, ['task']);
    expect(news, 1);

    shown.show(null, send: send);
    expect(shown.project, isNull);
    expect(shown.send, isNull, reason: 'no session to send to');
    expect(news, 2);
    shown.show(null);
    expect(news, 2, reason: 'none again is no news');
  });
}
