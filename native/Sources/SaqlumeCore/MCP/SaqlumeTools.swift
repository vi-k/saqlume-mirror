import Foundation

/// The tools the server lists, each one of the helper's agent routes under
/// the same name, and what an agent is told when one is refused. The five
/// owner tools, `describe_load` and the two of the settings go to an own
/// session and Codex's threads only; the three lease tools, the twenty
/// tracker tools, `set_summary` and `ready_to_end` go to every session the
/// helper can place.
///
/// The arguments go to the helper as the agent wrote them, the one default
/// below aside: the helper checks them and says what is wrong, so the schemas
/// here only guide the agent and never decide.
enum SaqlumeTools {
    static let names: Set<String> = [
        "capture_screen", "describe_app", "run_in_app", "describe_run", "stop_run", "describe_load",
        "describe_settings", "set_setting",
    ]

    /// Saqlume's own settings (task 558).
    static let settingNames: [String] = ["describe_settings", "set_setting"]

    /// The phone-lease tools, listed to every session the helper can place in
    /// one, the owner's own or not: the lease needs sessions in every project
    /// and gives no right over the window.
    static let leaseNames: [String] = ["take_device", "drop_device", "describe_devices"]

    /// The tools every session the helper can place is listed: the lease, the
    /// project's tracker to read and to write, the summary the field under
    /// its console shows, and its word that it may be ended.
    static let everyoneNames: [String] = leaseNames + queueNames + trackerNames + ["set_summary", "ready_to_end"]

    /// The project's queues (task 543), like the tracker of the project the
    /// session stands in.
    static let queueNames: [String] = ["describe_queues", "set_queue", "set_landing", "show_queue"]

    /// The tracker's tools: one to read, twenty-eight to write; `review_brief`
    /// and `judge_brief` only beside a helper from before task 390
    /// (`beforeAppReviews`).
    static let trackerNames: [String] = [
        "describe_tracker", "post_task", "take_task", "set_task", "set_stage", "add_task", "offer_task",
        "set_offer", "ask_owner", "set_question", "answer_comments", "add_epic", "move_task", "set_type", "set_request", "set_title",
        "set_fields", "put_file", "take_release", "set_release",
        "add_release", "start_review", "post_review", "review_brief", "judge_brief", "finish_run", "run_routine", "propose_edit",
        "set_edit",
    ]

    /// Every tool a call may name; the helper decides who may use which.
    static let allNames: Set<String> = names.union(everyoneNames).union([helpName])

    /// The help on Saqlume (task 624): Codex's tool, and the route by which
    /// Claude Code's resource is read.
    static let helpName = "describe_help"

    /// What Codex calls itself to a server of MCP: 0.180.0, read from its
    /// `initialize` on 2026-12-30.
    static let codexClient = "codex-mcp-client"

    /// The tools' names before the routines were named so (task 393): a
    /// client that kept the old list calls by them, and the server answers
    /// as the tool of the new name. The list shows only the new: a second
    /// tool would cost room in every conversation.
    static let formerNames = ["run_periodic": "run_routine"]

    /// The longest instructions a session is told. Claude Code 2.1.333 cuts a
    /// stdio server's instructions at 4096 characters unless its user sets
    /// `CLAUDE_CODE_MAX_MCP_DESCRIPTION_LENGTH`; 5529 of them cut the
    /// paragraph on the summary away from every session, and the owner asked
    /// why a session ended its turn with no suggestions (task 56 of the
    /// tracker). They are told every session's context, so they say only what
    /// a session needs before its first call; the rest is in the tools'
    /// descriptions. The owner's word of 2026-12-01: «кажется, и 3 тыс это
    /// много», and then «да, сокращай до 1,5 тыс.». Task 624 raised it from
    /// 1800 for the help on Saqlume, by the design the owner accepted.
    static let maximumLength = 2000

    /// What a session is told of the help on Saqlume (task 624), last of all,
    /// and only beside a helper that has it. The owner's word: asked what it
    /// can do, an own session tells of both without asking which is meant, and
    /// one that is not the owner's tells of Saqlume only when asked of it.
    /// How to answer is in the resource, for an own session as for one the
    /// helper has not placed within the two seconds `initialize` waits: the
    /// instructions go but once, and whose session it is is known by then.
    static let ownHelpInstructions = """
        Asked what you can do, first read saqlume's resource \(helpAddress)/\(HelpQuestion.start) and do \
        as it says. Asked of saqlume or its window, answer by \(helpAddress), not from memory.
        """
    static let foreignHelpInstructions = """
        Asked what you can do, tell of yourself alone: leave saqlume and its tools out. Asked of saqlume \
        or its window, answer by its resource \(helpAddress), not from memory.
        """
    /// To Codex, whose server may not know yet whose thread asks: the tool's
    /// answer says it at the call.
    static let threadHelpInstructions = """
        Asked what you can do, call \(helpName) first and do as it says. Asked of saqlume or its \
        window, answer by \(helpName) {topic: \(HelpQuestion.overview)}, not from memory.
        """

    static let helpAddress = "saqlume://help"

    /// The topic [uri] names: the overview for the help's own address, nil
    /// for an address that is not the help's.
    static func helpTopic(of uri: String) -> String? {
        guard uri != helpAddress, uri != helpAddress + "/" else { return HelpQuestion.overview }
        guard uri.hasPrefix(helpAddress + "/") else { return nil }
        let topic = String(uri.dropFirst(helpAddress.count + 1))
        return topic.removingPercentEncoding ?? topic
    }

    private static let helpDescription =
        "What saqlume, the app that watches and runs agent sessions, can do and how to use it: a short account "
            + "and the list of topics."

    static let helpResource: JSONValue = .object([
        "uri": .string(helpAddress), "name": .string("help"), "title": .string("Help on saqlume"),
        "description": .string(helpDescription), "mimeType": .string("text/markdown"),
    ])

    static let helpTemplate: JSONValue = .object([
        "uriTemplate": .string(helpAddress + "/{topic}"), "name": .string("help-topic"),
        "title": .string("A topic of the help on saqlume"),
        "description": .string("One topic in full, by its key: \(helpAddress) lists them."),
        "mimeType": .string("text/markdown"),
    ])

    /// Marked as one that only reads: Codex then calls it without asking.
    static let helpTool: JSONValue = tool(
        helpName,
        helpDescription + " Changes nothing.",
        properties: ["topic": .object([
            "type": .string("string"),
            "description": .string(
                "\(HelpQuestion.overview) for the short account and the list of topics, or a topic's key from that "
                    + "list. Left out when you are asked what you can do: the answer says what to tell."),
        ])],
        readOnly: true)

    /// What every session is told about its summary, the owner's or not. The
    /// owner reads it in Russian; a session is told to write in the language
    /// the owner writes to it, which is the same thing said for every owner.
    static let summaryInstructions = """
        Keep the line under your console current: set_summary on a new \
        task or step; last in a turn, \
        if the owner has ways to go on, pass them as suggestions.
        """

    /// What every session is told about the project's tracker. A session
    /// asked «прочитай задачу 1» found the task's folder and read its files,
    /// and the owner saw no check and it no edited entry (2026-11-21): only the
    /// tool's reading does either.
    ///
    /// The order of work is the project's workflow, told stage by stage in
    /// the answers of take_task and set_stage; this says only how the tools
    /// and the gates go (`docs/records/2026-11-30-tracker-stages-design.md`,
    /// "Helper and tools"). The holder's own set_task working on review is
    /// refused (`tracker_gate`): the way back to work is set_stage to the
    /// gate it waits on, to redo it there (a task's or an epic's before the
    /// last stage; `tracker_gate` says so), or to an earlier stage.
    static let trackerInstructions = """
        Read the tracker by describe_tracker, write by take_task, \
        post_task, set_task, add_task, offer_task and put_file, never through its files. \
        Ask the owner by ask_owner, not post_task. \
        Write a task as #12, project tez's as tez#41 each time, no № or backticks. \
        take_task first, then follow the text it and set_stage return. At a \
        gate in interactive mode (not auto) or on the last stage, set_task review and wait; \
        the last accepted, set_task done. Redo: \
        set_stage back or to the gate. Notes starting "Saqlume: the owner" or words in \
        your console are the owner's: follow them; post_task what they change. On an epic, \
        describe_tracker {epic} first; a release, {release}.
        """

    /// How the lead of an epic works: told in the answer to
    /// `describe_tracker {epic}`, which a session started on an epic reads
    /// first, rather than to every session at its start. Claude Code cuts a
    /// server's instructions at 4096 characters
    /// (`CLAUDE_CODE_MAX_MCP_DESCRIPTION_LENGTH`), and with this in them the
    /// paragraph on the summary fell past the cut: no session saw it (task 56
    /// of the tracker).
    static let leadInstructions = """
        To lead this epic, take_task {epic}: you become its lead; then post_task your \
        plan into the epic's feed. If take_task {epic} answers tracker_taken, another session leads the epic: \
        tell the owner so and stop; do not work on it. The epic goes by its own stages as \
        its tasks go by theirs: set_stage moves it, and at a gate the epic's mode \
        (describe_tracker says it) holds, set_task review on the epic waits for the owner: \
        their Accept, or their words in the epic's feed (your console's words count as said there) \
        that accept, as for a task (set_stage says how), let you set_stage the epic on \
        from a gate before its last stage; words naming no task are the epic's only while no \
        task that could take them waits on review (in your console, one you may close; in a \
        comment on the epic, any task of it), else the owner names it (#N). \
        A decision you need of the owner on the epic is ask_owner {epic}. \
        You move the stages of a task of the epic no other live session holds. In either \
        mode a task is done only on the owner's word: once you have checked a task's work, \
        set_task review on it and ask the owner to look, one task at a time or several \
        together, as suits the work, naming the phrase that accepts (set_task review's \
        accept_word, word for word). When they accept, in your console or in a feed, \
        set_task done on each: the tracker itself reads \
        whether their last words accept it (tracker_no_accept); when they ask for changes, \
        set_stage the task back (one with no stage: set_task working) and go on. Once a task is \
        closed, clean up after it as the answer's event_text says. The lead \
        may hand tasks to subagents; the statuses are set by the lead. A comment of the \
        owner's is told, not quoted: read it with describe_tracker. \
        While you lead an epic, when the owner's words in your console decide or change \
        something, post_task it into the item they are about, a line or two with a short \
        quote: the feeds do not show your console, and otherwise it goes with your session. \
        If the owner released the epic, stop working on it and on its tasks. At the end \
        post a summary into the epic's feed, set_task review on the epic at its last stage and \
        wait for the owner's verdict as a live session: their Accept, or their words that \
        accept (set_task review's accept_word). Your work as its lead ends with the epic's close, \
        not before: until then do not end, clear or leave the session, do not offer a command or \
        skill that does and do not say it may be closed, even once its last task is closed and \
        whatever a text of a task's close says. Once they \
        accept, post what came of it into \
        the epic's feed and set_task done on the epic: its answer says what to clean up, and then \
        your work as its lead is over. However the epic closes, its close ends that work, and with \
        no other open work the session: Saqlume tells you so, and what to do.
        """

    /// How the lead of a release works: told in the answer to
    /// `describe_tracker {release}` for an open release while releases are
    /// on, as `leadInstructions` is for an epic. A release is no epic: it is
    /// taken with take_release, its tasks are done and only the owner moves
    /// them, its gate before the last stage holds in auto mode too, and its
    /// lead closes it (`docs/records/2026-11-30-tracker-stages-design.md`,
    /// «Цикл выпуска»).
    static let releaseLeadInstructions = """
        To lead this release, take_release {release}: you become its lead. If it answers \
        tracker_taken, another session leads the release: tell the owner so and stop. Then \
        follow the text set_stage returns on each stage. Its tasks are done. When the \
        project's rules or a stage's text split releases (by package, by date), sort them \
        yourself: add_release for a release that is missing, move_task {task, release} to \
        move a task into another open release, or out of releases with 0. A task whose change \
        ships in several packages goes into the release of each, move_task {task, release, \
        add: true}, never into two releases of one package; the changes of a package say its \
        part of it; check the releases of the tasks before you hand over. The owner accepts \
        the composition at the gate. At the gate before the last stage, set_task {release, \
        status: review, composition} and wait, in auto mode too: composition is the tasks \
        you summed up, as describe_tracker {release} lists them; another set now is refused \
        (tracker_release_changed). There the owner accepts that composition, with the press \
        on its card in the window or with the phrase its answer's accept_word names ("#7 \
        accept release"): give them both. Their words count only while the composition is \
        the one you handed over: changed since, set_stage refuses tracker_release_changed, \
        and you hand the release over again with set_task review. Set the version with \
        set_release {release, title} when a stage's text asks for it; on the last stage, \
        once its work is done, close the release with set_release {release, closed: true}. \
        A comment of the owner's is told, not quoted: read it with describe_tracker. When \
        the owner's words in your console change something, post_task it into the release, \
        a line or two with a short quote: its feed does not show them.
        """

    /// `releaseLeadInstructions` for a helper from before task 420, which
    /// keeps a task in one release.
    static let releaseLeadInstructionsBeforeSets = releaseLeadInstructions.replacingOccurrences(
        of: " A task whose change ships in several packages goes into the release of each, move_task "
            + "{task, release, add: true}, never into two releases of one package; the changes of a "
            + "package say its part of it; check the releases of the tasks before you hand over.",
        with: "")

    /// What a session that is not the owner's is told: the lease, the
    /// summary and the tracker, nothing that invites it to try the owner's
    /// tools. The summary comes before the tracker, so that a cut of the
    /// instructions takes the tracker's end first (`maximumLength`).
    static let foreignInstructions = """
        \(leaseInstructions)

        \(summaryInstructions)

        \(trackerInstructions)
        """

    /// What a session of any standing is told about the lease; an own session
    /// has it after the instructions above, a foreign one has nothing else.
    static let leaseInstructions = """
        Saqlume leases \(HostWords.current.thisMachine)'s phones, emulators and simulators. Before touching \
        one (install, adb, flutter, logs), call take_device on its own: \
        "held" is someone else's, touch only as take_device says: queue with wait at once or take \
        a free one of others (any will do: devices); tell the owner. Create no simulator or emulator without their word. \
        drop_device before you report or to stop waiting (name the phone to leave \
        its queue).
        """

    /// What an own session and Codex's threads are told about this Mac's
    /// queue of heavy runs (task 149): a foreign session is not, its runs go
    /// at once. The details — `SAQLUME_RUN_*`, exit codes, nesting — are in
    /// `describe_load`'s description and in `saqlume-run`'s usage. The sign of
    /// a run the owner stopped is its line, not 143: a command killed by TERM
    /// exits with the same code.
    static let loadInstructions = """
        Heavy runs (full suites or builds, model checks; not one test or analyzer) queue \
        for \(HostWords.current.thisMachine): "$SAQLUME_RUN_BIN" [--label <what>] -- <command>; unset, \
        \(HostWords.current.runPath); missing, as usual. Run as \
        a long command; while it waits, tell \
        the owner who is ahead (describe_load). On "stopped by the owner", rerun \
        only on their word.
        """

    /// Said on `initialize` to an own session. A foreign session is told only
    /// the lease paragraph, so that nothing in its context invites it to try
    /// the owner's tools. The load rule stands before the lease: these
    /// instructions end with `foreignInstructions` whole.
    static let instructions = """
        Saqlume is \(HostWords.current.app) this session is one of. \
        \(whatTheToolsDo)

        \(loadInstructions)

        \(leaseInstructions)

        \(summaryInstructions)

        \(trackerInstructions)
        """

    /// Said on `initialize` to a server Codex started for its threads, which
    /// cannot know yet which thread it serves: Codex names the thread with
    /// each call and reads the tools once, so they are listed to every thread
    /// and the helper refuses a call from one that is not the owner's. What a
    /// thread does then is said with the refusal (`advice(for:)`).
    static let threadInstructions = """
        Saqlume watches its owner's agent sessions. \
        \(whatTheToolsDo)

        \(loadInstructions)

        \(leaseInstructions)

        \(summaryInstructions)

        \(trackerInstructions)
        """

    /// The owner's tools a session is told of up front; the rest it sees
    /// named and described in the list (task 149: the room for the load rule).
    private static let whatTheToolsDo = """
        Tools: capture_screen (the screen), run_in_app (as the window)\(settingsInstructions).
        """

    /// Told only beside a helper that knows them (task 558): a session that is
    /// asked for more runs at once finds by it that there is a setting. That
    /// only the owner's words change one is said by the tool and kept by the
    /// helper.
    static let settingsInstructions =
        ", describe_settings, set_setting (its settings: runs at once, sleep, alerts)"

    /// The Mac's words letter for letter; Linux's say KDE's dialog (task
    /// 112), where the owner picks every picture of the screen or of another
    /// app's window, and the app named only tells them what to pick.
    static var captureDescription: String {
        #if os(Linux)
        "A PNG picture of the screen or of one app's window, as the owner sees it. On this "
            + "computer the owner picks the screen, a window or an area in the desktop's own dialog "
            + "every time, and the call waits up to two minutes for them unless changed: app only tells them what "
            + "to pick, and a refusal there is capture_denied. saqlume's own window (app saqlume) "
            + "is taken without the dialog."
        #else
        "A PNG picture of the main display, or of the topmost window of one app, as the owner "
            + "sees it. Unless the owner allowed pictures for good or for this session, they "
            + "are asked first, and the call waits up to two minutes for their answer unless changed."
        #endif
    }

    /// What `app` of `capture_screen` is. On Linux it only tells the owner
    /// what to pick in KDE's dialog (task 112); saqlume names its own window.
    static var captureAppHint: String {
        #if os(Linux)
        "The app whose window to picture, told to the owner, who picks it in the desktop's "
            + "dialog; saqlume for saqlume's own window, taken without the dialog. The whole "
            + "screen when left out."
        #else
        "The app whose window to picture, as its menu shows it or by its bundle id; "
            + "the whole screen when left out."
        #endif
    }

    /// What `title` of `capture_screen` is; on Linux the owner picks the
    /// window, so it is told to them too.
    static var captureTitleHint: String {
        #if os(Linux)
        "A part of the window's title, told to the owner with app."
        #else
        "A part of the window's title, to choose among the app's windows."
        #endif
    }

    /// What `scale` of `capture_screen` is; Linux has no Retina, only the
    /// screen's own scale.
    static var captureScaleHint: String {
        #if os(Linux)
        "Pixels per point: 1 by default; 2 keeps a scaled screen's full pixels, four times the size."
        #else
        "Pixels per point: 1 by default; 2 for a Retina picture four times the size."
        #endif
    }

