import Foundation

@testable import SaqlumeCore

/// The readings of the owner's words as a project with no neighbour has
/// them, for the cases that are not about other projects (task 527). The
/// product has no such defaults: a reading that forgets the names would take
/// `tez #41` for the project's own task 41.
extension TrackerAcceptance {
    static func parse(
        _ entry: String, language: AppLanguage.Resolved, gate: Gate, ahead: [TrackerStage]
    ) -> Accepted? {
        parse(entry, language: language, gate: gate, ahead: ahead, by: .bare)
    }

    static func continues(_ entry: String, language: AppLanguage.Resolved) -> Bool {
        continues(entry, language: language, by: .bare)
    }

    static func onlyDecides(_ entry: String, language: AppLanguage.Resolved, workflow: TrackerWorkflow) -> Bool {
        onlyDecides(entry, language: language, workflow: workflow, by: .bare)
    }
}

extension TrackerDesk {
    static func namedTasks(in words: String) -> Set<Int> { namedTasks(in: words, by: .bare).tasks }

    static func answeredTo(_ entry: TrackerEntry, of epic: TrackerDocument) -> Set<Int> {
        answeredTo(entry, of: epic, by: .bare)
    }
}

extension TrackerBriefAbout {
    static func summary(
        task: Item, epic: Item?, language: AppLanguage.Resolved, reading: Reading
    ) -> Summary {
        summary(task: task, epic: epic, language: language, by: .bare, reading: reading)
    }
}

extension TrackerStageJourney {
    static func readEpic(
        _ entries: [TrackerEntry], epic: Int, order: [String]?, zone: TimeZone, addressed: [Int: Int]? = nil
    ) -> TrackerStageJourney {
        readEpic(entries, epic: epic, order: order, zone: zone, addressed: addressed, by: .bare)
    }
}

extension LiveHelperDaemon {
    static func ownEntries(of number: Int, feed: TrackerDocument) -> [TrackerEntry] {
        ownEntries(of: number, feed: feed, by: .bare)
    }

    static func epicWords(_ epic: TrackerDocument) -> [Int: [TrackerEntry]] { epicWords(epic, by: .bare) }

    static func stageFeed(
        of number: Int, feed: TrackerDocument, epic: TrackerDocument?, zone: TimeZone
    ) -> [TrackerEntry] {
        stageFeed(of: number, feed: feed, epic: epic, zone: zone, by: .bare)
    }
}
