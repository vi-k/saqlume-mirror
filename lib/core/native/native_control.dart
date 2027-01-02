import 'dart:async';
import 'dart:io' show FileSystemException;

import 'package:flutter/foundation.dart' show immutable;
import 'package:flutter/services.dart';

import '../model/protocol_values.dart';
import '../model/settings.dart';
import '../model/shortcut.dart';
import '../model/sign_style.dart';
import '../platform/linux_host.dart';

/// A code editor this Mac has: [id] is the scheme of address it answers
/// (`vscode`), [name] what its application is called in the Finder, [app]
/// where that application is.
@immutable
final class CodeEditor {
  const CodeEditor({required this.id, required this.name, required this.app});

  final String id;
  final String name;
  final String app;

  @override
  bool operator ==(Object other) =>
      other is CodeEditor &&
      other.id == id &&
      other.name == name &&
      other.app == app;

  @override
  int get hashCode => Object.hash(id, name, app);

  @override
  String toString() => 'CodeEditor($id, $name)';
}

/// What the host found on the clipboard for [NativeControl.clipboardImageToFile].
sealed class ClipboardImage {
  const ClipboardImage();
}

/// The picture, written to the file at [path].
final class ClipboardImageFile extends ClipboardImage {
  const ClipboardImageFile(this.path);

  final String path;
}

/// A picture larger than [limit], left unwritten: the task tracker takes
/// none larger.
final class ClipboardImageTooLarge extends ClipboardImage {
  const ClipboardImageTooLarge({this.kept});

  /// Where the Mac host kept the picture refused, when asked to, for
  /// [NativeControl.shrinkPictureToFile] to make smaller by its path: this
  /// one, not whatever the clipboard holds by then nor the picture another
  /// field refused since (task 416). Null where none was kept.
  final String? kept;

  /// The error code the host answers it with.
  static const code = 'image_too_large';

  static const limit = 20 * 1024 * 1024;
}

/// A picture found and not written: the disk refused the copy. Said under
/// the field rather than lost without a word (task 282).
final class ClipboardImageUnwritten extends ClipboardImage {
  const ClipboardImageUnwritten();

  /// The error code the host answers it with.
  static const code = 'paste_failed';
}

/// Registration state of a `SMAppService` job, as the AppKit host reports it.
///
/// [unknown] covers a state this build does not recognise. A future macOS may
/// add one, and a settings page that hides an unmapped state would be lying
/// about the service rather than admitting it cannot tell.
enum NativeServiceStatus {
  notRegistered,

  /// Taken off by the owner's «Unregister helper», and kept off: the window
  /// registers it on its own neither at a first start nor over another
  /// release (task 430). Linux reads it from the helper's mark, the Mac
  /// from the window's own.
  withdrawn,
  enabled,
  requiresApproval,
  notFound,
  unknown,
}

/// What a removal would take from this Mac: [NativeControl.describeRemoval].
typedef Removal = ({String? app, List<String> folders});

/// What the window's status bar says about the system at a glance.
enum StatusAppearance {
  /// The helper is not answering, or monitoring is off.
  disconnected,

  /// The helper is healthy and nothing needs attention.
  healthy,

  /// A warning is waiting for the owner.
  warning,

  /// A critical incident, or a stop that did not succeed.
  critical,
}

/// What the owner's agents are doing, as the robot of the window's status bar
/// shows it.
///
/// One answer for all of them, the loudest: a call outweighs a wait, a wait
/// outweighs work, and work outweighs nobody at work.
enum StatusAgents {
  /// Nobody of his is at work: the robot asleep.
  none,

  /// At least one is at work: the robot with its lamp lit.
  working,

  /// One stopped for him and he has seen it: the antenna bent.
  waiting,

  /// One is calling him — the banner a session was announced with is not
  /// answered yet: the rings.
  calling,
}

/// A monospaced font family of the Mac and its upright faces: each one's
/// weight, 100 to 900, and its name, lightest first.
typedef MonospaceFont = ({
  String family,
  List<({int weight, String name})> faces,
});

/// The platform channel for everything the helper cannot reach on its own: the
/// menu bar, the app window, the login item, `SMAppService` registration and
/// moving the data directory to the Trash.
///
/// This channel never creates, changes or deletes a file inside the user's
/// Application Support directory. Publishing the hook bridge belongs to the
/// helper alone, because the atomic publish protocol assumes a single writer;
/// the app asks for it over the socket instead.
///
/// Service registration is not liveness. The socket is the only source of truth
/// for whether the helper is answering, so a caller must keep the two apart to
/// keep "registered but silent" distinguishable from "unregistered but someone
/// is on the socket".
final class NativeControl {
  const NativeControl();

  static const channelName = 'com.saqlume/native_control';

  static const _channel = MethodChannel(channelName);

  /// On Linux, what the window asks of the host and Dart answers itself
  /// (task 111, design §3): set by `main` as the window starts there. Null
  /// on macOS and in the tests, which talk to the channel.
  static LinuxHost? linux;

  /// Registration state of the helper LaunchAgent.
  Future<NativeServiceStatus> helperStatus() =>
      linux?.helperStatus() ?? _status('helperStatus');

  /// Registers the helper LaunchAgent and reports the resulting state.
  Future<NativeServiceStatus> registerHelper() =>
      linux?.registerHelper() ?? _status('registerHelper');

  /// Unregisters the helper LaunchAgent and reports the resulting state:
  /// the registration cycle's first step, which takes away the owner's
  /// mark of taking it off with it (task 430).
  Future<NativeServiceStatus> unregisterHelper() =>
      linux?.unregisterHelper() ?? _status('unregisterHelper');

  /// Takes the helper off by the owner's word, and keeps it off until he
  /// registers it ([NativeServiceStatus.withdrawn], task 430). Linux: only
  /// the service; the hooks and the rest stay (task 415).
  Future<NativeServiceStatus> withdrawHelper() =>
      linux?.unregisterHelper() ?? _status('withdrawHelper');

  /// Takes the helper away with Saqlume. Linux: the service with the hooks,
  /// the MCP entry and the Telegram token; macOS: the unregistration, the app
  /// removing the rest itself.
  Future<NativeServiceStatus> removeHelper() =>
      linux?.removeHelper() ?? _status('unregisterHelper');

  /// Whether the helper knows this window as the window: on Linux, whether
  /// it was installed by this window's program (`install --window`); always
  /// on macOS, where the helper finds the app around itself. Read after
  /// [helperStatus].
  bool get helperKnowsThisWindow => linux?.helperKnowsThisWindow ?? true;

  /// What the last [removeHelper] left for the owner to remove, on
  /// Linux; nothing on macOS, where the app removes all of it itself.
  HelperLeftovers? get helperLeftovers => linux?.lastLeftovers;

