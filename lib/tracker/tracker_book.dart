import 'dart:async';
import 'dart:io';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';

import '../app/action_log.dart';
import '../app/app_controller.dart';
import '../changes/line_comments.dart';
import '../changes/line_drafts.dart';
import '../console/project_history.dart';
import '../core/ipc/helper_client.dart';
import '../core/model/agent_session.dart' show agentVendorFromJson;
import '../core/native/native_control.dart';
import '../l10n/app_localizations.dart';
import '../launch/launch_login.dart';
import '../marks/mark_pictures.dart';
import '../marks/marked_picture.dart';
import '../marks/marked_words.dart';
import '../project/saqlume_folder.dart';
import 'routine_rule_choice.dart';
import 'tracker_acts.dart';
import 'tracker_analytics.dart';
import 'tracker_directory.dart';
import 'tracker_drafts.dart';
import 'tracker_filter.dart' show TrackerShelf;
import 'tracker_folds.dart' show TrackerFoldKey;
import 'tracker_model.dart';
import 'tracker_sessions.dart';

export 'tracker_drafts.dart'
    show
        TrackerDraft,
        TrackerDraftEdit,
        TrackerDraftReply,
        TrackerDrafts,
        TrackerNewDraft,
        trackerMostPictures;

/// Where a tracker tab is read: the feed entry at its top, by its index in
/// the file, and how far the tab is scrolled past that entry's top; with no
/// entry at the top, [offset] is how far the tab is scrolled. [lines] go
/// up from there when the top was on the entry's pictures, which draw no
/// text, as the page's `placeLines` take them. A comment that comes meanwhile goes in
/// above and does not move the place.
typedef TrackerSpot = ({int? entry, double offset, int lines});

/// What starts every line the window types into a session for the owner:
/// the helper keeps such a line out of the epic's feed, where the owner's
/// own words to the lead go (`ownersWordsForTheFeed` in
/// `LiveHelperDaemon+TrackerPrompt.swift`), and the session's instructions
/// name it as the owner's word told by Saqlume.
const trackerToldMark = 'Saqlume: ';

/// The window's access to the task trackers of the projects it watches: what
/// the helper last listed for each, kept current, and the questions and
/// changes that go back to it.
///
/// A project is told by its main checkout, whichever worktree the caller
/// stands in, as the helper tells it.
final class TrackerBook extends ChangeNotifier {
  TrackerBook(
    this._controller, {
    TrackerDrafts? drafts,
    this._logins,
    this._chooseFile,
  }) : _store = drafts,
       _wasConnected = _controller.isConnected {
    _controller.addListener(_onController);
    unawaited(_readDirectory());
  }

  final AppController _controller;

  /// Moves the window's tabs of routines moved apart from the tasks, each
  /// tab's path from its number's to its key's (task 426); set by the
  /// window while it is up.
  void Function(Map<String, String> tabs)? onRoutinesMoved;

  /// The routines moved apart already moved here, as `<project>#<number>`.
  final _routinesMoved = <String>{};

  /// The drafts and the tabs of each routine [moved] names, by project and
  /// number, moved to its key, once each: the helper moved its folder
  /// (`moved_routines` of the snapshot). A project the window does not
  /// watch moves its drafts on disk all the same.
  void _moveRoutines(Map<String, Map<int, String>> moved) {
    final tabs = <String, String>{};
    for (final MapEntry(key: project, value: numbers) in moved.entries) {
      for (final MapEntry(key: number, value: key) in numbers.entries) {
        if (!_routinesMoved.add('$project#$number')) continue;
        final from = TrackerNumber(number);
        final to = TrackerRoutineKey(key);
        final fromPath = trackerTabPath(project, from);
        final toPath = trackerTabPath(project, to);
        tabs[fromPath] = toPath;
        if (_drafts.remove(fromPath) case final draft?) {
          _drafts.putIfAbsent(toPath, () => draft);
        }
        _store?.move(project, from, to);
      }
    }
    if (tabs.isNotEmpty) onRoutinesMoved?.call(tabs);
  }

  /// The window's logins and the panel of a file, for a periodic task's
  /// settings (task 84); none in a book without a window.
  final List<LaunchLogin> Function()? _logins;
  final Future<String?> Function(String startingAt)? _chooseFile;

  /// What a periodic task's settings in [project] offer to choose from.
  RoutineChoices routineChoices(String project) => RoutineChoices(
    logins: _logins?.call() ?? const [],
    chooseFile: _chooseFile,
    startingAt: project,
    awayReturn: _controller.settings.awayReturn,
    deaf: _controller.deafEvents,
  );

  /// Where the tasks' drafts wait over a closed tab and a restart; none in
  /// a book that keeps them for the run only.
  final TrackerDrafts? _store;

  final Map<String, TrackerList> _lists = {};
  final Map<String, Object> _problems = {};

  /// The projects [watch] was called for.
  final Set<String> _watched = {};

  /// By project, the ids of the notes of other sessions' entries the
  /// window took to print (`_printWords`, task 252).
  final Map<String, Set<String>> _wordsPrinted = {};

  /// What the snapshot said of each project the last time it was looked at.
  final Map<String, int> _seen = {};

  /// By project, the mark of the words for its sessions the last list was
  /// read by (`Snapshot.sessionWords`).
  final Map<String, int> _wordsSeen = {};

  /// The projects being read, each done when its reading ends, and those
  /// that asked again meanwhile.
  final Map<String, Completer<void>> _reading = {};
  final Set<String> _readAgain = {};

  /// The revision the snapshot named while a read was under way, for the read
  /// to be judged against when it ends.
  final Map<String, int> _named = {};

  /// What [projectOf] said of each path asked about, and whether each
  /// project's tracker folder was there when last looked at.
  final Map<String, String> _keys = {};
  final Map<String, bool> _folders = {};

  /// What the disk said of `.saqlume` of a project ([hasHome],
  /// [hasRoutines]), and the revision the snapshot named then.
  final Map<String, ({bool home, bool routines, int? at})> _homes = {};

  /// The refusals [noteRefusal] keeps, by project.
  final Map<String, Object> _refusals = {};

  /// The comments left unsent, by tab: see [draft].
  final Map<String, TrackerDraft> _drafts = {};

  /// See [lineDrafts].
  final Map<(String, int), LineDrafts> _lineDrafts = {};

  /// The comments on the changes of sessions, by the name the helper keeps
  /// those under (task 453).
  final Map<String, LineDrafts> _sessionDrafts = {};

  /// The tabs whose draft is known this run, from the disk or put here:
  /// none, if so, is no reason to ask the disk.
  final Set<String> _draftsKnown = {};

  /// The tabs whose draft changed since it was last written to the disk.
  final Set<String> _draftsChanged = {};

  /// The new tasks and epics written and not yet made, by tab: see
  /// [newDraft].
  final Map<String, TrackerNewDraft> _newDrafts = {};

  /// The tabs whose new item's draft is known this run, from the disk or
  /// put here, as [_draftsKnown].
  final Set<String> _newKnown = {};

  /// The tabs whose new item's draft changed since it was last written.
  final Set<String> _newChanged = {};

  /// The last draft id [newDraftId] gave, past those waiting on the disk
  /// once it is asked first; null before then.
  int? _newIds;

  /// The tabs whose comment their view is sending: see [sendingDraft].
  final _sending = <String, Completer<void>>{};

  /// Where each tab was read, by tab: see [spot].
  final Map<String, TrackerSpot> _spots = {};

  /// What is open in each tab's feed, by tab: see [opened].
  final Map<String, Set<TrackerFoldKey>> _opened = {};

  /// The entries whose answers are listed in each tab's feed, by tab: see
  /// [unfolded].
  final Map<String, Set<TrackerFoldKey>> _unfolded = {};

  /// The wait of each epic the owner went from to its tasks, by tab: see
  /// [waitSeen].
  final Map<String, ({String? gate, int? since, Set<int> offers})> _waitsSeen =
      {};

  /// The tags each project's tracker block is narrowed to, by project: see
  /// [tags].
  final Map<String, Set<String>> _tags = {};

  /// [justAdded] by the main checkout.
  final Map<String, int> _justAdded = {};

  /// The words each project's tracker block is searched by: see [search].
  final Map<String, String> _searches = {};

  /// The archive's rows read of each project: see [archive].
  final Map<String, TrackerArchiveRows> _archives = {};

  /// The archive's version each project's list last named, and the one
  /// its rows are read at: a stale page moves the second on to the
  /// helper's version before a list names it.
  final Map<String, String?> _archiveListed = {};
  final Map<String, String> _archiveWanted = {};

  /// The projects whose archive is being read, each done when its
  /// reading ends.
  final Map<String, Completer<void>> _archiveReading = {};

  /// Why the last page of each project's archive failed: see
  /// [archiveProblem].
  final Map<String, Object> _archiveProblems = {};

  /// The items a session was launched for and has not taken yet, by
  /// project and number: the holder each had then, and the timer that
  /// forgets it. See [starting].
  final Map<(String, int), ({String? holder, Timer forget})> _starting = {};

  bool _wasConnected;

  /// The snapshot's `trackerWorkflowMark` as last heard.
  int _workflowMark = 0;

  /// Moves when the workflow outside every project's folder changed (the
  /// snapshot's mark): the workflow dialog reads the files again by it.
  /// The book tells its listeners when it moves.
  int get workflowMark => _controller.snapshot?.trackerWorkflowMark ?? 0;

  /// The projects with a tracker, whose tasks the words of a page may name,
  /// `tez#41` (task 527); null before the helper said them, and with one
  /// that has no such answer.
  TrackerDirectory? get directory => _directory;
  TrackerDirectory? _directory;

  /// Whether [project] is one of [directory]'s: the only ones a link
  /// written in a page opens.
  bool knowsProject(String project) => _directory?.of(project) != null;

  /// The snapshot's `trackerDirectoryMark` [_directory] was asked at: zero
  /// before the first asking and after the helper came back, whose count
  /// begins again.
  int _directoryMark = 0;
  bool _directoryReading = false;
  bool _disposed = false;

  /// The window's sessions: whose console is in the window, for [change] to
  /// type the owner's words into, and how ▶ of a row starts one. None, and
  /// the helper leaves every note itself.
  TrackerSessions? sessions;

  /// Whether the helper is there to ask; listeners are told when that changes.
  bool get connected => _controller.isConnected;

  /// What the helper last listed for [project], or null before it did.
  TrackerList? list(String project) => _lists[_keyOf(project)];

  /// Every list the helper last answered, one for each project.
  Iterable<TrackerList> get lists => _lists.values;

  /// The archive's rows of [project] read so far, or null before any were,
  /// and while the helper has no index to read. They are read by pages
  /// after every list whose [TrackerList.archiveVersion] differs from the
  /// one read; listeners are told after each page. While a version is read
  /// the rows of the one before stay, and [TrackerArchiveRows.complete] is
  /// false.
  TrackerArchiveRows? archive(String project) => _archives[_keyOf(project)];

  /// The title of the item [ref] names of [project]: live, as the list has
  /// it, else as the archive's rows read have it, a routine's as its own
  /// archive does; null when neither has it.
  String? titleOf(String project, TrackerRef ref) {
    final key = _keyOf(project);
    final list = _lists[key];
    return switch (ref) {
      TrackerNumber(:final value) =>
        list?.itemOf(ref)?.title ?? _archives[key]?.row(value)?.title,
      TrackerRoutineKey(:final value) =>
        list?.routine(value)?.title ?? list?.closedRoutine(value)?.title,
    };
  }

  /// Why the last page of [project]'s archive could not be read, the
  /// helper gone or refusing it; null once a page is read again, which the
  /// next list asks for. Meanwhile [archive] keeps what was read, not
  /// complete.
  Object? archiveProblem(String project) => _archiveProblems[_keyOf(project)];

  /// Whether [project]'s archive is being read: a list named a version not
  /// read whole yet, and no page of it has failed since ([archiveProblem]).
  bool archiveReading(String project) {
    final key = _keyOf(project);
    final wanted = _archiveWanted[key];
    if (wanted == null || _archiveProblems.containsKey(key)) return false;
    final read = _archives[key];
    return read == null || read.version != wanted || !read.complete;
  }

  /// The row of archived item [number] of [project] among the rows read,
  /// or null.
  TrackerArchiveRow? archived(String project, int number) =>
      _archives[_keyOf(project)]?.row(number);

  /// The folder, absolute, of the snapshot of archived [row] of [project],
  /// where the helper lays its files out to read; null until the helper
  /// said it, and for a snapshot the history lost or a refusal. The first
  /// call asks the helper ([archivedTask]) and tells the listeners once it
  /// answers: a Conversation reads a file named alone in the folders of
  /// the tasks its session held before too, the ones it closed among them
  /// (task 182).
  ///
  /// The helper answers by number, with the row it has now: one whose
  /// commit is not [row]'s is of another close of the item, reopened and
  /// closed again since the rows here were read. Its folder is not
  /// [row]'s: it is kept for the row it is of, and the list is read again,
  /// whose archive brings that row (the first review of task 182, finding
  /// 4: the folder of the newer close stood for the older row).
  String? archivedFolder(String project, TrackerArchiveRow row) {
    final key = (_keyOf(project), row.number, row.commit);
    if (_snapshotFolders.containsKey(key)) return _snapshotFolders[key];
    _snapshotFolders[key] = null;
    final answered = Completer<void>();
    _snapshotsAsked[key] = answered;
    // Asked after the build that called this: a summary asks while it is
    // built, and the request tells the controller's listeners.
    scheduleMicrotask(
      () => unawaited(_askSnapshot(project, row, key, answered)),
    );
    return null;
  }

  /// Done once the helper answered for the snapshot of archived [row] of
  /// [project] that [archivedFolder] asked for, and the folder it told is
  /// [archivedFolder]'s; null when it is not being asked. A Command-click
  /// on a file named alone waits for it: the first opened another file of
  /// the name, the session's, before the snapshot's folder came (the
  /// second review of task 182, finding 1).
  Future<void>? archivedFolderAsked(String project, TrackerArchiveRow row) =>
      _snapshotsAsked[(_keyOf(project), row.number, row.commit)]?.future;

