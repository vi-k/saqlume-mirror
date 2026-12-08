import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/tracker/tracker_import.dart';

Map<String, Object?> _json(String text) => trackerImportFromTodo(text).toJson();

void main() {
  test('sections become epics and comments bodies', () {
    expect(
      _json(
        '# Notes\n\n'
        '- [ ] loose\n\n'
        '## Epic one\n\n'
        '- [ ] first\n\n'
        '  a comment line\n\n'
        '  second paragraph\n'
        '- [ ] second\n\n'
        '## Epic two\n\n'
        '- [ ] third\n',
      ),
      {
        'kind': 'import_todo',
        'tasks': [
          {'title': 'loose'},
        ],
        'epics': [
          {
            'title': 'Epic one',
            'tasks': [
              {'title': 'first', 'body': 'a comment line\nsecond paragraph'},
              {'title': 'second'},
            ],
          },
          {
            'title': 'Epic two',
            'tasks': [
              {'title': 'third'},
            ],
          },
        ],
      },
    );
  });

  test('nested tasks follow their parent', () {
    final import = trackerImportFromTodo(
      '## Epic\n'
      '- [ ] parent\n'
      '  - [ ] child\n'
      '    - [ ] grandchild\n'
      '- [ ] sibling\n',
    );
    expect(import.tasks, isEmpty);
    expect(import.epics.single.tasks.map((task) => task.title), [
      'parent',
      'child',
      'grandchild',
      'sibling',
    ]);
  });

  test('done tasks stay behind', () {
    final import = trackerImportFromTodo(
      '- [x] finished\n'
      '- [ ] open\n'
      '## Only done\n'
      '- [X] also finished\n',
    );
    expect(import.tasks.map((task) => task.title), ['open']);
    expect(import.epics, isEmpty, reason: 'a section with nothing to bring');
  });
}
