import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show immutable;

import '../model/settings.dart';
import '../native/host_menu_state.dart';
import '../native/native_control.dart';
import 'editor_links.dart';
import 'freedesktop_trash.dart';
import 'host_commands.dart';
import 'linux_banners.dart';
import 'linux_consent_banner.dart';
import 'linux_processes.dart';
import 'places.dart';
import 'window_memory_file.dart';

/// Runs a program to its end; `Process.run` in the window, a double in the
/// tests.
typedef HostRun = Future<ProcessResult> Function(
  String program,
  List<String> arguments,
);

/// Starts a program that lives on by itself, as a browser does, in [folder]
/// when given; throws a [ProcessException] when it cannot.
typedef HostStart = Future<void> Function(
  String program,
  List<String> arguments, {
  String? folder,
});

/// How the window opens on Linux ([LinuxHost.windowOpening]): maximized, or
/// at [width] × [height]; [bound], the room a maximized window had, which
/// the runner keeps the window inside once the owner takes it out of
/// maximized.
@immutable
class WindowOpening {
  const WindowOpening({
    required this.maximized,
    this.width = 0,
    this.height = 0,
    this.bound,
  });

  final bool maximized;
  final double width;
  final double height;
  final ({double width, double height})? bound;

  @override
  bool operator ==(Object other) =>
      other is WindowOpening &&
      other.maximized == maximized &&
      other.width == width &&
      other.height == height &&
      other.bound == bound;

  @override
  int get hashCode => Object.hash(maximized, width, height, bound);

  @override
  String toString() =>
      'WindowOpening(maximized: $maximized, $width × $height, bound: $bound)';
}

/// What the window asks of the host on Linux and gets from Dart, where the
/// system answers with files and commands (task 111, design §3): the
/// processes of its consoles from `/proc`, the Trash, the code editors and
/// the browser through `xdg-mime`, the fonts through fontconfig, pictures
/// through `dart:ui`, its memory in `window.json`, and the helper through
/// its own commands. What only GTK can do — the file chooser, the
/// clipboard, the window itself — stays with the runner, over the channel.
class LinuxHost {
  LinuxHost({
    required this.places,
    required this.environment,
    required this.memory,
    LinuxProcesses? processes,
    HostRun? run,
    HostStart? start,
    String? windowProgram,
    this.note,
    this.clipboardImage,
    this.helperAnswers,
    this.saveLog,
    BannerServer? bannerServer,
  }) : processes = processes ?? LinuxProcesses(),
       _run = run ?? _processRun,
       _start = start ?? _processStart,
       windowProgram = windowProgram ?? Platform.resolvedExecutable,
       banners = LinuxBanners(
         server: bannerServer ?? const RunnerBannerServer(),
         file: File('${places.windowLog}/banners.json'),
       );

  /// The host of this window's user.
  factory LinuxHost.current({
    void Function(String line)? note,
    Future<String?> Function(String folder)? clipboardImage,
    Future<bool> Function()? helperAnswers,
    Future<void> Function(File target)? saveLog,
  }) => LinuxHost(
    places: Places.current,
    environment: Platform.environment,
    memory: WindowMemoryFile.of(Platform.environment),
    note: note,
    clipboardImage: clipboardImage,
    helperAnswers: helperAnswers,
    saveLog: saveLog,
  );

  final Places places;
  final Map<String, String> environment;
  final WindowMemoryFile memory;
  final LinuxProcesses processes;
  final HostRun _run;
  final HostStart _start;

  /// The window's own program: what the helper is told to know it by.
  final String windowProgram;

  /// Where a line of the console's journal goes: the window's journal.
  final void Function(String line)? note;

  /// The picture the clipboard holds written into a folder by the runner,
  /// for a picture made smaller.
  final Future<String?> Function(String folder)? clipboardImage;

  /// Whether the helper answers on its socket now: the data folder is not
  /// moved to the Trash while it does.
  final Future<bool> Function()? helperAnswers;

  /// Writes the window's journal, gzipped, into a file the owner chose:
  /// «Help → Save Log…» (`ErrorLog.saveTo`).
  final Future<void> Function(File target)? saveLog;

  static const _commands = HostCommands(PlacesSystem.linux);

  /// The window's banners in Plasma's notification centre (task 112).
  final LinuxBanners banners;

  /// The consent plaque while the window is out of sight (task 573).
  late final consentBanner = LinuxConsentBanner(banners);

  /// What the window draws in its own menu bar: the Mac's NSMenu's state,
  /// told by the same calls (task 111, design §4).
  final menu = HostMenuState();

  /// The window's console the owner is looking at, `pts/N`: the one in the
  /// centre while the window has the keys, none otherwise. The window says
  /// it as it changes; [NativeControl.ownerTerminal] answers with it.
  String? ownerTerminal;

  static Future<ProcessResult> _processRun(
    String program,
    List<String> arguments,
  ) => Process.run(program, arguments);

  static Future<void> _processStart(
    String program,
    List<String> arguments, {
    String? folder,
  }) => Process.start(
    program,
    arguments,
    workingDirectory: folder,
    mode: ProcessStartMode.detached,
  );

  // MARK: Consoles

  String? terminalOf(int pid) => processes.terminalOf(pid);
  List<String>? shellChildren(int pid) => processes.shellChildren(pid);
  String? shellFolder(int pid) => processes.shellFolder(pid);
  String? viewerWord(int pid) => processes.viewerWord(pid);
  void consoleNote(String line) => note?.call(line);

  // MARK: Trash

  FreedesktopTrash get _trash => FreedesktopTrash.of(environment);

  /// The file or folder at the whole [path] to the Trash; refused for the
  /// root and the home folder, as on the Mac.
  void trashFile(String path) {
    final home = environment['HOME'];
    if (!path.startsWith('/') || path == '/' || path == home) {
      throw FileSystemException('not a file to trash', path);
    }
    _trash.move(path);
  }

