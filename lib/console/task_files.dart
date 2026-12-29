import 'dart:async';
import 'dart:ui' show Offset;

import 'console_file_menu.dart';
import 'console_link.dart';

/// A task of the tracker the words are of, by its [number], and its
/// [folder], absolute, where `put_file` lays its files ([TaskFiles]).
typedef MdTaskFolder = ({int number, String folder});

/// The words of a menu's item for [task]'s file of [name], a name alone
/// two or more tasks have: `#86 review-1.md`.
String taskFileLabel(MdTaskFolder task, String name) => '#${task.number} $name';

/// How long a Command-click or the right button waits for the folders
/// [TaskFiles.tasks] still waits for ([TaskFiles.pending]): the helper lays
/// a snapshot out from git, which takes it a fraction of a second; one that
/// takes longer is read without them, as before they were awaited.
const taskFoldersWaitLimit = Duration(seconds: 3);

/// Where a path a session's words name is read from: the folders of the
/// tasks the words are of — those a session holds, a feed's own — whose
/// files a session names by their names alone, and the session's folder.
/// One rule for every view of a session's words: History's page and a
/// task's feed (task 86), the header over the page and the console's
/// own terminal (task 226), where the name of a task's file did not open.
///
/// Made at a press, with what the view has then: [tasks] and [pending] are
/// asked as the press reads them.
final class TaskFiles {
  const TaskFiles(
    this.links, {
    required this.session,
    this.tasks,
    this.pending,
  });

  final ConsoleLinks links;

  /// The session's folder, which bare paths are read from.
  final String? session;

  /// The folders of the tasks the words are of, in turn. A name alone is
  /// read from them before [session], a path with folders when it names
  /// nothing from [session]; either only when it names something inside
  /// the task's folder. What names something in two or more of them is
  /// offered by a menu, an item a task by its number: the owner,
  /// 2026-12-08, «#86 при нескольких задачах показывай меню выбора».
  final List<MdTaskFolder> Function()? tasks;

  /// Done once the folders [tasks] still waits for are told, null when it
  /// waits for none: the snapshots of the archived tasks a session held
  /// before, laid out by the helper on the first look. A Command-click on
  /// what [tasks] may name waits for it, its name by the pointer,
  /// [taskFoldersWaitLimit] at most: it opened the session's file of the
  /// name (the second review of task 182, finding 1).
  final Future<void>? Function()? pending;

  List<MdTaskFolder> get _tasks => tasks?.call() ?? const <MdTaskFolder>[];

  /// The folder [text], a path a line names, is read from: the first of
  /// [tasks] it names something inside ([ConsoleLinks.targetIn]), or the
  /// session's. A session in a worktree names a file `put_file` laid in its
  /// task by the name alone, and its project's search found another task's
  /// file of that name.
  ///
  /// A name alone, without a `/`, is the tasks' before the session's: the
  /// project's `requirements.md` opened in the place of the task's (codex's
  /// review of task 86, finding 1). A path with folders in it is the
  /// session's when it names something there, as `lib/main.dart`.
  String? folderOf(String text) => tasksOf(text).firstOrNull?.folder ?? session;

  /// The tasks of [tasks] [text] is read from, as [folderOf] reads it, in
  /// their order: each it names something inside, one task a file; none
  /// when it is the session's. Two or more for a name alone are offered by
  /// a Command-click to choose from: an epic's lead holds a dozen tasks,
  /// and several of them have a `review-1.md`. A path with folders in it
  /// opens from the first, as before the menu (codex's review of task 86's
  /// menu, finding 2).
  List<MdTaskFolder> tasksOf(String text) {
    final tasks = _tasks;
    if (tasks.isEmpty) return const [];
    if (text.contains('/') && links.target(text, folder: session) != null) {
      return const [];
    }
    final named = <Uri>{};
    return [
      for (final task in tasks)
        if (links.targetIn(text, folder: task.folder) case final file?
            when named.add(file))
          task,
    ];
  }

  /// Whether [code], the words of a code span, name something inside one
  /// of [tasks]: a file `put_file` laid in a task may have a name with no
  /// extension, as `REVIEWREADME`, which no pattern takes for a path
  /// (codex's review of task 86, finding 2).
  bool inTaskFolder(String code) =>
      _tasks.any((task) => links.targetIn(code, folder: task.folder) != null);

