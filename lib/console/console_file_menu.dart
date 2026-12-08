import 'dart:async';

import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/app_localizations.dart';
import '../panel/block_menu.dart';
import 'console_link.dart';

/// The menu of the right button on a link to a file or folder, in a
/// console: the owner on 2026-11-11, «можем сделать правой кнопкой на
/// файлах открывать меню: открыть во вкладке, открыть в редакторе, показать
/// в Finder? и в консоли, и в файлах?». [controller] offers it the text the
/// pointer is on; an address or a path that is not there opens nothing.
///
/// A file's name written without its folders, which names nothing where it
/// is read from, is looked for in its project when it is pressed
/// ([ConsoleLinks.search]): the owner on 2026-11-11, «в файлах документации
/// файлы часто записаны без пути. мы может искать такие файлы в проекте и
/// предлагать открыть их?», then «искать только при нажатии.
/// соответственно, нужен какой-то индикатор на время поиска». A search
/// longer than [consoleSearchShownAfter] shows its name by the pointer.
/// One file found is the one a Command-click opens and the menu offers;
/// several are offered by their paths from the project's folder. What is
/// found is opened as the project's own, which the code editor takes
/// without asking: the owner on 2026-11-11, «на md_view.dart написал, что
/// файл вне папки сессии».
class ConsoleFileMenu extends StatefulWidget {
  const ConsoleFileMenu({
    super.key,
    required this.links,
    required this.controller,
    this.more,
    required this.child,
  });

  final ConsoleLinks links;
  final ConsoleFileMenuController controller;

  /// Items of its own after the file's, under a divider, by whoever offers
  /// the menu: the Explorer's tree puts its operations there.
  final List<Widget> Function(BuildContext context, ConsoleFile file)? more;

  final Widget child;

  @override
  State<ConsoleFileMenu> createState() => _ConsoleFileMenuState();
}

/// An item of the menu [ConsoleFileMenuController.choose] offers: its
/// words, and what choosing it does.
typedef ConsoleMenuChoice = ({String label, void Function() open});

/// How long a search goes before it is shown: a quick one does not blink.
const consoleSearchShownAfter = Duration(milliseconds: 150);

/// Opens a [ConsoleFileMenu] where the right button went down, and opens
/// what a Command-click names, looking for it in its project.
class ConsoleFileMenuController {
  _ConsoleFileMenuState? _menu;

  /// Opens the menu at the global [position] for the file or folder [text]
  /// names, read from [folder] when it is a relative path, or for what a
  /// search of the project finds for it; false, and no menu, when it is
  /// neither. [above], the text before [text], puts first the files found
  /// in a folder it names ([consoleFilesNamedAbove]).
  bool offer(
    String? text,
    Offset position, {
    String? folder,
    String above = '',
  }) => _menu?._offer(text, position, folder: folder, above: above) ?? false;

  /// Opens [text] as a Command-click does, read from [folder]; a name
  /// without its folders is looked for in its project first, and several
  /// found are offered at the global [position], those in a folder [above]
  /// names first. False when no menu is there to do it, which the caller
  /// writes in the journal: the press did nothing.
  bool follow(
    String text,
    Offset position, {
    String? folder,
    String above = '',
  }) {
    final menu = _menu;
    if (menu == null) return false;
    menu._follow(text, position, folder: folder, above: above);
    return true;
  }

  /// Offers at the global [position] the [choices], an item each by its
  /// label, in their order; the one chosen does its `open`, which is to
  /// look again whether what it opens is still there: the menu stays open
  /// while the world changes. Escape, a press elsewhere or [scrolled]
  /// opens none. False when no menu is there to do it. Where a session
  /// names a file several of the tasks it holds have: the owner,
  /// 2026-12-08, «#86 при нескольких задачах показывай меню выбора».
  bool choose(List<ConsoleMenuChoice> choices, Offset position) {
    final menu = _menu;
    if (menu == null) return false;
    menu._offerChoices(choices, position);
    return true;
  }

  /// The page under the menu scrolled: closes the menu open, choosing
  /// none, and a search under way offers no menu when it ends; a
  /// Command-click's one file found still opens. The menu would stand over
  /// other words than those pressed (codex's review of task 86's menu,
  /// finding 3, and of the menu choosing a task, proposal 86/5).
  void scrolled() => _menu?._scrolledAway();