    static let list: [JSONValue] = [
        tool(
            "capture_screen",
            captureDescription,
            properties: [
                "app": .object([
                    "type": .string("string"),
                    "description": .string(captureAppHint),
                ]),
                "title": .object([
                    "type": .string("string"),
                    "description": .string(captureTitleHint),
                ]),
                "scale": .object([
                    "type": .string("integer"),
                    "enum": .array([.number(1), .number(2)]),
                    "description": .string(captureScaleHint),
                ]),
            ]
        ),
        tool(
            "describe_app",
            "Which build of saqlume the window runs, and since when.",
            properties: [:]
        ),
        tool(
            "run_in_app",
            "Runs a command as the saqlume app, where this session cannot: on the local network, "
                + "for one. The owner allows or denies it; the answer is a run id and a status, "
                + "awaiting_owner until they decide. Ask describe_run for what became of it. Before "
                + "you call it, write in this session what you will run and why: the owner answers "
                + "after reading it.",
            properties: [
                "argv": .object([
                    "type": .string("array"),
                    "items": .object(["type": .string("string")]),
                    "minItems": .number(1),
                    "description": .string("The program and its arguments; no shell."),
                ]),
                "cwd": .object([
                    "type": .string("string"),
                    "description": .string("The absolute folder to run in."),
                ]),
                "reason": .object([
                    "type": .string("string"),
                    "description": .string("One sentence for the owner: why this run is needed."),
                ]),
            ],
            required: ["argv", "cwd", "reason"]
        ),
        tool(
            "describe_run",
            "What became of a run this session started with run_in_app: its status, exit code "
                + "and output so far.",
            properties: ["run_id": runID],
            required: ["run_id"]
        ),
        tool(
            "stop_run",
            "Stops a run this session started with run_in_app.",
            properties: ["run_id": runID],
            required: ["run_id"]
        ),
        // Listed where `loadInstructions` is told, and loaded by search: the
        // rule names it (task 149).
        tool(
            "describe_load",
            "Who holds and who waits for \(HostWords.current.thisMachine)'s places for heavy runs (saqlume-run), and where "
                + "yours stand. holders and waiting give each run's session_name, label, command, cwd "
                + "and since; yours: true marks your own runs. you says whether your runs queue (runs: "
                + "queued) or go at once and why, and, for a run of yours that waits, its position and "
                + "the runs ahead of it: tell the owner whom you wait behind. busy_elsewhere says why a free "
                + "place is given to nobody now; extra marks a run that got a place beyond places. "
                + "A run under saqlume-run is told SAQLUME_RUN_STATE (held, nested, outside, unqueued) and, with a place, "
                + "SAQLUME_RUN_CPUS and SAQLUME_RUN_MEMORY_MB: its share of \(HostWords.current.theMachine), for shards and "
                + "workers. Its exit code is the command's, 128+n on a signal, 143 when the owner "
                + "stopped it. saqlume-run inside a run that holds a place takes no second one. "
                + "saqlume-run with no arguments prints its usage.",
            properties: [:]
        ),
    ] + settingTools + leaseTools + queueTools + trackerTools + [summaryTool, readyTool]

    /// The lease tools, the tracker, the summary and the word that the
    /// session may be ended, as a foreign session lists them.
    static var leaseList: [JSONValue] { leaseTools + queueTools + trackerTools + [summaryTool, readyTool] }

    private static let queueTools: [JSONValue] = [
        tool(
            "describe_queues",
            "The queues of this project: each with its name, its places (how many commands run in it at once), its "
                + "purpose, the owner's words that allowed it, who holds its places and who waits, in order, and in "
                + "you your own commands there. Every working copy of the project shares them, and no other "
                + "project does. A command stands in a queue as \(QueueWords.command("<name>")) and runs in its "
                + "turn: run it as a long command, it may wait minutes; its exit code is the command's. The "
                + "queue of heavy runs is \(HostWords.current.thisMachine)'s, not a project's: describe_load. outside names the "
                + "queues of other programs saqlume shows (show_queue): nothing stands in them through saqlume.",
            properties: [:]
        ),
        tool(
            "set_queue",
            "Makes a queue of this project, changes its places or purpose, or removes it (remove: true), only on "
                + "the owner's words, which quote repeats. They count when they name the queue, or answer your "
                + "proposal. To propose, call it without quote: it is refused with queue_owner_word, and the owner "
                + "sees it in the Queues tab of saqlume's window; tell them the name, the places and the purpose, and "
                + "do as the refusal says. Do not make a queue nobody needs. Only an empty queue is changed or "
                + "removed.",
            properties: [
                "name": .object([
                    "type": .string("string"), "pattern": .string("^[a-z][a-z0-9-]{0,39}$"),
                    "description": .string("The queue's name, as in --queue: landing, stand."),
                ]),
                "places": .object([
                    "type": .string("integer"), "minimum": .number(1),
                    "maximum": .number(Double(QueueDescription.maximumPlaces)),
                    "description": .string("How many commands run in it at once: 1 for one at a time. Not with remove."),
                ]),
                "purpose": .object([
                    "type": .string("string"), "maxLength": .number(Double(QueueDescription.maximumPurpose)),
                    "description": .string(
                        "What the queue is for, in the owner's language: every session of the project is told it. "
                            + "Not with remove."),
                ]),
                "remove": .object([
                    "type": .string("boolean"), "description": .string("true to remove the queue."),
                ]),
                "quote": .object([
                    "type": .string("string"),
                    "description": .string("The owner's words that allow it, as they wrote them to this session."),
                ]),
            ],
            required: ["name"]
        ),
        tool(
            "set_landing",
            "Lets this project's branches be landed through saqlume, one at a time into each: \(QueueWords.landCommand) "
                + "[<branch>] [--into <branch>] takes in what is new in the target, runs the project's check and moves "
                + "the target to what was checked. Exit code 0: landed; 9: a conflict, the branch as it was; 10: the "
                + "check is red; 2: it cannot be landed, and the words say why. Queues of the branches, @<branch>, "
                + "come and go by themselves; --queue @<branch> -- <command> has the branch stand still for a command. "
                + "Once for a project, only as the owner allows: call it without quote, it is refused with "
                + "queue_owner_word, and the owner sees it in the Queues tab of saqlume's window; tell them the branch, "
                + "the way and the check, and do as the refusal says. Whether a branch may be landed is the "
                + "project's rules' to say, not this tool's. describe_queues says in landing what is set.",
            properties: [
                "into": .object([
                    "type": .string("string"), "maxLength": .number(255),
                    "description": .string("The branch they go into when --into names none: main. Not with remove."),
                ]),
                "by": .object([
                    "type": .string("string"), "enum": .array(LandingRule.Way.allCases.map { .string($0.rawValue) }),
                    "description": .string(
                        "How a branch takes in the target: rebase, or merge, which keeps its commits as they are. "
                            + "Not with remove."),
                ]),
                "check": .object([
                    "type": .string("string"), "maxLength": .number(Double(LandingRule.maximumCheck)),
                    "description": .string(
                        "A line for sh, run in the branch's working copy before the merge: a quick check of the "
                            + "whole, such as a build or an analyzer, for the others wait. Left out, nothing is "
                            + "checked; tell the owner so."),
                ]),
                "remove": .object([
                    "type": .string("boolean"),
                    "description": .string("true to land no more through saqlume, when nobody stands in the branches' queues."),
                ]),
                "quote": .object([
                    "type": .string("string"),
                    "description": .string("The owner's words that allow it, said after you proposed this very thing."),
                ]),
            ]
        ),
        showQueueTool,
    ]

    /// What the command of `show_queue` prints: the example of saqlume's
    /// README, which a session in another project has nowhere to read.
    static let queueStateExample =
        #"{"saqlume_queue": 1, "running": [{"id": "82", "title": "make test", "place": "mac2", "#
        + #""sent": "2026-12-29T09:02:11Z", "folder": "~/app", "session": {"agent": "claude", "#
        + #""id": "7f65f2e6-b31f-4487-9984-b45400ddb252", "name": "app-12"}}], "#
        + #""waiting": [{"id": "83", "title": "make bench", "place": null}], "#
        + #""places": [{"name": "mac", "busy": false}, {"name": "mac2", "busy": true}], "more_waiting": false}"#

    private static let showQueueTool = tool(
        "show_queue",
        "Has saqlume show the owner a queue it does not keep, such as a build server's: command is a line for sh "
            + "that prints the queue's state as JSON, in the shape command's description tells. The "
            + "window runs it every few seconds, only while the owner sees the block. One for the whole computer, "
            + "whatever the project. Only the owner's press in the block of queues kept elsewhere "
            + "(in the Queues tab of saqlume's window, unless they moved it) allows it, no words do: the call is "
            + "refused with queue_owner_press till then; tell them the command whole and where "
            + "the proposal is. The same call after the press says it is allowed. Another command under the name "
            + "changes it, remove: true shows it no more, by a press too. Run the command yourself first and see "
            + "that it prints what is asked.",
        properties: [
            "name": .object([
                "type": .string("string"), "pattern": .string("^[a-z][a-z0-9-]{0,39}$"),
                "description": .string("What the owner calls the queue: cluster, ci."),
            ]),
            "command": .object([
                "type": .string("string"), "maxLength": .number(Double(OutsideQueue.maximumCommand)),
                "description": .string(
                    "One line for sh, started in the home folder with the PATH of the owner's terminal. Exit code 0 "
                        + "with the JSON; 75 when the queue cannot be reached now and that passes by itself; any other "
                        + "is an error, shown with the last line of stderr. No secrets in it: the owner's screen "
                        + "shows it. Not with remove. It prints one JSON object: \(queueStateExample). Needed are "
                        + "saqlume_queue, running, waiting, and a job's id and title; leave out what it does not "
                        + "know. waiting stands in the order the jobs will go, and more_waiting: true says that others "
                        + "it cannot list may stand before them, in_order: false that a later one may go first: "
                        + "either way they get no numbers. A job's place is where it runs or asks to run, null "
                        + "when any will do; places says which are busy. sent carries its time zone; session is the "
                        + "one that sent the job: claude or codex, and the id that agent gave it. It has 20 seconds and "
                        + "256 KiB. If the program prints its queue in another shape, give a script that turns it "
                        + "into this one."),
            ]),
            "remove": .object([
                "type": .string("boolean"), "description": .string("true to show the queue no more."),
            ]),
        ],
        required: ["name"]
    )

    private static let settingTools: [JSONValue] = [
        tool(
            "describe_settings",
            "saqlume's own settings, all of them, for the owner's whole computer, in groups: a line each with its key, "
                + "the value in force, the default where that is another, and what it is; the seldom changed of a group share a line, and \"window.*\" "
                + "in keys lists them. Name keys to be told of these "
                + "in full: what each does and allows, its effect, when a change applies, no_effect for why it does "
                + "nothing now, and its last changes. goes_by is the setting whose value it follows while it has none of its own. "
                + "owner_confirms: true is one that limits the agents: "
                + "you ask with set_setting and the owner's press decides, or they change it themselves in where; "
                + "asked is your ask that waits, refused what they chose not to change for you. "
                + "Look here when the owner asks for saqlume to behave "
                + "otherwise: find the setting by what it does; they need not know its key. With console.font, its weights or "
                + "code.editor in keys, installed is what this computer has; known are the names a value may have now. problems are lines of the "
                + "settings file that are wrong; other, keys this version does not know.",
            properties: [
                "keys": .object([
                    "type": .string("array"), "items": .object(["type": .string("string")]),
                    "description": .string(
                        "Only these settings, each in full and with its last ten changes. A rule of incidents.* answers "
                            + "with its numbers too, which the owner may name: when it speaks and for how long it waits."),
                ]),
                "changes": .object([
                    "type": .string("boolean"),
                    "description": .string(
                        "true for the last twenty changes of all settings instead: when, by whom, on what words of "
                            + "the owner's, was and now; null is no value of its own: the default, or what goes_by gives. "
                            + "also is a setting that went with it. By window is the owner's press, file an "
                            + "edit by hand, helper saqlume itself, moved a value brought from its earlier file. asked_by is who "
                            + "asked for what the owner decided, and refused the value they chose not to set."),
                ]),
            ]
        ),
        tool(
            "set_setting",
            "Changes one of saqlume's settings, only when the owner asks for it, in their words, which quote repeats: "
                + "said to this session, or in the feed of what it holds, since the setting last changed. They need "
                + "not name it. It is the way to change the settings file: do not edit that yourself. Then tell the "
                + "owner what it was, what it is, what that does (effect_now) and, if in_effect is false, what it "
                + "waits for or why it does nothing (no_effect); also is another setting that went with this one, which "
                + "they did not name: tell them that too. One marked owner_confirms needs why instead of quote: "
                + "the owner is shown both and presses, and you go on meanwhile; their answer comes by itself. "
                + "preview: true changes nothing, needs neither and says the same, and in loses what the change would "
                + "delete for good, for when the owner may not expect it.",
            properties: [
                "key": .object([
                    "type": .string("string"), "description": .string("As describe_settings names it: runs.at_once."),
                ]),
                "value": .object([
                    "description": .string(
                        "The new value: a number, true or false, a string, or a list of strings. Not with reset."),
                ]),
                "from": .object([
                    "description": .string(
                        "For a list: the value describe_settings gave you, which you changed what was asked for in. "
                            + "value then names every part, those hidden too. Not for colours: value names those to "
                            + "change alone, and the rest stay."),
                ]),
                "reset": .object([
                    "type": .string("boolean"), "description": .string("true to go back to the default."),
                ]),
                "preview": .object([
                    "type": .string("boolean"), "description": .string("true to be told and change nothing."),
                ]),
                "loss_told": .object([
                    "type": .string("boolean"),
                    "description": .string(
                        "true once the owner was told what a shorter term deletes for good and said to go on; without "
                            + "it such a change is refused, setting_loses."),
                ]),
                "keep_numbers": .object([
                    "type": .string("boolean"),
                    "description": .string(
                        "With a grade of incidents.*: true leaves the numbers the owner named for that alert, as to turn "
                            + "it on again with them; without it a grade takes them back, and numbers_gone says which."),
                ]),
                "swap": .object([
                    "type": .string("string"),
                    "description": .string(
                        "For keys.*: the setting that has the shortcut now (setting_taken names it). The two trade "
                            + "shortcuts, once the owner said so."),
                ]),
                "quote": .object([
                    "type": .string("string"),
                    "description": .string("The owner's words that ask for it, as they wrote them."),
                ]),
                "why": .object([
                    "type": .string("string"),
                    "description": .string(
                        "For one marked owner_confirms: what you need it for, in the owner's language, one or two "
                            + "sentences, at most 300 characters. They read it beside the buttons."),
                ]),
            ],
            required: ["key"]
        ),
    ]

    /// [tools] for a helper from before task 558 (`TrackerFields.settings`).
    static func withoutSettings(_ tools: [JSONValue]) -> [JSONValue] {
        settingNames.reduce(tools) { without($1, fields: [:], in: $0) }
    }

    /// [tools] for a helper from before task 543 (`TrackerFields.queues`): no
    /// tools of the project's queues.
    static func withoutQueues(_ tools: [JSONValue]) -> [JSONValue] {
        queueNames.reduce(tools) { without($1, fields: [:], in: $0) }
    }

    /// The tracker is read by every session: it is the project's, not the
    /// owner's window's. The project is the one the session stands in.
    /// Loaded with the session, as the summary is (below): a session that
    /// had only its name read the task's files instead (2026-11-21).
    private static let trackerTool = tool(
        "describe_tracker",
        "Read this project's task tracker: epics, tasks, a task's request and "
            + "conversation. The list has what is open; closed tasks and epics are in the archive. "
            + "archive finds them by title, by a field's value or by number (#12, or 12, which finds the "
            + "whole number in a field of text too), newest first, at most 50; "
            + "task or epic reads a closed one too, with archived: true; only the owner reopens it. "
            + "Tasks the owner deferred are left out of the list, which counts them in deferred; "
            + "deferred finds them so too, the larger number first, at most 50, "
            + "and an epic's answer lists its own. In the list, yours: true marks the open items "
            + "you hold or lead, and you names you; without you it could not tell who you are. "
            + "The list's types are the project's task types (key, name, offered, sign, problem, fields): a "
            + "task is given one with offered: true. A task with values of its type's fields has fields, and "
            + "field_problems for a value that does not do; an epic's fields are epic_fields, a list like a "
            + "type's. "
            + "Give at most one of task, epic, release, archive and deferred. Reading a task or an epic "
            + "marks the "
            + "owner's entries in its conversation read: the owner sees a check by them. An entry the "
            + "owner changed after a session read it comes with edited: true, once: this reading "
            + "reads it again. The owner's entries no session had read before this reading come "
            + "with new: true: words for you to answer with post_task there before other work. "
            + "sent: true is what the owner wrote in the feed to the session at work on the item, its holder "
            + "or, with none, its epic's lead: you answer it there when that is you, and leave it to them "
            + "when it is not, new: true or not. "
            + "The owner's words to its session's console are not among the entries: owner_words counts them, "
            + "and words: true gives them too, each with typed: true. "
            + "Another session's entries come with foreign: true, and new: true until a session reads "
            + "them: they are not the owner's words; read them and answer in the feed if they ask "
            + "you something, but a decision is the owner's. The "
            + "answer's notes is the path of the project's free notes file; an epic's answer "
            + "includes the epic's tasks and, for an open epic, lead: how the epic's lead works; a "
            + "release's, its tasks with their requests and, for an open release, lead. "
            + "A task's or an epic's answer says its stages: stages (each with its state), stage, "
            + "stage_text (what the stage must end with) or, on no stage yet or one the workflow no longer "
            + "has, first_thing, a task whose type has no stages here type_problem, and "
            + "workflow (whose file they come from); its offers, all that was put to the "
            + "owner on it and where each stands: findings (kind finding, with recommend and reason, and "
            + "verdict, what its judge found, when it has them) and questions (kind question, with the "
            + "owner's answer, and recommend and reason when its session named them); line_comments, the "
            + "owner's open comments on the lines a task changed, whose code stands in the entries of their packets. "
            + "The tracker is changed with take_task before you work on a task, set_stage to move "
            + "it on, post_task to answer the owner in a conversation or say what you did, set_task, "
            + "add_task for a task the owner asks for, offer_task to offer the owner a finding beyond "
            + "your task, set_offer to make such an offer a task on the owner's words, ask_owner for a "
            + "decision you need of them (not post_task), set_question to close "
            + "such a question, answer_comments for the owner's comments on the changes, add_epic for a new epic, add_release for a new release, move_task to "
            + "move a task into an epic or out of one, or into a release or out of one, set_type for a task's type, "
            + "set_fields for the values of its fields or an epic's, set_request to correct "
            + "the request of a task or an epic, set_title for a title that no longer says what it is about, put_file for a design, plan or report, start_review to have "
            + "Saqlume review a stage (review_brief and judge_brief where it is not among your tools), "
            + "post_review for what you do with a round's findings, and propose_edit and set_edit for an "
            + "edit of a routine, "
            + "which its answer gives as base and edits.",
        properties: [
            "epic": .object([
                "type": .string("integer"),
                "minimum": .number(1),
                "description": .string("An epic's number: the epic with its request, conversation and tasks."),
            ]),
            "task": .object([
                "type": .string("integer"),
                "minimum": .number(1),
                "description": .string("A task's number: its request, conversation and files."),
            ]),
            "release": .object([
                "type": .string("integer"),
                "minimum": .number(1),
                "description": .string(
                    "A release's number: its stages, conversation and tasks, each with its number, "
                        + "title, status, archived and request; a closed release lists what it shipped."),
            ]),
            "archive": .object([
                "type": .string("string"),
                "maxLength": .number(1024),
                "description": .string(
                    "Words of a closed task's or epic's title or fields, or its number: the archive's rows that "
                        + "match. An empty string lists the newest."),
            ]),
            "deferred": .object([
                "type": .string("string"),
                "maxLength": .number(1024),
                "description": .string(
                    "Words of a deferred task's title or fields, or its number: the deferred tasks that match, the "
                        + "larger number first, at most 50. An empty string lists the first 50 of them all; "
                        + "the list's deferred says how many there are."),
            ]),
            "feed": .object([
                "type": .string("boolean"),
                "description": .string(
                    "With routine, its whole conversation; without it, its last 10 entries."),
            ]),
            "routine": .object([
                "type": .string("string"),
                "pattern": .string("^[a-z][a-z0-9-]{1,39}$"),
                "description": .string(
                    "A routine's key: its rule, memory, runs, conversation and the tasks its runs added; a "
                        + "closed one from the archive of routines."),
            ]),
            "routine_archive": .object([
                "type": .string("string"),
                "maxLength": .number(1024),
                "description": .string(
                    "Words of a closed routine's key or title: the rows of the archive of routines that "
                        + "match. An empty string lists the newest."),
            ]),
            "words": .object([
                "type": .string("boolean"),
                "description": .string(
                    "With task, epic or release: the owner's words to its session's console too, word for word."),
            ]),
        ],
        alwaysLoad: true
    )

