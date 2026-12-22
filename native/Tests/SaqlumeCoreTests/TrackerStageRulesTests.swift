import Foundation
import XCTest

@testable import SaqlumeCore

/// The stage rules alone, without a disk. Each case names the property of
/// `tool/tracker_model/TrackerStages.tla` it pins.
final class TrackerStageRulesTests: XCTestCase {
    /// The standard task cycle: requirements (gate, optional), design (gate,
    /// optional), plan (optional), build, trial (gate: entered, optional),
    /// review, verify, acceptance (gate).
    private let cycle: TrackerCycle = {
        guard case let .success(workflow) = TrackerWorkflow.parse(TrackerWorkflowStandard.copyText(.en)),
              let cycle = workflow.cycles[.task]
        else { fatalError("the standard workflow does not parse") }
        return cycle
    }()

    private func state(
        _ stage: String?, entered: [String] = [], skipped: [String] = [], accepted: String? = nil,
        atGate: String? = nil, marked: Bool = true, cleared: [String] = []
    ) -> TrackerStageState {
        TrackerStageState(
            stage: stage, entered: entered, skipped: skipped, accepted: accepted, atGate: atGate,
            marked: marked, cleared: cleared)
    }

    private func refusal(
        _ result: Result<TrackerStageState, TrackerStageRefusal>
    ) -> TrackerStageRefusal? {
        if case let .failure(refusal) = result { return refusal }
        return nil
    }

    // SkipOnlyOptionalUnentered: a step forward passes over optional stages
    // never entered only, with a reason, and only they come into skipped.
    // In auto: in interactive the gates on the way are not passed over at
    // all (testInteractiveNeverPassesOverAGate).
    func testForwardSkipsOnlyOptionalUnenteredStagesWithAReason() throws {
        let start = state(nil)
        let moved = try TrackerStageRules.move(
            from: start, to: "build", skip: "a typo", mode: .auto, cycle: cycle
        ).get()
        XCTAssertEqual(moved.stage, "build")
        XCTAssertEqual(moved.entered, ["build"])
        XCTAssertEqual(moved.skipped, ["requirements", "design", "plan"])
        XCTAssertTrue(moved.marked)

        // No reason, or one of spaces only: refused.
        for skip in [nil, "", "  \n"] {
            XCTAssertEqual(
                refusal(
                    TrackerStageRules.move(
                        from: start, to: "build", skip: skip, mode: .auto, cycle: cycle)),
                .stageSkip("requirements"), "\(String(describing: skip))")
        }
        // build is not optional: verify cannot be reached past it.
        let onPlan = state("plan", entered: ["plan"], skipped: ["requirements", "design"])
        XCTAssertEqual(
            refusal(
                TrackerStageRules.move(
                    from: onPlan, to: "verify", skip: "why", mode: .interactive, cycle: cycle)),
            .stageSkip("build"))
        // The next stage needs no reason; a reason given is not a skip.
        let next = try TrackerStageRules.move(
            from: onPlan, to: "build", skip: "unused", mode: .interactive, cycle: cycle
        ).get()
        XCTAssertEqual(next.skipped, ["requirements", "design"])
        XCTAssertEqual(next.entered, ["plan", "build"])
        // The same stage again changes nothing.
        XCTAssertEqual(
            try TrackerStageRules.move(
                from: onPlan, to: "plan", skip: nil, mode: .interactive, cycle: cycle
            ).get(), onPlan)
    }

    // GateHeld (the second half): no step forward passes over a stage the
    // item entered, not straight and not through a step back.
    // GateNotSkippedInInteractive: in interactive no step forward passes
    // over a gate, whatever the reason; the session enters it (task 116).
    func testInteractiveNeverPassesOverAGate() throws {
        func move(_ from: TrackerStageState, _ to: String, _ skip: String?, _ mode: TrackerMode)
            -> Result<TrackerStageState, TrackerStageRefusal>
        {
            TrackerStageRules.move(from: from, to: to, skip: skip, mode: mode, cycle: cycle)
        }
        // A reason opens no gate: task 100 skipped requirements and design so.
        XCTAssertEqual(refusal(move(state(nil), "build", "a typo", .interactive)), .gateSkip("requirements"))
        XCTAssertEqual(refusal(move(state(nil), "design", "said it all", .interactive)), .gateSkip("requirements"))
        // Entering the first gate is open.
        XCTAssertEqual(try move(state(nil), "requirements", nil, .interactive).get().stage, "requirements")
        // Accepted requirements do not open design.
        let accepted = state("requirements", entered: ["requirements"], accepted: "requirements")
        XCTAssertEqual(
            refusal(move(accepted, "build", "nothing to design", .interactive)), .gateSkip("design"))
        // A stage that is not optional is named first, as before.
        XCTAssertEqual(refusal(move(accepted, "verify", "why", .interactive)), .stageSkip("build"))
        // Into design, then past plan with a reason: plan is no gate.
        let onDesign = try move(accepted, "design", nil, .interactive).get()
        XCTAssertEqual(onDesign.stage, "design")
        var designAccepted = onDesign
        designAccepted.accepted = "design"
        let built = try move(designAccepted, "build", "a single step", .interactive).get()
        XCTAssertEqual(built.skipped, ["plan"])
        // Auto passes optional gates with a reason, as before.
        XCTAssertEqual(
            try move(state(nil), "build", "a typo", .auto).get().skipped,
            ["requirements", "design", "plan"])
    }

