import Foundation

enum HelperRouteKind: String, CaseIterable, Equatable, Sendable {
    /// The route of [type], by its name or one a build before gave it: a
    /// session's `saqlume-mcp` lives days and, started before an update,
    /// still asks by the old name (task 393).
    static func named(_ type: String) -> HelperRouteKind? {
        HelperRouteKind(rawValue: type) ?? formerNames[type]
    }

    /// The routes' names before the routines were named so (task 393).
    static let formerNames: [String: HelperRouteKind] = [
        "run_periodic": .runRoutine, "periodic_run": .routineRun, "periodic_announced": .routineAnnounced,
        "periodic_pause_run": .routinePauseRun, "periodic_return_answer": .routineReturnAnswer,
    ]

    case hookEvent = "hook_event"
    case rateLimits = "rate_limits"
    case pollLimits = "poll_limits"
    case updateSettings = "update_settings"
    case queryHistory = "query_history"
    case queryHostSeries = "query_host_series"
    case queryIncidents = "query_incidents"
    case describeHooks = "describe_hooks"
    case installHook = "install_hook"
    case removeHook = "remove_hook"
    case settleHookFolder = "settle_hook_folder"
    case setTelegramToken = "set_telegram_token"
    case beginBinding = "begin_binding"
    case prepareStop = "prepare_stop"
    case confirmStop = "confirm_stop"
    case checkStop = "check_stop"
    case prepareForceStop = "prepare_force_stop"
    case previewDiagnostics = "preview_diagnostics"
    case exportDiagnostics = "export_diagnostics"
    case checkForUpdates = "check_for_updates"
    case describeRules = "describe_rules"
    case prepareUninstall = "prepare_uninstall"
    case removeIntegrations = "remove_integrations"
    case shutdownHelper = "shutdown"
    case acknowledgeSession = "acknowledge_session"
    case setSessionTracking = "set_session_tracking"
    case setSessionOwn = "set_session_own"
    case setProcessPin = "set_process_pin"
    case setSleepChoices = "set_sleep_choices"
    case setPanelFold = "set_panel_fold"
    case setDevicePin = "set_device_pin"
    case setFolderPin = "set_folder_pin"
    case setAgentSection = "set_agent_section"
    case setSessionSection = "set_session_section"
    case setSectionOrder = "set_section_order"
    case setSectionColour = "set_section_colour"
    case setProcessRows = "set_process_rows"
    case prepareProcessStop = "prepare_process_stop"
    case prepareProcessesStop = "prepare_processes_stop"
    case setOwnerTerminal = "set_owner_terminal"
    case describeAdb = "describe_adb"
    case describeIos = "describe_ios"
    case connectDeviceOverWifi = "connect_device_over_wifi"
    case connectDeviceAtAddress = "connect_device_at_address"
    case forgetAdbAddress = "forget_adb_address"
    case forgetIosDevice = "forget_ios_device"
    case prepareIosDevice = "prepare_ios_device"
    case pairIosDevice = "pair_ios_device"
    case disconnectDevice = "disconnect_device"
    case startAdbServer = "start_adb_server"
    case appCallDone = "app_call_done"
    case captureScreen = "capture_screen"
    case describeApp = "describe_app"
    case describeCaller = "describe_caller"
    case runInApp = "run_in_app"
    case describeRun = "describe_run"
    case stopRun = "stop_run"
    case takeDevice = "take_device"
    case dropDevice = "drop_device"
    case describeDevices = "describe_devices"
    case setDeviceLease = "set_device_lease"
    case dropDeviceLease = "drop_device_lease"
    case seizeDeviceLease = "seize_device_lease"
    case shutDownDevice = "shut_down_device"
    case handOverDeviceLease = "hand_over_device_lease"
    case takeLeaseNotice = "take_lease_notice"
    case grantNoticeTake = "grant_notice_take"
    case grantNoticeDone = "grant_notice_done"
    case grantNoticeReturn = "grant_notice_return"
    case leaveDeviceQueues = "leave_device_queues"
    case endSessionWait = "end_session_wait"
    case checkDeviceCommand = "check_device_command"
    case checkHeavyRun = "check_heavy_run"
    case checkTurnEnd = "check_turn_end"
    case checkNoTask = "check_no_task"
    case askPicker = "ask_picker"
    case answerPicker = "answer_picker"
    case declinePicker = "decline_picker"
    case askPermission = "ask_permission"
    case answerPermission = "answer_permission"
    case setSummary = "set_summary"
    case readyToEnd = "ready_to_end"
    case describeConversation = "describe_conversation"
    case trackerList = "tracker_list"
    case trackerTask = "tracker_task"
    case trackerChange = "tracker_change"
    case trackerArchive = "tracker_archive"
    case trackerDirectory = "tracker_directory"
    case trackerArchivedTask = "tracker_archived_task"
    case describeTaskChanges = "describe_task_changes"
    case taskChangesFiles = "task_changes_files"
    case keepChangeTexts = "keep_change_texts"
    case sessionComments = "session_comments"
    case sendSessionComments = "session_comments_send"
    case closeSessionComment = "session_comment_closed"
    case trackerArchivedRoutine = "tracker_archived_routine"
    case trackerAnalytics = "tracker_analytics"
    case trackerEventsSeen = "tracker_events_seen"
    case trackerEventsMissed = "tracker_events_missed"
    case trackerEventsWait = "tracker_events_wait"
    case trackerEndSession = "tracker_end_session"
    case keepSession = "keep_session"
    case routineRun = "routine_run"
    case routineAnnounced = "routine_announced"
    case limitCallsAnnounced = "limit_calls_announced"
    case settingsProblemsAnnounced = "settings_problems_announced"
    case answerUpdateChecks = "answer_update_checks"
    case dismissRelease = "dismiss_release"
    case reviewStop = "review_stop"
    case reviewAgain = "review_again"
    case trackerNotesTake = "tracker_notes_take"
    case trackerNotesDone = "tracker_notes_done"
    case trackerNotesReturn = "tracker_notes_return"
    case trackerWorkflow = "tracker_workflow"
    case describeTracker = "describe_tracker"
    case postTask = "post_task"
    case takeTask = "take_task"
    case setTask = "set_task"
    case setStage = "set_stage"
    case addTask = "add_task"
    case putFile = "put_file"
    case takeRelease = "take_release"
    case setRelease = "set_release"
    case addRelease = "add_release"
    case setType = "set_type"
    case addEpic = "add_epic"
    case moveTask = "move_task"
    case setRequest = "set_request"
    case setTitle = "set_title"
    case setFields = "set_fields"
    case offerTask = "offer_task"
    case askOwner = "ask_owner"
    case setQuestion = "set_question"
    case answerComments = "answer_comments"
    case setOffer = "set_offer"
    case proposeEdit = "propose_edit"
    case setEdit = "set_edit"
    case postReview = "post_review"
    case startReview = "start_review"
    /// The name `start_review` had before task 390, which a session
    /// started before asks by: read as it.
    case reviewBrief = "review_brief"
    case judgeBrief = "judge_brief"
    case takeLoadPlace = "take_load_place"
    case takeQueuePlace = "take_queue_place"
    case loadPlaceLocked = "load_place_locked"
    case loadPlaceMissed = "load_place_missed"
    case setLoadHold = "set_load_hold"
    case setLoadOrder = "set_load_order"
    case stopLoadRun = "stop_load_run"
    case stopRoutineRun = "stop_routine_run"
    case pauseLoadRun = "pause_load_run"
    case routinePauseRun = "routine_pause_run"
    case routineReturnAnswer = "routine_return_answer"
    case loadPlacePaused = "load_place_paused"
    case finishRun = "finish_run"
    case runRoutine = "run_routine"
    case describeLoad = "describe_load"
    case setQueue = "set_queue"
    case setLanding = "set_landing"
    case describeQueues = "describe_queues"
    case showQueue = "show_queue"
    case removeOutsideQueue = "remove_outside_queue"
    case removeQueue = "remove_queue"
    case answerQueueProposal = "answer_queue_proposal"
    case describeSettings = "describe_settings"
    case setSetting = "set_setting"
    case changeSetting = "change_setting"
    case settleWindowSettings = "settle_window_settings"
    case answerSettingAsk = "answer_setting_ask"
    case describeHelp = "describe_help"

    /// The route a request of this kind is read as: itself, or the route
    /// of a name kept from before.
    var readAs: HelperRouteKind { self == .reviewBrief ? .startReview : self }

