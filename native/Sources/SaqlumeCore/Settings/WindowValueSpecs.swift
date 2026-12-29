/// The numbers that stood in the window's code alone (task 564). The window
/// knows each with its default and its limits (`WindowNumber`), and is told
/// only of those that are not at the default: `window-values.json` of the
/// fixtures holds the two sides together.
extension SettingCatalog {
    static let ofWindowValues: [SettingSpec] =
        consoles + pointer + limits + sizes + lists + tracker + sessionsAndAgents

    static func isWindowValue(_ key: String) -> Bool { windowValueKeys.contains(key) }
    private static let windowValueKeys = Set((ofWindowValues + shortcuts).map(\.key))

    /// What the settings folded into one line of the short list are of, by the
    /// first word of their keys.
    static let foldedGroups: [String: String] = [
        "agents": "how many commands and pictures of agents wait and are kept",
        "changes": "the largest file shown",
        "console": "lines a terminal and commands its history keeps",
        "conversation": "how long unsent drafts and pictures are kept",
        "devices": "how long phones wait and are kept, how long an emulator may start",
        "files": "how many files a search looks through",
        "keys": "keyboard shortcuts",
        "launch": "how many recent starts are remembered",
        "limits": "how often limits are asked for, when they dim, go and are told anew",
        "panel": "how much the lists and charts of the sides show",
        "pointer": "how soon cards and tabs open under the pointer",
        "routines": "how late a routine turns yellow and calls, what is kept of its runs",
        "runs": "what counts as a heavy run and as a busy computer, how long a stop may take",
        "sessions": "how long to wait for a session to go or start; the check of its language",
        "tracker": "how tasks are first drawn, warnings of an unsaved tracker, how long closed tasks and drafts stay",
        "window": "least and greatest sizes of the window and its sides",
        "worktrees": "how long a quiet one counts as new",
    ]

    /// Two numbers that did not know of each other before task 565.
    static let chartsAndKept = SettingPair(
        lower: "panel.charts_span", upper: Setting.samplesHours.key, strict: false, leader: nil, apart: .none)

    static let windowPairs = [
        SettingPair(
            lower: "window.left_least", upper: "window.left_most", strict: false, leader: nil, apart: .difference),
        SettingPair(
            lower: "window.right_least", upper: "window.right_most", strict: false, leader: nil, apart: .difference),
        SettingPair(
            lower: "limits.dim_after", upper: "limits.gone_after", strict: false, leader: nil, apart: .nearest),
        SettingPair(
            lower: "routines.overdue_after", upper: "routines.overdue_alert", strict: false, leader: nil,
            apart: .difference),
        SettingPair(
            lower: "agents.asks_of_session", upper: "agents.asks_of_all", strict: false, leader: nil, apart: .none),
        // A chart longer than what is kept would stand half empty for good.
        chartsAndKept,
    ]

    private static func value(
        _ key: String, brief: String, _ what: String, unit: String, _ range: ClosedRange<Int>, byDefault: Int,
        applies: SettingApplies = .atOnce, loses: String? = nil, folded: Bool = true,
        effect: (@Sendable (SettingValue, SettingValues) -> String)? = nil,
        idle: (@Sendable (SettingValues, SettingSurroundings) -> String?)? = nil
    ) -> SettingSpec {
        SettingSpec(
            key: key, brief: brief, what: what, unit: unit, applies: applies, kind: { _ in .integer(range) },
            byDefault: { _ in .integer(byDefault) }, effect: effect, loses: loses, idle: idle, folded: folded)
    }

    private static func choice(
        _ key: String, brief: String, _ what: String, _ options: [String], byDefault: String, folded: Bool = false
    ) -> SettingSpec {
        SettingSpec(
            key: key, brief: brief, what: what, unit: nil, applies: .atOnce, kind: { _ in .choice(options) },
            byDefault: { _ in .text(byDefault) }, folded: folded)
    }

