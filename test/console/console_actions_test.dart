import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/console/chosen_ways.dart';
import 'package:saqlume/console/console_link.dart';
import 'package:saqlume/console/conversation_prompt.dart';
import 'package:saqlume/console/held_sends.dart';
import 'package:saqlume/console/picker_card.dart';
import 'package:saqlume/core/model/agent_session.dart';
import 'package:saqlume/core/model/pending_picker.dart';
import 'package:saqlume/l10n/app_localizations.dart';

import '../support/action_log_heard.dart';
import '../support/snapshot_fixtures.dart';
import '../support/window_consoles.dart';

/// What the Conversation writes into the journal of the owner's actions (task
/// 356): that a prompt was sent and a question answered, never with what.
void main() {
  const row = 'process-claude-501-60-100';
  const conversation = '7bf3895b-e015-4724-af20-a6c2b541054f';

  Future<void> show(WidgetTester tester, Widget child) async {
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: localizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Material(
          child: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(width: 600, child: child),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  List<Map<String, Object?>> plain(List<Map<String, Object?>> said) => [
    for (final line in said) {...line}..remove('timestamp'),
  ];

  testWidgets('a prompt sent is that alone: nothing while it is typed, and '
      'no word of it', (tester) async {
    final session = AgentSession.fromJson({
      ...agentSessionJson(
        id: row,
        vendor: 'claude',
        conversationId: conversation,
      ),
      'conversation': {'key': 'claude:$conversation', 'length': 1},
    });
    bool take(
      String text, {
      required List<String> images,
      required void Function() onDropped,
      void Function()? onTakenBack,
      int? turn,
    }) => true;
    TakePrompt bind() => take;
    final bound = bind;
    chosenWays.offerPrompt(row, bound);
    final keys = FocusNode();
    addTearDown(() {
      heldSends.forget();
      chosenWays.withdrawPrompt(row, bound);
      conversationPromptDrafts.clear();
      keys.dispose();
    });
    final said = actionsHeard();
    await show(tester, ConversationPrompt(session: session, focusNode: keys));
    keys.requestFocus();
    await tester.enterText(
      find.byKey(const ValueKey('conversation-prompt-field')),
      'secret words',
    );
    await tester.pump();
    expect(said, isEmpty);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter, platform: 'macos');
    await tester.pump();
    expect(plain(said), [
      {
        'event': 'prompt_send',
        'agent': 'claude',
        'session_id': conversation,
        'row_id': row,
        'count': 0,
      },
    ]);
  });

  testWidgets('a question answered is told by the place of the option', (
    tester,
  ) async {
    final said = actionsHeard();
    await show(
      tester,
      PickerCard(
        picker: PendingPicker(
          id: 'p1',
          sessionId: row,
          since: DateTime.utc(2026, 12, 15),
          questions: const [
            PickerQuestion(
              question: 'Which secret?',
              options: [
                PickerOption(label: 'the first secret'),
                PickerOption(label: 'the second secret'),
              ],
            ),
          ],
        ),
        onAnswer: (_) async => true,
      ),
    );
    await tester.tap(find.byKey(const ValueKey('picker-option-0-1')));
    await tester.pump();
    expect(plain(said), [
      {'event': 'question_answer', 'row_id': row, 'option': 2, 'count': 1},
    ]);
  });

  test('a link to a folder named as a file says no kind of file', () async {
    final home = Directory.systemTemp.createTempSync('console_actions');
    addTearDown(() => home.deleteSync(recursive: true));
    Directory('${home.path}/client.md').createSync();
    File('${home.path}/notes.md').createSync();
    final links = ConsoleLinks(
      opener: NoLinkOpener(),
      home: home.path,
      hostNames: const {},
      note: (_) {},
      beep: () {},
    );
    final said = actionsHeard();
    await links.open('client.md', folder: home.path);
    await links.open('notes.md', folder: home.path);
    expect(plain(said), [
      {'event': 'link_open', 'what': 'file'},
      {'event': 'link_open', 'what': 'file', 'file': 'md'},
    ]);
  });
}