  /// Registration state of the main app as a login item.
  Future<NativeServiceStatus> mainAppLoginStatus() async => linux != null
      ? linux!.openAtLoginStatus()
      : _status('mainAppLoginStatus');

  /// Turns the main app login item on or off and reports the resulting state.
  Future<NativeServiceStatus> setMainAppLoginEnabled(bool enabled) async =>
      linux != null
      ? linux!.setOpenAtLogin(enabled)
      : _status('setMainAppLoginEnabled', {'enabled': enabled});

  /// Opens the system Login Items settings pane so the owner can approve a
  /// registration macOS is holding; Plasma's «Autostart» on Linux.
  Future<void> showLoginItemsSettings() async {
    if (linux case final host?) {
      await host.openAutostartSettings();
      return;
    }
    await _channel.invokeMethod<void>('showLoginItemsSettings');
  }

  /// Says the menu bar's words in the language the owner chose: ⌘Q's [quit],
  /// the «View» and «File» menus' [view] and the nib's items' [menuBar].
  /// ⌘Q's word lands with the whole of [view] only (`viewLabels(from:)` in
  /// `NativeControlChannel.swift`), so both are asked for.
  ///
  /// The window says them because it is what knows the language. A menu that
  /// held its own copy would stay English until the app restarted, and would
  /// be one more place to remember when a sentence changes.
  Future<void> setMenuWords({
    required String quit,
    required ViewMenuLabels view,
    MenuBarWords? menuBar,
  }) async {
    if (linux case final host?) {
      return host.menu.setWords(quit: quit, view: view, bar: menuBar);
    }
    await _channel.invokeMethod<void>('setMenuWords', {
      'quit': quit,
      'viewOverview': view.overview,
      'viewAlerts': view.alerts,
      'viewHealth': view.health,
      'viewPreferences': view.preferences,
      'viewFile': view.file,
      'viewNewSession': view.newSession,
      'viewNewSessionInFolder': view.newSessionInFolder,
      'viewTerminal': view.terminal,
      'viewHistory': view.history,
      'viewNewTerminal': view.newTerminal,
      'viewAnimation': view.animation,
      'viewSigns': view.signs,
      'viewRobots': view.robots,
      'viewCups': view.cups,
      'viewOpenInEditor': view.openInEditor,
      'viewRevealInFinder': view.revealInFinder,
      'viewExplorer': view.explorer,
      'viewSource': view.source,
      'viewTracker': view.tracker,
      'viewRoutines': view.routines,
      'viewQueues': view.queues,
      'viewChangesTab': view.changesTab,
      'viewPanels': view.panels,
      'viewTools': view.tools,
      'viewAgentVersions': view.agentVersions,
      'viewRemoveTracker': view.removeTracker,
      'viewSaveLog': view.saveLog,
      'viewRevealLog': view.revealLog,
      'viewLogNotSaved': view.logNotSaved,
      'menuBar': ?menuBar?.toMap(),
    });
  }

  /// Whether the owner has ticked «Made-up charts». Asked at start: the tick
  /// outlives the launch, so a window that assumed it was off would come up
  /// disagreeing with the panel beside it.
  Future<bool> madeUpCharts() async =>
      linux?.madeUpCharts() ??
      await _channel.invokeMethod<bool>('madeUpCharts') ??
      false;

  /// The theme this window was last in, or nothing when nothing has ever said.
  ///
  /// Asked before the first frame, for the reason the panel asks for it: which
  /// theme to be in is the helper's to say, it can only say it once a connection
  /// exists, and a window that opens in the machine's theme and turns into the
  /// owner's a moment later flashes at every launch. Both windows read the one
  /// memory the host keeps, so they cannot come up disagreeing.
  Future<AppTheme?> rememberedTheme() async {
    final remembered = linux != null
        ? linux!.rememberedTheme()
        : await _channel.invokeMethod<String>('rememberedTheme');
    if (remembered == null) return null;
    return enumFromWireName(remembered, AppTheme.values);
  }

  /// Writes down the theme the window settled on, for the frames before the
  /// next launch's first snapshot. See [rememberedTheme].
  Future<void> rememberTheme(AppTheme theme) async {
    if (linux case final host?) {
      await host.rememberTheme(theme);
      // The runner takes the theme for GTK's dark preference.
      try {
        await _channel.invokeMethod<void>('rememberTheme', {
          'theme': theme.name,
        });
      } on MissingPluginException {
        // A runner without it keeps the system's.
      }
      return;
    }
    await _channel.invokeMethod<void>('rememberTheme', {'theme': theme.name});
  }

  /// The window's layout as it last wrote it, or nothing. The host keeps the
  /// text and does not read it; `WindowLayout.decode` does.
  Future<String?> windowLayout() async => linux != null
      ? linux!.windowLayout()
      : _channel.invokeMethod<String>('windowLayout');

  Future<void> rememberWindowLayout(String layout) =>
      linux?.rememberWindowLayout(layout) ??
      _channel.invokeMethod<void>('rememberWindowLayout', {'layout': layout});

  /// What the app remembers of launches, or nothing. Kept like the layout:
  /// the host holds the text, and `LaunchMemory.decode` reads it.
  Future<String?> launchMemory() async => linux != null
      ? linux!.launchMemory()
      : _channel.invokeMethod<String>('launchMemory');

  Future<void> rememberLaunchMemory(String memory) =>
      linux?.rememberLaunchMemory(memory) ??
      _channel.invokeMethod<void>('rememberLaunchMemory', {'memory': memory});

  /// How the bottom terminals were left, as `BottomMemory` wrote it: the host
  /// holds the text and never reads it.
  Future<String?> bottomTerminals() async => linux != null
      ? linux!.bottomTerminals()
      : _channel.invokeMethod<String>('bottomTerminals');

  Future<void> rememberBottomTerminals(String memory) =>
      linux?.rememberBottomTerminals(memory) ??
      _channel.invokeMethod<void>('rememberBottomTerminals', {
        'memory': memory,
      });

  /// A folder the owner picks in `NSOpenPanel`, directories only, one;
  /// [hidden] shows the files whose names start with a dot, and the panel
  /// opens on [startingAt] when it is given. Null: cancelled.
  ///
  /// Answered when the panel closes, however long the owner keeps it open.
  Future<String?> chooseFolder({required bool hidden, String? startingAt}) =>
      _channel.invokeMethod<String>('chooseFolder', {
        'hidden': hidden,
        'startingAt': ?startingAt,
      });

  /// A periodic task's command (task 84): any one file the owner picks in
  /// `NSOpenPanel`, the panel open on [startingAt]. Null: cancelled.
  ///
  /// Answered when the panel closes, however long the owner keeps it open.
  Future<String?> chooseCommandFile({required String startingAt}) => _channel
      .invokeMethod<String>('chooseCommandFile', {'startingAt': startingAt});