  /// Asks the helper for the snapshot of [row] under [key] and keeps its
  /// folder, as [archivedFolder] says; [answered] completes after it, the
  /// list read again first when the helper answered for another close, so
  /// that its row names the folder by then.
  Future<void> _askSnapshot(
    String project,
    TrackerArchiveRow row,
    (String, int, String) key,
    Completer<void> answered,
  ) async {
    try {
      if (_disposed) return;
      final TrackerTask task;
      try {
        task = await archivedTask(project, TrackerNumber(row.number));
      } on Object {
        // Asked once: a refusal stays the answer for this run.
        return;
      }
      if (_disposed) return;
      final commit = task.row?.commit;
      if (commit != null && commit != row.commit) {
        if (!task.lost && task.folder.isNotEmpty) {
          _snapshotFolders[(key.$1, row.number, commit)] = task.folder;
        }
        await _read(key.$1);
        await _archivedRowRead(key.$1, row.number, commit);
        return;
      }
      if (task.lost || task.folder.isEmpty) return;
      _snapshotFolders[key] = task.folder;
      _notify();
    } finally {
      _snapshotsAsked.remove(key);
      answered.complete();
    }
  }

  /// Done once [key]'s archive has the row of [number] at [commit], or
  /// once nothing being read may bring it: no list and no page of the
  /// archive out, which a failure ends too. The list read after another
  /// close's answer names its archive, whose rows come by pages after the
  /// list: the wait ended with the list, the book still had the older row,
  /// and a Command-click went on to the session's file of the name (the
  /// third review of task 182, finding 5).
  Future<void> _archivedRowRead(String key, int number, String commit) async {
    while (!_disposed && _archives[key]?.row(number)?.commit != commit) {
      final out = _reading[key] ?? _archiveReading[key];
      if (out == null) return;
      await out.future;
    }
  }

  /// The folders [archivedFolder] was told, by project, number and the
  /// row's commit; null while asked or for none.
  final Map<(String, int, String), String?> _snapshotFolders = {};

  /// The answers [archivedFolder] waits for, by the same key
  /// ([archivedFolderAsked]).
  final Map<(String, int, String), Completer<void>> _snapshotsAsked = {};

  /// Why the last reading of [project] failed, or else why a change no
  /// view was there to hear was refused ([noteRefusal]); null when neither.
  /// The error itself: what shows it says it in the owner's language
  /// (`trackerRefusalSaid`).
  Object? problem(String project) {
    final key = _keyOf(project);
    return _problems[key] ?? _refusals[key];
  }

  /// Whether the project has a tracker folder. The first call reads the disk,
  /// not the helper, so a block knows its mode before the helper answers; the
  /// answer is then kept, because blocks ask from `build`. It is read again
  /// by [watch], after a [change], with every list the helper answers,
  /// when the snapshot's revision for the project changes and, while there is
  /// none, now and then ([_foldersCame]).
  bool hasFolder(String project) {
    final key = _keyOf(project);
    return _folders[key] ??= _folderExists(key);
  }

  /// Whether the project has the folder its tracker, routines and queues lie
  /// in: its list is worth reading, with no tracker too (task 616). Read of
  /// the disk as [hasFolder] is, and again, while there is none, when the
  /// snapshot first names a revision of the project, a session having made
  /// its first routine, and now and then ([_foldersCame]).
  bool hasHome(String project) => _homeOf(_keyOf(project)).home;

  /// Whether the project has a routine, live or closed: by its list, and by
  /// the disk before that is read.
  bool hasRoutines(String project) {
    final key = _keyOf(project);
    return switch (_lists[key]) {
      final list? => list.hasRoutines,
      null => _homeOf(key).routines,
    };
  }

  ({bool home, bool routines, int? at}) _homeOf(String key) =>
      _homes[key] ??= _readHome(key);

  ({bool home, bool routines, int? at}) _readHome(String key) {
    final folder = saqlumeFolderOf(key);
    final home = Directory(folder).existsSync();
    return (
      home: home,
      routines: home && Directory('$folder/routines').existsSync(),
      at: _controller.snapshot?.trackers[key],
    );
  }

  /// Whether a tracker may be kept for [project]: in a git project, its
  /// main checkout's, and outside git the folder itself (the owner's word of
  /// 2026-11-20: «пусть будет»), but not the home folder or the root of the
  /// disk, which the helper refuses: its watch would hear everything under
  /// them.
  bool canKeep(String project) {
    final key = _keyOf(project);
    if (key == '/' || key.isEmpty) return false;
    final home = Platform.environment['HOME'];
    return home == null || _trimmed(key) != _trimmed(home);
  }

  static String _trimmed(String path) => path.length > 1 && path.endsWith('/')
      ? path.substring(0, path.length - 1)
      : path;

  /// What the tracker tab [tab] (`trackerTabPath`) left unsent: the
  /// comment, the pictures waiting for it, in the order pasted, and the
  /// files, the entry it answers or the one edited; null when there is
  /// none.
  ///
  /// A tab's view is let go whenever another tab is shown; the draft stays
  /// here, and comes back with the tab. Closed, or the window quit, it
  /// waits on the disk ([saveDrafts]) and comes back from there: «должны
  /// сохраняться… при переключении вкладок и перезагрузке» (the owner's
  /// task 209).
  TrackerDraft? draft(String tab) {
    if (_draftsKnown.add(tab)) {
      final store = _store, task = trackerTabOf(tab);
      if (store != null && task != null && !_disposed) {
        final kept = store.of(_keyOf(task.project), task.ref);
        if (kept != null) _drafts[tab] = kept;
      }
    }
    return _drafts[tab];
  }

  /// Keeps [draft] as [tab]'s; an empty one, or none, is none. The view
  /// keeps it current as it changes, and deletes a picture it lets go of
  /// itself. A file is the owner's own and is never deleted. The answers
  /// typed under the item's questions stay as they are: they are
  /// [keepAnswer]'s, not the comment field's.
  ///
  /// The view of [tab] hears it ([listenDraft]), unless it is [by] it.
  void putDraft(String tab, TrackerDraft? draft, {Object? by}) {
    if (_disposed) return;
    final was = this.draft(tab);
    final answers = this.draft(tab)?.answers ?? const <int, String>{};
    _putDraft(
      tab,
      answers.isEmpty
          ? draft?.withAnswers(const {})
          : (draft ?? const TrackerDraft()).withAnswers(answers),
    );
    if (_drafts[tab] == was) return;
    for (final heard in [...?_draftHeard[tab]]) {
      heard(by);
    }
  }

  /// The files remarks were made on moved where [to] says, null for one that
  /// did not: an item's folder was renamed (task 647).
  void moveMarked(String? Function(String source) to) {
    for (final MapEntry(key: tab, value: draft) in [..._drafts.entries]) {
      final words = draft.words, moved = words.moved(to);
      if (!identical(moved, words)) putDraft(tab, draft.withWords(moved));
    }
  }

  final _draftHeard = <String, List<void Function(Object? by)>>{};

  /// [heard] is told of each change of [tab]'s draft ([putDraft]), and by
  /// whom: a remark put in while the view stands would be wiped by its next
  /// letter (task 647).
  void listenDraft(String tab, void Function(Object? by) heard) =>
      (_draftHeard[tab] ??= []).add(heard);

  /// [heard] is told no more of [tab]'s draft.
  void unlistenDraft(String tab, void Function(Object? by) heard) {
    final all = _draftHeard[tab];
    all?.remove(heard);
    if (all != null && all.isEmpty) _draftHeard.remove(tab);
  }

  void _putDraft(String tab, TrackerDraft? draft) {
    final kept = draft == null || draft.isEmpty ? null : draft;
    if (_drafts[tab] == kept) return;
    if (kept == null) {
      _drafts.remove(tab);
    } else {
      _drafts[tab] = kept;
    }
    _draftsChanged.add(tab);
  }

  /// The comments on what task [number] of [project] changed, not sent yet
  /// (task 382): one for its tab of changes and for the feed, kept over a
  /// restart.
  LineDrafts lineDrafts(String project, int number) {
    final key = _keyOf(project);
    return _lineDrafts[(key, number)] ??= LineDrafts(
      _store?.lines(key, number),
    );
  }

  /// Sends the drafts [only], or all of them, of the owner's comments on what
  /// task [number] of [project] changed, in one packet with their words to
  /// all; with [returning] the task goes back to that stage. Sent once: a
  /// packet whose answer was lost is looked for before another goes, and
  /// again when this one's is. A refusal leaves the drafts as they were.
  Future<void> sendLineComments(
    String project,
    int number, {
    Iterable<String>? only,
    String? returning,
    AppLocalizations? words,
  }) async {
    await _sendPack(
      lineDrafts(project, number),
      only: only,
      returning: returning,
      there: () async {
        final task = await this.task(project, TrackerNumber(number));
        return (task.lineComments, task.packetsThere);
      },
      send: (pack) => change(
        project,
        TrackerLineComments(
          number: number,
          id: pack.id,
          words: pack.words,
          comments: _newOf(pack),
          returning: returning,
        ),
        words: words,
      ),
    );
  }

  static List<LineCommentSent> _newOf(LinePack pack) => [
    for (final draft in pack.comments)
      if (draft.place case final place?)
        NewLineComment(id: draft.id, place: place, text: draft.text)
      else
        MoreToLineComment(comment: draft.comment!, text: draft.text),
  ];

  /// Sends the drafts [only] of [drafts], or all of them, in one packet, by
  /// [send], once: see [sendLineComments]. [there] says what got there, and
  /// the packets whose sending is done.
  static Future<void> _sendPack(
    LineDrafts drafts, {
    required Iterable<String>? only,
    String? returning,
    required Future<(LineComments, Set<int>)> Function() there,
    required Future<void> Function(LinePack pack) send,
  }) async {
    Future<void> reconcile() async {
      final (sent, packets) = await there();
      drafts
        ..reconcile(sent, packets)
        ..save();
    }

    if (drafts.pending != null) await reconcile();
    final pack = drafts.pack(
      only ?? [for (final draft in drafts.ready) draft.id],
      returning: returning,
    );
    if (pack.comments.isEmpty) return;
    try {
      await send(pack);
    } on Object {
      try {
        await reconcile();
      } on Object {
        // Looked for again before the next one goes.
      }
      if (drafts.pending?.id == pack.id) rethrow;
      return;
    }
    drafts
      ..arrived(pack)
      ..save();
  }

  /// The comments on what the helper keeps of session [session]
  /// (`AgentSession.changesKey`) in [project] under the name [record], not
  /// sent yet (task 453): as [lineDrafts].
  LineDrafts sessionLineDrafts(String project, String session, String record) =>
      _sessionDrafts[record] ??= LineDrafts(
        _store?.sessionLines(_keyOf(project), session, record),
      );

  /// Sends the drafts [only] of [sessionLineDrafts], as [sendLineComments]
  /// does those of a task, and prints them into the console the session has
  /// in [process]: there, the helper leaves the session no note.
  Future<void> sendSessionComments(
    String project,
    String session,
    String record, {
    Iterable<String>? only,
    TrackerProcess? process,
  }) => _sendPack(
    sessionLineDrafts(project, session, record),
    only: only,
    there: () => sessionComments(session, record),
    send: (pack) async {
      final holder = session.replaceFirst('-', ' ');
      final answer = await _controller.sendSessionComments(
        session,
        record,
        {
          'id': pack.id,
          if (pack.words.isNotEmpty) 'words': pack.words,
          'comments': [for (final one in _newOf(pack)) one.toJson()],
        },
        typed: sessions?.consoleOf(holder, process)?.types ?? false,
        process: process,
      );
      if (answer case {
        'packet': final int packet,
        'text': final String text,
        'word': {'id': final String id, 'session': final String to},
      }) {
        unawaited(
          _printPacket(
            _keyOf(project),
            TrackerStageEvent(
              id: id,
              number: packet,
              session: to,
              text: text,
              process: process,
            ),
          ),
        );
      }
    },
  );

  /// Prints [packet] as [_printEvents] does, once its console takes words:
  /// waited for as the owner's words wait ([_type]).
  Future<void> _printPacket(String key, TrackerStageEvent packet) async {
    final sessions = this.sessions;
    var waited = Duration.zero;
    while (sessions != null && waited < sessions.typingPatience) {
      final input = sessions.consoleOf(packet.session, packet.process);
      if (input == null || input.ready || input.drafting || _asks(input)) break;
      await Future<void>.delayed(sessions.typingPause);
      if (_disposed) return;
      waited += sessions.typingPause;
    }
    if (waited > Duration.zero &&
        (await _eventsWait(key, [packet.id])).contains(packet.id)) {
      return;
    }
    if (!_disposed) await _printEvents(key, [packet]);
  }

  /// The comments sent on what is kept of session [session] under the name
  /// [record], and their packets.
  Future<(LineComments, Set<int>)> sessionComments(
    String session,
    String record,
  ) async {
    final answer = await _controller.sessionComments(session, record);
    final sent = LineComments.tryFromJson(answer['line_comments']);
    if (sent == null) {
      throw const HelperProtocolException(
        'invalid_response',
        'session_comments without line_comments',
      );
    }
    return (sent, {for (final packet in sent.packets) packet.number});
  }

  /// The comments never sent on what sessions of [project] changed, whose
  /// changes the helper keeps no more (task 453).
  Future<List<LineDrafts>> lostComments(String project) async {
    final key = _keyOf(project);
    final lost = <LineDrafts>[];
    for (final (:session, :record)
        in _store?.sessionsLines(key) ??
            const <({String session, String record})>[]) {
      try {
        await _controller.sessionComments(session, record);
        continue;
      } on HelperProtocolException catch (error) {
        if (error.code != 'session_changes_gone') continue;
      } on HelperDisconnectedException {
        return lost;
      }
      if (_disposed) return const [];
      final drafts = _sessionDrafts[record] ??= LineDrafts(
        _store?.sessionLines(key, session, record, looks: true),
      );
      if (drafts.written.isNotEmpty) lost.add(drafts);
    }
    return lost;
  }

  /// What the owner typed as their own answer to question [question] of the
  /// item of [tab] and did not send (task 267): one for its feed and its
  /// session's Conversation, kept as the tab's draft is.
  String answerDraft(String tab, int question) =>
      draft(tab)?.answers[question] ?? '';

  /// Told when an answer typed changes ([answerDraft]): the field under the
  /// same question elsewhere shows it too.
  Listenable get answersTyped => _answersTyped;
  final _answersTyped = _Typed();

  /// Keeps [text] as [answerDraft] of [question]; empty, there is none.
  void keepAnswer(String tab, int question, String text) {
    if (_disposed || answerDraft(tab, question) == text) return;
    final kept = draft(tab) ?? const TrackerDraft();
    _putDraft(
      tab,
      kept.withAnswers(<int, String>{
        for (final MapEntry(:key, :value) in kept.answers.entries)
          if (key != question) key: value,
        if (text.isNotEmpty) question: text,
      }),
    );
    _answersTyped.tell();
  }

