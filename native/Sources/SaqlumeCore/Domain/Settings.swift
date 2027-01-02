import Foundation

enum SleepMode: String, Codable, Equatable, Sendable, CaseIterable {
    case agentsOnly = "agents_only"
    case always
    case off
}

/// What the window does when an agent asks it to run a command.
///
/// The helper carries it and never applies it: the answer «for this session»
/// lives in the window, beside the plaque that asks, so the window is where the
/// policy is read. See `docs/records/2026-10-19-agent-capabilities-design.md`.
enum AgentRunPolicy: String, Codable, Equatable, Sendable, CaseIterable {
    /// Ask the owner, once for each session.
    case ask
    /// He answered «allow» and told it to remember, for every session.
    case allow
    /// He answered «deny» and told it to remember, for every session.
    case deny
}

/// On what a session defers a task of the tracker, puts a deferred one back
/// into the plan (task 665) and lifts a task's wait on others (task 668). The
/// owner's own presses go by none of it.
enum TrackerDeferPolicy: String, Codable, Equatable, Sendable, CaseIterable {
    /// The session decides, and says why in the task's feed.
    case itself
    /// On the owner's words, in plain language, which the session quotes.
    case word
    /// On a line of task numbers and words of the move alone, typed into the
    /// session's console.
    case order
}

/// One session the owner made Saqlume's, by the key it is known by, and when
/// a row of it was last seen.
///
/// The key is `job:<eight hex digits>` for a background job of Claude Code and
/// `session:<id>` for any other session. The moment lets a session that is gone
/// for a while — a helper restarted, monitoring off, the Mac asleep — stay
/// the owner's, and one that is gone for good leave the list. See
/// `docs/records/2026-10-19-own-sessions-design.md`.
struct OwnSessionEntry: Codable, Equatable, Sendable {
    let key: String
    var seenAt: Date

    init(key: String, seenAt: Date) {
        self.key = key
        self.seenAt = seenAt
    }
}

/// One block of the compact panel, as the owner arranged it: what it is and
/// whether he wants to see it.
///
/// The identifier is carried as written rather than as a case of an enumeration.
/// The helper has nothing to do with it — nothing it writes has blocks — and a
/// reader that only kept the blocks it could name would quietly undo an
/// arrangement made in a later build, because settings travel back whole.
struct CompactBlockChoice: Codable, Equatable, Sendable {
    let id: String
    let shown: Bool
    let charts: CompactChartChoice?

    init(id: String, shown: Bool, charts: CompactChartChoice? = nil) {
        self.id = id
        self.shown = shown
        self.charts = charts
    }
}

/// The helper carries chart names without interpreting their UI meaning.
struct CompactChartChoice: Codable, Equatable, Sendable {
    let left: String?
    let right: String?

    private enum CodingKeys: String, CodingKey { case left, right }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(left, forKey: .left)
        try container.encode(right, forKey: .right)
    }
}

/// A section the owner made inside one folder of his sessions, by his word of
/// 2026-10-12: «внутри одной папки уже можно создать свой пользовательский
/// раздел. переносить сессии туда можно только внутри папки».
///
/// The helper keeps it and checks one thing about it — that a session is
/// moved only into a section of its own folder. What it is called and where it
/// is drawn are the panel's. See
/// `docs/records/2026-10-12-sections-in-the-agents-block-design.md`.
struct AgentSectionChoice: Codable, Equatable, Sendable {
    /// Given by the window that made it rather than by the helper, so that
    /// making it twice is making it once.
    let id: String

    /// The folder it belongs to, as the snapshot writes a session's: `~/…`.
    let folder: String

    let name: String
}

/// The colour the owner chose for a section of the agents block, by the
/// name the panel folds and orders it under. See
/// `docs/records/2026-10-21-section-colours-design.md`.
///
/// The colour is a key of the panel's set (`red`, `sea`, …) rather than
/// a colour: the theme picks the shade, and his choice outlives a new one.
/// Since task 565 the settings file keeps them (`SectionColours`), and these
/// are what the panel is told of it; the state has a copy for an earlier
/// version to find.
struct SectionColourEntry: Codable, Equatable, Sendable {
    let name: String
    let colour: String
}

/// An entry as a settings file may hold it. Before a section was grey until
/// the owner picked, the panel gave sections at the top colours of its own
/// and marked his with `byOwner`; the panel's are not read.
private struct StoredSectionColour: Decodable {
    let name: String
    let colour: String
    let byOwner: Bool?
}

/// Why the helper would not change the owner's sections as asked.
enum AgentSectionRefusal: Error, Equatable, Sendable {
    /// No section of his has that id: it was deleted meanwhile.
    case unknownSection
    /// The section belongs to another folder than the session, or than the
    /// section of that id already does.
    case anotherFolder
    /// The session is in no snapshot, so its folder cannot be told.
    case unknownSession
    /// As many sections as `Settings.maximumAgentSections` already.
    case full
}

