import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app/action_log.dart';
import '../console/console_link.dart'
    show
        consoleLinkIsImage,
        consoleLinkIsPlain,
        consoleLinkIsTabPage,
        homeAsTilde;
import '../console/console_palette.dart';
import '../console/drawer_colour.dart'
    show DrawerKind, consolePaint, historyPaint;
import '../console/drawer_line.dart'
    show
        DrawerChoice,
        DrawerLine,
        DrawerLineColours,
        DrawerMenuArea,
        DrawerMenuBuilder,
        drawerLineColours;
import '../console/drawer_menu.dart' show drawerMenuOf, drawerPaint;
import '../core/platform/platform_keys.dart';
import '../highlight/code_tones.dart' show codeLanguageOfPath;
import '../highlight/tla_symbols.dart' show codeHasSymbols;
import '../l10n/app_localizations.dart';
import '../markdown/md_doc.dart';
import '../panel/block_menu.dart';
import '../panel/blocks/agent_marks.dart';
import '../panel/compact_block.dart';
import '../tracker/tracker_book.dart';
import '../tracker/tracker_item_block.dart';
import '../tracker/tracker_model.dart';
import '../tracker/tracker_task_view.dart';
import 'file_tabs.dart';
import 'tab_act.dart';
import 'tabs_fit.dart';

/// A tab of a page's own after its first ([FileTabsBar.pages]): [what] it is
/// for the journal of the owner's actions.
typedef FileTabsPage = ({
  Key key,
  String label,
  bool shown,
  Enum what,
  VoidCallback onShow,
});

/// The tabs over the centre: the console's first, or over a page the
/// page's ([page]), then, beside a session's console, its History's
/// ([conversation]), then the tracker's items open and each file by its
/// name, its whole path in the tooltip. The right button over a file's tab
/// offers it to the code editor or the Finder. See
/// `docs/records/2026-11-10-md-viewer-design.md`.
///
/// Task 238 (`docs/records/2026-12-09-tracker-tabs-redo-design.md`): each
/// task, epic and release open is a tab of its own, with a close, named by
/// its number alone — `#13`, `Epic #13`, `Release #13` — its title and
/// stage in its tooltip ([trackerTabShortLabel], [trackerTabTip]). The
/// epics the session holds or leads stand first, then the other items it
/// holds ([FileTabs.heldOpen]), then the other items open, then the files
/// ([orderOf]). No group of tasks stands anywhere: «Групп задач «Задачи N»
/// больше нет нигде... Задачи в группу не собираются никогда». Where they
/// do not fit, the files stand as one tab, «Файлы N», at the bar's right,
/// and the items' part between the Conversation's tab and the files
/// scrolls, whole, a fade at an edge past which more stand ([TabsFit]).
/// The tab shown is brought into sight. Task 74's «перемотка не нужна»
/// gave way to that.
///
/// Room ([apart]), and no line, parts the tabs pinned — the console's,
/// History's, a page's — from the items, the items from the files and the
/// files from the look's switch: «между прикрепленными табами и
/// закрываемыми сделай просто пространство» (the owner's task 115,
/// 2026-12-05). A line runs under the tabs in the colour of the tab shown
/// ([line]).
///
/// An item's tab, an item's page's first and the words on them wear the
/// colour of the panel's block the item stands in ([trackerItemPaint]),
/// grey with none chosen: «Цвет вкладки и её текста — цвет блока панели,
/// в котором стоит пункт» (task 238, requirement 12). The console's tab
/// wears indigo ([consolePaint]) and History's orange ([historyPaint]),
/// each a colour the owner may choose on its right button
/// ([DrawerKind.consoleTab], [DrawerKind.historyTab]): «по правой кнопке
/// на табе дай меню, где можно будет поменять цвет таба» (task 115).
class FileTabsBar extends StatelessWidget {
  const FileTabsBar({
    super.key,
    required this.tabs,
    this.page,
    this.pages = const [],
    this.pageAction,
    this.item,
    this.fleeting = const {},
    this.tracker,
    this.conversation = false,
    this.conversationShown = false,
    this.onConversation,
    this.conversationMenu,
    required this.onShow,
    required this.onMove,
    required this.onClose,
    this.onClosePage,
    required this.onEdit,
    required this.onReveal,
    this.onBrowse,
    this.relativeOf,
    this.home,
    required this.onLook,
    this.changes,
    this.reveals,
  });

  final FileTabs tabs;

  /// The name of the page the tabs stand over, which the first tab bears in
  /// the console's place; none beside a console. A page of the centre has
  /// tabs of its own: task 77, «делай просмотр файлов порядка работы во
  /// вкладке окна» (the owner, 2026-12-03).
  final String? page;

  /// The tabs of the page's own after its first, a project's (task 532):
  /// always there, with no close. The one shown gives way to a file shown
  /// over the page.
  final List<FileTabsPage> pages;

  /// What the tab of the page shown has at the bar's right, where a file's
  /// look stands: the button of the views of the tasks in progress (task
  /// 532). Not under a file.
  final Widget? pageAction;

  /// The tab's path of the tracker's item whose [page] it is (task 125):
  /// its first tab wears the item's block's colour, names it in its
  /// tooltip, task 238, requirement 6.
  final String? item;

  /// The tabs Esc closes, back to the tab they were opened from: their
  /// names slanted, as the owner asked on 2026-11-22, «можно на это время
  /// писать имя файла курсивом».
  final Set<String> fleeting;

  /// The window's task trackers, which name an item's tab, tell its kind,
  /// title, stage and block.
  final TrackerBook? tracker;

  /// Whether History's tab stands beside the console's: not where the
  /// centre has no session, and no History. Always there, with no close:
  /// «беседу сделать отдельной вкладкой наравне с Консолью. всегда есть,
  /// не закрывается» (the owner's task 74, 2026-12-03). It wears History's
  /// colours ([historyPaint]), solid shown and in its words otherwise, as the
  /// console's tab its own ([consolePaint]): «верни цвет табу Беседы»
  /// (2026-12-04).
  final bool conversation;

  /// Whether History's tab is the one shown, over the console; with a file
  /// shown, the file's is.
  final bool conversationShown;

  /// A press on History's tab.
  final VoidCallback? onConversation;

