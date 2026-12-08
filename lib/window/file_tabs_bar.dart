import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../console/console_link.dart'
    show consoleLinkIsImage, consoleLinkIsPlain, homeAsTilde;
import '../console/console_palette.dart';
import '../console/drawer_colour.dart'
    show
        DrawerKind,
        consolePaint,
        historyPaint,
        trackerTaskClosedPaint,
        trackerTaskPaint;
import '../console/drawer_line.dart'
    show
        DrawerChoice,
        DrawerLine,
        DrawerLineColours,
        DrawerMenuArea,
        DrawerMenuBuilder,
        drawerLineColours;
import '../console/drawer_menu.dart'
    show drawerMenu, drawerMenuOf, drawerPaint, trackerTaskTabPaint;
import '../highlight/code_tones.dart' show codeLanguageOfPath;
import '../highlight/tla_symbols.dart' show codeHasSymbols;
import '../l10n/app_localizations.dart';
import '../markdown/md_doc.dart';
import '../panel/block_menu.dart';
import '../panel/blocks/agent_marks.dart';
import '../panel/compact_block.dart';
import '../tracker/tracker_book.dart';
import '../tracker/tracker_model.dart';
import '../tracker/tracker_task_view.dart';
import 'tabs_fit.dart';
import 'window_layout.dart';

/// The tabs over the centre: the console's first, or over a page the
/// page's ([page]), without a close, then, beside a session's console, its
/// History's ([conversation]), then the tasks the session holds, the
/// tracker's tasks done and each file by its name, its whole path in the
/// tooltip. The right button over a file's tab offers it to the code editor
/// or the Finder. See `docs/records/2026-11-10-md-viewer-design.md`.
///
/// Nothing scrolls: «табы вкладок всегда должны быть видны. при
/// необходимости - обрезать текст. перемотка не нужна» (the owner's task
/// 74, 2026-12-03). Where the tabs do not fit, the files stand as one tab,
/// then the tasks done, then those held, and past that the longest names
/// are cut ([TabsFit]); the pointer on such a tab lists its own. Room
/// ([apart]), and no line, parts the tabs pinned — the console's,
/// History's and the tasks held — from those with a close, and the files
/// from the look's switch: «цветные табы не могут слиться с серыми табами
/// файлов. убирай. между прикрепленными табами и закрываемыми сделай просто
/// пространство» (the owner's task 115, 2026-12-05). A line stood between
/// each part from «самая правая вкладка сливается с "Текст" - нужен какой-то
/// разделитель» (2026-11-11) till then. A line runs under the tabs in the
/// colour of the tab shown ([line]).
///
/// A tracker's tab held wears a tracker task's sky ([trackerTaskPaint]),
/// and so does the group of those held, as the console's tab its indigo
/// ([consolePaint]): «табы вкладок задач сделать небесного цвета, а таб
/// Консоли - индиго» (task 115). One with a close, done or not held, and
/// the group of those done wear the muted sky ([trackerTaskClosedPaint]):
/// «цвет у табов задач с крестиком сделай приглушённым небесным» (the same
/// day).
///
/// Those are the defaults: the right button over the console's tab,
/// History's or a task's offers the sections' palette for its kind, one
/// choice for the window ([DrawerKind.consoleTab], [DrawerKind.historyTab],
/// [DrawerKind.taskTab]), which the tab, the line under the tabs and what
/// its page draws in its colour wear: «по правой кнопке на табе дай меню,
/// где можно будет поменять цвет таба. цвет таба влияет на обе
/// разделительные полосы (над шапкой и под шапкой), на цвет табов
/// фильтров» (the owner's task 115, 2026-12-05). A task's tab with a close
/// wears the muted hue of the one chosen.
///
/// An epic the session leads stands right of History's as «Эпик», a tab of
/// its own, and its tasks as one group after it ([TabsGroup.epics],
/// [TabsGroup.epicTasks]): task 134 of the tracker, «с другими задачами она
/// не объединяется. на табе эпика написать Эпик (без номера). задачи эпика
/// идут отдельной вкладкой-группой».
///
/// The other tasks the session holds ([FileTabs.held]) stand right of those,
/// each with its stage, with no close and not carried: task 62 of the
/// tracker, «показывать её вкладкой на ряду с консолью, сразу справа от
/// неё. без крестика», and task 74, «задачи, которые выполняет сессия,
/// показывать после Беседы... на вкладках задач показывать этап». A task
/// done or dropped that the session holds no longer stands after them with
/// a close, not carried either: «после выполнения задача показывается
/// отдельной вкладкой с крестиком (как сейчас) или уходит во вкладку
/// Выполненные, если не вмещается».
class FileTabsBar extends StatelessWidget {
  const FileTabsBar({
    super.key,
    required this.tabs,
    this.page,
    this.item = false,
    this.epicTasks = const [],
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
    this.relativeOf,
    this.home,
    required this.onLook,
  });

