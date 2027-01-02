import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart' show Color;
import 'package:flutter/services.dart' show PlatformException;
import 'package:wayland_native_view/wayland_native_view.dart';

import '../core/native/native_control.dart';
import 'file_tabs.dart' show isPagePlace;
import 'page_host.dart';

/// Plasma's keyboard as the page types in it: its layouts as XKB names and
/// the one it has now, `group`, -1 when Plasma did not say.
typedef PageKeyboard = ({
  String layout,
  String variant,
  String options,
  String model,
  int group,
});

/// The compositor's keymap of [keyboard]: an empty name is xkbcommon's own.
WaylandKeyboardConfig _xkb(PageKeyboard keyboard) => WaylandKeyboardConfig(
  layout: keyboard.layout.isEmpty ? null : keyboard.layout,
  variant: keyboard.variant.isEmpty ? null : keyboard.variant,
  options: keyboard.options.isEmpty ? null : keyboard.options,
  model: keyboard.model.isEmpty ? null : keyboard.model,
);

/// The keyboard in [said], as the host gives it (`keyboardLayouts`); null
/// for anything else.
PageKeyboard? pageKeyboardFrom(Object? said) => switch (said) {
  {
    'layout': final String layout,
    'variant': final String variant,
    'options': final String options,
    'model': final String model,
    'group': final int group,
  } =>
    (
      layout: layout,
      variant: variant,
      options: options,
      model: model,
      group: group,
    ),
  _ => null,
};

/// One run of saqlume-page, the program of the html tabs' pages on Linux,
/// in its nested compositor (task 410, design §3).
abstract interface class PageRun {
  /// The compositor the tab's view draws; null in a case.
  WaylandNativeViewController? get controller;

  /// What the program says on its stdout, a line each.
  Stream<String> get lines;

  /// Tells the program [line], a JSON line on its stdin.
  void send(Map<String, Object?> line);

  /// The program's exit.
  Future<int> get exitCode;

  /// The snapshots the tab's texture shows, while [watchPresented] is on.
  Stream<int> get presented;
  Future<void> watchPresented(bool on);

  /// The keyboard the page types in: Plasma's layouts, when [names] changed,
  /// and its current one.
  Future<void> setKeyboard(PageKeyboard keyboard, {required bool names});

  /// Writes the frame the tab's texture shows to [path], a PNG: whether it
  /// was written.
  Future<bool> capture(String path);

  /// The compositor goes, and the program with SIGTERM if it is still there.
  Future<void> dispose();
}

/// Starts [program] in a compositor of its own, typing in [keyboard].
typedef StartPageRun = Future<PageRun> Function(
  String program,
  PageKeyboard? keyboard,
);

/// The pages of the window's html tabs on Linux: one saqlume-page for all of
/// them, in a nested Wayland compositor whose texture the tab shows
/// (`HtmlPageView`). The owner's answer of 2026-12-20 to the first question
/// of task 410: the tab where the system has Qt WebEngine, the browser where
/// it does not, as before.
///
/// The program starts with the first page shown and goes when no html tab is
/// left, or with the window: told to `quit`, it closes its pages and its
/// profile, which writes the cookies and storage to the disk, and only then
/// is the compositor taken down.
class LinuxPages implements PageHost {
  LinuxPages({
    this._program,
    StartPageRun? start,
    Future<bool> Function(String program)? check,
    Future<PageKeyboard?> Function()? keyboard,
    this.quitWait = const Duration(milliseconds: 2500),
    this.presentWait = const Duration(milliseconds: 150),
  }) : _startOverride = start,
       _check = check ?? _checkProgram,
       _askKeyboard = keyboard ?? _plasmaKeyboard;

  /// The window's: there is one window, and one program of pages for it.
  static final shared = LinuxPages();

  final String? _program;
  final StartPageRun? _startOverride;
  final Future<bool> Function(String program) _check;
  final Future<PageKeyboard?> Function() _askKeyboard;

  static Future<PageKeyboard?> _plasmaKeyboard() async =>
      pageKeyboardFrom(await const NativeControl().keyboardLayouts());

  /// Plasma's keyboard as last heard.
  PageKeyboard? _keyboard;

  /// How long `quit` waits for the program to close its profile: within the
  /// three seconds the host gives the window's quit.
  final Duration quitWait;

  /// How long a page that said it is shown waits for a frame of it in the
  /// texture: a page that does not move presents none after its first.
  final Duration presentWait;

