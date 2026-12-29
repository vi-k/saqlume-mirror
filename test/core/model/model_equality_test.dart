import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/core/model/adb_facts.dart';
import 'package:saqlume/core/model/agent_session.dart';
import 'package:saqlume/core/model/device_lease.dart';
import 'package:saqlume/core/model/hook_state.dart';
import 'package:saqlume/core/model/incident.dart';
import 'package:saqlume/core/model/ios_facts.dart';
import 'package:saqlume/core/model/snapshot.dart';

import '../../support/snapshot_fixtures.dart';

/// The panel's blocks subscribe to the controller values they show and
/// rebuild only when the selected value is `!=` the one before. Every helper
/// snapshot is decoded afresh, so a model without value equality rebuilds
/// every block on every snapshot, and a model whose equality forgets a field
/// keeps a block on screen showing the old value of that field.
///
/// So for each model: two decodes of one payload are equal, and a payload
/// with any one leaf changed decodes to something unequal.
void main() {
  // AgentSession, with every key its fromJson reads.
  final agentSession = {
    ...agentSessionJson(
      cwd: '~/development/my/saqlume',
      project: '~/development/my/saqlume-main',
      conversationStartedAt: '2026-08-24T07:00:00.000Z',
      conversationId: 'conversation-1',
      name: 'panel',
      stateSource: 'hook',
      startedBy: 'program',
      waitingSince: '2026-08-24T08:10:00.000Z',
      workingSince: '2026-08-24T08:11:00.000Z',
      backgroundSince: '2026-08-24T08:12:00.000Z',
      jobHeldSince: '2026-08-24T08:13:00.000Z',
      stateSince: '2026-08-24T08:14:00.000Z',
      jobAsksOutLoud: true,
      attention: 'unseen',
      tty: 'ttys041',
      ancestorTty: 'ttys040',
      jobId: 'bb0b8993',
      threadId: '01a164ad-82ff-7c60-b8ab-944bee4e580a',
      previousThreadId: '01a164ad-82ff-7c60-b8ab-944bee4e5809',
      forgottenName: 'renamed',
      jobDetail: 'Running tests',
      model: 'opus',
      modelSource: 'reported',
      accountSlot: 'c1',
      cliVersion: '2.1.312',
      parentName: 'bun',
      parentPath: '~/plugins/worker.js',
      parentPlugin: 'claude-mem',
      parentSessionName: 'parent',
      parentSessionId: 'session-0',
      own: true,
    ),
    'last_hook_event_at': '2026-08-24T08:15:00.000Z',
    'summary': {
      'overall': 'Ship the panel',
      'now': 'Testing',
      'ask': 'Go on',
      'ask_before': 'First\u001ESecond',
      'ask_before_at': ['2026-08-24T07:10:00.000Z', '2026-08-24T07:20:00.000Z'],
      'answers': [
        {'text': 'Done', 'at': '2026-08-24T07:30:00.000Z'},
      ],
      'suggestions': ['Commit', 'Rebase'],
      'recommended': ['Commit'],
      'drafts': ['Rebase'],
      'at': '2026-08-24T07:40:00.000Z',
      'overall_at': '2026-08-24T07:41:00.000Z',
      'now_at': '2026-08-24T07:42:00.000Z',
      'ask_at': '2026-08-24T07:43:00.000Z',
      'suggestions_at': '2026-08-24T07:44:00.000Z',
      'ready_to_end_at': '2026-08-24T07:45:00.000Z',
      'ending': {
        'project': '/p/saqlume',
        'kind': 'epic',
        'number': 530,
        'title': 'Icons',
        'outcome': 'done',
        'at': '2026-08-24T07:44:30.000Z',
      },
    },
    'conversation': {'key': 'conversation-key', 'length': 12},
    'context_window': {
      'used_percentage': 41.0,
      'total_input_tokens': 123000,
      'context_window_size': 1000000,
    },
  };

  group('AgentSession', () {
    _expectValueEquality(
      agentSession,
      AgentSession.fromJson,
      alternatives: {
        'vendor': 'claude',
        'state_source': 'process',
        'started_by': 'owner',
        'attention': 'seen',
        'model_source': 'configured',
      },
    );
  });

  /// The agents block keys on [AgentSession.unmeasured]: a new reading of
  /// the share of a core, the memory, the processes or the last hook builds
  /// it not again, and anything else does.
  group('AgentSession.unmeasured', () {
    const measured = {
      'cpu_cores',
      'memory_bytes',
      'process_count',
      'last_hook_event_at',
      'context_window',
    };
    final base = AgentSession.fromJson(agentSession).unmeasured;

    test('leaves out the five measurements', () {
      expect(base.contextWindow, isNull);
      expect(base.cpuCores, isNull);
      expect(base.memoryBytes, isNull);
      expect(base.processCount, isNull);
      expect(base.lastHookEventAt, isNull);
      for (final key in measured) {
        expect(agentSession, contains(key), reason: 'the payload has $key');
      }
    });

    test('compares two readings that differ in the measurements alone as '
        'one', () {
      final other = AgentSession.fromJson({
        ...agentSession,
        'cpu_cores': 0.01,
        'memory_bytes': 1,
        'process_count': 1,
        'last_hook_event_at': '2026-08-24T09:00:00.000Z',
        'context_window': {
          'used_percentage': 42.0,
          'total_input_tokens': 124000,
          'context_window_size': 1000000,
        },
      }).unmeasured;
      expect(other, base);
    });

    test('keeps everything else', () {
      for (final key in agentSession.keys) {
        if (measured.contains(key) || key == 'id') continue;
        final value = agentSession[key];
        final changed = switch (value) {
          String() when key.endsWith('_at') || key.endsWith('_since') =>
            '2027-01-01T00:00:00.000Z',
          String() => switch (key) {
            'vendor' => 'claude',
            'state' => 'waiting',
            'state_source' => 'process',
            'started_by' => 'owner',
            'attention' => 'seen',
            'model_source' => 'configured',
            _ => '$value-changed',
          },
          bool() => !value,
          int() => value + 1,
          double() => value + 1,
          _ => null,
        };
        if (changed == null) continue;
        final session = AgentSession.fromJson({...agentSession, key: changed});
        expect(session.unmeasured, isNot(base), reason: '$key is kept');
      }
    });
  });

  final unloadedSession = {
    ...unloadedSessionJson(
      cwdBasename: 'dartboard-checkout',
      accountSlot: 'c1',
      forgottenName: 'renamed',
      cliVersion: '2.1.312',
      own: true,
    ),
    'thread_id': '01a164ad-82ff-7c60-b8ab-944bee4e580a',
    'project': '~/development/my/dartboard-main',
    'changes': 3,
    'ready_to_end_at': '2026-08-24T07:45:00.000Z',
    'ending': {
      'project': '/p/saqlume',
      'kind': 'epic',
      'number': 530,
      'title': 'Icons',
      'outcome': 'done',
      'at': '2026-08-24T07:44:30.000Z',
    },
  };

  group('UnloadedSession', () {
    _expectValueEquality(
      unloadedSession,
      UnloadedSession.fromJson,
      alternatives: {'vendor': 'codex'},
    );
  });

  // The row carries the conversation itself in AgentSession.unloaded, which
  // is the only place jobState and unloadedAt reach the row.
  group('UnloadedSession.asRow', () {
    _expectValueEquality(
      unloadedSession,
      (json) => UnloadedSession.fromJson(json).asRow,
      alternatives: {'vendor': 'codex'},
    );
  });

  final viewerSession = viewerSessionJson(
    inConversation: true,
    stopped: true,
    accountSlot: 'c2',
  );

  group('ViewerSession', () {
    _expectValueEquality(
      viewerSession,
      ViewerSession.fromJson,
      alternatives: {'vendor': 'codex'},
    );
  });

  // The row carries the tab itself in AgentSession.viewer, which is the only
  // place inConversation and stopped reach the row.
  group('ViewerSession.asRow', () {
    _expectValueEquality(
      viewerSession,
      (json) => ViewerSession.fromJson(json).asRow,
      alternatives: {'vendor': 'codex'},
    );
  });

  group('TopConsumer', () {
    _expectValueEquality(
      topConsumerJson(
        pid: 4242,
        startedAt: '2026-08-24T08:00:00.000Z',
        residentBytes: 1024 * 1024,
        programPath: '~/flutter/bin/dart',
        parentName: 'zsh',
        pinned: true,
        sessionId: 'session-1',
        sessionName: 'panel',
        orphaned: true,
        buildDaemon: 'gradle',
        stopProtection: 'service',
      ),
      TopConsumer.fromJson,
      alternatives: {'build_daemon': 'kotlin', 'stop_protection': 'helper'},
    );
  });

  group('Incident', () {
    _expectValueEquality({
      ...incidentJson(
        status: 'recovered',
        closedAt: '2026-08-24T09:30:00.000Z',
        openedMessage: 'Memory pressure was high.',
        measurements: [
          {
            'subject': 'agentCPU',
            'unit': 'cores',
            'number': 2.25,
            'state': 'busy',
          },
          {'subject': 'memoryPressure', 'unit': 'state', 'state': 'normal'},
        ],
        openedMeasurements: [
          {'subject': 'memoryPressure', 'unit': 'state', 'state': 'warn'},
        ],
        reason: {
          'code': 'forgottenDescendant',
          'program': 'node',
          'directory': '~/development/my/saqlume',
          'session': 'panel',
          'watch': 'quiet',
          'minutes': 12,
        },
        openedReason: {
          'code': 'identicalDescendants',
          'program': 'dart',
          'directory': '~/development/my/dartboard',
          'session': 'board',
          'watch': 'working',
          'minutes': 3,
        },
      ),
      'held_since': '2026-08-24T08:55:00.000Z',
    }, Incident.fromJson);
  });

  group('HookState', () {
    _expectValueEquality(
      {
        'vendor': 'claude',
        'state': 'needsRepair',
        'reasons': ['bridgeStale', 'eventsMissing'],
        'config_path': '~/.claude/settings.json',
        'mcp': 'installed',
      },
      HookState.fromJson,
      alternatives: {'vendor': 'codex'},
    );
  });

  final adbDevice = {
    'serial': '192.168.1.5:5555',
    'state': 'device',
    'link': 'network',
    'state_text': 'device',
    'model': 'SM_A556E',
    'address': '192.168.1.5:5555',
    'phone_serial': 'R5CX61HDS1H',
    'manufacturer': 'samsung',
    'phone_name': 'Galaxy A55 5G',
    'android_release': '16',
    'android_sdk': 36,
    'avd_name': 'Pixel_4',
    'avd_window': true,
    'wireless_debugging': true,
  };
  final rememberedAdb = {
    'serial': 'R5CX61HDS1J',
    'address': '192.168.1.6:5555',
    'remembered_at': '2026-08-24T08:00:00.000Z',
    'model': 'SM_A556E',
    'manufacturer': 'samsung',
    'phone_name': 'Galaxy A55 5G',
    'android_release': '16',
    'android_sdk': 36,
  };
  final adbServer = {'live': true, 'version': 41};

  group('AdbDevice', () {
    _expectValueEquality(adbDevice, AdbDevice.fromJson);
  });
  group('RememberedAdbAddress', () {
    _expectValueEquality(rememberedAdb, RememberedAdbAddress.fromJson);
  });
  group('AdbServerState', () {
    _expectValueEquality(adbServer, AdbServerState.fromJson);
  });
  group('AdbFacts', () {
    _expectValueEquality({
      'server': adbServer,
      'devices': [adbDevice],
      'remembered': [rememberedAdb],
      'avds': ['Pixel_4', 'Medium_Phone_API_36.1'],
    }, AdbFacts.fromJson);
  });

  final xcode = {
    'developer_mode': 'enabled',
    'paired': true,
    'reach': 'usb',
    'listed': true,
  };
  final iosDevice = {
    'udid': 'iphone-udid-1',
    'link': 'usb',
    'name': 'iPhone',
    'model': 'iPhone 13 mini',
    'system_version': '26.1',
    'xcode': xcode,
  };
  final rememberedIos = {
    'udid': 'iphone-udid-2',
    'name': 'Other iPhone',
    'model': 'iPhone 15',
    'system_version': '26.2',
    'xcode': xcode,
  };
  final simulator = {
    'udid': 'simulator-udid-1',
    'name': 'Bench',
    'system_version': '26.5',
    'booted': true,
  };

  group('XcodeView', () {
    _expectValueEquality(xcode, XcodeView.fromJson);
  });
  group('IosDevice', () {
    _expectValueEquality(iosDevice, IosDevice.fromJson);
  });
  group('RememberedIosDevice', () {
    _expectValueEquality(rememberedIos, RememberedIosDevice.fromJson);
  });
  group('IosSimulator', () {
    _expectValueEquality(simulator, IosSimulator.fromJson);
  });
  group('IosFacts', () {
    _expectValueEquality({
      'devices': [iosDevice],
      'remembered': [rememberedIos],
      'simulators': [simulator],
    }, IosFacts.fromJson);
  });

  Map<String, Object?> sessionHolder(String name) => {
    'kind': 'session',
    'vendor': 'codex',
    'name': name,
    'cwd': '~/development/my/saqlume',
    'row_id': 'codex-42-1755648000',
    'live': true,
  };

  group('SessionHolder', () {
    _expectValueEquality(
      sessionHolder('TT-2356'),
      (json) => LeaseHolderView.fromJson(json)!,
      alternatives: {'kind': 'owner'},
    );
  });

  test('OwnerHolder: two decodes are equal, and not a session', () {
    final one = LeaseHolderView.fromJson({'kind': 'owner'});
    final other = LeaseHolderView.fromJson({'kind': 'owner'});
    expect(one, isA<OwnerHolder>());
    expect(one, other);
    expect(one.hashCode, other.hashCode);
    // ignore: prefer_const_constructors
    expect(OwnerHolder(), OwnerHolder());
    expect(one, isNot(LeaseHolderView.fromJson(sessionHolder('TT-2356'))));
  });

  test('LeaseWaiterView: equal by holder and moment', () {
    final at = DateTime.utc(2026, 8, 20, 4);
    final base = LeaseWaiterView(holder: const OwnerHolder(), until: at);
    expect(LeaseWaiterView(holder: const OwnerHolder(), until: at), base);
    expect(
      LeaseWaiterView(holder: const OwnerHolder(), until: at).hashCode,
      base.hashCode,
    );
    expect(
      LeaseWaiterView(
        holder: const OwnerHolder(),
        until: at.add(const Duration(seconds: 1)),
      ),
      isNot(base),
    );
    expect(
      LeaseWaiterView(
        holder: const SessionHolder(vendor: 'codex', live: true),
        until: at,
      ),
      isNot(base),
    );
  });

  group('LeaseHandoverView', () {
    _expectValueEquality(
      {'to': 'owner', 'until': '2026-08-20T04:00:00.000Z'},
      (json) => LeaseHandoverView.tryFromJson(json)!,
      alternatives: {'to': 'queue'},
    );
  });

  test('LeaseWaiterView: and by what else will do', () {
    final at = DateTime.utc(2026, 8, 20);
    LeaseWaiterView waiter(List<String> among) =>
        LeaseWaiterView(holder: const OwnerHolder(), until: at, among: among);
    expect(waiter(['a', 'b']), waiter(['a', 'b']));
    expect(waiter(['a', 'b']).hashCode, waiter(['a', 'b']).hashCode);
    expect(waiter(['a', 'b']), isNot(waiter(['b', 'a'])));
  });

  test('DeviceQueue: equal by every field', () {
    DeviceQueue queue({
      String device = 'a',
      String? title = 'A',
      String platform = 'ios',
      bool off = true,
      List<LeaseWaiterView>? waiting,
    }) => DeviceQueue(
      device: device,
      title: title,
      platform: platform,
      off: off,
      waiting:
          waiting ??
          [
            LeaseWaiterView(
              holder: const OwnerHolder(),
              until: DateTime.utc(2026, 8, 20),
            ),
          ],
    );
    expect(queue(), queue());
    expect(queue().hashCode, queue().hashCode);
    for (final other in [
      queue(device: 'b'),
      queue(title: null),
      queue(platform: 'android'),
      queue(off: false),
      queue(waiting: const []),
    ]) {
      expect(other, isNot(queue()));
    }
  });

  group('DeviceLease', () {
    _expectValueEquality(
      {
        'device': 'R5CX61HDS1H',
        'title': 'Galaxy A55 5G',
        'platform': 'android',
        'holder': sessionHolder('TT-2356'),
        'until': '2026-08-20T04:00:00.000Z',
        'apps': ['com.example.app', 'com.example.other'],
        'waiting': [
          {
            'holder': {'kind': 'owner'},
            'until': '2026-08-20T05:00:00.000Z',
          },
          {
            'holder': sessionHolder('TT-2400'),
            'until': '2026-08-20T06:00:00.000Z',
          },
        ],
        'handover': {'to': 'owner', 'until': '2026-08-20T03:30:00.000Z'},
      },
      DeviceLease.fromJson,
      alternatives: {
        'holder.kind': 'owner',
        'waiting[0].holder.kind': 'session',
        'waiting[1].holder.kind': 'owner',
        'handover.to': 'queue',
      },
    );
  });

  group('DeviceLeaseJournalEntry', () {
    _expectValueEquality(
      {
        'device': 'R5CX61HDS1H',
        'platform': 'android',
        'at': '2026-08-20T04:00:00.000Z',
        'what': 'adb install',
        'app': 'com.example.app',
        'holder': sessionHolder('TT-2356'),
      },
      DeviceLeaseJournalEntry.fromJson,
      alternatives: {'holder.kind': 'owner'},
    );
  });
}

