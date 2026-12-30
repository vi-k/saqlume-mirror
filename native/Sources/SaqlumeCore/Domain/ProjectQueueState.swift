import Foundation

/// A project's queue as the snapshot shows it (task 544): what it is, who
/// allowed it and who stands in it.
struct ProjectQueueState: Codable, Equatable, Sendable {
    /// What the owner allowed it by.
    struct Allowed: Codable, Equatable, Sendable {
        /// The owner's message, cut short; nil when they pressed the button.
        var words: String?
        let at: Date
        /// The session that asked for it, as the window named it then.
        var sessionName: String?
        /// The session was the owner's: on Linux the name of any other stays
        /// here (`Snapshot.outward`).
        var own: Bool?
    }

    static let longestWords = 300

    /// The main checkout, links resolved (`QueueProject.root`).
    let project: String
    let name: String
    let places: Int
    let purpose: String
    var allowed: Allowed
    /// How the project's branches are landed (task 545): on the queue of the
    /// branch they go into when none is named. The other branches' queues,
    /// `@<branch>` too, have none.
    var landing: LandingShape?
    var desk: LoadDeskState

    init(_ queue: QueueDescription, landing: LandingShape? = nil, desk: LoadDeskState) {
        self.landing = landing
        project = queue.project
        name = queue.name
        places = queue.places
        purpose = queue.purpose
        let words = queue.allowed.words
        allowed = Allowed(
            words: queue.allowed.pressed == true
                ? nil : words.count <= Self.longestWords ? words : words.prefix(Self.longestWords - 1) + "…",
            at: queue.allowed.at, sessionName: queue.allowed.session, own: queue.allowed.own)
        self.desk = desk
    }
}

/// What a session asks to be done with a queue, waiting for the owner's press
/// (task 544).
struct QueueProposalShown: Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable {
        case make, change, remove
    }

    let id: String
    let kind: Kind
    let project: String
    let name: String
    /// What the queue would be; nil to remove it.
    var places: Int?
    var purpose: String?
    /// What it is now; nil when there is none.
    var placesWas: Int?
    var purposeWas: String?
    /// Of the project's landings, `@` by name (task 545): how they would go,
    /// and how they go now. They have no places nor purpose.
    var landing: LandingShape?
    var landingWas: LandingShape?
    /// Of a queue shown and not kept (task 604), whose project is empty: its
    /// command, and the one it has now.
    var outside: String?
    var outsideWas: String?
    /// The row of the session that asks, and its name.
    var session: String?
    var sessionName: String?
    /// The window cannot type into the session: a press does not wake it.
    var foreign: Bool?
    /// No session asks: the project's `queues.json` says it (task 616).
    var fromFile: Bool?
    let at: Date
}
