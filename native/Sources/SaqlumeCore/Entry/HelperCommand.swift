#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

/// The helper role's commands on Linux (task 110, design §4):
/// `saqlume-helper install [--window <path>] [--json]`, `status [--json]`,
/// `unregister [--json]` (task 415), `uninstall [--data-to-trash] [--json]`,
/// `--version`, `--help`. Without
/// arguments the program is the helper itself. The words are English, as
/// `saqlume-run`'s; the window reads `--json` and says its own.
enum HelperCommand: Equatable {
    /// [window]: the window's program, an absolute path (task 111).
    case install(json: Bool, window: String? = nil)
    case status(json: Bool)
    case unregister(json: Bool)
    case uninstall(dataToTrash: Bool, json: Bool)
    case version
    case help

    static let usageExit: Int32 = 64
    static let unsuitableExit: Int32 = 69

    /// Nil for no arguments: the helper runs.
    static func parse(_ arguments: [String]) -> Result<HelperCommand, UsageError>? {
        guard let first = arguments.first else { return nil }
        let rest = Array(arguments.dropFirst())
        switch first {
        case "--version" where rest.isEmpty: return .success(.version)
        case "--help" where rest.isEmpty, "-h" where rest.isEmpty: return .success(.help)
        case "install":
            var words = rest
            var window: String?
            if let at = words.firstIndex(of: "--window") {
                guard at + 1 < words.count, words[at + 1].hasPrefix("/"),
                      !words[at + 1].contains(where: { $0 == "\n" || $0 == "\r" })
                else { return .failure(UsageError(word: "--window")) }
                window = words[at + 1]
                words.removeSubrange(at...(at + 1))
            }
            return flags(words, allowed: ["--json"]).map { .install(json: $0.contains("--json"), window: window) }
        case "status":
            return flags(rest, allowed: ["--json"]).map { .status(json: $0.contains("--json")) }
        case "unregister":
            return flags(rest, allowed: ["--json"]).map { .unregister(json: $0.contains("--json")) }
        case "uninstall":
            return flags(rest, allowed: ["--json", "--data-to-trash"]).map {
                .uninstall(dataToTrash: $0.contains("--data-to-trash"), json: $0.contains("--json"))
            }
        default:
            return .failure(UsageError(word: first))
        }
    }

    struct UsageError: Error, Equatable {
        let word: String
    }

    private static func flags(_ words: [String], allowed: Set<String>) -> Result<Set<String>, UsageError> {
        for word in words where !allowed.contains(word) { return .failure(UsageError(word: word)) }
        return .success(Set(words))
    }

    static let usage = """
        usage: saqlume-helper                       run the helper (the service does)
               saqlume-helper install   [--window <path>] [--json]
                                                    install it as your user service and start it;
                                                    <path> is the window's program, the one
                                                    whose requests the helper takes as yours
               saqlume-helper status    [--json]    say how the service stands
               saqlume-helper unregister [--json]   stop the service and keep it from starting;
                                                    the hooks, programs and token stay,
                                                    and install brings it back
               saqlume-helper uninstall [--data-to-trash] [--json]
                                                    remove the service, its hooks and programs;
                                                    the data stays, or goes to the Trash
               saqlume-helper --version | --help

        """

    /// What a command prints and its exit code.
    struct Said: Equatable {
        var out = ""
        var err = ""
        var code: Int32 = 0
    }

    // MARK: - Words

    static func said(_ result: Result<HelperInstaller.Installed, HelperInstaller.Failure>, json: Bool) -> Said {
        switch result {
        case let .success(installed):
            if json {
                return Said(out: encode([
                    "result": .string("installed"), "version": installed.version.map(JSONValue.string) ?? .null,
                    "pid": .number(Double(installed.pid)), "changed": .bool(installed.changed),
                    "data": .string(installed.places.data.path),
                ]))
            }
            let version = installed.version.map { " \($0)" } ?? ""
            var out = "Saqlume helper\(version) is installed and running.\n"
            out += "It starts with your Plasma session."
            out += installed.ranFromInstalled ? "\n" : " This folder is no longer needed.\n"
            return Said(out: out)
        case let .failure(failure):
            let code: Int32 = if case .unsuitable = failure { unsuitableExit } else { 1 }
            if json {
                var object: [String: JSONValue] = ["result": .string("failed"), "reason": .string(reason(failure))]
                switch failure {
                case let .foreignHelper(pid): object["pid"] = .number(Double(pid))
                case let .noAnswer(state, status):
                    object["state"] = .string(state)
                    object["exit_status"] = .number(Double(status))
                case let .write(path, _), let .newlineInPath(path): object["path"] = .string(path)
                case let .systemctl(call): object["systemctl"] = .string(call.arguments.joined(separator: " "))
                case .unsuitable: break
                }
                return Said(out: encode(object), code: code)
            }
            return Said(err: words(failure), code: code)
        }
    }