/// How the panel is painted.
///
/// The helper stores it and never reads it: nothing it writes has a colour. It
/// lives here rather than in the application's own defaults because there are two
/// windows on two engines, and the helper publishing one snapshot to both is what
/// keeps them from being painted differently.
enum AppTheme: String, Codable, Equatable, Sendable, CaseIterable {
    case system
    case light
    case dark
}

/// The owner's choices and the helper's state in one view. A setting in it is
/// written by `HelperSettings` alone, out of the settings desk; the state is
/// written by the helper's own routes.
struct Settings: Codable, Equatable, Sendable {
    var sleepMode: SleepMode

    /// Whether a closed lid should also be held awake, not only an idle Mac.
    ///
    /// Its own consent rather than a wider reading of `sleepMode`, because the
    /// cost of being wrong is a different cost. Not sleeping with the lid up is
    /// a screen left burning; not sleeping with it shut is a Mac warming up in
    /// a bag and draining to nothing. A switch flipped under the first promise
    /// never agreed to the second.
    ///
    /// Subordinate to the mode: with `sleepMode` off there is nothing for it to
    /// be subordinate to, and the panel does not offer it.
    var lidHoldEnabled: Bool

    /// How long a shut lid may be held, in seconds. Zero is no limit.
    ///
    /// A settable number rather than a constant, unlike the heat and charge
    /// thresholds beside it: what those should be is a question about the
    /// machine, and what this should be is a question about the owner's day.
    var lidHoldTimeLimitSeconds: TimeInterval

    var monitoringEnabled: Bool
    var telegramEnabled: Bool
    var updateChecksEnabled: Bool

    /// Whether a session whose turn an error ended goes on by itself once the
    /// error is over (task 642).
    var goesOnAfterErrors: Bool

    /// What language Saqlume writes in.
    ///
    /// A setting of the application rather than of the notifications alone: the
    /// panel and Telegram speak to one person, and a build where the alert is
    /// Russian and the panel is English would only look broken.
    var language: AppLanguage

    /// What the panel is painted with. See `AppTheme`.
    var theme: AppTheme

    /// How long a held condition waits before it repeats itself in Telegram.
    ///
    /// Only a repeat waits: an incident opening, escalating or ending is an event
    /// rather than a repetition, and those are announced whatever this says. Zero
    /// means the owner wants no repeats at all.
    ///
    /// One number rather than one per rule: all ten rules were declared with the
    /// same cooldown, and a control each would offer a distinction that never
    /// existed. A rule's own `cooldown` stays the source of this default and stops
    /// being the authority.
    var telegramUpdateSeconds: TimeInterval

    /// Which blocks the compact panel shows, in the order it shows them.
    ///
    /// `nil` is the owner never having chosen, and then the panel stands as the
    /// code arranges it. An empty list is a different sentence: he hid every
    /// block there is.
    ///
    /// A block this build knows and this list does not name is shown last rather
    /// than hidden — otherwise a block added by a later build would never appear
    /// on its own, and silence reads as «there is no such thing». That reading
    /// belongs to the panel; here the list is only carried.
    private(set) var compactBlocks: [CompactBlockChoice]?

    /// The sessions the owner told the panel to stop watching, by identifier.
    ///
    /// Stored with the other choices because both windows have to agree on it and
    /// it has to outlive a helper restart. Written here by the helper itself on
    /// `set_session_tracking`, never by a window sending settings whole: the
    /// compact panel is where he mutes, and a second window writing this object
    /// would race the first for every other field in it.
    private(set) var mutedSessions: [String]

    /// When each of [mutedSessions] was silenced, by identifier: the panel says
    /// how long a row has gone unwatched, by the owner's word of 2026-10-24,
    /// «у неотслеживаемой - время, сколько она не отслеживается. т.е. время -
    /// это всегда время после смены состояния».
    ///
    /// Beside the list rather than in it, so a settings file of either shape
    /// reads in either build. A silence older than this field has no time and
    /// the panel says none; one carried to another row of its conversation
    /// keeps its own.
    private(set) var mutedSince: [String: Date]

    /// The programs the owner watches whatever they are doing, by the name the
    /// panel shows them under.
    ///
    /// By name rather than by process: what he watches is the program, and it
    /// outlives every process of it — the pin has to survive a restart of the
    /// thing pinned, and a pid does not. The cost is named where it lands: eight
    /// processes of one name are eight rows.
    ///
    /// Written by the helper on `set_process_pin`, like the muted sessions above
    /// and for the same reason.
    private(set) var pinnedPrograms: [String]

    /// How readily each rule opens an incident, by rule identifier.
    ///
    /// Only rules the owner has moved appear here; a rule he has never touched is
    /// absent and ships as it shipped. Identifiers this build does not recognise are
    /// kept rather than dropped: settings travel back whole through
    /// `update_settings`, and a panel that pruned what it did not understand would
    /// silently switch a rule from a later build back on.
    var ruleSensitivities: [String: RuleSensitivity]

