import 'dart:async';
import 'dart:io' show ProcessResult;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/agents/desk/capture_book.dart';
import 'package:saqlume/agents/desk/privacy_prompt.dart';
import 'package:saqlume/agents/desk/run_book.dart';
import 'package:saqlume/app/app_controller.dart';
import 'package:saqlume/app/outside_queues.dart';
import 'package:saqlume/core/ipc/helper_client.dart';
import 'package:saqlume/core/model/settings.dart';
import 'package:saqlume/launch/launch_controller.dart';
import 'package:saqlume/launch/limits_poller.dart';
import 'package:saqlume/project/git_ignore_offers.dart';
import 'package:saqlume/project/git_presence.dart';
import 'package:saqlume/project/git_watch.dart';
import 'package:saqlume/project/watched_file.dart';
import 'package:saqlume/tracker/tracker_saving.dart';
import 'package:saqlume/window/agent_versions.dart';
import 'package:saqlume/window/saqlume_app.dart';
import 'package:saqlume/window/shown_project.dart';
import 'package:saqlume/window/window_controller.dart';
import 'package:saqlume/window/window_layout.dart';

import 'fake_console_pty.dart';
import 'fake_helper.dart';
import 'fake_launch_store.dart';
import 'hand_ticker.dart';
import 'list_memory.dart';
import 'right_fold.dart';
import 'snapshot_fixtures.dart';
import 'window_consoles.dart';

typedef WindowCase = ({
  AppController controller,
  WindowController window,
  ListMemory memory,
  WindowConsoles consoles,
  LaunchController launches,
  ShownProject shownProject,
});

