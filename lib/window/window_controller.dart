import 'dart:async';

import 'package:flutter/foundation.dart';

import '../app/dashboard_section.dart';
import '../changes/picture_view.dart';
import '../console/drawer_colour.dart';
import '../console/offers_place.dart';
import '../console/session_heading.dart';
import '../core/model/held_view.dart';
import '../core/model/project_queue.dart';
import '../core/model/settings.dart';
import '../core/model/sign_style.dart';
import '../core/model/window_values.dart';
import '../markdown/md_doc.dart';
import '../marks/mark_mode.dart';
import '../panel/block_arrangement.dart';
import '../panel/blocks/section_colours.dart';
import '../tracker/tracker_filter.dart' show TrackerEpicGroup, TrackerShelf;
import '../tracker/tracker_model.dart' show TrackerDatePeriod, TrackerTypeKey;
import 'own_panel.dart';
import 'panel_tab.dart';
import 'window_layout.dart';
import 'window_settings.dart';

/// Where the layout is kept between launches: the app's defaults through the
/// host in the app, a list in a case.
abstract interface class WindowMemory {
  Future<String?> read();
  Future<void> write(String layout);
}

/// Holds the window's layout, tells the window when it changes, and writes it
/// down.
///
/// Every change is written whole: one key, one string, and the last write is
/// the layout. A write the memory refuses costs the next launch that change and
/// nothing now — the press already moved the block. A memory that could not
/// be read is not written at all in that run: it may still be there.
///
/// The settings among it live in the settings file too (task 561): a press on
/// one marks it owed there in the same write ([WindowLayout.settingsOwed]),
/// and `WindowSettingsSync` takes it on.
final class WindowController extends ChangeNotifier {
  WindowController({
    required this._memory,
    WindowLayout? layout,
    this.remembers = true,
    this._clock = DateTime.now,
  }) : _layout = layout ?? WindowLayout.initial;

  /// Read once, before the first frame, so the window comes up the way it was
  /// left. A memory that fails, or holds nothing this build can read, gives
  /// the first layout. [home] is what the folders in it are written from.
  static Future<WindowController> load(
    WindowMemory memory, {
    String home = '',
  }) async {
    String? stored;
    var remembers = true;
    try {
      stored = await memory.read();
    } catch (_) {
      remembers = false;
    }
    return WindowController(
      memory: memory,
      layout: WindowLayout.decode(stored, home: home),
      remembers: remembers,
    );
  }

  final WindowMemory _memory;
  final DateTime Function() _clock;

  /// Whether the memory was read. When it was not, the layout is nobody's
  /// choice, and nothing is written over what may still be there.
  final bool remembers;
  WindowLayout _layout;

  WindowLayout get layout => _layout;

  /// The numbers and shortcuts of the window ([WindowLayout.values]), told
  /// when they change and not with the rest of the layout.
  late final ValueListenable<WindowValues> values = watch(
    (layout) => layout.values,
  );

  /// The panel's old arrangement, taken over by the first snapshot after the
  /// owner first opens the window, and never again: once the layout is
  /// arranged — by this or by the owner — the helper's field is not read.
  void seedFrom(Settings settings) {
    if (_layout.arranged) return;
    _change(_layout.seeded(settings.compactBlocks));
  }

  /// A block carried by the mouse from the panel [from] and put down on [to],
  /// the left side for null: over or under [beside], or last there from a tab's
  /// button. See [WindowLayout.carried]; nothing is written where it stands
  /// already.
  void carryBlock(
    CompactBlockKind kind, {
    required SidePanel? from,
    required SidePanel? to,
    CompactBlockKind? beside,
    bool before = false,
  }) => _change(
    _layout.carried(kind, from: from, to: to, beside: beside, before: before),
  );

  /// A block sent last from [from] to [to] by its card or let go on the tab's
  /// button, and the tab opened, the panel unfolded, at the place the centre
  /// is; in one write. A block sent into a tab not shown would vanish with no
  /// sign of where it went, as one sent into a folded side once did. The left
  /// side, null, stands always.
  void sendBlock(
    CompactBlockKind kind, {
    required SidePanel? from,
    required SidePanel? to,
  }) {
    final next = _layout.sent(kind, from: from, to: to);
    _change(to == null ? next : next.shownTab(to));
  }