    /// The parts of the compact panel the owner has folded away, by name.
    ///
    /// Not blocks: a block he does not want is hidden in `compactBlocks`, and this
    /// is the milder thing next to it — a run of rows or a row of charts he wants
    /// kept and wants out of the way. Absent and empty are one answer here, unlike
    /// the blocks: nothing is folded until he folds it.
    ///
    /// Written by the helper on `set_panel_fold`, like the muted sessions and the
    /// pins above: he folds from the panel, and a window sending the whole
    /// settings object back would race it. Names this build cannot place are kept
    /// for the same reason they are kept everywhere else here — a later panel's
    /// fold is not this helper's business to forget.
    private(set) var compactFolded: [String]

    /// The emulators the owner pinned to the Devices block, by AVD name: a
    /// closed one keeps its row there, to be started from it, by his word of
    /// 2026-11-06 — «эмуляторы и симуляторы можно сохранять в списке и после
    /// закрытия … но не по умолчанию - пусть там будет кнопка-булавка».
    /// The iOS simulators stand here by their UDIDs.
    ///
    /// A name no AVD has any more is kept, like a pinned program that is not
    /// on the machine: the panel draws only what it can start. Written by the
    /// helper on `set_device_pin`, like the folds above and for their reason.
    private(set) var pinnedDevices: [String]

    /// The folders of his sessions the owner pinned as sections of the agents
    /// block, in the form the snapshot writes a folder: such a folder keeps
    /// its heading with one session in it or none, by his word of
    /// 2026-11-20 — «нужно сделать возможность зафиксировать раздел проекта,
    /// даже когда в нём одна сессия или даже нет сессий».
    ///
    /// Paths rather than the names the folds go by: a section with no
    /// session in it has nothing else to say where it is. Written by the
    /// helper on `set_folder_pin`, like the device pins above and for their
    /// reason.
    private(set) var pinnedFolders: [String]

    /// How many programs the panel's list of processes shows.
    ///
    /// The one number here that costs the machine something: a row is a program
    /// named, and naming costs a read of another process's arguments. So the
    /// choice is stored rather than guessed, and it is stored here because the
    /// helper composes the list — which pin is missing and how many were left
    /// out can only be said by whoever chose the rows.
    ///
    /// A setting (`processes.rows`), unlike the muted sessions, the
    /// pins and the folds above, and for the same reason: he chooses from the
    /// panel, and a window sending the whole settings object back would race it.
    /// Which numbers he is offered is the panel's business; what is defended
    /// here is only that the number is a number the machine can afford.
    var compactProcessRows: Int

    /// How long the buttons of a plaque take no press after it appears, in
    /// milliseconds: a click meant for what stood there must not answer it.
    /// The setting `consent.arm_delay`, under the owner's lock.
    var consentArmMilliseconds: Int

    /// The sections the owner made inside the folders of his sessions, in the
    /// order he made them.
    ///
    /// This and the two below are written by the helper on its own three
    /// routes and by nothing else — not even by `update_settings`, which takes
    /// them from what the helper already has (`keepingAgentSections(of:)`).
    /// The others of this family are carried back whole by the window that
    /// sends the settings, and a window a cycle behind would put a session the
    /// owner had just moved back where it was.
    private(set) var agentSections: [AgentSectionChoice]

    /// Which of his sections each session stands in, by session id. A session
    /// in none is absent. Forgotten once the session is gone — see
    /// `forgettingSections(ofSessionsGone:)`.
    private(set) var sessionSections: [String: String]

    /// The sections he stood in an order of his own, by the names the panel
    /// keeps them under; read by the panel alone.
    private(set) var sectionOrder: [String]

    /// The colour of each section the owner gave one, in the order he
    /// picked them; read by the panel alone. A name has one entry at most.
    private(set) var sectionColours: [SectionColourEntry]

    /// Whether an agent's picture of the window is taken, waits for the
    /// owner, or is refused.
    ///
    /// A picture of the window is a read of what it shows, console and all.
    /// The three answers of the run policy, asking by default, by the owner's
    /// word of 2026-10-19: «снимки окна перенесём на стандартные три варианта
    /// без разрешения по умолчанию». Unlike the run policy the helper applies
    /// «never» itself, before the window hears of the request.
    var agentCapturePolicy: AgentRunPolicy

    /// Whether an agent's command runs, waits for the owner, or is refused.
    /// See `AgentRunPolicy`.
    var agentRunPolicy: AgentRunPolicy

    /// On what a session defers a task, puts it back into the plan and lifts
    /// its wait. See `TrackerDeferPolicy`.
    var deferPolicy: TrackerDeferPolicy

    /// What a run for while the owner is away does once the owner is back
    /// (task 152); a periodic task's own `on_return` goes before it.
    var awayReturn: AwayReturn

    /// The sessions the owner made Saqlume's, and the ones Saqlume launched.
    /// Written by the helper alone — see `keepingOwnSessions(of:)`.
    var ownSessions: [OwnSessionEntry]