  /// History's menu, on the right button over its tab, as over its handle:
  /// «правая кнопка на табе Беседы должна вызывать контекстное меню Беседы»
  /// (the owner's task 74, 2026-12-03).
  final DrawerMenuBuilder? conversationMenu;

  /// A press on a tab: its file, or null for the console's; the tab shown
  /// too, which ends its fleeting.
  final ValueChanged<String?> onShow;

  /// A tab carried by the mouse to [to] among the files, as they stand once
  /// it is taken out, those held first; never called for a tab let go
  /// where it stood, nor for an item held ([FileTabs.held]).
  final void Function(String path, int to) onMove;
  final ValueChanged<String> onClose;

  /// The close of the first tab, of a page that can go: an item's ([item];
  /// task 238, requirement 9). The page goes, with its tabs. A section's
  /// page has none, and a project's none since task 293.
  final VoidCallback? onClosePage;
  final ValueChanged<String> onEdit;
  final ValueChanged<String> onReveal;

  /// «Open in Browser» of an html file's tab (task 394); no item without it.
  final ValueChanged<String>? onBrowse;

  /// A tab's path from its git checkout's root, for «Copy Relative Path»;
  /// null where it lies in none.
  final String? Function(String path)? relativeOf;

  /// The home folder, written `~` in a tab's tooltip: the owner on
  /// 2026-11-22, «в тултипе на вкладке каталог пользователя заменяй на ~».
  final String? home;

  /// A press on the switch of the file shown: «Исходник», «Текст» or
  /// «Изменения».
  final ValueChanged<MdLook> onLook;

  /// Whether the file shown has changes since its last commit, and if so
  /// whether they are shown ([MdLook.changes]): null when it has none.
  final bool? changes;

  /// Whether [path] is drawn one way only, its source: a plain text file
  /// or a code file without symbols of its own.
  static bool _oneLook(String path) =>
      consoleLinkIsPlain(path) && !codeHasSymbols(codeLanguageOfPath(path));

  /// Told each time the owner asks for a tab to be shown — an item pressed
  /// in the panel, its link `#N`, a tab pressed — the tab shown brought into
  /// sight then even when it was shown already, scrolled away since: «открытая
  /// вкладка сама подводится в видимую часть ... при открытии из панели,
  /// по `#N`» (task 238, «Вид», 3; its review, finding 1).
  final Listenable? reveals;

  /// The tabs' height: a line of the window's small text and a little air;
  /// the owner's word of 2026-11-10 «давай табы сделаем меньше по высоте».
  /// The line under them ([line]) takes its own under that.
  static const height = 22.0;

  /// The room between the tabs pinned and the items, the items and the
  /// files, and before the look's switch, in points: «расстояние между
  /// вкладками сократи до 4pt» (the owner's task 115, 2026-12-05).
  static const apart = 4.0;

  /// The width of the fade at an edge of the items' part past which more
  /// items stand, in points (task 238, «Вид», 3); a tab shown is brought
  /// that far clear of it.
  static const fade = 24.0;

  /// The line under the tabs, the whole width: in the colour of the tab
  /// shown, [colours]' line, and with none, under a file or a page, in the
  /// console's ground, the ground its tab and it stand on, as no line
  /// between them. «разделительную полосу цвета вкладки верни» (the owner's
  /// task 115, 2026-12-05). As thick whatever tab is shown, so the console
  /// under it keeps its rows.
  static Color line(Brightness brightness, DrawerLineColours? colours) =>
      colours?.line ?? consoleTheme(brightness).background;

  /// The tabs of [tabs] by their part of the bar ([TabsGroup]): the epics
  /// held or led open, the other items held open ([FileTabs.heldOpen]),
  /// the other tracker's tabs open, as a task done or one opened from a
  /// link, in their order, and the files.
  static Map<TabsGroup, List<String>> partsOf(
    FileTabs tabs,
    TrackerBook? tracker,
  ) {
    final held = tabs.heldOpen;
    bool isEpic(String path) {
      if (trackerTabItem(tracker, path) case final item?) return item.isEpic;
      final tab = trackerTabOf(path);
      if (tab == null || tracker == null) return false;
      final number = tab.ref.number;
      if (number == null) return false;
      return tracker.archived(tab.project, number)?.isEpic ?? false;
    }

    return {
      TabsGroup.epics: [
        for (final path in held)
          if (isEpic(path)) path,
      ],
      TabsGroup.tasks: [
        for (final path in held)
          if (!isEpic(path)) path,
      ],
      TabsGroup.items: [
        for (final path in tabs.files)
          if (isTrackerTab(path) && !held.contains(path)) path,
      ],
      TabsGroup.files: [
        for (final path in tabs.files)
          if (!isTrackerTab(path)) path,
      ],
    };
  }

  /// The tabs of [tabs] in their order on the bar ([partsOf]): what a tab
  /// closed leaves shown on its left, as the bar stands (task 238, risk 3).
  static List<String> orderOf(FileTabs tabs, TrackerBook? tracker) => [
    for (final paths in partsOf(tabs, tracker).values) ...paths,
  ];

  @override
  Widget build(BuildContext context) {
    final tracker = this.tracker;
    // An item's tab follows its kind, title, stage and block as the tracker
    // lists them, or its archive.
    if (tracker == null) return _bar(context);
    return ListenableBuilder(
      listenable: tracker,
      builder: (context, _) => _bar(context),
    );
  }