    /// Whether the answer waits on a daemon that is not Saqlume's — the adb
    /// server or `usbmuxd` — and so is given outside the connection's line.
    ///
    /// The line is kept for everything else, because a change and the question
    /// after it have to be answered in the order they were asked. The
    /// tracker's routes keep it for that reason: the window adds a task and
    /// asks for the list, and a list answered first would not have the task.
    /// These do not:
    /// they read or act on a phone, nothing else on the socket depends on them,
    /// and `host:connect` alone can sit for twelve seconds. On 2026-09-24 one
    /// press held five of the panel's questions behind it for that long.
    /// Preparing an iPhone waits on Xcode, up to thirty seconds, and pairing
    /// one up to sixty.
    /// Forgetting a phone is not here, on either side: it touches the database
    /// only.
    ///
    /// An agent's routes are here too, for the same reason: each waits on the
    /// window, up to `AppCallBroker`'s five seconds and a capture the owner is
    /// asked about for two minutes, or reads the process table, and the
    /// panel's own questions on the same socket must not stand behind them.
    ///
    /// The lease routes are here because each reads the process table to find
    /// its caller, or the phones the helper knows, and the hook bridge's
    /// question about a command stands in front of a command the agent is
    /// waiting to run: a panel question queued ahead of it would be a pause in
    /// every `adb` the agent types.
    var leavesTheLine: Bool {
        switch self {
        case .describeAdb, .describeIos, .connectDeviceOverWifi,
             .connectDeviceAtAddress, .disconnectDevice, .startAdbServer,
             .prepareIosDevice, .pairIosDevice,
             .captureScreen, .describeApp, .describeCaller, .runInApp, .describeRun, .stopRun,
             .takeDevice, .dropDevice, .describeDevices, .setDeviceLease, .dropDeviceLease,
             .seizeDeviceLease, .shutDownDevice, .handOverDeviceLease, .takeLeaseNotice, .checkDeviceCommand, .checkHeavyRun,
             .checkTurnEnd, .checkNoTask,
             .grantNoticeTake, .grantNoticeDone, .grantNoticeReturn, .leaveDeviceQueues, .endSessionWait,
             // Waits for a program's answer, up to `LimitsProbe.patience`.
             .pollLimits,
             // Waits for GitHub's, up to its session's twenty seconds.
             .checkForUpdates,
             // The picker guard's question waits for the owner, for hours
             // if he is away (`PickerDesk`).
             .askPicker,
             // So does the question of permission's (`PermissionDesk`).
             .askPermission,
             // Reads the process table to find its caller, as the lease does.
             .setSummary, .readyToEnd,
             // Reads the process table to find its caller, and files.
             .describeTracker,
             // Reads every task's feed and, the first time, an archived
             // task's from the history; nothing on the socket waits on its
             // answer (codex review of task 102, finding 5).
             .trackerAnalytics,
             // Git takes the copy as it is and compares it (task 452).
             .describeTaskChanges, .taskChangesFiles, .keepChangeTexts,
             .sessionComments, .sendSessionComments, .closeSessionComment,
             // A session's writes: each finds its caller in the process
             // table, and a file put may copy twenty megabytes.
             .postTask, .takeTask, .setTask, .setStage, .addTask, .putFile,
             .takeRelease, .setRelease, .addRelease, .setType, .addEpic, .moveTask, .setRequest, .setTitle, .setFields,
             .offerTask,
             .askOwner, .setQuestion, .answerComments, .setOffer, .postReview, .startReview, .reviewBrief, .judgeBrief, .finishRun,
             .runRoutine,
             .proposeEdit, .setEdit,
             // The owner's stop reads the process table for the run's tree
             // and waits for the wrapper's line to be written before the
             // signals (`LiveHelperDaemon+LoadDesk.swift`).
             .stopLoadRun, .stopRoutineRun,
             // So does his pause, which answers once the tree stands.
             .pauseLoadRun, .routinePauseRun, .routineReturnAnswer,
             // An agent's read of the queue: it finds its caller in the
             // process table, as the lease does (task 149).
             .describeLoad,
             // And of its project's queues; a change locks their files too.
             .setQueue, .setLanding, .describeQueues, .removeQueue, .answerQueueProposal,
             .showQueue, .removeOutsideQueue,
             // And of the settings, whose file it writes.
             .describeSettings, .setSetting,
             // Finds its caller too, and reads the help's files.
             .describeHelp:
            true
        // The wrapper's own connection carries nothing but its request, its
        // word about the lock and its events, in that order: they keep the
        // line, as `subscribe_snapshots` does. The owner's hold is a flag.
        default:
            false
        }
    }
}

/// A request for host history thinned to a density the caller can draw.
///
/// The caller names how many buckets it wants rather than how wide they are: it
/// knows the width of its chart, not the shape of the helper's window.
struct HostSeriesQuery: Equatable, Sendable {
    let from: Date
    let to: Date
    let buckets: Int

    init(from: Date, to: Date, buckets: Int) {
        self.from = from
        self.to = to
        self.buckets = buckets
    }
}

/// A window of incidents, newest first.
struct IncidentQuery: Equatable, Sendable {
    let from: Date
    let to: Date
    let limit: Int

    init(from: Date, to: Date, limit: Int) {
        self.from = from
        self.to = to
        self.limit = limit
    }
}

/// What an agent asks a picture of: the main display, or the topmost window
/// of an app on the screen. See
/// `docs/records/2026-10-20-screen-capture-design.md`.
enum CaptureTarget: Equatable, Sendable {
    /// The display with the menu bar: the owner's word was one monitor.
    case screen
    /// [app] is the app's name as its menu shows it, or its bundle id, case
    /// aside; [title] a part of the window's title, case aside, when given.
    case window(app: String, title: String?)
}

/// A command an agent asks the window to start for it, as the owner's
/// application rather than as the agent: the window has the macOS permissions
/// the agent's terminal was never given.
///
/// Only what the agent sent. Which session asked is not here, because the
/// payload cannot be trusted to say: the helper finds it from the caller's
/// process and adds it to the call it makes to the window.
struct AgentRunRequest: Equatable, Sendable {
    /// The program and its arguments, as `exec` takes them — no shell between.
    let argv: [String]
    /// Where it runs. Whole, because the window is not the agent and has no
    /// folder of its own for a relative one to mean anything in.
    let cwd: String
    /// The agent's word to the owner about why, shown on the plaque that asks
    /// him.
    let reason: String
}

/// What `saqlume-run` sends for a place at the load desk (task 148), as the
/// route read it: the label, the command cut short and the folder are for
/// the snapshot and the waiting lines; the rest says where the run stands.
struct LoadPlaceRequest: Equatable, Sendable {
    /// The most words of a command kept, and the most characters of each.
    static let commandWords = 20
    static let wordCharacters = 200

    let label: String
    let command: [String]
    let cwd: String
    /// When the request first stood in a queue: a wrapper that reconnects
    /// keeps it, and is not asked for its session again.
    var since: Date?
    /// The run holds the lock of this place and its command runs.
    var holding: LoadTake.Holding?
    /// The run stands without a place (task 152).
    var parked: LoadTake.Parked?
    /// The wrapper lets its lock go on `pause`.
    var pauses = false
    /// The token of the place the caller says it runs inside.
    var inside: String?
    var loadClass: LoadClass = .default
    /// The holder's `--owner`: the script whose run this is. Taken only if
    /// it is the caller's parent.
    var owner: Int32?
    /// The tokens of the places in projects' queues the caller says it
    /// stands inside (task 543).
    var within: [String] = []
}

/// What `saqlume-run --queue` sends for a place in a project's queue (task
/// 543). The answers, the events and what follows them are the load desk's.
struct QueuePlaceRequest: Equatable, Sendable {
    /// The most places one says it stands inside.
    static let mostWithin = QueueInside.most + 1

    /// `QueueProject.root(of:)` of the folder the wrapper was started in.
    let project: String
    let queue: String
    let label: String
    let command: [String]
    let cwd: String
    var since: Date?
    var holding: LoadTake.Holding?
    /// The token of a place of this queue the wrapper may be inside: it
    /// could not read the processes above it, and the helper is to.
    var inside: String?
    /// The tokens of the places it says it stands inside.
    var within: [String] = []
    /// The queue its command stands in next (`LoadAsk.onward`).
    var onward: String?
    /// `LoadAsk.waitsOwner`.
    var waitsOwner = false
}

/// What an agent sends to take a phone, as it sent it. The durations stay
/// words here — `90m`, `2h` — because whether a word is a duration the lease
/// allows is the route's answer to give, under its own code (`bad_duration`),
/// and not a payload that failed to parse.
struct DeviceTakeRequest: Equatable, Sendable {
    /// Any name adb or Xcode gives the phone; none for the one connected.
    let device: String?
    /// The devices any one of which will do, in place of `device` (task 549).
    var devices: [String]? = nil
    /// How long, under the key `for`.
    let term: String?
    /// The application ids the holder works with. Absent keeps those of a
    /// lease being extended; empty declares none.
    let apps: [String]?
    /// How long to stand in the queue when someone else holds the phone.
    let wait: String?
}

