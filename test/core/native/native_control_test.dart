import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/core/model/settings.dart';
import 'package:saqlume/core/model/sign_style.dart';
import 'package:saqlume/core/native/native_control.dart';
import 'package:saqlume/core/platform/linux_host.dart';

import '../../support/fake_native_host.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('talks to the channel the AppKit host registers', () {
    expect(NativeControl.channelName, 'com.saqlume/native_control');
  });

  test('asks for the helper status without arguments', () async {
    final host = FakeNativeHost()..reply('helperStatus', 'requires_approval');

    final status = await const NativeControl().helperStatus();

    expect(host.calls.single.method, 'helperStatus');
    expect(host.calls.single.arguments, isNull);
    expect(status, NativeServiceStatus.requiresApproval);
  });

  test('maps every service status the host can report', () async {
    const wire = {
      'enabled': NativeServiceStatus.enabled,
      'not_registered': NativeServiceStatus.notRegistered,
      'requires_approval': NativeServiceStatus.requiresApproval,
      'not_found': NativeServiceStatus.notFound,
    };

    for (final entry in wire.entries) {
      FakeNativeHost().reply('helperStatus', entry.key);
      expect(await const NativeControl().helperStatus(), entry.value);
    }
  });

  test('reports a status this build does not know as unknown', () async {
    FakeNativeHost().reply('helperStatus', 'quarantined_by_a_later_macos');

    expect(
      await const NativeControl().helperStatus(),
      NativeServiceStatus.unknown,
    );
  });

  test('reports a missing status as unknown instead of throwing', () async {
    FakeNativeHost().reply('helperStatus', null);

    expect(
      await const NativeControl().helperStatus(),
      NativeServiceStatus.unknown,
    );
  });

  test('registers and unregisters the helper by exact method name', () async {
    final host = FakeNativeHost()
      ..reply('registerHelper', 'requires_approval')
      ..reply('unregisterHelper', 'not_registered');

    expect(
      await const NativeControl().registerHelper(),
      NativeServiceStatus.requiresApproval,
    );
    expect(
      await const NativeControl().unregisterHelper(),
      NativeServiceStatus.notRegistered,
    );
    expect(host.calls.map((call) => call.method), [
      'registerHelper',
      'unregisterHelper',
    ]);
    expect(host.calls.every((call) => call.arguments == null), isTrue);
  });

  test('asks for the main app login status without arguments', () async {
    final host = FakeNativeHost()..reply('mainAppLoginStatus', 'enabled');

    final status = await const NativeControl().mainAppLoginStatus();

    expect(host.calls.single.method, 'mainAppLoginStatus');
    expect(host.calls.single.arguments, isNull);
    expect(status, NativeServiceStatus.enabled);
  });

  test('names the login item state it wants when it sets it', () async {
    final host = FakeNativeHost()
      ..reply('setMainAppLoginEnabled', 'requires_approval');

    final status = await const NativeControl().setMainAppLoginEnabled(true);

    expect(host.calls.single.method, 'setMainAppLoginEnabled');
    expect(host.calls.single.arguments, {'enabled': true});
    expect(status, NativeServiceStatus.requiresApproval);
  });

  test('opens the Login Items settings pane without arguments', () async {
    final host = FakeNativeHost()..reply('showLoginItemsSettings', null);

    await const NativeControl().showLoginItemsSettings();

    expect(host.calls.single.method, 'showLoginItemsSettings');
    expect(host.calls.single.arguments, isNull);
  });

  test('asks the host to trash local data without arguments', () async {
    final host = FakeNativeHost()..reply('trashLocalData', null);

    await const NativeControl().trashLocalData();

    expect(host.calls.single.method, 'trashLocalData');
    expect(host.calls.single.arguments, isNull);
  });

  test('lets a refusal from the host reach the caller', () async {
    FakeNativeHost().fail(
      'trashLocalData',
      PlatformException(
        code: 'helper_still_running',
        message: 'Stop the saqlume helper before removing its data.',
      ),
    );

    await expectLater(
      const NativeControl().trashLocalData(),
      throwsA(
        isA<PlatformException>().having(
          (error) => error.code,
          'code',
          'helper_still_running',
        ),
      ),
    );
  });

  test('reads the theme the host remembered for the next launch', () async {
    final host = FakeNativeHost()..reply('rememberedTheme', 'dark');

    final theme = await const NativeControl().rememberedTheme();

    expect(host.calls.single.method, 'rememberedTheme');
    expect(theme, AppTheme.dark);
  });

  /// Nothing remembered, and a word this build has no theme for, are the same
  /// answer: stand in the machine's theme rather than guess at his.
  test('has no theme when the host has none or names an unknown one', () async {
    FakeNativeHost().reply('rememberedTheme', null);
    expect(await const NativeControl().rememberedTheme(), isNull);

    FakeNativeHost().reply('rememberedTheme', 'sepia');
    expect(await const NativeControl().rememberedTheme(), isNull);
  });

  test('writes down the theme the window settled on', () async {
    final host = FakeNativeHost()..reply('rememberTheme', null);

    await const NativeControl().rememberTheme(AppTheme.dark);

    expect(host.calls.single.method, 'rememberTheme');
    expect(host.calls.single.arguments, {'theme': 'dark'});
  });

  test('keeps the window layout as text and hands it back', () async {
    final host = FakeNativeHost()
      ..reply('windowLayout', '{"version":1}')
      ..reply('rememberWindowLayout', null);

    expect(await const NativeControl().windowLayout(), '{"version":1}');
    await const NativeControl().rememberWindowLayout('{}');

    expect(host.calls.last.arguments, {'layout': '{}'});
  });

  test('keeps the launch memory as text and hands it back', () async {
    final host = FakeNativeHost()
      ..reply('launchMemory', '{"seeded":true}')
      ..reply('rememberLaunchMemory', null);

    expect(await const NativeControl().launchMemory(), '{"seeded":true}');
    await const NativeControl().rememberLaunchMemory('{}');

    expect(
      [for (final call in host.calls) call.method],
      ['launchMemory', 'rememberLaunchMemory'],
    );
    expect(host.calls.last.arguments, {'memory': '{}'});
  });

  /// The panel answers when it closes; a cancelled one answers nothing.
  /// «Make smaller» on Linux: the runner leaves a picture over the limit
  /// unwritten unless told to write it whole (review of task 111, finding
  /// 5).
  test(
    'asks for the clipboard picture whole, for it to be made smaller',
    () async {
      final host = FakeNativeHost()
        ..reply('clipboardImageToFile', '/home/o/.cache/paste-1.png');

      expect(
        await const NativeControl().clipboardImageWhole('/home/o/.cache'),
        '/home/o/.cache/paste-1.png',
      );
      expect(host.calls.single.method, 'clipboardImageToFile');
      expect(host.calls.single.arguments, {
        'folder': '/home/o/.cache',
        'whole': 'true',
      });

      host.reply('clipboardImageToFile', null);
      expect(await const NativeControl().clipboardImageWhole('/x'), isNull);
    },
  );

  test('asks the host for a folder and hands back its path', () async {
    final host = FakeNativeHost()..reply('chooseFolder', '/Users/o/p');

    expect(
      await const NativeControl().chooseFolder(hidden: false),
      '/Users/o/p',
    );
    expect(host.calls.single.method, 'chooseFolder');
    expect(host.calls.single.arguments, {'hidden': false});

    host.reply('chooseFolder', null);
    expect(await const NativeControl().chooseFolder(hidden: true), isNull);
    expect(host.calls.last.arguments, {'hidden': true});
  });

  /// The panel opens on the folder a new session starts from; without one
  /// it opens where the host leaves it.
  test('tells the host the folder its panel starts at', () async {
    final host = FakeNativeHost()..reply('chooseFolder', '/Users/o/p/q');

    expect(
      await const NativeControl().chooseFolder(
        hidden: false,
        startingAt: '/Users/o/p',
      ),
      '/Users/o/p/q',
    );
    expect(host.calls.single.arguments, {
      'hidden': false,
      'startingAt': '/Users/o/p',
    });
  });

  test('hands the host the recent folders of the File menu', () async {
    final host = FakeNativeHost()..reply('setRecentFolders', null);

    await const NativeControl().setRecentFolders([
      (path: '/Users/o/a/app', title: '~/a/app'),
      (path: '/Users/o/notes', title: 'notes'),
    ]);
    await const NativeControl().setRecentFolders(const []);

    expect(host.calls.map((call) => call.method), [
      'setRecentFolders',
      'setRecentFolders',
    ]);
    expect(host.calls.map((call) => call.arguments), [
      {
        'folders': [
          {'path': '/Users/o/a/app', 'title': '~/a/app'},
          {'path': '/Users/o/notes', 'title': 'notes'},
        ],
      },
      {'folders': <Object?>[]},
    ]);
  });

  /// A host older than the submenu has nowhere to put them, and the menu
  /// stays as it was.
  test('recent folders a host does not know are dropped', () async {
    FakeNativeHost().fail('setRecentFolders', MissingPluginException());

    await const NativeControl().setRecentFolders(const [
      (path: '/Users/o/notes', title: 'notes'),
    ]);
  });

  test('the host is told the consoles\' terminals and the shown one', () async {
    final host = FakeNativeHost()..reply('consoleTerminals', null);

    await const NativeControl().tellConsoleTerminals(
      ttys: ['ttys010', 'ttys011'],
      shown: 'ttys011',
    );
    await const NativeControl().tellConsoleTerminals(ttys: const []);
    await const NativeControl().tellConsoleTerminals(
      ttys: const [],
      windowTerminals: 2,
      windowTtys: ['ttys020'],
    );

    expect(host.calls.map((call) => call.arguments), [
      {
        'ttys': ['ttys010', 'ttys011'],
        'shown': 'ttys011',
      },
      {'ttys': <String>[], 'shown': null},
      {
        'ttys': <String>[],
        'shown': null,
        'terminals': 2,
        'terminal_ttys': ['ttys020'],
      },
    ]);
  });

  test('the host names the terminal of a pid, or nothing', () async {
    final host = FakeNativeHost()..reply('terminalOf', 'ttys010');
    expect(await const NativeControl().terminalOf(4242), 'ttys010');
    expect(host.calls.single.arguments, {'pid': 4242});

    FakeNativeHost().fail('terminalOf', PlatformException(code: 'none'));
    expect(await const NativeControl().terminalOf(4242), isNull);
    FakeNativeHost().fail('terminalOf', MissingPluginException());
    expect(await const NativeControl().terminalOf(4242), isNull);
  });

  test("the host's children of a shell are read as names", () async {
    final host = FakeNativeHost()..reply('shellChildren', ['make', 'cc']);
    expect(await const NativeControl().shellChildren(4242), ['make', 'cc']);
    expect(host.calls.single.arguments, {'pid': 4242});

    FakeNativeHost().reply('shellChildren', <Object?>[]);
    expect(await const NativeControl().shellChildren(4242), isEmpty);
    FakeNativeHost().reply('shellChildren', null);
    expect(await const NativeControl().shellChildren(4242), isNull);
    FakeNativeHost().reply('shellChildren', 'make');
    expect(await const NativeControl().shellChildren(4242), isNull);
    FakeNativeHost().reply('shellChildren', ['make', 7]);
    expect(await const NativeControl().shellChildren(4242), isNull);
    FakeNativeHost().fail('shellChildren', PlatformException(code: 'none'));
    expect(await const NativeControl().shellChildren(4242), isNull);
    FakeNativeHost().fail('shellChildren', MissingPluginException());
    expect(await const NativeControl().shellChildren(4242), isNull);
  });

  test('a console line the host refuses is dropped', () async {
    final host = FakeNativeHost()..reply('consoleNote', null);
    await const NativeControl().consoleNote('console 975e0f1b: opened');
    expect(host.calls.single.arguments, {'line': 'console 975e0f1b: opened'});

    FakeNativeHost().fail('consoleNote', PlatformException(code: 'gone'));
    await const NativeControl().consoleNote('console 975e0f1b: shown');
    FakeNativeHost().fail('consoleNote', MissingPluginException());
    await const NativeControl().consoleNote('console 975e0f1b: hidden');
  });

  /// The app's native tests start it with all its Dart, and Claude Code is
  /// not asked there. A host that does not say is not under them.
  test('the host says whether it runs under its tests', () async {
    final host = FakeNativeHost()..reply('runsUnderTests', true);
    expect(await const NativeControl().runsUnderTests(), isTrue);
    expect(host.calls.single.arguments, isNull);

    FakeNativeHost().reply('runsUnderTests', null);
    expect(await const NativeControl().runsUnderTests(), isFalse);
    FakeNativeHost().fail('runsUnderTests', PlatformException(code: 'none'));
    expect(await const NativeControl().runsUnderTests(), isFalse);
    FakeNativeHost().fail('runsUnderTests', MissingPluginException());
    expect(await const NativeControl().runsUnderTests(), isFalse);
  });

  test('hands the window its title and its narrowest width', () async {
    final host = FakeNativeHost()
      ..reply('setWindowTitle', null)
      ..reply('setMinimumWindowWidth', null);

    await const NativeControl().setWindowTitle('saqlume — Overview');
    await const NativeControl().setMinimumWindowWidth(970);

    expect(host.calls.first.arguments, {'title': 'saqlume — Overview'});
    expect(host.calls.last.arguments, {'width': 970.0});
  });

  test('hands the About panel its lines', () async {
    final host = FakeNativeHost()..reply('setAboutLines', null);

    await const NativeControl().setAboutLines(['Built 4 Sep 22:14', 'Helper']);

    expect(host.calls.single.method, 'setAboutLines');
    expect(host.calls.single.arguments, {
      'lines': ['Built 4 Sep 22:14', 'Helper'],
    });
  });

  /// The words travel from the window: it is what knows which language the
  /// owner chose, and a menu holding its own copy would stay in whatever
  /// language the app started in.
  test('the view menu\'s words ride with ⌘Q\'s', () async {
    final host = FakeNativeHost()..reply('setMenuWords', null);

    await const NativeControl().setMenuWords(quit: 'q', view: _view);

    expect(host.calls.single.method, 'setMenuWords');
    final arguments = host.calls.single.arguments as Map;
    expect(arguments['quit'], 'q');
    expect(arguments['viewOverview'], 'Overview');
    expect(arguments['viewAlerts'], 'Alerts');
    expect(arguments['viewWorld'], 'World');
    // A build that shows the World says so; a release says false.
    expect(arguments['viewWorldShown'], isTrue);
    expect(arguments.containsKey('viewSettings'), isFalse);
    expect(arguments.containsKey('viewLeftPanel'), isFalse);
    // The right panel's tabs, in the words of their buttons.
    expect(arguments['viewExplorer'], 'Explorer');
    expect(arguments['viewHealth'], 'Health');
    expect(arguments['viewSource'], 'Source Control');
    expect(arguments['viewTodo'], 'To Do');
    expect(arguments['viewWorldTab'], 'World');
    expect(arguments.containsKey('viewRightPanel'), isFalse);
    expect(arguments.containsKey('viewWorldPanel'), isFalse);
    expect(arguments['viewPanels'], 'Panels');
    expect(arguments['viewPreferences'], 'Settings…');
    expect(arguments['viewFile'], 'File');
    expect(arguments['viewNewSession'], 'New Session…');
    expect(arguments['viewNewSessionInFolder'], 'New Session in Folder');
    expect(arguments['viewTerminal'], 'Terminal');
    expect(arguments['viewHistory'], 'Conversation');
    expect(arguments['viewNewTerminal'], 'New Terminal');
    expect(arguments['viewAnimation'], 'Animation');
    expect(arguments['viewSigns'], 'Signs');
    expect(arguments['viewRobots'], 'Robots');
    expect(arguments['viewCups'], 'Cups');
    expect(arguments['viewOpenInEditor'], 'Open in Code Editor');
    expect(arguments['viewRevealInFinder'], 'Show in Finder');
    expect(arguments['viewTools'], 'Tools');
    expect(arguments['viewAgentVersions'], 'Claude and Codex Versions…');
    expect(arguments['viewSaveLog'], 'Save Log…');
    expect(arguments['viewRevealLog'], 'Show Log in Finder');
    expect(arguments['viewLogNotSaved'], 'The log was not saved');
    expect(arguments.containsKey('viewTasks'), isFalse);
  });

  test('the rest of the menu bar\'s words ride along by item', () async {
    final host = FakeNativeHost()..reply('setMenuWords', null);

    await const NativeControl().setMenuWords(quit: 'q', view: _view);
    await const NativeControl().setMenuWords(
      quit: 'q',
      view: _view,
      menuBar: const MenuBarWords(
        about: 'a',
        services: 'b',
        hide: 'c',
        hideOthers: 'd',
        showAll: 'e',
        edit: 'f',
        undo: 'g',
        redo: 'h',
        cut: 'i',
        copy: 'j',
        paste: 'k',
        selectAll: 'l',
        findMenu: 'l1',
        find: 'l2',
        findNext: 'l3',
        findPrevious: 'l4',
        view: 'm',
        window: 'n',
        close: 'o',
        minimize: 'p',
        zoom: 'q',
        bringAllToFront: 'r',
        help: 's',
      ),
    );

    final [before, after] = [
      for (final call in host.calls) call.arguments as Map,
    ];
    expect(before.containsKey('menuBar'), isFalse);
    // The names the host finds the nib's items by: `MenuBarWords` in
    // macos/Runner/AppWindow.swift.
    expect(after['menuBar'], {
      'about': 'a',
      'services': 'b',
      'hide': 'c',
      'hideOthers': 'd',
      'showAll': 'e',
      'edit': 'f',
      'undo': 'g',
      'redo': 'h',
      'cut': 'i',
      'copy': 'j',
      'paste': 'k',
      'selectAll': 'l',
      'findMenu': 'l1',
      'find': 'l2',
      'findNext': 'l3',
      'findPrevious': 'l4',
      'view': 'm',
      'window': 'n',
      'close': 'o',
      'minimize': 'p',
      'zoom': 'q',
      'bringAllToFront': 'r',
      'help': 's',
    });
  });

  test('the animation item is told whether the signs move', () async {
    final host = FakeNativeHost()..reply('setSignMotionMenu', null);

    await const NativeControl().setSignMotionMenu(false);
    await const NativeControl().setSignMotionMenu(true);

    expect(host.calls.map((call) => call.method).toSet(), {
      'setSignMotionMenu',
    });
    expect(host.calls.map((call) => call.arguments), [
      {'on': false},
      {'on': true},
    ]);
  });

  test('the signs item is told robots or cups', () async {
    final host = FakeNativeHost()..reply('setSignStyleMenu', null);

    await const NativeControl().setSignStyleMenu(SignStyle.cups);

    expect(host.calls.map((call) => call.method), ['setSignStyleMenu']);
    expect(host.calls.single.arguments, {'style': 'cups'});
  });

  test('the runner is told to open the window maximized or at a size, '
      'with the bound maximized had (task 111)', () async {
    final host = FakeNativeHost()..reply('openWindow', null);

    await const NativeControl().openWindow(
      const WindowOpening(maximized: true),
    );
    await const NativeControl().openWindow(
      const WindowOpening(
        maximized: false,
        width: 900,
        height: 600,
        bound: (width: 1280, height: 728),
      ),
    );

    expect(host.calls.map((call) => call.arguments), [
      {'maximized': true},
      {
        'maximized': false,
        'width': 900.0,
        'height': 600.0,
        'boundWidth': 1280.0,
        'boundHeight': 728.0,
      },
    ]);
  });

  test('a host without the signs item does not make the window fail', () async {
    FakeNativeHost().fail('setSignStyleMenu', MissingPluginException());

    await const NativeControl().setSignStyleMenu(SignStyle.cups);
  });

  test('the Changes item is told whether the centre shows some', () async {
    final host = FakeNativeHost()..reply('setChangesMenu', null);

    await const NativeControl().setChangesMenu(available: true);
    host.fail('setChangesMenu', MissingPluginException());
    await const NativeControl().setChangesMenu(available: false);

    expect(host.calls.map((call) => call.method), [
      'setChangesMenu',
      'setChangesMenu',
    ]);
    expect(host.calls.map((call) => call.arguments), [
      {'available': true},
      {'available': false},
    ]);
  });

  test('the World item is told whether a world exists', () async {
    final host = FakeNativeHost()..reply('setWorldMenu', null);

    await const NativeControl().setWorldMenu(available: true);
    host.fail('setWorldMenu', MissingPluginException());
    await const NativeControl().setWorldMenu(available: false);

    expect(host.calls.map((call) => call.method), [
      'setWorldMenu',
      'setWorldMenu',
    ]);
    expect(host.calls.map((call) => call.arguments), [
      {'available': true},
      {'available': false},
    ]);
  });

  test('asks the host for a task file, starting where it is told', () async {
    final host = FakeNativeHost()..reply('chooseTodoFile', '/p/todo.md');

    expect(
      await const NativeControl().chooseTodoFile(startingAt: '/p'),
      '/p/todo.md',
    );
    expect(host.calls.single.method, 'chooseTodoFile');
    expect(host.calls.single.arguments, {'startingAt': '/p'});

    host.reply('chooseTodoFile', null);
    expect(
      await const NativeControl().chooseTodoFile(startingAt: '/p'),
      isNull,
    );
  });

  test('asks the host for a new task file under a name', () async {
    final host = FakeNativeHost()..reply('chooseNewTodoFile', '/p/TODO.md');

    expect(
      await const NativeControl().chooseNewTodoFile(
        startingAt: '/p',
        name: 'TODO.md',
      ),
      '/p/TODO.md',
    );
    expect(host.calls.single.method, 'chooseNewTodoFile');
    expect(host.calls.single.arguments, {
      'startingAt': '/p',
      'name': 'TODO.md',
    });
  });

  test(
    'the host says whether a file is text, and an older one says no',
    () async {
      final host = FakeNativeHost()..reply('isTextFile', true);

      expect(
        await const NativeControl().isTextFile('/p/lib/main.dart'),
        isTrue,
      );
      host.fail('isTextFile', MissingPluginException());
      expect(
        await const NativeControl().isTextFile('/p/lib/main.dart'),
        isFalse,
      );

      expect(host.calls.first.arguments, {'path': '/p/lib/main.dart'});
    },
  );

  test(
    'the host opens a page in the browser, and an older one says no',
    () async {
      final host = FakeNativeHost()..reply('openInBrowser', true);

      expect(await const NativeControl().openInBrowser('/p/a.html'), isTrue);
      host.fail('openInBrowser', MissingPluginException());
      expect(await const NativeControl().openInBrowser('/p/a.html'), isFalse);
      host.fail('openInBrowser', PlatformException(code: 'badArguments'));
      expect(await const NativeControl().openInBrowser('p/a.html'), isFalse);

      expect(host.calls.first.arguments, {'path': '/p/a.html'});
    },
  );

  test(
    'the host selects a file in the Finder, an older one does not know how',
    () async {
      final host = FakeNativeHost()..reply('selectInFinder', true);

      expect(await const NativeControl().selectInFinder('/p/a.html'), isTrue);
      host.reply('selectInFinder', false);
      expect(await const NativeControl().selectInFinder('/p/b.html'), isFalse);
      host.fail('selectInFinder', PlatformException(code: 'bad_arguments'));
      expect(await const NativeControl().selectInFinder('p/a.html'), isFalse);
      host.fail('selectInFinder', MissingPluginException());
      expect(await const NativeControl().selectInFinder('/p/a.html'), isNull);

      expect(host.calls.first.method, 'selectInFinder');
      expect(host.calls.first.arguments, {'path': '/p/a.html'});
    },
  );

  test('the folder items are told which has a folder', () async {
    final host = FakeNativeHost()..reply('setFolderMenu', null);

    await const NativeControl().setFolderMenu(editor: false, finder: true);
    await const NativeControl().setFolderMenu(editor: true, finder: true);

    expect(host.calls.map((call) => call.arguments), [
      {'editor': false, 'finder': true},
      {'editor': true, 'finder': true},
    ]);
  });

  test('the terminal item is told available or not', () async {
    final host = FakeNativeHost()..reply('setTerminalMenuAvailable', null);

    await const NativeControl().setTerminalMenuAvailable(true);
    await const NativeControl().setTerminalMenuAvailable(false);

    expect(host.calls.map((call) => call.method).toSet(), {
      'setTerminalMenuAvailable',
    });
    expect(host.calls.map((call) => call.arguments), [
      {'available': true},
      {'available': false},
    ]);
  });
}

const _view = ViewMenuLabels(
  overview: 'Overview',
  alerts: 'Alerts',
  world: 'World',
  health: 'Health',
  preferences: 'Settings…',
  file: 'File',
  newSession: 'New Session…',
  newSessionInFolder: 'New Session in Folder',
  terminal: 'Terminal',
  history: 'Conversation',
  newTerminal: 'New Terminal',
  animation: 'Animation',
  signs: 'Signs',
  robots: 'Robots',
  cups: 'Cups',
  openInEditor: 'Open in Code Editor',
  revealInFinder: 'Show in Finder',
  explorer: 'Explorer',
  source: 'Source Control',
  todo: 'To Do',
  routines: 'Routines',
  worldTab: 'World',
  changesTab: 'Changes',
  panels: 'Panels',
  tools: 'Tools',
  agentVersions: 'Claude and Codex Versions…',
  removeTracker: 'Delete tracker…',
  saveLog: 'Save Log…',
  revealLog: 'Show Log in Finder',
  logNotSaved: 'The log was not saved',
);
