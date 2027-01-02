/// The settings the helper kept in `settings.json` before the settings file
/// (task 559): what each is, for a session that looks for one by its words.
extension SettingCatalog {
    static let sleep: [SettingSpec] = [
        SettingSpec(
            key: "sleep.prevent",
            brief: "when the computer is kept from sleeping",
            what: "When Saqlume keeps this computer from going to sleep: agents_only while an agent works, always, "
                + "or off to let it sleep. It never wakes a sleeping computer.",
            unit: nil, applies: .atOnce,
            kind: { _ in .choice(SleepMode.allCases.map(\.rawValue)) },
            byDefault: { _ in .text(SleepMode.agentsOnly.rawValue) }),
        SettingSpec(
            key: "sleep.with_lid_closed",
            brief: "whether it stays awake with its lid shut",
            what: "Whether the computer stays awake with its lid shut too, while sleep.prevent holds it awake. It "
                + "warms up in a bag and drains the battery, so Saqlume lets go when it is hot, when the charge is "
                + "low, or when sleep.lid_limit runs out.",
            unit: nil, applies: .atOnce,
            kind: { _ in .flag }, byDefault: { _ in .flag(false) },
            idle: { values, around in around.noLid ?? values.sleepAllowed }),
        SettingSpec(
            key: "sleep.lid_limit",
            brief: "how long it is held awake with its lid shut",
            what: "How long the computer is held awake with its lid shut before it may sleep, with "
                + "sleep.with_lid_closed on. 0 is no limit.",
            unit: "minutes", applies: .atOnce,
            kind: { _ in .integer(0...10_080) },
            byDefault: { _ in .integer(Int(Settings.defaultLidHoldTimeLimitSeconds) / 60) },
            idle: { values, around in
                around.noLid ?? values.sleepAllowed ?? values.lidLetGo
            }),
    ]

    static let general: [SettingSpec] = [
        SettingSpec(
            key: "runs.when_owner_returns",
            brief: "what a run for the owner's absence does at their return",
            what: "What a routine's run meant for the owner's absence does once they are back at the computer: go_on "
                + "at full speed, lower runs slower and gives way to them, pause stops until they leave, ask shows a "
                + "notification with buttons.",
            unit: nil, applies: .atOnce,
            kind: { _ in .choice(AwayReturn.allCases.map(\.rawValue)) },
            byDefault: { _ in .text(AwayReturn.lower.rawValue) }),
        SettingSpec(
            key: "sessions.go_on_after_errors",
            brief: "whether a session an error stopped goes on by itself",
            what: "Whether a session whose turn an error ended goes on by itself once the error is over: the usage "
                + "limit reset, the connection is back, the server has room, or it was put under another login. "
                + "Saqlume types into it, in its own name, to go on from where it stopped. Off, those waiting so "
                + "call the owner at once; on, errors from before are left alone.",
            unit: nil, applies: .atOnce,
            kind: { _ in .flag }, byDefault: { _ in .flag(true) }),
        SettingSpec(
            key: "telegram.on",
            brief: "whether alerts go to the owner's Telegram",
            what: "Whether Saqlume sends its alerts to the owner's Telegram and answers its bot there. It needs a bot "
                + "token and a linked chat, which only the owner gives, in Saqlume's Settings, Telegram.",
            unit: nil, applies: .atOnce,
            kind: { _ in .flag }, byDefault: { _ in .flag(false) },
            idle: { values, around in
                values.value(of: "telegram.on") == .flag(true) && !around.chatLinked
                    ? "no chat is linked yet: the owner links one in Saqlume's Settings, Telegram" : nil
            }),
        SettingSpec(
            key: "telegram.repeat_every",
            brief: "how often Telegram repeats an alert",
            what: "How often Telegram repeats an alert while its trouble lasts. 0 never repeats it; a new alert and "
                + "the end of one are always sent.",
            unit: "minutes", applies: .atOnce,
            kind: { _ in .integer(0...1_440) },
            byDefault: { _ in .integer(Int(Settings.defaultTelegramUpdateSeconds) / 60) },
            idle: { values, _ in
                values.value(of: "telegram.on") == .flag(false) ? "telegram.on is off" : nil
            }),
        SettingSpec(
            key: "updates.check",
            brief: "whether a newer release of Saqlume is looked for",
            what: "Whether Saqlume asks GitHub for a newer release of itself. It installs nothing on its own.",
            unit: nil, applies: .atOnce,
            kind: { _ in .flag }, byDefault: { _ in .flag(false) }),
        SettingSpec(
            key: "app.language",
            brief: "the language of Saqlume's window",
            what: "The language of Saqlume's window, notifications and Telegram messages; system follows the "
                + "computer's.",
            unit: nil, applies: .atOnce,
            kind: { _ in .choice(AppLanguage.allCases.map(\.rawValue)) },
            byDefault: { _ in .text(AppLanguage.system.rawValue) }),
        SettingSpec(
            key: "app.theme",
            brief: "light or dark theme of Saqlume's window",
            what: "The theme of Saqlume's window, light or dark; system follows the computer's.",
            unit: nil, applies: .atOnce,
            kind: { _ in .choice(AppTheme.allCases.map(\.rawValue)) },
            byDefault: { _ in .text(AppTheme.system.rawValue) }),
        SettingSpec(
            key: "processes.rows",
            brief: "how many programs the Processes block lists",
            what: "How many programs the Processes block of Saqlume's window lists: those that load the computer "
                + "most.",
            unit: "programs", applies: .atOnce,
            kind: { _ in .integer(1...Settings.maximumCompactProcessRows) },
            byDefault: { _ in .integer(Settings.defaultCompactProcessRows) }),
    ]

