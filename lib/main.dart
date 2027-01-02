import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'agents/desk/agent_desk.dart';
import 'agents/desk/capture_book.dart';
import 'agents/desk/consent.dart';
import 'agents/desk/desktop_pictures.dart';
import 'agents/desk/privacy_prompt.dart';
import 'agents/desk/run_book.dart';
import 'agents/desk/run_journal.dart';
import 'agents/desk/screen_capture.dart';
import 'app/action_log.dart';
import 'app/app_controller.dart';
import 'app/build_stamp.dart';
import 'app/dashboard_section.dart';
import 'app/error_log.dart';
import 'app/fallback_agents.dart';
import 'app/outside_queue_command.dart';
import 'app/outside_queues.dart';
import 'console/bottom_memory.dart';
import 'console/bottom_terminal.dart';
import 'console/claude_theme.dart';
import 'console/compaction_waits.dart';
import 'console/console_conductor.dart';
import 'console/console_launch.dart';
import 'console/console_link.dart';
import 'console/console_pty.dart';
import 'console/console_session.dart';
import 'console/job_removal.dart';
import 'console/project_history.dart';
import 'console/saqlume_run_bin.dart';
import 'console/sent_prompts.dart' show sentPrompts;
import 'console/session_heading.dart' show StatusBarItem;
import 'console/shell_place.dart';
import 'core/ipc/helper_client.dart';
import 'core/ipc/helper_endpoint.dart';
import 'core/ipc/unix_socket_transport.dart';
import 'core/mcp/claude_mcp_registration.dart';
import 'core/model/agent_session.dart' show AgentVendor;
import 'core/model/settings.dart';
import 'core/model/window_values.dart';
import 'core/native/native_control.dart';
import 'core/platform/host_commands.dart';
import 'core/platform/linux_host.dart';
import 'core/platform/places.dart';
import 'core/platform/session_environment.dart';
import 'highlight/prism.dart' show prismLicense;
import 'l10n/app_localizations.dart';
import 'launch/claude_trust.dart';
import 'launch/launch_controller.dart';
import 'launch/limits_poller.dart';
import 'project/review_states.dart' show reviewStates;
import 'project/saqlume_folder.dart';
import 'project/watched_file.dart';
import 'project/worktree_facts.dart' show findGit, gitRunner;
import 'tracker/tracker_push.dart';
import 'tracker/tracker_saving.dart';
import 'tracker/tracker_task_view.dart' show trackerFeedLog;
import 'window/agent_versions.dart';
import 'window/consent_plaque.dart';
import 'window/linux_pages.dart';
import 'window/native_window_memory.dart';
import 'window/saqlume_app.dart';
import 'window/shown_project.dart';
import 'window/window_controller.dart';
import 'window/window_settings_sync.dart';

