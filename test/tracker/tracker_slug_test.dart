import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/tracker/tracker_slug.dart';

// The cases of the helper's TrackerSlugTests, word for word: the window
// offers the name the helper would give.
void main() {
  test('transliterates and collapses', () {
    expect(
      trackerSlug('Лента задачи с картинками'),
      'lenta-zadachi-s-kartinkami',
    );
    expect(trackerSlug('Cmd-F в консоли!'), 'cmd-f-v-konsoli');
    expect(trackerSlug('Щука съела ёжика'), 'shchuka-sela-ezhika');
    expect(trackerSlug('   '), '');
  });

  test('cuts at a word boundary within forty', () {
    final slug = trackerSlug('слово ' * 20);
    expect(slug.length, lessThanOrEqualTo(40));
    expect(slug.endsWith('-'), isFalse);
    expect(slug, '${'slovo-' * 5}slovo');
    expect(trackerSlug('я' * 50).length, 40);
  });

  test('the name of a folder after its number', () {
    expect(trackerSlugOf('13-feed-images'), 'feed-images');
    expect(trackerSlugOf('3-epic/14-feed'), 'feed');
    expect(trackerSlugOf('13'), '');
    expect(trackerSlugOf('3-epic/14'), '');
  });
}
