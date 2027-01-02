import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wayland_native_view/wayland_native_view.dart';

import '../console/console_link.dart' show consoleLinkIsTabPage, pathExists;
import '../console/project_files.dart' show checkoutOf;
import '../core/platform/platform_keys.dart';
import '../marks/mark_mode.dart';
import '../marks/mark_place.dart';
import '../project/folder_watcher.dart';
import 'file_tabs.dart' show FileTabs, isPagePlace;
import 'linux_pages.dart';
import 'page_host.dart';
import 'page_marks_layer.dart';
import 'page_marks_script.dart';
import 'page_pictures.dart';
import 'page_shot.dart';

/// An html file in a tab of the centre, as Safari shows it: the system's
/// `WKWebView`, made on the native side by `HtmlPageFactory`
/// (`macos/Runner/HtmlPage.swift`) and shown here as an [AppKitView]. The
/// owner's word of 2026-12-16, task 394: «можем мы сделать просмотр html
/// файлов внутри saqlume?», then «html во вкладке через WKWebView, сначала
/// проба».
///
/// Give it a key of its [path]: an [AppKitView] makes its native view again
/// only for another view type, not for other parameters, and without the key
/// the tab of B.html would go on showing A.html.
///
/// Where remarks have a place to go ([marks]), they are written on the
/// elements of the page ([PageMarksLayer], the owner's task 647): it is then
/// given its [tab], the window's [pages] and the tab's [mode] too. Escape
/// closes one thing at a time: the field, the mode, the tab.
class HtmlPageView extends StatefulWidget {
  const HtmlPageView({
    super.key,
    required this.path,
    this.tab,
    this.place,
    this.anchor,
    this.onDismiss,
    this.exists = pathExists,
    this.pages,
    this.mode,
    this.marks,
  }) : assert(
         marks == null || tab != null && pages != null && mode != null,
         'remarks need the page, its tab and their mode',
       );

  /// What the remarks reach the page by; their mode, and where they go.
  final HtmlPages? pages;
  final MarkMode? mode;
  final MarkPlace? marks;

  /// The view type the native side makes pages under.
  static const viewType = 'saqlume/html-page';

  /// The file's absolute path.
  final String path;

  /// The key of the page's tab ([htmlTabKey]): the page lives while its tab
  /// is open ([HtmlPages]). None, and it lives as this view.
  final String? tab;

  /// Where the page was read when the window last closed: its scroll in
  /// points and its anchor, `#…` ([FileTabs.places], [FileTabs.anchors]).
  /// A new page opens there; a page its tab kept stays where it is.
  final int? place;
  final String? anchor;

  /// Esc the page did not take: closes a fleeting tab, as a Markdown file's
  /// Esc does. None while the tab is not fleeting.
  final VoidCallback? onDismiss;

  /// Whether anything is at a path; the disk's unless a case gives its own.
  final bool Function(String path) exists;

  /// What the native side is given: the file, and the folder the page may
  /// read — the root of its git checkout, or its own folder outside one.
  /// A page in `deck/local/` reads `../assets/…`, not the whole disk. With
  /// them, the tab's key and where the page was read.
  static Map<String, Object> arguments(
    String path, {
    String? tab,
    int? place,
    String? anchor,
    bool Function(String path) exists = pathExists,
  }) {
    final cut = path.lastIndexOf('/');
    final folder = cut <= 0 ? '/' : path.substring(0, cut);
    return {
      'path': path,
      'root': checkoutOf(folder, exists: exists) ?? folder,
      'key': ?tab,
      'place': ?place,
      'anchor': ?anchor,
    };
  }

  @override
  State<HtmlPageView> createState() => _HtmlPageViewState();
}

class _HtmlPageViewState extends State<HtmlPageView> {
  /// Flutter's focus while the page is shown: on the page's node, not on the
  /// console under the tab. A press the page did not take comes up to it;
  /// it takes Esc alone.
  final _keys = FocusNode(debugLabel: 'html-page');

