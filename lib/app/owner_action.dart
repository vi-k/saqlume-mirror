part of 'action_log.dart';

/// Every action of the owner's the journal tells of (task 356). The line's
/// `event` is the name here in snake case: [sessionStop] is `session_stop`.
///
/// An event is the press, not what came of it: `session_stop` with
/// `dialog_answer` after it, `what: stop_session` and `on: false`, is a stop
/// called off. What the app does by itself — the tabs put back at its start,
/// the page shown after a close — is no action and has no name here.
///
/// A new one is told with [acted]; the cases of
/// `test/app/owner_action_test.dart` ask for a line over it here and a place
/// that writes it.
enum OwnerAction {
  // The window.

  /// The window was closed, minimised, hidden or taken to the full screen, or
  /// came back from it: `what` says which.
  windowState,

  /// ⌘Q or «Quit», and the quit a script asks for, which cannot be told from
  /// them. `quit_answer` says what the plaque over it was told.
  quit,

  /// A button of the plaque that asks before the quit: `on` is «Quit».
  quitAnswer,

  /// An item of the menu bar that has no action of its own here: `what`.
  menuPress,

  /// An item of «Edit», or the key of one the window takes by itself: `what`.
  editCommand,

  /// A divider was let go: `what` is the panel it makes wider or narrower.
  panelResize,

  /// A button of the column at the right edge, or its key: `what` is the tab,
  /// `on` false for the one that folds the panel.
  panelTabPress,

  // The panel's blocks.

  /// A block was sent to another tab or side by its menu, or carried there:
  /// `what` is the block, `to` where.
  blockMove,

  /// A block was put on a panel or taken off it, by the panel's menu or the
  /// block's card: `what` is the block, `place` the panel, `on` whether it
  /// stands there now.
  blockToggle,

  /// A panel of the owner's own was made (task 663).
  panelMake,

  /// The name or the sign of one was changed.
  panelChange,

  /// One was deleted.
  panelRemove,

  /// A panel was shown or hidden: `what` is which, `place` whether here alone
  /// or in every project, `on` whether it is shown now.
  panelShow,

  /// The button of a panel was put in another place of the column: `what` is
  /// whose, `to` whose it went next to.
  panelMove,

  /// A block or a part of one was folded or unfolded: `what` is which, `on`
  /// whether it is folded now.
  blockFold,

  /// A block was given the whole height of its side, or the side its other
  /// blocks back: `what` is the block, `on` whether it is tall now.
  blockTall,

  /// A colour was chosen for a block, a drawer or a section, `place`: `to` is
  /// the hue, `what` the session's or the machine's colour, `on` false the
  /// colour taken away.
  colourChoice,

  /// How much a block shows: `what`, `count`.
  blockOption,

  /// The search or the filter of a block or a text was opened or closed: `on`.
  /// What is typed into it is never written.
  searchToggle,

  /// A page of the window was opened: `what`.
  pageOpen,

  /// A copy button, or ⌘C where the window itself copies: `what` is what of,
  /// not the text.
  copyPress,

  /// «Quote», or ⌘' where the page itself quotes: what is chosen goes into
  /// the field under it; `what` is what of, not the text.
  quotePress,

  // Sessions.

  /// A session's row, its name elsewhere or its banner was pressed: it comes
  /// into the centre, or its terminal to the front.
  sessionOpen,

  /// «+» and what stands for it: the picker of a new session.
  sessionNew,

  /// «Start» in the picker of a new session: `what` is the agent, `to` the
  /// mode.
  sessionStart,

  /// «Stop» in a session's card.
  sessionStop,

  /// «Unload» in a session's card.
  sessionUnload,

  /// «Delete» in a session's card.
  sessionRemove,

  /// «End it» under the Conversation of a session that has finished.
  sessionEnd,

  /// «Keep it» there.
  sessionKeep,

  /// «Seen» in a session's card.
  sessionSeen,

  /// «Watch» and «Stop watching»: `on` is watched.
  sessionWatch,

  /// «Make it Saqlume's».
  sessionOwn,

  /// The login of a session: the menu opened, or with `on` true one picked.
  sessionLogin,

  /// The section of a session: the menu opened, or with `on` true one
  /// picked.
  sessionSection,

