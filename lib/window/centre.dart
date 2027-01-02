import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart' show ValueListenable, listEquals;
import 'package:flutter/scheduler.dart' show SchedulerBinding, SchedulerPhase;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../agents/desk/run_book.dart';
import '../app/action_log.dart';
import '../app/app_controller.dart';
import '../app/app_scope.dart';
import '../app/dashboard_section.dart';
import '../app/formatting.dart';
import '../changes/line_comments_book.dart';
import '../changes/picture_view.dart';
import '../changes/task_changes.dart';
import '../changes/task_changes_book.dart';
import '../changes/task_changes_view.dart';
import '../console/bottom_memory.dart';
import '../console/chosen_ways.dart' show WordsPut, agentAtWork, chosenWays;
import '../console/console_conductor.dart';
import '../console/console_font.dart';
import '../console/console_link.dart';
import '../console/console_session.dart';
import '../console/console_view.dart';
import '../console/conversation_offers.dart' show SessionOffers;
import '../console/conversation_prompt.dart'
    show ConsoleQuestion, conversationPromptDrafts, promptDraftKey;
import '../console/conversation_view.dart' show ConversationTasks;
import '../console/drawer_colour.dart';
import '../console/drawer_menu.dart';
import '../console/held_sends.dart' show heldSends;
import '../console/held_view_tabs.dart';
import '../console/offers_place.dart';
import '../console/prompt_mark_place.dart';
import '../console/session_words.dart' show HeldTasks;
import '../console/shell_terminal.dart';
import '../console/shell_view.dart';
import '../core/ipc/helper_client.dart';
import '../core/model/agent_session.dart';
import '../core/model/codex_question.dart';
import '../core/model/conversation.dart' show ConversationEntry, HistoryFilter;
import '../core/model/held_view.dart';
import '../core/model/window_values.dart';
import '../core/native/native_control.dart';
import '../dashboard/alerts/alerts_page.dart';
import '../dashboard/overview/overview_page.dart';
import '../dashboard/project/project_page.dart';
import '../dashboard/project/project_short_name.dart';
import '../dashboard/project/project_tracker_cards.dart';
import '../dashboard/settings/settings_page.dart';
import '../highlight/code_tones.dart' show codeLanguageOfPath;
import '../highlight/tla_symbols.dart' show codeHasSymbols;
import '../l10n/app_localizations.dart';
import '../launch/launch_controller.dart';
import '../launch/new_session_rules.dart'
    show NewSessionInFolder, absoluteFolder;
import '../markdown/md_doc.dart';
import '../markdown/md_grid_view.dart' show MdTaskFolder;
import '../markdown/md_view.dart';
import '../marks/mark_place.dart';
import '../panel/blocks/agent_marks.dart';
import '../panel/blocks/agents_block.dart' show panelLabel;
import '../panel/panel_host.dart';
import '../project/file_base.dart';
import '../project/watched_file.dart';
import '../project/worktree_list.dart' show RepoPages;
import '../shared/window_measure.dart';
import '../tracker/tracker_analytics_view.dart';
import '../tracker/tracker_answer.dart' show TrackerAnswerTyped;
import '../tracker/tracker_board.dart';
import '../tracker/tracker_book.dart';
import '../tracker/tracker_comments_first.dart';
import '../tracker/tracker_done.dart' show TrackerDone, trackerDoneLately;
import '../tracker/tracker_epic_tasks.dart'
    show TrackerPlatesKept, trackerListShown, trackerPlatesShown;
import '../tracker/tracker_filter.dart' show TrackerEpicGroup;
import '../tracker/tracker_mark_place.dart';
import '../tracker/tracker_model.dart';
import '../tracker/tracker_new_view.dart';
import '../tracker/tracker_numbers.dart'
    show TrackerKnownNumbers, trackerKnownNumbers;
import '../tracker/tracker_offers.dart'
    show trackerRefusalReason, trackerRefusalSaid;
import '../tracker/tracker_page_shown.dart';
import '../tracker/tracker_row_entries.dart'
    show
        TrackerArchivedTaskEntry,
        TrackerEpicTaskEntry,
        trackerSessionPlaces,
        trackerWorkingItems;
import '../tracker/tracker_rows.dart' show TrackerHeldCards;
import '../tracker/tracker_scope.dart';
import '../tracker/tracker_session_offers.dart';
import '../tracker/tracker_sessions.dart'
    show trackerHeardLive, trackerRecipient;
import '../tracker/tracker_stage_actions.dart'
    show trackerStageActions, trackerStageNameOf;
import '../tracker/tracker_task_view.dart';
import '../tracker/tracker_working_view.dart';
import 'codex_answers.dart';
import 'consent_plaque.dart';
import 'consent_request.dart';
import 'console_width.dart';
import 'file_tabs_bar.dart';
import 'history_drawer.dart';
import 'html_page_view.dart';
import 'image_file_view.dart';
import 'quit_plaque.dart';
import 'session_decisions.dart' show sessionOffersOf;
import 'session_end_place.dart';
import 'session_ender.dart';
import 'shown_project.dart';
import 'tab_act.dart';
import 'tab_marks.dart';
import 'tracker_held_tabs.dart'
    show
        TrackerClosedTask,
        TrackerLetGoTask,
        rowTabsKey,
        trackerHolderTabs,
        trackerPlaceOf,
        trackerTasksHeldBefore;
import 'window_controller.dart';
import 'window_layout.dart';
import 'window_tracker_sessions.dart' show trackerSteps, windowSessionsKnown;

/// What the centre goes back to from a tab closed: [here], another tab of
/// the same place, and [show] shows it.
typedef CentreWayBack = ({bool here, void Function() show});

/// The centre of the window: the page the owner opened, or the console of a
/// background job over it, under the notices that have to be read before any
/// number on it.
///
/// Which page is the controller's to say: a block pressed on a side, the
/// «View» menu and a banner all open a section through it,
/// and the centre follows. The rail that chose the page in the dashboard
/// window is gone — the window's sides are where the owner presses. Which
/// console is the conductor's: the controller says only that the centre
/// holds one.
///
/// Over every page, under the notices, the owner's question about a command
/// an agent asked to run: over any page, so a request never hides behind the
/// settings he happens to have open.
///
/// Over a session's console, the files the owner opened beside it, as tabs:
/// a markdown path Command-clicked in it opens here rather than in another
/// app. See `docs/records/2026-11-10-md-viewer-design.md`.
class CentrePages extends StatefulWidget {
  const CentrePages({
    super.key,
    required this.controller,
    required this.window,
    required this.conductor,
    required this.links,
    required this.bottoms,
    required this.shownProject,
    required this.watchedFiles,
    this.tracker,
    required this.launches,
    required this.chooseFolder,
    required this.host,
    this.windowInSight,
    this.quitAsking,
    this.onQuitGo,
    this.bases,
    this.ender,
    this.wayBack,
  });

  /// Where closing the tab [path] of the row [key], a tracker's item the
  /// centre shows, goes back to: what was on the screen before it, by the
  /// window's stack of Control-Tab (task 637). Asked before the tab closes,
  /// and shown once it has. Null for nowhere, and none in a case without a
  /// window.
  final CentreWayBack? Function(String key, String path)? wayBack;

  /// Which sessions have finished, for the owner to be asked under their
  /// Conversation whether to end them (task 583); none, none are.
  final SessionEnder? ender;

  final AppController controller;
  final WindowController window;
  final ConsoleConductor conductor;
  final ConsoleLinks links;

  /// How each agent's bottom terminal was left.
  final BottomMemory bottoms;

  /// The window's task files: told the project of what the centre shows.
  final ShownProject shownProject;

  /// The files the centre shows, followed while it does.
  final WatchedFiles watchedFiles;

  /// The bases of the files shown, their text in their last commit, for
  /// the look of changes ([MdLook.changes]); the centre's own when null.
  final FileBases? bases;

  /// The window's task trackers, whose tasks open in tabs beside the
  /// console ([TrackerTaskView]); none, such a tab shows nothing.
  final TrackerBook? tracker;

  /// The logins of the settings, and how they ask for a login's folder.
  final LaunchController launches;
  final FolderChooser chooseFolder;

  /// What a press on the consent plaque opens its session through: the
  /// window's, as a press on the session's row.
  final PanelHost host;

  /// Whether the window is in the owner's sight, for the consent plaque; in
  /// sight when nothing says.
  final ValueListenable<bool>? windowInSight;

  /// The quit's question while it waits for the owner, its plaque over
  /// everything else in the centre; and what a press on one of its places
  /// does. See [QuitPlaque].
  final QuitAsking? quitAsking;
  final void Function(QuitPlace place)? onQuitGo;

  @override
  State<CentrePages> createState() => _CentrePagesState();
}

class _CentrePagesState extends State<CentrePages> {
  AppController get controller => widget.controller;
  ConsoleConductor get conductor => widget.conductor;

  /// The files open beside each row's console.
  late ValueListenable<Map<String, FileTabs>> _tabs;

  /// The pages of the open html tabs, which live while their tabs are open
  /// (task 394).
  final _htmlPages = HtmlPages();

  /// The History drawer as the window keeps it; the shown row's is
  /// [WindowLayout.historyDrawerOf].
  late ValueListenable<HistoryDrawerPlace> _drawer;

  /// Each row's own panes, its History drawer among them
  /// ([WindowLayout.historyDrawerOf]).
  late ValueListenable<Map<String, SessionPanes>> _panes;

  /// The colours the owner chose for the drawers' handles, the window's.
  late ValueListenable<Map<DrawerKind, DrawerColour>> _drawerColours;

  /// The epics whose page was left on its conversation, by project
  /// ([WindowLayout.trackerEpicTalkOf], task 539).
  late ValueListenable<Map<String, Set<int>>> _epicTalks;
  late ValueListenable<Map<String, ProjectPageLayout>> _projectPages;
  late ValueListenable<bool> _changesListed;
  late ValueListenable<PictureView> _pictureView;

  /// Around the console, the terminal or the page: what had the keys in it
  /// when a file was shown over it has them again when it comes back.
  final _consoleArea = FocusNode(canRequestFocus: false, skipTraversal: true);
  FocusNode? _hadKeys;
  String? _wasShown;

  /// Asks History's drawer which of its own takes the keys back.
  final _historyKeys = HistoryKeys();

  /// The row's key the centre showed last: the console shown in its place
  /// takes the keys the one before had ([ConsoleView.takesKeys]).
  String? _keysAt;

  /// The session's row the centre showed last, by the row's key, and the
  /// time of the helper's list it was in: what stands for it while the
  /// helper has lost it for a while ([_centreRow]).
  ({String key, AgentSession row, DateTime at})? _lastRow;

  /// Where each file was read, a source offset at the top, by its path: a
  /// tab shown again opens there, not at its start. The owner's words of
  /// 2026-11-11: «сейчас не сохраняется позиция файла, после того, как
  /// я ухожу и возвращаюсь», then «да, помни через рестарт». Written to the
  /// layout ([FileTabs.places]) once the scrolling stops, [_placeWait]
  /// after, so a restart opens there too. An html file's source is kept
  /// here alone: the layout has its page's scroll. The lines from it to the
  /// top, as in the middle of a tall picture (task 517), live with the
  /// window ([MarkdownView.placeLines]).
  final _places = <String, ({int place, int lines})>{};

  /// Where the remarks on the places of the file [path] go, shown in the tabs
  /// [tabs] of the row [key] (task 647): the tracker's item it was opened
  /// from, else the session beside it. Null for a file that takes none, and
  /// with neither.
  ({String project, TrackerRef? ref, String? draft})? _marksOf(
    String? key,
    FileTabs? tabs,
    String? path,
  ) {
    if (key == null || tabs == null || path == null) return null;
    if (isTrackerTab(path)) return null;
    // A page's are written on the page, not on its source nor its changes.
    final page =
        consoleLinkIsTabPage(path) &&
        !tabs.sources.contains(path) &&
        !(tabs.changes.contains(path) && _shownChanges.value?.path == path);
    if (!page && !consoleLinkIsImage(path)) return null;
    final asked = switch (tabs.askedBy[path]) {
      final item? => trackerTabOf(item),
      null => null,
    };
    if (asked != null && widget.tracker != null) {
      return (project: asked.project, ref: asked.ref, draft: null);
    }
    final row = _centreRow(key);
    if (row == null) return null;
    return (
      project: '',
      ref: null,
      draft: conversationPromptDrafts.keyNow(promptDraftKey(row)),
    );
  }

  /// The place [_marksOf] the tab [path] names.
  MarkPlace? _markPlace(String? key, FileTabs? tabs, String? path) =>
      switch (_marksOf(key, tabs, path)) {
        (:final project, :final ref?, draft: _) => TrackerMarkPlace(
          widget.tracker!,
          project,
          ref,
        ),
        (project: _, ref: null, draft: _?) => PromptMarkPlace(
          _centreRow(key!)!,
          conductor.promptDrafts,
        ),
        _ => null,
      };

  /// How each picture was zoomed and moved, by its path, while the window
  /// lives: a tab shown again opens it there, not fitted anew. Task 24 of
  /// the tracker: «при переходе с вкладки на вкладку сейчас теряется масштаб
  /// и позиция картинок». None for one fitted.
  final _pictureZooms = <String, Matrix4>{};

  /// Where each session's History drawer was left scrolled up, while the
  /// window lives; none for one at its end.
  final _drawerPlaces = <String, int>{};

  /// The line a link named in the file it opened, or the heading it named
  /// by its section (`notes.md#раздел`, task 406), by the row's key and the
  /// path, until the file's view has gone there; numbered, so that the same
  /// line asked again goes there again. One of [line] and [anchor].
  ({String key, String path, int? line, String? anchor, int number})? _jump;
  var _jumps = 0;

  /// Told each time the owner asks for a tab to be shown, for the bar to
  /// bring it into sight even when it was shown already
  /// ([FileTabsBar.reveals]).
  final _reveals = _Asks();

  /// The places not yet written to the layout, by row and path: a Markdown
  /// file's ([_places]), and an html page's scroll with its anchor.
  final _unwritten = <(String, String), ({int place, String? anchor})>{};
  Timer? _placeTimer;
  static const _placeWait = Duration(milliseconds: 500);

  /// [AppController.pageAsks] as last taken.
  late int _pageAsks;

  /// The key the files went by ([centreFilesKey]) when the controller or
  /// the conductor last spoke.
  String? _filesKey;

  /// The bases of the files shown ([CentrePages.bases]).
  late final FileBases _bases = widget.bases ?? (_ownBases = FileBases());
  FileBases? _ownBases;

  /// The text file shown, held here too, and its base when the file has
  /// changes against it: the tabs' switch and the file's view read it, the
  /// centre built anew for neither.
  String? _followed;
  WatchedFile? _followedDocument;
  final _shownChanges = ValueNotifier<({String path, String base})?>(null);

  /// Follows the text file [path] shown, or none: its document and its
  /// base, the base of no other file kept.
  void _follow(String? path) {
    if (path == _followed) return;
    _followedDocument?.removeListener(_recount);
    if (_followed case final old?) widget.watchedFiles.release(old);
    _followed = path;
    _followedDocument = path == null
        ? null
        : (widget.watchedFiles.hold(path)..addListener(_recount));
    _bases.keep([?path]);
    _recount();
  }

  /// Whether the file shown has changes: its base read, and not its text.
  /// A file gone, or not UTF-8, has none to show.
  void _recount() {
    final path = _followed, document = _followedDocument;
    ({String path, String base})? changes;
    if (path != null &&
        document != null &&
        document.state == WatchedFileState.ready) {
      final base = _bases.of(path)?.text;
      if (base != null && base != document.text) {
        changes = (path: path, base: base);
      }
    }
    if (_shownChanges.value != changes) _shownChanges.value = changes;
  }