  /// A place for a new file, on Linux: the chooser opens on [startingAt] with
  /// [name] typed in. Null: cancelled.
  ///
  /// The chooser itself asks about a file that is there; on «Replace» the
  /// file is returned as it is and nothing is written in it.
  Future<String?> chooseNewFile({
    required String startingAt,
    required String name,
  }) => _channel.invokeMethod<String>('chooseNewFile', {
    'startingAt': startingAt,
    'name': name,
  });

  /// Whether «View → Panels → Changes» (⌃⌘C) is available: while the centre
  /// shows the changes of a task or a session, as the tab's button is there.
  /// Told on a change only, the first time at start.
  ///
  /// A host older than the item has nothing to make available.
  Future<void> setChangesMenu({required bool available}) async {
    if (linux case final host?) return host.menu.setChanges(available);
    try {
      await _channel.invokeMethod<void>('setChangesMenu', {
        'available': available,
      });
    } on MissingPluginException {
      // Dropped, as above.
    }
  }

  /// The items of «View → Panels», in the order of the column (task 663): the
  /// app's own by their names alone, the owner's with a title and a sign. Told on
  /// a change only, the first time at start.
  ///
  /// A host older than the owner's panels keeps the app's own in their first
  /// order.
  Future<void> setMenuPanels(List<MenuPanel> panels) async {
    if (linux case final host?) return host.menu.setPanels(panels);
    try {
      await _channel.invokeMethod<void>('setMenuPanels', {
        'panels': [
          for (final (:id, :title, :symbol) in panels)
            {'id': id, 'title': ?title, 'symbol': ?symbol},
        ],
      });
    } on MissingPluginException {
      // Dropped, as above.
    }
  }

  /// The shortcuts of the menu bar's items, null for one without. On Linux
  /// the window's own bar reads them where it draws it.
  ///
  /// A host older than the settings of shortcuts keeps its own.
  Future<void> setMenuKeys(Map<WindowAction, Shortcut?> keys) async {
    if (linux != null) return;
    try {
      await _channel.invokeMethod<void>('setMenuKeys', {
        for (final MapEntry(key: action, value: keys) in keys.entries)
          action.key: keys == null
              ? null
              : {
                  'key': keys.key,
                  'control': keys.control,
                  'option': keys.alt,
                  'shift': keys.shift,
                },
      });
    } on MissingPluginException {
      // Dropped, as below.
    }
  }

  /// Whether «View → Animation» is ticked: the window's signs move. Told on
  /// a change only, the first time at start.
  ///
  /// A host older than the item has nothing to tick.
  Future<void> setSignMotionMenu(bool on) async {
    if (linux != null) return;
    try {
      await _channel.invokeMethod<void>('setSignMotionMenu', {'on': on});
    } on MissingPluginException {
      // Dropped, as below.
    }
  }

  /// Which of «View → Signs» is ticked: robots or cups. Told on a change
  /// only, the first time at start.
  ///
  /// A host older than the item has nothing to tick.
  Future<void> setSignStyleMenu(SignStyle style) async {
    if (linux case final host?) return host.menu.setSignStyle(style);
    try {
      await _channel.invokeMethod<void>('setSignStyleMenu', {
        'style': style.name,
      });
    } on MissingPluginException {
      // Dropped, as above.
    }
  }

  /// Whether «View → Terminal» and ⌘J have a console to open the bottom
  /// terminal of: the centre shows one with a job. Told on a change only.
  ///
  /// A host older than the item has nothing to make available.
  Future<void> setTerminalMenuAvailable(bool available) async {
    if (linux case final host?) return host.menu.setTerminal(available);
    try {
      await _channel.invokeMethod<void>('setTerminalMenuAvailable', {
        'available': available,
      });
    } on MissingPluginException {
      // Dropped, as below.
    }
  }

  /// Whether «File → Open in Code Editor» (⌘O) and «Show in Finder» (⌥⌘R)
  /// have a folder to open: the session or the project in the centre has one,
  /// and for the first the Mac has an editor. Told on a change only.
  ///
  /// A host older than the items has nothing to make available.
  /// «Tools → Delete the Tracker of …» under [title], which names the
  /// project the window shows; unavailable under its plain words when
  /// [title] is none.
  Future<void> setTrackerMenu(String? title) async {
    if (linux case final host?) return host.menu.setTracker(title);
    try {
      await _channel.invokeMethod<void>('setTrackerMenu', {'title': title});
    } on MissingPluginException {
      // Dropped, as below.
    }
  }

  Future<void> setFolderMenu({
    required bool editor,
    required bool finder,
  }) async {
    if (linux case final host?) {
      return host.menu.setFolder(editor: editor, finder: finder);
    }
    try {
      await _channel.invokeMethod<void>('setFolderMenu', {
        'editor': editor,
        'finder': finder,
      });
    } on MissingPluginException {
      // Dropped, as below.
    }
  }

  /// The folders of «File → New Session in Folder», freshest first: each
  /// opens the picker on its [path], and the menu shows its [title]. An
  /// empty list leaves the submenu unavailable.
  ///
  /// A host older than the submenu has nowhere to put them, and the menu
  /// stays as it was.
  Future<void> setRecentFolders(
    List<({String path, String title})> folders,
  ) async {
    if (linux case final host?) return host.menu.setRecent(folders);
    try {
      await _channel.invokeMethod<void>('setRecentFolders', {
        'folders': [
          for (final folder in folders)
            {'path': folder.path, 'title': folder.title},
        ],
      });
    } on MissingPluginException {
      // Dropped, as above.
    }
  }

  /// The host's mirror of the consoles: the terminals their viewers run on,
  /// and the one in the centre. By it the host raises a console for a banner
  /// and takes the centre's terminal for the owner's while the window is in
  /// front. [windowTerminals], the number of the window's terminals with no
  /// agent, is said when there are any: with them Cmd-Q asks the window too.
  /// [windowTtys], the ttys of those that have one yet, let a banner of a
  /// codex in one of them bring that terminal forward.
  Future<void> tellConsoleTerminals({
    required List<String> ttys,
    String? shown,
    int windowTerminals = 0,
    List<String> windowTtys = const [],
  }) async {
    // The Mac host answers banners and the owner's terminal from these; on
    // Linux the window does both itself.
    if (linux != null) return;
    await _channel.invokeMethod<void>('consoleTerminals', {
      'ttys': ttys,
      'shown': shown,
      if (windowTerminals > 0) 'terminals': windowTerminals,
      if (windowTtys.isNotEmpty) 'terminal_ttys': windowTtys,
    });
  }