  /// «Rename» in a session's card: the command typed into its prompt.
  sessionRename,

  /// The view of the Agents block, all or only the watched: `on` is all.
  sessionsView,

  /// The Sections of the Agents block: folded, hidden, pinned, ordered or
  /// set apart, or made, renamed and deleted in Settings: `what`.
  sectionChange,

  /// A folder of a session, a section, a terminal or a worktree in the
  /// Finder.
  folderReveal,

  /// A folder of one of those in a code editor.
  folderEdit,

  // Terminals and consoles.

  /// A new terminal.
  terminalNew,

  /// A press on a terminal's row.
  terminalOpen,

  /// «×» of a terminal.
  terminalClose,

  /// The terminal under a console opened or put away: `on`.
  bottomTerminalToggle,

  /// A button over a console or a terminal: its history, or, when it has
  /// ended, again or close it: `what`.
  consolePress,

  /// Something went into a console, a terminal or the prompt by ⌘V or by
  /// being carried there; never what. `count` is how many files were
  /// carried.
  consolePaste,

  /// A link, a path or a place in a console or a text was followed: `what` is
  /// its kind.
  linkOpen,

  // The centre.

  /// A tab over the centre was pressed: `what` is its kind.
  tabOpen,

  /// A tab over the centre was closed.
  tabClose,

  /// A tab over the centre was carried along the bar.
  tabMove,

  /// The look of a file's tab: as text, as its source, its changes: `to`.
  tabLook,

  /// Remarks on the places of a tab's picture or page turned on or off: `on`.
  tabMarks,

  /// A remark on a place was given to the prompt or the comment.
  markAdd,

  /// A round of ⌃Tab ended, or a place of its list was pressed: `what` is the
  /// place it ended on, and the `centre` fields are where it began.
  centreSwitch,

  /// The Conversation over a console shown or put away: `on`.
  conversationToggle,

  // The Conversation and what an agent asks.

  /// A prompt written in the Conversation's field was sent: `count` is how
  /// many pictures went with it.
  promptSend,

  /// What was held before going out was taken back: Esc, or «Cancel».
  sendCancel,

  /// Pictures were put beside a prompt or an answer, or taken from it: `on`,
  /// `count`.
  pictureAttach,

  /// An option of a question was pressed: `count` is the question's place,
  /// `option` the option's, both from 1; `option` 0 is the owner's own words.
  questionOption,

  /// The answers to a question were sent: `option` when one press did both,
  /// `count` how many questions there were.
  questionAnswer,

  /// A question was put away unanswered.
  questionDecline,

  /// A question codex asked while it works on was opened, or with `on`
  /// folded into its line again: `count` is how many it asks.
  questionFold,

  /// A permission was answered: `option` is the option's place from 1.
  permissionAnswer,

  /// The plaque of a session that asks to run a command or to take a
  /// picture: `what` is which, `on` allowed, `to` for how long.
  consentAnswer,

  /// The plaque itself was pressed: its session opens.
  consentOpen,

  /// A thing of the Conversation shown, folded or filtered: `what`.
  conversationView,

  // The tracker.

  /// A page of a task, an epic or a release was opened.
  itemOpen,

  /// The form of a new task, epic or release was opened: `what`.
  itemNew,

  /// A task, an epic or a release was made: `what`.
  itemAdd,

  /// The status of an item was changed: `to` is the new one.
  itemStatus,

  /// A tab of an epic's page was pressed (task 539): `what` is its tasks or
  /// its conversation.
  epicTab,

  /// A stage of a task was accepted, sent back, let go on or turned: `what`.
  itemStage,

  /// A word of the owner's was sent into an item's conversation.
  itemNote,

  /// An item was edited: `what` is the part, never its text.
  itemEdit,

  /// An item was carried into an epic or a release, `what`, or out of one:
  /// `on` false.
  itemMove,

  /// An item was deleted.
  itemDelete,

  /// ▶ or another button that hands an item to a session: `what`.
  itemSession,

  /// An offer of a session's was decided: `what` is its kind, `to` the
  /// decision.
  offerAnswer,

  /// A question of a session's in the tracker was answered: `option` is the
  /// option's place from 1, and none for the owner's own words.
  itemAnswer,

  /// A filter, a fold or an order of the tracker's rows: `what`.
  trackerView,

