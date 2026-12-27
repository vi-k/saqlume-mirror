import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/project/text_bytes.dart';

void main() {
  test('the mark and the CRLF breaks are read off the text', () {
    final read = readTextBytes([0xEF, 0xBB, 0xBF, ...utf8.encode('a\r\nb')])!;
    expect((read.bom, read.crlf, read.text), (true, true, 'a\nb'));
    final plain = readTextBytes(utf8.encode('a\nb'))!;
    expect((plain.bom, plain.crlf, plain.text), (false, false, 'a\nb'));
  });

  test('a file of mixed breaks keeps them', () {
    final read = readTextBytes(utf8.encode('a\r\nb\nc\r\n'))!;
    expect((read.crlf, read.text), (false, 'a\r\nb\nc\r\n'));
  });

  test('a lone carriage return is ordinary text', () {
    final read = readTextBytes(utf8.encode('a\rb\r\nc\r\n'))!;
    expect((read.crlf, read.text), (true, 'a\rb\nc\n'));
  });

  test('not utf-8 reads as nothing', () {
    expect(readTextBytes([0xC3, 0x28]), isNull);
  });
}