Future<void> main() async {
  // First of all: what an agent compares with the moment of the build to
  // tell whether the window it pictures runs the change it just made.
  final startedAt = DateTime.now();
  WidgetsFlutterBinding.ensureInitialized();
  final environment = Platform.environment;
  final home = environment['HOME'] ?? '';
  // Read once, here: the window compares it with what the helper says in
  // the handshake, and a helper of another release is one a reinstall left
  // registered against a bundle that is gone.
  final version = bundleVersion();
  // Once, here, rather than whenever it is asked: the answer cannot change
  // while the process runs.
  final builtAt = buildMoment();
  // Next, before anything can go wrong: the journal a user sends with an
  // issue, from «Help → Save Log…».
  final errors =
      ErrorLog.open(
          directory: errorLogPath(home),
          home: home,
          meta: errorLogMeta(version: version, builtAt: builtAt),
          // Asked as the journal is saved: on Linux the helper's service
          // names the folder, and is asked later than this.
          helperLogs: () => helperLogPath(home),
          actionLogs: actionLogPath(home),
          crashReports: crashReportPath(home),
        )
        ..catchErrors()
        ..serve();
  errors.log.i('started');
  // A debug build says how the tracker's feed lays out and draws: «всё равно
  // есть лаги», «при открытии страницы всегда есть дёргание» (the owner,
  // 2026-11-20).
  if (kDebugMode) trackerFeedLog = errors.log.createChild(name: 'feed');
  LicenseRegistry.addLicense(() async* {
    yield const LicenseEntryWithLineBreaks(['prismjs'], prismLicense);
  });
  // Linux: what the Mac host answers, Dart answers itself; the runner keeps
  // what only GTK can do (task 111, design §3).
  if (Platform.isLinux) {
    final console = errors.log.createChild(name: 'console');
    NativeControl.linux = LinuxHost.current(
      note: console.i,
      clipboardImage: const NativeControl().clipboardImageWhole,
      helperAnswers: () => helperSocketAnswers(Places.current.socket),
      saveLog: errors.saveTo,
    );
    // With no installer, the window puts itself into the menu and takes
    // the autostart entry along when its folder moved (task 114).
    NativeControl.linux!
      ..placeInMenu()
      ..followAutostart();
    if (NativeControl.linux?.windowOpening() case final opening?) {
      unawaited(const NativeControl().openWindow(opening));
    }
  }
  const native = NativeControl();
  // Before the first frame: which theme to be in is the helper's to say, and
  // it says so with the first snapshot. A window that opened in the machine's
  // theme and turned into the owner's a moment later would flash at every
  // launch. A host too old to answer, or never told, leaves it to the machine.
  final remembered = await native.rememberedTheme().catchError(
    (Object _) => null,
  );
  // An html tab on Linux is kept by the layout read below while saqlume-page
  // has not said it cannot show it (task 410): set after the read, the
  // layout lets go of every html tab at the start.
  if (Platform.isLinux) {
    linuxPagesInTabs = () => LinuxPages.shared.engine.value != false;
  }
  // The layout before the first frame, for the same reason: a window that
  // came up in the first layout and rearranged itself would flash too.
  final window = await WindowController.load(
    const NativeWindowMemory(),
    home: home,
  );
  final claude = AgentLocator(
    home: home,
    shell: HostCommands.current.shell(environment),
  );
  final codex = AgentLocator(home: home, shell: claude.shell, program: 'codex');
  // The viewer's whole environment, built once: what a terminal of its own
  // would give it, and nothing this process was started with.
  final sshAgent = await launchdSshAgent();
  final session = await loginSessionEnvironment();
  final consoleVariables = consoleEnvironment(
    home: home,
    user: environment['USER'] ?? '',
    path: environment['PATH'] ?? '',
    language: consoleLanguage(
      WidgetsBinding.instance.platformDispatcher.locale,
    ),
    sshAgent: sshAgent,
    session: session,
  );
  // The bottom terminals' shell gets what a terminal of the system gives it,
  // and builds the rest from the owner's own files. The helper's
  // saqlume-run is asked for at every shell: the helper lays it out as it
  // starts, and that may come after the window.
  final ownerShell = HostCommands.current.shell(environment);
  final shellRoot = Places.forHome(home).shellRoot;
  final fishData = '$home/.local/share/fish';
  final shells = ShellRuntime(
    shell: ownerShell,
    root: shellRoot,
    history: HistoryBook(
      root: shellRoot,
      fishData: fishData,
      values: () => window.layout.values,
    ),
    environment: () => withSaqlumeRunBinKnown(
      () => shellEnvironment(
        home: home,
        user: environment['USER'] ?? '',
        shell: ownerShell,
        path: consoleVariables['PATH'] ?? '',
        language: consoleVariables['LANG'] ?? '',
        temporary: environment['TMPDIR'] ?? '/tmp/',
        sshAgent: sshAgent,
        runBin: saqlumeRunBin(home),
        session: session,
      ),
    ),
    children: native.shellChildren,
    standsIn: native.shellFolder,
    startedAt: startedAt,
  );
  // Before any shell starts: the places of folders that are gone go, the
  // histories of jobs that are gone, and the books of projects that are.
  try {
    sweepShellPlaces(shells.root);
    sweepJobHistories(
      shells.root,
      jobExists: (job) => jobStateExists(job, home: home),
      fishData: fishData,
    );
    sweepHistories(shells.root);
    sweepTerminalHistories(
      shells.root,
      kept: {for (final terminal in window.layout.terminals) terminal.id},
      fishData: fishData,
    );
  } on FileSystemException {
    // Unreadable now: the next start sweeps again.
  }
  final bottoms = await BottomMemory.load(
    NativeBottomStore(native),
    // A terminal codex was in, while the window keeps it.
    jobExists: (job) => isTerminalId(job)
        ? window.layout.terminals.any((terminal) => terminal.id == job)
        : jobStateExists(job, home: home),
  );
  // The console the centre showed last, while Claude Code still keeps its
  // job; a job that is gone opens the overview rather than a console that
  // can only say it is closed.
  final stored = window.layout.centreJob;
  final centreJob = stored != null && jobStateExists(stored, home: home)
      ? stored
      : null;
  // The app's native tests start it with all its Dart and a live helper;
  // Claude Code is not asked there, as nothing the owner's machine does by
  // itself is.
  final underTests = await native.runsUnderTests();
  if (underTests) errors.log.i('under the app\'s tests');
  // The owner's actions, from the first press. Not in the test host: its
  // presses are no owner's.
  if (!underTests) {
    actionLog.writeTo(
      ActionLogFiles(actionLogPath(home)).append,
      onFailure: (error) => errors.log.w('action log not written: $error'),
    );
  }
  void note(String line) => unawaited(native.consoleNote(line));
  // What becomes of each prompt the window sends, by its print and never
  // its words: «нигде нет информации, какая» (the owner, task 205).
  sentPrompts.note = note;
  final client = HelperClient(
    transport: UnixSocketTransport(helperSocketPath()),
    note: note,
  );
  errors.followHelper(client.states, version: () => client.helperVersion);
  if (Platform.isLinux) {
    // Whether html opens in a tab (task 410): asked now, answered before
    // the owner opens one; a tab shown before the answer waits for it.
    errors.followPages(LinuxPages.shared.notes);
    unawaited(LinuxPages.shared.check());
  }
  // The owner's setting is the helper's, and it reaches the window with the
  // snapshot the controller keeps.
  late final AppController controller;
  // Not in the test host, as the desk below: it is this same app on the
  // owner's machine, and opening the journal there would call the runs of
  // his own window lost.
  //
  // What a terminal of the owner's would give the command, with the PATH his
  // login shell has: the one a bare `node` is found on. Asked now, once; a run
  // allowed before the answer waits for it.
  final agentsEnvironment = underTests
      ? Future.value(consoleVariables)
      : runEnvironment(console: consoleVariables, shell: claude.shell);
  final runs = underTests
      ? null
      : RunBook(
          journal: await RunJournal.open(
            Directory(runsDirectoryPath()),
            values: () => window.layout.values,
          ),
          consent: Consent(() => controller.settings.agentRunPolicy),
          spawn: spawnRun,
          values: () => window.layout.values,
          environment: agentsEnvironment,
          note: note,
        );
  // The queues of other programs the owner allowed to be shown (task 604):
  // asked with what a terminal of theirs would give a command, in their home.
  final outside = underTests
      ? null
      : OutsideQueues(
          start: (command) => OutsideCommand.start(
            command,
            environment: agentsEnvironment,
            folder: home,
          ),
        );
  // The tracker of the centre's project saved to its repository from the
  // status bar (task 88): with the PATH and the ssh agent of the owner's
  // shell, asked at each press. Not in the test host, as the runs.
  final git = findGit();
  final trackerSaving = underTests || git == null
      ? null
      : TrackerSaving(
          git: gitRunner(git),
          pusher: TrackerPush(git: git).push,
          values: window.values,
          environment: () => ownerPushEnvironment(
            console: consoleVariables,
            shell: ownerShell,
          ),
        );
  // The pictures agents ask for under «ask», waiting for the owner on the
  // plaque the runs use. Only where the desk below answers.
  final captures = runs == null
      ? null
      : CaptureBook(values: () => window.layout.values);
  // The prompts macOS shows in Saqlume's name, on that same plaque while
  // they are up. Only where the desk below hears of them.
  final privacyPrompts = runs == null ? null : PrivacyPromptBook();
  controller = AppController(
    client: client,
    values: window.values,
    note: note,
    appVersion: version,
    // The centre opens on what it showed when the window was last closed.
    section: stored != null && centreJob == null
        ? DashboardSection.overview
        : window.layout.centre,
    centreJob: centreJob,
    // A project's page, as a console, over the page (task 41).
    centreProject: stored == null ? window.layout.centreProject : null,
    // Until the helper has said anything at all, Claude Code's own list of
    // its background jobs stands in for the rows.
    fallback: underTests
        ? null
        : fallbackAgentsOn(
            Places.current.system,
            home: home,
            ask: () => askClaudeAgents(
              claude: claude.find,
              environment: consoleVariables,
              home: home,
            ),
          ),
    runs: runs,
    outside: outside,
    captures: captures,
    privacyPrompts: privacyPrompts,
    // Codex's hook is said to await /hooks only where Codex is: found as a
    // session would start it, or a row of it in the panel (task 432).
    findCodex: codex.find,
    // Counts how long the helper has sent nothing, for the strip over the
    // panel that says it is slow.
    silenceBeat: realTicker,
    // Not in the test host either: it would add the server to the owner's
    // own Claude Code.
    claudeMcp: underTests
        ? null
        : ClaudeMcpRegistration(
            claude: claude.find,
            serverPath: mcpServerPath(),
            environment: consoleVariables,
            home: home,
          ),
    claudeThemes: underTests
        ? null
        : ClaudeThemeShelf(
            claudeConfigDir(consoleVariables, home: home),
            home: home,
          ),
  );
  // Saqlume's theme of Claude Code turns with the window: its setting, told
  // by the controller, and the system's brightness, heard by the keeper. Not
  // in the test host: the file is the owner's Claude Code's.
  final claudeThemes = underTests
      ? null
      : ClaudeThemeKeeper(
          configDir: claudeConfigDir(consoleVariables, home: home),
          brightness: () => _shownBrightness(controller, remembered),
          note: note,
        );
  if (claudeThemes != null) {
    controller.addListener(claudeThemes.follow);
    claudeThemes.observe();
  }
  // The owner's compaction, from each snapshot: a prompt of the
  // Conversation waits for its end, and one the agent dropped in it goes
  // again (task 318).
  compactionWaits.read = controller.conversation;
  controller.addListener(
    () => compactionWaits.saw(controller.snapshot?.agents ?? const []),
  );
  // Claude Code's global file, asked anew each time: it may move between
  // the older `.config.json` and `.claude.json`.
  String claudeConfig() => claudeGlobalConfigPath(
    consoleVariables,
    home: home,
    fileSize: (path) {
      final file = File(path);
      return file.existsSync() ? file.lengthSync() : null;
    },
  );
  // Before the first frame, as the layout: the window tells the host the
  // recent folders it remembers the moment it is opened.
  final launches = LaunchController(
    store: const NativeLaunchStore(native),
    home: home,
    listHome: () => directoryNames(home),
    agents: () => foundAgents(claude: claude.find, codex: codex.find),
    missing: () => missingAgents(claude: claude.find, codex: codex.find),
    claudeTrust: (folder) =>
        readClaudeTrust(folder, claudeConfig(), home: home),
    trustClaude: (folder) => writeClaudeTrust(folder, claudeConfig()),
    owePollLimits: window.owePollLimits,
    values: () => window.layout.values,
  );
  await launches.load();
  // The window's settings and the settings file, for the app's life. Not in
  // the test host: its empty layout would be taken for the owner's choice.
  if (!underTests) {
    WindowSettingsSync(
      client: client,
      controller: controller,
      window: window,
      launches: launches,
      note: errors.log.w,
    );
  }
  // Not in the test host: it would start the owner's own claude and codex.
  final limits = underTests
      ? null
      : _limitsPoller(client, controller, launches, window);
  // Not in the test host: it is this same app on the owner's machine, beside
  // his own, and an agent's call answered there would be answered by a window
  // nobody looks at.
  if (runs != null && captures != null) {
    // Linux (task 112): who asks for KDE's dialog, which names nobody, said
    // by a quiet banner while it is up.
    void askingOnDesktop(CaptureCaller caller, CaptureSubject subject) {
      final words = lookupAppLocalizations(controller.resolvedLocale);
      final lines = ConsentLines.ofCapture(
        words,
        ask: CaptureAsk(
          caller: caller,
          subject: subject,
          askedAt: DateTime.now(),
        ),
        waiting: 0,
      );
      unawaited(
        native
            .postNotification(
              id: 'capture:${caller.key}',
              title: lines.title,
              body: '${lines.command}. ${words.captureInDesktopDialog}',
              quiet: true,
            )
            .catchError((Object _) {}),
      );
    }

    AgentDesk(
      client: client,
      capture: ScreenCapture(
        recordingAllowed: native.screenRecordingAllowed,
        findWindow: native.findWindow,
        picture: native.capturePng,
        directory: Directory(captureDirectoryPath()),
        now: DateTime.now,
        values: () => window.layout.values,
      ),
      facts: AppFacts(
        pid: pid,
        startedAt: startedAt,
        buildAt: builtAt,
        version: version,
      ),
      runs: runs,
      captures: captures,
      fonts: native.monospaceFonts,
      editors: native.codeEditors,
      capturePolicy: () => controller.settings.agentCapturePolicy,
      note: note,
      privacyPrompts: privacyPrompts,
      desktop: Platform.isLinux
          ? LinuxDesktopPictures(
              window: _windowPicture,
              onAsking: askingOnDesktop,
              onAsked: (caller) => unawaited(
                native
                    .withdrawNotification('capture:${caller.key}')
                    .catchError((Object _) {}),
              ),
            )
          : null,
      routine: () => controller.routineCalls,
    ).start();
  }
  // The bundle's script of the versions of Claude Code and Codex, beside
  // the executable: «Tools» runs it in a terminal, the Health tab asks it
  // what lies unused.
  final versionsScript = File(Places.current.versionsScript());
  final agentVersions = versionsScript.existsSync()
      ? (AgentVersions(script: versionsScript.path)..start())
      : null;
  runApp(
    _pictured(
      SaqlumeApp(
        agentVersions: agentVersions,
        initialTheme: remembered,
        window: window,
        builtAt: builtAt,
        showBuildMoments: !kReleaseMode,
        signsFollowView: true,
        // Still until Flutter repaints a part of a window on macOS: see
        // [SaqlumeApp.signsMayMove].
        signsMayMove: false,
        controller: controller,
        consoles: ConsoleConductor(
          keptOpen: window.watch(
            (layout) => layout.values[WindowNumber.consolesKept],
          ),
          runtime: ConsoleRuntime(
            values: () => window.layout.values,
            spawn: spawnFlutterPty,
            claude: claude.find,
            claudeShell: claude.shell,
            terminalOf: native.terminalOf,
            viewerWord: native.viewerWord,
            folderOf: (job) => jobFolder(job, home: home),
            note: note,
            home: home,
            environment: consoleVariables,
            brightness: () => _shownBrightness(controller, remembered),
            remove: (job) => removeClaudeJob(
              job,
              patience: window.layout.values.time(WindowNumber.removalWait),
              claude: claude.find,
              environment: consoleVariables,
              home: home,
            ),
            unload: (job) => unloadClaudeJob(
              job,
              patience: window.layout.values.time(WindowNumber.removalWait),
              claude: claude.find,
              environment: consoleVariables,
              home: home,
            ),
            shells: shells,
            claudeTheme: claudeThemes == null
                ? null
                : (brightness) async => claudeThemes.install(brightness),
            claudeServer: controller.addPendingClaudeServer,
            removeThread: (thread) => removeCodexThread(
              thread,
              patience: window.layout.values.time(WindowNumber.removalWait),
              codex: codex.find,
              environment: consoleVariables,
              home: home,
            ),
          ),
        ),
        links: ConsoleLinks(
          opener: SystemLinkOpener(finder: native.selectInFinder),
          home: home,
          hostNames: thisMacNames(),
          note: note,
          browse: native.openInBrowser,
        ),
        bottoms: bottoms,
        // For the app's life.
        shownProject: ShownProject(),
        watchedFiles: WatchedFiles(),
        untrack: untrackSaqlumeFolder,
        launches: launches,
        chooseFolder: native.chooseFolder,
        trackerSaving: trackerSaving,
        limits: limits,
        reviews: underTests ? null : reviewStates,
      ),
    ),
  );
}