    // named (task 127): leaving a gate on the owner's words, the step passes
    // over the gates those words name (ownerSkips) as optional stages. A
    // gate not named holds, a required stage cannot be passed over whatever
    // the words, and the last stage is never passed.
    func testAGateTheOwnersWordsNameIsPassedOver() throws {
        let accepted = state("requirements", entered: ["requirements"], accepted: "requirements")
        func move(_ from: TrackerStageState, _ to: String, _ skips: Set<String>)
            -> Result<TrackerStageState, TrackerStageRefusal>
        {
            TrackerStageRules.move(
                from: from, to: to, skip: "said so", mode: .interactive, cycle: cycle, ownerSkips: skips)
        }
        let built = try move(accepted, "build", ["design"]).get()
        XCTAssertEqual(built.stage, "build")
        XCTAssertEqual(built.skipped, ["design", "plan"])
        XCTAssertEqual(try move(accepted, "plan", ["design"]).get().skipped, ["design"])
        // A gate the words do not name holds, as before.
        XCTAssertEqual(refusal(move(accepted, "build", [])), .gateSkip("design"))
        XCTAssertEqual(refusal(move(accepted, "build", ["acceptance"])), .gateSkip("design"))
        // Named or not, a required stage is not passed over, nor the last.
        XCTAssertEqual(refusal(move(accepted, "review", ["design"])), .stageSkip("build"))
        let onTrial = state(
            "trial", entered: ["requirements", "design", "build", "trial"], accepted: "trial")
        XCTAssertEqual(refusal(move(onTrial, "acceptance", ["acceptance"])), .stageSkip("review"))
        // A stage entered before and stepped back from (task 168's design,
        // a step taken by mistake) is passed over on the owner's words that
        // name it, and on nothing else (task 170).
        let back = state("requirements", entered: ["requirements", "design"], accepted: "requirements")
        XCTAssertEqual(try move(back, "build", ["design"]).get().skipped, ["design", "plan"])
        XCTAssertEqual(refusal(move(back, "build", [])), .stageSkip("design"))
        XCTAssertEqual(
            refusal(TrackerStageRules.move(
                from: back, to: "build", skip: "said so", mode: .auto, cycle: cycle)),
            .stageSkip("design"))
        // Still a reason is needed for the stages passed over.
        XCTAssertEqual(
            refusal(TrackerStageRules.move(
                from: accepted, to: "build", skip: nil, mode: .interactive, cycle: cycle,
                ownerSkips: ["design"])),
            .stageSkip("design"))
    }