  @override
  void dispose() {
    _keys.dispose();
    super.dispose();
  }

  MarkMode? get _mode => widget.marks == null ? null : widget.mode;

  /// The press of Escape that turned the remarks off, held on, closes no
  /// tab.
  KeyEventResult _marksKey(FocusNode node, KeyEvent event) =>
      pageMarksKey(event, _mode, widget.path) ?? KeyEventResult.ignored;

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (_marksKey(node, event) == KeyEventResult.handled) {
      return KeyEventResult.handled;
    }
    final dismiss = widget.onDismiss;
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.escape ||
        dismiss == null ||
        HardwareKeyboard.instance.isMetaPressed ||
        HardwareKeyboard.instance.isControlPressed ||
        HardwareKeyboard.instance.isAltPressed ||
        HardwareKeyboard.instance.isShiftPressed) {
      return KeyEventResult.ignored;
    }
    dismiss();
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final linux = defaultTargetPlatform == TargetPlatform.linux;
    final page = linux ? _linuxPage() : _macPage();
    final marks = widget.marks;
    final shown = marks == null
        ? page
        : PageMarksLayer(
            path: widget.path,
            tab: widget.tab!,
            pages: widget.pages!,
            mode: widget.mode!,
            marks: marks,
            keys: _keys,
            child: page,
          );
    // Over the page and the field of a remark both: its keys come up here.
    return linux
        ? Focus(
            canRequestFocus: false,
            skipTraversal: true,
            onKeyEvent: _marksKey,
            child: shown,
          )
        : Focus(
            focusNode: _keys,
            autofocus: true,
            onKeyEvent: _key,
            child: shown,
          );
  }

  Widget _linuxPage() {
    return LinuxPageView(
      pageKey: widget.tab ?? htmlTabKey('', widget.path),
      arguments: HtmlPageView.arguments(
        widget.path,
        place: widget.place,
        anchor: widget.anchor,
        exists: widget.exists,
      ),
      keys: _keys,
      marked: widget.marks != null,
      onDismiss: switch (_mode) {
        null => widget.onDismiss,
        final mode =>
          () => mode.on ? pageMarksEsc(mode) : widget.onDismiss?.call(),
      },
    );
  }

  Widget _macPage() => AppKitView(
    viewType: HtmlPageView.viewType,
    creationParams: HtmlPageView.arguments(
      widget.path,
      tab: widget.tab,
      place: widget.place,
      anchor: widget.anchor,
      exists: widget.exists,
    ),
    creationParamsCodec: const StandardMessageCodec(),
  );
}

/// The page of an html tab on Linux (task 410): the texture of saqlume-page's
/// window in its nested compositor ([LinuxPages]), shown once the program
/// said it drew this page and a frame of it came, so that switching tabs
/// shows no glimpse of the page before, nor a white canvas on the dark theme.
///
/// The keys go to the page, Esc too: the program gives back one the page did
/// not take, and it closes a fleeting tab ([onDismiss]). The window's own
/// stay in Flutter: its menu's keys, which the window takes before whoever
/// holds the keys, and Control-Tab, which turns the centre. «Edit» in the menu
/// bar goes to the page as the program's own command.
class LinuxPageView extends StatefulWidget {
  const LinuxPageView({
    super.key,
    required this.pageKey,
    required this.arguments,
    this.onDismiss,
    this.pages,
    this.keys,
    this.marked = false,
  });

  /// The page's focus; its own where none is given.
  final FocusNode? keys;

  /// Whether the page takes remarks (task 647): the key that turns them on
  /// stays in Flutter.
  final bool marked;

  /// The page's key ([htmlTabKey]).
  final String pageKey;

  /// What the program opens it with ([HtmlPageView.arguments]).
  final Map<String, Object> arguments;

  final VoidCallback? onDismiss;

  /// The window's pages unless a case gives its own.
  final LinuxPages? pages;

