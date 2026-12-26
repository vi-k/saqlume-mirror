import Foundation

/// The note a session is left about its heavy run past the queue (task 150,
/// design §4): one a run, by the reason it went past, in the window's
/// language.
///
/// It begins «Saqlume noticed», never «Saqlume: the owner»: the MCP rules
/// call the owner's word only those notes and the phone leases' ones. It
/// says a run of this session, not «you started»: the owner may have typed
/// the command (`!` in Claude Code).
enum LoadRunNotices {
    /// How much of the command the note quotes.
    static let commandLength = 80

    static func text(_ note: LoadRunNote, of cpus: Int, in language: AppLanguage.Resolved) -> String {
        let command = String(note.command.joined(separator: " ").prefix(commandLength))
        let cores = max(1, Int(note.cores.rounded()))
        let host = HostWords.current
        let minutes = note.minutes
        let wanted = wanted(of: note, in: language)
        switch (note.why, language) {
        case (.noWrapper, .en):
            return "Saqlume noticed (the helper's observation, not the owner's word): a heavy run in this session"
                + " went past the queue of heavy runs. `\(command)` has used about \(cores) of \(host.thisMachine)'s \(cpus)"
                + " cores\(wanted) for \(minutes) min without a place. If it is the run you meant, let it finish: do not stop or"
                + " restart it for the queue. If it is not (the whole suite in place of some files), stop it. Start the"
                + " next heavy run (full suites, model checks, full builds) through the queue:"
                + " \"$SAQLUME_RUN_BIN\" -- <command>; unset, \(host.runPath)."
        case (.noWrapper, .ru):
            return "Saqlume заметил (наблюдение helper, а не слово владельца): тяжёлый прогон в этой сессии идёт"
                + " мимо очереди тяжёлых прогонов. `\(command)` ест около \(cores) из \(cpus) ядер \(host.thisMachineRu)\(wanted) уже"
                + " \(minutes) мин без места. Если ты хотел именно его, доведи до конца: ради очереди не останавливай"
                + " и не перезапускай. Если не его (полный набор вместо нескольких файлов), останови. Следующий"
                + " тяжёлый прогон (полные сюиты, проверки моделей, полные сборки) запускай через очередь:"
                + " \"$SAQLUME_RUN_BIN\" -- <команда>; без переменной — \(host.runPath)."
        case (.sandbox, .en):
            return "Saqlume noticed (the helper's observation, not the owner's word): a heavy run in this session"
                + " went at once, past the queue of heavy runs. `\(command)` has used about \(cores) of \(cpus)"
                + " cores\(wanted) for \(minutes) min. saqlume-run was there, but this sandbox keeps it off the helper's"
                + " socket, so it could not queue. That is the owner's sandbox setting (saqlume's README, \"Heavy"
                + " runs\"), not yours to change. Let the run finish; you may tell the owner about the setting."
        case (.sandbox, .ru):
            return "Saqlume заметил (наблюдение helper, а не слово владельца): тяжёлый прогон в этой сессии пошёл"
                + " сразу, мимо очереди тяжёлых прогонов. `\(command)` ест около \(cores) из \(cpus) ядер\(wanted) уже"
                + " \(minutes) мин. saqlume-run был, но эта песочница не пускает его к сокету helper, и встать"
                + " в очередь он не смог. Это настройка песочницы владельца (README saqlume, «Heavy runs»), менять"
                + " её не тебе. Доведи прогон до конца; о настройке можно сказать владельцу."
        case (.notQueued, .en):
            return "Saqlume noticed (the helper's observation, not the owner's word): a heavy run in this session"
                + " went at once, past the queue of heavy runs. `\(command)` has used about \(cores) of \(cpus)"
                + " cores\(wanted) for \(minutes) min: saqlume-run started it without a place, as the helper did not answer"
                + " it then. Let it finish; the next heavy run goes through saqlume-run as usual."
        case (.notQueued, .ru):
            return "Saqlume заметил (наблюдение helper, а не слово владельца): тяжёлый прогон в этой сессии пошёл"
                + " сразу, мимо очереди тяжёлых прогонов. `\(command)` ест около \(cores) из \(cpus) ядер\(wanted) уже"
                + " \(minutes) мин: saqlume-run запустил его без места, потому что helper тогда ему не ответил."
                + " Доведи его до конца; следующий тяжёлый прогон — через saqlume-run, как обычно."
        }
    }

    /// Why a run that got little is called heavy: what it would take, when
    /// that is well over what it got (task 462). Nothing on a free machine.
    private static func wanted(of note: LoadRunNote, in language: AppLanguage.Resolved) -> String {
        guard note.wanted >= note.cores * 1.5 else { return "" }
        let cores = Int(note.wanted.rounded())
        switch language {
        case .en: return " (it would take about \(cores) if they were free)"
        case .ru: return " (взял бы около \(cores), будь они свободны)"
        }
    }

    /// Whose box the note goes to, and for which of its processes (design §4):
    /// a command of codex's shared server — the thread that named it, with
    /// no process, as the bridge under the server finds none of its own
    /// among its ancestors; any other — the conversation the session's hook
    /// names and the session's root, as the phone leases' notes. Nil when the
    /// session names no conversation yet.
    static func addressee(
        of note: LoadRunNote, sessions: [String: LoadRunSession]
    ) -> (holder: LeaseHolder, process: ProcessIdentity?)? {
        addressee(of: note.naming, sessions: sessions)
    }

    static func addressee(
        of naming: LoadRunNaming, sessions: [String: LoadRunSession]
    ) -> (holder: LeaseHolder, process: ProcessIdentity?)? {
        if let thread = naming.thread {
            return (.session(vendor: .codex, sessionID: thread), nil)
        }
        guard let session = sessions[naming.session],
              let conversation = session.conversation, !conversation.isEmpty else { return nil }
        return (.session(vendor: session.vendor, sessionID: conversation), session.root)
    }
}