    // Task 188: the trial the owner accepted on this path comes into
    // cleared as the task leaves it forward, and a session passes over it
    // again with a reason once the task is back from further on. Entering it
    // or going back from it ends that: the old acceptance no longer speaks.
    func testATrialTheOwnerAcceptedIsSkippedAgainWithAReason() throws {
        func move(_ from: TrackerStageState, _ to: String, _ skip: String? = nil, _ mode: TrackerMode = .interactive)
            -> Result<TrackerStageState, TrackerStageRefusal>
        {
            TrackerStageRules.move(from: from, to: to, skip: skip, mode: mode, cycle: cycle)
        }
        let entered = ["requirements", "design", "build", "trial"]
        let accepted = state("trial", entered: entered, skipped: ["plan"], accepted: "trial")
        let onReview = try move(accepted, "review").get()
        XCTAssertEqual(onReview.cleared, ["trial"])
        // Back from acceptance to build: the trial stays accepted.
        let onAcceptance = try move(try move(onReview, "verify").get(), "acceptance").get()
        let back = try TrackerStageRules.returning(from: onAcceptance, to: "build", cycle: cycle).get()
        XCTAssertEqual(back.cleared, ["trial"])
        let byStep = try move(onReview, "build").get()
        XCTAssertEqual(byStep.cleared, ["trial"])

        // Skipped again with a reason, and it stays accepted for the next round.
        let skipped = try move(back, "review", "only tests changed").get()
        XCTAssertEqual(skipped.stage, "review")
        XCTAssertEqual(skipped.skipped, ["plan", "trial"])
        XCTAssertEqual(skipped.cleared, ["trial"])
        XCTAssertEqual(refusal(move(back, "review")), .stageSkip("trial"), "no reason")
        XCTAssertEqual(refusal(move(back, "review", "   ")), .stageSkip("trial"), "a blank reason")
        XCTAssertEqual(
            refusal(move(back, "review", String(repeating: "x", count: TrackerStageRules.longestReason + 1))),
            .stageSkip("trial"), "a reason too long")

        // Entered again, it waits for a new acceptance.
        let onTrial = try move(back, "trial").get()
        XCTAssertEqual(onTrial.cleared, [])
        XCTAssertEqual(refusal(move(onTrial, "review")), .gate("trial"))

        // Sent back from the trial itself: no longer accepted.
        let redo = try move(accepted, "build").get()
        XCTAssertEqual(redo.cleared, [])
        XCTAssertEqual(refusal(move(redo, "review", "fixed")), .stageSkip("trial"))
        var held = accepted
        held.accepted = nil
        let returned = try TrackerStageRules.returning(from: held, to: "build", cycle: cycle).get()
        XCTAssertEqual(returned.cleared, [])
        // The owner's Return onto the trial from further on: it waits anew.
        XCTAssertEqual(
            try TrackerStageRules.returning(from: onReview, to: "trial", cycle: cycle).get().cleared, [],
            "a Return onto the trial forgets it")

        // Left forward with no acceptance (auto), it is not accepted.
        let inAuto = try move(state("trial", entered: entered), "review", nil, .auto).get()
        XCTAssertEqual(inAuto.cleared, [])
        // Only a gate that holds once entered comes in: requirements does not.
        let fromRequirements = try move(
            state("requirements", entered: ["requirements"], accepted: "requirements"), "design").get()
        XCTAssertEqual(fromRequirements.cleared, [])
        // A cleared key on a stage that is no trial lets nothing pass.
        let written = state(
            "requirements", entered: ["requirements", "design"], accepted: "requirements",
            cleared: ["design"])
        XCTAssertEqual(refusal(move(written, "plan", "x", .auto)), .stageSkip("design"))
    }

    // OnEntry (task 121): the trial is a gate that holds only once entered.
    // GateNotSkippedInInteractive leaves it out: in interactive it is
    // passed over with a reason, as an optional stage. GateHeld holds it
    // once entered, and after a step back to build it waits again and can
    // no longer be skipped (SkipOnlyOptionalUnentered). In auto it does not
    // hold, as no gate in the middle does.
    func testTheTrialHoldsOnlyOnceEntered() throws {
        func move(_ from: TrackerStageState, _ to: String, _ skip: String?, _ mode: TrackerMode)
            -> Result<TrackerStageState, TrackerStageRefusal>
        {
            TrackerStageRules.move(from: from, to: to, skip: skip, mode: mode, cycle: cycle)
        }
        XCTAssertEqual(cycle.stage("trial")?.gate, true)
        XCTAssertEqual(cycle.stage("trial")?.gateOnEntry, true)
        XCTAssertEqual(cycle.stage("requirements")?.gateOnEntry, false)
        let onBuild = state(
            "build", entered: ["requirements", "design", "build"], skipped: ["plan"])

        // Nothing to look at: skipped with a reason in interactive.
        let skipped = try move(onBuild, "review", "documents only", .interactive).get()
        XCTAssertEqual(skipped.stage, "review")
        XCTAssertEqual(skipped.skipped, ["plan", "trial"])
        // Without a reason it is refused as any optional stage.
        XCTAssertEqual(refusal(move(onBuild, "review", nil, .interactive)), .stageSkip("trial"))

        // Entered, it holds: no step forward without the owner's acceptance.
        let onTrial = try move(onBuild, "trial", nil, .interactive).get()
        XCTAssertEqual(refusal(move(onTrial, "review", nil, .interactive)), .gate("trial"))
        XCTAssertNotNil(
            try? TrackerStageRules.review(onTrial, mode: .interactive, cycle: cycle, kind: .task).get())
        var accepted = onTrial
        accepted.accepted = "trial"
        XCTAssertEqual(try move(accepted, "review", nil, .interactive).get().stage, "review")

        // Redo on the owner's word: back to build, the acceptance goes, the
        // trial can no longer be skipped and waits again once entered.
        let redo = try move(accepted, "build", nil, .interactive).get()
        XCTAssertNil(redo.accepted)
        XCTAssertEqual(refusal(move(redo, "review", "fixed", .interactive)), .stageSkip("trial"))
        let again = try move(redo, "trial", nil, .interactive).get()
        XCTAssertEqual(refusal(move(again, "review", nil, .interactive)), .gate("trial"))

        // In auto it does not hold, and no hand-over is taken there.
        XCTAssertEqual(try move(onTrial, "review", nil, .auto).get().stage, "review")
        XCTAssertEqual(
            refusal(TrackerStageRules.review(onTrial, mode: .auto, cycle: cycle, kind: .task)),
            .gate("trial"))
        XCTAssertEqual(TrackerStageRules.passesInAuto("trial", cycle: cycle), "trial")

        // Requirements and design stay full gates (task 116).
        XCTAssertEqual(
            refusal(move(state(nil), "build", "a typo", .interactive)), .gateSkip("requirements"))
    }

