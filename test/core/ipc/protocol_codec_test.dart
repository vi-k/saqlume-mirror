import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Locale;

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/core/ipc/protocol_codec.dart';
import 'package:saqlume/core/model/agent_session.dart';
import 'package:saqlume/core/model/context_window.dart';
import 'package:saqlume/core/model/conversation.dart';
import 'package:saqlume/core/model/device_lease.dart';
import 'package:saqlume/core/model/host_sample.dart';
import 'package:saqlume/core/model/incident.dart';
import 'package:saqlume/core/model/limit_call.dart';
import 'package:saqlume/core/model/load_desk.dart';
import 'package:saqlume/core/model/rate_limits.dart';
import 'package:saqlume/core/model/setting_ask.dart';
import 'package:saqlume/core/model/settings.dart';
import 'package:saqlume/core/model/snapshot.dart';
import 'package:saqlume/core/model/updates.dart';
import 'package:saqlume/l10n/app_localizations.dart';

import '../../support/snapshot_fixtures.dart';

void main() {
  String fixture(String name) =>
      File('protocol/fixtures/$name.jsonl').readAsStringSync().trim();

  String snapshotResponse({
    String agents = '[]',
    String memoryUsedBytes = '1',
    String memoryPressure = 'normal',
    String userProcessCount = '0',
  }) =>
      '{"protocol_version":1,"request_id":"req-1","type":"snapshot",'
      '"payload":{"captured_at":"2026-08-20T00:00:00Z",'
      '"host":{"captured_at":"2026-08-20T00:00:00Z","cpu_percent":42.5,'
      '"memory_used_bytes":$memoryUsedBytes,"memory_total_bytes":2,'
      '"memory_compressed_bytes":0,"memory_pressure":"$memoryPressure",'
      '"swap_delta_bytes":0,"thermal_state":"nominal",'
      '"disk_free_bytes":0,"disk_free_percent":0,'
      '"user_process_count":$userProcessCount},'
      '"agents":$agents,"incidents":[],"settings":{"sleep_mode":"agents_only"}}}';

  test('reads every route fixture the helper side reads', () {
    // The same files the Swift tests read. A divergence between the two
    // implementations shows up here as a failure instead of surviving as an
    // agreement nobody wrote down.
    final directory = Directory('protocol/fixtures/requests');
    final files = directory
        .listSync()
        .whereType<File>()
        .where((file) => file.path.endsWith('.jsonl'))
        .toList();
    expect(files.length, 173);

    // A route whose payload has several shapes (`tracker_change`) has a line
    // for each.
    for (final file in files) {
      final lines = file.readAsStringSync().trim().split('\n');
      for (final line in lines) {
        final request = ProtocolCodec.decodeRequest(line);
        final expectedType = file.uri.pathSegments.last.replaceAll(
          '.jsonl',
          '',
        );
        expect(request.type, expectedType, reason: file.path);
        expect(request.protocolVersion, protocolVersion, reason: file.path);
        expect(
          jsonDecode(ProtocolCodec.encodeRequest(request)),
          jsonDecode(line),
          reason: 'round trip must not change the bytes of ${file.path}',
        );
      }
    }
  });

  test('carries a field from a newer build through an additive route', () {
    final line = fixture('policy/additive-accepts-unknown-field');

    final request = ProtocolCodec.decodeRequest(line);

    expect(request.type, 'update_settings');
    expect(request.payload['field_from_a_newer_build'], 7);
  });

  test('decodes fixtures and round trips protocol messages', () {
    final request = ProtocolCodec.decodeRequest(fixture('hello-request'));
    final snapshotResponse = ProtocolCodec.decodeResponse(
      fixture('snapshot-response'),
    );
    final errorResponse = ProtocolCodec.decodeResponse(
      fixture('error-response'),
    );
    final snapshot = Snapshot.fromJson(snapshotResponse.payload!);

    expect(request.requestId, 'req-1');
    expect(snapshotResponse.requestId, 'req-1');
    expect(snapshot.hookConfigurationStamp, '9f2c41d0a7b3e5c6');
    // The sessions the helper calls live, which the tracker judges a holder
    // by.
    expect(snapshot.liveSessions, {
      'claude 019a6d42-1c3b-7e85-a2f4-5b9c8d7e6f10',
      'codex 019a5f3c-7b2e-7d41-9c08-3e5b1a6f2d90',
    });
    // The thread a codex window left by `/new` and still holds under, and
    // nothing on a row that says none (task 308).
    expect(
      snapshot.agents
          .firstWhere((row) => row.vendor == AgentVendor.codex)
          .previousThreadId,
      '019a5f3b-11c4-7a20-8e6d-2f4c9b0a7e15',
    );
    expect(
      snapshot.agents
          .firstWhere((row) => row.vendor == AgentVendor.claude)
          .previousThreadId,
      isNull,
    );

    // A reset of a login's week and of the week of its model, told already.
    final call = snapshot.limitCalls.single;
    expect(call.id, 'claude:c1@reset@1787184000');
    expect(call.kind, LimitCallKind.reset);
    expect(call.announced, isTrue);
    expect(call.quiet, isFalse);
    expect(call.used, 97);
    expect(call.facts.map((fact) => fact.reason.limit), [
      'seven_day',
      'model:Fable',
    ]);

    // A wrong value in the settings file, told already (task 558).
    final problems = snapshot.settingsProblems!;
    expect(problems.announced, isTrue);
    expect(
      problems.body(lookupAppLocalizations(const Locale('ru'))),
      'settings.conf, строка 4: runs.at_once — целое от 1 до 14, а стоит 40. '
      'Действует прежнее: 3. Других ошибок: 1.',
    );

    // A release found and its line put away (task 520).
    expect(
      snapshot.updates,
      Updates(
        ask: false,
        currentVersion: '0.6.0',
        checkedAt: DateTime.utc(2026, 8, 20),
        newer: (
          version: '0.6.1',
          page: Uri.parse(
            'https://github.com/vi-k/saqlume-mirror/releases/tag/v0.6.1',
          ),
          dismissed: true,
        ),
      ),
    );

    // Two changes of settings under the owner's lock (task 560): a line of the
    // settings file and what a session asks for.
    expect(snapshot.settingAsksMore, 2);
    final [line, asked] = snapshot.settingAsks;
    expect(line.id, 'f-0f1e2d3c4b5a6978');
    expect(line.sessionId, isNull);
    expect(
      line.change,
      isA<AgentPicturesChange>()
          .having((change) => change.now, 'now', AgentRunPolicy.allow)
          .having((change) => change.asked, 'asked', AgentRunPolicy.deny),
    );
    expect(
      asked.change,
      isA<AgentRunsChange>()
          .having((change) => change.now, 'now', AgentRunPolicy.ask)
          .having((change) => change.asked, 'asked', AgentRunPolicy.allow),
    );
    expect(
      (asked.sessionId, asked.sessionName, asked.sessionCwd, asked.why),
      (
        'codex-42-1755648000',
        'TT-2356 team_logger',
        '~/development/my/saqlume',
        'Builds wait for a press each time.',
      ),
    );
    expect(asked.askedAt, DateTime.utc(2026, 8, 19, 23, 59));

    // The limits of two logins: the shared one heard only the week, and `c1`
    // both windows.
    expect(snapshot.rateLimits, hasLength(2));
    expect(snapshot.rateLimits.first.accountSlot, isNull);
    expect(snapshot.rateLimits.first.windows.keys, [
      RateLimitWindowKind.sevenDay,
    ]);
    expect(
      snapshot.rateLimits.first.windows[RateLimitWindowKind.sevenDay],
      RateLimitWindow(usedPercentage: 90, resetsAt: DateTime.utc(2026, 8, 22)),
    );
    expect(
      snapshot.rateLimits.first.receivedAt,
      DateTime.utc(2026, 8, 19, 23, 50),
    );
    expect(snapshot.rateLimits.last.accountSlot, 'c1');
    expect(
      snapshot.rateLimits.last.windows[RateLimitWindowKind.fiveHour],
      RateLimitWindow(
        usedPercentage: 32.5,
        resetsAt: DateTime.utc(2026, 8, 20, 3),
      ),
    );
    expect(
      snapshot.rateLimits.last.windows[RateLimitWindowKind.sevenDay],
      RateLimitWindow(
        usedPercentage: 71,
        resetsAt: DateTime.utc(2026, 8, 24, 10),
      ),
    );
    expect(
      snapshot.rateLimits.last.receivedAt,
      DateTime.utc(2026, 8, 19, 23, 59, 30),
    );
    expect(snapshot.host.cpuPercent, 42.5);
    expect(snapshot.host.memoryCompressedBytes, 536870912);
    expect(snapshot.host.memoryPressure, MemoryPressureLevel.unknown);
    expect(snapshot.host.swapDeltaBytes, 1073741824);
    expect(snapshot.host.thermalState, ThermalLevel.serious);
    expect(snapshot.host.diskFreeBytes, 12884901888);
    expect(snapshot.host.diskFreePercent, 15);
    expect(snapshot.host.userProcessCount, 42);
    // saqlume's own doing rather than the machine's, and the one field of the
    // sample that a helper older than the row drawing it does not send.
    expect(snapshot.host.lidHeld, isTrue);
    expect(snapshot.settings.sleepMode, SleepMode.agentsOnly);
    // The fixture used to carry two empty lists, so neither the agent nor the
    // incident shape was read by anything on either side.
    expect(snapshot.topConsumers.first.programName, 'WindowServer');
    expect(snapshot.topConsumers.first.origin, ProcessOrigin.system);
    expect(snapshot.topConsumers.last.origin, ProcessOrigin.owner);
    // A field nobody reads on either side is a field that can rot, and these
    // are what a row is acted on by: the pair that names the process, and the
    // three facts the card is opened for.
    expect(snapshot.topConsumers.first.pid, 400);
    expect(
      snapshot.topConsumers.first.startedAt,
      DateTime.utc(2026, 8, 19, 20, 29, 5),
    );
    expect(snapshot.topConsumers.first.residentBytes, 121307136);
    expect(
      snapshot.topConsumers.first.programPath,
      '/System/Library/PrivateFrameworks/SkyLight.framework/Resources/'
      'WindowServer',
    );
    expect(snapshot.topConsumers.first.parentName, 'launchd');
    expect(snapshot.topConsumers.first.identity, isNotNull);
    // Which session a process came out of, on the row the fixture carries it
    // for: a process of another user never has one, and neither does a session's
    // own root process — a session is not something a session started.
    expect(snapshot.topConsumers[1].sessionId, 'codex-42-1755648000');
    expect(snapshot.topConsumers[1].sessionName, 'TT-2356 team_logger');
    expect(snapshot.topConsumers.first.sessionId, isNull);
    expect(snapshot.topConsumers.first.sessionName, isNull);
    // The claimed process launchd adopted is an orphan; a row without the key
    // is none, which is also what a helper too old to know sends.
    expect(snapshot.topConsumers[1].orphaned, isTrue);
    expect(snapshot.topConsumers.first.orphaned, isFalse);
    expect(snapshot.topConsumers.last.orphaned, isFalse);
    // One the session let go may be a build daemon, which is its own group.
    expect(snapshot.topConsumers[2].buildDaemon, BuildDaemon.gradle);
    expect(snapshot.topConsumers[2].group, ConsumerGroup.buildDaemons);
    expect(snapshot.topConsumers[1].buildDaemon, isNull);
    expect(snapshot.topConsumers[1].group, ConsumerGroup.orphans);
    // One the helper never stops says why; a row without the key can be asked
    // about, which is also what a helper too old to know sends.
    expect(snapshot.topConsumers.last.stopProtection, StopProtection.service);
    expect(snapshot.topConsumers.first.stopProtection, isNull);
    expect(snapshot.systemProcessesVisible, isTrue);
    expect(snapshot.agents.first.vendor, AgentVendor.codex);
    expect(snapshot.agents.first.state, AgentSessionState.working);
    expect(snapshot.agents.first.cwdBasename, 'saqlume');
    expect(
      snapshot.agents.first.startedAt,
      DateTime.parse('2026-08-19T21:30:00Z'),
    );
    // Who started the session travels beside the rest of it. The second agent in
    // the fixture is the case the field exists for: started by a program rather
    // than by the owner at a terminal.
    expect(snapshot.agents.first.startedBy, AgentSessionOrigin.owner);
    // The model and where the word came from: the owner's session named none and
    // shows the vendor's setting, the one a program started named its own. The
    // program that started that one rides beside it, and only it has one.
    expect(snapshot.agents.first.model, 'gpt-5.6-luna');
    expect(snapshot.agents.first.modelSource, ModelSource.configured);
    expect(snapshot.agents.first.parentName, isNull);
    expect(snapshot.agents.last.model, 'claude-haiku-4-5-20251001');
    expect(snapshot.agents.last.modelSource, ModelSource.reported);
    // How full the claude session's context is, as its status line said;
    // the codex session has no such line.
    expect(
      snapshot.agents.last.contextWindow,
      const ContextWindow(
        usedPercentage: 41.5,
        totalInputTokens: 123456,
        contextWindowSize: 1000000,
      ),
    );
    expect(snapshot.agents.first.contextWindow, isNull);
    // The login a claude session signs in with, as the word the alias gives
    // it; the codex session has none to give.
    expect(snapshot.agents.last.accountSlot, 'c2');
    expect(snapshot.agents.first.accountSlot, isNull);
    // The version of its program the claude session runs; the codex
    // session's path names none.
    expect(snapshot.agents.last.cliVersion, '2.1.312');
    expect(snapshot.agents.first.cliVersion, isNull);
    expect(snapshot.agents.last.parentName, 'bun');
    expect(
      snapshot.agents.last.parentPath,
      '~/.claude/plugins/cache/thedotmack/claude-mem/13.12.4/scripts/'
      'worker-service.cjs',
    );
    // And the plugin that program is, the word the row leads with.
    expect(snapshot.agents.last.parentPlugin, 'claude-mem');
    expect(snapshot.agents.first.parentPlugin, isNull);
    // The terminal a session with none of its own can be reached at. Held in
    // the fixture because it is a name both sides have to spell the same way,
    // and a side that spelled it differently would read nothing and say
    // nothing. See `docs/records/2026-09-09-session-parent-navigation-design.md`.
    expect(snapshot.agents.first.tty, isNull);
    expect(snapshot.agents.first.ancestorTty, 'ttys006');
    expect(snapshot.agents.first.reachableTty, 'ttys006');
    // And the session it was started from, which is the other question the same
    // climb answers. See
    // `docs/records/2026-09-12-parent-session-line-design.md`.
    expect(snapshot.agents.first.parentSessionName, 'arch');
    expect(snapshot.agents.last.parentSessionName, isNull);
    // The background job a conversation of Claude Code is, which a press opens
    // in the app's own console when no terminal shows it; a codex session is
    // no job. See `docs/records/2026-10-15-what-a-claude-viewer-shows-design.md`.
    expect(snapshot.agents.last.jobId, 'b7a261de');
    expect(snapshot.agents.first.jobId, isNull);
    // The checkout a session in a worktree belongs to, whose sections of the
    // owner's are the session's too; the codex session works in none.
    expect(snapshot.agents.last.project, '~/development/tez/monorepo');
    expect(snapshot.agents.first.project, isNull);
    // The name the owner gave a job's conversation and Claude Code lost.
    expect(snapshot.agents.last.forgottenName, 'observer');
    expect(snapshot.agents.first.forgottenName, isNull);
    // Which terminal the owner is sitting in. One name on the snapshot, and the
    // panel marks the row whose own terminal it is. See
    // `docs/records/2026-09-09-owner-terminal-highlight-design.md`.
    expect(snapshot.ownerTerminal, 'ttys041');
    expect(snapshot.agents.last.startedBy, AgentSessionOrigin.program);
    // How long a session has been at work rides beside its load: the first
    // agent works and says since when, the second is a reading of processor use
    // and honestly says nothing.
    expect(
      snapshot.agents.first.workingSince,
      DateTime.parse('2026-08-19T23:50:00Z'),
    );
    expect(snapshot.agents.last.workingSince, isNull);
    // Whether the first of the three sources is still speaking. The first
    // agent's hooks last reached the helper a quarter of an hour before this
    // snapshot and its own file draws the row now; the second never had a hook
    // event at all. Held in the fixture because a row drawn from a hook that
    // went silent long ago is a row about to be wrong, and this is the only
    // field that says so. See
    // `docs/records/2026-09-11-stale-hook-state-report.md`.
    expect(
      snapshot.agents.first.lastHookEventAt,
      DateTime.parse('2026-08-19T23:45:00Z'),
    );
    expect(snapshot.agents.last.lastHookEventAt, isNull);
    // When the conversation began, a day before its process: the first row
    // was resumed. The second's conversation is not known.
    expect(
      snapshot.agents.first.conversationStartedAt,
      DateTime.parse('2026-08-18T09:15:00Z'),
    );
    expect(snapshot.agents.last.conversationStartedAt, isNull);
    expect(snapshot.agents.last.name, 'observer-sessions-e2');
    // A conversation Claude Code keeps without a process: a list of its own
    // beside the sessions, and a row after them in the block. See
    // `docs/records/2026-10-15-every-claude-background-session-in-the-panel-design.md`.
    final unloaded = snapshot.unloadedSessions.single;
    expect(unloaded.id, 'job-claude-501-bb0b8993');
    expect(unloaded.vendor, AgentVendor.claude);
    expect(unloaded.jobId, 'bb0b8993');
    // What a tracker names the conversation's holder by.
    expect(unloaded.conversationId, '7c1a2e40-5d3b-4f6a-9e8c-1b2d3f4a5c6e');
    expect(unloaded.name, 'dartboard');
    expect(unloaded.cwd, '~/development/my/dartboard');
    expect(unloaded.cwdBasename, 'dartboard');
    expect(unloaded.jobState, 'done');
    expect(unloaded.unloadedAt, DateTime.utc(2026, 10, 15, 3, 15, 22, 246));
    // The login the job saved, which the conversation goes on with.
    expect(unloaded.accountSlot, 'c1');
    // And the Claude Code that last ran it.
    expect(unloaded.cliVersion, '2.1.309');
    // And the conversation History shows while the job sleeps and while
    // Claude Code wakes it.
    expect(
      unloaded.conversation,
      const ConversationMark(
        key: 'claude:7c1a2e40-5d3b-4f6a-9e8c-1b2d3f4a5c6e',
        length: 42,
      ),
    );
    // And a tab that shows those conversations, in one it could not name and
    // stopped by Ctrl+Z: a list of its own too, and a row after them. See
    // `docs/records/2026-10-15-what-a-claude-viewer-shows-design.md`.
    final viewer = snapshot.viewers.single;
    expect(viewer.id, 'viewer-claude-501-51840-1792034400000000');
    expect(viewer.vendor, AgentVendor.claude);
    expect(viewer.name, 'claude agents');
    expect(viewer.pid, 51840);
    expect(viewer.startedAt, DateTime.utc(2026, 10, 15, 3, 20));
    expect(viewer.tty, 'ttys012');
    expect(viewer.ttyLeader, 51102);
    expect(viewer.cwd, '~/development/my/saqlume');
    expect(viewer.cwdBasename, 'saqlume');
    expect(viewer.inConversation, isTrue);
    expect(viewer.stopped, isTrue);
    expect(snapshot.agentRows.map((row) => row.id), [
      ...snapshot.agents.map((agent) => agent.id),
      'job-claude-501-bb0b8993',
      'viewer-claude-501-51840-1792034400000000',
    ]);
    final unloadedRow = snapshot.agentRows[snapshot.agents.length];
    expect(unloadedRow.state, AgentSessionState.unloaded);
    expect(unloadedRow.unloaded, same(unloaded));
    expect(unloadedRow.pid, isNull);
    // Its row is opened by the same job as a live conversation's, and says
    // the login as a live conversation's does.
    expect(unloadedRow.jobId, 'bb0b8993');
    expect(unloadedRow.accountSlot, 'c1');
    expect(unloadedRow.cliVersion, '2.1.309');
    expect(unloadedRow.conversation, same(unloaded.conversation));
    // The viewer's row is its tab and nothing else.
    expect(snapshot.agentRows.last.state, AgentSessionState.viewer);
    expect(snapshot.agentRows.last.viewer, same(viewer));
    expect(snapshot.agentRows.last.tty, 'ttys012');
    expect(snapshot.agentRows.last.reachableTty, 'ttys012');
    expect(snapshot.agentRows.last.jobId, isNull);
    // A phone a session holds, by the phone's own name, with the owner and
    // a session that has ended waiting behind it. See
    // `docs/records/2026-11-04-device-lease-design.md`.
    final lease = snapshot.deviceLeases.values.single;
    expect(snapshot.deviceLeases.keys.single, 'R5CX61HDS1H');
    expect(lease.device, 'R5CX61HDS1H');
    expect(lease.platform, 'android');
    expect(lease.until, DateTime.utc(2026, 8, 20, 4));
    expect(lease.apps, ['com.example.app']);
    final holder = lease.holder as SessionHolder;
    expect(holder.vendor, 'codex');
    expect(holder.name, 'TT-2356 team_logger');
    expect(holder.cwd, '~/development/my/saqlume');
    expect(holder.rowId, snapshot.agents.first.id);
    expect(holder.live, isTrue);
    expect(lease.waiting.first.holder, isA<OwnerHolder>());
    expect(lease.waiting.first.until, DateTime.utc(2026, 8, 20, 1));
    final ended = lease.waiting.last.holder as SessionHolder;
    expect(ended.vendor, 'claude');
    expect(ended.name, isNull);
    expect(ended.live, isFalse);
    expect(lease.waiting.last.until, DateTime.utc(2026, 8, 20, 0, 30));
    // It will do with another device too, which is shut down.
    expect(lease.waiting.first.among, isEmpty);
    expect(lease.waiting.last.among, ['Galaxy A55 5G', 'iPhone 17']);
    final away = snapshot.deviceQueues.values.single;
    expect(away.device, 'B3712645-07E7-41D3-A5BD-5695618B793E');
    expect((away.title, away.platform, away.off), ('iPhone 17', 'ios', true));
    expect(away.waiting.single, lease.waiting.last);
    // What was done to phones no lease covered, newest first: one entry with
    // an application and a live holder, one without either.
    final journal = snapshot.deviceLeaseJournal;
    expect(journal, hasLength(2));
    expect(journal.first.device, 'R5CX61HDS1H');
    expect(journal.first.platform, 'android');
    expect(journal.first.at, DateTime.utc(2026, 8, 20, 0, 10));
    expect(journal.first.what, 'adb install');
    expect(journal.first.app, 'com.other.app');
    final journalHolder = journal.first.holder as SessionHolder;
    expect(journalHolder.name, 'observer-sessions-e2');
    expect(journalHolder.rowId, 'claude-4498-1787998000');
    expect(journalHolder.live, isTrue);
    expect(journal.last.device, '00008110-001600DE0E0B801E');
    expect(journal.last.what, 'devicectl device uninstall app');
    expect(journal.last.app, isNull);
    expect((journal.last.holder as SessionHolder).live, isFalse);
    // The heavy runs' desk, held by the owner: a holder of a known session
    // with its lock, one of none still taking its place and stopping, a
    // waiter, and two places outside the queue, one with its file's label.
    // A field no build knows is no hindrance (task 151). The cores of the Mac,
    // what a holder's tree uses, and three sessions' runs past the queue, one
    // for each reason, follow the places; a row of a kind none knows is left
    // out (task 150).
    final desk = snapshot.loadDesk!;
    expect(desk.cpus, 14);
    expect(desk.bypassing, 3);
    expect(desk.held, isTrue);
    expect(desk.places, 4);
    expect(desk.share, const LoadShare(cpus: 3, memoryMb: 8192));
    expect(desk.files, isFalse);
    expect(desk.holders, [
      LoadHolder(
        token: '0123456789abcdef0123456789abcdef',
        place: 1,
        session: snapshot.agents.first.id,
        sessionName: 'TT-2356 team_logger',
        cwd: '/Users/me/development/my/saqlume/.claude/worktrees/load-desk',
        label: 'check.sh --fast',
        command: const ['scripts/check.sh', '--fast'],
        since: DateTime.utc(2026, 8, 19, 23, 40),
        heldSince: DateTime.utc(2026, 8, 19, 23, 48),
        cores: 6.9,
        share: const LoadShare(cpus: 7, memoryMb: 9216),
      ),
      LoadHolder(
        token: 'fedcba9876543210fedcba9876543210',
        place: 2,
        cwd: '/Users/me/development/my/hisbible',
        label: 'swift test',
        command: const ['swift', 'test'],
        since: DateTime.utc(2026, 8, 19, 23, 55),
        stopping: true,
      ),
    ]);
    expect(desk.waiting, [
      LoadWaiter(
        token: '00112233445566778899aabbccddeeff',
        position: 1,
        cwd: '/Users/me/development/my/denary',
        label: 'tlc Queue',
        command: const ['tlc', 'Queue'],
        since: DateTime.utc(2026, 8, 19, 23, 58),
        passedBy: true,
      ),
    ]);
    expect(desk.orders, 3);
    expect(desk.outside, [
      const LoadTakenPlace(place: 3, label: 'hisbible check.sh'),
      const LoadTakenPlace(place: 4),
      LoadSessionRun(
        runKey: '81234-1787183100000000',
        session: 'claude-81000-1787180000000000',
        sessionName: 'saqlume-150',
        cwd: '/Users/me/development/my/saqlume/.claude/worktrees/runs-outside',
        command: const ['flutter', 'test'],
        since: DateTime.utc(2026, 8, 19, 23, 45),
        noticedAt: DateTime.utc(2026, 8, 19, 23, 47),
        cores: 12.4,
        why: LoadRunWhy.noWrapper,
        told: true,
      ),
      LoadSessionRun(
        runKey: '81300-1787183200000000',
        session: 'codex-42-1755648000',
        cwd: '/Users/me/development/my/hisbible',
        command: const ['swift', 'test'],
        since: DateTime.utc(2026, 8, 19, 23, 46, 40),
        noticedAt: DateTime.utc(2026, 8, 19, 23, 48, 40),
        cores: 6,
        why: LoadRunWhy.sandbox,
        told: false,
      ),
      LoadSessionRun(
        runKey: '81400-1787183300000000',
        session: 'codex-42-1755648000',
        sessionName: 'TT-2356 team_logger',
        cwd: '/Users/me/development/my/denary',
        command: const ['make', '-j8'],
        since: DateTime.utc(2026, 8, 19, 23, 48, 20),
        noticedAt: DateTime.utc(2026, 8, 19, 23, 50, 20),
        cores: 5.5,
        why: LoadRunWhy.notQueued,
        told: true,
      ),
    ]);
    expect(snapshot.incidents.single.ruleId, 'memory_pressure');
    expect(snapshot.incidents.single.severity, IncidentSeverity.warning);
    expect(snapshot.incidents.single.status, IncidentStatus.active);
    expect(snapshot.incidents.single.openedAt, DateTime.utc(2026, 8, 20));
    expect(errorResponse.error!.code, 'incompatible_protocol');

    final requestRoundTrip = ProtocolCodec.decodeRequest(
      ProtocolCodec.encodeRequest(request),
    );
    final snapshotRoundTrip = ProtocolCodec.decodeResponse(
      jsonEncode(snapshotResponse.toJson()),
    );
    final errorRoundTrip = ProtocolCodec.decodeResponse(
      jsonEncode(errorResponse.toJson()),
    );

    expect(requestRoundTrip, request);
    expect(snapshotRoundTrip, snapshotResponse);
    expect(errorRoundTrip, errorResponse);
  });

  test('accepts whole-second and fractional Swift timestamps', () {
    expect(
      requiredDateTime({'at': '2026-08-21T13:14:15Z'}, 'at'),
      DateTime.utc(2026, 8, 21, 13, 14, 15),
    );
    expect(
      requiredDateTime({'at': '2026-08-21T13:14:15.250Z'}, 'at'),
      DateTime.utc(2026, 8, 21, 13, 14, 15, 250),
    );
  });

  test('names both versions instead of discarding a foreign request', () {
    expect(
      () => ProtocolCodec.decodeRequest(
        fixture('hello-request')
            .replaceFirst('"protocol_version":1', '"protocol_version":2'),
      ),
      throwsA(
        isA<ProtocolVersionMismatch>()
            .having((error) => error.expected, 'expected', protocolVersion)
            .having((error) => error.actual, 'actual', 2),
      ),
    );
  });

  test('names both versions instead of discarding a foreign response', () {
    expect(
      () => ProtocolCodec.decodeResponse(
        '{"protocol_version":7,"request_id":"req-1","type":"hello",'
        '"error":{"code":"unsupported_protocol_version","message":"v7"}}',
      ),
      throwsA(
        isA<ProtocolVersionMismatch>()
            .having((error) => error.expected, 'expected', protocolVersion)
            .having((error) => error.actual, 'actual', 7),
      ),
    );
  });

  test('reads the envelope of a foreign response before the version gate', () {
    final response = ProtocolCodec.decodeResponseIgnoringVersion(
      '{"protocol_version":7,"request_id":"req-1","type":"hello",'
      '"error":{"code":"unsupported_protocol_version","message":"v7"}}',
    );

    expect(response.protocolVersion, 7);
    expect(response.requestId, 'req-1');
    expect(response.error?.code, 'unsupported_protocol_version');
  });

  test('rejects a response containing payload and error', () {
    expect(
      () => ProtocolCodec.decodeResponse(
        '{"protocol_version":1,"request_id":"req-1","type":"snapshot",'
        '"payload":{},"error":{"code":"bad","message":"bad"}}',
      ),
      throwsA(const FormatException('Invalid saqlume protocol message')),
    );
  });

  test('rejects responses without a nonempty request ID', () {
    for (final message in [
      '{"protocol_version":1,"type":"snapshot","payload":{}}',
      '{"protocol_version":1,"request_id":null,"type":"snapshot","payload":{}}',
      '{"protocol_version":1,"request_id":"","type":"snapshot","payload":{}}',
    ]) {
      expect(
        () => ProtocolCodec.decodeResponse(message),
        throwsA(const FormatException('Invalid saqlume protocol message')),
      );
    }
  });

  test('rejects non-object request and success payloads', () {
    for (final payload in ['null', '[]', '42']) {
      expect(
        () => ProtocolCodec.decodeRequest(
          '{"protocol_version":1,"request_id":"req-1","type":"hello","payload":$payload}',
        ),
        throwsA(const FormatException('Invalid saqlume protocol message')),
      );
      expect(
        () => ProtocolCodec.decodeResponse(
          '{"protocol_version":1,"request_id":"req-1","type":"snapshot","payload":$payload}',
        ),
        throwsA(const FormatException('Invalid saqlume protocol message')),
      );
    }
  });

  test('normalizes malformed JSON errors', () {
    expect(
      () => ProtocolCodec.decodeResponse('{"protocol_version":1'),
      throwsA(const FormatException('Invalid saqlume protocol message')),
    );
  });

  test('carries every vendor this build knows, and only those', () {
    for (final vendor in AgentVendor.values) {
      expect(agentVendorFromJson(agentVendorToJson(vendor)), vendor);
    }
    expect(agentVendorToJson(AgentVendor.agy), 'agy');
  });

  test('rejects domain values outside the shared wire contract', () {
    final unknownVendor = ProtocolCodec.decodeResponse(
      snapshotResponse(
        agents: '[{"id":"agent-1","vendor":"unknown","state":"working","cwd_basename":"saqlume"}]',
      ),
    );
    expect(
      () => Snapshot.fromJson(unknownVendor.payload!),
      throwsA(const FormatException('Invalid saqlume protocol message')),
    );

    for (final memoryUsedBytes in [
      '-1',
      '9223372036854775808',
      '18446744073709551616',
    ]) {
      final response = ProtocolCodec.decodeResponse(
        snapshotResponse(memoryUsedBytes: memoryUsedBytes),
      );
      expect(
        () => Snapshot.fromJson(response.payload!),
        throwsA(const FormatException('Invalid saqlume protocol message')),
      );
    }

    for (final response in [
      snapshotResponse(memoryPressure: 'unsupported'),
      snapshotResponse(userProcessCount: '-1'),
    ]) {
      final decoded = ProtocolCodec.decodeResponse(response);
      expect(
        () => Snapshot.fromJson(decoded.payload!),
        throwsA(const FormatException('Invalid saqlume protocol message')),
      );
    }
  });

  /// Equality reads a payload as JSON — a map is the same map whatever order
  /// its keys arrived in — and the hash read the encoded text, which is not.
  /// Two envelopes this class calls equal came out with different hashes, so
  /// either of them in a `Set` or as a `Map` key could not find the other.
  test('envelopes equal by payload hash the same', () {
    const first = RequestEnvelope(
      protocolVersion: protocolVersion,
      requestId: 'ui-1',
      type: 'set_settings',
      payload: {
        'theme': 'dark',
        'compact_blocks': [
          {'kind': 'agents', 'shown': true},
        ],
      },
    );
    const second = RequestEnvelope(
      protocolVersion: protocolVersion,
      requestId: 'ui-1',
      type: 'set_settings',
      payload: {
        'compact_blocks': [
          {'shown': true, 'kind': 'agents'},
        ],
        'theme': 'dark',
      },
    );

    expect(first, second);
    expect(first.hashCode, second.hashCode);
    expect({first, second}, hasLength(1));
  });

  /// A snapshot is read once and handed to both windows and every page in them.
  /// What came off the wire was handed out as it was built — a growable list —
  /// so a page that sorted «its» agents in place would have sorted them for
  /// everyone, and nothing would have said so.
  test('what came off the wire cannot be edited afterwards', () {
    final snapshot = Snapshot.fromJson(
      snapshotJson(
        settings: settingsJson(mutedSessions: const ['process-1']),
        topConsumers: [topConsumerJson()],
      ),
    );

    expect(() => snapshot.agents.clear(), throwsUnsupportedError);
    expect(() => snapshot.incidents.clear(), throwsUnsupportedError);
    expect(() => snapshot.topConsumers.clear(), throwsUnsupportedError);
    expect(() => snapshot.unloadedSessions.clear(), throwsUnsupportedError);
    expect(() => snapshot.viewers.clear(), throwsUnsupportedError);
    expect(
      () => snapshot.settings.mutedSessions.clear(),
      throwsUnsupportedError,
    );
    expect(
      () => snapshot.settings.ruleSensitivities.clear(),
      throwsUnsupportedError,
    );
  });

  /// A helper older than the list sends none, and the block has the sessions
  /// alone; an entry that is not an object is passed over, as a process row's
  /// is.
  test('a snapshot without conversations unloaded has none', () {
    final before = Snapshot.fromJson(
      snapshotJson()..remove('unloaded_sessions'),
    );
    final odd = Snapshot.fromJson(
      snapshotJson()
        ..['unloaded_sessions'] = [
          'job-claude-501-bb0b8993',
          unloadedSessionJson(),
        ],
    );

    expect(before.unloadedSessions, isEmpty);
    expect(before.agentRows, isEmpty);
    expect(odd.unloadedSessions.single.jobId, 'bb0b8993');
  });

  /// A helper older than the list sends none; an entry that is not an object
  /// is passed over.
  test('a snapshot without viewers has none', () {
    final before = Snapshot.fromJson(snapshotJson()..remove('viewers'));
    final odd = Snapshot.fromJson(
      snapshotJson()
        ..['viewers'] = ['viewer-claude-501-51840', viewerSessionJson()],
    );

    expect(before.viewers, isEmpty);
    expect(before.agentRows, isEmpty);
    expect(odd.viewers.single.name, 'claude agents');
    expect(odd.viewers.single.inConversation, isFalse);
    expect(odd.viewers.single.stopped, isFalse, reason: 'a helper before it');
  });

  /// What the job's file did not say is left unsaid rather than made up.
  test('an unloaded conversation needs only its job and its folder', () {
    final snapshot = Snapshot.fromJson(
      snapshotJson(
        unloadedSessions: [
          unloadedSessionJson(name: null, jobState: null, unloadedAt: null),
        ],
      ),
    );

    final unloaded = snapshot.unloadedSessions.single;
    expect(unloaded.name, isNull);
    expect(unloaded.jobState, isNull);
    expect(unloaded.unloadedAt, isNull);
    expect(unloaded.accountSlot, isNull);
    expect(unloaded.asRow.accountSlot, isNull);
    expect(unloaded.asRow.cwdBasename, 'dartboard');
    // A helper too old to say whose it is.
    expect(unloaded.own, isNull);
    expect(unloaded.asRow.own, isNull);
  });

  /// A codex thread codex's server let go is the same grey row, with its
  /// thread and no job: a thread row, whose bin is `codex delete` and whose
  /// press is `codex resume`.
  test('an unloaded codex thread is a thread row', () {
    final snapshot = Snapshot.fromJson(
      snapshotJson(unloadedSessions: [unloadedThreadJson(own: true)]),
    );

    final unloaded = snapshot.unloadedSessions.single;
    expect(unloaded.jobId, isNull);
    expect(unloaded.threadId, '01a164ad-82ff-7c60-b8ab-944bee4e580a');
    final row = snapshot.agentRows.single;
    expect(row.vendor, AgentVendor.codex);
    expect(row.state, AgentSessionState.unloaded);
    expect(row.isThreadRow, isTrue);
    expect(row.jobId, isNull);
    expect(row.threadId, '01a164ad-82ff-7c60-b8ab-944bee4e580a');
    expect(row.cwd, '~/development/my/saqlume');
    expect(row.own, isTrue);
  });

  /// Whose the conversation is, by its job: a press on the row asks before
  /// it gives a foreign one Saqlume's terminal.
  test('an unloaded conversation says whether it is the owner\'s', () {
    UnloadedSession unloaded(bool own) => Snapshot.fromJson(
      snapshotJson(unloadedSessions: [unloadedSessionJson(own: own)]),
    ).unloadedSessions.single;
    expect(unloaded(true).own, isTrue);
    expect(unloaded(true).asRow.own, isTrue);
    expect(unloaded(false).asRow.own, isFalse);
  });

  /// The largest count there is is still a count: what a byte count refuses is
  /// being negative, and nothing else. A number too large for an `int` never
  /// reaches this — it decodes as a double and is refused as the wrong type.
  test('the largest byte count there is, is one', () {
    expect(
      HostSample(
        capturedAt: DateTime.utc(2026, 8, 20),
        cpuPercent: 42.5,
        memoryUsedBytes: 9223372036854775807,
        memoryTotalBytes: 9223372036854775807,
      ).memoryUsedBytes,
      9223372036854775807,
    );
  });

  test(
    'HostSample constructor rejects byte counts outside the shared range',
    () {
      for (final memory in [-1, -1024]) {
        expect(
          () => HostSample(
            capturedAt: DateTime.utc(2026, 8, 20),
            cpuPercent: 42.5,
            memoryUsedBytes: memory,
            memoryTotalBytes: 1,
          ),
          throwsA(const FormatException('Invalid saqlume protocol message')),
        );
        expect(
          () => HostSample(
            capturedAt: DateTime.utc(2026, 8, 20),
            cpuPercent: 42.5,
            memoryUsedBytes: 1,
            memoryTotalBytes: memory,
          ),
          throwsA(const FormatException('Invalid saqlume protocol message')),
        );
      }
    },
  );
}