  @override
  void initState() {
    super.initState();
    _bases.addListener(_recount);
    _holdLinks(widget.links);
    _htmlPages.listen(
      open: (address) => unawaited(widget.links.openFromPage(address)),
      // The page tells it at most every 300 ms while it scrolls.
      place: _pagePlaced,
    );
    _htmlPages.engine?.addListener(_pagesAnswered);
    // saqlume-page may have answered before the centre was built: a start
    // without Qt WebEngine closes the tabs read back from the layout, and
    // opens no browser the owner did not ask for.
    if (_htmlPages.engine != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _pagesAnswered(browse: false);
      });
    }
    _watchTabs();
    _offersBook = widget.tracker?..addListener(_forgetDoneOffers);
    _forgetDoneOffers(building: true);
    _pageAsks = widget.controller.pageAsks;
    _filesKey = centreFilesKey(controller, conductor);
    widget.controller.addListener(_controllerSpoke);
    widget.conductor.addListener(_filesKeyMoved);
  }

  @override
  void didUpdateWidget(CentrePages old) {
    super.didUpdateWidget(old);
    if (!identical(old.links, widget.links)) {
      _letLinksGo(old.links);
      _holdLinks(widget.links);
    }
    if (!identical(old.window, widget.window)) {
      _tabs.removeListener(_tabsChanged);
      _watchTabs();
    }
    if (!identical(old.watchedFiles, widget.watchedFiles) &&
        _followed != null) {
      // The file shown is held in the book it came from.
      _followedDocument?.removeListener(_recount);
      old.watchedFiles.release(_followed!);
      _followed = null;
      _followedDocument = null;
    }
    if (!identical(old.tracker, widget.tracker)) {
      _offersBook?.removeListener(_forgetDoneOffers);
      _offersBook = widget.tracker?..addListener(_forgetDoneOffers);
    }
    if (!identical(old.window, widget.window) ||
        !identical(old.tracker, widget.tracker)) {
      _forgetDoneOffers(building: true);
    }
    if (!identical(old.controller, widget.controller)) {
      old.controller.removeListener(_controllerSpoke);
      _pageAsks = widget.controller.pageAsks;
      widget.controller.addListener(_controllerSpoke);
    }
    if (!identical(old.conductor, widget.conductor)) {
      old.conductor.removeListener(_filesKeyMoved);
      widget.conductor.addListener(_filesKeyMoved);
    }
    // Taken without a word: telling the block here would rebuild it in the
    // middle of a build.
    _filesKey = centreFilesKey(controller, conductor);
  }

  @override
  void dispose() {
    _writePlaces();
    _bases.removeListener(_recount);
    _followedDocument?.removeListener(_recount);
    if (_followed case final path?) widget.watchedFiles.release(path);
    _ownBases?.dispose();
    _shownChanges.dispose();
    _letLinksGo(widget.links);
    _htmlPages.engine?.removeListener(_pagesAnswered);
    _htmlPages.dispose();
    for (final book in _commentsBooks.values) {
      book.dispose();
    }
    for (final book in _changesBooks.values) {
      book.dispose();
    }
    _tabs.removeListener(_tabsChanged);
    _offersBook?.removeListener(_forgetDoneOffers);
    widget.controller.removeListener(_controllerSpoke);
    widget.conductor.removeListener(_filesKeyMoved);
    _consoleArea.dispose();
    _reveals.dispose();
    _offerNotes?.dispose();
    super.dispose();
  }

  /// The notes of the offers the Conversations list, read from the feeds
  /// of [book]'s items ([TrackerOfferNotes]): one for the window, made anew
  /// with another book.
  TrackerOfferNotes _offerNotesOf(TrackerBook book) {
    final notes = _offerNotes;
    if (notes != null && identical(_offerNotesBook, book)) return notes;
    notes?.dispose();
    _offerNotesBook = book;
    return _offerNotes = TrackerOfferNotes(book.task);
  }

  TrackerOfferNotes? _offerNotes;
  TrackerBook? _offerNotesBook;

  /// The book [_forgetDoneOffers] listens to.
  TrackerBook? _offersBook;

  /// The forgetting of [_forgetDoneOffers] waits for the frame.
  var _forgettingOffers = false;

  /// Forgets the offers kept open or on a tab of each session none of whose
  /// are left in the lists read ([_doneOffers]): «Н-А», «после последнего
  /// решения запомненное "раскрыто" сбрасывается, новые предложения придут
  /// свёрнутой строкой» (the owner, 2026-12-10). Here, for every session,
  /// and not only in the block under the prompt shown: the last may be
  /// decided and the next made while the console or another session's
  /// Conversation is shown (the second review of task 219). After the frame
  /// while one is built, if it is still so then.
  void _forgetDoneOffers({bool building = false}) {
    if (_doneOffers().isEmpty) return;
    if (!building &&
        SchedulerBinding.instance.schedulerPhase !=
            SchedulerPhase.persistentCallbacks) {
      _forgetOffers();
      return;
    }
    if (_forgettingOffers) return;
    _forgettingOffers = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _forgettingOffers = false;
      if (mounted) _forgetOffers();
    });
  }

  void _forgetOffers() {
    for (final key in _doneOffers()) {
      widget.window.setOffersOf(key, const OffersPlace());
    }
  }

  /// The rows whose sessions keep their offers open or on a tab, none of
  /// them left in the lists read: by what stands, not by what went. A list
  /// not read yet says nothing ([trackerSessionOffersKnown], requirement
  /// 13): a window started with them kept open keeps them so till it comes.
  /// The lists alone, no feed asked for.
  List<String> _doneOffers() {
    final book = widget.tracker;
    if (book == null) return const [];
    final layout = widget.window.layout;
    bool done(String key) {
      if (layout.offersOf(key).isDefault) return false;
      final held = layout.fileTabs[key]?.held ?? const <String>[];
      // Its edits of periodic tasks count too, as the list under its prompt
      // reads them: a session that proposed one holds none (codex review
      // of task 334, round 1, finding 6).
      final rows = controller.agentRows;
      final terminals = widget.conductor.shellTerminals;
      final row = rows
          .where((row) => rowTabsKey(row, rows, terminals) == key)
          .firstOrNull;
      final folder = absoluteFolder(row?.cwd, home: widget.links.home);
      return trackerSessionOffersKnown(listOf: book.list, held: held) &&
          sessionOffersOf(
            book,
            key: key,
            held: held,
            folder: folder,
            rows: rows,
            terminals: terminals,
          ).isEmpty;
    }

    return [
      for (final key in layout.sessionPanes.keys)
        if (done(key)) key,
    ];
  }

  /// Other files in the centre, another page's or a console's the conductor
  /// has come to show: the Open Files block reads them, as nothing the panel
  /// watches need tell it. Task 77, review.
  void _filesKeyMoved() {
    final key = centreFilesKey(controller, conductor);
    if (key == _filesKey) return;
    _filesKey = key;
    widget.links.tellOpenFiles();
  }

  /// The controller spoke: the files may be another page's
  /// ([_filesKeyMoved]). A page opened for something on it, an anchor, an
  /// incident, a session to put into a section ([AppController.pageAsks]),
  /// shows the page, not the file over it, which would cover what was asked.
  /// A bare press on a page keeps its file shown, as a row's console keeps
  /// its own. Task 77, review.
  void _controllerSpoke() {
    _filesKeyMoved();
    final asks = controller.pageAsks;
    if (asks == _pageAsks) return;
    _pageAsks = asks;
    final key = _filesKey;
    if (key == null || !key.startsWith('page:')) return;
    if (_tabs.value[key]?.shown == null) return;
    widget.window.showFileTab(key, null);
  }

  void _placed(String key, String path, int place, int lines) {
    if (_jump
        case (key: final at, path: final file, line: _, anchor: _, number: _)
        when at == key && file == path) {
      _jump = null;
    }
    _places[path] = (place: place, lines: lines);
    // An html file's place in the layout is its page's scroll
    // ([_pagePlaced]): its source's lives with the window.
    if (consoleLinkIsTabPage(path)) return;
    _unwritten[(key, path)] = (place: place, anchor: null);
    _placeTimer?.cancel();
    _placeTimer = Timer(_placeWait, _writePlaces);
  }

  /// Linux: saqlume-page cannot show the pages (task 410) — no Qt WebEngine,
  /// or the program fell before its first page. Their tabs close, those
  /// restored at start too, and the page the centre shows goes to the
  /// browser, where a page went before, unless [browse] is false.
  void _pagesAnswered({bool browse = true}) {
    if (_htmlPages.engine?.value != false) return;
    final centre = centreFilesKey(controller, conductor);
    for (final MapEntry(:key, value: tabs) in {
      ...widget.window.layout.fileTabs,
    }.entries) {
      for (final path in tabs.files) {
        if (!consoleLinkIsPage(path)) continue;
        _cameFrom.remove((key, path));
        widget.window.closeFileTab(key, path);
        if (browse && key == centre && tabs.shown == path) {
          // Where its tab was to open it (task 440).
          unawaited(widget.links.browseFile(path, at: tabs.anchors[path]));
        }
      }
    }
  }

  /// The html page of [path] among the tabs of [key] read at [place], its
  /// scroll, and [anchor]: kept through a restart, as a Markdown file's
  /// place is (task 394). Its page keeps it while its tab is open.
  void _pagePlaced(String key, String path, int place, String? anchor) {
    _unwritten[(key, path)] = (place: place, anchor: anchor);
    _placeTimer?.cancel();
    _placeTimer = Timer(_placeWait, _writePlaces);
  }

  void _writePlaces() {
    _placeTimer?.cancel();
    _placeTimer = null;
    final unwritten = {..._unwritten};
    _unwritten.clear();
    for (final MapEntry(key: (key, path), value: (:place, :anchor))
        in unwritten.entries) {
      widget.window.setFilePlace(key, path, place, anchor: anchor);
    }
  }

  void _watchTabs() {
    _tabs = widget.window.watch((layout) => layout.fileTabs)
      ..addListener(_tabsChanged);
    _htmlPages.keep(_tabs.value);
    _drawer = widget.window.watch((layout) => layout.historyDrawer);
    _panes = widget.window.watch((layout) => layout.sessionPanes);
    _drawerColours = widget.window.watch((layout) => layout.drawerColours);
    _epicTalks = widget.window.watch((layout) => layout.trackerEpicTalks);
    _projectPages = widget.window.watch((layout) => layout.projectPages);
    _changesListed = widget.window.watch((layout) => layout.showsChangesList);
    _pictureView = widget.window.watch((layout) => layout.pictureView);
  }

  void _holdLinks(ConsoleLinks links) {
    links
      ..tab = _openInTab
      ..trackerItem = _openItem
      ..pressItem = _pressItem
      ..followItem = _openItemNow
      ..taskChanges = _openChanges
      ..sessionChanges = _openSessionChanges
      ..sessionChangedAfter = _sessionChangedAfter
      ..centreSession = _centreSession
      ..preview = _preview
      ..shownFile = _shownFile
      ..openFiles = _openFiles
      ..changesShown = _changesShown
      ..showOpenFile = _showOpenFile
      ..closeOpenFile = _closeOpenFile;
  }

  void _letLinksGo(ConsoleLinks links) {
    if (links.tab == _openInTab) links.tab = null;
    if (links.trackerItem == _openItem) links.trackerItem = null;
    if (links.pressItem == _pressItem) links.pressItem = null;
    if (links.followItem == _openItemNow) links.followItem = null;
    if (links.taskChanges == _openChanges) links.taskChanges = null;
    if (links.sessionChanges == _openSessionChanges) {
      links.sessionChanges = null;
    }
    if (links.sessionChangedAfter == _sessionChangedAfter) {
      links.sessionChangedAfter = null;
    }
    if (links.centreSession == _centreSession) links.centreSession = null;
    if (links.preview == _preview) links.preview = null;
    if (links.shownFile == _shownFile) links.shownFile = null;
    if (links.openFiles == _openFiles) links.openFiles = null;
    if (links.changesShown == _changesShown) links.changesShown = null;
    if (links.showOpenFile == _showOpenFile) links.showOpenFile = null;
    if (links.closeOpenFile == _closeOpenFile) links.closeOpenFile = null;
  }

  /// The files open beside the console shown, for the Open Files block.
  CentreFiles? _openFiles() {
    final key = centreFilesKey(controller, conductor);
    if (key == null) return null;
    final tabs = _tabs.value[key];
    return (
      files: tabs?.files ?? const [],
      shown: tabs?.shown,
      fleeting: _fleeting(key),
      held: tabs?.held ?? const [],
    );
  }

  /// The changes shown, for their list in the right panel.
  ChangesShown? _changesShown() {
    final key = centreFilesKey(controller, conductor);
    final tabs = key == null ? null : _tabs.value[key];
    final path = tabs?.shown;
    return path == null || !isChangesTab(path)
        ? null
        : _changesShownOn(path, tabs);
  }

  /// The changes the tab [path] of the row whose files are [of] shows: the
  /// centre and the panel read the same.
  ChangesShown _changesShownOn(String path, FileTabs? of) {
    final book = _changesBook(path, of: of);
    return (
      book: book,
      comments: _commentsBook(path, book),
      stageName: (stage) => switch (trackerChangesTabOf(path)) {
        final task? => _stageOf(task, stage),
        null => stage,
      },
      onTask: (number) {
        final project = book.changes?.project;
        if (project != null) _openChanges(project, number);
      },
    );
  }

  /// A press on an open file in the Open Files block: as on its tab.
  void _showOpenFile(String path) {
    final key = centreFilesKey(controller, conductor);
    if (key != null) _pressTab(key, path);
  }

  /// The close of an open file in the Open Files block: as its tab's.
  void _closeOpenFile(String path) {
    final key = centreFilesKey(controller, conductor);
    if (key != null) _closeTab(key, path);
  }

  /// The owner closes the tab [path] of the row [key], by its close or in
  /// the Open Files block: at once, but a new tracker item's tab that
  /// holds words asks first whether to throw its draft away, and one whose
  /// item is being made stays ([trackerNewTabMayClose]).
  void _closeTab(String key, String path) {
    final tracker = widget.tracker;
    if (tracker == null || trackerNewTabClosesAtOnce(tracker, path)) {
      _closeTabNow(key, path);
      return;
    }
    unawaited(() async {
      if (!await trackerNewTabMayClose(context, tracker, path)) return;
      if (mounted) _closeTabNow(key, path);
    }());
  }

  /// Closes the tab [path] of the row [key]. A tracker's item shown goes
  /// back to what was on the screen before it ([CentrePages.wayBack], task
  /// 637), and the place it leaves for another, or with nothing to go back
  /// to, shows a neighbour of the tab ([_showNeighbour]), as after a file or
  /// a task's changes.
  void _closeTabNow(String key, String path) {
    final before = widget.window.layout.fileTabs[key];
    final shown = before != null && before.shown == path;
    final back = shown && isTrackerTab(path) && !isChangesTab(path)
        ? widget.wayBack?.call(key, path)
        : null;
    widget.window.closeFileTab(key, path);
    if (!shown) return;
    if (back == null || !back.here) _showNeighbour(key, path, before);
    back?.show();
  }

  /// After the tab [path] of the row [key], shown among [before], closed: its
  /// neighbour on the left as the bar stands ([FileTabsBar.orderOf]: the
  /// epics first, whatever order they were taken in). The first tab after
  /// the items held, which stand beside the console, leaves the console
  /// (task 507). With none on its left, a file leaves the console, and a
  /// tracker's tab the row's Conversation (task 238, requirement 8:
  /// «Показывается соседняя слева, а если её нет — Беседа»), or on a
  /// project's page the tab of its own shown last (task 623).
  void _showNeighbour(String key, String path, FileTabs before) {
    final order = FileTabsBar.orderOf(before, widget.tracker);
    final at = order.indexOf(path);
    final left = at > 0 ? order[at - 1] : null;
    final held = before.heldOpen;
    if (left != null) {
      final first = held.contains(left) && !held.contains(path);
      widget.window.showFileTab(key, first ? null : left);
    } else if (isTrackerTab(path) && _centreRow(key) != null) {
      _showConversation(key);
    } else {
      widget.window.showFileTab(key, null);
    }
  }

  /// A markdown file or a picture Command-clicked: a tab beside the console
  /// shown, if the centre shows a row's console, at [line] when the link
  /// names one, or at the place [at] it names after the file's name (task
  /// 406): an html page's parameters and section, a Markdown file's heading
  /// by its section; otherwise it goes the old way.
  ///
  /// [from] is the tracker's item whose page has the link
  /// ([FileTabs.askedBy]).
  bool _openInTab(String path, {int? line, String? at, String? from}) {
    final key = centreFilesKey(controller, conductor);
    if (key == null) return false;
    final page = consoleLinkIsTabPage(path);
    final section = page || at == null ? null : _sectionOf(at);
    if (line != null || section != null) {
      setState(
        () => _jump = (
          key: key,
          path: path,
          line: line,
          anchor: line == null ? section : null,
          number: ++_jumps,
        ),
      );
    }
    _open(key, path, from: from);
    if (page && at != null && isPagePlace(at)) _pageGo(key, path, at);
    return true;
  }

  /// The section of the place [at], `#…` after its parameters, as written;
  /// none when it has none.
  static String? _sectionOf(String at) {
    final mark = at.indexOf('#');
    return mark < 0 || mark == at.length - 1 ? null : at.substring(mark + 1);
  }

  /// The html page of [path] among the tabs of [key] goes to [at], a place
  /// in its file a link named (task 406): into the layout at once, past the
  /// timer, so that a page made now opens there and a restart keeps it, and
  /// a place its page told before cannot come after it; then to the page
  /// that lives, which goes there as a link inside it would.
  void _pageGo(String key, String path, String at) {
    _unwritten.remove((key, path));
    // The page, not its source or its changes: the place is to be seen.
    widget.window.setFileLook(key, path, MdLook.text);
    widget.window.setFilePlace(key, path, 0, anchor: at);
    _htmlPages.go(htmlTabKey(key, path), at);
  }

  /// A file pressed in the Explorer, beside the console shown: in a tab
  /// already open, or a fleeting one new, in the place of the fleeting tab
  /// shown, as VS Code's preview, so a run down the tree leaves no row of
  /// tabs behind. With [keep], a tab like any: a double click, or Return.
  /// False when the centre shows no row's console.
  ///
  /// With [changes], the tab shows the file's changes ([MdLook.changes]),
  /// while it has them: a press in the Changes block (the owner on
  /// 2026-12-14, «Вкладка в виде «Изменения», редактор в меню»). A fleeting
  /// tab gone on to another file leaves the look behind.
  bool _preview(String path, {required bool keep, bool changes = false}) {
    final key = centreFilesKey(controller, conductor);
    if (key == null) return false;
    final tabs = widget.window.layout.fileTabs[key];
    final shown = tabs?.shown;
    void look() {
      if (changes) widget.window.setFileLook(key, path, MdLook.changes);
    }

    if (tabs?.files.contains(path) ?? false) {
      _reveals.ask();
      if (keep && _cameFrom.remove((key, path)) != null) {
        setState(() {});
        widget.links.tellOpenFiles();
      }
      // Asked for in the Explorer: of no item now.
      widget.window.openFileTab(key, path);
      look();
      return true;
    }
    final back = shown == null ? null : _cameFrom.remove((key, shown));
    if (back != null && shown != null) {
      if (!keep) _cameFrom[(key, path)] = back;
      widget.window.renameFileTab(key, shown, path, same: false);
      look();
      return true;
    }
    _open(key, path);
    if (keep) _cameFrom.remove((key, path));
    look();
    return true;
  }

  /// The fleeting tabs, by their row and path: a file or a picture opened
  /// from a tab into a tab of its own, not left since, with the tab shown
  /// before it, or null for the console. Esc closes such a tab and goes
  /// back there; its name is slanted meanwhile. Another tab shown, or a
  /// press on its own, makes it a tab like any. The owner on 2026-11-22:
  /// «если файл был открыт из вкладки, и ещё не было перехода на другую
  /// вкладку, его можно закрыть через Esc. после этого возвращаемся на
  /// вкладку, из которой файл был открыт. это касается и картинок. можно
  /// на это время писать имя файла курсивом. если нажать на заголовок
  /// вкладки, режим отключается»; of pictures before, on 2026-11-20, «Esc
  /// должен закрывать картинку и возвращать назад».
  final _cameFrom = <(String, String), ({String? shown})>{};

  /// The fleeting tabs of the row [key]: see [_cameFrom].
  Set<String> _fleeting(String key) => {
    for (final (at, path) in _cameFrom.keys)
      if (at == key) path,
  };

  /// A press on the tracker item [number] of [project], on its row in a
  /// block or its banner ([ConsoleLinks.pressItem]; task 238, requirements
  /// 1–4). Held by the session of a row whose console is in the window — a
  /// task by its holder, an epic or a release by its lead — it shows that
  /// row's Conversation first, unless the centre shows it or the item's
  /// tab there already. Otherwise, and on that Conversation, it goes as a
  /// link does ([_openItem]): the item's tab beside the Conversation, a
  /// task of an epic no one holds beside its lead's console, or on the page
  /// of its project.
  void _pressItem(String project, TrackerRef item, {ActBy? by}) {
    // A routine's key is the owner's word: the journal names no routine.
    act(Act(OwnerAction.itemOpen, by: by, item: item.number));
    final path = trackerTabPath(project, item);
    final layout = widget.window.layout;
    final key = trackerPlaceOf(
      path,
      layout,
      widget.tracker,
      home: widget.links.home,
      away: rowsAway(controller, conductor, layout),
    );
    final held =
        !isPageTabsKey(key) &&
        (layout.fileTabs[key]?.held.contains(path) ?? false);
    if (held && !_showsConversationOrTab(key, path) && _showRow(key)) {
      _showConversation(key);
      return;
    }
    _openItemNow(project, item);
  }

  /// Whether the centre shows the row [key] on its Conversation or on the
  /// tab [path].
  bool _showsConversationOrTab(String key, String path) {
    if (centreFilesKey(controller, conductor) != key) return false;
    final shown = widget.window.layout.fileTabs[key]?.shown;
    if (shown == path) return true;
    return shown == null && widget.window.historyDrawerOf(key).full;
  }

  /// A press on a link of the item [number] of [project], which shows it at
  /// once ([_openItemNow]).
  void _openItem(String project, TrackerRef item) {
    act(Act(OwnerAction.itemOpen, item: item.number));
    _openItemNow(project, item);
  }

  /// [_openItem] of the task, epic or release [number].
  void _openNumber(String project, int number) =>
      _openItem(project, TrackerNumber(number));

  /// A tracker item shown at once on its tab, at its one place (task 125,
  /// «Страница задачи» of
  /// `docs/records/2026-12-05-tracker-tab-rework-design.md`): by its link
  /// `#N` ([ConsoleLinks.trackerItem]), as the window follows an item taken,
  /// and as a press goes past the Conversation ([_pressItem]). Beside the
  /// console of the session in the window that holds or leads it, on its
  /// tab, a tab closed there opened again; a task of an epic beside the
  /// console of the epic's lead; otherwise, and where that console cannot be
  /// shown, on the page of its project (task 623).
  void _openItemNow(String project, TrackerRef item) {
    final path = trackerTabPath(project, item);
    final layout = widget.window.layout;
    final home = widget.links.home;
    final key = trackerPlaceOf(
      path,
      layout,
      widget.tracker,
      home: home,
      away: rowsAway(controller, conductor, layout),
    );
    if (!isPageTabsKey(key) && _showRow(key)) {
      _open(key, path);
      return;
    }
    // The tab first: the page would be seen on the tab it was left on.
    final folder = formatHomePath(project, home: home);
    _open(projectPageKey(folder), path);
    controller.showProject(folder);
  }

  /// Shows the console of the row [key] in the centre: a job's, the
  /// window's terminal, or the terminal a codex conversation runs in, resumed
  /// if none does; false when there is none to show.
  bool _showRow(String key) {
    final colon = key.indexOf(':');
    if (colon < 0) return false;
    final id = key.substring(colon + 1);
    switch (key.substring(0, colon)) {
      case 'job':
        unawaited(widget.host.openConsole(id));
        return true;
      case 'terminal' when conductor.terminal(id) != null:
        widget.host.showTerminal(id);
        return true;
      case 'thread':
        final rows = controller.agentRows;
        for (final terminal in conductor.shellTerminals) {
          if (codexThreadOn(terminal, rows) == id) {
            widget.host.showTerminal(terminal.id);
            return true;
          }
        }
        final row = rows.where((row) => row.threadId == id).firstOrNull;
        final folder = absoluteFolder(row?.cwd, home: widget.links.home);
        if (folder == null) return false;
        widget.host.resumeThread(folder, id);
        return true;
    }
    return false;
  }

  /// Opens [path] in a tab of the row [key]; a tab new there, other than
  /// the tracker's own ([isTrackerTab]), is fleeting ([_cameFrom]). The tab
  /// is brought into sight on the bar though it was shown already, scrolled
  /// away since (task 577). [from] is the tracker's item whose page it was
  /// pressed on ([FileTabs.askedBy]).
  void _open(String key, String path, {String? from}) {
    _reveals.ask();
    final tabs = widget.window.layout.fileTabs[key];
    if (!isTrackerTab(path) && !(tabs?.files.contains(path) ?? false)) {
      _cameFrom[(key, path)] = (shown: tabs?.shown);
    }
    if (isChangesTab(path)) {
      widget.window.openChangesTab(key, path);
    } else {
      widget.window.openFileTab(key, path, from: from);
    }
  }

  /// A press on the tab [path] of the row [key], null for the console's:
  /// shows it, and on the tab shown, ends its fleeting.
  void _pressTab(String key, String? path) {
    if (path != null) _reveals.ask();
    if (path != null && _tabs.value[key]?.shown == path) {
      if (_cameFrom.remove((key, path)) != null) {
        setState(() {});
        widget.links.tellOpenFiles();
      }
      return;
    }
    widget.window.showFileTab(key, path);
  }

  /// Esc on the fleeting tab [path] of the row [key]: closes it and shows
  /// what was shown before it, the console or a tab still open.
  void _closeFleeting(String key, String path) {
    final back = _cameFrom.remove((key, path));
    if (back == null) return;
    act(tabAct(OwnerAction.tabClose, path, by: ActBy.key));
    widget.window.closeFileTab(key, path);
    final open = widget.window.layout.fileTabs[key]?.files ?? const [];
    final shown = back.shown;
    if (shown == null || open.contains(shown)) {
      widget.window.showFileTab(key, shown);
    }
  }

  /// Esc on the tab [path] of the row [key], while it is fleeting.
  VoidCallback? _escOn(String? key, String path) =>
      key != null && _cameFrom.containsKey((key, path))
      ? () => _closeFleeting(key, path)
      : null;

  /// The picture tab [from] of the row [key] shows [to], its neighbour in
  /// the folder, still fleeting if it was; a tab already showing [to] is
  /// shown instead, and [from] stays as a tab like any.
  void _stepPicture(String key, String from, String to) {
    // An arrow key's, the one way here.
    act(tabAct(OwnerAction.tabOpen, to, by: ActBy.key));
    final open = widget.window.layout.fileTabs[key]?.files ?? const [];
    final back = _cameFrom.remove((key, from));
    if (open.contains(to)) {
      widget.window.showFileTab(key, to);
    } else {
      if (back != null) _cameFrom[(key, to)] = back;
      widget.window.renameFileTab(key, from, to);
    }
  }

  /// A file a tracker task's tab names, beside the console of the row
  /// [key]: in a tab of its own when one shows it, in its application
  /// otherwise. [from] is that task's tab; a Conversation has none.
  void _openBeside(String key, String path, {String? from}) {
    act(Act(OwnerAction.fileOpen, place: ActOf.item, file: path));
    if (consoleLinkInTab(path)) {
      _open(key, path, from: from);
    } else {
      unawaited(widget.links.openFile(path));
    }
  }

  /// The file a tab's [path] stands for on the disk, for the editor or, as
  /// a [folder], the Finder: a tracker task's file or folder, the path
  /// itself for a file; none for a task not listed yet, and none for the
  /// archive's or a new item's tab.
  String? _onDisk(String path, {required bool folder}) {
    if (!isTrackerTab(path)) return path;
    final tracker = widget.tracker;
    final files = tracker == null ? null : trackerTabFiles(tracker, path);
    return folder ? files?.folder : files?.file;
  }

  /// What tells of [row]'s console on its job, or of codex's terminal of the
  /// window: the owner's words may stand in either.
  Listenable? _consoleOf(AgentSession row) => switch (row.jobId) {
    final job? => conductor.consoleShowing(job),
    null when row.vendor == AgentVendor.codex => _terminalShown(
      controller,
      conductor,
    )?.shell,
    null => null,
  };

  /// What History's prompt says of [row]'s console, shown under [key],
  /// asking a question where its input line was (task 411): Claude Code's
  /// console on its job, codex's terminal of the window. Not a permission,
  /// whose question History shows with its answers. None for a row the
  /// window cannot see the screen of.
  ConsoleQuestion? _question(String key, AgentSession row) {
    final job = row.jobId;
    final terminal = row.vendor == AgentVendor.codex
        ? _terminalShown(controller, conductor)
        : null;
    if (job == null && terminal == null) return null;
    bool permission() => row.state == AgentSessionState.waitingPermission;
    final tracker = widget.tracker;
    return ConsoleQuestion(
      changed: Listenable.merge([
        if (job != null) ?_consoleOn(job),
        if (terminal != null) ...[terminal.codexQuestion, terminal.shell],
        if (tracker != null) ...[tracker, controller],
      ]),
      questions: row.consoleQuestions,
      over: job == null ? null : () => _consoleOver(job),
      again: () {
        act(
          const Act(
            OwnerAction.consolePress,
            place: ActOf.conversation,
            what: ActOf.again,
          ),
        );
        if (_consoleOn(job!) case final console?) conductor.reconnect(console);
      },
      asks: () {
        // The helper read the picker itself, whatever state the row is in;
        // a console whose prompt is back has it answered, before the
        // helper's next cycle says so (task 481).
        if (row.consoleQuestions.isNotEmpty && job != null) {
          return !(conductor.consoleShowing(job)?.promptStands ?? false);
        }
        if (permission()) return false;
        if (job != null) return conductor.consoleShowing(job)?.asking ?? false;
        return terminal!.shell.commandSince != null &&
            terminal.codexQuestion.value;
      },
      waits: () =>
          (job != null &&
              (conductor.consoleShowing(job)?.holdsWords ?? false)) ||
          (tracker?.waitsAtQuestion(
                (holder) =>
                    trackerHolderTabs(
                      holder,
                      controller.agentRows,
                      conductor.shellTerminals,
                    )?.key ==
                    key,
              ) ??
              false),
      // A session up that asks its permission has no input line either.
      wakes: () =>
          job != null &&
          !permission() &&
          (conductor.consoleShowing(job)?.awaitsPrompt ?? false),
      takesBack: () =>
          job != null && (conductor.consoleShowing(job)?.holdsWaking ?? false),
      held: () => job == null
          ? const []
          : conductor.consoleShowing(job)?.heldWords ?? const [],
      open: () {
        act(
          const Act(
            OwnerAction.tabOpen,
            place: ActOf.conversation,
            what: ActOf.console,
          ),
        );
        _showConsole(key);
      },
    );
  }

  /// The console of [job], closed or not opened too: one that never opened
  /// shows nothing yet.
  ConsoleSession? _consoleOn(String job) =>
      conductor.consoleShowing(job) ??
      switch (_consoleShown(controller, conductor)) {
        final console? when console.job == job => console,
        _ => null,
      };

  ConsoleState? _consoleOver(String job) => switch (_consoleOn(job)?.state) {
    final ConsoleState state &&
        (ConsoleClosed() || ConsoleFailed() || ConsoleAttachFailed()) =>
      state,
    _ => null,
  };

  /// Sends the answers to a question of codex's [row], in the terminal of the
  /// window it runs in ([answerCodexQuestion]); none where it runs in none.
  /// Bound to that terminal: the answers held a few seconds go to it once
  /// another is shown.
  Future<bool?> Function(CodexQuestion question, List<String?> answers)?
  _answersCodex(AgentSession? row) {
    if (row == null || row.vendor != AgentVendor.codex) return null;
    final terminal = _terminalShown(controller, conductor);
    if (terminal == null || !terminal.holdsCodex(row)) return null;
    final draft = promptDraftKey(row);
    return (question, answers) => answerCodexQuestion(
      terminal,
      () => _rowNow(row.id),
      question,
      answers,
      draft: draft,
    );
  }

  AgentSession? _rowNow(String id) =>
      controller.agentRows.where((each) => each.id == id).firstOrNull;

  /// Has the answers to a question of codex's [row] that the owner took back
  /// after its card went ([codexAnswersBack]).
  bool Function(CodexQuestion question, List<String?> answers)?
  _codexAnswersBack(AgentSession? row) {
    if (row == null || row.vendor != AgentVendor.codex) return null;
    final draft = promptDraftKey(row);
    return (question, answers) =>
        codexAnswersBack(_rowNow(row.id), question, answers, draft: draft);
  }

  /// The session's row the centre shows the agent of, under [key]: codex's
  /// in a terminal shown, a job's in its console; none over a page, a
  /// launch, a terminal with no agent in it.
  ///
  /// A row the helper has lost for a while — as it reconnects — stands as
  /// it was last while [key] is shown, the agent is still there by the
  /// window's own word — a console's job, codex in a terminal opened for it
  /// ([ShellTerminal.forCodex]), whose conversation keeps the key
  /// ([ShellTerminal.threadSeen]) — and the helper's lists have missed it
  /// for less than [fileTabsPatience], as the files beside it wait. History's
  /// tab, the drawer and the plates go with no row, and their going would
  /// switch the owner to the console: «на Консоль переключает только сам
  /// пользователь» (the owner's task 74, 2026-12-03).
  AgentSession? _centreRow(String key) {
    final terminal = _terminalShown(controller, conductor);
    final console = _consoleShown(controller, conductor);
    final row = terminal != null
        ? codexRowOn(terminal, controller.agentRows)
        : console == null
        ? null
        : consoleRow(console, controller.agentRows);
    final stays = terminal != null ? terminal.forCodex : console != null;
    final at = controller.snapshot?.capturedAt;
    if (!stays || at == null) {
      _lastRow = null;
      return row;
    }
    if (row != null) {
      _lastRow = (key: key, row: row, at: at);
      return row;
    }
    return switch (_lastRow) {
      final last?
          when last.key == key && at.difference(last.at) < fileTabsPatience =>
        last.row,
      _ => null,
    };
  }

  /// The file that covers the console, or nothing.
  String? _shownFile() {
    final key = centreFilesKey(controller, conductor);
    if (key == null) return null;
    return _tabs.value[key]?.shown;
  }

  /// A file shown over the console takes the keys away from it, and the
  /// console back takes them again.
  /// The changes each tab of them shows, while the tab is open in some row
  /// (task 452), by its path.
  final _changesBooks = <String, TaskChangesBook>{};

  /// The changes the tab [path] shows, begun where the tab [of] a row was
  /// left when the window kept it.
  TaskChangesBook _changesBook(String path, {FileTabs? of}) =>
      _changesBooks[path] ??= () {
        final spot = ChangesSpot.parse(
          of?.anchors[path],
          place: of?.places[path],
        );
        if (sessionChangesTabOf(path) case final key?) {
          return TaskChangesBook(
            of: ChangesOfSession(key),
            summary: ({renames = false}) =>
                controller.sessionChanges(key, renames: renames),
            kept: () => controller.sessionChanges(key, kept: true),
            files: ({between, required offset, record}) =>
                controller.sessionChangesFiles(
                  key,
                  record: record,
                  between: between,
                  offset: offset,
                ),
            helper: controller,
            connected: () => controller.isConnected,
            // The owner wrote to it, or it took a task: a boundary more.
            mark: () => (controller.snapshot?.agentRows ?? const [])
                .where((row) => row.changesKey == key)
                .firstOrNull
                ?.changes,
            spot: spot,
            values: widget.window.values,
          );
        }
        final (:project, :number) = trackerChangesTabOf(path)!;
        return TaskChangesBook(
          of: ChangesOfTask(project, number),
          summary: ({renames = false}) =>
              controller.taskChanges(project, number, renames: renames),
          kept: () => controller.taskChanges(project, number, kept: true),
          files: ({between, required offset, record}) =>
              controller.taskChangesFiles(
                project,
                number,
                between: between,
                offset: offset,
              ),
          helper: controller,
          connected: () => controller.isConnected,
          // The task's work parted, or its tracker changed.
          mark: () => (
            controller.snapshot?.taskChanges[project],
            controller.snapshot?.trackers[project],
          ),
          spot: spot,
          values: widget.window.values,
        );
      }();

  /// The owner's comments on what each of these tabs shows (task 382).
  final _commentsBooks = <String, LineCommentsBook>{};

  /// Under which name the helper keeps what [_commentsBooks] of a session's
  /// tab are on: begun anew, its comments are others (task 453).
  final _commentsOf = <String, String>{};

  /// The packet a session's tab was opened on, till its comments are known.
  final _packetAsked = <String, SessionPacket>{};

  /// The comments on the changes [changes] the tab [path] shows; null in a
  /// window without a tracker.
  LineCommentsBook? _commentsBook(String path, TaskChangesBook changes) {
    final tracker = widget.tracker;
    if (tracker == null) return null;
    return switch (changes.of) {
      ChangesOfTask(:final project, :final number) =>
        _commentsBooks[path] ??= LineCommentsBook(
          changes: changes,
          drafts: tracker.lineDrafts(project, number),
          read: () => _readComments(tracker, project, number),
          keep: (blobs) => controller.keepChangeTexts(project, number, blobs),
          close: (comment, {required closed}) => tracker.change(
            project,
            TrackerCloseLineComment(
              number: number,
              comment: comment,
              closed: closed,
            ),
          ),
          send: (drafts, {returning}) => tracker.sendLineComments(
            project,
            number,
            only: drafts,
            returning: returning,
            words: mounted ? AppLocalizations.of(context) : null,
          ),
          reader: () => _commentsReader(tracker, project, number),
          helper: controller,
          mark: () =>
              (controller.isConnected, controller.snapshot?.trackers[project]),
          now: clock.now,
        ),
      ChangesOfSession(:final key) => _sessionComments(
        tracker,
        path,
        key,
        changes,
      ),
    };
  }

  /// [_commentsBook] of session [key]: null until its changes are read, and
  /// another once they are begun anew.
  LineCommentsBook? _sessionComments(
    TrackerBook tracker,
    String path,
    String key,
    TaskChangesBook changes,
  ) {
    final record = changes.changes?.record;
    final project = changes.changes?.project;
    if (_commentsOf[path] != record) {
      _commentsOf.remove(path);
      if (_commentsBooks.remove(path) case final before?) {
        // After the frame that takes it from its view.
        WidgetsBinding.instance.addPostFrameCallback((_) => before.dispose());
      }
    }
    if (record == null || project == null) return null;
    _commentsOf[path] = record;
    final book = _commentsBooks[path] ??= LineCommentsBook(
      changes: changes,
      drafts: tracker.sessionLineDrafts(project, key, record),
      read: () async {
        final (comments, there) = await tracker.sessionComments(key, record);
        return (comments: comments, there: there, takes: true, unread: false);
      },
      keep: (blobs) => controller.keepSessionTexts(key, record, blobs),
      close: (comment, {required closed}) =>
          controller.closeSessionComment(key, record, comment, closed: closed),
      send: (drafts, {returning}) => tracker.sendSessionComments(
        project,
        key,
        record,
        only: drafts,
        process: switch (_changedRow(key)) {
          final row? => TrackerProcess.ofRow(row.pid, row.startedAt),
          null => null,
        },
      ),
      reader: () => _sessionReader(tracker, key),
      helper: controller,
      mark: () => (
        controller.isConnected,
        _changedRow(key)?.changes,
        _sessionReader(tracker, key),
      ),
      now: clock.now,
    );
    if (_packetAsked.containsKey(path)) {
      // Not while its view is built.
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _showPacketAsked(path),
      );
    }
    return book;
  }

  /// The row of session [key]: the one its tab stands beside, for the same
  /// conversation may run in another console, else any that runs.
  AgentSession? _changedRow(String key) {
    final beside = switch (centreFilesKey(controller, conductor)) {
      final centre? => _centreRow(centre),
      null => null,
    };
    if (beside?.changesKey == key && beside?.unloaded == null) return beside;
    return controller.agentRows
        .where((row) => row.changesKey == key && row.unloaded == null)
        .firstOrNull;
  }

  /// Whom the comments on what session [key] changed reach.
  LineCommentsReader _sessionReader(TrackerBook tracker, String key) {
    final row = _changedRow(key);
    final working = row != null && agentAtWork(row);
    final types =
        row != null &&
        (tracker.sessions
                ?.consoleOf(
                  key.replaceFirst('-', ' '),
                  TrackerProcess.ofRow(row.pid, row.startedAt),
                )
                ?.types ??
            false);
    return (
      to: row == null
          ? LineCommentsTo.nobody
          : types
          ? LineCommentsTo.session
          : working
          ? LineCommentsTo.noteAtWork
          : LineCommentsTo.noteWhenWritten,
      working: working,
      stage: null,
      stages: const [],
    );
  }

  /// Shows the packet the tab [path] was opened on, once its comments are
  /// there; those of changes begun anew since have it no more.
  void _showPacketAsked(String path) {
    final book = _commentsBooks[path], record = _commentsOf[path];
    if (book == null || record == null) return;
    final asked = _packetAsked.remove(path);
    if (asked != null && asked.record == record) book.showPacket(asked.number);
  }

  /// What the tracker says of the comments on task [number], which may be in
  /// the archive.
  static Future<LineCommentsRead> _readComments(
    TrackerBook tracker,
    String project,
    int number,
  ) async {
    final ref = TrackerNumber(number);
    TrackerTask task;
    var archived = false;
    try {
      task = await tracker.task(project, ref);
    } on HelperProtocolException catch (error) {
      if (error.code != 'tracker_no_such_item') rethrow;
      task = await tracker.archivedTask(project, ref);
      archived = true;
    }
    return (
      comments: task.lineComments,
      there: task.packetsThere,
      takes:
          !archived &&
          !const {
            TrackerStatus.done,
            TrackerStatus.dropped,
            TrackerStatus.deferred,
          }.contains(task.item.status),
      unread: task.lineCommentsUnread,
    );
  }

  /// Who reads the comments on task [number] sent now, and the stages of its
  /// «Return».
  static LineCommentsReader _commentsReader(
    TrackerBook tracker,
    String project,
    int number,
  ) {
    final list = tracker.list(project);
    final item = list?.items.where((one) => one.number == number).firstOrNull;
    if (list == null || item == null) {
      return (
        to: LineCommentsTo.next,
        working: false,
        stage: null,
        stages: const [],
      );
    }
    final actions = trackerStageActions(item, list.workflow);
    return (
      to:
          trackerRecipient(
                list,
                number,
                (holder) => tracker.sessions?.live(holder) ?? false,
              ) !=
              null
          ? LineCommentsTo.session
          : LineCommentsTo.next,
      working: false,
      stage: switch (item.stage) {
        final stage? => (stage, actions.nameOf(stage)),
        null => null,
      },
      stages: [
        for (final stage in actions.returnTo) (stage, actions.nameOf(stage)),
      ],
    );
  }

  /// What task [number] of [project] changed, in a tab beside what the
  /// centre shows, on the part [at] names or on the comment [comment]:
  /// [ConsoleLinks.taskChanges].
  void _openChanges(
    String project,
    int number, {
    ChangesNear? at,
    String? comment,
  }) {
    final key = centreFilesKey(controller, conductor);
    if (key == null) return;
    final path = trackerChangesTabPath(project, number);
    if (at != null) {
      _changesBook(path, of: _tabs.value[key]).choose(at);
    }
    if (comment != null) {
      _commentsBook(
        path,
        _changesBook(path, of: _tabs.value[key]),
      )?.show(comment);
    }
    _open(key, path);
  }

  /// What the session [key] changed, in a tab beside what the centre shows,
  /// on the stretch the boundary [from] begins or on the first comment of
  /// [packet]: [ConsoleLinks.sessionChanges].
  void _openSessionChanges(String key, {int? from, SessionPacket? packet}) {
    final row = centreFilesKey(controller, conductor);
    if (row == null) return;
    final path = sessionChangesTabPath(key);
    if (from != null) {
      _changesBook(path, of: _tabs.value[row]).choose(ChangesNear.from(from));
    }
    if (packet != null) {
      _packetAsked[path] = packet;
      _showPacketAsked(path);
    }
    _open(row, path);
  }

  /// [ConsoleLinks.sessionChangedAfter].
  Future<Map<int, int>> _sessionChangedAfter(String key) async =>
      TaskChanges.fromJson(await controller.sessionChanges(key)).afterMessages;

  /// [ConsoleLinks.centreSession].
  String? _centreSession() => switch (centreFilesKey(controller, conductor)) {
    final key? => _centreRow(key)?.changesKey,
    null => null,
  };

  void _tabsChanged() {
    final open = {for (final tabs in _tabs.value.values) ...tabs.files};
    _changesBooks.removeWhere((path, book) {
      if (open.contains(path)) return false;
      final comments = _commentsBooks.remove(path);
      _commentsOf.remove(path);
      _packetAsked.remove(path);
      // After the frame that takes its view away.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        comments?.dispose();
        book.dispose();
      });
      return true;
    });
    widget.window.markModes.keep(
      (key, path) => _tabs.value[key]?.files.contains(path) ?? false,
    );
    // The pages of html tabs closed go.
    _htmlPages.keep(_tabs.value);
    // The items a session holds changed: its offers may be none now.
    _forgetDoneOffers();
    // A tab left, or closed, is fleeting no more.
    _cameFrom.removeWhere((at, _) => _tabs.value[at.$1]?.shown != at.$2);
    final shown = _shownFile();
    final was = _wasShown;
    _wasShown = shown;
    if (was == null && shown != null) {
      final keys = FocusManager.instance.primaryFocus;
      _hadKeys = keys != null && _consoleArea.descendants.contains(keys)
          ? keys
          : null;
    } else if (was != null && shown == null) {
      final keys = _hadKeys;
      _hadKeys = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        // History's drawer knows which of its own is seen: its prompt on
        // its tab, never the console unseen under it. A console first
        // built under a file — after a restart, or on a row whose file was
        // shown — never took the keys its autofocus asks for: it takes
        // them so too.
        // A page has no console to give them back to: its first field, an
        // epic's folder name, took them and stood selected whole. «при
        // открытии задачи из эпика и потом при переключении на эпик - в
        // эпике почему-то выделено название папки» (the owner, task 125).
        if (_consoleShown(controller, conductor) == null &&
            _terminalShown(controller, conductor) == null) {
          return;
        }
        if (_historyKeys.give(had: keys)) return;
        if (_consoleArea.hasFocus) return;
        _consoleArea.traversalDescendants.firstOrNull?.requestFocus();
      });
    }
  }

  /// The folder of the terminal or the console the centre shows: a file
  /// beside it reads bare paths from there, as they do.
  String? _centreFolder() =>
      _terminalShown(controller, conductor)?.folder ??
      _consoleShown(controller, conductor)?.folder;

  /// «Close» under a launch that failed or goes on (the console has ended
  /// it then): the centre goes back to what it showed before the launch. A conversation's console is shown again, not
  /// started again.
  void _closeLaunch() {
    controller.closeLaunch();
    if (controller.centreJob case final job?) conductor.open(job);
  }

  /// The tabs over the centre of the row [key]: the console's, History's
  /// beside it while the row has a session, then those of the files open
  /// beside the console. History's tab is History over the whole console
  /// ([HistoryDrawerPlace.full]): «беседу сделать отдельной вкладкой
  /// наравне с Консолью. всегда есть, не закрывается ... на Консоль
  /// переключает только сам пользователь» (the owner's task 74,
  /// 2026-12-03). A press on it shows it, the file shown let go; a press on
  /// the console's shows the console.
  Widget _fileTabs(BuildContext context, String key, FileTabs tabs) {
    final shown = tabs.shown;
    final drawer = widget.window.historyDrawerOf(key);
    // The tabs' colours the owner chose, and their menus to choose them
    // (task 115), as the drawers' under them.
    return DrawerColoursScope(
      chosen: _drawerColours.value,
      onChoose: widget.window.setDrawerColour,
      child: _fileTabsBar(context, key, tabs, drawer, shown),
    );
  }

  Widget _fileTabsBar(
    BuildContext context,
    String key,
    FileTabs tabs,
    HistoryDrawerPlace drawer,
    String? shown,
  ) {
    return ValueListenableBuilder(
      valueListenable: _shownChanges,
      builder: (context, changes, _) => TrackerSelector(
        select: (_, _) => _tabsSay(context, key, tabs, full: drawer.full),
        builder: (context, _) =>
            _fileTabsBarOf(context, key, tabs, drawer, shown, changes),
      ),
    );
  }

  /// What the bar of the tabs [tabs] says that the tabs themselves do not:
  /// whether the row has a session, the items by their numbers, fields and
  /// colours, what is in progress, and the view its button turns.
  Object _tabsSay(
    BuildContext context,
    String key,
    FileTabs tabs, {
    required bool full,
  }) {
    final tracker = widget.tracker;
    final whole = _projectShown;
    final row = _centreRow(key) != null;
    final held = row && full ? _heldOf(key) : null;
    return (
      row: row,
      marks: _marksOf(key, tabs, tabs.shown) != null,
      page: centrePageShown(controller, conductor),
      items: FileTabsBar.itemsShown(context, tabs, tracker),
      project: centreProjectShown(controller, conductor),
      tracked: whole,
      working: whole == null
          ? null
          : projectWorkingLabel(AppLocalizations.of(context)!, tracker, whole),
      view: whole == null || tracker == null
          ? held?.view
          : _tasksPage(tracker, whole).workingViewIn(WindowValues.of(context)),
      held: held != null && held.said.isNotEmpty,
    );
  }

  Widget _fileTabsBarOf(
    BuildContext context,
    String key,
    FileTabs tabs,
    HistoryDrawerPlace drawer,
    String? shown,
    ({String path, String base})? changes,
  ) {
    final row = _centreRow(key);
    return FileTabsBar(
      // Each row's own, its items' scroll too: another row's starts from
      // its own (the review of task 238, finding 2).
      key: ValueKey('file-tabs-bar:$key'),
      changes: shown != null && changes?.path == shown
          ? tabs.changes.contains(shown)
          : null,
      tabs: tabs,
      reveals: _reveals,
      page: switch (centreProjectShown(controller, conductor)) {
        // A project's page by the word of its row (task 41).
        _? => AppLocalizations.of(context)!.agentsProjectRow,
        null => centrePageShown(
          controller,
          conductor,
        )?.label(AppLocalizations.of(context)!),
      },
      pages: _projectTabs(context, key),
      pageAction:
          _projectAction(context) ??
          (row != null && drawer.full ? _heldAction(context, key) : null),
      tracker: widget.tracker,
      fleeting: _fleeting(key),
      conversation: row != null,
      conversationShown: row != null && drawer.full,
      onConversation: () => _showConversation(key),
      conversationMenu: row == null
          ? null
          : historyMenu(
              context,
              filter: drawer.filter,
              onFilter: (filter) => _showConversation(key, filter: filter),
            ),
      onShow: (path) => switch ((path, _projectShown)) {
        (final path?, _) => _pressTab(key, path),
        (null, final whole?) => _showProjectTab(
          key,
          whole,
          ProjectPageTab.project,
        ),
        (null, null) => _showConsole(key),
      },
      onMove: (path, to) => widget.window.moveFileTab(key, path, to),
      onClose: (path) => _closeTab(key, path),
      onEdit: (path) {
        final file = _onDisk(path, folder: false);
        if (file != null) unawaited(widget.links.editFile(file));
      },
      onReveal: (path) {
        final file = _onDisk(path, folder: true);
        if (file != null) unawaited(widget.links.revealFile(file));
      },
      onBrowse: (path) => unawaited(widget.links.browseFile(path)),
      relativeOf: widget.links.relativePath,
      home: widget.links.home,
      onLook: (look) {
        if (shown != null) widget.window.setFileLook(key, shown, look);
      },
      marks: _marksOf(key, tabs, shown) == null
          ? null
          : widget.window.markModes.of(key, shown!),
    );
  }

  /// The project with a tracker whose page the centre shows, by its folder,
  /// absolute: its page has tabs of its own (task 532). None otherwise, and
  /// for a project with no tracker, whose page has its first tab alone.
  String? get _projectShown {
    final whole = absoluteFolder(
      centreProjectShown(controller, conductor),
      home: widget.links.home,
    );
    final tracker = widget.tracker;
    return whole != null && tracker != null && tracker.hasFolder(whole)
        ? whole
        : null;
  }

  /// The tabs of the project's page after its first: what is in progress,
  /// with how much of it waits for the owner, and the analytics.
  List<FileTabsPage> _projectTabs(BuildContext context, String key) {
    final whole = _projectShown;
    if (whole == null) return const [];
    final words = AppLocalizations.of(context)!;
    final now = projectTabShown(widget.window.layout, widget.tracker, whole);
    return [
      for (final (tab, label, what) in [
        (
          ProjectPageTab.working,
          projectWorkingLabel(words, widget.tracker, whole),
          ActOf.working,
        ),
        (ProjectPageTab.analytics, words.projectPageAnalytics, ActOf.analytics),
      ])
        (
          key: ValueKey('file-tab-${tab.stop}'),
          label: label,
          shown: tab == now,
          what: what,
          onShow: () => _showProjectTab(key, whole, tab),
        ),
    ];
  }

  /// How the tasks of the tracker of the project in [whole] stand, on the
  /// tab «In progress» of its page and on an epic's page: kept once for the
  /// tracker, by its own folder, though the page is of a working copy (task
  /// 539). The tab shown is each folder's own.
  ProjectPageLayout _tasksPage(TrackerBook tracker, String whole) =>
      widget.window.layout.projectPageOf(tracker.list(whole)?.project ?? whole);

  void _changeTasksPage(
    TrackerBook tracker,
    String whole,
    ProjectPageLayout Function(ProjectPageLayout page) change,
  ) => widget.window.changeProjectPage(
    tracker.list(whole)?.project ?? whole,
    change,
  );

  /// What the sessions of the things of the tracker of [whole] do now.
  Map<int, String> _stepsOf(TrackerBook tracker, String whole) =>
      switch (tracker.list(whole)) {
        final list? => trackerSteps(
          list,
          controller.agentRows,
          others: tracker.lists,
        ),
        null => const {},
      };

  /// The page of the item [ref] of the tracker of [project].
  Widget _itemPage(
    TrackerBook tracker,
    String project,
    TrackerRef ref, {
    required Key key,
    required ValueChanged<String> onOpenFile,
  }) {
    // Of an epic alone: the rest has no tabs and no tasks on plates.
    final epic = switch (ref) {
      TrackerNumber(:final value) => value,
      TrackerRoutineKey() => null,
    };
    bool live() => tracker.list(project)?.itemOf(ref)?.isEpic ?? false;
    Map<int, String> steps() =>
        live() ? _stepsOf(tracker, project) : const <int, String>{};
    return ContentMeasured(
      child: Builder(
        builder: (context) => TrackerSelector(
          select: (controller, _) => (
            page: trackerItemPageShown(
              context,
              tracker,
              project,
              ref,
              _tasksPage(tracker, project),
              steps(),
            ),
            sessions: windowSessionsKnown(controller),
          ),
          builder: (context, _) => TrackerTaskView(
            key: key,
            project: project,
            ref: ref,
            book: tracker,
            links: widget.links,
            onOpenFile: onOpenFile,
            onOpenTask: (number) => _openNumber(project, number),
            epicTalk:
                epic != null &&
                widget.window.layout.trackerEpicTalkOf(project, epic),
            onEpicTalk: epic == null
                ? null
                : (talk) => widget.window.setTrackerEpicTalk(
                    project,
                    epic,
                    talk: talk,
                  ),
            tasksPage: _tasksPage(tracker, project),
            onTasksPage: (change) => _changeTasksPage(tracker, project, change),
            steps: steps(),
          ),
        ),
      ),
    );
  }

  /// Opens the page a number of an item's fields names, pressed on its
  /// plate (task 602).
  void _openFieldPage(Uri address) => unawaited(widget.links.open('$address'));

  /// The tabs of the views of the tasks in progress, on their tab.
  HeldViewTabs? _projectAction(BuildContext context) {
    final whole = _projectShown;
    final tracker = widget.tracker;
    final layout = widget.window.layout;
    if (whole == null ||
        tracker == null ||
        projectTabShown(layout, tracker, whole) != ProjectPageTab.working) {
      return null;
    }
    return HeldViewTabs(
      key: const ValueKey('project-working-view'),
      view: _tasksPage(tracker, whole).workingViewIn(WindowValues.of(context)),
      onView: (view) => _changeTasksPage(
        tracker,
        whole,
        (page) => page.copyWith(workingView: view),
      ),
    );
  }

  /// The items the session of the row [key] holds and closed, for the top of
  /// its Conversation; none without a tracker.
  _SessionHeld? _heldOf(String key) {
    final tracker = widget.tracker;
    if (tracker == null) return null;
    final window = widget.window;
    return _SessionHeld(
      tracker,
      controller,
      _tabs.value[key]?.held ?? const [],
      AppLocalizations.of(context)!,
      (path) => _open(key, path),
      key: key,
      holds: (holder) =>
          trackerHolderTabs(
            holder,
            controller.agentRows,
            conductor.shellTerminals,
          )?.key ==
          key,
      onOpenItem: _openNumber,
      steps: (project) => _stepsOf(tracker, project),
      turned: window.layout.heldViewOf(key),
      values: WindowValues.of(context),
      isShown: (group, path) => window.layout.isHeldEpicShown(key, group, path),
      onShown: (group, path, {required shown}) =>
          window.setHeldEpicShown(key, group, path, shown: shown),
      doneFolded: window.layout.isHeldDoneFolded(key),
      onDoneFold: (folded) => window.setHeldDoneFolded(key, folded: folded),
      onAddress: _openFieldPage,
      left: window.layout.sessionPanes[key]?.leftProjects ?? const {},
    );
  }

  /// The tabs of the views of the board over the Conversation of the row
  /// [key], where the tab «In progress» has its own: «так как эпиков может
  /// быть несколько, кнопка сворачивания также пусть будет в ряду вкладок,
  /// а не у эпика» (the owner, 2026-12-26, task 567). None with nothing on
  /// the board.
  HeldViewTabs? _heldAction(BuildContext context, String key) {
    final held = _heldOf(key);
    if (held == null || held.said.isEmpty) return null;
    return HeldViewTabs(
      key: const ValueKey('held-view-tabs'),
      view: held.view,
      onView: (view) => widget.window.setHeldViewOf(key, view),
    );
  }

  final _repoPages = RepoPages();

  /// [tab] of the page of the project in [whole], over no file: a press on
  /// it.
  void _showProjectTab(String key, String whole, ProjectPageTab tab) {
    widget.window.changeProjectPage(whole, (page) => page.copyWith(tab: tab));
    _pressTab(key, null);
  }

  /// History over the whole console of the row [key], its tab shown, with
  /// the entries of [filter] when one is given: from its tab and its menu
  /// there.
  void _showConversation(String key, {HistoryFilter? filter}) {
    final drawer = widget.window.historyDrawerOf(key);
    if (filter != null && filter != drawer.filter) _drawerPlaces.remove(key);
    widget.window.setHistoryDrawerOf(
      key,
      drawer.copyWith(full: true, filter: filter ?? drawer.filter),
      turned: true,
    );
    _pressTab(key, null);
  }

  /// The console of the row [key] over its History, as a press on its tab
  /// shows it: from the tab, and from the question of permission on
  /// History's page (the owner's task 195).
  void _showConsole(String key) {
    widget.window.setHistoryDrawerOf(
      key,
      widget.window.historyDrawerOf(key).copyWith(full: false),
      turned: true,
    );
    _pressTab(key, null);
  }

  /// The bottom terminals of the sessions the helper lists with a console
  /// or with codex, by the keys they go by ([BottomMemory]) while the window
  /// has one for them: those whose lines a drag shows ([ConsoleView.beside]).
  /// Those of the window's consoles alone left out the ones it had closed,
  /// all after a restart. Not one unloaded nor one the owner stopped
  /// watching: «выгруженные и неотслеживаемые не учитывай» (the owner,
  /// 2026-12-02).
  List<String> _beside() {
    final rows = controller.agentRows;
    final muted = controller.settings.mutedSessions.toSet();
    bool watched(AgentSession row) =>
        row.state != AgentSessionState.unloaded && !muted.contains(row.id);
    final threads = {
      for (final terminal in conductor.shellTerminals)
        ?codexThreadOn(terminal, rows): terminal.id,
    };
    final beside = <String>{};
    for (final row in rows.where(watched)) {
      final bottom = switch (row) {
        AgentSession(jobId: final job?) => job,
        AgentSession(vendor: AgentVendor.codex, threadId: final thread?) =>
          threads[thread],
        _ => null,
      };
      if (bottom != null) beside.add(bottom);
    }
    // A codex window whose conversation lives in it alone: by its terminal.
    for (final terminal in conductor.shellTerminals) {
      if (codexRowOn(terminal, rows) case final row?
          when conductor.hasCodex(terminal) &&
              codexThreadOn(terminal, rows) == null &&
              watched(row)) {
        beside.add(terminal.id);
      }
    }
    return beside.toList();
  }

  /// How high the owner dragged the plates over the Conversations of the
  /// sessions but [key]'s, where plates stand now: of the sessions
  /// [_beside] counts, by its rules. One never dragged has no height the
  /// window knows: it is as high as its plates.
  Iterable<int> _headersBeside(String key) {
    final rows = controller.agentRows;
    final muted = controller.settings.mutedSessions.toSet();
    final keys = {
      for (final row in rows)
        if (row.state != AgentSessionState.unloaded && !muted.contains(row.id))
          ?rowTabsKey(row, rows, conductor.shellTerminals),
    }..remove(key);
    return [
      for (final other in keys)
        if (widget.window.layout.headerLinesOf(other) case final lines?
            when _heldOf(other)?.said.isNotEmpty ?? false)
          lines,
    ];
  }

  /// The centre in two steps, each built again only when what it shows
  /// changed (#615). The frame, here, hears whole only what changes by
  /// itself, a press or a console come and gone; of the controller and the
  /// trackers' book, which speak several times a second while sessions work,
  /// it selects what stands in the centre ([_stands]). The parts in it select
  /// each its own: what they draw, the outcome of the functions they are drawn
  /// from, not what those read (`docs/architecture.md`, «Центр»).
  @override
  Widget build(BuildContext context) => AppScope.over(
    controller,
    builder: (context) => TrackerScope.over(
      widget.tracker,
      builder: (context) => ListenableBuilder(
        // The conductor too: a console let go is disposed once its viewer has
        // left, and the centre must have dropped its view of it by then.
        listenable: Listenable.merge([
          conductor,
          _tabs,
          _drawer,
          _panes,
          // A session just started comes up, and its tab with it (task 565).
          widget.window.held,
          _drawerColours,
          _epicTalks,
          _projectPages,
        ]),
        builder: (context, _) => TrackerSelector(
          select: (_, _) => _stands(),
          builder: (context, _) => _frame(context),
        ),
      ),
    ),
  );

  /// What stands in the centre: whose tabs and which page or console, and
  /// whether an agent's row stands under it.
  Object _stands() {
    final key = centreTabsKey(controller, conductor);
    final row = key == null ? null : _centreRow(key);
    return (
      key: key,
      files: centreFilesKey(controller, conductor),
      row: row != null,
      folder: absoluteFolder(row?.cwd, home: widget.links.home),
      terminal: _terminalShown(controller, conductor),
      console: _consoleShown(controller, conductor),
      project: controller.centreProject,
      // A project's page has other tabs once it has a tracker.
      tracked: _projectShown,
      section: controller.section,
      runs: controller.runs,
    );
  }

  Widget _frame(BuildContext context) {
    // The row's key, History's and its console's; the files' tabs go by
    // the page's over a page ([centreFilesKey]), and by the row's beside
    // its console.
    final key = centreTabsKey(controller, conductor);
    final files = centreFilesKey(controller, conductor);
    final tabs = files == null ? null : _tabs.value[files];
    final row = key == null ? null : _centreRow(key);
    final shown = tabs?.shown;
    _wasShown = shown;
    _follow(
      shown != null &&
              !isTrackerTab(shown) &&
              consoleLinkInTab(shown) &&
              !consoleLinkIsImage(shown)
          ? shown
          : null,
    );
    // The session's folder whole: the helper writes the owner's home `~`,
    // and the tracker's book knows a project by its path from the root.
    final folder = absoluteFolder(row?.cwd, home: widget.links.home);
    // Another session's console in place of one that had the keys takes
    // them: its autofocus gives way to whatever had them before in the
    // window, the Explorer's tree, a find bar. «при переключении сессий
    // через панель стал уходить фокус с консоли» (the owner, 2026-11-29).
    // Not on History's tab: its own prompt takes them there, the console
    // unseen under it.
    final takesKeys =
        key != _keysAt &&
        shown == null &&
        _consoleArea.hasFocus &&
        !(row != null && widget.window.historyDrawerOf(key).full);
    _keysAt = key;
    final column = Column(
      children: [
        if (widget.quitAsking case final asking?)
          ListenableBuilder(
            listenable: asking,
            builder: (context, _) => switch (asking.ask) {
              final ask? => QuitPlaque(
                ask: ask,
                onAnswer: asking.answer,
                onGo: (place) => widget.onQuitGo?.call(place),
                inSight: widget.windowInSight,
                armDelay: AppScope.select(
                  context,
                  (controller) => controller.settings.consentArmDelay,
                ),
              ),
              null => const SizedBox.shrink(),
            },
          ),
        _Notices(
          onAddress: (address) => unawaited(widget.links.open('$address')),
        ),
        if (controller.runs case final runs?)
          _ConsentRequest(
            runs: runs,
            host: widget.host,
            inSight: widget.windowInSight,
          ),
        // Always over a session's console, with its History's tab
        // ([_fileTabs]); elsewhere while files are open beside the
        // console or over a page. The conversation's tab stood here always
        // until its drawer took its place, «убери вкладку Истории» (the
        // owner, 2026-11-12), and back as History's own tab from the
        // owner's task 74 (2026-12-03). Beside a row's console the files'
        // key is the row's ([centreFilesKey]).
        if (files != null &&
            (tabs != null ||
                row != null ||
                centreProjectShown(controller, conductor) != null))
          _fileTabs(context, files, tabs ?? const FileTabs(files: [])),
        Expanded(
          key: const ValueKey('centre-body'),
          child: LayoutBuilder(
            key: const Key('centre-area'),
            builder: (context, constraints) {
              // Every layout, a page's too: a console opened while a page
              // is shown starts at the grid it will be shown at, not at
              // 80×24.
              // Under changes it keeps the width it has without them.
              final consoles = ConsoleWidth.of(context) ?? constraints.maxWidth;
              conductor.reportCentre(
                Size(consoles, constraints.maxHeight),
                style: ConsoleFont.of(context),
              );
              // In a stack always, the tabs alone laid over it or not:
              // the console keeps its place in the tree.
              return DrawerColoursScope(
                chosen: _drawerColours.value,
                onChoose: widget.window.setDrawerColour,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    IndexedStack(
                      sizing: StackFit.expand,
                      index: shown == null ? 0 : 1,
                      children: [
                        // Always here, under changes or not: the console
                        // keeps its place in the tree.
                        OverflowBox(
                          alignment: Alignment.topLeft,
                          minWidth: consoles,
                          maxWidth: consoles,
                          child: ContentMeasured(
                            // A page in a console's place, the settings or
                            // a project's, is the window's own.
                            contents:
                                _terminalShown(controller, conductor) != null ||
                                _consoleShown(controller, conductor) != null,
                            child: Focus(
                              focusNode: _consoleArea,
                              child: TrackerSelector(
                                select: (_, _) => _agentShown(key),
                                builder: (context, _) => _agent(
                                  context,
                                  key,
                                  folder,
                                  takesKeys: takesKeys,
                                ),
                              ),
                            ),
                          ),
                        ),
                        if (shown == null)
                          const SizedBox.shrink()
                        else if (trackerTabOf(shown) case final task?)
                          switch (widget.tracker) {
                            final tracker? => _taskCards(
                              tracker,
                              project: task.project,
                              tabs: files!,
                              page: _itemPage(
                                tracker,
                                task.project,
                                task.ref,
                                key: ValueKey(shown),
                                onOpenFile: (path) =>
                                    _openBeside(files, path, from: shown),
                              ),
                            ),
                            null => const SizedBox.shrink(),
                          }
                        else if (trackerNewTabOf(shown) case final made?)
                          switch (widget.tracker) {
                            final tracker? => ContentMeasured(
                              child: TrackerSelector(
                                select: (_, _) => trackerNewPageShown(
                                  tracker,
                                  made.project,
                                  shown,
                                ),
                                builder: (context, _) => TrackerNewView(
                                  key: ValueKey(shown),
                                  book: tracker,
                                  path: shown,
                                  // The tab becomes the made item's, in its
                                  // place, shown or not by then.
                                  onMade: (ref) => widget.window.renameFileTab(
                                    files!,
                                    shown,
                                    trackerTabPath(made.project, ref),
                                  ),
                                ),
                              ),
                            ),
                            null => const SizedBox.shrink(),
                          }
                        else if (isChangesTab(shown))
                          // A session's comments are known by the name
                          // its changes come under.
                          ListenableBuilder(
                            key: ValueKey(shown),
                            listenable: _changesBook(shown, of: tabs),
                            builder: (context, _) {
                              final changes = _changesShownOn(shown, tabs);
                              return ContentMeasured(
                                child: TrackerSelector(
                                  select: (_, _) => _changesSay(changes),
                                  builder: (context, _) => TaskChangesView(
                                    book: changes.book,
                                    comments: changes.comments,
                                    links: widget.links,
                                    stageName: changes.stageName,
                                    listed: _changesListed,
                                    pictureView: _pictureView,
                                    onPictureView: widget.window.setPictureView,
                                    onSpot: files == null
                                        ? null
                                        : (spot) => _pagePlaced(
                                            files,
                                            shown,
                                            spot.place ?? 0,
                                            spot.written,
                                          ),
                                  ),
                                ),
                              );
                            },
                          )
                        else if (consoleLinkIsImage(shown))
                          // A picture is read by its view: the book reads
                          // text alone.
                          TrackerSelector(
                            key: ValueKey(shown),
                            select: (_, _) => _marksOf(files, tabs, shown),
                            builder: (context, of) => TabMarks(
                              of: of,
                              make: () => _markPlace(files, tabs, shown),
                              builder: (context, marks) => ImageFileView(
                                path: shown,
                                onStep: files == null
                                    ? null
                                    : (to) => _stepPicture(files, shown, to),
                                onClose: _escOn(files, shown),
                                place: _pictureZooms[shown],
                                onPlace: (zoom) => zoom.isIdentity()
                                    ? _pictureZooms.remove(shown)
                                    : _pictureZooms[shown] = zoom,
                                marks: marks,
                                mode: marks == null
                                    ? null
                                    : widget.window.markModes.of(files!, shown),
                              ),
                            ),
                          )
                        else if (consoleLinkIsTabPage(shown) &&
                            !tabs!.sources.contains(shown))
                          // An html file, as Safari shows it (task 394),
                          // or its changes while it has them and its tab
                          // is in them. Keyed by its path: a platform
                          // view is made anew only for its own key. Its
                          // page lives while its tab is open, in its
                          // source too.
                          ValueListenableBuilder(
                            valueListenable: _shownChanges,
                            builder: (context, changes, _) =>
                                changes?.path == shown &&
                                    tabs.changes.contains(shown)
                                ? _fileView(files, tabs, shown)
                                : TrackerSelector(
                                    key: ValueKey(shown),
                                    select: (_, _) =>
                                        _marksOf(files, tabs, shown),
                                    builder: (context, of) => TabMarks(
                                      of: of,
                                      make: () =>
                                          _markPlace(files, tabs, shown),
                                      builder: (context, marks) => HtmlPageView(
                                        path: shown,
                                        tab: files == null
                                            ? null
                                            : htmlTabKey(files, shown),
                                        place: tabs.places[shown],
                                        anchor: tabs.anchors[shown],
                                        onDismiss: _escOn(files, shown),
                                        pages: _htmlPages,
                                        marks: marks,
                                        mode: marks == null
                                            ? null
                                            : widget.window.markModes.of(
                                                files!,
                                                shown,
                                              ),
                                      ),
                                    ),
                                  ),
                          )
                        else
                          _fileView(files, tabs, shown),
                      ],
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
    // The cards of the tracker's tasks, made here, the tracker's block in
    // sight or not, for all the centre: their buttons stand on the task's
    // page (the owner's task 115, 2026-12-05).
    // Built anew as [ShownProject] hears of the console shown: its
    // «To the current session» is told after the console's first frame,
    // and the centre hears nothing of it otherwise (task 157, review).
    return ListenableBuilder(
      listenable: widget.shownProject,
      builder: (context, _) => TrackerHeldCards(
        book: widget.tracker,
        project: folder,
        onSend: widget.shownProject.send,
        onOpenItem: _openNumber,
        onAddress: (address) => unawaited(widget.links.open('$address')),
        onAdd: key == null
            ? null
            : (project, epic) => _open(
                key,
                trackerNewTabPath(
                  project,
                  widget.tracker!.newDraftId(),
                  epic: epic,
                ),
              ),
        builder: (context, cards) => column,
      ),
    );
  }

  /// What of the row under [key] and of its console the agent in the centre
  /// is drawn from: its row but for its readings, new at every snapshot
  /// (`AgentSession.unmeasured`), of which its Conversation draws one alone,
  /// how full its context is. Its board, its offers and its tasks hear for
  /// themselves of what they show.
  ///
  /// A Conversation the helper did not answer is read again with the next
  /// snapshot, whatever that says of the row: the row handed over then is
  /// another one, equal or not. And its times are told from today, so the
  /// day going over builds it.
  Object _agentShown(String? key) {
    final row = key == null ? null : _centreRow(key);
    final terminal = _terminalShown(controller, conductor);
    final codex = codexInCentre(controller, conductor);
    final now = clock.now();
    return (
      row: row?.unmeasured,
      unread: _unread.contains(row?.conversation?.key)
          ? identityHashCode(row)
          : null,
      day: DateTime(now.year, now.month, now.day),
      context: row?.contextWindow,
      codex: terminal != null && runsCodex(terminal, controller.agentRows),
      answers: _answersCodex(row) != null,
      project: codex?.project,
      folder: codex?.folder,
      beside: Same(
        terminal == null && _consoleShown(controller, conductor) == null
            ? const <String>[]
            : _beside(),
      ),
    );
  }

  /// The conversations whose last read the helper did not answer, by key.
  final _unread = <String>{};

  Future<List<ConversationEntry>?> _readConversation(String key) async {
    final read = await controller.conversation(key);
    read == null ? _unread.add(key) : _unread.remove(key);
    return read;
  }

  /// The agent in the centre: its console or its terminal, History over it;
  /// or the page in their place.
  Widget _agent(
    BuildContext context,
    String? key,
    String? folder, {
    required bool takesKeys,
  }) {
    final row = key == null ? null : _centreRow(key);
    return SessionEndPlace(
      controller: controller,
      host: widget.host,
      ender: widget.ender,
      session: () => key == null ? null : _centreRow(key),
      console: row == null ? null : _consoleOf(row),
      builder: (context, ending) => HistoryDrawer(
        ending: ending,
        keys: _historyKeys,
        session: row,
        place: widget.window.historyDrawerOf(key),
        turned: widget.window.hasTurned(key),
        tabsKey: key,
        onPlace: (place) => widget.window.setHistoryDrawerOf(key, place),
        read: _readConversation,
        onAnswerPicker: controller.answerPicker,
        onDeclinePicker: controller.declinePicker,
        onAnswerCodex: _answersCodex(row),
        onCodexAnswersBack: _codexAnswersBack(row),
        onAnswerPermission: controller.answerPermission,
        pickerDrafts: conductor.pickerDrafts,
        promptDrafts: conductor.promptDrafts,
        links: widget.links,
        onOpenFile: key == null ? null : (path) => _openBeside(key, path),
        conversationPlace: key == null ? null : _drawerPlaces[key],
        onConversationPlace: key == null
            ? null
            : (place) => place == null
                  ? _drawerPlaces.remove(key)
                  : _drawerPlaces[key] = place,
        trackerTasks: switch ((widget.tracker, folder)) {
          (final tracker?, final cwd?) when key != null => _SessionTasks(
            tracker,
            cwd,
            _openItem,
          ),
          _ => null,
        },
        // The tasks it closed and let go of are its
        // too (task 182): one held none now has some.
        heldTasks: key == null ? null : _heldOf(key),
        headerLines: key == null
            ? null
            : widget.window.layout.headerLinesOf(key),
        onHeaderLines: key == null
            ? null
            : (lines) => widget.window.setHeaderLinesOf(key, lines),
        headersBeside: key == null ? null : () => _headersBeside(key),
        // The offers waiting on the items it holds
        // or leads, under its prompt (task 219).
        offers: switch (widget.tracker) {
          final tracker? when key != null => _SessionOffers(
            tracker,
            controller,
            _offerNotesOf(tracker),
            _tabs.value[key]?.held ?? const [],
            AppLocalizations.of(context)!,
            _openItem,
            session: key,
            folder: folder,
            rows: () => controller.agentRows,
            terminals: () => widget.conductor.shellTerminals,
          ),
          _ => null,
        },
        offersPlace: key == null
            ? const OffersPlace()
            : widget.window.layout.offersOf(key),
        onOffersPlace: key == null
            ? null
            : (place) => widget.window.setOffersOf(key, place),
        onConsole: key == null
            ? null
            : () {
                act(
                  const Act(
                    OwnerAction.tabOpen,
                    place: ActOf.conversation,
                    what: ActOf.console,
                  ),
                );
                _showConsole(key);
              },
        // Its console asking a question where its
        // input line was, said over History's
        // prompt (task 411); not a permission, whose
        // question History shows with its answers.
        question: key == null || row == null ? null : _question(key, row),
        child: _shown(key, row, takesKeys: takesKeys),
      ),
    );
  }

  /// What the changes [changes] say besides what their books tell: the
  /// stages of the task they are of by name, and whom the owner's comments
  /// reach.
  Object _changesSay(ChangesShown changes) {
    final list = switch (changes.book.of) {
      ChangesOfTask(:final project) => widget.tracker?.list(project),
      ChangesOfSession() => null,
    };
    final reader = changes.comments?.reader;
    return (
      list: list,
      to: reader?.to,
      working: reader?.working,
      stage: reader?.stage,
      stages: Same(reader?.stages),
    );
  }

  /// The name of the stage [key] in the workflow the task of [of] goes by.
  String _stageOf(({String project, int number}) of, String key) {
    final list = widget.tracker?.list(of.project);
    final item = widget.tracker == null
        ? null
        : trackerTabAnyItem(
            widget.tracker,
            trackerTabPath(of.project, TrackerNumber(of.number)),
          );
    final workflow = list?.workflow;
    if (item == null || workflow == null) return key;
    return trackerStageNameOf(key, workflow.cycleOf(item));
  }

  /// The file [shown] among the tabs [tabs] of [files] as its text, its
  /// source or its changes: a Markdown file, a text or code file, an html
  /// file's source (task 394).
  Widget _fileView(String? files, FileTabs? tabs, String shown) => _HeldFile(
    key: ValueKey(shown),
    book: widget.watchedFiles,
    path: shown,
    builder: (document) => ValueListenableBuilder(
      valueListenable: _shownChanges,
      builder: (context, changes, _) {
        // Shown as its changes while it has them and its tab is in them;
        // as before otherwise.
        final base = changes?.path == shown && tabs!.changes.contains(shown)
            ? changes!.base
            : null;
        return ContentMeasured(
          child: MarkdownView(
            path: shown,
            document: document,
            links: widget.links,
            folder: _centreFolder(),
            // An html file's source is code: its page is the other look.
            plain: consoleLinkIsPlain(shown) || consoleLinkIsTabPage(shown),
            language: consoleLinkIsTabPage(shown)
                ? 'markup'
                : codeLanguageOfPath(shown),
            // A TLA+ file's switch: its symbols until its source is asked
            // for.
            symbols:
                codeHasSymbols(codeLanguageOfPath(shown)) &&
                !tabs!.sources.contains(shown) &&
                base == null,
            look: base != null
                ? MdLook.changes
                : consoleLinkIsPlain(shown) || tabs!.sources.contains(shown)
                ? MdLook.source
                : MdLook.text,
            base: base,
            place:
                _places[shown]?.place ??
                (consoleLinkIsTabPage(shown) ? null : tabs!.places[shown]),
            placeLines: _places[shown]?.lines ?? 0,
            jump: switch (_jump) {
              (
                key: final at,
                path: final file,
                :final line,
                :final anchor,
                :final number,
              )
                  when at == files && file == shown =>
                (line: line, anchor: anchor, number: number),
              _ => null,
            },
            onPlace: (place, lines) => _placed(files!, shown, place, lines),
            onDismiss: _escOn(files, shown),
          ),
        );
      },
    ),
  );

  /// [page], the tab of an item of [project], under the cards of
  /// [project]'s own tracker: its card's buttons stand on it whether a
  /// session's console is beside it or not, and whatever that session's
  /// folder (task 157: «нет кнопки запуска задачи в самостоятельном окне
  /// задачи»). «To the current session» takes it only to the console the To
  /// Do book was last told of, and only while that console's project keeps
  /// the same tracker: the book tells the sender and its project together,
  /// and a sender of the console left behind never passes for the new one's
  /// (task 157, review). A new epic's task opens beside it, among the tabs of
  /// [tabs].
  Widget _taskCards(
    TrackerBook tracker, {
    required String project,
    required String tabs,
    required Widget page,
  }) => ListenableBuilder(
    listenable: widget.shownProject,
    builder: (context, _) => TrackerSelector(
      select: (_, _) {
        final list = tracker.list(project);
        final shown = widget.shownProject.project;
        return shown != null &&
            list != null &&
            identical(list, tracker.list(shown));
      },
      builder: (context, same) => TrackerHeldCards(
        book: tracker,
        project: project,
        onSend: same ? widget.shownProject.send : null,
        onOpenItem: _openNumber,
        onAddress: (address) => unawaited(widget.links.open('$address')),
        onAdd: (project, epic) => _open(
          tabs,
          trackerNewTabPath(project, tracker.newDraftId(), epic: epic),
        ),
        builder: (context, cards) => page,
      ),
    ),
  );

  /// The window's terminal when the centre shows one, the console when it
  /// holds one and the conductor shows it; otherwise the page, so the centre
  /// is never left empty. [row] is the agent's, as the tabs over it have
  /// it ([_centreRow]).
  /// The session of [key] in place of the file or the task open over it:
  /// words were put into its prompt, which the owner is to finish (task 610).
  void _uncover(String key) {
    if (widget.window.layout.fileTabs[key]?.shown == null) return;
    widget.window.showFileTab(key, null);
  }

  /// [text] put into the prompt of the [codex] of [row] for the owner to
  /// finish, as `ConsoleView` puts it into Claude Code's: into the
  /// Conversation's when it is open, and not while something sent before has
  /// not gone, whose Return would take [text] with it.
  bool _putToCodex(
    ShellTerminal codex,
    String? key,
    AgentSession? row,
    String text,
  ) {
    var put = row == null
        ? WordsPut.noPrompt
        : chosenWays.putWords(row.id, text);
    if (put == WordsPut.noPrompt) {
      final waits =
          codex.taskWaits ||
          row != null &&
              (heldSends.heldBefore(row.id) || heldSends.compactingNow(row.id));
      put = !waits && codex.putTask(text) ? WordsPut.taken : WordsPut.refused;
      if (put == WordsPut.taken) codex.takeKeys?.call();
    }
    if (put == WordsPut.refused) return false;
    if (key != null) _uncover(key);
    return true;
  }

  Widget _shown(String? key, AgentSession? row, {bool takesKeys = false}) {
    final console = _consoleShown(controller, conductor);
    final terminal = _terminalShown(controller, conductor);
    if (console == null || terminal != null) {
      // No session's console: the panel's project is a codex's in the terminal
      // shown, the project of its page (task 125: «страница задачи из
      // бэклога теряет проект. трекер пустой»), or none. A console shown
      // tells it itself, its job and folder being known.
      final codex = codexInCentre(controller, conductor);
      final project = controller.centreProject;
      // A project's page tells its folder whole (task 41), as the console
      // of a session of it would.
      final page = terminal == null
          ? absoluteFolder(project, home: widget.links.home)
          : null;
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => widget.shownProject.show(
          codex?.project ?? page,
          folder: codex?.folder,
          send: codex == null
              ? null
              : (task, {required send, onDropped}) => send
                    ? codex.sendTask(task)
                    : _putToCodex(codex, key, row, task),
        ),
      );
    }
    if (terminal != null) {
      return ShellView(
        key: ObjectKey(terminal),
        terminal: terminal,
        links: widget.links,
        codex: runsCodex(terminal, controller.agentRows),
        session: row,
        conductor: conductor,
        bottoms: widget.bottoms,
        beside: _beside(),
        takesKeys: takesKeys,
      );
    }
    if (console != null) {
      return ConsoleView(
        key: ObjectKey(console),
        console: console,
        session: row,
        conductor: conductor,
        links: widget.links,
        bottoms: widget.bottoms,
        beside: _beside(),
        shownProject: widget.shownProject,
        onPut: key == null ? null : () => _uncover(key),
        onCloseLaunch: _closeLaunch,
        takesKeys: takesKeys,
      );
    }
    if (controller.centreProject case final folder?) {
      final tracker = widget.tracker;
      final whole = absoluteFolder(folder, home: widget.links.home);
      if (tracker != null && whole != null) {
        switch (projectTabShown(widget.window.layout, tracker, whole)) {
          case ProjectPageTab.project:
            break;
          case ProjectPageTab.working:
            return Builder(
              builder: (context) => TrackerSelector(
                select: (_, _) => trackerPlatesShown(
                  context,
                  tracker,
                  whole,
                  _tasksPage(tracker, whole),
                  _tasksPage(
                    tracker,
                    whole,
                  ).workingViewIn(WindowValues.of(context)),
                  _stepsOf(tracker, whole),
                ),
                builder: (context, _) => TrackerWorkingView(
                  key: ValueKey('tracker-working:$whole'),
                  book: tracker,
                  project: whole,
                  page: _tasksPage(tracker, whole),
                  onPage: (change) => _changeTasksPage(tracker, whole, change),
                  // The item at once, as a plate on an epic's tab opens it, not
                  // its session's Conversation first, as a row of the panel does:
                  // «чтобы нажатие на плашку задачи или эпика во вкладках в любом
                  // месте открывало эпик/задачу» (the owner, 2026-12-26, #541).
                  onOpen: (number) => _openNumber(
                    tracker.list(whole)?.project ?? whole,
                    number,
                  ),
                  onAddress: _openFieldPage,
                  steps: _stepsOf(tracker, whole),
                ),
              ),
            );
          // How the work of the project's tracker goes (task 269).
          case ProjectPageTab.analytics:
            return SingleChildScrollView(
              key: PageStorageKey('project-analytics:$whole'),
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
              child: TrackerSelector(
                select: (_, _) => tracker.list(whole)?.workflow,
                builder: (context, workflow) => TrackerAnalyticsView(
                  key: ValueKey('tracker-analytics:$whole'),
                  call: (ask) => tracker.analytics(whole, ask),
                  note:
                      (
                        action, {
                        required stage,
                        required task,
                        required at,
                        nth = 1,
                        text,
                      }) => tracker.stageNote(
                        whole,
                        action,
                        stage: stage,
                        task: task,
                        at: at,
                        nth: nth,
                        text: text,
                      ),
                  onOpenTask: (number) => _openNumber(
                    tracker.list(whole)?.project ?? whole,
                    number,
                  ),
                  changes: tracker,
                  mark: () =>
                      (tracker.workflowMark, tracker.list(whole)?.revision),
                  workflow: workflow,
                ),
              ),
            );
        }
      }
      final repo = whole == null ? null : _repoPages.of(whole);
      final editors = widget.host.codeEditors;
      return ListenableBuilder(
        listenable: editors,
        builder: (context, _) => TrackerSelector(
          select: (_, _) => whole == null || tracker == null
              ? null
              : projectTrackerShown(tracker, whole),
          builder: (context, _) => ProjectPage(
            name: _lastPart(folder) ?? folder,
            folder: folder,
            onNewSession: () =>
                widget.host.newSession(NewSessionInFolder(folder)),
            shortName: tracker == null || whole == null
                ? null
                : ProjectShortName(
                    key: ValueKey('project-short-name:$whole'),
                    project: whole,
                    tracker: tracker,
                    home: widget.links.home,
                  ),
            onEditor: editors.installed.isEmpty
                ? null
                : () => unawaited(widget.host.openInEditor(context, folder)),
            editorName: editors.without?.name,
            onReveal: () => widget.host.revealFolder(folder),
            repo: repo?.host,
            onOpenRepo: repo == null
                ? null
                : () => widget.host.openAddress(Uri.parse(repo.url)),
            cards: tracker == null || whole == null
                ? null
                : ProjectTrackerCards(
                    key: ValueKey('project-tracker:$whole'),
                    project: whole,
                    tracker: tracker,
                    window: widget.window,
                    links: widget.links,
                  ),
          ),
        ),
      );
    }
    return switch (controller.section) {
      DashboardSection.overview => Builder(
        builder: (context) => AppSelector(
          select: (controller) => OverviewPage.shownOf(context, controller),
          builder: (context, _) => OverviewPage(
            key: DashboardSection.overview.key,
            controller: controller,
          ),
        ),
      ),
      DashboardSection.alerts => Builder(
        builder: (context) => AppSelector(
          select: (controller) => AlertsPage.shownOf(context, controller),
          builder: (context, _) => AlertsPage(
            key: DashboardSection.alerts.key,
            controller: controller,
          ),
        ),
      ),
      DashboardSection.settings => AppSelector(
        select: SettingsPage.shownOf,
        builder: (context, _) => SettingsPage(
          key: DashboardSection.settings.key,
          controller: controller,
          window: widget.window,
          launches: widget.launches,
          chooseFolder: widget.chooseFolder,
          codeEditors: widget.host.codeEditors,
          // The workflow files are looked at in a tab over the page, and
          // edited in the code editor (task 77).
          viewFile: widget.links.viewFile,
          editFile: widget.links.editFile,
          openAddress: (address) => unawaited(widget.links.open('$address')),
        ),
      ),
    };
  }
}

/// The row whose files the centre shows beside its console: a codex
/// conversation's or a terminal's when the centre shows a terminal, a job's
/// when it shows the console of one; none over a page or a launch. A
/// console `←` took elsewhere keeps the job it was opened for.
String? centreTabsKey(AppController controller, ConsoleConductor conductor) {
  if (_terminalShown(controller, conductor) case final terminal?) {
    return switch (codexThreadOn(terminal, controller.agentRows)) {
      final thread? => 'thread:$thread',
      null => 'terminal:${terminal.id}',
    };
  }
  return switch (_consoleShown(controller, conductor)?.job) {
    final job? => 'job:$job',
    null => null,
  };
}

/// The page the centre shows: its section, while no console and no
/// terminal stands over it; none otherwise.
DashboardSection? centrePageShown(
  AppController controller,
  ConsoleConductor conductor,
) =>
    _terminalShown(controller, conductor) == null &&
        _consoleShown(controller, conductor) == null &&
        controller.centreProject == null
    ? controller.section
    : null;

/// The key the files open in tabs over the centre go by: a row's
/// ([centreTabsKey]) beside its console, a page's, `page:<section>`, over a
/// page. Settings show no console, and the files of its workflow card are
/// to be looked at in a tab: «делай просмотр файлов порядка работы во
/// вкладке окна» (the owner, 2026-12-03). History stays a row's: it goes by
/// [centreTabsKey]. See `docs/records/2026-12-03-workflow-view-tab-design.md`.
String? centreFilesKey(AppController controller, ConsoleConductor conductor) =>
    switch (centrePageShown(controller, conductor)) {
      final page? => pageFilesKey(page),
      null =>
        centreTabsKey(controller, conductor) ??
            switch (centreProjectShown(controller, conductor)) {
              final folder? => projectPageKey(folder),
              null => null,
            },
    };

/// The project whose page the centre shows, by its folder as the snapshot
/// writes it: over the section as a console, with no terminal and no
/// console over it (task 41). Null otherwise.
String? centreProjectShown(
  AppController controller,
  ConsoleConductor conductor,
) =>
    _terminalShown(controller, conductor) == null &&
        _consoleShown(controller, conductor) == null
    ? controller.centreProject
    : null;

/// The tab shown of the page of the project in [folder], absolute (task
/// 532): the one the owner left; the first with no tracker, which has no
/// other, the owner's kept for when it comes.
ProjectPageTab projectTabShown(
  WindowLayout layout,
  TrackerBook? tracker,
  String? folder,
) => folder != null && tracker != null && tracker.hasFolder(folder)
    ? layout.projectPageOf(folder).tab
    : ProjectPageTab.project;

/// The words of the tab «In Progress» of the page of the project in
/// [folder], how much of it waits for the owner among them, counted as the
/// heading of the panel's block counts it.
String projectWorkingLabel(
  AppLocalizations words,
  TrackerBook? tracker,
  String folder,
) {
  final list = tracker?.list(folder);
  final waiting = list == null
      ? 0
      : trackerWorkingItems(
          list,
          waitingOnly: true,
          heardLive: (item) => trackerHeardLive(item, tracker?.sessions),
        ).length;
  return waiting == 0
      ? words.blockTrackerWorking
      : '${words.blockTrackerWorking} ${words.trackerWorkingWaiting(waiting)}';
}

/// The key the files open over [section]'s page go by ([centreFilesKey]).
String pageFilesKey(DashboardSection section) => 'page:${section.name}';

/// Whether the row [key] names is still there: a job or a conversation
/// among the helper's [rows], a terminal among the window's [terminals], a
/// conversation among the [threads] the window's terminals show
/// ([codexThreadOn]) — one a window resumes before the helper names it. A
/// page's key ([centreFilesKey]) is always there.
bool fileTabsLive(
  String key, {
  required List<AgentSession> rows,
  required Iterable<String> terminals,
  Set<String> threads = const {},
}) {
  final colon = key.indexOf(':');
  if (colon < 0) return false;
  final id = key.substring(colon + 1);
  return switch (key.substring(0, colon)) {
    'job' => rows.any((row) => row.jobId == id),
    'thread' => threads.contains(id) || rows.any((row) => row.threadId == id),
    'terminal' => terminals.contains(id),
    // A page is no row to go missing: its tabs stay till they are closed;
    // a tracker item's tab as well (task 125).
    'page' || 'tracker-page' || 'project-page' => true,
    _ => false,
  };
}

/// Which rows' keys ([centreFilesKey]) have left the window as the helper's
/// latest list says, by [fileTabsLive], the window's terminals and those of
/// [layout] among them: a row «Удалить» took, or one missing from the list,
/// a page never. Nothing before the helper's first list. Task 234,
/// requirement 4: a press on an item and its link go to the item's place
/// without such a row.
bool Function(String key) rowsAway(
  AppController controller,
  ConsoleConductor conductor,
  WindowLayout layout,
) {
  if (controller.snapshot == null) return (_) => false;
  final rows = controller.agentRows;
  final terminals = {
    for (final terminal in conductor.shellTerminals) terminal.id,
    for (final terminal in layout.terminals) terminal.id,
  };
  final threads = {
    for (final terminal in conductor.shellTerminals)
      ?codexThreadOn(terminal, rows),
  };
  return (key) =>
      !fileTabsLive(key, rows: rows, terminals: terminals, threads: threads);
}

/// How long a row stays missing from the helper's lists before the files
/// beside its console go with it.
///
/// One list is not enough to tell a row gone. A helper just started sends
/// its first list before it has counted the conversations Claude Code
/// unloaded — it takes two of its cycles to — and a window that went by that
/// list closed every tab of every unloaded conversation. The owner's words
/// of 2026-11-12, «после восстановления сессии все файлы оказались закрыты.
/// сессия была выгружена».
const fileTabsPatience = Duration(minutes: 1);

/// Which rows have been missing from the helper's lists for
/// [fileTabsPatience], by the time the lists were captured: a helper that
/// sends nothing does not age them.
final class FileTabsWatch {
  final _missingSince = <String, DateTime>{};

  /// Those of [keys] gone by the list captured [at], in which each is
  /// [live] or not. A key that is live again starts afresh, and a key no
  /// longer asked about is forgotten.
  Set<String> gone(
    Iterable<String> keys, {
    required bool Function(String key) live,
    required DateTime at,
  }) {
    final asked = keys.toSet();
    _missingSince.removeWhere((key, _) => !asked.contains(key));
    final gone = <String>{};
    for (final key in asked) {
      if (live(key)) {
        _missingSince.remove(key);
        continue;
      }
      final since = _missingSince.putIfAbsent(key, () => at);
      if (at.difference(since) >= fileTabsPatience) gone.add(key);
    }
    return gone;
  }
}

/// The plaque of the oldest request waiting for the owner, one at a time:
/// see [ConsentRequest]. A session that leaves takes its request with it
/// ([RunBook.sessionsLeft], [CaptureBook.sessionsLeft]).
class _ConsentRequest extends StatelessWidget {
  const _ConsentRequest({required this.runs, required this.host, this.inSight});

  final RunBook runs;
  final PanelHost host;
  final ValueListenable<bool>? inSight;

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final words = AppLocalizations.of(context)!;
    return ListenableBuilder(
      listenable: Listenable.merge([
        runs,
        ?controller.captures,
        ?controller.privacyPrompts,
      ]),
      // Of the controller too: a request is shown only once its snapshot is
      // in.
      builder: (context, _) => AppSelector(
        select: (controller) => switch (consentRequestOf(controller)) {
          final request? => (
            // A plaque of its own for every request: the tick of the last one
            // is not carried over to the next.
            id: request.run?.runId ?? request.key,
            key: request.key,
            armKey: request.armKey,
            lines: request.lines(words),
            opens: request.opens,
            armDelay: controller.settings.consentArmDelay,
          ),
          null => null,
        },
        builder: (context, request) {
          if (request == null) return const SizedBox.shrink();
          final key = request.key;
          return ConsentPlaque(
            key: ValueKey(request.id),
            lines: request.lines,
            requestKey: request.armKey,
            onAnswer: (allow, remember, {forSession = false}) => answerConsent(
              controller,
              key,
              allow: allow,
              remember: remember,
              forSession: forSession,
            ),
            onOpen: request.opens
                ? () => openConsentSession(controller, host, key)
                : null,
            inSight: inSight,
            armDelay: request.armDelay,
          );
        },
      ),
    );
  }
}

/// The window's terminal the centre shows, if it shows one.
ShellTerminal? _terminalShown(
  AppController controller,
  ConsoleConductor conductor,
) => switch (controller.centreTerminal) {
  final id? => conductor.terminal(id),
  null => null,
};

/// The terminal the centre shows while codex is in it ([runsCodex]): an
/// agent, as a console with a job is, with its terminal and its tasks.
ShellTerminal? codexInCentre(
  AppController controller,
  ConsoleConductor conductor,
) => switch (_terminalShown(controller, conductor)) {
  final terminal? when runsCodex(terminal, controller.agentRows) => terminal,
  _ => null,
};

/// Whether the centre shows a terminal codex has left whose bottom shell
/// still runs a command: its terminal strip stays.
bool bottomOutlivesCodexInCentre(
  AppController controller,
  ConsoleConductor conductor,
) => switch (_terminalShown(controller, conductor)) {
  final terminal? => conductor.bottomOutlivesCodex(terminal),
  null => false,
};

/// The agent's row the centre shows: the console's, or the codex's in the
/// terminal shown. Its name and state stand in the window's status bar
/// ([WindowStatusBar]).
AgentSession? sessionInCentre(
  AppController controller,
  ConsoleConductor conductor,
) {
  if (_terminalShown(controller, conductor) != null) {
    final codex = codexInCentre(controller, conductor);
    return codex == null ? null : codexRowOn(codex, controller.agentRows);
  }
  final console = _consoleShown(controller, conductor);
  return console == null ? null : consoleRow(console, controller.agentRows);
}

/// The console the centre shows, if it shows one and no terminal.
ConsoleSession? _consoleShown(
  AppController controller,
  ConsoleConductor conductor,
) => controller.centreHoldsConsole ? conductor.shown : null;

/// The name the window's title starts with: the app's, with its tagline in
/// English on both languages (the owner's word of 2026-10-28).
const windowName = 'saqlume · coding agent console';

/// What the window's title says: [windowName], « — » and what the centre
/// shows. A session the centre shows under its own heading is not named
/// again: «убери название сессии из заголовка приложения» (the owner,
/// 2026-11-07), once its field stood at the top.
///
/// For a console, the conversation it shows: by its row's name, as the side
/// says it; with no helper to say, by the folder its job runs in; with
/// neither, by its job. Never by the title the viewer sets itself: a spinner
/// turns in front of it. A console that `←` took to Claude Code's list shows
/// no conversation, and says so. A launch has no job yet, and is named by
/// its folder. A terminal of the window is named as its row is. A project's
/// page, by the project's name, and after it the tracker's item its tab
/// shows, by [tracker] when there is one (task 623).
String centreTitle(
  AppController controller,
  ConsoleConductor conductor,
  AppLocalizations words, {
  required WindowLayout layout,
  TrackerBook? tracker,
}) => switch (_centreShows(controller, conductor, words, layout, tracker)) {
  final shows? => '$windowName — $shows',
  null => windowName,
};

/// What the centre shows, by name; none for a session whose heading over it
/// names it.
String? _centreShows(
  AppController controller,
  ConsoleConductor conductor,
  AppLocalizations words,
  WindowLayout layout,
  TrackerBook? tracker,
) {
  if (controller.centreTerminal case final id?) {
    if (conductor.terminal(id) case final terminal?
        when codexRowOn(terminal, controller.agentRows) != null) {
      return null;
    }
    if (conductor.shellTerminalNames[id] case final name?) return name;
  }
  if (controller.centreLaunches) {
    final name = _lastPart(conductor.shown?.launch?.folder);
    return name ?? controller.section.label(words);
  }
  // A project's page by the project's name (task 41).
  if (controller.centreProject case final folder?
      when controller.centreJob == null) {
    final name = _lastPart(folder) ?? folder;
    final shown = layout.fileTabs[projectPageKey(folder)]?.shown;
    return shown == null || trackerTabOf(shown) == null
        ? name
        : '$name · ${trackerTabLabel(words, tracker, shown)}';
  }
  if (controller.centreJob == null) return controller.section.label(words);
  final job = controller.centreConsole.job;
  if (job == null) return words.agentStateViewer;
  for (final row in controller.snapshot?.agentRows ?? const []) {
    if (row.jobId == job) return null;
  }
  final shown = conductor.shown;
  final folder = shown != null && shown.showing == job ? shown.folder : null;
  return _lastPart(folder) ?? job;
}

/// The agent of [console] as a question about its bottom terminal names
/// it, as the title does: by its row's name, by the folder its job runs in
/// with no row, by its job with neither.
String consoleAgentName(ConsoleSession console, List<AgentSession> rows) {
  final job = console.showing ?? console.job;
  for (final row in rows) {
    if (job != null && row.jobId == job) return panelLabel(row);
  }
  return _lastPart(console.folder) ?? job ?? console.name;
}

/// The row of the job [console] shows, if the helper names it.
AgentSession? consoleRow(ConsoleSession console, List<AgentSession> rows) {
  final job = console.showing ?? console.job;
  if (job == null) return null;
  return rows.where((row) => row.jobId == job).firstOrNull;
}

/// The row of the codex in [terminal]: its window's, or its conversation's
/// before the helper tells the window's.
AgentSession? codexRowOn(ShellTerminal terminal, List<AgentSession> rows) {
  final thread = codexThreadOn(terminal, rows);
  return rows.where(terminal.holdsCodex).firstOrNull ??
      rows
          .where(
            (row) =>
                row.isThreadRow && thread != null && row.threadId == thread,
          )
          .firstOrNull;
}

/// What a terminal of the window runs, as a question about it names it.
/// One codex runs in stands on the side as codex's row, not under
/// «Terminals», and is named by that row, and what runs is codex, whatever
/// process codex runs as — `node`, for the one npm installs. The owner's
/// word of 2026-10-23, over «~/development/my 4 — node»: «но у меня нет
/// в панели ни той, ни другой».
({String agent, List<String> programs}) terminalBusy(
  ShellTerminal terminal,
  List<String> programs, {
  required List<AgentSession> rows,
  required Map<String, String> names,
}) {
  final codex = rows.where(terminal.holdsCodex).firstOrNull;
  final name = names[terminal.id] ?? terminal.id;
  // A conversation of codex's server outlives its window, as a job of
  // Claude's daemon outlives its console. The owner's word of 2026-10-23:
  // «эти команды не идут. они в ждущем режиме. их можно безопасно закрыть
  // и позже восстановить».
  if (codexThreadOn(terminal, rows) != null) {
    return (agent: name, programs: const []);
  }
  if (codex != null) return (agent: panelLabel(codex), programs: ['codex']);
  if (terminal.forCodex) return (agent: name, programs: ['codex']);
  return (agent: name, programs: programs);
}

/// Whether codex runs in [terminal]: one it was opened for that codex has
/// not left yet, or one whose tty a codex window's row stands on.
bool runsCodex(ShellTerminal terminal, List<AgentSession> rows) =>
    terminal.forCodex || rows.any(terminal.holdsCodex);

/// The codex window in [terminal] as a question names it: by its row, or by
/// its conversation's row before the helper tells the window's, or by the
/// terminal's own name with neither.
String codexWindowName(
  ShellTerminal terminal,
  List<AgentSession> rows, {
  required Map<String, String> names,
}) {
  final thread = codexThreadOn(terminal, rows);
  if (rows.where(terminal.holdsCodex).firstOrNull case final row?) {
    return panelLabel(row);
  }
  for (final row in rows) {
    if (row.isThreadRow && thread != null && row.threadId == thread) {
      return panelLabel(row);
    }
  }
  return names[terminal.id] ?? terminal.id;
}

/// The conversation of codex's server [terminal] shows: the thread of the
/// codex window on its tty ([codexWindowThread]); while codex runs in it
/// and the helper says none, the one the helper named last
/// ([ShellTerminal.threadSeen]) or the one it was opened to resume. Null
/// for a window whose conversation lives in the window itself: closing it
/// ends the conversation.
String? codexThreadOn(ShellTerminal terminal, List<AgentSession> rows) =>
    codexWindowThread(terminal, rows) ??
    (terminal.forCodex ? terminal.threadSeen ?? terminal.resumed : null);

/// The thread the helper's row of the codex window on [terminal]'s tty
/// names, if any.
String? codexWindowThread(ShellTerminal terminal, List<AgentSession> rows) =>
    rows.where(terminal.holdsCodex).firstOrNull?.threadId;

String? _lastPart(String? path) =>
    path?.split('/').where((part) => part.isNotEmpty).lastOrNull;

/// Everything the owner has to know before reading a number below it: that the
/// helper is gone, that the data is old, that macOS is holding the service, and
/// what the last command answered.
class _Notices extends StatelessWidget {
  const _Notices({required this.onAddress});

  /// Opens the page of a new release in the browser.
  final ValueChanged<Uri> onAddress;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final controller = AppScope.of(context);
    final shown = AppScope.select(
      context,
      (controller) => (
        error: controller.operationError,
        helperBack: controller.operationErrorHelperBack,
        incompatible:
            controller.connectionState == HelperConnectionState.incompatible,
        // Its words, which the clock moves on by the minute.
        stale: controller.isStale
            ? words.noticeStale(formatAge(words, controller.snapshotAge!))
            : null,
        // Not before the window has read how the helper is registered, and
        // not for a helper the owner took off: that one is not coming, and
        // says so below (task 430).
        waiting:
            !controller.isConnected &&
            controller.snapshot == null &&
            !controller.helperHeldOff &&
            !controller.registrationUnread,
        heldOff: controller.helperHeldOff
            ? (
                registering: controller.isRegisteringHelper,
                busy: controller.isBusy,
              )
            : null,
        needsApproval:
            controller.helperRegistration ==
            NativeServiceStatus.requiresApproval,
        asksAboutUpdates: controller.asksAboutUpdates,
        release: controller.releaseTold,
        version: controller.updates?.currentVersion,
      ),
    );
    final notices = <Widget>[
      if (shown.error case final error?)
        _Notice(
          // The helper back after it went silent under a press is good news
          // with a request in it: the owner's word of 2026-11-18, «цвет
          // поменяй на успех».
          sign: shown.helperBack ? AgentSign.tickRing : AgentSign.error,
          tone: shown.helperBack ? _NoticeTone.success : _NoticeTone.error,
          message: error,
          // The only notice worth carrying elsewhere. The rest are sentences
          // about this machine right now; an error names a route, a channel or
          // a protocol code, and that goes into a note or a search.
          copyable: true,
          actionLabel: words.noticeDismiss,
          onPressed: acted(
            const Act(
              OwnerAction.alertPress,
              place: ActOf.notice,
              what: ActOf.dismiss,
            ),
            controller.dismissError,
          ),
        ),
      if (shown.incompatible)
        _Notice(
          sign: AgentSign.mismatch,
          tone: _NoticeTone.error,
          message: words.noticeIncompatible,
        ),
      if (shown.stale case final stale?)
        _Notice(
          sign: AgentSign.clock,
          tone: _NoticeTone.warning,
          message: stale,
        ),
      if (shown.waiting)
        _Notice(
          sign: AgentSign.hourglass,
          tone: _NoticeTone.neutral,
          message: words.noticeWaiting,
        ),
      // Taken off by the owner, and kept off until he registers it: said as
      // it is, with the press that brings it back, rather than as a wait or
      // a fault (task 430).
      if (shown.heldOff case final heldOff?)
        _Notice(
          sign: AgentSign.plugCrossed,
          tone: _NoticeTone.neutral,
          message: words.noticeHelperHeldOff,
          actionLabel: heldOff.registering
              ? words.settingsRegistering
              : words.settingsRegisterHelper,
          onPressed: heldOff.registering || heldOff.busy
              ? null
              : acted(
                  const Act(
                    OwnerAction.settingsPress,
                    place: ActOf.notice,
                    what: ActOf.helperRegister,
                  ),
                  controller.registerHelper,
                ),
        ),
      if (shown.needsApproval)
        _Notice(
          sign: AgentSign.padlock,
          tone: _NoticeTone.warning,
          message: words.noticeLoginItems,
          actionLabel: words.noticeOpenLoginItems,
          onPressed: acted(
            const Act(
              OwnerAction.settingsPress,
              place: ActOf.notice,
              what: ActOf.loginItems,
            ),
            controller.showLoginItemsSettings,
          ),
        ),
      // Under what is wrong: a new release and a question can wait.
      if (shown.asksAboutUpdates)
        _Notice(
          sign: AgentSign.clock,
          tone: _NoticeTone.neutral,
          message: words.noticeUpdatesAsk,
          actionLabel: words.noticeUpdatesYes,
          onPressed: acted(
            const Act(
              OwnerAction.settingChange,
              place: ActOf.notice,
              what: ActOf.updateChecks,
              on: true,
            ),
            () => unawaited(controller.answerUpdateChecks(on: true)),
          ),
          secondLabel: words.noticeUpdatesNo,
          onSecond: acted(
            const Act(
              OwnerAction.settingChange,
              place: ActOf.notice,
              what: ActOf.updateChecks,
              on: false,
            ),
            () => unawaited(controller.answerUpdateChecks(on: false)),
          ),
        ),
      if (shown.release case final release?)
        _Notice(
          sign: AgentSign.tickRing,
          tone: _NoticeTone.success,
          message: words.noticeRelease(release.version, shown.version ?? ''),
          actionLabel: words.releaseOpenPage,
          onPressed: acted(
            const Act(
              OwnerAction.alertPress,
              place: ActOf.notice,
              what: ActOf.release,
            ),
            () => onAddress(release.page),
          ),
          secondLabel: words.noticeDismiss,
          onSecond: acted(
            const Act(
              OwnerAction.alertPress,
              place: ActOf.notice,
              what: ActOf.dismiss,
            ),
            () => unawaited(controller.dismissRelease(release.version)),
          ),
        ),
    ];
    if (notices.isEmpty) return const SizedBox.shrink();
    return Column(children: notices);
  }
}

enum _NoticeTone { neutral, success, warning, error }

class _Notice extends StatelessWidget {
  const _Notice({
    required this.sign,
    required this.tone,
    required this.message,
    this.copyable = false,
    this.actionLabel,
    this.onPressed,
    this.secondLabel,
    this.onSecond,
  });

  final AgentSign sign;
  final _NoticeTone tone;
  final String message;

  /// Whether this notice says something the owner may need somewhere else.
  final bool copyable;
  final String? actionLabel;
  final VoidCallback? onPressed;

  /// The other answer, of a notice with two.
  final String? secondLabel;
  final VoidCallback? onSecond;

  /// Narrower than this, two buttons go under the words, not beside them.
  static const _twoButtonsBeside = 560.0;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final scheme = Theme.of(context).colorScheme;
    final background = switch (tone) {
      _NoticeTone.neutral => scheme.surfaceContainerHighest,
      // The theme's main colour is its green.
      _NoticeTone.success => scheme.primaryContainer,
      _NoticeTone.warning => scheme.tertiaryContainer,
      _NoticeTone.error => scheme.errorContainer,
    };
    final foreground = switch (tone) {
      _NoticeTone.neutral => scheme.onSurfaceVariant,
      _NoticeTone.success => scheme.onPrimaryContainer,
      _NoticeTone.warning => scheme.onTertiaryContainer,
      _NoticeTone.error => scheme.onErrorContainer,
    };
    Widget button(String label, VoidCallback? onPressed) => TextButton(
      onPressed: onPressed,
      style: TextButton.styleFrom(foregroundColor: foreground),
      child: Text(label),
    );
    final buttons = [
      if (actionLabel case final label?) button(label, onPressed),
      if (secondLabel case final label?) button(label, onSecond),
    ];
    Widget row(List<Widget> after) => Row(
      children: [
        AgentMark(sign, size: 18, color: foreground),
        const SizedBox(width: 8),
        Expanded(
          // Selectable rather than a label: an error naming a method channel
          // was a sentence the owner had to retype off the screen by eye.
          child: SelectableText(message, style: TextStyle(color: foreground)),
        ),
        if (copyable)
          IconButton(
            onPressed: acted(
              const Act(OwnerAction.copyPress, what: ActOf.notice),
              () async {
                // Taken before the await rather than after it: the context this
                // came from may be gone by then.
                final messenger = ScaffoldMessenger.of(context);
                await Clipboard.setData(ClipboardData(text: message));
                messenger.showSnackBar(
                  SnackBar(content: Text(words.errorCopied)),
                );
              },
            ),
            icon: const AgentMark(AgentSign.copy, size: 18),
            color: foreground,
            tooltip: words.errorCopy,
            // The whole message is selectable too, so this button is a
            // shortcut rather than the only way in; it should not shout.
            visualDensity: VisualDensity.compact,
          ),
        ...after,
      ],
    );
    return Container(
      width: double.infinity,
      color: background,
      padding: const EdgeInsets.fromLTRB(16, 6, 12, 6),
      child: secondLabel == null
          ? row(buttons)
          : LayoutBuilder(
              builder: (context, constraints) =>
                  constraints.maxWidth >= _twoButtonsBeside
                  ? row(buttons)
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        row(const []),
                        Padding(
                          // Under the words, the buttons' own padding aside.
                          padding: const EdgeInsets.only(left: 14),
                          child: Wrap(children: buttons),
                        ),
                      ],
                    ),
            ),
    );
  }
}