    // The standard task cycle checks in full last: build, trial, review,
    // verify, acceptance (task 116). A task that entered verify under the
    // old order goes through review and verify again before acceptance.
    func testTheFullCheckComesLastAndOldTasksGoThroughItAgain() throws {
        XCTAssertEqual(
            cycle.stages.map(\.id),
            ["requirements", "design", "plan", "build", "trial", "review", "verify", "acceptance"])
        let skipped = ["requirements", "design", "plan"]
        let onReview = state("review", entered: ["build", "verify", "trial", "review"], skipped: skipped)
        XCTAssertEqual(
            refusal(
                TrackerStageRules.move(
                    from: onReview, to: "acceptance", skip: "checked", mode: .interactive, cycle: cycle)),
            .stageSkip("verify"))
        XCTAssertEqual(
            try TrackerStageRules.move(
                from: onReview, to: "verify", skip: nil, mode: .interactive, cycle: cycle
            ).get().stage, "verify")
        // On verify, review is behind it and missed: back to it first.
        let onVerify = state("verify", entered: ["build", "verify"], skipped: skipped)
        XCTAssertEqual(
            refusal(
                TrackerStageRules.move(
                    from: onVerify, to: "acceptance", skip: nil, mode: .interactive, cycle: cycle)),
            .stageMissed("review"))
        XCTAssertEqual(
            try TrackerStageRules.move(
                from: onVerify, to: "review", skip: nil, mode: .interactive, cycle: cycle
            ).get().stage, "review")
    }

    // A required stage behind the item it never went through (the file
    // changed) is gone through first: no step forward past it. A missed
    // optional one, a gate too, holds nothing; one skipped before stays
    // skipped. Only the owner's acceptance of a release's publish gate goes
    // past a missed stage (task 116 and its review, findings 2 and 3).
    func testAMissedStageThatCannotBeSkippedIsGoneThroughFirst() throws {
        // review is not optional: refused in either mode.
        let onVerify = state("verify", entered: ["build", "verify"], skipped: ["requirements", "design", "plan"])
        for mode in [TrackerMode.interactive, .auto] {
            XCTAssertEqual(
                refusal(
                    TrackerStageRules.move(from: onVerify, to: "acceptance", skip: nil, mode: mode, cycle: cycle)),
                .stageMissed("review"), "\(mode)")
        }
        // Back to it is open; on from there, verify is entered and ahead.
        let back = try TrackerStageRules.move(
            from: onVerify, to: "review", skip: nil, mode: .interactive, cycle: cycle
        ).get()
        XCTAssertEqual(
            try TrackerStageRules.move(from: back, to: "verify", skip: nil, mode: .interactive, cycle: cycle)
                .get().stage, "verify")
        // trial is optional and no gate: missed, it holds nothing.
        let reviewed = state("review", entered: ["build", "review"], skipped: ["requirements", "design", "plan"])
        XCTAssertEqual(
            try TrackerStageRules.move(from: reviewed, to: "verify", skip: nil, mode: .interactive, cycle: cycle)
                .get().stage, "verify")
        // Gates skipped before the rule stay skipped: nothing is missed.
        let built = state("build", entered: ["build"], skipped: ["requirements", "design", "plan"])
        XCTAssertNotNil(
            try? TrackerStageRules.move(from: built, to: "trial", skip: nil, mode: .interactive, cycle: cycle).get())
        // Optional gates missed hold nothing, in either mode.
        let noGates = state("build", entered: ["build"], skipped: ["plan"])
        for mode in [TrackerMode.interactive, .auto] {
            XCTAssertNotNil(
                try? TrackerStageRules.move(from: noGates, to: "trial", skip: nil, mode: mode, cycle: cycle).get(),
                "\(mode)")
        }
        // On a gate the gate holds first; the owner's acceptance of a gate
        // that is no release's publish gate does not go past a missed
        // required stage: "changes" before the release's "version".
        let onVersion = state("version", entered: ["version"])
        XCTAssertEqual(
            refusal(
                TrackerStageRules.move(
                    from: onVersion, to: "verify", skip: nil, mode: .interactive, cycle: releaseCycle,
                    status: nil, kind: .release)),
            .gate("version"))
        var versionAccepted = onVersion
        versionAccepted.accepted = "version"
        XCTAssertEqual(
            refusal(
                TrackerStageRules.move(
                    from: versionAccepted, to: "verify", skip: nil, mode: .interactive, cycle: releaseCycle,
                    status: nil, kind: .release)),
            .stageMissed("changes"))
    }

