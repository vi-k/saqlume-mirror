import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../console/console_link.dart' show consoleLinkIsTabPage, pathExists;
import '../console/project_files.dart' show checkoutOf;
import '../project/folder_watcher.dart';
import 'window_layout.dart' show FileTabs;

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
class HtmlPageView extends StatefulWidget {
  const HtmlPageView({
    super.key,
    required this.path,
    this.tab,
    this.place,
    this.anchor,
    this.onDismiss,
    this.exists = pathExists,
  });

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

  KeyEventResult _key(FocusNode node, KeyEvent event) {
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
  Widget build(BuildContext context) => Focus(
    focusNode: _keys,
    autofocus: true,
    onKeyEvent: _key,
    child: AppKitView(
      viewType: HtmlPageView.viewType,
      creationParams: HtmlPageView.arguments(
        widget.path,
        tab: widget.tab,
        place: widget.place,
        anchor: widget.anchor,
        exists: widget.exists,
      ),
      creationParamsCodec: const StandardMessageCodec(),
    ),
  );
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
    this._channel = const MethodChannel(channelName),
    this._watcher,
    this._exists = pathExists,
    this.settle = const Duration(milliseconds: 200),
    this.rewatch = const Duration(seconds: 1),
    this._dispatch,
  });

  static const channelName = 'saqlume/html-pages';

  /// The extensions of the files of a page's resources: a write into one
  /// beside the page loads it anew.
  static const resources = {
    'css', 'js', 'mjs', 'json', 'svg', //
    'png', 'jpg', 'jpeg', 'gif', 'webp', 'avif', 'ico', 'bmp',
    'woff', 'woff2', 'ttf', 'otf',
  };

  final MethodChannel _channel;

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
    _channel.setMethodCallHandler((call) async {
      switch (call) {
        case MethodCall(method: 'open', arguments: final String address):
          if (Uri.tryParse(address) case final address?) open(address);
        case MethodCall(
          method: 'press',
          arguments: {'x': final num x, 'y': final num y},
        ):
          _pressed(Offset(x.toDouble(), y.toDouble()));
        case MethodCall(
          method: 'place',
          arguments: {'key': final String key, 'place': final int at},
        ):
          final cut = key.indexOf('\n');
          if (cut <= 0 || at < 0) break;
          place?.call(
            key.substring(0, cut),
            key.substring(cut + 1),
            at,
            switch ((call.arguments as Map)['anchor']) {
              final String anchor when anchor.length > 1 => anchor,
              _ => null,
            },
          );
      }
      return null;
    });
  }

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
    _channel.setMethodCallHandler(null);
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

  /// Tells the native side the html tabs open in [tabs], when they changed
  /// since it was told last.
  void keep(Map<String, FileTabs> tabs) {
    final open = HtmlPages.open(tabs);
    final told = _told;
    if (told != null && told.length == open.length && told.containsAll(open)) {
      return;
    }
    _told = open;
    // Nothing to answer: a window without the native side (a case) has no
    // pages to let go.
    _channel.invokeMethod<void>('keep', open.toList()).ignore();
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
    _channel.invokeMethod<void>('reload', keys).ignore();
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