  /// A block put on [panel], the left side for null, or taken off it, by the
  /// panel's menu or the block's card (task 662).
  void setBlockOn(
    SidePanel? panel,
    CompactBlockKind kind, {
    required bool on,
  }) => _change(
    on ? _layout.withBlockOn(panel, kind) : _layout.withBlockOff(panel, kind),
  );

  void setQueueFolded(
    String project,
    String name, {
    required SidePanel? panel,
    required bool folded,
  }) => _change(
    _layout.withQueueFolded(project, name, panel: panel, folded: folded),
  );

  void setQueueColour(String project, String name, SectionHue? hue) => _press(
    WindowSetting.queueColours,
    _layout.withQueueColour(project, name, hue),
  );

  void setQueueOrder(String project, List<String> order) =>
      _change(_layout.withQueueOrder(project, order));

  /// Tells of the queues the helper has now; null from one that shows none.
  void seeQueues(List<ProjectQueue>? queues) {
    if (queues == null) return;
    final next = _layout.seeingQueues(queues);
    // Told on every word of the helper: nothing is encoded for no change.
    if (!identical(next, _layout)) _change(next);
  }

  void setChartRows(List<CompactBlockChoice> rows) =>
      _press(WindowSetting.chartRows, _layout.withChartRows(rows));

  /// The History drawer over the agents' consoles opened, closed or sized.
  void setHistoryDrawer(HistoryDrawerPlace drawer) =>
      _change(_layout.withHistoryDrawer(drawer));

  /// The History drawer over the console of the row [key] opened, closed or
  /// sized; null for the centre with no row's console.
  /// [turned] by a press that leads to the tab, shown already or not: the
  /// setting says it no more (task 565).
  void setHistoryDrawerOf(
    String? key,
    HistoryDrawerPlace drawer, {
    bool turned = false,
  }) {
    final turns = turned || drawer.full != historyDrawerOf(key).full;
    _change(
      _layout.withHistoryDrawerOf(
        key,
        // The tab a session is held on ([held]) is no word of the owner's:
        // a filter chosen there is told beside the tab the setting gives.
        turns || hasTurned(key)
            ? drawer
            : drawer.copyWith(full: _layout.historyDrawerOf(key).full),
        turned: turns,
      ),
    );
  }

  /// [WindowLayout.historyDrawerOf] as the window shows it: the session in
  /// front of the owner stays on the tab it opened on while the setting
  /// changes ([held]).
  HistoryDrawerPlace historyDrawerOf(String? key) {
    final place = _layout.historyDrawerOf(key);
    return switch (_held.value) {
      final held? when held.key == key && !hasTurned(key) => place.copyWith(
        full: held.full,
      ),
      _ => place,
    };
  }

  /// Whether the owner turned the tab of the row [key] themselves.
  bool hasTurned(String? key) => _layout.sessionPanes[key]?.historyFull != null;

  /// The session the centre shows, and the tab it stays on whatever the
  /// setting says, until the owner turns it or goes to another. Not kept: it
  /// is no word of theirs.
  ValueListenable<({String key, bool full})?> get held => _held;
  final _held = ValueNotifier<({String key, bool full})?>(null);
  String? get shownSession => _shownSession;
  String? _shownSession;

  /// The centre shows the session [key] now, or none: the [same] one by
  /// another key, or another.
  void showSession(String? key, {bool same = false}) {
    if (key == _shownSession) return;
    _shownSession = key;
    _held.value = switch (_held.value) {
      final held? when same && key != null => (key: key, full: held.full),
      _ => null,
    };
  }

  /// The session shown stays on its console till [letOpen].
  void holdConsole() => _held.value = switch (_shownSession) {
    final key? => (key: key, full: false),
    null => null,
  };

  /// The session shown opens on what the setting says.
  void letOpen() => _held.value = null;

  /// The panes of the row [from] go on as [to]'s
  /// ([WindowLayout.withPanesCarried]).
  void carryPanes(String from, String to) =>
      _change(_layout.withPanesCarried(from, to));

  /// The view of the tasks the session of the row [key] holds, at the top
  /// of its Conversation, turned by its button (task 237).
  void setHeldViewOf(String key, HeldView view) =>
      _change(_layout.withHeldViewOf(key, view));