  Widget _bar(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final brightness = theme.brightness;
    // The file over the console.
    final shown = tabs.shown;
    final conversationShown = conversation && this.conversationShown;
    final consoleShown =
        shown == null && !conversationShown && !pages.any((page) => page.shown);
    final console = drawerLineColours(
      brightness,
      drawerPaint(context, DrawerKind.consoleTab, byDefault: consolePaint),
    );
    final history = drawerLineColours(
      brightness,
      drawerPaint(context, DrawerKind.historyTab, byDefault: historyPaint),
    );
    final item = this.item;
    VoidCallback look(MdLook to) => () {
      act(Act(OwnerAction.tabLook, to: to, file: shown));
      onLook(to);
    };
    // A page's tab, over no console, wears none and has no colour to
    // choose; an item's page's wears the item's block's.
    final pageColours = page == null
        ? console
        : item != null
        ? _itemColours(context, item)
        : null;
    // The looks of the file shown, as the switch at the bar's right names
    // them.
    final looks = [
      if (shown != null &&
          !consoleLinkIsImage(shown) &&
          !isTrackerTab(shown) &&
          (!_oneLook(shown) || changes != null)) ...[
        if (!_oneLook(shown))
          (
            key: 'file-look-text',
            label: consoleLinkIsTabPage(shown)
                ? words.fileLookPage
                : consoleLinkIsPlain(shown)
                ? words.codeLookSymbols
                : words.markdownLookText,
            shown: changes != true && !tabs.sources.contains(shown),
            look: MdLook.text,
          ),
        (
          key: 'file-look-source',
          label: words.markdownLookSource,
          shown:
              changes != true &&
              (tabs.sources.contains(shown) || _oneLook(shown)),
          look: MdLook.source,
        ),
        if (changes != null)
          (
            key: 'file-look-changes',
            label: words.fileLookChanges,
            shown: changes == true,
            look: MdLook.changes,
          ),
      ],
    ];
    Widget first(double? longest) => _Tab(
      key: ValueKey(page == null ? 'file-tab-console' : 'file-tab-page'),
      label: page ?? words.fileTabConsole,
      longest: longest,
      shown: consoleShown,
      colours: pageColours,
      menu: page == null
          ? drawerMenuOf(
              context,
              DrawerKind.consoleTab,
              byDefault: consolePaint,
            )
          : null,
      onPressed: () {
        act(
          Act(
            OwnerAction.tabOpen,
            what: page == null ? ActOf.console : ActOf.page,
          ),
        );
        onShow(null);
      },
      close: switch (onClosePage) {
        final close? => _close(
          words,
          const Act(OwnerAction.tabClose, what: ActOf.page),
          close,
        ),
        null => null,
      },
    );
    // The whole width, the tabs from its left edge: the owner's word of
    // 2026-11-10 «табы прижми влево».
    Widget row(double? longest) {
      // A page's tab cut says its whole name in a tooltip.
      Widget named(String label, Widget tab) =>
          longest == null ? tab : Tooltip(message: label, child: tab);
      return Row(
        children: [
          if (item == null)
            named(page ?? words.fileTabConsole, first(longest))
          else
            Tooltip(
              message: trackerTabTip(words, tracker, item),
              child: first(longest),
            ),
          for (final page in pages)
            named(
              page.label,
              _Tab(
                key: page.key,
                label: page.label,
                longest: longest,
                shown: shown == null && page.shown,
                onPressed: () {
                  act(Act(OwnerAction.tabOpen, what: page.what));
                  page.onShow();
                },
              ),
            ),
          if (conversation)
            _Tab(
              key: const ValueKey('file-tab-history'),
              label: words.viewHistory,
              shown: shown == null && conversationShown,
              colours: history,
              conversation: true,
              menu: conversationMenu,
              onPressed: () {
                act(const Act(OwnerAction.tabOpen, what: ActOf.conversation));
                onConversation?.call();
              },
            ),
          Expanded(
            child: LayoutBuilder(
              builder: (context, box) => _parts(context, box.maxWidth),
            ),
          ),
          if (pageAction case final action? when shown == null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: action,
            ),
          // How the file shown is drawn, at the bar's right: its text, the
          // look a tab opens in, or its source, the design's «переключатель
          // у полосы вкладок».
          // A picture, a plain text file and a code file have one look,
          // and a tracker task's tab has its own; a TLA+ file's are its
          // operators' symbols and its source, the owner's word of
          // 2026-11-28: «переключатель в строке вкладок как сейчас у .md
          // файлов». A text file with changes since its last commit has
          // the look of them too, last (task 27). An html file's are its
          // page, as a browser draws it, and its source (task 394).
          if (looks.isNotEmpty)
            const SizedBox(
              key: ValueKey('file-tabs-look-apart'),
              width: FileTabsBar.apart,
            ),
          for (final each in looks)
            _Tab(
              key: ValueKey(each.key),
              label: each.label,
              shown: each.shown,
              onPressed: look(each.look),
            ),
        ],
      );
    }

    final bar = Container(
      height: FileTabsBar.height,
      width: double.infinity,
      alignment: Alignment.centerLeft,
      color: scheme.surfaceContainer,
      child: pages.isEmpty
          ? row(null)
          : LayoutBuilder(
              builder: (context, box) => row(
                _pagesCap(context, box.maxWidth, [
                  for (final each in looks) each.label,
                ]),
              ),
            ),
    );
    // The colours of the tab shown, the line's under the bar.
    final DrawerLineColours? shownColours = switch (shown) {
      null when conversationShown => history,
      null => pageColours,
      final path when isTrackerTab(path) => _itemColours(context, path),
      _ => null,
    };
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        bar,
        SizedBox(
          key: const ValueKey('file-tabs-line'),
          height: DrawerLine.thickness,
          width: double.infinity,
          child: ColoredBox(color: line(brightness, shownColours)),
        ),
      ],
    );
  }

  /// The widest the names of the page's own tabs stand in a bar [width]
  /// wide, in points; null where they stand whole. They are never fewer, so
  /// in a narrow centre they are cut to leave the tab of a file its least
  /// room, and the [looks] of the one shown the whole of theirs.
  double? _pagesCap(BuildContext context, double width, List<String> looks) {
    final measure = _measurer(context);
    TabWidth own(String label) => (cut: measure(label), kept: _Tab.padding * 2);
    var room = width;
    if (looks.isNotEmpty) {
      room -= FileTabsBar.apart;
      for (final label in looks) {
        room -= measure(label) + _Tab.padding * 2;
      }
    }
    // The button of the page's tab, with the room round it.
    if (pageAction != null && tabs.shown == null) {
      room -= BlockAction.size.width + 16;
    }
    final files = [
      for (final path in tabs.files)
        if (!isTrackerTab(path)) path,
    ];
    if (files.isNotEmpty) {
      // Two files and more go into one tab, whose count is never cut.
      final count =
          _Tab.padding * 2 +
          measure(
            '${AppLocalizations.of(context)!.fileTabsFiles(files.length)}'
            ': ',
          );
      room -=
          FileTabsBar.apart +
          (files.length == 1 ? TabsFit.least : math.max(TabsFit.least, count));
    }
    // The tracker's items, which scroll.
    if (tabs.files.length > files.length) {
      room -= FileTabsBar.apart + TabsFit.least;
    }
    return TabsFit.capOf(room, [
      own(page ?? AppLocalizations.of(context)!.fileTabConsole),
      for (final each in pages) own(each.label),
    ]);
  }

  /// The colours of the tracker's item [path]'s tab: its block's
  /// ([trackerItemPaint]).
  DrawerLineColours _itemColours(BuildContext context, String path) =>
      drawerLineColours(
        Theme.of(context).brightness,
        trackerItemPaint(context, tracker, path),
      );

  /// The items and the files in [room]: the items scrolling where they do
  /// not fit, the files one tab where they do not ([TabsFit]).
  Widget _parts(BuildContext context, double room) {
    final words = AppLocalizations.of(context)!;
    final tracker = this.tracker;
    final shown = tabs.shown;
    final parts = partsOf(tabs, tracker);
    final items = [
      ...parts[TabsGroup.epics]!,
      ...parts[TabsGroup.tasks]!,
      ...parts[TabsGroup.items]!,
    ];
    final files = parts[TabsGroup.files]!;
    final held = tabs.held;
    final measure = _measurer(context);
    String labelOf(String path) => isTrackerTab(path)
        ? trackerTabShortLabel(words, tracker, path)
        : path.split('/').last;
    TabWidth widthOf(String path) => (
      cut: measure(labelOf(path), slanted: fleeting.contains(path)),
      kept: _Tab.closedPadding,
    );
    final filesShown = shown != null && files.contains(shown);
    String filesLead() {
      final name = words.fileTabsFiles(files.length);
      // «во вкладках группах давай двоеточие использовать вместо средней
      // точки» (the owner, task 125).
      return filesShown ? '$name: ' : name;
    }

    final filesGroup = (
      cut: filesShown ? measure(labelOf(shown)) : 0.0,
      kept: _Tab.padding * 2 + measure(filesLead()),
    );
    // Room after the tabs pinned, and between the items and the files.
    final gaps =
        (items.isNotEmpty || files.isNotEmpty ? FileTabsBar.apart : 0) +
        (items.isNotEmpty && files.isNotEmpty ? FileTabsBar.apart : 0);
    final fit = TabsFit.of(
      room: room - gaps,
      tabs: {
        for (final MapEntry(key: part, value: paths) in parts.entries)
          part: [for (final path in paths) widthOf(path)],
      },
      filesGroup: filesGroup,
    );
    final grouped = fit.grouped.contains(TabsGroup.files);
    final filesWidth = grouped
        ? fit.widthOf(filesGroup)
        : files.fold(0.0, (sum, path) => sum + fit.widthOf(widthOf(path)));

    Widget tab(String path, {double? longest}) {
      final item = isTrackerTab(path);
      return _FileTab(
        path: path,
        colours: item ? _itemColours(context, path) : null,
        label: labelOf(path),
        tip: item ? trackerTabTip(words, tracker, path) : null,
        longest: longest,
        shown: shown == path,
        fleeting: fleeting.contains(path),
        onShow: () => onShow(path),
        onClose: () => onClose(path),
        onEdit: () => onEdit(path),
        onReveal: () => onReveal(path),
        onBrowse: switch (onBrowse) {
          final browse? when consoleLinkIsTabPage(path) => () => browse(path),
          _ => null,
        },
        relativeOf: relativeOf,
        home: home,
      );
    }

    // The items carried by the mouse: the ones the session holds stay.
    final loose = [
      for (final path in items)
        if (!held.contains(path)) path,
    ];
    final filesPart = <Widget>[
      if (grouped)
        _GroupTab(
          key: const ValueKey('file-tabs-files'),
          lead: filesLead(),
          label: filesShown ? labelOf(shown) : '',
          longest: filesShown ? fit.widest(filesGroup) : null,
          shown: filesShown,
          rows: [
            for (final path in files)
              _GroupRow(
                path: path,
                name: labelOf(path),
                shown: shown == path,
                fleeting: fleeting.contains(path),
                onShow: () => onShow(path),
                onClose: () => onClose(path),
              ),
          ],
        )
      else if (files.isNotEmpty)
        // The files' tabs are carried along the bar by the mouse, the
        // others making room: the owner's word of 2026-11-12, «сделать
        // перенос вкладов файлов».
        _Carried(
          key: const ValueKey('file-tabs-files-strip'),
          paths: files,
          onMove: (from, to) => _move(files, from, to),
          builder: (path) => tab(path, longest: fit.widest(widthOf(path))),
        ),
    ];
    // What does not fit even cut to the least is clipped at the right, no
    // stripes over it.
    return ClipRect(
      child: OverflowBox(
        alignment: Alignment.centerLeft,
        minWidth: 0,
        maxWidth: math.max(room, gaps + filesWidth),
        child: Row(
          children: [
            if (items.isNotEmpty || files.isNotEmpty)
              const SizedBox(
                key: ValueKey('file-tabs-apart'),
                width: FileTabsBar.apart,
              ),
            if (items.isNotEmpty)
              Flexible(
                child: _ItemsStrip(
                  key: const ValueKey('file-tabs-items'),
                  paths: items,
                  carried: loose,
                  widths: [
                    for (final path in items)
                      widthOf(path).cut + widthOf(path).kept,
                  ],
                  shown: shown,
                  reveals: reveals,
                  onMove: (from, to) => _move(loose, from, to),
                  builder: tab,
                ),
              ),
            if (items.isNotEmpty && files.isNotEmpty)
              const SizedBox(
                key: ValueKey('file-tabs-items-apart'),
                width: FileTabsBar.apart,
              ),
            ...filesPart,
          ],
        ),
      ),
    );
  }

  /// The tab at [from] of those carried, [loose], let go at [to] of them,
  /// told as its place among all the files once it is taken out: the items
  /// held keep theirs.
  void _move(List<String> loose, int from, int to) {
    if (to == from) return;
    final path = loose[from];
    final rest = [
      for (final other in tabs.files)
        if (other != path) other,
    ];
    final others = [
      for (final other in loose)
        if (other != path) other,
    ];
    act(tabAct(OwnerAction.tabMove, path, by: ActBy.drag));
    onMove(
      path,
      to < others.length
          ? rest.indexOf(others[to])
          : others.isEmpty
          ? rest.length
          : rest.indexOf(others.last) + 1,
    );
  }
}