    func testAnEnteredGateCannotBeSkippedAfterGoingBack() throws {
        // Entered design, went back to requirements, got it accepted.
        let back = try TrackerStageRules.move(
            from: state("design", entered: ["requirements", "design"]), to: "requirements",
            skip: nil, mode: .interactive, cycle: cycle
        ).get()
        var accepted = back
        accepted.accepted = "requirements"
        XCTAssertEqual(
            refusal(
                TrackerStageRules.move(
                    from: accepted, to: "build", skip: "design is done", mode: .interactive,
                    cycle: cycle)),
            .stageSkip("design"))
        // Through design it goes, and design holds again.
        let onDesign = try TrackerStageRules.move(
            from: accepted, to: "design", skip: nil, mode: .interactive, cycle: cycle
        ).get()
        XCTAssertEqual(
            refusal(
                TrackerStageRules.move(
                    from: onDesign, to: "plan", skip: nil, mode: .interactive, cycle: cycle)),
            .gate("design"))
    }

    // MoveTo of the model (back): any earlier stage, entered keeps growing,
    // accepted goes, skipped loses the keys from the target on.
    func testBackIsAlwaysAllowedKeepsEnteredForgetsLaterSkips() throws {
        let onVerify = state(
            "verify", entered: ["design", "build", "verify"], skipped: ["requirements", "plan"],
            accepted: "verify")
        let back = try TrackerStageRules.move(
            from: onVerify, to: "plan", skip: nil, mode: .interactive, cycle: cycle
        ).get()
        XCTAssertEqual(back.stage, "plan")
        XCTAssertEqual(back.entered, ["design", "build", "verify", "plan"])
        XCTAssertEqual(back.skipped, ["requirements"])
        XCTAssertNil(back.accepted)
        // Back onto a skipped gate, which then holds.
        let toSkipped = try TrackerStageRules.move(
            from: onVerify, to: "requirements", skip: nil, mode: .interactive, cycle: cycle
        ).get()
        XCTAssertEqual(toSkipped.skipped, [])
        XCTAssertEqual(
            refusal(
                TrackerStageRules.move(
                    from: toSkipped, to: "design", skip: nil, mode: .interactive, cycle: cycle)),
            .gate("requirements"))
        // From review too: a step back is the way out of a wait.
        XCTAssertEqual(
            try TrackerStageRules.move(
                from: onVerify, to: "build", skip: nil, mode: .interactive, cycle: cycle,
                status: .review
            ).get().stage, "build")
    }

    // GateHeld (the first half): leaving a gate the item entered waits in
    // interactive for the owner's acceptance since the last entry.
    func testInteractiveGateNeedsAcceptedSinceEntering() throws {
        let onDesign = state("design", entered: ["design"], skipped: ["requirements"])
        XCTAssertEqual(
            refusal(
                TrackerStageRules.move(
                    from: onDesign, to: "plan", skip: nil, mode: .interactive, cycle: cycle)),
            .gate("design"))
        // An acceptance of another gate is not this one's.
        var other = onDesign
        other.accepted = "requirements"
        XCTAssertEqual(
            refusal(
                TrackerStageRules.move(
                    from: other, to: "plan", skip: nil, mode: .interactive, cycle: cycle)),
            .gate("design"))
        var accepted = onDesign
        accepted.accepted = "design"
        let moved = try TrackerStageRules.move(
            from: accepted, to: "plan", skip: nil, mode: .interactive, cycle: cycle
        ).get()
        XCTAssertEqual(moved.stage, "plan")
        XCTAssertNil(moved.accepted)
    }

