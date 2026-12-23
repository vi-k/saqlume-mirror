import Foundation

/// Why a rule spoke.
///
/// A closed vocabulary rather than a finished sentence: a sentence has a
/// language, and the helper has two readers who do not share one. The panel
/// renders an incident, Telegram delivers a notification, and each is entitled
/// to build the sentence itself out of the same reason and the same facts.
///
/// Closed for the reason `RuleMeasurementSubject` is closed: a reason nobody has
/// taught anyone to say has to be a compile error rather than a sentence with a
/// raw token in it.
enum RuleReasonCode: String, Codable, Equatable, Sendable, CaseIterable {
    case hostCPUBusy
    case memoryPressure
    case swapGrowthUnavailable
    case swapGrew
    /// What actually ends a swap-growth incident when the kernel stops complaining:
    /// the pressure eased, and how fast swap grew is beside the point. Its own
    /// reason rather than the opening one with a fresh number, because the opening
    /// sentence asserts growth, and asserting growth is not an all-clear.
    case swapPressureEased
    /// The other way it ends: growth fell under the mark while the pressure is
    /// still up. Here the number is the news.
    case swapGrowthSlowed
    case thermalState
    case newProcessCountUnavailable
    case processBurst
    case identicalDescendants
    case agentTreeGone
    case hookEvidenceUnavailable
    case agentLoopSuspected
    case agentSessionGone
    case forgottenDescendant
    case processGone
    case stuckProcessHolding
    case stuckProcessReleased
    case diskFree
    /// The machine's pseudo-terminals are running out. One reason for every
    /// reading, the way `diskFree` is one: the sentence names the biggest
    /// holder when the reading carries one, and says only the count when it
    /// does not.
    case ptysInUse
    /// The lid is being held shut and the charge is walking towards the mark where
    /// `SleepDecision` lets it go. Its own reason rather than a low-battery one:
    /// the news is not the charge, it is what the charge is about to cost.
    case lidHoldBatteryLow
    /// The same, told by the clock: what is left of the budget the owner set for a
    /// shut lid.
    case lidHoldTimeRunningOut
    /// The hold has ended and the Mac is going to sleep. Three reasons rather than
    /// one with the cause as a word inside it: the cause is the subject of the
    /// sentence, and three sentences written in each language read better than one
    /// sentence with a noun swapped into it.
    case lidHoldReleasedOnBattery
    case lidHoldReleasedOnHeat
    case lidHoldReleasedOnTime
    /// Nothing stands against the hold any more, or there is no shut lid to hold.
    case lidHoldSteady
    /// The machine has no name service while agents are working. Names, not
    /// packets: what broke on 2026-09-07 was the ability to turn a name into an
    /// address, and every agent died of it within seconds.
    case networkGone
    /// The same, with the cause named. The Wi-Fi aerials live in the lid, and a
    /// shut lid took the signal from −45 dBm to −89 in half a minute on
    /// 2026-09-07.
    case networkGoneWithLidClosed
    /// It came back, and this is the only thing about it the owner will ever be
    /// told — see `docs/records/2026-09-09-network-gone-rule-design.md`. Two
    /// reasons rather than one with the lid as a word inside it, for the reason
    /// the three lid-release reasons are three: the cause is the subject of the
    /// sentence.
    case networkBack
    case networkBackAfterLidClosed
    /// The Mac slept while the hold was standing — the harm the hold exists to
    /// prevent, happening anyway. The bit behind the hold is one machine-wide
    /// flag with no owner and no reference count: it is renewed once a second
    /// and can be cleared in between, and on 2026-09-09 the kernel latched
    /// Clamshell Sleep about a millisecond after a clear. See
    /// `docs/records/2026-09-09-lid-hold-break-design.md`.
    ///
    /// Two codes rather than one carrying the kernel's word as a string. The
    /// vocabulary is closed on purpose, and the cause is the subject of the
    /// sentence here as it is for the three lid-release reasons: this one is the
    /// shut lid itself, named by the kernel as `Clamshell Sleep`.
    case lidHoldBrokenByClamshell
    /// The same harm with the kernel naming something else, or naming nothing.
    /// A cause we did not expect is no reason to keep quiet about a sleep that
    /// should not have happened.
    case lidHoldBroken
    /// The same harm, still about a minute away and still avoidable.
    ///
    /// The charger has gone in while the lid is shut. `PowerChime` takes a
    /// display wake for the chime, there is no display to wake, and it hangs for
    /// its full seventy-second timeout; when it expires `powerd` recomputes the
    /// lid, finds nothing of its own holding it, and writes zero over the bit.
    /// Nothing can stop that — but seventy seconds is enough to open the lid.
    /// See
    /// `docs/records/2026-09-17-warning-before-the-lid-hold-breaks-design.md`.
    case lidHoldAtRiskFromCharger
    /// The helper stood still: from one look at the machine to the next took
    /// minutes, and every question to it waited that long. On 2026-11-04 the
    /// charge fell to 3 %, the kernel cut the processor's power budget, and one
    /// cycle held the helper for eleven minutes while nothing anywhere said so.
    case helperStalled
    /// The cycle after: the helper is looking at the machine on time again.
    case helperAnswering
    /// The Mac runs on its battery, and the charge is low. On 2026-11-04 it
    /// went down to 3 % with nothing in the panel saying so, and the helper
    /// stood still for eleven minutes at the bottom of it.
    case batteryLow
    /// The charger is in again: whatever the charge is, it is no longer
    /// running out.
    case batteryOnCharger
    /// macOS has Low Power Mode on: the processor is held back, and every agent
    /// with it.
    case lowPowerModeOn
    /// It is off again.
    case lowPowerModeOff
    /// A limit of a login of Claude, or of codex, is nearly used up or is used
    /// up (task 446).
    case limitLow
    /// It reset, at its term or ahead of it.
    case limitReset
    /// It is no longer near its end with no reset: a change of plan, or
    /// thresholds moved by the owner.
    case limitEased
    /// Said by the engine rather than by a rule: a rule that has been turned off
    /// will never notice anything again, so what it left open is closed for it.
    case alertTurnedOff
}

