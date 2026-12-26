import Foundation

/// The words a session is told about a place it holds for nothing while others
/// wait (task 552), in the window's language.
///
/// They start with the window's mark (`LiveHelperDaemon.windowsMark`): the
/// window types them into a console, and without it they would pass for the
/// owner's own. For the same reason they are one line.
enum PlaceNotices {
    static func text(_ place: WatchedPlace, at now: Date, in language: AppLanguage.Resolved) -> String {
        let command = shown(place)
        let since = LiveHelperDaemon.leaseClock(place.heldSince)
        let minutes = Int(now.timeIntervalSince(place.heldSince) / 60)
        let mark = LiveHelperDaemon.windowsMark
        switch (place.queue, language) {
        case let (.project(_, name), .en):
            return mark + "the helper's observation, not the owner's word. The command `\(command)` of this session"
                + " has held a place in the project's queue \"\(name)\" since \(since), \(minutes) min by now;"
                + " waiting for it: \(place.waiting). Check that it does not hang. If it goes as it should, change"
                + " nothing. If it hangs or is not needed, stop it. From now on keep in the queue only what needs its"
                + " place. No need to write to the owner about this."
        case let (.project(_, name), .ru):
            return mark + "наблюдение helper, не слово владельца. Команда `\(command)` этой сессии держит место"
                + " в очереди «\(name)» проекта с \(since), уже \(minutes) мин, за ним ждут: \(place.waiting)."
                + " Проверь, не зависла ли она. Идёт как надо — ничего не меняй. Зависла или не нужна — останови."
                + " На будущее: в очереди держи только то, чему нужно её место. Владельцу об этом писать не нужно."
        case (.machine, .en):
            return mark + "the helper's observation, not the owner's word. The command `\(command)` of this session"
                + " has held a place in the queue of heavy runs since \(since), \(minutes) min by now; runs waiting"
                + " for it: \(place.waiting); and for the last \(window) min it has hardly used the processor. If you"
                + " need its result, wait for its end and change nothing. If you do not, stop it. From now on start a"
                + " long light part (an emulator, a simulator, waiting) as a command of its own, without saqlume-run."
                + " Saqlume sees only the command's own processes: if it works in Docker or on another machine, all is"
                + " well. No need to write to the owner about this."
        case (.machine, .ru):
            return mark + "наблюдение helper, не слово владельца. Команда `\(command)` этой сессии держит место"
                + " в очереди тяжёлых прогонов с \(since), уже \(minutes) мин, за ним ждут прогонов: \(place.waiting),"
                + " а сама последние \(window) мин почти не занимает процессор. Нужен её результат — дождись конца,"
                + " ничего не меняй. Не нужен — останови. На будущее: долгую лёгкую часть (эмулятор, симулятор,"
                + " ожидание) запускай отдельной командой, без saqlume-run. Saqlume видит только процессы самой"
                + " команды: если она работает в Docker или на другой машине, всё в порядке. Владельцу об этом писать"
                + " не нужно."
        }
    }

    private static let window = Int(PlaceWatch.idleWindow / 60)

    /// The command on one line, cut as the other notes cut it.
    private static func shown(_ place: WatchedPlace) -> String {
        let words = place.command.isEmpty ? place.label : place.command.joined(separator: " ")
        let line = words.components(separatedBy: .controlCharacters.union(.newlines)).filter { !$0.isEmpty }
            .joined(separator: " ")
        return String(line.prefix(LoadRunNotices.commandLength))
    }
}