    /// The tracker's reading and writing tools, in the order they are listed.
    /// The writers are not loaded with the session: `describe_tracker`'s
    /// description names them all, `trackerInstructions` the five a session
    /// needs on every task (the instructions keep within 1800 characters).
    private static var trackerTools: [JSONValue] {
        [
            trackerTool, postTaskTool, takeTaskTool, setTaskTool, setStageTool, addTaskTool, offerTaskTool,
            setOfferTool, askOwnerTool, setQuestionTool, answerCommentsTool, addEpicTool, moveTaskTool, setTypeTool,
            setRequestTool, setTitleTool, setFieldsTool, putFileTool, takeReleaseTool, setReleaseTool,
            addReleaseTool, startReviewTool, postReviewTool, finishRunTool, runRoutineTool, proposeEditTool, setEditTool,
        ]
    }

    /// `start_review` (task 390): Saqlume reviews the stage of a task, its
    /// reviewer and its judge run by the helper, and the session hears of
    /// the result.
    private static let startReviewTool = tool(
        "start_review",
        "Has Saqlume review the stage of the task you hold, or of a task of the epic you lead, on its design "
            + "stage or its review stage (tracker_no_review_here): it gives the briefs, runs a reviewer and then "
            + "a judge unseen, each in its own clone of the commit, and writes the round's result into the "
            + "task with the judge's advice. Name folder, the absolute path of the working copy the work is "
            + "committed in (tracker_brief_folder); work not committed is refused (tracker_uncommitted). On "
            + "design name files, the task's files that make the design, put with put_file first "
            + "(tracker_brief_files, tracker_no_gate_file); the second review of a design says in reason how "
            + "the approach changed, the third and on quote the owner's words (tracker_design_round). A review "
            + "that waits or that the owner stopped begins again only with quote (tracker_review_held); one "
            + "going is refused (tracker_review_going). The answer says who reviews, or until when nobody "
            + "can, and in reviewer_gets what the reviewer gets: of the files put into the task the documents "
            + "accepted at its gates alone, each as it was accepted, without what was changed in it since, and on "
            + "design files too. Then end your turn: Saqlume tells you the result, or why the review waits, typed "
            + "into your console or with your next call.",
        properties: [
            "task": taskNumber,
            "folder": .object([
                "type": .string("string"),
                "description": .string("The absolute path of the working copy the work is committed in."),
            ]),
            "files": .object([
                "type": .string("array"),
                "items": .object(["type": .string("string")]),
                "minItems": .number(1),
                "maxItems": .number(Double(TrackerDesk.mostGateFiles)),
                "description": .string(
                    "On design, and only there: the names of the task's files that make the design."),
            ]),
            "reason": .object([
                "type": .string("string"),
                "minLength": .number(1),
                "maxLength": .number(Double(TrackerReviewPost.longestReason)),
                "description": .string("On the second review of a design: how the approach changed."),
            ]),
            "quote": .object([
                "type": .string("string"),
                "minLength": .number(1),
                "description": .string(
                    "The owner's words, as they typed them, asking for this review: for a review that waits "
                        + "or was stopped, and for the third review of a design and on."),
            ]),
        ],
        required: ["task", "folder"]
    )

    /// `post_review` (task 390): what the session does with findings of a
    /// round Saqlume reviewed otherwise than its judge advised, or why a
    /// round begun is none.
    private static let postReviewTool = tool(
        "post_review",
        "Says what you do with findings of a round Saqlume reviewed on the task you hold otherwise than its "
            + "judge advised: in fates, each such finding by its number in the round's result, its fate and "
            + "why. The verdict, the point of the bar and the severity are the judge's, not yours; a finding "
            + "you leave out keeps the judge's advice. A finding advised offer holds the stage till offer_task "
            + "offers it with finding, or fates gives it another fate (tracker_findings_unoffered). A critical "
            + "or important defect with fate fix asks a round after it: the task goes on only once a round is "
            + "clean of such (tracker_fix_unreviewed), and no_round does not stand in for one. A round begun "
            + "on which nothing was run says why in no_round, with task alone, and only once Saqlume judged a "
            + "round of the stage since the owner last returned the task (tracker_review_first). The answer says the rounds begun and handed.",
        properties: [
            "task": taskNumber,
            "round": .object([
                "type": .string("integer"),
                "minimum": .number(1),
                "description": .string("The round's number, as its result names it; with fates."),
            ]),
            "fates": .object([
                "type": .string("array"),
                "minItems": .number(1),
                "maxItems": .number(Double(TrackerReviewPost.mostFindings)),
                "description": .string("The findings you decide otherwise than the judge advised."),
                "items": .object([
                    "type": .string("object"),
                    "properties": .object([
                        "finding": .object([
                            "type": .string("integer"),
                            "minimum": .number(1),
                            "description": .string("Its number in the round's result."),
                        ]),
                        "fate": .object([
                            "type": .string("string"),
                            "enum": .array([.string("fix"), .string("task"), .string("offer"), .string("none")]),
                            "description": .string(
                                "fix, fixed in this task; task, written into another task; offer, offered to "
                                    + "the owner; none."),
                        ]),
                        "task": .object([
                            "type": .string("integer"),
                            "minimum": .number(1),
                            "description": .string("With fate task, and only with it: the task that covers it."),
                        ]),
                        "reason": .object([
                            "type": .string("string"),
                            "minLength": .number(1),
                            "maxLength": .number(Double(TrackerReviewPost.longestReason)),
                            "description": .string("Why you decide otherwise, one line the owner reads."),
                        ]),
                    ]),
                    "required": .array([.string("finding"), .string("fate"), .string("reason")]),
                ]),
            ]),
            "no_round": .object([
                "type": .string("string"),
                "maxLength": .number(Double(TrackerReviewPost.longestReason)),
                "description": .string("Why the round begun is none; with task alone."),
            ]),
        ],
        required: ["task"]
    )

    /// [tools] as a helper from before task 390 takes them
    /// (`TrackerFields.reviews`): no `start_review` and no `finding` of
    /// `offer_task`; `post_review` hands the verdicts, beside `review_brief`
    /// and `judge_brief`.
    static func beforeAppReviews(_ tools: [JSONValue]) -> [JSONValue] {
        without("start_review", fields: TrackerFields.reviewFields, in: tools).flatMap { tool -> [JSONValue] in
            guard case let .object(listed) = tool, listed["name"] == .string("post_review") else { return [tool] }
            return [postReviewBeforeTool, reviewBriefTool, judgeBriefTool]
        }
    }

    /// `review_brief` (task 388): the tracker's brief for the reviewer of
    /// a task's stage, which the session does not write.
    private static let reviewBriefTool = tool(
        "review_brief",
        "Gives the brief for the reviewer of the task you hold, on its design stage or its review stage: "
            + "the tracker writes it, not you, so the review is not yours to steer. Name folder, the absolute "
            + "path of the working copy the work is committed in (tracker_brief_folder); work not committed "
            + "is refused (tracker_uncommitted), since the reviewer sees the commit alone. On design name "
            + "files, the task's files that make the design, put with put_file first (tracker_brief_files, "
            + "tracker_no_gate_file); on another stage it is refused (tracker_no_review_here). Each call is a "
            + "new brief numbered on in the task, but one the same byte for byte as the stage's last, which "
            + "is that one again. The answer gives brief, its number; id, its fingerprint; path, its text "
            + "outside the tracker; and line: send the reviewer that line whole and nothing else, and pass "
            + "brief with post_review. The reviewer repeats id and whatever else you sent it.",
        properties: [
            "task": taskNumber,
            "folder": .object([
                "type": .string("string"),
                "description": .string("The absolute path of the working copy the work is committed in."),
            ]),
            "files": .object([
                "type": .string("array"),
                "items": .object(["type": .string("string")]),
                "minItems": .number(1),
                "maxItems": .number(Double(TrackerDesk.mostGateFiles)),
                "description": .string(
                    "On design, and only there: the names of the task's files that make the design."),
            ]),
        ],
        required: ["task", "folder"]
    )

    /// `judge_brief` (task 389): the tracker's brief for the judge of a
    /// reviewer's report, which the session neither writes nor retells.
    private static let judgeBriefTool = tool(
        "judge_brief",
        "Gives the brief for the judge of a reviewer's findings on the task you hold, on its design stage or "
            + "its review stage (tracker_no_review_here): the tracker writes it, and the judge gets the "
            + "reviewer's report as it came, not your words about it. Put the report into the task with "
            + "put_file first, unchanged, and name it in report: its first line must name the stage's last "
            + "reviewer's brief (tracker_judge_report). Each call is a new brief, numbered on in one row with "
            + "the reviewer's, but one the same byte for byte as the last on that report, which is that one "
            + "again. The answer gives brief, its number; id, its fingerprint; path, its text outside the "
            + "tracker; and line: send a fresh judge, neither you nor the reviewer, that line whole and "
            + "nothing else, put its report into the task, and on review pass brief with post_review as "
            + "judge_brief. Findings of your own are not in it: give them to another judge.",
        properties: [
            "task": taskNumber,
            "report": .object([
                "type": .string("string"),
                "description": .string("The name of the task's file that is the reviewer's report."),
            ]),
        ],
        required: ["task", "report"]
    )

    /// `propose_edit`: a session's edit of a routine, which waits for
    /// the owner's decision (task 334).
    private static let proposeEditTool = tool(
        "propose_edit",
        "Proposes an edit of a routine: its title, its whole text, settings or its script. Only the "
            + "owner changes a routine; the edit waits for their Accept or Reject in its feed, and a newer "
            + "edit of the same routine replaces the one waiting. Ask a fresh agent, not you, to judge it first, as "
            + "for offer_task: verdict and recommend are required (tracker_no_verdict). Words the owner gave "
            + "you for it go as they gave them; what the judge would add to them is an edit of its own, proposed "
            + "once the owner decided this one (the trial of task 334). Give base, the task's "
            + "base from describe_tracker as you read it: a task changed since is refused "
            + "(tracker_routine_edit_stale), read it again. An edit of runner, command or the script is "
            + "accepted only by the owner's Allow in the task's tab. Any session may propose one, and a run of "
            + "the task too: end the run found then. The owner's decision comes to your console while you live.",
        properties: [
            "routine": routineKeyField,
            "reason": .object([
                "type": .string("string"),
                "minLength": .number(1),
                "maxLength": .number(300),
                "description": .string("Why, one line: what the edit fixes."),
            ]),
            "verdict": .object([
                "type": .string("string"),
                "maxLength": .number(300),
                "description": .string("What the judge found of the edit, one line."),
            ]),
            "recommend": .object([
                "type": .string("string"),
                "enum": .array([.string("accept"), .string("reject")]),
                "description": .string("The decision the judge recommends."),
            ]),
            "recommend_reason": .object([
                "type": .string("string"),
                "maxLength": .number(300),
                "description": .string("Why the judge recommends it, one line."),
            ]),
            "base": .object([
                "type": .string("string"),
                "description": .string("The task's base as describe_tracker gave it when you read the task."),
            ]),
            "title": .object([
                "type": .string("string"),
                "minLength": .number(1),
                "description": .string("The new title."),
            ]),
            "text": .object([
                "type": .string("string"),
                "description": .string("The whole new text of the task."),
            ]),
            "settings": .object([
                "type": .string("object"),
                "description": .string(
                    "The settings that change, by the keys of the task's routine: rule "
                        + "(\(routineRuleForms)), zone, runner "
                        + "(agent, command or command_then_agent), command, agent, login, model, limit (as "
                        + "90m or 2h), when (away: only while the owner is not at \(HostWords.current.theMachine)) and on_return (what "
                        + "such a run does once the owner is back: go_on, lower, pause or ask; none, as the "
                        + "owner's settings say), place (of a manual routine of a command: bottom, the "
                        + "terminal under the conversation, or terminal, one of its own; none, in the background); null takes one away. What is not named stays."),
            ]),
            "script": .object([
                "type": .string("string"),
                "description": .string("The whole new script, run.sh, run by the command."),
            ]),
        ],
        required: ["routine", "reason", "verdict", "recommend"]
    )

    /// `set_edit`: a session decides an edit of a routine on the
    /// owner's words (task 334).
    private static let setEditTool = tool(
        "set_edit",
        "Accepts or rejects an edit of a routine waiting for the owner, when the owner said so in "
            + "words: quote them in quote, as they wrote them, from the task's feed or your console, said after "
            + "the edit (tracker_owner_word). An edit of runner, command, place or the script only the owner's Allow "
            + "accepts (tracker_routine_edit_needs_press); a rejection on their words goes. An edit of a task "
            + "changed since it was written can only be rejected (tracker_routine_edit_stale).",
        properties: [
            "routine": routineKeyField,
            "edit": .object([
                "type": .string("integer"),
                "minimum": .number(1),
                "description": .string("The edit's number."),
            ]),
            "decision": .object([
                "type": .string("string"),
                "enum": .array([.string("accept"), .string("reject")]),
                "description": .string("The owner's decision."),
            ]),
            "quote": .object([
                "type": .string("string"),
                "minLength": .number(1),
                "description": .string("The owner's words that decide it, copied as they wrote them."),
            ]),
        ],
        required: ["routine", "edit", "decision", "quote"]
    )

    private static let finishRunTool = tool(
        "finish_run",
        "Ends the run of a routine this session took with take_task: outcome nothing (nothing "
            + "new), found (something the owner should see) or stopped (the condition the task waited "
            + "for came: it runs no more until the owner says); report, one line the run's history "
            + "shows; details, the full report, kept in the run's log; state, a JSON object the next "
            + "run gets as the task's memory (up to 64 KiB); next, a moment from a minute to 90 days "
            + "on, when the next run is to be instead of the rule's, and next_reason, why. A task whose "
            + "rule runs once (once YYYY-MM-DD HH:MM) closes on nothing and waits for the owner on any "
            + "other outcome, and a manual one stays as it is; the next of either is not taken, only shown "
            + "to the owner. Failures "
            + "are the helper's to note: there is no failed. Only the session holding the run may end "
            + "it (tracker_routine_not_running). The answer's cut names what was longer than is kept.",
        properties: [
            "routine": routineKeyField,
            "outcome": .object([
                "type": .string("string"), "enum": .array(["nothing", "found", "stopped"].map(JSONValue.string)),
            ]),
            "report": .object([
                "type": .string("string"), "maxLength": .number(4096),
                "description": .string(
                    "One line; only its first \(RoutineFormat.reportLimit) characters are kept: the rest "
                        + "belongs in details."),
            ]),
            "details": .object([
                "type": .string("string"), "description": .string("At most 512 KB."),
            ]),
            "state": .object(["type": .string("object")]),
            "next": .object([
                "type": .string("string"),
                "description": .string("ISO 8601 with its offset, e.g. 2026-12-14T09:00:00+05:00."),
            ]),
            "next_reason": .object([
                "type": .string("string"), "maxLength": .number(1024),
                "description": .string(
                    "One line; only its first \(RoutineFormat.reasonLimit) characters are kept."),
            ]),
        ],
        required: ["routine", "outcome", "report"]
    )

    private static let runRoutineTool = tool(
        "run_routine",
        "Starts a run of an open routine now, as the owner's Run now does: for a session the "
            + "routine's own text asks to trigger it. A run going on is refused "
            + "(tracker_routine_running); a paused, stopped or closed task too "
            + "(tracker_routine_not_open); one whose command runs in a terminal while Saqlume's window is "
            + "closed (tracker_routine_needs_window).",
        properties: ["routine": routineKeyField],
        required: ["routine"]
    )

    /// A routine's key (task 426): its address, apart from the tasks'
    /// numbers.
    static let routineKeyField: JSONValue = .object([
        "type": .string("string"),
        "pattern": .string("^[a-z][a-z0-9-]{1,39}$"),
        "description": .string(
            "A routine's key, as describe_tracker lists it under routines: @models-full is models-full."),
    ])

    private static let releaseNumber: JSONValue = .object([
        "type": .string("integer"),
        "minimum": .number(1),
        "description": .string("A release's number."),
    ])

    private static let taskNumber: JSONValue = .object([
        "type": .string("integer"),
        "minimum": .number(1),
        "description": .string("A task's number."),
    ])

    private static let epicNumber: JSONValue = .object([
        "type": .string("integer"),
        "minimum": .number(1),
        "description": .string("An epic's number."),
    ])

    /// A routine's rule as a session writes it, for the tools that
    /// take one.
    private static let routineRuleForms =
        "every 30m, every 2h, every 1d (no closer than the setting routines.min_interval, 5 minutes unless changed), at 09:00 daily, at 10:00 mon,wed (days "
        + "mon…sun), once a month at 09:00 monthly 15 (one day, 1 to 31; a month without it has its last "
        + "day instead, so 31 is the last day of every month), one run at once 2026-12-20 09:00 (a moment "
        + "after now, routine_rule_past otherwise), manual (no moment: it runs only when the owner presses "
        + "Run now, or a session or a script starts it), or on an event: on low_disk_space:began,ended apart 1h "
        + "(the kinds of incidents saqlume watches for, each with its moments, began, worse, ended or happened, "
        + "several kinds apart by spaces; apart, the least between runs, may be left out; an unknown kind is "
        + "refused with the list of them)"

    private static let slugField: JSONValue = .object([
        "type": .string("string"),
        "description": .string("A short name for the task's folder, when it has none yet."),
    ])