    // AutoNoMiddleWait, HandOverWhereGatesHold: in auto intermediate gates
    // do not hold; a session hands over on the last stage only.
    func testAutoPassesGatesAlone() throws {
        let onDesign = state("design", entered: ["design"], skipped: ["requirements"])
        XCTAssertEqual(
            try TrackerStageRules.move(
                from: onDesign, to: "plan", skip: nil, mode: .auto, cycle: cycle
            ).get().stage, "plan")
        XCTAssertEqual(
            refusal(TrackerStageRules.review(onDesign, mode: .auto, cycle: cycle, kind: .task)),
            .gate("design"))
        XCTAssertNotNil(
            try? TrackerStageRules.review(
                onDesign, mode: .interactive, cycle: cycle, kind: .task
            ).get())
        let last = state("acceptance", entered: ["build", "acceptance"])
        XCTAssertNotNil(
            try? TrackerStageRules.review(last, mode: .auto, cycle: cycle, kind: .task).get())
    }

    // GateHeld reads the mode at the exit (DesignMode at the step): a gate
    // entered in auto holds once the mode is interactive again.
    func testGatesHoldByTheModeAtTheMomentOfLeaving() throws {
        let entered = try TrackerStageRules.move(
            from: state("requirements", entered: ["requirements"]), to: "design", skip: nil,
            mode: .auto, cycle: cycle
        ).get()
        XCTAssertEqual(
            refusal(
                TrackerStageRules.move(
                    from: entered, to: "plan", skip: nil, mode: .interactive, cycle: cycle)),
            .gate("design"))
        XCTAssertEqual(
            try TrackerStageRules.move(
                from: entered, to: "plan", skip: nil, mode: .auto, cycle: cycle
            ).get().stage, "plan")
    }

    // NoForwardOnReview: on review (an epic at a gate) no step forward.
    func testOnReviewOnlyBackIsAllowed() throws {
        let accepted = state("design", entered: ["design"], accepted: "design")
        XCTAssertEqual(
            refusal(
                TrackerStageRules.move(
                    from: accepted, to: "plan", skip: nil, mode: .interactive, cycle: cycle,
                    status: .review)),
            .gate("design"))
        XCTAssertEqual(
            refusal(
                TrackerStageRules.move(
                    from: accepted, to: "plan", skip: nil, mode: .auto, cycle: cycle,
                    status: .review)),
            .gate("design"))
        // The epic: at_gate is its review.
        var epic = accepted
        epic.atGate = "design"
        XCTAssertEqual(
            refusal(
                TrackerStageRules.move(
                    from: epic, to: "plan", skip: nil, mode: .interactive, cycle: cycle,
                    status: nil)),
            .gate("design"))
        let back = try TrackerStageRules.move(
            from: epic, to: "requirements", skip: nil, mode: .interactive, cycle: cycle,
            status: nil
        ).get()
        XCTAssertNil(back.atGate)
        // A step onto the stage it waits on withdraws the wait too, and the
        // acceptance with it (the owner's word 2026-12-10): the item is at
        // work there again.
        let here = try TrackerStageRules.move(
            from: accepted, to: "design", skip: nil, mode: .interactive, cycle: cycle,
            status: .review
        ).get()
        XCTAssertEqual(here.stage, "design")
        XCTAssertNil(here.accepted)
        XCTAssertEqual(here.entered, ["design"])
        let epicHere = try TrackerStageRules.move(
            from: epic, to: "design", skip: nil, mode: .interactive, cycle: cycle, status: nil
        ).get()
        XCTAssertNil(epicHere.atGate)
        XCTAssertNil(epicHere.accepted)
        // Not on the last stage, nor a release: a redo there goes back, so
        // the review and the checks (a release's build) come again after it
        // (the review of 2026-12-10, round 2).
        let last = state("acceptance", entered: ["build", "review", "verify", "acceptance"])
        XCTAssertEqual(
            refusal(
                TrackerStageRules.move(
                    from: last, to: "acceptance", skip: nil, mode: .interactive, cycle: cycle,
                    status: .review)),
            .gate("acceptance"))
        var release = state("acceptance", entered: ["version", "acceptance"])
        release.atGate = "acceptance"
        XCTAssertEqual(
            refusal(
                TrackerStageRules.move(
                    from: release, to: "acceptance", skip: nil, mode: .interactive, cycle: releaseCycle,
                    status: nil, kind: .release)),
            .gate("acceptance"))
        // Open and returned move after take_task.
        for status in [TrackerStatus.open, .returned] {
            XCTAssertEqual(
                refusal(
                    TrackerStageRules.move(
                        from: accepted, to: "requirements", skip: nil, mode: .interactive,
                        cycle: cycle, status: status)),
                .notHeld, "\(status)")
        }
    }

