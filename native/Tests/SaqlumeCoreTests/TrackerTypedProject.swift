import Foundation

@testable import SaqlumeCore

/// A project's own task types laid on the disk for a case of the desk
/// (task 424, step 5 of `docs/records/2026-12-21-types-in-own-files-plan.md`):
/// its workflow file naming the list, its files of types, and the choice a
/// tracker of it gets.
enum TrackerTypedProject {
    static let post = TrackerTypeKey(rawValue: "post")!

    /// A post of two stages, the last a gate.
    static let postFile = """
        # Post {sign: comment, colour: orange}
        About a post.

        ## Draft {id: draft}
        Write it.

        ## Out {id: out, gate}
        Publish it.
        """

    /// A post whose last stage is no gate: its file does not apply.
    static let brokenPost = """
        # Post

        ## Draft {id: draft}
        Write it.
        """

    /// An addition over the standard that names the list [keys].
    static func list(_ keys: String) -> String {
        "<!-- saqlume-workflow: extends -->\n# Task {types: \(keys)}\n"
    }

    /// Lays [workflow] as the project's `.saqlume/tracker/workflow.md` and [types]
    /// as its `.saqlume/tracker/types/<key>.md` in [folder], and chooses anew, in
    /// English, with no file of the user's.
    static func choice(
        in folder: String, workflow: String, types: [String: String]
    ) throws -> TrackerWorkflowChoice {
        let fm = FileManager.default
        let tracker = folder + "/.saqlume/tracker"
        try fm.createDirectory(atPath: tracker + "/types", withIntermediateDirectories: true)
        try Data(workflow.utf8).write(to: URL(fileURLWithPath: tracker + "/workflow.md"))
        for (key, text) in types {
            try Data(text.utf8).write(to: URL(fileURLWithPath: tracker + "/types/\(key).md"))
        }
        let user = URL(fileURLWithPath: folder + "/user/workflow.md")
        return TrackerWorkflowSource(userFile: user).choose(
            project: URL(fileURLWithPath: folder), language: .en)
    }

    // MARK: - PNG bytes

    /// A chunk of a PNG: its length, type and data. The CRC is four zero
    /// bytes: the helper reads no CRC, so a test need not count one.
    static func chunk(_ type: String, _ data: Data = Data()) -> Data {
        var out = Data()
        let length = UInt32(data.count)
        out.append(contentsOf: [24, 16, 8, 0].map { UInt8((length >> $0) & 0xff) })
        out.append(contentsOf: Array(type.utf8))
        out.append(data)
        out.append(contentsOf: [0, 0, 0, 0])
        return out
    }

    static let signature = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])

    /// A PNG of one pixel of [colourType] with [before] chunks between its
    /// IHDR and its IDAT and [after] ones after the IDAT.
    static func png(colourType: UInt8, before: [Data] = [], after: [Data] = []) -> Data {
        let header = Data([0, 0, 0, 1, 0, 0, 0, 1, 8, colourType, 0, 0, 0])
        var out = signature + chunk("IHDR", header)
        for more in before { out.append(more) }
        out.append(chunk("IDAT", Data([0x78, 0x9c, 0x63, 0, 0, 0, 2, 0, 1])))
        for more in after { out.append(more) }
        out.append(chunk("IEND"))
        return out
    }

    static let tRNS = chunk("tRNS", Data([0, 0, 0, 0, 0, 0]))
}
