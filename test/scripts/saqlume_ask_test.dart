import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// `scripts/saqlume-ask.py` is how an agent asks the helper one question from
/// a shell: these cases stand a socket of their own where the helper's would
/// be, and hold the script to the contract the skill teaches — the payload on
/// stdout, the refusal as `code: message` on stderr with a code of 1.
void main() {
  late Directory root;
  late String socketPath;
  late ServerSocket server;
  late List<Map<String, Object?>> asked;

  /// What the helper says back to the request it is asked, by its id.
  late Object? Function(Map<String, Object?> request) answer;

  /// The bytes it writes, piece by piece with a pause between: by default
  /// the answer as one line.
  late List<String> Function(Map<String, Object?> request) reply;

  setUp(() async {
    root = Directory.systemTemp.createTempSync('saqlume-ask-');
    addTearDown(() => root.deleteSync(recursive: true));
    socketPath = '${root.path}/helper.sock';
    asked = [];
    reply = (request) => ['${jsonEncode(answer(request))}\n'];
    server = await ServerSocket.bind(
      InternetAddress(socketPath, type: InternetAddressType.unix),
      0,
    );
    addTearDown(server.close);
    server.listen((connection) {
      connection
          .cast<List<int>>()
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen((line) async {
            final request = jsonDecode(line) as Map<String, Object?>;
            asked.add(request);
            final pieces = reply(request);
            for (final (index, piece) in pieces.indexed) {
              if (index > 0) {
                await Future<void>.delayed(const Duration(milliseconds: 50));
              }
              connection.write(piece);
              await connection.flush();
            }
            await connection.close();
          });
    });
  });

  Future<ProcessResult> ask(List<String> arguments) => Process.run(
    'python3',
    ['scripts/saqlume-ask.py', ...arguments],
    environment: {'SAQLUME_SOCKET': socketPath},
  );

  /// Where the script finds the helper's socket (task 110), asked of its
  /// own function with an environment and a platform of the case's.
  Future<String> socketFor(
    Map<String, String> environ, {
    String platform = 'linux',
  }) async {
    final result = await Process.run('python3', [
      '-I',
      '-B',
      '-c',
      'import importlib.util, json, sys\n'
          'spec = importlib.util.spec_from_file_location("ask", sys.argv[1])\n'
          'ask = importlib.util.module_from_spec(spec)\n'
          'spec.loader.exec_module(ask)\n'
          'print(ask.helper_socket(json.loads(sys.argv[2]), sys.argv[3]))',
      'scripts/saqlume-ask.py',
      jsonEncode(environ),
      platform,
    ]);
    expect(result.exitCode, 0, reason: '${result.stderr}');

    return (result.stdout as String).trim();
  }

  test('on Linux the socket is where the installation says', () async {
    final data = Directory('${root.path}/share/saqlume')
      ..createSync(recursive: true);
    File('${data.path}/places.json').writeAsStringSync(
      jsonEncode({
        'format': 1,
        'socketFolder': '${root.path}/run/saqlume',
        'logs': '${root.path}/state/saqlume',
      }),
    );
    final home = {'HOME': '${root.path}/home'};

    expect(
      await socketFor({...home, 'XDG_DATA_HOME': '${root.path}/share'}),
      '${root.path}/run/saqlume/helper.sock',
    );
    // No installation: the runtime folder; a relative variable counts for
    // nothing.
    expect(
      await socketFor({
        ...home,
        'XDG_DATA_HOME': 'share',
        'XDG_RUNTIME_DIR': '${root.path}/runtime',
      }),
      '${root.path}/runtime/saqlume/helper.sock',
    );
    expect(
      await socketFor({...home, 'SAQLUME_SOCKET': '/named.sock'}),
      '/named.sock',
    );
    expect(
      await socketFor(home, platform: 'darwin'),
      endsWith('/Library/Application Support/Saqlume/run/helper.sock'),
    );
  });

  test('prints the payload of the answer as JSON', () async {
    final payload = {
      'pid': 4242,
      'started_at': '2026-10-19T09:00:48.000Z',
      'build_at': '2026-10-19T08:59:55.000Z',
      'version': '0.4.1',
    };
    answer = (request) => {
      'protocol_version': 1,
      'request_id': request['request_id'],
      'type': 'app_facts',
      'payload': payload,
    };

    final result = await ask(['describe_app']);

    expect(result.stderr, '');
    expect(result.exitCode, 0);
    expect(jsonDecode(result.stdout as String), payload);
    expect(asked, hasLength(1));
    expect(asked.single, {
      'protocol_version': 1,
      'request_id': isA<String>(),
      'type': 'describe_app',
      'payload': <String, Object?>{},
    });
  });

  test('a refusal is `code: message` on stderr and a code of 1', () async {
    answer = (request) => {
      'protocol_version': 1,
      'request_id': request['request_id'],
      'type': 'error',
      'error': {
        'code': 'no_window',
        'message': 'The Saqlume window is not open.',
      },
    };

    final result = await ask([
      'capture_screen',
      '{"app": "Simulator", "scale": 1}',
    ]);

    expect(result.exitCode, 1);
    expect(result.stdout, '');
    expect(
      (result.stderr as String).trim(),
      'no_window: The Saqlume window is not open.',
    );
    expect(asked.single['type'], 'capture_screen');
    expect(asked.single['payload'], {'app': 'Simulator', 'scale': 1});
  });

  /// The answer may come in pieces, and a line about something else may come
  /// first: only the line with the request's id is the answer.
  test('an answer read in pieces after a line about another request', () async {
    reply = (request) {
      final line = jsonEncode({
        'protocol_version': 1,
        'request_id': request['request_id'],
        'type': 'caller',
        'payload': {'standing': 'outside'},
      });
      final cut = line.length ~/ 2;
      return [
        '${jsonEncode({'request_id': 'someone-else', 'type': 'event'})}\n',
        line.substring(0, cut),
        '${line.substring(cut)}\n',
      ];
    };

    final result = await ask(['describe_caller']);

    expect(result.stderr, '');
    expect(result.exitCode, 0);
    expect(jsonDecode(result.stdout as String), {'standing': 'outside'});
  });

  test('nothing at the socket is `no_helper`', () async {
    final result = await Process.run(
      'python3',
      ['scripts/saqlume-ask.py', 'describe_app'],
      environment: {'SAQLUME_SOCKET': '${root.path}/nobody.sock'},
    );

    expect(result.exitCode, 1);
    expect(result.stdout, '');
    expect(
      (result.stderr as String).trim(),
      startsWith('no_helper: nothing answers at ${root.path}/nobody.sock'),
    );
  });

  /// A line that is JSON but not an object is no answer, and the script says
  /// so in its own words rather than with a Python trace.
  test('an answer that is not an object is `helper_unreachable`', () async {
    answer = (request) => ['not', 'an', 'object'];

    final result = await ask(['describe_app']);

    expect(result.exitCode, 1);
    expect(result.stdout, '');
    expect(
      (result.stderr as String).trim(),
      'helper_unreachable: the helper answered with a line that is not '
      'a JSON object',
    );
  });

  test('an error that is not an object is `unknown`', () async {
    answer = (request) => {
      'protocol_version': 1,
      'request_id': request['request_id'],
      'type': 'error',
      'error': 'boom',
    };

    final result = await ask(['describe_app']);

    expect(result.exitCode, 1);
    expect(result.stdout, '');
    expect((result.stderr as String).trim(), 'unknown: "boom"');
  });

  /// The window waits two minutes for the owner's word on a capture, so the
  /// script waits longer than that for one; every other answer comes at once.
  test('a capture is waited for longer than the owner is', () async {
    final result = await Process.run('python3', [
      '-c',
      'import importlib.util, sys\n'
          'spec = importlib.util.spec_from_file_location('
          '"ask", "scripts/saqlume-ask.py")\n'
          'ask = importlib.util.module_from_spec(spec)\n'
          'spec.loader.exec_module(ask)\n'
          'print(ask.patience("capture_screen"), ask.patience("describe_app"), '
          'ask.patience("run_in_app"))',
    ]);

    expect(result.stderr, '');
    expect((result.stdout as String).trim(), '130 10 10');
  });
}