    // HandOverWhereGatesHold: set_task review only on a gate in interactive
    // or on the last stage; the epic's at_gate on a gate only.
    func testReviewOnlyAtAGateOrTheLastStage() throws {
        // The trial is a gate once entered (task 121): it hands over in
        // interactive, testTheTrialHoldsOnlyOnceEntered.
        for key in ["plan", "build", "verify", "review"] {
            XCTAssertEqual(
                refusal(
                    TrackerStageRules.review(
                        state(key, entered: [key]), mode: .interactive, cycle: cycle,
                        kind: .task)),
                .gate(key), key)
        }
        // A new task with no stage yet hands over nothing.
        XCTAssertEqual(
            refusal(TrackerStageRules.review(state(nil), mode: .interactive, cycle: cycle, kind: .task)),
            .gate(""))
        // An old one lives by the rules from before the stages.
        let old = state(nil, marked: false)
        XCTAssertEqual(
            try TrackerStageRules.review(old, mode: .auto, cycle: cycle, kind: .task).get(), old)
        // The epic waits at its gate with at_gate, once.
        let epic = try TrackerStageRules.review(
            state("design", entered: ["design"]), mode: .interactive, cycle: cycle, kind: .epic
        ).get()
        XCTAssertEqual(epic.atGate, "design")
        XCTAssertEqual(
            refusal(TrackerStageRules.review(epic, mode: .interactive, cycle: cycle, kind: .epic)),
            .gate("design"))
        // AgentDoneOnlyAtLast: done on the last stage only, for a task with
        // the sign.
        XCTAssertEqual(
            TrackerStageRules.done(state("review", entered: ["review"]), cycle: cycle),
            .failure(.stageNotLast))
        XCTAssertEqual(TrackerStageRules.done(state(nil), cycle: cycle), .failure(.stageNotLast))
        XCTAssertNoThrow(try TrackerStageRules.done(state("acceptance"), cycle: cycle).get())
        XCTAssertNoThrow(try TrackerStageRules.done(old, cycle: cycle).get())
    }

    // The design's "File changed midway": a current stage the cycle no
    // longer has lets the holder onto any stage of the new one.
    func testAStageTheFileNoLongerHasLetsAnyStageIn() throws {
        let gone = state("ux", entered: ["ux", "design"], skipped: ["requirements"])
        let moved = try TrackerStageRules.move(
            from: gone, to: "verify", skip: nil, mode: .interactive, cycle: cycle
        ).get()
        XCTAssertEqual(moved.stage, "verify")
        XCTAssertEqual(moved.entered, ["ux", "design", "verify"])
        XCTAssertEqual(moved.skipped, ["requirements"])
        XCTAssertEqual(
            refusal(
                TrackerStageRules.move(
                    from: gone, to: "nowhere", skip: nil, mode: .interactive, cycle: cycle)),
            .noSuchStage("nowhere"))
        // SkippedOnlyBehind: off such a stage onto one it skipped before,
        // the stage and those after it are no longer skipped, by a step or
        // a Return (task 104: a type's variant takes a stage out at once).
        let skipping = state("ux", entered: ["ux"], skipped: ["requirements", "plan"])
        XCTAssertEqual(
            try TrackerStageRules.move(
                from: skipping, to: "requirements", skip: nil, mode: .interactive, cycle: cycle
            ).get().skipped, [])
        XCTAssertEqual(
            try TrackerStageRules.returning(from: skipping, to: "design", cycle: cycle).get().skipped,
            ["requirements"])
        // A bug's variant lacks design: a skip of design behind the stage a
        // step back or a Return goes to stays, as the type may give design
        // back; one ahead goes (review of task 104, finding 2).
        let bug = cycle.variant(for: .bug)
        XCTAssertNil(bug.index(of: "design"))
        let skippedDesign = state("verify", entered: ["requirements", "build", "review", "verify"],
            skipped: ["design", "plan", "trial"])
        XCTAssertEqual(
            try TrackerStageRules.move(
                from: skippedDesign, to: "build", skip: nil, mode: .interactive, cycle: bug
            ).get().skipped, ["design", "plan"])
        XCTAssertEqual(
            try TrackerStageRules.returning(from: skippedDesign, to: "build", cycle: bug).get().skipped,
            ["design", "plan"])
        XCTAssertEqual(
            try TrackerStageRules.returning(from: skippedDesign, to: "requirements", cycle: bug).get()
                .skipped, [])
        // A key that is no stage key counts as no stage at all.
        let broken = TrackerStageRules.state(
            of: TrackerFormat.parse(
                "---\ntitle: t\nstage: Design!\nentered: design, Bad Key\naccepted: x y\n---\n"))
        XCTAssertNil(broken.stage)
        XCTAssertEqual(broken.entered, ["design"])
        XCTAssertNil(broken.accepted)
        XCTAssertFalse(broken.marked)
    }