    /// What limits the agents themselves. The helper keeps these with its
    /// state: a line of the file, which any session can write, only proposes.
    static let ofTheOwner: [SettingSpec] = [
        SettingSpec(
            key: HelperSettings.deferTasks,
            brief: "on what a session defers tracker tasks or lifts a wait",
            what: "On what a session defers a task of the tracker, puts a deferred one back into the plan and "
                + "lifts a task's wait on others (set_task): itself, by its own decision with the reason in the "
                + "task's feed; word, on the "
                + "owner's words it quotes; order, on a line of task numbers and the order alone, typed into "
                + "its console. The owner's own buttons work at any.",
            unit: nil, applies: .atOnce, lock: .owner(place: "Deferred and waiting tasks"),
            kind: { _ in .choice(TrackerDeferPolicy.allCases.map(\.rawValue)) },
            byDefault: { _ in .text(TrackerDeferPolicy.itself.rawValue) },
            effect: { value, _ in
                switch value {
                case .text(TrackerDeferPolicy.word.rawValue):
                    "a session defers a task, puts it back and lifts its wait only on the owner's words about it, "
                        + "which it quotes"
                case .text(TrackerDeferPolicy.order.rawValue):
                    "a session defers a task, puts it back and lifts its wait only on a plain order typed into "
                        + "its console, as «#12 defer»"
                default: "a session defers tasks, puts them back and lifts their waits by itself, saying why in the feed"
                }
            }),
        SettingSpec(
            key: "agents.run_commands",
            brief: "whether agents run commands as Saqlume's window",
            what: "Whether an agent may have Saqlume's window run a command as itself (run_in_app): ask the owner "
                + "once for each session, allow or deny for all.",
            unit: nil, applies: .atOnce, lock: .owner(place: "Agent requests"),
            kind: { _ in .choice(AgentRunPolicy.allCases.map(\.rawValue)) },
            byDefault: { _ in .text(AgentRunPolicy.ask.rawValue) },
            effect: { value, _ in
                switch value {
                case .text(AgentRunPolicy.allow.rawValue):
                    "every session of the owner's has the window run its commands, and they are not asked"
                case .text(AgentRunPolicy.deny.rawValue): "every session is refused"
                default: "the owner is asked about each session, but for those they have answered"
                }
            },
            idle: { _, around in around.linux ? "on Linux saqlume runs no commands for sessions" : nil }),
        SettingSpec(
            key: "agents.take_pictures",
            brief: "whether agents take pictures of the screen",
            what: "Whether an agent may take pictures of Saqlume's window and the screen (capture_screen): ask the "
                + "owner once for each session, allow or deny for all.",
            unit: nil, applies: .atOnce, lock: .owner(place: "Agent requests"),
            kind: { _ in .choice(AgentRunPolicy.allCases.map(\.rawValue)) },
            byDefault: { _ in .text(AgentRunPolicy.ask.rawValue) },
            effect: { value, _ in
                switch value {
                case .text(AgentRunPolicy.allow.rawValue):
                    "every session of the owner's takes pictures, and they are not asked"
                case .text(AgentRunPolicy.deny.rawValue): "every session is refused"
                default: "the owner is asked about each session, but for those they have allowed"
                }
            }),
        SettingSpec(
            key: "agents.watch",
            brief: "whether Saqlume watches the agents at all",
            what: "Whether Saqlume watches the agents and the computer at all. Off, it knows no session, and nothing "
                + "that needs one works.",
            unit: nil, applies: .atOnce, lock: .owner(place: "Monitoring", onlyThere: .flag(true)),
            kind: { _ in .flag }, byDefault: { _ in .flag(true) }),
        SettingSpec(
            key: HelperSettings.armDelay,
            brief: "how long a new plaque's buttons take no press",
            what: "How long the buttons of a plaque Saqlume asks the owner on take no press after it appears, so "
                + "that a click meant for what stood there answers nothing.",
            unit: "milliseconds", applies: .atOnce, lock: .owner(place: nil),
            kind: { _ in .integer(Settings.consentArmMilliseconds) },
            byDefault: { _ in .integer(Settings.defaultConsentArmMilliseconds) }),
    ]