    /// How tasks may be drawn: the window's `HeldView`.
    private static let taskViews = ["full", "compact", "line"]

    private static let consoles: [SettingSpec] = [
        value(
            "console.font_size", brief: "the size of the font of the consoles and the Conversation",
            "The size of the font of the consoles in Saqlume's window, and of what is drawn by the same grid: the "
                + "Conversation, the tracker's pages and Markdown. The sides and the menus keep theirs.",
            unit: "points", 8...32, byDefault: 13, folded: false),
        value(
            "console.scrollback", brief: "how many lines a terminal keeps",
            "How many lines above the screen a terminal of Saqlume's window keeps to scroll back to. More take more "
                + "memory in every terminal.",
            unit: "lines", 1_000...100_000, byDefault: 10_000, applies: .toNewOnes("terminals opened after it")),
        value(
            "console.kept_open", brief: "how many consoles stay open",
            "How many consoles of sessions Saqlume's window keeps open while others are looked at. Past that it lets "
                + "go of the one shown longest ago: its session works on, and takes a moment to come back to. An "
                + "open console takes about 100 megabytes of memory.",
            unit: "consoles", 3...30, byDefault: 10, folded: false),
        value(
            "console.history_commands", brief: "how many commands a project's history keeps",
            "How many commands typed in the terminals of a project Saqlume remembers for its history.",
            unit: "commands", 100...100_000, byDefault: 10_000,
            loses: "the earlier commands of each project's history, when that is next read"),
        value(
            "conversation.drafts_kept", brief: "how long an unsent message is kept",
            "How long a message begun in the Conversation and not sent is kept.",
            unit: "days", 1...365, byDefault: 30, loses: "the unsent messages older than that"),
        value(
            "conversation.pictures_kept", brief: "how long the pictures of messages are kept",
            "How long the pictures put into messages of the Conversation are kept on the disk, for the agent to look "
                + "at.",
            unit: "days", 1...30, byDefault: 1,
            loses: "the pictures of messages older than that; an agent that looks at one again finds none"),
    ]

    private static let pointer: [SettingSpec] = [
        value(
            "pointer.tip_wait", brief: "how soon a tooltip appears",
            "How long the pointer rests on a button or a sign of Saqlume's window before its tooltip appears.",
            unit: "milliseconds", 0...3_000, byDefault: 600, folded: false),
        value(
            "pointer.card_wait", brief: "how soon a card opens",
            "How long the pointer rests on a row before the card with its details opens.",
            unit: "milliseconds", 0...3_000, byDefault: 250),
        value(
            "pointer.card_linger", brief: "how long a card stays once the pointer left",
            "How long a card of the status bar or of the centre stays open after the pointer left it and its words: "
                + "the time to get from one to the other. A row's card at the sides follows the pointer instead.",
            unit: "milliseconds", 100...3_000, byDefault: 150),
        value(
            "pointer.tab_wait", brief: "how long something is dragged over a tab to open it",
            "How long something dragged has to be held over a tab at the side of the window for the tab to open.",
            unit: "milliseconds", 200...3_000, byDefault: 600),
    ]

    private static let limits: [SettingSpec] = [
        value(
            "limits.every", brief: "how often the logins' limits are asked for",
            "How often Saqlume asks the CLIs of Claude and Codex how much of each login's limits is used, while its "
                + "window is in sight.",
            unit: "minutes", 5...240, byDefault: 14,
            effect: { value, values in
                guard case let .integer(every) = value, case let .integer(dim)? = values.value(of: "limits.dim_after")
                else { return "" }
                return every > dim
                    ? "between two answers the limits turn dim, \(dim) minutes after one (limits.dim_after)"
                    : "the limits shown are at most \(every) minutes old while the window is in sight"
            },
            idle: { values, _ in values.limitsNotAsked }),
        value(
            "limits.on_return", brief: "how old the limits may be when the window is looked at again",
            "How old the last answer about the logins' limits has to be for Saqlume to ask anew at once when its "
                + "window comes back in sight.",
            unit: "minutes", 1...240, byDefault: 5, idle: { values, _ in values.limitsNotAsked }),
        value(
            "limits.dim_after", brief: "how old a limit is when it turns dim",
            "How long after the last answer a login's limits turn dim in the window: they may be out of date.",
            unit: "minutes", 10...10_080, byDefault: 60),
        value(
            "limits.gone_after", brief: "how old a limit is when it is no longer shown",
            "How long after the last answer a login's limits are no longer shown.",
            unit: "minutes", 60...43_200, byDefault: 1_440),
    ]