/// Who, if anyone, is still waiting for what a process produces.
enum DescendantWatch: String, Codable, Equatable, Sendable {
    case working
    case quiet
    case ended
}

/// Why a rule spoke, with the words its sentence quotes.
///
/// Facts that are numbers travel as `RuleMeasurement`, which the panel renders
/// beside a threshold in the same units. These are not numbers: a program name is
/// the subject of the sentence, not a quantity, and putting it among the
/// measurements would make the panel show it as one.
///
/// Flat rather than an enumeration with associated values, because this rides the
/// wire and lies in the database, and the panel will read it in Dart: a
/// synthesised payload shape would have to be reproduced there by hand and would
/// change with the order of the cases. The memberwise initialiser is private and
/// the factories below are the only way in, so a reason cannot be built without
/// the words its own sentence needs.
struct RuleReason: Codable, Equatable, Sendable {
    let code: RuleReasonCode
    /// The basename of the program the sentence names. Never the arguments — a
    /// command line carries paths, tokens and prompts, and this travels to
    /// Telegram.
    let program: String?
    /// The basename of the working directory, when it is known.
    let directory: String?
    /// The agent session the sentence is about, by the name its row in the panel
    /// goes by, as it was when the rule spoke.
    ///
    /// Carried rather than looked up by the reader: the sentence also goes to
    /// Telegram and into the history, where the session it names is usually gone.
    let session: String?
    /// Who is still waiting for the process, for the reason that says so.
    let watch: DescendantWatch?
    /// How long the condition has held, in whole minutes.
    ///
    /// Set by the rule to the window it requires, which is exactly right at the
    /// moment of opening, and moved on by the engine at every later transition —
    /// only the engine knows when the streak began.
    let minutes: Int?
    /// Whether letting the lid go puts the machine to sleep (Linux, task
    /// 113): Plasma leaves a shut lid alone at an external screen, and the
    /// sentence then says the machine stays up. Absent where nobody says,
    /// the Mac's case, and the sentence is the one it always was.
    let sleeps: Bool?
    /// Which limit the sentence is about, for the reasons about limits:
    /// `five_hour`, `seven_day` or `model:<name>` (`LimitKind`). Whose limit
    /// it is goes in `program`: a login's word, «Claude» or «Codex»; none for
    /// Claude's shared login beside others, whose word depends on the language.
    let limit: String?
    /// When that limit resets, in Unix seconds, where the source says.
    let until: Double?

    private init(
        code: RuleReasonCode,
        program: String? = nil,
        directory: String? = nil,
        session: String? = nil,
        watch: DescendantWatch? = nil,
        minutes: Int? = nil,
        sleeps: Bool? = nil,
        limit: String? = nil,
        until: Double? = nil
    ) {
        self.code = code
        self.program = program
        self.directory = directory
        self.session = session
        self.watch = watch
        self.minutes = minutes
        self.sleeps = sleeps
        self.limit = limit
        self.until = until
    }