    /// A setting for each rule of the incidents.
    static let incidents: [SettingSpec] = DefaultRules.all.filter(\.isEnabled).map { rule in
        let grades = rule.sensitivities.map(\.rawValue)
        let alike = rule.gradesAlike
        return SettingSpec(
            key: incidentKey(rule.id),
            brief: "alert: " + (ruleBriefs[rule.id] ?? rule.id),
            what: "How readily Saqlume raises an alert: " + (ruleWords[rule.id] ?? "") + (alike
                ? " low, medium and high act alike; off turns it off."
                : " off never does, and each grade up speaks sooner.")
                + (rule.numbers.isEmpty
                    ? "" : " The owner may name numbers of their own over a grade, in the settings under this key. Choosing "
                        + "a grade takes them back, so set it first; off keeps them."),
            unit: nil, applies: .atOnce,
            kind: { _ in .choice(grades) },
            byDefault: { _ in .text(RuleSensitivity.medium.rawValue) },
            alike: alike ? RuleSensitivity.allCases.filter { $0 != .off }.map { .text($0.rawValue) } : [],
            idle: { values, around in idle(rule.id, values, around) })
    }

    static func incidentKey(_ rule: String) -> String { "incidents.\(rule)" }

    /// The same in a few words, after «alert:».
    static let ruleBriefs: [String: String] = [
        "host_cpu_sustained": "the processor is busy for minutes",
        "memory_pressure": "memory runs short",
        "swap_growth": "swap grows fast",
        "thermal_pressure": "the computer is hot",
        "process_burst": "new processes keep appearing",
        "identical_descendants": "an agent runs many processes of one name",
        "suspected_agent_loop": "an agent seems to be in a loop",
        "forgotten_descendant": "an agent's process was left behind",
        "stuck_process": "a process keeps a core busy",
        "low_disk_space": "the disk is filling up",
        "pty_pool_low": "terminals run out",
        "lid_hold_ending": "a shut lid is about to be let go",
        "network_gone": "there was no network",
        "lid_hold_broken": "the computer slept with its held lid shut",
        "lid_hold_at_risk": "the charger went in with the lid shut",
        "helper_stalled": "Saqlume's helper stopped answering",
        "battery_low": "the battery is low",
        "low_power_mode": "Low Power Mode is on",
        "limit_low": "a limit of Claude or Codex runs out",
    ]

    /// What each rule notices, after «an alert:».
    static let ruleWords: [String: String] = [
        "host_cpu_sustained": "the whole computer's processor stays busy for minutes, not a spike.",
        "memory_pressure": "the system says it is short of memory.",
        "swap_growth": "swap grows fast while memory is already short.",
        "thermal_pressure": "the computer is hot and slows itself down.",
        "process_burst": "new processes keep appearing without a stop.",
        "identical_descendants": "one agent runs a crowd of processes of one name, as many heavy runs at once or a loop do.",
        "suspected_agent_loop": "an agent burns processor and reports no progress, as in a loop.",
        "forgotten_descendant": "a process an agent started goes on with nobody waiting for it.",
        "stuck_process": "a process holds a share of a processor without a break.",
        "low_disk_space": "the disk is filling up.",
        "pty_pool_low": "the computer is running out of pseudo-terminals, and no new terminal would open.",
        "lid_hold_ending": "the hold on a shut lid is about to end, by charge, heat or time, or has ended.",
        "network_gone": "no address could be looked up while agents worked; said once the network is back.",
        "lid_hold_broken": "the computer slept while its shut lid was held.",
        "lid_hold_at_risk": "the charger went in with the lid shut, and the Mac will sleep in about a minute.",
        "helper_stalled": "Saqlume's own helper stopped answering for a while.",
        "battery_low": "the charge is low while the computer runs on its battery.",
        "low_power_mode": "macOS went into Low Power Mode, which slows every agent.",
        "limit_low": "a login's limit of Claude or Codex is nearly used up, is used up or has reset.",
    ]
}

extension SettingValues {
    /// Why a setting of the lid does nothing.
    var lidLetGo: String? {
        value(of: "sleep.with_lid_closed") == .flag(false) ? "sleep.with_lid_closed is off" : nil
    }

    var sleepAllowed: String? {
        value(of: "sleep.prevent") == .text(SleepMode.off.rawValue) ? "sleep.prevent is off" : nil
    }
}

extension SettingSurroundings {
    var noLid: String? { hasLid ? nil : "this computer has no lid" }
}