/// Two cases for a model read by [decode] from [json]: two decodes are equal
/// with equal hash codes, and every leaf of [json] changed alone gives an
/// unequal model.
///
/// A leaf changes by the rule of its type: a bool is negated, an int grows by
/// one, a double by a half, a moment moves a second on, and any other string
/// gets an `x`. [alternatives] gives the value instead, by path, for a word
/// the decoder would refuse with an `x` — a vendor, a holder's kind.
///
/// [ignored] names the leaves the decoder legitimately drops or normalises;
/// each one must say why where it is passed. None is passed today.
void _expectValueEquality(
  Map<String, Object?> json,
  Object Function(Map<String, Object?> json) decode, {
  Map<String, Object?> alternatives = const {},
  Set<String> ignored = const {},
}) {
  test('two decodes are equal, with equal hash codes', () {
    final one = decode(_copy(json)! as Map<String, Object?>);
    final other = decode(_copy(json)! as Map<String, Object?>);
    expect(identical(one, other), isFalse);
    expect(one, other);
    expect(one.hashCode, other.hashCode);
  });

  test('every leaf takes part in being equal', () {
    final original = decode(json);
    final leaves = _leaves(json, const []);
    final paths = {for (final leaf in leaves) _pathName(leaf)};
    expect(
      alternatives.keys.where((path) => !paths.contains(path)),
      isEmpty,
      reason: 'alternatives name paths the payload does not have',
    );
    expect(
      ignored.where((path) => !paths.contains(path)),
      isEmpty,
      reason: 'ignored names paths the payload does not have',
    );

    final undetected = <String>[];
    final rejected = <String>[];
    final staleIgnored = <String>[];
    for (final path in leaves) {
      final name = _pathName(path);
      final copy = _copy(json)! as Map<String, Object?>;
      final value = alternatives.containsKey(name)
          ? alternatives[name]
          : _changed(name, _at(copy, path));
      _setAt(copy, path, value);
      final Object mutated;
      try {
        mutated = decode(copy);
      } on Object catch (error) {
        rejected.add('$name -> $value: $error');
        continue;
      }
      if (ignored.contains(name)) {
        if (mutated != original) staleIgnored.add(name);
        continue;
      }
      if (mutated == original) undetected.add(name);
    }
    expect(
      rejected,
      isEmpty,
      reason: 'the decoder refused these changes; give an alternative',
    );
    expect(
      undetected,
      isEmpty,
      reason: 'changing these leaves left the model equal',
    );
    expect(
      staleIgnored,
      isEmpty,
      reason: 'these ignored leaves are compared after all',
    );
  });
}

