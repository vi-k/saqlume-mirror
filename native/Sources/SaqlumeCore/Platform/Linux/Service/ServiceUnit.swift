import Foundation

/// The helper's user service on Linux (task 110, design §3): the text of
/// `saqlume-helper.service`, which lies in the data and is enabled by its
/// full path. Pure, so that macOS's suite checks it too.
enum ServiceUnit {
    /// The service's name, as `systemctl --user` and `journalctl` know it.
    static let name = "saqlume-helper.service"

    enum Refusal: Error, Equatable {
        /// A path systemd cannot be given on one line.
        case newlineInPath
    }

    /// The text for the program at [program].
    ///
    /// Started with the Plasma session and stopped with it
    /// (`graphical-session.target`); raised again after a failure and not
    /// after a clean exit, as `KeepAlive.SuccessfulExit=false` on macOS;
    /// stopping ends the helper alone, not the runs it started. Not started
    /// at all while the file [off] is there (`saqlume-helper unregister`,
    /// task 415): the unit stays, and with it the installation's place.
    static func text(program: String, off: String) throws -> String {
        """
        [Unit]
        Description=Saqlume helper
        PartOf=graphical-session.target
        After=graphical-session.target
        StartLimitIntervalSec=0
        ConditionPathExists=!\(try conditionPath(off))

        [Service]
        Type=exec
        ExecStart=\(try quoted(program))
        Restart=on-failure
        RestartSec=1
        RestartSteps=5
        RestartMaxDelaySec=10
        KillMode=process
        OOMPolicy=continue
        TimeoutStopSec=20
        UMask=0077

        [Install]
        WantedBy=graphical-session.target

        """
    }

    /// [path] as one word of `ExecStart`: in double quotes, with what
    /// systemd would read otherwise escaped — `\` and `"` by a backslash,
    /// `%` (a specifier) doubled, `$` (a variable) doubled.
    static func quoted(_ path: String) throws -> String {
        guard !path.contains(where: { $0 == "\n" || $0 == "\r" }) else { throw Refusal.newlineInPath }
        var out = "\""
        for character in path {
            switch character {
            case "\\": out += "\\\\"
            case "\"": out += "\\\""
            case "%": out += "%%"
            case "$": out += "$$"
            default: out.append(character)
            }
        }
        return out + "\""
    }

    /// [path] as the path of a condition: the rest of the line, a `%`
    /// (a specifier) doubled.
    static func conditionPath(_ path: String) throws -> String {
        guard !path.contains(where: { $0 == "\n" || $0 == "\r" }) else { throw Refusal.newlineInPath }
        return path.replacingOccurrences(of: "%", with: "%%")
    }

    /// The program an `ExecStart` names, as `systemctl show -p ExecStart
    /// --value` gives it: `{ path=/…/saqlume-helper ; argv[]=… ; … }`. Nil
    /// for anything else.
    static func program(inShownExecStart shown: String) -> String? {
        guard let start = shown.range(of: "path=") else { return nil }
        let rest = shown[start.upperBound...]
        guard let end = rest.range(of: " ;") else { return nil }
        let path = String(rest[..<end.lowerBound])
        return path.hasPrefix("/") ? path : nil
    }
}