  /// How high the plates at the top of that Conversation may stand: see
  /// [WindowLayout.headerLinesOf].
  void setHeaderLinesOf(String key, int? lines) =>
      _change(_layout.withHeaderLinesOf(key, lines));

  /// What the session of the row [key] closed folded, or open again: see
  /// [WindowLayout.isHeldDoneFolded].
  void setHeldDoneFolded(String key, {required bool folded}) =>
      _change(_layout.withHeldDoneFolded(key, folded: folded));

  /// [group] of the epic of [path] at the top of that Conversation opened
  /// or folded (task 567).
  void setHeldEpicShown(
    String key,
    TrackerEpicGroup group,
    String path, {
    required bool shown,
  }) => _change(_layout.withHeldEpicShown(key, group, path, shown: shown));

  /// The offers under the prompt of the Conversation of the row [key]
  /// opened, folded or turned to another tab (task 219).
  void setOffersOf(String key, OffersPlace place) =>
      _change(_layout.withOffersOf(key, place));

  /// «View → Animation».
  void toggleSignMotion() => _press(
    WindowSetting.signsMove,
    _layout.withSignsMove(!_layout.signsMove),
  );

  /// Whether links to merge and pull requests say how those are (task 645).
  void setReviewsShown(bool shown) =>
      _press(WindowSetting.reviewsShown, _layout.withReviewsShown(shown));

  void setSignStyle(SignStyle style) =>
      _press(WindowSetting.signStyle, _layout.withSignStyle(style));

  /// How long a send from a Conversation is held (task 317).
  void setSendDelay(Duration delay) =>
      _press(WindowSetting.sendDelay, _layout.withSendDelay(delay));

  /// Whether the journal of the owner's actions is kept (task 355).
  void setActionLog(bool on) =>
      _press(WindowSetting.actionLog, _layout.withActionLog(on));

  /// The heading over each session's words, as set in the settings.
  void setSessionHeading(SessionHeading heading) {
    final was = _copy(_layout), next = _layout.withSessionHeading(heading);
    var owed = next;
    for (final setting in WindowSetting.ofHeading) {
      if (setting.differs(was, _copy(next))) {
        owed = owed.owing(setting.key, _clock());
      }
    }
    _change(owed);
  }

  /// The editor to open folders and files with, by the scheme it answers, or
  /// nothing to be asked each time.
  void setCodeEditor(String? id) =>
      _press(WindowSetting.codeEditor, _layout.withCodeEditor(id));

  /// [font] as the family the consoles are drawn in, or nothing for the
  /// default.
  void setConsoleFont(String? font) =>
      _press(WindowSetting.consoleFont, _layout.withConsoleFont(font));

  /// [weight], 100 to 900, as the consoles' text weight, or nothing for
  /// regular.
  void setConsoleWeight(int? weight) =>
      _press(WindowSetting.consoleWeight, _layout.withConsoleWeight(weight));

  /// [weight], 100 to 900, as the consoles' bold weight, or nothing for
  /// three steps over their text weight.
  void setConsoleBold(int? weight) =>
      _press(WindowSetting.consoleBold, _layout.withConsoleBold(weight));

  /// The switch of the limits is about to be pressed, whose value the launch
  /// memory keeps: owed first, so a quit between the two writes loses nothing.
  void owePollLimits() =>
      _change(_layout.owing(WindowSetting.pollLimits.key, _clock()));

  /// What the settings file says, laid by [lay] over the layout, and the
  /// presses it now holds ([WindowLayout.paid]). Nobody's press.
  void takeSettings(
    WindowLayout Function(WindowLayout layout) lay, {
    Map<String, int> paid = const {},
  }) => _change(lay(_layout).paid(paid));

  static WindowSettingsCopy _copy(WindowLayout layout) =>
      (layout: layout, pollLimits: true);

  void _press(WindowSetting setting, WindowLayout next) {
    if (next.encode() == _layout.encode()) return;
    _change(next.owing(setting.key, _clock()));
  }

  /// The block of [kind] folded or opened on [panel], the left side for null
  /// ([WindowLayout.withBlockShut]).
  void setBlockShut(
    CompactBlockKind kind,
    SidePanel? panel, {
    required bool shut,
  }) => _change(_layout.withBlockShut(kind, panel, shut: shut));