  /// Closes the menu open, choosing none: Escape over a view whose keys
  /// take it before the menu, the focus staying in the view (proposal
  /// 86/4 of task 86's review). False when no menu was open.
  bool dismiss() => _menu?._dismiss() ?? false;
}

class _ConsoleFileMenuState extends State<ConsoleFileMenu> {
  final _menu = MenuController();
  final _looking = OverlayPortalController();

  /// The files the menu offers, and what found them when a search did.
  List<ConsoleFile> _files = const [];
  ConsoleFound? _found;

  /// Whether the menu offers the files found for a Command-click to open.
  var _choose = false;

  /// The items [ConsoleFileMenuController.choose] gave the menu; none when
  /// it offers files.
  List<ConsoleMenuChoice>? _choices;

  /// Set by the press that opened the menu, which reaches the terminal
  /// before the listener around it that closes the menu at every press.
  var _opening = false;

  /// The search under way, by its number: a press drops it.
  var _search = 0;

  /// The number of the search the page last scrolled under: its menu
  /// would stand over other words ([ConsoleFileMenuController.scrolled]).
  int? _movedUnder;
  ({String name, Offset at})? _lookingFor;
  Timer? _lookingShown;

  /// Closes the menu when the window goes to the back.
  late final AppLifecycleListener _away;

  @override
  void initState() {
    super.initState();
    widget.controller._menu = this;
    _away = AppLifecycleListener(onInactive: _drop);
  }

  @override
  void didUpdateWidget(ConsoleFileMenu old) {
    super.didUpdateWidget(old);
    if (old.controller == widget.controller) return;
    if (old.controller._menu == this) old.controller._menu = null;
    widget.controller._menu = this;
  }

  @override
  void dispose() {
    _away.dispose();
    _lookingShown?.cancel();
    if (widget.controller._menu == this) widget.controller._menu = null;
    super.dispose();
  }

  bool _offer(
    String? text,
    Offset position, {
    String? folder,
    String above = '',
  }) {
    if (text == null) return false;
    final links = widget.links;
    final file = links.fileAt(text, folder: folder);
    if (file != null) {
      _opening = true;
      _show([file], at: position);
      return true;
    }
    if (!links.searchable(text, folder: folder)) return false;
    _opening = true;
    unawaited(_seek(text, position, folder: folder, above: above, open: false));
    return true;
  }

  void _follow(
    String text,
    Offset position, {
    String? folder,
    String above = '',
  }) {
    final links = widget.links;
    if (links.searchable(text, folder: folder)) {
      unawaited(
        _seek(text, position, folder: folder, above: above, open: true),
      );
    } else {
      links.journal('cmd-click: a path');
      unawaited(links.open(text, folder: folder));
    }
  }

  /// Looks for [text] in its project, its name by the pointer while it
  /// takes: [open] for a Command-click, which opens one file found, else
  /// for the menu, which offers it, those in a folder [above] names first.
  ///
  /// Each search ends in a line of the journal, its kinds and counts: the
  /// owner on 2026-11-30, after a Command-click on `linkedin.txt` that
  /// showed neither the menu nor the beep, «добавь запись cmd-клика
  /// в журнал окна».
  Future<void> _seek(
    String text,
    Offset position, {
    required String? folder,
    required String above,
    required bool open,
  }) async {
    final links = widget.links;
    final press = open ? 'cmd-click' : 'right click';
    final took = Stopwatch()..start();
    final mine = ++_search;
    _lookingShown?.cancel();
    _lookingFor = (
      name: links.searchedName(text, folder: folder) ?? text,
      at: position,
    );
    _lookingShown = Timer(consoleSearchShownAfter, () {
      if (mounted && mine == _search) _looking.show();
    });
    final found = await links.search(text, folder: folder);
    final ms = took.elapsedMilliseconds;
    if (!mounted || mine != _search) {
      links.journal(
        '$press: a name, its search let go after $ms ms, '
        '${mounted ? 'another press came' : 'the view went'}',
      );
      return;
    }
    _stopLooking();
    if (found == null || found.files.isEmpty) {
      links.journal('$press: a name, none found in $ms ms');
      // The no a path that names nothing gives.
      if (open) unawaited(links.open(text, folder: folder));
      return;
    }
    if (open && found.files.length == 1) {
      links.journal('$press: a name, one found in $ms ms');
      unawaited(
        links.open(found.opens(found.files.single), folder: found.root),
      );
      return;
    }
    if (_movedUnder == mine) {
      links.journal(
        '$press: a name, ${found.files.length} found in $ms ms, '
        'no menu: the page scrolled',
      );
      return;
    }
    final files = consoleFilesNamedAbove(found.files, above, home: links.home);
    final first = identical(files, found.files)
        ? ''
        : ', the first by a folder above';
    links.journal(
      '$press: a name, ${found.files.length} found in $ms ms, a menu$first',
    );
    _show(files, at: position, found: found, choose: open);
  }