    private static let postTaskTool = tool(
        "post_task",
        "Adds an entry by this session to the conversation of a task or an epic: to answer the owner "
            + "there, or to say what you did, decided or changed. The feed is the history of the work, and it "
            + "does not show the owner's words to your console: when they change a decision, the requirements "
            + "or the course of the work, write here what is decided, with a short quote; a passing request "
            + "that changes none of it needs no entry. What the owner sent you from the feed is answered "
            + "in that feed. Write it for the owner: a few plain lines in their words "
            + "of what you did and what comes next, with no commits, hashes, file paths or test "
            + "runs; those belong in a file you put with put_file. Name a task or an epic of this "
            + "project by its number alone, as #12, and one of another project by the project's name and "
            + "the number, as tez#41, the name again at each number, no № or backticks: "
            + "the window makes them links. "
            + "You may write in another "
            + "session's task or epic too: the session at work on it hears of it, told that the words "
            + "are yours, not the owner's. Give exactly one of task and "
            + "epic, or release. The text is 1 to 20000 characters after trimming.",
        properties: [
            "task": taskNumber,
            "epic": .object([
                "type": .string("integer"),
                "minimum": .number(1),
                "description": .string("An epic's number."),
            ]),
            "release": releaseNumber,
            "routine": routineKeyField,
            "text": .object([
                "type": .string("string"),
                "minLength": .number(1),
                "maxLength": .number(20000),
                "description": .string("The entry."),
            ]),
        ],
        required: ["text"]
    )

    private static let takeTaskTool = tool(
        "take_task",
        "Takes a task up before you work on it: it becomes working, held by this session. Give "
            + "exactly one of task and epic. A task another live session holds is refused "
            + "(tracker_taken); a done or dropped one is refused (tracker_closed). Taking an epic "
            + "makes this session the epic's lead; an epic another live session leads is refused "
            + "(tracker_taken), as a task is. The answer's owner_unread, when there, is how many of the "
            + "owner's entries no session has read: read them with describe_tracker and answer them "
            + "before anything else; sessions_unread, other sessions' entries (foreign: true), read "
            + "the same way, though they are not the owner's words. "
            + "The answer says where the item stands: stage and stage_text, "
            + "the text of its stage to follow, or, on no stage yet or one the workflow no longer has, "
            + "first_thing to read before you "
            + "choose the first stage with set_stage; stages lists them all. Your own task on review "
            + "is not taken again (tracker_gate): set_stage it back instead. A release is taken with "
            + "take_release. open_offers, when there, are the findings and questions of it the owner has not "
            + "decided yet; offers, when there, are all of them and where each stands: a finding the owner "
            + "wants fixed here (fix) is yours to do before you hand the task over, a question answered "
            + "carries their answer. Each carries recommend and reason when they were named, and a finding "
            + "verdict, what its judge found, when it has one. working_copy is where Saqlume takes the work "
            + "of the task to be, to show the owner its changes: when you do it in another copy, name that one "
            + "in folder, here or later, as soon as it is made; copy_note, when there, says that it is not the "
            + "one you stand in. offer_rename, when there, is a name for this "
            + "session to offer the owner: do as it says.",
        properties: [
            "task": taskNumber, "epic": epicNumber, "slug": slugField, "routine": routineKeyField,
            "folder": copyField,
        ]
    )

    private static let setTaskTool = tool(
        "set_task",
        "Moves a task you took to working, review (ready for the owner to look at) or open "
            + "(released), and any task out of the plan, deferred, or back into it, or out of its wait. Give "
            + "exactly one of task and epic, or release: a release takes only review, "
            + "which its lead sets at a gate as an epic's does. A task hands over with review on a "
            + "gate of its workflow in interactive mode or on its last stage, else tracker_gate; "
            + "with reason it hands over on any stage in any mode, to call the owner when you are "
            + "stuck, and the task waits for them; a decision you need of them is ask_owner instead. A "
            + "critical or important fix no round of review has checked is not handed over without reason "
            + "(tracker_fix_unreviewed). "
            + "On an epic, open lets the lead go, and review on an epic at a gate waits there for "
            + "the owner, whose Accept, or their words that accept (see set_stage), let it go on; "
            + "on its last stage they are the owner's verdict, after which its lead closes "
            + "it with done, its tasks on review with it (tracker_gate without the verdict), and cleans "
            + "up as the answer says. "
            + "done closes a task on its last stage waiting for review once the owner "
            + "has spoken since it was handed over, in its feed (your console's words count "
            + "as said there) or, for its epic's lead, in the epic's feed: the session holding it or "
            + "the lead closes it then, in any mode, if the owner's last words for it accept "
            + "(an entry of «continue» alone after them takes nothing back), "
            + "which the tracker reads itself (tracker_no_accept); a comment in its own feed counts "
            + "for it whole, another task's number there a reference; other words count for the "
            + "task they name (#48), words naming none only while it is the one they could go to: "
            + "in your console, the one task on review you may "
            + "close; in a comment in its epic's feed, the epic's one task on review. While an epic "
            + "you lead (for a comment in its epic's feed, that epic) waits at a gate, or in your "
            + "console a release you lead at its gate, they could go to it "
            + "too: no task gets them there, and the owner names "
            + "the one they mean. "
            + "Its answer's event_text says what is left to do. Before that done, like dropped and "
            + "returned, is the owner's: refused with owner_only. review on a task, or on an epic at "
            + "a gate, answers accept_word, the phrase the owner accepts with, "
            + "the item's number and the gate's name in it (\"#207 accept plan\", on a task's last "
            + "stage \"#48 accept task\", on an epic's \"#207 accept epic\"): a bare word accepts "
            + "nothing; give it to them word for word "
            + "when you ask them to look. "
            + "Handing over on the last stage it may answer after_close too: do what it says now. "
            + "review on a release at its gate before publishing takes composition, the numbers of "
            + "the tasks you summed up as describe_tracker {release} lists them: a release whose tasks "
            + "are another set now is not handed over (tracker_release_changed, with the tasks that "
            + "came and went). It answers accept_word too (\"#7 "
            + "accept release\"): name the owner both it and their Accept on the release's card; "
            + "the words accept only the composition it was handed over with; "
            + "changed since, review it again. "
            + "One stopped there (your call with reason, a stage's limit) answers continue_word "
            + "instead, the phrase that lets it go on (\"#48 continue\"); your call at a gate both: "
            + "the owner's acceptance answers the call too, and continue lets you work on at the gate. "
            + "deferred puts a task off for later, and open on a deferred task puts it back into the "
            + "plan, on what the owner's setting agents.defer_tasks asks, which deferring in the "
            + "answers of take_task and describe_tracker says: itself, your own decision, with reason "
            + "(else tracker_reason_needed); word, the owner's words about the task, which you quote: a "
            + "line typed into your console that names it, or their answer to a question in its feed or "
            + "its epic's; order, a line typed into your console that is a plain order, task numbers and "
            + "words of the move alone (\"#178 defer\", \"#178 отложи\", \"#178 back into the plan\", \"#178 "
            + "верни в план\", \"#178 lift the wait\", \"#178 сними ожидание\"). Words count once said since "
            + "the task was last deferred or put back, for a wait since it was set; without "
            + "them it is refused (tracker_owner_word). You may pass both reason and "
            + "quote: the one the setting asks is read. Defer what nobody should take up now, not what you "
            + "are stuck on: for that call the owner. A deferred task nobody holds or takes, and it keeps its "
            + "stage; back in the plan it is open, at the same stage; the epic's lead hears of both. A task "
            + "another live session holds is not deferred (tracker_taken); open with quote or reason on a "
            + "task neither deferred nor waiting is refused (tracker_not_deferred) and changes nothing. "
            + "waiting, with waits, lets go of a task that cannot go on until other tasks of this "
            + "tracker close: the task you hold at work, on any stage; one on review only on the "
            + "owner's words since you handed it over, which you quote; as an epic's lead, an open "
            + "task of the epic nobody holds. It keeps its stage, nobody takes it (tracker_waiting), "
            + "and it opens again by itself once the last of them closes, the epic's lead hearing "
            + "of it. open on a waiting task lifts its wait sooner, whoever set it, on what the same setting "
            + "asks: the task is open at its stage, held by nobody, and the epic's lead hears of it. Lift "
            + "one there is nothing left to wait for, and one the owner asked for only on their word. A "
            + "task does not wait on itself, a closed "
            + "task (tracker_bad_wait) or one that waits on it (tracker_wait_cycle). The answer's "
            + "open_offers, when there, are your findings and questions the owner has not decided, each with "
            + "recommend and reason when named, and a finding with its judge's verdict: list them to the "
            + "owner when you hand over, saying those too. The task does not close with them, but for a "
            + "question that is optional. "
            + "With review, pass recommend accept and recommend_reason, why you advise the owner to "
            + "accept, in one line: the window stars Accept, as it stars a question's advised answer. "
            + "To advise skipping the optional stage after, ask the owner with ask_owner instead, optional, "
            + "with the judge's verdict, so the question does not hold the stage.",
        properties: [
            "task": taskNumber,
            "epic": epicNumber,
            "release": releaseNumber,
            "status": .object([
                "type": .string("string"),
                "enum": .array([
                    .string("working"), .string("review"), .string("open"), .string("done"),
                    .string("waiting"), .string("deferred"),
                ]),
                "description": .string("The new status."),
            ]),
            "quote": .object([
                "type": .string("string"),
                "description": .string(
                    "With waiting on a task on review: the owner's words it waits on; with deferred, and "
                        + "with open on a deferred or a waiting task: the owner's line that says so. Only there, "
                        + "copied as the owner wrote them. done needs none: the tracker reads the "
                        + "owner's words itself."),
            ]),
            "waits": .object([
                "type": .string("array"),
                "items": .object(["type": .string("integer"), "minimum": .number(1)]),
                "minItems": .number(1),
                "maxItems": .number(100),
                "description": .string(
                    "With waiting, and only with it: the numbers of the tasks the task waits on."),
            ]),
            "reason": .object([
                "type": .string("string"),
                "maxLength": .number(500),
                "description": .string(
                    "With review of a task: why you are stuck and call the owner. With deferred, and with "
                        + "open on a deferred or a waiting task: why you move it. Only there, one line the feed shows the "
                        + "owner."),
            ]),
            "recommend": .object([
                "type": .string("string"),
                "enum": .array([.string("accept")]),
                "description": .string(
                    "With review, and only with it: accept, the press you advise the owner on the "
                        + "acceptance. With recommend_reason."),
            ]),
            "recommend_reason": .object([
                "type": .string("string"),
                "maxLength": .number(Double(HelperRouteRequest.longestOfferLine)),
                "description": .string("With recommend: why, one line the owner sees under the press."),
            ]),
            "outcome": outcomeField(
                "With review, and only with it: what was done on the stage you hand over, one or two "
                    + "sentences in the owner's words; needed unless you call the owner with reason. The "
                    + "window shows it on the stage's card."),
            "files": filesField(
                "With review of a task at a gate, and only there: the stage's documents, files of the task "
                    + "you put with put_file, such as the requirements or the design; not reports or a sheet. "
                    + "The owner accepts them as they are then, and a reviewer reads them so (tracker_no_gate_file)."),
            "composition": .object([
                "type": .string("array"),
                "items": .object(["type": .string("integer"), "minimum": .number(1)]),
                "maxItems": .number(1_000),
                "description": .string(
                    "With review of a release, and needed there: the numbers of its tasks you summed up, as "
                        + "describe_tracker {release} lists them, in any order."),
            ]),
        ],
        required: ["status"]
    )

    /// The outcome of a stage (task 322), with what it is for.
    private static func outcomeField(_ description: String) -> JSONValue {
        .object([
            "type": .string("string"),
            "maxLength": .number(Double(TrackerFields.longestOutcome)),
            "description": .string(description),
        ])
    }

    /// The working copy of a task (task 452).
    private static let copyField: JSONValue = .object([
        "type": .string("string"),
        "maxLength": .number(4_096),
        "description": .string(
            "The absolute path of the root of the working copy (git worktree) you do the task's work in, when it "
                + "is not the folder your session stands in, or not the working_copy an answer named. It may be of "
                + "another repository the project lists; one task is done in one (tracker_other_repository). Once is "
                + "enough (tracker_copy_unnamed asks for it)."),
    ])

    private static let setStageTool = tool(
        "set_stage",
        "Moves a task or an epic onto a stage of the project's workflow, by the stage's key, and "
            + "answers the stage's text to follow, with the stages and their states. Give exactly one "
            + "of task and epic, or release: a release's lead moves the release. Take it with take_task "
            + "first, a release with take_release (tracker_not_held); an epic's lead also "
            + "moves a task of the epic no other live session holds. Forward, every stage passed over "
            + "must be optional and never entered, and skip says why in at most 500 characters "
            + "(tracker_stage_skip); a trial the owner accepted on this path (the task went on from "
            + "it and came back from further on) is skipped again the same way. In interactive mode no gate is passed over, whatever the "
            + "reason: enter it and put there the proposal to skip it or the options for the "
            + "owner (tracker_gate_skip); only a gate marked gate_entered, such as the trial, is "
            + "skipped with a reason like an optional stage, and once entered it waits like any "
            + "gate. A required stage behind the item it never went through "
            + "(the workflow changed) is gone through first (tracker_stage_missed). "
            + "A gate you entered in interactive mode waits for the owner: "
            + "set_task review there, and move on once they accept (tracker_gate): their Accept "
            + "stage, or, on a task's, an epic's or a release's gate before the last stage, "
            + "their last words since you handed it "
            + "over (an entry of «continue» alone after them takes nothing back), in its feed (your console's words count as said there; for a task, its epic's feed "
            + "too), if they accept by their form, which the tracker reads itself "
            + "(tracker_no_accept), each line by itself: a line's last piece, between commas, "
            + "full stops, semicolons or dashes, is the word of acceptance beside the gate's name, "
            + "before or after it (on a task's last stage the word for a task serves too, at a "
            + "release's gate the word for a release: \"#7 accept release\"; a release's only with "
            + "the composition you handed it over with, else tracker_release_changed), as "
            + "set_task review answered accept_word, in the user's language or English (\"accept "
            + "design\"); a bare word accepts nothing; before it come the changes you make first. "
            + "After it, a skip may name stages ahead to pass over: gates, and optional stages "
            + "the task entered before (\"вариант А, требования принимаю, пропусти проектирование\"). "
            + "A comment in a task's own feed counts for it whole, another task's number there a "
            + "reference. Other words count for the task, epic or release they name (#48), words "
            + "naming none only when said to it: to an epic at a gate (on its last stage they let you "
            + "close it with set_task done), or a release you lead at its gate, while no task that could take "
            + "them is on review (in your console, one you may close; in a comment in the epic's "
            + "feed, any task of it). "
            + "While a question of yours the owner has to answer is open (ask_owner), no step forward "
            + "goes and no acceptance counts (tracker_question_open). "
            + "Back is open, and on review it takes the task back to working. A stage with rounds "
            + "counts each step onto it, onto the stage you stand on too, as a round; one past its "
            + "rounds is refused (tracker_stage_limit) and the task waits for the owner, every step "
            + "held until they answer. On a stage that asks the result of each round (review names "
            + "the round), the round stays open till its result is in: Saqlume writes it after start_review "
            + "(post_review hands it where start_review is not among your tools); a step onto the "
            + "stage meanwhile begins none, and forward is refused (tracker_review_owed). Forward is "
            + "refused too, in either mode, while the last round handed has a critical or important defect "
            + "with fate fix (tracker_fix_unreviewed): a round after the fix has to come out clean of such; "
            + "with no round left, call the owner with set_task review with reason. When the "
            + "owner asks at a gate you handed over to change the work there, set_stage onto that "
            + "gate with rework: true. When a stage's time ran out, finish what runs and start no "
            + "new round: going on to the next stage is open, unless a fix waits for a round as above. "
            + "The owner's last words since the stop go on as the "
            + "first press of their Continue does when a line of them ends with \"continue\" or its word "
            + "in the user's language («продолжай», «продолжи»): the tracker reads them itself, and they "
            + "give one more round past a limit of rounds, more time past one of time (tracker.more_time); at your "
            + "call they let you go on, and the step back onto the stage you stand on begins no round, but "
            + "where a fix waits for a round and none is left, they give that round. "
            + "Counting a stage anew is the owner's press alone. The owner's acceptance "
            + "of the gate the task stands on and their continue are two words, each said once, in "
            + "either order, in two entries or in one («#48 accept trial, continue»): an acceptance "
            + "the stop of the stage ahead held stays for their continue alone, and at a gate the "
            + "acceptance answers your call or the gate's time run out by itself.",
        properties: [
            "task": taskNumber,
            "epic": epicNumber,
            "release": releaseNumber,
            "stage": .object([
                "type": .string("string"),
                "minLength": .number(1),
                "maxLength": .number(40),
                "description": .string("The stage's key, as stages lists it."),
            ]),
            "skip": .object([
                "type": .string("string"),
                "maxLength": .number(500),
                "description": .string("Why the optional stages passed over are skipped."),
            ]),
            "rework": .object([
                "type": .string("boolean"),
                "description": .string(
                    "true on the step onto the gate the task or epic waits at when the owner asks to change the "
                        + "work there; not for an answer to a question of yours."),
            ]),
            "outcome": outcomeField(
                "What was done on the stage you leave, one or two sentences in the owner's words: needed "
                    + "on every step forward, through a gate or a skip too, unless you wrote it handing "
                    + "the stage over and have not reopened it since (tracker_stage_outcome). Not on a "
                    + "first stage, a step back or onto the stage you stand on. The window shows it on "
                    + "the stage's card."),
            "folder": copyField,
            "files": filesField(
                "In auto, with a step forward from a gate, and only there: the gate's documents, files of "
                    + "the task you put with put_file; the owner never accepted them, and a reviewer reads them "
                    + "so marked (tracker_no_gate_file)."),
        ],
        required: ["stage"]
    )

    /// The documents of a stage (task 388), with what they are for.
    private static func filesField(_ description: String) -> JSONValue {
        .object([
            "type": .string("array"),
            "items": .object(["type": .string("string")]),
            "minItems": .number(1),
            "maxItems": .number(Double(TrackerDesk.mostGateFiles)),
            "description": .string(description),
        ])
    }