  /// [kind] over the whole height of [tab], or of the left side for null;
  /// for no [kind], the blocks back ([WindowLayout.withTall]).
  void setTall(SidePanel? tab, CompactBlockKind? kind) =>
      _change(_layout.withTall(tab, kind));

  /// No other block tall on [panel], where [kind] stands
  /// ([WindowLayout.withRoomFor]).
  void makeRoomFor(CompactBlockKind kind, SidePanel? panel) =>
      _change(_layout.withRoomFor(kind, panel));

  /// Whether the In progress block keeps only those waiting for the owner
  /// ([WindowLayout.trackerWaitingOnly]).
  void setTrackerWaitingOnly(bool only) =>
      _change(_layout.withTrackerWaitingOnly(only));

  /// Whether [project]'s Archive block stands its rows by number rather
  /// than by the time they closed ([WindowLayout.trackerArchiveByNumber]).
  void setTrackerArchiveByNumber(String project, bool byNumber) =>
      _change(_layout.withTrackerArchiveByNumber(project, byNumber));

  /// Whether [project]'s periodic tasks on pause stand unfolded under their
  /// row ([WindowLayout.trackerRoutinePausedShown], task 325).
  void setTrackerRoutinePausedShown(String project, bool shown) =>
      _change(_layout.withTrackerRoutinePausedShown(project, shown));

  /// Whether [project]'s Releases block shows the closed releases too
  /// ([WindowLayout.trackerAllReleases]).
  void setTrackerAllReleases(String project, bool all) =>
      _change(_layout.withTrackerAllReleases(project, all));

  /// The folders [open] under the Explorer's [root], as paths from it.
  void setExplorerOpen(String root, Set<String> open) =>
      _change(_layout.withExplorerOpen(root, open));

  /// [colour] for [kind]'s handle and line, or none for its default.
  void setDrawerColour(DrawerKind kind, DrawerColour? colour) =>
      _change(_layout.withDrawerColour(kind, colour));

  /// [colour] for the block of [kind], or none for its grey.
  void setBlockColour(CompactBlockKind kind, DrawerColour? colour) =>
      _press(WindowSetting.blockColours, _layout.withBlockColour(kind, colour));

  /// The epic [epic] folded or open in the block of the tracker kept by
  /// [block] ([TrackerShelf.keyOf]).
  void setTrackerFolded(String block, int epic, {required bool folded}) =>
      _change(_layout.withTrackerFolded(block, epic, folded: folded));

  /// The page of epic [epic] of the tracker of [project] left on its tab
  /// «Conversation», or on «Tasks»: a press on the tab (task 539).
  void setTrackerEpicTalk(String project, int epic, {required bool talk}) =>
      _change(_layout.withTrackerEpicTalk(project, epic, talk: talk));

  /// The page of the project in [folder], absolute, as [change] leaves it:
  /// its tab, or how its tasks in progress stand (task 532).
  void changeProjectPage(
    String folder,
    ProjectPageLayout Function(ProjectPageLayout page) change,
  ) => _change(
    _layout.withProjectPage(folder, change(_layout.projectPageOf(folder))),
  );

  /// The [group] of the epic [epic]'s tasks in the block kept by [block]
  /// ([TrackerShelf.keyOf]) folded under its row or shown
  /// ([WindowLayout.withTrackerGroupFolded], task 245).
  void setTrackerGroupFolded(
    String block,
    TrackerEpicGroup group,
    int epic, {
    required bool folded,
  }) => _change(
    _layout.withTrackerGroupFolded(block, group, epic, folded: folded),
  );

  /// The tasks of kind [type] in the block of the tracker kept by [block]
  /// ([TrackerShelf.keyOf]) hidden or shown again
  /// ([WindowLayout.trackerHiddenTypes]); null is the tasks with no kind.
  void setTrackerTypeHidden(
    String block,
    TrackerTypeKey? type, {
    required bool hidden,
  }) => _change(_layout.withTrackerTypeHidden(block, type, hidden: hidden));

  /// The tasks of the block of the tracker kept by [block]
  /// ([TrackerShelf.keyOf]) whose day of the date field [field] falls in
  /// [period] hidden or shown again ([WindowLayout.trackerHiddenPeriods],
  /// task 425).
  void setTrackerPeriodHidden(
    String block,
    String field,
    TrackerDatePeriod period, {
    required bool hidden,
  }) => _change(
    _layout.withTrackerPeriodHidden(block, field, period, hidden: hidden),
  );