    init(
        sleepMode: SleepMode,
        lidHoldEnabled: Bool = false,
        lidHoldTimeLimitSeconds: TimeInterval = Settings.defaultLidHoldTimeLimitSeconds,
        monitoringEnabled: Bool = true,
        telegramEnabled: Bool = false,
        updateChecksEnabled: Bool = false,
        goesOnAfterErrors: Bool = true,
        language: AppLanguage = .system,
        theme: AppTheme = .system,
        telegramUpdateSeconds: TimeInterval = Settings.defaultTelegramUpdateSeconds,
        compactBlocks: [CompactBlockChoice]? = nil,
        mutedSessions: [String] = [],
        mutedSince: [String: Date] = [:],
        pinnedPrograms: [String] = [],
        ruleSensitivities: [String: RuleSensitivity] = [:],
        compactFolded: [String] = [],
        pinnedDevices: [String] = [],
        pinnedFolders: [String] = [],
        compactProcessRows: Int = Settings.defaultCompactProcessRows,
        consentArmMilliseconds: Int = Settings.defaultConsentArmMilliseconds,
        agentSections: [AgentSectionChoice] = [],
        sessionSections: [String: String] = [:],
        sectionOrder: [String] = [],
        sectionColours: [SectionColourEntry] = [],
        agentCapturePolicy: AgentRunPolicy = .ask,
        agentRunPolicy: AgentRunPolicy = .ask,
        deferPolicy: TrackerDeferPolicy = .itself,
        awayReturn: AwayReturn = .lower,
        ownSessions: [OwnSessionEntry] = []
    ) {
        self.sleepMode = sleepMode
        self.lidHoldEnabled = lidHoldEnabled
        // Negative is not a shorter budget, it is nonsense; clamped where the
        // repeat interval is clamped, so one reading of the number exists.
        self.lidHoldTimeLimitSeconds = max(lidHoldTimeLimitSeconds, 0)
        self.monitoringEnabled = monitoringEnabled
        self.telegramEnabled = telegramEnabled
        self.updateChecksEnabled = updateChecksEnabled
        self.goesOnAfterErrors = goesOnAfterErrors
        self.language = language
        self.theme = theme
        // Negative is not a shorter wait, it is nonsense: clamped where the rule's
        // own cooldown is clamped, so one reading of the number exists.
        self.telegramUpdateSeconds = max(telegramUpdateSeconds, 0)
        self.compactBlocks = compactBlocks
        self.mutedSessions = mutedSessions
        self.mutedSince = mutedSince.filter { mutedSessions.contains($0.key) }
        self.pinnedPrograms = pinnedPrograms
        self.ruleSensitivities = ruleSensitivities
        self.compactFolded = compactFolded
        self.pinnedDevices = pinnedDevices
        self.pinnedFolders = pinnedFolders
        // A list of none is not a shorter list, it is a block with nothing
        // in it, and a list of five hundred is a panel that reaches past the
        // screen while naming five hundred processes every five seconds.
        // Clamped here so one reading of the bound exists, the way the two
        // intervals above are clamped.
        self.compactProcessRows = min(
            max(compactProcessRows, 1),
            Settings.maximumCompactProcessRows
        )
        self.consentArmMilliseconds = Settings.armDelay(consentArmMilliseconds)
        self.agentSections = agentSections
        self.sessionSections = sessionSections
        self.sectionOrder = sectionOrder
        self.sectionColours = sectionColours
        self.agentCapturePolicy = agentCapturePolicy
        self.agentRunPolicy = agentRunPolicy
        self.deferPolicy = deferPolicy
        self.awayReturn = awayReturn
        self.ownSessions = ownSessions
    }

    /// What the rules were all declared with, and therefore what the owner had
    /// before he was given a choice.
    static let defaultTelegramUpdateSeconds: TimeInterval = 900

    /// A night. The lid hold exists for the owner who shut his Mac and walked
    /// away while an agent worked, and a night is the commonest shape of that,
    /// so a shorter default would break the case the whole thing was built for.
    /// What guards the hours before morning is the charge, which by then has
    /// long since had its say.
    static let defaultLidHoldTimeLimitSeconds: TimeInterval = 8 * 3_600

    /// How long the list of processes is until the owner says otherwise.
    ///
    /// Five by his word (2026-09-22), after seven: the question is «who is
    /// eating the machine», and its answer is at the top of the list — the rows
    /// under it were paid for in room the blocks below had to give up. He can
    /// have seven or ten back when he is looking for something rather than
    /// glancing, which is what `set_process_rows` is for.
    static let defaultCompactProcessRows = 5

    /// The longest list the helper will compose, whatever it is asked for.
    ///
    /// Not a panel limit but a machine one: every row is a process named, and
    /// naming reads another process's arguments. Far above the twenty the
    /// panel offers, so it is a guard against a caller that has lost track of itself
    /// rather than a choice about the list.
    static let maximumCompactProcessRows = 50

    /// Long enough for a click on its way to land and be told from an answer.
    static let defaultConsentArmMilliseconds = 700

    /// Shorter guards nothing, longer reads as a broken button.
    static let consentArmMilliseconds = 300...5_000