  /// The program beside the window's: `lib/saqlume-page` of its bundle.
  String get program =>
      _program ??
      '${File(Platform.resolvedExecutable).parent.path}/lib/saqlume-page';

  /// Whether html opens in a tab: null until [check] answered, then whether
  /// the program can start, and false for the rest of the window's run once
  /// it failed before showing a page — the engine is there but does not
  /// work on this machine (design §3). Until true, html goes to the browser.
  ValueListenable<bool?> get engine => _engine;
  final _engine = ValueNotifier<bool?>(null);

  /// The compositor of the run the views draw, null while none runs.
  ValueListenable<WaylandNativeViewController?> get controller => _controller;
  final _controller = ValueNotifier<WaylandNativeViewController?>(null);

  /// What happened to the program, for the window's journal: the kind of
  /// event alone, never a page's text or address.
  Stream<String> get notes => _notes.stream;
  final _notes = StreamController<String>.broadcast();

  PageHostEvents? _events;

  /// The pages of the open html tabs, by key: what the program opens them
  /// with, their place as they last told it.
  final _pages = <String, Map<String, Object?>>{};

  /// What Esc a page did not take does, by the key of the tab shown.
  final _escs = <String, VoidCallback>{};

  PageRun? _run;
  Future<PageRun?>? _starting;

  /// The pages the running program has open.
  final _opened = <String>{};

  /// Whether the running program has shown a page yet.
  var _shownInRun = false;

  /// The keys [keep] named last, and how many times it was told.
  Set<String> _kept = const {};
  var _keeps = 0;

  /// Whether the program went unasked after it showed a page, not let go
  /// by [quit]: a view then starts it again ([LinuxPageView]).
  bool get fell => _fell;
  var _fell = false;

  /// The shows waiting for the program's `shown`, by key.
  final _waiting = <String, Completer<bool>>{};

  /// How many shows watch the presented frames.
  var _watchers = 0;

  /// Asks the program whether it can start, once: `--check` exits 0 where
  /// the system's Qt WebEngine lets it load.
  Future<void> check() => _checked ??= () async {
    bool can;
    try {
      can = await _check(program);
    } on Object {
      can = false;
    }
    if (_engine.value == null) _engine.value = can;
  }();

  Future<void>? _checked;

  static Future<bool> _checkProgram(String program) async {
    if (!File(program).existsSync()) return false;
    final result = await Process.run(program, const ['--check']);
    return result.exitCode == 0;
  }

  @override
  void listen(PageHostEvents events) => _events = events;

  @override
  void stop() => _events = null;

  @override
  void keep(List<String> keys) {
    final kept = keys.toSet();
    _kept = kept;
    _keeps++;
    for (final key in [..._pages.keys]) {
      if (kept.contains(key)) continue;
      _pages.remove(key);
      _escs.remove(key);
      if (_opened.remove(key)) _run?.send({'close': key});
    }
    if (kept.isEmpty) unawaited(quit());
  }

  @override
  void reload(List<String> keys) {
    final open = [
      for (final key in keys)
        if (_opened.contains(key)) key,
    ];
    if (open.isNotEmpty) _run?.send({'reload': open});
  }

  /// Shows the page of [key], opening it with [arguments] (`HtmlPageView
  /// .arguments`) unless the program has it: true once it is drawn in the
  /// texture, false when it cannot be — no engine, the program gone.
  /// [onEsc] is what Esc the page did not take does while it is shown.
  Future<bool> show(
    String key,
    Map<String, Object?> arguments, {
    VoidCallback? onEsc,
  }) async {
    // A tab restored at start asks before the program answered --check;
    // let go meanwhile, its page is not opened.
    if (_engine.value == null) {
      final keeps = _keeps;
      await check();
      if (_keeps != keeps && !_kept.contains(key)) return false;
    }
    if (_engine.value != true) return false;
    _pages.putIfAbsent(key, () => {...arguments});
    if (onEsc != null) {
      _escs[key] = onEsc;
    } else {
      _escs.remove(key);
    }
    final run = await _running();
    if (run == null || !_pages.containsKey(key)) return false;
    if (_opened.add(key)) run.send({'open': key, ..._pages[key]!});
    _watchers++;
    if (_watchers == 1) unawaited(run.watchPresented(true));
    try {
      final shown = Completer<bool>();
      _waiting.remove(key)?.complete(false);
      _waiting[key] = shown;
      _asked = key;
      run.send({'show': key});
      if (!await shown.future) return false;
      // The word came by the pipe, the frame comes by Wayland: the texture
      // opens on a frame after the word, or a moment after it if the page,
      // drawn already, presents none.
      await run.presented.first
          .timeout(presentWait, onTimeout: () => 0)
          .catchError((Object _) => 0);
      return identical(run, _run);
    } finally {
      _watchers--;
      if (_watchers == 0 && identical(run, _run)) {
        unawaited(run.watchPresented(false));
      }
    }
  }