/// Tabs the mouse carries along the bar, in a row that does not scroll:
/// the files'.
class _Carried extends StatelessWidget {
  const _Carried({
    super.key,
    required this.paths,
    required this.onMove,
    required this.builder,
  });

  final List<String> paths;
  final void Function(int from, int to) onMove;
  final Widget Function(String path) builder;

  @override
  Widget build(BuildContext context) => ReorderableList(
    scrollDirection: Axis.horizontal,
    shrinkWrap: true,
    physics: const NeverScrollableScrollPhysics(),
    itemCount: paths.length,
    onReorderItem: onMove,
    proxyDecorator: (child, index, animation) => Material(
      color: Theme.of(context).colorScheme.surfaceContainer,
      elevation: 2,
      child: child,
    ),
    itemBuilder: (context, index) {
      final path = paths[index];
      return ReorderableDragStartListener(
        key: ValueKey(path),
        index: index,
        child: builder(path),
      );
    },
  );
}

/// The tracker's items on the bar, each a tab of its own, whole: a part
/// that scrolls where they do not fit, by a trackpad sideways and by a
/// mouse's wheel too, a fade at an edge past which more stand, no bar and
/// no arrows; the tab shown brought into sight with room for the fade.
/// Those not held are carried by the mouse among themselves. Task 238,
/// «Вид», 3.
class _ItemsStrip extends StatefulWidget {
  const _ItemsStrip({
    super.key,
    required this.paths,
    required this.carried,
    required this.widths,
    required this.shown,
    this.reveals,
    required this.onMove,
    required this.builder,
  });