    /// A reason written before a field existed reads as a reason without it,
    /// which is what it is. The same decision `RuleMeasurement` and `Incident`
    /// already made about their own later fields.
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        code = try container.decode(RuleReasonCode.self, forKey: .code)
        program = try container.decodeIfPresent(String.self, forKey: .program)
        directory = try container.decodeIfPresent(String.self, forKey: .directory)
        session = try container.decodeIfPresent(String.self, forKey: .session)
        watch = try container.decodeIfPresent(DescendantWatch.self, forKey: .watch)
        minutes = try container.decodeIfPresent(Int.self, forKey: .minutes)
        sleeps = try container.decodeIfPresent(Bool.self, forKey: .sleeps)
        limit = try container.decodeIfPresent(String.self, forKey: .limit)
        until = try container.decodeIfPresent(Double.self, forKey: .until)
    }
}

extension RuleReason {
    /// The same reason, told how long the condition has actually held.
    ///
    /// A reason that quotes no duration is returned untouched: nothing else in
    /// the vocabulary has a window to move on.
    func held(forMinutes: Int) -> RuleReason {
        guard minutes != nil else { return self }
        return RuleReason(
            code: code,
            program: program,
            directory: directory,
            session: session,
            watch: watch,
            minutes: forMinutes,
            sleeps: sleeps,
            limit: limit,
            until: until
        )
    }

    /// The same reason with the words that came off the machine dressed for the
    /// reader they are going to.
    ///
    /// Done here, once, rather than in each of the sentences that quote them: a
    /// program named `<b` would otherwise reach Telegram as markup, and there are
    /// four sentences that would each have to remember to escape it.
    func styled(_ style: RulePhrasebook.Style) -> RuleReason {
        switch style {
        case .plain:
            return self
        case .telegramHTML:
            return RuleReason(
                code: code,
                program: program.map { "<b>" + Self.escapedForHTML($0) + "</b>" },
                directory: directory.map(Self.escapedForHTML),
                // Escaped and not marked: the program is the word the owner scans
                // a notification for, and two marked words are none.
                session: session.map(Self.escapedForHTML),
                watch: watch,
                minutes: minutes,
                sleeps: sleeps,
                limit: limit.map(Self.escapedForHTML),
                until: until
            )
        }
    }

