/// The settings the window itself lives by (task 561). It keeps a copy of them
/// in its own memory, draws by that, and so comes up with them when no helper
/// answers (`LiveHelperDaemon+WindowSettings`).
extension SettingCatalog {
    static func isOfWindow(_ key: String) -> Bool { windowKeys.contains(key) }
    private static let windowKeys = Set(ofWindow.map(\.key))

    static let ofWindow: [SettingSpec] = [
        SettingSpec(
            key: "conversation.send_delay",
            brief: "how long a message can still be taken back",
            what: "How long a message sent from Saqlume's Conversation waits, still to be taken back, before it goes "
                + "to the agent. 0 sends it at once.",
            unit: "seconds", applies: .atOnce,
            kind: { _ in .integer(0...10) }, byDefault: { _ in .integer(3) }),
        SettingSpec(
            key: "signs.move",
            brief: "kept for now: the agents' signs stand still",
            what: "Changes nothing in this version: the agents' signs in Saqlume's window, the little robots or cups "
                + "that show what a session does, stand still, for a moving one drew the whole window anew.",
            unit: nil, applies: .atOnce,
            kind: { _ in .flag }, byDefault: { _ in .flag(true) }),
        SettingSpec(
            key: "signs.style",
            brief: "robots or cups for a session's state",
            what: "What a session's state is drawn as in Saqlume's window: robots or cups.",
            unit: nil, applies: .atOnce,
            kind: { _ in .choice(["robots", "cups"]) }, byDefault: { _ in .text("robots") }),
        SettingSpec(
            key: "console.font",
            brief: "the font of the consoles",
            what: "The font family of the consoles in Saqlume's window, one of this computer's monospaced ones by "
                + "its name. Empty is the standard one.",
            unit: nil, applies: .atOnce,
            kind: { _ in .text(200) }, byDefault: { _ in .text("") }),
        SettingSpec(
            key: "console.weight",
            brief: "how heavy text is in the consoles",
            what: "How heavy ordinary text is in the consoles of Saqlume's window, of the faces console.font has: "
                + "100 thin, 400 regular, 700 bold, 900 black.",
            unit: nil, applies: .atOnce,
            kind: { _ in .steps(100...900, by: 100) }, byDefault: { _ in .integer(400) }),
        SettingSpec(
            key: "console.bold_weight",
            brief: "how heavy bold text is in the consoles",
            what: "How heavy bold text is in the consoles of Saqlume's window, of the faces console.font has. 0 is "
                + "three steps above console.weight.",
            unit: nil, applies: .atOnce,
            kind: { _ in .steps(0...900, by: 100) }, byDefault: { _ in .integer(0) }),
        SettingSpec(
            key: "code.editor",
            brief: "the editor a file is opened in",
            what: "The code editor Saqlume opens a file in, by its id: vscode, cursor, zed and others this computer "
                + "has. Empty asks the owner when there are several.",
            unit: nil, applies: .atOnce,
            kind: { _ in .text(100) }, byDefault: { _ in .text("") }),
        SettingSpec(
            key: "actions.journal",
            brief: "whether the owner's presses are written down for bugs",
            what: "Whether Saqlume's window writes down what the owner pressed and opened in it, for finding out what "
                + "came before a bug. It stays on this computer, and never holds what they type.",
            unit: nil, applies: .atOnce,
            kind: { _ in .flag }, byDefault: { _ in .flag(true) }),
        SettingSpec(
            key: "limits.check",
            brief: "whether the limits of Claude and Codex are asked for",
            what: "Whether Saqlume asks the CLIs of Claude and Codex, while its window is in sight, how much of each "
                + "login's limits is used; out of sight too for a login whose limits a session waits for "
                + "(sessions.go_on_after_errors). Off, it knows only what the sessions themselves say.",
            unit: nil, applies: .atOnce,
            kind: { _ in .flag }, byDefault: { _ in .flag(true) },
            idle: { values, _ in
                guard case let .list(items)? = values.value(of: "status_bar.right"),
                      items.contains("-claude_limits"), items.contains("-codex_limits") else { return nil }
                return "status_bar.right hides the limits of both, and hidden ones are asked for only while a "
                    + "session waits for them"
            }),
        SettingSpec(
            key: "status_bar.session",
            brief: "what the status bar says of a session",
            what: "What the status bar at the bottom of Saqlume's window says of the session in the centre, and in "
                + "what order: its state, the age of its conversation and of its process, its folder and branch, "
                + "commits not pushed, commits main lacks, and how full its context is.",
            unit: nil, applies: .atOnce,
            kind: { _ in .parts(sessionParts) }, byDefault: { _ in .list(sessionParts) }),
        SettingSpec(
            key: "status_bar.right",
            brief: "what stands at the right of the status bar",
            what: "What stands at the right end of the status bar of Saqlume's window, and in what order from the "
                + "left: whether the tracker is saved, the limits, incidents, the agents' robot, the sleep mode, the "
                + "lid, the helper, and the computer's memory, processor and heat. In a narrow window the limits of "
                + "the last logins go first, wherever they stand. A single login is hidden in "
                + "status_bar.hidden_accounts.",
            unit: nil, applies: .atOnce,
            kind: { _ in .parts(statusItems) }, byDefault: { _ in .list(statusItems) }),
        SettingSpec(
            key: "status_bar.hidden_accounts",
            brief: "logins of Claude whose limits it leaves out",
            what: "The logins of Claude whose limits the status bar of Saqlume's window leaves out. A new login is "
                + "shown. The limits of all of them are hidden in status_bar.right. Hidden ones still call the "
                + "owner when they run out.",
            unit: nil, applies: .atOnce,
            kind: { _ in .logins }, byDefault: { _ in .list([]) },
            idle: { values, _ in
                guard case let .list(items)? = values.value(of: "status_bar.right"),
                      items.contains("-claude_limits") else { return nil }
                return "status_bar.right hides the limits of Claude altogether"
            }),
        SettingSpec(
            key: "status_bar.exact_times",
            brief: "whether long times in the status bar say minutes",
            what: "Whether a time of a day or more in the status bar of Saqlume's window says its minutes too.",
            unit: nil, applies: .atOnce,
            kind: { _ in .flag }, byDefault: { _ in .flag(false) }),
        SettingSpec(
            key: "status_bar.limit_pace",
            brief: "whether the status bar says when a limit runs out",
            what: "Whether a limit in the status bar of Saqlume's window, 75% used or more, says when it runs out at "
                + "the average pace of its window so far, if that is before its reset. The card of the limits says it "
                + "either way.",
            unit: nil, applies: .atOnce,
            kind: { _ in .flag }, byDefault: { _ in .flag(true) }),
        SettingSpec(
            key: "reviews.show",
            brief: "whether links to merge and pull requests say how those are",
            what: "Whether a link to a pull request of GitHub or a merge request of GitLab in the fields of a task, in "
                + "Saqlume's window, has a sign of how the request and its CI are, with a card under it. While such a "
                + "link is on the screen the window asks the site of it, with the login of the owner's gh or glab; "
                + "off, it asks nothing.",
            unit: nil, applies: .atOnce,
            kind: { _ in .flag }, byDefault: { _ in .flag(true) }),
        SettingSpec(
            key: "charts.rows",
            brief: "which charts are shown and in what order",
            what: "The rows of the Charts block in Saqlume's window: which are shown, in what order, and the chart at "
                + "the left and right of each.",
            unit: nil, applies: .atOnce,
            kind: { _ in .chartRows(charts: charts, rows: chartRows) }, byDefault: { _ in .list(chartRows) }),
        SettingSpec(
            key: "panel.block_colours",
            brief: "the colours of the panels' blocks",
            what: "The colours the owner chose for the blocks of the panels in Saqlume's window; a block not here is "
                + "grey. set_setting changes the blocks it names and leaves the rest; grey takes a colour off, reset "
                + "takes off them all. The sections of agents have theirs in agents.section_colours, the project's "
                + "queues in queues.colours.",
            unit: nil, applies: .atOnce,
            kind: { _ in
                .colours(SettingColours(
                    names: paintedBlocks, machine: ["charts", "alerts", "processes"], session: true, none: "grey",
                    called: "the blocks"))
            },
            byDefault: { _ in .list([]) }),
        SettingSpec(
            key: "queues.colours",
            brief: "the colours of the projects' queues",
            what: "The colours the owner chose for the queues of projects in Saqlume's window; a queue not here is "
                + "grey. set_setting changes the queues it names and leaves the rest; grey takes a colour off, reset "
                + "takes off them all.",
            unit: nil, applies: .atOnce,
            kind: { _ in
                .colours(SettingColours(
                    names: nil, none: "grey",
                    called: "queues, each the project's folder, # and the queue: ~/work/app#deploy; those there are now "
                        + "are in known"))
            },
            byDefault: { _ in .list([]) }),
    ]