  final List<String> paths;

  /// Those of [paths] carried by the mouse; the others stay.
  final List<String> carried;

  /// The width of each of [paths]' tabs, in points, as measured for the
  /// bar.
  final List<double> widths;
  final String? shown;

  /// [FileTabsBar.reveals].
  final Listenable? reveals;

  /// One of [carried] let go at [to] of them.
  final void Function(int from, int to) onMove;
  final Widget Function(String path) builder;

  @override
  State<_ItemsStrip> createState() => _ItemsStripState();
}

class _ItemsStripState extends State<_ItemsStrip> {
  final _scroll = ScrollController();

  /// Each tab built, to read where it is laid: measured widths are rounded
  /// up, and summed they put a tab points off where it stands.
  final _laid = <String, GlobalKey>{};

  /// Whether items stand past the left edge and past the right.
  var _before = false;
  var _after = false;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_edges);
    widget.reveals?.addListener(_asked);
    _reveal();
  }

  @override
  void didUpdateWidget(_ItemsStrip old) {
    super.didUpdateWidget(old);
    if (old.reveals != widget.reveals) {
      old.reveals?.removeListener(_asked);
      widget.reveals?.addListener(_asked);
    }
    _laid.removeWhere((path, _) => !widget.paths.contains(path));
    if (old.shown != widget.shown || old.paths.length != widget.paths.length) {
      _reveal();
    }
  }

  @override
  void dispose() {
    widget.reveals?.removeListener(_asked);
    _scroll.dispose();
    super.dispose();
  }

  /// The owner asked for a tab to be shown ([FileTabsBar.reveals]): the tab
  /// shown brought into sight, though the bar has nothing new to build.
  void _asked() {
    _reveal();
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  /// Which edges have items past them, as the strip stands now.
  void _edges() {
    if (!_scroll.hasClients) return;
    final position = _scroll.position;
    if (!position.hasContentDimensions) return;
    final before = position.extentBefore > 0.5;
    final after = position.extentAfter > 0.5;
    if (before == _before && after == _after) return;
    setState(() {
      _before = before;
      _after = after;
    });
  }

  /// The tab shown brought into sight after this frame, [FileTabsBar.fade]
  /// clear of either edge where more stand past it.
  ///
  /// A tab not built yet, far out of sight, is brought by its measured
  /// width first, then once more where it is laid.
  void _reveal({bool again = true, bool? atRight}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final at = widget.paths.indexOf(widget.shown ?? '');
      final position = _scroll.position;
      if (at >= 0 && position.hasContentDimensions) {
        var left = widget.widths.take(at).fold(0.0, (a, b) => a + b);
        var width = widget.widths[at];
        var guessed = true;
        final tab = _laid[widget.paths[at]]?.currentContext?.findRenderObject();
        final strip = context.findRenderObject();
        if (tab is RenderBox && strip is RenderBox && tab.hasSize) {
          left =
              tab.localToGlobal(Offset.zero, ancestor: strip).dx +
              position.pixels;
          width = tab.size.width;
          guessed = false;
        }
        final right = left + width;
        final view = position.viewportDimension;
        final from = left <= 0 ? 0.0 : left - FileTabsBar.fade;
        final to = right >= position.maxScrollExtent + view - 0.5
            ? right
            : right + FileTabsBar.fade;
        var offset = position.pixels;
        var edge = atRight;
        if (edge == null) {
          if (from < offset) {
            edge = false;
          } else if (to > offset + view) {
            edge = true;
          }
        }
        if (edge != null) offset = edge ? to - view : from;
        offset = offset.clamp(
          position.minScrollExtent,
          position.maxScrollExtent,
        );
        if (offset != position.pixels) {
          _scroll.jumpTo(offset);
          if (guessed && again) _reveal(again: false, atRight: edge);
        }
      }
      _edges();
    });
  }

  /// A mouse's wheel turned up or down turns the strip sideways, as a
  /// trackpad does by itself.
  void _wheel(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || !_scroll.hasClients) return;
    final delta = event.scrollDelta;
    if (delta.dy == 0 || delta.dx != 0) return;
    GestureBinding.instance.pointerSignalResolver.register(event, (event) {
      final position = _scroll.position;
      final to =
          (position.pixels + (event as PointerScrollEvent).scrollDelta.dy)
              .clamp(position.minScrollExtent, position.maxScrollExtent);
      if (to != position.pixels) _scroll.jumpTo(to);
    });
  }

  @override
  Widget build(BuildContext context) {
    final paths = widget.paths;
    final carried = widget.carried;
    final list = NotificationListener<ScrollMetricsNotification>(
      onNotification: (_) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _edges();
        });
        return false;
      },
      child: ReorderableList(
        controller: _scroll,
        scrollDirection: Axis.horizontal,
        shrinkWrap: true,
        itemCount: paths.length,
        onReorderItem: (from, to) {
          final path = paths[from];
          if (!carried.contains(path)) return;
          // Among the others carried, by where it was let go.
          final others = [
            for (final other in paths)
              if (other != path) other,
          ];
          widget.onMove(
            carried.indexOf(path),
            others.take(to).where(carried.contains).length,
          );
        },
        proxyDecorator: (child, index, animation) => Material(
          color: Theme.of(context).colorScheme.surfaceContainer,
          elevation: 2,
          child: child,
        ),
        itemBuilder: (context, index) {
          final path = paths[index];
          final tab = KeyedSubtree(
            key: _laid.putIfAbsent(path, GlobalKey.new),
            child: widget.builder(path),
          );
          return carried.contains(path)
              ? ReorderableDragStartListener(
                  key: ValueKey(path),
                  index: index,
                  child: tab,
                )
              : KeyedSubtree(key: ValueKey(path), child: tab);
        },
      ),
    );
    final edge = FileTabsBar.fade;
    return Listener(
      onPointerSignal: _wheel,
      child: Stack(
        children: [
          ShaderMask(
            blendMode: BlendMode.dstIn,
            shaderCallback: (rect) {
              final at = rect.width <= 0
                  ? 0.0
                  : math.min(0.5, edge / rect.width);
              return LinearGradient(
                colors: [
                  _before ? const Color(0x00000000) : const Color(0xFF000000),
                  const Color(0xFF000000),
                  const Color(0xFF000000),
                  _after ? const Color(0x00000000) : const Color(0xFF000000),
                ],
                stops: [0, at, 1 - at, 1],
              ).createShader(rect);
            },
            child: list,
          ),
          // Which edges fade, for the eye of a test: the fade itself is a
          // shader's.
          SizedBox.shrink(
            key: ValueKey(switch ((_before, _after)) {
              (true, true) => 'file-tabs-fade-both',
              (true, false) => 'file-tabs-fade-left',
              (false, true) => 'file-tabs-fade-right',
              (false, false) => 'file-tabs-fade-none',
            }),
          ),
        ],
      ),
    );
  }
}