/// The document of the file at [path], held while it is shown and let go
/// after: a file once shown is not followed until quit.
class _HeldFile extends StatefulWidget {
  const _HeldFile({
    super.key,
    required this.book,
    required this.path,
    required this.builder,
  });

  final WatchedFiles book;
  final String path;
  final Widget Function(WatchedFile document) builder;

  @override
  State<_HeldFile> createState() => _HeldFileState();
}

class _HeldFileState extends State<_HeldFile> {
  late WatchedFile _document = widget.book.hold(widget.path);

  @override
  void didUpdateWidget(_HeldFile old) {
    super.didUpdateWidget(old);
    if (identical(old.book, widget.book) && old.path == widget.path) return;
    _document = widget.book.hold(widget.path);
    old.book.release(old.path);
  }

  @override
  void dispose() {
    // The view under it let go of the document first: children go first.
    widget.book.release(widget.path);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(_document);
}

/// Something asked for, each ask told to those who listen.
final class _Asks extends ChangeNotifier {
  void ask() => notifyListeners();
}

/// The tasks a session holds, its tabs pinned beside its console
/// ([FileTabs.held]), on the board over its Conversation, the one of the
/// tab «In progress» (`TrackerBoard`, task 567); [onOpen] opens the tab of
/// one of them, [onOpenItem] another task's, as a `#12` of the page does. A
/// tab whose list is not read yet is left out. At the foot of the board the
/// tasks it closed, by the holders it [holds]; the folders of those and of
/// the ones it let go of (task 182) after its own.
final class _SessionHeld implements HeldTasks {
  _SessionHeld(
    this.book,
    this.sessions,
    this.paths,
    this.words,
    this.onOpen, {
    required this.key,
    required this.holds,
    required this.onOpenItem,
    required this.steps,
    required this.turned,
    required this.values,
    required this.isShown,
    required this.onShown,
    required this.doneFolded,
    required this.onDoneFold,
    required this.onAddress,
    required this.left,
  });