/// One thing a command would do to a phone, as the hook bridge parsed it.
///
/// Only the outcome of the parse travels: what the command does, in a word
/// or two for the reason the agent reads, which phone it names, and whether
/// it only installs or removes an application — never the command line, its
/// paths or its arguments.
struct DeviceCommandTouch: Equatable, Sendable {
    /// `adb shell`, `flutter run`: what the reason quotes back.
    let what: String
    /// The phone the command names, in whichever spelling it used.
    let device: String?
    /// Installs or uninstalls and does nothing else to the phone, so it may
    /// go beside a holder working with another application.
    let packageOnly: Bool
    /// The application such a command installs or removes, when the bridge
    /// could read it.
    let app: String?
}

/// The hook bridge asks whether a command may go, for the session the hook
/// was fired in. The session is the hook's word, not the caller's process:
/// the bridge runs outside the session's tree as often as inside it.
struct DeviceCommandCheck: Equatable, Sendable {
    /// The most touches one check carries. The bridge sends no more: a line
    /// with more distinct touches sends the first `maxTouches - 1` and one
    /// that no lease covers (`DeviceCommandParser.overflowPhrase`).
    static let maxTouches = 64

    let vendor: AgentVendor
    let sessionID: String
    /// The root of the calling session's process, as its bridge found it
    /// above itself; nil when it found none (task 179).
    var process: ProcessIdentity? = nil
    let touches: [DeviceCommandTouch]

    init(vendor: AgentVendor, sessionID: String, process: ProcessIdentity? = nil, touches: [DeviceCommandTouch]) {
        self.vendor = vendor
        self.sessionID = sessionID
        self.process = process
        self.touches = touches
    }
}

/// The hook bridge's question before a heavy run of a session goes past the
/// queue (task 463): whose it is, and nothing of the command.
struct HeavyRunCheck: Equatable, Sendable {
    let vendor: AgentVendor
    let sessionID: String
    /// As `DeviceCommandCheck.process`.
    var process: ProcessIdentity? = nil
}

/// The guard before the owner's message asks what a session without a task is
/// told (`NoTaskGuard`, task 612).
struct NoTaskCheck: Equatable, Sendable {
    let vendor: AgentVendor
    let sessionID: String
    /// The folder the message came in, as its hook says.
    let cwd: String
    /// As `DeviceCommandCheck.process`.
    var process: ProcessIdentity? = nil
    /// The message as the words of a timer are kept
    /// (`SessionSummary.armedText`), to tell a turn the timer began.
    var armed: String? = nil
}

/// The stop guard asks whether a turn that ends owes a word of what its
/// session waits for (`SummaryStopGuard`, task 529): the `Stop` as the
/// bridge reads it, which the helper may have heard already or not yet.
struct TurnEndCheck: Equatable, Sendable {
    let vendor: AgentVendor
    let sessionID: String
    /// The moment of the `Stop`, as its event carries it.
    let at: Date
    /// How many background tasks and timers it named as still out.
    var tasks = 0
    var timers = 0
    /// The turn told the owner nothing.
    var silent = false
}

/// The picker guard asks the owner a session's picker (`PickerGuard`):
/// the session is the hook's word, [pid] the bridge's own process, watched
/// so that the picker is let go when Claude Code takes the hook away.
struct PickerAsk: Equatable, Sendable {
    let vendor: AgentVendor
    let sessionID: String
    let pid: Int32
    let questions: [PickerQuestion]

    /// When the guard first asked, asking again over a helper's restart.
    var since: Date?
}

/// The window answers the picker [id] a session waits on: one answer each
/// question, in their order, `nil` for a question left unanswered.
struct PickerAnswer: Equatable, Sendable {
    let vendor: AgentVendor
    let sessionID: String
    let id: String
    let answers: [String?]
}

/// The window takes back the picker [id] a session waits on: the owner's Esc
/// on its card, which the guard hands to Claude Code as Esc in the terminal.
struct PickerDecline: Equatable, Sendable {
    let vendor: AgentVendor
    let sessionID: String
    let id: String
}

/// The permission guard asks the owner a session's question of permission
/// (`PermissionGuard`): the session is the hook's word, [pid] the bridge's
/// own process, watched so that the question is let go when Claude Code
/// takes the hook away; the tool, what it does shown whole, and the answers
/// the window may give.
struct PermissionQuestionAsk: Equatable, Sendable {
    let vendor: AgentVendor
    let sessionID: String
    let pid: Int32
    let tool: String
    let what: String?
    let options: [PermissionOption]

    /// When the guard first asked, asking again over a helper's restart.
    var since: Date?
}

/// The window answers the question of permission [id] a session waits on
/// with the answer at [option] among its options.
struct PermissionAnswer: Equatable, Sendable {
    let vendor: AgentVendor
    let sessionID: String
    let id: String
    let option: Int
}

/// A process as the window names it: the pid and the moment it started,
/// which together say which process it means after the pid is reused.
struct NamedProcess: Equatable, Hashable, Sendable {
    let pid: Int32
    let startedAt: Date
}

struct HistoryQuery: Equatable, Sendable {
    let from: Date
    let to: Date
    let limit: Int

    init(from: Date, to: Date, limit: Int) {
        self.from = from
        self.to = to
        self.limit = limit
    }
}

