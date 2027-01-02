---------------------------- MODULE TrackerOffers ----------------------------
(***************************************************************************)
(* A session's offers to the owner (task 167): a finding beyond its task   *)
(* is offered with offer_task, the owner decides it with a press (a task   *)
(* for later, fix it here, drop it), and the task does not close while an  *)
(* offer of it waits for the owner's decision, by any of its ways to       *)
(* close. A session adds a deferred task, or one in another project, only  *)
(* on the owner's word. The design is the task's design.md in the         *)
(* tracker; the code is TrackerDesk.offer, decideOffer, agentStatus,       *)
(* setStatus, acceptStage, closeTasks and agentAddTask in                  *)
(* native/Sources/SaqlumeCore/Runtime/TrackerDesk.swift.                   *)
(*                                                                         *)
(* Beside the findings a session asks the owner questions (task 267,       *)
(* ask_owner), in the same numbered slots. One to be answered ("ask")      *)
(* holds the step forward, the owner's acceptance and the session's done;  *)
(* one the owner may leave ("may") holds nothing and lapses with the       *)
(* acceptance. The owner closes a task over both: they lapse.              *)
(* A title a session proposes (task 669, set_title) is a question too      *)
(* ("title"): it holds nothing, no acceptance that leaves the task open    *)
(* takes it, and the task's close and another proposal do.                 *)
(*                                                                         *)
(* Abstractions:                                                           *)
(*  - one session A; tasks Tasks, all of the one epic; a task works at     *)
(*    stage 0 and is handed over at the last stage Top, as the stages      *)
(*    model's cycle does at its end;                                       *)
(*  - the desk's record: status, holder, live (the holder's session is    *)
(*    alive, as acceptStage asks), stage, spoke (the owner's word on the   *)
(*    task since its handing over), offers (each offer slot of a task:    *)
(*    "none" before it is made, "open", or the owner's decision "task",   *)
(*    "fix", "drop"; or a question: "ask", "may", "title", "answered",     *)
(*    "withdrawn", "lapsed"), heard (the owner said words to the session,  *)
(*    in a feed it writes or a prompt), later (the deferred tasks the session   *)
(*    added, up to a bound) and epic (the epic's status);                  *)
(*  - ghosts, which the desk never reads: unbidden (a session added a      *)
(*    deferred task with no word of the owner's), byAgent (the slot a     *)
(*    session's offer filled in the step, with who held the task) and     *)
(*    closedBy (which of the four ways closed a task: the states each way  *)
(*    leaves differ by it only, and coverage asks each for a new one);     *)
(*  - "Fix it here" and "a task for later" differ for the desk only by     *)
(*    what they write elsewhere (a note to the holder, a new task); both   *)
(*    are decisions, and the model keeps them apart only so a mutant that *)
(*    loses one is seen.                                                   *)
(***************************************************************************)
EXTENDS Naturals, FiniteSets, TLC

CONSTANTS
    Sessions,
    None,
    Tasks,
    Slots,       \* the offers a task may have in the model
    Top,         \* the last stage
    Bound        \* the most deferred tasks the session adds in the model

Statuses == {"open", "working", "review", "done", "dropped"}
Closed == {"done", "dropped"}
Decisions == {"task", "fix", "drop"}
Asked == {"ask", "may", "title"}
Ended == {"answered", "withdrawn", "lapsed"}
Stages == {0, Top}

VARIABLES
    status, holder, live, stage, spoke, offers, heard, later, epic,
    \* Ghosts.
    unbidden, byAgent, closedBy

desk == <<status, holder, live, stage, spoke, offers, heard, later, epic>>
ghosts == <<unbidden, byAgent, closedBy>>
vars == <<desk, ghosts>>

TypeOK ==
    /\ status \in [Tasks -> Statuses]
    /\ holder \in [Tasks -> Sessions \cup {None}]
    /\ live \in [Tasks -> BOOLEAN]
    /\ stage \in [Tasks -> Stages]
    /\ spoke \in [Tasks -> BOOLEAN]
    /\ offers \in [Tasks -> [Slots -> {"none", "open"} \cup Decisions \cup Asked \cup Ended]]
    /\ heard \in [Sessions -> BOOLEAN]
    /\ later \in 0..Bound
    /\ epic \in {"open", "done"}
    /\ unbidden \in BOOLEAN
    /\ byAgent \in [Tasks -> [Slots -> Sessions \cup {None}]]
    /\ closedBy \in [Tasks -> {"none", "session", "menu", "accept", "epic"}]

Init ==
    /\ status = [t \in Tasks |-> "open"]
    /\ holder = [t \in Tasks |-> None]
    /\ live = [t \in Tasks |-> FALSE]
    /\ stage = [t \in Tasks |-> 0]
    /\ spoke = [t \in Tasks |-> FALSE]
    /\ offers = [t \in Tasks |-> [o \in Slots |-> "none"]]
    /\ heard = [s \in Sessions |-> FALSE]
    /\ later = 0
    /\ epic = "open"
    /\ unbidden = FALSE
    /\ byAgent = [t \in Tasks |-> [o \in Slots |-> None]]
    /\ closedBy = [t \in Tasks |-> "none"]

(* What lasts one step only. *)
Quiet == byAgent' = [t \in Tasks |-> [o \in Slots |-> None]]

----------------------------------------------------------------------------
(* What the desk reads *)

(* The task has no offer waiting for the owner's decision: what every way *)
(* to close asks first (tracker_offers_open).                             *)
NoOpenOffers(t) == \A o \in Slots : offers[t][o] # "open"

(* No question of the task holds it: what a step forward, the owner's     *)
(* acceptance and the session's done ask (tracker_question_open).          *)
NoHoldingQuestion(t) == \A o \in Slots : offers[t][o] # "ask"

(* The slots of a task with its unanswered questions lapsed. *)
Lapsed(t) == [o \in Slots |-> IF offers[t][o] \in Asked THEN "lapsed" ELSE offers[t][o]]

(* The slots after an acceptance that leaves the task open: a proposed     *)
(* title stays.                                                            *)
Passed(t) == [o \in Slots |-> IF offers[t][o] \in {"ask", "may"} THEN "lapsed" ELSE offers[t][o]]

(* The first offer slot not yet used: the desk numbers a task's offers in *)
(* the order made.                                                         *)
FreeSlots(t) == {o \in Slots : offers[t][o] = "none"}

----------------------------------------------------------------------------
(* A session's steps *)

(* take_task: an open task, or one on review handed back to work. *)
Take(s, t) ==
    /\ epic = "open"
    /\ status[t] = "open"
    /\ status' = [status EXCEPT ![t] = "working"]
    /\ holder' = [holder EXCEPT ![t] = s]
    /\ live' = [live EXCEPT ![t] = TRUE]
    /\ UNCHANGED <<stage, spoke, offers, heard, later, epic, unbidden, closedBy>>
    /\ Quiet

(* The session works its way to the last stage. *)
Step(s, t) ==
    /\ holder[t] = s /\ status[t] = "working" /\ stage[t] # Top
    /\ NoHoldingQuestion(t)
    /\ stage' = [stage EXCEPT ![t] = Top]
    /\ UNCHANGED <<status, holder, live, spoke, offers, heard, later, epic, unbidden, closedBy>>
    /\ Quiet

(* set_task review on the last stage. *)
HandOver(s, t) ==
    /\ holder[t] = s /\ live[t] /\ status[t] = "working" /\ stage[t] = Top
    /\ status' = [status EXCEPT ![t] = "review"]
    /\ spoke' = [spoke EXCEPT ![t] = FALSE]
    /\ UNCHANGED <<holder, live, stage, offers, heard, later, epic, unbidden, closedBy>>
    /\ Quiet

(* offer_task: the session that holds the task offers a finding. *)
Offer(s, t) ==
    /\ holder[t] = s /\ live[t] /\ status[t] \in {"working", "review"}
    /\ FreeSlots(t) # {}
    /\ LET o == CHOOSE x \in FreeSlots(t) : \A y \in FreeSlots(t) : x <= y
       IN /\ offers' = [offers EXCEPT ![t][o] = "open"]
          /\ byAgent' = [u \in Tasks |-> [x \in Slots |->
                           IF u = t /\ x = o THEN s ELSE None]]
    /\ UNCHANGED <<status, holder, live, stage, spoke, heard, later, epic, unbidden, closedBy>>

(* ask_owner: the session that holds the task asks the owner, a question  *)
(* to be answered or one they may leave.                                   *)
Ask(s, t, kind) ==
    /\ holder[t] = s /\ live[t] /\ status[t] \in {"working", "review"}
    /\ FreeSlots(t) # {}
    /\ LET o == CHOOSE x \in FreeSlots(t) : \A y \in FreeSlots(t) : x <= y
       \* A title proposed takes the place of the one that waits.
       IN offers' = [offers EXCEPT ![t] =
            [x \in Slots |-> IF x = o THEN kind
                             ELSE IF kind = "title" /\ offers[t][x] = "title" THEN "lapsed"
                             ELSE offers[t][x]]]
    /\ UNCHANGED <<status, holder, live, stage, spoke, heard, later, epic, unbidden, closedBy>>
    /\ Quiet

(* set_question withdraw: the session takes its question back. *)
Withdraw(s, t, o) ==
    /\ holder[t] = s /\ live[t] /\ status[t] \in {"working", "review"}
    /\ offers[t][o] \in Asked
    /\ offers' = [offers EXCEPT ![t][o] = "withdrawn"]
    /\ UNCHANGED <<status, holder, live, stage, spoke, heard, later, epic, unbidden, closedBy>>
    /\ Quiet

(* add_task with deferred: true (or into another project): on the owner's *)
(* word to the session only (tracker_owner_word).                          *)
AddLater(s) ==
    /\ heard[s]
    /\ later < Bound
    /\ later' = later + 1
    /\ unbidden' = (unbidden \/ ~heard[s])
    /\ UNCHANGED <<status, holder, live, stage, spoke, offers, heard, epic, closedBy>>
    /\ Quiet

(* set_task done on the owner's word since the handing over: the holder,  *)
(* on the last stage, with no offer left to decide.                        *)
AgentDone(s, t) ==
    /\ holder[t] = s /\ live[t] /\ status[t] = "review" /\ stage[t] = Top
    /\ spoke[t]
    /\ NoOpenOffers(t)
    /\ NoHoldingQuestion(t)
    /\ status' = [status EXCEPT ![t] = "done"]
    /\ holder' = [holder EXCEPT ![t] = None]
    /\ live' = [live EXCEPT ![t] = FALSE]
    /\ closedBy' = [closedBy EXCEPT ![t] = "session"]
    /\ offers' = [offers EXCEPT ![t] = Lapsed(t)]
    /\ UNCHANGED <<stage, spoke, heard, later, epic, unbidden>>
    /\ Quiet

(* The holder's session ends: the task stays where it is with no live     *)
(* holder, as acceptStage then sees it.                                    *)
Die(t) ==
    /\ live[t]
    /\ live' = [live EXCEPT ![t] = FALSE]
    /\ UNCHANGED <<status, holder, stage, spoke, offers, heard, later, epic, unbidden, closedBy>>
    /\ Quiet

----------------------------------------------------------------------------
(* The owner's steps *)

(* The owner's words: on a task on review, and to the session in its      *)
(* console, which the helper hears as a prompt.                            *)
Say(t) ==
    /\ status[t] = "review"
    /\ spoke' = [spoke EXCEPT ![t] = TRUE]
    /\ UNCHANGED <<status, holder, live, stage, offers, heard, later, epic, unbidden, closedBy>>
    /\ Quiet

Tell(s) ==
    /\ ~heard[s]
    /\ heard' = [heard EXCEPT ![s] = TRUE]
    /\ UNCHANGED <<status, holder, live, stage, spoke, offers, later, epic, unbidden, closedBy>>
    /\ Quiet

(* A press under an offer: the decision is the owner's, once. *)
Decide(t, o, d) ==
    /\ offers[t][o] = "open"
    /\ offers' = [offers EXCEPT ![t][o] = d]
    /\ UNCHANGED <<status, holder, live, stage, spoke, heard, later, epic, unbidden, closedBy>>
    /\ Quiet

(* An answer under a question, pressed or typed. *)
Answer(t, o) ==
    /\ offers[t][o] \in Asked
    /\ offers' = [offers EXCEPT ![t][o] = "answered"]
    /\ UNCHANGED <<status, holder, live, stage, spoke, heard, later, epic, unbidden, closedBy>>
    /\ Quiet

(* "Done" or "Dropped" from the task's status menu: its questions lapse. *)
Close(t, kind) ==
    /\ status[t] \notin Closed
    /\ NoOpenOffers(t)
    /\ status' = [status EXCEPT ![t] = kind]
    /\ holder' = [holder EXCEPT ![t] = None]
    /\ live' = [live EXCEPT ![t] = FALSE]
    /\ closedBy' = [closedBy EXCEPT ![t] = "menu"]
    /\ offers' = [offers EXCEPT ![t] = Lapsed(t)]
    /\ UNCHANGED <<stage, spoke, heard, later, epic, unbidden>>
    /\ Quiet

(* "Accept" on the last stage: with a live holder it is the owner's word, *)
(* and the session closes the task; with none the desk closes it. Either   *)
(* way a question to be answered holds it, and one left lapses.            *)
Accept(t) ==
    /\ status[t] = "review" /\ stage[t] = Top
    /\ NoHoldingQuestion(t)
    /\ IF holder[t] # None /\ live[t]
         THEN /\ offers' = [offers EXCEPT ![t] = Passed(t)]
              /\ spoke' = [spoke EXCEPT ![t] = TRUE]
              /\ UNCHANGED <<status, holder, live, closedBy>>
         ELSE /\ NoOpenOffers(t)
              /\ offers' = [offers EXCEPT ![t] = Lapsed(t)]
              /\ status' = [status EXCEPT ![t] = "done"]
              /\ holder' = [holder EXCEPT ![t] = None]
              /\ live' = [live EXCEPT ![t] = FALSE]
              /\ closedBy' = [closedBy EXCEPT ![t] = "accept"]
              /\ UNCHANGED spoke
    /\ UNCHANGED <<stage, heard, later, epic, unbidden>>
    /\ Quiet

(* The owner closes the epic: its tasks on review close with it, the      *)
(* others must have closed already (tracker_epic_not_finished), and none  *)
(* of those on review has an offer to decide.                             *)
CloseEpic ==
    /\ epic = "open"
    /\ \A t \in Tasks : status[t] \in Closed \cup {"review"}
    /\ \A t \in Tasks : status[t] = "review" => NoOpenOffers(t)
    /\ epic' = "done"
    /\ status' = [t \in Tasks |-> IF status[t] = "review" THEN "done" ELSE status[t]]
    /\ holder' = [t \in Tasks |-> IF status[t] = "review" THEN None ELSE holder[t]]
    /\ live' = [t \in Tasks |-> IF status[t] = "review" THEN FALSE ELSE live[t]]
    /\ closedBy' = [t \in Tasks |-> IF status[t] = "review" THEN "epic" ELSE closedBy[t]]
    /\ offers' = [t \in Tasks |-> IF status[t] = "review" THEN Lapsed(t) ELSE offers[t]]
    /\ UNCHANGED <<stage, spoke, heard, later, unbidden>>
    /\ Quiet

Next ==
    \/ \E s \in Sessions, t \in Tasks :
         Take(s, t) \/ Step(s, t) \/ HandOver(s, t) \/ Offer(s, t) \/ AgentDone(s, t)
    \/ \E s \in Sessions, t \in Tasks, kind \in Asked : Ask(s, t, kind)
    \/ \E s \in Sessions, t \in Tasks, o \in Slots : Withdraw(s, t, o)
    \/ \E t \in Tasks, o \in Slots : Answer(t, o)
    \/ \E s \in Sessions : AddLater(s) \/ Tell(s)
    \/ \E t \in Tasks : Say(t) \/ Accept(t) \/ Die(t)
    \/ \E t \in Tasks, o \in Slots, d \in Decisions : Decide(t, o, d)
    \/ \E t \in Tasks, kind \in Closed : Close(t, kind)
    \/ CloseEpic

Spec == Init /\ [][Next]_vars

----------------------------------------------------------------------------
(* Properties *)

(* A closed task holds no offer waiting for the owner: whichever way it   *)
(* closed, every offer of it was decided first.                            *)
ClosedHoldsNoOpenOffer ==
    \A t \in Tasks : status[t] \in Closed => \A o \in Slots : offers[t][o] # "open"

(* Nor does it hold a question still asked. *)
ClosedAsksNothing ==
    \A t \in Tasks : status[t] \in Closed => \A o \in Slots : offers[t][o] \notin Asked

(* A question to be answered holds the stage: no step, no acceptance and   *)
(* no done of the session goes past it.                                    *)
QuestionHoldsTheStage ==
    [][\A t \in Tasks :
         (\E o \in Slots : offers[t][o] = "ask") =>
           /\ stage'[t] = stage[t]
           /\ closedBy'[t] = closedBy[t] \/ closedBy'[t] \in {"menu", "epic"}]_vars

(* A proposed title goes with the task's close, an answer, a withdrawal or *)
(* another proposal, never with an acceptance that leaves the task open.   *)
TitleOutlivesAcceptance ==
    [][\A t \in Tasks, o \in Slots :
         (offers[t][o] = "title" /\ spoke'[t] # spoke[t] /\ status'[t] = status[t])
           => offers'[t][o] = "title"]_vars

(* One title at most waits on a task. *)
OneTitleWaits ==
    \A t \in Tasks : Cardinality({o \in Slots : offers[t][o] = "title"}) <= 1

(* A question that ended stays as it ended. *)
QuestionEndStands ==
    [][\A t \in Tasks, o \in Slots :
         offers[t][o] \in Ended => offers'[t][o] = offers[t][o]]_vars

(* An offer once made is never lost: it stays open or decided. *)
OfferNeverLost ==
    [][\A t \in Tasks, o \in Slots :
         offers[t][o] # "none" => offers'[t][o] # "none"]_vars

(* The owner's decision stands: nothing changes it afterwards. *)
DecisionStands ==
    [][\A t \in Tasks, o \in Slots :
         offers[t][o] \in Decisions => offers'[t][o] = offers[t][o]]_vars

(* Only the owner decides: an offer leaves "open" by a step of no session's *)
(* offer, and an offer a session makes comes in open.                      *)
OfferComesOpen ==
    [][\A t \in Tasks, o \in Slots :
         byAgent'[t][o] # None => offers'[t][o] = "open"]_vars

(* Only the session holding a live task offers on it. *)
OfferByTheHolder ==
    [][\A t \in Tasks, o \in Slots :
         byAgent'[t][o] # None =>
           holder[t] = byAgent'[t][o] /\ live[t] /\ status[t] \in {"working", "review"}]_vars

(* A session adds no deferred task without the owner's word. *)
LaterOnlyOnOwnersWord == ~unbidden

(* The desk refuses no close the design allows: a task on review at the   *)
(* last stage with every offer decided, the owner's word given and its    *)
(* session alive, may be closed by that session.                           *)
RightClosesGoThrough ==
    \A s \in Sessions, t \in Tasks :
        (holder[t] = s /\ live[t] /\ status[t] = "review" /\ stage[t] = Top
           /\ spoke[t] /\ NoOpenOffers(t) /\ NoHoldingQuestion(t)) => ENABLED AgentDone(s, t)

(* Every open offer can be decided: a task is never stuck. *)
OfferHasAWayOut ==
    \A t \in Tasks, o \in Slots :
        /\ offers[t][o] = "open" => \A d \in Decisions : ENABLED Decide(t, o, d)
        /\ offers[t][o] \in Asked => ENABLED Answer(t, o)
=============================================================================