    private static let sizes: [SettingSpec] = [
        value(
            "window.font_size", brief: "the size of the text of the window",
            "The size of the ordinary text of Saqlume's window; smaller and larger text, the rows and the signs go "
                + "with it. The consoles, the Conversation, the tracker's pages and Markdown have their own, "
                + "console.font_size.",
            unit: "points", 11...18, byDefault: 13, folded: false),
        choice(
            "window.density", brief: "how close the rows and blocks of the window stand",
            "How much room is left between the rows, the blocks and the lines of lists in Saqlume's window. The size "
                + "of the text stays (window.font_size).",
            ["tight", "usual", "roomy"], byDefault: "usual"),
        value(
            "window.left_least", brief: "how narrow the left side may be",
            "The least width of the left side of Saqlume's window.", unit: "points", 160...900, byDefault: 220),
        value(
            "window.left_most", brief: "how wide the left side may be",
            "The greatest width of the left side of Saqlume's window.", unit: "points", 160...900, byDefault: 480),
        value(
            "window.right_least", brief: "how narrow the right side may be",
            "The least width of the right side of Saqlume's window. The list of changes has limits of its own.",
            unit: "points", 200...1_000, byDefault: 260),
        value(
            "window.right_most", brief: "how wide the right side may be",
            "The greatest width of the right side of Saqlume's window. The list of changes has limits of its own.",
            unit: "points", 200...1_000, byDefault: 560),
        value(
            "window.centre_least", brief: "how narrow the centre may be",
            "The least width of the centre of Saqlume's window, where consoles and pages stand. With the least widths "
                + "of the open sides it is the least width of the window, but never wider than the screen.",
            unit: "points", 320...900, byDefault: 480),
        value(
            "window.height_least", brief: "how low the window may be",
            "The least height of Saqlume's window, but never higher than the screen.",
            unit: "points", 320...900, byDefault: 480),
    ]

    private static let lists: [SettingSpec] = [
        value(
            "panel.charts_span", brief: "how far back the charts go",
            "The stretch of time the charts at the side of Saqlume's window show, up to a week. They go back no "
                + "further than the measurements are kept (\(Setting.samplesHours.key)), which a longer stretch moves "
                + "along: the charts fill up as the days pass.",
            unit: "hours", 1...168, byDefault: 1),
        value(
            "panel.changed_files", brief: "how many changed files are listed",
            "How many changed files of a project the Changes block lists before it says how many more there are.",
            unit: "files", 10...500, byDefault: 50),
        value(
            "panel.tree_rows", brief: "how many rows the file tree shows",
            "How many rows the tree of a project's files shows before it says how many more there are. Thousands of "
                + "them make the window slower.",
            unit: "rows", 50...2_000, byDefault: 200),
        value(
            "panel.commit_lines", brief: "how many lines of a commit's message are shown",
            "How many lines of a commit's message its card shows.", unit: "lines", 3...60, byDefault: 14),
        value(
            "panel.lease_rows", brief: "how many past holders a phone's card lists",
            "How many of those who had a phone before its card lists.", unit: "rows", 1...30, byDefault: 5),
        value(
            "worktrees.fresh_for", brief: "how long a quiet worktree counts as new",
            "How long after it was made a worktree with nothing in it yet counts as new, and is not called one to "
                + "clear away.",
            unit: "minutes", 10...43_200, byDefault: 60),
        value(
            "files.search_limit", brief: "how many files a search looks through",
            "How many files of a project the search in its tree looks through before it gives up. Many more make it "
                + "slower.",
            unit: "files", 1_000...500_000, byDefault: 50_000),
        value(
            "changes.text_limit", brief: "the largest file whose changes are shown",
            "How large a file may be for Saqlume to show its text and its changes. Files of tens of megabytes make the "
                + "window slower.",
            unit: "megabytes", 1...64, byDefault: 8),
        value(
            "launch.recent", brief: "how many recent starts are remembered",
            "How many of the last starts of sessions Saqlume offers to repeat.",
            unit: "starts", 1...50, byDefault: 10, loses: "the earlier of the remembered starts, at the next one"),
        value(
            "devices.start_wait", brief: "how long an emulator or a simulator may start",
            "How long an emulator or a simulator started from the window may take before Saqlume says that it did not "
                + "start.",
            unit: "seconds", 30...600, byDefault: 90, applies: .toNewOnes("starts after it")),
    ]

