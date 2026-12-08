import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/tracker/tracker_model.dart';

// «добавить задачам теги» (task 30 of the tracker, 2026-11-30): the window
// sends what was typed for the tags, and the helper alone makes them tags
// (`TrackerFormat.tags`), as codex's review of it asked.
void main() {
  test('the parts between commas go as typed, trimmed, none empty', () {
    expect(trackerTagsOf(' ui , Login,, UI, #db, ## x '), [
      'ui',
      'Login',
      'UI',
      '#db',
      '## x',
    ]);
    expect(trackerTagsOf(''), isEmpty);
    expect(trackerTagsOf(' , ,'), isEmpty);
  });

  test('no emoji is cut in half, a part long past a tag is cut by code '
      'points, and no more parts go than the route takes', () {
    final smile = '${'a' * 39}😀';
    expect(trackerTagsOf(smile), [smile]);
    expect(trackerTagsOf('😀' * 41), ['😀' * 41]);
    final long = trackerTagsOf('😀' * 500).single;
    expect(long.runes.length, 400);
    expect(long.runes.every((rune) => rune == 0x1F600), isTrue);
    expect(
      trackerTagsOf([for (var i = 0; i < 100; i++) 't$i'].join(',')),
      hasLength(64),
    );
  });

  test('an item reads its tags, a task without them has none', () {
    Map<String, Object?> item([Object? tags]) => {
      'number': 2,
      'folder': '2-task',
      'title': 'Task',
      'tags': ?tags,
    };
    final tagged = TrackerItem.fromJson(item(['ui', 'Pay']));
    expect(tagged.tags, ['ui', 'Pay']);
    expect(tagged.tagged('pay'), isTrue);
    expect(tagged.tagged('db'), isFalse);
    expect(TrackerItem.fromJson(item()).tags, isEmpty);
  });

  test('set_tags carries the whole list', () {
    expect(const TrackerSetTags(number: 2, tags: ['ui']).toJson(), {
      'kind': 'set_tags',
      'number': 2,
      'tags': ['ui'],
    });
  });
}