  /// Whether [event] stays in Flutter rather than go to the page:
  /// Control-Tab and Control-Shift-Tab, as on the Mac (`HtmlPage
  /// .isWindowKey`).
  static bool isWindowKey(KeyEvent event, HardwareKeyboard keys) =>
      event.logicalKey == LogicalKeyboardKey.tab &&
      keys.isControlPressed &&
      !keys.isAltPressed &&
      !keys.isMetaPressed;

  @override
  State<LinuxPageView> createState() => _LinuxPageViewState();
}

class _LinuxPageViewState extends State<LinuxPageView> {
  LinuxPages get _pages => widget.pages ?? LinuxPages.shared;

  FocusNode? _own;
  FocusNode get _keys =>
      widget.keys ?? (_own ??= FocusNode(debugLabel: 'html-page'));

  /// The compositor the page was shown on; the texture shows while it is
  /// the one running.
  WaylandNativeViewController? _drawn;
  var _shown = false;

  /// The show asked last: an older answer changes nothing.
  var _asked = 0;

  /// Whether the view started the program again after it went unasked:
  /// once, not round and round for a program that keeps falling.
  var _again = false;

  @override
  void initState() {
    super.initState();
    _pages.controller.addListener(_runChanged);
    _show();
  }

  @override
  void dispose() {
    _pages.controller.removeListener(_runChanged);
    _pages.hide(widget.pageKey);
    _own?.dispose();
    super.dispose();
  }

  void _show() {
    final asked = ++_asked;
    unawaited(
      _pages
          .show(
            widget.pageKey,
            widget.arguments,
            onEsc: () => widget.onDismiss?.call(),
          )
          .then((shown) {
            if (!mounted || asked != _asked) return;
            setState(() {
              _shown = shown;
              _drawn = shown ? _pages.controller.value : null;
            });
          }),
    );
  }

  void _runChanged() {
    if (!mounted) return;
    final now = _pages.controller.value;
    if (now == _drawn) return;
    setState(() => _shown = false);
    if (now == null && _drawn != null && !_again && _pages.fell) {
      _again = true;
      _show();
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = _pages.controller.value;
    if (controller == null) {
      return Focus(
        focusNode: _keys,
        autofocus: true,
        child: const SizedBox.expand(),
      );
    }
    void edit(String action) => _pages.edit(action);
    return Actions(
      actions: {
        UndoTextIntent: CallbackAction<UndoTextIntent>(
          onInvoke: (_) => edit('undo'),
        ),
        RedoTextIntent: CallbackAction<RedoTextIntent>(
          onInvoke: (_) => edit('redo'),
        ),
        CopySelectionTextIntent: CallbackAction<CopySelectionTextIntent>(
          onInvoke: (intent) => edit(intent.collapseSelection ? 'cut' : 'copy'),
        ),
        PasteTextIntent: CallbackAction<PasteTextIntent>(
          onInvoke: (_) => edit('paste'),
        ),
        SelectAllTextIntent: CallbackAction<SelectAllTextIntent>(
          onInvoke: (_) => edit('selectAll'),
        ),
      },
      child: Stack(
        fit: StackFit.expand,
        children: [
          WaylandNativeView(
            controller: controller,
            focusNode: _keys,
            autofocus: true,
            keyFilter: (event) =>
                !LinuxPageView.isWindowKey(event, HardwareKeyboard.instance) &&
                !(widget.marked && isQuoteKey(event)),
          ),
          // Covered rather than see-through: a texture not painted gets no
          // frame, and the frame is what the page waits for to show.
          if (!_shown || !identical(controller, _drawn))
            ColoredBox(color: Theme.of(context).scaffoldBackgroundColor),
        ],
      ),
    );
  }
}

/// The key of the html tab of [path] in the tabs of [row]: its page lives
/// while a tab of this key is open.
String htmlTabKey(String row, String path) => '$row\n$path';

/// The pages of the window's open html tabs, which the native side keeps
/// alive: the owner's answer of 2026-12-17 to «Как html-вкладке хранить своё
/// состояние, когда уходишь с неё на другую вкладку?», «А: страница живёт,
/// пока вкладка открыта». A tab shown again gets its page back as it was;
/// the window names the tabs open after each change of them, and the pages
/// of the others go.
///
/// A page loads anew when its file, or a file of its resources beside it,
/// is written: the owner's answer of 2026-12-16 to «Что само обновляет
/// открытую html-вкладку?», «Б: html и ресурсы в его папке» — styles,
/// scripts, pictures, fonts, svg and json in the page's own folder; logs,
/// other pages and `../assets` do not count. The pages of tabs not shown
/// load anew too: they live while their tabs are open.
class HtmlPages {
  HtmlPages({
    MethodChannel channel = const MethodChannel(channelName),
    PageHost? host,
    this._watcher,
    this._exists = pathExists,
    this.settle = const Duration(milliseconds: 200),
    this.rewatch = const Duration(seconds: 1),
    this._dispatch,
    this.stamps = pictureStamps,
  }) : _host =
           host ??
           (defaultTargetPlatform == TargetPlatform.linux
               ? LinuxPages.shared
               : ChannelPageHost(channel));

