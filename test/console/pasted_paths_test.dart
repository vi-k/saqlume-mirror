import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/console/pasted_paths.dart';

/// «почему я не могу вставить картинку, скопированную из телеграма?» (the
/// owner, 2026-11-16).
void main() {
  test('a path pastes whole, what a shell reads otherwise behind a '
      'backslash, as Terminal pastes it', () {
    expect(pastedPaths(['/tmp/a.png']), '/tmp/a.png');
    expect(
      pastedPaths([
        '/Users/me/Library/Group Containers/6N38.ru.keepcoder.Telegram/'
            'media/photo-y.jpg',
      ]),
      r'/Users/me/Library/Group\ Containers/6N38.ru.keepcoder.Telegram/'
      'media/photo-y.jpg',
    );
    expect(
      pastedPaths([
        r"/tmp/it's (a) [b] {c} $d & e;f|g<h>i*j?k!l#m~n`o\p"
            '"q',
      ]),
      r"/tmp/it\'s\ \(a\)\ \[b\]\ \{c\}\ \$d\ \&\ e\;f\|g\<h\>i\*j\?k\!l\#m\~n\`o\\p\"
      '"q',
    );
  });

  test('files go one space apart', () {
    expect(pastedPaths(['/a b', '/c']), r'/a\ b /c');
  });
}