  final TrackerBook book;

  /// Tells of the sessions, by whose words some of the board goes: whose a
  /// task closed is, and whether the session that heard the owner lives.
  final Listenable sessions;
  final List<String> paths;
  final AppLocalizations words;
  final void Function(String path) onOpen;

  /// What the sessions of the items of a project do now (`trackerSteps`).
  final Map<int, String> Function(String project) steps;

  /// Whether a group of the epic of a path is open, and a press on its row.
  final bool Function(TrackerEpicGroup group, String path) isShown;
  final void Function(
    TrackerEpicGroup group,
    String path, {
    required bool shown,
  })
  onShown;

  /// Whether what the session closed is folded, and a press on its row.
  final bool doneFolded;
  final ValueChanged<bool> onDoneFold;

  /// Opens the page a number of an item's important fields names.
  final ValueChanged<Uri> onAddress;

  /// The projects where it held items or closed some
  /// ([SessionPanes.leftProjects]).
  final Set<String> left;

  /// The view the owner turned the board to; none for as the settings start
  /// it.
  final HeldView? turned;

  /// The settings, which start the board by what stands on it.
  final WindowValues values;

  /// The key of the session's tabs, as [holds] compares a holder's.
  final String key;

  /// Whether a holder is this session: one of its ids, as the tabs of the
  /// tasks it holds are found ([trackerHolderTabs]).
  final bool Function(String holder) holds;
  final void Function(String project, int number) onOpenItem;

