#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

extension HelperInstaller {
    struct Unregistered: Equatable {
        let places: HelperPlaces
        /// Whether there was a service to take down.
        let wasInstalled: Bool
    }

    /// `saqlume-helper unregister`: the service stops and does not start
    /// again by itself, as `SMAppService.unregister` leaves it on the Mac
    /// (task 415). Only the service: the hooks, Claude Code's MCP server, the
    /// Telegram token, `bin` and `places.json` stay, so that `install` brings
    /// all of it back as it was.
    ///
    /// The unit stays enabled: it is the one trace of the installation's
    /// place (`locatedAsWritten`), and an installation from another
    /// `XDG_DATA_HOME` would make a second one without it. The mark
    /// `service-off` in the data keeps it down instead, by the unit's
    /// condition: at the session's start, after a failure and on `start`.
    func unregister() -> Result<Unregistered, UninstallFailure> {
        if system.uid == 0 { return .failure(.unsuitable(.root)) }
        if !system.systemd.isPresent { return .failure(.unsuitable(.noSystemctl)) }
        if !system.systemd.answers() { return .failure(.unsuitable(.noManager)) }
        let places = located()
        if Self.socketIsAmongData(places) { return .failure(.unsuitable(.socketAmongData)) }
        do {
            let lock = try Lock(in: places.socketFolder)
            defer { lock.release() }
            var shown = try system.systemd.show(ServiceUnit.name)
            guard shown.isLoaded, let program = shown.program else {
                return .success(Unregistered(places: places, wasInstalled: false))
            }
            // A unit an older build laid has no condition: the new one first,
            // or the mark would keep nothing down.
            let unitText: String
            do {
                unitText = try ServiceUnit.text(program: program, off: places.serviceOffURL.path)
            } catch {
                return .failure(.remove(path: program, reason: "a line break in the path"))
            }
            if try writeIfDifferent(Data(unitText.utf8), to: unitURL(places)) {
                try system.systemd.daemonReload()
            }
            try writeServiceOff(places)
            if !["inactive", "failed"].contains(shown.activeState) {
                try system.systemd.stop(ServiceUnit.name)
            }
            shown = try system.systemd.show(ServiceUnit.name)
            if shown.isFailed { try system.systemd.resetFailed(ServiceUnit.name) }
            return .success(Unregistered(places: places, wasInstalled: true))
        } catch let failure as UninstallFailure {
            return .failure(failure)
        } catch let failure as SystemctlFailure {
            return .failure(.systemctl(failure))
        } catch let failure as Failure {
            if case let .write(path, reason) = failure { return .failure(.remove(path: path, reason: reason)) }
            return .failure(.remove(path: places.data.path, reason: "\(failure)"))
        } catch {
            return .failure(.remove(path: places.data.path, reason: "\(error)"))
        }
    }

    /// The mark, owner-only, written whole.
    private func writeServiceOff(_ places: HelperPlaces) throws {
        do {
            try Data().write(to: places.serviceOffURL, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: places.serviceOffURL.path)
        } catch {
            throw UninstallFailure.remove(path: places.serviceOffURL.path, reason: error.localizedDescription)
        }
    }
}