/// How wide a text stands in a tab's words, in whole points, slanted as a
/// fleeting tab's.
double Function(String text, {bool slanted}) _measurer(BuildContext context) {
  final style = DefaultTextStyle.of(context).style
      .merge(Theme.of(context).textTheme.bodySmall);
  final scaler = MediaQuery.textScalerOf(context);
  final direction = Directionality.of(context);
  return (text, {slanted = false}) {
    if (text.isEmpty) return 0;
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: slanted ? style.copyWith(fontStyle: FontStyle.italic) : style,
      ),
      textDirection: direction,
      textScaler: scaler,
      maxLines: 1,
    )..layout();
    final width = painter.width.ceilToDouble();
    painter.dispose();
    return width;
  };
}

/// A file's tab, or a tracker item's: its name and a close, and a menu on
/// the right button. Every item's tab has its close, as a file's: task
/// 238, requirement 6.
class _FileTab extends StatefulWidget {
  const _FileTab({
    required this.path,
    this.colours,
    required this.label,
    this.tip,
    this.longest,
    required this.shown,
    this.fleeting = false,
    required this.onShow,
    required this.onClose,
    required this.onEdit,
    required this.onReveal,
    this.onBrowse,
    this.relativeOf,
    this.home,
  });

  final String path;

  /// The colours it wears: a tracker's tab's; none for a file.
  final DrawerLineColours? colours;

  /// Its name: a file's, or a tracker item's number ([trackerTabShortLabel]).
  final String label;

  /// What the pointer on a tracker item's tab says ([trackerTabTip]); a
  /// file's says its path.
  final String? tip;

  /// The widest [label] stands, in points, cut with «…»; null for whole.
  final double? longest;
  final bool shown;
  final bool fleeting;
  final VoidCallback onShow;
  final VoidCallback onClose;
  final VoidCallback onEdit;
  final VoidCallback onReveal;

  /// «Open in Browser», an html file's alone.
  final VoidCallback? onBrowse;
  final String? Function(String path)? relativeOf;
  final String? home;

  @override
  State<_FileTab> createState() => _FileTabState();
}

