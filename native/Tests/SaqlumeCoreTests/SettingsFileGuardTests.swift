import Foundation
import XCTest

@testable import SaqlumeCore

/// What keeps a session from writing the helper's own files (task 579).
///
/// Every case stands on a data folder of its own, with a space in its path as
/// on a Mac. `DATA` in a command stands for that path as it is, `BARE` for it
/// with the space escaped.
final class SettingsFileGuardTests: XCTestCase {
    private var root: URL!
    private var home: String { root.appendingPathComponent("home").path }
    private var data: String { home + "/Library/Application Support/Saqlume" }
    private var project: String { home + "/project" }

    override func setUpWithError() throws {
        let made = FileManager.default.temporaryDirectory.appendingPathComponent("files-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: made, withIntermediateDirectories: true)
        root = URL(fileURLWithPath: try XCTUnwrap(SettingsFilePaths.real(made.path)))
        for folder in [data, data + "/bin", project, project + "/backup", project + "/other", project + "/kept/Saqlume"] {
            try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        }
        for name in SettingsFileGuard.names + ["helper.db"] { try write("", to: data + "/" + name) }
        for file in [
            "/settings.conf", "/backup/settings.conf", "/backup/state.json", "/other/readme.md", "/new.conf",
            "/kept/Saqlume/settings.conf",
        ] { try write("a", to: project + file) }
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }

    private func write(_ text: String, to path: String) throws {
        try Data(text.utf8).write(to: URL(fileURLWithPath: path))
    }

    private func guardian(environment: [String: String] = [:]) -> SettingsFileGuard {
        SettingsFileGuard(
            data: URL(fileURLWithPath: data), environment: ["HOME": home].merging(environment) { $1 },
            language: { .en })
    }

    private func hit(_ command: String, in cwd: String? = nil) -> SettingsFileGuard.Hit? {
        guardian().hit(command: filled(command), cwd: cwd ?? project)
    }

    private func filled(_ command: String) -> String {
        command.replacingOccurrences(of: "DATA", with: data)
            .replacingOccurrences(of: "BARE", with: data.replacingOccurrences(of: " ", with: "\\ "))
    }

    private func assertRefused(
        _ commands: [String], in cwd: String? = nil, as hit: SettingsFileGuard.Hit = .file("settings.conf"),
        file: StaticString = #filePath, line: UInt = #line
    ) {
        for command in commands {
            XCTAssertEqual(self.hit(command, in: cwd), hit, command, file: file, line: line)
        }
    }

    private func assertGoes(
        _ commands: [String], in cwd: String? = nil, file: StaticString = #filePath, line: UInt = #line
    ) {
        for command in commands { XCTAssertNil(hit(command, in: cwd), command, file: file, line: line) }
    }

    // MARK: - Tools that edit

    func testAnEditOfAGuardedFileIsRefusedHoweverItIsNamed() throws {
        let link = project + "/link.conf"
        try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: data + "/settings.conf")
        for path in [
            data + "/settings.conf", data + "/state.json", data + "/settings-changes.jsonl",
            "~/Library/Application Support/Saqlume/settings.conf", data + "/bin/../settings.conf", link, "link.conf",
        ] {
            XCTAssertNotNil(guardian().refusal(editing: [path], cwd: project), path)
        }
        XCTAssertNotNil(guardian().refusal(editing: ["settings.conf"], cwd: data))
        XCTAssertNotNil(guardian().refusal(editing: ["a.txt", data + "/state.json"], cwd: project))
    }

    func testAnotherFileOfTheSameNameIsNoneOfItsBusiness() {
        for path in ["settings.conf", project + "/settings.conf", home + "/.claude/jobs/1/state.json", data + "/helper.db"] {
            XCTAssertNil(guardian().refusal(editing: [path], cwd: project), path)
        }
        XCTAssertNil(guardian().refusal(editing: ["settings.conf"], cwd: nil))
    }

    func testAFileNotThereYetIsGuarded() throws {
        try FileManager.default.removeItem(atPath: data + "/settings.conf")
        XCTAssertNotNil(guardian().refusal(editing: [data + "/settings.conf"], cwd: project))
        assertRefused(["echo x > 'DATA/settings.conf'", "cp new.conf 'DATA/settings.conf'"])
    }