  void _offerChoices(List<ConsoleMenuChoice> choices, Offset at) {
    widget.links.journal(
      'cmd-click: a name in ${choices.length} folders, a menu',
    );
    _show(const [], at: at, choices: choices);
  }

  void _scrolledAway() {
    _movedUnder = _search;
    if (!_menu.isOpen && _lookingFor == null) return;
    if (_menu.isOpen) widget.links.journal('file menu: let go, a scroll');
    // A scroll told in the middle of a frame's build or layout: the menu's
    // overlay and the search's name by the pointer are rebuilt after it.
    afterLayout(() {
      if (!mounted) return;
      // The name stood by the words pressed; the search goes on.
      _stopLooking();
      if (_menu.isOpen) _menu.close();
    });
  }

  bool _dismiss() {
    if (!_menu.isOpen) return false;
    widget.links.journal('file menu: let go, Escape');
    _menu.close();
    return true;
  }

  void _show(
    List<ConsoleFile> files, {
    required Offset at,
    ConsoleFound? found,
    bool choose = false,
    List<ConsoleMenuChoice>? choices,
  }) {
    final box = context.findRenderObject();
    if (box is! RenderBox) {
      widget.links.journal('file menu: no box to open in');
      return;
    }
    setState(() {
      _files = files;
      _found = found;
      _choose = choose;
      _choices = choices;
    });
    _menu.open(position: box.globalToLocal(at));
  }

  void _stopLooking() {
    _lookingShown?.cancel();
    _lookingShown = null;
    _lookingFor = null;
    if (_looking.isShowing) _looking.hide();
  }

  /// The search and the menu let go.
  void _drop() {
    _search++;
    _stopLooking();
    if (_menu.isOpen) _menu.close();
  }

  /// A press anywhere else closes the menu, the owner's word of 2026-11-11,
  /// «при нажатии в любом другом месте закрывай меню»: the terminal is the
  /// menu's anchor, whose presses it counts as its own. It drops a search
  /// under way too.
  void _pressed(PointerDownEvent event) {
    if (_opening) {
      _opening = false;
    } else {
      _drop();
    }
  }

  List<Widget> _items(BuildContext context) {
    final links = widget.links;
    if (_choices case final choices?) {
      final item = panelMenuItemStyle(Theme.of(context));
      return [
        for (final (index, (:label, :open)) in choices.indexed)
          MenuItemButton(
            style: item,
            // The menu takes the keys, as a menu does: Escape closes it,
            // which the view under it would take for its own, and the
            // arrows and Return choose.
            autofocus: index == 0,
            onPressed: open,
            child: Text(label),
          ),
      ];
    }
    final found = _found;
    if (found == null || _files.length == 1 && !_choose) {
      return [
        for (final file in _files.take(1)) ...[
          ...consoleFileMenuItems(context, links, file),
          if (widget.more?.call(context, file) case final more?
              when more.isNotEmpty) ...[
            panelMenuDivider(Theme.of(context)),
            ...more,
          ],
        ],
      ];
    }
    final theme = Theme.of(context);
    final item = panelMenuItemStyle(theme);
    return [
      for (final file in _files)
        if (_choose)
          MenuItemButton(
            style: item,
            onPressed: () =>
                unawaited(links.open(found.opens(file), folder: found.root)),
            child: Text(found.named(file)),
          )
        else
          SubmenuButton(
            style: item,
            menuStyle: panelMenuStyle(theme),
            menuChildren: consoleFileMenuItems(context, links, file),
            child: Text(found.named(file)),
          ),
    ];
  }