  /// Forgets the answers typed to the questions of [list] that wait for
  /// none any more: answered, taken back, or gone with their item.
  void _forgetAnswers(String key, TrackerList list) {
    for (final MapEntry(key: tab, value: draft) in [..._drafts.entries]) {
      if (draft.answers.isEmpty) continue;
      final at = trackerTabOf(tab);
      if (at == null || _keyOf(at.project) != key) continue;
      final asked = {...?list.itemOf(at.ref)?.askedQuestions};
      if (draft.answers.keys.every(asked.contains)) continue;
      _putDraft(
        tab,
        draft.withAnswers(<int, String>{
          for (final MapEntry(:key, :value) in draft.answers.entries)
            if (asked.contains(key)) key: value,
        }),
      );
      _answersTyped.tell();
    }
  }

  /// Keeps [text], [pictures] and [files] as [tab]'s comment, no entry
  /// answered or edited; with none there is none ([putDraft]).
  void keepDraft(
    String tab, {
    required String text,
    List<String> pictures = const [],
    List<String> files = const [],
    List<MarkedPicture> marked = const [],
    Object? by,
  }) => putDraft(
    tab,
    TrackerDraft(
      text: text,
      pictures: List.unmodifiable(pictures),
      files: List.unmodifiable(files),
      marked: List.unmodifiable(marked),
    ),
    by: by,
  );

  /// Writes [tab]'s draft to the disk, if it changed since it was last
  /// written: its tab closed, or showing another task.
  void saveDraft(String tab) {
    final store = _store;
    final task = trackerTabOf(tab);
    // Gone, the book holds no draft: none would drop the disk's.
    if (_disposed || store == null || task == null) return;
    if (!_draftsChanged.remove(tab)) return;
    final project = _keyOf(task.project);
    switch (_drafts[tab]) {
      case final draft?:
        store.keep(project, task.ref, draft);
      case null:
        store.drop(project, task.ref);
    }
  }

  /// Writes every draft changed since it was last written: the window
  /// quits, and nothing goes by itself: «недописанное само не уходит: ни
  /// при уходе с вкладки, ни по ⌘Q» (the owner's task 209). A new item
  /// written and not made waits too, its tab with it (the owner's task 336).
  void saveDrafts() {
    [..._draftsChanged].forEach(saveDraft);
    for (final drafts in [..._lineDrafts.values, ..._sessionDrafts.values]) {
      drafts.save();
    }
    final store = _store;
    if (_disposed || store == null) return;
    for (final path in [..._newChanged]) {
      _newChanged.remove(path);
      switch (_newDrafts[path]) {
        case final draft?:
          store.keepNew(path, draft);
        case null:
          store.dropNew(path);
      }
    }
  }

  /// Whether [tab]'s view is sending its comment, or making its new task
  /// or epic: a new item's view shown again meanwhile does not make it
  /// twice ([sendingDraftOf]).
  void sendingDraft(String tab, {required bool sending}) {
    if (sending) {
      _sending.putIfAbsent(tab, Completer.new);
    } else {
      _sending.remove(tab)?.complete();
    }
  }

  /// Whether [tab]'s view is sending: see [sendingDraft].
  bool sendingDraftOf(String tab) => _sending.containsKey(tab);

  /// The remarks on places of pictures and pages in the comments not sent,
  /// by their tabs (task 647); none without a disk for the drafts.
  late final MarkedDrafts<String>? marks = switch (_store) {
    TrackerDrafts(:final directory, pasteFolder: final into?) => MarkedDrafts(
      pictures: MarkPictures(placeMarksFolder(directory)),
      into: into,
      most: trackerMostPictures,
      of: (tab) => draft(tab)?.words,
      put: (tab, words) =>
          putDraft(tab, (draft(tab) ?? const TrackerDraft()).withWords(words)),
      letGo: _deletePicture,
      busy: (tab) => _sending[tab]?.future,
    ),
    _ => null,
  };

  /// The clean copies of the pictures of the drafts known that remarks were
  /// made on, and of those on the disk.
  Set<String> get cleanPictures => {
    for (final draft in _drafts.values)
      for (final picture in draft.marked) picture.clean,
    ...?_store?.cleanPictures,
  };

  /// A draft id new in this run, `d1`, `d2`, …, for the tab of a new task
  /// or epic (`trackerNewTabPath`), past the ids of the drafts that wait on
  /// the disk ([saveDrafts]): their tabs come back after a restart.
  String newDraftId() {
    final last = _newIds ?? (_disposed ? null : _store?.lastNewId()) ?? 0;
    final next = last + 1;
    _newIds = next;
    return 'd$next';
  }

  /// What the new task or epic written in the tab [path]
  /// (`trackerNewTabPath`) holds, or null when it holds nothing. The view is
  /// let go whenever another tab is shown; the draft stays here, and comes
  /// back with the tab. Written at the quit, it waits on the disk and
  /// comes back from there after the start (the owner's task 336).
  TrackerNewDraft? newDraft(String path) {
    if (_newKnown.add(path) && !_disposed) {
      if (_store?.newOf(path) case final kept?) _newDrafts[path] = kept;
    }
    return _newDrafts[path];
  }

  /// Keeps [title], [body], the [folder] the owner named, null while it
  /// follows the title, the [tags] as typed, the kind, none till one is
  /// chosen, whether it is put off, the [epic] it goes into, an `int` or
  /// null outside epics, the one its tab's path names when not given, its
  /// [release] and the release it was [foundIn], as the draft of the tab
  /// [path]; with all of them as a new tab has them, the kind none or the
  /// project's default ([trackerDefaultType]), there is none.
  void keepNewDraft(
    String path, {
    required String title,
    required String body,
    String? folder,
    String tags = '',
    TrackerTypeKey? type,
    bool deferred = false,
    Object? epic = _epicOfTab,
    int? release,
    int? foundIn,
    RoutineFormText? routine,
  }) {
    if (_disposed) return;
    final was = newDraft(path);
    final tab = trackerNewTabOf(path);
    final ofTab = tab?.epic;
    final into = identical(epic, _epicOfTab) ? ofTab : epic as int?;
    if (title.isEmpty &&
        body.isEmpty &&
        folder == null &&
        tags.isEmpty &&
        (type == null ||
            type ==
                trackerDefaultType(tab == null ? null : list(tab.project))) &&
        !deferred &&
        into == ofTab &&
        release == null &&
        foundIn == null &&
        routine == null) {
      _newDrafts.remove(path);
    } else {
      _newDrafts[path] = (
        title: title,
        body: body,
        folder: folder,
        tags: tags,
        type: type,
        deferred: deferred,
        epic: into,
        release: release,
        foundIn: foundIn,
        routine: routine,
      );
    }
    if (_newDrafts[path] != was) _newChanged.add(path);
  }

  /// [keepNewDraft]'s epic when none is given: its tab's.
  static const _epicOfTab = Object();

  /// Forgets the draft of the tab [path]: made, or thrown away. It leaves
  /// the disk at once (the owner's task 336, requirement 3).
  void dropNewDraft(String path) {
    _newDrafts.remove(path);
    _newKnown.add(path);
    _newChanged.remove(path);
    if (!_disposed) _store?.dropNew(path);
  }

  /// Whether the tab [path] holds words of a new task or epic, more than
  /// spaces: the window asks before it closes such a tab.
  bool hasNewDraftText(String path) => switch (newDraft(path)) {
    final draft? =>
      draft.title.trim().isNotEmpty ||
          draft.body.trim().isNotEmpty ||
          (draft.folder ?? '').trim().isNotEmpty ||
          trackerTagsOf(draft.tags).isNotEmpty ||
          (draft.routine?.command ?? '').trim().isNotEmpty,
    null => false,
  };

  /// The tags ticked in the filter of [shelf]'s block of [project]'s
  /// tracker (tasks 82 and 125): it shows the tasks that carry any of them,
  /// and every task when none is ticked. Not kept past the run: a narrowed
  /// list the owner did not ask for this time would hide tasks.
  Set<String> tags(
    String project, {
    TrackerShelf shelf = TrackerShelf.backlog,
  }) => _tags[_filterKey(project, shelf)] ?? const {};

  /// The task the window added last in [project] ([add] of a
  /// [TrackerAddTask]) while the tracker block has not yet brought it into
  /// view (task 82, «после заведения новой задачи скроллить на неё», the
  /// owner 2026-12-04): the block's rows scroll to it, and the block says
  /// that the filter hides it. A task a session adds is not one.
  int? justAdded(String project) => _justAdded[_keyOf(project)];

  /// Forgets [justAdded] of [project] while it is still [number]: its row
  /// was brought into view, or the filter changed and still hides it.
  void dropJustAdded(String project, int number) {
    final key = _keyOf(project);
    if (_justAdded[key] != number) return;
    _justAdded.remove(key);
    _notify();
  }

  /// Ticks [tags] in the filter of [shelf]'s block of [project] in place of
  /// those it had.
  void setTags(
    String project,
    Set<String> tags, {
    TrackerShelf shelf = TrackerShelf.backlog,
  }) {
    final key = _filterKey(project, shelf);
    if (setEquals(_tags[key] ?? const <String>{}, tags)) return;
    if (tags.isEmpty) {
      _tags.remove(key);
    } else {
      _tags[key] = Set.unmodifiable(tags);
    }
    _notify();
  }

  /// A press on [tag] of [project], in a row, a card or a task's tab: ticks
  /// only it, or none when it is the only one ticked already, whatever its
  /// case. «при нажатии на тег, показывать все задачи по этому тегу» (task
  /// 30 of the tracker, 2026-11-30); «отмечает в меню только этот тег;
  /// нажатие на него же снимает» (task 82).
  /// The tag goes to the filter of [shelf]'s block, the one the row stands
  /// in or the task's status holds (task 125).
  void pressTag(
    String project,
    String tag, {
    TrackerShelf shelf = TrackerShelf.backlog,
  }) {
    final ticked = tags(project, shelf: shelf);
    final only =
        ticked.length == 1 && ticked.single.toLowerCase() == tag.toLowerCase();
    setTags(project, only ? const {} : {tag}, shelf: shelf);
  }

  /// The words [shelf]'s block of [project]'s tracker is searched by, empty
  /// for none (tasks 82 and 125). Not kept past the run, as [tags].
  String search(String project, {TrackerShelf shelf = TrackerShelf.backlog}) =>
      _searches[_filterKey(project, shelf)] ?? '';

  /// Searches [shelf]'s block of [project]'s tracker by [words]; empty ones
  /// search no more.
  void setSearch(
    String project,
    String words, {
    TrackerShelf shelf = TrackerShelf.backlog,
  }) {
    final key = _filterKey(project, shelf);
    if ((_searches[key] ?? '') == words) return;
    if (words.isEmpty) {
      _searches.remove(key);
    } else {
      _searches[key] = words;
    }
    _notify();
  }

  /// Where the tracker tab [tab] was read when it was last scrolled, or
  /// null when it never was: it is shown there again when it comes back.
  TrackerSpot? spot(String tab) => _spots[tab];

  /// Keeps [spot] as where [tab] is read.
  void keepSpot(String tab, TrackerSpot spot) {
    if (!_disposed) _spots[tab] = spot;
  }

  /// The tabs whose feed shows the owner's words to the session's console
  /// among its entries: see [wordsShown].
  final Set<String> _wordsShown = {};

  /// Whether the feed of the tracker tab [tab] shows the owner's words to
  /// the session's console, kept beside its entries (task 447): as the
  /// button of its bar left it, till the tab is closed.
  bool wordsShown(String tab) => _wordsShown.contains(tab);

  /// Keeps whether [tab] shows them.
  void showWords(String tab, {required bool shown}) {
    if (_disposed) return;
    shown ? _wordsShown.add(tab) : _wordsShown.remove(tab);
  }

  /// The tabs to show their first open offer once their feed is up: an
  /// offers pill pressed on a row or a card (task 167); by tab, the
  /// question a card's «Answer first» named, else null (codex review of
  /// task 267, finding 5).
  final Map<String, int?> _offersAsked = {};

  /// Asks the tracker tab [tab] to show its first open offer, or
  /// [question] when it names one.
  void askOffers(String tab, {int? question}) {
    if (_disposed) return;
    _offersAsked[tab] = question;
    _notify();
  }

  /// Whether [tab] is asked to show its first open offer ([askOffers]).
  bool offersAsked(String tab) => _offersAsked.containsKey(tab);

  /// The question [tab] is asked to show ([askOffers]); null for its first
  /// open offer.
  int? questionAsked(String tab) => _offersAsked[tab];

  /// [tab] showed its first open offer, as it was asked.
  void offersShown(String tab) => _offersAsked.remove(tab);

  /// The field of each tab's view that holds the keys, as the view says
  /// ([showFocus]); null where none does.
  final Map<String, String? Function()> _focusOf = {};

  /// The field each tab's next view takes the keys back to ([refocus]).
  final Map<String, String> _refocus = {};

  /// [tab]'s view says by [field] which of its fields holds the keys, by a
  /// name of its own, null when none does: asked when the tab moves.
  void showFocus(String tab, String? Function() field) => _focusOf[tab] = field;

  /// [tab]'s view that said [field] is gone; a newer one's stays.
  void forgetFocus(String tab, String? Function() field) {
    // A tear-off is equal to one of the same view, not identical.
    if (_focusOf[tab] == field) _focusOf.remove(tab);
  }

  /// [tab] goes to another place, its view built anew there (task 234,
  /// requirement 2): the field that holds the keys now has them back in
  /// the next view, once ([takeRefocus]).
  void refocus(String tab) {
    if (_focusOf[tab]?.call() case final field?) {
      _refocus[tab] = field;
    } else {
      _refocus.remove(tab);
    }
  }

  /// The field of [tab] its view built now takes the keys to, by the name
  /// [showFocus] gave it; null for none. Asked once.
  String? takeRefocus(String tab) => _refocus.remove(tab);

  /// The rows and the cards open in [tab]'s feed (task 449): kept beside
  /// where it was read, which may be among what they opened.
  Set<TrackerFoldKey> opened(String tab) => _opened[tab] ?? const {};

  /// Opens [key] in [tab]'s feed, or folds it again.
  void toggleOpened(String tab, TrackerFoldKey key) {
    if (_disposed) return;
    final now = {...opened(tab)};
    if (!now.remove(key)) now.add(key);
    now.isEmpty ? _opened.remove(tab) : _opened[tab] = now;
  }

  /// The entries of [tab]'s feed whose answers are listed under them, by when
  /// and by whom they were written: kept beside where it was read, which may
  /// be among those answers, while an epic's page shows its tasks (task 539).
  Set<TrackerFoldKey> unfolded(String tab) => _unfolded[tab] ?? const {};