    func testAFileKeptAmongDotfilesIsGuardedThereToo() throws {
        let kept = project + "/dotfiles.conf"
        try FileManager.default.removeItem(atPath: data + "/settings.conf")
        try write("", to: kept)
        try FileManager.default.createSymbolicLink(atPath: data + "/settings.conf", withDestinationPath: kept)
        XCTAssertNotNil(guardian().refusal(editing: [kept], cwd: project))
        XCTAssertNotNil(guardian().refusal(editing: [data + "/settings.conf"], cwd: project))
    }

    #if os(macOS)
    func testAnotherCaseOfTheNameIsTheSameFileOnAMac() {
        XCTAssertNotNil(guardian().refusal(editing: [data + "/Settings.conf"], cwd: project))
        assertRefused(["rm 'DATA/SETTINGS.conf'"])
    }
    #endif

    // MARK: - Commands

    func testARedirectionIntoAGuardedFileIsRefused() {
        assertRefused([
            "echo 'console.font_size = 14' >> 'DATA/settings.conf'",
            "echo x > BARE/settings.conf",
            "echo x >BARE/settings.conf",
            "echo x >| BARE/settings.conf",
            "echo x >! BARE/settings.conf",
            "make &> BARE/settings.conf",
            "make 2>> BARE/settings.conf",
            "make >& BARE/settings.conf",
            ": <> BARE/settings.conf",
            "> BARE/settings.conf",
            "cat <<'EOF' > BARE/settings.conf\na = 1\nEOF",
            "cat > BARE/settings.conf << EOF\na = 1\nEOF",
            "{ echo a; echo b; } > BARE/settings.conf",
            "(echo a; echo b) > BARE/settings.conf",
            "for i in 1 2; do echo $i; done > BARE/settings.conf",
            "if true; then echo x > BARE/settings.conf; fi",
            "true && echo x > ~/Library/Application\\ Support/Saqlume/settings.conf",
            "echo x > \"$HOME/Library/Application Support/Saqlume/settings.conf\"",
            "echo x > \"${HOME}/Library/Application Support/Saqlume/settings.conf\"",
            "bash -c 'echo x > \"DATA/settings.conf\"'",
            "eval 'echo x > BARE/settings.conf'",
            "bash <<'EOF'\necho x > BARE/settings.conf\nEOF",
            "echo \"$(date)\" | sudo tee BARE/settings.conf",
        ])
        assertRefused(["echo '{}' > 'DATA/state.json'"], as: .file("state.json"))
        assertRefused([": > 'DATA/settings-changes.jsonl'"], as: .file("settings-changes.jsonl"))
    }

    func testReadingSearchingAndCopyingOutGo() {
        assertGoes([
            "cat 'DATA/settings.conf'",
            "cat < 'DATA/settings.conf' > copy.conf",
            "grep '>' BARE/settings.conf",
            "grep -n '> x' BARE/settings.conf 2>&1",
            "grep \">\" BARE/settings.conf > found.txt",
            "sed -n '1,5p' BARE/settings.conf",
            "sed 's/a/b/' BARE/settings.conf > new.conf",
            "cp BARE/settings.conf .",
            "cp BARE/settings.conf BARE/settings.conf.bak",
            "cp BARE/settings.conf backup/",
            "rsync -a BARE/ backup/",
            "ditto BARE backup",
            "ln -s BARE/settings.conf link",
            "scp BARE/settings.conf host:settings.conf",
            "tail -f BARE/settings-changes.jsonl | tee log.txt",
            "diff BARE/settings.conf settings.conf",
            "jq . BARE/state.json 2>/dev/null",
            "perl -ne 'print if /a/' BARE/settings.conf",
            "echo 'rm BARE/settings.conf'",
            "git commit -m \"echo x > BARE/settings.conf\"",
            "# rm BARE/settings.conf",
            "cat <<'EOF' > note.md\nrm BARE/settings.conf\nEOF",
            "echo x > settings.conf",
            "rm -rf backup/settings.conf state.json",
            "rm BARE/helper.db",
            "rm -rf BARE/bin",
            "echo x > \"$UNKNOWN/settings.conf\"",
            "echo x > \"$(mktemp -d)/settings.conf\"",
            "cd /tmp && echo x > settings.conf",
            "cd \"$(mktemp -d)\" && rm -f settings.conf",
        ])
    }