class _FileTabState extends State<_FileTab> {
  final _menu = MenuController();

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final item = panelMenuItemStyle(theme);
    final path = widget.path;
    // A tab of the tracker's own is no file: named, not given a path. Of
    // them only a task's has a file on the disk, its folder's.
    final task = isTrackerTab(path);
    final onDisk = !task || trackerTabOf(path) != null;
    final tab = _Tab(
      colours: widget.colours,
      label: widget.label,
      longest: widget.longest,
      shown: widget.shown,
      slanted: widget.fleeting,
      onPressed: acted(tabAct(OwnerAction.tabOpen, path), widget.onShow)!,
      // Lit under the pointer, as the buttons of the To Do are: the
      // owner's word of 2026-11-11, «у кнопки закрытия сделай
      // выделение при наведении». The ink of its own InkWell goes
      // under the ground of the tab shown.
      close: _close(words, tabAct(OwnerAction.tabClose, path), widget.onClose),
    );
    return MenuAnchor(
      controller: _menu,
      style: panelMenuStyle(theme),
      menuChildren: [
        if (onDisk) ...[
          // Over «Open in Editor»: slides full screen (task 394).
          if (widget.onBrowse case final browse?)
            MenuItemButton(
              style: item,
              onPressed: acted(
                tabAct(OwnerAction.fileBrowse, path, place: ActOf.tab),
                browse,
              ),
              child: Text(words.menuOpenInBrowser),
            ),
          MenuItemButton(
            style: item,
            onPressed: acted(
              tabAct(OwnerAction.fileEdit, path, place: ActOf.tab),
              widget.onEdit,
            ),
            child: Text(words.menuOpenInEditor),
          ),
          MenuItemButton(
            style: item,
            onPressed: acted(
              tabAct(OwnerAction.fileReveal, path, place: ActOf.tab),
              widget.onReveal,
            ),
            child: Text(
              keysAreLinux
                  ? words.menuRevealInFileManager
                  : words.menuRevealInFinder,
            ),
          ),
        ],
        // A task's tab has no file whose path it could give.
        if (!task)
          MenuItemButton(
            style: item,
            onPressed: acted(
              Act(OwnerAction.copyPress, what: ActOf.path, file: path),
              () => unawaited(Clipboard.setData(ClipboardData(text: path))),
            ),
            child: Text(words.menuCopyPath),
          ),
        if (!task)
          if (widget.relativeOf?.call(path) case final relative?)
            MenuItemButton(
              style: item,
              onPressed: acted(
                Act(OwnerAction.copyPress, what: ActOf.path, file: path),
                () =>
                    unawaited(Clipboard.setData(ClipboardData(text: relative))),
              ),
              child: Text(words.menuCopyRelativePath),
            ),
      ],
      child: Listener(
        onPointerDown: (event) {
          // A new item's tab has nothing to offer: its colour is its
          // block's (task 238, «Вид», 8).
          if (event.buttons == kSecondaryMouseButton && onDisk) {
            _menu.open(position: event.localPosition);
          }
        },
        // An item's number, title and stage (task 238, «Вид», 5).
        child: Tooltip(
          message:
              widget.tip ??
              switch (widget.home) {
                final home? => homeAsTilde(path, home),
                null => path,
              },
          child: tab,
        ),
      ),
    );
  }
}

/// A tab's close, lit under the pointer.
Widget _close(AppLocalizations words, Act action, VoidCallback onPressed) =>
    HoverGround(
      child: BlockAction.sign(
        sign: const AgentMark(AgentSign.cross, size: 10),
        tooltip: words.fileTabClose,
        act: action,
        onPressed: onPressed,
      ),
    );

/// A file's tab in the files' group's list.
final class _GroupRow {
  const _GroupRow({
    required this.path,
    required this.name,
    required this.shown,
    required this.fleeting,
    required this.onShow,
    required this.onClose,
  });

  final String path;
  final String name;
  final bool shown;
  final bool fleeting;
  final VoidCallback onShow;
  final VoidCallback onClose;
}

/// The files standing as one tab ([TabsFit.grouped]): their name and
/// count, and the tab shown among them after those. The pointer on it, or
/// a press, opens the list of its tabs under it, which closes once the
/// pointer has left both: «предлагаю при нехватке места объединять их
/// отдельной вкладкой файлы, при наведении на которую показывать список
/// файлов» (the owner's task 74, 2026-12-03).
class _GroupTab extends StatefulWidget {
  const _GroupTab({
    super.key,
    required this.lead,
    required this.label,
    this.longest,
    required this.shown,
    required this.rows,
  });

  /// The part's name and count, whole.
  final String lead;

  /// The name of the tab shown among its own, cut to [longest]; empty with
  /// none.
  final String label;
  final double? longest;
  final bool shown;
  final List<_GroupRow> rows;

  @override
  State<_GroupTab> createState() => _GroupTabState();
}

class _GroupTabState extends State<_GroupTab> {
  final _list = OverlayPortalController();
  var _onTab = false;
  var _onList = false;
  Timer? _leaving;

  @override
  void dispose() {
    _leaving?.cancel();
    super.dispose();
  }

  void _open() {
    _leaving?.cancel();
    if (!_list.isShowing) _list.show();
  }

  /// The list closed once the pointer is on neither the tab nor the list:
  /// a turn later, as the pointer going from one to the other leaves the
  /// one before it is on the other.
  void _leave() {
    _leaving?.cancel();
    _leaving = Timer(Duration.zero, () {
      if (mounted && !_onTab && !_onList && _list.isShowing) _list.hide();
    });
  }

  void _close() {
    _leaving?.cancel();
    _onList = false;
    if (_list.isShowing) _list.hide();
  }

  @override
  Widget build(BuildContext context) => OverlayPortal(
    controller: _list,
    overlayChildBuilder: _over,
    child: MouseRegion(
      onEnter: (_) {
        _onTab = true;
        _open();
      },
      onExit: (_) {
        _onTab = false;
        _leave();
      },
      child: _Tab(
        lead: widget.lead,
        label: widget.label,
        longest: widget.longest,
        shown: widget.shown,
        onPressed: _open,
      ),
    ),
  );

  /// The list under the tab, from its left edge, kept in the window.
  Widget _over(BuildContext context) {
    final tab = this.context.findRenderObject();
    final overlay = Overlay.of(this.context).context.findRenderObject();
    if (tab is! RenderBox || overlay is! RenderBox || !tab.hasSize) {
      return const SizedBox.shrink();
    }
    return CustomSingleChildLayout(
      delegate: _UnderTab(
        tab.localToGlobal(Offset.zero, ancestor: overlay) & tab.size,
      ),
      child: MouseRegion(
        onEnter: (_) {
          _onList = true;
          _open();
        },
        onExit: (_) {
          _onList = false;
          _leave();
        },
        child: _GroupList(
          rows: widget.rows,
          onShow: (row) {
            _close();
            row.onShow();
          },
        ),
      ),
    );
  }
}

/// Lays a group's list under its [tab], from its left edge, no narrower
/// than the tab, moved left where it would go past the window's right.
final class _UnderTab extends SingleChildLayoutDelegate {
  const _UnderTab(this.tab);

  final Rect tab;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints(
        minWidth: math.min(tab.width, constraints.maxWidth),
        maxWidth: constraints.maxWidth,
        maxHeight: math.max(0, constraints.maxHeight - tab.bottom),
      );

  @override
  Offset getPositionForChild(Size size, Size childSize) => Offset(
    math.max(0, math.min(tab.left, size.width - childSize.width)),
    tab.bottom,
  );

  @override
  bool shouldRelayout(_UnderTab old) => old.tab != tab;
}