  /// The tracker folder [folder], a `.saqlume/tracker`, to the Trash.
  void trashTracker(String folder) {
    if (!folder.endsWith('/.saqlume/tracker') ||
        FileSystemEntity.typeSync(folder, followLinks: false) !=
            FileSystemEntityType.directory) {
      throw FileSystemException('no tracker folder', folder);
    }
    _trash.move(folder);
  }

  /// The helper's data folders to the Trash, refused while the helper still
  /// answers, as on the Mac: it would go on writing into the Trash. The
  /// installation's go first and the window's last; one already gone is
  /// passed over. [LocalDataNotTrashed] names what stayed: every folder
  /// when one is no folder to trash, the one the Trash refused and those
  /// after it when it did (task 431).
  Future<void> trashLocalData({List<String> extra = const []}) async {
    if (await (helperAnswers?.call() ?? Future.value(false))) {
      throw FileSystemException('the helper is running', places.data);
    }
    final (:taken, :left) = localDataFolders(extra: extra);
    final order = taken.reversed.toList();
    final refused = [
      ...left,
      for (final path in order)
        if (!_trashableFolder(path)) path,
    ];
    if (refused.isNotEmpty) throw LocalDataNotTrashed(refused);
    for (var at = 0; at < order.length; at++) {
      if (!_present(order[at])) continue;
      try {
        _trash.move(order[at]);
      } on FileSystemException {
        throw LocalDataNotTrashed([
          for (final path in order.skip(at))
            if (_present(path)) path,
        ]);
      }
    }
  }

  /// What [trashLocalData] would refuse, asked before the window lets go
  /// of its files: a folder that is none to trash, or one on another file
  /// system than the Trash, which takes nothing across. The volumes are
  /// `stat`'s; when it does not answer the move itself says.
  Future<void> checkLocalData({List<String> extra = const []}) async {
    final (:taken, :left) = localDataFolders(extra: extra);
    final refused = [
      ...left,
      for (final path in taken)
        if (!_trashableFolder(path)) path,
    ];
    final present = [
      for (final path in taken)
        if (_present(path) && !refused.contains(path)) path,
    ];
    if (present.isNotEmpty) {
      final devices = await _devices([
        _nearestPresent(_trash.root),
        ...present,
      ]);
      if (devices != null) {
        for (var at = 0; at < present.length; at++) {
          if (devices[at + 1] != devices.first) refused.add(present[at]);
        }
      }
    }
    if (refused.isNotEmpty) throw LocalDataNotTrashed(refused);
  }

  /// The data folders «move the data to the Trash» takes, the window's
  /// first: [extra], the folder the helper's plan named, and the one the
  /// last uninstall named, when another than the window's — a helper set
  /// up under another `XDG_DATA_HOME` (task 431). A repeat, after links,
  /// and a folder inside one taken are left out, the taken one carrying
  /// it; one holding a taken one is [left], as it would carry that.
  ({List<String> taken, List<String> left}) localDataFolders({
    List<String> extra = const [],
  }) {
    final taken = <String>[];
    final keys = <String>[];
    final left = <String>[];
    bool inside(String inner, String outer) =>
        inner.startsWith(outer.endsWith('/') ? outer : '$outer/');
    for (final path in [places.data, ...extra, ?removedData]) {
      final key = _resolved(path);
      if (keys.contains(key) || keys.any((outer) => inside(key, outer))) {
        continue;
      }
      if (keys.any((inner) => inside(inner, key))) {
        left.add(path);
        continue;
      }
      keys.add(key);
      taken.add(path);
    }
    return (taken: taken, left: left);
  }

  /// A folder the Trash may take as [trashFile] does, and no link: not the
  /// root, the home folder or one above it, given whole. One that is gone
  /// passes: there is nothing to take.
  bool _trashableFolder(String path) {
    final home = environment['HOME'];
    if (!path.startsWith('/') ||
        path == '/' ||
        path == home ||
        (home != null && home.startsWith('$path/'))) {
      return false;
    }
    return switch (FileSystemEntity.typeSync(path, followLinks: false)) {
      FileSystemEntityType.notFound || FileSystemEntityType.directory => true,
      _ => false,
    };
  }

  static bool _present(String path) =>
      FileSystemEntity.typeSync(path, followLinks: false) !=
      FileSystemEntityType.notFound;

  /// [path] without links, the part that is not there yet kept as it is.
  static String _resolved(String path) {
    if (!path.startsWith('/')) return path;
    final present = _nearestPresent(path);
    try {
      final resolved = Directory(present).resolveSymbolicLinksSync();
      var rest = path.substring(present.length);
      if (rest.startsWith('/')) rest = rest.substring(1);
      if (rest.isEmpty) return resolved;
      return resolved.endsWith('/') ? '$resolved$rest' : '$resolved/$rest';
    } on FileSystemException {
      return path;
    }
  }

  /// [path], or the nearest folder above it that is there: the Trash is
  /// made on its first use.
  static String _nearestPresent(String path) {
    var at = path;
    while (at.length > 1 && !_present(at)) {
      at = at.substring(0, at.lastIndexOf('/'));
      if (at.isEmpty) at = '/';
    }
    return at;
  }

  /// The device numbers of [paths], one each, as `stat` says them of what
  /// they lead to; none when it could not say.
  Future<List<String>?> _devices(List<String> paths) async {
    try {
      // Through links: `$XDG_DATA_HOME` may be one, and the Trash is made
      // where it leads (review of task 431, finding 3).
      final result = await _run('stat', ['-L', '-c', '%d', '--', ...paths]);
      final lines = '${result.stdout}'.trim().split('\n');
      if (result.exitCode != 0 || lines.length != paths.length) return null;
      return lines;
    } on ProcessException {
      return null;
    }
  }

  // MARK: Memory