  /// What a press waits for before it reads [text]: [pending], when [text]
  /// may be read from one of [tasks], as [tasksOf] reads it; null when
  /// there is nothing to wait for, or for a path with folders that names
  /// something in the session's.
  Future<void>? pendingFor(String text) {
    final pending = this.pending?.call();
    if (pending == null) return null;
    if (text.contains('/') && links.target(text, folder: session) != null) {
      return null;
    }
    return pending;
  }

  /// Whether [address], a link's — an OSC 8 link's in the terminal, a
  /// Markdown link's in the page's header — is a relative path to read as a path
  /// a line names: one of [tasks] has it ([tasksOf]), or the folders still
  /// coming may ([pendingFor]). Claude Code writes `[plan](requirements.md)`
  /// as an OSC 8 link, and the terminal opened its address from the
  /// session's folder (the review of task 226, round 1, finding 1); an
  /// address with a scheme, or from the root or home, is read as before.
  bool readsAddress(String address) {
    // A file's name and its line, `requirements.md:12`, has no scheme
    // (the review of task 226, round 2, finding 1).
    if (address.startsWith('/') ||
        address.startsWith('~') ||
        consoleLinkHasScheme(address)) {
      return false;
    }
    return tasksOf(address).isNotEmpty || pendingFor(address) != null;
  }

  /// Waits for [pending], when the press at [global] found no link but
  /// [codes], the words in backticks or a run of the terminal's colour
  /// under it, then opens the first of them that names something inside a
  /// task's folder ([inTaskFolder], [openNamed]): a name with no
  /// extension is a link only once a task's folder has it, and the first
  /// press on one in a snapshot still coming did nothing (the review of
  /// task 226, round 1, finding 3), as History's page waits for it. False,
  /// and nothing waits, when nothing is coming or there are no [codes].
  bool followComing(
    ConsoleFileMenuController seeker,
    List<String> codes,
    Offset global, {
    String above = '',
  }) {
    final pending = this.pending?.call();
    if (pending == null || codes.isEmpty) return false;
    if (!seeker.after(
      pending,
      name: codes.first,
      position: global,
      limit: taskFoldersWaitLimit,
      then: ({required scrolled}) {
        final code = codes.where(inTaskFolder).firstOrNull;
        if (code == null) {
          links.journal('cmd-click: no link');
        } else {
          openNamed(seeker, code, global, above: above, scrolled: scrolled);
        }
      },
    )) {
      links.journal('cmd-click: a link, no menu to follow it');
    }
    return true;
  }

  /// Whether [tasks] still has [task] and [text] still names something
  /// inside its folder, as when a menu offered its file; else the beep,
  /// and the journal says what [press] chose. The menu stays open while a
  /// task is let go or its file goes, and the project's search then opened
  /// another file of the name (codex's review of task 86's menu, finding 1).
  bool stillIn(String text, MdTaskFolder task, {required String press}) {
    if (_tasks.contains(task) &&
        links.targetIn(text, folder: task.folder) != null) {
      return true;
    }
    links.refuse("$press: a task's file, gone from it when chosen");
    return false;
  }

  /// Opens [text] as a Command-click at [global] does, by [seeker]'s menu:
  /// from a task's folder or the session's ([folderOf]), a name alone two
  /// or more tasks have by a menu to choose the task. [above], the text
  /// before it, puts first the files a search finds in a folder it names.
  /// [scrolled], the page scrolled under the press while [pending] was
  /// awaited: no menu, as after a search (codex's review of task 86's menu,
  /// finding 3).
  void openNamed(
    ConsoleFileMenuController seeker,
    String text,
    Offset global, {
    required String above,
    bool scrolled = false,
  }) {
    if (tasksOf(text) case final tasks
        when tasks.length > 1 && !text.contains('/')) {
      if (scrolled) {
        links.journal("cmd-click: a task's file, no menu: the page scrolled");
      } else if (!seeker.choose([
        for (final task in tasks)
          (
            label: taskFileLabel(task, text),
            open: () {
              if (!stillIn(text, task, press: 'cmd-click')) return;
              unawaited(links.open(text, folder: task.folder));
            },
          ),
      ], global)) {
        links.journal("cmd-click: a task's file, no menu to choose");
      }
    } else if (!seeker.follow(
      text,
      global,
      folder: folderOf(text),
      above: above,
      scrolled: scrolled,
    )) {
      links.journal('cmd-click: a link, no menu to follow it');
    }
  }