  static const channelName = ChannelPageHost.channelName;

  /// The extensions of the files of a page's resources: a write into one
  /// beside the page loads it anew.
  static const resources = {
    'css', 'js', 'mjs', 'json', 'svg', //
    'png', 'jpg', 'jpeg', 'gif', 'webp', 'avif', 'ico', 'bmp',
    'woff', 'woff2', 'ttf', 'otf',
  };

  /// The side that holds the pages: the Mac's behind the channel, Linux's
  /// program of pages (task 410).
  final PageHost _host;

  /// Linux: whether saqlume-page can show the pages (task 410), null until
  /// it answered; none on the Mac, whose `WKWebView` always can.
  ValueListenable<bool?>? get engine => switch (_host) {
    final LinuxPages pages => pages.engine,
    _ => null,
  };

  /// The window's watcher of folders, [FolderWatcher.shared] unless a case
  /// gives its own.
  final FolderWatcher? _watcher;
  final bool Function(String path) _exists;

  /// Where a press in a page goes: Flutter's pointer events unless a case
  /// gives its own.
  final void Function(PointerEvent event)? _dispatch;

  /// The pointer of the next press in a page, apart from the platform's.
  var _pointer = 1 << 30;

  /// How long the files are quiet before the pages load anew: an editor's
  /// save, and a build writing several files, load a page once.
  final Duration settle;

  /// How soon a folder that went is looked for again.
  final Duration rewatch;

  Set<String>? _told;

  /// The watches of the folders of the open pages, by folder.
  final _watches = <String, StreamSubscription<FolderEvent>>{};

  /// The next look for each folder of the open pages that is gone.
  final _gone = <String, Timer>{};

  /// What waits in each folder for the files to be quiet: the pages written,
  /// by path, and whether a resource was.
  final _due = <String, ({Timer timer, Set<String> pages, bool resource})>{};

  /// The keys of the html tabs open in [tabs], the file tabs of each row.
  static Set<String> open(Map<String, FileTabs> tabs) => {
    for (final MapEntry(key: row, value: files) in tabs.entries)
      for (final path in files.files)
        if (consoleLinkIsTabPage(path)) htmlTabKey(row, path),
  };

  /// Hears the native side: [open] gets each address a page went to away
  /// from itself, by a link, a form or a script, for the window to open as a
  /// Command-click would (`ConsoleLinks.openFromPage`); [place], where the
  /// page of [path] among the tabs of [row] is read, its scroll in points
  /// and its anchor, for the window's layout to keep through a restart.
  void listen({
    required void Function(Uri address) open,
    void Function(String row, String path, int place, String? anchor)? place,
  }) {
    _host.listen((
      open: (address) {
        if (Uri.tryParse(address) case final address?) open(address);
      },
      press: _pressed,
      place: (key, at, anchor) {
        final cut = key.indexOf('\n');
        if (cut <= 0 || at < 0) return;
        place?.call(
          key.substring(0, cut),
          key.substring(cut + 1),
          at,
          anchor != null && isPagePlace(anchor) ? anchor : null,
        );
      },
      marks: (key, line) {
        if (PageMarksSaid.of(line, _marksToken) case final said?) {
          _marks.add((key, said));
        }
      },
    ));
  }