    func testTheFolderAndTheVariablesOfTheLineAreFollowed() {
        assertRefused([
            "cd 'DATA' && echo x > settings.conf",
            "cd ~/Library && cd 'Application Support/Saqlume' && rm settings.conf",
            "D='DATA'; echo x > \"$D/settings.conf\"",
            "D='DATA'; F=\"$D/settings.conf\"; echo x > \"$F\"",
            "export F='DATA/settings.conf'; echo x > $F",
            "F='DATA/settings.conf' bash -c 'echo x > \"$F\"'",
            "F=a; if [ -d x ]; then F='DATA/settings.conf'; fi; echo x > \"$F\"",
            "for f in a.conf 'DATA/settings.conf'; do echo x > \"$f\"; done",
            "for f in 'DATA'/*.conf; do sed -i '' s/a/b/ \"$f\"; done",
            "echo x > \"${F:-DATA/settings.conf}\"",
            "files=(a 'DATA/settings.conf'); rm \"${files[@]}\"",
            "env -C 'DATA' tee settings.conf",
        ])
        assertGoes([
            "(cd 'DATA' && ls); echo x > settings.conf",
            "F='DATA/settings.conf'; cat \"$F\"; F=./settings.conf; echo x >> \"$F\"",
            "F='DATA/settings.conf'; grep a \"$F\" > out.txt",
        ])
        assertRefused(["rm settings.conf", "cp ~/project/new.conf ./settings.conf"], in: data)
    }

    /// A shell sets the variables of one command left to right. Many names,
    /// as an order taken from a dictionary is right by chance for a few.
    func testAVariableSetFromTheOneBeforeItIsFollowed() {
        for number in 0..<24 {
            assertRefused([
                "D\(number)='DATA' F=\"$D\(number)/settings.conf\"; echo x > \"$F\"",
                "D\(number)='DATA' F=\"$D\(number)/settings.conf\" sh -c 'echo x > \"$F\"'",
            ])
        }
    }

    func testAHeredocThatNeverClosesTakesTheRest() {
        assertGoes([
            "cat <<END-A; cat <<END-B\none\nEND-A\ntwo\nEND-B",
            "cat <<A; cat <<B; cat <<C",
        ])
        assertRefused(["cat <<A > BARE/settings.conf; cat <<B\none"])
    }

    func testTheProgramsThatWriteAreRefused() {
        assertRefused([
            "tee -a BARE/settings.conf < new.conf",
            "sed -i '' 's/a/b/' BARE/settings.conf",
            "sed -i.bak -e 's/a/b/' BARE/settings.conf",
            "gsed -Ei 's/a/b/' BARE/settings.conf",
            "sed --in-place 's/a/b/' BARE/settings.conf",
            "perl -pi -e 's/a/b/' BARE/settings.conf",
            "perl -i.bak -pe 's/a/b/' BARE/settings.conf",
            "ruby -pi -e '$_.upcase!' BARE/settings.conf",
            "truncate -s 0 BARE/settings.conf",
            "dd if=new.conf of=BARE/settings.conf",
            "cp new.conf BARE/settings.conf",
            "cp -f settings.conf BARE/",
            "cp settings.conf BARE",
            "cp -t BARE settings.conf",
            "install -m 600 new.conf BARE/settings.conf",
            "ln -sf ~/project/new.conf BARE/settings.conf",
            "mv new.conf BARE/settings.conf",
            "jq . settings.conf > tmp && mv tmp BARE/settings.conf",
            "mv BARE/settings.conf old.conf",
            "rm -f BARE/settings.conf",
            "rm BARE/*.conf",
            "unlink BARE/settings.conf",
            "nohup rm BARE/settings.conf",
            "\"$SAQLUME_RUN_BIN\" --label x -- sh -c 'rm BARE/settings.conf'",
            "ed -s BARE/settings.conf <<< 'w'",
            "scp host:settings.conf BARE/",
        ])
        assertRefused(
            ["rm -rf BARE", "rm -rf BARE/", "rm -r ~/Library", "mv BARE /tmp/old", "rm -rf ~/Library/Application*/Saq*"],
            as: .folder(data))
    }

    func testACopyOfAFolderIsJudgedByWhatItHolds() {
        assertRefused([
            "rsync -a backup/ BARE/",
            "rsync -a backup/ BARE",
            "cp -R backup/. BARE/",
            "cp backup/* BARE/",
            "ditto backup BARE",
            "cp -R kept/Saqlume ~/Library/Application\\ Support/",
            "rsync -a kept/Saqlume ~/Library/Application\\ Support",
        ])
        assertRefused(["rsync -a --delete other/ BARE/"], as: .folder(data))
        assertGoes([
            "rsync -a other/ BARE/", "cp -R other/. BARE/", "cp other/* BARE/", "ditto other BARE",
            "cp -R backup BARE/", "rsync -a backup BARE/", "rsync -an backup/ BARE/", "rsync -a host:backup/ BARE/",
        ])
    }