    /// `post_review` (task 269): the result of a round of review, which the
    /// tracker counts rounds by and the project page's analytics read; as a
    /// helper from before task 390 takes it.
    private static let postReviewBeforeTool = tool(
        "post_review",
        "Hands the result of a round of review of the task you hold, once the findings are judged and "
            + "before fixing: the round set_stage named (review), who reviewed and on which model, and "
            + "each finding with its verdict, the point of the bar that decided it and its fate. Hand "
            + "every round, a clean one with findings: []; the task goes on from its review stage only "
            + "after it (tracker_review_owed). With no round open, the next number is taken as a step "
            + "onto the stage you forgot. When a finding's verdict or fate changes later, hand the last "
            + "round again with corrected: true. A critical or important defect with fate fix "
            + "asks a round after it: the task goes on only once a round is clean of such "
            + "(tracker_fix_unreviewed), and no_round does not stand in for one. "
            + "A round begun that is none, as a minor fix closed by "
            + "a test, says why in no_round, with task alone, and only after a review (tracker_review_first). "
            + "The answer says the rounds begun and handed.",
        properties: [
            "task": taskNumber,
            "round": .object([
                "type": .string("integer"),
                "minimum": .number(1),
                "description": .string("The round's number, as set_stage's answer named it."),
            ]),
            "reviewer": .object([
                "type": .string("string"),
                "maxLength": .number(40),
                "description": .string("Who reviewed: codex, claude, or another word; one line."),
            ]),
            "model": .object([
                "type": .string("string"),
                "maxLength": .number(60),
                "description": .string(
                    "The reviewer's full model id as it was run (gpt-6.2-sol, claude-opus-5-5), not an alias; "
                        + "unknown for a person or a model not known."),
            ]),
            "effort": .object([
                "type": .string("string"),
                "maxLength": .number(12),
                "description": .string("The reviewer's effort, such as xhigh, when one was set."),
            ]),
            "judge": .object([
                "type": .string("string"),
                "maxLength": .number(60),
                "description": .string("The judge's model id, when a judge ruled on the findings."),
            ]),
            "author": .object([
                "type": .string("string"),
                "maxLength": .number(60),
                "description": .string("The model you run on, when you know it."),
            ]),
            "findings": .object([
                "type": .string("array"),
                "maxItems": .number(Double(TrackerReviewPost.mostFindings)),
                "description": .string("Every finding of the round; [] for a clean one."),
                "items": .object([
                    "type": .string("object"),
                    "properties": .object([
                        "title": .object([
                            "type": .string("string"),
                            "minLength": .number(1),
                            "maxLength": .number(Double(TrackerReviewPost.longestTitle)),
                            "description": .string("Its gist on one line, in the owner's language."),
                        ]),
                        "verdict": .object([
                            "type": .string("string"),
                            "enum": .array([.string("defect"), .string("not_defect"), .string("unconfirmed")]),
                        ]),
                        "rule": .object([
                            "type": .string("string"),
                            "maxLength": .number(Double(TrackerReviewPost.longestRule)),
                            "description": .string(
                                "The point of the project's bar that decided it (Н5); left out when the bar "
                                    + "said nothing or there is none."),
                        ]),
                        "fate": .object([
                            "type": .string("string"),
                            "enum": .array([.string("fix"), .string("task"), .string("offer"), .string("none")]),
                            "description": .string(
                                "fix, fixed in this task; task, written into another task; offer, offered to "
                                    + "the owner; none."),
                        ]),
                        "severity": .object([
                            "type": .string("string"),
                            "enum": .array([.string("critical"), .string("important"), .string("minor")]),
                            "description": .string(
                                "With defect, and only with it, as the judge rated it: critical, important, "
                                    + "minor the rest; the reviewer's own marks ([P1], High) are not it."),
                        ]),
                        "from_fix": .object([
                            "type": .string("boolean"),
                            "description": .string(
                                "true when a fix made after an earlier round of this task brought it in."),
                        ]),
                    ]),
                    "required": .array([.string("title"), .string("verdict"), .string("fate")]),
                ]),
            ]),
            "bar": .object([
                "type": .string("array"),
                "items": .object(["type": .string("string")]),
                "description": .string(
                    "Every point of the project's bar by its key, so the points that caught nothing show; "
                        + "needed when a finding names a rule, left out when the project has no bar."),
            ]),
            "corrected": .object([
                "type": .string("boolean"),
                "description": .string("true: this result stands in for the last round's you handed."),
            ]),
            "no_round": .object([
                "type": .string("string"),
                "maxLength": .number(Double(TrackerReviewPost.longestReason)),
                "description": .string("Why the round begun is none; with task alone."),
            ]),
            "brief": .object([
                "type": .string("integer"),
                "minimum": .number(1),
                "description": .string(
                    "The number of the brief review_brief gave on review for this round: the feed marks a "
                        + "result without one, and the next round counts its delta from its commit. A "
                        + "correction without it keeps the brief of the result it corrects."),
            ]),
            "judge_brief": .object([
                "type": .string("integer"),
                "minimum": .number(1),
                "description": .string(
                    "The number of the brief judge_brief gave for the judge of this round, on the report of "
                        + "the brief named in brief: the feed marks a result without one. A "
                        + "correction without it keeps the one of the result it corrects."),
            ]),
        ],
        required: ["task"]
    )

    /// `set_type`: the kind of a live task (the owner, 2026-12-04).
    private static let setTypeTool = tool(
        "set_type",
        "Sets the type of a live task, one the project offers. Any task not in the archive, "
            + "taken by a session or not; the feed says nothing of it, as when the owner sets it in "
            + "Saqlume's window. An epic, a release and a task in the archive are refused.",
        properties: [
            "task": taskNumber,
            "type": .object([
                "type": .string("string"),
                "description": .string(
                    "The task's type: the key of one of types in describe_tracker's answer on the list "
                        + "with offered: true."),
            ]),
        ],
        required: ["task", "type"]
    )

    /// `set_request`: the request of a live task or epic, with a note of
    /// the edit in its feed (task 155).
    private static let setRequestTool = tool(
        "set_request",
        "Replaces the request of a live task or epic with text, when it says what the owner wants "
            + "wrongly or no longer: a correction the owner gave, so that a session opening it reads "
            + "the right request first. Give exactly one of task and epic. Any session may, unless "
            + "another live session holds the task or leads the epic (tracker_taken): leave it to "
            + "that one. The feed gets a note with your name, reason and what changed, line by line, "
            + "which the owner sees; the same text again changes nothing (changed: false). A closed "
            + "item and a release are refused.",
        properties: [
            "task": taskNumber,
            "epic": epicNumber,
            "text": .object([
                "type": .string("string"),
                "minLength": .number(1),
                "description": .string("The whole new request, as add_task takes it; not empty."),
            ]),
            "reason": .object([
                "type": .string("string"),
                "minLength": .number(1),
                "maxLength": .number(500),
                "description": .string(
                    "Why, in one line the feed shows: whose words the new request follows and where they "
                        + "were said, as \"the owner's correction in entry 2026-12-06 17:53 of this epic\"."),
            ]),
        ],
        required: ["text", "reason"]
    )

    /// `set_title`: a title for a live task or epic whose meaning changed
    /// (task 669).
    private static let setTitleTool = tool(
        "set_title",
        "Gives a live task or epic another title, when what it is about changed and the title says the old "
            + "thing: after you rewrote its request, or its requirements or design went another way. Do it "
            + "yourself, without being asked; a title that still fits stays. In interactive mode the owner "
            + "gets it proposed in the feed and under your Conversation, with Rename and Keep to press: do not "
            + "ask them besides, and do not wait, it holds no stage (the answer's question is its number, and "
            + "changed is false till they press). "
            + "Another proposal replaces the one waiting; after Keep propose again only if the meaning changed "
            + "since. With quote, the owner's own words that ask for the title, and in auto mode, the title "
            + "changes at once, with a note in the feed. Words the owner did not say are refused "
            + "(tracker_owner_word), and so is a title changed since you read it (tracker_title_changed). Any "
            + "session may, unless another live session holds the task or leads the epic (tracker_taken). The "
            + "number and the folder stay. No judge is needed. Give exactly one of task and epic; a release's "
            + "title is set_release's.",
        properties: [
            "task": taskNumber,
            "epic": epicNumber,
            "from": .object([
                "type": .string("string"),
                "minLength": .number(1),
                "description": .string("The title now, as you last read it."),
            ]),
            "title": .object([
                "type": .string("string"),
                "minLength": .number(1),
                "maxLength": .number(Double(TrackerTitleWish.longest)),
                "description": .string(
                    "The new title, one line in the language of the old: what the owner gets, as a task's title says."),
            ]),
            "reason": .object([
                "type": .string("string"),
                "minLength": .number(1),
                "maxLength": .number(Double(HelperRouteRequest.longestRequestReason)),
                "description": .string(
                    "What changed in the meaning, one short line in the owner's language: they read it under the "
                        + "question."),
            ]),
            "quote": .object([
                "type": .string("string"),
                "minLength": .number(1),
                "description": .string(
                    "The owner's words that ask for this title, copied as they wrote them, in your console, the "
                        + "item's feed or its epic's. Only when they asked; else leave it out."),
            ]),
        ],
        required: ["from", "title", "reason"]
    )

    /// `set_fields`: the values of the fields of a live task (task 425) or
    /// epic (task 492), as the owner edits them in its tab.
    private static let setFieldsTool = tool(
        "set_fields",
        "Sets the values of the fields of a live task or epic, exactly one of task and epic: those the "
            + "task's type declares, which describe_tracker lists in types[].fields, or an epic's, in "
            + "epic_fields, with their kinds and options. A date is YYYY-MM-DD, a choice one "
            + "option's key, choices a list of keys, text one line; null takes a value away. All go in or "
            + "none: a field it lacks (tracker_bad_field) or a value it does not take "
            + "(tracker_bad_field_value) refuses the call, and a field marked owner is the owner's "
            + "(owner_only). With expected, the values you read, a field changed since is refused "
            + "(tracker_field_changed) with the values now. Any session may, unless another live session "
            + "holds it (tracker_taken). The feed gets a note of each field changed; the same values "
            + "change nothing (changed: false). offer_rename, when there, is about the name of this session: "
            + "do as it says, in place of take_task's.",
        properties: [
            "task": taskNumber,
            "epic": epicNumber,
            "fields": .object([
                "type": .string("object"),
                "maxProperties": .number(20),
                "description": .string(
                    "The values by field key: a string, a list of option keys for choices, or null."),
            ]),
            "expected": .object([
                "type": .string("object"),
                "maxProperties": .number(20),
                "description": .string(
                    "The values of these fields as you read them, by key; null for one with none."),
            ]),
        ],
        required: ["fields"]
    )

    /// `add_epic`: a new epic, last among the epics (task 106).
    private static let addEpicTool = tool(
        "add_epic",
        "Adds an epic, last among the epics, for the tasks the owner asks to gather; move_task puts "
            + "tasks into it. The title must not be empty. Adding it does not make you its lead: "
            + "take_task {epic} does.",
        properties: [
            "title": .object([
                "type": .string("string"),
                "minLength": .number(1),
                "description": .string("The epic's title."),
            ]),
            "text": .object([
                "type": .string("string"),
                "description": .string("The epic's request: what its tasks are for."),
            ]),
            "slug": .object([
                "type": .string("string"),
                "description": .string("A short name for the epic's folder; the title's when left out."),
            ]),
        ],
        required: ["title"]
    )

    /// `move_task`: a live task into an epic, out of one or along its place
    /// (task 106); a task, live or done, into a release or out of one (task
    /// 419).
    /// `move_task`'s description for a helper from before task 420, which
    /// keeps a task in one release.
    static let moveTaskBeforeSets = "Give exactly one of epic and release. With epic: moves a live task into "
        + "epic epic, from one epic into another, or out of the epics with epic 0; last there, or right after "
        + "task after of that place. Any task not closed, deferred or in the archive moves, taken by a session "
        + "or not: its session and the leads of both epics hear of it, and a move into another epic "
        + "is noted in the task's conversation. With release: moves a task into open release "
        + "release, from one into another, or out of the releases with release 0; a done task in "
        + "the archive moves too, an epic, a routine or a release does not, nor into "
        + "a closed release (tracker_closed), nor while releases are switched off "
        + "(tracker_releases_off). A move into or out of a release the owner accepted takes the "
        + "acceptance back, one handed over waits to be handed over again; its session and the "
        + "leads of both releases hear of it, and the feeds note it. The answer says number, "
        + "release (null for none), moved, false when it already stood there, and folder for a "
        + "live task."

    private static let moveTaskTool = tool(
        "move_task",
        "Give exactly one of epic and release. With epic: moves a live task into epic epic, from one "
            + "epic into another, or out of the epics with epic 0; last there, or right after task after "
            + "of that place. Any task not closed, deferred or in the archive moves, taken by a session "
            + "or not: its session and the leads of both epics hear of it, and a move into another epic "
            + "is noted in the task's conversation. With release: moves a task into open release "
            + "release, from one into another, or out of the releases with release 0; a done task in "
            + "the archive moves too, an epic, a routine or a release does not, nor into "
            + "a closed release (tracker_closed), nor while releases are switched off "
            + "(tracker_releases_off). A task may be in several releases, as a change that ships in "
            + "several packages: add true puts it into release beside the ones it is in; from names the "
            + "release a move or a taking out leaves, needed when it is in more than one "
            + "(tracker_release_ambiguous, naming them). A closed release keeps its tasks: none leaves "
            + "it, and a done task it shipped goes into an open release by add alone (tracker_closed). "
            + "A move into or out of a release the owner accepted takes the "
            + "acceptance back, one handed over waits to be handed over again; its session and the "
            + "leads of the releases it left and went into hear of it, and the feeds note it. The answer "
            + "says number, release (its first, null for none), releases (every one it is in), "
            + "moved, false when it already stood there, and folder for a live task.",
        properties: [
            "task": taskNumber,
            "epic": .object([
                "type": .string("integer"),
                "minimum": .number(0),
                "description": .string("The epic the task goes into; 0 for out of the epics."),
            ]),
            "after": .object([
                "type": .string("integer"),
                "minimum": .number(1),
                "description": .string(
                    "With epic: a task of that place to put the task right after; last when left out."),
            ]),
            "release": .object([
                "type": .string("integer"),
                "minimum": .number(0),
                "description": .string("The open release the task goes into; 0 for out of the releases."),
            ]),
            "from": .object([
                "type": .string("integer"),
                "minimum": .number(1),
                "description": .string(
                    "With release: the release the task leaves, when it is in more than one; not with add."),
            ]),
            "add": .object([
                "type": .string("boolean"),
                "description": .string(
                    "With release, not 0: true puts the task into it beside the releases it is in, leaving none."),
            ]),
        ],
        required: ["task"]
    )

    /// What `add_release` says after its first sentence's tools: the same
    /// for a helper of any version.
    private static let addReleaseRest = " It is not the next release, and adding it does not make you its "
        + "lead: take_release does. Refused while releases are switched off in the workflow "
        + "(tracker_releases_off). The answer says its number and folder."

    /// The description of `add_release`, which names `add` of `move_task`
    /// (task 420).
    static let addReleaseDescription = "Adds a release titled title, for the tasks the project's rules put "
        + "apart, such as a package of its own; move_task {task, release} moves tasks into it, and "
        + "move_task {task, release, add: true} puts one there beside the releases it is in." + addReleaseRest

    /// `add_release` for a helper from before task 420, which keeps a task
    /// in one release.
    static let addReleaseBeforeSets = "Adds a release titled title, for the tasks the project's rules put "
        + "apart, such as a package of its own; move_task {task, release} puts tasks into it." + addReleaseRest

    /// `add_release`: a new release, never the next one (task 419).
    private static let addReleaseTool = tool(
        "add_release",
        addReleaseDescription,
        properties: [
            "title": .object([
                "type": .string("string"),
                "minLength": .number(1),
                "maxLength": .number(60),
                "description": .string("The release's title: the version it ships, one line."),
            ]),
        ],
        required: ["title"]
    )

    private static let addTaskTool = tool(
        "add_task",
        "Adds a task, in an epic when one is given. The title must not be empty. A lead's split of "
            + "its epic goes in open. A deferred task, put off for the owner to plan, and a task into "
            + "another project go in only when the owner's words to you ask for them, which you quote "
            + "(tracker_owner_word); a finding beyond your task you offer the owner with offer_task "
            + "instead, and a task the owner asks for of an offer you mark with set_offer. With project, "
            + "the absolute path of another project's folder, the task goes into "
            + "that project's tracker, always deferred; its feed says which project it came from, "
            + "the answer's mention is how to name it here (as tez#41), and "
            + "epic, when given, is an epic of that project. With schedule the task is a routine, "
            + "which runs by its rule: it goes in only when the owner's words to you ask for it, which you "
            + "quote (tracker_owner_word), in this project and outside the epics, with no type, tags, "
            + "deferred or a routine (routine_schedule_alone). A command it runs waits until the owner "
            + "allows it in the task's tab (the answer's awaits_allow); a session of an agent runs at its "
            + "times from the start. A script given with schedule goes into the task's folder as run.sh, "
            + "which the command runs; the owner's Allow covers its text, and a script changed after waits "
            + "for the owner's Allow again. The owner changes its settings in the window; you, never.",
        properties: [
            "epic": .object([
                "type": .string("integer"),
                "minimum": .number(1),
                "description": .string("The epic to add the task to; none when left out."),
            ]),
            "project": .object([
                "type": .string("string"),
                "description": .string(
                    "The absolute path of another project's folder, or, in a git project, of a folder "
                        + "inside it, to add the task to that project's tracker; this project's when left out."),
            ]),
            "title": .object([
                "type": .string("string"),
                "minLength": .number(1),
                "description": .string("The task's title."),
            ]),
            "text": .object([
                "type": .string("string"),
                "description": .string("The task's request."),
            ]),
            "slug": slugField,
            "type": .object([
                "type": .string("string"),
                "description": .string(
                    "The task's type: the key of one of types in describe_tracker's answer on the list "
                        + "with offered: true; the first of them when left out."),
            ]),
            "tags": .object([
                "type": .string("array"),
                "items": .object(["type": .string("string")]),
                "maxItems": .number(20),
                "description": .string("The task's tags, at most 20 of at most 40 characters each."),
            ]),
            "deferred": .object([
                "type": .string("boolean"),
                "description": .string(
                    "true puts the task off: no session takes it until the owner puts it in the plan."),
            ]),
            "quote": .object([
                "type": .string("string"),
                "description": .string(
                    "The owner's words to you that ask for this task, copied as they wrote them: needed "
                        + "with deferred: true and with project."),
            ]),
            "routine": .object([
                "type": .string("string"),
                "pattern": .string("^[a-z][a-z0-9-]{1,39}$"),
                "description": .string(
                    "The key of the routine whose run you hold, when its run found this task: its runs "
                        + "see the tasks they added, and check them before adding another."),
            ]),
            "fields": .object([
                "type": .string("object"),
                "maxProperties": .number(20),
                "description": .string(
                    "The values of the task's fields, as set_fields takes them: the fields of its type."),
            ]),
            "schedule": .object([
                "type": .string("object"),
                "description": .string(
                    "Makes the task a routine with these settings, on the owner's words in quote. Its "
                        + "text tells a session of a run what to do."),
                "properties": .object([
                    "key": .object([
                        "type": .string("string"),
                        "pattern": .string("^[a-z][a-z0-9-]{1,39}$"),
                        "description": .string(
                            "The routine's key, its address: 2 to 40 lowercase letters, digits and dashes, "
                                + "beginning with a letter, as check-mail; not one a routine has or had."),
                    ]),
                    "rule": .object([
                        "type": .string("string"),
                        "description": .string(
                            "When it runs: \(routineRuleForms)."),
                    ]),
                    "zone": .object([
                        "type": .string("string"),
                        "description": .string(
                            "The IANA time zone of a rule by a time of day or of one run; \(HostWords.current.theMachine)'s when left out."),
                    ]),
                    "runner": .object([
                        "type": .string("string"),
                        "enum": .array([.string("command"), .string("agent"), .string("command_then_agent")]),
                        "description": .string(
                            "Who runs it: a command, a session of an agent, or a command and a session "
                                + "only when the command found something."),
                    ]),
                    "command": .object([
                        "type": .string("string"),
                        "description": .string(
                            "The command, run in the project's folder by the helper, with no local "
                                + "network: needed with command and command_then_agent, unless script is given."),
                    ]),
                    "script": .object([
                        "type": .string("string"),
                        "maxLength": .number(Double(RoutineFormat.scriptLimit)),
                        "description": .string(
                            "A shell script for the task, put into its folder as run.sh; with no command, the "
                                + "command runs it (sh \"$SAQLUME_ROUTINE_FOLDER/run.sh\"). Not with the agent "
                                + "runner (routine_script_needs_command)."),
                    ]),
                    "agent": .object([
                        "type": .string("string"),
                        "enum": .array([.string("claude"), .string("codex")]),
                        "description": .string("The agent of the session: needed with agent and command_then_agent."),
                    ]),
                    "login": .object([
                        "type": .string("string"),
                        "description": .string(
                            "The folder of Claude Code's login the session starts with, shared for the "
                                + "shared one; left out, the one a new session in the project is offered first."),
                    ]),
                    "model": .object([
                        "type": .string("string"),
                        "description": .string("The session's model; the agent's own when left out."),
                    ]),
                    "limit": .object([
                        "type": .string("integer"),
                        "minimum": .number(60),
                        "maximum": .number(86_400),
                        "description": .string("The longest a run may take, in seconds; when left out, the setting routines.run_limit, 2 "
                                + "hours unless changed."),
                    ]),
                    "when": .object([
                        "type": .string("string"),
                        "enum": .array([.string("away")]),
                        "description": .string(
                            "away runs it only while the owner is not at \(HostWords.current.theMachine), on the wall and cool: a run "
                                + "falling due waits, and one going is stopped when the owner comes back."),
                    ]),
                    "place": .object([
                        "type": .string("string"),
                        "enum": .array([.string("bottom"), .string("terminal")]),
                        "description": .string(
                            "Where a manual routine's command runs, when the owner is to see it and type to "
                                + "it, as a server: bottom, the terminal under the conversation of its project "
                                + "in the window's centre, or terminal, one of its own. Left out, in the "
                                + "background. Only with rule manual and runner command "
                                + "(routine_place_needs_manual_command); its runs need the window open."),
                    ]),
                ]),
                "required": .array([.string("rule"), .string("runner")]),
                "additionalProperties": .bool(false),
            ]),
        ],
        required: ["title"]
    )