    private static let tracker: [SettingSpec] = [
        value(
            "routines.overdue_after", brief: "how late a routine turns yellow",
            "How late the run of a routine has to be for its row in the window to say so.",
            unit: "minutes", 1...1_440, byDefault: 5),
        value(
            "routines.overdue_alert", brief: "how late a routine stands under what needs the owner",
            "How late the run of a routine has to be for the window to count it among what needs the owner.",
            unit: "minutes", 1...1_440, byDefault: 30),
        value(
            "tracker.unsaved_after", brief: "how long the tracker is unsaved before it warns",
            "How long the tracker of a project may have changes that were not committed before the window warns of it.",
            unit: "hours", 1...720, byDefault: 24),
        value(
            "tracker.closed_shown", brief: "how long a closed task stays in the list",
            "How long a closed task still stands in the list of tasks.", unit: "hours", 1...720, byDefault: 24),
        value(
            "tracker.drafts_kept", brief: "how long an unsent entry of the tracker is kept",
            "How long what the owner began to write in the tracker and did not send is kept.",
            unit: "days", 1...365, byDefault: 30, loses: "the unsent entries older than that"),
        SettingSpec(
            key: "tracker.analytics_period", brief: "the stretch the tracker's analytics open with",
            what: "The stretch of time the analytics of the tracker show when they are opened: the last 7 days, the "
                + "last 30 days, or all.",
            unit: nil, applies: .toNewOnes("the next time they are opened"),
            kind: { _ in .choice(["7_days", "30_days", "all"]) }, byDefault: { _ in .text("30_days") }, folded: true),
        choice(
            "tracker.view_in_conversation_tasks",
            brief: "how a Conversation's tasks alone are drawn at first",
            "How the tasks at the top of a session's Conversation are drawn, with no epic nor release among them, "
                + "until the owner chooses a view there by its tabs: full, each with its stages under it; compact, "
                + "each in one line; or line, one after another in a line. A Conversation whose view the owner chose "
                + "keeps it.",
            taskViews, byDefault: "full", folded: true),
        choice(
            "tracker.view_in_conversation_epic",
            brief: "how a Conversation's tasks with an epic are drawn at first",
            "How the tasks at the top of a session's Conversation are drawn, with an epic or a release among them, "
                + "until the owner chooses a view there by its tabs: full, each with its stages under it; compact, "
                + "each in one line; or line, one after another in a line. A Conversation whose view the owner chose "
                + "keeps it.",
            taskViews, byDefault: "compact", folded: true),
        choice(
            "tracker.view_in_progress", brief: "how the tasks of In progress are drawn at first",
            "How the tasks on the tab In progress of a project's page are drawn until the owner chooses a view there "
                + "by its tabs: full, each with its stages under it; compact, each in one line; or line, one after "
                + "another in a line. A project whose view the owner chose keeps it.",
            taskViews, byDefault: "compact", folded: true),
        choice(
            "tracker.view_in_epic", brief: "how the tasks on an epic's page are drawn at first",
            "How the tasks on an epic's page are drawn until the owner chooses a view there by its tabs: full, each "
                + "with its stages under it; compact, each in one line; or line, one after another in a line. An "
                + "epic whose view the owner chose keeps it.",
            taskViews, byDefault: "compact", folded: true),
    ]