    static func escapedForHTML(_ text: String) -> String {
        // Ampersand first, or the escapes escape each other.
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    /// The same reason, told which program it is about.
    ///
    /// A reason that already names one keeps it. This exists for the all-clear:
    /// by the time a rule notices a process is gone, the process is gone from the
    /// list it reads, and all it has left is an identity like
    /// `owner-24529-1788186472502631`. The engine still holds what the incident
    /// opened with, so it is the engine that supplies the name.
    /// The same reason, told what opened the incident it is closing.
    ///
    /// An all-clear often knows less than the observation that opened the
    /// incident, and the network is the sharp case: the lid being shut is what
    /// took the network away, and by the time it comes back the lid is open —
    /// opening it is usually what brought it back. A rule looking at the lid at
    /// that moment would never see the cause of the thing it is reporting.
    ///
    /// Here rather than in the engine, which has no business knowing which
    /// reasons are versions of each other, and not in the rule, which cannot see
    /// its own past.
    func after(_ opened: RuleReason?) -> RuleReason {
        guard code == .networkBack, opened?.code == .networkGoneWithLidClosed else {
            return self
        }
        return RuleReason(
            code: .networkBackAfterLidClosed,
            program: program,
            directory: directory,
            session: session,
            watch: watch,
            minutes: minutes,
            sleeps: sleeps,
            limit: limit,
            until: until
        )
    }

    func naming(_ program: String?) -> RuleReason {
        guard self.program == nil, let program else { return self }
        return RuleReason(
            code: code,
            program: program,
            directory: directory,
            session: session,
            watch: watch,
            minutes: minutes,
            sleeps: sleeps,
            limit: limit,
            until: until
        )
    }

    static let hostCPUBusy = RuleReason(code: .hostCPUBusy)
    static let memoryPressure = RuleReason(code: .memoryPressure)
    static let swapGrowthUnavailable = RuleReason(code: .swapGrowthUnavailable)
    static let swapGrew = RuleReason(code: .swapGrew)
    static let swapPressureEased = RuleReason(code: .swapPressureEased)
    static let swapGrowthSlowed = RuleReason(code: .swapGrowthSlowed)
    static let thermalState = RuleReason(code: .thermalState)
    static let newProcessCountUnavailable = RuleReason(code: .newProcessCountUnavailable)
    static let processBurst = RuleReason(code: .processBurst)
    static let identicalDescendants = RuleReason(code: .identicalDescendants)

    /// The same, about a session the rule knows the name of.
    static func identicalDescendants(session: String?) -> RuleReason {
        RuleReason(code: .identicalDescendants, session: session)
    }

    static let agentTreeGone = RuleReason(code: .agentTreeGone)
    static let hookEvidenceUnavailable = RuleReason(code: .hookEvidenceUnavailable)
    static let agentLoopSuspected = RuleReason(code: .agentLoopSuspected)

    /// The same, about a session the rule knows the name of.
    static func agentLoopSuspected(session: String?) -> RuleReason {
        RuleReason(code: .agentLoopSuspected, session: session)
    }

    static let agentSessionGone = RuleReason(code: .agentSessionGone)
    static let processGone = RuleReason(code: .processGone)
    static let diskFree = RuleReason(code: .diskFree)

    /// The pool, about the program holding the most of it when that is known.
    static func ptysInUse(program: String?) -> RuleReason {
        RuleReason(code: .ptysInUse, program: program)
    }
    static let lidHoldBatteryLow = RuleReason(code: .lidHoldBatteryLow)
    static let lidHoldTimeRunningOut = RuleReason(code: .lidHoldTimeRunningOut)
    static let lidHoldReleasedOnBattery = RuleReason(code: .lidHoldReleasedOnBattery)
    static let lidHoldReleasedOnHeat = RuleReason(code: .lidHoldReleasedOnHeat)
    static let lidHoldReleasedOnTime = RuleReason(code: .lidHoldReleasedOnTime)

    /// The same, told whether the release puts the machine to sleep.
    static func lidHoldReleased(_ code: RuleReasonCode, sleeps: Bool?) -> RuleReason {
        RuleReason(code: code, sleeps: sleeps)
    }
    static let lidHoldSteady = RuleReason(code: .lidHoldSteady)
    static let networkGone = RuleReason(code: .networkGone)
    static let networkGoneWithLidClosed = RuleReason(code: .networkGoneWithLidClosed)

    static func networkBack(minutes: Int) -> RuleReason {
        RuleReason(code: .networkBack, minutes: minutes)
    }

    static func networkBackAfterLidClosed(minutes: Int) -> RuleReason {
        RuleReason(code: .networkBackAfterLidClosed, minutes: minutes)
    }
    static func lidHoldBrokenByClamshell(minutes: Int) -> RuleReason {
        RuleReason(code: .lidHoldBrokenByClamshell, minutes: minutes)
    }

    static func lidHoldBroken(minutes: Int) -> RuleReason {
        RuleReason(code: .lidHoldBroken, minutes: minutes)
    }

    /// No number: the seventy seconds are a property of macOS rather than a
    /// measurement of this occasion, and the sentence says them in words.
    static let lidHoldAtRiskFromCharger = RuleReason(code: .lidHoldAtRiskFromCharger)

    static let alertTurnedOff = RuleReason(code: .alertTurnedOff)

    /// No number in the reason: how long it stood still is a measurement, the
    /// engine's `minutes` being how long the condition held, which is nothing.
    static let helperStalled = RuleReason(code: .helperStalled)
    static let helperAnswering = RuleReason(code: .helperAnswering)

    /// The charge travels as a measurement, as it does for the lid.
    static let batteryLow = RuleReason(code: .batteryLow)
    static let batteryOnCharger = RuleReason(code: .batteryOnCharger)

    static let lowPowerModeOn = RuleReason(code: .lowPowerModeOn)
    static let lowPowerModeOff = RuleReason(code: .lowPowerModeOff)

    /// The share used travels as a measurement, `limitUsed`.
    static func limitLow(_ kind: LimitKind, of login: String?, until: Date?) -> RuleReason {
        RuleReason(
            code: .limitLow, program: login, limit: kind.wire, until: until?.timeIntervalSince1970)
    }

    /// How much was used before the reset travels the same way.
    static func limitReset(_ kind: LimitKind, of login: String?) -> RuleReason {
        RuleReason(code: .limitReset, program: login, limit: kind.wire)
    }

    static func limitEased(_ kind: LimitKind?, of login: String?) -> RuleReason {
        RuleReason(code: .limitEased, program: login, limit: kind?.wire)
    }

    static func forgottenDescendant(
        program: String,
        directory: String?,
        session: String? = nil,
        watch: DescendantWatch,
        minutes: Int
    ) -> RuleReason {
        RuleReason(
            code: .forgottenDescendant,
            program: program,
            directory: directory,
            session: session,
            watch: watch,
            minutes: minutes
        )
    }

    static func stuckProcessHolding(program: String, minutes: Int) -> RuleReason {
        RuleReason(code: .stuckProcessHolding, program: program, minutes: minutes)
    }

    static func stuckProcessReleased(program: String) -> RuleReason {
        RuleReason(code: .stuckProcessReleased, program: program)
    }
}