    static func reason(_ failure: HelperInstaller.Failure) -> String {
        switch failure {
        case .unsuitable(.root): "root"
        case .unsuitable(.noSystemctl): "no_systemctl"
        case .unsuitable(.noManager): "no_user_manager"
        case .unsuitable(.noSession): "no_session"
        case .unsuitable(.socketAmongData): "socket_among_data"
        case .newlineInPath: "path_newline"
        case .write: "write_failed"
        case .systemctl: "systemctl_failed"
        case .foreignHelper: "foreign_helper"
        case .noAnswer: "no_answer"
        }
    }

    static let journal = "journalctl --user -u saqlume-helper"

    static func words(_ failure: HelperInstaller.Failure) -> String {
        switch failure {
        case .unsuitable(.root):
            "Not installed: run this as the user who uses Saqlume, not as root.\nNothing was changed.\n"
        case .unsuitable(.noSystemctl):
            "Not installed: this system has no systemd (systemctl was not found).\nNothing was changed.\n"
        case .unsuitable(.noManager):
            "Not installed: your user's systemd does not answer.\nNothing was changed.\n"
        case .unsuitable(.noSession):
            "Not installed: no Plasma session is open for this user.\n"
                + "Open one and run this again from it. Nothing was changed.\n"
        case .unsuitable(.socketAmongData):
            "Not installed: XDG_RUNTIME_DIR and the folder Saqlume keeps its data in name one place,\n"
                + "so removing the helper's socket would take the data with it.\n"
                + "Point them at different folders. Nothing was changed.\n"
        case let .newlineInPath(path):
            "Not installed: the folder's path has a line break in it, which systemd cannot take:\n  \(path)\n"
        case let .write(path, reason):
            "Not finished: could not write \(path): \(reason).\nRun this again once that is fixed.\n"
        case let .systemctl(call):
            "Not finished: systemctl \(call.arguments.joined(separator: " ")) failed with code \(call.code)"
                + (call.said.isEmpty ? ".\n" : ": \(call.said)\n") + "Run this again once that is fixed.\n"
        case let .foreignHelper(pid):
            "Installed, but another helper answers on its socket: process \(pid).\n"
                + "Stop that process and run this again.\n"
        case let .noAnswer(state, status):
            (state == "failed"
                ? "Installed, but the helper did not answer: it exits with code \(status).\n"
                : "Installed, but the helper did not answer: the service is \(state).\n")
                + "Its log: \(journal)\n"
        }
    }

    static func said(_ status: HelperInstaller.Status, json: Bool) -> Said {
        if json {
            var object: [String: JSONValue] = ["state": .string(status.state.rawValue)]
            if let version = status.version { object["version"] = .string(version) }
            if let pid = status.pid { object["pid"] = .number(Double(pid)) }
            if let reason = status.reason { object["reason"] = .string(reason) }
            if let places = status.places {
                object["data"] = .string(places.data.path)
                object["logs"] = .string(places.logs.path)
                object["socket"] = .string(places.socketURL.path)
                if let window = places.window { object["window"] = .string(window) }
            }
            return Said(out: encode(object))
        }
        let version = status.version.map { " \($0)" } ?? ""
        var out: String
        switch status.state {
        case .notInstalled:
            out = status.reason == "no_systemctl"
                ? "Saqlume helper is not installed: this system has no systemd.\n"
                : "Saqlume helper is not installed.\n"
        case .running:
            out = "Saqlume helper\(version) is running"
                + (status.pid.map { " (process \($0))" } ?? "")
                + (status.reason == "no_answer" ? ", but does not answer.\n" : ".\n")
        case .stopped:
            out = "Saqlume helper\(version) is installed and stopped.\n"
        case .unregistered:
            out = "Saqlume helper\(version) is unregistered: it does not start.\n"
                + "saqlume-helper install registers it again.\n"
        case .unknown:
            out = "systemd did not say how the saqlume helper stands. Try again in a moment.\n"
        case .failed:
            let code = status.reason.map { $0.replacingOccurrences(of: "exit_", with: "") } ?? "?"
            out = "Saqlume helper\(version) has failed: it exits with code \(code).\nIts log: \(journal)\n"
        }
        if let places = status.places { out += "Data: \(places.data.path)\n" }
        return Said(out: out)
    }