enum HelperRouteRequest: Equatable, Sendable {
    case hookEvent(HookEvent)
    /// The hook bridge, running as a session's status line, reports the limits
    /// of its subscription.
    case rateLimits(RateLimitReport)
    /// The window asks for a login's limits to be asked of its program now
    /// (task 385). Refused to any other caller.
    case pollLimits(LimitsTarget)
    case updateSettings(Settings)
    case queryHistory(HistoryQuery)
    case queryHostSeries(HostSeriesQuery)
    case queryIncidents(IncidentQuery)
    /// What stands in each vendor's hook configuration, and what is wrong with
    /// it. Asked when the settings page opens and after every install or
    /// removal, never in the snapshot: it reads files and hashes the bridge.
    case describeHooks
    /// With `folder`, a folder of settings of its own the helper has named
    /// itself (`AgentFolderBook`, task 590), and no other.
    case installHook(AgentVendor, folder: String? = nil)
    case removeHook(AgentVendor, folder: String? = nil)
    /// The banner about such a folder was shown, or the owner wants no hooks
    /// there.
    case settleHookFolder(AgentVendor, folder: String, HookFolderWord)
    case setTelegramToken(String)
    case beginBinding
    case prepareStop(String)
    case confirmStop(String)
    /// Which processes of a question the owner is still reading run: the
    /// question names them, the helper looks at each.
    case checkStop(String)
    case prepareForceStop(String)
    case previewDiagnostics
    case exportDiagnostics(manifestHash: String, destination: URL)
    case checkForUpdates
    case describeRules
    /// The window reads a session's own conversation by the key its row
    /// carries (`AgentSession.conversation`): from the entry `since` on when
    /// it is still the `run` the window read before, else the whole of it.
    case describeConversation(key: String, since: Int? = nil, run: String? = nil)
    case prepareUninstall
    case removeIntegrations
    case shutdownHelper
    /// The owner has seen that this session waits for him.
    case acknowledgeSession(String, since: Date? = nil)
    /// The owner stops watching this session, or watches it again.
    case setSessionTracking(sessionID: String, muted: Bool)
    /// The owner makes a session Saqlume's, or foreign again; the window marks
    /// a job it launched. Refused to any caller inside a session.
    case setSessionOwn(OwnSessionKey, own: Bool)
    /// The owner pins this program to the top of the list of processes, or lets
    /// it go back to competing for a place there on load.
    case setProcessPin(programName: String, pinned: Bool)
    /// The owner switches the sleep mode, the closed-lid hold, or both, from the
    /// compact panel. Each is absent when he did not touch it: a route that
    /// wrote both every time would be the whole settings object again in
    /// miniature, racing the window that owns it.
    case setSleepChoices(mode: SleepMode?, lidHoldEnabled: Bool?)
    /// The owner folds a run of panel rows away, or opens it again, by the name
    /// the panel calls that part. What the name means is the panel's business:
    /// the helper stores the fold and never draws anything.
    case setPanelFold(name: String, folded: Bool)
    /// The owner pins an emulator, by its AVD's name, to the Devices block of
    /// the panel, so that its row stays there once it is closed; or lets it go.
    /// The helper stores the pin and never draws anything, like a fold.
    case setDevicePin(device: String, pinned: Bool)
    /// The owner pins a folder of his sessions as a section of the agents
    /// block, so that its heading stays with one session in it or none; or
    /// lets it go. The helper stores the pin and never draws anything.
    case setFolderPin(folder: String, pinned: Bool)
    /// The owner makes a section of his own inside a folder of his sessions,
    /// or renames one. The folder is the one the section was made in for as
    /// long as it lives: a section is never carried to another folder.
    case setAgentSection(AgentSectionChoice)
    /// The same route with no name: the section goes, and its sessions stand
    /// in their folder again.
    case deleteAgentSection(id: String)
    /// The owner puts a session into one of the sections of its folder, or
    /// takes it out of the one it is in.
    case setSessionSection(sessionID: String, sectionID: String?)
    /// The owner reorders a run of neighbouring sections. The names are the
    /// panel's names for its sections, the ones a fold is stored by; the
    /// helper keeps their order and never draws anything.
    case setSectionOrder(names: [String])
    /// The owner gives a section a colour of the panel's set; `nil` takes
    /// his pick away. The helper never draws anything.
    case setSectionColour(name: String, colour: String?, path: String? = nil)
    /// How many programs the owner wants the panel's list of processes to
    /// show. Which numbers he is offered is the panel's business; the helper
    /// only stores the one he chose and bounds it against the machine.
    case setProcessRows(rows: Int)
    /// The owner asks to stop one process of his own — the pair names it, and
    /// the helper decides whether that pair is still a process it may signal.
    case prepareProcessStop(pid: Int32, startedAt: Date)
    /// The owner asks to stop every process of a gathered row — `node ×3`,
    /// one program of one session — each named by its pair, in one stop: one
    /// interrupt to all, one wait, one report.
    case prepareProcessesStop([NamedProcess])
    /// The terminal the owner is looking at, by the name the kernel gives it —
    /// or none: a terminal that is not in front, or not a terminal at all. A
    /// waiting session shown there has been seen, and one that stops there is
    /// born seen. The helper learns nothing about which program shows it.
    case setOwnerTerminal(String?)
    /// What the adb server sees, asked while the devices block is on screen and
    /// never on a sampling tick: adb is not a measurement of the machine, and a
    /// shut panel has no business touching a foreign daemon. No server running
    /// is an answer, not a failure — it happened three times in the afternoon
    /// this was measured.
    case describeAdb
    /// What is plugged into this Mac on the iOS side, asked beside `describeAdb`
    /// and on the same terms. A question only: `usbmuxd` belongs to macOS and is
    /// always running, and iOS has no counterpart to `adb tcpip` for a button to
    /// press.
    case describeIos
    /// Cable to Wi-Fi. The phone has to be on USB, because `tcpip` travels down
    /// a transport, and the address is read off the phone rather than guessed:
    /// DHCP moves it.
    case connectDeviceOverWifi(serial: String, port: UInt16)
    /// The address that already worked once, so a vanished server does not cost
    /// a cable. One service and no phone conversation at all.
    case connectDeviceAtAddress(address: String)
    /// The one way a phone leaves the block for good. Nothing else prunes the
    /// addresses, because an address is worth having exactly when nothing else
    /// knows it — so a phone he has finished with needs a press of its own.
    case forgetAdbAddress(address: String)
    /// The same for an iPhone: what the helper keeps of one is what it said on
    /// the cable, and a phone that is not attached stands in the block by that
    /// alone — so one he has finished with needs a press of its own too.
    case forgetIosDevice(udid: String)
    /// What Xcode does to a phone before a build, done on the owner's press
    /// when Flutter would refuse the phone over Developer Mode. One of the two
    /// routes that reach an iPhone itself.
    case prepareIosDevice(udid: String)
    /// Pairs a phone with Xcode on the owner's press, when Flutter would
    /// refuse it for being unpaired — by his word of 2026-10-05. The other
    /// route that reaches an iPhone, and the one that can make the phone ask
    /// whether to trust this Mac.
    case pairIosDevice(udid: String)
    /// Used for a dead `offline` transport, or when the owner goes back to the
    /// cable.
    case disconnectDevice(address: String)
    /// Only ever from a press of the owner's: a server raised by itself takes
    /// port 5037, and one raised where macOS keeps it off the local network
    /// holds that port while being unable to reach the phone.
    case startAdbServer
    /// The window's answer to a call the helper made to it — what it found, or
    /// the word for why it could not. Exactly one of the two. Answered in the
    /// connection's line like any write: it only hands the answer to the call
    /// waiting for it, which is a moment's work.
    case appCallDone(callID: String, result: [String: JSONValue]?, error: String?)
    /// An agent asks for a picture of the screen or of an app's window, at one
    /// or two pixels a point. The defaults stand in the case already: the
    /// screen, once. Only an own session may ask; the owner's
    /// `agent_capture_policy` says whether he is asked first.
    case captureScreen(CaptureTarget, scale: Int)
    /// An agent asks which build of the window is running and since when — the
    /// question behind «is the change I made on the screen yet».
    case describeApp
    /// An agent asks whether Saqlume lends it anything, and as which session:
    /// its own, a foreign one, or none.
    case describeCaller
    /// An agent in one of the owner's sessions asks the window to run a command.
    case runInApp(AgentRunRequest)
    /// What became of a run an agent asked for.
    case describeRun(runID: String)
    /// An agent stops a run it asked for.
    case stopRun(runID: String)
    /// An agent takes a test phone, extends its lease, or queues for it. See
    /// `docs/records/2026-11-04-device-lease-design.md`.
    case takeDevice(DeviceTakeRequest)
    /// An agent gives back a phone it holds; none named is its only one.
    /// `devices` are several to give back or stop waiting for at once.
    case dropDevice(device: String?, devices: [String]? = nil)
    /// An agent asks which phones there are and who holds them.
    case describeDevices
    /// The owner takes a phone from the panel.
    case setDeviceLease(device: String)
    /// The owner frees a phone from the panel, whoever holds it.
    case dropDeviceLease(device: String)
    /// The owner takes a phone a session holds, now and past the queue. See
    /// `docs/records/2026-11-06-lease-handover-design.md`.
    case seizeDeviceLease(device: String)
    /// The owner turns off a simulator or an emulator from the load block
    /// (task 606). [lease] is when the lease their question named was taken,
    /// nil for a device nobody held: another lease by now refuses the press.
    case shutDownDevice(device: String, lease: Date?)
    /// The owner asks the session holding a phone to finish, after which the
    /// phone goes to him or to the next in line.
    case handOverDeviceLease(device: String, to: HandoverTarget)
    /// The window types into a session's console a note about a phone that
    /// the helper left in the session's box — the owner took it or wants it
    /// back — and takes the same note out of the
    /// box so that it does not come twice; `back` puts that note back, for
    /// words the console did not take after all. Tasks 45 and 48 of the
    /// tracker.
    case takeLeaseNotice(device: String, holder: LeaseHolder, process: ProcessIdentity? = nil, back: String?)
    /// The window borrows the note that a phone waited for is the session's,
    /// to type it into its console: by an id of the helper's, set aside where
    /// the hook bridge does not see it, until `grantNoticeDone` or
    /// `grantNoticeReturn` names it, or two minutes pass and it goes back by
    /// itself (task 468). With `again`, the session was unloaded since it had
    /// the note: while the phone is still its to take, one gone from the box
    /// is written anew (task 480). Refused to any caller but the window.
    case grantNoticeTake(
        device: String, holder: LeaseHolder, process: ProcessIdentity? = nil, again: Bool = false)
    /// The window typed the note [id]: it goes for good. Refused to any
    /// caller but the window.
    case grantNoticeDone(id: String)
    /// The window could not type the note [id]: it goes back as it was.
    /// Refused to any caller but the window.
    case grantNoticeReturn(id: String)
    /// The window ended a session of Saqlume's for good: it waits for no
    /// phone any more (task 480). Refused to any caller but the window.
    case leaveDeviceQueues(holder: LeaseHolder, process: ProcessIdentity? = nil)
    /// The owner stopped, unloaded or closed a session in the window: one
    /// that waited to go on by itself after an error waits no more (task
    /// 642). Refused to any caller but the window.
    case endSessionWait(vendor: AgentVendor, sessionID: String)
    /// The hook bridge asks whether a command that touches phones may go.
    case checkDeviceCommand(DeviceCommandCheck)
    /// The hook bridge asks whether a heavy run of a session is to go by the
    /// queue.
    case checkHeavyRun(HeavyRunCheck)
    /// The stop guard's question at the end of a turn. See `TurnEndCheck`.
    case checkTurnEnd(TurnEndCheck)
    /// The question of the guard before the owner's message. See
    /// `NoTaskCheck`.
    case checkNoTask(NoTaskCheck)
    /// A session says what it works on, what it does now and what the owner
    /// might say to it next, for the field under its console. See
    /// `SessionSummary`. [recommended] and [drafts] mark some of
    /// [suggestions]; [folder] is the project's copy its work is in, when it
    /// stands elsewhere (task 453); [waiting] is what it waits for, and
    /// [knowsWaiting] says its server of MCP shows it the field (task 529),
    /// and [knowsLimitWait] that the field takes `limit` (task 666).
    case setSummary(
        overall: String?, now: String?, suggestions: [String]?, recommended: [String]? = nil,
        drafts: [String]? = nil, folder: String? = nil, waiting: SessionWaitWord? = nil, knowsWaiting: Bool = false,
        knowsLimitWait: Bool = false
    )
    /// A session says it has wrapped up and may be ended. See
    /// `SessionSummary.readyToEndAt`.
    case readyToEnd
    /// The picker guard waits for the owner's answer to a session's picker.
    case askPicker(PickerAsk)
    /// The window answers a session's picker. Refused to any caller inside
    /// a session.
    case answerPicker(PickerAnswer)
    /// The window takes back a session's picker, the owner's Esc on its
    /// card. Refused to any caller inside a session.
    case declinePicker(PickerDecline)
    /// The permission guard waits for the owner's answer to a session's
    /// question of permission.
    case askPermission(PermissionQuestionAsk)
    /// The window answers a session's question of permission. Refused to any
    /// caller inside a session.
    case answerPermission(PermissionAnswer)
    /// The window reads a project's tracker. The first question about a
    /// project starts the helper watching its `.saqlume/tracker/` folder. `project` is
    /// a whole path inside the project, a worktree's too: the route reads the
    /// main checkout from it (`GitProject.of`).
    case trackerList(project: String)
    /// One task or epic whole: its request, its feed and the files beside it.
    case trackerTask(project: String, number: Int)
    /// One live routine whole (task 426): `tracker_task` with `routine`.
    case trackerRoutine(project: String, key: RoutineKey)
    /// The owner changes a project's tracker from the window. Refused to any
    /// other caller. `delivered` is whether the window already typed the
    /// owner's words into the console of the session they are for: false
    /// leaves that session a note to take at its next command. An old window
    /// sends none, which reads as delivered. `typing` is the session whose
    /// console the window is to type them into once the helper answers:
    /// live, as the window has its console. When the helper knows another
    /// session to hear them, the holder the window saw no row of, it leaves
    /// that one the note and names it in the answer (`recipient`), and the
    /// window types nothing. `typingProcess` is the process of that
    /// console, when the window knows it: under the same id another process
    /// may hold the item, a conversation `/resume`d there (task 179).
    case trackerChange(
        project: String, change: TrackerChange, delivered: Bool = true, typing: LeaseHolder? = nil,
        typingProcess: ProcessIdentity? = nil)
    /// A page of the archive index: rows in `search` order from `cursor`,
    /// a position in it; `query` narrows them, and `number` asks for one row
    /// alone. A `version` the index no longer has is answered stale.
    case trackerArchive(project: String, page: TrackerArchivePage)
    /// The projects with a tracker, as words name their tasks (task 527).
    case trackerDirectory
    /// An archived task or epic, read from its snapshot unpacked into the
    /// cache.
    case trackerArchivedTask(project: String, number: Int)
    /// The stretches of a task's work, each with how much it changed (task
    /// 452); with `renames`, the files that changed their names (task 382).
    /// Or those of a session's (task 453), as the two below.
    case describeTaskChanges(ChangeSubject, renames: Bool = false, kept: Bool = false)
    /// Keeps the texts, by their blobs, the owner's comments stand on.
    case keepChangeTexts(ChangeSubject, blobs: [String])
    /// The owner's comments on the changes `record` of a session (task 453).
    case sessionComments(String, record: String)
    /// A packet of them for the session's `process`, which the window types
    /// into its console or, not `isTyped`, has nowhere to.
    case sendSessionComments(
        String, record: String, packet: TrackerLinePacket, process: ProcessIdentity?, isTyped: Bool)
    case closeSessionComment(String, record: String, comment: Int, closed: Bool)
    /// The files of one stretch, or what is not committed, from place
    /// `offset` on.
    case taskChangesFiles(ChangeSubject, range: ChangeRange, offset: Int)
    /// A closed routine, read from its snapshot (task 426).
    case trackerArchivedRoutine(project: String, key: RoutineKey)
    /// The analytics of the project's tracker over a period (task 269):
    /// the last `days` (all time when nil), or `since` a change; with
    /// `type`, of the tasks of that type alone, by its cycle (task 424).
    case trackerAnalytics(project: String, asked: TrackerAnalyticsAsked, type: TrackerTypeKey? = nil)
    /// The window printed the events `ids` of a project's tracker into
    /// their holders' consoles, as a change's answer gave them: the helper
    /// does not tell them itself. Refused to any caller but the window.
    case trackerEventsSeen(project: String, ids: [String])
    /// The window did not get the events or words `ids` of a project's
    /// tracker to their holders: the console would not take the text,
    /// dropped it, or it never went with Enter. The helper tells them at
    /// once, not at the end of its patience (tasks 178 and 180). Refused to
    /// any caller but the window.
    case trackerEventsMissed(project: String, ids: [String])
    /// The window keeps the events or words `ids` of a project's tracker
    /// waiting for their holder's console, which asks the owner something
    /// where its prompt was (task 411): each the helper holds waits a whole
    /// patience more from now. Refused to any caller but the window.
    case trackerEventsWait(project: String, ids: [String])
    /// The end of a session for item `number` (task 530), from the window
    /// alone: the owner's ⋯ «End the session» of an epic asks its lead to
    /// wrap up.
    case trackerEndSession(project: String, number: Int, action: TrackerEndAction)
    /// The owner keeps a session that is ending (task 583): they answered so
    /// in its Conversation, or wrote to it. Refused to any caller but the
    /// window.
    case keepSession(vendor: AgentVendor, sessionID: String)
    /// The owner's Run now of routine `routine` (task 84, 426): a run
    /// begins at once, the task's state as it was. Refused while one goes on
    /// (`tracker_routine_running`) or the task is closed. From a caller
    /// other than the window — `saqlume-run-routine` — a trigger, refused
    /// unless the task is open (`tracker_routine_not_open`).
    case routineRun(project: String, routine: RoutineKey)
    /// The owner's "Stop" on the review the app runs for task `number`
    /// (task 390): its program goes and the review stands stopped.
    case reviewStop(project: String, number: Int)
    /// The owner's "Again" on a review that waits or was stopped: its step
    /// begins anew with the first agent free.
    case reviewAgain(project: String, number: Int)
    /// The window showed the banners of the calls `ids` about limits
    /// (task 446). Refused to any caller but the window.
    case limitCallsAnnounced([String])
    /// The same of the banner about the settings file (task 558).
    case settingsProblemsAnnounced(String)
    /// The person's answer to whether updates are to be looked for (task 520).
    case answerUpdateChecks(on: Bool)
    /// The line about this version put away.
    case dismissRelease(version: String)
    /// The window announced the ends `ids` of routine `routine`
    /// (task 84): their lines say so, and the summary no longer brings them.
    /// Refused to any caller but the window.
    case routineAnnounced(project: String, routine: RoutineKey, ids: [String], through: String? = nil)
    /// The window borrows every note waiting in the tracker's box of
    /// [holder], a session asleep it woke, to type them into its console:
    /// each by an id of the helper's, set aside where the hook bridge does
    /// not see it, until `trackerNotesDone` or `trackerNotesReturn` names
    /// it, or two minutes pass and it goes back by itself. Until the session
    /// reads an item it was woken about, it is not owed again (task 277).
    /// Refused to any caller but the window.
    case trackerNotesTake(holder: LeaseHolder)
    /// The window typed the notes [ids] it borrowed for [holder]: they go
    /// for good (task 277). Refused to any caller but the window.
    case trackerNotesDone(holder: LeaseHolder, ids: [String])
    /// The window could not type the notes [ids] it borrowed for [holder]:
    /// they go back into its box as they were, waking it as before, and the
    /// waking that borrowing counted did not happen (task 277). Refused to
    /// any caller but the window.
    case trackerNotesReturn(holder: LeaseHolder, ids: [String])
    /// The owner's window looks at the workflow files or changes one: the
    /// owner's own (`workflow.md` in the helper's folder) or `project`'s
    /// `.saqlume/tracker/workflow.md`, which is changed by a commit of its tracker.
    /// `project` is the main checkout the window names: what is written
    /// where the action is about the project's file, and otherwise only
    /// whose files the answer describes. Refused to any caller but the
    /// window.
    case trackerWorkflow(project: String?, action: TrackerWorkflowAction)
    /// An agent reads the tracker of the project its session stands in: the
    /// open list, one epic, one task or one release, live or archived, or
    /// the rows of the archive that `archive` finds, or of the deferred tasks
    /// that `deferred` finds; at most one of the five.
    /// `feed` asks a periodic task's whole feed; without it, its last
    /// entries (task 84).
    /// `routine` reads a routine, live or closed, and `routineArchive` finds
    /// rows of the routines' archive (task 426).
    /// `words`, with an epic, a task or a release, asks the owner's words to
    /// the session as well, which the feed does not show (task 447).
    case describeTracker(
        epic: Int?, task: Int?, archive: String?, release: Int? = nil, deferred: String? = nil, feed: Bool = false,
        routine: RoutineKey? = nil, routineArchive: String? = nil, words: Bool = false)
    /// A session's entry in the feed of a task, an epic or a release of its project's
    /// tracker, signed with its name. `text` is trimmed, 1 to 20 000
    /// characters.
    case postTask(TrackerTarget, text: String)
    /// A session takes a task, or an epic it leads: working, and held by it.
    /// `slug` renames its folder.
    /// `folder` is the root of the working copy it does the work in (task
    /// 452).
    case takeTask(TrackerTarget, slug: String?, folder: String? = nil)
    /// A session sets a task working, review or open, an epic it leads working
    /// or open; the owner's statuses are refused by the desk. `quote`, with
    /// waiting on a task on review, is the owner's words it waits on; done
    /// goes on the owner's words the tracker reads itself (task 170). `waits`,
    /// with waiting alone, is the tasks the task waits on (task 135).
    /// `advice`, with review, is what the session advises the owner to
    /// press on the acceptance, and why (task 267). `outcome`, with review,
    /// is what was done on the stage, in one line (task 322); `fieldsKnown`
    /// says the session's server of MCP showed it the field
    /// (`TrackerFields`), and only then does the desk ask for it.
    case setTask(
        TrackerTarget, status: TrackerStatus, quote: String? = nil, waits: [Int] = [],
        reason: String? = nil, advice: TrackerStageAdvice? = nil, outcome: String? = nil,
        fieldsKnown: Bool = false, files: [String]? = nil, composition: [Int]? = nil, copyAsked: Bool = false)
    /// A session moves a task or an epic it holds (or a task of the epic it
    /// leads) onto stage `stage` of its workflow; the optional stages passed
    /// over are skipped for the reason `skip`. The owner's words that pass
    /// a gate or go on past a stop the tracker reads itself (task 170).
    /// `rework` (task 269): the step onto the gate the task waits at is the
    /// owner's asking to change the work there. `outcome` and `fieldsKnown`
    /// as with `setTask` (task 322): the line of what was done on the stage
    /// the step leaves. `files`, with review of a task (`setTask`) or a step
    /// forward from a gate in auto (`setStage`), are the documents of the
    /// stage, files of the task (task 388): what the owner accepts there and
    /// a reviewer reads.
    case setStage(
        TrackerTarget, stage: String, skip: String?, rework: Bool = false, outcome: String? = nil,
        fieldsKnown: Bool = false, files: [String]? = nil, copy: TrackerCopyNaming = .unasked)
    /// A session adds a task, last in `epic` or at the top level. With
    /// `project`, a path of another project's folder, the task goes into
    /// that project's tracker, deferred (task 93). `quote`, with deferred or
    /// `project`, is the owner's words to the session that ask for it (task
    /// 167). `schedule` makes it a periodic task with those settings, on
    /// the owner's words `quote` names (task 84); `script`, the schedule's
    /// own, is the task's `run.sh`, which the owner's Allow covers too.
    case addTask(
        epic: Int?, title: String, text: String?, slug: String?, type: TrackerTaskType? = nil,
        tags: [String] = [], deferred: Bool = false, project: String? = nil, quote: String? = nil,
        routine: RoutineName? = nil, schedule: RoutineSettings? = nil, script: String? = nil,
        scheduleKey: String? = nil, fields: [String: JSONValue] = [:])
    /// A session of a periodic task's run ends it (task 84): `finish_run`.
    case finishRun(
        routine: RoutineName, outcome: RoutineOutcome, report: String, details: String?, state: Data?, next: Date?,
        nextReason: String?)
    /// A session starts a run of periodic task `task` now, as the owner's
    /// Run now does, by `trigger` (task 84): `run_routine`.
    case runRoutine(routine: RoutineKey)
    /// A session puts a file into the folder of a task or an epic: a copy of
    /// a file of the project, or a text. The feed always says so. With
    /// `project`, into a task the session added to that project (task 93).
    case putFile(TrackerTarget, name: String, source: TrackerFileSource, project: String? = nil)
    /// A session takes release `release` up: it becomes the release's lead
    /// (`docs/records/2026-11-30-tracker-stages-design.md`, «Цикл выпуска»).
    case takeRelease(release: Int)
    /// The lead of release `release` names it (its version) or closes it.
    case setRelease(release: Int, edit: TrackerReleaseEdit)
    /// A session adds a release titled `title`, never the next one (task
    /// 419).
    case addRelease(title: String)
    /// A session sets the kind of live task `task`, held by it or not (the
    /// owner, 2026-12-04).
    case setType(task: Int, type: TrackerTaskType)
    /// A session adds an epic, last among the epics (task 106).
    case addEpic(title: String, text: String?, slug: String?)
    /// A session moves live task `task` into `epic`, nil for out of the
    /// epics (`0` on the wire), after task `after` of that place or last
    /// (task 106).
    case moveTask(task: Int, epic: Int?, after: Int?)
    /// `move_task {task, release}`: a session moves task `task`, live or
    /// done in the archive, into open release `release`, nil for out of
    /// any (`0` on the wire) (task 419).
    case moveToRelease(task: Int, release: Int?, from: Int? = nil, add: Bool = false)
    /// A session gives task or epic `target` the request `text`, for the
    /// reason `reason`, one line (task 155).
    case setRequest(TrackerTarget, text: String, reason: String)
    /// A session gives task or epic `target` the title `title` in place of
    /// `from`, for `reason`: at once on the owner's words `quote` or in auto
    /// mode, else proposed to the owner (task 669).
    case setTitle(TrackerTarget, from: String, title: String, reason: String, quote: String?)
    /// A session gives the fields of task or epic `target` the values `fields`, a
    /// value nil taking one away; `expected` what it read of them, the edit
    /// refused when the header says otherwise now (task 425).
    case setFields(TrackerTarget, fields: [String: JSONValue], expected: [String: JSONValue]?)
    /// A session offers the owner a task beyond task or epic `target` it
    /// holds or leads, titled `title`, doing `text`; `project` a path of
    /// another project's folder for it (task 167); `advice` the decision
    /// its judge recommends, with the reason (task 185), and `verdict` what
    /// the judge found (task 266). Either is nil when it was not given or
    /// does not fit: the route refuses such an offer and says why. `asked`,
    /// whether the session could name the finding it is of (task 390).
    case offerTask(
        TrackerTarget, title: String, text: String, project: String? = nil, advice: TrackerOfferAdvice? = nil,
        verdict: String? = nil, finding: Int? = nil, asked: Bool = false, unfit: [String] = [])
    /// A session's question to the owner (task 267): its number and its
    /// author are the helper's to fill in. `optional` may go unanswered.
    /// Task 266: `show`, when given, asks the tracker's own question whether
    /// to show the change, and lists the keys given with it that it does not
    /// take; `unfit`, the verdict or reason that does not fit one line. The
    /// route refuses a question with no verdict and says why.
    case askOwner(
        TrackerTarget, question: TrackerQuestion, optional: Bool, show: [String]? = nil, unfit: [String] = [])
    /// A session closes its question `number` with the owner's words, or
    /// takes it back (task 267).
    case setQuestion(TrackerTarget, number: Int, end: TrackerSessionsEnd)
    /// The session's answers to the owner's comments on the changes of a task
    /// (task 382).
    case answerComments(task: Int, answers: [TrackerCommentAnswer])
    /// Or on its own changes named `record`; with no answers, the question
    /// of what waits for one (task 453).
    case answerSessionComments(String?, answers: [TrackerCommentAnswer])
    /// A session marks offer `offer` of the task or epic `target` it holds
    /// or leads a task for later on the owner's words `quote` (task 204):
    /// task `added` of this project, made for it already, or, nil, a
    /// deferred task the tracker makes of it as the owner's press does.
    case setOffer(TrackerTarget, offer: Int, added: Int?, quote: String)
    /// A session proposes an edit of periodic task `task` (task 334);
    /// `unfit` names the verdict or reason that does not fit one line.
    case proposeEdit(routine: RoutineKey, proposal: RoutineEditProposal, unfit: [String] = [])
    /// A session decides edit `edit` of periodic task `task` on the
    /// owner's words `quote`.
    case setEdit(routine: RoutineKey, edit: Int, decision: RoutineEditDecision, quote: String)
    /// A session says what it does with findings of a round of review of task
    /// `task` otherwise than the judge advised (task 390), or why the round
    /// was none (task 269); the desk checks the fields.
    case postReview(task: Int, review: TrackerReviewPost)
    /// A session has the app review task `task`'s stage (task 390): the
    /// working copy `folder`, an absolute path, and on design the task's
    /// files `files` that make the design. `reason` says how a design's
    /// approach changed, for its second review; `quote` is the owner's words
    /// that let the review go on. `review_brief`, the tool of sessions
    /// started before, asks the same.
    case startReview(
        task: Int, folder: String, files: [String]? = nil, reason: String? = nil, quote: String? = nil)
    /// `judge_brief` of a session started before task 390: the app gives the
    /// judge its brief itself, and the session is told so.
    case judgeBrief(task: Int)
    /// A heavy run asks the load desk for a place, and keeps its connection
    /// for the events that follow (`take_load_place`, task 148).
    case takeLoadPlace(LoadPlaceRequest)
    /// `saqlume-run --queue` asks for a place in a project's queue
    /// (task 543).
    case takeQueuePlace(QueuePlaceRequest)
    /// The run took the lock of the file it was granted.
    case loadPlaceLocked(token: String)
    /// The run could not take that lock: a run outside the desk took it.
    case loadPlaceMissed(token: String)
    /// The owner holds the queue (no new places) or lets it go: this one and
    /// the two next of the heavy runs, or of `queue`, a project's (task 544).
    case setLoadHold(held: Bool, queue: QueueKey? = nil)
    /// The owner puts the waiting runs in the order of these tokens (task
    /// 526).
    case setLoadOrder(tokens: [String], queue: QueueKey? = nil)
    /// The owner stops the run holding the place of `token`.
    case stopLoadRun(token: String, queue: QueueKey? = nil)
    /// The owner stops the command of a routine's run, whole (task 606).
    case stopRoutineRun(project: String, run: String)
    /// The owner pauses the run of `token` or lets it go on (task 152).
    case pauseLoadRun(token: String, paused: Bool)
    /// The same of the command of `run`, periodic task `number`'s: it stands
    /// whole, whether a request of it holds a place or not.
    case routinePauseRun(project: String, routine: RoutineKey, run: String, paused: Bool)
    /// The owner's answer to «the run goes, you are back» (`ask` of
    /// `away_return`): what the run does till they leave. Refused to any
    /// caller but the window.
    case routineReturnAnswer(project: String, routine: RoutineKey, run: String, answer: AwayReturn)
    /// The wrapper of a run that stands let its lock go.
    case loadPlacePaused(token: String)
    /// An agent reads the queue, and where its own runs stand in it
    /// (`describe_load`, task 149).
    case describeLoad
    /// A session makes, changes or removes a queue of its project on the
    /// owner's words, and reads who stands in its queues (task 543).
    case setQueue(QueueChangeRequest)
    /// And how its branches are landed (task 545).
    case setLanding(LandingChangeRequest)
    case describeQueues
    /// The owner's presses in the window (task 544): an empty queue goes, and
    /// what a session asked of one is allowed or declined.
    case removeQueue(project: String, name: String)
    /// A session asks for a queue saqlume does not keep to be shown (task
    /// 604), and the owner takes one off by a press.
    case showQueue(OutsideQueueRequest)
    case removeOutsideQueue(name: String)
    case answerQueueProposal(id: String, allow: Bool)
    /// A session reads Saqlume's settings, and changes one on the owner's
    /// words (task 558).
    case describeSettings(SettingsQuestion)
    /// A session reads the help on Saqlume (task 624).
    case describeHelp(HelpQuestion)
    case setSetting(SettingChangeRequest)
    /// The owner's press in the window: one setting to one value, or back to
    /// its default (task 559).
    case changeSetting(SettingChangeRequest)
    /// The window and the settings file say to each other what they have of
    /// the window's own settings (task 561).
    case settleWindowSettings(WindowSettingsReport)
    /// The owner's press on a plaque about a setting under their lock: to
    /// change it as asked, or not (task 560).
    case answerSettingAsk(id: String, change: Bool)

