-------------------------- MODULE TrackerReleases --------------------------
(***************************************************************************)
(* Releases of the tracker: the next release gathering done tasks, moves   *)
(* of a task between releases, the owner's "Accept stage" on the gate      *)
(* before publishing, the lead's set_stage and closing of a release, and   *)
(* the project's switch of releases. The design is                         *)
(* docs/records/2026-11-30-tracker-stages-design.md ("Release" with all    *)
(* its parts, the release in "Gates", "Model check").                      *)
(*                                                                         *)
(* This model does not repeat the stages of a task and their gates: that   *)
(* is TrackerStages.tla. Here a task is open, done or dropped, and nothing *)
(* else; who holds a task or leads a release is not here either.           *)
(*                                                                         *)
(* Abstractions:                                                           *)
(*  - a task's header: done, dropped, release (a release or None) and the  *)
(*    workflow sign (marked), which a task has or lacks from the start;    *)
(*  - a release's header: created (the release.md exists), next, closed,   *)
(*    stage, accepted (the gate the owner accepted, or "none"), mode; its  *)
(*    "## Composition" section (composition: the tasks the owner's press   *)
(*    wrote) and the composition with its snapshots the closing writes     *)
(*    (snapshot); the project's switch of releases (on);                   *)
(*  - the slots of Releases are never used twice: a release is created     *)
(*    once and its fields start as at Init, so creating one writes created *)
(*    and next only. When the world has no free slot, an action that has   *)
(*    to create a release (Done of a marked task, Move to the next) does   *)
(*    not fire: a bound of the world, not a rule of the desk;              *)
(*  - Done is the owner's closing and the session's closing on his word    *)
(*    alike: one action. Reopen is the return from the archive of a done   *)
(*    or dropped task;                                                     *)
(*  - the owner's press on the gate is one step with what the window shows *)
(*    (the tasks of the release): a stale press is TrackerStages.tla's     *)
(*    matter;                                                              *)
(*  - "find or create the next" is one operation of the desk (Gather),     *)
(*    inside Done and Move to "next", in the same step;                    *)
(*  - what happened before a step the properties read from ghosts, which   *)
(*    the actions set by the design's words and the desk never reads:      *)
(*    pressed (the tasks the owner saw when he pressed "Accept stage" on   *)
(*    the gate, since the release's acceptance was last withdrawn by a     *)
(*    move or a step back; None when no acceptance stands) and started     *)
(*    (the lead's set_stage on the release went through once). The desk's  *)
(*    own record (accepted, composition) is where a slip would be, so the  *)
(*    properties read the ghosts and their own copies of the design's      *)
(*    rules: Content for Members (the tasks of a release), IsOpen for      *)
(*    Open, Placed for InOpen (the task is in an open release). Where the  *)
(*    owner's brief names a header field (accepted = the gate), the        *)
(*    properties read it too, besides the ghost;                           *)
(*  - a property that forbids something the desk writes starts on that     *)
(*    write: a step onto the last stage, a closing, an acceptance written, *)
(*    a release given to a task.                                           *)
(***************************************************************************)
EXTENDS Naturals, Sequences, FiniteSets, TLC

CONSTANTS
    Tasks,                 \* tasks of the project
    Releases,              \* slots for releases, each used at most once
    None,
    Cycle,                 \* the stages of the release, in order
    BugMoveKeepsAcceptance \* a broken desk: a move keeps the acceptance

Keys == {Cycle[n] : n \in 1..Len(Cycle)}
Last == Cycle[Len(Cycle)]
\* The stage before the last is a gate without optional: the owner's
\* acceptance before publishing.
Gate == Cycle[Len(Cycle) - 1]
Modes == {"interactive", "auto"}

Idx(k) == IF k = "none" THEN 0 ELSE CHOOSE n \in 1..Len(Cycle) : Cycle[n] = k

VARIABLES
    done,        \* the task is done
    dropped,     \* the task is dropped
    release,     \* header release of a task: a release or None
    marked,      \* the task has the workflow sign (a constant of its life)
    created,     \* the release exists
    next,        \* header next: the release gathers done tasks
    closed,      \* header closed
    stage,       \* header stage of a release: a key or "none"
    accepted,    \* header accepted: Gate or "none"
    composition, \* "## Composition": the tasks the owner's press wrote
    snapshot,    \* the composition the closing wrote, with its snapshots
    mode,        \* header mode of a release
    handed,      \* the composition the lead's handing over at the gate named
                 \* (its note's "composition:" line, task 290); None once a
                 \* change of the composition stales it, or never handed
    on,          \* the project has releases ({releases: accumulate})
    \* Ghosts: what happened, by the design's words.
    pressed,     \* the tasks the owner saw pressing "Accept stage" on the
                 \* gate, since the acceptance was last withdrawn; or None
    started      \* the lead's set_stage on the release went through once

taskVars == <<done, dropped, release, marked>>
releaseVars == <<created, next, closed, stage, accepted, composition,
                 snapshot, mode, handed>>
ghosts == <<pressed, started>>
vars == <<taskVars, releaseVars, on, ghosts>>

TypeOK ==
    /\ done \in [Tasks -> BOOLEAN]
    /\ dropped \in [Tasks -> BOOLEAN]
    /\ \A t \in Tasks : ~(done[t] /\ dropped[t])
    /\ release \in [Tasks -> Releases \cup {None}]
    /\ marked \in [Tasks -> BOOLEAN]
    /\ created \in [Releases -> BOOLEAN]
    /\ next \in [Releases -> BOOLEAN]
    /\ closed \in [Releases -> BOOLEAN]
    /\ stage \in [Releases -> Keys \cup {"none"}]
    /\ accepted \in [Releases -> {Gate, "none"}]
    /\ composition \in [Releases -> SUBSET Tasks]
    /\ snapshot \in [Releases -> SUBSET Tasks]
    /\ mode \in [Releases -> Modes]
    /\ \A r \in Releases : handed[r] = None \/ handed[r] \subseteq Tasks
    /\ on \in BOOLEAN
    /\ \A r \in Releases : pressed[r] = None \/ pressed[r] \subseteq Tasks
    /\ started \in [Releases -> BOOLEAN]

Init ==
    /\ done = [t \in Tasks |-> FALSE]
    /\ dropped = [t \in Tasks |-> FALSE]
    /\ release = [t \in Tasks |-> None]
    /\ marked \in [Tasks -> BOOLEAN]
    /\ created = [r \in Releases |-> FALSE]
    /\ next = [r \in Releases |-> FALSE]
    /\ closed = [r \in Releases |-> FALSE]
    /\ stage = [r \in Releases |-> "none"]
    /\ accepted = [r \in Releases |-> "none"]
    /\ composition = [r \in Releases |-> {}]
    /\ snapshot = [r \in Releases |-> {}]
    /\ mode = [r \in Releases |-> "interactive"]
    /\ handed = [r \in Releases |-> None]
    /\ on = TRUE
    /\ pressed = [r \in Releases |-> None]
    /\ started = [r \in Releases |-> FALSE]

----------------------------------------------------------------------------
(* The desk's helpers *)

Open(r) == created[r] /\ ~closed[r]

Members(r) == {t \in Tasks : release[t] = r}

\* The task is in an open release.
InOpen(t) == release[t] # None /\ Open(release[t])

\* A done task goes to the next release unless an open release has it: no
\* release, or a closed one it was shipped in before the return from the
\* archive ("the same number").
Unassigned(t) == release[t] = None \/ closed[release[t]]

Create(r, isNext) ==
    /\ created' = [created EXCEPT ![r] = TRUE]
    /\ next' = [next EXCEPT ![r] = isNext]

(* Find or create the next release and give it to t: one operation of the  *)
(* desk, no await inside.                                                  *)
Gather(t) ==
    IF \E r \in Releases : Open(r) /\ next[r]
    THEN \E r \in Releases :
           /\ Open(r) /\ next[r]
           /\ release' = [release EXCEPT ![t] = r]
           /\ UNCHANGED <<created, next>>
    ELSE \E r \in Releases :
           /\ ~created[r]
           /\ Create(r, TRUE)
           /\ release' = [release EXCEPT ![t] = r]

----------------------------------------------------------------------------
(* The design's rules once more, for the ghosts and the properties *)

IsOpen(r) == created[r] /\ ~closed[r]

\* The tasks of a release, as the window shows them.
Content(r) == {t \in Tasks : release[t] = r}

\* The task is in an open release.
Placed(t) == release[t] # None /\ IsOpen(release[t])

----------------------------------------------------------------------------
(* The owner *)

(* The owner closes the task, or a session closes it on his word. With     *)
(* releases on, a marked task without an open release goes to the next.    *)
Done(t) ==
    /\ ~done[t] /\ ~dropped[t]
    /\ done' = [done EXCEPT ![t] = TRUE]
    /\ IF on /\ marked[t] /\ Unassigned(t)
       THEN Gather(t)
       ELSE UNCHANGED <<release, created, next>>
    /\ UNCHANGED <<snapshot, handed>>
    /\ UNCHANGED <<dropped, marked, closed, stage, accepted, composition, mode,
                   on, ghosts>>

(* dropped does not go to a release: it leaves an open one, releases on or *)
(* off (off freezes what goes into a release, not what leaves it). A       *)
(* change of the composition of an accepted release withdraws the          *)
(* acceptance ("acceptance withdrawn: #N dropped").                        *)
Drop(t) ==
    /\ ~done[t] /\ ~dropped[t]
    /\ dropped' = [dropped EXCEPT ![t] = TRUE]
    /\ release' = IF InOpen(t)
                  THEN [release EXCEPT ![t] = None] ELSE release
    /\ accepted' = IF InOpen(t)
                   THEN [accepted EXCEPT ![release[t]] = "none"] ELSE accepted
    \* The ghost: the open release the task left stands unaccepted.
    /\ pressed' = IF Placed(t)
                  THEN [pressed EXCEPT ![release[t]] = None] ELSE pressed
    \* The handing over stales ("handing stale: #N dropped", task 290).
    /\ handed' = IF InOpen(t)
                 THEN [handed EXCEPT ![release[t]] = None] ELSE handed
    /\ UNCHANGED <<done, marked, created, next, closed, stage, composition,
                   snapshot, mode, on, started>>

(* The return from the archive: the task leaves its release if it is open, *)
(* releases on or off, and the acceptance of it is withdrawn ("acceptance  *)
(* withdrawn: #N reopened"); a closed one keeps it in its composition, and *)
(* the task its number.                                                    *)
Reopen(t) ==
    /\ done[t] \/ dropped[t]
    /\ done' = [done EXCEPT ![t] = FALSE]
    /\ dropped' = [dropped EXCEPT ![t] = FALSE]
    /\ release' = IF InOpen(t)
                  THEN [release EXCEPT ![t] = None] ELSE release
    /\ accepted' = IF InOpen(t)
                   THEN [accepted EXCEPT ![release[t]] = "none"] ELSE accepted
    \* The ghost: the open release the task left stands unaccepted.
    /\ pressed' = IF Placed(t)
                  THEN [pressed EXCEPT ![release[t]] = None] ELSE pressed
    /\ handed' = IF InOpen(t)
                 THEN [handed EXCEPT ![release[t]] = None] ELSE handed
    /\ UNCHANGED snapshot
    /\ UNCHANGED <<marked, created, next, closed, stage, composition, mode, on,
                   started>>

(* "Release: next" of the card, or the release's tab: into an open         *)
(* release, into the next one (found or created), or out of any (None). A  *)
(* done task shipped in a closed release stays there; a task returned from *)
(* the archive keeps the closed number and may move. A move into an        *)
(* accepted release or out of it withdraws the acceptance.                 *)
Move(t, r) ==
    LET from == release[t] IN
    /\ on /\ ~dropped[t]
    /\ IF from = None THEN TRUE ELSE ~closed[from] \/ ~done[t]
    /\ IF r = "next"
       THEN /\ ~(InOpen(t) /\ next[from])
            /\ Gather(t)
       ELSE /\ r # from
            /\ IF r = None THEN TRUE ELSE Open(r)
            /\ release' = [release EXCEPT ![t] = r]
            /\ UNCHANGED <<created, next>>
    /\ accepted' = IF BugMoveKeepsAcceptance THEN accepted
                   ELSE [x \in Releases |->
                           IF x \in {from, r} /\ Open(x) THEN "none" ELSE accepted[x]]
    \* The ghost of the move, by the design's words and apart from what the
    \* desk writes above: an open release the task left or entered stands
    \* unaccepted.
    /\ pressed' = [x \in Releases |->
                     IF x \in {from, r} /\ IsOpen(x) THEN None ELSE pressed[x]]
    \* The handing over of a release it left or entered stales, even when a
    \* second move puts the same tasks back (task 290).
    /\ handed' = [x \in Releases |->
                    IF x \in {from, r} /\ Open(x) THEN None ELSE handed[x]]
    /\ UNCHANGED <<done, dropped, marked, closed, stage, composition, snapshot,
                   mode, on, started>>

(* "New release...": never the next one. *)
NewRelease(r) ==
    /\ on /\ ~created[r]
    /\ Create(r, FALSE)
    /\ UNCHANGED <<taskVars, closed, stage, accepted, composition, snapshot,
                   mode, handed, on, ghosts>>

(* "Accept stage" on the gate, by the composition the window shows: the    *)
(* desk writes accepted and "## Composition"; a task not done refuses it   *)
(* (tracker_release_unfinished), nothing written.                          *)
Accept(r) ==
    /\ on /\ Open(r) /\ stage[r] = Gate
    \* The ghost of the press, by the design's words: an acceptance of what
    \* the owner sees, when every task of it is done.
    /\ pressed' = IF \A t \in Content(r) : done[t]
                  THEN [pressed EXCEPT ![r] = Content(r)] ELSE pressed
    /\ IF \A t \in Members(r) : done[t]
       THEN /\ accepted' = [accepted EXCEPT ![r] = Gate]
            /\ composition' = [composition EXCEPT ![r] = Members(r)]
       ELSE UNCHANGED <<accepted, composition>>
    /\ UNCHANGED <<taskVars, created, next, closed, stage, snapshot, mode,
                   handed, on, started>>

(* set_task {release, review} at the gate (task 290): the handing over     *)
(* names the composition now, "at gate ... composition: #1, #2". A handing *)
(* that holds is not handed over again; a stale one, or none, is.          *)
Hand(r) ==
    /\ on /\ Open(r) /\ stage[r] = Gate /\ accepted[r] = "none"
    /\ handed[r] = None
    /\ handed' = [handed EXCEPT ![r] = Members(r)]
    /\ UNCHANGED <<taskVars, created, next, closed, stage, accepted,
                   composition, snapshot, mode, on, ghosts>>

(* The owner's words at the gate, read on the lead's step forward (task    *)
(* 290): they accept as the press does, but only the composition the       *)
(* handing over named, not staled since (tracker_release_changed), and     *)
(* every task of it done (tracker_release_unfinished). The ghost: what the *)
(* owner saw is what was handed over to them.                             *)
AcceptWord(r) ==
    /\ on /\ Open(r) /\ stage[r] = Gate /\ accepted[r] = "none"
    /\ handed[r] # None /\ Members(r) = handed[r]
    /\ \A t \in Members(r) : done[t]
    /\ accepted' = [accepted EXCEPT ![r] = Gate]
    /\ composition' = [composition EXCEPT ![r] = Members(r)]
    /\ pressed' = [pressed EXCEPT ![r] = handed[r]]
    /\ UNCHANGED <<taskVars, created, next, closed, stage, snapshot, mode,
                   handed, on, started>>

(* The release's mode. The gate before publishing holds in auto too: a     *)
(* mode change does not pass it.                                           *)
Mode(r) ==
    /\ on /\ Open(r)
    /\ mode' = [mode EXCEPT ![r] =
                  IF @ = "interactive" THEN "auto" ELSE "interactive"]
    /\ UNCHANGED accepted
    /\ UNCHANGED <<taskVars, created, next, closed, stage, composition,
                   snapshot, handed, on, ghosts>>

(* {releases: accumulate | none}: off freezes the releases, on brings them *)
(* back as they were.                                                      *)
Switch ==
    /\ on' = ~on
    /\ UNCHANGED <<taskVars, releaseVars, ghosts>>

----------------------------------------------------------------------------
(* The lead of the release *)

(* set_stage {release}: forward one stage, back to any. The first one that *)
(* goes through ends the gathering. Off the gate forward only with the     *)
(* owner's acceptance, in any mode; onto the last stage only with the      *)
(* composition he accepted and every task of it done                       *)
(* (tracker_release_unfinished). Both are second lines here: a change of   *)
(* the composition of an accepted release withdraws the acceptance (see    *)
(* README). Forward from the gate keeps the acceptance: it is the          *)
(* permission to publish. Any other step withdraws it.                     *)
Stage(r, s) ==
    LET forward == Idx(s) > Idx(stage[r]) IN
    /\ on /\ Open(r)
    /\ s # stage[r]
    /\ Idx(s) <= Idx(stage[r]) + 1
    /\ (forward /\ stage[r] = Gate) => accepted[r] = Gate
    /\ s = Last => composition[r] = Members(r)
    /\ s = Last => \A t \in Members(r) : done[t]
    /\ stage' = [stage EXCEPT ![r] = s]
    /\ next' = [next EXCEPT ![r] = FALSE]
    /\ accepted' = IF forward /\ s = Last THEN accepted
                   ELSE [accepted EXCEPT ![r] = "none"]
    \* The ghosts: the stage went through; a step other than off the gate
    \* forward stands the release unaccepted.
    /\ started' = [started EXCEPT ![r] = TRUE]
    /\ pressed' = IF forward /\ s = Last THEN pressed
                  ELSE [pressed EXCEPT ![r] = None]
    \* A step stands the release at another stage: a handing over at the
    \* gate holds no more.
    /\ handed' = [handed EXCEPT ![r] = None]
    /\ UNCHANGED <<taskVars, created, closed, composition, snapshot, mode, on>>

(* set_release {release, closed: true}: on the last stage, with the        *)
(* accepted composition and every task of it done. The snapshot is the     *)
(* accepted composition.                                                   *)
Close(r) ==
    /\ on /\ Open(r) /\ stage[r] = Last
    /\ accepted[r] = Gate
    /\ composition[r] = Members(r)
    /\ \A t \in Members(r) : done[t]
    /\ closed' = [closed EXCEPT ![r] = TRUE]
    /\ snapshot' = [snapshot EXCEPT ![r] = composition[r]]
    /\ UNCHANGED <<taskVars, created, next, stage, accepted, composition, mode,
                   handed, on, ghosts>>

----------------------------------------------------------------------------

Next ==
    \/ \E t \in Tasks : Done(t) \/ Drop(t) \/ Reopen(t)
    \/ \E t \in Tasks, r \in Releases \cup {None, "next"} : Move(t, r)
    \/ \E r \in Releases : NewRelease(r) \/ Accept(r) \/ Mode(r) \/ Close(r)
    \/ \E r \in Releases : Hand(r) \/ AcceptWord(r)
    \/ \E r \in Releases, s \in Keys : Stage(r, s)
    \/ Switch

Spec == Init /\ [][Next]_vars

----------------------------------------------------------------------------
(* Properties *)

(* With releases on, at most one open release gathers. *)
AtMostOneNext ==
    on => Cardinality({r \in Releases : IsOpen(r) /\ next[r]}) <= 1

(* With releases on, a marked task that becomes done without an open       *)
(* release gets, in the same step, the open release that gathers; one      *)
(* without the sign, or one an open release has, keeps its release.        *)
DoneGoesToARelease ==
    [][\A t \in Tasks :
         (on /\ ~done[t] /\ done'[t]) =>
           IF marked[t] /\ ~Placed(t)
           THEN \E r \in Releases :
                  /\ release'[t] = r
                  /\ created'[r] /\ ~closed'[r] /\ next'[r]
           ELSE release'[t] = release[t]]_vars

(* Once the lead's set_stage went through, the release no longer gathers,  *)
(* and no done task goes into it.                                          *)
StartStopsGathering ==
    [][\A r \in Releases :
         /\ started'[r] => ~next'[r]
         /\ \A t \in Tasks :
              (~done[t] /\ done'[t] /\ release[t] # r /\ release'[t] = r)
                => ~started[r]]_vars

(* A release goes onto its last stage, and closes, only with what the      *)
(* owner saw when he accepted it, the acceptance standing.                 *)
PublishOnlyAsAccepted ==
    [][\A r \in Releases :
         (\/ stage[r] # Last /\ stage'[r] = Last
          \/ ~closed[r] /\ closed'[r])
           => /\ pressed[r] # None
              /\ Content(r) = pressed[r]
              /\ accepted[r] = Gate]_vars

(* Off the gate onto the last stage only with the owner's acceptance,      *)
(* whatever the mode.                                                      *)
PublishGateHeldInAuto ==
    [][\A r \in Releases :
         (stage[r] = Gate /\ stage'[r] = Last)
           => accepted[r] = Gate /\ pressed[r] # None]_vars

(* Any change of the composition of an accepted open release withdraws the *)
(* acceptance: a move into it or out of it, a drop, a return from the      *)
(* archive. The name keeps the move, the first of them.                    *)
MoveWithdrawsAcceptance ==
    [][\A r \in Releases :
         (/\ IsOpen(r) /\ accepted[r] = Gate
          /\ {t \in Tasks : release'[t] = r} # Content(r))
           => accepted'[r] = "none"]_vars

(* The closing writes as the composition of the release what the owner     *)
(* accepted; then the release stays closed, and its composition stays as   *)
(* the closing wrote it: no return from the archive, move or second done   *)
(* changes it.                                                             *)
ClosedReleaseIsFrozen ==
    [][\A r \in Releases :
         /\ (~closed[r] /\ closed'[r])
              => pressed[r] # None /\ snapshot'[r] = pressed[r]
         /\ closed[r] => closed'[r] /\ snapshot'[r] = snapshot[r]]_vars

(* An acceptance written, a step onto the last stage and a closing need    *)
(* every task of the release done.                                         *)
UnfinishedHoldsTheRelease ==
    [][\A r \in Releases :
         (\/ accepted[r] # Gate /\ accepted'[r] = Gate
          \/ composition'[r] # composition[r]
          \/ stage[r] # Last /\ stage'[r] = Last
          \/ ~closed[r] /\ closed'[r])
           => \A t \in Content(r) : done[t]]_vars

(* A dropped task never sits in an open release, releases on or off.       *)
DroppedLeavesAnOpenRelease ==
    \A t \in Tasks : dropped[t] => ~Placed(t)

(* The return from the archive takes the task out of an open release,      *)
(* releases on or off; a closed one keeps it, and the task its number.     *)
ReopenLeavesAnOpenRelease ==
    [][\A t \in Tasks :
         ((done[t] \/ dropped[t]) /\ ~done'[t] /\ ~dropped'[t])
           => release'[t] = IF Placed(t) THEN None ELSE release[t]]_vars

(* With releases off, and on the switch itself, the releases are frozen:   *)
(* no release action changes one, no task goes into a release, and none is *)
(* taken out of one. A task may leave only by itself, as it is dropped or  *)
(* returned from the archive, and only the acceptance of the release it    *)
(* left is withdrawn.                                                      *)
LeavesByItself(t) ==
    /\ release'[t] = None
    /\ dropped'[t] # dropped[t] \/ done'[t] # done[t]

OffFreezes ==
    [][(~on \/ ~on') =>
         /\ UNCHANGED <<created, next, closed, stage, composition, snapshot,
                        mode>>
         /\ \A t \in Tasks : release'[t] # release[t] => LeavesByItself(t)
         /\ \A r \in Releases :
              accepted'[r] # accepted[r]
                => /\ accepted'[r] = "none"
                   /\ \E t \in Tasks :
                        release[t] = r /\ release'[t] # r /\ LeavesByItself(t)]_vars
=============================================================================