  ({List<TrackerClosedTask> closed, List<TrackerLetGoTask> letGo})
  get _before => trackerTasksHeldBefore(
    lists: book.lists,
    archive: book.archive,
    holds: holds,
  );

  /// The items it holds, in their tabs' order, those whose list is read.
  List<({String project, TrackerItem item})> get _items => [
    for (final path in paths)
      if ((trackerTabOf(path), trackerTabItem(book, path)) case (
        final tab?,
        final item?,
      ))
        (project: tab.project, item: item),
  ];

  /// How the board stands: as [turned], and without it as the settings have
  /// it for tasks alone, by default in full, «сделай у задач по умолчанию
  /// режим "Полностью"», «надо в Беседе, где задача, но нет эпика» (the
  /// owner, 2026-12-26, task 539), or with an epic or a release among what it
  /// holds, by default compact.
  HeldView get view =>
      turned ??
      values.conversationView(
        epic: _items.any((each) => each.item.isEpic || each.item.isRelease),
      );

  /// What stands on the board, by project: the epics it leads with all their
  /// tasks, the other items it holds, and all it closed, but for the tasks
  /// of an epic over them. A project of its own whose archive cannot be read
  /// is there with nothing else too, for the board to say so: what it closed
  /// there is missing. Another's is not, whose failure is no news here.
  List<TrackerBoardPart> get _parts {
    final items = _items;
    // A holder is asked of once: a session closes many tasks.
    final asked = <String, bool>{};
    bool mine(String holder) => asked[holder] ??= holds(holder);
    return [
      for (final list in book.lists)
        if (_partOf(list, [
              for (final (:project, :item) in items)
                if (project == list.project) item,
            ], mine)
            case final part
            when part.places.isNotEmpty ||
                _doneOf(part).isNotEmpty ||
                left.contains(part.project) &&
                    book.archiveProblem(part.project) != null)
          part,
    ];
  }

