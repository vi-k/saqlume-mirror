import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/shared/path_cut_text.dart';

void main() {
  // A letter a unit wide.
  double measure(PathParts parts) =>
      (parts.left.length + parts.loud.length + parts.right.length).toDouble();

  String cut(String path, String loud, double width) {
    final start = path.indexOf(loud);
    final parts = pathCut(
      path,
      TextRange(start: start, end: start + loud.length),
      width,
      measure,
    );
    return '${parts.left}[${parts.loud}]${parts.right}';
  }

  test('a path that fits stays whole', () {
    expect(cut('~/development/my', 'my', 16), '~/development/[my]');
    expect(
      cut('~/development/my', 'my', double.infinity),
      '~/development/[my]',
    );
  });

  /// The owner's word of 2026-10-22: «при необходимости сократить в первую
  /// очередь сокращается часть слева от важной, во вторую - правая часть
  /// до последней части пути. минимальный вариант: важная часть и последняя
  /// папка. если и это не входит, то только важная: .../saqlume/... если
  /// и она не помещается, то сокращаем: .../saq...».
  group('one that does not', () {
    const path = '~/development/my/saqlume/lib/src/deep';

    test('loses the left of the loud folder first, down to …/', () {
      expect(
        cut(path, 'saqlume', 36),
        '…development/my/[saqlume]/lib/src/deep',
      );
      expect(cut(path, 'saqlume', 24), '…my/[saqlume]/lib/src/deep');
      expect(cut(path, 'saqlume', 22), '…/[saqlume]/lib/src/deep');
    });

    test('then the folders between it and the last', () {
      expect(cut(path, 'saqlume', 21), '…/[saqlume]/lib/s…/deep');
      expect(cut(path, 'saqlume', 16), '…/[saqlume]/…/deep');
    });

    test('then the last folder too', () {
      expect(cut(path, 'saqlume', 15), '…/[saqlume]/…');
      expect(cut(path, 'saqlume', 11), '…/[saqlume]/…');
    });

    test('then the loud folder itself', () {
      expect(cut(path, 'saqlume', 10), '…/[saqlum…]');
      expect(cut(path, 'saqlume', 6), '…/[saq…]');
      expect(cut(path, 'saqlume', 4), '…/[s…]');
    });

    test('and with room for nothing more it is … alone', () {
      expect(cut(path, 'saqlume', 3), '[…]');
      expect(cut(path, 'saqlume', 0), '[…]');
    });
  });

  test('a loud folder that is the last keeps the number after it', () {
    const path = '~/development/my 2';
    String my(double width) {
      final parts = pathCut(
        path,
        const TextRange(start: 14, end: 16),
        width,
        measure,
      );
      return '${parts.left}[${parts.loud}]${parts.right}';
    }

    expect(my(10), '…ment/[my] 2');
    expect(my(6), '…/[my] 2');
    expect(my(5), '[…]');
  });

  test('a folder next to the loud one is the last, with nothing between', () {
    expect(cut('~/development/saqlume/lib', 'saqlume', 13), '…/[saqlume]/lib');
    expect(cut('~/development/saqlume/lib', 'saqlume', 12), '…/[saqlume]/…');
  });

  test('a short left is not traded for …/', () {
    expect(cut('~/development/lib', 'development', 15), '~/[development]/…');
  });

  group('folderIn', () {
    String folder(String path, int count) {
      final range = folderIn(path, count);
      return range.textInside(path);
    }

    test('counts home as the first folder', () {
      expect(folder('~/development/my', 1), '~');
      expect(folder('~/development/my', 2), 'development');
      expect(folder('~/development/my', 3), 'my');
    });

    test('counts the root of the disk as the first folder', () {
      expect(folder('/opt/data', 2), 'opt');
      expect(folder('/opt/data', 3), 'data');
    });

    test('a folder past the end, or the root, is the whole path', () {
      expect(folder('~/development', 5), '~/development');
      expect(folder('/', 1), '/');
    });
  });
}