  /// The block of the tracker kept by [block] ([TrackerShelf.keyOf])
  /// standing its rows by the date field [field], or by number with none
  /// ([WindowLayout.trackerRowOrder], task 425).
  void setTrackerRowOrder(String block, String? field) =>
      _change(_layout.withTrackerRowOrder(block, field));

  /// The block of the tracker kept by [block] ([TrackerShelf.keyOf]) with
  /// every kind and every period shown ([WindowLayout.withTrackerFilterUsual]).
  void setTrackerFilterUsual(String block) =>
      _change(_layout.withTrackerFilterUsual(block));

  /// The place the centre is at: the folder of its console's project, or
  /// [noProjectPlace]. The right panel draws the tab remembered there, and the
  /// panels the blocks as they were left in the project [blocks], its main
  /// checkout ([WindowLayout.blocksPlace]), which has none of [missing]
  /// ([WindowLayout.missing]).
  /// Nothing is written: the place is the window's to say, and every memory
  /// is kept already.
  void showPlace(
    String place, {
    String? blocks,
    Set<TabNeed> missing = const {},
    ({String row, String path})? changes,
  }) {
    final next = _layout
        .atPlace(place, blocks: blocks, missing: missing)
        .atChanges(changes);
    if (identical(next, _layout)) return;
    _layout = next;
    notifyListeners();
  }

  /// A press on [tab]'s button where the centre is: see
  /// [WindowLayout.toggledTab].
  void toggleTab(SidePanel tab) => _change(_layout.toggledTab(tab));

  /// [tab] open where the centre is, the panel unfolded: see
  /// [WindowLayout.shownTab].
  void openTab(SidePanel tab) => _change(_layout.shownTab(tab));

  /// A panel of the owner's own made, called and signed as [look] says, and
  /// opened (task 663): seen in every project, or only in [onlyIn].
  void makePanel(PanelLook look, {String? onlyIn}) {
    OwnPanel panel;
    do {
      panel = OwnPanel.random();
    } while (_layout.own.containsKey(panel));
    _change(_layout.withPanelMade(panel, look, onlyIn: onlyIn));
  }

  void changePanel(OwnPanel panel, PanelLook look) =>
      _change(_layout.withPanelLook(panel, look));

  void deletePanel(OwnPanel panel) => _change(_layout.withPanelRemoved(panel));

  /// [panel] seen or hidden in the project of the centre: see
  /// [WindowLayout.withPanelShown].
  void setPanelShown(SidePanel panel, {required bool shown}) =>
      _change(_layout.withPanelShown(panel, shown: shown));

  /// The same in every project at once.
  void setPanelEverywhere(SidePanel panel, {required bool shown}) =>
      _change(_layout.withPanelEverywhere(panel, shown: shown));

  /// The button of [panel] put over or under that of [beside].
  void movePanel(
    SidePanel panel, {
    required SidePanel beside,
    required bool before,
  }) => _change(_layout.withPanelMoved(panel, beside: beside, before: before));

  /// The page in the centre, or the console of [job], the window's
  /// [terminal], the page of the tracker [item] or of the [project] over it.
  void showCentre(
    DashboardSection centre, {
    String? job,
    String? terminal,
    String? project,
  }) => _change(
    _layout.showing(centre, job: job, terminal: terminal, project: project),
  );

  /// The window's terminals as they are now, and what the centre's resumes
  /// when it is one opened for codex.
  void keepTerminals(
    List<KeptTerminal> terminals, {
    KeptThread? centreThread,
  }) => _change(_layout.withTerminals(terminals, centreThread: centreThread));

  /// [job], a launch of the window's, kept until the helper takes its mark,
  /// or let go once it has.
  void keepUnmarkedLaunch(String job, {required bool unmarked}) =>
      _change(_layout.withUnmarkedLaunch(job, unmarked: unmarked));

  /// [path] open beside the console of the row [key], and shown; opened
  /// [from] the tab of a tracker's item, or from none
  /// ([FileTabs.askedBy]).
  void openFileTab(String key, String path, {String? from}) =>
      _change(_layout.withFileOpened(key, path, from: from));