  final FileTabs tabs;

  /// The name of the page the tabs stand over, which the first tab bears in
  /// the console's place; none beside a console. A page of the centre has
  /// tabs of its own: task 77, «делай просмотр файлов порядка работы во
  /// вкладке окна» (the owner, 2026-12-03).
  final String? page;

  /// Whether the [page] is a tracker item's (task 125): its tab wears a held
  /// task's sky, as the item's tab does beside a console. «цвет табов задач
  /// и эпиков везде сделай небесным. никакого чёрного» (the owner).
  final bool item;

  /// On an epic's page, its own or its lead's console's, the tabs of all the
  /// epic's tasks, by number: one group always, as many as there are, none
  /// with a close. Beside the lead's console the group is pinned, right after
  /// the epic's own tab, and holds the tasks of the epic the session holds
  /// ([TabsGroup.epicTasks], task 134). «давай на странице эпика всегда будем показывать все его
  /// задачи и всегда во вкладке группе. там видно и все задачи, и их кол-во.
  /// закрывать их крестиком будет нельзя» (the owner, task 125).
  final List<String> epicTasks;

  /// The tabs Esc closes, back to the tab they were opened from: their
  /// names slanted, as the owner asked on 2026-11-22, «можно на это время
  /// писать имя файла курсивом».
  final Set<String> fleeting;

  /// The window's task trackers, which name a task's tab `#13 Title`
  /// ([trackerTabLabel]), give a task held its stage and tell a task done.
  final TrackerBook? tracker;

  /// Whether History's tab stands beside the console's: not where the
  /// centre has no session, and no History. Always there, with no close:
  /// «беседу сделать отдельной вкладкой наравне с Консолью. всегда есть,
  /// не закрывается» (the owner's task 74, 2026-12-03). It wears History's
  /// colours ([historyPaint]), solid shown and in its words otherwise, as the
  /// console's tab its own ([consolePaint]): «верни цвет табу Беседы»
  /// (2026-12-04), after a morning on the ground of History's header,
  /// «цвет таба сделай равным цвету фона шапки» (2026-12-04). Over
  /// the whole console it stood in the console's tab's place before task
  /// 74: «при полном окне предлагаю заменять кнопку "Консоль" во вкладках
  /// цветным табом "Беседа"» (2026-11-28).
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

  /// A file's tab carried by the mouse to [to] among the files, as they
  /// stand once it is taken out, those held first; never called for a tab
  /// let go where it stood, nor for a task held or done.
  final void Function(String path, int to) onMove;
  final ValueChanged<String> onClose;
  final ValueChanged<String> onEdit;
  final ValueChanged<String> onReveal;

  /// A tab's path from its git checkout's root, for «Copy Relative Path»;
  /// null where it lies in none.
  final String? Function(String path)? relativeOf;

  /// The home folder, written `~` in a tab's tooltip: the owner on
  /// 2026-11-22, «в тултипе на вкладке каталог пользователя заменяй на ~».
  final String? home;

  /// A press on the switch of the file shown: «Исходник» or «Текст».
  final ValueChanged<MdLook> onLook;