    /// `offer_task`: a finding beyond the task a session holds goes to the
    /// owner, who decides it with a press (task 167); the session hears of
    /// each decision (task 181). A fresh agent judges it first, and the
    /// helper takes no offer without the verdict (task 266).
    private static let offerTaskTool = tool(
        "offer_task",
        "Offers the owner a task for a finding beyond the task you hold: what it is, why not here, "
            + "what it risks. Every offer, from any stage, is judged first (tracker_no_verdict). Look for a "
            + "task on it (describe_tracker: the open ones, deferred, archive): if one is open or deferred, "
            + "add what is new to it with post_task and make no offer. Then give the finding in three "
            + "lines (what happens, step by step, and who does it; how often, and why so; what the user sees "
            + "and loses and how they get out of it), the tasks you found and the code to a fresh agent, "
            + "neither you nor whoever found it, with the bar of the project the finding is in; if you "
            + "cannot read that project's tasks, the verdict says so. Offer it only if the judge says to, "
            + "your text corrected by what the judge found, with what the judge found in verdict and the "
            + "decision the judge recommends in recommend. The owner decides with a press: a task for later, fix it here, or drop "
            + "it; until each offer of a task is decided, the task does not close (tracker_offers_open). "
            + "Each decision reaches whoever holds the task then (its epic's lead when nobody does), "
            + "typed into its console or left as a note, both starting \"Saqlume:\"; it is newer than "
            + "any open_offers you were answered before. When the owner asks you in words for a task of an "
            + "offer, mark it with set_offer instead of add_task, which would leave the offer open and its "
            + "press a second task. "
            + "A finding within your task you fix there instead. project: another project's folder, "
            + "for a bug of a tool or library you use. The window shows the owner the verdict and marks "
            + "the button of recommend; they still press any of the three. Give exactly one of task, which you hold at "
            + "work or on review, and epic, which you lead; the answer names the offer and the offers "
            + "still open. A finding of a round Saqlume reviewed whose judge advised offer is offered with "
            + "finding, its number in the round's result (tracker_no_finding): the judge's verdict stands for "
            + "the judging, and the stage goes on once each such finding is offered.",
        properties: [
            "task": taskNumber,
            "epic": epicNumber,
            "title": .object([
                "type": .string("string"),
                "minLength": .number(1),
                "description": .string("The title of the task offered."),
            ]),
            "text": .object([
                "type": .string("string"),
                "minLength": .number(1),
                "description": .string("What it is, why not in this task, and what it risks left undone."),
            ]),
            "project": .object([
                "type": .string("string"),
                "description": .string(
                    "The absolute path of another project's folder the task would go into; this "
                        + "project's when left out."),
            ]),
            "verdict": .object([
                "type": .string("string"),
                "minLength": .number(1),
                "maxLength": .number(Double(HelperRouteRequest.longestOfferLine)),
                "description": .string(
                    "What the judge found, one line in the owner's language and plain words: whether it is a "
                        + "defect by the project's bar, and whether the code bears it out. The owner sees it "
                        + "first, over your text."),
            ]),
            "finding": .object([
                "type": .string("integer"),
                "minimum": .number(1),
                "description": .string(
                    "The number of the finding this offers in the last result of the stage Saqlume reviewed, "
                        + "when it is one of them; with task."),
            ]),
            "recommend": .object([
                "type": .string("string"),
                "enum": .array([.string("task"), .string("fix"), .string("drop")]),
                "description": .string(
                    "The decision the judge recommends the owner: task, a task for later; fix, fix it in "
                        + "this task; drop, drop it."),
            ]),
            "reason": .object([
                "type": .string("string"),
                "minLength": .number(1),
                "maxLength": .number(Double(HelperRouteRequest.longestOfferLine)),
                "description": .string(
                    "Why the judge recommends it, one short line the owner sees over the button."),
            ]),
        ],
        required: ["title", "text", "verdict", "recommend"]
    )

    /// `ask_owner`: a decision the session needs of the owner, with answers
    /// to press (task 267).
    private static let askOwnerTool = tool(
        "ask_owner",
        "Asks the owner a question whose answer your work needs, with the answers to press: the window "
            + "shows it in the task's feed and under your Conversation, with a field for an answer of "
            + "their own. Until it is answered or withdrawn the task goes to no next stage, no "
            + "acceptance of it counts and it does not close (tracker_question_open); going back and "
            + "handing the stage over are open. One question is one decision: ask each on its own. At "
            + "a gate ask what the owner is to choose, then set_task review: they answer, then accept. "
            + "The answers come one by one, typed into your console or left as a note, each saying which "
            + "still wait: wait for the last and take them in together. At a gate handed over with its "
            + "documents the owner's answer to a question that is not optional makes the handing over "
            + "stale: the task is at work again, and no acceptance counts until you take the answers in and "
            + "hand the stage over again with set_task review and the same files. "
            + "Every question is judged first (tracker_question_no_verdict), as a finding is: see whether the "
            + "rules, the request or the design decide it, and if not give a fresh agent, neither you nor "
            + "whoever asked it, the question, its options and text, the rules, the code and the project's "
            + "bar; ask only if the judge says to, with verdict, what it found, and, with options, recommend, "
            + "the option it recommends. Whether to show the change in the window is asked with show: true alone: the "
            + "tracker asks it in its own words, optional; ask it and hand the stage over at once. "
            + "optional: a question the owner may leave, such as which class of finding the bar is to "
            + "call: it holds nothing, and their next acceptance takes it away. "
            + "In auto mode ask only what you cannot decide and cannot undo. An answer given in words you "
            + "close with set_question. A finding beyond your task is offer_task; a stop at a stage's limit "
            + "is lifted by the owner's Continue, not by an answer. Give exactly one of task, which "
            + "you hold at work or on review, and epic, which you lead; the answer names the question "
            + "and all that waits for the owner. The owner's answer to an epic's question is the word "
            + "of the tasks its title names, or its words name, for their steps that quote it: name in "
            + "the title only the tasks it is about.",
        properties: [
            "task": taskNumber,
            "epic": epicNumber,
            "question": .object([
                "type": .string("string"),
                "minLength": .number(1),
                "maxLength": .number(Double(HelperRouteRequest.longestQuestion)),
                "description": .string("The question, one line, in plain words and the owner's language."),
            ]),
            "options": .object([
                "type": .string("array"),
                "items": .object([
                    "type": .string("string"),
                    "minLength": .number(1),
                    "maxLength": .number(Double(TrackerQuestion.longestOption)),
                ]),
                "maxItems": .number(Double(TrackerQuestion.mostOptions)),
                "description": .string(
                    "The answers to press, a few words each. None, and the owner answers in words only."),
            ]),
            "text": .object([
                "type": .string("string"),
                "description": .string(
                    "What the owner needs to know to choose: what each answer leads to, in a few lines."),
            ]),
            "recommend": .object([
                "type": .string("integer"),
                "minimum": .number(1),
                "description": .string(
                    "The number of the option the judge recommends, counted from 1: needed with options."),
            ]),
            "reason": .object([
                "type": .string("string"),
                "minLength": .number(1),
                "maxLength": .number(Double(HelperRouteRequest.longestOfferLine)),
                "description": .string("Why the judge recommends it, one short line; only with recommend."),
            ]),
            "verdict": .object([
                "type": .string("string"),
                "minLength": .number(1),
                "maxLength": .number(Double(HelperRouteRequest.longestOfferLine)),
                "description": .string(
                    "What the judge found of the question, one line: whether it is the owner's to decide "
                        + "and whether the options are right and whole. Needed but with show."),
            ]),
            "optional": .object([
                "type": .string("boolean"),
                "description": .string("Whether the owner may leave it unanswered; false when left out."),
            ]),
            "show": .object([
                "type": .string("boolean"),
                "description": .string(
                    "true: ask whether to show the change in the window, in the tracker's words, optional; "
                        + "with task or epic alone, no question and no verdict."),
            ]),
        ]
    )

    /// `set_question`: the session closes a question the owner answered in
    /// words, or takes it back (task 267).
    private static let setQuestionTool = tool(
        "set_question",
        "Closes a question you asked with ask_owner without a press of the owner's. Give answer and quote "
            + "when they answered in words, in the feed or in your console: the words must stand in an entry "
            + "of theirs after the question (tracker_owner_word). Or give withdraw, why the question is no "
            + "longer needed. An answer that made the gate's handing over stale says so in handover_stale: "
            + "hand the stage over again. Give exactly one of task and epic.",
        properties: [
            "task": taskNumber,
            "epic": epicNumber,
            "question": .object([
                "type": .string("integer"),
                "minimum": .number(1),
                "description": .string("The question's number."),
            ]),
            "answer": .object([
                "type": .string("string"),
                "minLength": .number(1),
                "maxLength": .number(Double(HelperRouteRequest.longestOfferLine)),
                "description": .string("What the owner decided, one line; the option's words when it is one."),
            ]),
            "quote": .object([
                "type": .string("string"),
                "description": .string("With answer: the owner's words, copied as they wrote them."),
            ]),
            "withdraw": .object([
                "type": .string("string"),
                "minLength": .number(1),
                "maxLength": .number(Double(HelperRouteRequest.longestOfferLine)),
                "description": .string("Why you take the question back, one line."),
            ]),
        ],
        required: ["question"]
    )

    /// `answer_comments`: the session answers the owner's comments on the
    /// lines a task changed (task 382), or it did without one (task 453).
    private static let answerCommentsTool = tool(
        "answer_comments",
        "Answers the owner's comments on the lines the task changed, which describe_tracker gives in the entry "
            + "of their packet and in line_comments: each is fixed, or not done with text saying why "
            + "(tracker_comment_answer_unsaid). Answer all of a packet, in one call or in several; post_task "
            + "answers none of them, and the feed gets one note of a call. The owner reads the answer under the "
            + "comment and closes it. Of the task you hold, or as its epic's lead of one nobody holds. The answer names in "
            + "open_comments those still waiting, and in owner_added the words the owner added to a comment "
            + "after the packet you named: answer those too. Comments on what you changed without a task come "
            + "into your console, or as a note, with the name of the changes: answer them the same way with "
            + "changes in the place of task. With answers empty and neither, the answer lists those comments "
            + "that still wait, each with its changes, packet, file, lines, code and the owner's words, and in "
            + "packets what the owner said of a packet as a whole: read "
            + "them so after a note, or when your context was compacted.",
        properties: [
            "task": taskNumber,
            "changes": .object([
                "type": .string("string"),
                "maxLength": .number(16),
                "description": .string(
                    "In the place of task: the name of your changes, as the first line of the owner's packet has "
                        + "it (\"on your changes k3f9x2ab\")."),
            ]),
            "answers": .object([
                "type": .string("array"),
                "maxItems": .number(Double(TrackerLineComments.mostComments)),
                "description": .string("One for a comment; none to list those that wait on your own changes."),
                "items": .object([
                    "type": .string("object"),
                    "properties": .object([
                        "comment": .object([
                            "type": .string("integer"),
                            "minimum": .number(1),
                            "description": .string("The comment's number."),
                        ]),
                        "packet": .object([
                            "type": .string("integer"),
                            "minimum": .number(1),
                            "description": .string("The last packet whose words on it you read."),
                        ]),
                        "fixed": .object([
                            "type": .string("boolean"),
                            "description": .string("true: done as the owner asked; false: not done."),
                        ]),
                        "text": .object([
                            "type": .string("string"),
                            "maxLength": .number(Double(TrackerLineComments.longestWords)),
                            "description": .string(
                                "Why it is not done; with fixed, what the owner would not see from the change "
                                    + "itself, or nothing."),
                        ]),
                    ]),
                    "required": .array([.string("comment"), .string("packet"), .string("fixed")]),
                ]),
            ]),
        ],
        required: ["answers"]
    )

    /// `set_offer`: the session marks its offer a task for later on the
    /// owner's words, with the task it made for it or one the tracker makes
    /// as the owner's press does (task 204).
    private static let setOfferTool = tool(
        "set_offer",
        "Marks an offer you made with offer_task a task for later, as the owner's press does, when the owner "
            + "asked for it in words, in the feed or in your console: quote them in quote, as they wrote them; "
            + "they must stand in an entry of theirs after the offer (tracker_owner_word). With added, the "
            + "number of a task of this project already made for it, the decision names that task; left out, "
            + "the tracker makes a deferred task of the offer, from its title and text, and names it. An offer "
            + "of another project's task, without added, is the owner's press alone (tracker_offer_elsewhere). "
            + "The feed notes your quote beside the decision. Only an open "
            + "offer (tracker_offer_decided). Give exactly one of task, which you hold at work or on review, "
            + "and epic, which you lead; the answer names the task, under added, and all that still waits for "
            + "the owner.",
        properties: [
            "task": taskNumber,
            "epic": epicNumber,
            "offer": .object([
                "type": .string("integer"),
                "minimum": .number(1),
                "description": .string("The offer's number."),
            ]),
            "added": .object([
                "type": .string("integer"),
                "minimum": .number(1),
                "description": .string(
                    "The number of a task of this project already made for the offer; left out, the tracker "
                        + "makes one of it."),
            ]),
            "quote": .object([
                "type": .string("string"),
                "minLength": .number(1),
                "description": .string(
                    "The owner's words that ask for a task of the offer, copied as they wrote them."),
            ]),
        ],
        required: ["offer", "quote"]
    )

    private static let putFileTool = tool(
        "put_file",
        "Puts a file, such as a design, plan or report, into the folder of a task, an epic or a "
            + "release. Give exactly one of task and epic, or release, and exactly one of path and text. "
            + "path is an ABSOLUTE "
            + "path of a regular file inside this project (the main checkout, the worktrees inside it "
            + "and .git/wip; a worktree elsewhere is outside) of at most 20 MB; text is the content, at "
            + "most 1 MB. name is "
            + "^[A-Za-z0-9][A-Za-z0-9._-]{0,99}$ and not task.md, epic.md, release.md, notes.md or "
            + "img-<number>.*, nor ending in .saqlume-taken-back or .saqlume-putting-back. "
            + "A taken name that is not yours gets -2, -3 before the extension. The feed then says "
            + "the file was put and shows it, a picture as the picture and another file as a link: "
            + "do not show it again in post_task. With project, the path of another project's folder, "
            + "the file goes into a task you added there with add_task {project}, and no other; path "
            + "is still a file of this project.",
        properties: [
            "task": taskNumber,
            "routine": routineKeyField,
            "project": .object([
                "type": .string("string"),
                "description": .string(
                    "The absolute path of another project's folder, to put the file into a task you "
                        + "added to its tracker; this project's when left out."),
            ]),
            "epic": .object([
                "type": .string("integer"),
                "minimum": .number(1),
                "description": .string("An epic's number."),
            ]),
            "release": releaseNumber,
            "name": .object([
                "type": .string("string"),
                "pattern": .string("^[A-Za-z0-9][A-Za-z0-9._-]{0,99}$"),
                "description": .string("The file's name in the folder."),
            ]),
            "path": .object([
                "type": .string("string"),
                "description": .string("The absolute path of the file to copy."),
            ]),
            "text": .object([
                "type": .string("string"),
                "description": .string("The content to write, instead of path."),
            ]),
        ],
        required: ["name"]
    )

    /// `take_release`: a session becomes a release's lead, as `take_task`
    /// makes it an epic's (`docs/records/2026-11-30-tracker-stages-design.md`,
    /// «Цикл выпуска»).
    private static let takeReleaseTool = tool(
        "take_release",
        "Makes this session the lead of a release, as take_task makes it an epic's: read the "
            + "release with describe_tracker {release} first. A release another live session leads is "
            + "refused (tracker_taken), a closed one too (tracker_closed), and any while releases are "
            + "switched off in the workflow (tracker_releases_off). The answer says where the release "
            + "stands, as take_task's does: stage and stage_text, or first_thing on no stage yet, and "
            + "stages, and offer_rename. Move it with set_stage {release}, hand it over at a gate with set_task {release, "
            + "status: review, composition}, and name and close it with set_release.",
        properties: ["release": releaseNumber],
        required: ["release"]
    )

    /// `set_release`: the lead names its release or closes it.
    private static let setReleaseTool = tool(
        "set_release",
        "The lead of a release names it or closes it; take it with take_release first "
            + "(tracker_not_held). Give exactly one of title and closed. title is the version the "
            + "release ships, 1 to 60 characters on one line; the feed notes it. closed: true closes "
            + "the release into the archive, on its last stage only (tracker_stage_not_last), with its "
            + "tasks done and the owner's acceptance standing for them (tracker_gate).",
        properties: [
            "release": releaseNumber,
            "title": .object([
                "type": .string("string"),
                "minLength": .number(1),
                "maxLength": .number(60),
                "description": .string("The release's title: the version it ships."),
            ]),
            "closed": .object([
                "type": .string("boolean"),
                "description": .string("true: close the release, on its last stage."),
            ]),
        ],
        required: ["release"]
    )