  bool madeUpCharts() => memory.flag(WindowMemoryFile.madeUpCharts);
  String? rememberedTheme() => memory.string(WindowMemoryFile.theme);
  Future<void> rememberTheme(AppTheme theme) =>
      memory.set(WindowMemoryFile.theme, theme.name);
  String? windowLayout() => memory.kept(WindowMemoryFile.layout);
  Future<void> rememberWindowLayout(String layout) =>
      memory.set(WindowMemoryFile.layout, layout);
  String? launchMemory() => memory.kept(WindowMemoryFile.launches);
  Future<void> rememberLaunchMemory(String text) =>
      memory.set(WindowMemoryFile.launches, text);
  String? bottomTerminals() => memory.string(WindowMemoryFile.bottomTerminals);
  Future<void> rememberBottomTerminals(String text) =>
      memory.set(WindowMemoryFile.bottomTerminals, text);

  /// The size the window had when the owner left it, for the runner to
  /// give it before the first frame.
  ({double width, double height})? windowSize() => memory.windowSize;

  /// How the window opens: maximized the first time and when the owner left
  /// it so, KWin giving it the room its panels leave; else at the size the
  /// owner left it, no larger than that room once it is known. Wayland
  /// tells no program where the panels stand, and the first launch's size
  /// put the window's foot under them on a small screen (the owner's word
  /// of 2026-12-18, task 111, question 12).
  WindowOpening windowOpening() {
    final size = memory.windowSize;
    final bound = memory.sizeAt(WindowMemoryFile.bound);
    if (size == null || memory.flag(WindowMemoryFile.maximized)) {
      return WindowOpening(maximized: true, bound: bound);
    }
    return WindowOpening(
      maximized: false,
      width: bound == null ? size.width : math.min(size.width, bound.width),
      height: bound == null ? size.height : math.min(size.height, bound.height),
      bound: bound,
    );
  }

  /// The window's size as the runner said it last, for the next launch:
  /// a maximized window's is the bound of the others.
  Future<void> rememberWindowSize(
    double width,
    double height, {
    bool maximized = false,
  }) async {
    final size = {'width': width.round(), 'height': height.round()};
    await memory.set(
      maximized ? WindowMemoryFile.bound : WindowMemoryFile.size,
      size,
    );
    await memory.set(WindowMemoryFile.maximized, maximized ? true : null);
  }

  // MARK: Editors and the browser

  /// The `.desktop` file that answers [scheme], as `xdg-mime` says, and the
  /// name it goes by; nothing when none does.
  Future<({String path, String name})?> _handler(String scheme) async {
    final ProcessResult result;
    try {
      result = await _run('xdg-mime', [
        'query',
        'default',
        'x-scheme-handler/$scheme',
      ]);
    } on ProcessException {
      return null;
    }
    final id = '${result.stdout}'.trim();
    if (result.exitCode != 0 || !id.endsWith('.desktop') || id.contains('/')) {
      return null;
    }
    for (final folder in _applicationFolders()) {
      // A desktop id with dashes may lie in a subfolder: `kde-x.desktop` is
      // `kde/x.desktop` too.
      for (final candidate in {
        '$folder/$id',
        '$folder/${id.replaceFirst('-', '/')}',
      }) {
        final file = File(candidate);
        if (!file.existsSync()) continue;
        final name = _desktopEntry(file)['Name'] ?? '';
        return (path: candidate, name: name.isEmpty ? id : name);
      }
    }
    return null;
  }

  Iterable<String> _applicationFolders() sync* {
    final dataHome = environment['XDG_DATA_HOME'];
    yield '${dataHome != null && dataHome.startsWith('/') ? dataHome : '${environment['HOME']}/.local/share'}/applications';
    final dirs = environment['XDG_DATA_DIRS'];
    for (final folder
        in (dirs == null || dirs.isEmpty ? '/usr/local/share:/usr/share' : dirs)
            .split(':')) {
      if (folder.startsWith('/')) yield '$folder/applications';
    }
  }

  /// The keys of the `[Desktop Entry]` of [file], as they are written; none
  /// when it does not read.
  static Map<String, String> _desktopEntry(File file) {
    final entry = <String, String>{};
    try {
      var inEntry = false;
      for (final line in file.readAsLinesSync()) {
        final trimmed = line.trim();
        if (trimmed.startsWith('[')) {
          inEntry = trimmed == '[Desktop Entry]';
          continue;
        }
        final equals = trimmed.indexOf('=');
        if (!inEntry || equals <= 0 || trimmed.startsWith('#')) continue;
        entry.putIfAbsent(
          trimmed.substring(0, equals).trimRight(),
          () => trimmed.substring(equals + 1).trimLeft(),
        );
      }
    } on FileSystemException {
      return const {};
    } on FormatException {
      return const {};
    }
    return entry;
  }

  /// The code editors this system has, one per scheme, in the order the
  /// window offers them; the editor's `app` is its `.desktop` file.
  Future<List<CodeEditor>> codeEditors() async => [
    for (final scheme in EditorLinks.schemes)
      if (await _handler(scheme) case final found?)
        CodeEditor(id: scheme, name: found.name, app: found.path),
  ];

  /// Opens [path] in the editor answering [scheme], by the address
  /// `EditorLinks` builds, with `xdg-open`, which hands it to that editor.
  Future<bool> openInCodeEditor(
    String scheme,
    String path, {
    int? line,
    int? column,
  }) async {
    final address = EditorLinks.address(
      scheme: scheme,
      path: path,
      line: line,
      column: column,
    );
    if (address == null || await _handler(scheme) == null) return false;
    return _ran(_commands.open('$address'));
  }

  /// Opens the file at [path] in the browser — the application that answers
  /// an `https` address — whatever its type prefers, with `gio launch`.
  ///
  /// At the place [at] in it, `?…#…`, its browser is started from here: both
  /// `gio launch` and `xdg-open` make a path of a `file:` address and lose
  /// its parameters and section (task 440). A browser that cannot be started
  /// so opens the page at its top, as without a place.
  Future<bool> openInBrowser(String path, {String? at}) async {
    if (!path.startsWith('/')) return false;
    final browser = await _handler('https');
    if (browser == null) return false;
    if (at != null && await _browseAt(browser.path, path, at)) return true;
    return _ran(('gio', ['launch', browser.path, path]));
  }

