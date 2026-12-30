import Foundation
import XCTest

@testable import SaqlumeCore

/// A type's own icon (task 424, step 4b of
/// `docs/records/2026-12-21-types-in-own-files-plan.md`): a file beside the
/// file whose `sign` names it, a regular one, at most 256 KB, a PNG with
/// transparency. One that does not pass leaves the default sign and warns in
/// the file of the tag.
final class TrackerTypeIconTests: XCTestCase {
    private var root: URL!
    private var project: URL!
    private var userFile: URL!
    private let fm = FileManager.default
    private let post = TrackerTypeKey(rawValue: "post")!

    override func setUpWithError() throws {
        try super.setUpWithError()
        root = URL(fileURLWithPath: testTemporaryRoot, isDirectory: true)
            .appendingPathComponent("icons-" + String(UUID().uuidString.prefix(8).lowercased()))
        project = root.appendingPathComponent("project", isDirectory: true)
        userFile = root.appendingPathComponent("Saqlume", isDirectory: true).appendingPathComponent("workflow.md")
        try fm.createDirectory(at: project, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? fm.removeItem(at: root)
        try super.tearDownWithError()
    }

    private func projectType(_ name: String) -> URL {
        project.appendingPathComponent(".saqlume/tracker/types").appendingPathComponent(name)
    }

    private func userType(_ name: String) -> URL {
        userFile.deletingLastPathComponent().appendingPathComponent("types").appendingPathComponent(name)
    }

    private func put(_ data: Data, at url: URL) throws {
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
    }

    private func put(_ text: String, at url: URL) throws { try put(Data(text.utf8), at: url) }

    private func choose() -> TrackerWorkflowChoice {
        TrackerWorkflowSource(userFile: userFile).choose(project: project, language: .ru)
    }

    /// A post whose heading names [sign].
    private func postFile(sign: String) -> String { "# Пост {sign: \(sign)}\n## Вышел {id: out, gate}\n" }

    private func warnings(_ choice: TrackerWorkflowChoice, _ url: URL) -> [String] {
        choice.typeFiles.first { $0.path == url.path }?.warnings.map(\.message) ?? []
    }

    // MARK: - Cases

    // A PNG with an alpha channel, and one whose tRNS stands before its IDAT,
    // is the type's icon: its absolute path and its stamp go in the choice.
    func testAPNGWithTransparencyIsTheIcon() throws {
        for (name, data) in [
            ("alpha.png", TrackerTypedProject.png(colourType: 6)), ("grey.png", TrackerTypedProject.png(colourType: 4)),
            ("trns.png", TrackerTypedProject.png(colourType: 2, before: [TrackerTypedProject.chunk("gAMA", Data([0, 0, 0xb1, 0x8f])), TrackerTypedProject.tRNS])),
        ] {
            try put(data, at: projectType(name))
            try put(postFile(sign: name), at: projectType("post.md"))
            let choice = choose()
            let type = try XCTUnwrap(choice.type(post), name)
            XCTAssertEqual(type.sign, .file(name), name)
            XCTAssertEqual(type.icon?.path, projectType(name).path, name)
            XCTAssertEqual(type.icon?.size, Int64(data.count), name)
            XCTAssertEqual(warnings(choice, projectType("post.md")), [], name)
        }
    }

    // A PNG with no alpha and no tRNS before its IDAT would be a solid
    // square: the default sign, and the file says why.
    func testAPNGWithoutTransparencyIsNoIcon() throws {
        for (name, data) in [
            ("rgb.png", TrackerTypedProject.png(colourType: 2)), ("late.png", TrackerTypedProject.png(colourType: 2, after: [TrackerTypedProject.tRNS])),
            ("palette.png", TrackerTypedProject.png(colourType: 3)),
        ] {
            try put(data, at: projectType(name))
            try put(postFile(sign: name), at: projectType("post.md"))
            let choice = choose()
            XCTAssertNil(choice.type(post)?.icon, name)
            XCTAssertNil(choice.type(post)?.sign, name)
            XCTAssertNotNil(choice.type(post)?.cycle, name)
            XCTAssertEqual(
                warnings(choice, projectType("post.md")),
                ["The icon \"\(name)\" has no transparency and would be drawn as a solid square; the default sign is drawn."],
                name)
        }
    }

    // A PNG cut short, one whose chunk runs past its end, one with another
    // signature and one with no IHDR first does not read.
    func testABrokenPNGIsNoIcon() throws {
        let whole = TrackerTypedProject.png(colourType: 2)
        var wrong = whole
        wrong[1] = 0x51
        let cases: [(String, Data)] = [
            ("cut.png", whole.prefix(20)),
            ("short.png", whole.prefix(40)),
            ("past.png", TrackerTypedProject.signature + TrackerTypedProject.chunk("IHDR", Data([0, 0, 0, 1, 0, 0, 0, 1, 8, 2, 0, 0, 0]))
                + Data([0, 0, 0x10, 0, 0x74, 0x52, 0x4e, 0x53, 1, 2])),
            ("sign.png", wrong),
            ("first.png", TrackerTypedProject.signature + TrackerTypedProject.chunk("gAMA", Data(repeating: 0, count: 13)) + TrackerTypedProject.chunk("IEND")),
            ("noidat.png", TrackerTypedProject.signature + TrackerTypedProject.chunk("IHDR", Data([0, 0, 0, 1, 0, 0, 0, 1, 8, 2, 0, 0, 0]))
                + TrackerTypedProject.chunk("IEND")),
        ]
        for (name, data) in cases {
            try put(data, at: projectType(name))
            try put(postFile(sign: name), at: projectType("post.md"))
            let choice = choose()
            XCTAssertNil(choice.type(post)?.icon, name)
            XCTAssertNil(choice.type(post)?.sign, name)
            XCTAssertEqual(
                warnings(choice, projectType("post.md")),
                ["The icon \"\(name)\" does not read as a PNG; the default sign is drawn."], name)
        }
    }

    // 256 KB is the most an icon may be; one byte more is no icon.
    func testAnIconOverTheLimitIsNoIcon() throws {
        let head = TrackerTypedProject.png(colourType: 6)
        try put(head + Data(count: 262_144 - head.count), at: projectType("edge.png"))
        try put(postFile(sign: "edge.png"), at: projectType("post.md"))
        var choice = choose()
        XCTAssertEqual(choice.type(post)?.icon?.size, 262_144)

        try put(head + Data(count: 262_145 - head.count), at: projectType("big.png"))
        try put(postFile(sign: "big.png"), at: projectType("post.md"))
        choice = choose()
        XCTAssertNil(choice.type(post)?.icon)
        XCTAssertNil(choice.type(post)?.sign)
        XCTAssertEqual(
            warnings(choice, projectType("post.md")),
            ["The icon \"big.png\" is larger than 262144 bytes; the default sign is drawn."])
    }

    // A link in types/ to a file outside it is not read, nor is a folder, and
    // a name the tag cannot have, ../x.png, is the parse's warning alone.
    func testALinkAFolderOrANameOutOfTheFolderIsNoIcon() throws {
        let outside = root.appendingPathComponent("outside.png")
        try put(TrackerTypedProject.png(colourType: 6), at: outside)
        try fm.createDirectory(at: projectType("dir.svg"), withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: projectType("link.png"), withDestinationURL: outside)
        for (name, message) in [
            ("link.png", "The icon \"link.png\" is a link; it is not read, and the default sign is drawn."),
            ("dir.svg", "The icon \"dir.svg\" is not a regular file; the default sign is drawn."),
            ("gone.svg", "The icon \"gone.svg\" is not there; the default sign is drawn."),
        ] {
            try put(postFile(sign: name), at: projectType("post.md"))
            let choice = choose()
            XCTAssertNil(choice.type(post)?.icon, name)
            XCTAssertNil(choice.type(post)?.sign, name)
            XCTAssertEqual(warnings(choice, projectType("post.md")), [message], name)
        }

        try put(TrackerTypedProject.png(colourType: 6), at: project.appendingPathComponent(".saqlume/tracker/x.png"))
        try put(postFile(sign: "../x.png"), at: projectType("post.md"))
        let choice = choose()
        XCTAssertNil(choice.type(post)?.icon)
        XCTAssertNil(choice.type(post)?.sign)
        let said = warnings(choice, projectType("post.md"))
        XCTAssertEqual(said.count, 1, "\(said)")
        XCTAssertTrue(said.first?.hasPrefix("The icon \"../x.png\" must be a file name") == true, "\(said)")
    }

    // An SVG is not read: there, a regular file, within the limit; its path
    // and stamp, the size and the time of its change, go in the choice.
    func testAnSVGGoesWithItsPathAndStamp() throws {
        let text = "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 16 16\"><circle cx=\"8\" cy=\"8\" r=\"6\"/></svg>"
        let url = projectType("megaphone.svg")
        try put(text, at: url)
        let changed = Date(timeIntervalSince1970: 1_766_000_000.25)
        try fm.setAttributes([.modificationDate: changed], ofItemAtPath: url.path)
        try put(postFile(sign: "megaphone.svg"), at: projectType("post.md"))
        let icon = try XCTUnwrap(choose().type(post)?.icon)
        XCTAssertEqual(icon, TrackerTypeIcon(path: url.path, size: Int64(text.utf8.count), modified: icon.modified))
        XCTAssertEqual(icon.modified, 1_766_000_000.25, accuracy: 0.001)
        XCTAssertTrue(icon.path.hasPrefix("/"), icon.path)

        // A change of the file changes the stamp.
        try put(text + "\n", at: url)
        XCTAssertEqual(choose().type(post)?.icon?.size, Int64(text.utf8.count + 1))
    }

    // The user's icon is looked for in the user's types/, beside the file of
    // its tag; an addition with no sign of its own takes the icon of the type
    // below from that folder, and so does a type over it; the warning of an
    // icon that does not pass is the file's of the tag.
    func testAnIconIsLookedForBesideTheFileOfItsTag() throws {
        try put(TrackerTypedProject.png(colourType: 6), at: userType("u.png"))
        // One of the project's own by the same name has no transparency.
        try put(TrackerTypedProject.png(colourType: 2), at: projectType("u.png"))
        try put(postFile(sign: "u.png"), at: userType("post.md"))
        try put("<!-- saqlume-workflow: extends -->\n## Вышел {id: out}\nПроекта.\n", at: projectType("post.md"))
        try put("<!-- saqlume-workflow: extends post -->\n# Дайджест\n", at: projectType("digest.md"))
        var choice = choose()
        XCTAssertEqual(choice.type(post)?.icon?.path, userType("u.png").path)
        XCTAssertEqual(choice.type(post)?.sign, .file("u.png"))
        XCTAssertEqual(choice.type(post)?.origin, .project)
        let digest = try XCTUnwrap(choice.type(TrackerTypeKey(rawValue: "digest")!))
        XCTAssertEqual(digest.icon?.path, userType("u.png").path)
        XCTAssertEqual(warnings(choice, projectType("post.md")), [])

        // The user's icon gone: the project's of that name is not taken, and
        // the user's file says so.
        try fm.removeItem(at: userType("u.png"))
        choice = choose()
        XCTAssertNil(choice.type(post)?.icon)
        XCTAssertNil(choice.type(post)?.sign)
        XCTAssertNil(choice.type(TrackerTypeKey(rawValue: "digest")!)?.icon)
        XCTAssertEqual(
            warnings(choice, userType("post.md")), ["The icon \"u.png\" is not there; the default sign is drawn."])
        XCTAssertEqual(warnings(choice, projectType("post.md")), [])
        XCTAssertEqual(warnings(choice, projectType("digest.md")), [])
    }

    // A sign of the set has no icon, and the standard none of its own.
    func testASignOfTheSetHasNoIcon() throws {
        try put("# Пост {sign: comment}\n## Вышел {id: out, gate}\n", at: projectType("post.md"))
        let choice = choose()
        XCTAssertEqual(choice.type(post)?.sign, .set("comment"))
        XCTAssertNil(choice.type(post)?.icon)
        for key in TrackerTypeKey.standard { XCTAssertNil(choice.type(key)?.icon, "\(key)") }
    }

    // A file picked anywhere to be a type's icon (step 8): checked as an
    // icon beside a type's file is, its name aside, and read for the copy.
    func testAPickedIconIsCheckedByItsPathAndRead() throws {
        let folder = root.appendingPathComponent("picked")
        let alpha = TrackerTypedProject.png(colourType: 6)
        try put(alpha, at: folder.appendingPathComponent("Alpha Icon.PNG"))
        try put("<svg/>", at: folder.appendingPathComponent("icon.SVG"))
        try put(TrackerTypedProject.png(colourType: 2), at: folder.appendingPathComponent("opaque.png"))
        try put(alpha, at: folder.appendingPathComponent("photo.jpg"))
        try put(Data(count: Int(TrackerTypeIcon.largest) + 1), at: folder.appendingPathComponent("large.svg"))
        try fm.createSymbolicLink(
            at: folder.appendingPathComponent("link.png"), withDestinationURL: folder.appendingPathComponent("Alpha Icon.PNG"))
        try fm.createDirectory(at: folder.appendingPathComponent("folder.svg"), withIntermediateDirectories: true)

        func picked(_ name: String) -> Result<(ext: String, bytes: Data), TrackerTypeIcon.Refusal> {
            TrackerTypeIcon.pick(folder.appendingPathComponent(name).path)
        }
        guard case .success(let png) = picked("Alpha Icon.PNG") else { return XCTFail("the PNG is refused") }
        XCTAssertEqual(png.ext, "png")
        XCTAssertEqual(png.bytes, alpha)
        guard case .success(let svg) = picked("icon.SVG") else { return XCTFail("the SVG is refused") }
        XCTAssertEqual(svg.ext, "svg")
        XCTAssertEqual(svg.bytes, Data("<svg/>".utf8))
        func refusal(_ name: String) -> TrackerTypeIcon.Refusal? {
            guard case .failure(let refusal) = picked(name) else { return nil }
            return refusal
        }
        XCTAssertEqual(refusal("opaque.png"), .opaque)
        XCTAssertEqual(refusal("photo.jpg"), .notAnIcon)
        XCTAssertEqual(refusal("large.svg"), .tooLarge)
        XCTAssertEqual(refusal("link.png"), .link)
        XCTAssertEqual(refusal("folder.svg"), .notRegular)
        XCTAssertEqual(refusal("gone.svg"), .missing)
    }
}
