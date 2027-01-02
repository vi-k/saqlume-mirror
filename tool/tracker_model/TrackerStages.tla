--------------------------- MODULE TrackerStages ---------------------------
(***************************************************************************)
(* Stages and gates of a tracker task: set_stage and set_task of sessions, *)
(* the owner's "Accept stage", "Return", closing, dropping, mode and       *)
(* release of an epic, and its lead's own letting go. The design is        *)
(* docs/records/2026-11-30-tracker-stages-design.md ("Stage of a task",    *)
(* "Gates", "Model check"); closing on the owner's word is                 *)
(* TrackerDesk.ownerApproved in                                            *)
(* native/Sources/SaqlumeCore/Runtime/TrackerDesk.swift.                   *)
(*                                                                         *)
(* This model proves nothing about who holds a task across /clear: that is *)
(* TrackerHold.tla with its rules Resolved and GoesOnAs. Here a session's  *)
(* id never changes and a session never dies; "no live session" is "no     *)
(* holder".                                                                *)
(*                                                                         *)
(* Abstractions:                                                           *)
(*  - items: the epic E, its task T and the task L outside epics; the      *)
(*    header is what the desk controls: stage, entered, skipped, accepted, *)
(*    at_gate, session, status, mode; the feed is what the desk reads of   *)
(*    it: the owner's word since the last handing over (spoke for the      *)
(*    task's feed and, for E, the epic's words said to the epic itself,    *)
(*    task 213; spokeEpic for the epic's feed and the task T), the         *)
(*    closing entry (closedBy) and the entry a wait began with             *)
(*    (waitSince: a number that differs from the last one and from the one *)
(*    the window holds, as a new entry's name differs from every old one); *)
(*  - E and its task share one cycle, Cycle; a task of the epic has the    *)
(*    epic's mode;                                                         *)
(*  - a task's type may take the stage Gone out of its cycle (cut), and    *)
(*    the owner or a session changes the type at any time (Retype, task    *)
(*    104); the task goes by the cycle of its type at once (CycleOf). The  *)
(*    epic has no type;                                                    *)
(*  - an old task (Old) has no workflow sign until its first set_stage     *)
(*    writes one; an old task never had a stage, so "no sign" is "in Old   *)
(*    and no stage";                                                       *)
(*  - set_stage and set_task done of a session are two steps, as in        *)
(*    TrackerHold.tla: the session reads the header (Begin), the desk      *)
(*    checks the holder it read and the rules on the state it finds and    *)
(*    writes or refuses with nothing written (End). Between them anything  *)
(*    else goes. take_task, set_task review and set_task open are one step;*)
(*  - the window remembers the wait it showed (See) and presses on it      *)
(*    later (Accept); a refused press leaves "stale" in the window;        *)
(*  - what happened before a step the properties read from ghosts, which   *)
(*    the actions set by the design's words and the desk never reads:      *)
(*    visited (stages the item entered), handedAt (the stage a session     *)
(*    handed the item over on since its last entry), sinceEntry (accepted  *)
(*    since the last entry, the last handing over and the last set_task    *)
(*    open: an acceptance belongs to the wait it was pressed in and goes   *)
(*    with the task let go), passedGate ("Accept stage" let the item go on *)
(*    since its last handing over), closedAs (how the task was closed),    *)
(*    released (the owner released the epic since a session took it), word *)
(*    and wordEpic (the owner spoke since the handing over), chosen (the   *)
(*    mode the owner chose last), approved (the gates that hold once       *)
(*    entered, the trial, the owner accepted as the item left them forward *)
(*    and the item has not entered or gone back from since: task 188),     *)
(*    seenOver (the wait the window holds has                              *)
(*    ended: set by the actions that end a wait, each by its own copy of   *)
(*    the design's rule, not by what it writes to status or at_gate). The  *)
(*    desk's own record of the past (entered, accepted, spoke, spokeEpic,  *)
(*    waitSince, closedBy) is where a slip would be, so no property reads  *)
(*    it but TypeOK (the types of all variables), HandOverHeld (a new      *)
(*    entry of a wait, waitSince changing, is the desk's write of a        *)
(*    handing over, not a record the property trusts) and, through         *)
(*    CanClose, ReviewOK and StageOK, WaitHasAWayOut, AcceptOnTheLastStage *)
(*    and RightCallsGoThrough (below):                                     *)
(*      GateHeld                   visited, sinceEntry, handedAt, word,    *)
(*                                 wordEpic (OnOwnersWord)                 *)
(*      SkipOnlyOptionalUnentered  visited, approved                       *)
(*      ClearedOnlyAccepted        approved                                *)
(*      GateNotSkippedInInteractive wordNamed, and OnOwnersWord's ghosts   *)
(*      AgentDoneOnlyAtLast        visited (HasSign)                       *)
(*      AgentDoneOnlyOnOwnersWord  word, wordEpic                          *)
(*      StaleClickWritesNothing    seenOver                                *)
(*      WaitOnlyAfterHandingOver   handedAt                                *)
(*      AcceptEndsTheWait          passedGate                              *)
(*      ClosedStaysClosed          closedAs                                *)
(*      AcceptOnTheLastStage       seenOver, handedAt (HeldWaitOn)         *)
(*      ReleaseLetsGoOfTheTask     released                                *)
(*      SessionKeepsTheWait        chosen, and the session's call          *)
(*                                 (StepRight)                             *)
(*      ModeAsChosen               chosen                                  *)
(*      RightCallsGoThrough,       visited (HasSign), sinceEntry, word,    *)
(*      RightStepTaken             wordEpic (HandOverRight, StepRight)     *)
(*  - an owner's press and the desk's answer to it are two things: Accept  *)
(*    and Release set their ghosts by the press and the design's word (a   *)
(*    wait still on, HeldWaitOn; the epic has a lead), and the desk's      *)
(*    write follows as IF ... ELSE nothing; a desk that refuses a press it *)
(*    must take is then seen by the property the ghost feeds;              *)
(*  - the ghosts and the properties keep their own copies of the design's  *)
(*    rules where the desk has a helper: DesignMode for ModeOf (the mode   *)
(*    of the epic's task is the epic's), SessionAlive for Live (who can    *)
(*    close a task the owner accepted), EpicLead for the lead, HasSign for *)
(*    Signed, PassedOver for Between, OwnerWaits for Waiting (the window,  *)
(*    See, remembers a wait by it too: the presses the properties start on *)
(*    come from there), HandOverRight for ReviewOK, StepRight for MayMove  *)
(*    and StageOK, and the reach and the switch of a mode change in Mode.  *)
(*    A slip in the desk's helper then moves the desk, not the ghost or    *)
(*    the property that judges it. Idx, Keys and Last are the cycle        *)
(*    itself, not a rule of the desk;                                      *)
(*  - a property that forbids something the desk writes starts on that     *)
(*    write: a step forward (stage'), a key coming into skipped, a         *)
(*    session's done (status'), a wait that begins, a new entry of a wait  *)
(*    (waitSince'), review turning into working (status'), a mode change.  *)
(*    A desk that does not write has nothing to forbid there. A property   *)
(*    that asks the desk to do something on an action of the owner's       *)
(*    starts on the ghost of that action (AcceptOnTheLastStage,            *)
(*    AcceptEndsTheWait, ReleaseLetsGoOfTheTask, ModeAsChosen), never on   *)
(*    the desk's write. On a session's call it starts on the call: where   *)
(*    the design lets a session make a call, the call is ENABLED, and the  *)
(*    desk's write of set_stage takes the call the session made            *)
(*    (RightCallsGoThrough, RightStepTaken);                               *)
(*  - besides, from the desk the properties read the state a step starts   *)
(*    from and the one it leaves: the stage, the mode at the exit, the     *)
(*    holders; for a session's done, the status and holder the call meets  *)
(*    and the stage it closes on; for a handing over (HandOverHeld), the   *)
(*    status, at_gate and holders it meets; for NoForwardOnReview, the     *)
(*    review and at_gate the step starts from; for                         *)
(*    WaitOnlyAfterHandingOver, AcceptEndsTheWait, ClosedStaysClosed,      *)
(*    AutoNoMiddleWait, ModeKeepsAcceptance and SessionKeepsTheWait, the   *)
(*    wait (OwnerWaits), the status and the mode the desk shows; for       *)
(*    SkippedOnlyBehind, the skipped stages and the stage the window       *)
(*    draws; for AcceptOnTheLastStage and ReleaseLetsGoOfTheTask, the      *)
(*    holders and the status the step leaves. Those are what the rules are *)
(*    about. WaitHasAWayOut and AcceptOnTheLastStage ask about the desk's  *)
(*    rights, not about the past: through CanClose they read spoke and     *)
(*    spokeEpic, as set_task done would, now or right after the press;     *)
(*    WaitHasAWayOut reads waitSince too, through ENABLED of Accept, as    *)
(*    the desk does on a press. RightCallsGoThrough asks about them the    *)
(*    same way, through ENABLED of the session's call.                     *)
(***************************************************************************)
EXTENDS Naturals, Sequences, FiniteSets, TLC

CONSTANTS
    Sessions,     \* sessions of agents
    None,
    E, T, L,      \* the epic, its task, a task outside epics
    Cycle,        \* the stages of the cycle, in order
    Gates,        \* stages that are gates
    Optional,     \* stages that may be skipped
    OnEntry,      \* gates that hold only once entered: in interactive
                  \* they may be skipped, as the trial (task 121)
    Old,          \* tasks without the workflow sign at the start
    Gone,         \* the stage a task's type takes out of its cycle (task 104)
    BugBackSkip,  \* a broken desk: going forward skips entered stages
    BugAutoClose, \* a broken desk: a session closes in auto without a word
    BugEarlyWord, \* a broken desk: a word before the handing over counts
    Typing,       \* a task's type may change (Retype)
    Naming,       \* the owner's words may name the gates they pass over
    Deferring,    \* a task may be deferred (Defer, AgentDefer)
    DeferPolicy,  \* the owner's setting agents.defer_tasks (task 665): what a
                  \* session defers a task on and puts it back. "itself", its
                  \* own decision, or "word", the owner's words to it since
                  \* the last such move. The setting's third value, a plain
                  \* order, is "word" here: the model reads no words.
    OrderWaits    \* the owner's order to put a deferred task back is a step
                  \* of its own (SayBack) and waits for the session; else it is
                  \* given in the step that takes it (AgentUndefer)

(* A gate that holds once entered is a gate (TrackerStage.gateOnEntry is   *)
(* gate && entered) and optional, as the trial: one that may not be        *)
(* skipped holds the same as a full gate, and a world gains nothing by it. *)
ASSUME OnEntry \subseteq Gates \cap Optional
ASSUME DeferPolicy \in {"itself", "word"}

Items == {E, T, L}
Tasks == {T, L}
Keys == {Cycle[n] : n \in 1..Len(Cycle)}
Last == Cycle[Len(Cycle)]
Statuses == {"open", "working", "review", "returned", "done", "dropped",
             "deferred"}
Modes == {"interactive", "auto"}

(* The stages the owner's words may name for a session to pass over: a    *)
(* gate that holds in interactive whatever (task 127), and an optional     *)
(* stage, the trial too, that the item entered before (task 170). Naming   *)
(* the first stage or the last changes nothing: the first is ahead of no   *)
(* gate, and nothing is passed over onto the last. So the words name none  *)
(* of them, and the world does not grow by names that do nothing.          *)
Nameable == {Cycle[n] : n \in 2..Len(Cycle) - 1} \cap (Gates \cup Optional)

(* The last stage is in every variant: a file with except on it is an      *)
(* error (the design of task 104, "Проверки файла").                       *)
ASSUME Gone \in Keys \ {Last}

----------------------------------------------------------------------------
(* The variables come before the cycle of an item: a task's cycle is its   *)
(* type's variant, which the header's type (cut) chooses.                   *)

VARIABLES
    stage,     \* header stage: a key or "none"
    entered,   \* header entered: keys the item entered in this cycle
    skipped,   \* header skipped: keys skipped
    cleared,   \* header cleared: the trial-like gates the owner accepted on
               \* the item's path (task 188)
    accepted,  \* header accepted: the gate the owner accepted, or "none"
    holder,    \* header session: the holder of a task, the lead of the epic
    status,    \* header status of a task
    mode,      \* header mode of L and of E
    atGate,    \* header at_gate of the epic: a key or "none"
    waitSince, \* the entry the wait began with, as a number in 0..2
    spoke,     \* the owner spoke in the task's feed since its handing over;
               \* for E, in the epic's feed to the epic (task 213)
    spokeEpic, \* the owner spoke in the epic's feed since T was handed over
    named,     \* the gates the owner's words since the item's handing over
               \* name, in its feed and, for T, in the epic's (task 127)
    closedBy,  \* the feed's closing entry: "none", "owner" or "session"
    cut,       \* header type of a task: its type takes Gone out of its cycle
    pending,   \* a session's call between its read and the desk's write
    clicked,   \* the wait the window showed and the owner may press on
    \* Ghosts: what happened, by the design's words.
    visited,    \* stages the item entered (set_stage or Return onto them)
    approved,   \* gates that hold once entered the owner accepted as the
                \* item left them forward, not entered or gone back from
                \* since (task 188)
    handedAt,   \* the stage a session handed the item over on (set_task
                \* review) since it last entered a stage, or "none"
    sinceEntry, \* accepted since the last entry and handing over on the stage
    passedGate, \* the owner's "Accept stage" let the item go on since its
                \* last handing over and entry: an intermediate gate of a
                \* task, any gate of the epic
    closedAs,   \* how the task was closed: "none", "done" or "dropped"
    released,   \* the owner released the epic since a session last took it
    word,       \* the owner spoke on the item since its last handing over
                \* (for E, in its feed to the epic: task 213)
    wordEpic,   \* the owner spoke in the epic's feed since T's handing over
    wordNamed,  \* the gates the owner's words since the item's last handing
                \* over name (task 127)
    chosen,     \* the mode the owner chose last for L and for E
    seenOver,   \* the wait the window holds has ended since the window saw it
    backWord,   \* the sessions whose words the desk counts as the owner's
                \* order to put task t back into the plan: a line naming it,
                \* said since the deferral by the time it was heard (task 187)
    saidBack,   \* ghost: the sessions the owner told so since t was deferred
    putOff,     \* ghost: who deferred task t last: the owner, a session
                \* "told" to, or one by its name that was not (task 665)
    putBack     \* ghost: who put task t back into the plan since t was
                \* deferred: the owner, a session "told" to, or one by its
                \* name that was not; None while nobody has

(* The cycle item i goes by now: a task whose type takes Gone out goes by  *)
(* the cycle without it (TrackerCycle.variant, task 104); the epic has no  *)
(* type. Its keys, gates, the place of a key in it (0 for "none" and for a *)
(* key it lacks), and whether the item stands on a stage the cycle lacks.  *)
CycleOf(i) ==
    IF i \in Tasks /\ cut[i] THEN SelectSeq(Cycle, LAMBDA k : k # Gone) ELSE Cycle
KeysOf(i) == {CycleOf(i)[n] : n \in 1..Len(CycleOf(i))}
GatesOf(i) == Gates \cap KeysOf(i)
Idx(i, k) ==
    IF k \in KeysOf(i) THEN CHOOSE n \in 1..Len(CycleOf(i)) : CycleOf(i)[n] = k ELSE 0
Off(i) == stage[i] # "none" /\ stage[i] \notin KeysOf(i)
(* The stages an owner's skip may name for item i: those ahead of the one  *)
(* it stands on (TrackerAcceptance.parse reads the stages after the gate,  *)
(* the codex review of task 170).                                          *)
(* An item on no stage of its cycle — an old task without the mark, or a  *)
(* stage its type left — has none ahead: its gate is not in the cycle (the *)
(* codex review of task 170, round 2).                                     *)
Ahead(i) ==
    IF stage[i] \in KeysOf(i)
    THEN {k \in Nameable \cap KeysOf(i) : Idx(i, k) > Idx(i, stage[i])}
    ELSE {}
Between(i, a, b) == {CycleOf(i)[n] : n \in (Idx(i, a) + 1)..(Idx(i, b) - 1)}
(* A required stage of the item's cycle behind the stage it stands on that *)
(* it neither entered nor skipped (TrackerStageRules.missedBehind): a type *)
(* gave it back behind the task (task 104). A step forward waits for it    *)
(* (tracker_stage_missed); on a stage the cycle lacks there is none.       *)
Missed(i, went) ==
    /\ stage[i] \in KeysOf(i)
    /\ \E j \in KeysOf(i) \ Optional :
         Idx(i, j) < Idx(i, stage[i]) /\ j \notin went \cup skipped[i]
FromOn(i, k) == {j \in KeysOf(i) : Idx(i, j) >= Idx(i, k)}
(* The stages before k in the whole cycle, Gone among them whatever a      *)
(* task's type (TrackerCycle.order, the review of task 104).               *)
Before(k) == {Cycle[n] : n \in 1..((CHOOSE m \in 1..Len(Cycle) : Cycle[m] = k) - 1)}

NoClick == [key |-> "none", since |-> 0]
StaleClick == [key |-> "stale", since |-> 0]

deskVars == <<stage, entered, skipped, cleared, accepted, holder, status, mode, atGate,
              waitSince, spoke, spokeEpic, closedBy, cut>>
openGhosts == <<visited, approved, handedAt, sinceEntry, passedGate, word, wordEpic>>
ghosts == <<openGhosts, closedAs, released, chosen>>
\* The names in the owner's words change only with the words and the
\* handing over (Words, WordsEpic, HandOver); every other action keeps them,
\* each in its own UNCHANGED names: under a group of actions TLC's coverage
\* names the group, and a count of it says nothing of each action in it.
\* The owner's order to put a deferred task back, the words that name it to
\* a session, goes with them: it changes only with the order, the deferral
\* and the leaving of it (SayBack, Defer, AgentDefer, and Undefer,
\* AgentUndefer, Close, Drop: task 187, task 354).
backNames == <<backWord, saidBack, putBack, putOff>>
names == <<named, wordNamed, backNames>>

(* The view for TLC (task 354): all but putBack, and but putOff, which is  *)
(* as it (task 665). No action reads it, and a                             *)
(* property only as the step that puts the task back writes it, which TLC  *)
(* checks on every step, into a state it has seen too. While the task is   *)
(* deferred it is None (Defer), so two states that differ in it alone go   *)
(* on the same; told apart, each cycle after a putting back was walked     *)
(* once for each hand that did it. vars is the view and these two, so a new*)
(* variable goes into both.                                                *)
StageView == <<deskVars, pending, clicked, ghosts, seenOver, named, wordNamed,
               backWord, saidBack>>
vars == <<StageView, putBack, putOff>>

Waits == [key : Keys, since : 0..2]

TypeOK ==
    /\ stage \in [Items -> Keys \cup {"none"}]
    /\ entered \in [Items -> SUBSET Keys]
    /\ skipped \in [Items -> SUBSET Keys]
    /\ cleared \in [Items -> SUBSET Keys]
    /\ accepted \in [Items -> Keys \cup {"none"}]
    /\ holder \in [Items -> Sessions \cup {None}]
    /\ status \in [Tasks -> Statuses]
    /\ mode \in [{L, E} -> Modes]
    /\ atGate \in Keys \cup {"none"}
    /\ waitSince \in [Items -> 0..2]
    /\ spoke \in [Items -> BOOLEAN]
    /\ spokeEpic \in BOOLEAN
    /\ named \in [Items -> SUBSET Nameable]
    /\ closedBy \in [Tasks -> {"none", "owner", "session"}]
    /\ cut \in [Tasks -> BOOLEAN]
    /\ \A s \in Sessions :
         pending[s] = None \/ (pending[s].op \in {"stage", "done"}
                               /\ pending[s].item \in Items)
    /\ clicked \in [Items -> Waits \cup {NoClick, StaleClick}]
    /\ visited \in [Items -> SUBSET Keys]
    /\ approved \in [Items -> SUBSET Keys]
    /\ handedAt \in [Items -> Keys \cup {"none"}]
    /\ sinceEntry \in [Items -> BOOLEAN]
    /\ passedGate \in [Items -> BOOLEAN]
    /\ closedAs \in [Tasks -> {"none", "done", "dropped"}]
    /\ released \in BOOLEAN
    /\ word \in [Items -> BOOLEAN]
    /\ wordEpic \in BOOLEAN
    /\ wordNamed \in [Items -> SUBSET Nameable]
    /\ chosen \in [{L, E} -> Modes]
    /\ seenOver \in [Items -> BOOLEAN]
    /\ \A i \in Items : seenOver[i] => clicked[i] \in Waits
    /\ backWord \in [Tasks -> SUBSET Sessions]
    /\ saidBack \in [Tasks -> SUBSET Sessions]
    /\ putBack \in [Tasks -> Sessions \cup {None, "owner", "told"}]
    /\ putOff \in [Tasks -> Sessions \cup {None, "owner", "told"}]

Init ==
    /\ stage = [i \in Items |-> "none"]
    /\ entered = [i \in Items |-> {}]
    /\ skipped = [i \in Items |-> {}]
    /\ cleared = [i \in Items |-> {}]
    /\ accepted = [i \in Items |-> "none"]
    /\ holder = [i \in Items |-> None]
    /\ status = [t \in Tasks |-> "open"]
    /\ mode = [x \in {L, E} |-> "interactive"]
    /\ atGate = "none"
    /\ waitSince = [i \in Items |-> 0]
    /\ spoke = [i \in Items |-> FALSE]
    /\ spokeEpic = FALSE
    /\ named = [i \in Items |-> {}]
    /\ closedBy = [t \in Tasks |-> "none"]
    /\ cut = [t \in Tasks |-> FALSE]
    /\ pending = [s \in Sessions |-> None]
    /\ clicked = [i \in Items |-> NoClick]
    /\ visited = [i \in Items |-> {}]
    /\ approved = [i \in Items |-> {}]
    /\ handedAt = [i \in Items |-> "none"]
    /\ sinceEntry = [i \in Items |-> FALSE]
    /\ passedGate = [i \in Items |-> FALSE]
    /\ closedAs = [t \in Tasks |-> "none"]
    /\ released = FALSE
    /\ word = [i \in Items |-> FALSE]
    /\ wordEpic = FALSE
    /\ wordNamed = [i \in Items |-> {}]
    /\ chosen = [x \in {L, E} |-> "interactive"]
    /\ seenOver = [i \in Items |-> FALSE]
    /\ backWord = [t \in Tasks |-> {}]
    /\ saidBack = [t \in Tasks |-> {}]
    /\ putBack = [t \in Tasks |-> None]
    /\ putOff = [t \in Tasks |-> None]

----------------------------------------------------------------------------
(* What the desk reads *)

ModeOf(i) == IF i = T THEN mode[E] ELSE mode[i]

(* The workflow sign: a new task, or an old one set_stage has moved. *)
Signed(t) == t \notin Old \/ stage[t] # "none"

(* Who moves an item and closes a task: its holder; for the epic's task    *)
(* also the epic's lead, while no other session holds the task.            *)
MayMove(s, i) ==
    \/ holder[i] = s
    \/ i = T /\ holder[E] = s /\ holder[T] = None

(* A live session to close a task the owner accepted on the last stage. *)
Live(t) == holder[t] # None \/ (t = T /\ holder[E] # None)

(* Leaving a gate the item entered waits in interactive for the owner's    *)
(* acceptance since the last entry and handing over; the mode is read at   *)
(* the exit.                                                               *)
GateOpen(i) ==
    (stage[i] \in GatesOf(i) /\ stage[i] \in entered[i] /\ ModeOf(i) = "interactive")
        => accepted[i] = stage[i]

(* A gate that holds once entered the owner accepted on the item's path,   *)
(* as the header's cleared says (task 188): a session passes over it again *)
(* with a reason though the item entered it.                               *)
Cleared(i, j) == j \in OnEntry /\ j \in cleared[i]

(* The desk's acceptance of the stage a step forward leaves: the owner's    *)
(* Accept stage, or their word the step goes on (PassesOnWord: a task goes *)
(* forward from review only so, the epic from at_gate: task 213).          *)
DeskAccepted(i) ==
    \/ accepted[i] = stage[i]
    \/ i \in Tasks /\ status[i] = "review"
    \/ i = E /\ atGate # "none"

(* Forward: every stage passed over is optional and never entered, and in *)
(* interactive no gate but one that holds only once entered: a gate is    *)
(* the owner's to pass (task 116), the trial is passed over when there is  *)
(* nothing to look at (task 121).                                          *)
ForwardOK(i, k) ==
    /\ GateOpen(i)
    /\ \A j \in Between(i, stage[i], k) :
         /\ j \in Optional /\ (BugBackSkip \/ j \notin entered[i] \/ Cleared(i, j))
         /\ j \in Gates \ OnEntry => ModeOf(i) # "interactive"

(* A task waiting at a gate before its last stage goes on on the owner's   *)
(* word since its handing over, as set_task done reads it (CanClose): the  *)
(* desk keeps whether the last of the owner's words accepts by its form    *)
(* (task 170), and the step accepts the gate (task 65). So does the epic   *)
(* waiting at such a gate, on the owner's words in its feed to the epic    *)
(* since its lead handed it over there (task 213).                         *)
PassesOnWord(s, i) ==
    /\ IF i \in Tasks THEN status[i] = "review" ELSE atGate = stage[E]
    /\ stage[i] \in GatesOf(i) /\ stage[i] # Last
    /\ spoke[i] \/ (i = T /\ spokeEpic)

(* The owner waits: a task on review on a stage, the epic with at_gate.    *)
OwnerWaits(i) ==
    IF i \in Tasks THEN status[i] = "review" /\ stage[i] # "none"
    ELSE atGate # "none"

(* set_stage: forward only while working (no at_gate for the epic), or     *)
(* from a gate on the owner's word (PassesOnWord), back also from review,  *)
(* where it withdraws the review. The step on the owner's word passes over *)
(* the gates their words name (task 127), and an optional stage they name *)
(* though the item entered it before (task 170). A step from a stage the   *)
(* item's cycle lacks goes back, to any stage of it                        *)
(* (TrackerStageRules.isBack). A step to the stage the item waits on       *)
(* withdraws the wait as a step back does (the owner's word 2026-12-10),   *)
(* but on the last stage: a redo there goes back.                          *)
StageOK(s, i, k) ==
    /\ k \in KeysOf(i) /\ (k # stage[i] \/ (OwnerWaits(i) /\ k # Last))
    /\ IF ~Off(i) /\ Idx(i, k) > Idx(i, stage[i])
       THEN /\ ~Missed(i, entered[i])
            /\ IF PassesOnWord(s, i)
               THEN \A j \in Between(i, stage[i], k) :
                      /\ j \in Optional /\ (BugBackSkip \/ j \notin entered[i] \/ j \in named[i] \/ Cleared(i, j))
                      /\ j \in Gates \ OnEntry => ModeOf(i) # "interactive" \/ j \in named[i]
               ELSE /\ ForwardOK(i, k)
                    /\ IF i \in Tasks THEN status[i] = "working" ELSE atGate = "none"
       ELSE i \in Tasks => status[i] \in {"working", "review"}

(* set_task done of a session: ownerApproved and the holder check of       *)
(* setTaskStatus, and the last stage for a task with the sign.             *)
CanClose(s, t) ==
    /\ MayMove(s, t)
    /\ Signed(t) => stage[t] = Last
    /\ \/ status[t] = "review" /\ (spoke[t] \/ (t = T /\ spokeEpic))
       \/ BugAutoClose /\ ModeOf(t) = "auto" /\ status[t] \in {"working", "review"}

(* set_task review of a session: a task from work, or from review again,   *)
(* for every handing over is a new wait (the desk's comment); the epic     *)
(* without at_gate.                                                        *)
ReviewOK(s, i) ==
    IF i \in Tasks
    THEN /\ MayMove(s, i) /\ status[i] \in {"working", "review"}
         /\ \/ ~Signed(i)
            \/ stage[i] = Last
            \/ stage[i] \in GatesOf(i) /\ ModeOf(i) = "interactive"
    ELSE /\ holder[E] = s /\ atGate = "none"
         /\ stage[E] \in Gates
         /\ (mode[E] = "interactive" \/ stage[E] = Last)

(* The design's own words, for the ghosts and the properties; the desk     *)
(* reads ModeOf, Live, Leads, Signed, Between and Waiting, so a slip there *)
(* does not move these.                                                    *)
(* The mode a task of the epic works in is the epic's.                     *)
DesignMode(i) == IF i = T THEN mode[E] ELSE mode[i]
(* A session that can close a task the owner accepted: its holder, or the  *)
(* epic's lead for the epic's task.                                        *)
SessionAlive(t) == holder[t] # None \/ (t = T /\ holder[E] # None)
(* The session leads the epic of the task.                                 *)
EpicLead(s, t) == t = T /\ holder[E] = s
(* The task has the workflow sign: it is new, or a session has put it on a *)
(* stage (the first set_stage writes the sign), as the ghost visited       *)
(* knows.                                                                  *)
HasSign(t) == t \notin Old \/ visited[t] # {}
(* The owner let the item go on from the stage it leaves: their Accept      *)
(* stage since its entry and handing over, or their word since the handing *)
(* over while it waits (the epic too: task 213).                           *)
OwnerLetGo(i) ==
    sinceEntry[i] \/ (OwnerWaits(i) /\ (word[i] \/ (i = T /\ wordEpic)))
(* A trial the owner accepted on the item's path (task 188): a session     *)
(* passes over it again with a reason.                                     *)
Approved(i, j) == j \in OnEntry /\ j \in approved[i]
(* The stages a step of item i from a to b passes over, in its cycle.      *)
PassedOver(i, a, b) == {CycleOf(i)[n] : n \in (Idx(i, a) + 1)..(Idx(i, b) - 1)}

(* The wait the owner's press is bound to: the key and the entry. *)
Waiting(i) ==
    IF i \in Tasks THEN status[i] = "review" /\ stage[i] # "none"
    ELSE atGate # "none"
CurrentWait(i) == [key |-> stage[i], since |-> waitSince[i]]

(* The ghost seenOver: the window holds a wait it saw, and an action that  *)
(* ends a wait by the design's words has come on the item since. Each      *)
(* such action names the items it ends the wait of, whatever it writes to  *)
(* the desk; a press clears it together with the wait the window held.     *)
EndWait(S) ==
    seenOver' = [i \in Items |-> seenOver[i] \/ (i \in S /\ clicked[i] \in Waits)]

(* The entry a new wait begins with: not the last one, and not the one the *)
(* window holds.                                                           *)
NewSince(i) ==
    CHOOSE n \in 0..2 :
        /\ n # waitSince[i]
        /\ clicked[i] \in Waits => n # clicked[i].since

(* The wait the window holds is still on, by the ghosts alone: a session   *)
(* handed the item over on the stage the window showed, and no action that *)
(* ends a wait has come on the item since the window saw it. The owner's   *)
(* press on it is one the desk must take.                                  *)
HeldWaitOn(i) ==
    /\ clicked[i] \in Waits
    /\ ~seenOver[i]
    /\ handedAt[i] = clicked[i].key

(* The design's rule for set_task review: a task working or on review (a   *)
(* new wait), by its holder or by the epic's lead while nobody holds it,   *)
(* on a gate in interactive or on the last stage, or an old task without   *)
(* the sign; the epic by its lead, without at_gate, on a gate in           *)
(* interactive or on the last stage.                                       *)
HandOverRight(s, i) ==
    IF i \in Tasks
    THEN /\ holder[i] = s \/ (EpicLead(s, i) /\ holder[i] = None)
         /\ status[i] \in {"working", "review"}
         /\ \/ ~HasSign(i)
            \/ stage[i] = Last
            \/ stage[i] \in GatesOf(i) /\ DesignMode(i) = "interactive"
    ELSE /\ holder[E] = s /\ ~OwnerWaits(E)
         /\ stage[E] \in Gates
         /\ DesignMode(E) = "interactive" \/ stage[E] = Last

(* The design's rule for set_stage of item i onto k by s: s holds i or     *)
(* leads its epic while nobody holds it. A step forward passes over        *)
(* optional stages only, and in interactive no gate but one that holds    *)
(* only once entered (tasks 116, 121); it goes from work (a task working,  *)
(* the epic without at_gate), passes over stages never entered and leaves  *)
(* a gate it entered in interactive on the owner's acceptance since the    *)
(* entry and the last handing over, or it goes from a task's review at a   *)
(* gate before the last stage on the owner's word since the handing over   *)
(* (task 65), or from the epic's at_gate there on the owner's word in its  *)
(* feed (task 213), and then passes over in interactive the gates the      *)
(* owner's words since the handing over name (task 127), and the stages    *)
(* entered before they name (task 170). A step back goes from work or      *)
(* review, and so does one to the stage the item waits on but the last:    *)
(* what the owner asks to redo at a gate is redone on it (the owner's word *)
(* 2026-12-10), at the last the review and checks come again after it.    *)
(* On a stage its type took out of its cycle the task goes on to a         *)
(* stage of the cycle the session chooses, as on a step back (the design   *)
(* of task 104, "Смена типа на ходу").                                     *)
StepRight(s, i, k) ==
    /\ holder[i] = s \/ (EpicLead(s, i) /\ holder[i] = None)
    /\ k \in KeysOf(i) /\ (k # stage[i] \/ (OwnerWaits(i) /\ k # Last))
    /\ IF stage[i] \in KeysOf(i) \cup {"none"} /\ Idx(i, k) > Idx(i, stage[i])
       THEN /\ \A j \in PassedOver(i, stage[i], k) : j \in Optional
            /\ ~Missed(i, visited[i])
            /\ \/ /\ IF i \in Tasks THEN status[i] = "working"
                     ELSE ~OwnerWaits(E)
                  /\ (stage[i] \in GatesOf(i) /\ stage[i] \in visited[i]
                      /\ DesignMode(i) = "interactive") => sinceEntry[i]
                  /\ \A j \in PassedOver(i, stage[i], k) :
                       /\ j \notin visited[i] \/ Approved(i, j)
                       /\ j \in Gates \ OnEntry => DesignMode(i) # "interactive"
               \/ /\ OwnerWaits(i) /\ (i = E => atGate = stage[E])
                  /\ stage[i] \in GatesOf(i) \ {Last}
                  /\ word[i] \/ (i = T /\ wordEpic)
                  /\ \A j \in PassedOver(i, stage[i], k) :
                       /\ j \notin visited[i] \/ j \in wordNamed[i] \/ Approved(i, j)
                       /\ j \in Gates \ OnEntry =>
                            DesignMode(i) # "interactive" \/ j \in wordNamed[i]
       ELSE i \in Tasks => status[i] \in {"working", "review"}

----------------------------------------------------------------------------
(* The desk's write of set_stage *)

MoveTo(i, k) ==
    LET back == Off(i) \/ Idx(i, k) < Idx(i, stage[i]) IN
    /\ stage' = [stage EXCEPT ![i] = k]
    /\ entered' = [entered EXCEPT ![i] = @ \cup {k}]
    \* Back, only the stages before the target in the whole cycle stay
    \* skipped: Gone stays when it is behind, where the type may give it back
    \* with its skip; ahead it would show skipped ahead of the task.
    /\ skipped' = [skipped EXCEPT ![i] =
                     IF back THEN @ \cap Before(k)
                     ELSE @ \cup Between(i, stage[i], k)]
    \* cleared (task 188): a gate that holds once entered comes in as the
    \* item leaves it forward on the owner's acceptance; the stage entered
    \* goes out. The one left going back went out on its entry.
    /\ cleared' = [cleared EXCEPT ![i] =
                     (@ \cup (IF ~back /\ stage[i] \in OnEntry /\ DeskAccepted(i) THEN {stage[i]} ELSE {})) \ {k}]
    /\ accepted' = [accepted EXCEPT ![i] = "none"]
    /\ visited' = [visited EXCEPT ![i] = @ \cup {k}]
    /\ approved' = [approved EXCEPT ![i] =
                      IF back THEN @ \ {stage[i], k}
                      ELSE (@ \cup (IF stage[i] \in OnEntry /\ OwnerLetGo(i) THEN {stage[i]} ELSE {})) \ {k}]
    /\ handedAt' = [handedAt EXCEPT ![i] = "none"]
    /\ sinceEntry' = [sinceEntry EXCEPT ![i] = FALSE]
    /\ passedGate' = [passedGate EXCEPT ![i] = FALSE]
    \* An entry ends the wait the window holds, apart from the desk's back
    \* above: that wait was on the stage the item leaves. A step back
    \* withdraws review and at_gate; a step forward starts from no wait but
    \* a task's review or the epic's at_gate at a gate the owner's word
    \* passes (PassesOnWord), and leaves it.
    /\ EndWait({i})
    /\ IF i \in Tasks /\ status[i] = "review"
       THEN status' = [status EXCEPT ![i] = "working"]   \* review withdrawn
       ELSE UNCHANGED status
    /\ atGate' = IF i = E THEN "none" ELSE atGate
    /\ UNCHANGED <<holder, mode, waitSince, spoke, spokeEpic, closedBy, cut,
                   word, wordEpic, closedAs, released, chosen>>

----------------------------------------------------------------------------
(* Sessions *)

TakeTask(s, i) ==
    /\ IF i \in Tasks
       THEN /\ status[i] \notin {"done", "dropped", "deferred"}
            /\ holder[i] \in {None, s}
            /\ (holder[i] # s \/ status[i] \in {"open", "returned"})
            /\ holder' = [holder EXCEPT ![i] = s]
            /\ status' = [status EXCEPT ![i] =
                            IF @ \in {"open", "returned"} THEN "working" ELSE @]
       ELSE /\ holder[E] = None
            /\ holder' = [holder EXCEPT ![E] = s]
            /\ UNCHANGED status
    \* Taking the epic starts its lead anew: a release is behind.
    /\ released' = IF i = E THEN FALSE ELSE released
    /\ UNCHANGED <<stage, entered, skipped, cleared, cut, accepted, mode, atGate, waitSince,
                   spoke, spokeEpic, closedBy, pending, clicked, openGhosts,
                   closedAs, chosen, seenOver>>
    /\ UNCHANGED names

SetStageBegin(s, i, k) ==
    /\ pending[s] = None
    /\ MayMove(s, i) /\ StageOK(s, i, k)
    /\ pending' = [pending EXCEPT ![s] =
                     [op |-> "stage", item |-> i, to |-> k, expecting |-> holder[i]]]
    /\ UNCHANGED <<deskVars, clicked, ghosts, seenOver>>
    /\ UNCHANGED names

SetStageEnd(s) ==
    /\ pending[s] # None /\ pending[s].op = "stage"
    /\ pending' = [pending EXCEPT ![s] = None]
    /\ LET r == pending[s] IN
         IF holder[r.item] = r.expecting /\ MayMove(s, r.item) /\ StageOK(s, r.item, r.to)
         THEN MoveTo(r.item, r.to)
         ELSE UNCHANGED <<deskVars, ghosts, seenOver>>
    /\ UNCHANGED clicked
    /\ UNCHANGED names

(* set_task review: a new entry "ready for review by" (for the epic, "at   *)
(* gate ... by"); the owner's words and their acceptance before it no      *)
(* longer count: an acceptance belongs to the wait it was pressed in.      *)
Review(s, i) ==
    /\ ReviewOK(s, i)
    /\ waitSince' = [waitSince EXCEPT ![i] = NewSince(i)]
    /\ handedAt' = [handedAt EXCEPT ![i] = stage[i]]
    /\ passedGate' = [passedGate EXCEPT ![i] = FALSE]
    \* The desk drops accepted ("An acceptance belongs to the wait it was
    \* pressed in"), and by the design's word the gate holds again.
    /\ accepted' = [accepted EXCEPT ![i] = "none"]
    /\ sinceEntry' = [sinceEntry EXCEPT ![i] = FALSE]
    /\ IF i \in Tasks
       THEN /\ status' = [status EXCEPT ![i] = "review"]
            /\ spoke' = IF BugEarlyWord THEN spoke
                        ELSE [spoke EXCEPT ![i] = FALSE]
            /\ word' = [word EXCEPT ![i] = FALSE]
            /\ spokeEpic' = IF i = T /\ ~BugEarlyWord THEN FALSE ELSE spokeEpic
            /\ wordEpic' = IF i = T THEN FALSE ELSE wordEpic
            /\ UNCHANGED atGate
       ELSE /\ atGate' = stage[E]
            \* The owner's words to the epic before it count no more (task
            \* 213), as a task's.
            /\ spoke' = [spoke EXCEPT ![E] = IF BugEarlyWord THEN @ ELSE FALSE]
            /\ word' = [word EXCEPT ![E] = FALSE]
            /\ UNCHANGED <<status, spokeEpic, wordEpic>>
    \* A handing over begins a new wait with a new entry: the one the window
    \* holds, if any, is over.
    /\ EndWait({i})
    /\ UNCHANGED <<stage, entered, skipped, cleared, cut, holder, mode, closedBy, pending,
                   clicked, visited, approved, closedAs, released, chosen>>

DoneBegin(s, t) ==
    /\ pending[s] = None
    /\ status[t] \notin {"done", "dropped"}
    /\ CanClose(s, t)
    /\ pending' = [pending EXCEPT ![s] =
                     [op |-> "done", item |-> t, to |-> "none", expecting |-> holder[t]]]
    /\ UNCHANGED <<deskVars, clicked, ghosts, seenOver>>
    /\ UNCHANGED names

DoneEnd(s) ==
    /\ pending[s] # None /\ pending[s].op = "done"
    /\ pending' = [pending EXCEPT ![s] = None]
    /\ LET t == pending[s].item IN
         IF /\ status[t] \notin {"done", "dropped"}
            /\ holder[t] = pending[s].expecting /\ CanClose(s, t)
         THEN /\ status' = [status EXCEPT ![t] = "done"]
              /\ closedBy' = [closedBy EXCEPT ![t] = "session"]  \* done by ...
              /\ closedAs' = [closedAs EXCEPT ![t] = "done"]
              /\ UNCHANGED <<stage, entered, skipped, cleared, cut, accepted, holder, mode,
                             atGate, waitSince, spoke, spokeEpic>>
              /\ EndWait({t})
         ELSE UNCHANGED <<deskVars, closedAs, seenOver>>
    /\ UNCHANGED <<clicked, openGhosts, released, chosen>>
    /\ UNCHANGED names

(* set_task open: the session lets the task go; stage and entered stay,    *)
(* review and accepted go.                                                 *)
GiveUp(s, t) ==
    /\ holder[t] = s /\ status[t] \in {"working", "review", "returned"}
    /\ holder' = [holder EXCEPT ![t] = None]
    /\ status' = [status EXCEPT ![t] = "open"]
    /\ accepted' = [accepted EXCEPT ![t] = "none"]
    \* The design's word for the ghost, apart from what the desk writes: an
    \* acceptance goes with the task let go, and the gate holds again.
    /\ sinceEntry' = [sinceEntry EXCEPT ![t] = FALSE]
    /\ UNCHANGED <<stage, entered, skipped, cleared, cut, mode, atGate, waitSince, spoke,
                   spokeEpic, closedBy, pending, clicked, visited, approved, handedAt,
                   passedGate, word, wordEpic, closedAs, released, chosen>>
    /\ EndWait({t})
    /\ UNCHANGED names

(* set_task open {epic}: the lead lets the epic go. at_gate goes with the  *)
(* lead, as on the owner's release: nobody leads the epic on from the     *)
(* gate. Its tasks stay as they are, the lead's own too (agentStatus of   *)
(* the desk): only the owner's release lets go of them, and only it sets  *)
(* the ghost released.                                                    *)
LetGoEpic(s) ==
    /\ holder[E] = s
    /\ holder' = [holder EXCEPT ![E] = None]
    /\ atGate' = "none"
    /\ EndWait({E})
    /\ UNCHANGED <<stage, entered, skipped, cleared, cut, accepted, status, mode, waitSince,
                   spoke, spokeEpic, closedBy, pending, clicked, openGhosts,
                   closedAs, released, chosen>>
    /\ UNCHANGED names

----------------------------------------------------------------------------
(* The owner *)

(* The window keeps the wait it showed until the owner presses on it. It   *)
(* reads review and at_gate from the header, the design's OwnerWaits, not  *)
(* the desk's Waiting: the presses the properties start on come from here. *)
See(i) ==
    /\ OwnerWaits(i) /\ clicked[i] \notin Waits
    /\ clicked' = [clicked EXCEPT ![i] = CurrentWait(i)]
    /\ UNCHANGED <<deskVars, pending, ghosts, seenOver>>
    /\ UNCHANGED names

(* "Accept stage", "Accept" on the last stage: only on the wait the window *)
(* showed; otherwise tracker_stage_stale and nothing written.              *)
Accept(i) ==
    LET on == HeldWaitOn(i)
        key == clicked[i].key
    IN
    /\ clicked[i] \in Waits
    \* The ghosts of the press, by the design's words and apart from what the
    \* desk decides below: a press on a wait still on is the owner's
    \* acceptance of the stage the window showed.
    /\ sinceEntry' = [sinceEntry EXCEPT ![i] = @ \/ on]
    \* "Accept stage" lets the item go on: the epic at any gate, a task at an
    \* intermediate one. "Accept" on a task's last stage leaves it for the
    \* session to close, or closes it.
    /\ passedGate' = [passedGate EXCEPT ![i] = @ \/ (on /\ (i = E \/ key # Last))]
    \* "Accept" on a task's last stage with a session alive is the owner's
    \* word.
    /\ word' = IF on /\ i \in Tasks /\ key = Last /\ SessionAlive(i)
               THEN [word EXCEPT ![i] = TRUE] ELSE word
    \* A wait on a stage the task's type took out (task 104) is taken too, as
    \* at an intermediate gate: the stage is not the last.
    /\ IF Waiting(i) /\ clicked[i] = CurrentWait(i)
       THEN /\ clicked' = [clicked EXCEPT ![i] = NoClick]
            /\ accepted' = [accepted EXCEPT ![i] = stage[i]]
            /\ IF i = E
               THEN /\ atGate' = "none"
                    /\ UNCHANGED <<status, spoke, closedBy, closedAs>>
               ELSE IF stage[i] # Last
               THEN /\ status' = [status EXCEPT ![i] = "working"]
                    /\ UNCHANGED <<atGate, spoke, closedBy, closedAs>>
               ELSE IF Live(i)
               THEN /\ spoke' = [spoke EXCEPT ![i] = TRUE]
                    /\ UNCHANGED <<status, atGate, closedBy, closedAs>>
               ELSE /\ status' = [status EXCEPT ![i] = "done"]
                    /\ closedBy' = [closedBy EXCEPT ![i] = "owner"]
                    /\ closedAs' = [closedAs EXCEPT ![i] = "done"]
                    /\ UNCHANGED <<atGate, spoke>>
            /\ UNCHANGED <<stage, entered, skipped, cleared, cut, holder, mode, waitSince,
                           spokeEpic>>
       ELSE /\ clicked' = [clicked EXCEPT ![i] = StaleClick]
            /\ UNCHANGED <<deskVars, closedAs>>
    /\ UNCHANGED <<pending, visited, approved, handedAt, wordEpic, released, chosen>>
    /\ seenOver' = [seenOver EXCEPT ![i] = FALSE]
    /\ UNCHANGED names

(* A comment of the owner's or words typed into the holder's console, at   *)
(* any time the task is open; acc: the entry accepts by its form (task     *)
(* 170). The last entry decides, in either feed: a later one takes an      *)
(* acceptance back, and one in the task's feed the epic's acceptance of    *)
(* its task T. The desk keeps it in spoke, the design in the ghost word.   *)
Say(t, acc) ==
    /\ status[t] \notin {"done", "dropped"}
    /\ spoke' = [spoke EXCEPT ![t] = acc]
    /\ word' = [word EXCEPT ![t] = acc]
    /\ spokeEpic' = IF t = T THEN FALSE ELSE spokeEpic
    /\ wordEpic' = IF t = T THEN FALSE ELSE wordEpic
    /\ UNCHANGED <<stage, entered, skipped, cleared, cut, accepted, holder, status, mode,
                   atGate, waitSince, closedBy, pending, clicked,
                   visited, approved, handedAt, sinceEntry, passedGate, closedAs,
                   released, chosen, seenOver>>

(* Words in the epic's feed said to its task T: the lead's console. *)
SayEpic(acc) ==
    /\ status[T] \notin {"done", "dropped"}
    /\ spokeEpic' = acc
    /\ wordEpic' = acc
    /\ spoke' = [spoke EXCEPT ![T] = FALSE]
    /\ word' = [word EXCEPT ![T] = FALSE]
    /\ UNCHANGED <<stage, entered, skipped, cleared, cut, accepted, holder, status, mode,
                   atGate, waitSince, closedBy, pending, clicked,
                   visited, approved, handedAt, sinceEntry, passedGate, closedAs,
                   released, chosen, seenOver>>

(* Words in the epic's feed said to the epic itself (task 213): they name  *)
(* it (#E), or name no task while it waits at a gate of its cycle before   *)
(* its last stage and no task that could take them waits on review (in     *)
(* the lead's console one it may close, in a comment any task of the       *)
(* epic), which the desk keeps in addressed; on its last stage they are    *)
(* its task's (the review of task 213, P2-1), as SayEpic's are.            *)
(* The model lets them come at any time: one said before the handing over  *)
(* counts no more after it (Review). The last of them decides; words to T  *)
(* do not take them back, nor they the words to T.                         *)
SayGate(acc) ==
    /\ spoke' = [spoke EXCEPT ![E] = acc]
    /\ word' = [word EXCEPT ![E] = acc]
    /\ UNCHANGED <<stage, entered, skipped, cleared, cut, accepted, holder, status, mode,
                   atGate, waitSince, spokeEpic, closedBy, pending, clicked,
                   visited, approved, handedAt, sinceEntry, passedGate, wordEpic, closedAs,
                   released, chosen, seenOver>>

(* "Return" to the current stage or one before it, skipped ones too; an    *)
(* old task without a stage is only returned. It enters the stage. From a  *)
(* stage the item's cycle lacks, to any stage of the cycle.                *)
ReturnTo(i, k) ==
    /\ IF i \in Tasks THEN status[i] \in {"working", "review"} ELSE TRUE
    /\ IF stage[i] = "none" THEN k = "none"
       ELSE k \in KeysOf(i) /\ (Off(i) \/ Idx(i, k) <= Idx(i, stage[i]))
    /\ stage' = [stage EXCEPT ![i] = k]
    /\ entered' = IF k = "none" THEN entered
                  ELSE [entered EXCEPT ![i] = @ \cup {k}]
    /\ skipped' = IF k = "none" THEN skipped
                  ELSE [skipped EXCEPT ![i] = @ \cap Before(k)]
    /\ cleared' = IF k = "none" THEN cleared
                  ELSE [cleared EXCEPT ![i] = @ \ {k}]
    /\ accepted' = [accepted EXCEPT ![i] = "none"]
    /\ visited' = IF k = "none" THEN visited
                  ELSE [visited EXCEPT ![i] = @ \cup {k}]
    /\ approved' = IF k = "none" THEN approved
                   ELSE [approved EXCEPT ![i] = @ \ {stage[i], k}]
    /\ handedAt' = [handedAt EXCEPT ![i] = "none"]
    /\ sinceEntry' = [sinceEntry EXCEPT ![i] = FALSE]
    /\ passedGate' = [passedGate EXCEPT ![i] = FALSE]
    /\ EndWait({i})
    /\ IF i \in Tasks
       THEN /\ status' = [status EXCEPT ![i] = "returned"]
            /\ UNCHANGED atGate
       ELSE /\ atGate' = "none"
            /\ UNCHANGED status
    /\ UNCHANGED <<holder, mode, waitSince, spoke, spokeEpic, closedBy, cut,
                   pending, clicked, word, wordEpic, closedAs, released,
                   chosen>>
    /\ UNCHANGED names

(* Task t is out of deferred, and the words that would put it back go. The *)
(* desk keeps them and counts none said before the next deferral; they are *)
(* said to a deferred task alone (SayBack), so going here is the same, and *)
(* no state after the deferral is told apart by them (task 354).           *)
BackWordsGo(t) ==
    /\ backWord' = [backWord EXCEPT ![t] = {}]
    /\ saidBack' = [saidBack EXCEPT ![t] = {}]

(* done on any stage (closed at stage ...) or dropped. *)
Close(t) ==
    /\ status[t] \notin {"done", "dropped"}
    /\ status' = [status EXCEPT ![t] = "done"]
    /\ closedBy' = [closedBy EXCEPT ![t] = "owner"]
    /\ closedAs' = [closedAs EXCEPT ![t] = "done"]
    /\ UNCHANGED <<stage, entered, skipped, cleared, cut, accepted, holder, mode, atGate,
                   waitSince, spoke, spokeEpic, pending, clicked, openGhosts,
                   released, chosen>>
    /\ EndWait({t})
    /\ BackWordsGo(t)
    /\ UNCHANGED <<named, wordNamed, putBack, putOff>>

Drop(t) ==
    /\ status[t] \notin {"done", "dropped"}
    /\ status' = [status EXCEPT ![t] = "dropped"]
    /\ closedBy' = [closedBy EXCEPT ![t] = "owner"]
    /\ closedAs' = [closedAs EXCEPT ![t] = "dropped"]
    /\ UNCHANGED <<stage, entered, skipped, cleared, cut, accepted, holder, mode, atGate,
                   waitSince, spoke, spokeEpic, pending, clicked, openGhosts,
                   released, chosen>>
    /\ EndWait({t})
    /\ BackWordsGo(t)
    /\ UNCHANGED <<named, wordNamed, putBack, putOff>>

(* deferred, the owner's: an open task nobody takes (task 76). The desk     *)
(* lets go of it as on the owner's open: the holder, accepted and the wait *)
(* go; the stage stays, and the task goes on from it once raised.          *)
Defer(t) ==
    /\ Deferring
    /\ status[t] \notin {"done", "dropped", "deferred"}
    /\ status' = [status EXCEPT ![t] = "deferred"]
    /\ holder' = [holder EXCEPT ![t] = None]
    /\ accepted' = [accepted EXCEPT ![t] = "none"]
    /\ sinceEntry' = [sinceEntry EXCEPT ![t] = FALSE]
    /\ UNCHANGED <<stage, entered, skipped, cleared, cut, mode, atGate, waitSince, spoke,
                   spokeEpic, closedBy, pending, clicked, visited, approved, handedAt,
                   passedGate, word, wordEpic, closedAs, released, chosen>>
    /\ EndWait({t})
    \* Words said before the deferral put back nothing (task 187). The desk's
    \* are gone since the task left the deferral before this one
    \* (BackWordsGo); the truth of them begins anew here by itself, so that a
    \* word left there is seen. And nobody has put the task back yet, which
    \* StageView leans on.
    /\ saidBack' = [saidBack EXCEPT ![t] = {}]
    /\ putBack' = [putBack EXCEPT ![t] = None]
    /\ putOff' = [putOff EXCEPT ![t] = "owner"]
    /\ UNCHANGED <<named, wordNamed, backWord>>

(* set_task deferred of session s on task t (task 665): its own, or one    *)
(* nobody holds; another's stays. The desk writes the owner's deferral. On *)
(* "itself" the session decides, on "word" the owner told it to.           *)
(*                                                                         *)
(* now is whom the owner tells right before it, as in AgentUndefer, in     *)
(* every world: told that late the order lets the same steps through, and  *)
(* no state of an open task is walked once more for each who was told. A   *)
(* word that outlives a move of the plan is seen here all the same, in     *)
(* backWord; the desk cuts the words of both orders by one time.           *)
AgentDefer(s, t) == \E now \in IF DeferPolicy = "itself" THEN {{}} ELSE SUBSET Sessions :
    /\ Deferring
    /\ pending[s] = None
    /\ status[t] \notin {"done", "dropped", "deferred"}
    /\ holder[t] \in {None, s}
    /\ DeferPolicy = "itself" \/ s \in backWord[t] \cup now
    /\ status' = [status EXCEPT ![t] = "deferred"]
    /\ holder' = [holder EXCEPT ![t] = None]
    /\ accepted' = [accepted EXCEPT ![t] = "none"]
    /\ sinceEntry' = [sinceEntry EXCEPT ![t] = FALSE]
    /\ UNCHANGED <<stage, entered, skipped, cleared, cut, mode, atGate, waitSince, spoke,
                   spokeEpic, closedBy, pending, clicked, visited, approved, handedAt,
                   passedGate, word, wordEpic, closedAs, released, chosen>>
    /\ EndWait({t})
    /\ saidBack' = [saidBack EXCEPT ![t] = {}]
    /\ putBack' = [putBack EXCEPT ![t] = None]
    /\ putOff' = [putOff EXCEPT ![t] =
                     IF s \in saidBack[t] \cup now THEN "told" ELSE s]
    /\ UNCHANGED <<named, wordNamed, backWord>>

(* "Into the plan": the owner raises a deferred task to open. *)
Undefer(t) ==
    /\ status[t] = "deferred"
    /\ status' = [status EXCEPT ![t] = "open"]
    /\ putBack' = [putBack EXCEPT ![t] = "owner"]
    /\ BackWordsGo(t)
    /\ UNCHANGED <<stage, entered, skipped, cleared, cut, accepted, holder, mode, atGate,
                   waitSince, spoke, spokeEpic, closedBy, pending, clicked,
                   openGhosts, closedAs, released, chosen, seenOver>>
    /\ UNCHANGED <<named, wordNamed, putOff>>

(* The owner tells session s to put deferred task t back into the plan:    *)
(* a plain order of theirs naming it, typed into its console (task 187).   *)
(* Said to s, it is not another session's.                                 *)
SayBack(t, s) ==
    /\ OrderWaits
    /\ status[t] = "deferred"
    /\ s \notin saidBack[t]
    /\ backWord' = [backWord EXCEPT ![t] = @ \cup {s}]
    /\ saidBack' = [saidBack EXCEPT ![t] = @ \cup {s}]
    /\ UNCHANGED <<deskVars, pending, clicked, ghosts, seenOver, named, wordNamed, putBack,
                   putOff>>

(* set_task open of session s on deferred task t with the owner's line in  *)
(* quote (task 187): the desk writes the owner's Into the plan. A session  *)
(* between its read and its write puts nothing back, as it takes nothing.  *)
(* On "itself" it needs no line (task 665).                                *)
(*                                                                         *)
(* Where the order does not wait (OrderWaits), now is whom the owner tells *)
(* right before it. Nothing between an order and the step that takes it    *)
(* reads the order, and the order reads of the world only that the task is *)
(* deferred (SayBack), so told that late it lets the same steps through,   *)
(* and no state of the epic is walked once more for each who was told      *)
(* (task 354). An order that outlives a deferral needs the one that waits. *)
AgentUndefer(s, t) ==
  \E now \in IF OrderWaits \/ DeferPolicy = "itself" THEN {{}} ELSE SUBSET Sessions :
    /\ pending[s] = None
    /\ status[t] = "deferred"
    /\ DeferPolicy = "itself" \/ s \in backWord[t] \cup now
    /\ status' = [status EXCEPT ![t] = "open"]
    /\ putBack' = [putBack EXCEPT ![t] =
                      IF s \in saidBack[t] \cup now THEN "told" ELSE s]
    /\ BackWordsGo(t)
    /\ UNCHANGED <<stage, entered, skipped, cleared, cut, accepted, holder, mode, atGate,
                   waitSince, spoke, spokeEpic, closedBy, pending, clicked,
                   openGhosts, closedAs, released, chosen, seenOver>>
    /\ UNCHANGED <<named, wordNamed, putOff>>

(* To auto: tasks on review at an intermediate gate go on working (gate    *)
(* passed: mode auto), the epic leaves at_gate there. Back to interactive  *)
(* changes nothing at once: gates hold by the mode at the exit.            *)
Mode(x) ==
    LET m == IF mode[x] = "interactive" THEN "auto" ELSE "interactive"
        t == IF x = E THEN T ELSE L
        \* A stage the task's cycle lacks is no last stage either (task 104).
        passes == /\ m = "auto" /\ status[t] = "review"
                  /\ stage[t] \in GatesOf(t) \ {Last} \/ Off(t)
    IN /\ mode' = [mode EXCEPT ![x] = m]
       /\ status' = IF passes THEN [status EXCEPT ![t] = "working"] ELSE status
       /\ atGate' = IF x = E /\ m = "auto" /\ atGate \in Gates \ {Last}
                    THEN "none" ELSE atGate
       /\ UNCHANGED <<stage, entered, skipped, cleared, cut, accepted, holder, waitSince,
                      spoke, spokeEpic, closedBy, pending, clicked, openGhosts,
                      closedAs, released>>
       \* The owner's switch, by the ghost's own memory of the mode chosen.
       /\ chosen' = [chosen EXCEPT ![x] =
                       IF @ = "interactive" THEN "auto" ELSE "interactive"]
       \* The design's rule once more, apart from what the desk writes above,
       \* with its own reach (the epic's mode is its task's) and its own
       \* reading of the switch: the owner turns interactive into auto.
       /\ EndWait({j \in (IF x = E THEN {T} ELSE {L}) :
                     /\ mode[x] = "interactive" /\ status[j] = "review"
                     /\ stage[j] # Last
                     /\ stage[j] \in Gates \ KeysOf(j) \/ stage[j] \in GatesOf(j)}
                  \cup (IF x = E /\ mode[x] = "interactive" /\ atGate \in Gates \ {Last}
                        THEN {E} ELSE {}))
       /\ UNCHANGED names

(* release: the epic loses its lead, its task held by the lead too;        *)
(* working becomes open, at_gate goes. A task another session holds stays  *)
(* as it is: release(epic:) of the desk lets go of the lead's tasks only.  *)
(* The owner's press is one thing, what the desk writes on it another.     *)
Release ==
    \* The owner releases an epic that has a lead: the design's word, and
    \* the ghosts of it, apart from the desk's own check below.
    /\ holder[E] # None
    /\ released' = TRUE
    /\ EndWait({E})
    /\ LET h == holder[E] IN
       IF h # None
       THEN /\ holder' = [i \in Items |->
                            IF i = E \/ (i = T /\ holder[T] = h) THEN None ELSE holder[i]]
            /\ status' = [status EXCEPT ![T] =
                            IF holder[T] = h /\ @ = "working" THEN "open" ELSE @]
            /\ atGate' = "none"
       ELSE UNCHANGED <<holder, status, atGate>>
    /\ UNCHANGED <<stage, entered, skipped, cleared, cut, accepted, mode, waitSince, spoke,
                   spokeEpic, closedBy, pending, clicked, openGhosts, closedAs,
                   chosen>>
    /\ UNCHANGED names

(* set_type of the owner's or a session's (task 104): the task goes by its  *)
(* new type's variant at once. The desk writes the type alone: the stage,  *)
(* entered, skipped, accepted and the wait stay as they are (the design's  *)
(* "Смена типа на ходу"). It is no answer to a wait: WaitHasAWayOut asks   *)
(* the owner's other actions.                                               *)
Retype(t) ==
    /\ Typing
    /\ status[t] \notin {"done", "dropped"}
    /\ cut' = [cut EXCEPT ![t] = ~@]
    /\ UNCHANGED <<stage, entered, skipped, cleared, accepted, holder, status, mode,
                   atGate, waitSince, spoke, spokeEpic, closedBy, pending,
                   clicked, ghosts, seenOver, names>>

----------------------------------------------------------------------------

(* The owner's entry on task t, accepting or not (acc), whose skip names    *)
(* the stages n for a session to pass over (tasks 127 and 170):            *)
(* «принимаю, пропусти проектирование». Only an accepting entry names      *)
(* any, and the last entry's names are the ones that count. An entry that  *)
(* changes nothing the design keeps is left out: the world would only      *)
(* grow.                                                                   *)
Words(t, acc, n) ==
    /\ word[t] # acc \/ wordNamed[t] # n \/ (t = T /\ wordEpic)
    /\ Say(t, acc)
    /\ named' = [named EXCEPT ![t] = n]
    /\ wordNamed' = [wordNamed EXCEPT ![t] = n]
    /\ UNCHANGED backNames

(* An entry in the epic's feed said to its task T, as the task's own. *)
WordsEpic(acc, n) ==
    /\ wordEpic # acc \/ wordNamed[T] # n \/ word[T]
    /\ SayEpic(acc)
    /\ named' = [named EXCEPT ![T] = n]
    /\ wordNamed' = [wordNamed EXCEPT ![T] = n]
    /\ UNCHANGED backNames

(* An entry in the epic's feed said to the epic itself (task 213), whose   *)
(* skip names the epic's stages ahead, as a task's.                        *)
WordsGate(acc, n) ==
    /\ word[E] # acc \/ wordNamed[E] # n
    /\ SayGate(acc)
    /\ named' = [named EXCEPT ![E] = n]
    /\ wordNamed' = [wordNamed EXCEPT ![E] = n]
    /\ UNCHANGED backNames

(* set_task review: the words before it name nothing any more, as they     *)
(* accept nothing (Review); the epic's too (task 213).                      *)
HandOver(s, i) ==
    /\ Review(s, i)
    /\ named' = IF ~BugEarlyWord THEN [named EXCEPT ![i] = {}] ELSE named
    /\ wordNamed' = [wordNamed EXCEPT ![i] = {}]
    /\ UNCHANGED backNames

(* The owner's accepting words on t that name gates to pass over (n): the  *)
(* gates ahead only, and none in a world without names (Naming). Apart     *)
(* from Words, so TLC's coverage counts them on their own.                 *)
NamingWords(t, n) == Naming /\ n \in SUBSET Ahead(t) /\ Words(t, TRUE, n)
NamingWordsEpic(n) == Naming /\ n \in SUBSET Ahead(T) /\ WordsEpic(TRUE, n)
NamingWordsGate(n) == Naming /\ n \in SUBSET Ahead(E) /\ WordsGate(TRUE, n)

OwnerNext ==
    \/ \E i \in Items : See(i) \/ Accept(i)
    \/ \E i \in Items, k \in Keys \cup {"none"} : ReturnTo(i, k)
    \/ \E t \in Tasks : Close(t) \/ Drop(t)
    \/ \E t \in Tasks : Defer(t) \/ Undefer(t)
    \/ \E t \in Tasks, s \in Sessions : SayBack(t, s)
    \/ \E x \in {L, E} : Mode(x)
    \/ Release
    \/ \E t \in Tasks : Words(t, FALSE, {}) \/ Words(t, TRUE, {})
    \/ \E t \in Tasks, n \in SUBSET Nameable \ {{}} : NamingWords(t, n)
    \/ WordsEpic(FALSE, {}) \/ WordsEpic(TRUE, {})
    \/ \E n \in SUBSET Nameable \ {{}} : NamingWordsEpic(n)
    \/ WordsGate(FALSE, {}) \/ WordsGate(TRUE, {})
    \/ \E n \in SUBSET Nameable \ {{}} : NamingWordsGate(n)

SessionNext ==
    \/ \E s \in Sessions, i \in Items : TakeTask(s, i)
    \/ \E s \in Sessions, i \in Items, k \in Keys : SetStageBegin(s, i, k)
    \/ \E s \in Sessions : SetStageEnd(s) \/ DoneEnd(s)
    \/ \E s \in Sessions, t \in Tasks : DoneBegin(s, t) \/ GiveUp(s, t)
    \/ \E s \in Sessions : LetGoEpic(s)
    \/ \E s \in Sessions, i \in Items : HandOver(s, i)
    \/ \E s \in Sessions, t \in Tasks : AgentDefer(s, t) \/ AgentUndefer(s, t)

TypeNext == \E t \in Tasks : Retype(t)

Next == OwnerNext \/ SessionNext \/ TypeNext

Spec == Init /\ [][Next]_vars

----------------------------------------------------------------------------
(* Properties, on the step of an action *)

(* A step forward in the item's cycle, from a stage of it or from none. A  *)
(* step off a stage the cycle lacks is the session's choice of a stage     *)
(* (StepRight), no step forward; set_stage does not change the cycle.     *)
Forward(i) ==
    /\ stage[i] \in KeysOf(i) \cup {"none"}
    /\ Idx(i, stage'[i]) > Idx(i, stage[i])

(* A session's write of set_task done for t. *)
AgentCloses(s, t) ==
    /\ pending[s] # None /\ pending[s].op = "done" /\ pending[s].item = t
    /\ pending'[s] = None
    /\ status[t] # "done" /\ status'[t] = "done"

(* The step is a session's set_stage of item i on the owner's word: the    *)
(* session holds i or leads its epic, handed i over since the entry on the *)
(* gate before the last stage it stands on, and the owner spoke since (for *)
(* the epic's task, also in the epic's feed; for the epic, in its feed to  *)
(* it). The design's words, tasks 65 and 213, by the ghosts.               *)
OnOwnersWord(i) ==
    /\ handedAt[i] = stage[i]
    /\ stage[i] \in GatesOf(i) /\ stage[i] # Last
    /\ \E s \in Sessions :
         /\ pending[s] # None /\ pending[s].op = "stage" /\ pending[s].item = i
         /\ pending'[s] = None
         /\ holder[i] = s \/ EpicLead(s, i)
         /\ word[i] \/ (i = T /\ wordEpic)

(* A stage the item entered before that the step leaving a gate on the     *)
(* owner's word passes over: their last words since the handing over name  *)
(* it (task 170, a step taken by mistake and back, as task 168's).         *)
NamedOnWord(i, j) ==
    OnOwnersWord(i) /\ OwnerWaits(i) /\ j \in wordNamed[i]

(* No step forward leaves a gate the item entered without the owner's      *)
(* acceptance since the last entry and handing over while interactive,     *)
(* their Accept stage or their word since the handing over there, and none *)
(* passes over a stage the item entered, not straight, not through a step  *)
(* back, but one the owner's word names (NamedOnWord).                     *)
GateHeld ==
    [][\A i \in Items :
         Forward(i) =>
           /\ (stage[i] \in GatesOf(i) /\ stage[i] \in visited[i]
               /\ DesignMode(i) = "interactive") => sinceEntry[i] \/ OnOwnersWord(i)
           /\ \A j \in PassedOver(i, stage[i], stage'[i]) :
                j \notin visited[i] \/ NamedOnWord(i, j) \/ Approved(i, j)]_vars

(* A step forward passes over optional stages the item never entered only, *)
(* or one the owner's word names (NamedOnWord), or a trial the owner       *)
(* accepted on the item's path (Approved, task 188), and only such stages  *)
(* come into skipped.                                                      *)
SkipOnlyOptionalUnentered ==
    [][\A i \in Items :
         /\ Forward(i) =>
              \A j \in PassedOver(i, stage[i], stage'[i]) :
                j \in Optional /\ (j \notin visited[i] \/ NamedOnWord(i, j) \/ Approved(i, j))
         /\ \A k \in skipped'[i] \ skipped[i] :
              k \in Optional /\ (k \notin visited[i] \/ NamedOnWord(i, k) \/ Approved(i, k))]_vars

(* cleared holds only a trial the owner accepted as the item left it and   *)
(* the item has not entered or gone back from since (task 188).            *)
ClearedOnlyAccepted ==
    \A i \in Items : cleared[i] \subseteq approved[i] \cap OnEntry

(* A step forward leaves no required stage of the item's cycle behind it   *)
(* that the item never entered nor skipped: a type that gave one back      *)
(* behind the task (task 104) holds the task until it goes through it      *)
(* (tracker_stage_missed, task 116).                                       *)
MissedStageHolds ==
    [][\A i \in Items :
         Forward(i) /\ stage[i] \in KeysOf(i) =>
            \A j \in KeysOf(i) \ Optional :
              Idx(i, j) < Idx(i, stage[i]) => j \in visited[i] \cup skipped[i]]_vars

(* In interactive a step forward passes over no gate: the session enters   *)
(* it, puts there what the owner is to decide and hands over (task 116).   *)
(* A gate that holds only once entered (OnEntry, the trial) is passed over *)
(* as an optional stage; entered, it holds as any gate (GateHeld) and is   *)
(* never passed over again (SkipOnlyOptionalUnentered; task 121). The mode *)
(* is the one the step meets, as for leaving a gate (GateHeld). Only the   *)
(* step that leaves a gate on the owner's word (OnOwnersWord) passes over  *)
(* a gate, one their words since the handing over name (task 127), and     *)
(* only from the wait: after their Accept stage the task works, and the    *)
(* names, which the ghost keeps, count no more (the codex review of task   *)
(* 127).                                                                   *)
GateNotSkippedInInteractive ==
    [][\A i \in Items :
         (Forward(i) /\ DesignMode(i) = "interactive") =>
           \A j \in PassedOver(i, stage[i], stage'[i]) \cap (Gates \ OnEntry) :
             OnOwnersWord(i) /\ OwnerWaits(i) /\ j \in wordNamed[i]]_vars

(* skipped holds stages behind the item's stage only, as the window draws  *)
(* them: a step forward adds the ones it passes over, a step back and      *)
(* "Return" take the target and every stage after it away. The window      *)
(* draws the item's cycle: a skipped stage its type took out is not drawn, *)
(* and on a stage the cycle lacks nothing is behind or ahead.              *)
SkippedOnlyBehind ==
    \A i \in Items :
        stage[i] \in KeysOf(i) \cup {"none"} =>
            \A k \in skipped[i] \cap KeysOf(i) : Idx(i, k) < Idx(i, stage[i])

(* A task goes by the cycle without Gone exactly while its type takes Gone *)
(* out, the epic by the whole cycle: an expectation apart from CycleOf, on *)
(* which the desk's steps and the properties above both stand (codex       *)
(* review of task 104, finding 13).                                        *)
TypeShapesTheCycle ==
    \A i \in Items : KeysOf(i) = IF i \in Tasks /\ cut[i] THEN Keys \ {Gone} ELSE Keys

(* A session closes a task with the sign on its last stage only. *)
AgentDoneOnlyAtLast ==
    [][\A s \in Sessions, t \in Tasks :
         AgentCloses(s, t) => (HasSign(t) => stage[t] = Last)]_vars

(* A session closes only on review, after the owner's word since the       *)
(* handing over (for the epic's task, also in the epic's feed), and only  *)
(* the holder or the epic's lead does: in any mode, old task or new.       *)
AgentDoneOnlyOnOwnersWord ==
    [][\A s \in Sessions, t \in Tasks :
         AgentCloses(s, t) =>
           /\ status[t] = "review"
           /\ holder[t] = s \/ EpicLead(s, t)
           /\ word[t] \/ (t = T /\ wordEpic)]_vars

(* Nothing waiting goes forward, but a task or the epic on the owner's     *)
(* word at its gate (tasks 65 and 213).                                    *)
NoForwardOnReview ==
    [][/\ \A t \in Tasks : status[t] = "review" /\ ~OnOwnersWord(t) => ~Forward(t)
       /\ atGate # "none" /\ ~OnOwnersWord(E) => ~Forward(E)]_vars

(* A task's wait turns into working on its own stage only on the owner's   *)
(* press ("Accept stage"), a change to auto, or the write of a session's   *)
(* set_stage to the stage it waits on, which the design lets the session   *)
(* make there (StepRight: a gate before the last stage, the owner's word   *)
(* 2026-12-10). Otherwise a session withdraws review by a step back, lets  *)
(* the task go or closes it; its take_task (the design's set_task          *)
(* working), its own refused and another's taking the holder over, keeps   *)
(* review.                                                                 *)
SessionKeepsTheWait ==
    [][\A t \in Tasks :
         LET x == IF t = T THEN E ELSE L IN
         (/\ status[t] = "review" /\ status'[t] = "working"
          /\ stage'[t] = stage[t])
           => \/ clicked[t] \in Waits /\ clicked'[t] \in {NoClick, StaleClick}
              \/ chosen'[x] # chosen[x]
              \/ \E s \in Sessions :
                   LET r == pending[s] IN
                   /\ r # None /\ r.op = "stage" /\ pending'[s] = None
                   /\ r.item = t /\ r.to = stage[t]
                   /\ StepRight(s, t, stage[t])]_vars

(* A press on a wait that has ended since the window saw it writes         *)
(* nothing.                                                                *)
StaleClickWritesNothing ==
    [][\A i \in Items :
         (/\ clicked[i] \in Waits
          /\ clicked'[i] \in {NoClick, StaleClick}
          /\ seenOver[i])
           => UNCHANGED deskVars]_vars

(* The owner waits on a stage only after a handing over on it: a session's *)
(* set_task review (for the epic, "at gate ... by") since the item last    *)
(* entered the stage. set_task review is the only way to review and to     *)
(* at_gate, and a step back withdraws it, so the owner never waits on a    *)
(* stage nobody handed over on.                                            *)
WaitOnlyAfterHandingOver ==
    \A i \in Items :
        OwnerWaits(i) => /\ handedAt[i] = stage[i]
                         /\ i = E => atGate = handedAt[E]

(* Acceptance holds in auto too: a mode change passes intermediate gates   *)
(* only. The task on review on the last stage stays there, the epic keeps  *)
(* at_gate of the last stage.                                              *)
ModeKeepsAcceptance ==
    [][\A x \in {L, E} :
         mode'[x] # mode[x] =>
           \A i \in (IF x = E THEN {E, T} ELSE {L}) :
             OwnerWaits(i) /\ stage[i] = Last => OwnerWaits(i)']_vars

(* The mode is the one the owner chose last: a change of mode writes the   *)
(* mode the owner switched to, known by the ghost of the switch.           *)
ModeAsChosen == \A x \in {L, E} : mode[x] = chosen[x]

(* "Accept stage" ends the wait: the task goes on working, the epic loses  *)
(* at_gate, and the item waits again only after a new handing over. The    *)
(* ghost passedGate comes with the owner's press on a wait still on,       *)
(* whatever the desk decides, so a desk that refuses it is seen.           *)
AcceptEndsTheWait ==
    \A i \in Items : passedGate[i] => ~OwnerWaits(i)

(* Nobody holds a deferred task: no session takes it, and the owner's      *)
(* deferral lets go of its holder (task 76).                               *)
DeferredHeldByNobody ==
    \A t \in Tasks : status[t] = "deferred" => holder[t] = None

(* A deferred task leaves deferred only for open, done or dropped: the    *)
(* owner's "Into the plan" or a close. The property sees where it goes,    *)
(* not whose hand moves it: no other action may, the owner's Return too.   *)
DeferredLeavesByOwner ==
    [][\A t \in Tasks :
         status[t] = "deferred" /\ status'[t] # "deferred" =>
           status'[t] \in {"open", "done", "dropped"}]_vars

(* On "word" a task is deferred by the owner's hand, or by a session's the *)
(* owner told to (task 665): putOff, by the ghost saidBack.                *)
DeferOnlyOnOwnersWord ==
    [][\A t \in Tasks :
         status[t] # "deferred" /\ status'[t] = "deferred" =>
           DeferPolicy = "itself" \/ putOff'[t] \in {"owner", "told"}]_vars

(* On "word" a deferred task goes back into the plan by the owner's hand,  *)
(* or by a session's the owner told to since the task was deferred (task   *)
(* 187): the ghost saidBack, not the words the desk counts, judges it, in  *)
(* putBack.                                                                *)
BackOnlyOnOwnersWord ==
    [][\A t \in Tasks :
         status[t] = "deferred" /\ status'[t] = "open" =>
           DeferPolicy = "itself" \/ putBack'[t] \in {"owner", "told"}]_vars

(* A closed task stays closed. done and dropped come from the owner or a   *)
(* session's done on the owner's word; only the return from the archive    *)
(* opens a task again, and the model has none.                             *)
ClosedStaysClosed ==
    \A t \in Tasks : closedAs[t] # "none" => status[t] = closedAs[t]

(* A session hands over only where the gates hold: on a gate in            *)
(* interactive, or on the last stage in any mode; in auto, on the last     *)
(* stage only. Checked on every step that starts a wait.                   *)
HandOverWhereGatesHold ==
    [][\A i \in Items :
         ~OwnerWaits(i) /\ OwnerWaits(i)' =>
           \/ stage[i] = Last
           \/ stage[i] \in GatesOf(i) /\ DesignMode(i) = "interactive"]_vars

(* A session hands over (set_task review; for the epic, "at gate ... by")  *)
(* only what a session holds: a task working or on review again (a new     *)
(* wait), with its holder or the epic's lead, the epic without at_gate,    *)
(* with its lead. A new entry of a wait (waitSince) is the desk's write of *)
(* a handing over.                                                         *)
HandOverHeld ==
    [][\A i \in Items :
         waitSince'[i] # waitSince[i] =>
           IF i \in Tasks
           THEN status[i] \in {"working", "review"} /\ SessionAlive(i)
           ELSE ~OwnerWaits(E) /\ holder[E] # None]_vars

(* Intermediate gates do not hold in auto: no item waits on one while its  *)
(* mode is auto. A session does not hand over there, and a change to auto  *)
(* lets the waiting items of its reach go on.                              *)
AutoNoMiddleWait ==
    \A i \in Items :
        DesignMode(i) = "auto" => ~(OwnerWaits(i) /\ stage[i] \in GatesOf(i) \ {Last})

(* Acceptance is one action of the owner's: "Accept" pressed on a task's   *)
(* last stage, on a wait that has not ended since the window saw it, is    *)
(* taken; it leaves the task on review where a session alive may close it  *)
(* at once, and closes it when no session is alive. A press is any step    *)
(* that turns a held wait into no wait or "stale", whatever the desk       *)
(* decides; that the wait is still on, and on the last stage, the ghosts   *)
(* and the window say (HeldWaitOn, the key the window showed). That the    *)
(* session may close is asked of CanClose: the desk's rights after the     *)
(* step, as WaitHasAWayOut asks them, not its record of the past.          *)
AcceptOnTheLastStage ==
    [][\A t \in Tasks :
         (/\ HeldWaitOn(t)
          /\ clicked'[t] \in {NoClick, StaleClick}
          /\ clicked[t].key = Last)
           => IF SessionAlive(t)
              THEN status'[t] = "review" /\ \E s \in Sessions : CanClose(s, t)'
              ELSE status'[t] = "done"]_vars

(* The owner's release of the epic, known by its ghost and not by what the *)
(* desk writes: the epic has no lead after; its task held by the lead is   *)
(* let go too, working becoming open and any other status staying; a task  *)
(* another session holds stays as it is, as release(epic:) of the desk     *)
(* touches the lead's tasks only, and of their status working only.        *)
ReleaseLetsGoOfTheTask ==
    [][~released /\ released' =>
         LET h == holder[E] IN
         /\ holder'[E] = None
         /\ IF holder[T] = h
            THEN /\ holder'[T] = None
                 /\ status[T] = "working" => status'[T] = "open"
                 /\ status[T] # "working" => status'[T] = status[T]
            ELSE /\ holder'[T] = holder[T]
                 /\ status'[T] = status[T]]_vars

(* From every wait some action of the owner's leads, in one step, to a     *)
(* state where a session can act: it takes or moves the task, or closes it *)
(* on the owner's word; the epic leaves at_gate.                           *)
SessionMayAct(t) ==
    \/ status[t] \in {"open", "returned", "working"}
    \/ status[t] = "review" /\ \E s \in Sessions : CanClose(s, t)

WaitHasAWayOut ==
    /\ \A t \in Tasks :
         status[t] = "review" => ENABLED (OwnerNext /\ SessionMayAct(t)')
    /\ atGate # "none" => ENABLED (OwnerNext /\ atGate' = "none")

(* The desk refuses no call the design lets a session make: set_task       *)
(* review where HandOverRight holds, set_stage where StepRight holds. A    *)
(* desk stricter than the design strands a task as surely as a looser one  *)
(* lets it through: the session cannot hand over or go on, and nothing     *)
(* else asks it to.                                                        *)
RightCallsGoThrough ==
    \A s \in Sessions :
        /\ \A i \in Items : HandOverRight(s, i) => ENABLED Review(s, i)
        /\ pending[s] = None =>
             \A i \in Items, k \in Keys :
               StepRight(s, i, k) => ENABLED SetStageBegin(s, i, k)

(* The desk's write of set_stage takes the call the design lets through at *)
(* the write: the holder the call read still holds the item, and the step  *)
(* is right by StepRight on the state the write finds.                     *)
RightStepTaken ==
    [][\A s \in Sessions :
         LET r == pending[s] IN
         (/\ r # None /\ r.op = "stage" /\ pending'[s] = None
          /\ holder[r.item] = r.expecting /\ StepRight(s, r.item, r.to))
           => stage'[r.item] = r.to]_vars
=============================================================================