    static func said(
        unregistered result: Result<HelperInstaller.Unregistered, HelperInstaller.UninstallFailure>, json: Bool
    ) -> Said {
        switch result {
        case let .success(done):
            if json {
                return Said(out: encode([
                    "result": .string(done.wasInstalled ? "unregistered" : "not_installed"),
                    "data": .string(done.places.data.path),
                ]))
            }
            return Said(out: done.wasInstalled
                ? "Saqlume helper is unregistered: it is stopped and does not start.\n"
                    + "Its hooks, programs and token stay. saqlume-helper install registers it again.\n"
                : "Saqlume helper is not installed.\n")
        case let .failure(failure):
            let said = said(Result<HelperInstaller.Uninstalled, HelperInstaller.UninstallFailure>.failure(failure),
                            json: json, home: URL(fileURLWithPath: "/"))
            return json ? said : Said(
                err: said.err.replacingOccurrences(of: "Not removed:", with: "Not unregistered:"), code: said.code)
        }
    }

    /// The token's entry in the secret store, as `LinuxKeychainClient` labels it.
    static let tokenEntry = "Saqlume: telegram.bot-token.v1"
    static let claudeRemoval = "claude mcp remove --scope user saqlume"

    static func said(
        _ result: Result<HelperInstaller.Uninstalled, HelperInstaller.UninstallFailure>, json: Bool, home: URL
    ) -> Said {
        switch result {
        case let .success(done):
            if json {
                var object: [String: JSONValue] = [
                    "result": .string(done.wasInstalled ? "uninstalled" : "not_installed"),
                    "data": .string(done.places.data.path), "trashed": .bool(done.trashed),
                ]
                if let left = done.telegramLeft { object["telegram_left"] = .string(left) }
                if !done.hooksLeft.isEmpty { object["hooks_left"] = .array(done.hooksLeft.map(JSONValue.string)) }
                if done.claudeServer == .left { object["claude_server_left"] = .bool(true) }
                return Said(out: encode(object))
            }
            var out = done.wasInstalled
                ? "Saqlume helper is removed, with its hooks.\n"
                : "Saqlume helper is not installed.\n"
            switch done.telegramLeft {
            case "locked":
                out += "Left: a Telegram token may still be in your wallet, which is locked.\n"
                    + "  Unlock it and delete \"\(tokenEntry)\".\n"
            case "unavailable":
                out += "Left: Telegram was on, and no secret store answered to remove its token.\n"
                    + "  If one holds it, delete \"\(tokenEntry)\".\n"
            default: break
            }
            if !done.hooksLeft.isEmpty {
                out += "Left: hooks may still stand in these folders, whose settings cannot be read or changed.\n"
                    + "  Take the entries with saqlume-hook out by hand:\n"
                    + done.hooksLeft.map { "  \(HostWords.tilde($0, home: home.path))\n" }.joined()
            }
            if done.claudeServer == .left {
                out += "Left: Claude Code still lists the saqlume MCP server. Remove it with:\n  \(claudeRemoval)\n"
            }
            let data = HostWords.tilde(done.places.data.path, home: home.path)
            out += done.trashed ? "Your data is in the Trash.\n" : "Your data stays in \(data).\n"
            return Said(out: out)
        case let .failure(failure):
            let code: Int32 = if case .unsuitable = failure { unsuitableExit } else { 1 }
            if json {
                var object: [String: JSONValue] = ["result": .string("failed"), "reason": .string(reason(failure))]
                switch failure {
                case let .remove(path, _), let .trashElsewhere(path), let .trash(path, _):
                    object["path"] = .string(path)
                case let .systemctl(call): object["systemctl"] = .string(call.arguments.joined(separator: " "))
                case .unsuitable, .integrations: break
                }
                return Said(out: encode(object), code: code)
            }
            return Said(err: words(failure), code: code)
        }
    }