  /// The tab of changes [path] of the row [key] shown with their list in the
  /// right panel: see [WindowLayout.withChangesOpened].
  void openChangesTab(String key, String path) =>
      _change(_layout.withChangesOpened(key, path));

  /// The file [path] of the row [key] shown, or its console for null.
  void showFileTab(String key, String? path) =>
      _change(_layout.withFileShown(key, path));

  /// The file [path] of the row [key] shown as [look].
  void setFileLook(String key, String path, MdLook look) =>
      _change(_layout.withFileLook(key, path, look));

  /// The file [path] of the row [key] read from [place], its source offset
  /// at the top, or an html page's scroll at its [anchor].
  void setFilePlace(String key, String path, int place, {String? anchor}) =>
      _change(_layout.withFilePlace(key, path, place, anchor: anchor));

  /// The file [path] of the row [key] carried to [to] among its files.
  void moveFileTab(String key, String path, int to) =>
      _change(_layout.withFileMoved(key, path, to));

  /// The file [from] of the row [key] at its new path [to]; another file,
  /// not [same]: see [WindowLayout.withFileRenamed].
  void renameFileTab(String key, String from, String to, {bool same = true}) =>
      _change(_layout.withFileRenamed(key, from, to, same: same));

  /// The remarks being made in the tabs (task 647): theirs while the window
  /// lives.
  final markModes = MarkModes();

  /// The file [from] of the row [key], its folder moved, at its new path
  /// [to]: the remark being written on it goes with the tab.
  void followFileTab(String key, String from, String to) {
    markModes.move(key, from, to);
    renameFileTab(key, from, to);
  }

  /// The tracker's tab [path] moved from [from] to [to]: see
  /// [WindowLayout.withTrackerTabMoved].
  void moveTrackerTab(String from, String path, String to) =>
      _change(_layout.withTrackerTabMoved(from, path, to));

  /// The tracker's tabs [moves] names at their new paths: see
  /// [WindowLayout.withTrackerTabsRenamed] (task 426).
  void renameTrackerTabs(Map<String, String> moves) =>
      _change(_layout.withTrackerTabsRenamed(moves));

  /// The tracker's tabs of the row [from] gone to their places: see
  /// [WindowLayout.withTrackerTabsLeft]; the centre at the place of the tab
  /// [shown], when [centre] names it ([WindowLayout.showing]), in the same
  /// change (task 234, requirement 2).
  void leaveTrackerTabs(
    String from,
    Map<String, String> moves, {
    String? shown,
    ({
      DashboardSection section,
      String? job,
      String? terminal,
      String? project,
    })?
    centre,
  }) {
    var next = _layout.withTrackerTabsLeft(from, moves, shown: shown);
    if (centre case (
      :final section,
      :final job,
      :final terminal,
      :final project,
    )) {
      next = next.showing(
        section,
        job: job,
        terminal: terminal,
        project: project,
      );
    }
    _change(next);
  }

  /// The file [path] of the row [key] closed.
  void closeFileTab(String key, String path) =>
      _change(_layout.withFileClosed(key, path));

  /// The tracker's tasks each row's session holds now, pinned beside its
  /// console: see [WindowLayout.withTasksHeld]. Asked on every snapshot, so
  /// a layout with nothing to change is not even compared.
  void holdTrackerTabs(
    Map<String, List<String>> heldNow, {
    Set<String> unsure = const {},
    ItemRead? read,
  }) {
    final next = _layout.withTasksHeld(heldNow, unsure: unsure, read: read);
    if (!identical(next, _layout)) _change(next);
  }

  /// The projects where the session of each row closed items, by its key
  /// ([WindowLayout.withLeftProjects]).
  void keepLeftProjects(Map<String, Set<String>> closed) {
    var next = _layout;
    for (final MapEntry(:key, :value) in closed.entries) {
      next = next.withLeftProjects(key, value);
    }
    if (!identical(next, _layout)) _change(next);
  }

  /// Only the tabs of new tracker items [kept] says are there: see
  /// [WindowLayout.withNewItemTabsKept].
  void keepNewItemTabs(bool Function(String path) kept) {
    final next = _layout.withNewItemTabsKept(kept);
    if (!identical(next, _layout)) _change(next);
  }