  /// Whether the browser of the `.desktop` file [browser] was started on the
  /// page at [path], at the place [at] in it.
  Future<bool> _browseAt(String browser, String path, String at) async {
    if (!at.startsWith('?') && !at.startsWith('#')) return false;
    final entry = _desktopEntry(File(browser));
    if (entry['Terminal'] == 'true') return false;
    final Uri address;
    try {
      address = Uri.parse('${Uri.file(path, windows: false)}$at');
    } on FormatException {
      return false;
    }
    final command = desktopCommand(
      entry['Exec'] ?? '',
      '$address',
      name: entry['Name'] ?? '',
      file: browser,
    );
    if (command == null) return false;
    // A shell started elsewhere than in `Path` starts well and finds no
    // script of its own: nothing would open.
    final folder = _keyFileText(entry['Path'] ?? '');
    if (folder.isNotEmpty && !Directory(folder).existsSync()) return false;
    try {
      await _start(
        command.first,
        command.sublist(1),
        folder: folder.isEmpty ? null : folder,
      );
      return true;
    } on ProcessException {
      return false;
    }
  }

  /// The program and its arguments that [exec], the `Exec` of a `.desktop`
  /// file as it is written there, runs on [address]: the freedesktop Desktop
  /// Entry Specification, «The Exec key». Null when it takes no address,
  /// `%u` or `%U`, or is not written right. [name] stands for `%c`, and
  /// [file] for `%k`.
  static List<String>? desktopCommand(
    String exec,
    String address, {
    String name = '',
    String file = '',
  }) {
    final words = _execWords(_keyFileText(exec));
    if (words == null) return null;
    var takesAddress = false;
    final command = <String>[];
    for (final word in words) {
      final said = word.replaceAllMapped(_fieldCode, (match) {
        switch (match[1]) {
          case '%':
            return '%';
          case 'u' || 'U':
            takesAddress = true;
            return address;
          case 'c':
            return name;
          case 'k':
            return file;
          // `%i` is an icon, `%f` and `%F` files, the rest is of old.
          default:
            return '';
        }
      });
      // A code that stands for nothing is no argument; `""` is one.
      if (said.isNotEmpty || word.isEmpty) command.add(said);
    }
    return takesAddress && command.first.isNotEmpty ? command : null;
  }

  /// What [value], a `.desktop` file's as it is written there, says.
  static String _keyFileText(String value) => value.replaceAllMapped(
    _keyFileEscape,
    (match) => switch (match[1]) {
      's' => ' ',
      'n' => '\n',
      't' => '\t',
      'r' => '\r',
      _ => r'\',
    },
  );

  static final _keyFileEscape = RegExp(r'\\([sntr\\])');
  static final _fieldCode = RegExp('%([%a-zA-Z])');

  /// The words of a command line, its quotes let go, as a shell reads them;
  /// null when a quote is not closed.
  static List<String>? _execWords(String line) {
    final words = <String>[];
    StringBuffer? word;
    String? quote;
    for (var i = 0; i < line.length; i++) {
      final char = line[i];
      if (quote != null) {
        if (char == quote) {
          quote = null;
        } else if (char == r'\' &&
            quote == '"' &&
            i + 1 < line.length &&
            r'"`$\'.contains(line[i + 1])) {
          word!.write(line[++i]);
        } else {
          word!.write(char);
        }
      } else if (char == ' ' || char == '\t' || char == '\n') {
        if (word != null) words.add('$word');
        word = null;
      } else {
        word ??= StringBuffer();
        if (char == '"' || char == "'") {
          quote = char;
        } else if (char == r'\' && i + 1 < line.length) {
          word.write(line[++i]);
        } else {
          word.write(char);
        }
      }
    }
    if (quote != null) return null;
    if (word != null) words.add('$word');
    return words;
  }

  /// Opens the folder [path] in the file manager, made first if it is not
  /// there: «Help → Show Log in File Manager».
  Future<bool> openFolder(String path) async {
    try {
      Directory(path).createSync(recursive: true);
    } on FileSystemException {
      return false;
    }
    return _ran(_commands.open(path));
  }

  /// Selects [path] in the file manager (`HostCommands.reveal`).
  Future<bool> selectInFinder(String path) async {
    if (FileSystemEntity.typeSync(path, followLinks: false) ==
        FileSystemEntityType.notFound) {
      return false;
    }
    return _ran(_commands.reveal(path));
  }

  Future<bool> _ran((String, List<String>) command) async {
    try {
      final result = await _run(command.$1, command.$2);
      return result.exitCode == 0;
    } on ProcessException {
      return false;
    }
  }

  // MARK: Fonts and files

  /// The monospaced families fontconfig knows, each with its upright faces
  /// by weight, lightest first: what Settings offers the console.
  Future<List<MonospaceFont>> monospaceFonts() async {
    final listed = await _fontconfig('fc-list', [_fontLine, ':spacing=mono']);
    if (listed == null) return const [];
    final fonts = monospaceFontsIn(listed);
    final standard = await _fontconfig('fc-match', [
      '%{family[0]}',
      'monospace',
    ]);
    final family = standard?.trim() ?? '';
    if (family.isEmpty) return fonts;
    standardMonospace = family;
    if (fonts.any((font) => font.family == family)) return fonts;
    // Some do not say of themselves that they are monospaced.
    final name = family.replaceAllMapped(
      RegExp(r'[\\:,-]'),
      (sign) => '\\${sign[0]}',
    );
    final own = await _fontconfig('fc-list', [_fontLine, ':family=$name']);
    return own == null ? fonts : monospaceFontsIn('$listed\n$own');
  }

  /// The family fontconfig draws `monospace` in, once [monospaceFonts] has
  /// asked it.
  String? standardMonospace;

  static const _fontLine = r'%{family[0]}\t%{style[0]}\t%{weight}\t%{slant}\n';

  /// What [program] of fontconfig prints by the format and the pattern of
  /// [asked]; null when it is not there or fails.
  Future<String?> _fontconfig(String program, List<String> asked) async {
    try {
      final result = await _run(program, ['-f', ...asked]);
      return result.exitCode == 0 ? '${result.stdout}' : null;
    } on ProcessException {
      return null;
    }
  }

