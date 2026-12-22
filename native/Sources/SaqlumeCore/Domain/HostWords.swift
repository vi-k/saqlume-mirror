import Foundation

/// How the helper's words to agents name the machine, the app and the place
/// of `saqlume-run` (task 110). macOS says «this Mac» and its fixed path, as
/// it always did, letter for letter; Linux says «this computer» and the path
/// its places give (`HelperPlaces`), under `~` where it lies in the home.
struct HostWords: Equatable, Sendable {
    /// «this Mac», as in «this Mac's phones».
    let thisMachine: String
    /// «the Mac», as in «the Mac is on battery».
    let theMachine: String
    /// «этого Mac», the genitive: «ядер этого Mac».
    let thisMachineRu: String
    /// «Mac», the nominative: «Mac на батарее».
    let theMachineRu: String
    /// The machine with a lid, in the sentences about it (task 113): «the
    /// Mac» and «Mac» on macOS, «the laptop» and «ноутбук» on Linux.
    let theLaptop: String
    let theLaptopRu: String
    /// «the macOS app».
    let app: String
    /// Where scripts find `saqlume-run`.
    let runPath: String
    /// The folder a program looked in for the helper, said when none answers.
    let dataPath: String

    static let mac = HostWords(
        thisMachine: "this Mac",
        theMachine: "the Mac",
        thisMachineRu: "этого Mac",
        theMachineRu: "Mac",
        theLaptop: "the Mac",
        theLaptopRu: "Mac",
        app: "the macOS app",
        runPath: "~/Library/Application Support/Saqlume/bin/saqlume-run",
        dataPath: "~/Library/Application Support")

    static func linux(home: String, places: HelperPlaces) -> HostWords {
        HostWords(
            thisMachine: "this computer",
            theMachine: "the computer",
            thisMachineRu: "этого компьютера",
            theMachineRu: "компьютер",
            theLaptop: "the laptop",
            theLaptopRu: "ноутбук",
            app: "the desktop app",
            runPath: tilde(places.binURL.appendingPathComponent("saqlume-run").path, home: home),
            dataPath: tilde(places.data.path, home: home))
    }

    /// This system's words.
    static let current: HostWords = {
        #if os(Linux)
        linux(home: NSHomeDirectory(), places: .current)
        #else
        mac
        #endif
    }()

    /// [path] with the home written `~`.
    static func tilde(_ path: String, home: String) -> String {
        let home = home.hasSuffix("/") ? String(home.dropLast()) : home
        guard !home.isEmpty, path == home || path.hasPrefix(home + "/") else { return path }
        return "~" + path.dropFirst(home.count)
    }
}
