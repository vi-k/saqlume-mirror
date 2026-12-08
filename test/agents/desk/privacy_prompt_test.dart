import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/agents/desk/privacy_prompt.dart';
import 'package:saqlume/core/model/agent_session.dart';
import 'package:saqlume/l10n/app_localizations.dart';

void main() {
  Map<String, Object?> call({
    Object? request = '87968.187',
    Object? service = 'kTCCServiceSystemPolicyAppData',
    Object? command = const ['rm', '-rf', '~/Library/Containers/x'],
  }) => {
    'request': request,
    'service': service,
    'command': command,
    'program': '/bin/rm',
    'session': {
      'id': 'claude-1',
      'name': 'tidy',
      'cwd': '~/work',
      'vendor': 'claude',
    },
  };

  test('the helper\'s call is read whole', () {
    final prompt = PrivacyPrompt.fromCall(call());

    expect(prompt.request, '87968.187');
    expect(prompt.service, 'kTCCServiceSystemPolicyAppData');
    expect(prompt.command, ['rm', '-rf', '~/Library/Containers/x']);
    expect(prompt.program, '/bin/rm');
    expect(prompt.sessionId, 'claude-1');
    expect(prompt.sessionName, 'tidy');
    expect(prompt.sessionCwd, '~/work');
    expect(prompt.vendor, AgentVendor.claude);
  });

  test('a command in no session names none, and an unknown agent none', () {
    final outside = PrivacyPrompt.fromCall({...call(), 'session': null});
    final stranger = PrivacyPrompt.fromCall({
      ...call(),
      'session': {'id': 'x-1', 'name': null, 'cwd': null, 'vendor': 'new'},
    });

    expect(outside.sessionId, isNull);
    expect(outside.vendor, isNull);
    expect(stranger.sessionId, 'x-1');
    expect(stranger.sessionName, isNull);
    expect(stranger.vendor, isNull);
  });

  test('a call that is no prompt is refused', () {
    for (final broken in [
      {...call(), 'request': ''},
      {...call(), 'service': null},
      {...call(), 'command': 'rm -rf x'},
      {
        ...call(),
        'command': ['rm', 1],
      },
      {...call(), 'session': 'claude-1'},
      {
        ...call(),
        'session': {'id': ''},
      },
      {...call(), 'program': 7},
    ]) {
      expect(
        () => PrivacyPrompt.fromCall(broken),
        throwsFormatException,
        reason: '$broken',
      );
    }
  });

  test('the command is said unquoted and whole, what draws as nothing '
      'shown', () {
    final prompt = PrivacyPrompt.fromCall(
      call(command: ['sh', '-c', 'rm -rf "\$D"\nls', 'x\u202Ey', 'é' * 400]),
    );

    expect(
      prompt.shownCommand,
      'sh -c rm -rf "\$D"␊ls x\\u{202E}y ${'é' * 400}',
    );
  });

  test('a command whose words could not be read is said by its program', () {
    final prompt = PrivacyPrompt.fromCall(call(command: const <String>[]));

    expect(prompt.shownCommand, '/bin/rm');
  });

  test('what the prompt asks for is said in the owner\'s words', () {
    final english = lookupAppLocalizations(const Locale('en'));
    final russian = lookupAppLocalizations(const Locale('ru'));

    expect(
      PrivacyPrompt.fromCall(call()).what(russian),
      'данным других приложений',
    );
    expect(
      PrivacyPrompt.fromCall(
        call(service: 'kTCCServiceSystemPolicyDownloadsFolder'),
      ).what(russian),
      'папке «Загрузки»',
    );
    // A permission Saqlume has no words for is named as macOS names it.
    expect(
      PrivacyPrompt.fromCall(call(service: 'kTCCServiceAddressBook'))
          .what(english),
      '«AddressBook»',
    );
  });

  group('the book of prompts up on the screen', () {
    PrivacyPrompt prompt(String request) =>
        PrivacyPrompt.fromCall(call(request: request));

    test('keeps them oldest first, until each is answered', () {
      final book = PrivacyPromptBook();
      var told = 0;
      book
        ..addListener(() => told++)
        ..add(prompt('1.1'))
        ..add(prompt('1.2'));

      expect(book.pending.map((held) => held.request), ['1.1', '1.2']);
      book.remove('1.1');
      expect(book.pending.map((held) => held.request), ['1.2']);
      expect(told, 3);
      // An answer to a prompt the book does not hold changes nothing.
      book.remove('9.9');
      expect(told, 3);
    });

    test('takes the same request told again once, at the end', () {
      final book = PrivacyPromptBook()
        ..add(prompt('1.1'))
        ..add(prompt('1.2'))
        ..add(prompt('1.1'));

      expect(book.pending.map((held) => held.request), ['1.2', '1.1']);
    });

    test('lets the oldest go past its bound: an answer never heard does not '
        'pile up', () {
      final book = PrivacyPromptBook();
      for (var i = 0; i < PrivacyPromptBook.kept + 2; i++) {
        book.add(prompt('1.$i'));
      }

      expect(book.pending, hasLength(PrivacyPromptBook.kept));
      expect(book.pending.first.request, '1.2');
    });
  });
}