    static func reason(_ failure: HelperInstaller.UninstallFailure) -> String {
        switch failure {
        case let .unsuitable(unsuitable): reason(HelperInstaller.Failure.unsuitable(unsuitable))
        case .integrations: "integrations_failed"
        case .systemctl: "systemctl_failed"
        case .remove: "remove_failed"
        case .trashElsewhere: "trash_elsewhere"
        case .trash: "trash_failed"
        }
    }

    static func words(_ failure: HelperInstaller.UninstallFailure) -> String {
        let again = "Run this again once that is fixed.\n"
        switch failure {
        case let .unsuitable(unsuitable):
            return words(HelperInstaller.Failure.unsuitable(unsuitable)).replacingOccurrences(of: "Not installed:", with: "Not removed:")
        case let .integrations(reason):
            return "Not removed: the hooks or the Telegram token could not be taken out: \(reason).\n" + again
        case let .systemctl(call):
            return "Not finished: systemctl \(call.arguments.joined(separator: " ")) failed with code \(call.code)"
                + (call.said.isEmpty ? ".\n" : ": \(call.said)\n") + again
        case let .remove(path, reason):
            return "Not finished: could not remove \(path): \(reason).\n" + again
        case let .trashElsewhere(path):
            return "Not removed: \(path) is on another file system than your Trash. Nothing was changed.\n"
                + "Run this again without --data-to-trash, and move that folder away yourself.\n"
        case let .trash(path, reason):
            return "Not finished: could not move \(path) to the Trash: \(reason).\n" + again
        }
    }

    static func encode(_ object: [String: JSONValue]) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data = (try? encoder.encode(JSONValue.object(object))) ?? Data("{}".utf8)
        return String(decoding: data, as: UTF8.self) + "\n"
    }

    // MARK: - Running

    /// Runs [command] and says what it says.
    static func run(_ command: HelperCommand, installer: HelperInstaller, version: String) -> Said {
        switch command {
        case .version: Said(out: "saqlume-helper \(version)\n")
        case .help: Said(out: usage)
        case let .install(json, window): said(installer.install(window: window), json: json)
        case let .status(json): said(installer.status(), json: json)
        case let .unregister(json): said(unregistered: installer.unregister(), json: json)
        case let .uninstall(dataToTrash, json):
            said(installer.uninstall(dataToTrash: dataToTrash), json: json,
                 home: URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true))
        }
    }

    /// The role's entry for a command line with arguments; never returns.
    static func main(arguments: [String]) -> Never {
        switch parse(arguments) {
        case nil:
            Libc.exit(0)
        case let .failure(error):
            FileHandle.standardError.write(Data("saqlume-helper: unknown argument \(error.word)\n\(usage)".utf8))
            Libc.exit(usageExit)
        case let .success(command):
            #if os(Linux)
            let said = run(command, installer: HelperInstaller(system: .live()), version: HelperVersion.of(.main) ?? "0.0.0")
            #else
            let said = Said(err: "saqlume-helper: the commands are Linux's\n", code: unsuitableExit)
            _ = command
            #endif
            if !said.out.isEmpty { FileHandle.standardOutput.write(Data(said.out.utf8)) }
            if !said.err.isEmpty { FileHandle.standardError.write(Data(said.err.utf8)) }
            Libc.exit(said.code)
        }
    }
}

#if os(Linux)
extension InstallerSystem {
    /// This process on this system.
    static func live() -> InstallerSystem {
        let environment = ProcessInfo.processInfo.environment
        let places = HelperPlaces.fromEnvironment(
            environment, home: URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true), uid: getuid())
        var system = InstallerSystem(
            systemd: LiveSystemdUser(),
            probe: LiveHelperProbe(),
            uid: getuid(),
            running: HelperPlaces.runningExecutable(),
            runningSource: "/proc/self/exe",
            environmentPlaces: places,
            executableOf: { FileStamp(path: "/proc/\($0)/exe") },
            versionOf: { program in
                guard let said = try? ChildRun.run(program, ["--version"], patience: 5), said.code == 0 else {
                    return nil
                }
                let words = said.stdout.split(whereSeparator: \.isWhitespace)
                return words.count == 2 && words[0] == "saqlume-helper" ? String(words[1]) : nil
            })
        // The Trash of this user's `XDG_DATA_HOME`, the folder above the data's.
        system.hands = LiveUninstallHands(trashBin: FreedesktopTrash(dataHome: places.data.deletingLastPathComponent()))
        return system
    }
}
#endif
