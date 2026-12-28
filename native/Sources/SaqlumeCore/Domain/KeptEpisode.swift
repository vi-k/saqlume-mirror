import Foundation

/// What a restarted helper has to know of a row that stood calling the owner,
/// or holding a job: since when, and whether they have seen it (task 550).
///
/// Until 2026-12-27 it lived in memory alone, and every restart — a build
/// shown, an update, a fall — called the owner again to the sessions they had
/// just marked seen.
struct KeptEpisode: Codable, Equatable, Sendable {
    /// When the agent's own file last said its state, by its clock. The
    /// episode is the same one only while the file says the same moment: a
    /// turn that went by while no helper ran writes another.
    var fileSaidAt: ExactMoment?
    var waitingSince: ExactMoment?
    var backgroundSince: ExactMoment?
    var jobHeldSince: ExactMoment?
    /// Of the wait or of the job, whichever the row is at.
    var attention: SessionAttention?
    /// The last question asked mid-turn that the owner has seen.
    var questionSeenThrough: ExactMoment?
    /// The row rested on the session's own work: what the owner saw was that
    /// work's delay. Nothing left to wake the session is another call.
    var onItsOwn: Bool?
    /// The stop the job's word was read behind, which no file repeats, with
    /// the moment of that word: a job that has spoken since may be in another
    /// turn.
    var stoppedAt: ExactMoment?
    var jobSaidAt: ExactMoment?

    /// Whether [other] is this but for a count of the owner's absence begun
    /// again a moment ago: it begins again at every cycle while they sit at
    /// the terminal, and is not worth a write each.
    func isWorthNoWrite(over other: KeptEpisode) -> Bool {
        var mine = self
        if let now = backgroundSince, let was = other.backgroundSince,
           abs(now.date.timeIntervalSince(was.date)) < 60 {
            mine.backgroundSince = was
        }
        return mine == other
    }
}

/// The episodes of the rows, by the rows' ids, on disk beside the settings.
/// A row's id is its process's, so a kept episode can only be of the very run
/// it was kept for.
final class KeptEpisodeBook: @unchecked Sendable {
    private struct File: Codable {
        static let currentVersion = 1
        let version: Int
        let episodes: [String: KeptEpisode]
    }

    private let url: URL
    private let lock = NSLock()
    private var kept: [String: KeptEpisode]

    init(url: URL) {
        self.url = url
        let file = (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(File.self, from: $0) }
        kept = file?.version == File.currentVersion ? file?.episodes ?? [:] : [:]
    }

    var episodes: [String: KeptEpisode] { lock.withLock { kept } }

    /// Keeps [episodes] in place of the ones before, written when they moved.
    /// One that could not be written is tried again with the next cycle.
    func keep(_ episodes: [String: KeptEpisode]) {
        lock.withLock {
            guard episodes.count != kept.count || episodes.contains(where: { id, episode in
                kept[id].map { !episode.isWorthNoWrite(over: $0) } ?? true
            }) else { return }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            guard let data = try? encoder.encode(File(version: File.currentVersion, episodes: episodes)),
                  (try? data.write(to: url, options: .atomic)) != nil else { return }
            kept = episodes
        }
    }
}
