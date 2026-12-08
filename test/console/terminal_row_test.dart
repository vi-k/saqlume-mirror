import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/console/terminal_row.dart';

TerminalRow _row(String id, String folder, [int? number]) => (
  id: id,
  name: number == null ? folder : '$folder $number',
  folder: folder,
  running: null,
  asleep: false,
  facts: null,
);

List<String> _names(Iterable<TerminalRow> rows) => [
  for (final row in inFolderOrder(rows)) row.name,
];

void main() {
  /// The owner's word of 2026-10-23: «сортируй терминалы в Терминалах
  /// по алфавиту и номеру, с учётом разделителей, так, чтобы /a-b не оказался
  /// раньше /a/b, и чтобы /a был выше /a/b».
  test('a folder stands above the folders in it, and they above its '
      'neighbours', () {
    expect(
      _names([
        _row('t1', '/a-b'),
        _row('t2', '/a/b'),
        _row('t3', '/a'),
        _row('t4', '/a/b/c'),
        _row('t5', '/'),
      ]),
      ['/', '/a', '/a/b', '/a/b/c', '/a-b'],
    );
  });

  test('by the alphabet whatever the case, and a number by its value', () {
    expect(
      _names([
        _row('t1', '~/d/app10'),
        _row('t2', '~/d/Beta'),
        _row('t3', '~/d/app9'),
        _row('t4', '~/d/alpha'),
      ]),
      ['~/d/alpha', '~/d/app9', '~/d/app10', '~/d/Beta'],
    );
  });

  test('two in one folder by their number', () {
    expect(
      _names([
        _row('t1', '~/d/my', 10),
        _row('t2', '~/d/my', 2),
        _row('t3', '~/d/my/x'),
        _row('t4', '~/d/my'),
      ]),
      ['~/d/my', '~/d/my 2', '~/d/my 10', '~/d/my/x'],
    );
  });

  test('home first, the folders outside it after', () {
    expect(
      _names([_row('t1', '/opt/x'), _row('t2', '~/d'), _row('t3', '~')]),
      ['~', '~/d', '/opt/x'],
    );
  });
}