    func testAPatchByTheShellIsRead() {
        let patch = "*** Begin Patch\n*** Update File: DATA/settings.conf\n@@\n-a\n+b\n*** End Patch"
        assertRefused(["apply_patch <<'EOF'\n\(patch)\nEOF", "apply_patch '\(patch)'"])
        assertGoes(["apply_patch <<'EOF'\n\(patch.replacingOccurrences(of: "DATA/", with: ""))\nEOF"])
    }

    func testTheLinuxFolderIsKnownByItsVariable() throws {
        let xdg = home + "/data"
        try FileManager.default.createDirectory(atPath: xdg + "/saqlume", withIntermediateDirectories: true)
        func hit(_ command: String, _ environment: [String: String]) -> SettingsFileGuard.Hit? {
            SettingsFileGuard(
                data: URL(fileURLWithPath: xdg + "/saqlume"), environment: environment, language: { .en }
            ).hit(command: command, cwd: project)
        }
        let command = "echo x > \"$XDG_DATA_HOME/saqlume/settings.conf\""
        XCTAssertEqual(hit(command, ["HOME": home, "XDG_DATA_HOME": xdg]), .file("settings.conf"))
        XCTAssertNil(hit(command, ["HOME": home]))
        XCTAssertEqual(
            hit("echo x > \"${XDG_DATA_HOME:-$HOME/data}/saqlume/settings.conf\"", ["HOME": home]),
            .file("settings.conf"))
    }

    // MARK: - Scripts in the command

    func testAScriptThatWritesIsRefused() {
        let python = [
            "open('DATA/settings.conf', 'w').write('a')",
            "p = 'DATA/settings.conf'\ns = open(p).read()\nopen(p, 'w').write(s.replace('a', 'b'))",
            "import os\np = os.path.expanduser('~/Library/Application Support/Saqlume/settings.conf')\nwith open(p, mode='a') as f:\n    f.write('x')",
            "from pathlib import Path\nPath('DATA/settings.conf').write_text('x')",
            "from pathlib import Path\nd = Path.home() / 'Library/Application Support/Saqlume'\n(d / 'settings.conf').write_text('x')",
            "from pathlib import Path\nd = Path.home() / 'Library' / 'Application Support' / 'Saqlume'\np = d / 'settings.conf'\nt = p.read_text()\np.write_text(t)",
            "import os\nh = os.environ['HOME']\np = f\"{h}/Library/Application Support/Saqlume/settings.conf\"\nopen(p, 'r+')",
            "import os\np = os.environ['HOME'] + '/Library/Application Support/Saqlume/settings.conf'\nos.remove(p)",
            "import os\nos.replace('tmp', 'DATA/settings.conf')",
            "import shutil\nshutil.copy('new.conf', 'DATA/settings.conf')",
            "import shutil\nshutil.move('DATA/settings.conf', 'old')",
            "from pathlib import Path\nPath('prepared.tmp').replace('DATA/settings.conf')",
            "from pathlib import Path\nPath('DATA/settings.conf').unlink()",
            "from pathlib import Path\np = Path('DATA/settings.conf')\nif p.exists():\n    with p.open('w') as f: f.write('')",
            "import os\nfd = os.open('DATA/settings.conf', os.O_WRONLY | os.O_TRUNC)",
            "import os\nos.system(\"rm 'DATA/settings.conf'\")",
            "for n in ['DATA/settings.conf', 'b']:\n    open(n, 'w')",
        ]
        assertRefused(python.map { "python3 - <<'EOF'\n\($0)\nEOF" })
        assertRefused([
            "python3 -c \"open('DATA/settings.conf','w').write('a')\"",
            "python3 -c 'import sys; open(sys.argv[1], \"w\")' BARE/settings.conf",
            "python3 - BARE/settings.conf <<'EOF'\nimport sys\np = sys.argv[1]\nopen(p, 'w')\nEOF",
            "F='DATA/settings.conf'; python3 -c \"open('$F','w')\"",
            "cd BARE && python3 -c \"open('settings.conf','w')\"",
            "git commit -m \"$(cat <<'EOF'\nfix: x\nEOF\n)\" && python3 - <<'EOF'\nopen('DATA/settings.conf','w')\nEOF",
            "node -e \"require('fs').writeFileSync('DATA/settings.conf', 'a')\"",
            "node -e \"const fs=require('fs'); const p=require('os').homedir()+'/Library/Application Support/Saqlume/settings.conf'; const s=fs.readFileSync(p,'utf8'); fs.writeFileSync(p, s.replace('a','b'))\"",
            "node -e 'const p=`${process.env.HOME}/Library/Application Support/Saqlume/settings.conf`; fs.unlinkSync(p)'",
            "node -e \"require('fs').writeFileSync(process.argv[1], 'a')\" BARE/settings.conf",
            "ruby -e \"File.write('DATA/settings.conf', 'a')\"",
            "ruby -e \"p = File.join(Dir.home, 'Library/Application Support/Saqlume', 'settings.conf'); File.open(p, 'w') { |f| f.puts 1 }\"",
            "perl -e 'open(my $f, \">\", \"DATA/settings.conf\") or die;'",
            "perl -e 'my $p = \"DATA/settings.conf\"; open F, \">$p\"; print F 1;'",
            "perl -e 'unlink \"DATA/settings.conf\";'",
            "osascript -e \"do shell script \\\"rm 'DATA/settings.conf'\\\"\"",
        ])
        assertRefused(
            ["python3 -c \"import shutil; shutil.rmtree('DATA')\"", "node -e \"fs.rmSync('DATA', {recursive: true})\""],
            as: .folder(data))
    }