  /// The page of [key] goes to [at] (`PageHost.go`): the program's page,
  /// when it has it, by a script; a page it has not opened yet opens there,
  /// at its top.
  @override
  void go(String key, String at) {
    if (!isPagePlace(at)) return;
    if (_pages[key] case final page?) {
      page['anchor'] = at;
      page.remove('place');
    }
    if (_opened.contains(key)) _run?.send({'go': key, 'at': at});
  }

  /// Plasma switched its layout or changed the list (the host's
  /// `keyboardLayouts`): the page types in it from the next key on.
  void keyboardChanged(Object? said) {
    final keyboard = pageKeyboardFrom(said);
    if (keyboard == null) return;
    final was = _keyboard;
    _keyboard = keyboard;
    final names =
        was == null ||
        was.layout != keyboard.layout ||
        was.variant != keyboard.variant ||
        was.options != keyboard.options ||
        was.model != keyboard.model;
    unawaited(
      _run?.setKeyboard(keyboard, names: names).catchError((Object _) {}),
    );
  }

  /// The view of [key] went: its Esc goes with it.
  void hide(String key) => _escs.remove(key);

  @override
  void run(String key, String script) {
    if (_opened.contains(key)) _run?.send({'script': key, 'text': script});
  }

  /// The page last asked to show: the texture shows one at a time.
  String? _asked;

  /// The frame of the compositor, which the program has to itself: a page
  /// draws the whole of it. Another page asked for meanwhile may be the one
  /// on the picture.
  @override
  Future<ui.Image?> shoot(String key) async {
    final run = _run;
    if (run == null || _asked != key) return null;
    Directory? folder;
    try {
      folder = await Directory.systemTemp.createTemp('saqlume-page-shot');
      final file = File('${folder.path}/shot.png');
      if (!await run.capture(file.path)) return null;
      final codec = await ui.instantiateImageCodec(await file.readAsBytes());
      final image = (await codec.getNextFrame()).image;
      codec.dispose();
      if (identical(run, _run) && _asked == key) return image;
      image.dispose();
      return null;
    } on Exception {
      return null;
    } finally {
      unawaited(
        folder?.delete(recursive: true).then((_) {}, onError: (Object _) {}),
      );
    }
  }

  /// Flutter has the keys here, and the view's focus gives them to the page.
  @override
  void takeKeys(String key) {}

  /// A command of the window's «Edit» menu for the page shown: `copy`,
  /// `cut`, `paste`, `selectAll`, `undo`, `redo`.
  void edit(String action) => _run?.send({'edit': action});

  /// The program closes its pages and its profile, and goes with its
  /// compositor: when no html tab is left, and when the window quits.
  Future<void> quit() async {
    final run = _run ?? await _starting;
    if (run == null) return;
    _fell = false;
    _ended(run);
    run.send({'quit': true});
    await run.exitCode
        .timeout(
          quitWait,
          onTimeout: () {
            _notes.add('did not quit in time');
            return -1;
          },
        )
        .catchError((Object _) => -1);
    await run.dispose().catchError((Object _) {});
  }

  Future<PageRun?> _running() {
    if (_run case final run?) return Future.value(run);
    return _starting ??= _begin().whenComplete(() => _starting = null);
  }

  Future<PageRun?> _begin() async {
    final PageRun run;
    try {
      _keyboard ??= await _askKeyboard().catchError((Object _) => null);
      run = await (_startOverride ?? _startInCompositor)(program, _keyboard);
    } on Object catch (error) {
      _broke(error is PlatformException ? error.code : 'could not start');
      return null;
    }
    if (_engine.value != true) {
      unawaited(run.dispose().catchError((Object _) {}));
      return null;
    }
    _run = run;
    _shownInRun = false;
    _fell = false;
    _opened.clear();
    _controller.value = run.controller;
    run.lines.listen(_heard, onError: (Object _) {});
    unawaited(
      run.exitCode.then((_) => _gone(run), onError: (Object _) => _gone(run)),
    );
    return run;
  }