  /// [listing], the lines `fc-list` printed, as families and faces: italic
  /// and oblique faces left out, one face a weight, the first named.
  static List<MonospaceFont> monospaceFontsIn(String listing) {
    final byFamily = <String, Map<int, String>>{};
    for (final line in const LineSplitter().convert(listing)) {
      final parts = line.split('\t');
      if (parts.length < 4) continue;
      final family = parts[0].trim();
      final style = parts[1].trim();
      final slant = int.tryParse(parts[3].trim()) ?? 0;
      if (family.isEmpty || slant != 0) continue;
      final weight = _cssWeight(style, int.tryParse(parts[2].trim()));
      byFamily.putIfAbsent(family, () => {}).putIfAbsent(weight, () => style);
    }
    final families = byFamily.keys.toList()..sort();
    return [
      for (final family in families)
        (
          family: family,
          faces: [
            for (final weight in byFamily[family]!.keys.toList()..sort())
              (weight: weight, name: byFamily[family]![weight]!),
          ],
        ),
    ];
  }

  /// A face's weight as CSS names it: by its style name first, as on the
  /// Mac, then by fontconfig's own scale.
  static int _cssWeight(String style, int? fontconfig) {
    final key = style.toLowerCase().replaceAll(RegExp('[^a-z]'), '');
    switch (key) {
      case 'thin' || 'hairline':
        return 100;
      case 'extralight' || 'ultralight':
        return 200;
      case 'light':
        return 300;
      case 'regular' || 'normal' || 'book' || 'roman' || 'plain':
        return 400;
      case 'medium':
        return 500;
      case 'semibold' || 'demibold':
        return 600;
      case 'bold':
        return 700;
      case 'extrabold' || 'ultrabold' || 'heavy':
        return 800;
      case 'black':
        return 900;
    }
    final value = fontconfig ?? 80;
    if (value <= 20) return 100;
    if (value <= 45) return 200;
    if (value <= 65) return 300;
    if (value <= 90) return 400;
    if (value <= 140) return 500;
    if (value <= 190) return 600;
    if (value <= 202) return 700;
    if (value <= 207) return 800;
    return 900;
  }

  /// Whether the file at [path] is text a code editor should open: the
  /// first 8 KiB with no zero byte, read as UTF-8, a letter cut at the end
  /// let go. A folder, or a file that cannot be read, is not text.
  bool isTextFile(String path) {
    if (FileSystemEntity.typeSync(path) != FileSystemEntityType.file) {
      return false;
    }
    final List<int> head;
    RandomAccessFile? file;
    try {
      file = File(path).openSync();
      head = file.readSync(_sniffed);
    } on FileSystemException {
      return false;
    } finally {
      file?.closeSync();
    }
    return isTextHead(head, cut: head.length == _sniffed);
  }

  static const _sniffed = 8192;

  /// [head] has no zero byte and reads as UTF-8; when [cut], up to three
  /// bytes of a letter at its end are let go.
  static bool isTextHead(List<int> head, {required bool cut}) {
    if (head.contains(0)) return false;
    for (var drop = 0; drop <= (cut ? 3 : 0); drop++) {
      if (drop > head.length) break;
      try {
        utf8.decode(head.sublist(0, head.length - drop));
        return true;
      } on FormatException {
        continue;
      }
    }
    return false;
  }

  // MARK: Pictures

  static const _copied = {'png', 'jpg', 'jpeg', 'gif', 'heic', 'webp'};
  static const _converted = {'tiff', 'tif', 'bmp'};

  /// The picture file at [source] written to a file of its own in
  /// [folder], as the Mac writes one the Finder copied: one the tracker
  /// takes copied, another made PNG. Null for a file that is no picture.
  Future<ClipboardImage?> pictureFileToFile(
    String folder, {
    required String source,
  }) async {
    final dot = source.lastIndexOf('.');
    final ext = dot < 0 ? '' : source.substring(dot + 1).toLowerCase();
    if (!_copied.contains(ext) && !_converted.contains(ext)) return null;
    try {
      if (_copied.contains(ext)) {
        final file = File(source);
        if (file.lengthSync() > ClipboardImageTooLarge.limit) {
          return const ClipboardImageTooLarge();
        }
        final target = _target(folder, 'paste', ext);
        file.copySync(target);
        return ClipboardImageFile(target);
      }
      final png = await _png(await File(source).readAsBytes());
      if (png == null) return const ClipboardImageUnwritten();
      if (png.length > ClipboardImageTooLarge.limit) {
        return const ClipboardImageTooLarge();
      }
      final target = _target(folder, 'paste', 'png');
      File(target).writeAsBytesSync(png, flush: true);
      return ClipboardImageFile(target);
    } on FileSystemException {
      return const ClipboardImageUnwritten();
    }
  }

  /// The name the runner keeps the clipboard's picture under in its folder
  /// when it is too large, for [shrinkPictureToFile].
  static const tooLarge = 'too-large.png';

  /// A picture too large for the tracker made smaller, a PNG in [folder]
  /// whose long side is at most its own and 3840, shrunk by a quarter until
  /// it fits: the file at [source], or the clipboard's picture. Null when
  /// there is no picture or it could not be made small enough.
  Future<String?> shrinkPictureToFile(String folder, {String? source}) async {
    String? fromClipboard;
    try {
      // The picture refused, as the runner kept it, not the clipboard's now:
      // another may have been copied meanwhile (review of task 111, round 2,
      // finding 3).
      final kept = '$folder/$tooLarge';
      final path =
          source ??
          (fromClipboard = File(kept).existsSync()
              ? kept
              : await clipboardImage?.call(folder));
      if (path == null) return null;
      final bytes = await File(path).readAsBytes();
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      final width = frame.image.width;
      final height = frame.image.height;
      frame.image.dispose();
      codec.dispose();
      var side = math.min(math.max(width, height), 3840);
      while (side >= 256) {
        final scale = side / math.max(width, height);
        final png = await _png(
          bytes,
          width: (width * scale).round(),
          height: (height * scale).round(),
        );
        if (png == null) return null;
        if (png.length <= ClipboardImageTooLarge.limit) {
          final target = _target(folder, 'shrunk', 'png');
          File(target).writeAsBytesSync(png, flush: true);
          return target;
        }
        side = side * 3 ~/ 4;
      }
      return null;
    } on FileSystemException {
      return null;
    } on Exception {
      // A file dart:ui does not read is no picture to make smaller.
      return null;
    } finally {
      if (fromClipboard != null) {
        try {
          File(fromClipboard).deleteSync();
        } on FileSystemException {
          // Left in the paste folder, which is the window's own.
        }
      }
    }
  }