    // The design's limits: a reason is at most 500 characters.
    func testASkipReasonOver500CharactersIsRefused() throws {
        let start = state(nil)
        XCTAssertEqual(
            refusal(
                TrackerStageRules.move(
                    from: start, to: "build", skip: String(repeating: "я", count: 501),
                    mode: .auto, cycle: cycle)),
            .stageSkip("requirements"))
        XCTAssertNotNil(
            try? TrackerStageRules.move(
                from: start, to: "build", skip: String(repeating: "я", count: 500),
                mode: .auto, cycle: cycle
            ).get())
    }

    /// The standard release cycle with "version" made a gate: changes,
    /// version (gate), verify, build, trial (optional), acceptance (gate),
    /// publish.
    private let releaseCycle: TrackerCycle = {
        let text = TrackerWorkflowStandard.copyText(.en)
            .replacingOccurrences(of: "## Version {id: version}", with: "## Version {id: version, gate}")
        guard case let .success(workflow) = TrackerWorkflow.parse(text),
              let cycle = workflow.cycles[.release], cycle.stage("version")?.gate == true
        else { fatalError("the release workflow does not parse") }
        return cycle
    }()

    // PublishGateHeldInAuto: a release's gate before its last stage holds
    // in any mode, entered or not, and the step off it keeps the owner's
    // acceptance, the permission to publish; an intermediate gate passes
    // in auto as a task's does.
    func testAReleaseHoldsItsPublishGateInAuto() throws {
        XCTAssertNil(TrackerStageRules.passesInAuto("acceptance", cycle: releaseCycle, kind: .release))
        XCTAssertEqual(
            TrackerStageRules.passesInAuto("version", cycle: releaseCycle, kind: .release), "version")
        XCTAssertEqual(TrackerStageRules.passesInAuto("acceptance", cycle: releaseCycle), "acceptance")

        let atAcceptance = state("acceptance", entered: ["changes", "acceptance"])
        for mode in [TrackerMode.auto, .interactive] {
            XCTAssertEqual(
                refusal(
                    TrackerStageRules.move(
                        from: atAcceptance, to: "publish", skip: nil, mode: mode, cycle: releaseCycle,
                        status: nil, kind: .release)),
                .gate("acceptance"), "\(mode)")
        }
        // Not entered (an edit by hand) holds it too.
        XCTAssertEqual(
            refusal(
                TrackerStageRules.move(
                    from: state("acceptance"), to: "publish", skip: nil, mode: .auto,
                    cycle: releaseCycle, status: nil, kind: .release)),
            .gate("acceptance"))
        var accepted = atAcceptance
        accepted.accepted = "acceptance"
        let published = try TrackerStageRules.move(
            from: accepted, to: "publish", skip: nil, mode: .auto, cycle: releaseCycle, status: nil,
            kind: .release
        ).get()
        XCTAssertEqual(published.stage, "publish")
        XCTAssertEqual(published.accepted, "acceptance")
        // Back from it, the acceptance goes.
        XCTAssertNil(
            try TrackerStageRules.move(
                from: published, to: "build", skip: nil, mode: .auto, cycle: releaseCycle,
                status: nil, kind: .release
            ).get().accepted)

        // An intermediate gate passes in auto.
        let atVersion = state("version", entered: ["changes", "version"])
        XCTAssertEqual(
            try TrackerStageRules.move(
                from: atVersion, to: "verify", skip: nil, mode: .auto, cycle: releaseCycle,
                status: nil, kind: .release
            ).get().stage, "verify")
        XCTAssertEqual(
            refusal(
                TrackerStageRules.move(
                    from: atVersion, to: "verify", skip: nil, mode: .interactive,
                    cycle: releaseCycle, status: nil, kind: .release)),
            .gate("version"))

        // The release waits at the publish gate in auto too, at the
        // intermediate one only in interactive, never on its last stage.
        XCTAssertEqual(
            try TrackerStageRules.review(
                atAcceptance, mode: .auto, cycle: releaseCycle, kind: .release
            ).get().atGate, "acceptance")
        XCTAssertEqual(
            refusal(TrackerStageRules.review(atVersion, mode: .auto, cycle: releaseCycle, kind: .release)),
            .gate("version"))
        XCTAssertEqual(
            try TrackerStageRules.review(
                atVersion, mode: .interactive, cycle: releaseCycle, kind: .release
            ).get().atGate, "version")
        XCTAssertEqual(
            refusal(
                TrackerStageRules.review(
                    state("publish", entered: ["publish"]), mode: .interactive, cycle: releaseCycle,
                    kind: .release)),
            .gate("publish"))
    }
}
