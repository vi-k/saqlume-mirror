import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart' show RenderAbstractViewport;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:scopo/scopo.dart' show ListenableSelector;

import '../app/action_log.dart';
import '../app/app_scope.dart' show Same;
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
import '../console/held_view_tabs.dart';
import '../core/platform/platform_keys.dart';
import '../highlight/code_tones.dart' show codeLanguageOfPath;
import '../highlight/tla_symbols.dart' show codeHasSymbols;
import '../l10n/app_localizations.dart';
import '../markdown/md_doc.dart';
import '../marks/mark_mode.dart';
import '../panel/block_menu.dart';
import '../panel/blocks/agent_marks.dart';
import '../panel/compact_block.dart';
import '../shared/button_shape.dart';
import '../shared/window_measure.dart';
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
/// its number alone — `#13`, `Epic #13`, `Release #13` — and, since task
/// 599, the important fields of its type after it, `#41 TT-3279 !2409`, its
/// title and stage in its tooltip ([trackerTabNumber], [trackerTabFields],
/// [trackerTabTip]). The
/// epics the session holds or leads stand first, then the other items it
/// holds ([FileTabs.heldOpen]), then the other items open, then the files
/// ([orderOf]). Nothing on the bar goes into a group: «Групп задач «Задачи
/// N» больше нет нигде... Задачи в группу не собираются никогда» (task
/// 238), «чтобы файлы во вкладках не группировались, пусть уезжают за
/// край» (task 577). Right of the Conversation's tab they are one strip,
/// which scrolls where they do not fit, a fade at an edge past which more
/// stand, the tab shown in sight ([_TabsStrip]). Task 74's «перемотка не
/// нужна» gave way to that.
///
/// Room ([apart]), and no line, parts the tabs pinned — the console's,
/// History's, a page's — from the items, the items from the files and the
/// files from the look's switch: «между прикрепленными табами и
/// закрываемыми сделай просто пространство» (the owner's task 115,
/// 2026-12-05). A line runs under the tabs in the colour of the tab shown
/// ([line]).
///
/// An item's tab and the words on it wear the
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
    this.fleeting = const {},
    this.tracker,
    this.conversation = false,
    this.conversationShown = false,
    this.onConversation,
    this.conversationMenu,
    required this.onShow,
    required this.onMove,
    required this.onClose,
    required this.onEdit,
    required this.onReveal,
    this.onBrowse,
    this.relativeOf,
    this.home,
    required this.onLook,
    this.marks,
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

  /// What the tab shown has at the bar's right, where a file's look stands:
  /// the tabs of the views of the tasks in progress, and of those over the
  /// Conversation (tasks 532, 567, 619). Not under a file.
  final HeldViewTabs? pageAction;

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

  /// The remarks on the places of the file shown (task 647), turned on and
  /// off by a button before its looks; null, and no button, where it takes
  /// none.
  final MarkMode? marks;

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

  /// The tabs' height at the window's usual font size: a line of its small
  /// text and a little air;
  /// the owner's word of 2026-11-10 «давай табы сделаем меньше по высоте».
  /// The line under them ([line]) takes its own under that.
  static const height = 22.0;

  /// The room between the tabs pinned and the items, the items and the
  /// files, and before the look's switch, in points: «расстояние между
  /// вкладками сократи до 4pt» (the owner's task 115, 2026-12-05).
  static const apart = 4.0;

  /// The least room a page's own tabs leave the tabs that scroll, in points:
  /// one is read there between the fades (task 577).
  static const least = 96.0;

  /// The least a pinned tab's words are cut to for the tabs that scroll, in
  /// points: the start of the word and its «…» (task 619). At any font size:
  /// more of it would leave those none.
  static const leastWords = 34.0;

  /// The width of the fade at an edge of the strip past which more tabs
  /// stand, in points (task 238, «Вид», 3); a tab shown is brought that far
  /// clear of it where the strip has the room.
  static const fade = 24.0;

  /// The width of the fade beside the tab shown where the strip has no more
  /// room for one, in points: over the tab's empty end, clear of its name and
  /// its close (task 577).
  static const leastFade = 8.0;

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
    return ListenableSelector(
      listenable: tracker,
      selector: (tracker) => itemsShown(context, tabs, tracker),
      builder: (context, _, _, _) => _bar(context),
    );
  }

  /// What the tabs of the tracker's items among [tabs] say of them, compared
  /// by `==`: the number, the fields, the tip, the kind they are gathered by
  /// and the colour of the block.
  static Object itemsShown(
    BuildContext context,
    FileTabs tabs,
    TrackerBook? tracker,
  ) {
    final words = AppLocalizations.of(context)!;
    return Same([
      for (final MapEntry(key: group, value: paths) in partsOf(
        tabs,
        tracker,
      ).entries)
        for (final path in paths)
          if (isTrackerTab(path)) (group, _said(context, words, tracker, path)),
    ]);
  }

  static Object _said(
    BuildContext context,
    AppLocalizations words,
    TrackerBook? tracker,
    String path,
  ) {
    final paint = trackerItemPaint(context, tracker, path);
    return (
      number: trackerTabNumber(words, tracker, path),
      fields: trackerTabFields(words, tracker, path),
      tip: trackerTabTip(words, tracker, path),
      hue: paint.hue,
      step: paint.step,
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
    VoidCallback look(MdLook to) => () {
      act(Act(OwnerAction.tabLook, to: to, file: shown));
      onLook(to);
    };
    // A page's tab, over no console, wears none and has no colour to
    // choose.
    final pageColours = page == null ? console : null;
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
    );
    // The whole width, the tabs from its left edge: the owner's word of
    // 2026-11-10 «табы прижми влево».
    Widget row(double? longest, {bool tight = false, bool signed = false}) {
      // A page's tab cut says its whole name in a tooltip.
      Widget named(String label, Widget tab) =>
          longest == null ? tab : Tooltip(message: label, child: tab);
      return Row(
        children: [
          named(page ?? words.fileTabConsole, first(longest)),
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
            named(
              words.viewHistory,
              _Tab(
                key: const ValueKey('file-tab-history'),
                label: words.viewHistory,
                longest: longest,
                shown: shown == null && conversationShown,
                colours: history,
                conversation: true,
                menu: conversationMenu,
                onPressed: () {
                  act(const Act(OwnerAction.tabOpen, what: ActOf.conversation));
                  onConversation?.call();
                },
              ),
            ),
          Expanded(
            child: LayoutBuilder(
              builder: (context, box) => _parts(context, box.maxWidth),
            ),
          ),
          if (pageAction case final action? when shown == null)
            Padding(
              padding: const EdgeInsets.only(left: FileTabsBar.apart),
              child: action.drawn(tight: tight),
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
          if (marks case final marks?)
            _MarksButton(marks: marks, file: shown, signed: signed),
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
      height: WindowMeasure.of(context)(FileTabsBar.height),
      width: double.infinity,
      alignment: Alignment.centerLeft,
      color: scheme.surfaceContainer,
      child: LayoutBuilder(
        builder: (context, box) {
          final labels = [for (final each in looks) each.label];
          double left({required bool signed}) => _freeOf(
            context,
            box.maxWidth,
            labels,
            marks: marks == null
                ? 0
                : _MarksButton.widthOf(context, signed: signed),
          );
          // The button of the remarks is its sign where its words would take
          // the room the other tabs are read in.
          final signed = marks != null && left(signed: false) < _readable;
          final free = left(signed: signed);
          final (:longest, :tight) = _pinned(
            context,
            free,
            looked: looks.isNotEmpty || marks != null,
          );
          return row(longest, tight: tight, signed: signed);
        },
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

  /// How the tabs that do not scroll stand in [free] points of the bar, a
  /// console's and its Conversation's, a page's own: the widest their names
  /// are, null where they stand whole, and whether the tabs of the views are
  /// tight. One rule for every page (task 619), each step where the one before
  /// is not enough: the views give up the room round their signs; the names
  /// are cut, down to [FileTabsBar.leastWords]; the tabs that scroll get less
  /// than [FileTabsBar.least]. The bar never runs past its edge: with no room
  /// even so, the names are cut further. So they are under a file [looked] at
  /// with its looks in the bar: the tabs that scroll keep their
  /// [FileTabsBar.least] there, the file's own name among them.
  ({double? longest, bool tight}) _pinned(
    BuildContext context,
    double free, {
    required bool looked,
  }) {
    final words = AppLocalizations.of(context)!;
    final measure = _measurer(context);
    TabWidth own(String label) => (cut: measure(label), kept: _Tab.padding * 2);
    final pinned = [
      own(page ?? words.fileTabConsole),
      for (final each in pages) own(each.label),
      if (conversation) own(words.viewHistory),
    ];
    final strip = _stripLeast;
    double? cap(double strip, {required bool tight}) =>
        tabsCap(free - _viewsWidth(context, tight: tight) - strip, pinned);
    if (cap(strip, tight: false) == null) return (longest: null, tight: false);
    final tight = _viewsShown;
    final cut = cap(strip, tight: tight);
    if (cut == null || cut >= FileTabsBar.leastWords || looked) {
      return (longest: cut, tight: tight);
    }
    final most = cap(math.min(strip, FileTabsBar.apart), tight: tight);
    return (
      longest: math.min(FileTabsBar.leastWords, most ?? double.infinity),
      tight: tight,
    );
  }

  /// The room the tabs that do not scroll and those that do are read in, the
  /// names of the first cut to their least.
  double get _readable {
    final pinned = 1 + pages.length + (conversation ? 1 : 0);
    return pinned * (FileTabsBar.leastWords + _Tab.padding * 2) + _stripLeast;
  }

  /// Whether the tabs of the views stand in the bar: not under a file.
  bool get _viewsShown => pageAction != null && tabs.shown == null;

  /// How wide the tabs of the views are, with the room before them.
  double _viewsWidth(BuildContext context, {required bool tight}) => _viewsShown
      ? FileTabsBar.apart + HeldViewTabs.widthOf(context, tight: tight)
      : 0;

  /// The room kept for the tabs that scroll, one to be read among them.
  double get _stripLeast =>
      tabs.files.isEmpty ? 0 : FileTabsBar.apart + FileTabsBar.least;

  /// What a bar [width] wide has without the [looks] of the file shown and
  /// the button of its remarks, [marks] wide.
  double _freeOf(
    BuildContext context,
    double width,
    List<String> looks, {
    required double marks,
  }) {
    if (looks.isEmpty) return width - marks;
    final measure = _measurer(context);
    var free = width - marks - FileTabsBar.apart;
    for (final label in looks) {
      free -= measure(label) + _Tab.padding * 2;
    }
    return free;
  }

  /// The colours of the tracker's item [path]'s tab: its block's
  /// ([trackerItemPaint]).
  DrawerLineColours _itemColours(BuildContext context, String path) =>
      drawerLineColours(
        Theme.of(context).brightness,
        trackerItemPaint(context, tracker, path),
      );

  /// The items and the files in [room], one strip that scrolls where they do
  /// not fit (task 577).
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
    if (items.isEmpty && files.isEmpty) return const SizedBox.shrink();
    final held = tabs.held;
    final measure = _measurer(context);
    String labelOf(String path) => isTrackerTab(path)
        ? trackerTabNumber(words, tracker, path)
        : path.split('/').last;
    final strip = math.max(0.0, room - FileTabsBar.apart);
    // A file's name is cut only where its tab alone is wider than the strip
    // (task 577).
    final closed = _Tab.closedPadding(context);
    final longest = math.max(0.0, strip - closed);
    // An item's important fields are cut there too, never its number (task
    // 599).
    double fieldsRoom(String path) =>
        math.max(0, longest - measure(labelOf(path)));
    double widthOf(String path) {
      final name = measure(labelOf(path), slanted: fleeting.contains(path));
      return closed +
          switch (isTrackerTab(path)) {
            true =>
              name +
                  switch (trackerTabFields(words, tracker, path)) {
                    final fields? => _fieldsWidth(
                      measure,
                      fields,
                      fieldsRoom(path),
                    ),
                    null => 0,
                  },
            false => math.min(name, longest),
          };
    }

    Widget tab(String path) {
      final item = isTrackerTab(path);
      final fields = item ? trackerTabFields(words, tracker, path) : null;
      return _FileTab(
        path: path,
        colours: item ? _itemColours(context, path) : null,
        label: labelOf(path),
        fields: fields,
        tip: item ? trackerTabTip(words, tracker, path) : null,
        // An item with no fields to cut stands whole: its label is all that
        // names it (the review of task 599, finding 1).
        longest: switch (fields) {
          _ when !item => longest,
          null => null,
          _ => fieldsRoom(path),
        },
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

    return ClipRect(
      child: Row(
        children: [
          const SizedBox(
            key: ValueKey('file-tabs-apart'),
            width: FileTabsBar.apart,
          ),
          Flexible(
            child: _TabsStrip(
              key: const ValueKey('file-tabs-strip'),
              items: items,
              files: files,
              // The items the session holds stay; the others are carried by
              // the mouse, and the files, each among its own: the owner's
              // word of 2026-11-12, «сделать перенос вкладов файлов».
              loose: [
                for (final path in items)
                  if (!held.contains(path)) path,
              ],
              widthOf: widthOf,
              room: strip,
              shown: shown,
              reveals: reveals,
              onMove: _move,
              builder: tab,
            ),
          ),
        ],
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

/// The tracker's items open on the bar and the files after them, each a tab
/// of its own: one strip that scrolls where they do not fit, by a trackpad
/// sideways and by a mouse's wheel too, a fade at an edge past which more
/// stand, no bar and no arrows. Task 238, «Вид», 3, for the items; the files
/// came in with task 577, «чтобы файлы во вкладках не группировались, пусть
/// уезжают за край» (the owner, 2026-12-27).
///
/// The tab shown is brought into sight, clear of the fades, when another is
/// shown and when asked ([reveals]), and kept there as the strip narrows and
/// as the tabs change their words: an epic is «#13» till its tracker is read.
/// Nothing else turns the strip but the owner: another tab closed leaves it
/// where it stands, for the next close under the pointer.
class _TabsStrip extends StatefulWidget {
  const _TabsStrip({
    super.key,
    required this.items,
    required this.files,
    required this.loose,
    required this.widthOf,
    required this.room,
    required this.shown,
    this.reveals,
    required this.onMove,
    required this.builder,
  });

  final List<String> items;
  final List<String> files;

  /// Those of [items] carried by the mouse; the others stay.
  final List<String> loose;

  /// The width of a tab, in points, as measured for the bar.
  final double Function(String path) widthOf;

  /// The width the strip has, in points.
  final double room;
  final String? shown;

  /// [FileTabsBar.reveals].
  final Listenable? reveals;

  /// A tab let go: of [loose] or of [files], from its place among them to
  /// another.
  final void Function(List<String> among, int from, int to) onMove;
  final Widget Function(String path) builder;

  /// The tabs in their order, null for the room between the items and the
  /// files ([FileTabsBar.apart]).
  List<String?> get entries => [
    ...items,
    if (items.isNotEmpty && files.isNotEmpty) null,
    ...files,
  ];

  @override
  State<_TabsStrip> createState() => _TabsStripState();
}

class _TabsStripState extends State<_TabsStrip> {
  final _scroll = ScrollController();

  /// Each tab, to read where it is laid ([_Laid]).
  final _laid = <String, BuildContext>{};

  /// The width of the fade at the left edge and at the right, in points;
  /// none with no tabs past it.
  var _fades = (left: 0.0, right: 0.0);

  /// Whether the tab shown was in sight, whole, as the strip last stood, or
  /// was brought there since.
  var _inSight = false;

  /// The widths of the tabs as the strip is built, in the order of
  /// [_TabsStrip.entries], in points.
  late List<double> _widths;

  /// The tab the mouse carries, till it has settled: the tabs may come to
  /// stand in another order meanwhile, a session taking a task.
  String? _carried;

  /// The tabs before the place the one carried was let go at, as the list
  /// tells it: its own count goes on while the strip still turns.
  Set<String>? _letGoAfter;

  /// Whether a tab was let go in this frame: the strip, turned by the tab
  /// at its edge, stops there and then.
  var _stopping = false;

  @override
  void initState() {
    super.initState();
    _widths = _measured();
    _scroll.addListener(_look);
    widget.reveals?.addListener(_asked);
    _reveal();
  }

  @override
  void didUpdateWidget(_TabsStrip old) {
    super.didUpdateWidget(old);
    if (old.reveals != widget.reveals) {
      old.reveals?.removeListener(_asked);
      widget.reveals?.addListener(_asked);
    }
    final widths = _widths;
    _widths = _measured();
    // Another tab closed leaves the strip where it stands; the same tabs in
    // less room, or wider themselves, do not take the one shown away.
    final pushed =
        old.room != widget.room ||
        !listEquals(widths, _widths) && listEquals(old.entries, widget.entries);
    if (old.shown != widget.shown) {
      _reveal();
    } else if (pushed && _inSight) {
      _reveal(keep: true);
    } else {
      _look();
    }
  }

  @override
  void dispose() {
    widget.reveals?.removeListener(_asked);
    _scroll.dispose();
    super.dispose();
  }

  List<double> _measured() => [
    for (final path in widget.entries)
      path == null ? FileTabsBar.apart : widget.widthOf(path),
  ];

  /// The owner asked for a tab to be shown ([FileTabsBar.reveals]): the tab
  /// shown brought into sight, though the bar has nothing new to build.
  void _asked() {
    _reveal();
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  /// [_stands] after this frame: till then the tabs are laid as the strip
  /// stood before.
  void _look() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (mounted) _stands();
  });

  /// How the strip stands now: the fades of its edges, and whether the tab
  /// shown is in sight.
  void _stands() {
    if (!_scroll.hasClients) return;
    final position = _scroll.position;
    if (!position.hasContentDimensions) return;
    final tab = _place();
    if (tab != null) _inSight = _whole(tab);
    final start = position.pixels;
    final end = start + position.viewportDimension;
    final fades = (
      left: position.extentBefore > 0.5
          ? _fade(tab == null ? null : tab.left - start)
          : 0.0,
      right: position.extentAfter > 0.5
          ? _fade(tab == null ? null : end - tab.left - tab.width)
          : 0.0,
    );
    if (fades != _fades) setState(() => _fades = fades);
  }

  /// The width of the fade at an edge with the tab shown [clear] of it, in
  /// points, less than none for one the edge cuts: it gives way to the tab
  /// shown beside it, so that its name and its close are read.
  static double _fade(double? clear) => switch (clear) {
    null => FileTabsBar.fade,
    >= 0 => clear.clamp(FileTabsBar.leastFade, FileTabsBar.fade),
    _ => math.min(FileTabsBar.fade, FileTabsBar.leastFade - clear),
  };

  /// Whether [tab] stands whole between the strip's edges.
  bool _whole(_Place tab) {
    final position = _scroll.position;
    return tab.left >= position.pixels - 0.5 &&
        tab.left + tab.width <=
            position.pixels + position.viewportDimension + 0.5;
  }

  /// Where the tab shown is laid along the strip, from its beginning, in
  /// points; null with none shown here, or while the mouse carries it: it
  /// stands over the strip then.
  _Place? _place() {
    final tab = _laid[widget.shown]?.findRenderObject();
    final strip = context.findRenderObject();
    if (tab is! RenderBox || strip is! RenderBox || !tab.hasSize) return null;
    RenderObject? over = tab;
    while (over != null && over != strip) {
      over = over.parent;
    }
    if (over == null) return null;
    // As laid, wherever the strip has turned since: brought into sight twice
    // in one frame, a tab read on the screen went past the other edge.
    return (
      left: RenderAbstractViewport.of(tab).getOffsetToReveal(tab, 0).offset,
      width: tab.size.width,
    );
  }

  /// The tab shown brought into sight after this frame, [FileTabsBar.fade]
  /// clear of either edge, or in the middle with no room for that; one wider
  /// than the strip, from its beginning.
  ///
  /// To [keep] it in sight moves nothing while it is, though under a fade:
  /// the owner may have left it so.
  void _reveal({bool keep = false}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final position = _scroll.position;
      if (_place() case final tab?
          when position.hasContentDimensions && !(keep && _whole(tab))) {
        final view = position.viewportDimension;
        final clear = ((view - tab.width) / 2).clamp(0.0, FileTabsBar.fade);
        final from = tab.left - clear;
        final to = tab.left + tab.width + clear;
        final offset = switch (position.pixels) {
          final now when from < now || to - from > view => from,
          final now when to > now + view => to - view,
          final now => now,
        }.clamp(position.minScrollExtent, position.maxScrollExtent);
        if (offset != position.pixels) {
          _scroll.jumpTo(offset);
          // Said here: by the time the strip is read again ([_look]) it may
          // be narrower still, its edge being carried.
          _inSight = true;
          return;
        }
      }
      _stands();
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

  /// The mouse let the tab carried go at [at] of the list.
  void _letGo(int at) {
    _letGoAfter = {...widget.entries.take(at).nonNulls};
    // The list would turn on till the tab has settled, and count on.
    _stopping = true;
    _scroll.jumpTo(_scroll.offset);
    WidgetsBinding.instance.addPostFrameCallback((_) => _stopping = false);
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  /// The tab carried, let go ([_letGoAfter]), settled: past the end of its
  /// own part, the first or the last there.
  void _settled() {
    final after = _letGoAfter;
    final path = _carried;
    final among = [
      widget.loose,
      widget.files,
    ].where((part) => part.contains(path)).firstOrNull;
    if (after == null || path == null || among == null) return;
    final before = among.where((other) => other != path).where(after.contains);
    widget.onMove(among, among.indexOf(path), before.length);
  }

  @override
  Widget build(BuildContext context) {
    final entries = widget.entries;
    final list = NotificationListener<ScrollMetricsNotification>(
      // The strip or what stands in it is of another width.
      onNotification: (_) {
        _look();
        return false;
      },
      child: ReorderableList(
        controller: _scroll,
        scrollDirection: Axis.horizontal,
        shrinkWrap: true,
        physics: _StripPhysics(() => _stopping),
        // All the tabs are laid: one to bring into sight may stand anywhere,
        // and the list only guesses at the width of those it has not built.
        scrollCacheExtent: ScrollCacheExtent.pixels(
          _widths.fold(0, (sum, width) => sum + width),
        ),
        itemCount: entries.length,
        onReorderStart: (index) => _carried = entries[index],
        onReorderEnd: _letGo,
        onReorderItem: (_, _) => _settled(),
        proxyDecorator: (child, index, animation) => Material(
          color: Theme.of(context).colorScheme.surfaceContainer,
          elevation: 2,
          child: child,
        ),
        itemBuilder: (context, index) {
          final path = entries[index];
          if (path == null) {
            return const SizedBox(
              key: ValueKey('file-tabs-items-apart'),
              width: FileTabsBar.apart,
            );
          }
          final tab = _Laid(
            path: path,
            among: _laid,
            child: widget.builder(path),
          );
          return widget.loose.contains(path) || widget.files.contains(path)
              ? ReorderableDragStartListener(
                  key: ValueKey(path),
                  index: index,
                  child: tab,
                )
              : KeyedSubtree(key: ValueKey(path), child: tab);
        },
      ),
    );
    return Listener(
      onPointerSignal: _wheel,
      child: Stack(
        children: [
          ShaderMask(
            blendMode: BlendMode.dstIn,
            shaderCallback: (rect) {
              const clear = Color(0x00000000);
              const whole = Color(0xFF000000);
              double at(double fade) =>
                  rect.width <= 0 ? 0 : math.min(0.5, fade / rect.width);
              return LinearGradient(
                colors: [
                  _fades.left > 0 ? clear : whole,
                  whole,
                  whole,
                  _fades.right > 0 ? clear : whole,
                ],
                stops: [0, at(_fades.left), 1 - at(_fades.right), 1],
              ).createShader(rect);
            },
            child: list,
          ),
          // Which edges fade, for the eye of a test: the fade itself is a
          // shader's.
          SizedBox.shrink(
            key: ValueKey(switch ((_fades.left > 0, _fades.right > 0)) {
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

/// A tab of the strip, which has its place in [among] by its [path] while it
/// stands. No [GlobalKey]: the mouse carries a tab in the overlay, and a key
/// going there from the strip and back, as a tab beside it goes, breaks the
/// tree, the strip being built as it is laid out.
class _Laid extends StatefulWidget {
  const _Laid({required this.path, required this.among, required this.child});

  final String path;
  final Map<String, BuildContext> among;
  final Widget child;

  @override
  State<_Laid> createState() => _LaidState();
}

class _LaidState extends State<_Laid> {
  @override
  void initState() {
    super.initState();
    widget.among[widget.path] = context;
  }

  @override
  void dispose() {
    // Its other self, in the overlay or back in the strip, came before.
    if (widget.among[widget.path] == context) widget.among.remove(widget.path);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Where a tab stands along the strip ([_TabsStripState._place]).
typedef _Place = ({double left, double width});

/// The strip's scrolling, which a tab carried to an edge turns no more once
/// it is let go ([stopping]): [ReorderableList] turns it on till the tab has
/// settled.
class _StripPhysics extends ScrollPhysics {
  const _StripPhysics(this.stopping, {super.parent});

  final ValueGetter<bool> stopping;

  @override
  _StripPhysics applyTo(ScrollPhysics? ancestor) =>
      _StripPhysics(stopping, parent: buildParent(ancestor));

  @override
  bool shouldAcceptUserOffset(ScrollMetrics position) =>
      !stopping() && super.shouldAcceptUserOffset(position);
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

/// How wide an item's important [fields] stand on its tab with [room] for
/// them, in points, their space before them counted in; none where there is
/// no room for a letter and its «…» (task 599).
double _fieldsWidth(
  double Function(String text, {bool slanted}) measure,
  String fields,
  double? room,
) {
  final whole = measure(' $fields');
  if (room == null || whole <= room) return whole;
  return room < measure(' ${fields.characters.first}…') ? 0 : room;
}

/// A file's tab, or a tracker item's: its name and a close, and a menu on
/// the right button. Every item's tab has its close, as a file's: task
/// 238, requirement 6.
class _FileTab extends StatefulWidget {
  const _FileTab({
    required this.path,
    this.colours,
    required this.label,
    this.fields,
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

  /// Its name: a file's, or a tracker item's number ([trackerTabNumber]).
  final String label;

  /// A tracker item's important fields ([trackerTabFields]); null for none.
  final String? fields;

  /// What the pointer on a tracker item's tab says ([trackerTabTip]); a
  /// file's says its path.
  final String? tip;

  /// The widest a file's [label] or an item's [fields] stand, in points, cut
  /// with «…»; null for whole.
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
      fields: widget.fields,
      longest: widget.longest,
      shown: widget.shown,
      slanted: widget.fleeting,
      onPressed: acted(tabAct(OwnerAction.tabOpen, path), widget.onShow)!,
      // Lit under the pointer, as the buttons of the panel are: the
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

/// The button that turns the remarks on the places of a file on and off:
/// filled while they are on.
class _MarksButton extends StatelessWidget {
  const _MarksButton({
    required this.marks,
    required this.file,
    required this.signed,
  });

  final MarkMode marks;
  final String? file;

  /// Whether it is its sign alone, for want of room for its words.
  final bool signed;

  static const _padding = 8.0;
  static const _sign = 14.0;

  /// The room it takes, its words or its sign.
  static double widthOf(BuildContext context, {required bool signed}) =>
      (signed
          ? WindowMeasure.of(context)(_sign)
          : _measurer(context)(AppLocalizations.of(context)!.markMode)) +
      _padding * 2 +
      FileTabsBar.apart * 2;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return ListenableBuilder(
      listenable: marks,
      builder: (context, _) {
        final colour = marks.on ? scheme.onPrimary : scheme.onSurfaceVariant;
        return Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: FileTabsBar.apart,
            vertical: 2,
          ),
          child: Tooltip(
            message: keysAreLinux ? words.markModeTipLinux : words.markModeTip,
            child: Material(
              color: marks.on ? scheme.primary : Colors.transparent,
              shape: buttonShape,
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                key: const ValueKey('file-marks'),
                customBorder: buttonShape,
                canRequestFocus: false,
                onTap: () {
                  act(Act(OwnerAction.tabMarks, on: !marks.on, file: file));
                  marks.toggle();
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: _padding),
                  child: Center(
                    widthFactor: 1,
                    child: signed
                        ? Semantics(
                            label: words.markMode,
                            child: AgentMark(
                              AgentSign.comment,
                              size: WindowMeasure.of(context)(_sign),
                              color: colour,
                            ),
                          )
                        : Text(
                            words.markMode,
                            maxLines: 1,
                            softWrap: false,
                            style: theme.textTheme.bodySmall?.copyWith(
                              height: 1,
                              color: colour,
                            ),
                          ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// A tab of the bar: the one shown on the console's own ground.
class _Tab extends StatelessWidget {
  const _Tab({
    super.key,
    required this.label,
    this.fields,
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
  static double closedPadding(BuildContext context) =>
      padding + 4 + WindowMeasure.of(context)(BlockAction.size.width) + 4;

  final String label;

  /// A tracker item's important fields after [label], its number (task 599);
  /// null for none.
  final String? fields;

  /// The widest what may be cut stands, in points: [fields] where there are
  /// some, their space before them counted in, and [label] otherwise; null
  /// for as wide as it is.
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
    return InkWell(
      onTap: onPressed,
      // History's under the pointing hand, its press as its handle's: «на
      // табе Беседы, когда он наверху среди вкладок файлов тоже указатель
      // палец» (the owner, 2026-11-28). The others keep the platform's.
      mouseCursor: conversation ? SystemMouseCursors.click : null,
      child: Container(
        height: WindowMeasure.of(context)(FileTabsBar.height),
        color: painted != null ? painted.fill : (shown ? ground : null),
        padding: EdgeInsets.only(left: padding, right: close == null ? 12 : 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            // A file's name wider than the strip and a page's own in a narrow
            // centre are cut with «…», whole in the tab's tooltip, and so are
            // an item's fields; its number never is (tasks 238, 577, 599). A
            // text of its own, or the «…» would take the number's end.
            if (fields case final fields?) ...[
              Text(label, maxLines: 1, softWrap: false, style: style),
              if (_fieldsWidth(_measurer(context), fields, longest) > 0)
                _cut(' $fields', style),
            ] else
              _cut(label, style),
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

  /// [text] in [style], cut with «…» at [longest].
  Widget _cut(String text, TextStyle? style) => ConstrainedBox(
    constraints: BoxConstraints(maxWidth: longest ?? double.infinity),
    child: Text(
      text,
      maxLines: 1,
      softWrap: false,
      overflow: TextOverflow.ellipsis,
      style: style,
    ),
  );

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