  /// Lists the answers of the entry [key] in [tab]'s feed, or folds them.
  void toggleUnfolded(String tab, TrackerFoldKey key) {
    if (_disposed) return;
    final now = {...unfolded(tab)};
    if (!now.remove(key)) now.add(key);
    now.isEmpty ? _unfolded.remove(tab) : _unfolded[tab] = now;
  }

  /// The owner went to the tasks of the epic [item] on its page [tab] while
  /// it waits for them ([waitSeen]).
  void seeWait(String tab, TrackerItem item) {
    if (_disposed) return;
    _waitsSeen[tab] = (
      gate: item.atGate,
      since: item.waitSince,
      offers: {...item.waitingOffers},
    );
  }

  /// Whether the owner went from the wait the epic [item] is in now to its
  /// tasks: its page [tab] does not open on its conversation for that wait
  /// again. A gate handed over again, a new question and a new finding are
  /// waits not seen; one of those seen decided is not a new one.
  bool waitSeen(String tab, TrackerItem item) {
    final seen = _waitsSeen[tab];
    if (seen == null) return false;
    final gate = item.atGate;
    return (gate == null ||
            gate == seen.gate && item.waitSince == seen.since) &&
        seen.offers.containsAll(item.waitingOffers);
  }

  /// Forgets where every tab [open] does not name was read and what was
  /// open there ([opened]), and the draft of a new task or epic there, on the
  /// disk too. A task's draft is not thrown
  /// away: it goes to the disk and waits for its tab (the owner's task 209).
  void keepDraftsOf(bool Function(String tab) open) {
    bool gone(String tab) => !open(tab);
    _spots.removeWhere((tab, _) => gone(tab));
    _wordsShown.removeWhere(gone);
    _opened.removeWhere((tab, _) => gone(tab));
    _unfolded.removeWhere((tab, _) => gone(tab));
    for (final tab in {..._newDrafts.keys, ..._newChanged}) {
      if (!open(tab)) dropNewDraft(tab);
    }
    for (final tab in [..._draftsChanged]) {
      if (!open(tab)) saveDraft(tab);
    }
  }

  /// The tasks and epics [change] removes from the project [key].
  Set<(String, int)> _removed(String key, TrackerChange change) {
    final (ref, withTasks) = switch (change) {
      TrackerRemove(:final ref, :final withTasks) => (ref, withTasks),
      TrackerForget(:final ref, :final withTasks) => (ref, withTasks),
      _ => (null, false),
    };
    if (ref is! TrackerNumber) return const {};
    return {
      (key, ref.value),
      if (withTasks) ...{
        for (final item in _lists[key]?.items ?? const <TrackerItem>[])
          if (item.epic == ref.value) (key, item.number),
        for (final row in _archives[key]?.rows ?? const <TrackerArchiveRow>[])
          if (row.epic == ref.value) (key, row.number),
      },
    };
  }

  /// Forgets the comments not sent on the task [of], removed.
  void _forgetLines((String, int) of) => lineDrafts(of.$1, of.$2).forget();

  static void _deletePicture(String path) {
    try {
      File(path).deleteSync();
    } on FileSystemException {
      // Gone already: nothing waits on it.
    }
  }

  /// Keeps why a change was refused when no view was there to say it: a
  /// title or a request sent as its tab was let go. Said as the project's
  /// [problem] until a change of the project goes through.
  void noteRefusal(String project, Object error) {
    if (_disposed) return;
    _refusals[_keyOf(project)] = error;
    _notify();
  }

  /// The main checkout of [project], found on the disk once per path.
  String _keyOf(String project) => _keys[project] ??= projectOf(project);

  /// The key of the tags and words of [shelf]'s block of [project].
  String _filterKey(String project, TrackerShelf shelf) =>
      shelf.keyOf(_keyOf(project));

  static bool _folderExists(String key) =>
      Directory(trackerFolderOf(key)).existsSync();

  /// Starts keeping [project]'s list current: reads it now, and again when
  /// the snapshot's revision for it differs from the one read.
  Future<void> watch(String project) {
    final key = _keyOf(project);
    _watched.add(key);
    _folders[key] = _folderExists(key);
    _homes[key] = _readHome(key);
    return _read(key);
  }

  /// What a new session in [folder] is called by its project's own rule
  /// (task 496), null where the project gives none: [folder] is not the
  /// project's own but one inside it or a worktree, has no tracker, or the
  /// helper did not say within [patience] — the dialog waits for it.
  Future<String?> sessionBaseOf(
    String folder, {
    Duration patience = const Duration(seconds: 1),
  }) async {
    final own = folder.length > 1 && folder.endsWith('/')
        ? folder.substring(0, folder.length - 1)
        : folder;
    final key = _keyOf(own);
    if (key != own) return null;
    if (_lists[key] case final list?) return list.sessionBase;
    if (!connected || !_folderExists(key)) return null;
    try {
      final answer = await _controller.trackerList(key).timeout(patience);
      return answer['session_base'] as String?;
    } on Object {
      return null;
    }
  }

  /// Whether [watch] was called for [project]: its list is kept current,
  /// or being read.
  bool watches(String project) => _watched.contains(_keyOf(project));

  /// Deletes [project]'s tracker made by mistake, its routines, queues and
  /// history left where they are: its folder goes to the Trash by [trash], the
  /// host's by default, and the block shows the project as it was before.
  Future<void> remove(
    String project, {
    Future<void> Function(String folder)? trash,
  }) async {
    final key = _keyOf(project);
    final folder = trackerFolderOf(key);
    await (trash ?? const NativeControl().trashTracker)(folder);
    _folders[key] = false;
    // The routines stay on the screen.
    if (_lists[key] case final list?) _lists[key] = list.withoutTracker();
    _forgetArchive(key);
    _problems.remove(key);
    _refusals.remove(key);
    // Not read again now: the helper hears the folder go a moment later,
    // and a list asked before that would still say it is there. Its new
    // revision comes with the snapshot.
    _notify();
  }

  /// The workflow files of [project] — its copy, the owner's own, the
  /// standard — after [action] of `tracker_workflow` ([scope] for
  /// `replace_with_standard`, [fields] for `new_type` and `type_look`,
  /// task 424). The project's list comes again with the snapshot's new
  /// revision. Refusals are thrown as [HelperProtocolException].
  Future<TrackerWorkflowState> workflow(
    String project,
    String action, {
    String? scope,
    Map<String, Object?> fields = const {},
  }) async => TrackerWorkflowState.fromJson(
    await _controller.trackerWorkflow(
      action,
      project: _keyOf(project),
      scope: scope,
      fields: fields,
    ),
  );

  /// What the helper says to [action] of `tracker_workflow` about a type
  /// of [project], `type_use` or `drop_type`, with its [fields] (task 534).
  /// Refusals are thrown as [HelperProtocolException].
  Future<Map<String, Object?>> typeAnswer(
    String project,
    String action, {
    required Map<String, Object?> fields,
  }) => _controller.trackerWorkflow(
    action,
    project: _keyOf(project),
    fields: fields,
  );

  /// The panel a file is picked in, open on a folder: a type's own icon
  /// (task 424) as a periodic task's command; none in a book without a
  /// window.
  Future<String?> Function(String startingAt)? get chooseFile => _chooseFile;

  /// A press on the notes of [project]'s task stage [stage] (task 103):
  /// [action] `add_stage_note` writes [text] as its rule from the return of
  /// task [task] at [at], the [nth] of its returns to the stage in that
  /// minute (task 163), `drop_stage_note` takes that rule out,
  /// `dismiss_return` lets the return go. Refusals are thrown as
  /// [HelperProtocolException].
  Future<void> stageNote(
    String project,
    String action, {
    required String stage,
    required int task,
    required String at,
    int nth = 1,
    String? text,
  }) {
    act(
      Act(
        OwnerAction.workflowPress,
        what: switch (action) {
          'add_stage_note' => ActOf.stageRule,
          'drop_stage_note' => ActOf.stageRuleDrop,
          _ => ActOf.dismiss,
        },
        item: task,
      ),
    );
    return _controller.trackerWorkflow(
      action,
      project: _keyOf(project),
      // The first of a minute goes without its number, as before task 163.
      fields: {
        'stage': stage,
        'task': task,
        'at': at,
        'nth': ?(nth > 1 ? nth : null),
        'text': ?text,
      },
    );
  }

  /// The analytics of [project]'s tracker over the period [ask] names
  /// (task 269). Refusals are thrown as [HelperProtocolException].
  Future<TrackerAnalytics> analytics(
    String project,
    TrackerAnalyticsAsk ask,
  ) async => TrackerAnalytics.fromJson(
    await _controller.trackerAnalytics(_keyOf(project), ask.payload),
  );

  /// One task or epic as its folder holds it. Refusals are thrown as
  /// [HelperProtocolException].
  Future<TrackerTask> task(String project, TrackerRef ref) async =>
      TrackerTask.fromJson(await _controller.trackerTask(_keyOf(project), ref));

  /// One archived task or epic as its snapshot holds it, with its row
  /// ([TrackerTask.archived]); a snapshot the history lost is its row
  /// alone ([TrackerTask.lost]). Refusals are thrown as
  /// [HelperProtocolException].
  Future<TrackerTask> archivedTask(String project, TrackerRef ref) async =>
      TrackerTask.fromJson(switch (ref) {
        TrackerNumber(:final value) => await _controller.trackerArchivedTask(
          _keyOf(project),
          value,
        ),
        TrackerRoutineKey(:final value) =>
          await _controller.trackerArchivedRoutine(_keyOf(project), value),
      });

  /// Makes [change], a [TrackerAddTask], [TrackerAddEpic] or
  /// [TrackerNewRelease], as [TrackerBook.change] does, and answers the
  /// number the new task, epic or release got. A new task is the one
  /// [justAdded] names then.
  ///
  /// [pressed] as of [TrackerBook.change], here and of the changes below.
  Future<int> add(
    String project,
    TrackerChange change, {
    AppLocalizations? words,
    bool pressed = true,
  }) async {
    if (pressed) _tell(change);
    assert(
      change is TrackerAddTask ||
          change is TrackerAddEpic ||
          change is TrackerNewRelease,
      'only an added item has a number to answer',
    );
    final answer = await _change(project, change, words: words);
    final made = switch (answer['made']) {
      final num made => made.toInt(),
      _ => throw const HelperProtocolException(
        'invalid_response',
        'The helper did not say the number it gave.',
      ),
    };
    if (change is TrackerAddTask) {
      _justAdded[_keyOf(project)] = made;
      _notify();
    }
    return made;
  }

  /// Makes [change], a new routine, as [TrackerBook.change] does, and
  /// answers the key it got (task 426): the one asked for, as the helper
  /// says it.
  Future<String> addRoutine(
    String project,
    TrackerAddRoutine change, {
    AppLocalizations? words,
    bool pressed = true,
  }) async {
    if (pressed) _tell(change);
    final answer = await _change(project, change, words: words);
    return switch (answer['made']) {
      final String made when made.isNotEmpty => made,
      _ => throw const HelperProtocolException(
        'invalid_response',
        'The helper did not say the key it gave.',
      ),
    };
  }

  /// Makes [change], the owner's decision on an offer, as
  /// [TrackerBook.change] does, and answers the task the helper made of it:
  /// its number (`task`), and the path of the project it went into when
  /// that is another one (`task_project`); none of either for a fix or a
  /// drop (task 167). The answer is the list too, whose `project` is its
  /// own folder, so the other project has a key of its own; a path that is
  /// this project's is no other project.
  /// [words] are the owner's language the decision is typed into the
  /// holder's console in (task 181); without them nothing is typed and the helper leaves its
  /// note, which a session waiting reads only at its next tool call.
  Future<({int? task, String? project})> decideOffer(
    String project,
    TrackerDecideOffer change, {
    AppLocalizations? words,
    bool pressed = true,
  }) async {
    if (pressed) _tell(change);
    final key = _keyOf(project);
    final own = {project, key, ?_lists[key]?.project};
    final answer = await _change(project, change, words: words);
    final other = answer['task_project'] as String?;
    return (
      task: (answer['task'] as num?)?.toInt(),
      project: other == null || own.contains(other) ? null : other,
    );
  }

  /// Makes [change], the owner's answer to a session's question, as
  /// [TrackerBook.change] does, and forgets the one typed there once it
  /// went (task 267).
  Future<void> answerQuestion(
    String project,
    TrackerAnswerQuestion change, {
    AppLocalizations? words,
    bool pressed = true,
  }) async {
    if (pressed) _tell(change);
    await _change(project, change, words: words);
    keepAnswer(
      trackerTabPath(project, TrackerNumber(change.number)),
      change.offer,
      '',
    );
  }

  /// «New release…» of task [number]: makes release [title], then moves the
  /// task into the number it got, or with [beside] puts it there beside its
  /// releases (task 420). A refused release moves nothing: the refusal is
  /// thrown as [TrackerBook.change] throws it, as is the move's.
  Future<void> moveToNewRelease(
    String project,
    int number,
    String title, {
    AppLocalizations? words,
    bool beside = false,
  }) async {
    act(
      Act(OwnerAction.itemMove, item: number, what: ActOf.newRelease, on: true),
    );
    final made = await add(
      project,
      TrackerNewRelease(title: title),
      words: words,
      pressed: false,
    );
    await change(
      project,
      TrackerMoveToRelease(number: number, release: made, add: beside),
      words: words,
      pressed: false,
    );
  }

  /// Makes [change] and keeps the list the helper answers with. A refusal is
  /// thrown as [HelperProtocolException] with its code. A [TrackerCreate]
  /// makes the project's folder known at once, and the book watches it.
  ///
  /// A change a session is to hear of — the owner's comment, status, mode,
  /// release or task added to an epic — reaches the session that holds the
  /// item ([trackerRecipient]). With [words], and that session's console in
  /// the window ready, not asking the owner and given no other words of the
  /// book's still, the window types it there in [words]' language once the
  /// helper took the change, and the helper leaves no note; otherwise the
  /// helper is told the window typed nothing ([TrackerComment.delivered])
  /// and leaves a note for the holder it knows live. The helper hears which
  /// session the window is to type into, and one that knows the holder live
  /// where the window has no row of it leaves the holder the note and names
  /// it (`recipient`): the window types nothing then. A refused change types
  /// nothing. See «Доставка» of
  /// `docs/records/2026-11-21-tracker-sessions-design.md`.
  ///
  /// The console is asked again as the words go ([_type]): one gone busy
  /// meanwhile is waited for; one now asking the owner, or never taking
  /// them, is told to the window ([TrackerSessions.missed]).
  /// Starts a run of [project]'s periodic task [number] now (task 84):
  /// the helper refuses one going or a task not open.
  /// [project]'s routine [routine] as the screen has it
  /// ([AppController.routineTasks]): what its run does now, which its header
  /// does not say (task 152).
  RoutineTaskSummary? routineLive(String project, String routine) {
    final key = _keyOf(project);
    return _controller.routineTasks
        .where((task) => task.key == routine && task.project == key)
        .firstOrNull;
  }