  /// What the tab of a task's changes shows was chosen (task 452): `what` is
  /// a part of the work, a file, or the next or previous edit.
  changesPress,

  /// A button of a periodic task: `what`.
  routinePress,

  /// A button of the review the app runs of a task (task 390): `what`.
  reviewPress,

  /// The stages of the tracker's tasks in Settings: `what`.
  workflowPress,

  /// A button of the tracker's own in the panel or the menu: `what`.
  trackerPress,

  // Files and Git.

  /// A file was opened in a tab or chosen in a block.
  fileOpen,

  /// A file was shown in the Finder.
  fileReveal,

  /// A file was opened in a code editor.
  fileEdit,

  /// An html file was opened in the browser, from its tab's menu.
  fileBrowse,

  /// A file or a folder was made, renamed, deleted or carried: `what`.
  fileChange,

  /// Files were let go over the window: `count`.
  filesDrop,

  /// A commit's page or a pull request in the browser: `what`.
  webOpen,

  /// The button of the Git tab that makes a repository.
  repositoryStart,

  // Devices, processes, worktrees, the load desk.

  /// A button of a device's row: `what`.
  devicePress,

  /// «Stop» or the pin of a process: `what`.
  processPress,

  /// «Delete» of a worktree.
  worktreeRemove,

  /// A button of the load desk: `what`.
  loadPress,

  // Alerts and Settings.

  /// A button of an alert or an incident: `what`.
  alertPress,

  /// A button of a banner of macOS's; which one is not said.
  bannerPress,

  /// A setting was changed: `what` is the setting, `to`, `on` or `count` its
  /// new value, when it is a word of the app's own, a yes or no or a number.
  settingChange,

  /// A button of Settings that does a thing rather than keeps one: `what`.
  settingsPress,

  /// The sleep mode or the lid's, in the line of state or Settings: `what`,
  /// `to`, `on`.
  sleepChoice,

  /// A dialog was answered: `what` is the dialog, `on` yes or no, and no
  /// `on` when it was put away.
  dialogAnswer;

  /// [name] as the journal has it.
  String get event => _snake(name);
}

/// How an action was asked for, where it was not a press in the window.
enum ActBy {
  /// A key the window itself takes.
  key,

  /// The menu bar, by the pointer or its key: the host does not say which.
  menu,

  /// Carried by the mouse.
  drag,

  /// A banner, or a panel of the host's outside the window.
  banner,
}

