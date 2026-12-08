import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/world/world_store.dart';

void main() {
  late Directory dir;
  late String path;
  late String plain;
  late FileWorldStore store;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('world_store_test');
    path = '${dir.path}/world/world.json.gz';
    plain = '${dir.path}/world/world.json';
    store = FileWorldStore(path, before: plain);
  });
  tearDown(() => dir.deleteSync(recursive: true));

  test('writes and reads back', () async {
    expect(await store.read(), isNull);
    await store.write({'a': 1});
    expect(await store.read(), '{"a":1}');
    await store.write({'a': 2});
    expect(await store.read(), '{"a":2}');
  });

  test('the file on disk is gzip of the JSON', () async {
    await store.write({'a': List.filled(1000, 0)});
    final bytes = File(path).readAsBytesSync();
    expect(bytes.take(2), [0x1f, 0x8b]);
    expect(bytes.length, lessThan(100));
    expect(utf8.decode(gzip.decode(bytes)), startsWith('{"a":[0,0,'));
  });

  test('the map is taken as it was when written', () async {
    final list = [1];
    final writing = store.write({'a': list});
    list[0] = 2;
    await writing;
    expect(await store.read(), '{"a":[1]}');
  });

  test('a world kept as plain JSON is read, and goes once written', () async {
    Directory('${dir.path}/world').createSync();
    File(plain).writeAsStringSync('{"old":1}');
    expect(await store.read(), '{"old":1}');
    await store.write({'new': 1});
    expect(File(plain).existsSync(), isFalse);
    expect(await store.read(), '{"new":1}');
  });

  test('survives a write cut short', () async {
    await store.write({'a': 1});
    File('$path.tmp').writeAsStringSync('{"a":');
    expect(await store.read(), '{"a":1}');
  });

  test('a file that is not gzip reads as no JSON', () async {
    await store.write({'a': 1});
    File(path).writeAsStringSync('{"a":1}');
    expect(await store.read(), '');
  });

  test('an unreadable file is set aside, not lost', () async {
    await store.write({'a': 1});
    final moved = (await store.setAside())!;
    expect(moved, endsWith('.json.gz'));
    expect(utf8.decode(gzip.decode(File(moved).readAsBytesSync())), '{"a":1}');
    expect(File(path).existsSync(), isFalse);
    expect(await store.read(), isNull);
  });

  test('an unreadable plain file is set aside as plain', () async {
    Directory('${dir.path}/world').createSync();
    File(plain).writeAsStringSync('{oops');
    final moved = (await store.setAside())!;
    expect(moved, endsWith('.json'));
    expect(File(moved).readAsStringSync(), '{oops');
    expect(await store.read(), isNull);
  });

  test('setting aside twice in a second keeps both', () async {
    await store.write({'n': 1});
    final first = (await store.setAside())!;
    await store.write({'n': 2});
    final second = (await store.setAside())!;
    expect(second, isNot(first));
    String read(String p) =>
        utf8.decode(gzip.decode(File(p).readAsBytesSync()));
    expect(read(first), '{"n":1}');
    expect(read(second), '{"n":2}');
  });

  test('a world copied aside stays where it was', () async {
    await store.write({'a': 1});
    final copy = (await store.copyAside())!;
    expect(File(copy).existsSync(), isTrue);
    expect(copy, contains('world-unreadable-'));
    expect(await store.read(), '{"a":1}');
    final second = await store.copyAside();
    expect(second, isNot(copy));
    expect(File(copy).existsSync(), isTrue);
  });

  test('with no world saved nothing is put or copied aside', () async {
    expect(await store.setAside(), isNull);
    expect(await store.copyAside(), isNull);
    expect(Directory('${dir.path}/world').existsSync(), isFalse);
  });

  test('clear leaves no world, the plain one neither', () async {
    await store.write({});
    Directory('${dir.path}/world').createSync(recursive: true);
    File(plain).writeAsStringSync('{}');
    await store.clear();
    expect(await store.read(), isNull);
    await store.clear();
  });

  test('the memory store behaves alike', () async {
    final memory = MemoryWorldStore();
    expect(await memory.read(), isNull);
    expect(await memory.setAside(), isNull);
    expect(await memory.copyAside(), isNull);
    expect(memory.copied, isNull);
    await memory.write({'x': 1});
    expect(await memory.read(), '{"x":1}');
    expect(await memory.copyAside(), 'memory-unreadable');
    expect(memory.copied, '{"x":1}');
    expect(await memory.read(), '{"x":1}');
    expect(await memory.setAside(), 'memory-unreadable');
    expect(await memory.read(), isNull);
    await memory.write({'y': 1});
    await memory.clear();
    expect(await memory.read(), isNull);
  });

  test('worldPath lies in Application Support', () {
    expect(
      worldPath({'HOME': '/Users/x'}),
      '/Users/x/Library/Application Support/Saqlume/world/world.json.gz',
    );
    expect(
      plainWorldPath({'HOME': '/Users/x'}),
      '/Users/x/Library/Application Support/Saqlume/world/world.json',
    );
  });
}
