import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:flutter/painting.dart'
    show ImageConfiguration, ImageStreamListener;
import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/console/console_link.dart';
import 'package:saqlume/markdown/md_pictures.dart';
import 'package:saqlume/project/folder_watcher.dart';

import '../support/watched_file_harness.dart' show settleWatch, watchWait;
import 'md_picture_files.dart';

/// Task 517: the pictures of a markdown file, read and followed.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory room;
  late String dir;
  final books = <MdPictureBook>[];

  setUp(() {
    MdPictureBook.forget();
    room = Directory.systemTemp.createTempSync('saqlume-md-pictures');
    dir = room.path;
  });
  tearDown(() {
    for (final book in books) {
      book.dispose();
    }
    books.clear();
    if (room.existsSync()) room.deleteSync(recursive: true);
  });

  MdPictureBook bookOf({String? folder}) {
    final book = MdPictureBook(
      folder: folder ?? dir,
      links: ConsoleLinks(
        opener: _NoOpener(),
        home: dir,
        hostNames: const {},
        note: (_) {},
        beep: () {},
      ),
      settle: const Duration(milliseconds: 20),
      rewatch: const Duration(milliseconds: 200),
    );
    books.add(book);
    return book;
  }

  File write(String name, List<int> bytes) => File('$dir/$name')
    ..createSync(recursive: true)
    ..writeAsBytesSync(bytes);

  /// [address] once the book has read it.
  Future<MdPictureFile?> read(String address) async {
    final book = bookOf()..show({address});
    await settleWatch(() => book.reads > 0);
    return book.of(address);
  }

  test(
    'a picture is read from the folder, by the address as written',
    () async {
      write('shots/a b.png', pngOf(40, 20));
      for (final address in [
        'shots/a b.png',
        'shots/a%20b.png',
        './shots/../shots/a b.png?raw=true',
        '$dir/shots/a b.png',
        '~/shots/a b.png',
        'file://$dir/shots/a%20b.png',
      ]) {
        final file = await read(address);
        expect(file?.path, '$dir/shots/a b.png', reason: address);
        expect(file?.size, const Size(40, 20), reason: address);
      }
    },
  );

  test('a picture is as large as it says, in points', () async {
    write('shot.png', pngOf(40, 20, dpi: 144));
    final shot = await read('shot.png');
    expect(shot?.size, const Size(20, 10));
    expect(shot?.scale, 2);
    File('test/markdown/fixtures/turned.jpg').copySync('$dir/turned.jpg');
    // 48 by 16 pixels, said to be turned a quarter.
    expect((await read('turned.jpg'))?.size, const Size(16, 48));
    write(
      'a.svg',
      '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 30 12"/>'.codeUnits,
    );
    expect((await read('a.svg'))?.size, const Size(30, 12));
  });

  test('a HEIC photo is read where the system reads it', () async {
    File('test/markdown/fixtures/photo.heic').copySync('$dir/photo.heic');
    expect((await read('photo.heic'))?.size, const Size(48, 16));
  }, testOn: 'mac-os');

  test('what cannot be shown is none', () async {
    write('broken.png', pngOf(40, 20).sublist(0, 20));
    write('words.png', 'no picture'.codeUnits);
    write('empty.png', const []);
    write('no.svg', '<html></html>'.codeUnits);
    Directory('$dir/folder.png').createSync();
    final large = File('$dir/large.png')
      ..writeAsBytesSync(pngOf(40, 20))
      ..openSync(mode: FileMode.append).closeSync();
    final grown = large.openSync(mode: FileMode.append)
      ..truncateSync(mdLargestPicture + 1);
    grown.closeSync();
    for (final (name, inside) in [
      ('style.svg', '<style>.a{fill:red}</style>'),
      ('html.svg', '<foreignObject><p>a</p></foreignObject>'),
      ('outside.svg', '<image x="1" xlink:href="https://x.dev/a.png"/>'),
    ]) {
      write(
        name,
        '<svg xmlns="http://www.w3.org/2000/svg" width="9" height="9">'
                '$inside</svg>'
            .codeUnits,
      );
    }
    for (final name in [
      'broken.png', 'words.png', 'empty.png', 'no.svg', 'folder.png', //
      'large.png', 'style.svg', 'html.svg', 'outside.svg', 'missing.png',
    ]) {
      expect(await read(name), isNull, reason: name);
    }
  });

  test('an address of the net is not looked for at all', () async {
    write('a.png', pngOf(4, 4));
    final book = bookOf()
      ..show({'https://x.dev/a.png', 'data:image/png;base64,AA', '#a', ''});
    expect(book.known, isTrue, reason: 'nothing to wait for');
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(book.reads, 0);
    expect(book.watched, isEmpty);
    book.show({'https://x.dev/a.png', 'a.png'});
    await settleWatch(() => book.of('a.png') != null);
    expect(book.of('https://x.dev/a.png'), isNull);
    expect(book.watched, {dir});
  });

  test('many pictures are told of at once', () async {
    final names = {for (var i = 0; i < 12; i++) 'p$i.png'};
    for (final name in names) {
      write(name, pngOf(8, 8));
    }
    var told = 0;
    final book = bookOf();
    bool whole() => names.every((name) => book.of(name) != null);
    // The book knows a picture a moment before it tells of it.
    var toldOfAll = false;
    book
      ..addListener(() {
        told++;
        toldOfAll = whole();
      })
      ..show(names);
    expect(book.known, isFalse);
    await settleWatch(() => toldOfAll);
    expect(told, lessThanOrEqualTo(2), reason: 'a page is laid out once');
    // Read once more when the watch hears: nothing new is told.
    final before = told;
    await settleWatch(() => book.reads > names.length);
    expect(told, before);
  }, timeout: watchWait);

  test('a picture opened again has its size at once', () async {
    final file = write('a.png', pngOf(40, 20));
    await read('a.png');
    final again = bookOf()..show({'a.png'});
    expect(again.of('a.png')?.size, const Size(40, 20));
    expect(again.known, isTrue);

    // And one written over since is read again after.
    file
      ..writeAsBytesSync(pngOf(10, 60))
      ..setLastModifiedSync(DateTime(2020));
    final later = bookOf()..show({'a.png'});
    expect(later.of('a.png')?.size, const Size(40, 20));
    await settleWatch(() => later.of('a.png')?.size == const Size(10, 60));
  }, timeout: watchWait);

  group('a file followed', () {
    test('comes, is written over, goes and comes back', () async {
      final book = bookOf()..show({'shots/a%20b.png'});
      await settleWatch(() => book.reads > 0);
      expect(book.of('shots/a%20b.png'), isNull);
      // No folder of it yet: the one over it is watched.
      expect(book.watched, {dir});
      Size? size() => book.of('shots/a%20b.png')?.size;
      final file = write('shots/a b.png', pngOf(40, 20));
      await settleWatch(() => size() == const Size(40, 20));
      expect(book.watched, {'$dir/shots'});
      file.writeAsBytesSync(pngOf(50, 60));
      await settleWatch(() => size() == const Size(50, 60));
      file.deleteSync();
      await settleWatch(() => size() == null);
      write('shots/a b.png', pngOf(7, 7));
      await settleWatch(() => size() == const Size(7, 7));
      // A new file renamed over it, as an editor saves.
      write('shots/new.png', pngOf(9, 3)).renameSync('$dir/shots/a b.png');
      await settleWatch(() => size() == const Size(9, 3));
    }, timeout: watchWait);

    test('is found again when its folder went and came back', () async {
      write('shots/a.png', pngOf(40, 20));
      final book = bookOf()..show({'shots/a.png'});
      await settleWatch(() => book.of('shots/a.png') != null);
      await FolderWatcher.shared.ready('$dir/shots');
      Directory('$dir/shots').deleteSync(recursive: true);
      await settleWatch(() => book.of('shots/a.png') == null);
      write('shots/a.png', pngOf(30, 30));
      await settleWatch(
        () => book.of('shots/a.png')?.size == const Size(30, 30),
      );
    }, timeout: watchWait);

    test('no more shown is not watched', () async {
      write('a.png', pngOf(4, 4));
      write('b/b.png', pngOf(4, 4));
      final book = bookOf()..show({'a.png', 'b/b.png'});
      await settleWatch(() => book.reads > 1);
      expect(book.watched, {dir, '$dir/b'});
      book.show({'a.png'});
      expect(book.watched, {dir});
      book.show(const {});
      expect(book.watched, isEmpty);
    });
  });

  test('a picture made smaller keeps its thin strokes', () async {
    // A white stroke one pixel wide in every eight, eight times smaller.
    final recorder = PictureRecorder();
    final canvas = Canvas(recorder)..drawColor(const Color(0xFF000000), .src);
    for (var x = 3; x < 512; x += 8) {
      canvas.drawRect(
        Rect.fromLTWH(x.toDouble(), 0, 1, 64),
        Paint()..color = const Color(0xFFFFFFFF),
      );
    }
    final drawn = await recorder.endRecording().toImage(512, 64);
    final png = await drawn.toByteData(format: ImageByteFormat.png);
    File('$dir/a.png').writeAsBytesSync(png!.buffer.asUint8List());
    final book = bookOf()..show({'a.png'});
    await settleWatch(() => book.of('a.png') != null);

    final shown = Completer<Image>();
    MdPictureImage(book.of('a.png')!, across: 64)
        .resolve(ImageConfiguration.empty)
        .addListener(
          ImageStreamListener(
            (info, _) => shown.complete(info.image),
            onError: shown.completeError,
          ),
        );
    final image = await shown.future;
    expect((image.width, image.height), (64, 8));
    final pixels = (await image.toByteData())!;
    for (var x = 1; x < 63; x++) {
      expect(pixels.getUint8(4 * (4 * 64 + x)), closeTo(32, 16), reason: '$x');
    }
  }, timeout: watchWait);

  test('one that does not decode is none until it changes', () async {
    final file = write('a.png', pngOf(40, 20));
    final book = bookOf()..show({'a.png'});
    await settleWatch(() => book.of('a.png') != null);
    await book.spoiled(book.of('a.png')!);
    await settleWatch(() => book.of('a.png') == null);
    final other = bookOf()..show({'a.png'});
    expect(other.of('a.png'), isNull, reason: 'known to be spoiled');
    file.writeAsBytesSync(pngOf(41, 20));
    await settleWatch(() => book.of('a.png')?.size == const Size(41, 20));
  }, timeout: watchWait);
}

final class _NoOpener implements LinkOpener {
  @override
  Future<bool> open(Uri target) async => false;

  @override
  Future<bool> select(String path) async => false;
}