  static List<TrackerDone> _doneOf(TrackerBoardPart part) =>
      part.done(clock.now());

  TrackerBoardPart _partOf(
    TrackerList list,
    List<TrackerItem> items,
    bool Function(String holder) mine,
  ) {
    final project = list.project;
    final archive = book.archive(project)?.rows ?? const <TrackerArchiveRow>[];
    String epic(int number) => trackerTabPath(project, TrackerNumber(number));
    return (
      project: project,
      list: list,
      places: trackerSessionPlaces(list, items, archive: archive),
      done: (now) => trackerDoneLately(
        list,
        archive,
        now,
        kept: null,
        mine: mine,
        shown: {
          for (final item in items)
            if (item.isEpic) item.folder,
        },
      ),
      folds: (
        isFolded: (group, number) => !isShown(group, epic(number)),
        onFold: (group, number, {required folded}) =>
            onShown(group, epic(number), shown: !folded),
      ),
      steps: steps(project),
      onOpen: (item) {
        final path = trackerTabPath(project, item.ref);
        // A routine is here only while it is held: it has no number to open.
        paths.contains(path) ? onOpen(path) : onOpenItem(project, item.number);
      },
    );
  }

  @override
  Widget board(BuildContext context, {required EdgeInsets padding}) {
    return _SessionBoard(
      key: ValueKey('tracker-session-board:$key'),
      held: this,
      padding: padding,
    );
  }

