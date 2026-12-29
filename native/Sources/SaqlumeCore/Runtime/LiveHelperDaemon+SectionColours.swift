import Foundation

// The colours of the sections of the Agents block (task 565): how they came
// from the helper's state into the settings file, and by what names a session
// and the owner tell them.

extension LiveHelperDaemon {
    /// `settings` with what the settings file says over them; the colours of
    /// the sections stay the state's while they could not be moved.
    func assembled(_ settings: Settings, _ values: SettingValues) -> Settings {
        let view = settings.taking(values)
        return sectionColoursStayBehind ? view.withSectionColours(settings.sectionColours) : view
    }

    /// Tried again once a cycle, as the settings are.
    func moveSectionColours() async {
        guard sectionColoursStayBehind, let foundation else { return }
        await moveSectionColours(of: shared.settings(), desk: foundation.settings, logger: foundation.logger)
        guard !sectionColoursStayBehind else { return }
        shared.set(settings: shared.settings().taking(await foundation.settings.values))
        await publishIncidentSnapshot()
    }

    /// Moves them once ever. A folder goes by its hash, all the state has of
    /// it, till `nameSectionColours` finds it.
    func moveSectionColours(of state: Settings, desk: SettingsDesk, logger: DiagnosticsLogger) async {
        guard await !desk.moved.contains(SectionColours.key) else {
            sectionColoursStayBehind = false
            return
        }
        let value = SectionColours.value(state.sectionColours)
        do {
            try await desk.moveOnce(value == .list([]) ? [:] : [SectionColours.key: value], of: [SectionColours.key])
            sectionColoursStayBehind = false
            guard case let .list(words) = value, !words.isEmpty else { return }
            try? logger.log(level: .info, event: "runtime.section_colours.moved", fields: [
                "component": .string("settings"), "status": .string("moved"), "count": .number(Double(words.count)),
            ])
        } catch {
            if !sectionColoursStayBehind {
                let reason = (error as? SettingsStore.Failure)?.words ?? error.localizedDescription
                try? logger.log(level: .error, event: "runtime.section_colours.not_moved", fields: [
                    "component": .string("settings"), "status": .string("waiting"), "reason": .string(reason),
                ])
            }
            sectionColoursStayBehind = true
        }
    }

    /// Calls by their paths the folders the settings file has by their hash,
    /// as soon as a session, a tracker or a pin says where they are.
    func nameSectionColours(desk: SettingsDesk) async {
        guard !sectionColoursStayBehind, case let .list(words)? = await desk.values.value(of: SectionColours.key),
              let colours = SectionColours.spec.kind(.current).colours?.words(words),
              colours.contains(where: { SectionColours.isHash($0.name) }) else { return }
        let folders = sectionFolders
        guard folders != foldersNamed else { return }
        foldersNamed = folders
        let paths = Dictionary(folders.map { (SectionColours.fold($0), $0) }, uniquingKeysWith: { first, _ in first })
        var (named, unnamed) = (0, 0)
        let renamed = colours.map { word -> String in
            guard SectionColours.isHash(word.name) else { return "\(word.colour) \(word.name)" }
            if let path = paths[word.name] { named += 1 } else { unnamed += 1 }
            return "\(word.colour) \(paths[word.name] ?? word.name)"
        }
        guard named > 0 else { return }
        // Whoever changes them meanwhile has the last word: the next cycle
        // with a new folder names them again.
        let done = try? await changeSetting(
            SectionColours.key, to: .list(renamed), from: .list(words), by: { _ in .helper })
        try? foundation?.logger.log(level: .info, event: "runtime.section_colours.named", fields: [
            "component": .string("settings"), "status": .string(done == nil ? "not_named" : "named"),
            "named": .number(Double(named)), "unnamed": .number(Double(unnamed)),
        ])
    }

    /// A press on a section's circle. `path` is its folder, when it is one:
    /// its name has only the hash of it.
    func paintSection(_ name: String, _ colour: String?, path: String?) async throws {
        guard path.map({ SectionColours.fold($0) == name }) ?? true else {
            throw HelperRouteValidationError.invalidPayload
        }
        let word = "\(colour.map(SectionColours.word) ?? "parent") \(path ?? name)"
        try await changeSetting(SectionColours.key, to: .list([word]), merging: true) { _ in .window }
    }

    /// Takes the colour off a section of the owner's that is gone. One that
    /// stays, on a full disk, paints nothing.
    func forgetSectionColour(_ id: String) async {
        let name = Settings.agentSectionFold(id)
        guard shared.settings().sectionColours.contains(where: { $0.name == name }) else { return }
        _ = try? await changeSetting(SectionColours.key, to: .list(["parent \(name)"]), merging: true) { _ in .helper }
    }

