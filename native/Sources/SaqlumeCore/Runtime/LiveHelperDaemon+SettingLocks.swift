import Foundation

// The settings under the owner's lock (task 560). What is in force lies in the
// helper's state, which nobody else writes; a line of the settings file shows
// it, and one that says otherwise is a proposal the owner answers with a press.

extension LiveHelperDaemon {
    /// Tells the settings desk what is in force under the lock, and puts right
    /// the lines the helper owes. The first look at the file of a helper that
    /// writes these lines owes one for every setting changed before it.
    func settleLocks(desk: SettingsDesk, files: HelperStateFile) async {
        guard !settingsStayBehind else { return }
        if settingLocks.owed == nil {
            let settled = await desk.settled
            // A file that does not read says nothing of what stands in it.
            guard settled.trouble == nil else { return }
            let locked = HelperSettings.locked(in: shared.settings(), catalog: await desk.values.catalog)
            settingLocks.owed = Set(locked.keys).subtracting(settled.reading.locked.keys)
                .subtracting(settled.reading.broken)
            keepLocks(in: files)
        }
        await confirmLocks(to: desk)
        for key in await desk.toPutBack {
            settingLocks.owed?.insert(key)
            keepLocks(in: files)
            guard let field = HelperSettings.field(key), let spec = await desk.values.catalog[key] else { continue }
            let host = await desk.values.catalog.host
            let stays = field.get(shared.settings())
            await desk.note(key, was: stays, now: stays, by: .helper, askedBy: .file, refused: spec.byDefault(host))
        }
        await payLines(desk: desk, files: files)
    }

    func confirmLocks(to desk: SettingsDesk) async {
        await desk.confirm(
            HelperSettings.locked(in: shared.settings(), catalog: await desk.values.catalog),
            owed: settingLocks.owed ?? [])
    }

    /// Writes the lines the helper owes the file. What cannot be written now is
    /// tried again once a cycle: the setting is in force all the same.
    func payLines(desk: SettingsDesk, files: HelperStateFile) async {
        for key in (settingLocks.owed ?? []).sorted() {
            guard let field = HelperSettings.field(key) else {
                settingLocks.owed?.remove(key)
                continue
            }
            let written = field.get(shared.settings())
            await confirmLocks(to: desk)
            do {
                try await desk.mirror(key)
            } catch {
                guard settingLinesTrouble != error.words else { break }
                settingLinesTrouble = error.words
                logFailure(component: "settings", operation: "write_line", error: SettingRefusal(.file(error)))
                break
            }
            settingLinesTrouble = nil
            // Changed again meanwhile: that change pays for itself.
            guard written == field.get(shared.settings()) else { continue }
            settingLocks.owed?.remove(key)
            keepLocks(in: files)
        }
        await confirmLocks(to: desk)
    }

    /// The debt is kept with the state. One that was not written down is
    /// written again with the next change, and a line paid twice is the same.
    /// Not before the settings are moved: a state file says they were
    /// (`moveSettings`), and the move writes these with it.
    func keepLocks(in files: HelperStateFile) {
        guard !settingsStayBehind else { return }
        do {
            try files.write(shared.settings(), locks: settingLocks)
            settingLocksUnkept = false
        } catch {
            guard !settingLocksUnkept else { return }
            settingLocksUnkept = true
            logFailure(component: "settings", operation: "keep_locks", error: error)
        }
    }
}