    var kind: HelperRouteKind {
        switch self {
        case .hookEvent: .hookEvent
        case .rateLimits: .rateLimits
        case .pollLimits: .pollLimits
        case .updateSettings: .updateSettings
        case .queryHistory: .queryHistory
        case .queryHostSeries: .queryHostSeries
        case .queryIncidents: .queryIncidents
        case .describeHooks: .describeHooks
        case .installHook: .installHook
        case .removeHook: .removeHook
        case .settleHookFolder: .settleHookFolder
        case .setTelegramToken: .setTelegramToken
        case .beginBinding: .beginBinding
        case .prepareStop: .prepareStop
        case .confirmStop: .confirmStop
        case .checkStop: .checkStop
        case .prepareForceStop: .prepareForceStop
        case .previewDiagnostics: .previewDiagnostics
        case .exportDiagnostics: .exportDiagnostics
        case .checkForUpdates: .checkForUpdates
        case .describeRules: .describeRules
        case .describeConversation: .describeConversation
        case .prepareUninstall: .prepareUninstall
        case .removeIntegrations: .removeIntegrations
        case .shutdownHelper: .shutdownHelper
        case .acknowledgeSession: .acknowledgeSession
        case .setSessionTracking: .setSessionTracking
        case .setSessionOwn: .setSessionOwn
        case .setProcessPin: .setProcessPin
        case .setSleepChoices: .setSleepChoices
        case .setPanelFold: .setPanelFold
        case .setDevicePin: .setDevicePin
        case .setFolderPin: .setFolderPin
        case .setAgentSection, .deleteAgentSection: .setAgentSection
        case .setSessionSection: .setSessionSection
        case .setSectionOrder: .setSectionOrder
        case .setSectionColour: .setSectionColour
        case .setProcessRows: .setProcessRows
        case .prepareProcessStop: .prepareProcessStop
        case .prepareProcessesStop: .prepareProcessesStop
        case .setOwnerTerminal: .setOwnerTerminal
        case .describeAdb: .describeAdb
        case .describeIos: .describeIos
        case .connectDeviceOverWifi: .connectDeviceOverWifi
        case .connectDeviceAtAddress: .connectDeviceAtAddress
        case .forgetAdbAddress: .forgetAdbAddress
        case .forgetIosDevice: .forgetIosDevice
        case .prepareIosDevice: .prepareIosDevice
        case .pairIosDevice: .pairIosDevice
        case .disconnectDevice: .disconnectDevice
        case .startAdbServer: .startAdbServer
        case .appCallDone: .appCallDone
        case .captureScreen: .captureScreen
        case .describeApp: .describeApp
        case .describeCaller: .describeCaller
        case .runInApp: .runInApp
        case .describeRun: .describeRun
        case .stopRun: .stopRun
        case .takeDevice: .takeDevice
        case .dropDevice: .dropDevice
        case .describeDevices: .describeDevices
        case .setDeviceLease: .setDeviceLease
        case .dropDeviceLease: .dropDeviceLease
        case .seizeDeviceLease: .seizeDeviceLease
        case .shutDownDevice: .shutDownDevice
        case .handOverDeviceLease: .handOverDeviceLease
        case .takeLeaseNotice: .takeLeaseNotice
        case .grantNoticeTake: .grantNoticeTake
        case .grantNoticeDone: .grantNoticeDone
        case .grantNoticeReturn: .grantNoticeReturn
        case .leaveDeviceQueues: .leaveDeviceQueues
        case .endSessionWait: .endSessionWait
        case .checkDeviceCommand: .checkDeviceCommand
        case .checkHeavyRun: .checkHeavyRun
        case .checkTurnEnd: .checkTurnEnd
        case .checkNoTask: .checkNoTask
        case .setSummary: .setSummary
        case .readyToEnd: .readyToEnd
        case .askPicker: .askPicker
        case .answerPicker: .answerPicker
        case .declinePicker: .declinePicker
        case .askPermission: .askPermission
        case .answerPermission: .answerPermission
        case .trackerList: .trackerList
        case .trackerTask, .trackerRoutine: .trackerTask
        case .trackerChange: .trackerChange
        case .trackerArchive: .trackerArchive
        case .trackerDirectory: .trackerDirectory
        case .trackerArchivedTask: .trackerArchivedTask
        case .describeTaskChanges: .describeTaskChanges
        case .taskChangesFiles: .taskChangesFiles
        case .keepChangeTexts: .keepChangeTexts
        case .sessionComments: .sessionComments
        case .sendSessionComments: .sendSessionComments
        case .closeSessionComment: .closeSessionComment
        case .trackerArchivedRoutine: .trackerArchivedRoutine
        case .trackerAnalytics: .trackerAnalytics
        case .trackerEventsSeen: .trackerEventsSeen
        case .trackerEventsMissed: .trackerEventsMissed
        case .trackerEventsWait: .trackerEventsWait
        case .trackerEndSession: .trackerEndSession
        case .keepSession: .keepSession
        case .routineRun: .routineRun
        case .reviewStop: .reviewStop
        case .reviewAgain: .reviewAgain
        case .routineAnnounced: .routineAnnounced
        case .limitCallsAnnounced: .limitCallsAnnounced
        case .settingsProblemsAnnounced: .settingsProblemsAnnounced
        case .answerUpdateChecks: .answerUpdateChecks
        case .dismissRelease: .dismissRelease
        case .trackerNotesTake: .trackerNotesTake
        case .trackerNotesDone: .trackerNotesDone
        case .trackerNotesReturn: .trackerNotesReturn
        case .trackerWorkflow: .trackerWorkflow
        case .describeTracker: .describeTracker
        case .postTask: .postTask
        case .takeTask: .takeTask
        case .setTask: .setTask
        case .setStage: .setStage
        case .addTask: .addTask
        case .putFile: .putFile
        case .takeRelease: .takeRelease
        case .setRelease: .setRelease
        case .addRelease: .addRelease
        case .setType: .setType
        case .addEpic: .addEpic
        case .moveTask, .moveToRelease: .moveTask
        case .offerTask: .offerTask
        case .askOwner: .askOwner
        case .setQuestion: .setQuestion
        case .answerComments, .answerSessionComments: .answerComments
        case .setOffer: .setOffer
        case .proposeEdit: .proposeEdit
        case .setEdit: .setEdit
        case .postReview: .postReview
        case .startReview: .startReview
        case .judgeBrief: .judgeBrief
        case .finishRun: .finishRun
        case .runRoutine: .runRoutine
        case .setRequest: .setRequest
        case .setTitle: .setTitle
        case .setFields: .setFields
        case .takeLoadPlace: .takeLoadPlace
        case .takeQueuePlace: .takeQueuePlace
        case .loadPlaceLocked: .loadPlaceLocked
        case .loadPlaceMissed: .loadPlaceMissed
        case .setLoadHold: .setLoadHold
        case .setLoadOrder: .setLoadOrder
        case .stopLoadRun: .stopLoadRun
        case .stopRoutineRun: .stopRoutineRun
        case .pauseLoadRun: .pauseLoadRun
        case .routinePauseRun: .routinePauseRun
        case .routineReturnAnswer: .routineReturnAnswer
        case .loadPlacePaused: .loadPlacePaused
        case .describeLoad: .describeLoad
        case .setQueue: .setQueue
        case .setLanding: .setLanding
        case .describeQueues: .describeQueues
        case .removeQueue: .removeQueue
        case .showQueue: .showQueue
        case .removeOutsideQueue: .removeOutsideQueue
        case .answerQueueProposal: .answerQueueProposal
        case .describeSettings: .describeSettings
        case .setSetting: .setSetting
        case .changeSetting: .changeSetting
        case .settleWindowSettings: .settleWindowSettings
        case .answerSettingAsk: .answerSettingAsk
        case .describeHelp: .describeHelp
        }
    }
}