    // MARK: - Names

    /// Every folder that is or was a section: where sessions work, projects
    /// with a tracker, those pinned and those with a section of the owner's,
    /// and the folders these stand in, which are sections over several.
    private var sectionFolders: Set<String> {
        let snapshot = shared.snapshot()
        let settings = shared.settings()
        var near = Set((snapshot?.agents ?? []).flatMap { [$0.cwd, $0.project] }.compactMap { $0 })
        near.formUnion((snapshot?.unloadedSessions ?? []).flatMap { [$0.cwd, $0.project] }.compactMap { $0 })
        near.formUnion(settings.pinnedFolders + settings.agentSections.map(\.folder) + trackerState.projects)
        near = Set(near.compactMap(Self.sectionFolder))
        var all = near
        for folder in near {
            var above = folder
            while let slash = above.lastIndex(of: "/"), slash != above.startIndex {
                above = String(above[..<slash])
                guard all.insert(above).inserted else { break }
            }
        }
        return all
    }

    private static func sectionFolder(_ path: String) -> String? {
        let folder = homeRelative(path, home: FileManager.default.homeDirectoryForCurrentUser.path)
        return folder.hasPrefix("~") || folder.hasPrefix("/") ? folder : nil
    }

    /// Those of them the block has a heading for now, as far as can be told.
    private var headedFolders: Set<String> {
        let snapshot = shared.snapshot()
        let settings = shared.settings()
        let agents = snapshot?.agents ?? []
        let ids = Set(agents.map(\.id))
        // One that came out of another stands with it, wherever it works.
        let roots = agents.filter { row in row.parentSessionId.map { !ids.contains($0) } ?? true }
        func folders(_ rows: [AgentSession]) -> [String] {
            rows.compactMap { $0.project ?? $0.cwd }.compactMap(Self.sectionFolder)
        }
        let pinned = settings.pinnedFolders.compactMap(Self.sectionFolder)
        let resting = (snapshot?.unloadedSessions ?? []).map { $0.project ?? $0.cwd }
            + (snapshot?.viewers ?? []).map(\.cwd)
        let headings = SectionHeadings(
            held: Set(pinned + settings.agentSections.map(\.folder).compactMap(Self.sectionFolder)),
            rows: pinned + folders(roots) + resting.compactMap(Self.sectionFolder),
            sure: pinned + folders(roots.filter { $0.startedBy == AgentSessionOrigin.owner.rawValue }))
        return sectionFolders.filter(headings.mayHead)
    }

    /// A section of the owner's as they know it: `~/work/app#its name`. By its
    /// id where two of a folder are called the same.
    private var madeSections: [(name: String, fold: String)] {
        let sections = shared.settings().agentSections
        let names = sections.map { "\($0.folder)#\($0.name)" }
        return zip(names, sections).map { name, section in
            let fold = Settings.agentSectionFold(section.id)
            return (names.filter { $0 == name }.count > 1 ? fold : name, fold)
        }
    }

    var knownSections: [String] {
        SectionColours.own + headedFolders.sorted() + madeSections.map(\.name).sorted()
    }

    /// The name the settings file has for the section `said` is; nil when there
    /// is none, or more than one. One of `standing`, those with a colour now,
    /// may be told of whether the block has it or not: to take it off.
    func sectionNamed(_ said: String, standing: [String] = []) -> String? {
        let said = said.count > 1 && said.hasSuffix("/") ? String(said.dropLast()) : said
        let folders = headedFolders.union(standing.filter { $0.hasPrefix("~") || $0.hasPrefix("/") })
        let made = madeSections
        if SectionColours.own.contains(said) || folders.contains(said) { return said }
        if let section = made.first(where: { $0.name == said || $0.fold == said }) { return section.fold }
        if SectionColours.isHash(said) { return folders.first { SectionColours.fold($0) == said } }
        let ending = folders.filter { $0.hasSuffix("/" + said) }.map { $0 }
            + made.filter { $0.name.hasSuffix("/" + said) }.map(\.fold)
        return ending.count == 1 ? ending[0] : nil
    }

    /// `value` with the sections of the owner's by the names they gave them.
    func saidByName(_ value: SettingValue, of spec: SettingSpec) -> SettingValue {
        guard spec.key == SectionColours.key, case let .list(words) = value,
              let read = spec.kind(.current).colours?.words(words) else { return value }
        let names = Dictionary(madeSections.map { ($0.fold, $0.name) }, uniquingKeysWith: { first, _ in first })
        return .list(read.map { "\($0.colour) \(names[$0.name] ?? $0.name)" })
    }
}