    func testAScriptThatOnlyReadsGoes() {
        let python = [
            "print(open('DATA/settings.conf').read())",
            "s = open('DATA/settings.conf', encoding='utf-8').read()\nopen('report.txt', 'w').write(s)",
            "import json\nd = json.load(open('DATA/state.json'))\nwith open('out.json', 'w') as f:\n    json.dump(d, f)",
            "import shutil\nshutil.copy('DATA/settings.conf', 'copy.conf')",
            "p = 'DATA/settings.conf'\nb = p + '.bak'\nopen(b, 'w').write(open(p).read())",
            "from pathlib import Path\np = Path('DATA/settings.conf')\nprint(p.parent, p.exists())\n(p.parent / 'note.txt').write_text('x')",
            "from pathlib import Path\nPath('settings.conf').write_text('x')",
            "s = 'DATA/settings.conf'.replace('settings', 'x')\nopen('a', 'w').write(s)",
            "text = \"open('DATA/settings.conf', 'w')\"\nprint(text)",
            "# open('DATA/settings.conf', 'w')\nprint(1)",
        ]
        assertGoes(python.map { "python3 - <<'EOF'\n\($0)\nEOF" })
        assertGoes([
            "python3 script.py BARE/settings.conf",
            "python3 -m json.tool BARE/state.json",
            "python3 -c 'import sys; print(open(sys.argv[1]).read())' BARE/settings.conf",
            "node -e \"console.log(require('fs').readFileSync('DATA/settings.conf','utf8'))\"",
            "node -e \"const fs=require('fs'); fs.copyFileSync('DATA/settings.conf','copy.conf')\"",
            "ruby -e \"puts File.read('DATA/settings.conf')\"",
            "perl -e 'open(my $f, \"<\", \"DATA/settings.conf\"); print <$f>;'",
        ])
    }

    // MARK: - Words and time

    func testTheRefusalNamesTheFileTheRuleAndTheWay() throws {
        let words = try XCTUnwrap(guardian().refusal(command: filled("rm 'DATA/settings.conf'"), cwd: project))
        for part in ["the app's rule, not the owner's word", "`settings.conf`", "set_setting", "describe_settings"] {
            XCTAssertTrue(words.contains(part), part)
        }
        for hit in [SettingsFileGuard.Hit.file("settings.conf"), .file("state.json"), .folder(data)] {
            let russian = AgentNotices.settingsFile(hit, in: .ru)
            XCTAssertTrue(russian.contains("не слово владельца") && russian.contains("set_setting"), russian)
        }
    }

    func testALongLineIsReadInTime() {
        let script = (0..<4_000).map { "x\($0) = open('file\($0)').read().replace('a', \"b\")" }.joined(separator: "\n")
        let line = "python3 - <<'EOF'\n\(script)\nEOF\n" + (0..<2_000).map { "echo \($0) > out\($0)" }.joined(separator: "; ")
        let started = Date()
        XCTAssertNil(hit(line))
        XCTAssertLessThan(Date().timeIntervalSince(started), 1.5)
    }
}
