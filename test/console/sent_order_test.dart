import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/console/conversation_view.dart' show withSent;
import 'package:saqlume/core/model/conversation.dart';

/// Where the prompts the window sent stand on the page while the
/// conversation has not brought them (tasks 99 and 318).
void main() {
  final start = DateTime.utc(2026, 12, 14, 10, 34, 40);
  ConversationEntry entry(ConversationEntryKind kind, String text, int s) =>
      ConversationEntry(
        kind: kind,
        text: text,
        at: start.add(Duration(seconds: s)),
      );
  List<String> texts(List<ConversationEntry> all) => [
    for (final each in all) each.text,
  ];

  // «моё сообщение встало выше /compact» (the owner, 2026-12-14).
  test('a command stands above the prompt sent after it, brought', () {
    final given = [
      entry(ConversationEntryKind.answer, 'before', -60),
      entry(ConversationEntryKind.prompt, 'hi', 20),
      entry(ConversationEntryKind.answer, 'hello', 32),
    ];
    final compact = entry(ConversationEntryKind.prompt, '/compact', 0);
    expect(texts(withSent(given, [compact])), [
      'before',
      '/compact',
      'hi',
      'hello',
    ]);
  });

  test('one sent while the agent answers stands last', () {
    final given = [
      entry(ConversationEntryKind.prompt, 'go', -10),
      entry(ConversationEntryKind.answer, 'working on it', 5),
    ];
    final queued = entry(ConversationEntryKind.prompt, 'and this', 0);
    expect(texts(withSent(given, [queued])), [
      'go',
      'working on it',
      'and this',
    ]);
  });

  test('several keep their order', () {
    final given = [entry(ConversationEntryKind.prompt, 'hi', 20)];
    expect(
      texts(
        withSent(given, [
          entry(ConversationEntryKind.prompt, '/compact', 0),
          entry(ConversationEntryKind.prompt, '/context', 1),
          entry(ConversationEntryKind.prompt, 'later', 30),
        ]),
      ),
      ['/compact', '/context', 'hi', 'later'],
    );
  });
}