    /// Those moved out of the window's memory when the settings file took them
    /// over first (task 561): what an empty mark of the move stands for.
    static let ofWindowAtFirst: Set<String> = [
        "conversation.send_delay", "signs.move", "signs.style", "console.font", "console.weight",
        "console.bold_weight", "code.editor", "actions.journal", "limits.check", "status_bar.session",
        "status_bar.right", "status_bar.exact_times", "charts.rows",
    ]

    private static let sessionParts = [
        "state", "conversation", "process", "folder", "branch", "pushed", "against_main", "context",
    ]
    private static let statusItems = [
        "tracker_saving", "claude_limits", "codex_limits", "incidents", "agents", "sleep", "lid", "helper", "memory",
        "processor", "heat",
    ]
    /// Every block with a colour of its own (`blockTakesColour`), in the order
    /// the window declares them.
    private static let paintedBlocks = [
        "charts", "alerts", "processes", "devices", "tracker_backlog", "worktrees", "changes", "git", "files",
        "open_files", "main_files", "tracker_working", "tracker_routine", "tracker_releases", "tracker_deferred",
        "tracker_archive", "load_desk", "tracker_routine_manual", "tracker_routine_once", "tracker_routine_archive",
        "device_queues", "outside_queues", "machine_load", "tracker_routine_event",
    ]
    private static let charts = ["processor", "memory", "network", "swap", "lid", "thermal"]
    private static let chartRows = [
        "1 processor memory", "2 network swap", "3 lid thermal", "-4 none none", "-5 none none", "-6 none none",
    ]
}