    /// Outside its bounds a delay is no word of the owner's: the default.
    private static func armDelay(_ milliseconds: Int?) -> Int {
        guard let milliseconds, consentArmMilliseconds.contains(milliseconds) else {
            return defaultConsentArmMilliseconds
        }
        return milliseconds
    }

    /// The most sections of his own the helper keeps. Far above what a panel
    /// 620 points tall can show; what it guards is the settings file, which
    /// is read back only while it stays small (`LiveHelperDaemon.maximumSettingsBytes`).
    static let maximumAgentSections = 64

    /// The same settings with every session that is at work again watched again.
    ///
    /// The owner stops watching a session to silence one thing he is not going to
    /// answer now. The moment that session is working again the silence has done
    /// its work: whatever it asks next is a new question, and he asked to hear of
    /// each. So what he keeps is a choice about an episode rather than about a
    /// session, and it ends with the episode. Sessions that ended rather than
    /// went back to work leave the list by the same door, which is the only thing
    /// that ever took a dead identifier out of it.
    ///
    /// Work rather than the end of the wait, by the owner's word of 2026-09-14 —
    /// «when you work with an unwatched session it moves to the watched ones» —
    /// and because the end of a wait is a thing that happens between two cycles
    /// while work is a thing that can be seen in one. Three of his six silences
    /// were on sessions that had never waited at all: one idled as a held
    /// background job, three had no word of their own and were only ever guessed
    /// at. None of them could leave a wait, so none of them could ever be heard
    /// from again.
    func watchingAgain(sessionsAtWorkAgain working: Set<String>) -> Settings {
        guard mutedSessions.contains(where: working.contains) else { return self }
        var settings = self
        for sessionID in mutedSessions where working.contains(sessionID) {
            settings = settings.withSession(sessionID, muted: false)
        }
        return settings
    }

    /// The same settings with one session moved in or out of the muted list.
    /// Once, in order, and nothing else touched. Moved in, it is silenced
    /// [since], or at no time anyone knows; a session silenced already keeps
    /// its own time.
    ///
    /// Every rebuilder here is a copy with one thing moved, not a list of every
    /// field: a list is written once and loses the field added after it.
    func withSession(_ sessionID: String, muted: Bool, since: Date? = nil) -> Settings {
        var settings = self
        if muted {
            if !mutedSessions.contains(sessionID) {
                settings.mutedSessions.append(sessionID)
                settings.mutedSince[sessionID] = since
            }
        } else {
            settings.mutedSessions.removeAll { $0 == sessionID }
            settings.mutedSince[sessionID] = nil
        }
        return settings
    }

    /// The same settings with one program pinned or let go. Once, in order, and
    /// nothing else touched — the twin of [withSession].
    func withProgram(_ programName: String, pinned: Bool) -> Settings {
        var settings = self
        if pinned {
            if !pinnedPrograms.contains(programName) { settings.pinnedPrograms.append(programName) }
        } else {
            settings.pinnedPrograms.removeAll { $0 == programName }
        }
        return settings
    }

    /// The same settings with one part of the panel folded or opened again.
    /// Once, in order, and nothing else touched — the third of this family,
    /// after `withSession` and `withProgram`.
    func withFold(_ name: String, folded: Bool) -> Settings {
        var settings = self
        if folded {
            if !compactFolded.contains(name) { settings.compactFolded.append(name) }
        } else {
            settings.compactFolded.removeAll { $0 == name }
        }
        return settings
    }

    /// The same settings with one device pinned or let go. Once, in order, and
    /// nothing else touched — the twin of `withFold`.
    func withDevice(_ device: String, pinned: Bool) -> Settings {
        var settings = self
        if pinned {
            if !pinnedDevices.contains(device) { settings.pinnedDevices.append(device) }
        } else {
            settings.pinnedDevices.removeAll { $0 == device }
        }
        return settings
    }

    /// The same settings with one folder pinned as a section or let go. Once,
    /// in order, and nothing else touched — the twin of `withDevice`.
    func withFolder(_ folder: String, pinned: Bool) -> Settings {
        var settings = self
        if pinned {
            if !pinnedFolders.contains(folder) { settings.pinnedFolders.append(folder) }
        } else {
            settings.pinnedFolders.removeAll { $0 == folder }
        }
        return settings
    }

    /// The same settings with one of the owner's sections made, or renamed when
    /// it is there already. Made twice is made once.
    ///
    /// A section stays in the folder it was made for: an id that is already
    /// a section of another folder is refused rather than moved, because every
    /// session in it would then stand in a folder it does not work in.
    func withAgentSection(_ section: AgentSectionChoice) throws -> Settings {
        var settings = self
        if let at = agentSections.firstIndex(where: { $0.id == section.id }) {
            guard agentSections[at].folder == section.folder else {
                throw AgentSectionRefusal.anotherFolder
            }
            settings.agentSections[at] = section
        } else {
            guard agentSections.count < Settings.maximumAgentSections else {
                throw AgentSectionRefusal.full
            }
            settings.agentSections.append(section)
        }
        return settings
    }