/// What has the limits of the logins shown asked for, for the app's life. The
/// window tells it whether it is in sight (`SaqlumeWindow.limits`).
LimitsPoller _limitsPoller(
  HelperClient client,
  AppController controller,
  LaunchController launches,
  WindowController window,
) {
  final poller = LimitsPoller(
    values: () => window.layout.values,
    targets: () {
      if (!controller.isConnected || controller.snapshot == null) return null;
      if (!launches.memory.pollLimits) return const [];
      final bar = window.layout.sessionHeading;
      return limitsTargets(
        logins: launches.shownLogins,
        claude: bar.shows(StatusBarItem.limits),
        codex: bar.shows(StatusBarItem.codexLimits),
      );
    },
    // The owner's «not asked for» holds here too: what is left is the time
    // the limits said themselves.
    awaited: () => launches.memory.pollLimits
        ? awaitedLimits(rows: controller.agentRows, logins: launches.logins)
        : const {},
    limits: (target) => limitsOf(
      target,
      claude: controller.snapshot?.rateLimits ?? const [],
      codex: controller.snapshot?.codexRateLimits,
    ),
    ask: (target) async {
      final answer = await client.request<Map<String, Object?>>(
        type: 'poll_limits',
        payload: {
          'vendor': target.vendor.name,
          if (target.vendor == AgentVendor.claude) 'storage': target.storage,
        },
      );
      return answer['outcome'] == 'answered';
    },
  );
  Listenable.merge([controller, launches, window]).addListener(poller.changed);
  // The owner is back at the window, which may have been in sight all along.
  AppLifecycleListener(onResume: poller.returned);
  return poller..changed();
}

/// The boundary an agent's picture of the window is drawn from on Linux
/// (task 112): around the whole app, so a dialog or a menu over the window
/// is in the picture too. The Mac's host pictures the window itself.
final _windowPicture = GlobalKey(debugLabel: 'window picture');

Widget _pictured(Widget app) =>
    Platform.isLinux ? RepaintBoundary(key: _windowPicture, child: app) : app;

/// The brightness of the theme on screen, which a console with no view
/// answers Claude Code's questions about colour by: the one the window was
/// told to open in until the helper says, then the owner's setting, and the
/// system's for «system». What `LocalizedApp` paints, read the same way.
Brightness _shownBrightness(AppController controller, AppTheme? remembered) {
  final theme = remembered != null && controller.snapshot == null
      ? remembered
      : controller.settings.theme;
  return switch (theme) {
    AppTheme.light => Brightness.light,
    AppTheme.dark => Brightness.dark,
    AppTheme.system =>
      WidgetsBinding.instance.platformDispatcher.platformBrightness,
  };
}