/// What an action is of, where no list of the app's own names it: the word
/// after `what`.
enum ActOf {
  accept,
  acceptSkip,
  actionLog,
  add,
  again,
  agentVersions,
  alert,
  alertExplanation,
  allFolders,
  allProjects,
  allReleases,
  allTasks,
  always,
  analytics,
  apart,
  archive,
  awayReturn,
  beside,
  bottomTerminal,
  capturePolicy,
  card,
  cells,
  changes,
  chart,
  chartHelp,
  chartOrder,
  chooseFile,
  close,
  closeBusy,
  codeEditor,
  command,
  commit,
  connect,
  console,
  consoleBold,
  consoleFont,
  consoleWeight,
  conversation,
  copyToProject,
  copyUser,
  deferPolicy,
  delete,
  discard,
  disconnect,
  dismiss,
  down,
  draft,
  draftDiscard,
  edit,
  editUser,
  end,
  entry,
  epic,
  exactTimes,
  explain,
  exportPreview,
  extendProject,
  feedEnd,
  feedStart,
  field,
  figure,
  file,
  fileMenu,
  files,
  filter,
  filterPeriod,
  filterTag,
  filterType,
  find,
  finding,
  findNext,
  findPrevious,
  folder,
  forget,
  forgetProject,
  foundIn,
  goOnAfterErrors,
  heldItem,
  helperRegister,
  helperUnregister,
  hide,
  history,
  hold,
  hookInstall,
  hookRemove,
  hooks,
  hooksRepair,
  importTodo,
  item,
  itemClose,
  itemConfirm,
  itemDelete,
  itemWait,
  kill,
  language,
  launch,
  leaseDrop,
  leaseHandOver,
  leaseSeize,
  leaseTake,
  leaseToQueue,
  letGo,
  lid,
  lidHoldLimit,
  limit,
  limitPace,
  limitsPoll,
  lineComment,
  lineComments,
  loadStop,
  loginAdd,
  loginItems,
  loginRemove,
  loginShown,
  machine,
  make,
  markdown,
  menu,
  mode,
  monitoring,
  more,
  move,
  newFile,
  newFolder,
  newItem,
  newRelease,
  newSession,
  newType,
  nextOnce,
  notice,
  offer,
  onceAt,
  open,
  openAtLogin,
  openOffers,
  otherCopy,
  outsideFile,
  overview,
  ownPanel,
  page,
  pair,
  path,
  pause,
  paused,
  pauseRun,
  period,
  pictureSide,
  pictureView,
  routine,
  routineAllow,
  routineNext,
  routineSettings,
  pin,
  prepare,
  programs,
  project,
  prompt,
  pullRequest,
  question,
  queueAnswer,
  queueRemove,
  queueShow,
  quit,
  recentFolder,
  release,
  releaseName,
  removeTracker,
  removeTrackerFailed,
  rename,
  replaceUser,
  request,
  resetUser,
  restart,
  reviewsShown,
  rowCount,
  rowOrder,
  ruleSensitivity,
  ruleOwnNumbers,
  run,
  runPolicy,
  saveTracker,
  screenRecording,
  section,
  sectionRename,
  selection,
  sendBack,
  sendDelay,
  session,
  sessionLogin,
  sessionLoginFailed,
  sessionRemove,
  sessionRemoveFailed,
  sessionShow,
  sessionStop,
  sessionStopForce,
  sessionStopped,
  sessionStopRefused,
  sessionUnload,
  sessionUnloadFailed,
  settings,
  show,
  showNew,
  signMotion,
  signStyle,
  since,
  shortName,
  shutDown,
  smaller,
  stageRule,
  stageRuleDrop,
  startEmulator,
  startServer,
  startSimulator,
  startTracker,
  statusBar,
  stop,
  tab,
  tags,
  task,
  tasks,
  telegram,
  telegramLink,
  telegramRepeat,
  telegramToken,
  terminal,
  theme,
  title,
  titleAndRequest,
  toCurrent,
  toNew,
  toWifi,
  trust,
  type,
  typeBase,
  typeDefault,
  typeDrop,
  typeFile,
  typeLook,
  typeReturn,
  typeSign,
  uninstall,
  uninstallAppStayed,
  uninstallLeft,
  uninstallRegister,
  untrack,
  up,
  updateCheck,
  updateChecks,
  viewEffective,
  viewStandard,
  waitingOnly,
  waits,
  words,
  workflowConfirm,
  working,
  worktreeForgetFailed,
  worktreeRemove,
  worktreeRemoveDone,
}

/// One action of the owner's, as [acted] and [act] write it down.
///
/// Every field is an id, a number, a yes or no, a word of the app's own
/// ([Enum]) or a key of a task's type ([TrackerTypeKey]): no text gets into
/// a line, whoever adds the next button. A session is told by its ids, an
/// item of a tracker by its number, a file by its kind alone
/// ([loggedFileKind]).
final class Act {
  const Act(
    this.action, {
    this.by,
    this.place,
    this.what,
    this.to,
    this.toType,
    this.toField,
    this.session,
    this.row,
    this.item,
    this.file,
    this.option,
    this.count,
    this.on,
  }) : assert(
         (to == null ? 0 : 1) +
                 (toType == null ? 0 : 1) +
                 (toField == null ? 0 : 1) <=
             1,
         'one thing it was turned to',
       );

  final OwnerAction action;

  /// How it was asked for; nothing for a press in the window.
  final ActBy? by;

  /// Where in the window, when the action is in more than one place.
  final Enum? place;

  /// What was pressed or chosen, and what it was turned to.
  final Enum? what, to;

  /// The type of task it was turned to, or whose tasks a filter hid or
  /// showed (task 424): written as [to], by its key, a project's own as
  /// well as a standard one.
  final TrackerTypeKey? toType;

  /// The field of a task's type it was set or taken away of (task 425):
  /// written as [to], by its key, a word of the project's own.
  final String? toField;

  /// The session it is over: its agent, its conversation's id and its row's.
  final AgentSession? session;

  /// The row's id, where only that is known: a terminal's, or a session's.
  final String? row;