  /// Pauses the run [run] of [project]'s routine [routine], or lets it go
  /// on (task 152). The journal names no routine: its key is the owner's
  /// word ([Act]).
  Future<void> pauseRoutineRun(
    String project,
    String routine,
    String run, {
    required bool paused,
  }) {
    act(Act(OwnerAction.routinePress, what: ActOf.pauseRun, on: paused));
    return _controller.routinePauseRun(
      _keyOf(project),
      routine,
      run,
      paused: paused,
    );
  }

  Future<void> runRoutine(String project, String routine) {
    act(const Act(OwnerAction.routinePress, what: ActOf.run));
    return _controller.routineRun(_keyOf(project), routine);
  }

  /// The owner's Stop of the review the app runs of task [number] (task
  /// 390).
  Future<void> stopReview(String project, int number) {
    act(Act(OwnerAction.reviewPress, item: number, what: ActOf.stop));
    return _controller.reviewStop(_keyOf(project), number);
  }

  /// The owner's Try again of the review of task [number] that waits or was
  /// stopped (task 390).
  Future<void> reviewAgain(String project, int number) {
    act(Act(OwnerAction.reviewPress, item: number, what: ActOf.again));
    return _controller.reviewAgain(_keyOf(project), number);
  }

  ///
  /// The change is the owner's press, and goes into the journal of their
  /// actions ([trackerAct]); one that is not, or is told already, says so
  /// with [pressed] false.
  Future<void> change(
    String project,
    TrackerChange change, {
    AppLocalizations? words,
    bool pressed = true,
  }) async {
    if (pressed) _tell(change);
    await _change(project, change, words: words);
  }

  static void _tell(TrackerChange change) {
    if (trackerAct(change) case final action?) act(action);
  }

  /// [change], answering what the helper answered.
  Future<Map<String, Object?>> _change(
    String project,
    TrackerChange change, {
    AppLocalizations? words,
  }) async {
    final key = _keyOf(project);
    final before = _lists[key];
    final about = _toldAbout(change);
    // A decision on a finding or an answer to a question (tasks 167, 267).
    final decides =
        change is TrackerDecideOffer || change is TrackerAnswerQuestion;
    // Decided before the change goes: the helper leaves its note, or not,
    // as it takes it. Any change a session hears of the window does not
    // type goes as not typed: the list may lag the helper's, which leaves
    // a note only for a holder it knows live.
    final typing = about == null || words == null || before == null
        ? null
        : _typing(before, about);
    final sent = about != null && typing == null
        ? _undelivered(change)
        : change;
    if (typing != null) _inFlight.add((typing.holder, typing.process));
    final gone = _removed(key, change);
    // The holder a decision went to instead of [typing]'s, held in flight
    // as it is typed into.
    (String, TrackerProcess?)? moved;
    try {
      final answer = await _controller.trackerChange(
        key,
        sent.toJson(),
        typing: typing?.holder,
        typingProcess: typing?.process,
      );
      _problems.remove(key);
      _refusals.remove(key);
      if (change is TrackerCreate) _watched.add(key);
      gone.forEach(_forgetLines);
      final after = TrackerList.fromJson(answer);
      _accept(key, after, created: change is TrackerCreate);
      // The events of the stages, as the helper wrote them, each into its
      // holder's console; one the window does not print the helper tells.
      final events = TrackerStageEvent.listOf(answer);
      await _printEvents(
        key,
        events,
        own: typing == null ? null : (typing.holder, typing.process),
      );
      // The note the helper holds of the words typed below, until the window
      // says they went or did not (tasks 178 and 180); null from a helper
      // that holds none, or when it left the note itself.
      final word = switch (answer['word']) {
        {'id': final String id} => id,
        _ => null,
      };
      if (words == null || _disposed) return answer;
      // A press on a proposed title is done as it is pressed: no session is
      // to hear of it (task 669).
      if (answer['quiet'] == true) return answer;
      // A decision the helper left its note of is typed nowhere besides,
      // whatever the window asked (codex review of task 181, round 4).
      if (decides && answer['noted'] == true) {
        return answer;
      }
      // A decision the window sent untyped, the helper having nobody it
      // knew to leave the note for, goes to the holder the window sees in
      // the answer, a press before the first list read among them (codex
      // review of task 181, rounds 3 and 4).
      final untold = decides && answer['noted'] == false;
      if (typing == null && !untold) return answer;
      final was = before ?? after;
      // The helper knows another session to hear the words, one the window
      // shows no row of, and left it the note.
      if (answer['recipient'] != null) return answer;
      String? into = typing?.holder;
      var process = typing?.process;
      // A decision is for whoever holds the item once decided, as the
      // helper reads the same list: a holder the window still showed, which
      // let go of it before the press, hears nothing, and one that took it
      // meanwhile hears it here when the window has its console ready
      // (codex review of task 181, rounds 1 to 3). The helper, told the
      // window typed it or knowing nobody, left no note.
      if (decides) {
        // The holder the helper chose and could not leave the note for is
        // the one to hear it, whoever else the window sees live (codex
        // review of task 181, round 5).
        final now = switch (answer['note_for']) {
          final String meant => meant,
          _ => trackerRecipient(
            after,
            about!,
            (holder) => holder == typing?.holder || _live(holder),
          ),
        };
        // Another process under the same id took it meanwhile: its own
        // console, not the one the press found (task 179).
        final nowProcess = now == null
            ? null
            : trackerRecipientProcess(after, about!, now);
        if (now != into || nowProcess != null && nowProcess != process) {
          if (now == null) {
            _wordMissed(key, word);
            return answer;
          }
          if (_readyConsole(now, nowProcess) == null) {
            _missed(key, about!, now, word: word);
            return answer;
          }
          into = now;
          process = nowProcess;
          moved = (now, nowProcess);
          _inFlight.add((now, nowProcess));
        }
      }
      if (into == null) {
        _wordMissed(key, word);
        return answer;
      }
      // The holder hears the event of the item the change is about alone,
      // not the window's own word of it besides (coupling after the
      // archive, ruling 19). An event of another item, a task at a gate of
      // the epic whose mode changed, leaves the word of the change itself.
      if (events.any(
        (event) => event.session == into && event.number == about,
      )) {
        unawaited(_eventsSeen(key, [?word]));
        return answer;
      }
      final text = await _told(words, key, change, was, after, answer);
      // A removed item's feed went with it: nothing keeps the words.
      final kept = change is! TrackerRemove;
      // Sent as typed: words that cannot be made are as words not typed.
      if (text == null) {
        _missed(key, about!, into, kept: kept, word: word);
        return answer;
      }
      await _type(
        key,
        about!,
        into,
        text,
        kept: kept,
        word: word,
        process: process,
      );
      return answer;
    } finally {
      if (typing != null) _inFlight.remove((typing.holder, typing.process));
      if (moved != null) _inFlight.remove(moved);
    }
  }

  /// The holders the book has decided to type words into and not typed
  /// them yet: a console of Claude Code takes one text at a time, and a
  /// second would take the place of the first.
  ///
  /// By the holder and its process: two rows of one conversation are two
  /// consoles (task 179). A process not known stands for any. A list, not a
  /// set: words waiting for a console's question to go keep their own mark
  /// past the change that decided them (task 411), and each mark goes
  /// alone.
  final List<(String, TrackerProcess?)> _inFlight = [];

  /// The texts the book keeps for consoles till the question they ask
  /// goes ([_afterQuestion], task 411), the first decided first: each by
  /// the holder and its process, and done once it went or was given up.
  final List<_QuestionWait> _atQuestion = [];

  /// Whether the book keeps words or events for a console asking a
  /// question of a holder [mine] says is the one asked about: History says
  /// they go once the owner answers it there (task 411).
  bool waitsAtQuestion(bool Function(String holder) mine) =>
      _atQuestion.any((wait) => mine(wait.mark.$1));

  /// Keeps [mark] in [_inFlight] and [_atQuestion] while [waiting] runs,
  /// and tells the listeners as it starts and ends. [waiting] is given its
  /// turn: the texts kept for the same console before it, done. Texts go
  /// into a console in the order they were decided, one at a time (codex
  /// review of task 411, round 1, finding 2).
  void _waitAtQuestion(
    (String, TrackerProcess?) mark,
    Future<void> Function(Future<void> turn) waiting,
  ) {
    final ahead = [
      for (final wait in _atQuestion)
        if (_sameConsole(wait.mark, mark)) wait.done.future,
    ];
    final wait = _QuestionWait(mark);
    _inFlight.add(mark);
    _atQuestion.add(wait);
    notifyListeners();
    unawaited(
      waiting(Future.wait(ahead)).whenComplete(() {
        _inFlight.remove(mark);
        _atQuestion.remove(wait);
        wait.done.complete();
        if (!_disposed) notifyListeners();
      }),
    );
  }

  /// Whether words of the book's are on their way into [holder]'s console
  /// of [process] ([_inFlight]).
  bool _busy(String holder, TrackerProcess? process) =>
      _inFlight.any((busy) => _sameConsole(busy, (holder, process)));

  /// Whether the book keeps texts for [holder]'s console of [process] till
  /// its question goes ([_atQuestion]): words decided for it meanwhile wait
  /// behind them, not as a note (codex review of task 411, round 1,
  /// finding 2).
  bool _keptAtQuestion(String holder, TrackerProcess? process) =>
      _atQuestion.any((wait) => _sameConsole(wait.mark, (holder, process)));

  /// Whether words of the book's other than those kept till its question
  /// goes ([_keptAtQuestion]) are on their way into [holder]'s console of
  /// [process]: one being typed, which another would take the place of.
  bool _busyBeyondQuestion(String holder, TrackerProcess? process) {
    bool same((String, TrackerProcess?) mark) =>
        _sameConsole(mark, (holder, process));
    return _inFlight.where(same).length >
        _atQuestion.where((wait) => same(wait.mark)).length;
  }

  /// Whether [a] and [b] name one console: one holder, and one process
  /// where both know it.
  static bool _sameConsole(
    (String, TrackerProcess?) a,
    (String, TrackerProcess?) b,
  ) => a.$1 == b.$1 && (a.$2 == null || b.$2 == null || a.$2 == b.$2);

  /// The lead of [epic] when it is live and the window can end it.
  String? _endable(TrackerItem epic) {
    final sessions = this.sessions;
    final holder = epic.session;
    final process = epic.sessionProcess;
    if (sessions == null ||
        holder == null ||
        !sessions.liveOf(holder, process)) {
      return null;
    }
    return sessions.consoleOf(holder, process)?.canEnd == true ? holder : null;
  }

  /// The sessions of periodic runs that ended «nothing», by holder, with
  /// their process when the helper knew it: each is removed once its turn
  /// is over ([_endIdleRuns]). By the session alone: its project need not be
  /// open in the window, nor its task in a list.
  final Map<String, TrackerProcess?> _endingRuns = {};

  /// `routine_end` of the helper (task 84): the session [holder] of a
  /// periodic run is removed once its turn is over when [idle], its run
  /// having ended «nothing» and left the owner nothing to read (task 391);
  /// ended at once, a turn going cut off, its conversation kept, when not.
  /// False when the window cannot end it: no console of the window's, or
  /// one it cannot end; the helper ends its process then.
  bool endRunSession(
    String holder,
    TrackerProcess? process, {
    required bool idle,
  }) {
    final input = sessions?.consoleOf(holder, process);
    if (_disposed || input == null || !input.canEnd) return false;
    if (!idle) {
      _endingRuns.remove(holder);
      sessions?.finished(holder, process);
      input.end();
      return true;
    }
    _endingRuns[holder] = process;
    _endIdleRuns();
    return true;
  }

  /// Removes each session of [_endingRuns] whose turn is over, asked after
  /// each change and at every snapshot: a run that found nothing
  /// leaves no grey row behind, run after run (the owner's word of
  /// 2026-12-16, «так эти сессии и будут копиться?»). Forgets one gone, one
  /// the window can no longer end, and one the owner's words were seen for
  /// ([TrackerSessionInput.ownerWords]): that one stays theirs.
  void _endIdleRuns() {
    if (_disposed || _endingRuns.isEmpty) return;
    final sessions = this.sessions;
    for (final MapEntry(key: holder, value: process) in [
      ..._endingRuns.entries,
    ]) {
      final input = sessions?.consoleOf(holder, process);
      if (sessions == null ||
          !sessions.liveOf(holder, process) ||
          input == null ||
          !input.canEnd) {
        _endingRuns.remove(holder);
        continue;
      }
      // The owner's words for it, typed, written in its History or sent
      // from there and still held: it is the owner's now, and stays as it
      // is, whatever they do with the words after (the first review of
      // task 391). Seen once is enough: an Enter clears the prompt before
      // the helper's next snapshot shows the turn it began.
      if (input.ownerWords) {
        _endingRuns.remove(holder);
        continue;
      }
      if (input.atWork) continue;
      _endingRuns.remove(holder);
      sessions.finished(holder, process);
      unawaited(input.remove());
    }
  }

  /// Whether ⋯ of epic [number] of [project] offers «End the session»: its
  /// lead is live and the window can end it.
  bool canEnd(String project, int number) {
    final list = _lists[_keyOf(project)];
    final epic = list == null ? null : _numbered(list, number);
    return epic != null && epic.isEpic && _endable(epic) != null;
  }

  /// ⋯ «End the session» of epic [number] of [project]: the helper marks
  /// its lead as ending and asks it to wrap up; the window asks the owner
  /// whether to end it once it says it has (`SessionEnder`, tasks 530 and
  /// 583). Pressed again while it wraps up ([wrappingUp]), it is ended now,
  /// a turn going cut off, its conversation kept: a session that never says
  /// it has wrapped up is not left going. The epic keeps it as its lead.
  void endSession(String project, int number) {
    act(Act(OwnerAction.itemSession, item: number, what: ActOf.end));
    final key = _keyOf(project);
    final list = _lists[key];
    final epic = list == null ? null : _numbered(list, number);
    final holder = epic == null ? null : _endable(epic);
    if (holder == null) return;
    if (!wrappingUp(project, number)) {
      unawaited(_askEnd(key, number));
      return;
    }
    final process = _leadProcess(epic);
    sessions!
      ..finished(holder, process)
      ..consoleOf(holder, process)!.end();
    unawaited(_endOver(holder));
  }

