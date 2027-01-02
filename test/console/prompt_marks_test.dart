import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/console/chosen_ways.dart';
import 'package:saqlume/console/conversation_prompt.dart';
import 'package:saqlume/console/held_sends.dart';
import 'package:saqlume/console/prompt_drafts.dart';
import 'package:saqlume/console/prompt_mark_place.dart';
import 'package:saqlume/core/model/agent_session.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/marks/marked_words.dart';

import '../support/mark_fixtures.dart';
import '../support/snapshot_fixtures.dart';

// The owner's task 647, 2027-01-02: remarks on places of a mock-up go into
// the prompt of the Conversation under the tab.
void main() {
  AgentSession session(String id) => AgentSession.fromJson(
    agentSessionJson(id: id, vendor: 'claude', conversationId: 'talk-$id'),
  );
  final field = find.byKey(const ValueKey('conversation-prompt-field'));
  final words = lookupAppLocalizations(const Locale('en'));
  final book = conversationPromptDrafts;
  late Directory room;
  late PromptDrafts drafts;
  late FocusNode keys;
  late Uint8List picture;
  late List<(String, List<String>)> sent;
  late Duration delay;

  bool take(
    String text, {
    required List<String> images,
    required void Function() onDropped,
    void Function()? onTakenBack,
    int? turn,
  }) {
    sent.add((text, images));
    return true;
  }

  TakePrompt bind() => take;

  setUp(() {
    room = Directory.systemTemp.createTempSync('prompt_marks_test');
    drafts = PromptDrafts('${room.path}/prompt-drafts');
    keys = FocusNode();
    sent = [];
    delay = heldSends.delay;
    heldSends.delay = Duration.zero;
    for (final id in ['a', 'b']) {
      chosenWays.offerPrompt(id, bind);
    }
  });
  tearDown(() {
    for (final id in ['a', 'b']) {
      chosenWays.withdrawPrompt(id, bind);
    }
    heldSends
      ..forget()
      ..delay = delay;
    keys.dispose();
    book.clear();
    room.deleteSync(recursive: true);
  });

  /// Where the remarks of the tabs of [id]'s Conversation go.
  PromptMarkPlace placeOf(String id) {
    final place = PromptMarkPlace(session(id), drafts);
    addTearDown(place.dispose);
    return place;
  }

  Future<void> show(
    WidgetTester tester, {
    String id = 'a',
    bool holds = false,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: localizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Material(
          child: Align(
            alignment: Alignment.bottomLeft,
            child: ConversationPrompt(
              session: session(id),
              focusNode: keys,
              drafts: drafts,
              holds: holds,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  String written(WidgetTester tester) =>
      tester.widget<EditableText>(find.byType(EditableText)).controller.text;

  Future<MarkRefusal?> add(WidgetTester tester, {String say = 'bigger'}) async {
    final refusal = await tester.runAsync(() async {
      picture = await pictureOf(100, 80);
      return placeOf('a').add(remarkOn(picture, words: say), words);
    });
    await tester.pump();
    return refusal;
  }

  Future<void> drawn(WidgetTester tester, String id, List<int> shows) =>
      pumpUntilDrawn(
        tester,
        () => listEquals(book['talk-$id']?.marked.firstOrNull?.shows, shows),
      );

  const line = '[Frame 1, login.png](/work/login.png)\nbigger';

  testWidgets('a remark comes under what is written, its picture over it', (
    tester,
  ) async {
    await show(tester);
    await tester.enterText(field, 'Look:');
    expect(await add(tester), isNull);
    expect(written(tester), 'Look:\n\n$line');
    final place = placeOf('a');
    expect(place.marked.single.marks.single.number, 1);
    expect(book['talk-a']!.images, [book['talk-a']!.marked.single.drawn]);

    // Wiped by hand, the frame goes; come back, it is drawn again.
    await tester.enterText(field, 'Look:');
    await drawn(tester, 'a', []);
    expect(book['talk-a']!.images, isEmpty);
    expect(place.marked.single.marks, isEmpty);
    await tester.enterText(field, line);
    await drawn(tester, 'a', [1]);
    expect(book['talk-a']!.images, hasLength(1));
  });

  // The console's tab shown, the Conversation has no field.
  testWidgets('with no field there, it waits in the draft for one', (
    tester,
  ) async {
    await tester.pumpWidget(const SizedBox());
    final place = placeOf('a');
    var rung = 0;
    place.addListener(() => rung++);
    expect(await add(tester), isNull);
    expect(rung, isPositive);
    expect(place.marked.single.marks.single.number, 1);

    await show(tester);
    expect(written(tester), line);
    expect(book['talk-a']!.images, hasLength(1));
    // The field written in, the place hears it.
    rung = 0;
    await tester.enterText(field, '/compact');
    expect(rung, isPositive);
    expect(place.refusal(), MarkRefusal.command);
  });

  testWidgets('a command kept by the last run takes none', (tester) async {
    drafts.keep('talk-a', PromptDraft.atEnd('/compact'));
    expect(placeOf('a').refusal(), MarkRefusal.command);
  });

  testWidgets('the × of its picture takes the line, not the words', (
    tester,
  ) async {
    await show(tester);
    await add(tester);
    await tester.tap(
      find.byTooltip(words.conversationPromptRemoveImage).first,
      warnIfMissed: false,
    );
    await tester.pump();
    expect(written(tester), 'bigger');
    expect(book['talk-a']!.images, isEmpty);
  });

  testWidgets('a command takes none, and the card over the field does', (
    tester,
  ) async {
    await show(tester);
    await tester.enterText(field, '/compact');
    expect(placeOf('a').refusal(), MarkRefusal.command);
    expect(await add(tester), MarkRefusal.command);
    expect(written(tester), '/compact');
    await tester.enterText(field, '');
    await show(tester, holds: true);
    expect(await add(tester), isNull);
    expect(written(tester), line);
  });

  testWidgets('sent while the frames are drawn, it goes to its own session '
      'with them, whatever the field shows by then', (tester) async {
    await show(tester);
    await add(tester);
    await add(tester, say: 'red');
    final old = book['talk-a']!.images.single;
    await tester.enterText(field, '[Frame 2, login.png](/work/login.png)\nred');
    await tester.tap(field);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(sent, isEmpty);
    expect(written(tester), isEmpty);
    await show(tester, id: 'b');
    await tester.enterText(field, 'other');
    await pumpUntilDrawn(tester, () => sent.isNotEmpty);
    final (text, images) = sent.single;
    expect(text, startsWith('[Frame 2, '));
    expect(images, hasLength(1));
    expect(images.single, isNot(old));
    expect(written(tester), 'other');
    expect(book['talk-a'], isNull);
  });

  testWidgets('Return right after a remark was added waits for it', (
    tester,
  ) async {
    await show(tester);
    await add(tester);
    final place = placeOf('a');
    await tester.runAsync(() async {
      unawaited(place.add(remarkOn(picture, words: 'red'), words));
    });
    expect(written(tester), line);
    await tester.tap(field);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(written(tester), line);
    await pumpUntilDrawn(tester, () => sent.isNotEmpty);
    await tester.pump(const Duration(seconds: 1));
    final (text, images) = sent.single;
    expect(text, '$line\n\n[Frame 2, login.png](/work/login.png)\nred');
    expect(images, hasLength(1));
    expect(written(tester), isEmpty);
    expect(book['talk-a'], isNull);
  });

  testWidgets('with no room for its picture, it comes back and says so', (
    tester,
  ) async {
    await show(tester);
    await add(tester);
    final draft = book['talk-a']!;
    book.put(
      'talk-a',
      draft.withWords(
        MarkedWords(
          text: line,
          images: [for (var i = 0; i < promptMostPictures; i++) '/p$i.png'],
          marked: [draft.marked.single.withDrawn(null, const [])],
        ),
      ),
    );
    await tester.pump();
    await tester.tap(field);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await pumpUntilDrawn(tester, () => !heldSends.holds('a'));
    await tester.pump();
    expect(sent, isEmpty);
    expect(written(tester), line);
    expect(
      find.text(words.conversationPromptTooManyPictures(promptMostPictures)),
      findsOneWidget,
    );
  });

  testWidgets('not drawn, it comes back and says why', (tester) async {
    await show(tester);
    await add(tester);
    await add(tester, say: 'red');
    File(book['talk-a']!.marked.single.clean).deleteSync();
    await tester.enterText(field, line);
    await tester.tap(field);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await pumpUntilDrawn(tester, () => !heldSends.holds('a'));
    await tester.pump();
    expect(sent, isEmpty);
    expect(written(tester), line);
    expect(find.text(words.pictureUnwritten), findsOneWidget);
  });

  testWidgets('taken back over another remark, its frames are numbered '
      'first', (tester) async {
    heldSends.delay = const Duration(seconds: 3);
    await show(tester);
    await add(tester);
    await tester.tap(field);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await add(tester, say: 'red');
    expect(written(tester), startsWith('[Frame 1, '));
    heldSends.undoAll('a');
    await tester.pump();
    expect(
      written(tester),
      '$line\n[Frame 2, login.png](/work/login.png)\nred',
    );
    await drawn(tester, 'a', [1, 2]);
    expect(book['talk-a']!.images, hasLength(1));
  });

  testWidgets('a draft whose picture was not drawn as the window quit is '
      'drawn as it opens', (tester) async {
    await show(tester);
    await add(tester);
    final draft = book['talk-a']!;
    await tester.pumpWidget(const SizedBox());
    book.clear();
    drafts.keep(
      'talk-a',
      draft.withWords(
        draft.words.withPicture(
          draft.marked.single.withDrawn(draft.images.single, const []),
        ),
      ),
    );
    await show(tester);
    await drawn(tester, 'a', [1]);
    expect(book['talk-a']!.images, isNot(draft.images));
    expect(book['talk-a']!.images, hasLength(1));
  });
}