  /// What [boardOf] builds the board from, compared by `==`.
  Object _shown(BuildContext context) {
    final view = this.view;
    return (
      book: book,
      paths: Same(paths),
      view: view,
      doneFolded: doneFolded,
      parts: Same([
        for (final part in _parts)
          (
            plates: trackerListShown(
              context,
              book,
              part.project,
              view,
              part.steps,
            ),
            // Whose the tasks closed are is read from the sessions, not from
            // the list.
            done: Same([for (final done in _doneOf(part)) done.item.folder]),
            folded: Same([
              for (final (:item, entries: _) in part.places)
                if (item.isEpic)
                  for (final group in TrackerEpicGroup.values)
                    part.folds.isFolded(group, item.number),
            ]),
          ),
      ]),
    );
  }

  TrackerBoard boardOf(EdgeInsets padding) {
    // What it closed is named here: each snapshot is asked for, so that a
    // press on a file its page names reads [folders] and finds it there.
    for (final task in _before.closed) {
      if (task.row case final row?) book.archivedFolder(task.project, row);
    }
    return TrackerBoard(
      // The keys the stages are read under and the timer are the session's.
      key: ValueKey('tracker-board:$key'),
      book: book,
      parts: _parts,
      view: view,
      doneKept: null,
      doneFolded: doneFolded,
      onDoneFold: onDoneFold,
      onAddress: onAddress,
      padding: padding,
    );
  }

