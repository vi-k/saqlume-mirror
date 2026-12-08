import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/core/ipc/unix_socket_transport.dart';

void main() {
  test('drops a frame that never got its newline', () async {
    final directory = await Directory.systemTemp.createTemp('saqlume-ipc-');
    addTearDown(() => directory.delete(recursive: true));
    final socketPath = '${directory.path}/helper.sock';
    final address = InternetAddress(socketPath, type: InternetAddressType.unix);
    final server = await ServerSocket.bind(address, 0);
    addTearDown(server.close);

    final accepted = server.first;
    final connection = await UnixSocketTransport(socketPath).connect();
    addTearDown(connection.close);
    final peer = await accepted;

    final lines = connection.lines.toList();
    peer.add(utf8.encode('{"complete":true}\n{"unfinished":'));
    await peer.flush();
    await peer.close();

    expect(await lines, ['{"complete":true}']);
  });

  // A helper killed outright leaves the app a line to write into a socket
  // nobody reads: the write fails with a broken pipe, and that failure is the
  // connection's end, already told by `done`, not an error of the app's.
  test('a line sent to a helper that is gone fails quietly', () async {
    final directory = await Directory.systemTemp.createTemp('saqlume-ipc-');
    addTearDown(() => directory.delete(recursive: true));
    final socketPath = '${directory.path}/helper.sock';
    final address = InternetAddress(socketPath, type: InternetAddressType.unix);
    final server = await ServerSocket.bind(address, 0);
    addTearDown(server.close);

    final accepted = server.first;
    final connection = await UnixSocketTransport(socketPath).connect();
    addTearDown(connection.close);
    final peer = await accepted;

    final lines = connection.lines.toList();
    peer.destroy();
    expect(await lines, isEmpty);
    await connection.done;

    for (var i = 0; i < 3; i += 1) {
      connection.send('{"request_id":"after-$i"}');
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  });

  test('closes a real Unix socket when a line exceeds one MiB', () async {
    final directory = await Directory.systemTemp.createTemp('saqlume-ipc-');
    addTearDown(() => directory.delete(recursive: true));
    final socketPath = '${directory.path}/helper.sock';
    final address = InternetAddress(socketPath, type: InternetAddressType.unix);
    final server = await ServerSocket.bind(address, 0);
    addTearDown(server.close);

    final accepted = server.first;
    final connection = await UnixSocketTransport(socketPath).connect();
    addTearDown(connection.close);
    final peer = await accepted;
    addTearDown(peer.destroy);

    final lines = connection.lines.toList();
    peer.add(List<int>.filled(1_048_577, 0x20));
    final flushed = peer.flush().then<void>((_) {}, onError: (_, _) {});

    await expectLater(lines, throwsA(isA<JsonlLineTooLongException>()));
    await flushed;
    await connection.done;
    // The window's end is closed: the peer reads to its end.
    await peer.drain<void>().timeout(const Duration(seconds: 2));
  });
}