/// What the window does with the workflow files in one `tracker_workflow`
/// (`docs/records/2026-11-30-tracker-stages-design.md`, «Окно»).
enum TrackerWorkflowAction: Equatable, Sendable {
    /// Which file applies, each file looked at, and whether the standard is
    /// newer than the copy that applies.
    case describe
    /// The standard in the app's language, written beside the owner's file
    /// to be opened; changes nothing that applies.
    case showStandard
    /// The owner's file, made as an addition over the standard when there
    /// is none, never written over; one that is there opens as it is.
    case editUser
    /// The owner's file made as a full copy of the standard in the app's
    /// language, never over a file there.
    case copyUser
    /// The project's `.saqlume/tracker/workflow.md` made as an addition over what
    /// applies without it, never over a file there.
    case extendProject
    /// The workflow that applies, composed, written beside the owner's file
    /// to be opened; changes nothing that applies.
    case showEffective
    /// The owner's file deleted: the standard applies again.
    case resetUser
    /// The workflow that applies now copied into the project's
    /// `.saqlume/tracker/workflow.md` as a full file, never over a file there.
    case copyToProject
    /// The project's `.saqlume/tracker/workflow.md` deleted.
    case forgetProject
    /// The owner's file or the project's written over by the standard; a
    /// link in its place is refused.
    case replaceWithStandard(TrackerWorkflowScope)
    /// A rule of the project's task stage `stage` written from the return
    /// `key`, with `text` (`add_stage_note`), taken out (`drop_stage_note`),
    /// or the return let go (`dismiss_return`): task 103. The project's
    /// `.saqlume/tracker/workflow.md` is made as an addition when there is none.
    case stageNote(TrackerWorkflowNotes.Action, stage: String, key: TrackerWorkflowNotes.Key, text: String?)
    /// The owner's «New type…» (task 424, step 8 of
    /// `docs/records/2026-12-21-types-in-own-files-plan.md`): the project's
    /// `.saqlume/tracker/types/<key>.md`, its key the slug of [name], from nothing
    /// or over the type [base], with the sign of the set [sign] or the
    /// owner's own icon, the file at the absolute path [icon] copied in
    /// beside it, and [colour]; the key goes last into the project's list.
    case newType(name: String, base: TrackerTypeKey?, sign: String?, colour: String?, icon: String?)
    /// The owner's «Sign and colour…» of the type [key]: the `sign` and
    /// `colour` of the heading of the project's file of it, made as an
    /// addition when there is none; nil takes a tag away. [icon] as in
    /// `newType`.
    case typeLook(key: TrackerTypeKey, sign: String?, colour: String?, icon: String?)
    /// What taking the type [key] away would do (task 534): the open and
    /// the closed tasks that have it, the types they may take, and whether
    /// its file goes. Writes nothing.
    case typeUse(key: TrackerTypeKey)
    /// The owner's bin at the type [key]: out of the project's list, its
    /// open tasks given the type [to], nil when it has none; its file goes
    /// too with [erase], as `typeUse` answered, while no task has it.
    case dropType(key: TrackerTypeKey, to: TrackerTypeKey?, erase: Bool)
    /// The type [key], outside the project's list, back in it.
    case offerType(key: TrackerTypeKey)
    /// The type [key] first in the project's list: a new task is given it.
    case defaultType(key: TrackerTypeKey)
    /// The project's short name (task 533), nil to take it away: the `name`
    /// of `# Sessions` in the project's `.saqlume/tracker/workflow.md`, the rest of
    /// it as it is.
    case shortName(String?)
}

