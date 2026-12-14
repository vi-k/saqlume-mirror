import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/app/dashboard_section.dart';
import 'package:saqlume/window/recent_stops.dart';

/// Control-Tab's order, as ⌘Tab orders the apps: the owner chose «Недавние»
/// on 2026-10-24.
void main() {
  const a = ConsoleStop('aaaaaaaa');
  const b = ConsoleStop('bbbbbbbb');
  const t = TerminalStop('t1');
  const open = <CentreStop>[a, b, t];

  test('one press goes back to the stop shown before', () {
    final recent = RecentStops()
      ..shown(a)
      ..shown(t)
      ..shown(b);

    expect(recent.step(open: open, current: b), t);
    recent.settle(t);
    // And the next press goes back again, to where the first one left.
    expect(recent.step(open: open, current: t), b);
    recent.settle(b);
  });

  test('presses while Control is held go further back, Shift comes '
      'forward, and letting go makes the last the latest', () {
    final recent = RecentStops()
      ..shown(a)
      ..shown(t)
      ..shown(b);

    expect(recent.step(open: open, current: b), t);
    // The centre showing it says nothing while the round is on.
    recent.shown(t);
    expect(recent.step(open: open, current: t), a);
    expect(
      recent.step(open: open, current: a),
      b,
      reason: 'round again',
    );
    expect(recent.step(open: open, current: b, back: true), a);
    expect(recent.turning, isTrue);
    recent.settle(a);
    expect(recent.turning, isFalse);

    expect(recent.step(open: open, current: a), b);
  });

  test('a stop never shown comes after the shown ones, and a closed one is '
      'forgotten', () {
    final recent = RecentStops()
      ..shown(b)
      ..shown(t);

    expect(recent.step(open: open, current: t), b);
    expect(recent.step(open: open, current: b), a);
    recent.settle(a);

    expect(recent.step(open: const [a, t], current: a), t);
  });

  test('over a page the first press goes to the latest stop', () {
    final recent = RecentStops()
      ..shown(a)
      ..shown(b);

    expect(recent.step(open: open, current: null), b);
    expect(recent.step(open: open, current: b), a);
  });

  test('pages are stops as consoles are: a tracker item and a section '
      '(task 166)', () {
    const item = ItemStop('tracker:/p#12');
    const settings = SectionStop(DashboardSection.settings);
    final recent = RecentStops()
      ..shown(a)
      ..shown(item)
      ..shown(settings)
      ..shown(b);

    expect(recent.order, [b, settings, item, a]);
    final pages = [a, b, item, settings];
    expect(recent.step(open: pages, current: b), settings);
    expect(recent.step(open: pages, current: settings), item);
    recent.settle(item);
    expect(recent.order, [item, b, settings, a]);
    expect(const ItemStop('tracker:/p#12'), item);
    expect(const SectionStop(DashboardSection.settings), settings);
    expect(item == const ItemStop('tracker:/p#13'), isFalse);
    // A project's page by its folder (task 41).
    expect(const ProjectStop('~/dev/app'), const ProjectStop('~/dev/app'));
    expect(
      const ProjectStop('~/dev/app') == const ProjectStop('~/dev/web'),
      isFalse,
    );
  });

  test('the round in hand says its order and where the centre stands in '
      'it', () {
    final recent = RecentStops()
      ..shown(a)
      ..shown(t)
      ..shown(b);

    expect(recent.round, isNull);
    recent.step(open: open, current: b);
    expect(recent.round, [b, t, a]);
    expect(recent.at, 1);
    recent.step(open: open, current: t);
    expect(recent.at, 2);
    recent.settle(a);
    expect(recent.round, isNull);
  });

  test('Esc ends a round where it began, the order as before it', () {
    final recent = RecentStops()
      ..shown(a)
      ..shown(t)
      ..shown(b);

    recent
      ..step(open: open, current: b)
      ..step(open: open, current: t);
    expect(recent.cancel(), b);
    expect(recent.turning, isFalse);
    expect(recent.order, [b, t, a]);
    // A round begun over no stop goes back to none.
    recent.step(open: open, current: null);
    expect(recent.cancel(), isNull);
    expect(recent.order, [b, t, a]);
    // And with no round on, Esc is nothing.
    expect(recent.cancel(), isNull);
  });

  // The review of task 166: what closed stayed in the round until the next
  // one, and in the order until a round began.
  test('what closes leaves the order and the round at once, the round '
      'staying on the stop it stood on', () {
    final recent = RecentStops()
      ..shown(a)
      ..shown(t)
      ..shown(b);
    expect(recent.keep([a, b]), isFalse, reason: 'no round on');
    expect(recent.order, [b, a]);

    final recent2 = RecentStops()
      ..shown(a)
      ..shown(t)
      ..shown(b);
    recent2.step(open: open, current: b);
    expect(recent2.round, [b, t, a]);
    expect(recent2.at, 1);
    // A stop it does not stand on closes: it stays on t.
    expect(recent2.keep([b, t], current: t), isTrue);
    expect(recent2.round, [b, t]);
    expect(recent2.at, 1);
    expect(recent2.keep([b, t], current: t), isFalse, reason: 'nothing new');
    // The one it stands on closes: on the stop the centre went to.
    expect(recent2.keep([b], current: b), isTrue);
    expect(recent2.round, [b]);
    expect(recent2.at, 0);
    // The one it began on closes: Esc goes back to none.
    expect(recent2.keep([], current: null), isTrue);
    expect(recent2.at, -1);
    expect(recent2.cancel(), isNull);
  });

  // The second review of task 166: told of a closing while the centre
  // still showed what closed, the round stood on no stop, and the centre's
  // move after it changed nothing.
  test('a round told of a closing before the centre moved takes the stop '
      'the centre went to', () {
    final recent = RecentStops()
      ..shown(a)
      ..shown(t)
      ..shown(b);
    recent.step(open: open, current: b);
    expect(recent.round, [b, t, a]);
    expect(recent.at, 1);
    expect(recent.keep([b, a], current: t), isTrue);
    expect(recent.at, -1);
    expect(recent.keep([b, a], current: a), isTrue);
    expect(recent.at, 1);
    expect(recent.step(open: [b, a], current: a, back: true), b);
  });

  // The third review of task 166: a round that passed a stop by, a session
  // the owner did not watch for a while, took it out of the order too, and
  // the next round after he watched it again went past its place.
  test('a stop a round passes by keeps its place in the order', () {
    final recent = RecentStops()
      ..shown(a)
      ..shown(t)
      ..shown(b);
    expect(recent.step(open: [b, a], standing: [b, t, a], current: b), a);
    expect(recent.round, [b, a]);
    expect(recent.order, [b, t, a]);
    expect(recent.cancel(), b);
    expect(recent.step(open: [b, t, a], current: b), t);
  });

  test('a stop no longer walked leaves the round on and keeps its place in '
      'the order', () {
    final recent = RecentStops()
      ..shown(a)
      ..shown(t)
      ..shown(b);
    recent.step(open: [b, t, a], current: b);
    expect(recent.keep([b, t, a], walked: [b, a], current: t), isTrue);
    expect(recent.round, [b, a]);
    expect(recent.order, [b, t, a]);
  });

  // The fourth review of task 166: where a round began was forgotten once
  // the round stopped walking it, a session unwatched for a moment, and Esc
  // went back nowhere.
  test('Esc goes back where the round began while the window has it', () {
    final recent = RecentStops()
      ..shown(a)
      ..shown(t)
      ..shown(b);
    expect(recent.step(open: [b, t, a], current: b), t);
    expect(recent.keep([b, t, a], walked: [t, a], current: t), isTrue);
    expect(recent.round, [t, a]);
    expect(recent.cancel(), b);
  });

  test('a round begun over a stop it passes by goes back there on Esc', () {
    final recent = RecentStops()
      ..shown(a)
      ..shown(t)
      ..shown(b);
    expect(recent.step(open: [t, a], standing: [b, t, a], current: b), t);
    expect(recent.cancel(), b);
  });

  test('where the round began closed, Esc goes back nowhere', () {
    final recent = RecentStops()
      ..shown(a)
      ..shown(t)
      ..shown(b);
    expect(recent.step(open: [t, a], standing: [b, t, a], current: b), t);
    recent.keep([t, a], current: t);
    expect(recent.cancel(), isNull);
  });

  test('with nothing else open a press goes nowhere', () {
    final recent = RecentStops()..shown(a);

    expect(recent.step(open: const [a], current: a), isNull);
    recent.settle(a);
    expect(recent.step(open: const [], current: null), isNull);
  });
  // Task 238, requirement 9: a page closed leaves the stack.
  group('a stop forgotten', () {
    test('outside a round leaves the order', () {
      final recent = RecentStops()
        ..shown(a)
        ..shown(t)
        ..shown(b);
      recent.forget(t);
      expect(recent.order, [b, a]);
      expect(recent.step(open: open, current: b), a);
    });

    test('in the middle of a round leaves it, which keeps its place', () {
      final recent = RecentStops()
        ..shown(a)
        ..shown(t)
        ..shown(b);
      expect(recent.step(open: open, current: b), t);
      expect(recent.step(open: open, current: t), a);
      // The round walks b, t, a and stands on a.
      recent.forget(t);
      expect(recent.round, [b, a]);
      expect(recent.at, 1);
      expect(recent.order, [b, a]);
      expect(recent.step(open: const [a, b], current: a), b);
    });

    test('the stop shown in a round, forgotten, leaves it on none', () {
      final recent = RecentStops()
        ..shown(a)
        ..shown(t)
        ..shown(b);
      expect(recent.step(open: open, current: b), t);
      recent.forget(t);
      expect(recent.round, [b, a]);
      expect(recent.at, -1);
    });

    test('the stop a round began on, forgotten, is not where Esc goes', () {
      final recent = RecentStops()
        ..shown(a)
        ..shown(b);
      expect(recent.step(open: open, current: b), a);
      recent.forget(b);
      expect(recent.cancel(), isNull);
    });

    // Task 238, requirement 9: «Страница вместе с открытыми на ней
    // вкладками уходит из стека Ctrl-Tab».
    test('takes every tab of its place with it, in a round too', () {
      const page = ItemStop('tracker:/p#1');
      final file = page.withTab('/p/notes.md');
      final recent = RecentStops()
        ..shown(a)
        ..shown(page)
        ..shown(file)
        ..shown(b);
      final open = <CentreStop>[a, b, page, file];
      expect(recent.step(open: open, current: b), file);
      expect(recent.step(open: open, current: file), page);
      expect(recent.step(open: open, current: page), a);
      recent.forget(page.withTab('/p/other.md'));
      expect(recent.round, [b, a]);
      expect(recent.at, 1, reason: 'still on a');
      expect(recent.order, [b, a]);
    });
  });

  /// Task 293: «между вкладками на одной странице переключаться по Ctrl-Tab
  /// нельзя. надо сделать».
  group('tabs', () {
    test('of one place are stops of their own, each in its turn', () {
      final console = a.withTab(conversationTab);
      final file = a.withTab('/p/notes.md');
      expect(console, isNot(a));
      expect(file.place, a);
      expect(file.samePlace(console), isTrue);
      expect(file.samePlace(b), isFalse);
      final recent = RecentStops()
        ..shown(a)
        ..shown(b)
        ..shown(file);
      final open = <CentreStop>[a, console, file, b];
      // Back to b, then a on its own tab, then its Conversation never shown.
      expect(recent.step(open: open, current: file), b);
      expect(recent.step(open: open, current: b), a);
      expect(recent.step(open: open, current: a), console);
      recent.settle(console);
      expect(recent.order.first, console);
    });

    test('a page and its tab are told apart in the order', () {
      const settings = SectionStop(DashboardSection.settings);
      final file = settings.withTab('/p/workflow.md');
      final recent = RecentStops()
        ..shown(settings)
        ..shown(file);
      expect(recent.order, [file, settings]);
      expect(recent.step(open: [settings, file], current: file), settings);
    });
  });

  // Task 234, requirement 7: a tab moved to another place keeps its turn
  // there, and the order has it once.
  test('a stop moved keeps its turn, and stands once', () {
    const tab = 'tracker:/p#13';
    const from = ConsoleStop('aaaaaaaa', tab: tab);
    const to = ItemStop('tracker:/p#10', tab: tab);
    final recent = RecentStops()
      ..shown(t)
      ..shown(from)
      ..shown(b);
    recent.moved(from, to);
    expect(recent.order, [b, to, t]);

    // The new place shown more recently than the old: the newer turn
    // stays, the old one goes.
    final again = RecentStops()
      ..shown(from)
      ..shown(to)
      ..shown(b);
    again.moved(from, to);
    expect(again.order, [b, to]);

    // The old shown more recently: it takes the new one's turn.
    final later = RecentStops()
      ..shown(to)
      ..shown(t)
      ..shown(from);
    later.moved(from, to);
    expect(later.order, [to, t]);
  });
}