  /// What the window's title says: what the centre shows.
  /// Linux: opens the window as [opening] says, before its first frame:
  /// maximized, or at the size the owner left it with. The runner places
  /// nothing: Wayland leaves that to KWin. The bound goes along either way:
  /// the runner keeps a window the owner takes out of maximized inside it.
  Future<void> openWindow(WindowOpening opening) async {
    try {
      await _channel.invokeMethod<void>('openWindow', {
        'maximized': opening.maximized,
        if (!opening.maximized) ...{
          'width': opening.width,
          'height': opening.height,
        },
        if (opening.bound case final bound?) ...{
          'boundWidth': bound.width,
          'boundHeight': bound.height,
        },
      });
    } on MissingPluginException {
      // A runner without it opens at its own size.
    }
  }

  Future<void> setWindowTitle(String title) =>
      _channel.invokeMethod<void>('setWindowTitle', {'title': title});

  /// What the About panel says under the version, a line each: in a debug
  /// build, when it and its helper were made. None leaves AppKit's own panel.
  Future<void> setAboutLines(List<String> lines) async {
    if (linux case final host?) return host.menu.setAbout(lines);
    await _channel.invokeMethod<void>('setAboutLines', {'lines': lines});
  }

  /// The smallest the window may be: every visible area at its minimum, and
  /// the least height. The host grows the window to it when it is smaller,
  /// and holds it to the screen the window is on.
  Future<void> setMinimumWindowSize(Size size) => _channel.invokeMethod<void>(
    'setMinimumWindowSize',
    {'width': size.width, 'height': size.height},
  );

