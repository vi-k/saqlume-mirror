import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/console/console_fonts.dart';
import 'package:saqlume/core/native/native_control.dart';
import 'package:saqlume/core/platform/linux_host.dart';
import 'package:saqlume/core/platform/places.dart';
import 'package:saqlume/core/platform/window_memory_file.dart';

/// What the window asks of the host on Linux and Dart answers (task 111,
/// design §3), on a double of the system's commands and a home of its own.
void main() {
  late Directory home;
  late List<List<String>> ran;
  late Map<String, ProcessResult Function(List<String>)> answers;
  late List<List<String>> started;
  late List<String?> folders;
  late bool starts;

  ProcessResult said(String out, [int code = 0]) =>
      ProcessResult(1, code, out, '');

  LinuxHost host({String? windowProgram}) {
    final environment = {
      'HOME': home.path,
      'XDG_DATA_HOME': '${home.path}/share',
      'XDG_DATA_DIRS': '${home.path}/system',
      'XDG_RUNTIME_DIR': '${home.path}/run',
    };
    return LinuxHost(
      places: Places.of(
        environment: environment,
        system: PlacesSystem.linux,
        placesJson: '',
      ),
      environment: environment,
      memory: WindowMemoryFile('${home.path}/config/window.json'),
      windowProgram: windowProgram ?? '${home.path}/bundle/saqlume',
      run: (program, arguments) async {
        ran.add([program, ...arguments]);
        final answer = answers[program];
        return answer == null ? said('', 1) : answer(arguments);
      },
      start: (program, arguments, {folder}) async {
        started.add([program, ...arguments]);
        folders.add(folder);
        if (!starts) throw ProcessException(program, arguments);
      },
    );
  }

  setUp(() {
    home = Directory.systemTemp.createTempSync('linux-host');
    ran = [];
    answers = {};
    started = [];
    folders = [];
    starts = true;
  });
  tearDown(() => home.deleteSync(recursive: true));

  test('«Make smaller» takes the picture the runner kept, not the '
      "clipboard's now (task 111)", () async {
    final folder = Directory('${home.path}/paste')..createSync();
    final kept = File('${folder.path}/${LinuxHost.tooLarge}')
      ..writeAsBytesSync([1, 2, 3]);
    var asked = 0;
    final linux = LinuxHost(
      places: Places.of(
        environment: {'HOME': home.path},
        system: PlacesSystem.linux,
        placesJson: '',
      ),
      environment: {'HOME': home.path},
      memory: WindowMemoryFile('${home.path}/config/window.json'),
      windowProgram: '${home.path}/bundle/saqlume',
      run: (_, _) async => said('', 1),
      clipboardImage: (_) async {
        asked++;
        return null;
      },
    );

    await linux.shrinkPictureToFile(folder.path);
    expect(asked, 0, reason: 'another picture may be on the clipboard');
    expect(kept.existsSync(), isFalse, reason: 'taken, and gone with it');

    await linux.shrinkPictureToFile(folder.path);
    expect(asked, 1, reason: 'none kept: the clipboard, as before');
  });

  void desktop(String folder, String id, String name) {
    File('${home.path}/$folder/applications/$id')
      ..createSync(recursive: true)
      ..writeAsStringSync(
        '[Desktop Entry]\nType=Application\nName=$name\n'
        '[Desktop Action new]\nName=New Window\n',
      );
  }

  test(
    'the code editors are the ones xdg-mime names, by their desktop names',
    () async {
      desktop('share', 'code.desktop', 'Visual Studio Code');
      desktop('system', 'dev.zed.Zed.desktop', 'Zed');
      answers['xdg-mime'] = (arguments) => switch (arguments.last) {
        'x-scheme-handler/vscode' => said('code.desktop\n'),
        'x-scheme-handler/zed' => said('dev.zed.Zed.desktop\n'),
        'x-scheme-handler/cursor' => said('cursor.desktop\n'),
        _ => said('', 4),
      };

      final editors = await host().codeEditors();

      expect(editors, [
        CodeEditor(
          id: 'vscode',
          name: 'Visual Studio Code',
          app: '${home.path}/share/applications/code.desktop',
        ),
        CodeEditor(
          id: 'zed',
          name: 'Zed',
          app: '${home.path}/system/applications/dev.zed.Zed.desktop',
        ),
      ], reason: 'cursor names a file that is not there');
    },
  );

  test(
    'an editor opens its address with xdg-open, the browser a file with gio',
    () async {
      desktop('share', 'code.desktop', 'Code');
      desktop('system', 'firefox.desktop', 'Firefox');
      answers['xdg-mime'] = (arguments) => switch (arguments.last) {
        'x-scheme-handler/vscode' => said('code.desktop'),
        'x-scheme-handler/https' => said('firefox.desktop'),
        _ => said('', 4),
      };
      answers['xdg-open'] = (_) => said('');
      answers['gio'] = (_) => said('');

      expect(
        await host().openInCodeEditor('vscode', '/p/a.dart', line: 3),
        isTrue,
      );
      expect(ran.last, ['xdg-open', 'vscode://file/p/a.dart:3']);
      expect(await host().openInCodeEditor('cursor', '/p/a.dart'), isFalse);
      expect(await host().openInBrowser('/p/page.html'), isTrue);
      expect(ran.last, [
        'gio',
        'launch',
        '${home.path}/system/applications/firefox.desktop',
        '/p/page.html',
      ]);
    },
  );

  /// Task 440: `gio launch` makes a path of an address, and the place in the
  /// page is lost, so its browser is started by its own `Exec`.
  group('a page at a place in it', () {
    late String browser;

    void browserRuns(String keys) {
      browser = '${home.path}/system/applications/firefox.desktop';
      File(browser)
        ..createSync(recursive: true)
        ..writeAsStringSync(
          '[Desktop Entry]\nName=Fire Fox\n$keys\n'
          '[Desktop Action new]\nExec=firefox --new-window %u\n',
        );
      answers['xdg-mime'] = (_) => said('firefox.desktop');
      answers['gio'] = (_) => said('');
    }

    List<String> launched(String path) => ['gio', 'launch', browser, path];

    test('starts the browser on its address', () async {
      browserRuns('Exec=firefox %u');

      expect(await host().openInBrowser('/p/a.html', at: '?x=1#end'), isTrue);

      expect(started, [
        ['firefox', 'file:///p/a.html?x=1#end'],
      ]);
      expect(ran.last.first, 'xdg-mime', reason: 'gio is not asked too');
    });

    test('the name of its file is not taken for a place', () async {
      browserRuns('Exec=firefox %U');

      await host().openInBrowser('/p/мой #1? 5%.html', at: '#раздел');

      final address = Uri.parse(started.single.last);
      expect(
        address.removeFragment().toFilePath(windows: false),
        '/p/мой #1? 5%.html',
      );
      expect(address.hasQuery, isFalse);
      expect(Uri.decodeComponent(address.fragment), 'раздел');
    });

    test('a place written with a bare percent opens too', () async {
      browserRuns('Exec=firefox %u');

      expect(await host().openInBrowser('/p/a.html', at: '#5%'), isTrue);

      expect(started.single.last, 'file:///p/a.html#5%25');
    });

    /// The review of the task, finding 2: the shell of such an `Exec` starts
    /// anywhere, and finds its script only in the folder `Path` names.
    test('starts the browser in the folder its file names', () async {
      browserRuns('Path=${home.path}\nExec=bash run.sh %u');
      expect(await host().openInBrowser('/p/a.html', at: '#end'), isTrue);
      expect(folders, [home.path]);

      browserRuns('Path=${home.path}/gone\nExec=bash run.sh %u');
      expect(await host().openInBrowser('/p/a.html', at: '#end'), isTrue);
      expect(folders, hasLength(1), reason: 'a folder gone starts nothing');
      expect(ran.last, launched('/p/a.html'));

      browserRuns('Exec=firefox %u');
      await host().openInBrowser('/p/a.html', at: '#end');
      expect(folders.last, isNull);
    });

    test('without a place goes to gio, as before', () async {
      browserRuns('Exec=firefox %u');

      expect(await host().openInBrowser('/p/a.html'), isTrue);

      expect(started, isEmpty);
      expect(ran.last, launched('/p/a.html'));
    });

    test('opens at its top when the browser cannot be started so', () async {
      for (final keys in [
        'Exec=firefox %f',
        'Exec=firefox',
        'Exec="firefox %u',
        'Name[ru]=Лиса',
        'Exec=lynx %u\nTerminal=true',
      ]) {
        browserRuns(keys);
        expect(await host().openInBrowser('/p/a.html', at: '#end'), isTrue);
        expect(started, isEmpty, reason: keys);
        expect(ran.last, launched('/p/a.html'), reason: keys);
      }

      browserRuns('Exec=firefox %u');
      starts = false;
      expect(await host().openInBrowser('/p/a.html', at: '#end'), isTrue);
      expect(started, hasLength(1));
      expect(ran.last, launched('/p/a.html'));
    });

    test('Exec is read as the Desktop Entry Specification says', () {
      List<String>? command(String exec) => LinuxHost.desktopCommand(
        exec,
        'file:///a#b',
        name: 'Fire Fox',
        file: '/f.desktop',
      );

      expect(
        command(
          '/usr/bin/flatpak run --branch=stable --file-forwarding '
          'org.mozilla.firefox @@u %u @@',
        ),
        [
          '/usr/bin/flatpak',
          'run',
          '--branch=stable',
          '--file-forwarding',
          'org.mozilla.firefox',
          '@@u',
          'file:///a#b',
          '@@',
        ],
      );
      expect(command(r'"/opt/My \\"Web\\"/run" "" --url=%U'), [
        '/opt/My "Web"/run',
        '',
        '--url=file:///a#b',
      ]);
      expect(command(r'run "a\\\\b \\$c" 100%% %i %c %k %u'), [
        'run',
        r'a\b $c',
        '100%',
        'Fire Fox',
        '/f.desktop',
        'file:///a#b',
      ]);
      expect(command(''), isNull);
      expect(command('run %f'), isNull);
    });
  });

  test('no browser by default opens nothing', () async {
    answers['xdg-mime'] = (_) => said('', 4);
    expect(await host().openInBrowser('/p/page.html'), isFalse);
  });

  test('the monospaced fonts are fontconfig\'s upright faces by weight', () {
    final fonts = LinuxHost.monospaceFontsIn(
      'JetBrains Mono\tBold\t200\t0\n'
      'JetBrains Mono\tRegular\t80\t0\n'
      'JetBrains Mono\tItalic\t80\t100\n'
      'JetBrains Mono\tExtraLight\t40\t0\n'
      'DejaVu Sans Mono\tBook\t80\t0\n'
      'Odd Mono\tW5\t100\t0\n',
    );
    expect(fonts.map((font) => font.family), [
      'DejaVu Sans Mono',
      'JetBrains Mono',
      'Odd Mono',
    ]);
    expect(fonts[1].faces, [
      (weight: 200, name: 'ExtraLight'),
      (weight: 400, name: 'Regular'),
      (weight: 700, name: 'Bold'),
    ]);
    expect(fonts[2].faces, [(weight: 500, name: 'W5')]);
  });

  /// The default of the consoles is what fontconfig draws `monospace` in, and
  /// not every such family says it is monospaced (#561).
  test('the standard font is fontconfig\'s own, with its faces', () async {
    var own = 'Noto-Sans Mono\tRegular\t80\t0\nNoto-Sans Mono\tBold\t200\t0\n';
    answers['fc-match'] = (_) => said('Noto-Sans Mono');
    answers['fc-list'] = (arguments) => said(
      arguments.last == ':spacing=mono'
          ? 'JetBrains Mono\tRegular\t80\t0\n'
          : own,
    );
    final linux = NativeControl.linux = host();
    addTearDown(() => NativeControl.linux = null);
    expect(standardConsoleFont, 'Menlo', reason: 'not asked yet');

    var fonts = await const NativeControl().monospaceFonts();
    expect(standardConsoleFont, 'Noto-Sans Mono');
    expect(ran.last.last, r':family=Noto\-Sans Mono');
    expect(facesOfFont(fonts, standardConsoleFont).map((face) => face.weight), [
      400,
      700,
    ]);
    expect(fonts, hasLength(2));

    answers['fc-match'] = (_) => said('JetBrains Mono');
    ran.clear();
    fonts = await linux.monospaceFonts();
    expect(fonts, hasLength(1));
    expect(ran, hasLength(2), reason: 'it is listed already');

    answers.remove('fc-match');
    expect(await host().monospaceFonts(), hasLength(1));
  });

  test('text is a head with no zero byte that reads as UTF-8', () {
    expect(LinuxHost.isTextHead(utf8.encode('main() {}'), cut: false), isTrue);
    expect(
      LinuxHost.isTextHead([0x89, 0x50, 0x4e, 0x47, 0], cut: false),
      isFalse,
    );
    final cut = utf8.encode('привет').sublist(0, 11);
    expect(LinuxHost.isTextHead(cut, cut: true), isTrue);
    expect(LinuxHost.isTextHead(cut, cut: false), isFalse);
    final file = File('${home.path}/a.dart')
      ..writeAsStringSync('void main() {}');
    expect(host().isTextFile(file.path), isTrue);
    expect(host().isTextFile(home.path), isFalse);
  });

  test(
    'a picture file is copied, a large one refused, another kind passed by',
    () async {
      final picture = File('${home.path}/shot.png')
        ..writeAsBytesSync([1, 2, 3]);
      final copied = await host().pictureFileToFile(
        '${home.path}/paste',
        source: picture.path,
      );
      expect(copied, isA<ClipboardImageFile>());
      final path = (copied! as ClipboardImageFile).path;
      expect(path, matches(RegExp(r'/paste/paste-[0-9a-f]{32}\.png$')));
      expect(File(path).readAsBytesSync(), [1, 2, 3]);

      final large = File('${home.path}/large.jpg');
      final open = large.openSync(mode: FileMode.write)
        ..setPositionSync(ClipboardImageTooLarge.limit)
        ..writeByteSync(0);
      open.closeSync();
      expect(
        await host().pictureFileToFile(
          '${home.path}/paste',
          source: large.path,
        ),
        isA<ClipboardImageTooLarge>(),
      );
      expect(
        await host().pictureFileToFile(
          '${home.path}/paste',
          source: '${home.path}/a.pdf',
        ),
        isNull,
      );
    },
  );

  test('the root, home and what is no tracker folder are not trashed', () {
    expect(() => host().trashFile('/'), throwsA(isA<FileSystemException>()));
    expect(
      () => host().trashFile(home.path),
      throwsA(isA<FileSystemException>()),
    );
    expect(
      () => host().trashFile('relative'),
      throwsA(isA<FileSystemException>()),
    );
    final tracker = Directory('${home.path}/p/.saqlume/tracker')
      ..createSync(recursive: true);
    final other = Directory('${home.path}/p/tracker')..createSync();
    expect(
      () => host().trashTracker('${home.path}/p'),
      throwsA(isA<FileSystemException>()),
    );
    // Another folder of that name is the project's own.
    expect(
      () => host().trashTracker(other.path),
      throwsA(isA<FileSystemException>()),
    );
    host().trashTracker(tracker.path);
    expect(tracker.existsSync(), isFalse);
    expect(
      Directory('${home.path}/share/Trash/files/tracker').existsSync(),
      isTrue,
    );
  });

  test('the size the runner tells comes back at the next launch', () async {
    await host().rememberWindowSize(1311.6, 802.2);
    expect(host().windowSize(), (width: 1312.0, height: 802.0));
    expect(
      host().windowOpening(),
      const WindowOpening(maximized: false, width: 1312, height: 802),
    );
  });

  /// Task 431: «move the data to the Trash» takes the helper's folder too
  /// when it was set up under another `XDG_DATA_HOME`.
  group('the data folders', () {
    late String window;
    late String other;
    late String trashed;

    setUp(() {
      window = '${home.path}/share/saqlume';
      other = '${home.path}/elsewhere/saqlume';
      trashed = '${home.path}/share/Trash/files';
      for (final folder in [window, other]) {
        File('$folder/places.json').createSync(recursive: true);
      }
    });

    List<String> inTrash() => Directory(trashed).existsSync()
        ? [
            for (final each in Directory(trashed).listSync())
              each.path.substring(trashed.length + 1),
          ]
        : [];

    Matcher names(List<String> paths) =>
        isA<LocalDataNotTrashed>().having((e) => e.paths, 'paths', paths);

    test('the installation\'s goes with the window\'s', () async {
      await host().trashLocalData(extra: [other]);
      expect(inTrash()..sort(), ['saqlume', 'saqlume.2']);
      expect(Directory(window).existsSync(), isFalse);
      expect(Directory(other).existsSync(), isFalse);
    });

    test('the folder the uninstall named goes too, from a plan without '
        'one', () async {
      final bundled = '${home.path}/bundle/lib/saqlume-helper';
      File(bundled).createSync(recursive: true);
      answers[bundled] = (_) =>
          said(jsonEncode({'result': 'uninstalled', 'data': other}));
      final linux = host();
      await linux.removeHelper();
      await linux.trashLocalData();
      expect(inTrash(), hasLength(2));
      expect(Directory(other).existsSync(), isFalse);
    });

    test('one folder twice, one inside the other or through a link is '
        'trashed once', () async {
      final link = Link('${home.path}/link')..createSync(window);
      final linux = host();
      expect(linux.localDataFolders(extra: [window, '$window/inner']).taken, [
        window,
      ]);
      expect(linux.localDataFolders(extra: [link.path]).taken, [window]);
      await linux.trashLocalData(extra: [window, link.path]);
      expect(inTrash(), ['saqlume']);
    });

    test('a folder holding the window\'s, a link or the home folder is '
        'not trashed, and nothing is', () async {
      final link = Link('${home.path}/link')..createSync(other);
      final linux = host();
      for (final wrong in ['${home.path}/share', link.path, home.path]) {
        await expectLater(
          linux.trashLocalData(extra: [wrong]),
          throwsA(names([wrong])),
        );
        await expectLater(
          linux.checkLocalData(extra: [wrong]),
          throwsA(names([wrong])),
        );
      }
      expect(inTrash(), isEmpty);
    });

    test('a folder that is gone is passed over', () async {
      Directory(window).deleteSync(recursive: true);
      await host().trashLocalData(extra: [other]);
      expect(inTrash(), ['saqlume']);
      expect(Directory(other).existsSync(), isFalse);

      File('$window/places.json').createSync(recursive: true);
      await host().trashLocalData(extra: ['${home.path}/gone']);
      expect(Directory(window).existsSync(), isFalse);
    });

    test('a refusal of the Trash names what stayed', () async {
      Directory(trashed).createSync(recursive: true);
      Process.runSync('chmod', ['555', trashed]);
      addTearDown(() => Process.runSync('chmod', ['755', trashed]));
      await expectLater(
        host().trashLocalData(extra: [other]),
        throwsA(names([other, window])),
      );
      expect(Directory(window).existsSync(), isTrue);
      expect(Directory(other).existsSync(), isTrue);
    });

    test('a folder on another volume is refused before the window lets '
        'go', () async {
      answers['stat'] = (arguments) {
        final paths = arguments.skip(arguments.indexOf('--') + 1).toList();
        return said(
          [for (final path in paths) path == other ? '9' : '1'].join('\n'),
        );
      };
      final linux = host();
      await expectLater(
        linux.checkLocalData(extra: [other]),
        throwsA(names([other])),
      );
      expect(ran.last.sublist(0, 5), ['stat', '-L', '-c', '%d', '--']);
      // The Trash is not made yet: its nearest folder is asked.
      expect(ran.last[5], '${home.path}/share');
      expect(inTrash(), isEmpty);

      answers['stat'] = (arguments) =>
          said([for (final _ in arguments.skip(4)) '1'].join('\n'));
      await linux.checkLocalData(extra: [other]);
      // When `stat` does not answer, the move says.
      answers.remove('stat');
      await linux.checkLocalData(extra: [other]);
    });
  });

  /// `XDG_DATA_HOME` a link to another disk, no Trash made yet: the Trash
  /// is made where the link leads, and the move would go (review of task
  /// 431, finding 3).
  test('the volume is asked through links', () async {
    final disk = Directory('${home.path}/disk/share')
      ..createSync(recursive: true);
    Link('${home.path}/linked').createSync(disk.path);
    File('${disk.path}/saqlume/places.json').createSync(recursive: true);
    // `stat`'s way: a link named last is itself without -L.
    answers['stat'] = (arguments) {
      final follow = arguments.contains('-L');
      return said(
        [
          for (final path in arguments.skip(arguments.indexOf('--') + 1))
            (follow ||
                            FileSystemEntity.typeSync(
                                  path,
                                  followLinks: false,
                                ) !=
                                FileSystemEntityType.link
                        ? Directory(path).resolveSymbolicLinksSync()
                        : path)
                    .contains('/disk/')
                ? '9'
                : '1',
        ].join('\n'),
      );
    };
    final environment = {
      'HOME': home.path,
      'XDG_DATA_HOME': '${home.path}/linked',
    };
    final linux = LinuxHost(
      places: Places.of(
        environment: environment,
        system: PlacesSystem.linux,
        placesJson: '',
      ),
      environment: environment,
      memory: WindowMemoryFile('${home.path}/config/window.json'),
      windowProgram: '${home.path}/bundle/saqlume',
      run: (program, arguments) async =>
          answers[program]?.call(arguments) ?? said('', 1),
    );
    await linux.checkLocalData();
  });

  group('the window opens (task 111, question 12)', () {
    test('maximized the first time: KWin knows where the panels stand', () {
      expect(host().windowOpening(), const WindowOpening(maximized: true));
    });

    test('maximized when left so, its room the bound', () async {
      await host().rememberWindowSize(900, 600);
      await host().rememberWindowSize(1280, 728, maximized: true);
      expect(
        host().windowOpening(),
        const WindowOpening(
          maximized: true,
          bound: (width: 1280.0, height: 728.0),
        ),
      );
    });

    test('out of maximized, no larger than maximized was', () async {
      await host().rememberWindowSize(1280, 728, maximized: true);
      await host().rememberWindowSize(1280, 800);
      expect(
        host().windowOpening(),
        const WindowOpening(
          maximized: false,
          width: 1280,
          height: 728,
          bound: (width: 1280.0, height: 728.0),
        ),
        reason:
            'a window the height of the screen put its foot under the '
            'panel of Plasma',
      );
      await host().rememberWindowSize(900, 600);
      expect(
        host().windowOpening(),
        const WindowOpening(
          maximized: false,
          width: 900,
          height: 600,
          bound: (width: 1280.0, height: 728.0),
        ),
      );
    });
  });

  group('open at login (task 112)', () {
    test('turned on, the entry starts this program, quoted, and reads on; '
        'turned off, it is gone', () async {
      final linux = host(windowProgram: '${home.path}/my "apps"/100%/saqlume');
      expect(linux.openAtLoginStatus(), NativeServiceStatus.notRegistered);
      expect(await linux.setOpenAtLogin(true), NativeServiceStatus.enabled);
      final entry = File(linux.autostartPath);
      expect(entry.path, '${home.path}/.config/autostart/app.saqlume.desktop');
      expect(
        entry.readAsLinesSync(),
        contains('Exec="${home.path}/my \\\\"apps\\\\"/100%%/saqlume"'),
      );
      expect(entry.readAsLinesSync().first, '[Desktop Entry]');
      expect(
        await linux.setOpenAtLogin(false),
        NativeServiceStatus.notRegistered,
      );
      expect(entry.existsSync(), isFalse);
      expect(
        await linux.setOpenAtLogin(false),
        NativeServiceStatus.notRegistered,
      );
    });

    test(
      'an entry hidden in Plasma, or starting another program, is off',
      () async {
        final linux = host();
        await linux.setOpenAtLogin(true);
        final entry = File(linux.autostartPath);
        final written = entry.readAsStringSync();
        entry.writeAsStringSync('${written}Hidden=true\n');
        expect(linux.openAtLoginStatus(), NativeServiceStatus.notRegistered);
        entry.writeAsStringSync(
          written.replaceAll('/bundle/saqlume', '/old/saqlume'),
        );
        expect(linux.openAtLoginStatus(), NativeServiceStatus.notRegistered);
        expect(await linux.setOpenAtLogin(true), NativeServiceStatus.enabled);
      },
    );

    test(
      'the settings open Plasma\'s «Autostart», left to live by itself',
      () async {
        answers['sh'] = (_) => said('');
        expect(await host().openAutostartSettings(), isTrue);
        expect(ran.single, [
          'sh',
          '-c',
          'exec setsid -f systemsettings kcm_autostart >/dev/null 2>&1',
        ]);
      },
    );
  });

  group('the window follows its folder at login (task 114, design §4)', () {
    test('an entry on for another program is written for this one', () async {
      final old = host(windowProgram: '${home.path}/old/saqlume');
      await old.setOpenAtLogin(true);
      final linux = host();
      expect(linux.openAtLoginStatus(), NativeServiceStatus.notRegistered);

      linux.followAutostart();
      expect(linux.openAtLoginStatus(), NativeServiceStatus.enabled);
      expect(
        File(linux.autostartPath).readAsLinesSync(),
        contains('Exec="${home.path}/bundle/saqlume"'),
      );
    });

    test('an entry Plasma hid, or none, is left as it stands', () async {
      final old = host(windowProgram: '${home.path}/old/saqlume');
      await old.setOpenAtLogin(true);
      final entry = File(old.autostartPath);
      final hidden = '${entry.readAsStringSync()}Hidden=true\n';
      entry.writeAsStringSync(hidden);

      final linux = host()..followAutostart();
      expect(entry.readAsStringSync(), hidden);

      entry.deleteSync();
      linux.followAutostart();
      expect(entry.existsSync(), isFalse);
    });
  });

  group('the applications menu (task 114, design §3)', () {
    File bundledIcon(LinuxHost linux) => File(linux.bundledIcon)
      ..createSync(recursive: true)
      ..writeAsStringSync('<svg/>');

    test('the entry and the icon go where Plasma looks, under the '
        'application id, and the entry starts this program', () {
      answers['sh'] = (_) => said('');
      final linux = host(windowProgram: '${home.path}/my "apps"/saqlume');
      bundledIcon(linux);
      linux.placeInMenu();

      final entry = File(linux.menuEntryPath);
      expect(entry.path, '${home.path}/share/applications/app.saqlume.desktop');
      final lines = entry.readAsLinesSync();
      expect(lines.first, '[Desktop Entry]');
      expect(lines, contains('Exec="${home.path}/my \\\\"apps\\\\"/saqlume"'));
      expect(lines, containsAll(['Name=saqlume', 'Icon=app.saqlume']));
      expect(lines, contains('StartupWMClass=app.saqlume'));
      expect(
        File(linux.menuIconPath).path,
        '${home.path}/share/icons/hicolor/scalable/apps/app.saqlume.svg',
      );
      expect(File(linux.menuIconPath).readAsStringSync(), '<svg/>');
      expect(ran.single.take(2), ['sh', '-c']);
      expect(ran.single.last, contains('kbuildsycoca6'));
    });

    test('with no XDG_DATA_HOME, under ~/.local/share', () {
      final linux = LinuxHost(
        places: Places.of(
          environment: {'HOME': home.path},
          system: PlacesSystem.linux,
          placesJson: '',
        ),
        environment: {'HOME': home.path, 'XDG_DATA_HOME': 'relative'},
        memory: WindowMemoryFile('${home.path}/config/window.json'),
        windowProgram: '${home.path}/bundle/saqlume',
        run: (_, _) async => said(''),
      );
      expect(
        linux.menuEntryPath,
        '${home.path}/.local/share/applications/app.saqlume.desktop',
      );
    });

    test('a start like the one before writes nothing and rebuilds no '
        'cache', () {
      answers['sh'] = (_) => said('');
      final linux = host();
      bundledIcon(linux);
      linux.placeInMenu();
      final entry = File(linux.menuEntryPath);
      final icon = File(linux.menuIconPath);
      final written = (entry.statSync().modified, icon.statSync().modified);
      entry.setLastModifiedSync(DateTime(2020));
      icon.setLastModifiedSync(DateTime(2020));
      ran.clear();

      linux.placeInMenu();
      expect(entry.lastModifiedSync(), DateTime(2020), reason: '$written');
      expect(icon.lastModifiedSync(), DateTime(2020));
      expect(ran, isEmpty);

      host(windowProgram: '${home.path}/moved/saqlume').placeInMenu();
      expect(entry.readAsStringSync(), contains('/moved/saqlume'));
      expect(ran, hasLength(1), reason: 'the moved entry rebuilds the cache');
    });

    test('a build without the icon still puts its entry in the menu', () {
      final linux = host()..placeInMenu();
      expect(File(linux.menuEntryPath).existsSync(), isTrue);
      expect(File(linux.menuIconPath).existsSync(), isFalse);
    });

    test('«Remove saqlume» takes the entry and the icon away', () {
      final linux = host();
      bundledIcon(linux);
      linux
        ..placeInMenu()
        ..removeFromMenu();
      expect(File(linux.menuEntryPath).existsSync(), isFalse);
      expect(File(linux.menuIconPath).existsSync(), isFalse);
      linux.removeFromMenu();
    });
  });

  group('the helper', () {
    late String installed;
    late String bundled;

    setUp(() {
      installed = '${home.path}/share/saqlume/bin/saqlume-helper';
      bundled = '${home.path}/bundle/lib/saqlume-helper';
    });

    void lay(String path) => File(path)
      ..createSync(recursive: true)
      ..writeAsStringSync('elf');

    test('not installed is not registered, and knows no window', () async {
      final linux = host();
      expect(await linux.helperStatus(), NativeServiceStatus.notRegistered);
      expect(linux.helperKnowsThisWindow, isFalse);
      expect(ran, isEmpty);
    });

    test(
      'its status is asked of the installed copy, and says which window',
      () async {
        lay(installed);
        answers[installed] = (_) => said(
          jsonEncode({
            'state': 'running',
            'window': '${home.path}/bundle/saqlume',
          }),
        );
        final linux = host();
        expect(await linux.helperStatus(), NativeServiceStatus.enabled);
        expect(linux.helperKnowsThisWindow, isTrue);
        expect(ran.single, [installed, 'status', '--json']);

        final moved = host(windowProgram: '/opt/saqlume/saqlume');
        expect(await moved.helperStatus(), NativeServiceStatus.enabled);
        expect(moved.helperKnowsThisWindow, isFalse);
      },
    );

    test(
      'it is installed by the program of this build, naming this window',
      () async {
        final linux = host();
        expect(await linux.registerHelper(), NativeServiceStatus.notFound);
        lay(bundled);
        answers[bundled] = (_) => said(jsonEncode({'result': 'installed'}));
        expect(await linux.registerHelper(), NativeServiceStatus.enabled);
        expect(ran.last, [
          bundled,
          'install',
          '--window',
          '${home.path}/bundle/saqlume',
          '--json',
        ]);
        answers[bundled] = (_) =>
            said(jsonEncode({'result': 'failed', 'reason': 'no_session'}), 69);
        expect(
          linux.registerHelper(),
          throwsA(
            isA<HelperCommandFailed>().having(
              (e) => e.reason,
              'reason',
              'no_session',
            ),
          ),
        );
      },
    );

    test('its removal with Saqlume says what it left', () async {
      lay(installed);
      lay(bundled);
      answers[installed] = (_) => said(
        jsonEncode({
          'result': 'uninstalled',
          'telegram_left': 'locked',
          'claude_server_left': true,
          'hooks_left': ['/home/a/claude-2'],
        }),
      );
      final linux = host();
      expect(await linux.removeHelper(), NativeServiceStatus.notRegistered);
      expect(ran.single, [installed, 'uninstall', '--json']);
      expect(linux.lastLeftovers?.telegram, 'locked');
      expect(linux.lastLeftovers?.claudeServer, isTrue);
      expect(linux.lastLeftovers?.hooks, ['/home/a/claude-2']);

      answers[installed] = (_) => said(jsonEncode({'result': 'uninstalled'}));
      await linux.removeHelper();
      expect(linux.lastLeftovers, isNull);
    });

    /// Task 431: a helper set up under another `XDG_DATA_HOME` has no
    /// program under this window's; this build's finds it by the service.
    test('without an installed copy the removal is run by this build\'s '
        'program, and with neither nothing is run', () async {
      final linux = host();
      expect(await linux.removeHelper(), NativeServiceStatus.notRegistered);
      expect(ran, isEmpty);

      lay(bundled);
      answers[bundled] = (_) => said(
        jsonEncode({'result': 'uninstalled', 'data': '${home.path}/other'}),
      );
      expect(await linux.removeHelper(), NativeServiceStatus.notRegistered);
      expect(ran.single, [bundled, 'uninstall', '--json']);
      expect(linux.removedData, '${home.path}/other');

      // Both there: the installed copy, as before.
      lay(installed);
      answers[installed] = (_) => said(jsonEncode({'result': 'not_installed'}));
      await linux.removeHelper();
      expect(ran.last, [installed, 'uninstall', '--json']);
      expect(linux.removedData, isNull);
    });

    test('an uninstall stopped halfway says where', () async {
      lay(bundled);
      answers[bundled] = (_) => said(
        jsonEncode({
          'result': 'failed',
          'reason': 'remove_failed',
          'path': '${home.path}/other/saqlume/bin',
        }),
        1,
      );
      expect(
        host().removeHelper(),
        throwsA(
          isA<HelperCommandFailed>()
              .having((e) => e.reason, 'reason', 'remove_failed')
              .having((e) => e.path, 'path', '${home.path}/other/saqlume/bin'),
        ),
      );
    });

    /// Task 415: the button takes only the service, as on the Mac; the
    /// build's program knows the command when the installed one is older.
    test('unregistering it asks this build\'s program for the service '
        'alone', () async {
      lay(installed);
      lay(bundled);
      answers[bundled] = (_) => said(jsonEncode({'result': 'unregistered'}));
      final linux = host();
      // Taken off and kept off (task 430).
      expect(await linux.unregisterHelper(), NativeServiceStatus.withdrawn);
      expect(ran.single, [bundled, 'unregister', '--json']);
      expect(linux.lastLeftovers, isNull);

      answers[bundled] = (_) => said(
        jsonEncode({'result': 'failed', 'reason': 'no_user_manager'}),
        69,
      );
      expect(
        linux.unregisterHelper(),
        throwsA(
          isA<HelperCommandFailed>().having(
            (e) => e.reason,
            'reason',
            'no_user_manager',
          ),
        ),
      );
    });

    test('without a build\'s program the installed one unregisters it, and '
        'nothing installed is nothing to do', () async {
      final linux = host();
      expect(await linux.unregisterHelper(), NativeServiceStatus.notRegistered);
      expect(ran, isEmpty);

      lay(installed);
      answers[installed] = (_) => said(jsonEncode({'result': 'not_installed'}));
      expect(await linux.unregisterHelper(), NativeServiceStatus.notRegistered);
      expect(ran.single, [installed, 'unregister', '--json']);
    });

    /// The owner's taking it off, kept over the window's starts: not
    /// «nothing installed», which the window registers on its own (task
    /// 430).
    test('an unregistered service reads as taken off', () async {
      lay(installed);
      answers[installed] = (_) => said(jsonEncode({'state': 'unregistered'}));
      expect(await host().helperStatus(), NativeServiceStatus.withdrawn);
    });

    /// `status` finds the service through systemd, not by this window's
    /// `XDG_DATA_HOME`: asked of this build's program, a window with
    /// another one sees the service taken off rather than nothing at all
    /// (review of the design of task 430, finding 2).
    test('its status is asked of this build\'s program first', () async {
      lay(bundled);
      answers[bundled] = (_) => said(jsonEncode({'state': 'unregistered'}));
      final linux = host();
      expect(await linux.helperStatus(), NativeServiceStatus.withdrawn);
      expect(ran.single, [bundled, 'status', '--json']);
    });

    /// A status not read, or one systemd did not give, is not «installed by
    /// another window»: that would install over the owner's taking it off
    /// (design, finding 3; round 2, finding 1).
    test('a status not read leaves the window it knew', () async {
      lay(bundled);
      answers[bundled] = (_) => said(
        jsonEncode({
          'state': 'running',
          'window': '${home.path}/bundle/saqlume',
        }),
      );
      final linux = host();
      expect(await linux.helperStatus(), NativeServiceStatus.enabled);
      expect(linux.helperKnowsThisWindow, isTrue);

      answers[bundled] = (_) => said(
        jsonEncode({'state': 'unknown', 'reason': 'systemctl_show_failed'}),
      );
      expect(await linux.helperStatus(), NativeServiceStatus.unknown);
      expect(linux.helperKnowsThisWindow, isTrue);

      answers[bundled] = (_) => said('not json', 1);
      expect(await linux.helperStatus(), NativeServiceStatus.unknown);
      expect(linux.helperKnowsThisWindow, isTrue);
    });

    /// Task 456: the window's `XDG_DATA_HOME` and `XDG_STATE_HOME` are not
    /// the ones the helper was installed with.
    group('its folders are the ones its service names', () {
      Map<String, Object?> standing(String state) => {
        'state': state,
        'data': '/alt/share/saqlume',
        'logs': '/alt/state/saqlume',
      };

      test('running, stopped, failed or taken off', () async {
        lay(bundled);
        for (final state in ['running', 'stopped', 'failed', 'unregistered']) {
          answers[bundled] = (_) => said(jsonEncode(standing(state)));
          final linux = host();
          expect(linux.helperFolders, isNull);
          await linux.helperStatus();
          expect(
            linux.helperFolders?.runBin,
            '/alt/share/saqlume/bin/saqlume-run',
            reason: state,
          );
          expect(linux.helperFolders?.logs, '/alt/state/saqlume');
        }
      });

      test('kept while systemd does not say, gone with the helper', () async {
        lay(bundled);
        answers[bundled] = (_) => said(jsonEncode(standing('running')));
        final linux = host();
        await linux.helperStatus();

        answers[bundled] = (_) => said(jsonEncode({'state': 'unknown'}));
        await linux.helperStatus();
        expect(linux.helperFolders?.data, '/alt/share/saqlume');
        answers[bundled] = (_) => said('not json', 1);
        await linux.helperStatus();
        expect(linux.helperFolders?.data, '/alt/share/saqlume');

        answers[bundled] = (_) => said(jsonEncode({'state': 'not_installed'}));
        await linux.helperStatus();
        expect(linux.helperFolders, isNull);
      });

      test('gone once it is removed', () async {
        lay(bundled);
        answers[bundled] = (arguments) => said(
          jsonEncode(
            arguments.first == 'status'
                ? standing('running')
                : {'result': 'uninstalled', 'data': '/alt/share/saqlume'},
          ),
        );
        final linux = host();
        await linux.helperStatus();
        await linux.removeHelper();
        expect(linux.helperFolders, isNull);
      });

      test('a folder that is no whole path names none', () async {
        lay(bundled);
        answers[bundled] = (_) =>
            said(jsonEncode({...standing('running'), 'data': 'share/saqlume'}));
        final linux = host();
        await linux.helperStatus();
        expect(linux.helperFolders, isNull);
      });
    });

    test('the first status is waited for, and not for ever', () {
      fakeAsync((async) {
        final linux = host();
        var over = 0;
        unawaited(linux.firstHelperStatus!.then((_) => over++));
        async.elapse(LinuxHost.firstStatusPatience ~/ 2);
        expect(over, 0);
        async.elapse(LinuxHost.firstStatusPatience);
        expect(over, 1, reason: 'a status that hangs holds no shell');

        unawaited(linux.firstHelperStatus!.then((_) => over++));
        unawaited(linux.helperStatus());
        async.flushMicrotasks();
        expect(over, 2);
        expect(linux.firstHelperStatus, isNull, reason: 'over already');
      });
    });
  });
}