/// The list of the files' group's tabs: each by its name, slanted while
/// fleeting, the one shown on the console's ground, each with a close.
class _GroupList extends StatelessWidget {
  const _GroupList({required this.rows, required this.onShow});

  final List<_GroupRow> rows;
  final ValueChanged<_GroupRow> onShow;

  /// The widest the list stands, in points, a name past it cut with «…».
  static const widest = 360.0;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final ground = consoleTheme(theme.brightness).background;
    final style = theme.textTheme.bodySmall;
    return Material(
      key: const ValueKey('file-tabs-list'),
      color: scheme.surfaceContainer,
      elevation: 3,
      borderRadius: BorderRadius.circular(4),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: widest),
        child: SingleChildScrollView(
          child: IntrinsicWidth(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final row in rows)
                  InkWell(
                    key: ValueKey('file-tabs-list-${row.path}'),
                    onTap: acted(
                      tabAct(OwnerAction.tabOpen, row.path, place: ActOf.files),
                      () => onShow(row),
                    ),
                    child: Container(
                      height: FileTabsBar.height,
                      color: row.shown ? ground : null,
                      padding: const EdgeInsets.only(
                        left: _Tab.padding,
                        right: 4,
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              row.name,
                              maxLines: 1,
                              softWrap: false,
                              overflow: TextOverflow.ellipsis,
                              style: style?.copyWith(
                                color: row.shown
                                    ? scheme.onSurface
                                    : scheme.onSurfaceVariant,
                                fontStyle: row.fleeting
                                    ? FontStyle.italic
                                    : null,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          _close(
                            words,
                            tabAct(
                              OwnerAction.tabClose,
                              row.path,
                              place: ActOf.files,
                            ),
                            row.onClose,
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A tab of the bar: the one shown on the console's own ground.
class _Tab extends StatelessWidget {
  const _Tab({
    super.key,
    this.lead,
    required this.label,
    this.longest,
    required this.shown,
    this.slanted = false,
    this.colours,
    this.conversation = false,
    this.menu,
    required this.onPressed,
    this.close,
  });

  /// The room at either end of a tab with no close, in points.
  static const padding = 12.0;

  /// The room a tab with a close takes past its words, in points: its left
  /// end, the close and the room either side of it.
  static double get closedPadding => padding + 4 + BlockAction.size.width + 4;

  /// Words before [label], whole: a group's name and count.
  final String? lead;
  final String label;

  /// The widest [label] stands, in points; null for as wide as it is.
  final double? longest;
  final bool shown;

  /// The colours it wears, solid shown and in its words otherwise: the
  /// console's, History's ([FileTabsBar.conversation]) or a tracker item's
  /// block's; none, the bar's plain.
  final DrawerLineColours? colours;

  /// Whether it is History's: under the pointing hand.
  final bool conversation;

  /// The menu its handle has, on the right button: History's.
  final DrawerMenuBuilder? menu;

  /// The name slanted: a fleeting tab's.
  final bool slanted;
  final VoidCallback onPressed;
  final Widget? close;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final ground = consoleTheme(theme.brightness).background;
    final painted = _painted(scheme, ground);
    final words =
        painted?.words ?? (shown ? scheme.onSurface : scheme.onSurfaceVariant);
    return DrawerMenuArea(
      menu: menu,
      onPressed: onPressed,
      builder: (context, onPressed) =>
          _body(context, theme, painted, words, ground, onPressed),
    );
  }

  Widget _body(
    BuildContext context,
    ThemeData theme,
    ({Color? fill, Color words})? painted,
    Color words,
    Color ground,
    VoidCallback onPressed,
  ) {
    final style = theme.textTheme.bodySmall?.copyWith(
      color: words,
      fontStyle: slanted ? FontStyle.italic : null,
    );
    Widget whole(String text) =>
        Text(text, maxLines: 1, softWrap: false, style: style);
    return InkWell(
      onTap: onPressed,
      // History's under the pointing hand, its press as its handle's: «на
      // табе Беседы, когда он наверху среди вкладок файлов тоже указатель
      // палец» (the owner, 2026-11-28). The others keep the platform's.
      mouseCursor: conversation ? SystemMouseCursors.click : null,
      child: Container(
        height: FileTabsBar.height,
        color: painted != null ? painted.fill : (shown ? ground : null),
        padding: EdgeInsets.only(left: padding, right: close == null ? 12 : 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (lead case final lead?) whole(lead),
            // A file's name cut with «…» where the files do not fit, whole
            // in the tab's tooltip; an item's number never is (task 238).
            if (label.isNotEmpty)
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: longest ?? double.infinity,
                ),
                child: Text(
                  label,
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.ellipsis,
                  style: style,
                ),
              ),
            // In the colour of the tab's words, as a section's buttons in its
            // heading's: «кнопка закрытия вкладки должна соответствовать
            // цвету вкладки» (the owner's task 444, 2026-12-22). A tab with
            // no colour of its own, a file's, keeps the quiet grey.
            if (close case final close?) ...[
              const SizedBox(width: 4),
              HeadingWords(color: painted?.words, child: close),
            ],
          ],
        ),
      ),
    );
  }

  /// The fill and words in [colours]: the handle's on the console's
  /// [ground] shown; not shown, no fill and the words muted on the bar's
  /// own ground, so that the tab shown stands out in any colour: «плохо
  /// видно какой сейчас таб активен. особенно, когда активна Консоль», of
  /// the ways offered, «делай 1» (the owner's task 115, 2026-12-05). A tab
  /// not shown wore a pale fill till then, as a filter not chosen. None
  /// with no [colours].
  ({Color? fill, Color words})? _painted(ColorScheme scheme, Color ground) {
    final colours = this.colours;
    if (colours == null) return null;
    if (!shown) {
      final under = scheme.surfaceContainer.withValues(alpha: 1);
      return (
        fill: null,
        words: Color.lerp(
          under,
          Color.alphaBlend(colours.words, under),
          DrawerChoice.paleWords,
        )!,
      );
    }
    final solid = Color.alphaBlend(colours.fill, ground.withValues(alpha: 1));
    return (fill: solid, words: Color.alphaBlend(colours.words, solid));
  }
}