/// The window as `main` builds it, with a layout and a memory of the case's
/// own, and consoles on [world]: no pty and no `claude` behind them.
/// [builtAt] and [showBuildMoments] are what `main` reads off the bundle and
/// the build mode. Launches are remembered in a store of the case's own, and
/// no folder is chosen unless the case says.
///
/// [runs] is the book of an agent's commands behind the controller: none,
/// as in the test host, unless a case is about them; [captures] the same for
/// the pictures agents ask for. [outside] asks the commands of the queues of
/// other programs, none unless a case is about them.
///
/// [centreOnly] folds the right side: for the cases whose subject is a page
/// of the centre, which would otherwise meet a second memory chart there and
/// read the wrong one. The left side stands always, the agents' list in it:
/// such a case looks for the page's own inside `window-centre`.
///
/// [signsFollowView] is the app's: a case that says yes has no snapshot whose
/// signs would keep the window from settling.
///
/// [staleGrace] is the controller's: the case's clock stands still, so a case
/// about what the window says over stale data hands in none.
///
/// [watchGit] makes the window's own watch of the console's checkout: one
/// that finds no git and watches no folder unless the case answers for it
/// ([fakeGitWatch]).
///
/// [gitIgnore] is what git says of the project's `.tracker`: nothing unless
/// the case hands one in, which goes with the window.
///
/// The case's `shownProject` is what the console in the centre told the
/// panel ([ShownProject]).
Future<WindowCase> openWindow(
  WidgetTester tester,
  FakeHelper helper, {
  Size size = const Size(1400, 900),
  WindowLayout? layout,
  bool centreOnly = false,
  AppTheme? initialTheme,
  Map<String, Object?>? snapshot,
  DateTime? now,
  FakeConsoleWorld? world,
  DateTime? builtAt,
  bool showBuildMoments = true,
  LaunchController? launches,
  FolderChooser? chooseFolder,
  RunBook? runs,
  OutsideQueues? outside,
  CaptureBook? captures,
  PrivacyPromptBook? privacyPrompts,
  bool signsFollowView = false,
  bool signsMayMove = true,
  LimitsPoller? limits,
  Duration staleGrace = AppController.defaultStaleGrace,
  GitWatch Function()? watchGit,
  GitPresence Function()? watchRepository,
  AgentVersions? agentVersions,
  TrackerSaving? trackerSaving,
  GitIgnoreOffers? gitIgnore,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  var shape = layout ?? WindowLayout.initial;
  if (centreOnly) {
    shape = shape.foldedRight();
  }
  final memory = ListMemory(shape.encode());
  final window = WindowController(memory: memory, layout: shape);
  addTearDown(window.dispose);
  final controller = AppController(
    client: HelperClient(transport: helper, delay: helper.waitBeforeReconnect),
    values: window.values,
    clock: () => now ?? DateTime.parse(fixedCapturedAt),
    ticker: noTicker,
    staleGrace: staleGrace,
    // What `main` does: the centre opens on what it showed last. The job's
    // state.json is not asked after: the case has no `~/.claude`.
    section: shape.centre,
    centreJob: shape.centreJob,
    centreProject: shape.centreProject,
    runs: runs,
    outside: outside,
    captures: captures,
    privacyPrompts: privacyPrompts,
  );
  addTearDown(controller.dispose);
  final consoles = windowConsoles(world: world);
  final launching = launches ?? caseLaunches();
  final shownProject = ShownProject();
  addTearDown(shownProject.dispose);
  final watchedFiles = WatchedFiles();
  addTearDown(watchedFiles.dispose);
  final ignore = gitIgnore ?? GitIgnoreOffers.off();
  addTearDown(ignore.dispose);
  await tester.pumpWidget(
    SaqlumeApp(
      controller: controller,
      window: window,
      consoles: consoles.conductor,
      links: consoles.links,
      bottoms: consoles.bottoms,
      shownProject: shownProject,
      watchedFiles: watchedFiles,
      gitIgnore: ignore,
      watchGit: watchGit ?? () => fakeGitWatch(),
      watchRepository: watchRepository ?? FoundRepository.new,
      launches: launching,
      chooseFolder: chooseFolder ?? chooseNoFolder,
      limits: limits,
      initialTheme: initialTheme,
      builtAt: builtAt,
      showBuildMoments: showBuildMoments,
      signsFollowView: signsFollowView,
      signsMayMove: signsMayMove,
      agentVersions: agentVersions,
      trackerSaving: trackerSaving,
    ),
  );
  await tester.pumpAndSettle();
  if (snapshot != null) {
    helper.publish(snapshot);
    await tester.pumpAndSettle();
  }
  return (
    controller: controller,
    window: window,
    memory: memory,
    consoles: consoles,
    launches: launching,
    shownProject: shownProject,
  );
}

/// The launches of a case: a store of its own, a home with nothing in it,
/// and every folder there.
LaunchController caseLaunches({FakeLaunchStore? store}) {
  final launches = LaunchController(
    store: store ?? FakeLaunchStore(),
    home: '/Users/owner',
    listHome: () async => const [],
    folderExists: (_) => true,
  );
  addTearDown(launches.dispose);
  return launches;
}

/// The owner cancels every choice of a folder.
Future<String?> chooseNoFolder({
  required bool hidden,
  String? startingAt,
}) async => null;

/// The host telling the window something, the way AppKit does.
Future<void> hostSays(
  WidgetTester tester,
  String method,
  Map<String, Object?> arguments,
) async {
  await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .handlePlatformMessage(
        'saqlume/window',
        const StandardMethodCodec().encodeMethodCall(
          MethodCall(method, arguments),
        ),
        (_) {},
      );
  await tester.pumpAndSettle();
}

/// The host asking the window something and waiting for the answer, the way
/// AppKit does: the answer may take the window's own time, a second of it at
/// Cmd-Q.
Future<Object?> hostAsks(
  WidgetTester tester,
  String method, [
  Map<String, Object?>? arguments,
]) async {
  const codec = StandardMethodCodec();
  var answered = false;
  Object? answer;
  // Not awaited: an answer that waits for a timer of the window's waits for
  // the pumps below.
  unawaited(
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          'saqlume/window',
          codec.encodeMethodCall(MethodCall(method, arguments)),
          (data) {
            answered = true;
            answer = data == null ? null : codec.decodeEnvelope(data);
          },
        ),
  );
  for (var turn = 0; turn < 50 && !answered; turn++) {
    await tester.pump(
      turn == 0 ? Duration.zero : const Duration(milliseconds: 100),
    );
  }
  expect(answered, isTrue, reason: 'the window did not answer $method');
  await tester.pumpAndSettle();
  return answer;
}

/// The word that there is a repository, whatever the disk says and with no
/// project in the centre too, for the cases that want the Git tab for its
/// blocks: a case of a project outside git passes a [GitPresence].
class FoundRepository extends GitPresence {
  @override
  bool get found => true;

  @override
  void follow(Set<String> folders) {}

  @override
  void again() {}
}

/// A [GitWatch] that spawns no git and watches no folder. [changes] says how
/// many paths `git status` names, by the folder asked; [asked] hears each
/// question as `folder command`. Without [changes] it finds no git at all.
GitWatch fakeGitWatch({Map<String, int>? changes, List<String>? asked}) {
  if (changes == null) {
    return GitWatch(
      findGit: () => null,
      watch: (_) => const Stream<String>.empty(),
    );
  }
  return GitWatch(
    findGit: () => '/opt/homebrew/bin/git',
    runner: (_) => (arguments, {required folder}) async {
      asked?.add('$folder ${arguments.first}');
      final answer = switch (arguments.first) {
        'status' => [
          for (var i = 0; i < (changes[folder] ?? 0); i++) ' M lib/f$i.dart',
          '',
        ].join('\u0000'),
        'log' => '',
        _ => '0\t0\n',
      };
      return ProcessResult(0, 0, answer, '');
    },
    watch: (_) => const Stream<String>.empty(),
  );
}