/// Every leaf of [node], by the path of keys and indices to it.
List<List<Object>> _leaves(Object? node, List<Object> path) => switch (node) {
  final Map<String, Object?> map => [
    for (final MapEntry(:key, :value) in map.entries)
      ..._leaves(value, [...path, key]),
  ],
  final List<Object?> list => [
    for (final (index, value) in list.indexed)
      ..._leaves(value, [...path, index]),
  ],
  null => const [],
  _ => [path],
};

String _pathName(List<Object> path) {
  final name = StringBuffer();
  for (final step in path) {
    if (step is int) {
      name.write('[$step]');
    } else {
      if (name.isNotEmpty) name.write('.');
      name.write(step);
    }
  }
  return name.toString();
}

Object? _changed(String name, Object? value) => switch (value) {
  final bool flag => !flag,
  final int number => number + 1,
  final double number => number + 0.5,
  final String text when DateTime.tryParse(text) != null => DateTime.parse(
    text,
  ).add(const Duration(seconds: 1)).toIso8601String(),
  final String text => '${text}x',
  _ => throw StateError('no way to change $name: $value'),
};

Object? _copy(Object? node) => switch (node) {
  final Map<String, Object?> map => <String, Object?>{
    for (final MapEntry(:key, :value) in map.entries) key: _copy(value),
  },
  final List<Object?> list => <Object?>[for (final value in list) _copy(value)],
  _ => node,
};

Object? _at(Object? node, List<Object> path) {
  var here = node;
  for (final step in path) {
    here = step is int
        ? (here! as List<Object?>)[step]
        : (here! as Map<String, Object?>)[step];
  }
  return here;
}

void _setAt(Object? root, List<Object> path, Object? value) {
  final parent = _at(root, path.sublist(0, path.length - 1));
  final last = path.last;
  if (last is int) {
    (parent! as List<Object?>)[last] = value;
  } else {
    (parent! as Map<String, Object?>)[last as String] = value;
  }
}