/// Which workflow file `replace_with_standard` writes over.
enum TrackerWorkflowScope: String, Equatable, Sendable {
    case user, project
}

/// What the window asks of the archive index in one `tracker_archive`.
struct TrackerArchivePage: Equatable, Sendable {
    /// The version the window read the pages before at; nil for a first page.
    var version: String?
    /// The position in the ordered rows the page starts at.
    var cursor: Int?
    /// A part of a title, or a number as `12` or `#12`.
    var query: String?
    /// One row alone; never with `query` or `cursor`.
    var number: Int?
}

/// A task, an epic or a release a session names: `task`, `epic` or
/// `release` in its payload, exactly one of them.
enum TrackerTarget: Equatable, Sendable {
    case task(Int)
    case epic(Int)
    case release(Int)
    /// A routine, by its key (task 426): it has no number.
    case routine(RoutineKey)

    /// The number of a task, an epic or a release; nil for a routine.
    var number: Int? {
        switch self {
        case let .task(number), let .epic(number), let .release(number): number
        case .routine: nil
        }
    }

    /// What a request about it goes by: a routine needs no tracker.
    var need: AgentTrackerNeed {
        if case .routine = self { .routines } else { .tracker }
    }
}

/// What of `.saqlume` a session's request goes by (task 616).
enum AgentTrackerNeed: Sendable {
    /// A tracker: a task, an epic, a release.
    case tracker
    /// A `.saqlume`, with a tracker or without: a routine.
    case routines
    /// Nothing yet: the first routine makes `.saqlume`.
    case nothing

    func isMet(by index: TrackerIndex) -> Bool {
        switch self {
        case .tracker: index.exists
        case .routines: index.hasHome
        case .nothing: true
        }
    }
}

/// How a session names a routine (task 426): by its key, or by the number
/// it had before the move apart — accepted only from the session of the
/// run that went in the minute of the move («Идущий запуск»).
enum RoutineName: Equatable, Sendable {
    case key(RoutineKey)
    case number(Int)
}

/// What `set_release` does to a release: exactly one of the two.
enum TrackerReleaseEdit: Equatable, Sendable {
    /// Its title, the version: trimmed, 1 to `longestTitle` characters on
    /// one line.
    case title(String)
    /// Closed on its last stage, into the archive (`TrackerDesk.closeRelease`).
    case close

    /// The most characters a release's title has.
    static let longestTitle = 60
}

enum HelperRouteValidationError: Error, Equatable, Sendable {
    case invalidPayload
}