  Future<void> _askEnd(String key, int number) async {
    try {
      await _controller.trackerEndSession(key, number);
    } on Object catch (error) {
      noteRefusal(key, error);
    }
  }

  /// The end of [holder]'s session is carried out: its mark goes, for its
  /// conversation is kept, and one woken later is an ordinary session. One
  /// already ended has no mark the owner would miss.
  Future<void> _endOver(String holder) async {
    final session = trackerHolderOf(holder);
    if (session == null) return;
    try {
      await _controller.keepSession(
        agentVendorFromJson(session.vendor),
        session.id,
      );
    } on Object {
      return;
    }
  }

  /// Whether the lead of epic [number] of [project] is being ended: the
  /// helper marks it so ([TrackerSessionInput.ending]). ⋯ then offers to
  /// end it at once ([endSession]).
  bool wrappingUp(String project, int number) {
    final key = _keyOf(project);
    final list = _lists[key];
    final epic = list == null ? null : _numbered(list, number);
    final holder = epic?.session;
    if (holder == null) return false;
    final item = sessions?.consoleOf(holder, _leadProcess(epic))?.ending?.item;
    return item != null && item.number == number && item.project == key;
  }

  /// The process of [epic]'s lead now: as its header names it, else, for
  /// an epic from before task 179 that names none, the process of its
  /// lead's row. Who is ended is told by it: a lead that went on
  /// with `/clear`, its conversation opened again in another process, is
  /// another lead under the same id (the sixth and seventh reviews of task
  /// 179).
  TrackerProcess? _leadProcess(TrackerItem? epic) => switch (epic) {
    TrackerItem(sessionProcess: final process?) => process,
    TrackerItem(session: final holder?) => sessions?.processOf(holder),
    _ => null,
  };

  /// Types [text], of item [number] of [key], after [trackerToldMark] into
  /// [holder]'s session, its console asked again each
  /// [TrackerSessions.typingPause]: as soon as it takes words, for as long
  /// as [TrackerSessions.typingPatience]. Then put into its prompt where
  /// that is safe. Never into a session asking the owner: words with Enter
  /// would answer for them; nor to the owner's words in its prompt
  /// ([TrackerSessionInput.drafting]), which they would be glued to. Words not typed, there and then or by a console
  /// that took them and dropped them later, are told to the window, with
  /// whether the item's feed keeps them ([kept]). The helper holding the
  /// note of them ([word]) hears they went once they went with Enter, and
  /// that they did not on each of those (tasks 178 and 180).
  Future<void> _type(
    String key,
    int number,
    String holder,
    String text, {
    bool kept = true,
    String? word,
    TrackerProcess? process,
    bool turn = false,
  }) async {
    final line = '$trackerToldMark$text';
    var waited = Duration.zero;
    // Words kept for a question ask the helper once more right before they
    // are typed: a sleep of the Mac meanwhile may have let its patience end,
    // and the note went (codex review of task 411, rounds 1 and 2, findings
    // 3 and 7).
    var asked = !turn || word == null;
    while (!_disposed) {
      final sessions = this.sessions;
      if (sessions == null) return;
      final input = sessions.consoleOf(holder, process);
      if (input != null && input.drafting) break;
      if (input != null &&
          (_asks(input) || !turn && _keptAtQuestion(holder, process))) {
        // The console asks the owner something where its prompt was, or
        // the book keeps other texts for it till its question goes: the
        // words wait for it to go, however long, behind those, and the
        // press that decided them is let go of (task 411). Their own mark
        // keeps other words of the book's out of the console meanwhile.
        _waitAtQuestion(
          (holder, process),
          (ahead) => _typeAfterQuestion(
            key,
            number,
            holder,
            text,
            kept: kept,
            word: word,
            process: process,
            ahead: ahead,
          ),
        );
        return;
      }
      if (input != null && input.ready && !asked) {
        asked = true;
        if ((await _eventsWait(key, [word!])).contains(word)) return;
        continue;
      }
      if (input != null && input.ready) {
        var over = false;
        final took = input.send(
          line,
          onDropped: () {
            over = true;
            _missed(key, number, holder, kept: kept, word: word);
          },
          onSent: () {
            over = true;
            unawaited(_eventsSeen(key, [?word]));
          },
        );
        if (took) {
          // Typed at once, by an input that calls neither.
          if (!over && !input.typing) unawaited(_eventsSeen(key, [?word]));
          return;
        }
      }
      if (waited >= sessions.typingPatience) {
        if (input != null && input.put(line)) {
          unawaited(_eventsSeen(key, [?word]));
          return;
        }
        break;
      }
      await Future<void>.delayed(sessions.typingPause);
      waited += sessions.typingPause;
    }
    // A window closed meanwhile says nothing: the helper's patience tells
    // the holder.
    if (!_disposed) _missed(key, number, holder, kept: kept, word: word);
  }

  /// [_type] once [holder]'s console no longer asks the owner anything
  /// and the texts [ahead] of it went ([_afterQuestion]): a console gone
  /// meanwhile is told to the window, and the helper leaves the note at
  /// once (task 411). Words the helper told as a note already are typed
  /// nowhere.
  Future<void> _typeAfterQuestion(
    String key,
    int number,
    String holder,
    String text, {
    required bool kept,
    required String? word,
    required TrackerProcess? process,
    required Future<void> ahead,
  }) async {
    final gone = <String>{};
    final input = await _afterQuestion(
      key,
      holder,
      process,
      [?word],
      ahead: ahead,
      gone: gone,
    );
    if (_disposed || gone.contains(word)) return;
    if (input == null) {
      _missed(key, number, holder, kept: kept, word: word);
      return;
    }
    await _type(
      key,
      number,
      holder,
      text,
      kept: kept,
      word: word,
      process: process,
      turn: true,
    );
  }

  /// Prints [events] of a change made in [key] into their holders' consoles,
  /// each holder's in one text, in their order, as the helper wrote them,
  /// and tells the helper which it printed (`tracker_events_seen`): it
  /// leaves those no note. A holder whose console the window lacks, or one
  /// not taking words, asking the owner or given other words of the book's
  /// still, gets nothing here, and the helper hears so
  /// (`tracker_events_missed`): it tells the holder its events at once.
  /// Words a console sends later are said printed once they went with
  /// Enter, and not printed if dropped (tasks 178 and 180). [own] is the
  /// holder this change's own words were to go to, which the events take
  /// the place of. [onWent] is called once a text a console sends later
  /// went or was dropped; true when one does. See «Доставка» of
  /// `docs/records/2026-11-30-tracker-stages-design.md`.
  Future<bool> _printEvents(
    String key,
    List<TrackerStageEvent> events, {
    (String, TrackerProcess?)? own,
    bool turn = false,
    void Function()? onWent,
  }) async {
    final sessions = this.sessions;
    if (sessions == null || events.isEmpty) return false;
    // By the holder and its process: two rows of one conversation are two
    // consoles (task 179).
    final byHolder = <(String, TrackerProcess?), List<TrackerStageEvent>>{};
    for (final event in events) {
      (byHolder[(event.session, event.process)] ??= []).add(event);
    }
    var waits = false;
    for (final MapEntry(key: (holder, process), value: told)
        in byHolder.entries) {
      // A window closed while the helper was told of the last holder's
      // prints nothing more: the helper tells the rest itself, and a text
      // printed now would never be said printed, and be heard twice.
      if (_disposed) return false;
      final ids = [for (final event in told) event.id];
      final input = sessions.consoleOf(holder, process);
      final mine = own != null && _sameConsole(own, (holder, process));
      if (input != null &&
          (_asks(input) || !turn && _keptAtQuestion(holder, process)) &&
          !input.drafting &&
          (mine || !_busyBeyondQuestion(holder, process))) {
        // The console asks the owner something where its prompt was, or
        // the book keeps other texts for it till its question goes: the
        // events wait for it to go, behind those, the change let go of
        // (task 411).
        final mark = (holder, process);
        _waitAtQuestion(
          mark,
          (ahead) => _printAfterQuestion(key, holder, process, told, ahead),
        );
        continue;
      }
      if (input != null &&
          !turn &&
          input.resting &&
          !input.ready &&
          !_busy(holder, process)) {
        // A session whose turn is over calls no tool to take a note by: with
        // no console in the window it gets one.
        if (sessions.raise(holder, process) case final letGo?) {
          unawaited(_printRaised(key, holder, process, told, letGo));
          continue;
        }
      }
      if (input == null ||
          !input.ready ||
          input.askingOwner ||
          !(own != null && _sameConsole(own, (holder, process))) &&
              _busy(holder, process)) {
        unawaited(_eventsMissed(key, ids));
        continue;
      }
      var over = false;
      final took = input.send(
        [for (final event in told) event.text].join('\n\n'),
        onDropped: () {
          over = true;
          onWent?.call();
          _missedEvents(key, holder, ids);
          unawaited(_eventsMissed(key, ids));
        },
        onSent: () {
          over = true;
          onWent?.call();
          unawaited(_eventsSeen(key, ids));
        },
      );
      if (!took) {
        unawaited(_eventsMissed(key, ids));
        continue;
      }
      // Said printed once they went with Enter, and not printed if dropped,
      // by the console's word ([TrackerSessionInput.send]). A cycle event to
      // a live holder is in no feed, so a word said too early would lose it.
      if (over || _disposed || input.typing) {
        waits |= !over;
        continue;
      }
      // Typed at once, by an input that calls neither.
      await _eventsSeen(key, ids);
    }
    return waits;
  }

  /// [_printEvents] of [told], all of [holder]'s console of [process],
  /// brought up for them, once it takes words; [letGo] lets go of it. A
  /// session at work, asking the owner or gone meanwhile is told by the
  /// helper's notes, and so is one whose console did not come (task 530).
  Future<void> _printRaised(
    String key,
    String holder,
    TrackerProcess? process,
    List<TrackerStageEvent> told,
    void Function() letGo,
  ) async {
    final mark = (holder, process);
    _inFlight.add(mark);
    try {
      var waited = Duration.zero;
      while (!_disposed) {
        final sessions = this.sessions;
        final input = sessions?.consoleOf(holder, process);
        if (sessions == null ||
            input == null ||
            input.ready ||
            !input.resting ||
            waited >= sessions.raisePatience) {
          break;
        }
        await Future<void>.delayed(sessions.typingPause);
        waited += sessions.typingPause;
      }
      // Held till the Enter, or the console may go for another with it.
      final went = Completer<void>();
      final waits = await _printEvents(
        key,
        told,
        own: mark,
        turn: true,
        onWent: went.complete,
      );
      if (waits) await went.future;
    } finally {
      _inFlight.remove(mark);
      letGo();
    }
  }

  /// [_printEvents] of [told], all of [holder]'s console of [process], once
  /// it no longer asks the owner anything and the texts [ahead] of them
  /// went ([_afterQuestion]); a console gone meanwhile is told to the
  /// helper, which leaves them as notes at once (task 411). Those the
  /// helper told as notes already are printed nowhere. A console still
  /// typing a prompt of the owner's it kept for the question is waited for
  /// as words wait ([_type]): printed beside it, they would be dropped
  /// (codex review of task 411, round 1, finding 4).
  Future<void> _printAfterQuestion(
    String key,
    String holder,
    TrackerProcess? process,
    List<TrackerStageEvent> told,
    Future<void> ahead,
  ) async {
    final gone = <String>{};
    final input = await _afterQuestion(
      key,
      holder,
      process,
      [for (final event in told) event.id],
      ahead: ahead,
      gone: gone,
    );
    if (_disposed) return;
    final left = [
      for (final event in told)
        if (!gone.contains(event.id)) event,
    ];
    if (left.isEmpty) return;
    final ids = [for (final event in left) event.id];
    if (input == null) {
      _missedEvents(key, holder, ids);
      await _eventsMissed(key, ids);
      return;
    }
    final sessions = this.sessions;
    var waited = Duration.zero;
    while (sessions != null && !_disposed && waited < sessions.typingPatience) {
      final now = sessions.consoleOf(holder, process);
      if (now == null || now.ready || _asks(now)) break;
      await Future<void>.delayed(sessions.typingPause);
      waited += sessions.typingPause;
    }
    // Asked once more right before: a sleep of the Mac meanwhile may have
    // let the helper's patience end (codex review of task 411, rounds 1
    // and 2, finding 3 and 7).
    final lost = await _eventsWait(key, ids);
    if (_disposed) return;
    final printed = [
      for (final event in left)
        if (!lost.contains(event.id)) event,
    ];
    if (printed.isEmpty) return;
    await _printEvents(key, printed, own: (holder, process), turn: true);
  }

  /// Prints the notes of other sessions' entries a list of [key] carries
  /// (`words`, task 252) into the consoles of the sessions at work on
  /// their items, as the events of the owner's changes are printed
  /// ([_printEvents]). The helper carries a note in every list until the
  /// window says it printed it or could not; one printed already, maybe
  /// still waiting for Enter, is not printed again.
  void _printWords(String key, Map<String, Object?> answer) {
    final words = TrackerStageEvent.listOf(answer, field: 'words');
    final printed = _wordsPrinted[key] ?? const <String>{};
    final fresh = [
      for (final word in words)
        if (!printed.contains(word.id)) word,
    ];
    // Only the ones the helper still holds are remembered.
    final held = {for (final word in words) word.id};
    if (held.isEmpty) {
      _wordsPrinted.remove(key);
    } else {
      _wordsPrinted[key] = held;
    }
    if (fresh.isNotEmpty) unawaited(_printEvents(key, fresh));
  }

  /// Tells the helper events or words [ids] of [key] were printed
  /// (`tracker_events_seen`): it leaves them no note.
  Future<void> _eventsSeen(String key, List<String> ids) async {
    if (ids.isEmpty) return;
    try {
      await _controller.trackerEventsSeen(key, ids);
    } on HelperProtocolException {
      // Refused, the word is not taken: the helper tells the events too,
      // and the holder reads them twice rather than never.
    } on HelperDisconnectedException {
      // The same: a helper that stops tells what it still holds.
    }
  }

