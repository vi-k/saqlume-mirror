import Foundation

/// How `describe_load` reads on the wire (task 149): the desk as an agent
/// may see it, and where the caller's own runs stand. Snake case through the
/// protocol's codec, a field of no value left out.
///
/// Nothing in it lets an agent act on another's run or tells it whose run it
/// is beyond the name the window shows: no token (the key `stop_load_run`
/// takes, the owner's hand), no session id, no root of a run. A folder is
/// written from `~`, as the snapshot writes a session's, so the user's name
/// stays off the wire. The command is already cut short by the route that
/// queued it.
///
/// The names agents read are kept for good: `holders`, `waiting`,
/// `position`, `yours`, `you`, `runs` with its `queued`, `at_once`,
/// `not_known_yet`, `reason`, `ahead`, `session_name`, `held_by_owner`,
/// `outside`, `places`, `share`, `files`, `standing` with its `by`,
/// `extra_places`, `extra` of a holder, `busy_elsewhere`. A field may be
/// added, none renamed.
enum LoadDeskReading {
    static let type = "load_desk"

    /// Whether the caller's runs stand in the queue.
    enum Runs: Equatable, Sendable {
        /// It is in a session the owner made Saqlume's.
        case queued
        /// They go at once, and why: as `take_load_place` would answer it.
        case atOnce(LoadPlaceWire.OutsideReason)
        /// The helper cannot say yet: it has not looked at the sessions, or
        /// the caller's is one its last look did not place.
        case notKnownYet
    }

    /// The answer. `mine` is the caller's session id, nil for a caller in
    /// none: a run of no known session is then nobody's, the caller's
    /// included. `name` is the name the window draws for a session id, nil
    /// for one it has no row of; a run's remembered name stands in then.
    static func payload(
        _ state: LoadDeskState,
        runs: Runs,
        mine: String?,
        myName: String?,
        name: (String) -> String?,
        home: String
    ) -> [String: JSONValue] {
        func yours(_ session: String?) -> Bool { session != nil && session == mine }
        func named(_ session: String?, _ remembered: String?) -> String? {
            session.flatMap(name) ?? remembered
        }
        let holders = state.holders.map { holder in
            Holder(
                place: holder.place, sessionName: named(holder.session, holder.sessionName),
                label: holder.label, command: holder.command,
                cwd: LiveHelperDaemon.homeRelative(holder.cwd, home: home),
                since: holder.since, heldSince: holder.heldSince, stopping: holder.stopping,
                yours: yours(holder.session), class: holder.class, routine: holder.routine.map(OfTask.init),
                stoppingBy: holder.stoppingBy, extra: holder.extra)
        }
        let waiting = state.waiting.map { waiter in
            Waiter(
                position: waiter.position, sessionName: named(waiter.session, waiter.sessionName),
                label: waiter.label, command: waiter.command,
                cwd: LiveHelperDaemon.homeRelative(waiter.cwd, home: home),
                since: waiter.since, yours: yours(waiter.session), class: waiter.class,
                routine: waiter.routine.map(OfTask.init))
        }
        // A run that stands waits for no one but its place or its owner
        // (task 152); one with a position is ahead of those behind it.
        let standing = state.standing.map { run in
            Standing(
                position: run.position, sessionName: named(run.session, run.sessionName),
                label: run.label, command: run.command,
                cwd: LiveHelperDaemon.homeRelative(run.cwd, home: home),
                since: run.since, stoodAt: run.stoodAt, by: run.by, yours: yours(run.session),
                class: run.class, routine: run.routine.map(OfTask.init))
        }
        let taken = state.outside.map { Ahead(place: $0.place, label: $0.label, outside: true) }
        // In steps, each with its type said: as one expression Swift 6.1, the
        // compiler of CI's Xcode 16.4, gives it up.
        let atWork: [Ahead] = holders.map { Ahead(place: $0.place, sessionName: $0.sessionName, label: $0.label) } + taken
        var inLine: [Ahead] = waiting.map { Ahead(position: $0.position, sessionName: $0.sessionName, label: $0.label) }
        inLine += standing.map { Ahead(position: $0.position, sessionName: $0.sessionName, label: $0.label) }
        inLine = inLine.filter { $0.position != nil }.sorted { ($0.position ?? 0) < ($1.position ?? 0) }
        let mineWaiting: [MyWait] = waiting.filter(\.yours).map { waiter in
            let before: [Ahead] = inLine.filter { ($0.position ?? 0) < waiter.position }
            return MyWait(position: waiter.position, label: waiter.label, ahead: atWork + before)
        }
        let (word, reason): (String, String?) = switch runs {
        case .queued: ("queued", nil)
        case let .atOnce(reason): ("at_once", reason.rawValue)
        case .notKnownYet: ("not_known_yet", nil)
        }
        let you = You(
            runs: word, reason: reason, sessionName: myName, waiting: mineWaiting,
            holding: holders.filter(\.yours).map { MyHold(place: $0.place, label: $0.label) })
        let reading = Reading(
            places: state.places, extraPlaces: state.extra ?? 0, busyElsewhere: state.busy, share: state.share,
            heldByOwner: state.held, files: state.files, holders: holders, waiting: waiting, standing: standing.isEmpty ? nil : standing,
            outside: state.outside.map { Taken(place: $0.place, label: $0.label) }, you: you)
        return (try? ProtocolCodec.encodeDomain(reading)) ?? [:]
    }