  /// The number of the task, the epic or the release.
  final int? item;

  /// The file's path, of which only [loggedFileKind] is written.
  final String? file;

  /// The option's place in its list, from 1.
  final int? option;

  final int? count;

  /// Yes or no, on or off, shown or put away.
  final bool? on;

  Map<String, Object?> get _fields => {
    'by': ?_word(by),
    'place': ?_word(place),
    'what': ?_word(what),
    'to': ?(_word(to) ?? toType?.key ?? toField),
    if (session case final session?) ...{
      'agent': agentVendorToJson(session.vendor),
      'session_id': ?loggedId(session.knownConversationId ?? session.threadId),
      'row_id': ?loggedId(session.id),
    } else
      'row_id': ?loggedId(row),
    'item': ?item,
    'file': ?loggedFileKind(file),
    'option': ?option,
    'count': ?count,
    'on': ?on,
  };
}

/// What the centre shows, under every line of the journal: what was open as
/// the owner pressed, before the press changed it.
final class ActScene {
  const ActScene({
    required this.centre,
    this.row,
    this.item,
    this.tab,
    this.file,
  });

  /// A page, a console, a terminal, an item of the tracker or a project.
  final Enum centre;

  /// The row of the console or the terminal there; with no row yet, the
  /// job's id or the terminal's.
  final String? row;

  /// The number of the tracker's item there, or on the tab shown.
  final int? item;

  /// The tab shown over the place, when it is not the place's own.
  final Enum? tab;

  /// The path of the file on that tab, of which only its kind is written.
  final String? file;

  Map<String, Object?> get _fields => {
    'centre': ?_word(centre),
    'centre_row': ?loggedId(row),
    'centre_tab': ?_word(tab),
    'centre_item': ?item,
    'centre_file': ?loggedFileKind(file),
  };
}

/// Writes [action] into the journal, for an action that is not one press on
/// one button: a key, a drag let go, a choice of a list.
void act(Act action) => actionLog.acted(action);

/// [press] that first writes [action] into the journal, for a button's
/// `onPressed`; null for a button that is dead, which so writes nothing.
/// [press] itself with no [action]: what it calls writes it down.
VoidCallback? acted(Act? action, VoidCallback? press) =>
    press == null || action == null
    ? press
    : () {
        actionLog.acted(action);
        press();
      };

/// [take] that first writes down what [action] makes of the value, for a
/// switch or a choice; null for a dead one, and [take] itself with no
/// [action].
ValueChanged<T>? actedOn<T>(
  Act Function(T value)? action,
  ValueChanged<T>? take,
) => take == null || action == null
    ? take
    : (value) {
        actionLog.acted(action(value));
        take(value);
      };

/// [id] as a line may carry it: a conversation's, a job's or a terminal's,
/// or the one the helper gives a row. Anything else, a name or a path among
/// it, is left out.
String? loggedId(String? id) =>
    id != null &&
        (_terminal.hasMatch(id) || _id.hasMatch(id) && _digit.hasMatch(id))
    ? id
    : null;

/// `process-claude-501-3744-1797175468642510`, `job-claude-501-bb0b8993`,
/// the UUID of a conversation, `bb0b8993` of a job, `tbb0b8993` of
/// a terminal (`isTerminalId`).
final _id = RegExp(
  r'^(?:(?:process|viewer|job|thread)-[a-z]{2,16}-\d+-)?'
  r'(?:[0-9A-Fa-f]{8}(?:-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}'
  r'|t?[0-9a-f]{8,64}|\d+-\d+)$',
);
final _digit = RegExp('[0-9]');

/// A terminal's id as the window makes it (`ShellTerminal.newId`), which may
/// have no digit at all: `tdeadbeef`.
final _terminal = RegExp(r'^t[0-9a-f]{8}$');

/// The kind of the file at [path]: its extension when it is one of
/// [loggedFileKinds], `other` when it is not, for a word after the last dot
/// may be a part of the name, and `none` with no extension.
String? loggedFileKind(String? path) {
  if (path == null) return null;
  final name = path.substring(path.lastIndexOf('/') + 1).toLowerCase();
  final dot = name.lastIndexOf('.');
  if (dot <= 0) return 'none';
  final kind = name.substring(dot + 1);
  return loggedFileKinds.contains(kind) ? kind : 'other';
}