  /// Tells the helper events or words [ids] of [key] were not printed
  /// (`tracker_events_missed`): it leaves them as notes now, not when its
  /// patience is over (tasks 178 and 180). Nothing once the book is
  /// closed.
  Future<void> _eventsMissed(String key, List<String> ids) async {
    if (ids.isEmpty || _disposed) return;
    try {
      await _controller.trackerEventsMissed(key, ids);
    } on HelperProtocolException {
      // A helper older than the route: its patience tells them.
    } on HelperDisconnectedException {
      // A helper that stops tells what it still holds.
    }
  }

  /// Asks the helper to hold the notes of events or words [ids] of [key] a
  /// while longer (`tracker_events_wait`): the window keeps them for a
  /// console asking the owner something (task 411). The ids it holds no
  /// more, told as notes already: the window types none of them (codex
  /// review of task 411, round 1, finding 3).
  Future<Set<String>> _eventsWait(String key, List<String> ids) async {
    if (ids.isEmpty || _disposed) return const {};
    try {
      return await _controller.trackerEventsWait(key, ids);
    } on HelperProtocolException {
      // A helper older than the route: its patience tells them, and the
      // holder may hear them twice rather than never.
    } on HelperDisconnectedException {
      // A helper that stops tells what it still holds.
    }
    return const {};
  }

  /// [_eventsMissed] of the helper's note [word] of the owner's words, if
  /// it holds one.
  void _wordMissed(String key, String? word) =>
      unawaited(_eventsMissed(key, [?word]));

  /// Tells the window that [holder]'s console gave up on events [ids] of
  /// [key] it had taken. The helper was told so, and leaves them to the
  /// holder as a note.
  void _missedEvents(String key, String holder, List<String> ids) {
    if (_disposed) return;
    sessions?.missed(
      'tracker $key: events ${ids.join(', ')} were not typed into $holder; '
      'the helper leaves them to it as a note',
    );
  }

  /// Tells the window the owner's word on item [number] of [key] was not
  /// typed into [holder]'s session: the item's feed keeps it, unless the
  /// item was removed ([kept] false). The helper holding the note of it
  /// ([word]) leaves it to the holder now.
  void _missed(
    String key,
    int number,
    String holder, {
    bool kept = true,
    String? word,
  }) {
    if (_disposed) return;
    _wordMissed(key, word);
    final where = kept
        ? 'it stays in the feed'
        : 'the item is deleted, and no feed keeps it';
    sessions?.missed(
      'tracker $key: the owner\'s word on item $number was not typed into '
      '$holder; $where',
    );
  }

  /// The item a session is to hear of [change] about: the epic for a task
  /// added to one; none for a change no session hears of, the statuses the
  /// helper says nothing of among them.
  static int? _toldAbout(TrackerChange change) => switch (change) {
    // A routine's comment is no session's to hear: its runs read its feed.
    TrackerComment(:final ref) => ref.number,
    // A return with them is told by its event.
    TrackerLineComments(:final number, returning: null) => number,
    // What it was sent and may have read already (task 447).
    TrackerEditEntry(:final ref, sent: true) => ref.number,
    TrackerSetStatus(
      :final number,
      status: TrackerStatus.done ||
          TrackerStatus.dropped ||
          TrackerStatus.open ||
          TrackerStatus.deferred,
    ) =>
      number,
    TrackerSetMode(:final number) => number,
    TrackerSetWaits(:final number) => number,
    // A fix is the holder's work to do, and any decision changes whether
    // the item may close: it hears of each, as of a close, woken if it
    // waits (tasks 167, 181).
    TrackerDecideOffer(:final number) => number,
    // The session waits for it (task 267).
    TrackerAnswerQuestion(:final number) => number,
    TrackerLetGo(:final epic) => epic,
    TrackerRemove(:final ref) => ref.number,
    TrackerAddTask(:final epic?) => epic,
    // Never typed: an archived item is in no list the window reads its
    // holder from, so the helper, which knows where it comes back, leaves
    // the note.
    TrackerReopen(:final ref) => ref.number,
    _ => null,
  };

  /// The session to hear of item [number] of [list], when the window has
  /// its console, taking words now or once its question is answered
  /// ([_readyConsole]), and given none of the book's still to type.
  ({String holder, TrackerSessionInput input, TrackerProcess? process})?
  _typing(TrackerList list, int number) {
    final sessions = this.sessions;
    if (sessions == null) return null;
    final holder = trackerRecipient(list, number, sessions.live);
    if (holder == null) return null;
    final process = trackerRecipientProcess(list, number, holder);
    final input = _readyConsole(holder, process);
    if (input == null) return null;
    return (holder: holder, input: input, process: process);
  }

  /// Whether the window counts [holder] live.
  bool _live(String holder) => sessions?.live(holder) ?? false;

  /// [holder]'s console, of [process] when known, when the window has it,
  /// none of the book's words are on their way into it but those kept till
  /// its question goes, and it takes words now or asks the owner something
  /// where its prompt was ([_asks]): the words wait for its prompt then,
  /// behind any kept (task 411). Not one with the owner's own words in its
  /// prompt.
  TrackerSessionInput? _readyConsole(String holder, [TrackerProcess? process]) {
    if (_busyBeyondQuestion(holder, process)) return null;
    final input = sessions?.consoleOf(holder, process);
    if (input == null || input.drafting) return null;
    if (_asks(input) || _keptAtQuestion(holder, process) || input.ready) {
      return input;
    }
    return null;
  }

  /// Whether [input]'s console asks the owner something where its prompt
  /// was: a dialog of permission, or a question of its agent's no hook
  /// names (task 411). Words with Enter would answer it for them, so none
  /// are typed until it is gone. Or its session's row says the owner's
  /// compaction goes, whose agent drops what is typed meanwhile: a
  /// decision released into it waits for it too (codex review of task
  /// 411, round 2, finding 2).
  static bool _asks(TrackerSessionInput input) =>
      input.askingOwner || input.asksInstead || input.compacting;

  /// Waits while [holder]'s console of [process] asks the owner something
  /// ([_asks]), the helper asked every [TrackerSessions.waitRenewal] to
  /// hold the notes [ids] of [key] a while longer
  /// (`tracker_events_wait`): the window keeps them for the console as long
  /// as it asks (task 411), and while the session's row says the owner's
  /// compaction goes ([TrackerSessionInput.compacting]): Claude Code
  /// compacts once asked to as it resumes, and drops what is typed
  /// meanwhile; its console counts as asking a moment after its question
  /// went, for the row to show it (codex review of task 411, rounds 1 and
  /// 2, finding 1). And till the texts [ahead] of these went. The console
  /// that no longer asks, or null: it went, or the book was let go of.
  /// [gone] gains the ids the helper told as notes already.
  Future<TrackerSessionInput?> _afterQuestion(
    String key,
    String holder,
    TrackerProcess? process,
    List<String> ids, {
    required Future<void> ahead,
    required Set<String> gone,
  }) async {
    var waiting = true;
    unawaited(ahead.then((_) => waiting = false));
    var since = Duration.zero;
    while (!_disposed) {
      final sessions = this.sessions;
      if (sessions == null) return null;
      final input = sessions.consoleOf(holder, process);
      if (input == null) return null;
      if (!waiting && !_asks(input)) return input;
      await Future<void>.delayed(sessions.typingPause);
      since += sessions.typingPause;
      if (since >= sessions.waitRenewal) {
        since = Duration.zero;
        gone.addAll(await _eventsWait(key, ids));
        if (ids.isNotEmpty && gone.containsAll(ids)) return input;
      }
    }
    return null;
  }

  /// [change] with the helper told the window typed nothing of it.
  static TrackerChange _undelivered(TrackerChange change) => switch (change) {
    TrackerComment() => TrackerComment(
      ref: change.ref,
      text: change.text,
      images: change.images,
      files: change.files,
      reply: change.reply,
      delivered: false,
    ),
    TrackerLineComments() => TrackerLineComments(
      number: change.number,
      id: change.id,
      words: change.words,
      comments: change.comments,
      returning: change.returning,
      delivered: false,
    ),
    TrackerEditEntry() => TrackerEditEntry(
      ref: change.ref,
      entry: change.entry,
      at: change.at,
      author: change.author,
      text: change.text,
      keep: change.keep,
      images: change.images,
      files: change.files,
      sent: change.sent,
      delivered: false,
    ),
    TrackerSetStatus() => TrackerSetStatus(
      number: change.number,
      status: change.status,
      seen: change.seen,
      delivered: false,
    ),
    TrackerSetMode() => TrackerSetMode(
      number: change.number,
      mode: change.mode,
      delivered: false,
    ),
    TrackerDecideOffer() => TrackerDecideOffer(
      number: change.number,
      offer: change.offer,
      decision: change.decision,
      delivered: false,
    ),
    TrackerAnswerQuestion() => TrackerAnswerQuestion(
      number: change.number,
      offer: change.offer,
      option: change.option,
      said: change.said,
      delivered: false,
    ),
    TrackerSetWaits() => TrackerSetWaits(
      number: change.number,
      waits: change.waits,
      delivered: false,
    ),
    TrackerLetGo() => TrackerLetGo(epic: change.epic, delivered: false),
    TrackerReopen() => TrackerReopen(ref: change.ref, delivered: false),
    TrackerRemove() => TrackerRemove(
      ref: change.ref,
      withTasks: change.withTasks,
      delivered: false,
    ),
    TrackerAddTask() => TrackerAddTask(
      title: change.title,
      epic: change.epic,
      body: change.body,
      after: change.after,
      slug: change.slug,
      tags: change.tags,
      type: change.type,
      deferred: change.deferred,
      delivered: false,
    ),
    _ => change,
  };

  /// The word the session is told [item] by: `epic`, `release` or `task`,
  /// as `describe_tracker` names them.
  static String _toldKind(TrackerItem item) => item.isRelease
      ? 'release'
      : item.isEpic
      ? 'epic'
      : 'task';

  /// What the session is told of [change], made in [key] from [before] to
  /// [after], in [words]: what the helper's note says, in the app's
  /// language. [answer] is the helper's, which names the task an offer's
  /// «A task for later» made.
  Future<String?> _told(
    AppLocalizations words,
    String key,
    TrackerChange change,
    TrackerList before,
    TrackerList after,
    Map<String, Object?> answer,
  ) async {
    TrackerItem? item(int number) =>
        _numbered(after, number) ?? _numbered(before, number);
    switch (change) {
      // The words are not typed: the session reads them with
      // `describe_tracker`, which marks them read for the owner and says
      // which are new (the owner's word of 2026-11-27 on a comment answered
      // with no check by it).
      case TrackerComment(ref: TrackerNumber(value: final number)):
        final told = item(number);
        if (told == null) return null;
        return words.trackerToldComment(_toldKind(told), number, told.title);
      case TrackerLineComments(:final number, :final comments):
        final told = item(number);
        if (told == null) return null;
        return words.trackerToldLineComments(
          comments.length,
          number,
          told.title,
        );
      case TrackerEditEntry(ref: TrackerNumber(value: final number)):
        final told = item(number);
        if (told == null) return null;
        return words.trackerToldCommentChanged(
          _toldKind(told),
          number,
          told.title,
        );
      case TrackerSetStatus(:final number, :final status):
        final told = item(number);
        if (told == null) return null;
        if (told.isEpic) {
          return words.trackerToldEpicStatus(status.name, number, told.title);
        }
        // Open again from deferred is back in the plan, not taken back
        // (task 76).
        if (status == TrackerStatus.open &&
            _numbered(before, number)?.status == TrackerStatus.deferred) {
          return words.trackerToldTaskPlanned(number, told.title);
        }
        // Open again from waiting is a wait lifted, to go on (task 135).
        if (status == TrackerStatus.open &&
            _numbered(before, number)?.status == TrackerStatus.waiting) {
          return words.trackerToldWaitLifted(number, told.title);
        }
        return words.trackerToldTaskStatus(status.name, number, told.title);
      case TrackerSetMode(:final number, :final mode):
        final told = item(number);
        if (told == null) return null;
        return words.trackerToldMode(
          _toldKind(told),
          number,
          told.title,
          mode.name,
        );
      case TrackerSetWaits(:final number, :final waits):
        final told = item(number);
        if (told == null) return null;
        return words.trackerToldWaits(
          number,
          told.title,
          trackerTaskNumbers(waits),
        );
      case TrackerDecideOffer(:final number, :final offer, :final decision):
        final told = item(number);
        if (told == null) return null;
        final kind = _toldKind(told);
        switch (decision) {
          case TrackerOfferDecision.fix:
            return words.trackerToldOfferFix(kind, offer, number, told.title);
          case TrackerOfferDecision.drop:
            return words.trackerToldOfferDrop(kind, offer, number, told.title);
          case TrackerOfferDecision.task:
            // The task the helper made of it, as [decideOffer] reads it;
            // another project's named by its folder.
            final made = (answer['task'] as num?)?.toInt();
            if (made == null) return null;
            final there = answer['task_project'] as String?;
            final own = {key, before.project, after.project};
            return there == null || own.contains(there)
                ? words.trackerToldOfferTask(
                    kind,
                    offer,
                    number,
                    told.title,
                    made,
                  )
                : words.trackerToldOfferTaskThere(
                    kind,
                    offer,
                    number,
                    told.title,
                    made,
                    there,
                  );
        }
      case TrackerAnswerQuestion(:final number, :final offer, :final said):
        final told = item(number);
        if (told == null) return null;
        final kind = _toldKind(told);
        // As the helper's note says it: an answer of one short line whole.
        final long = said.contains('\n') || said.length > _longestAnswerSaid;
        final left = told.openQuestions;
        // The answer made the gate's handing over stale (task 435): the
        // task went back to work at the stage it waited at.
        final was = _numbered(before, number);
        // At work after Continue, it loses the acceptance Continue opened.
        final stale =
            was != null &&
            (was.status == TrackerStatus.review ||
                was.resumedWait != null && told.resumedWait == null) &&
            told.status == TrackerStatus.working &&
            was.stage == told.stage;
        return [
          long
              ? words.trackerToldAnswerLong(kind, offer, number, told.title)
              : words.trackerToldAnswer(kind, offer, number, told.title, said),
          // To a proposed title (task 669): how the session gives the one
          // the words ask for.
          if (answer['retitle_from'] case final String from)
            words.trackerToldRetitle(kind, number, from),
          left.isEmpty
              ? words.trackerToldAnswersAll
              : words.trackerToldAnswersLeft(left.join(', ')),
          if (stale)
            left.isEmpty
                ? words.trackerToldHandoverStale
                : words.trackerToldHandoverStaleLeft,
        ].join(' ');
      case TrackerLetGo(:final epic):
        final told = _numbered(before, epic);
        if (told == null) return null;
        return words.trackerToldRelease(epic, told.title);
      // The item is gone with its feed: it is named as it was.
      case TrackerRemove(
        ref: TrackerNumber(value: final number),
        :final withTasks,
      ):
        final told = _numbered(before, number);
        if (told == null) return null;
        return words.trackerToldRemoved(
          !told.isEpic
              ? _toldKind(told)
              : withTasks
              ? 'epic'
              : 'heading',
          number,
          told.title,
        );
      case TrackerAddTask(:final epic?, :final deferred):
        final known = {for (final item in before.items) item.number};
        final added = after.items
            .where((item) => !known.contains(item.number))
            .firstOrNull;
        if (added == null) return null;
        // A deferred one is the lead's to know of, not to take (task 76).
        return deferred
            ? words.trackerToldAddedDeferred(added.number, added.title, epic)
            : words.trackerToldAdded(added.number, added.title, epic);
      default:
        return null;
    }
  }