  /// Opens [text] as a Command-click at [global] does ([openNamed]), once
  /// the folders [pending] waits for are told when [text] may be read from
  /// one of them ([pendingFor]), [taskFoldersWaitLimit] at most.
  void follow(
    ConsoleFileMenuController seeker,
    String text,
    Offset global, {
    String above = '',
  }) {
    final pending = pendingFor(text);
    if (pending == null) {
      openNamed(seeker, text, global, above: above);
    } else if (!seeker.after(
      pending,
      name: text,
      position: global,
      limit: taskFoldersWaitLimit,
      then: ({required scrolled}) =>
          openNamed(seeker, text, global, above: above, scrolled: scrolled),
    )) {
      links.journal('cmd-click: a link, no menu to follow it');
    }
  }

  /// The file of [text] in each task it is in, by its task's number
  /// ([taskFileLabel]), for the right button's menu, when it is a name
  /// alone two or more of [tasks] have, as a Command-click offers them
  /// ([openNamed]); null otherwise, and the menu offers the one file
  /// [folderOf] reads it from. Each item chosen asks [stillIn] again:
  /// [press] says which press, in the journal.
  List<ConsoleLabelledFile>? filesInTasks(
    String text, {
    required String press,
  }) {
    if (text.contains('/')) return null;
    final tasks = tasksOf(text);
    if (tasks.length < 2) return null;
    return [
      for (final task in tasks)
        if (links.fileAt(text, folder: task.folder) case final file?)
          (
            label: taskFileLabel(task, text),
            file: file,
            still: () => stillIn(text, task, press: press),
          ),
    ];
  }

  /// Opens at the global [global] [seeker]'s menu of the right button for
  /// [text], a path a line names, as History's page offers it: a task
  /// each for a name alone two or more tasks have ([filesInTasks]), else
  /// the file read from a task's folder or the session's ([folderOf]), or
  /// what a search of the project finds, those in a folder [above] names
  /// first, [orElse] when that search finds nothing
  /// ([ConsoleFileMenuController.offer]). False, and no menu, when it
  /// names nothing.
  bool offerNamed(
    ConsoleFileMenuController seeker,
    String text,
    Offset global, {
    String above = '',
    void Function()? orElse,
  }) {
    if (filesInTasks(text, press: 'right click') case final files?) {
      return seeker.offerFiles(files, global);
    }
    return seeker.offer(
      text,
      global,
      folder: folderOf(text),
      above: above,
      orElse: orElse,
    );
  }

  /// Opens the right button's menu at [global] for [text], as
  /// [offerNamed] does, once the folders [pending] waits for are told when
  /// [text] may be read from one of them ([pendingFor]),
  /// [taskFoldersWaitLimit] at most, as a Command-click waits ([follow]).
  /// With no [text], [codes], the words in backticks or a run of the
  /// terminal's colour under the press, wait for them too: the first that
  /// names something inside a task's folder then is offered
  /// ([inTaskFolder]), as [followComing] opens it. The menu of the right
  /// button in the console's terminal and the summary offered the
  /// session's file of the name or the project's, never the task's (task
  /// 310). True when the press is the menu's: it offered one, or waits.
  /// [orElse], the view's own menu, once the press it took names nothing
  /// after all: the search finds nothing, or what it waited for names
  /// nothing; not after a scroll (the review of task 310, round 1,
  /// finding 1).
  bool offer(
    ConsoleFileMenuController seeker,
    String? text,
    Offset global, {
    String above = '',
    List<String> codes = const [],
    void Function()? orElse,
  }) {
    final pending = text == null
        ? (codes.isEmpty ? null : this.pending?.call())
        : pendingFor(text);
    if (pending == null) {
      return text != null &&
          offerNamed(seeker, text, global, above: above, orElse: orElse);
    }
    if (seeker.after(
      pending,
      name: text ?? codes.first,
      position: global,
      limit: taskFoldersWaitLimit,
      open: false,
      then: ({required scrolled}) {
        if (scrolled) {
          links.journal('right click: no menu: the page scrolled');
          return;
        }
        final named = text ?? codes.where(inTaskFolder).firstOrNull;
        if (named == null) {
          links.journal('right click: no link');
          orElse?.call();
        } else if (!offerNamed(
          seeker,
          named,
          global,
          above: above,
          orElse: orElse,
        )) {
          orElse?.call();
        }
      },
    )) {
      return true;
    }
    links.journal('right click: no menu to wait in');
    return text != null &&
        offerNamed(seeker, text, global, above: above, orElse: orElse);
  }
}