  @override
  String get said {
    final parts = _parts;
    if (parts.isEmpty) return '';
    // Its important fields too, which stand on its plate, and no others (task
    // 599).
    String line(TrackerBoardPart part, TrackerItem item) => [
      item.ref.written,
      ?trackerItemFields(words, part.list.workflow, item),
      item.title,
    ].join(' ');
    // The words drawn alone: a task another session renames in a folded group
    // must not let go of what the owner chose.
    // Nor one on a plate of the line, whose words cannot be chosen.
    final titled = view != HeldView.line;
    bool drawn(
      TrackerBoardPart part,
      TrackerItem epic,
      TrackerEpicGroup? under,
    ) => titled && (under == null || !part.folds.isFolded(under, epic.number));
    return [
      view.name,
      for (final part in parts) ...[
        for (final (:item, :entries) in part.places) ...[
          if (titled || item.isEpic || item.isRelease) line(part, item),
          for (final entry in entries)
            ...switch (entry) {
              TrackerEpicTaskEntry(item: final task, :final under)
                  when drawn(part, item, under) =>
                ['${under?.name} ${line(part, task)}'],
              TrackerArchivedTaskEntry(:final row, :final under)
                  when drawn(part, item, under) =>
                ['${row.status?.name} ${line(part, row.toItem())}'],
              _ => const <String>[],
            },
          for (final group in TrackerEpicGroup.values)
            if (item.isEpic && !part.folds.isFolded(group, item.number))
              group.name,
        ],
        if (titled && (!doneFolded || !trackerDoneHasRow(parts, kept: null)))
          for (final done in _doneOf(part)) line(part, done.item),
        if (book.archiveProblem(part.project) case final problem?)
          trackerRefusalReason(words, problem),
      ],
    ].join('\n');
  }

  /// The folders of the tasks it holds, in their tabs' order; then of
  /// those it let go of, live by number, then archived, closed by another,
  /// the latest closed first; and of those it closed, the latest closed
  /// first. An archived one's is its snapshot, once the helper laid it out
  /// ([TrackerBook.archivedFolder]: the first look asks for it). Each
  /// folder once.
  @override
  List<MdTaskFolder> get folders {
    final seen = <String>{};
    final before = _before;
    String? folderOf(String project, String? folder, TrackerArchiveRow? row) =>
        folder ??
        switch (row) {
          final row? => book.archivedFolder(project, row),
          null => null,
        };
    return [
      // A routine's files are named by its key, not by a number `#N/`.
      for (final path in paths)
        if ((trackerTabOf(path), trackerTabFiles(book, path))
            case ((project: _, ref: TrackerNumber(:final value)), final files?)
            when seen.add(files.folder))
          (number: value, folder: files.folder),
      for (final task in before.letGo)
        if (folderOf(task.project, task.folder, task.row) case final folder?
            when seen.add(folder))
          (number: task.number, folder: folder),
      for (final task in before.closed.reversed)
        if (folderOf(task.project, task.folder, task.row) case final folder?
            when seen.add(folder))
          (number: task.number, folder: folder),
    ];
  }

  /// The snapshots of the archived tasks it held before whose folders
  /// [folders] has not got yet, asked for here when nothing asked yet.
  @override
  Future<void>? get foldersPending {
    final before = _before;
    Future<void>? asking(
      String project,
      String? folder,
      TrackerArchiveRow? row,
    ) => switch ((folder, row)) {
      (null, final row?) when book.archivedFolder(project, row) == null =>
        book.archivedFolderAsked(project, row),
      _ => null,
    };
    final asked = [
      for (final task in before.letGo)
        ?asking(task.project, task.folder, task.row),
      for (final task in before.closed)
        ?asking(task.project, task.folder, task.row),
    ];
    // Each completes and never fails (TrackerBook._askSnapshot).
    return asked.isEmpty ? null : asked.wait;
  }

  /// Told at every word of either: who listens selects what it shows.
  @override
  void addListener(VoidCallback listener) {
    book.addListener(listener);
    sessions.addListener(listener);
  }

  @override
  void removeListener(VoidCallback listener) {
    book.removeListener(listener);
    sessions.removeListener(listener);
  }

  // Made anew with each build: the same book and tabs are the same tasks,
  // and the plates keep listening.
  @override
  bool operator ==(Object other) =>
      other is _SessionHeld &&
      identical(other.book, book) &&
      listEquals(other.paths, paths) &&
      other.words == words &&
      other.key == key;

  @override
  int get hashCode => Object.hash(book, Object.hashAll(paths), words, key);
}

/// The board of [held], built again only when what stands on it changed: an
/// epic opened there has as many plates as on its own tab.
class _SessionBoard extends StatefulWidget {
  const _SessionBoard({super.key, required this.held, required this.padding});

  final _SessionHeld held;
  final EdgeInsets padding;

  @override
  State<_SessionBoard> createState() => _SessionBoardState();
}

class _SessionBoardState extends State<_SessionBoard> with TrackerPlatesKept {
  @override
  Widget build(BuildContext context) => TrackerSelector(
    select: (_, _) => widget.held._shown(context),
    builder: (_, shown) => kept((
      held: shown,
      padding: widget.padding,
    ), () => widget.held.boardOf(widget.padding)),
  );
}

/// The open offers of the items a session holds or leads, the tabs
/// [paths] of its tasks and epics ([trackerSessionOffers]), for its
/// Conversation to list under its prompt (task 219), their notes read by
/// [notes]. A decision goes as a press under an offer in its feed sends it
/// ([TrackerBook.decideOffer]), in the owner's [words]; the task it makes
/// is not opened: «Владелец разбирает список подряд и остаётся в Беседе».
/// An answer to a question and an acceptance of a stage go the same way as
/// from the item's tab too (task 267).
/// [onOpenItem] opens an item's tab, as `#12` on the page does.
final class _SessionOffers implements SessionOffers {
  _SessionOffers(
    this.book,
    this.sessions,
    this.notes,
    this.paths,
    this.words,
    this.onOpenItem, {
    required this.session,
    required this.folder,
    required this.rows,
    required this.terminals,
  });

  final TrackerBook book;

  /// Tells of the sessions: whether the one that heard an acceptance lives,
  /// and the names of those that ask.
  final Listenable sessions;
  final TrackerOfferNotes notes;

  /// The session's folder, whose tracker's periodic tasks it may have
  /// proposed edits of (task 334); none for a row with no folder.
  final String? folder;

  /// The panel's rows and the window's terminals now, by which the session a
  /// periodic task's edit names is this row's.
  final List<AgentSession> Function() rows;
  final Iterable<ShellTerminal> Function() terminals;

  /// The row's key.
  @override
  final String session;
  final List<String> paths;
  final AppLocalizations words;
  final void Function(String project, TrackerRef item) onOpenItem;

  /// Asks [notes] for the feeds of those not read, or changed.
  @override
  List<SessionOffer> get offers {
    final offers = sessionOffersOf(
      book,
      key: session,
      held: paths,
      folder: folder,
      rows: rows(),
      terminals: terminals(),
      notes: notes,
      nameOf: (item) => switch (item.session) {
        final holder? => book.sessions?.name(holder),
        null => null,
      },
    );
    notes.want(offers, listOf: book.list);
    return offers;
  }

  @override
  bool get known => trackerSessionOffersKnown(listOf: book.list, held: paths);

  @override
  Future<String?> decide(
    SessionOffer offer,
    TrackerOfferDecision decision,
  ) async {
    // Offers stand on a task, an epic or a release: a routine has edits.
    final number = offer.item.number;
    if (number == null) return null;
    try {
      await book.decideOffer(
        offer.project,
        TrackerDecideOffer(
          number: number,
          offer: offer.offer,
          decision: decision,
        ),
        words: words,
        pressed: false,
      );
    } on Object catch (error) {
      return trackerRefusalSaid(words, error);
    }
    return null;
  }

  /// The edit's print as its note says it: one the task changed since is
  /// refused, as a press under its card is (task 334).
  @override
  Future<String?> decideEdit(
    SessionOffer offer,
    TrackerEditDecision decision,
  ) async {
    final edit = offer.edit;
    if (edit == null) return null;
    try {
      await book.change(
        offer.project,
        TrackerDecideEdit(
          ref: offer.item,
          edit: offer.offer,
          decision: decision,
          base: edit.base,
        ),
        words: words,
        pressed: false,
      );
    } on Object catch (error) {
      return trackerRefusalSaid(words, error);
    }
    return null;
  }

  @override
  Future<String?> answer(SessionOffer offer, int? option, String said) async {
    // Questions stand on a task, an epic or a release, never a routine.
    final number = offer.item.number;
    if (number == null) return null;
    try {
      await book.answerQuestion(
        offer.project,
        TrackerAnswerQuestion(
          number: number,
          offer: offer.offer,
          option: option,
          said: said,
        ),
        words: words,
        pressed: false,
      );
    } on Object catch (error) {
      return trackerRefusalSaid(words, error, answering: true);
    }
    return null;
  }

  @override
  Future<bool>? acceptFirst(
    BuildContext context,
    SessionOffer offer,
    TrackerChange change,
  ) => trackerSendCommentsFirst(
    context,
    book: book,
    project: offer.project,
    change: change,
  );

  @override
  Future<String?> accept(SessionOffer offer, TrackerChange change) async {
    try {
      await book.change(offer.project, change, words: words, pressed: false);
    } on Object catch (error) {
      return trackerRefusalSaid(words, error);
    }
    return null;
  }

  @override
  TrackerAnswerTyped typed(SessionOffer offer) => TrackerAnswerTyped.of(
    book,
    trackerTabPath(offer.project, offer.item),
    offer.offer,
  );

  @override
  void open(String project, TrackerRef item) => onOpenItem(project, item);

  @override
  void addListener(VoidCallback listener) {
    book.addListener(listener);
    sessions.addListener(listener);
    notes.addListener(listener);
  }

  @override
  void removeListener(VoidCallback listener) {
    book.removeListener(listener);
    sessions.removeListener(listener);
    notes.removeListener(listener);
  }

  // Made anew with each build: the same book and tabs are the same offers,
  // and the block keeps listening.
  @override
  bool operator ==(Object other) =>
      other is _SessionOffers &&
      identical(other.book, book) &&
      identical(other.notes, notes) &&
      listEquals(other.paths, paths) &&
      other.words == words &&
      other.session == session &&
      other.folder == folder;

  @override
  int get hashCode =>
      Object.hash(book, notes, Object.hashAll(paths), words, session, folder);
}

/// The tasks of the tracker of a session's folder [cwd], for its
/// conversation's page to name by number; [onOpen] opens a task's tab
/// beside the session's console.
final class _SessionTasks implements ConversationTasks {
  _SessionTasks(this.book, this.cwd, this.onOpen);

  final TrackerBook book;
  final String cwd;
  final void Function(String project, TrackerRef item) onOpen;

  TrackerList? get _list => book.list(cwd);

  /// The numbers the tracker knows, live and archived, not the list's
  /// revision: the page shows the number alone, and a title changed makes
  /// no page anew (codex's review of task 159, finding 3). The list's
  /// revision number would not do either: it starts again from zero with
  /// the helper, and another project's may be the same.
  @override
  TrackerKnownNumbers? get revision => switch (_list) {
    final list? => trackerKnownNumbers(list, book.archive(cwd), book.directory),
    null => null,
  };

  @override
  List<MdLinkName> get names => revision?.names ?? const [];

  /// Live or archived ([TrackerBook.titleOf]).
  @override
  String? titleOf(int number) => book.titleOf(cwd, TrackerNumber(number));

  @override
  void open(TrackerRef item, {String? project}) {
    if (project != null) {
      if (book.knowsProject(project)) onOpen(project, item);
    } else if (_list case final list?) {
      onOpen(list.project, item);
    }
  }

  @override
  bool knowsRoutine(String key) => switch (_list) {
    final list? => list.routine(key) != null || list.closedRoutine(key) != null,
    null => false,
  };

  @override
  void addListener(VoidCallback listener) => book.addListener(listener);

  @override
  void removeListener(VoidCallback listener) => book.removeListener(listener);

  // Made anew with each build: the same book and folder are the same
  // tasks, and the page keeps listening.
  @override
  bool operator ==(Object other) =>
      other is _SessionTasks && identical(other.book, book) && other.cwd == cwd;

  @override
  int get hashCode => Object.hash(book, cwd);
}
