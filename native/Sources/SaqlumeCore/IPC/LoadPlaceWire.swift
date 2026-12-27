import Foundation

/// The load desk's events for one connection, as the socket writes them, and
/// its word back once each is written: the owner's stop waits for its line to
/// leave before the signals go (`LiveHelperDaemon.stopLoadRun`).
struct LoadEventOutlet: Sendable {
    let events: AsyncStream<LoadEvent>
    /// Called after the event's line is written whole; never for one that
    /// could not be.
    let written: @Sendable (LoadEvent) -> Void
}

/// How the answers and events of `take_load_place` read on the wire (task
/// 148): `outcome` says which it is and the rest are its fields, in snake
/// case through the protocol's codec. A wrapper reads an `outcome` it does
/// not know softly, so one added later breaks no older `saqlume-run`.
enum LoadPlaceWire {
    /// The answer's type and the events' alike.
    static let type = "load_place"

    /// Why a run goes outside the queue.
    enum OutsideReason: String, Sendable {
        /// The caller is in no session the owner made Saqlume's (R7).
        case notOwn = "not_own"
        /// Saqlume watches no sessions, so it cannot tell whose a run is.
        case monitoringOff = "monitoring_off"
    }

    static func payload(_ answer: LoadAnswer) -> [String: JSONValue] {
        switch answer {
        case let .queued(line): encoded(Queued(line))
        case let .granted(given): encoded(Granted(outcome: "granted", given))
        case let .holding(given): encoded(Granted(outcome: "holding", given))
        case let .nested(share): encoded(Nested(share: share))
        case let .paused(token, by, silent): encoded(Pause(token: token, by: by, silent: silent))
        }
    }

    static func payload(_ event: LoadEvent) -> [String: JSONValue] {
        switch event {
        case let .queued(line): encoded(Queued(line))
        case let .granted(given): encoded(Granted(outcome: "granted", given))
        case let .stop(kill, by): encoded(Stop(by: by.rawValue, kill: kill))
        case let .pause(by, silent): encoded(Pause(token: nil, by: by, silent: silent))
        case let .refused(reason): refused(reason)
        case let .beside(token, share): encoded(Beside(token: token, share: share))
        }
    }

    static func outside(_ reason: OutsideReason) -> [String: JSONValue] {
        ["outcome": .string("outside"), "reason": .string(reason.rawValue)]
    }

    /// No place is given, and none will be (task 543).
    static func refused(_ reason: String) -> [String: JSONValue] {
        ["outcome": .string("refused"), "reason": .string(reason)]
    }

    /// The caller is inside a place of the project's queue it asks for.
    static let inPlace: [String: JSONValue] = ["outcome": .string("nested")]

    static func envelope(_ event: LoadEvent) -> ServerEventEnvelope? {
        try? ServerEventEnvelope(type: type, payload: payload(event))
    }

    // MARK: - Shapes

    private struct Party: Encodable {
        let place: Int?
        let session: String?
        let sessionName: String?
        let label: String?
        let command: [String]

        init(_ party: LoadParty) {
            place = party.place
            session = party.session
            sessionName = party.sessionName
            label = party.label
            command = party.command
        }
    }

    private struct Queued: Encodable {
        let outcome = "queued"
        let token: String
        let position: Int
        let ahead: [Party]
        let holders: [Party]
        let held: Bool
        let busy: LoadBusy?

        init(_ line: LoadQueued) {
            token = line.token
            position = line.position
            ahead = line.ahead.map(Party.init)
            holders = line.holders.map(Party.init)
            held = line.held
            busy = line.busy
        }
    }

    private struct Granted: Encodable {
        let outcome: String
        let token: String
        let place: Int
        let places: Int
        let share: LoadShare

        init(outcome: String, _ given: LoadGranted) {
            self.outcome = outcome
            token = given.token
            place = given.place
            places = given.places
            share = given.share
        }
    }

    private struct Nested: Encodable {
        let outcome = "nested"
        let share: LoadShare
    }

    /// Told only to a wrapper that said what it stands inside (`within`).
    private struct Beside: Encodable {
        let outcome = "beside"
        /// What its command is to show as the place it runs in.
        let token: String
        let share: LoadShare
    }

    private struct Stop: Encodable {
        let outcome = "stop"
        /// `owner`, or since task 152 `yield`, `owner_back`, `on_battery`,
        /// `hot`; an older wrapper says «stopped by the owner» for any.
        let by: String
        let kill: Bool
    }

    /// Told only to a wrapper that said `pauses` (task 152).
    private struct Pause: Encodable {
        let outcome = "pause"
        /// In the answer to a run that came back standing.
        let token: String?
        let by: LoadPauseBy
        let silent: Bool
    }

    /// The shape through the protocol's codec; these shapes always encode.
    private static func encoded(_ value: some Encodable) -> [String: JSONValue] {
        (try? ProtocolCodec.encodeDomain(value)) ?? [:]
    }
}