    /// The same settings without one of his sections, and its sessions back at
    /// the root of their folder. Deleted twice is deleted once.
    ///
    /// Its name goes from `sectionOrder`, from `sectionColours`, and from
    /// `compactFolded` if he folded it. A name of a section that is not there
    /// places nothing, but it would stay in the file for good, and past
    /// `LiveHelperDaemon.maximumSettingsBytes` every write is refused. The
    /// names of folders stay: a folder with no session today is the same folder
    /// tomorrow.
    func withoutAgentSection(_ id: String) -> Settings {
        var settings = self
        settings.agentSections.removeAll { $0.id == id }
        settings.sessionSections = sessionSections.filter { $0.value != id }
        let name = Settings.agentSectionFold(id)
        settings.sectionOrder.removeAll { $0 == name }
        settings.compactFolded.removeAll { $0 == name }
        settings.sectionColours.removeAll { $0.name == name }
        return settings
    }

    /// The name the panel folds and orders a section of his by
    /// (`ownerSectionFold` in `lib/panel/blocks/agent_sections.dart`).
    static func agentSectionFold(_ id: String) -> String {
        "agents_section:\(id)"
    }

    /// The same settings with the owner's colour for one section, or with
    /// his pick taken away for `nil`. The entry goes to the end of the list.
    func withSectionColour(_ name: String, _ colour: String?) -> Settings {
        var settings = self
        settings.sectionColours.removeAll { $0.name == name }
        guard let colour else { return settings }
        settings.sectionColours.append(SectionColourEntry(name: name, colour: colour))
        return settings
    }

    func withSectionColours(_ colours: [SectionColourEntry]) -> Settings {
        var settings = self
        settings.sectionColours = colours
        return settings
    }

    /// The same settings with one session moved into a section, or out of all
    /// of them for `nil`. Whether the section is of the session's folder is
    /// the route's to check: only it has the snapshot that says where the
    /// session works.
    func withSessionSection(_ sessionID: String, _ sectionID: String?) -> Settings {
        var settings = self
        settings.sessionSections[sessionID] = sectionID
        return settings
    }

    /// The name a folder of the panel's agents block goes by in the folds, the
    /// order and the colours, out of one a file may keep from before.
    ///
    /// From 2026-10-18 to 2026-10-23 the block's own folder — the one every
    /// session works under — went by a name of its own, `agents_top:`, and by
    /// `agents_folder:` once a session elsewhere made it a section. One folder
    /// had two places in his order and jumped between them as sessions came
    /// and went: his word of 2026-10-23, «сделай единый механизм, чтобы не было
    /// разных мест в разных случаях».
    static func placeName(_ name: String) -> String {
        let top = "agents_top:"
        let folder = "agents_folder:"
        let hidden = "agents_hidden:"
        // `String(...)` because Swift 6.1 does not infer a chain ending in a
        // Substring, and the nightly runner still builds with it.
        if name.hasPrefix(top) { return folder + String(name.dropFirst(top.count)) }
        if name.hasPrefix(hidden + top) {
            return hidden + folder + String(name.dropFirst(hidden.count + top.count))
        }
        return name
    }

    /// [names] by [placeName], each once: the first of two that are now one
    /// keeps its spot, the place the panel showed the folder in first.
    static func placeNames(_ names: [String]) -> [String] {
        var seen = Set<String>()
        return names.map(placeName).filter { seen.insert($0).inserted }
    }

    /// The same settings with a run of neighbouring sections stood in the
    /// order given, where the first of them stood before.
    ///
    /// The panel sends the whole run of one place, so the order of every
    /// other place keeps its own spot in the list; names this list never held
    /// join it at the end.
    func withSectionOrder(_ names: [String]) -> Settings {
        var settings = self
        let moved = Set(names)
        let at = sectionOrder.firstIndex(where: moved.contains) ?? sectionOrder.count
        settings.sectionOrder.removeAll(where: moved.contains)
        settings.sectionOrder.insert(contentsOf: names, at: at)
        return settings
    }

    /// These settings with the owner's sections, their sessions, their order
    /// and their colours taken from [current]: what `update_settings` writes. See
    /// `agentSections` for why a whole write does not carry them.
    func keepingAgentSections(of current: Settings) -> Settings {
        var settings = self
        settings.agentSections = current.agentSections
        settings.sessionSections = current.sessionSections
        settings.sectionOrder = current.sectionOrder
        settings.sectionColours = current.sectionColours
        return settings
    }

    /// These settings with the silenced sessions taken from [current], for
    /// the reason `keepingAgentSections` keeps the sections: the helper writes
    /// them itself — on the owner's press, when a silence ends and when it
    /// follows its conversation to another row — and a window sending back
    /// the object it saw a cycle ago would undo the latest of those.
    func keepingMutedSessions(of current: Settings) -> Settings {
        var settings = self
        settings.mutedSessions = current.mutedSessions
        settings.mutedSince = current.mutedSince
        return settings
    }