    // MARK: - Shapes

    private struct Reading: Encodable {
        let places: Int
        /// Task 570: how many runs may go beyond `places` on a free machine,
        /// and why a free place is given to nobody now.
        let extraPlaces: Int
        let busyElsewhere: LoadBusy?
        let share: LoadShare
        let heldByOwner: Bool
        let files: Bool
        let holders: [Holder]
        let waiting: [Waiter]
        let standing: [Standing]?
        let outside: [Taken]
        let you: You
    }

    private struct Holder: Encodable {
        let place: Int
        let sessionName: String?
        let label: String
        let command: [String]
        let cwd: String
        let since: Date
        let heldSince: Date?
        let stopping: Bool
        let yours: Bool
        /// Task 152: `idle` for a run that can wait, nil for `default`; the
        /// periodic task whose run it is; why it was told to stop.
        let `class`: LoadClass?
        let routine: OfTask?
        let stoppingBy: LoadStopBy?
        /// It went beyond `places`, the machine being free.
        let extra: Bool?
    }

    /// The routine a run is of, by its key and title (task 426).
    private struct OfTask: Encodable {
        let key: String
        let title: String

        init(_ run: LoadRoutine) {
            key = run.key.value
            title = run.title
        }
    }

    private struct Waiter: Encodable {
        let position: Int
        let sessionName: String?
        let label: String
        let command: [String]
        let cwd: String
        let since: Date
        let yours: Bool
        let `class`: LoadClass?
        let routine: OfTask?
    }

    private struct Standing: Encodable {
        let position: Int?
        let sessionName: String?
        let label: String
        let command: [String]
        let cwd: String
        let since: Date
        let stoodAt: Date
        let by: [LoadPauseBy]
        let yours: Bool
        let `class`: LoadClass?
        let routine: OfTask?
    }

    private struct Taken: Encodable {
        let place: Int
        let label: String?
    }

    private struct You: Encodable {
        let runs: String
        let reason: String?
        let sessionName: String?
        let waiting: [MyWait]
        let holding: [MyHold]
    }

    private struct MyWait: Encodable {
        let position: Int
        let label: String
        let ahead: [Ahead]
    }

    private struct MyHold: Encodable {
        let place: Int
        let label: String
    }

    /// One run ahead of a waiter of the caller's: a holder by its place, a
    /// place taken outside the desk (`outside`), a waiter by its position.
    private struct Ahead: Encodable {
        var place: Int?
        var position: Int?
        var sessionName: String?
        var label: String?
        var outside: Bool?

        init(place: Int? = nil, position: Int? = nil, sessionName: String? = nil, label: String?, outside: Bool? = nil) {
            self.place = place
            self.position = position
            self.sessionName = sessionName
            self.label = label
            self.outside = outside
        }
    }
}