  /// What the scripts of the remarks say, by the key of their page's tab
  /// (task 647).
  final _marks = StreamController<(String, PageMarksSaid)>.broadcast();

  /// The word the window's own script is known by among what a page says.
  late final _marksToken = [
    for (var i = 0; i < 4; i++)
      math.Random.secure().nextInt(1 << 32).toRadixString(16),
  ].join();

  /// What the script of the remarks says in the page of [key].
  Stream<PageMarksSaid> marksOf(String key) =>
      _marks.stream.where((heard) => heard.$1 == key).map((heard) => heard.$2);

  /// What the files of a page's pictures hold, by their paths.
  final Future<Map<String, String>> Function(List<String> paths) stamps;

  /// The pages that show remarks, or take them, by the keys of their tabs: a
  /// view of a page made anew knows from here that there are frames to take
  /// off.
  final marked = <String>{};

  /// The script that puts [marks] on a page.
  String marksScript(PageMarks marks) =>
      pageMarksScript(marks, token: _marksToken, colour: pageMarkColour);

  /// Runs [script] in the page of [key], when it lives.
  void run(String key, String script) => _host.run(key, script);

  /// The page of [key], shown, has the keys.
  void takeKeys(String key) => _host.takeKeys(key);

  /// A picture of the element chosen in the page of [key] ([shootPage]).
  Future<PageShot?> shootMarked(String key) => shootPage((
    run: (script) => _host.run(key, script),
    shoot: () => _host.shoot(key),
    said: marksOf(key),
  ));

  /// A press of a mouse button in a page at [position] in the window: Flutter
  /// hears it as a press there, which it never does from the page itself, and
  /// a menu or a field open over the window lets go as for a press anywhere
  /// outside it — the owner on 2026-12-17, «меню (правая кнопка мыши)
  /// не уходит при нажатии в поле страницы». The press is cancelled at once:
  /// nothing under the page counts it as a tap.
  void _pressed(Offset position) {
    final pointer = _pointer++;
    final dispatch = _dispatch ?? GestureBinding.instance.handlePointerEvent;
    dispatch(
      PointerDownEvent(
        pointer: pointer,
        kind: PointerDeviceKind.touch,
        device: _device,
        position: position,
      ),
    );
    dispatch(
      PointerCancelEvent(
        pointer: pointer,
        kind: PointerDeviceKind.touch,
        device: _device,
        position: position,
      ),
    );
  }

  /// The device of the presses in pages: a touch, which no mouse tracks
  /// hovering where it went.
  static const _device = 0x5A51;

  /// Stops hearing the native side and watching the folders.
  void dispose() {
    _host.stop();
    unawaited(_marks.close());
    for (final watch in _watches.values) {
      unawaited(watch.cancel());
    }
    _watches.clear();
    for (final look in _gone.values) {
      look.cancel();
    }
    _gone.clear();
    for (final due in _due.values) {
      due.timer.cancel();
    }
    _due.clear();
  }

  /// The page of the html tab [key] goes to [at], a place in its file
  /// (`PageHost.go`): a link elsewhere named it (task 406).
  void go(String key, String at) {
    if (isPagePlace(at)) _host.go(key, at);
  }

  /// Tells the native side the html tabs open in [tabs], when they changed
  /// since it was told last.
  void keep(Map<String, FileTabs> tabs) {
    final open = HtmlPages.open(tabs);
    final told = _told;
    if (told != null && told.length == open.length && told.containsAll(open)) {
      return;
    }
    _told = open;
    marked.retainAll(open);
    _host.keep(open.toList());
    _watch({for (final key in open) _folderOf(_pathOf(key))});
  }