    /// These settings with the owner's sessions taken from [current], for the
    /// reason `keepingMutedSessions` keeps the silenced ones: the helper writes
    /// the list itself, on his press and as it sees the sessions, and a window
    /// sending back the object it saw a cycle ago would undo the latest of
    /// those — or, sent by an agent, make a session its own.
    func keepingOwnSessions(of current: Settings) -> Settings {
        var settings = self
        settings.ownSessions = current.ownSessions
        return settings
    }

    /// The same settings without the place of any session that is gone.
    ///
    /// A session is placed by the id of its process, and a process that ended
    /// never comes back: the same work started again is a new id. Its place
    /// goes to that id when the helper can tell it is the same conversation —
    /// see `LiveHelperDaemon.forgetTheSectionsOfWhatIsGone` — and is forgotten
    /// here when it cannot.
    func forgettingSections(ofSessionsGone gone: Set<String>) -> Settings {
        guard sessionSections.keys.contains(where: gone.contains) else { return self }
        var settings = self
        settings.sessionSections = sessionSections.filter { !gone.contains($0.key) }
        return settings
    }

    /// What a rule measures at, for a rule nobody has moved as much as for one
    /// somebody has.
    func sensitivity(for ruleID: String) -> RuleSensitivity {
        ruleSensitivities[ruleID] ?? .medium
    }

    /// A value only if this build knows the word.
    ///
    /// Absent, unreadable and unknown are one answer here, and the caller gives
    /// it the meaning: for a setting whose default is `system`, a word from a
    /// newer panel is the machine's choice until this build learns it. What it
    /// must never be is a refusal of everything else in the same payload.
    private static func known<Value: Decodable>(
        _ type: Value.Type,
        in container: KeyedDecodingContainer<CodingKeys>,
        forKey key: CodingKeys
    ) -> Value? {
        try? container.decodeIfPresent(type, forKey: key)
    }

    enum CodingKeys: String, CodingKey {
        case sleepMode
        case lidHoldEnabled
        case lidHoldTimeLimitSeconds
        case monitoringEnabled
        case telegramEnabled
        case updateChecksEnabled
        case goesOnAfterErrors
        case language
        case theme
        case telegramUpdateSeconds
        case compactBlocks
        case mutedSessions
        case mutedSince
        case pinnedPrograms
        case ruleSensitivities
        case compactFolded
        case pinnedDevices
        case pinnedFolders
        case compactProcessRows
        case consentArmMilliseconds = "consentArmMs"
        case agentSections
        case sessionSections
        case sectionOrder
        case sectionColours
        case agentCapturePolicy
        case agentRunPolicy
        case deferPolicy
        case awayReturn
        case ownSessions
    }