  /// The longest answer typed into a console whole, as the helper's note
  /// has it.
  static const _longestAnswerSaid = 300;

  static TrackerItem? _numbered(TrackerList list, int number) =>
      list.items.where((item) => item.number == number).firstOrNull;

  /// How long a session launched for an item is waited for to take it
  /// ([starting]): long enough for an agent to start and make its first
  /// call, short enough that one that never came does not keep ▶ grey.
  static const startingFor = Duration(minutes: 2);

  /// Keeps that a session was launched for item [number] of [project]: its
  /// ▶ starts no second one while [starting] says so.
  void noteStarting(String project, int number) {
    if (_disposed) return;
    final key = _keyOf(project);
    final item = (key, number);
    _starting.remove(item)?.forget.cancel();
    _starting[item] = (
      holder: _heldBy(key, number),
      forget: Timer(startingFor, () {
        if (_starting.remove(item) != null) _notify();
      }),
    );
    _notify();
  }

  /// Whether a session launched for item [number] of [project]
  /// ([noteStarting]) is still on its way: launched less than [startingFor]
  /// ago, and the item still has the holder it had then. A ▶ pressed
  /// before the new session took the item would start another.
  bool starting(String project, int number) {
    final key = _keyOf(project);
    final started = _starting[(key, number)];
    return started != null && _heldBy(key, number) == started.holder;
  }

  /// The holder of item [number] of [key]'s list, as last answered.
  String? _heldBy(String key, int number) => switch (_lists[key]) {
    final list? => _numbered(list, number)?.session,
    null => null,
  };

  /// Forgets the starts of [key]'s items whose holder changed since.
  void _forgetTaken(String key) {
    final taken = [
      for (final MapEntry(key: item, value: started) in _starting.entries)
        if (item.$1 == key && _heldBy(key, item.$2) != started.holder) item,
    ];
    for (final item in taken) {
      _starting.remove(item)?.forget.cancel();
    }
  }

  Future<void> _read(String key) async {
    if (_reading.containsKey(key)) {
      _readAgain.add(key);
      return;
    }
    final done = _reading[key] = Completer<void>();
    try {
      do {
        _readAgain.remove(key);
        try {
          final answer = await _controller.trackerList(key);
          _problems.remove(key);
          _accept(key, TrackerList.fromJson(answer));
          _printWords(key, answer);
        } on Object catch (error) {
          _problems[key] = error;
          _notify();
        }
        // The snapshot named a revision while this read was out: if the
        // answer is not that one, the answer may have been taken before it.
        final named = _named.remove(key);
        if (named != null && _lists[key]?.revision != named) {
          _readAgain.add(key);
        }
      } while (_readAgain.contains(key) && !_disposed);
    } finally {
      _reading.remove(key);
      done.complete();
    }
  }

  /// Takes [list], read at a snapshot or answered to a change of the
  /// window's.
  void _accept(String key, TrackerList list, {bool created = false}) {
    _lists[key] = list;
    _forgetTaken(key);
    if (list.exists) _forgetAnswers(key, list);
    // A folder just made is there, whatever the list says of it.
    _folders[key] = list.exists || created;
    _homes[key] = _readHome(key);
    _followArchive(key, list.archiveVersion);
    // A review nobody is left to run is said out loud (task 390).
    if (list.exists) _controller.announceStuckReviews(list.project, list.items);
    _notify();
  }

  /// Reads [key]'s archive at [listed], the version a list named, unless
  /// the last list named it too: a stale page may have moved the reading
  /// on past it. A reading left unfinished, by a failure or by the book
  /// going, is taken up again with the next list. No version, and no rows
  /// are kept.
  void _followArchive(String key, String? listed) {
    if (!_archiveListed.containsKey(key) || _archiveListed[key] != listed) {
      _archiveListed[key] = listed;
      if (listed == null) {
        _archiveWanted.remove(key);
        _archives.remove(key);
        _archiveProblems.remove(key);
        return;
      }
      _archiveWanted[key] = listed;
    }
    if (_archiveWanted.containsKey(key)) unawaited(_readArchive(key));
  }

  void _forgetArchive(String key) {
    _archiveListed.remove(key);
    _archiveWanted.remove(key);
    _archives.remove(key);
    _archiveProblems.remove(key);
  }

  /// Reads [key]'s archive at [_archiveWanted] by pages, from the first,
  /// until a version is read whole. Each page is asked with the version,
  /// for the helper to tell a stale one; a stale page starts the reading
  /// again at the version it names. A version wanted meanwhile starts it
  /// again at that one. A failure leaves what was read, not complete.
  Future<void> _readArchive(String key) async {
    if (_archiveReading.containsKey(key)) return;
    final done = _archiveReading[key] = Completer<void>();
    try {
      while (!_disposed) {
        final version = _archiveWanted[key];
        final read = _archives[key];
        if (version == null || (read?.version == version && read!.complete)) {
          return;
        }
        await _readArchivePages(key, version);
      }
    } on HelperProtocolException catch (error) {
      _archiveFailed(key, error);
    } on HelperDisconnectedException catch (error) {
      _archiveFailed(key, error);
    } on FormatException {
      // A page of a shape this window does not know fails its casts: it is
      // the helper's answer that is wrong, said as a refused page is.
      _archiveFailed(key, _unreadablePage);
    } on TypeError {
      _archiveFailed(key, _unreadablePage);
    } finally {
      _archiveReading.remove(key);
      done.complete();
    }
  }

  static const _unreadablePage = HelperProtocolException(
    'invalid_response',
    'The helper sent a page of the archive this window cannot read.',
  );

  /// The helper gone or refusing a page: what was read stays, not
  /// complete, [archiveProblem] says why, and the next list asks again.
  void _archiveFailed(String key, Object error) {
    if (_disposed) return;
    _archiveProblems[key] = error;
    _notify();
  }

  /// One reading of [key]'s archive at [version], page after page, until
  /// the last, a stale page, or another version wanted.
  Future<void> _readArchivePages(String key, String version) async {
    final before = _archives[key]?.rows ?? const <TrackerArchiveRow>[];
    final read = <TrackerArchiveRow>[];
    String? cursor;
    do {
      final answer = await _controller.trackerArchive(
        key,
        version: version,
        cursor: cursor,
      );
      if (_disposed || _archiveWanted[key] != version) return;
      if (answer['stale'] == true) {
        switch (answer['version']) {
          case final String now when now != version:
            _archiveWanted[key] = now;
          // The helper has no index now: no rows until a list names one.
          // The version the last list named is forgotten too: the index
          // put back as it was, the next list names the same, and it is
          // read again from the first page.
          case null:
            _archiveListed.remove(key);
            _archiveWanted.remove(key);
            if (_archives.remove(key) != null) _notify();
          // Stale at the version asked: asked again, it would answer the
          // same. Left until a list names another.
          default:
            _archiveWanted.remove(key);
        }
        return;
      }
      read.addAll([
        for (final row in (answer['rows'] as List<Object?>? ?? const []))
          if (row is Map<String, Object?>) TrackerArchiveRow.fromJson(row),
      ]);
      cursor = answer['next'] as String?;
      final complete = cursor == null;
      final numbers = {for (final row in read) row.number};
      _archives[key] = TrackerArchiveRows(
        version: version,
        rows: complete
            ? read
            : [
                ...read,
                for (final row in before)
                  if (!numbers.contains(row.number)) row,
              ],
        complete: complete,
      );
      _archiveProblems.remove(key);
      _notify();
    } while (cursor != null);
  }

  /// Asks for [directory] while the snapshot's mark is not the one it was
  /// asked at.
  Future<void> _readDirectory() async {
    if (_directoryReading) return;
    _directoryReading = true;
    try {
      while (!_disposed && _controller.isConnected) {
        final mark = _controller.snapshot?.trackerDirectoryMark ?? 0;
        if (mark == _directoryMark) return;
        _directoryMark = mark;
        if (mark == 0) return;
        final read = TrackerDirectory.fromJson(
          await _controller.trackerDirectory(),
        );
        if (_disposed) return;
        if (read != _directory) {
          _directory = read;
          _notify();
        }
      }
    } on HelperProtocolException {
      // A refusal: what was read stays, and the next mark asks again.
    } on HelperDisconnectedException {
      // Asked again once the helper is back.
    } on FormatException {
      // An answer of a shape this window does not know.
    } on TypeError {
      // The same.
    } finally {
      _directoryReading = false;
    }
  }

  void _onController() {
    _endIdleRuns();
    final connected = _controller.isConnected;
    final returned = connected && !_wasConnected;
    final changed = connected != _wasConnected;
    _wasConnected = connected;
    if (returned) _directoryMark = 0;
    unawaited(_readDirectory());
    final mark = workflowMark;
    final marked = mark != _workflowMark;
    _workflowMark = mark;
    // What a periodic task's run does is in no list: a tab reads it from the
    // snapshot (task 152).
    final runs = _runsOf(_controller.routineTasks);
    final moved = !listEquals(runs, _runs);
    _runs = runs;
    if (changed || marked || moved || _foldersCame()) _notify();
    if (_controller.snapshot?.movedRoutines case final routines?
        when routines.isNotEmpty) {
      _moveRoutines(routines);
    }
    if (_watched.isEmpty) return;
    final revisions = _controller.snapshot?.trackers;
    for (final key in _watched) {
      if (returned) {
        // A helper that came back may have restarted: its revisions begin
        // again, and one that equals the cached number says nothing.
        unawaited(_read(key));
        continue;
      }
      if (revisions == null) continue;
      final now = revisions[key];
      final before = _seen[key];
      if (now == null) {
        _seen.remove(key);
        // A tracker the helper stopped reading is asked about again: it
        // reads it afresh, and says what is there now.
        if (before != null) unawaited(_read(key));
        continue;
      }
      _seen[key] = now;
      final words = _controller.snapshot?.sessionWords[key];
      if (words != null && words != _wordsSeen[key]) {
        // Asked for even while a read is under way: its answer may have
        // been taken before the helper held the word.
        _wordsSeen[key] = words;
        unawaited(_read(key));
      }
      final cached = _lists[key];
      if (before != now) _folders[key] = _folderExists(key);
      if (_reading.containsKey(key)) {
        _named[key] = now;
      } else if (cached == null ||
          _problems.containsKey(key) ||
          cached.revision != now) {
        // A first read that failed or a re-read that did not come through is
        // tried again whenever the snapshot names the project.
        unawaited(_read(key));
      }
    }
  }

  /// How often the disk is asked again about a project with no folder.
  static const _foldersAskedEvery = Duration(seconds: 5);

  /// When [_foldersCame] last asked the disk of every such project.
  DateTime? _foldersAsked;

  /// Reads the disk again for the projects with no `.saqlume` or no tracker;
  /// whether one has it now. Those with no `.saqlume` whose revision the
  /// snapshot names anew are read at once, the others every
  /// [_foldersAskedEvery]: of a folder put there by hand, a clone moved in
  /// place, nobody tells, as the helper watches only what the window asked
  /// of (task 616). A project whose list was read is the helper's to tell.
  bool _foldersCame() {
    final revisions = _controller.snapshot?.trackers;
    final now = clock.now();
    final asked = _foldersAsked;
    final due =
        asked == null || now.difference(asked).abs() >= _foldersAskedEvery;
    if (due) _foldersAsked = now;
    var came = false;
    for (final MapEntry(:key, value: known) in _homes.entries.toList()) {
      if (known.home) continue;
      final named = revisions != null && revisions[key] != known.at;
      if (!named && !(due && _lists[key] == null)) continue;
      came = (_homes[key] = _readHome(key)).home || came;
    }
    if (!due) return came;
    for (final MapEntry(:key, value: there) in _folders.entries.toList()) {
      if (there || _lists[key] != null || !_folderExists(key)) continue;
      _folders[key] = true;
      // The routines may have come with it.
      if (_homes.containsKey(key)) _homes[key] = _readHome(key);
      came = true;
    }
    return came;
  }

  /// What the runs of periodic tasks did when last heard of: the part
  /// of each summary a tab draws ([routineLive]).
  List<Object> _runs = const [];

  static List<Object> _runsOf(List<RoutineTaskSummary> tasks) => [
    for (final task in tasks)
      if (task.run case final run?)
        (task.project, run, task.paused, task.pausable, task.lowered),
    // Till when one on events waits and what keeps it from running: its
    // header says neither (task 383).
    for (final task in tasks)
      if (task.kind == RoutineKind.event)
        (task.project, task.key, task.next, task.notWritten, '${task.deaf}'),
  ];

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    // The window is going: with no disk to wait on, no tab comes back to
    // its draft. Kept there ([saveDrafts]), the pictures wait with it.
    if (_store == null) {
      for (final draft in _drafts.values) {
        draft.pictures.forEach(_deletePicture);
        draft.edit?.pictures.forEach(_deletePicture);
      }
    }
    _drafts.clear();
    for (final drafts in [..._lineDrafts.values, ..._sessionDrafts.values]) {
      drafts.dispose();
    }
    _lineDrafts.clear();
    _sessionDrafts.clear();
    for (final started in _starting.values) {
      started.forget.cancel();
    }
    _starting.clear();
    _controller.removeListener(_onController);
    _answersTyped.dispose();
    super.dispose();
  }
}

/// Tells that an answer typed under a question changed
/// ([TrackerBook.answersTyped]): not the whole book, which would draw the
/// window anew with every letter.
final class _Typed extends ChangeNotifier {
  void tell() => notifyListeners();
}

/// A text [TrackerBook] keeps for a console till its question goes
/// (task 411): whose console, by the holder and its process, and done once
/// it went or was given up.
final class _QuestionWait {
  _QuestionWait(this.mark);

  final (String, TrackerProcess?) mark;
  final done = Completer<void>();
}