  /// The terminal a console's viewer runs on, `ttys…`, named by the host from
  /// its pid as it names the owner's own: flutter_pty2 does not say. Nothing
  /// when the host cannot tell, or is too old to be asked.
  Future<String?> terminalOf(int pid) async {
    if (linux case final host?) return host.terminalOf(pid);
    try {
      return await _channel.invokeMethod<String>('terminalOf', {'pid': pid});
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  /// The programs a bottom terminal's shell is running, by name, the kernel's
  /// answer for the pid the shell was started under: empty at the prompt.
  /// Nothing when the pid is not the app's child any more, or the host cannot
  /// tell.
  Future<List<String>?> shellChildren(int pid) async {
    if (linux case final host?) return host.shellChildren(pid);
    final Object? names;
    try {
      names = await _channel.invokeMethod<Object?>('shellChildren', {
        'pid': pid,
      });
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
    if (names is! List || names.any((name) => name is! String)) return null;
    return List<String>.unmodifiable(names);
  }

  /// The folder a terminal's shell stands in now, the kernel's answer for
  /// the pid it was started under: what the terminal is named by. Nothing
  /// when the pid is not the app's child any more, or the host cannot tell,
  /// or is too old to be asked.
  Future<String?> shellFolder(int pid) async {
    if (linux case final host?) return host.shellFolder(pid);
    try {
      return await _channel.invokeMethod<String>('shellFolder', {'pid': pid});
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  /// The first argument of a console's viewer, the kernel's answer for the
  /// pid it was started under: `attach` while it shows its job, `agents` once
  /// `←` has made it Claude Code's list. Nothing when the pid is not the
  /// app's child any more, or the host cannot tell, or is too old to be
  /// asked.
  Future<String?> viewerWord(int pid) async {
    if (linux case final host?) return host.viewerWord(pid);
    try {
      return await _channel.invokeMethod<String>('viewerWord', {'pid': pid});
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  /// One line of the console's journal, which the host writes to the system
  /// log under its `console` category. A line the host did not take is lost:
  /// the journal is read afterwards, and nothing waits on it.
  Future<void> consoleNote(String line) async {
    if (linux case final host?) return host.consoleNote(line);
    try {
      await _channel.invokeMethod<void>('consoleNote', {'line': line});
    } on PlatformException {
      // Lost, as above: a press must not fail for its journal line.
    } on MissingPluginException {
      // A host older than the console has nowhere to write it.
    }
  }

  /// Whether the host runs under its own tests, which start this app with all
  /// its Dart and a live helper: what the app does on the owner's machine by
  /// itself, asking Claude Code every five seconds among it, is not done
  /// there. A host too old to be asked is not under them.
  Future<bool> runsUnderTests() async {
    // No host tests start the window on Linux.
    if (linux != null) return false;
    try {
      return await _channel.invokeMethod<bool>('runsUnderTests') ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  /// The paths of the files the clipboard holds, as Finder and Telegram
  /// copy them: a file URL each, no text. Empty with none; null from a host
  /// too old to be asked.
  Future<List<String>?> clipboardFiles() async {
    try {
      return await _channel.invokeListMethod<String>('clipboardFiles');
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  /// The picture the clipboard holds written to a file of its own in
  /// [folder], made if missing: a screenshot's PNG, a TIFF as PNG, a JPEG,
  /// GIF or HEIC, or a picture file the Finder copied, copied. One larger
  /// than [ClipboardImageTooLarge.limit] is not written; one the disk
  /// refused is [ClipboardImageUnwritten]. Null when the clipboard holds no
  /// picture — text, or a file of another kind — and from a host too old to
  /// be asked. [keepRefused] where the field offers to make one too large
  /// smaller: the Mac host keeps it ([ClipboardImageTooLarge.kept]).
  Future<ClipboardImage?> clipboardImageToFile(
    String folder, {
    bool keepRefused = false,
  }) => _picture('clipboardImageToFile', {
    'folder': folder,
    if (keepRefused) 'keep': 'true',
  }, missing: null);

  /// Linux: the picture the clipboard holds written to [folder] whatever
  /// its size, for [LinuxHost.shrinkPictureToFile] to make smaller; null
  /// when there is none or it could not be written. [clipboardImageToFile]
  /// leaves one too large unwritten, and «Make smaller» had nothing to make
  /// smaller (review of task 111, finding 5).
  Future<String?> clipboardImageWhole(String folder) async =>
      switch (await _picture('clipboardImageToFile', {
        'folder': folder,
        'whole': 'true',
      }, missing: null)) {
        ClipboardImageFile(:final path) => path,
        _ => null,
      };

  /// The picture file at [source] written to a file of its own in [folder],
  /// as [clipboardImageToFile] writes the one the Finder copied: a TIFF as
  /// PNG, its size counted by the PNG; another copied. Null for a file
  /// that is no picture; [ClipboardImageUnwritten] from a host too old to
  /// be asked: the picture is not lost without a word.
  Future<ClipboardImage?> pictureFileToFile(
    String folder, {
    required String source,
  }) =>
      linux?.pictureFileToFile(folder, source: source) ??
      _picture('pictureFileToFile', {
        'folder': folder,
        'source': source,
      }, missing: const ClipboardImageUnwritten());

  Future<ClipboardImage?> _picture(
    String method,
    Map<String, String> arguments, {
    required ClipboardImage? missing,
  }) async {
    try {
      final path = await _channel.invokeMethod<String>(method, arguments);
      return path == null ? null : ClipboardImageFile(path);
    } on PlatformException catch (error) {
      return switch (error.code) {
        ClipboardImageTooLarge.code => ClipboardImageTooLarge(
          kept: error.details is String ? error.details as String : null,
        ),
        ClipboardImageUnwritten.code => const ClipboardImageUnwritten(),
        _ => null,
      };
    } on MissingPluginException {
      return missing;
    }
  }

  /// Moves the tracker folder [folder], a `.saqlume/tracker`, to the Trash. Throws
  /// [PlatformException] when it is no tracker folder or could not be moved.
  Future<void> trashTracker(String folder) async {
    if (linux case final host?) {
      return _refused(() => host.trashTracker(folder));
    }
    await _channel.invokeMethod<void>('trashTracker', {'folder': folder});
  }

  /// Moves the file or folder at the whole [path] to the Trash. Throws
  /// [PlatformException] when there is nothing there, it is the disk's root
  /// or the home folder, or it could not be moved.
  Future<void> trashFile(String path) async {
    if (linux case final host?) return _refused(() => host.trashFile(path));
    await _channel.invokeMethod<void>('trashFile', {'path': path});
  }

  /// [move], its refusal said as the Mac host says one: a
  /// [PlatformException], which the callers already read.
  static Future<void> _refused(FutureOr<void> Function() move) async {
    try {
      await move();
    } on FileSystemException catch (error) {
      throw PlatformException(code: 'trash_failed', message: error.message);
    }
  }

  /// A picture too large for the task tracker made smaller and written to
  /// a file of its own in [folder], made if missing: the file at [source],
  /// or the picture the clipboard holds when null. A JPEG no larger than
  /// [ClipboardImageTooLarge.limit], its long side no longer than its own.
  /// Null when there is no picture to make smaller, when it could not be
  /// made small enough, and from a host too old to be asked.
  Future<String?> shrinkPictureToFile(String folder, {String? source}) async {
    if (linux case final host?) {
      return host.shrinkPictureToFile(folder, source: source);
    }
    try {
      return await _channel.invokeMethod<String>('shrinkPictureToFile', {
        'folder': folder,
        'source': ?source,
      });
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  /// Linux: Plasma's keyboard layouts as XKB names, `layout`, `variant`,
  /// `options` and `model`, and the one it has now, `group` (-1 without
  /// Plasma), for the html tab's page to type in (task 410). Null from the
  /// Mac's host, or one too old to be asked.
  Future<Map<Object?, Object?>?> keyboardLayouts() async {
    try {
      return await _channel.invokeMapMethod<Object?, Object?>(
        'keyboardLayouts',
      );
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  /// How soon a second press is a double click, as this Mac's owner set it
  /// in System Settings (`NSEvent.doubleClickInterval`); null from a host
  /// too old to be asked.
  Future<Duration?> doubleClickInterval() async {
    try {
      final seconds = await _channel.invokeMethod<double>(
        'doubleClickInterval',
      );
      return seconds == null
          ? null
          : Duration(microseconds: (seconds * 1e6).round());
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  /// The consent plaque, for the panel the host keeps in a corner of the
  /// screen while the window is hidden; null takes the panel down. The host
  /// shows it only while the window is out of sight, and says the owner's
  /// answer and a press on it back over `saqlume/window`.
  ///
  /// The words are the plaque's, already in the owner's language: the host
  /// holds no copy of them, for the reason the menus' words travel with it.
  ///
  /// On Linux it is a banner that a press opens the window from
  /// ([LinuxConsentBanner]).
  Future<void> setConsentPlaque(ConsentPanelText? plaque) async {
    if (linux case final host?) return host.consentBanner.tell(plaque);
    await _channel.invokeMethod<void>('setConsentPlaque', plaque?.toWire());
  }

  /// The topmost window on the screen of [app] — its name or its bundle id,
  /// case aside — whose title has [title] in it: `{id, app, title}`, or null
  /// when there is none. A host without the right to record the screen
  /// throws `screen_recording_needed`: without it macOS tells no titles.
  Future<Map<Object?, Object?>?> findWindow(String app, String? title) async =>
      linux != null
      ? null
      : _channel.invokeMethod<Map<Object?, Object?>>('findWindow', {
          'app': app,
          'title': ?title,
        });

  /// A PNG of the window numbered [windowId], or of the main display when it
  /// is null, at [scale] (1 or 2) pixels a point, for an agent the owner let
  /// see it. The host hands the bytes over and writes no file; its refusals
  /// (`screen_recording_needed`, `capture_failed`) come as they are.
  Future<Uint8List?> capturePng(int? windowId, int scale) async => linux != null
      ? throw PlatformException(code: 'capture_failed')
      : _channel.invokeMethod<Uint8List>('capturePng', {
          'scale': scale,
          'window_id': ?windowId,
        });

  /// Linux (task 112): KDE's dialog through the screenshot portal, which
  /// the owner answers however long he takes. `taken` with the picture's
  /// `file:` address, `cancelled` when he turned it down or
  /// [cancelScreenshot] closed it, `failed` with a reason — `busy` while
  /// another dialog is up.
  Future<({String result, String? uri, String? reason})> screenshot() async {
    final answer = await _channel.invokeMapMethod<String, Object?>(
      'screenshot',
    );
    return (
      result: answer?['result'] is String
          ? answer!['result']! as String
          : 'failed',
      uri: answer?['uri'] is String ? answer!['uri']! as String : null,
      reason: answer?['reason'] is String ? answer!['reason']! as String : null,
    );
  }

  /// Closes the dialog [screenshot] waits on.
  Future<void> cancelScreenshot() =>
      _channel.invokeMethod<void>('cancelScreenshot');

  /// Whether the window is in the owner's sight: some of it on the screen he
  /// is looking at, not in the Dock, the app not hidden. Asked once as the
  /// window starts; every change after that the host tells the window
  /// itself. A host that cannot say counts it in sight.
  Future<bool> windowInSight() async =>
      await _channel.invokeMethod<bool>('windowInSight') ?? true;

  /// Whether macOS lets Saqlume record the screen now. It asks nothing:
  /// the system's own check, which a grant reaches only once Saqlume starts
  /// again.
  Future<bool> screenRecordingAllowed() async =>
      linux != null ||
      (await _channel.invokeMethod<bool>('screenRecordingAllowed') ?? false);

  /// Asks macOS for the right to record the screen, which puts Saqlume in the
  /// list of **Privacy & Security → Screen & System Audio Recording**, and
  /// opens that pane: macOS asks no question of its own, the owner turns the
  /// switch there.
  Future<void> askForScreenRecording() async {
    if (linux != null) return;
    await _channel.invokeMethod<void>('askForScreenRecording');
  }

  /// Moves the saqlume data directory to the Trash. The host refuses while the
  /// helper is still answering, and accepts no path but its own. On Linux
  /// [extra] are the helper's data folders the plan named, which may lie
  /// under another `XDG_DATA_HOME`; a folder that stayed is named by
  /// [LocalDataNotTrashed] (task 431).
  ///
  /// The Mac has one folder of data; the journal and the caches go after it,
  /// and what of them stayed is the answer: it stops nothing (task 640).
  Future<List<String>> trashLocalData({List<String> extra = const []}) async {
    if (linux case final host?) {
      await _refused(() => host.trashLocalData(extra: extra));
      return const [];
    }
    final said = await _channel.invokeMapMethod<String, Object?>(
      'trashLocalData',
    );
    return _paths(said?['stayed']);
  }

  /// What a removal would take from this Mac, asked before the owner is: the
  /// app, unless it stands where nothing can be moved from — a disk image —
  /// and the folders that go with the data. Linux counts its own
  /// ([LinuxHost.localDataFolders]) and takes no app.
  Future<Removal> describeRemoval() async {
    final said = await _channel.invokeMapMethod<String, Object?>(
      'describeRemoval',
    );
    return (
      app: switch (said?['app']) {
        final String path => path,
        _ => null,
      },
      folders: _paths(said?['folders']),
    );
  }

  static List<String> _paths(Object? said) => [
    if (said case final List<Object?> paths) ...paths.whereType<String>(),
  ];

  /// Moves the app itself to the Trash, the Mac's last step of a removal
  /// before [quit]. The host accepts no path but its own.
  Future<void> trashApp() => _channel.invokeMethod<void>('trashApp');

  /// What [trashLocalData] would refuse, asked before the window lets go of
  /// its files: on Linux a folder on another file system than the Trash.
  Future<void> checkLocalData({List<String> extra = const []}) async {
    if (linux case final host?) await host.checkLocalData(extra: extra);
  }

  /// Quits the app, as Cmd-Q does: the host asks the window first, as it
  /// does for Cmd-Q. [asked]: the owner has answered already, and the Mac's
  /// host asks them nothing of the commands still running.
  Future<void> quit({bool asked = false}) =>
      _channel.invokeMethod<void>('quit', asked ? {'asked': true} : null);

  /// Shows the owner a banner: an agent has stopped and is waiting for him.
  ///
  /// The words travel with the call for the same reason the menu bar's do — the
  /// panel is what knows his language. [id] names the episode, so a banner asked
  /// for twice replaces itself rather than stacking. A click on it brings the
  /// session's window forward when [tty] names one and the host finds it,
  /// a console's own terminal among them; otherwise the window opens [job]'s
  /// console in the centre, or does with the row [session] what a press on it
  /// does. A banner about no session names a place of the window instead: the
  /// page [section] and the card [anchor] on it, by their wire names, as the
  /// host's `openSection` passes them back. A banner about a tracker's task
  /// names its tab [item] (`trackerTabPath`), which the host's `openItem`
  /// passes back. The overview when there is nothing. A [quiet] banner makes
  /// no sound: one that says better what a banner already shown said. Its
  /// [buttons] answer on the spot and leave the window where it is: the host
  /// tells the window which was pressed (`pressBannerButton`) by [id] and the
  /// button's own id, ASCII letters.
  Future<void> postNotification({
    required String id,
    required String title,
    required String body,
    String? tty,
    String? job,
    String? session,
    String? section,
    String? anchor,
    String? item,
    bool quiet = false,
    List<({String id, String title})> buttons = const [],
  }) async {
    if (linux case final host?) {
      return host.banners.post(
        id: id,
        title: title,
        body: body,
        tty: tty,
        job: job,
        session: session,
        section: section,
        anchor: anchor,
        item: item,
        quiet: quiet,
        buttons: buttons,
      );
    }
    await _channel.invokeMethod<void>('postNotification', {
      'id': id,
      'title': title,
      'body': body,
      'tty': tty,
      'job': job,
      'session': ?session,
      'section': ?section,
      'anchor': ?anchor,
      'item': ?item,
      if (quiet) 'quiet': true,
      if (buttons.isNotEmpty)
        'buttons': [
          for (final (:id, :title) in buttons) {'id': id, 'title': title},
        ],
    });
  }

  /// The ids of the banners the notification centre still holds for this app,
  /// those a window before this one posted among them: the centre keeps them
  /// across launches. Nothing when the host has no answer.
  Future<List<String>> deliveredNotifications() async => linux != null
      ? await linux!.banners.delivered()
      : await _channel.invokeListMethod<String>('deliveredNotifications') ??
            const [];

  /// Takes a banner back: the episode it announced is over, or was seen another
  /// way. Nothing happens for a banner that was never shown.
  Future<void> withdrawNotification(String id) async {
    if (linux case final host?) return host.banners.withdraw(id);
    await _channel.invokeMethod<void>('withdrawNotification', {'id': id});
  }

  /// The terminal the owner is looking at, as the host last saw it — or nothing:
  /// the terminal is behind other windows, shows no session, or is not one this
  /// build can ask. Asked once at start; changes come from the host on their own.
  ///
  /// On Linux no other terminal is named (design §5): the window names its
  /// own console itself, into [LinuxHost.ownerTerminal].
  Future<String?> ownerTerminal() async => switch (linux) {
    final host? => host.ownerTerminal,
    null => _channel.invokeMethod<String>('ownerTerminal'),
  };

  /// Linux: whether the window is the one the keys go to, asked once as it
  /// starts; the runner tells every change after that (`windowFocus`). On
  /// the Mac the host names the owner's terminal itself, and this is never
  /// asked.
  Future<bool> windowFocused() async =>
      await _channel.invokeMethod<bool>('windowFocused') ?? false;

  /// Brings the terminal window showing this session forward.
  ///
  /// True when the host found the window and asked the terminal for it; false
  /// for every other outcome — no terminal this build can talk to, no window
  /// showing that tty, a terminal that refused. Nothing acts on the answer any
  /// more: a press that could not arrive does nothing rather than opening
  /// something else. It is kept because it is what the host said, and because
  /// a case can then state which of the two happened.
  Future<bool> activateTerminal(String tty) async {
    // On Linux the window raises no terminal of another program.
    if (linux != null) return false;
    final outcome = await _channel.invokeMethod<String>('activateTerminal', {
      'tty': tty,
    });
    // Landing in the right application is landing: the host brings it forward
    // when it cannot address the tab, and the owner is then where he asked to
    // be, one tab away.
    return outcome == 'activated' || outcome == 'applicationOnly';
  }

  /// Brings the window of the emulator running [avd] forward, or starts it
  /// with a window when none runs — the press on an emulator's card, by the
  /// owner's word of 2026-11-05. See `macos/Runner/Emulators.swift`.
  ///
  /// The host's word: `shown`, `started`, `no_window` for an emulator
  /// started without one, `no_emulator` when the Android SDK has none to
  /// start it with, `failed` when starting it failed. Nothing when the host
  /// refused the name or is too old to be asked.
  Future<String?> showEmulator(String avd) async {
    if (linux != null) return null;
    try {
      return await _channel.invokeMethod<String>('showEmulator', {'avd': avd});
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  /// Brings the booted simulator [udid] forward in Simulator, or boots it
  /// and opens it there — the press on a simulator's row or card, leased
  /// like a phone since 2026-11-06. See `Simulators` in
  /// `macos/Runner/Emulators.swift`.
  ///
  /// The host's word: `shown`, `started`, `no_simulator` when this Mac has
  /// no Xcode simulator tools, `failed` when booting or opening it failed.
  /// Nothing when the host refused the UDID or is too old to be asked.
  Future<String?> showSimulator(String udid) async {
    if (linux != null) return null;
    try {
      return await _channel.invokeMethod<String>('showSimulator', {
        'udid': udid,
      });
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  /// The code editors this Mac has, in the order the host offers them; none
  /// when it answered nothing it could read. See
  /// `CodeEditors` in macos/Runner/CodeEditors.swift.
  Future<List<CodeEditor>> codeEditors() async {
    if (linux case final host?) return host.codeEditors();
    final found = await _channel.invokeListMethod<Object?>('codeEditors');
    return [
      for (final entry in found ?? const <Object?>[])
        if (entry case {
          'id': final String id,
          'name': final String name,
          'app': final String app,
        })
          CodeEditor(id: id, name: name, app: app),
    ];
  }

  /// The font families of this Mac whose faces are all of one width, by
  /// name, each with its upright faces: what Settings offers the console.
  /// None when the host could not answer. See `MonospaceFonts` in
  /// macos/Runner/NativeControlChannel.swift.
  Future<List<MonospaceFont>> monospaceFonts() async {
    if (linux case final host?) return host.monospaceFonts();
    try {
      final found = await _channel.invokeListMethod<Object?>('monospaceFonts');
      return [
        for (final entry in found ?? const <Object?>[])
          if (entry
              case {
                'family': final String family,
                'faces': final List<Object?> faces,
              }
              when family.isNotEmpty)
            (
              family: family,
              faces: [
                for (final face in faces)
                  if (face
                      case {
                        'weight': final int weight,
                        'name': final String name,
                      }
                      when weight >= 100 && weight <= 900 && weight % 100 == 0)
                    (weight: weight, name: name),
              ],
            ),
      ];
    } on PlatformException {
      return const [];
    } on MissingPluginException {
      return const [];
    }
  }

  /// Opens [path], absolute, in [editor]: a folder in its window, a file at
  /// [line] and [column] when given. False when the host found no such
  /// editor any more or could not open it.
  Future<bool> openInCodeEditor(
    CodeEditor editor,
    String path, {
    int? line,
    int? column,
  }) async =>
      await linux?.openInCodeEditor(
        editor.id,
        path,
        line: line,
        column: column,
      ) ??
      await _channel.invokeMethod<bool>('openInCodeEditor', {
        'id': editor.id,
        'path': path,
        'line': ?line,
        'column': ?column,
      }) ??
      false;

  /// Whether the file at [path] is text a code editor should open, as the
  /// host reads its type and its first bytes. A host older than the
  /// question says no: the file opens with the system, as it did.
  Future<bool> isTextFile(String path) async {
    if (linux case final host?) return host.isTextFile(path);
    try {
      return await _channel.invokeMethod<bool>('isTextFile', {'path': path}) ??
          false;
    } on MissingPluginException {
      return false;
    }
  }

  /// Opens the file at [path], absolute, in the browser — the application
  /// that opens an `https` address — whatever its type prefers. False when
  /// there is no browser, it did not open the file, or the host is older
  /// than the question. [at] is a place in the page, `?…#…`: Linux alone
  /// opens it there, where a page may have no tab (task 440).
  Future<bool> openInBrowser(String path, {String? at}) async {
    if (linux case final host?) return host.openInBrowser(path, at: at);
    try {
      return await _channel.invokeMethod<bool>('openInBrowser', {
            'path': path,
          }) ??
          false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// Selects the file at [path], absolute, in a window of the Finder over
  /// its folder, and brings the Finder to the front. False when there is
  /// nothing at [path] or the host could not read the call; null when the
  /// host is older than the question.
  Future<bool?> selectInFinder(String path) async {
    if (linux case final host?) return host.selectInFinder(path);
    try {
      return await _channel.invokeMethod<bool>('selectInFinder', {
            'path': path,
          }) ??
          false;
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return false;
    }
  }

  Future<NativeServiceStatus> _status(
    String method, [
    Object? arguments,
  ]) async {
    final reported = await _channel.invokeMethod<String>(method, arguments);
    return _statusNames[reported] ?? NativeServiceStatus.unknown;
  }

  static const _statusNames = {
    'not_registered': NativeServiceStatus.notRegistered,
    'withdrawn': NativeServiceStatus.withdrawn,
    'enabled': NativeServiceStatus.enabled,
    'requires_approval': NativeServiceStatus.requiresApproval,
    'not_found': NativeServiceStatus.notFound,
  };
}

/// The registration was written and the helper still did not come up.
///
/// Registering says the system accepted the record, not that it will let the
/// program run. With an ad-hoc signature the launch constraint is tied to the
/// file's hash, and a stale record refuses the very binary it names.
class HelperDidNotStart implements Exception {
  const HelperDidNotStart();

  @override
  String toString() =>
      'saqlume registered its helper, but the helper did not start. '
      'Rebuilding the app changes what the system is willing to launch; try '
      'registering once more.';
}

/// An item of «View → Panels»: [id] is what it asks the window to toggle, and
/// [title] and the SF Symbol [symbol] are those of a panel the owner made, null
/// for the app's own, whose words the menu has.
typedef MenuPanel = ({String id, String? title, String? symbol});

/// The words of the «View» menu of the app's menu bar, sent with ⌘Q's so a
/// language change reaches the whole bar at once. All of them together:
/// translated words beside an English one read as a bug.
class ViewMenuLabels {
  const ViewMenuLabels({
    required this.overview,
    required this.alerts,
    required this.health,
    required this.preferences,
    required this.file,
    required this.newSession,
    required this.newSessionInFolder,
    required this.terminal,
    required this.history,
    required this.newTerminal,
    required this.animation,
    required this.signs,
    required this.robots,
    required this.cups,
    required this.openInEditor,
    required this.revealInFinder,
    required this.explorer,
    required this.source,
    required this.tracker,
    required this.routines,
    required this.queues,
    required this.changesTab,
    required this.panels,
    required this.tools,
    required this.agentVersions,
    required this.removeTracker,
    required this.saveLog,
    required this.revealLog,
    required this.logNotSaved,
  });

  final String overview;
  final String alerts;

  /// The right panel's tabs under «Panels», in the order of their buttons
  /// and in their words: ⌃⌘H, ⌃⌘E, ⌃⌘G, ⌃⌘T, ⌃⌘S, ⌃⌘U and ⌃⌘C.
  final String explorer;
  final String health;
  final String source;
  final String tracker;
  final String routines;
  final String queues;
  final String changesTab;

  /// The app menu's «Settings…», the item ⌘, stands on.
  final String preferences;

  /// The «File» menu the host puts after the app menu, its item ⌘N stands
  /// on, and the item whose submenu holds the recent folders.
  final String file;
  final String newSession;
  final String newSessionInFolder;

  /// The bottom terminal of the console in the centre, the item ⌘J stands
  /// on.
  final String terminal;

  /// History's tab over the console in the centre, the item ⌘Y stands on.
  final String history;

  /// «File»'s item on ⌘T: a terminal with no agent.
  final String newTerminal;

  /// The item that stills the window's signs and starts them again.
  final String animation;

  /// The item whose submenu picks what the signs are drawn as, and the
  /// submenu's two items.
  final String signs;
  final String robots;
  final String cups;

  /// «File»'s items on ⌘O and ⌥⌘R: the folder of the session or the project
  /// in the centre, in a code editor and in the Finder.
  final String openInEditor;
  final String revealInFinder;

  /// The item whose submenu holds the right panel's tabs, [explorer],
  /// [health], [source], [tracker], [routines], [queues] and [changesTab].
  final String panels;

  /// The «Tools» menu the host puts after «View», and its item that runs
  /// the bundle's script of the versions of Claude Code and Codex in a new
  /// terminal.
  final String tools;
  final String agentVersions;

  /// «Tools»'s item that deletes the tracker, as it reads while the window
  /// shows no project with one: unavailable then ([NativeControl
  /// .setTrackerMenu]).
  final String removeTracker;

  /// «Help»'s items for the journal of what went wrong: one saves it where
  /// the user chooses, to send with an issue, the other shows its folder in
  /// the Finder.
  final String saveLog;
  final String revealLog;

  /// The alert's words when the journal could not be written where the user
  /// chose.
  final String logNotSaved;
}

/// The words of the rest of the menu bar: the items the nib has and
/// [ViewMenuLabels] does not say, each under the name the host finds its
/// item by. A word a host does not know is left out there, and an item it
/// is not told keeps the word it has.
class MenuBarWords {
  const MenuBarWords({
    required this.about,
    required this.services,
    required this.hide,
    required this.hideOthers,
    required this.showAll,
    required this.edit,
    required this.undo,
    required this.redo,
    required this.cut,
    required this.copy,
    required this.paste,
    required this.selectAll,
    required this.findMenu,
    required this.find,
    required this.findNext,
    required this.findPrevious,
    required this.view,
    required this.window,
    required this.close,
    required this.minimize,
    required this.zoom,
    required this.bringAllToFront,
    required this.help,
  });

  final String about;
  final String services;
  final String hide;
  final String hideOthers;
  final String showAll;
  final String edit;
  final String undo;
  final String redo;
  final String cut;
  final String copy;
  final String paste;
  final String selectAll;

  /// «Edit → Find» and its items on ⌘F, ⌘G and ⇧⌘G, which the host adds.
  final String findMenu;
  final String find;
  final String findNext;
  final String findPrevious;
  final String view;
  final String window;
  final String close;
  final String minimize;
  final String zoom;
  final String bringAllToFront;
  final String help;

  Map<String, String> toMap() => {
    'about': about,
    'services': services,
    'hide': hide,
    'hideOthers': hideOthers,
    'showAll': showAll,
    'edit': edit,
    'undo': undo,
    'redo': redo,
    'cut': cut,
    'copy': copy,
    'paste': paste,
    'selectAll': selectAll,
    'findMenu': findMenu,
    'find': find,
    'findNext': findNext,
    'findPrevious': findPrevious,
    'view': view,
    'window': window,
    'close': close,
    'minimize': minimize,
    'zoom': zoom,
    'bringAllToFront': bringAllToFront,
    'help': help,
  };
}

/// The consent plaque in the owner's words, for the panel in a corner of the
/// screen: the same lines the window's plaque draws, and whose request they
/// are, so the answer goes back to that session and no other.
///
/// Equal when every line is: the window tells the host again only on a
/// change, and a snapshot every five seconds changes nothing here.
@immutable
final class ConsentPanelText {
  const ConsentPanelText({
    required this.sessionId,
    required this.title,
    required this.command,
    required this.reason,
    required this.remember,
    required this.deny,
    required this.tooltip,
    required this.tooLong,
    this.allow,
    this.alsoAsked,
    this.waiting,
    this.allowSession,
    this.armDelay,
  });

  final String sessionId;

  /// Who asks, and from which folder.
  final String title;
  final String command;

  /// The agent's reason, in quotes.
  final String reason;

  /// The small line under the reason: that the answer covers more commands of
  /// this session, or what a setting asked for leads to; none when there is
  /// nothing to add.
  final String? alsoAsked;

  /// «2 more»: the other sessions waiting; none when nobody else waits.
  final String? waiting;

  /// The tick, the two buttons and what a press on the rest of it does.
  /// The tick's words; none on a plaque with nothing to allow.
  final String? remember;
  final String deny;

  /// None on a plaque that asks nothing — a prompt macOS shows — whose one
  /// button stands where [deny] does.
  final String? allow;
  final String tooltip;

  /// The third button, «Allow this session», on a session's picture; none
  /// on a run and on a program outside every session.
  final String? allowSession;

  /// Said in place of «Allow» when the command does not fit the panel: the
  /// host measures, since only it knows its lines.
  final String tooLong;

  /// How long the buttons take no press after the panel appears; the host's
  /// own when none is said.
  final Duration? armDelay;

  Map<String, Object?> toWire() => {
    'sessionId': sessionId,
    'title': title,
    'command': command,
    'reason': reason,
    'alsoAsked': ?alsoAsked,
    'waiting': ?waiting,
    'remember': ?remember,
    'deny': deny,
    'allow': ?allow,
    'allowSession': ?allowSession,
    'tooltip': tooltip,
    'tooLong': tooLong,
    'armDelayMs': ?armDelay?.inMilliseconds,
  };

  @override
  bool operator ==(Object other) =>
      other is ConsentPanelText &&
      other.sessionId == sessionId &&
      other.title == title &&
      other.command == command &&
      other.reason == reason &&
      other.alsoAsked == alsoAsked &&
      other.waiting == waiting &&
      other.remember == remember &&
      other.deny == deny &&
      other.allow == allow &&
      other.allowSession == allowSession &&
      other.tooltip == tooltip &&
      other.tooLong == tooLong &&
      other.armDelay == armDelay;

  @override
  int get hashCode => Object.hash(
    sessionId,
    title,
    command,
    reason,
    alsoAsked,
    waiting,
    remember,
    deny,
    allow,
    allowSession,
    tooltip,
    tooLong,
    armDelay,
  );
}