  /// Only the tabs, History drawers and summaries of the rows [live] says
  /// are there. Asked on every
  /// snapshot, so a layout with nothing to drop is not even compared.
  void keepFileTabs(bool Function(String key) live) {
    final next = _layout.withFileTabsKept(live).withSessionPanesKept(live);
    if (!identical(next, _layout)) _change(next);
  }

  /// While a divider is dragged: drawn at once and written when the drag ends,
  /// rather than a write for every point the pointer passed.
  /// [column] is the width of one cell of the console's font: the side
  /// stops where the centre holds whole columns ([WindowLayout.resized]).
  void resize(
    WindowSide side,
    double width, {
    required double windowWidth,
    double? column,
  }) => _drag(
    _layout.resized(side, width, windowWidth: windowWidth, column: column),
  );

  /// Shows the changed pictures of every tab of changes as [view].
  void setPictureView(PictureView view) =>
      _change(_layout.copyWith(pictureView: view));

  void _drag(WindowLayout next) {
    if (next.encode() == _layout.encode()) return;
    _layout = next;
    notifyListeners();
  }

  void resizeEnded() => _write();

  /// The part of the layout [pick] reads, telling its listeners only when
  /// that part changes — not on every fold, drag or page of the rest.
  ///
  /// Parts are compared by `==`; the layout keeps what a change did not touch
  /// as the same object, so an untouched part stays equal. The part listens
  /// to the controller only while it has listeners of its own.
  ValueListenable<T> watch<T>(T Function(WindowLayout layout) pick) =>
      _LayoutPart(this, pick);

  /// The tracker's items the centre is at, by their tabs' paths: their rows
  /// wear the frame «here» (task 125, «Выделение» of
  /// `docs/records/2026-12-05-tracker-tab-rework-design.md`). Not kept: the
  /// window tells it as the centre changes ([showTrackerHere]).
  ValueListenable<Set<String>> get trackerHere => _trackerHere;
  final _trackerHere = ValueNotifier<Set<String>>(const {});

  /// The tracker's items the centre is at now: see [trackerHere].
  void showTrackerHere(Set<String> paths) {
    if (setEquals(paths, _trackerHere.value)) return;
    _trackerHere.value = Set.unmodifiable(paths);
  }

  /// The path of the tracker's item whose tab or page the centre shows
  /// now, of [trackerHere] the one on screen: a folded group or epic keeps
  /// its row in sight (task 245), not a task a console in the centre only
  /// holds. Null for none. Not kept: the window tells it with
  /// [trackerHere] ([showTrackerShown]).
  ValueListenable<String?> get trackerShown => _trackerShown;
  final _trackerShown = ValueNotifier<String?>(null);

  /// The tracker's item shown now: see [trackerShown].
  void showTrackerShown(String? path) => _trackerShown.value = path;

  @override
  void dispose() {
    _trackerHere.dispose();
    _trackerShown.dispose();
    _held.dispose();
    super.dispose();
  }

  void _change(WindowLayout next) {
    if (next.encode() == _layout.encode()) return;
    if (_shownSession case final key?
        when _held.value == null &&
            next.opensOnConversation != _layout.opensOnConversation) {
      _held.value = (key: key, full: _layout.opensOnConversation);
    }
    _layout = next;
    notifyListeners();
    _write();
  }

  void _write() {
    if (!remembers) return;
    unawaited(_memory.write(_layout.encode()).catchError((Object _) {}));
  }
}

final class _LayoutPart<T> extends ChangeNotifier
    implements ValueListenable<T> {
  _LayoutPart(this._window, this._pick);

  final WindowController _window;
  final T Function(WindowLayout layout) _pick;
  late T _seen;

  @override
  T get value => hasListeners ? _seen : _pick(_window.layout);

  @override
  void addListener(VoidCallback listener) {
    if (!hasListeners) {
      _seen = _pick(_window.layout);
      _window.addListener(_follow);
    }
    super.addListener(listener);
  }

  @override
  void removeListener(VoidCallback listener) {
    super.removeListener(listener);
    if (!hasListeners) _window.removeListener(_follow);
  }

  @override
  void dispose() {
    _window.removeListener(_follow);
    super.dispose();
  }

  void _follow() {
    final next = _pick(_window.layout);
    if (next == _seen) return;
    _seen = next;
    notifyListeners();
  }
}