  Widget _lookingChip(BuildContext context) {
    final looking = _lookingFor;
    final overlay = Overlay.of(context).context.findRenderObject();
    if (looking == null || overlay is! RenderBox) return const SizedBox();
    final at = overlay.globalToLocal(looking.at);
    final theme = Theme.of(context);
    final words = AppLocalizations.of(context)!;
    return Positioned(
      left: at.dx + 12,
      top: at.dy + 12,
      child: IgnorePointer(
        child: Material(
          key: const Key('console-file-search'),
          color: theme.colorScheme.surfaceContainerHighest,
          elevation: 8,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox.square(
                  dimension: 10,
                  child: CircularProgressIndicator(strokeWidth: 1.5),
                ),
                const SizedBox(width: 6),
                Text(
                  words.fileSearchLooking(looking.name),
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return OverlayPortal(
      controller: _looking,
      overlayChildBuilder: _lookingChip,
      child: MenuAnchor(
        controller: _menu,
        style: panelMenuStyle(theme),
        menuChildren: _items(context),
        // The anchor's own keys send the arrows to the menu's items, open
        // or not, and so away from a field under it: the find bar over a
        // conversation, the tree's filter. A field takes them back here;
        // anything else lets them by. The owner on 2026-11-30: «в фильтре
        // не работают стрелки. также как и в поиске в беседе».
        child: Listener(
          onPointerDown: _pressed,
          child: DefaultTextEditingShortcuts(child: widget.child),
        ),
      ),
    );
  }
}

/// The items of the menu of [file]: «Open in Tab» for a markdown file or a
/// picture the window's tabs show, «Open in Code Editor» for a file, «Show
/// in Finder», and «Copy Path», the file's whole path: the owner on
/// 2026-11-22, «для файлов нужна возможность скопировать путь»; «Copy
/// Relative Path», its path from its git checkout's root, when it lies in
/// one.
///
/// [still], when given, is asked again by each item chosen, which does
/// nothing when it says no: the menu stays open while the world changes,
/// and a task's file is the task's while the session holds it (proposal
/// 86/3 of task 86's review).
List<Widget> consoleFileMenuItems(
  BuildContext context,
  ConsoleLinks links,
  ConsoleFile file, {
  bool Function()? still,
}) {
  final words = AppLocalizations.of(context)!;
  final item = panelMenuItemStyle(Theme.of(context));
  void Function() asked(void Function() act) => () {
    if (still?.call() ?? true) act();
  };
  return [
    if (file.tab && links.tab != null)
      MenuItemButton(
        style: item,
        onPressed: asked(
          () => links.openInTab(file.path, line: file.place?.line),
        ),
        child: Text(words.menuOpenInTab),
      ),
    if (!file.folder)
      MenuItemButton(
        style: item,
        onPressed: asked(
          () => unawaited(
            links.editFile(
              file.path,
              line: file.place?.line,
              column: file.place?.column,
            ),
          ),
        ),
        child: Text(words.menuOpenInEditor),
      ),
    MenuItemButton(
      style: item,
      onPressed: asked(() => unawaited(links.revealFile(file.path))),
      child: Text(words.menuRevealInFinder),
    ),
    MenuItemButton(
      style: item,
      onPressed: asked(
        () => unawaited(Clipboard.setData(ClipboardData(text: file.path))),
      ),
      child: Text(words.menuCopyPath),
    ),
    if (links.relativePath(file.path) case final relative?)
      MenuItemButton(
        style: item,
        onPressed: asked(
          () => unawaited(Clipboard.setData(ClipboardData(text: relative))),
        ),
        child: Text(words.menuCopyRelativePath),
      ),
  ];
}

/// Runs [act] now, or after this frame when it is told in the middle of
/// the frame's build or layout: a scroll told there, and a menu's overlay
/// is not rebuilt in the middle of a layout.
void afterLayout(void Function() act) {
  final scheduler = SchedulerBinding.instance;
  if (scheduler.schedulerPhase == SchedulerPhase.persistentCallbacks) {
    scheduler.addPostFrameCallback((_) => act());
  } else {
    act();
  }
}