  /// The tabs' height: a line of the window's small text and a little air;
  /// the owner's word of 2026-11-10 «давай табы сделаем меньше по высоте».
  /// The line under them ([line]) takes its own under that.
  static const height = 22.0;

  /// The room between the tabs pinned and those with a close, and before
  /// the look's switch, in points: «расстояние между вкладками сократи
  /// до 4pt» (the owner's task 115, 2026-12-05), a tab's own room at its
  /// end, 12 points, till then.
  static const apart = 4.0;

  /// The line under the tabs, the whole width: in the colour of the tab
  /// shown, [colours]' line, and with none, under a file or a page, in the
  /// console's ground, the ground its tab and it stand on, as no line
  /// between them. «разделительную полосу цвета вкладки верни» (the owner's
  /// task 115, 2026-12-05), after a morning with none, «у вкладок Консоли,
  /// Беседы и остальных убрать верхнюю разделительную полосу»; it stood
  /// from «табу Консоли назначь Небесный цвет и также добавь
  /// разделительную полосу того же цвета» (task 74, 2026-12-04). As thick
  /// whatever tab is shown, so the console under it keeps its rows.
  static Color line(Brightness brightness, DrawerLineColours? colours) =>
      colours?.line ?? consoleTheme(brightness).background;

  /// Whether the item tab [path] of [tabs] wears the sky of a task held,
  /// its line and its page with it: one the session holds, but not a task
  /// of the epic it leads, which stands in the epic's group in that group's
  /// muted sky ([epicTasks], the review of task 134).
  static bool pinned(
    TrackerBook? tracker,
    FileTabs tabs,
    List<String> epicTasks,
    String path,
  ) =>
      tabs.held.contains(path) &&
      !(epicTasks.contains(path) &&
          tabs.held.any(
            (held) => trackerTabItem(tracker, held)?.isEpic ?? false,
          ));