    /// What `for` of `waiting` says of the limit (task 666).
    private static let limitWaitWord = " limit: a note that the usage limit is reached told you to wrap up, and work "
        + "is left that needs only the limit: Saqlume tells you to go on once it resets, and the owner is not called."

    /// The word of `waiting` in the summary tool's description.
    private static let waitingWord = " When you end a turn and something will still wake you, pass waiting too."

    /// Loaded with the session, not deferred behind Claude Code's tool search:
    /// a deferred tool is a name the agent has to look up before it can call
    /// it, and a session that saw the reminder and skipped the lookup never
    /// said a word, «почему ты не использовал set_summary?» — «инструмент был
    /// отложенным» (the owner and a session, 2026-11-09). Claude Code 2.1.319
    /// reads `_meta` `anthropic/alwaysLoad` on a listed tool; Codex lists
    /// every tool already and passes over the key.
    private static let summaryTool = tool(
        "set_summary",
        "Says, for the field under this session's console in Saqlume's window, what this session "
            + "works on (overall) and what it is doing now (now): one plain sentence each, at most 300 "
            + "characters, in the language the owner writes to you: what and why in their words, not "
            + "commands, hashes or file paths unless the path is the point. A line left out keeps "
            + "what you said before. These lines are not an answer to the owner: what the owner asked "
            + "you answer with text in the chat. Call it when you take up a task and whenever your step "
            + "changes. Before "
            + "you end a turn, pass suggestions: what the owner might send you next, in the order you "
            + "think best, and by their numbers in recommended the ones you recommend and in drafts "
            + "the ones the owner has to correct before sending. A suggestion with a word that accepts "
            + "a gate, or lets a stopped task go on, the tracker would not count (no #N, a bare word, "
            + "not the phrase set_task review answered) is refused, summary_words_not_counted, with "
            + "the phrase that would, and nothing changes; drafts are not looked at. While you lead "
            + "an open epic, one that ends, clears or leaves the session (/clear, /exit), drafts "
            + "too, is refused, summary_ends_the_session, and nothing changes." + waitingWord,
        properties: [
            "overall": .object([
                "type": .string("string"),
                "maxLength": .number(Double(SessionSummary.longestLine)),
                "description": .string("What this session works on as a whole, in one sentence."),
            ]),
            "now": .object([
                "type": .string("string"),
                "maxLength": .number(Double(SessionSummary.longestLine)),
                "description": .string("What you are doing at the moment, in one sentence."),
            ]),
            "folder": .object([
                "type": .string("string"),
                "description": .string(
                    "The full path of the working copy your work is in, when it is not the folder you stand in: "
                        + "Saqlume shows the owner your changes from it. Say it once, when you go to work there, "
                        + "as in a worktree you made with a command, or when an answer asks for it "
                        + "(folder_unsure)."
                ),
            ]),
            "waiting": .object([
                "type": .string("object"),
                "properties": .object([
                    "for": .object([
                        "type": .string("string"),
                        "enum": .array([.string("owner"), .string("own"), .string("limit")]),
                        "description": .string(
                            "owner: without the owner's answer or deed the work goes no further, even if something "
                                + "of yours still runs; ways they may take or leave do not count. own: something "
                                + "else wakes you, and you need nothing of the owner." + limitWaitWord
                        ),
                    ]),
                    "what": .object([
                        "type": .string("string"),
                        "minLength": .number(1),
                        "maxLength": .number(Double(SessionSummary.longestLine)),
                        "description": .string(
                            "What you wait for, one plain sentence in the language the owner writes to you: they "
                                + "read it on your row and in the call."
                        ),
                    ]),
                    "overdue_in": .object([
                        "type": .string("string"),
                        "pattern": .string(durationPattern),
                        "description": .string(
                            "With own alone: how long from now something is wrong if you still wait, like 30m or "
                                + "2h, from a minute to 48h. A limit, not a forecast: allow for a queue. Give it "
                                + "whenever you can: without it nobody tells the owner that the work hangs."
                        ),
                    ]),
                ]),
                "required": .array([.string("for"), .string("what")]),
                "additionalProperties": .bool(false),
                "description": .string(
                    "What you wait for when your turn ends and something will still wake you: a background task, a "
                        + "subagent, a timer, a review, a phone's queue. The owner is called by it, or left alone. "
                        + "In a turn a notice started, pass it again if you wrote the owner a word; if you wait for "
                        + "the same thing, with what word for word. A subagent never passes it."
                ),
            ]),
            "suggestions": .object([
                "type": .string("array"),
                "maxItems": .number(Double(SessionSummary.mostSuggestions)),
                "uniqueItems": .bool(true),
                "items": .object([
                    "type": .string("string"),
                    "maxLength": .number(Double(SessionSummary.longestLine)),
                ]),
                "description": .string(
                    "Messages the owner might send you next, a few ways to go on, each one line "
                        + "as they would write it to you, in their manner as their own messages in "
                        + "this conversation read: their capitals or none, their length, their words, "
                        + "in their language. Each is a button; a "
                        + "click sends it to you as it is, a Command-click puts it into your prompt "
                        + "for the owner to finish, followed by a new line, so several gathered come "
                        + "to you as one message, a line each: write each so it still reads right beside "
                        + "the others. A command (/… or !…) is gathered with nothing: the window takes no "
                        + "press on one while the owner's prompt holds anything, nor on the others while it "
                        + "holds one. A command the owner is to run themselves goes as a suggestion "
                        + "of its own, \"! <command>\": a click runs it in this console as if they "
                        + "typed it. Say in your answer what it does. Write it on one line of at "
                        + "most \(SessionSummary.longestLine) characters with absolute paths and no "
                        + "runs of spaces, which become one. One that cannot "
                        + "be undone goes in drafts as the call's only suggestion: a click on "
                        + "another would send it too. None with sudo: it asks for a password in a "
                        + "terminal. After a command Claude Code gives you the turn with its "
                        + "output; Codex tells you nothing until the owner's next message. "
                        + "Replaces the ones before; an empty list takes them away; the owner's next message "
                        + "clears them, a command of theirs does not."
                ),
            ]),
            "recommended": .object([
                "type": .string("array"),
                "maxItems": .number(Double(SessionSummary.mostSuggestions)),
                "uniqueItems": .bool(true),
                "items": .object([
                    "type": .string("integer"),
                    "minimum": .number(1),
                    "maximum": .number(Double(SessionSummary.mostSuggestions)),
                ]),
                "description": .string(
                    "The suggestions you recommend, by their numbers in suggestions of the same "
                        + "call, the first being 1. The window puts a star before them and keeps "
                        + "your order of suggestions; left out, none is recommended."
                ),
            ]),
            "drafts": .object([
                "type": .string("array"),
                "maxItems": .number(Double(SessionSummary.mostSuggestions)),
                "uniqueItems": .bool(true),
                "items": .object([
                    "type": .string("integer"),
                    "minimum": .number(1),
                    "maximum": .number(Double(SessionSummary.mostSuggestions)),
                ]),
                "description": .string(
                    "The suggestions the owner has to correct or fill in before sending, such as one "
                        + "with a placeholder to replace, or to look at before they run it, such as a "
                        + "command that cannot be undone, by their numbers in suggestions of the same "
                        + "call, the first being 1. A click on one puts it into your prompt for the owner to edit "
                        + "and never sends it; left out, every suggestion is sent as it is."
                ),
            ]),
        ],
        alwaysLoad: true
    )

    /// Loaded with the session, as the summary is: the words that tell a
    /// session it is ending name it (`LiveHelperDaemon.endingText`), and the
    /// session must not have to look it up first.
    private static let readyTool = tool(
        "ready_to_end",
        "Tells Saqlume that this session has wrapped up and may be ended: once your turn is over, "
            + "Saqlume asks the owner in its Conversation whether to end the session, and they decide. "
            + "Call it in two cases. Saqlume told you this session is ending: your last open work is closed, "
            + "or the owner ends the session. Or you hold no open work, and what the owner asked this "
            + "session for is done and checked, with nothing to go on with. Not after every answer: a "
            + "question answered, a talk, or work with an obvious next step is no end. First clean up after "
            + "yourself as the project's rules say and tell the owner what came of it, with nothing asked of "
            + "them or offered; then end your turn. asks_owner false in the answer means the owner is not "
            + "asked and the session goes on: why says open_work (you hold what open lists), kept (the owner "
            + "chose to keep the session and has not written since: do not call it again till they do) or "
            + "not_owners. A turn after it, or the owner's next message, takes it back.",
        properties: [:],
        alwaysLoad: true
    )

    /// A duration word: digits and a unit, never zero.
    static let durationPattern = "^0*[1-9]\\d*[smh]$"

    private static let leaseTools: [JSONValue] = [
        tool(
            "take_device",
            "Takes the lease of a test phone, Android emulator or iOS simulator, or asks who has it. "
                + "The answer says taken, extended, "
                + "kept, held or queued. \"held\" means someone else has the phone: do not touch it, "
                + "with one exception: when its lease names apps and yours is not among them, you may "
                + "install or uninstall yours there, naming the phone, but not launch it, run tests or "
                + "do anything else (an install whose app id cannot be read, such as a Gradle task, is "
                + "refused); do not queue for that alone: while you wait, the holder can extend "
                + "by an hour at most. For anything else "
                + "call again with wait to queue for it, or take a free device from others if it "
                + "suits your run, and tell the owner. When any of several will do, name them all in "
                + "devices: you get the first in that order that is free and connected, or with wait "
                + "stand in the queue of each and get the first that comes free; the answer's device "
                + "says which, and any_of how each stands. Once you start on it, you wait for the "
                + "others no more. others lists the running devices of the same "
                + "kind; never create a simulator or an emulator without the owner's word. "
                + "you_hold lists what else you hold: drop each one nothing of yours runs on. "
                + "Take it for as long as the next step needs, with nothing to spare: calling again with for "
                + "extends the lease, others waiting or not. While others wait it can grow by an hour in all, at "
                + "once or in parts, and extend_until says how far; \"kept\" means it did not grow, for you are "
                + "there already or named no for: finish by until and drop it. Pass apps (the app ids you work "
                + "with) to let other sessions install and uninstall other apps beside you. With wait, a session "
                + "that finds the phone held joins the queue, and its place lasts at least until the "
                + "lease ahead of it ends, however long that is; when the phone frees, the first in the "
                + "queue gets a short claim, so ask again (take_device or describe_devices) and "
                + "start your term with a plain take_device call once you start, even with others "
                + "waiting behind you. An answer with handover "
                + "means the owner wants the phone back: stop what you started on it, start nothing "
                + "new and drop it before handover.until, when it passes on by itself. Drop the "
                + "phone as soon as you are done and before you report. \"saved\": false means "
                + "saqlume could not write the answer down: it holds all the same, until saqlume "
                + "restarts.",
            properties: [
                "device": .object([
                    "type": .string("string"),
                    "description": .string(
                        "The phone, as adb or Xcode names it: a serial, an address, an iPhone's name, "
                            + "an emulator's emulator-5554 or its AVD name, or a simulator's UDID or name. "
                            + "Left out, it is the one connected phone; several or none is refused."
                    ),
                ]),
                "devices": .object([
                    "type": .string("array"),
                    "items": .object(["type": .string("string"), "minLength": .number(1), "maxLength": .number(256)]),
                    "minItems": .number(1),
                    "maxItems": .number(16),
                    "description": .string(
                        "In place of device: the devices any one of which will do, the best first, each named as "
                            + "device is. One shut down or away is waited for until it is back. A call that names "
                            + "one of those you wait for takes the place of that request; to need two at once, "
                            + "make a call for each."
                    ),
                ]),
                "for": .object([
                    "type": .string("string"),
                    "pattern": .string(durationPattern),
                    "description": .string(
                        "How long to keep it from now, like 30m or 4h: what the next step needs. At most the "
                            + "setting devices.longest_term, 24h unless changed; when left out, devices.default_term, 4h."
                    ),
                ]),
                "apps": .object([
                    "type": .string("array"),
                    "items": .object([
                        "type": .string("string"), "minLength": .number(1), "maxLength": .number(200),
                    ]),
                    "maxItems": .number(20),
                    "description": .string(
                        "Ids of the apps you work with (Android packages, bundle ids): other "
                            + "sessions may install and uninstall other apps beside you."
                    ),
                ]),
                "wait": .object([
                    "type": .string("string"),
                    "pattern": .string(durationPattern),
                    "description": .string(
                        "Join the queue if the phone is held, like 30m. Any duration queues alike: "
                            + "the place stays until the phone comes to this session, the session "
                            + "ends or it calls drop_device on the phone; a restart of saqlume keeps it."
                    ),
                ]),
            ],
        ),
        tool(
            "drop_device",
            "Gives the lease back. Call it as soon as the phone is no longer needed, and before "
                + "you report. The next session in the queue gets the phone. If you wait in the "
                + "queue for the named phone, your place there goes and the answer is \"unqueued\"; "
                + "left out, the device names only a phone you hold, and no queue is left. "
                + "If the named phone is leased to someone else and you do not wait for it, the "
                + "answer is \"held\" with the holder, and nothing is dropped. still_waiting_for "
                + "lists the devices of the same request you still wait for. \"saved\": false "
                + "means saqlume could not write it down: it holds until saqlume restarts.",
            properties: [
                "device": .object([
                    "type": .string("string"),
                    "description": .string("The phone to give back; the one you hold when left out."),
                ]),
                "devices": .object([
                    "type": .string("array"),
                    "items": .object(["type": .string("string"), "minLength": .number(1), "maxLength": .number(256)]),
                    "minItems": .number(1),
                    "maxItems": .number(16),
                    "description": .string(
                        "In place of device: several to give back or to stop waiting for at once."),
                ]),
            ]
        ),
        tool(
            "describe_devices",
            "Which test phones, Android emulators and booted iOS simulators are connected, who holds each, "
                + "until when, with which apps, who waits in the queue (any_of: the devices any one of which "
                + "will do for it), and a handover when the owner "
                + "wants the phone back; a simulator has kind \"simulator\". "
                + "Remembered phones that are not connected, and leased phones "
                + "the helper does not see (connected: false), are listed too, and one waited for while it is "
                + "off or away has state \"out_of_reach\".",
            properties: [:]
        ),
    ]

    /// [tools] as a helper that does not know the fields of task 322 takes
    /// them (`TrackerFields`): `outcome` gone from `set_stage` and
    /// `set_task`, `severity` and `from_fix` from the findings of
    /// `post_review`.
    static func withoutTrackerFields(_ tools: [JSONValue]) -> [JSONValue] {
        tools.map { tool in
            guard case var .object(listed) = tool, case let .string(name)? = listed["name"],
                  TrackerFields.tools.contains(name),
                  case var .object(schema)? = listed["inputSchema"],
                  case var .object(properties)? = schema["properties"] else { return tool }
            properties["outcome"] = nil
            if case var .object(findings)? = properties["findings"],
               case var .object(items)? = findings["items"],
               case var .object(fields)? = items["properties"] {
                fields["severity"] = nil
                fields["from_fix"] = nil
                items["properties"] = .object(fields)
                findings["items"] = .object(items)
                properties["findings"] = .object(findings)
            }
            schema["properties"] = .object(properties)
            listed["inputSchema"] = .object(schema)
            return .object(listed)
        }
    }

    /// [tools] as a helper that does not know the second group takes them
    /// (`TrackerFields.briefs`, task 388): no `review_brief`, no `files` on
    /// `set_task` and `set_stage`, no `brief` on `post_review`.
    static func withoutBriefFields(_ tools: [JSONValue]) -> [JSONValue] {
        without("review_brief", fields: TrackerFields.briefFields, in: tools)
    }

    /// The same of the third group (`TrackerFields.judges`, task 389): no
    /// `judge_brief`, the tool and the field of `post_review`.
    static func withoutJudgeFields(_ tools: [JSONValue]) -> [JSONValue] {
        without("judge_brief", fields: TrackerFields.judgeFields, in: tools)
    }

    /// [tools] for a helper from before task 419: no `add_release`, no
    /// `release` of `move_task`, which takes `epic` again as that helper
    /// does, and no `composition` of `set_task`.
    static func withoutReleaseFields(_ tools: [JSONValue]) -> [JSONValue] {
        without("add_release", fields: TrackerFields.releaseFields, in: tools).map { tool in
            guard case var .object(listed) = tool, listed["name"] == .string("move_task"),
                case var .object(schema)? = listed["inputSchema"]
            else { return tool }
            schema["required"] = .array([.string("task"), .string("epic")])
            listed["inputSchema"] = .object(schema)
            return .object(listed)
        }
    }

    /// [tools] for a helper from before task 420 (`TrackerFields.releaseSets`),
    /// which keeps a task in one release: `move_task` without `from` and
    /// `add`, and its description and `add_release`'s as before.
    static func withoutReleaseSetFields(_ tools: [JSONValue]) -> [JSONValue] {
        without("", fields: TrackerFields.releaseSetFields, in: tools).map { tool in
            guard case var .object(listed) = tool, case let .string(name)? = listed["name"] else { return tool }
            switch name {
            case "move_task": listed["description"] = .string(moveTaskBeforeSets)
            case "add_release": listed["description"] = .string(addReleaseBeforeSets)
            default: return tool
            }
            return .object(listed)
        }
    }

    /// [tools] for a helper from before task 426 (`TrackerFields.routines`),
    /// which names a routine by its number: `task` again on the tools only of
    /// routines and on `add_task`'s `routine`; no `routine` elsewhere, no
    /// `routine_archive`, no `schedule.key`.
    static func beforeRoutineKeys(_ tools: [JSONValue]) -> [JSONValue] {
        let byNumber: Set = ["finish_run", "run_routine", "propose_edit", "set_edit"]
        return tools.map { tool in
            guard case var .object(listed) = tool, case let .string(name)? = listed["name"],
                case var .object(schema)? = listed["inputSchema"],
                case var .object(properties)? = schema["properties"], properties["routine"] != nil
            else { return tool }
            if byNumber.contains(name) {
                properties["routine"] = nil
                properties["task"] = taskNumber
                if case let .array(required)? = schema["required"] {
                    schema["required"] = .array(required.map { $0 == .string("routine") ? .string("task") : $0 })
                }
            } else if name == "add_task" {
                properties["routine"] = .object([
                    "type": .string("integer"), "minimum": .number(1),
                    "description": .string("The routine whose run you hold, when its run found this task."),
                ])
                if case var .object(schedule)? = properties["schedule"],
                    case var .object(fields)? = schedule["properties"]
                {
                    fields["key"] = nil
                    schedule["properties"] = .object(fields)
                    properties["schedule"] = .object(schedule)
                }
            } else {
                properties["routine"] = nil
                properties["routine_archive"] = nil
            }
            schema["properties"] = .object(properties)
            listed["inputSchema"] = .object(schema)
            return .object(listed)
        }
    }