/// The extensions the journal says: usual ones, which tell the kind of a
/// file and nothing of its name.
const loggedFileKinds = {
  'arb', 'bash', 'bmp', 'c', 'cc', 'cfg', 'conf', 'cpp', 'cs', 'css', 'csv', //
  'dart', 'diff', 'doc', 'docx', 'env', 'fish', 'gif', 'go', 'gradle', 'h', //
  'heic', 'hpp', 'htm', 'html', 'ini', 'ipynb', 'java', 'jpeg', 'jpg', 'js', //
  'json', 'jsonl', 'jsx', 'kt', 'kts', 'less', 'lock', 'log', 'lua', 'm', //
  'markdown', 'md', 'mdx', 'mm', 'mov', 'mp3', 'mp4', 'patch', 'pdf', 'php', //
  'pl', 'plist', 'png', 'proto', 'ps1', 'py', 'rb', 'rs', 'sass', 'scala', //
  'scss', 'sh', 'sql', 'sqlite', 'svg', 'swift', 'tex', 'tla', 'toml', 'ts', //
  'tsv', 'tsx', 'txt', 'vue', 'webp', 'xcconfig', 'xhtml', 'xls', 'xlsx', //
  'xml', 'yaml', 'yml', 'zip', 'zsh',
};

/// The keys of a line that may leave the Mac with «Help → Save Log…», and
/// what each may hold: everything [Act] and [ActScene] write, and what
/// `suggestion_pressed` says of itself but the owner's words, `text` and
/// `session_name`.
final Map<String, bool Function(Object? value)> sentActionFields = {
  'timestamp': (value) => value is String && DateTime.tryParse(value) != null,
  for (final word in const [
    'event', 'by', 'place', 'what', 'to', 'agent', 'how', 'offered_by', //
    'centre', 'centre_tab',
  ])
    word: (value) => value is String && _sentWord.hasMatch(value),
  for (final id in const ['session_id', 'row_id', 'centre_row'])
    id: (value) => value is String && loggedId(value) != null,
  for (final file in const ['file', 'centre_file'])
    file: (value) =>
        value == 'other' || value == 'none' || loggedFileKinds.contains(value),
  for (final number in const ['item', 'option', 'count', 'centre_item'])
    number: (value) => value is int,
  'on': (value) => value is bool,
};

/// A line of the journal as it goes into the file the user sends, with
/// `"source": "actions"`, or nothing for a line that is not an action: only
/// the [sentActionFields], each only when it holds what it may.
Map<String, Object?>? actionLine(String line) {
  final Object? decoded;
  try {
    decoded = jsonDecode(line);
  } on FormatException {
    return null;
  }
  if (decoded is! Map<String, Object?>) return null;
  // A type of task of a project's own is a word of its owner's, its file's
  // name: it leaves the Mac as `custom`, a standard one as it is (task
  // 424). The journal on the Mac keeps the key.
  final typed =
      _typedActs.contains(decoded['what']) &&
      TrackerTypeKey.fromWire(decoded['to']) != null &&
      !_standardTypes.contains(decoded['to']);
  final clean = <String, Object?>{
    'source': 'actions',
    for (final MapEntry(:key, :value) in decoded.entries)
      if (typed && key == 'to')
        key: sentCustomType
      else if (sentActionFields[key]?.call(value) ?? false)
        key: value,
  };
  return clean.containsKey('timestamp') && clean.containsKey('event')
      ? clean
      : null;
}

/// What a line for the file the user sends says of a type of task of a
/// project's own ([actionLine]).
const sentCustomType = 'custom';

/// The acts whose `to` is a type of task ([Act.toType]).
final _typedActs = {_word(ActOf.type), _word(ActOf.filterType)};

/// The keys of the standard types, which leave the Mac as they are.
final _standardTypes = {for (final type in TrackerTypeKey.standard) type.key};

/// A name of the app's own in snake case.
final _sentWord = RegExp(r'^[a-z][a-z0-9_]{0,63}$');

String? _word(Enum? value) => value == null ? null : _snake(value.name);

String _snake(String name) => name.replaceAllMapped(
  RegExp('[A-Z]'),
  (capital) => '_${capital[0]!.toLowerCase()}',
);
