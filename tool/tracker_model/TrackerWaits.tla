---------------------------- MODULE TrackerWaits ----------------------------
(***************************************************************************)
(* A task waiting on other tasks (task 135): set_task waiting of a session *)
(* and of an epic's lead, the owner's "Waits on…" and "Lift the wait" on   *)
(* the card, the wait a session lifts as the owner's setting lets it (task *)
(* 668), and the wait lifted by itself when the last task waited on        *)
(* closes. The design is the task's design.md in the tracker; the code is  *)
(* TrackerDesk.agentStatus, setStatus and wakeWaiters in                   *)
(* native/Sources/SaqlumeCore/Runtime/TrackerDesk.swift.                   *)
(*                                                                         *)
(* The stages model (TrackerStages.tla) walks one task's cycle at a time,  *)
(* and a wait needs two tasks alive at once: hence a model of its own.     *)
(* What it takes from the stages is little: a task works, is handed over   *)
(* (review), the owner speaks or returns it, and it closes; its stage is  *)
(* a number the session raises while working.                            *)
(*                                                                         *)
(* Abstractions:                                                           *)
(*  - tasks Tasks, those of the epic EpicTasks; the epic has a lead or     *)
(*    none, and the lead may act on an open task of the epic nobody holds; *)
(*  - a session's call is one step: the desk reads and writes under its    *)
(*    actor, and who holds a task across /clear is TrackerHold.tla's;      *)
(*  - the desk's record: status, holder, stage, spoke (the owner's word    *)
(*    since the handing over, as ownerApproval reads it), waits (the       *)
(*    header's waits: the tasks still waited on) and woke (the header's    *)
(*    woke: the wait ended with nobody to tell); told, the tasks whose     *)
(*    wait's end the desk told the epic's lead of in the step;             *)
(*  - liftSaid, the owner's words to lift a wait as the desk counts them,  *)
(*    by their moment after the wait's; they stand from SayLift to the next *)
(*    wait or its end. liftWord is its ghost: said while this wait lasts;  *)
(*  - the owner's words count only on review: they come there (Say), and  *)
(*    a step that leaves review forgets them, as the next handing over     *)
(*    would. It keeps the world small and changes no right;                *)
(*  - ghosts, by the design's words, which the desk never reads: word (the *)
(*    owner spoke since the handing over), awaited (the tasks the wait was *)
(*    set on, while it lasts), closedAs (how a task closed), and two of    *)
(*    the step alone: bySession (a session's wait began on the task),      *)
(*    setter (the session that set it) and lifted (the owner lifted its    *)
(*    wait). The properties read the ghosts                                *)
(*    and the statuses, holders and stages a step starts from and leaves;  *)
(*    RightWaitsGoThrough keeps its own copy of the rules (WaitRight), as  *)
(*    RightCallsGoThrough of the stages model does;                        *)
(*  - five actions of the code are left out, for they lead to no state the *)
(*    others do not (TLC's coverage found them firing into known states    *)
(*    only, and check.sh asks every action for a new one): a session's    *)
(*    done on the owner's word closes as the owner's Close does, through   *)
(*    the same wakeWaiters; the lead letting the epic go returns to a lead *)
(*    of none, where every state was walked already (Lead is the change of *)
(*    the lead); "Into the plan" of a deferred task gives an open task     *)
(*    nobody holds, as GiveUp and Lift do; the owner's look at a task      *)
(*    (tracker_seen) only takes woke away, as Take does; "Accept stage"    *)
(*    gives the task back to work as it was before its handing over.       *)
(***************************************************************************)
EXTENDS Naturals, FiniteSets, TLC

CONSTANTS
    Sessions,
    None,
    Tasks,
    EpicTasks,   \* the tasks of the epic
    Top,         \* the highest stage
    DeferPolicy  \* the owner's setting agents.defer_tasks: what a session
                 \* lifts a wait on (task 668). "itself", its own decision, or
                 \* "word", the owner's words since the wait was set; a plain
                 \* order is "word" here, for the model reads no words

ASSUME EpicTasks \subseteq Tasks
ASSUME DeferPolicy \in {"itself", "word"}

Statuses == {"open", "working", "review", "returned", "done", "dropped",
             "deferred", "waiting"}
Closed == {"done", "dropped"}
Stages == 0..Top

VARIABLES
    status, holder, lead, stage, spoke, waits, woke, told, liftSaid,
    \* Ghosts: what happened, by the design's words.
    word, awaited, closedAs, bySession, setter, lifted, liftWord, byAgent

desk == <<status, holder, lead, stage, spoke, waits, woke, told, liftSaid>>
ghosts == <<word, awaited, closedAs, bySession, setter, lifted, liftWord, byAgent>>
lifting == <<liftSaid, liftWord>>
vars == <<desk, ghosts>>

TypeOK ==
    /\ status \in [Tasks -> Statuses]
    /\ holder \in [Tasks -> Sessions \cup {None}]
    /\ lead \in Sessions \cup {None}
    /\ stage \in [Tasks -> Stages]
    /\ spoke \in [Tasks -> BOOLEAN]
    /\ waits \in [Tasks -> SUBSET Tasks]
    /\ woke \in [Tasks -> BOOLEAN]
    /\ told \in SUBSET Tasks
    /\ word \in [Tasks -> BOOLEAN]
    /\ awaited \in [Tasks -> SUBSET Tasks]
    /\ closedAs \in [Tasks -> {"none", "done", "dropped"}]
    /\ bySession \in SUBSET Tasks
    /\ setter \in Sessions \cup {None}
    /\ lifted \in SUBSET Tasks
    /\ liftSaid \in [Tasks -> BOOLEAN]
    /\ liftWord \in [Tasks -> BOOLEAN]
    /\ byAgent \in SUBSET Tasks
    \* The header has waits on a waiting task only, and never an empty one.
    /\ \A t \in Tasks : (status[t] = "waiting") = (waits[t] # {})

Init ==
    /\ status = [t \in Tasks |-> "open"]
    /\ holder = [t \in Tasks |-> None]
    /\ lead = None
    /\ stage = [t \in Tasks |-> 0]
    /\ spoke = [t \in Tasks |-> FALSE]
    /\ waits = [t \in Tasks |-> {}]
    /\ woke = [t \in Tasks |-> FALSE]
    /\ told = {}
    /\ word = [t \in Tasks |-> FALSE]
    /\ awaited = [t \in Tasks |-> {}]
    /\ closedAs = [t \in Tasks |-> "none"]
    /\ bySession = {}
    /\ setter = None
    /\ lifted = {}
    /\ liftSaid = [t \in Tasks |-> FALSE]
    /\ liftWord = [t \in Tasks |-> FALSE]
    /\ byAgent = {}

(* What lasts one step only: the desk's events and the ghosts of the step. *)
Quiet == told' = {} /\ bySession' = {} /\ setter' = None /\ lifted' = {} /\ byAgent' = {}

(* The words to lift a wait serve no other one: a wait set anew and a wait *)
(* ended leave none.                                                       *)
LiftUnsaid(t) ==
    /\ liftSaid' = [liftSaid EXCEPT ![t] = FALSE]
    /\ liftWord' = [liftWord EXCEPT ![t] = FALSE]

(* A step that leaves review forgets the owner's words there. *)
Unsaid(t) ==
    /\ spoke' = [spoke EXCEPT ![t] = FALSE]
    /\ word' = [word EXCEPT ![t] = FALSE]

----------------------------------------------------------------------------
(* What the desk reads *)

(* The tasks a list w leads to, w itself and every task a task of it waits *)
(* on, through the tasks that wait in turn, by the header's waits: the     *)
(* desk's walk of the graph.                                               *)
RECURSIVE ReachFrom(_, _)
ReachFrom(front, seen) ==
    LET next == UNION {waits[u] : u \in front} \ seen
    IN IF next = {} THEN seen ELSE ReachFrom(next, seen \cup next)
Reach(w) == ReachFrom(w, w)

(* A list of tasks to wait on: not empty, not the task itself, none        *)
(* closed, and none waits on the task, directly or through others          *)
(* (tracker_bad_wait, tracker_wait_cycle).                                 *)
WaitList(t, w) ==
    /\ w # {} /\ t \notin w
    /\ \A u \in w : status[u] \notin Closed
    /\ t \notin Reach(w)

(* Who may set a session's wait: the holder of a task at work, the holder  *)
(* of a task on review on the owner's word since the handing over, the     *)
(* epic's lead on an open task of the epic nobody holds.                   *)
AgentMayWait(s, t) ==
    \/ holder[t] = s /\ status[t] = "working"
    \/ holder[t] = s /\ status[t] = "review" /\ spoke[t]
    \/ t \in EpicTasks /\ lead = s /\ holder[t] = None /\ status[t] = "open"

(* The write that starts a wait: the holder goes, as on deferral, the      *)
(* stage stays.                                                            *)
StartWait(t, w) ==
    /\ status' = [status EXCEPT ![t] = "waiting"]
    /\ holder' = [holder EXCEPT ![t] = None]
    /\ waits' = [waits EXCEPT ![t] = w]
    /\ woke' = [woke EXCEPT ![t] = FALSE]
    /\ awaited' = [awaited EXCEPT ![t] = w]
    /\ Unsaid(t)
    /\ LiftUnsaid(t)
    /\ told' = {} /\ lifted' = {} /\ byAgent' = {}
    /\ UNCHANGED <<lead, stage, closedAs>>

(* wakeWaiters: task c closes as kind. It leaves every waits; a task whose *)
(* waits it empties is open again on its stage, and the epic's lead hears  *)
(* of it when the task is the epic's and the epic has one, else the header *)
(* gets woke. c's own wait goes with it.                                   *)
Wakes(u, c) == status[u] = "waiting" /\ waits[u] = {c}
Heard(u) == u \in EpicTasks /\ lead # None

CloseAs(c, kind) ==
    /\ status' = [u \in Tasks |->
                    IF u = c THEN kind ELSE IF Wakes(u, c) THEN "open" ELSE status[u]]
    /\ waits' = [u \in Tasks |-> IF u = c THEN {} ELSE waits[u] \ {c}]
    /\ told' = {u \in Tasks : Wakes(u, c) /\ Heard(u)}
    /\ woke' = [u \in Tasks |->
                  IF u = c THEN FALSE
                  ELSE IF Wakes(u, c) /\ ~Heard(u) THEN TRUE
                  ELSE woke[u]]
    /\ holder' = [holder EXCEPT ![c] = None]
    /\ closedAs' = [closedAs EXCEPT ![c] = kind]
    \* The ghost: a wait lasts while it lasts.
    /\ awaited' = [u \in Tasks |-> IF u = c \/ Wakes(u, c) THEN {} ELSE awaited[u]]
    /\ Unsaid(c)
    /\ liftSaid' = [u \in Tasks |-> liftSaid[u] /\ u # c /\ ~Wakes(u, c)]
    /\ liftWord' = [u \in Tasks |-> liftWord[u] /\ u # c /\ ~Wakes(u, c)]
    /\ bySession' = {} /\ setter' = None /\ lifted' = {} /\ byAgent' = {}
    /\ UNCHANGED <<lead, stage>>

----------------------------------------------------------------------------
(* Sessions *)

(* take_task: an open or returned task nobody else holds; never a waiting  *)
(* or deferred one (tracker_waiting, tracker_deferred). woke goes.         *)
Take(s, t) ==
    /\ status[t] \in {"open", "returned"} /\ holder[t] \in {None, s}
    /\ status' = [status EXCEPT ![t] = "working"]
    /\ holder' = [holder EXCEPT ![t] = s]
    /\ woke' = [woke EXCEPT ![t] = FALSE]
    /\ Quiet
    /\ UNCHANGED <<lead, stage, spoke, waits, word, awaited, closedAs, lifting>>

Lead(s) ==
    /\ lead = None
    /\ lead' = s
    /\ Quiet
    /\ UNCHANGED <<status, holder, stage, spoke, waits, woke, word, awaited, closedAs, lifting>>

(* set_stage forward: the work goes on. *)
Step(s, t) ==
    /\ holder[t] = s /\ status[t] = "working" /\ stage[t] < Top
    /\ stage' = [stage EXCEPT ![t] = @ + 1]
    /\ Quiet
    /\ UNCHANGED <<status, holder, lead, spoke, waits, woke, word, awaited, closedAs, lifting>>

(* set_task review: a new wait for the owner, with no words yet. *)
HandOver(s, t) ==
    /\ holder[t] = s /\ status[t] = "working"
    /\ status' = [status EXCEPT ![t] = "review"]
    /\ Unsaid(t)
    /\ Quiet
    /\ UNCHANGED <<holder, lead, stage, waits, woke, awaited, closedAs, lifting>>

(* set_task open: the session lets the task go. *)
GiveUp(s, t) ==
    /\ holder[t] = s /\ status[t] \in {"working", "review", "returned"}
    /\ status' = [status EXCEPT ![t] = "open"]
    /\ holder' = [holder EXCEPT ![t] = None]
    /\ Unsaid(t)
    /\ Quiet
    /\ UNCHANGED <<lead, stage, waits, woke, awaited, closedAs, lifting>>

(* set_task waiting {waits}. *)
AgentWait(s, t, w) ==
    /\ AgentMayWait(s, t) /\ WaitList(t, w)
    /\ StartWait(t, w)
    /\ bySession' = {t} /\ setter' = s

(* set_task open on a waiting task: any session lifts its wait, whoever    *)
(* set it, on what the owner's setting asks; the epic's lead hears of it   *)
(* unless it did it itself (task 668).                                     *)
AgentLift(s, t) ==
    /\ status[t] = "waiting"
    /\ DeferPolicy = "itself" \/ liftSaid[t]
    /\ status' = [status EXCEPT ![t] = "open"]
    /\ waits' = [waits EXCEPT ![t] = {}]
    /\ awaited' = [awaited EXCEPT ![t] = {}]
    /\ LiftUnsaid(t)
    /\ lifted' = {t} /\ byAgent' = {t}
    /\ told' = IF Heard(t) /\ lead # s THEN {t} ELSE {}
    /\ bySession' = {} /\ setter' = None
    /\ UNCHANGED <<holder, lead, stage, spoke, woke, word, closedAs>>

----------------------------------------------------------------------------
(* The owner *)

(* A comment or words in the holder's console, on a task on review. *)
Say(t) ==
    /\ status[t] = "review" /\ ~spoke[t]
    /\ spoke' = [spoke EXCEPT ![t] = TRUE]
    /\ word' = [word EXCEPT ![t] = TRUE]
    /\ Quiet
    /\ UNCHANGED <<status, holder, lead, stage, waits, woke, awaited, closedAs, lifting>>

(* Words to lift the wait of a task, said whether it waits or not: what    *)
(* was said before a wait lifts none set since.                            *)
SayLift(t) ==
    /\ DeferPolicy = "word"
    /\ status[t] \notin Closed \cup {"deferred"} /\ ~liftSaid[t]
    /\ liftSaid' = [liftSaid EXCEPT ![t] = TRUE]
    /\ liftWord' = [liftWord EXCEPT ![t] = status[t] = "waiting"]
    /\ Quiet
    /\ UNCHANGED <<status, holder, lead, stage, spoke, waits, woke, word, awaited, closedAs>>

(* "Return": the task on review goes back to its holder. *)
Return(t) ==
    /\ status[t] = "review"
    /\ status' = [status EXCEPT ![t] = "returned"]
    /\ Unsaid(t)
    /\ Quiet
    /\ UNCHANGED <<holder, lead, stage, waits, woke, awaited, closedAs, lifting>>

(* Done or dropped from any status: the archive takes it, nobody holds it. *)
Close(t, kind) ==
    /\ status[t] \notin Closed
    /\ CloseAs(t, kind)

(* Deferred: nobody holds it, and a wait goes with it. *)
Defer(t) ==
    /\ status[t] \notin Closed \cup {"deferred"}
    /\ status' = [status EXCEPT ![t] = "deferred"]
    /\ holder' = [holder EXCEPT ![t] = None]
    /\ waits' = [waits EXCEPT ![t] = {}]
    /\ woke' = [woke EXCEPT ![t] = FALSE]
    /\ awaited' = [awaited EXCEPT ![t] = {}]
    /\ Unsaid(t)
    /\ LiftUnsaid(t)
    /\ Quiet
    /\ UNCHANGED <<lead, stage, closedAs>>

(* "Waits on…": the owner, from any status not closed. *)
OwnerWait(t, w) ==
    /\ status[t] \notin Closed /\ WaitList(t, w)
    /\ StartWait(t, w)
    /\ bySession' = {} /\ setter' = None

(* "Lift the wait": open again on its stage. *)
Lift(t) ==
    /\ status[t] = "waiting"
    /\ status' = [status EXCEPT ![t] = "open"]
    /\ waits' = [waits EXCEPT ![t] = {}]
    /\ awaited' = [awaited EXCEPT ![t] = {}]
    /\ LiftUnsaid(t)
    /\ lifted' = {t}
    /\ told' = {} /\ bySession' = {} /\ setter' = None /\ byAgent' = {}
    /\ UNCHANGED <<holder, lead, stage, spoke, woke, word, closedAs>>

----------------------------------------------------------------------------

Next ==
    \/ \E s \in Sessions, t \in Tasks :
         Take(s, t) \/ Step(s, t) \/ HandOver(s, t) \/ GiveUp(s, t) \/ AgentLift(s, t)
    \/ \E s \in Sessions, t \in Tasks, w \in SUBSET Tasks : AgentWait(s, t, w)
    \/ \E s \in Sessions : Lead(s)
    \/ \E t \in Tasks : Say(t) \/ Return(t) \/ Defer(t) \/ Lift(t) \/ SayLift(t)
    \/ \E t \in Tasks, kind \in Closed : Close(t, kind)
    \/ \E t \in Tasks, w \in SUBSET Tasks : OwnerWait(t, w)

Spec == Init /\ [][Next]_vars

----------------------------------------------------------------------------
(* Properties *)

(* Nobody holds a waiting task: the wait lets go of the holder, and no     *)
(* session takes it.                                                       *)
WaitingHeldByNobody ==
    \A t \in Tasks : status[t] = "waiting" => holder[t] = None

(* A waiting task leaves the wait only for open (lifted by the owner, by a *)
(* session or by the close of what it waited on), a close or deferral, or a new wait:    *)
(* no session takes it to work, review or a close.                         *)
WaitingLeavesAsDesigned ==
    [][\A t \in Tasks :
         status[t] = "waiting" /\ status'[t] # "waiting" =>
           status'[t] \in {"open", "done", "dropped", "deferred"}]_vars

(* A wait ends when what it waited on has closed: a task waits while some  *)
(* task it was set on is still open.                                       *)
WaitEnds ==
    \A t \in Tasks :
        status[t] = "waiting" => \E u \in awaited[t] : closedAs[u] = "none"

(* Nor does it end before: a wait that ends into open, lifted neither by  *)
(* the owner nor by a session, ends because every task it was set on has closed.               *)
WaitEndsOnlyWhenDone ==
    [][\A t \in Tasks :
         (status[t] = "waiting" /\ status'[t] = "open" /\ t \notin lifted') =>
           \A u \in awaited[t] : closedAs'[u] # "none"]_vars

(* Where the setting asks the owner's words, a session lifts a wait only   *)
(* on words said since this wait was set.                                  *)
LiftOnlyOnOwnersWord ==
    [][\A t \in Tasks :
         (DeferPolicy = "word" /\ t \in byAgent') => liftWord[t]]_vars

(* A session's wait on a task handed over to the owner comes only on the   *)
(* owner's word since the handing over.                                    *)
WaitAtGateOnOwnersWord ==
    [][\A t \in Tasks :
         (status[t] = "review" /\ status'[t] = "waiting" /\ t \in bySession') =>
           word[t]]_vars

(* Tasks do not wait on each other in a circle: following the waits of     *)
(* waiting tasks on tasks not closed never comes back to the start.        *)
RECURSIVE Ahead(_, _)
Ahead(front, seen) ==
    LET next == UNION {{v \in awaited[u] : closedAs[v] = "none"} :
                         u \in {x \in front : status[x] = "waiting"}} \ seen
    IN IF next = {} THEN seen ELSE Ahead(next, seen \cup next)

NoWaitCycle ==
    \A t \in Tasks : status[t] = "waiting" => t \notin Ahead({t}, {})

(* A wait keeps the task's stage: from it, through it and out of it. *)
WaitKeepsStage ==
    [][\A t \in Tasks :
         (status[t] = "waiting" \/ status'[t] = "waiting") => stage'[t] = stage[t]]_vars

(* A wait that ends by itself is heard: by the epic's lead when the task   *)
(* is the epic's and the epic has one, else by the owner through woke.     *)
WakeIsHeard ==
    [][\A t \in Tasks :
         (status[t] = "waiting" /\ status'[t] = "open" /\ t \notin lifted') =>
           IF t \in EpicTasks /\ lead # None THEN t \in told' ELSE woke'[t]]_vars

(* woke stays only while the task is open and nobody holds it. *)
WokeOnlyWhileOpen ==
    \A t \in Tasks : woke[t] => status[t] = "open" /\ holder[t] = None

(* From a wait some action opens the task and touches no other: the owner  *)
(* lifts it without closing what it waits on.                              *)
WaitHasAWayOut ==
    \A t \in Tasks :
        status[t] = "waiting" =>
          ENABLED (Next /\ status'[t] = "open" /\ \A u \in Tasks \ {t} : status'[u] = status[u])

(* The design's rule for a session's wait, by the ghosts: the holder of a  *)
(* task at work, the holder of one on review after the owner's word since  *)
(* the handing over, or the lead on an open task of the epic nobody holds; *)
(* on tasks not closed, never the task itself, none that waits on it.      *)
WaitRight(s, t, w) ==
    /\ \/ holder[t] = s /\ status[t] = "working"
       \/ holder[t] = s /\ status[t] = "review" /\ word[t]
       \/ t \in EpicTasks /\ lead = s /\ holder[t] = None /\ status[t] = "open"
    /\ w # {} /\ t \notin w
    /\ \A u \in w : closedAs[u] = "none"
    /\ \A u \in w : t \notin Ahead({u}, {})

(* The desk refuses no wait the design lets a session set. *)
RightWaitsGoThrough ==
    \A s \in Sessions, t \in Tasks, w \in SUBSET Tasks :
        WaitRight(s, t, w) => ENABLED AgentWait(s, t, w)

(* Nor lets a session set one the design does not: the other way round of  *)
(* RightWaitsGoThrough, which a desk letting any session set any open task *)
(* to wait passed (the codex review of task 135, finding M5).              *)
OnlyRightWaits ==
    [][\A t \in Tasks :
         t \in bySession' => WaitRight(setter', t, awaited'[t])]_vars
=============================================================================
