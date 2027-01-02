import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/window/page_pictures.dart';

// The owner's task 647: a frame on a page knows its picture drawn anew.
void main() {
  test('a picture goes by its path from the page, which moves with it', () {
    const page = '/work/task/phone.html';
    for (final (address, name) in [
      ('file:///work/task/phone.png', 'phone.png'),
      ('file:///work/task/shots/a%20b.png?v=2#x', 'shots/a b.png'),
      ('file:///work/assets/c.png', '/work/assets/c.png'),
      ('https://a.b/c.png', null),
      ('data:image/png;base64,AA', null),
      ('file:///work/task/%FF.png', null),
      ('::', null),
    ]) {
      expect(pagePictureName(address, page), name, reason: address);
    }
    expect(pagePicturePath('a b.png', page), '/work/task/a b.png');
    expect(pagePicturePath('/x/c.png', page), '/x/c.png');
  });

  test(
    'a picture is known by what it holds; one that is none by nothing',
    () async {
      final room = Directory.systemTemp.createTempSync('page_pictures');
      addTearDown(() => room.deleteSync(recursive: true));
      final file = File('${room.path}/a.png')..writeAsBytesSync([1, 2]);
      Future<String> stamp(String path) async =>
          (await pictureStamps([path])).values.single;
      final first = await stamp(file.path);
      expect(first, hasLength(64));
      file.writeAsBytesSync([1, 3]);
      final second = await stamp(file.path);
      expect(second, isNot(first));
      file.writeAsBytesSync([1, 2]);
      expect(await stamp(file.path), first);
      expect(await stamp('${room.path}/none.png'), '');
      expect(await stamp(room.path), '');
    },
  );
}