  @override
  Widget build(BuildContext context) {
    final tracker = this.tracker;
    // A task's tab follows its title and stage as the tracker lists them,
    // or its archive, and goes among the done once closed.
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
    final consoleShown = shown == null && !conversationShown;
    final console = drawerLineColours(
      brightness,
      drawerPaint(context, DrawerKind.consoleTab, byDefault: consolePaint),
    );
    final history = drawerLineColours(
      brightness,
      drawerPaint(context, DrawerKind.historyTab, byDefault: historyPaint),
    );
    // A page's tab, over no console, wears none and has no colour to
    // choose; an item's page's wears the item's sky.
    final pageColours = page == null
        ? console
        : item
        ? _taskColours(context, held: true)
        : null;
    // The whole width, the tabs from its left edge: the owner's word of
    // 2026-11-10 «табы прижми влево».
    final bar = Container(
      height: FileTabsBar.height,
      width: double.infinity,
      alignment: Alignment.centerLeft,
      color: scheme.surfaceContainer,
      child: Row(
        children: [
          _Tab(
            key: ValueKey(page == null ? 'file-tab-console' : 'file-tab-page'),
            label: page ?? words.fileTabConsole,
            shown: consoleShown,
            colours: pageColours,
            menu: page == null
                ? drawerMenuOf(
                    context,
                    DrawerKind.consoleTab,
                    byDefault: consolePaint,
                  )
                : null,
            onPressed: () => onShow(null),
          ),
          if (conversation)
            _Tab(
              key: const ValueKey('file-tab-history'),
              label: words.viewHistory,
              shown: shown == null && conversationShown,
              colours: history,
              conversation: true,
              menu: conversationMenu,
              onPressed: () => onConversation?.call(),
            ),
          Expanded(
            child: LayoutBuilder(
              builder: (context, box) => _parts(context, box.maxWidth),
            ),
          ),
          // How the file shown is drawn, at the bar's right: its text, the
          // look a tab opens in, or its source, the design's «переключатель
          // у полосы вкладок».
          // A picture, a plain text file and a code file have one look,
          // and a tracker task's tab has its own; a TLA+ file's are its
          // operators' symbols and its source, the owner's word of
          // 2026-11-28: «переключатель в строке вкладок как сейчас у .md
          // файлов».
          if (shown != null &&
              !consoleLinkIsImage(shown) &&
              (!consoleLinkIsPlain(shown) ||
                  codeHasSymbols(codeLanguageOfPath(shown))) &&
              !isTrackerTab(shown)) ...[
            const SizedBox(
              key: ValueKey('file-tabs-look-apart'),
              width: FileTabsBar.apart,
            ),
            _Tab(
              key: const ValueKey('file-look-text'),
              label: consoleLinkIsPlain(shown)
                  ? words.codeLookSymbols
                  : words.markdownLookText,
              shown: !tabs.sources.contains(shown),
              onPressed: () => onLook(MdLook.text),
            ),
            _Tab(
              key: const ValueKey('file-look-source'),
              label: words.markdownLookSource,
              shown: tabs.sources.contains(shown),
              onPressed: () => onLook(MdLook.source),
            ),
          ],
        ],
      ),
    );
    // The colours of the tab shown, the line's under the bar.
    final DrawerLineColours? shownColours = switch (shown) {
      null when conversationShown => history,
      null => pageColours,
      final path when isTrackerTab(path) => _taskColours(
        context,
        held: pinned(tracker, tabs, epicTasks, path),
      ),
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

  /// A tracker task's tab's colours ([trackerTaskTabPaint]): the sky held,
  /// the muted sky with a close ([trackerTaskPaint],
  /// [trackerTaskClosedPaint]), or the hue the owner chose and its muted
  /// one.
  static DrawerLineColours _taskColours(
    BuildContext context, {
    required bool held,
  }) => drawerLineColours(
    Theme.of(context).brightness,
    trackerTaskTabPaint(context, held: held),
  );

  /// The tasks held, the tasks done and the files in [room], each part one
  /// tab where they do not fit ([TabsFit]).
  Widget _parts(BuildContext context, double room) {
    final words = AppLocalizations.of(context)!;
    final scheme = Theme.of(context).colorScheme;
    final tracker = this.tracker;
    final shown = tabs.shown;
    final epicTasks = this.epicTasks;
    bool isEpic(String path) => trackerTabItem(tracker, path)?.isEpic ?? false;
    // Beside the console of a session leading an epic, the epic stands as a
    // tab of its own and its tasks as one group right after it, those the
    // session holds among them and not again with the tasks held: «с
    // другими задачами она не объединяется. на табе эпика написать Эпик
    // (без номера). задачи эпика идут отдельной вкладкой-группой» (the
    // owner, task 134). On the epic's own page its tasks stay where task 125
    // put them.
    final epics = page == null
        ? [
            for (final path in tabs.held)
              if (isEpic(path)) path,
          ]
        : const <String>[];
    final ledTasks = epics.isNotEmpty ? epicTasks : const <String>[];
    final pageTasks = epics.isNotEmpty ? const <String>[] : epicTasks;
    final held = [
      for (final path in tabs.held)
        if (!epics.contains(path) && !ledTasks.contains(path)) path,
    ];
    final done = [
      for (final path in tabs.files)
        if (!tabs.held.contains(path) &&
            !epicTasks.contains(path) &&
            trackerTabDone(tracker, path))
          path,
    ];
    // The tabs carried by the mouse.
    final loose = [
      for (final path in tabs.files)
        if (!tabs.held.contains(path) &&
            !epicTasks.contains(path) &&
            !done.contains(path))
          path,
    ];
    // The part a tab carried by the mouse stands in: an item's among the
    // pages, but on an epic's page, its own or its lead's console's, another
    // item's, as a new task's draft, stands among the files (the review of
    // task 125): beside the lead's console a group of pages would stand a
    // second «Tasks» after the epic's (the review of task 134).
    TabsGroup partOf(String path) => isTrackerTab(path) && epicTasks.isEmpty
        ? TabsGroup.pages
        : TabsGroup.files;
    final parts = {
      TabsGroup.epics: epics,
      TabsGroup.epicTasks: ledTasks,
      TabsGroup.tasks: held,
      TabsGroup.done: done,
      TabsGroup.pages: pageTasks.isNotEmpty
          ? pageTasks
          : [
              for (final path in loose)
                if (partOf(path) == TabsGroup.pages) path,
            ],
      TabsGroup.files: [
        for (final path in loose)
          if (partOf(path) == TabsGroup.files) path,
      ],
    };
    final measure = _measurer(context);
    String nameOf(String path) => isTrackerTab(path)
        ? trackerTabLabel(words, tracker, path)
        : path.split('/').last;
    // A task's `#13 Title` stands no wider than [_Tab.longestTask].
    double cutOf(String path) {
      final width = measure(nameOf(path), slanted: fleeting.contains(path));
      return isTrackerTab(path) ? math.min(width, _Tab.longestTask) : width;
    }

    String? stageOf(String path) => trackerTabStage(tracker, path);
    // A task held stands as «Задача» and nothing else, with no tooltip:
    // «прикрепленную вкладку с задачей переименуй в "Задача" и больше
    // ничего. прочие вкладки с задачами остаются как есть», and of two
    // held, «если две задачи, то "Задача #99" без названия», «тултип
    // не надо» (the owner's task 115, 2026-12-05). It wore `#13 Title ·
    // stage` till then; its group's list still does.
    // A release held keeps its name: the words were of a task (codex review
    // of task 115, finding 11). An epic held stands apart as «Эпик»
    // ([TabsGroup.epics], task 134).
    bool isTask(String path) => switch (trackerTabItem(tracker, path)) {
      final item? => !item.isEpic && !item.isRelease,
      null => true,
    };
    final tasksHeld = held.where(isTask).length;
    String labelOf(String path, TabsGroup part) {
      // «на табе эпика написать Эпик (без номера)» (the owner, task 134);
      // of two, as of two tasks held, with its number.
      if (part == TabsGroup.epics) {
        return switch (trackerTabOf(path)) {
          final tab? when epics.length >= 2 => words.fileTabEpicNumbered(
            tab.number,
          ),
          _ => words.fileTabEpic,
        };
      }
      if (part != TabsGroup.tasks || !isTask(path)) return nameOf(path);
      return switch (trackerTabOf(path)) {
        final tab? when tasksHeld >= 2 => words.fileTabTaskNumbered(tab.number),
        _ => words.fileTabTask,
      };
    }

    TabWidth widthOf(String path, TabsGroup part) => switch (part) {
      TabsGroup.epics => (
        cut: measure(labelOf(path, part)),
        kept: _Tab.padding * 2,
      ),
      TabsGroup.tasks => (
        cut: isTask(path) ? measure(labelOf(path, part)) : cutOf(path),
        kept: _Tab.padding * 2,
      ),
      _ => (cut: cutOf(path), kept: _Tab.closedPadding),
    };
    String leadOf(TabsGroup part) {
      final count = parts[part]!.length;
      final name = switch (part) {
        TabsGroup.epics => '',
        TabsGroup.epicTasks || TabsGroup.tasks => words.fileTabsTasks(count),
        TabsGroup.done => words.fileTabsDone(count),
        // «на вкладке-группе задач написано "Файлы". я бы хотел там
        // увидеть "Задачи"» (the owner, task 125).
        TabsGroup.pages => words.fileTabsTasks(count),
        TabsGroup.files => words.fileTabsFiles(count),
      };
      // «во вкладках группах давай двоеточие использовать вместо средней
      // точки» (the owner, task 125).
      return parts[part]!.contains(shown) ? '$name: ' : name;
    }

    TabWidth groupWidthOf(TabsGroup part) => (
      cut: parts[part]!.contains(shown) ? cutOf(shown!) : 0,
      kept: _Tab.padding * 2 + measure(leadOf(part)),
    );
    // Room between the tabs pinned and those with a close, where there are
    // any.
    final closable =
        done.isNotEmpty || loose.isNotEmpty || pageTasks.isNotEmpty;
    final fit = TabsFit.of(
      room: room - (closable ? FileTabsBar.apart : 0),
      tabs: {
        for (final MapEntry(key: part, value: paths) in parts.entries)
          part: [for (final path in paths) widthOf(path, part)],
      },
      // The epics held never join a group; the tasks of an epic stand as
      // one always, one task or many.
      groups: {
        for (final MapEntry(key: part, value: paths) in parts.entries)
          if (part != TabsGroup.epics &&
              (paths.length >= 2 ||
                  part == TabsGroup.pages && pageTasks.isNotEmpty ||
                  part == TabsGroup.epicTasks && paths.isNotEmpty))
            part: groupWidthOf(part),
      },
      always: {
        if (pageTasks.isNotEmpty) TabsGroup.pages,
        if (ledTasks.isNotEmpty) TabsGroup.epicTasks,
      },
    );
    // The widest the name of [path] stands in a tab [width] wide.
    double? longestOf(String path, TabWidth width) {
      final cut = fit.widest(width);
      if (!isTrackerTab(path)) return cut;
      return math.min(cut ?? _Tab.longestTask, _Tab.longestTask);
    }

    // A tracker task's sky on the tabs held and their group's, its muted
    // sky on those with a close and the group of those done (task 115).
    final heldPaint = _taskColours(context, held: true);
    final closedPaint = _taskColours(context, held: false);
    // An epic held wears the sky of the tasks held and stands as bare.
    final pinned = {TabsGroup.epics, TabsGroup.tasks};
    Widget tab(String path, TabsGroup part) => _FileTab(
      path: path,
      colours: !isTrackerTab(path)
          ? null
          : pinned.contains(part)
          ? heldPaint
          : closedPaint,
      label: labelOf(path, part),
      longest: longestOf(path, widthOf(path, part)),
      shown: shown == path,
      held: pinned.contains(part),
      bare: part == TabsGroup.epics || part == TabsGroup.tasks && isTask(path),
      fleeting: fleeting.contains(path),
      onShow: () => onShow(path),
      onClose: () => onClose(path),
      onEdit: () => onEdit(path),
      onReveal: () => onReveal(path),
      relativeOf: relativeOf,
      home: home,
    );
    Widget group(TabsGroup part) {
      final paths = parts[part]!;
      final inside = shown != null && paths.contains(shown);
      return _GroupTab(
        key: ValueKey('file-tabs-${part.name}'),
        colours: switch (part) {
          TabsGroup.epics || TabsGroup.tasks => heldPaint,
          TabsGroup.epicTasks ||
          TabsGroup.done ||
          TabsGroup.pages => closedPaint,
          TabsGroup.files => null,
        },
        lead: leadOf(part),
        label: inside ? nameOf(shown) : '',
        longest: inside ? longestOf(shown, groupWidthOf(part)) : null,
        shown: inside,
        rows: [
          for (final path in paths)
            _GroupRow(
              path: path,
              name: nameOf(path),
              // Of an epic's tasks, those the session holds show theirs.
              stage:
                  part == TabsGroup.tasks ||
                      part == TabsGroup.epicTasks && tabs.held.contains(path)
                  ? stageOf(path)
                  : null,
              shown: shown == path,
              fleeting: fleeting.contains(path),
              onShow: () => onShow(path),
              // A task held has no close here either, nor an epic's.
              onClose:
                  part == TabsGroup.tasks ||
                      part == TabsGroup.epicTasks ||
                      part == TabsGroup.pages && pageTasks.isNotEmpty
                  ? null
                  : () => onClose(path),
            ),
        ],
      );
    }

    // The pages and the files not grouped, in their order on the bar.
    final strip = [
      for (final path in loose)
        if (!fit.grouped.contains(partOf(path))) path,
    ];
    List<Widget> part(TabsGroup part) => fit.grouped.contains(part)
        ? [group(part)]
        : [for (final path in parts[part]!) tab(path, part)];
    // What does not fit even cut to the least is clipped at the right, no
    // stripes over it.
    return ClipRect(
      child: OverflowBox(
        alignment: Alignment.centerLeft,
        minWidth: 0,
        maxWidth: double.infinity,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ...part(TabsGroup.epics),
            ...part(TabsGroup.epicTasks),
            ...part(TabsGroup.tasks),
            if (closable)
              const SizedBox(
                key: ValueKey('file-tabs-apart'),
                width: FileTabsBar.apart,
              ),
            ...part(TabsGroup.done),
            if (fit.grouped.contains(TabsGroup.pages)) group(TabsGroup.pages),
            if (strip.isNotEmpty)
              // The files' tabs are carried along the bar by the mouse,
              // the others making room: the owner's word of 2026-11-12,
              // «сделать перенос вкладов файлов». The console's and
              // History's stay where they are, and so do the tasks held
              // and done. The pages of tasks ungrouped stand among the
              // files.
              ReorderableList(
                key: const ValueKey('file-tabs-files-strip'),
                scrollDirection: Axis.horizontal,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: strip.length,
                onReorderItem: (from, to) => _move(strip, from, to),
                proxyDecorator: (child, index, animation) => Material(
                  color: scheme.surfaceContainer,
                  elevation: 2,
                  child: child,
                ),
                itemBuilder: (context, index) {
                  final path = strip[index];
                  return ReorderableDragStartListener(
                    key: ValueKey(path),
                    index: index,
                    child: tab(path, partOf(path)),
                  );
                },
              ),
            if (fit.grouped.contains(TabsGroup.files)) group(TabsGroup.files),
          ],
        ),
      ),
    );
  }