  static Future<List<int>?> _png(
    List<int> bytes, {
    int? width,
    int? height,
  }) async {
    try {
      final codec = await ui.instantiateImageCodec(
        Uint8List.fromList(bytes),
        targetWidth: width,
        targetHeight: height,
      );
      final frame = await codec.getNextFrame();
      final data = await frame.image.toByteData(format: ui.ImageByteFormat.png);
      frame.image.dispose();
      codec.dispose();
      return data?.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    } on Exception {
      return null;
    }
  }

  static String _target(String folder, String kind, String ext) {
    Directory(folder).createSync(recursive: true);
    final random = math.Random.secure();
    final id = List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    return '$folder/$kind-$id.$ext';
  }

  // MARK: Open at login

  /// The window's entry in the desktop's autostart (task 112, design §2):
  /// `$XDG_CONFIG_HOME/autostart/app.saqlume.desktop`, the XDG
  /// Autostart standard Plasma reads at login.
  String get autostartPath {
    final named = environment['XDG_CONFIG_HOME'];
    final config = named != null && named.startsWith('/')
        ? named
        : '${environment['HOME'] ?? ''}/.config';
    return '$config/autostart/app.saqlume.desktop';
  }

  /// [windowProgram] as an `Exec` key's value, in the autostart entry and
  /// the menu's: quoted, the quote, `` ` ``, `$` and `\` escaped inside the
  /// quotes, then `\` escaped again as a string of the file, and `%`
  /// doubled — the Desktop Entry spec.
  String get _exec {
    final quoted = windowProgram.replaceAllMapped(
      RegExp(r'["`$\\]'),
      (match) => '\\${match[0]}',
    );
    return '"$quoted"'.replaceAll(r'\', r'\\').replaceAll('%', '%%');
  }

  /// Whether the window opens at login: what stands in the system, not what
  /// the window remembers. An entry hidden, or one that starts another
  /// program — the bundle moved — is off; turning it on writes it anew.
  NativeServiceStatus openAtLoginStatus() {
    final List<String> lines;
    try {
      lines = File(autostartPath).readAsLinesSync();
    } on FileSystemException {
      return NativeServiceStatus.notRegistered;
    }
    var exec = false;
    for (final line in lines) {
      final trimmed = line.trim();
      if (trimmed == 'Hidden=true') return NativeServiceStatus.notRegistered;
      if (trimmed.startsWith('Exec=')) {
        exec = trimmed.substring(5) == _exec;
      }
    }
    return exec
        ? NativeServiceStatus.enabled
        : NativeServiceStatus.notRegistered;
  }

  /// Writes the window's autostart entry, beside it and renamed into place,
  /// or removes it. A file of a few lines: written at once, as a press in
  /// the settings or the removal waits for it.
  Future<NativeServiceStatus> setOpenAtLogin(bool enabled) async {
    final file = File(autostartPath);
    try {
      if (enabled) {
        _writeBeside(
          file,
          utf8.encode(
            '[Desktop Entry]\n'
            'Type=Application\n'
            'Name=saqlume\n'
            'Exec=$_exec\n'
            'Icon=app.saqlume\n',
          ),
        );
      } else if (file.existsSync()) {
        file.deleteSync();
      }
    } on FileSystemException {
      // What stands is what is told.
    }
    return openAtLoginStatus();
  }

  /// At the window's start (task 114, design §4): an autostart entry that is
  /// on but starts another program — the folder moved, or a new release was
  /// unpacked elsewhere — is written anew for this one. The owner turned on
  /// saqlume at login, not that folder. An entry Plasma's settings hid stays
  /// as it is.
  void followAutostart() {
    final List<String> lines;
    try {
      lines = File(autostartPath).readAsLinesSync();
    } on FileSystemException {
      return;
    }
    String? exec;
    for (final line in lines) {
      final trimmed = line.trim();
      if (trimmed == 'Hidden=true') return;
      if (trimmed.startsWith('Exec=')) exec = trimmed.substring(5);
    }
    if (exec == null || exec == _exec) return;
    unawaited(setOpenAtLogin(true));
  }

  /// Writes [bytes] into [file] beside it and renamed into place, so that
  /// whoever reads it sees the old file or the new one, never half of it.
  static void _writeBeside(File file, List<int> bytes) {
    file.parent.createSync(recursive: true);
    File('${file.path}.next')
      ..writeAsBytesSync(bytes, flush: true)
      ..renameSync(file.path);
  }

  /// Opens Plasma's «Autostart» settings, where the owner sees the entry
  /// beside the others. The settings window lives on by itself.
  Future<bool> openAutostartSettings() => _ran((
    'sh',
    ['-c', 'exec setsid -f systemsettings kcm_autostart >/dev/null 2>&1'],
  ));

  // MARK: The applications menu

  /// `$XDG_DATA_HOME`, or `~/.local/share` when it names no absolute path.
  String get _dataHome {
    final named = environment['XDG_DATA_HOME'];
    return named != null && named.startsWith('/')
        ? named
        : '${environment['HOME'] ?? ''}/.local/share';
  }

  /// The window's entry in the applications menu (task 114, design §3),
  /// named by the application id: by it Plasma ties the window's banners
  /// to the window and keeps them in its history (task 112).
  String get menuEntryPath => '$_dataHome/applications/app.saqlume.desktop';

  /// The menu's icon, in the hicolor theme every desktop looks in.
  String get menuIconPath =>
      '$_dataHome/icons/hicolor/scalable/apps/app.saqlume.svg';

  /// The icon this build carries beside its program (`linux/CMakeLists.txt`).
  String get bundledIcon =>
      '${File(windowProgram).parent.path}/data/app.saqlume.svg';

  String get _menuEntry =>
      '[Desktop Entry]\n'
      'Type=Application\n'
      'Name=saqlume\n'
      'GenericName=Coding agent console\n'
      'GenericName[ru]=Консоль агентов программирования\n'
      'Comment=Watches the coding agents on this computer\n'
      'Comment[ru]=Следит за агентами программирования на этом компьютере\n'
      'Exec=$_exec\n'
      'Icon=app.saqlume\n'
      'Terminal=false\n'
      'Categories=Development;\n'
      'Keywords=claude;codex;agy;agent;\n'
      'StartupWMClass=app.saqlume\n'
      'StartupNotify=true\n';

  /// Puts the window into the applications menu at its start, with no
  /// installer to do it: the entry and the icon, each only when it differs
  /// from what stands, so a start like the one before writes nothing. A
  /// write that fails leaves what stands: the menu is no reason not to open.
  /// After a change Plasma's menu cache is rebuilt by `kbuildsycoca6` where
  /// there is one: KRunner otherwise went on offering the old entry
  /// (measured on Plasma 6.8, task 114).
  void placeInMenu() {
    var changed = _placed(File(menuEntryPath), utf8.encode(_menuEntry));
    final icon = File(bundledIcon);
    try {
      if (icon.existsSync()) {
        changed =
            _placed(File(menuIconPath), icon.readAsBytesSync()) || changed;
      }
    } on FileSystemException {
      // The entry stands without it.
    }
    if (!changed) return;
    unawaited(
      _ran((
        'sh',
        [
          '-c',
          'command -v kbuildsycoca6 >/dev/null || exit 0; '
              'exec setsid -f kbuildsycoca6 >/dev/null 2>&1',
        ],
      )),
    );
  }

  /// Takes the window out of the applications menu: «Remove saqlume».
  void removeFromMenu() {
    for (final path in [menuEntryPath, menuIconPath]) {
      try {
        final file = File(path);
        if (file.existsSync()) file.deleteSync();
      } on FileSystemException {
        // What stands is what is left.
      }
    }
  }

  /// Writes [bytes] into [file] unless it holds them already; whether it
  /// wrote.
  static bool _placed(File file, List<int> bytes) {
    try {
      if (file.existsSync() && _same(file.readAsBytesSync(), bytes)) {
        return false;
      }
      _writeBeside(file, bytes);
      return true;
    } on FileSystemException {
      return false;
    }
  }

  static bool _same(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  // MARK: The helper

  /// The program the helper is installed as, run for `uninstall`; the one
  /// in this window's build, run for `install`, `unregister` and `status`
  /// (the installed one when the build has none).
  String get installedHelper => places.helperProgram;
  String get bundledHelper =>
      '${File(windowProgram).parent.path}/lib/saqlume-helper';

  /// Whether the installed helper knows this window's program as the
  /// window (`install --window`): false makes the window install it again,
  /// as for another release. Null until the status was asked.
  bool? helperKnowsThisWindow;

  /// The installed helper's folders, by the last status that said how the
  /// service stands; null before one, and with no helper installed: the
  /// window's own [places] are all there is then (task 456).
  HelperFolders? helperFolders;

  final _firstStatus = Completer<void>();

  /// How long a shell waits for [firstHelperStatus].
  static const firstStatusPatience = Duration(seconds: 3);

  /// Done once the first [helperStatus] is over, whatever it said, or after
  /// [firstStatusPatience]; null when it is over already. A terminal the
  /// window brings back at its start would otherwise be told
  /// `SAQLUME_RUN_BIN` before [helperFolders] is known, for all its life.
  Future<void>? get firstHelperStatus => _firstStatus.isCompleted
      ? null
      : _firstStatus.future.timeout(firstStatusPatience, onTimeout: () {});

  /// What the last `uninstall` left behind for the owner to remove.
  HelperLeftovers? lastLeftovers;

  /// The data folder the last `uninstall` named for its installation,
  /// another than the window's when that was set up under another
  /// `XDG_DATA_HOME`: [trashLocalData] takes it too (task 431).
  String? removedData;

  /// How the service stands, asked of this build's program first: `status`
  /// finds the service through systemd, not by this window's
  /// `XDG_DATA_HOME`, so a window started with another one sees a service
  /// the owner unregistered as unregistered, not as nothing installed; and
  /// a program installed before task 415 does not know `unregistered` at
  /// all (review of the design of task 430, findings 1 and 2).
  ///
  /// [NativeServiceStatus.withdrawn] while the owner's `unregister` keeps
  /// the service down. A status not read, or one systemd did not give,
  /// leaves [helperKnowsThisWindow] as it was: «installed by another
  /// window» would install over the owner's unregistering (finding 3).
  /// [helperFolders] stay then too.
  Future<NativeServiceStatus> helperStatus() async {
    try {
      return await _askStatus();
    } finally {
      if (!_firstStatus.isCompleted) _firstStatus.complete();
    }
  }

  Future<NativeServiceStatus> _askStatus() async {
    final program = File(bundledHelper).existsSync()
        ? bundledHelper
        : installedHelper;
    if (!File(program).existsSync()) {
      helperKnowsThisWindow = false;
      helperFolders = null;
      return NativeServiceStatus.notRegistered;
    }
    final said = await _helper(program, ['status', '--json']);
    final state = said?['state'];
    if (said != null && state != 'unknown') {
      helperKnowsThisWindow = said['window'] == windowProgram;
      helperFolders = HelperFolders.of(said);
    }
    return switch (state) {
      'not_installed' => NativeServiceStatus.notRegistered,
      'unregistered' => NativeServiceStatus.withdrawn,
      'running' || 'stopped' || 'failed' => NativeServiceStatus.enabled,
      _ => NativeServiceStatus.unknown,
    };
  }

  /// Installs the helper from this build, over one that runs: `install`
  /// copies the program into place and restarts the service, taking
  /// nothing away. [NativeServiceStatus.notFound] for a build without it.
  Future<NativeServiceStatus> registerHelper() async {
    if (!File(bundledHelper).existsSync()) return NativeServiceStatus.notFound;
    final said = await _helper(bundledHelper, [
      'install',
      '--window',
      windowProgram,
      '--json',
    ], patience: const Duration(seconds: 90));
    if (said?['result'] == 'installed') {
      helperKnowsThisWindow = true;
      return NativeServiceStatus.enabled;
    }
    throw HelperCommandFailed('install', said?['reason'] as String?);
  }

  /// Unregisters the helper by the owner's word, as the Mac does (task
  /// 415): `unregister` stops the service and keeps it from starting; the
  /// hooks, the MCP entry, the Telegram token and the programs stay, and
  /// [registerHelper] brings it all back. Run by this build's program, which
  /// knows the command when the installed one is older; by the installed one
  /// in a build without it.
  Future<NativeServiceStatus> unregisterHelper() async {
    final program = File(bundledHelper).existsSync()
        ? bundledHelper
        : installedHelper;
    if (!File(program).existsSync()) return NativeServiceStatus.notRegistered;
    final said = await _helper(program, [
      'unregister',
      '--json',
    ], patience: const Duration(seconds: 60));
    return switch (said?['result']) {
      'unregistered' => NativeServiceStatus.withdrawn,
      // Nothing to take off, and no mark written: «taken off» would be a
      // choice that is not remembered (review of the design of task 430,
      // round 2, finding 5).
      'not_installed' => NativeServiceStatus.notRegistered,
      _ => throw HelperCommandFailed('unregister', said?['reason'] as String?),
    };
  }

  /// Removes the helper with Saqlume: hooks, the Telegram token, the MCP
  /// entry and the service; the data stays. By its installed copy, which
  /// knows its installation best; when this window's `XDG_DATA_HOME` holds
  /// none, by this build's program, which finds the installation by the
  /// service systemd has loaded (task 431).
  Future<NativeServiceStatus> removeHelper() async {
    lastLeftovers = null;
    removedData = null;
    final program = [
      installedHelper,
      bundledHelper,
    ].where((path) => File(path).existsSync()).firstOrNull;
    if (program == null) return NativeServiceStatus.notRegistered;
    final said = await _helper(program, [
      'uninstall',
      '--json',
    ], patience: const Duration(seconds: 120));
    final result = said?['result'];
    if (result != 'uninstalled' && result != 'not_installed') {
      throw HelperCommandFailed(
        'uninstall',
        said?['reason'] as String?,
        path: switch (said?['path']) {
          final String path when path.startsWith('/') => path,
          _ => null,
        },
      );
    }
    helperFolders = null;
    if (result == 'uninstalled') {
      if (said?['data'] case final String data when data.startsWith('/')) {
        removedData = data;
      }
    }
    final telegram = said?['telegram_left'];
    final claude = said?['claude_server_left'] == true;
    final hooks = HelperLeftovers.foldersFromJson(said);
    if (telegram is String || claude || hooks.isNotEmpty) {
      lastLeftovers = HelperLeftovers(
        hooks: hooks,
        telegram: telegram is String ? telegram : null,
        claudeServer: claude,
      );
    }
    return NativeServiceStatus.notRegistered;
  }

  Future<Map<String, Object?>?> _helper(
    String program,
    List<String> arguments, {
    Duration patience = const Duration(seconds: 15),
  }) async {
    final ProcessResult result;
    try {
      result = await _run(program, arguments).timeout(patience);
    } on ProcessException {
      return null;
    } on TimeoutException {
      return null;
    }
    try {
      final json = jsonDecode('${result.stdout}');
      return json is Map<String, Object?> ? json : null;
    } on FormatException {
      return null;
    }
  }
}

/// What `uninstall` could not take away and says so: the Telegram token
/// left in a locked or absent wallet (`locked`, `unavailable`), and the MCP
/// entry Claude Code still lists.
class HelperLeftovers {
  const HelperLeftovers({
    this.telegram,
    this.claudeServer = false,
    this.hooks = const [],
  });

  final String? telegram;
  final bool claudeServer;

  /// The folders of settings of their own whose files could not be read or
  /// changed: saqlume's hooks may be left there (task 590).
  final List<String> hooks;

  /// [hooks] as the helper and its uninstall say them.
  static List<String> foldersFromJson(Map<String, Object?>? said) =>
      switch (said?['hooks_left']) {
        final List<Object?> folders => [...folders.whereType<String>()],
        _ => const [],
      };

  /// The token's entry in the wallet, as the helper labels it.
  static const tokenEntry = 'Saqlume: telegram.bot-token.v1';

  /// The command that takes the MCP entry away.
  static const claudeRemoval = 'claude mcp remove --scope user saqlume';
}

/// A helper command that ended without its answer: [reason] is its own word,
/// [path] what it was taking away when it stopped.
class HelperCommandFailed implements Exception {
  const HelperCommandFailed(this.command, this.reason, {this.path});

  final String command;
  final String? reason;
  final String? path;

  @override
  String toString() =>
      'saqlume-helper $command did not finish'
      '${reason == null ? '' : ': $reason'}'
      '${path == null ? '' : ' at $path'}.';
}

/// The data folders that stayed where they were when «move the data to the
/// Trash» did not take them all (task 431).
class LocalDataNotTrashed implements Exception {
  const LocalDataNotTrashed(this.paths);

  final List<String> paths;

  @override
  String toString() => 'not moved to the Trash: ${paths.join(', ')}';
}

/// Whether something answers on the helper's socket at [path] now.
Future<bool> helperSocketAnswers(String path) async {
  try {
    final socket = await Socket.connect(
      InternetAddress(path, type: InternetAddressType.unix),
      0,
      timeout: const Duration(seconds: 1),
    );
    socket.destroy();
    return true;
  } on SocketException {
    return false;
  } on TimeoutException {
    return false;
  }
}