  /// Watches [folders], and no others.
  void _watch(Set<String> folders) {
    for (final folder in [..._watches.keys]) {
      if (folders.contains(folder)) continue;
      unawaited(_watches.remove(folder)!.cancel());
      _due.remove(folder)?.timer.cancel();
    }
    for (final folder in [..._gone.keys]) {
      if (!folders.contains(folder)) _gone.remove(folder)!.cancel();
    }
    for (final folder in folders) {
      if (!_gone.containsKey(folder)) _follow(folder);
    }
  }

  FolderWatcher get _folders => _watcher ?? FolderWatcher.shared;

  /// Watches [folder], unless it is watched already. The watch ends once the
  /// folder is gone, as a build that clears it first has it.
  void _follow(String folder) {
    _watches[folder] ??= _folders
        .watch(folder)
        .listen(
          (event) => _heard(folder, event),
          onError: (Object _, StackTrace _) {},
          onDone: () {
            _watches.remove(folder);
            _lookLater(folder);
          },
        );
  }

  /// Looks for [folder], gone, again in [rewatch].
  void _lookLater(String folder) {
    _gone[folder]?.cancel();
    _gone[folder] = Timer(rewatch, () => unawaited(_lookAgain(folder)));
  }

  /// Watches [folder] again once it is back, and loads its pages anew: what
  /// was written meanwhile is not told.
  Future<void> _lookAgain(String folder) async {
    _gone.remove(folder);
    if (!_exists(folder)) return _lookLater(folder);
    _follow(folder);
    await _folders.ready(folder);
    if (_watches.containsKey(folder)) _wait(folder, resource: true);
  }

  /// A change in [folder]: a page of it, or a resource beside its pages.
  void _heard(String folder, FolderEvent event) {
    final open = _told ?? const <String>{};
    final pages = <String>{};
    var resource = false;
    for (final path in [event.path, ?event.destination]) {
      if (_folderOf(path) != folder) continue;
      if (open.any((key) => _pathOf(key) == path)) {
        pages.add(path);
      } else if (resources.contains(_extensionOf(path))) {
        resource = true;
      }
    }
    if (pages.isEmpty && !resource) return;
    _wait(folder, pages: pages, resource: resource);
  }

  /// Loads [pages] of [folder] anew, or all of its pages for a [resource],
  /// once its files are quiet for [settle].
  void _wait(
    String folder, {
    Set<String> pages = const {},
    bool resource = false,
  }) {
    final was = _due.remove(folder);
    was?.timer.cancel();
    _due[folder] = (
      timer: Timer(settle, () => _reload(folder)),
      pages: {...?was?.pages, ...pages},
      resource: resource || (was?.resource ?? false),
    );
  }

  /// Loads anew the open pages of [folder] the quiet files touch: those
  /// written, or all of them for a resource. A page whose file is gone
  /// shows what it read last, as a Markdown file's tab does.
  void _reload(String folder) {
    final due = _due.remove(folder);
    if (due == null) return;
    final keys = [
      for (final key in _told ?? const <String>{})
        if (_folderOf(_pathOf(key)) == folder &&
            (due.resource || due.pages.contains(_pathOf(key))) &&
            _exists(_pathOf(key)))
          key,
    ];
    if (keys.isEmpty) return;
    _host.reload(keys);
  }

  static String _pathOf(String key) => key.substring(key.indexOf('\n') + 1);

  static String _folderOf(String path) {
    final cut = path.lastIndexOf('/');
    return cut <= 0 ? '/' : path.substring(0, cut);
  }

  static String _extensionOf(String path) {
    final name = path.substring(path.lastIndexOf('/') + 1);
    final dot = name.lastIndexOf('.');
    return dot <= 0 ? '' : name.substring(dot + 1).toLowerCase();
  }
}