  /// The file at [from] of those carried, [loose], let go at [to] of them,
  /// told as its place among all the files once it is taken out: the tasks
  /// held and done keep theirs.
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

/// A file's tab: its name and a close, and a menu on the right button. A
/// task the session holds has no close, and its stage after its name.
class _FileTab extends StatefulWidget {
  const _FileTab({
    required this.path,
    this.colours,
    required this.label,
    this.longest,
    required this.shown,
    this.held = false,
    this.bare = false,
    this.fleeting = false,
    required this.onShow,
    required this.onClose,
    required this.onEdit,
    required this.onReveal,
    this.relativeOf,
    this.home,
  });

  final String path;

  /// The colours it wears: a tracker's tab's; none for a file.
  final DrawerLineColours? colours;

  /// Its name: a file's, a tracker tab's ([trackerTabLabel]) or, for a
  /// task held, «Задача».
  final String label;

  /// The widest [label] stands, in points, cut with «…»; null for whole.
  final double? longest;
  final bool shown;
  final bool held;

  /// A task held, named «Task» alone, with no tooltip (task 115), or an
  /// epic held, named «Epic» (task 134); a release held keeps its name and
  /// its tooltip.
  final bool bare;
  final bool fleeting;
  final VoidCallback onShow;
  final VoidCallback onClose;
  final VoidCallback onEdit;
  final VoidCallback onReveal;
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
    // A task's tab offers the tasks' colour too (task 115).
    final colours = task
        ? drawerMenu(
            context,
            DrawerKind.taskTab,
            byDefault: trackerTaskPaint,
            close: _menu.close,
          )
        : null;
    final tab = _Tab(
      colours: widget.colours,
      label: widget.label,
      longest: widget.longest,
      shown: widget.shown,
      slanted: widget.fleeting,
      onPressed: widget.onShow,
      // Lit under the pointer, as the buttons of the To Do are: the
      // owner's word of 2026-11-11, «у кнопки закрытия сделай
      // выделение при наведении». The ink of its own InkWell goes
      // under the ground of the tab shown.
      close: widget.held ? null : _close(words, widget.onClose),
    );
    return MenuAnchor(
      controller: _menu,
      style: panelMenuStyle(theme),
      menuChildren: [
        if (onDisk) ...[
          MenuItemButton(
            style: item,
            onPressed: widget.onEdit,
            child: Text(words.menuOpenInEditor),
          ),
          MenuItemButton(
            style: item,
            onPressed: widget.onReveal,
            child: Text(words.menuRevealInFinder),
          ),
        ],
        // A task's tab has no file whose path it could give.
        if (!task)
          MenuItemButton(
            style: item,
            onPressed: () =>
                unawaited(Clipboard.setData(ClipboardData(text: path))),
            child: Text(words.menuCopyPath),
          ),
        if (!task)
          if (widget.relativeOf?.call(path) case final relative?)
            MenuItemButton(
              style: item,
              onPressed: () =>
                  unawaited(Clipboard.setData(ClipboardData(text: relative))),
              child: Text(words.menuCopyRelativePath),
            ),
        if (colours != null) ...[
          if (onDisk) panelMenuDivider(theme),
          ...colours,
        ],
      ],
      child: Listener(
        onPointerDown: (event) {
          // The archive's and a new item's tab have nothing to offer but
          // the tasks' colour.
          if (event.buttons == kSecondaryMouseButton &&
              (onDisk || colours != null)) {
            _menu.open(position: event.localPosition);
          }
        },
        // A task held has no tooltip: «тултип не надо» (task 115).
        child: widget.bare
            ? tab
            : Tooltip(
                message: task
                    ? widget.label
                    : switch (widget.home) {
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
Widget _close(AppLocalizations words, VoidCallback onPressed) => HoverGround(
  child: BlockAction.sign(
    sign: const AgentMark(AgentSign.cross, size: 10),
    tooltip: words.fileTabClose,
    onPressed: onPressed,
  ),
);

/// A tab in a group's list.
final class _GroupRow {
  const _GroupRow({
    required this.path,
    required this.name,
    this.stage,
    required this.shown,
    required this.fleeting,
    required this.onShow,
    this.onClose,
  });

  final String path;
  final String name;

  /// A task held's stage, at the row's right.
  final String? stage;
  final bool shown;
  final bool fleeting;
  final VoidCallback onShow;

  /// The row's close; none for a task held.
  final VoidCallback? onClose;
}

/// A part of the bar standing as one tab ([TabsFit.grouped]): its name and
/// count, and the tab shown among its own after them. The pointer on it, or
/// a press, opens the list of its tabs under it, which closes once the
/// pointer has left both: «предлагаю при нехватке места объединять их
/// отдельной вкладкой файлы, при наведении на которую показывать список
/// файлов» (the owner's task 74, 2026-12-03).
class _GroupTab extends StatefulWidget {
  const _GroupTab({
    super.key,
    this.colours,
    required this.lead,
    required this.label,
    this.longest,
    required this.shown,
    required this.rows,
  });

  /// The colours it wears: the tasks' groups' a tracker task's; none for
  /// the files'.
  final DrawerLineColours? colours;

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
        colours: widget.colours,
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

/// The list of a group's tabs: each by its name, slanted while fleeting,
/// the one shown on the console's ground; a task held with its stage, the
/// others with a close.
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
                    onTap: () => onShow(row),
                    child: Container(
                      height: FileTabsBar.height,
                      color: row.shown ? ground : null,
                      padding: EdgeInsets.only(
                        left: _Tab.padding,
                        right: row.onClose == null ? _Tab.padding : 4,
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
                          if (row.stage case final stage?) ...[
                            const SizedBox(width: _Tab.padding),
                            Text(
                              stage,
                              style: style?.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                          if (row.onClose case final close?) ...[
                            const SizedBox(width: 8),
                            _close(words, close),
                          ],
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

  /// The widest a task's `#N Title` stands, in points: cut there, whole in
  /// the tab's tooltip. A file's name stands whole while there is room.
  static const longestTask = 240.0;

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
  /// console's, History's ([FileTabsBar.conversation]) or a tracker's tab's;
  /// none, the bar's plain.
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
            // «в табе при открытии задачи надо как-то разумно сокращать
            // выводимый текст» (the owner, 2026-11-28): a task's name cut
            // with «…», whole in the tab's tooltip.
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
            if (close case final close?) ...[const SizedBox(width: 4), close],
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
