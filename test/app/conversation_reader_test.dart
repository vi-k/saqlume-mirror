import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/app/conversation_reader.dart';
import 'package:saqlume/core/model/conversation.dart';

/// «не слишком ли маленькое ограничение в 1000?» (the owner, 2026-11-26):
/// the window keeps what it read of a conversation and asks the helper for
/// the entries after it.
void main() {
  Map<String, Object?> entry(int index) => {
    'kind': 'answer',
    'text': '$index',
    'at': '2026-11-26T10:00:00Z',
  };
  List<String> texts(List<ConversationEntry>? entries) => [
    for (final entry in entries!) entry.text,
  ];

  late List<Map<String, Object?>> asked;
  late List<Object> answers;
  ConversationReader reader() {
    asked = [];
    answers = [];
    return ConversationReader((payload) async {
      asked.add(payload);
      final answer = answers.removeAt(0);
      if (answer is Map<String, Object?>) return answer;
      throw answer;
    });
  }

  Map<String, Object?> slice(
    List<int> indices, {
    String run = 'r1',
    required int from,
    int dropped = 0,
  }) => {
    'key': 'claude:a',
    'run': run,
    'from': from,
    'dropped': dropped,
    'entries': [for (final index in indices) entry(index)],
  };

  // A window older than a kind of entry asked again for what it had, and
  // showed it twice (the codex review of task 130, 2026-12-06).
  test('goes on after an entry of a kind it cannot name, and shows each '
      'once', () async {
    final read = reader();
    answers.add({
      ...slice([0], from: 0),
      'entries': [
        entry(0),
        {'kind': 'unheard', 'text': 'x', 'at': '2026-11-26T10:00:00Z'},
        entry(2),
      ],
    });
    final known = await read.read('claude:a');
    expect(texts(known), ['0', '2']);
    expect(known!.last.place, 2, reason: 'the one left out has a number too');
    answers.add(slice([3], from: 3));
    expect(texts(await read.read('claude:a')), ['0', '2', '3']);
    expect(asked.last, {'key': 'claude:a', 'since': 3, 'run': 'r1'});
  });

  test('asks for the entries after the ones it read', () async {
    final read = reader();
    answers.add(slice([0, 1], from: 0));
    expect(texts(await read.read('claude:a')), ['0', '1']);
    expect(asked.last, {'key': 'claude:a'});

    answers.add(slice([2], from: 2));
    expect(texts(await read.read('claude:a')), ['0', '1', '2']);
    expect(asked.last, {'key': 'claude:a', 'since': 2, 'run': 'r1'});

    answers.add(slice([], from: 3));
    expect(texts(await read.read('claude:a')), ['0', '1', '2']);
    expect(asked.last, {'key': 'claude:a', 'since': 3, 'run': 'r1'});
  });

  test(
    'lets go of the entries gone past the helper\'s most, many at once',
    () async {
      final read = reader();
      final first = [for (var index = 0; index < 100; index++) index];
      answers.add(slice(first, from: 0));
      await read.read('claude:a');
      // One gone: kept, every entry in its place.
      answers.add(slice([100], from: 100, dropped: 1));
      final one = await read.read('claude:a');
      expect(one, hasLength(101));
      expect(one!.first.text, '0');
      expect(one.last.place, 100);
      // Many gone: let go of.
      final more = [for (var index = 101; index < 171; index++) index];
      answers.add(slice(more, from: 101, dropped: 71));
      final many = await read.read('claude:a');
      expect(texts(many).first, '71');
      expect(texts(many).last, '170');
      expect(many, hasLength(100));
      expect(many!.first.place, 71, reason: 'counted from the very first');
      // Behind the gone ones, the helper answers what it keeps.
      answers.add(slice([500, 501], from: 500, dropped: 500));
      expect(texts(await read.read('claude:a')), ['500', '501']);
      expect(asked.last['since'], 171);
    },
  );

  test('reads a long conversation page after page in one read', () async {
    // Answered whole, a long conversation went past the line the window
    // takes from the helper, and History stood empty (2026-11-26).
    final read = reader();
    answers
      ..add({
        ...slice([0, 1], from: 0),
        'more': true,
      })
      ..add({
        ...slice([2, 3], from: 2),
        'more': true,
      })
      ..add(slice([4], from: 4));
    expect(texts(await read.read('claude:a')), ['0', '1', '2', '3', '4']);
    expect(asked, [
      {'key': 'claude:a'},
      {'key': 'claude:a', 'since': 2, 'run': 'r1'},
      {'key': 'claude:a', 'since': 4, 'run': 'r1'},
    ]);

    // A page that fails keeps what came before it, and the next read goes
    // on from there.
    answers
      ..add({
        ...slice([5], from: 5),
        'more': true,
      })
      ..add(StateError('gone'));
    expect(await read.read('claude:a'), isNull);
    answers.add(slice([6], from: 6));
    expect(texts(await read.read('claude:a')), [
      for (var index = 0; index <= 6; index++) '$index',
    ]);
    expect(asked.last, {'key': 'claude:a', 'since': 6, 'run': 'r1'});

    // A page with nothing in it ends the read, whatever it says.
    answers.add({...slice([], from: 7), 'more': true});
    expect(await read.read('claude:a'), hasLength(7));
  });

  test('another run, or a whole answer, is read anew', () async {
    final read = reader();
    answers.add(slice([0, 1], from: 0));
    await read.read('claude:a');
    answers.add(slice([0], run: 'r2', from: 0));
    expect(texts(await read.read('claude:a')), ['0']);
    answers.add(slice([0, 1, 2], run: 'r2', from: 0));
    expect(texts(await read.read('claude:a')), ['0', '1', '2']);
    expect(asked.last, {'key': 'claude:a', 'since': 1, 'run': 'r2'});
  });

  test('two reads at once read the same entries once', () async {
    final read = reader();
    answers.add(slice([0, 1], from: 0));
    await read.read('claude:a');
    answers
      ..add(slice([2], from: 2))
      ..add(slice([2, 3], from: 2));
    final first = read.read('claude:a');
    final second = read.read('claude:a');
    expect(texts(await first), ['0', '1', '2']);
    expect(texts(await second), ['0', '1', '2', '3']);
    answers.add(slice([], from: 4));
    expect(texts(await read.read('claude:a')), ['0', '1', '2', '3']);
    expect(asked.last['since'], 4);
  });

  test('an older helper is read whole each time', () async {
    final read = reader();
    final whole = {
      'key': 'claude:a',
      'entries': [entry(0), entry(1)],
    };
    answers
      ..add(whole)
      ..add(whole);
    expect(texts(await read.read('claude:a')), ['0', '1']);
    expect(texts(await read.read('claude:a')), ['0', '1']);
    expect(asked, [
      {'key': 'claude:a'},
      {'key': 'claude:a'},
    ]);
  });

  test('a helper that could not say is null, and the read kept', () async {
    final read = reader();
    answers
      ..add(slice([0], from: 0))
      ..add(StateError('gone'));
    await read.read('claude:a');
    expect(await read.read('claude:a'), isNull);
    answers.add(slice([1], from: 1));
    expect(texts(await read.read('claude:a')), ['0', '1']);
  });

  test('keeps the conversations read last', () async {
    final read = ConversationReader((payload) async {
      return {
        'key': payload['key'],
        'run': 'r',
        'from': payload['since'] ?? 0,
        'dropped': 0,
        'entries': [if (payload['since'] == null) entry(0)],
      };
    }, most: 2);
    await read.read('a');
    await read.read('b');
    expect(texts(await read.read('a')), ['0']);
    await read.read('c');
    // b went, the one read longest ago.
    expect(texts(await read.read('b')), ['0']);
  });

  // Task 405: codex's pictures come in an entry of their own, read after
  // their prompt, which names it by its place.
  group('the pictures of a prompt', () {
    Map<String, Object?> prompt(String text, {List<Object?>? pictures}) => {
      'kind': 'prompt',
      'text': text,
      'at': '2026-12-21T10:00:00Z',
      'pictures': ?pictures,
    };
    Map<String, Object?> put(int of, List<Object?> pictures) => {
      'kind': 'pictures',
      'text': '',
      'at': '2026-12-21T10:00:01Z',
      'of': of,
      'pictures': pictures,
    };
    List<List<String>> pictures(List<ConversationEntry>? entries) => [
      for (final entry in entries!) entry.pictures,
    ];

    test(
      'a prompt keeps its own; paths that are not whole are left out',
      () async {
        final read = reader();
        answers.add({
          ...slice([], from: 0),
          'entries': [
            prompt('вот', pictures: ['/a/1.png', 'b.png', 7]),
            prompt('ещё'),
          ],
        });
        expect(pictures(await read.read('claude:a')), [
          ['/a/1.png'],
          <String>[],
        ]);
      },
    );

    test('are put to the prompt they name, read on the next page', () async {
      final read = reader();
      answers.add({
        ...slice([], from: 0),
        'entries': [prompt('раз'), entry(1), prompt('два')],
      });
      expect(pictures(await read.read('codex:a')), [
        <String>[],
        <String>[],
        <String>[],
      ]);
      answers.add({
        ...slice([], from: 3),
        'entries': [
          put(2, ['/p/2.png']),
          put(0, ['/p/0.png']),
          put(1, ['/p/answer.png']),
        ],
      });
      final read2 = await read.read('codex:a');
      expect(texts(read2), [
        'раз',
        '1',
        'два',
      ], reason: 'an entry of pictures is shown as none');
      expect(pictures(read2), [
        ['/p/0.png'],
        <String>[],
        ['/p/2.png'],
      ]);
      // Read on, they stay put.
      answers.add(slice([5], from: 6));
      expect(pictures(await read.read('codex:a')), [
        ['/p/0.png'],
        <String>[],
        ['/p/2.png'],
        <String>[],
      ]);
    });

    test('naming a prompt gone past the most show nothing', () async {
      final read = reader();
      answers.add({
        ...slice([], from: 100, dropped: 100),
        'entries': [
          prompt('раз'),
          put(99, ['/p/x.png']),
        ],
      });
      expect(pictures(await read.read('codex:a')), [<String>[]]);
    });

    test('are no part of what the entry is', () {
      final at = DateTime.utc(2026, 12, 21);
      const words = ConversationEntryKind.prompt;
      final bare = ConversationEntry(kind: words, text: 'вот', at: at);
      expect(bare.withPictures(['/p.png']), bare);
      expect(bare.withPictures(['/p.png']).hashCode, bare.hashCode);
    });
  });
}