  /// [run] no longer stands for the window's pages.
  void _ended(PageRun run) {
    if (!identical(_run, run)) return;
    _run = null;
    _opened.clear();
    _controller.value = null;
    for (final waiting in _waiting.values) {
      waiting.complete(false);
    }
    _waiting.clear();
  }

  /// The program went unasked. Before it showed a page the engine does not
  /// work here; after, the next page shown starts it again, its pages where
  /// they were read.
  void _gone(PageRun run) {
    if (!identical(_run, run)) return;
    // Before the views hear of it: a view shows its page again only after
    // a fall, not after the last tab let it go.
    _fell = _shownInRun;
    _ended(run);
    unawaited(run.dispose().catchError((Object _) {}));
    if (_shownInRun) {
      _notes.add('ended');
    } else {
      _broke('ended before a page');
    }
  }

  void _broke(String why) {
    _notes.add('engine failed: $why');
    _engine.value = false;
  }

  void _heard(String line) {
    final Object? said;
    try {
      said = jsonDecode(line);
    } on FormatException {
      return;
    }
    switch (said) {
      case {'shown': final String key}:
        _shownInRun = true;
        _waiting.remove(key)?.complete(true);
      case {'place': final String key, 'at': final int at}:
        final anchor = switch (said['anchor']) {
          final String anchor when isPagePlace(anchor) => anchor,
          _ => null,
        };
        if (_pages[key] case final page?) {
          page['place'] = at;
          if (anchor == null) {
            page.remove('anchor');
          } else {
            page['anchor'] = anchor;
          }
        }
        _events?.place(key, at, anchor);
      case {'go': final String address}:
        _events?.open(address);
      case {'marks': final String key, 'said': final String line}:
        _events?.marks(key, line);
      case {'esc': final String key}:
        _escs[key]?.call();
    }
  }

  Future<PageRun> _startInCompositor(
    String program,
    PageKeyboard? keyboard,
  ) async {
    final controller = await WaylandNativeViewController.create(
      background: const Color(0x00000000),
      keyboard: keyboard == null
          ? const WaylandKeyboardConfig()
          : _xkb(keyboard),
    );
    try {
      if (keyboard != null && keyboard.group > 0) {
        await controller.setLayoutGroup(keyboard.group);
      }
      final process = await controller.launch(
        program,
        const [],
        mode: ProcessStartMode.normal,
      );
      return _CompositorRun(controller, process, note: _notes.add);
    } on Object {
      await controller.dispose();
      rethrow;
    }
  }
}

class _CompositorRun implements PageRun {
  _CompositorRun(
    this.controller,
    this._process, {
    required void Function(String note) note,
  }) : lines = _process.stdout
           .transform(utf8.decoder)
           .transform(const LineSplitter())
           .asBroadcastStream() {
    // The program's own lines, kinds of events, go to the journal; Qt's
    // words are read, so that the pipe never fills, and dropped.
    _process.stderr
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((line) {
          if (line.startsWith(_mark)) note(line.substring(_mark.length));
        }, onError: (Object _) {});
    _process.stdin.done.catchError((Object _) {});
  }

  static const _mark = 'saqlume-page: ';

  @override
  final WaylandNativeViewController controller;
  final Process _process;

  @override
  final Stream<String> lines;

  @override
  void send(Map<String, Object?> line) {
    try {
      _process.stdin.writeln(jsonEncode(line));
    } on Object {
      // The program is gone; its exit says so.
    }
  }

  @override
  Future<int> get exitCode => _process.exitCode;

  @override
  Stream<int> get presented => controller.events
      .where((event) => event is WaylandFramePresented)
      .map((event) => (event as WaylandFramePresented).seq);

  @override
  Future<void> watchPresented(bool on) => controller.watchPresented(on);

  @override
  Future<void> setKeyboard(PageKeyboard keyboard, {required bool names}) async {
    if (names) {
      await controller.setKeymap(_xkb(keyboard));
    }
    if (keyboard.group >= 0) await controller.setLayoutGroup(keyboard.group);
  }

  @override
  Future<bool> capture(String path) => controller.captureFrame(path);

  @override
  Future<void> dispose() => controller.dispose();
}