    /// Keys this build reads and no longer writes.
    private enum FormerCodingKeys: String, CodingKey {
        /// The capture switch, before it became `agentCapturePolicy`.
        case agentCapturesEnabled
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        sleepMode = try container.decode(SleepMode.self, forKey: .sleepMode)
        // Absent is settings written before the lid could be held at all, and
        // the answer for those is the same as for a new owner: he has not asked.
        lidHoldEnabled = try container.decodeIfPresent(Bool.self, forKey: .lidHoldEnabled)
            ?? false
        // Absent is settings written before there was a limit at all, and that
        // is not the same sentence as the owner having chosen «no limit» —
        // which is what a zero here would say.
        lidHoldTimeLimitSeconds = max(
            try container.decodeIfPresent(TimeInterval.self, forKey: .lidHoldTimeLimitSeconds)
                ?? Settings.defaultLidHoldTimeLimitSeconds,
            0
        )
        monitoringEnabled = try container.decodeIfPresent(Bool.self, forKey: .monitoringEnabled)
            ?? true
        telegramEnabled = try container.decodeIfPresent(Bool.self, forKey: .telegramEnabled)
            ?? false
        updateChecksEnabled = try container.decodeIfPresent(Bool.self, forKey: .updateChecksEnabled)
            ?? false
        goesOnAfterErrors = try container.decodeIfPresent(Bool.self, forKey: .goesOnAfterErrors)
            ?? true
        // Absent means the owner never chose, which is exactly what `system` says.
        // Settings already on disk name no language, and so do settings from a
        // panel that predates the choice.
        //
        // A word this build has never heard of means the same, and that is not
        // the same thought: the first version handled the panel that is older
        // than the helper and not the panel that is newer, and a strict decode
        // of one field failed the whole write. The owner chose Kazakh in a panel
        // that spoke it, the helper beside it did not, and every setting he
        // touched came back «Invalid Saqlume request payload» — the language,
        // the theme, the muted sessions, all of it. The panel already reads an
        // unknown state this way; this is the same rule pointing the other way.
        language = Self.known(AppLanguage.self, in: container, forKey: .language) ?? .system
        // Absent means the owner never chose, which is what `system` says.
        theme = Self.known(AppTheme.self, in: container, forKey: .theme) ?? .system
        // Absent means the owner never chose, and what he had before the choice
        // existed is what every rule was declared with.
        telegramUpdateSeconds = max(
            try container.decodeIfPresent(TimeInterval.self, forKey: .telegramUpdateSeconds)
                ?? Settings.defaultTelegramUpdateSeconds,
            0
        )
        // No default: absent is the owner never having chosen, and an empty
        // list is his having hidden everything. Folding one into the other would
        // lose the difference the panel acts on.
        compactBlocks = try container.decodeIfPresent(
            [CompactBlockChoice].self,
            forKey: .compactBlocks
        )
        // Absent is nobody: every session was watched before the choice existed.
        mutedSessions = try container.decodeIfPresent([String].self, forKey: .mutedSessions) ?? []
        // Absent is a file from before the time was kept: no silence has one.
        mutedSince = (try container.decodeIfPresent([String: Date].self, forKey: .mutedSince) ?? [:])
            .filter { [mutedSessions] in mutedSessions.contains($0.key) }
        // Absent is nothing pinned, which is where every owner starts.
        pinnedPrograms = try container.decodeIfPresent(
            [String].self,
            forKey: .pinnedPrograms
        ) ?? []
        ruleSensitivities = try container.decodeIfPresent(
            [String: RuleSensitivity].self,
            forKey: .ruleSensitivities
        ) ?? [:]
        // Absent is nothing folded, which is where every owner starts and what
        // every settings file written before the panel could fold anything says.
        compactFolded = Self.placeNames(try container.decodeIfPresent(
            [String].self,
            forKey: .compactFolded
        ) ?? [])
        // Absent is nothing pinned, which is where every owner starts.
        pinnedDevices = try container.decodeIfPresent(
            [String].self,
            forKey: .pinnedDevices
        ) ?? []
        pinnedFolders = try container.decodeIfPresent(
            [String].self,
            forKey: .pinnedFolders
        ) ?? []
        // Absent is a settings file written before he had a choice, and the
        // answer for those is the number he had then.
        compactProcessRows = min(
            max(
                try container.decodeIfPresent(Int.self, forKey: .compactProcessRows)
                    ?? Settings.defaultCompactProcessRows,
                1
            ),
            Settings.maximumCompactProcessRows
        )
        consentArmMilliseconds = Settings.armDelay(
            try container.decodeIfPresent(Int.self, forKey: .consentArmMilliseconds))
        // Absent is a settings file written before he could make a section,
        // and every session stood in its folder then.
        agentSections = try container.decodeIfPresent(
            [AgentSectionChoice].self,
            forKey: .agentSections
        ) ?? []
        sessionSections = try container.decodeIfPresent(
            [String: String].self,
            forKey: .sessionSections
        ) ?? [:]
        sectionOrder = Self.placeNames(try container.decodeIfPresent(
            [String].self,
            forKey: .sectionOrder
        ) ?? [])
        // Absent is a settings file from before a section had a colour. The
        // panel's own colours of an older file go here, and with them the
        // mark that told his apart: written again, an entry is his.
        var coloured = Set<String>()
        sectionColours = try (container.decodeIfPresent(
            [StoredSectionColour].self,
            forKey: .sectionColours
        ) ?? []).compactMap { entry in
            let name = Self.placeName(entry.name)
            guard entry.byOwner != false, coloured.insert(name).inserted else { return nil }
            return SectionColourEntry(name: name, colour: entry.colour)
        }
        // The policy as written wins. Before it there was a switch, on by
        // default and written always, so «on» cannot tell his choice from the
        // default: it becomes the question rather than a quiet «allow». «Off»
        // was always his word and stays «never». Absent, or a word from a
        // newer window, is the question too.
        if let policy = Self.known(AgentRunPolicy.self, in: container, forKey: .agentCapturePolicy) {
            agentCapturePolicy = policy
        } else if (try? decoder.container(keyedBy: FormerCodingKeys.self)
            .decodeIfPresent(Bool.self, forKey: .agentCapturesEnabled)) == false
        {
            agentCapturePolicy = .deny
        } else {
            agentCapturePolicy = .ask
        }
        // Absent or a word from a newer window is the policy that asks: the
        // one answer that lends nothing without him.
        agentRunPolicy = Self.known(AgentRunPolicy.self, in: container, forKey: .agentRunPolicy)
            ?? .ask
        // Absent is a helper from before the setting, and an unknown word a
        // newer one's: the default the owner chose (task 665).
        deferPolicy = Self.known(TrackerDeferPolicy.self, in: container, forKey: .deferPolicy) ?? .itself
        // Absent is a settings file from before a run could go on beside the
        // owner, and an unknown word a newer window's: the lowered run, which
        // loses no work and gives way.
        awayReturn = Self.known(AwayReturn.self, in: container, forKey: .awayReturn) ?? .lower
        // Absent is a settings file from before a session could be Saqlume's,
        // and none was then.
        ownSessions = try container.decodeIfPresent(
            [OwnSessionEntry].self,
            forKey: .ownSessions
        ) ?? []
    }
}