    private static let sessionsAndAgents: [SettingSpec] = [
        choice(
            "sessions.open_on", brief: "whether a session opens on its console or its Conversation",
            "What a session shows in the centre of Saqlume's window until the owner switches it: its console or its "
                + "Conversation. One they switched themselves stays as they left it.",
            ["console", "conversation"], byDefault: "console"),
        value(
            "sessions.removal_wait", brief: "how long a session may take to go",
            "How long Saqlume waits for a session the owner removes to go before it says that it did not.",
            unit: "seconds", 10...600, byDefault: 30, applies: .toNewOnes("sessions removed after it")),
        value(
            "sessions.codex_prompt_wait", brief: "how long Codex may take to show its prompt",
            "How long Saqlume waits for the prompt of a Codex it started, to type the name and the first message into "
                + "it.",
            unit: "seconds", 10...600, byDefault: 60, applies: .toNewOnes("sessions started after it")),
        value(
            "agents.asks_of_session", brief: "how many commands of one session may wait",
            "How many commands of one session may wait at a time for the owner to let Saqlume's window run them. Those "
                + "that run are not counted, nor are a session's whose commands the owner allowed.",
            unit: "commands", 1...10, byDefault: 3, idle: { $0.commandsRefused ?? $1.noCommands }),
        value(
            "agents.asks_of_all", brief: "how many commands of all sessions may wait",
            "How many commands of all sessions together may wait at a time for the owner to let Saqlume's window run "
                + "them.",
            unit: "commands", 1...40, byDefault: 12, idle: { $0.commandsRefused ?? $1.noCommands }),
        value(
            "agents.commands_kept", brief: "how many commands run for agents are kept",
            "How many of the last commands the window ran for agents it keeps, with their output.",
            unit: "commands", 20...500, byDefault: 50,
            loses: "the earlier commands run for agents and their output, at the next one"),
        value(
            "agents.pictures_kept", brief: "how many pictures of the screen are kept",
            "How many of the last pictures of the screen taken for agents Saqlume keeps.",
            unit: "pictures", 1...500, byDefault: 20,
            loses: "the earlier pictures taken for agents, at the next one"),
        value(
            Setting.pictureWait.key, brief: "how long an agent waits for the owner to allow a picture",
            "How long an agent that asks for a picture of the screen waits for the owner to allow it.",
            unit: "seconds", 30...150, byDefault: 120, applies: .toNewOnes("pictures asked for after it"),
            idle: { values, around in
                around.linux || values.value(of: "agents.take_pictures") == .text(AgentRunPolicy.ask.rawValue)
                    ? nil : "agents.take_pictures is set so that nobody is asked"
            }),
    ]
}

extension SettingValues {
    /// What the window is told of `ofWindowValues` and the shortcuts: those in
    /// force that are not the default, the other half of a pair too.
    var windowValues: [String: JSONValue] {
        (SettingCatalog.ofWindowValues + SettingCatalog.shortcuts).reduce(into: [:]) { found, spec in
            guard let value = value(of: spec.key), value != spec.byDefault(catalog.host) else { return }
            found[spec.key] = value.json
        }
    }

    fileprivate var limitsNotAsked: String? {
        value(of: "limits.check") == .flag(false) ? "limits.check is off: they are not asked for" : nil
    }

    fileprivate var commandsRefused: String? {
        value(of: "agents.run_commands") == .text(AgentRunPolicy.deny.rawValue)
            ? "agents.run_commands refuses them all" : nil
    }
}

extension SettingSurroundings {
    fileprivate var noCommands: String? { linux ? "on Linux saqlume runs no commands for sessions" : nil }
}
