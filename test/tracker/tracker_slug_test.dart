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

  // Task 424: the window shows a new type's key before the helper makes
  // it, and Swift reads a string by its characters, a letter and its mark
  // one: a decomposed «й» is the «й», an «é» a dash, as composed.
  test('a letter with its mark is one character, as Swift reads it', () {
    expect(trackerSlug('Мои\u0306 тип'), 'moy-tip');
    expect(trackerSlug('Ёжик'), trackerSlug('Е\u0308жик'));
    expect(trackerSlug('Cafe\u0301 bar'), 'caf-bar');
    expect(trackerSlug('Café bar'), 'caf-bar');
    expect(trackerSlug('İ x'), 'x');
  });

  test('the name of a folder after its number', () {
    expect(trackerSlugOf('13-feed-images'), 'feed-images');
    expect(trackerSlugOf('3-epic/14-feed'), 'feed');
    expect(trackerSlugOf('13'), '');
    expect(trackerSlugOf('3-epic/14'), '');
  });
}