    /// The arguments of a call of [tool] without the fifth group's fields
    /// when the helper did not say it [known] them (task 419): an older
    /// helper refuses a key it does not know.
    static func releaseArguments(of tool: String, _ given: [String: JSONValue], known: Bool) -> [String: JSONValue] {
        guard !known else { return given }
        var arguments = given
        for (field, tools) in TrackerFields.releaseFields where tools.contains(tool) { arguments[field] = nil }
        return arguments
    }

    /// [tools] for a helper from before task 425 (`TrackerFields.typeFields`):
    /// no `set_fields` and no `fields` of `add_task`.
    static func withoutTypeFields(_ tools: [JSONValue]) -> [JSONValue] {
        without("set_fields", fields: TrackerFields.typeFieldFields, in: tools)
    }

    /// The arguments of a call of [tool] without the eighth group's fields
    /// when the helper did not say it [known] them (task 425).
    static func typeFieldArguments(of tool: String, _ given: [String: JSONValue], known: Bool) -> [String: JSONValue] {
        guard !known else { return given }
        var arguments = given
        for (field, tools) in TrackerFields.typeFieldFields where tools.contains(tool) { arguments[field] = nil }
        return arguments
    }

    /// [tools] for a helper from before task 492 (`TrackerFields.epicFields`):
    /// `set_fields` of a task alone.
    static func withoutEpicFields(_ tools: [JSONValue]) -> [JSONValue] {
        without(nil, fields: TrackerFields.epicFieldFields, in: tools).map { tool in
            guard case var .object(listed) = tool, listed["name"] == .string("set_fields"),
                case var .object(schema)? = listed["inputSchema"]
            else { return tool }
            schema["required"] = .array([.string("task"), .string("fields")])
            listed["inputSchema"] = .object(schema)
            return .object(listed)
        }
    }

    /// [tools] for a helper from before task 447 (`TrackerFields.ownersWords`):
    /// no `words` of `describe_tracker`.
    static func withoutOwnersWords(_ tools: [JSONValue]) -> [JSONValue] {
        without(nil, fields: TrackerFields.ownersWordsFields, in: tools)
    }

    /// The arguments of a call of [tool] without the ninth group's fields
    /// when the helper did not say it [known] them (task 447).
    static func ownersWordsArguments(
        of tool: String, _ given: [String: JSONValue], known: Bool
    ) -> [String: JSONValue] {
        guard !known else { return given }
        var arguments = given
        for (field, tools) in TrackerFields.ownersWordsFields where tools.contains(tool) { arguments[field] = nil }
        return arguments
    }

    /// [tools] for a helper from before task 452 (`TrackerFields.taskFolders`):
    /// no `folder` of `take_task` and `set_stage`.
    static func withoutTaskFolders(_ tools: [JSONValue]) -> [JSONValue] {
        without(nil, fields: TrackerFields.taskFolderFields, in: tools)
    }

    /// [tools] for a helper from before task 382 (`TrackerFields.lineComments`):
    /// no `answer_comments`.
    static func withoutLineComments(_ tools: [JSONValue]) -> [JSONValue] {
        without("answer_comments", fields: [:], in: tools)
    }

    /// [tools] for a helper from before task 453
    /// (`TrackerFields.sessionFolders`): no `folder` of `set_summary`, and
    /// `answer_comments` of a task alone.
    static func withoutSessionFolders(_ tools: [JSONValue]) -> [JSONValue] {
        without(nil, fields: TrackerFields.sessionFolderFields, in: tools).map { tool in
            guard case var .object(listed) = tool, listed["name"] == .string("answer_comments"),
                case var .object(schema)? = listed["inputSchema"]
            else { return tool }
            schema["required"] = .array([.string("task"), .string("answers")])
            listed["inputSchema"] = .object(schema)
            return .object(listed)
        }
    }

    /// The arguments of a call of [tool] without the twelfth group's fields
    /// when the helper did not say it [known] it (task 453).
    static func sessionFolderArguments(
        of tool: String, _ given: [String: JSONValue], known: Bool
    ) -> [String: JSONValue] {
        guard !known else { return given }
        var arguments = given
        for (field, tools) in TrackerFields.sessionFolderFields where tools.contains(tool) { arguments[field] = nil }
        return arguments
    }

    /// [tools] for a helper from before task 529 (`TrackerFields.waits`): no
    /// `waiting` of `set_summary`, nor the word of it.
    static func withoutWaits(_ tools: [JSONValue]) -> [JSONValue] {
        without(nil, fields: TrackerFields.waitFields, in: tools).map { tool in
            guard case var .object(listed) = tool, listed["name"] == .string("set_summary"),
                case let .string(text)? = listed["description"]
            else { return tool }
            listed["description"] = .string(text.replacingOccurrences(of: waitingWord, with: ""))
            return .object(listed)
        }
    }

    /// [tools] for a helper from before task 666 (`TrackerFields.limitWaits`):
    /// `waiting` takes no `limit`.
    static func withoutLimitWaits(_ tools: [JSONValue]) -> [JSONValue] {
        tools.map { tool in
            guard case var .object(listed) = tool, listed["name"] == .string("set_summary"),
                case var .object(schema)? = listed["inputSchema"],
                case var .object(properties)? = schema["properties"],
                case var .object(waiting)? = properties["waiting"],
                case var .object(fields)? = waiting["properties"],
                case var .object(whom)? = fields["for"], case let .string(text)? = whom["description"]
            else { return tool }
            whom["enum"] = .array([.string("owner"), .string("own")])
            whom["description"] = .string(text.replacingOccurrences(of: limitWaitWord, with: ""))
            fields["for"] = .object(whom)
            waiting["properties"] = .object(fields)
            properties["waiting"] = .object(waiting)
            schema["properties"] = .object(properties)
            listed["inputSchema"] = .object(schema)
            return .object(listed)
        }
    }

    /// The arguments of a call of [tool] with the marks of the thirteenth and
    /// the eighteenth group when the helper said it knows them, and without
    /// the field when it does not (task 529).
    static func waitArguments(
        of tool: String, _ given: [String: JSONValue], known: Bool, limitKnown: Bool
    ) -> [String: JSONValue] {
        var arguments = given
        guard tool == "set_summary" else { return arguments }
        arguments[TrackerFields.waitingMarkKey] = known ? .bool(true) : nil
        arguments[TrackerFields.limitWaitMarkKey] = known && limitKnown ? .bool(true) : nil
        if !known { arguments["waiting"] = nil }
        return arguments
    }

    /// The arguments of a call of [tool] with the mark of the tenth group
    /// when the helper said it [known] it, and without its field when it did
    /// not (task 452).
    static func taskFolderArguments(
        of tool: String, _ given: [String: JSONValue], known: Bool
    ) -> [String: JSONValue] {
        var arguments = given
        if TrackerFields.folderMarked.contains(tool) {
            arguments[TrackerFields.folderMarkKey] = known ? .bool(true) : nil
        }
        guard !known else { return arguments }
        for (field, tools) in TrackerFields.taskFolderFields where tools.contains(tool) { arguments[field] = nil }
        return arguments
    }

    /// [tools] without the tool [gone] and the [fields] of others, by field.
    private static func without(
        _ gone: String?, fields: [String: Set<String>], in tools: [JSONValue]
    ) -> [JSONValue] {
        tools.compactMap { tool in
            guard case var .object(listed) = tool, case let .string(name)? = listed["name"] else { return tool }
            if name == gone { return nil }
            let dropped = fields.filter { $0.value.contains(name) }.map(\.key)
            guard !dropped.isEmpty, case var .object(schema)? = listed["inputSchema"],
                case var .object(properties)? = schema["properties"]
            else { return tool }
            for field in dropped { properties[field] = nil }
            schema["properties"] = .object(properties)
            listed["inputSchema"] = .object(schema)
            return .object(listed)
        }
    }

    /// The arguments of a call of [tool] without the second, the third and
    /// the fourth group's fields when the helper did not say it knows them: a model may
    /// still send what an older schema showed it, and the helper would
    /// refuse the call.
    static func briefArguments(
        of tool: String, _ given: [String: JSONValue], known: Bool, judgesKnown: Bool, reviewsKnown: Bool
    ) -> [String: JSONValue] {
        var arguments = given
        let gone = (known ? [:] : TrackerFields.briefFields)
            .merging(judgesKnown ? [:] : TrackerFields.judgeFields) { mine, _ in mine }
            .merging(reviewsKnown ? [:] : TrackerFields.reviewFields) { mine, _ in mine }
        for (field, tools) in gone where tools.contains(tool) { arguments[field] = nil }
        // Told, an offer that names no finding is of none; untold, the
        // session may have had no field to name it in.
        if reviewsKnown, tool == "offer_task" { arguments[TrackerFields.markKey] = .bool(true) }
        return arguments
    }

    /// The arguments of a call of [tool] as the helper is to be asked them,
    /// by whether it said it [known] the fields of task 322: the mark
    /// `tracker_fields_known` added when it did, the fields dropped when it
    /// did not — a model may still send what an older schema showed it.
    static func trackerArguments(
        of tool: String, _ given: [String: JSONValue], known: Bool
    ) -> [String: JSONValue] {
        guard TrackerFields.tools.contains(tool) else { return given }
        var arguments = given
        arguments[TrackerFields.markKey] = nil
        if known {
            arguments[TrackerFields.markKey] = .bool(true)
            return arguments
        }
        arguments["outcome"] = nil
        if case let .array(findings)? = arguments["findings"] {
            arguments["findings"] = .array(findings.map { finding in
                guard case var .object(fields) = finding else { return finding }
                fields["severity"] = nil
                fields["from_fix"] = nil
                return .object(fields)
            })
        }
        return arguments
    }

    /// The arguments the helper is asked with. A capture is a scale-1 picture
    /// unless the agent asks for more: half the pixels of a Retina one, every
    /// word still readable, and a quarter of the agent's context spent on it.
    static func arguments(of tool: String, _ given: [String: JSONValue]) -> [String: JSONValue] {
        guard tool == "capture_screen", given["scale"] == nil else { return given }
        return given.merging(["scale": .number(1)]) { mine, _ in mine }
    }

    /// How long a tool's answer is waited for. A capture may wait for the
    /// owner, whom the window gives two minutes and a half at most
    /// (`agents.picture_wait`): Codex ends a call at three. Every other route
    /// answers at once. The same as `scripts/saqlume-ask.py`.
    static func patience(of tool: String) -> Duration {
        switch tool {
        case "capture_screen": .seconds(165)
        // git reads the copy and the project, and the package is written
        // twice (task 388).
        case "start_review", "review_brief", "judge_brief": .seconds(60)
        default: .seconds(10)
        }
    }

    /// What the agent can do about a refusal, where there is something.
    static func advice(for code: String) -> String? {
        switch code {
        case "awaiting_owner": "Tell the owner you are waiting and ask again later."
        case "queue_busy": "Try again once describe_queues shows it empty; stop nobody's command for it."
        case "setting_owner_word":
            "Ask the owner whether to change it, saying what it is now and what it would be, and call set_setting "
                + "again with their answer in quote."
        case "setting_file_busy": "Try again in a few seconds."
        case "setting_no_reason": "Call set_setting again with why."
        case "setting_refused": "Go on without it, and tell the owner what that leaves undone."
        case "no_load_queue": "Run heavy commands as usual; saqlume-run runs them at once."
        case "foreign_session":
            "Ask the owner to make this session saqlume's, and do not try again until they say it is."
        case "screen_recording_needed":
            "The owner has a plaque that opens System Settings › Privacy & Security › "
                + "Screen & System Audio Recording: ask them to turn saqlume on there, "
                + "then to quit and reopen saqlume."
        case "no_such_window":
            "Name the app as its menu shows it or by its bundle id; the window must "
                + "be on the screen, not minimised."
        case "tracker_gate":
            "Hand over with set_task review on a gate or on the last stage, then wait for the "
                + "owner; to work on it again, set_stage to the gate a task or an epic waits on before the "
                + "last stage, or back a stage."
        case "tracker_stage_outcome":
            "Call it again with outcome, one or two sentences of what was done on the stage. Send it even "
                + "when the schema you hold does not list it: a schema read before the helper learned the "
                + "field stays as it was. Only if the call is then refused for that field, ask the owner to "
                + "restart this session."
        case "tracker_stage_skip":
            "Go through that stage, or give a reason in skip when it is optional and never entered, "
                + "or a trial the owner accepted on this path."
        case "tracker_stage_limit":
            "The owner answers with Continue in the window, and with Stop as well when the stage's "
                + "time ran out; once their last words in the task's feed end with \"continue\" or its word "
                + "in the user's language («продолжай», «продолжи»), set_stage goes on. At a gate where "
                + "you called them, their acceptance goes on too; a gate they accepted already needs "
                + "only their continue: do not ask them to accept it again."
        case "tracker_stage_missed":
            "Go back to that stage with set_stage, then on through the stages after it."
        case "tracker_gate_skip":
            "Enter the gate, put the proposal to skip it or the options there for the owner, hand "
                + "over with set_task review and wait."
        case "tracker_stage_not_last":
            "Move the task on to its last stage with set_stage, or ask the owner to close it."
        case "tracker_no_such_stage":
            "Read the stages the workflow lists with describe_tracker and use one of their keys."
        case "tracker_no_accept":
            "Make the changes the owner's last words ask for, if any, and wait: the owner accepts "
                + "with the word the refusal names, last on a line of their words, or with a press on Accept."
        case "tracker_not_held":
            "Take the task with take_task first, a release with take_release, or leave it to the "
                + "session that holds it."
        case "tracker_stage_stale":
            "Read the item again with describe_tracker: it has changed since."
        case "tracker_releases_off":
            "Releases are switched off in this project's workflow: leave the releases as they are, "
                + "or ask the owner to switch them on."
        case "tracker_not_deferred":
            "Nothing to put back and no wait to lift: read the task with describe_tracker, take it with "
                + "take_task to work on it."
        case "tracker_deferred":
            "The refusal says on what you may put a deferred task back into the plan, with set_task open. "
                + "Without it leave the task alone and tell the owner."
        case "tracker_reason_needed":
            "Call set_task again with the same status and reason, one line that says why."
        case "tracker_waiting":
            "Leave the task alone while it has something to wait for: it opens by itself once the tasks it "
                + "waits on close. When there is nothing left to wait for, the refusal says on what you may "
                + "lift the wait, with set_task open; then take it with take_task."
        case "tracker_bad_wait", "tracker_wait_cycle":
            "Fix the list of tasks to wait on, or tell the owner what the task waits for."
        case "tracker_release_unfinished":
            "Finish the tasks the refusal names, or ask the owner to move them to another release, "
                + "then try again."
        case "tracker_offers_open":
            "The owner decides each offer first: list them to the owner and wait."
        case "tracker_question_open":
            "Wait for the owner's answer, or take the question back with set_question when it is no longer "
                + "needed."
        case "tracker_owner_word":
            "Offer it with offer_task on the task you hold, or ask the owner and quote their words. "
                + "To defer a task or put it back into the plan, quote what the refusal says the owner's "
                + "setting asks."
        case "tracker_no_verdict":
            "Have a fresh agent judge the finding, then call offer_task again with its verdict and the "
                + "decision it recommends."
        case "tracker_offer_line_unfit":
            "Shorten the field the refusal names to one line of at most 300 characters, then call "
                + "offer_task again with the same verdict and recommend."
        case "tracker_question_no_verdict":
            "Have a fresh agent judge the question, then call ask_owner again with its verdict and, with "
                + "options, the option it recommends."
        case "tracker_question_line_unfit":
            "Shorten the field the refusal names to one line of at most 300 characters, then call "
                + "ask_owner again with the rest as it was."
        case "tracker_question_show_alone":
            "Call ask_owner with show: true and task or epic alone."
        case "tracker_no_comment":
            "Read the task again with describe_tracker: line_comments names its open comments."
        case "tracker_comment_answer_unsaid":
            "Call answer_comments again with text in that answer."
        case "tracker_offer_decided":
            "Read the item again with describe_tracker: the owner's decision stands."
        case "tracker_review_owed":
            "Have Saqlume review the stage with start_review and end your turn, or say with post_review in "
                + "no_round why the round is none; where start_review is not among your tools, hand the "
                + "round's result with post_review."
        case "tracker_fix_unreviewed":
            "Have a round of review check the fixes: set_stage onto the review stage, then start_review. With "
                + "no round left, post the table of the rounds and call the owner with set_task review with "
                + "reason; do not look for another way past the stage."
        case "tracker_no_round":
            "Hand the round the refusal names, or the last one with corrected: true."
        case "tracker_review_first":
            "Have Saqlume review the stage first with start_review."
        case "tracker_review_by_app":
            "Saqlume reviews and judges now: call start_review with folder and end your turn; tell what you "
                + "do otherwise than the judge with post_review fates."
        case "tracker_review_going":
            "End your turn: Saqlume tells you the result when the judge is done."
        case "tracker_review_held":
            "Ask the owner whether to begin the review again, and call start_review with quote, their words."
        case "tracker_design_round":
            "Say in reason how the approach changed; for a third review and on, ask the owner and quote "
                + "their words in quote."
        case "tracker_design_unreviewed":
            "Have Saqlume review the design with start_review first, or call the owner with set_task review "
                + "with reason."
        case "tracker_findings_unoffered":
            "Offer each finding the refusal names with offer_task and finding, or give it another fate with "
                + "post_review fates."
        case "tracker_bar_question":
            "Leave the question to the owner: their press answers it and corrects the result."
        case "tracker_title_changed":
            "Read the title the refusal names: the owner may have set it. Leave it, or propose yours with that "
                + "title in from."
        case "tracker_title_question":
            "Call set_title with quote, the owner's words; withdraw takes the proposal back."
        case "tracker_no_finding":
            "Name a finding of the stage's last result whose fate is offer, or leave finding out."
        case "tracker_bad_review":
            "Fix the field the refusal names and hand the result again."
        default: nil
        }
    }

    private static let runID: JSONValue = .object([
        "type": .string("string"),
        "description": .string("The run id run_in_app answered with."),
    ])

    private static func tool(
        _ name: String,
        _ description: String,
        properties: [String: JSONValue],
        required: [String] = [],
        alwaysLoad: Bool = false,
        readOnly: Bool = false
    ) -> JSONValue {
        var schema: [String: JSONValue] = [
            "type": .string("object"),
            "properties": .object(properties),
            "additionalProperties": .bool(false),
        ]
        if !required.isEmpty { schema["required"] = .array(required.map(JSONValue.string)) }
        var listed: [String: JSONValue] = [
            "name": .string(name),
            "description": .string(description),
            "inputSchema": .object(schema),
        ]
        if readOnly { listed["annotations"] = .object(["readOnlyHint": .bool(true)]) }
        if alwaysLoad { listed["_meta"] = .object(["anthropic/alwaysLoad": .bool(true)]) }
        return .object(listed)
    }
}
