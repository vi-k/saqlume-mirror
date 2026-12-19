------------------------- MODULE TrackerStageLimits -------------------------
(***************************************************************************)
(* The limits of a stage (task 72): its rounds and its time. The design is *)
(* docs/records/2026-12-07-stage-limits-design.md; the desk is             *)
(* TrackerDesk.agentStage, agentStatus (set_task review with reason),      *)
(* answerStop, returnToStage and stageClock in                             *)
(* native/Sources/SaqlumeCore/Runtime/TrackerDesk.swift, the counts        *)
(* TrackerStageLimits in Domain/TrackerStageLimits.swift.                  *)
(*                                                                         *)
(* The modes, the holders and the epic are TrackerStages.tla; this model  *)
(* has one task, held by one session. The gates of Gates (none, or the     *)
(* trial before Limited) meet the stops here (task 231): the owner's       *)
(* acceptance of the gate the task stands on and their "continue" are two  *)
(* words, each said once, in either order. The acceptance outlives a stop  *)
(* of the stage ahead (kept, the header's accepted), and answers a stop of *)
(* the gate's own, the session's call on it or its time (acceptWord).      *)
(*                                                                         *)
(* Abstractions:                                                           *)
(*  - the cycle Cycle; the stage Limited has a limit of Rounds rounds and  *)
(*    a time limit; the others have none, so only Limited's count is kept  *)
(*    (rounds, extra: the rounds the owner added);                         *)
(*  - there is no clock: spent says the stage's time, with what the owner  *)
(*    added, is used up. The clock's tick (Tick) may use it up whenever    *)
(*    the session works on Limited; the desk then stops the task for time  *)
(*    (the tick's flushClock, or agentStage meeting it first);             *)
(*  - the owner's last entry in the feed since the stop says "continue"   *)
(*    by its form or not (said, a ghost); the desk reads it itself (word,  *)
(*    TrackerAcceptance.continues, task 170), and the session's set_stage  *)
(*    then goes on as after "One more round" (task 288); a later entry,    *)
(*    or their Stop, takes it away;                                        *)
(*  - halted is the owner's Stop on a stop for time, or the session's     *)
(*    call after it, which the desk reads from the feed                    *)
(*    (TrackerDesk.heldForOwner): it holds the task let go (open) and      *)
(*    taken again too;                                                     *)
(*  - set_stage is one step: the session, the only holder, reads and the   *)
(*    desk writes or refuses with nothing written (a refusal is a stutter);*)
(*    a round refused past the limit writes the stop and is refused;       *)
(*  - the owner presses on the stop the desk shows; a stale press is the   *)
(*    desk's tests' (TrackerStageLimitDeskTests), not this model's;        *)
(*  - the ghosts begun and granted keep the design's count of rounds by    *)
(*    their own copy of its words: a round begins when a step of the       *)
(*    session lands on Limited; the owner grants Rounds, one more on "One  *)
(*    more round" of a stop that is not for time and on "continue" at a    *)
(*    stop for rounds (task 288), and counts anew on "Anew" and on a       *)
(*    Return to Limited or before it. The                                  *)
(*    desk's own count (rounds, extra) only RoundsWithinLimit reads.       *)
(*                                                                         *)
(* Findings (task 269): with Findings, Limited asks a result of each round *)
(* of review (`findings`); reviewed counts the results handed            *)
(* (post_review), and a round is open while fewer are handed than begun.   *)
(* An open round holds the step forward from Limited, goes on when the     *)
(* session steps onto Limited, and a step onto Limited from another stage  *)
(* past the limit begins none. post_review hands the open round, or begins *)
(* and closes the next on a forgotten step within the limit; the stop's    *)
(* "continue" before it is the desk's tests' (TrackerReviewRoundsDeskTests),*)
(* so here a forgotten step needs no stop. no_round cancels the open       *)
(* round. Without Findings reviewed is never read and the model is task    *)
(* 72's. The design is task 269's design.md, part 2.                      *)
(*                                                                         *)
(* A grave fix (task 332): a result may have a critical or important       *)
(* defect fixed in the task (grave, TrackerFormat.uncheckedFix); while no  *)
(* round after it is clean of such, the step forward from Limited is       *)
(* refused (fixUnreviewed), but on the owner's words that accept Limited,  *)
(* no gate here (letGo, since the result; letNow, since the stop too,      *)
(* which those answer as well). With no round left the owner's go on at    *)
(* the session's call gives one past the limit (GoOnGives,                 *)
(* TrackerDesk.given): not at the time run out, which gives the time       *)
(* alone, nor in words said before that result (knows), after which the    *)
(* next step onto Limited stops it for rounds. A result corrected, later   *)
(* stages after it, Limited itself a gate and the refusal of a handing     *)
(* over or of a close are the desk's tests'.                               *)
(*                                                                         *)
(* A grave defect found after the last round (task 407): no result names  *)
(* it, but the task went on past Limited since its last result and came    *)
(* back (back, TrackerDesk.cameBack); the owner's go on at the session's   *)
(* call gives the round as for a grave fix. Their words said before it    *)
(* count, for no result is there to come after.                            *)
(***************************************************************************)
EXTENDS Naturals, Sequences, FiniteSets

CONSTANTS
    Cycle,      \* the stages, in order
    Gates,      \* the gates before the last stage that the owner accepts
    Limited,    \* the stage with limits
    Rounds,     \* its limit of rounds
    MostExtra,  \* how many rounds the owner adds at most: the world's bound
    Findings    \* Limited asks a result of each round (task 269)

Keys == {Cycle[n] : n \in 1..Len(Cycle)}
Idx(k) == CHOOSE n \in 1..Len(Cycle) : Cycle[n] = k
After(k) == IF Idx(k) < Len(Cycle) THEN Cycle[Idx(k) + 1] ELSE k

ASSUME Limited \in Keys /\ Rounds \in 1..3 /\ MostExtra \in 0..2 /\ Findings \in BOOLEAN
ASSUME Gates \subseteq Keys /\ Limited \notin Gates /\ Cycle[Len(Cycle)] \notin Gates

Reasons == {"none", "rounds", "time", "stuck"}

VARIABLES
    stage,      \* the task's stage
    status,     \* working, review (it waits for the owner), open (let go) or returned
    over,       \* why the task stopped, "none" when it did not
    overStage,  \* the stage it stopped at
    rounds,     \* the rounds counted on Limited
    reviewed,   \* the results of its rounds handed (task 269)
    grave,      \* the last result has a grave defect fixed, no round after it clean (task 332)
    letGo,      \* the owner's words since that result accept Limited
    letNow,     \* they do since the stop too
    knows,      \* their "continue" since the stop came after that result
    back,       \* the task went on past Limited since its last result (task 407)
    extra,      \* the rounds the owner added on Limited
    spent,      \* the time of Limited is used up
    word,       \* the desk reads "continue" in the owner's last entry since the stop
    said,       \* ghost: the owner's last entry since the stop says "continue"
    halted,     \* the owner pressed Stop on the stop for time, or the session called
    begun,      \* ghost: rounds of Limited begun since the owner's count
    granted,    \* ghost: rounds of Limited the owner allows
    acted,      \* ghost: the last action, for the properties on a step
    kept,       \* the gate the task stands on is accepted in the header
    acceptWord, \* the owner's words accept that gate: since the handing over, the stop or the call Continue answered
    resumedAt   \* the owner's Continue answered the call at the gate the task works on

(* The grave fix no round has checked and the owner's word on it.          *)
fix == <<grave, letGo, letNow, knows, back>>

vars == <<stage, status, over, overStage, rounds, reviewed, extra, spent, word, said, halted, begun, granted,
          acted, kept, acceptWord, resumedAt, grave, letGo, letNow, knows, back>>

(* Whether the gate the task stands on is the owner's accepted. *)
Accepted == kept \/ acceptWord

(* A round of Limited whose result is not handed (task 269). *)
Open == Findings /\ rounds > reviewed

(* What the owner's go on gives at the stop (TrackerDesk.given, task 332):  *)
(* a round past the limit at the session's call on Limited, whose grave     *)
(* fix waits for a round while none is left, when they know of the fix,    *)
(* or the task came back onto it (task 407); else what the stop asks. A    *)
(* press comes after the result always.                                     *)
Gives(knowing) ==
    IF over = "stuck" /\ overStage = Limited /\ stage = Limited /\ (IF grave THEN knowing ELSE back) /\ ~Open
       /\ rounds + 1 > Rounds + extra
    THEN "rounds" ELSE over
GoOnGives == Gives(knows)
PressGives == Gives(TRUE)

TypeOK ==
    /\ stage \in Keys
    /\ status \in {"working", "review", "open", "returned"}
    /\ over \in Reasons
    /\ overStage \in Keys
    /\ rounds \in 0..(Rounds + MostExtra)
    /\ reviewed \in 0..(Rounds + MostExtra)
    /\ extra \in 0..MostExtra
    /\ spent \in BOOLEAN
    /\ word \in BOOLEAN
    /\ said \in BOOLEAN
    /\ halted \in BOOLEAN
    /\ begun \in Nat
    /\ granted \in Nat
    /\ grave \in BOOLEAN
    /\ letGo \in BOOLEAN
    /\ letNow \in BOOLEAN
    /\ knows \in BOOLEAN
    /\ back \in BOOLEAN
    /\ acted \in {"init", "step", "held", "owed", "unchecked", "stop", "call", "release", "take", "tick",
                  "say", "halt", "more", "anew", "return", "hand", "accept", "post", "noround"}
    /\ kept \in BOOLEAN
    /\ acceptWord \in BOOLEAN
    /\ resumedAt \in BOOLEAN

Init ==
    /\ stage = Cycle[1]
    /\ status = "working"
    /\ over = "none"
    /\ overStage = Cycle[1]
    /\ rounds = 0
    /\ reviewed = 0
    /\ extra = 0
    /\ spent = FALSE
    /\ word = FALSE
    /\ said = FALSE
    /\ halted = FALSE
    /\ begun = 0
    /\ granted = Rounds
    /\ acted = "init"
    /\ kept = FALSE
    /\ acceptWord = FALSE
    /\ resumedAt = FALSE
    /\ grave = FALSE
    /\ letGo = FALSE
    /\ letNow = FALSE
    /\ knows = FALSE
    /\ back = FALSE

(* The count after the owner's "Anew" (TrackerStageLimits.anew):            *)
(* the round the session is in stays one; a round the limit refused was never  *)
(* begun.                                                                      *)
Anew(reason) == IF reason = "rounds" THEN 0 ELSE 1

(* With Findings the round the session is in is the open one, whatever    *)
(* stopped the stage: open stays one begun and none handed, closed is      *)
(* nothing begun (task 269).                                               *)
AnewOf(reason) == IF Findings THEN (IF Open THEN 1 ELSE 0) ELSE Anew(reason)

(***************************************************************************)
(* The session                                                             *)
(***************************************************************************)

(* set_stage k (TrackerDesk.agentStage). A stop the owner has not answered *)
(* holds every step while the task waits for them or they pressed Stop,    *)
(* and a new round of the stage whose time ran out; the owner's "continue" *)
(* the desk reads gives the stopped stage what their "One more round"    *)
(* gives (task 288: a round and half an hour past rounds, half an hour     *)
(* past time, nothing at the session's call) and lets the step go; the     *)
(* step back onto the stage the task stands on, answering the call, goes   *)
(* on with the work and begins no round. A                                 *)
(* new round                                                               *)
(* of Limited whose time is used up stops the task for time, a step back   *)
(* onto it from another stage too (the codex review of task 72, finding    *)
(* 2), and after the session's own call; the owner's word for another    *)
(* stage gives that stage what it gives, not this one (the codex review   *)
(* of task 72, round 2). One past the limit stops it for rounds; both are *)
(* refused. A step on from Limited whose time ran out ends that stop.     *)
Step(k) ==
    /\ status \in {"working", "review"}
    /\ k \in Keys
    /\ LET forward == stage \in Gates /\ Idx(k) > Idx(stage)
           \* A stop of the gate's own, answered by its acceptance (task 231).
           ownStop == over \in {"stuck", "time"} /\ overStage = stage /\ stage \in Gates
           answered == ownStop /\ forward /\ acceptWord /\ status = "review"
           \* Task 332: the step past a grave fix no round has checked, and
           \* the owner's word that lets it go, which answers the stop too.
           past == Findings /\ grave /\ stage = Limited /\ Idx(k) > Idx(stage)
           freed == past /\ letNow /\ over # "none" /\ overStage = stage
           resume == over # "none" /\ word /\ ~answered /\ ~freed
           held == over # "none" /\ ~word /\ ~answered /\ ~freed
                   /\ (status = "review" \/ halted \/ (over = "time" /\ k = overStage))
           counted == resume /\ overStage = Limited
           \* The owner's word as their More (task 288): the count stays.
           r0 == rounds
           v0 == reviewed
           x0 == IF counted /\ GoOnGives = "rounds" THEN extra + 1 ELSE extra
           s0 == IF counted /\ GoOnGives # "stuck" THEN FALSE ELSE spent
           o0 == IF resume \/ answered \/ freed THEN "none" ELSE over
           \* Their word at the session's call, the step back onto the stage
           \* it stands on: work goes on, no round (task 288, finding 3 of
           \* the review of its design); the clock holds it to the time.
           \* Where the word gave the round a grave fix needs, it begins it.
           resumes == resume /\ GoOnGives = "stuck" /\ k = stage /\ k = overStage
           \* The time of another stage, a gate's, stops no stage but its own:
           \* the step onto Limited still meets its time (TrackerDesk.agentStage).
           timeOut == (o0 \in {"none", "stuck"} \/ overStage # k) /\ k = Limited /\ s0 /\ ~resumes
           \* The gate is the owner's: their acceptance, kept or in their
           \* words read on review or after their Continue at it.
           accepted == kept \/ (acceptWord /\ (status = "review" \/ resumedAt))
           gateHeld == forward /\ ~accepted
           pastLimit == k = Limited /\ r0 + 1 > Rounds + x0
           \* Task 269: the open round after the owner's word, if any.
           open0 == Findings /\ r0 > v0
           owed == open0 /\ stage = Limited /\ k # Limited /\ Idx(k) > Idx(stage)
           goesOn == k = Limited /\ open0
           beginsNone == Findings /\ k = Limited /\ stage # Limited /\ pastLimit
           begins == k = Limited /\ ~goesOn /\ ~beginsNone /\ ~resumes
       IN
       IF held
       THEN /\ acted' = "held"
            \* The acceptance said since a stop of the stage ahead is written
            \* for the owner's "continue" alone (task 231).
            /\ kept' = (kept \/ (forward /\ ~ownStop /\ acceptWord))
            /\ UNCHANGED <<stage, status, over, overStage, rounds, reviewed, extra, spent, word, said, halted,
                           begun, granted, acceptWord, resumedAt, fix>>
       ELSE IF ~timeOut /\ gateHeld
       THEN /\ acted' = "held"
            /\ UNCHANGED <<stage, status, over, overStage, rounds, reviewed, extra, spent, word, said, halted,
                           begun, granted, kept, acceptWord, resumedAt, fix>>
       ELSE IF owed
       THEN /\ acted' = "owed"
            /\ UNCHANGED <<stage, status, over, overStage, rounds, reviewed, extra, spent, word, said, halted,
                           begun, granted, kept, acceptWord, resumedAt, fix>>
       ELSE IF past /\ ~letGo
       THEN /\ acted' = "unchecked"
            /\ UNCHANGED <<stage, status, over, overStage, rounds, reviewed, extra, spent, word, said, halted,
                           begun, granted, kept, acceptWord, resumedAt, fix>>
       ELSE
         /\ halted' = FALSE
         \* The ghosts: "continue" grants one round past a limit of rounds.
         \* So does it where a grave fix waits for a round and none is left.
         /\ granted' = IF counted /\ GoOnGives = "rounds" THEN granted + 1 ELSE granted
         /\ IF timeOut
            THEN /\ over' = "time"
                 /\ overStage' = Limited
                 /\ word' = FALSE
                 /\ said' = FALSE
                 /\ acted' = "stop"
                 \* The gate the step leaves stays accepted (task 231).
                 /\ kept' = (forward /\ accepted)
                 /\ acceptWord' = FALSE
                 /\ resumedAt' = FALSE
                 /\ letNow' = FALSE
                 /\ knows' = FALSE
                 /\ UNCHANGED <<stage, status, rounds, reviewed, extra, spent, begun, grave, letGo, back>>
            ELSE IF pastLimit /\ begins
            THEN /\ status' = "review"
                 /\ over' = "rounds"
                 /\ overStage' = Limited
                 /\ rounds' = r0
                 /\ reviewed' = v0
                 /\ extra' = x0
                 /\ spent' = s0
                 /\ word' = FALSE
                 /\ said' = FALSE
                 /\ acted' = "stop"
                 /\ begun' = begun
                 /\ kept' = (accepted /\ forward)
                 /\ acceptWord' = FALSE
                 /\ resumedAt' = FALSE
                 /\ letNow' = FALSE
                 /\ knows' = FALSE
                 /\ UNCHANGED <<stage, grave, letGo, back>>
            ELSE /\ stage' = k
                 /\ status' = "working"
                 /\ rounds' = IF begins THEN r0 + 1 ELSE r0
                 /\ reviewed' = v0
                 /\ extra' = x0
                 /\ spent' = s0
                 /\ over' = IF o0 = "time" /\ stage = overStage /\ k # overStage /\ Idx(k) > Idx(stage)
                            THEN "none" ELSE o0
                 /\ overStage' = overStage
                 /\ word' = IF resume THEN FALSE ELSE word
                 /\ said' = IF resume THEN FALSE ELSE said
                 /\ acted' = "step"
                 /\ begun' = begun + (IF begins THEN 1 ELSE 0)
                 \* An acceptance belongs to the stage it accepts.
                 /\ kept' = (k = stage /\ kept)
                 /\ acceptWord' = (k = stage /\ acceptWord)
                 /\ resumedAt' = (k = stage /\ resumedAt)
                 \* Let go on the owner's word, the result asks no round more.
                 /\ grave' = (grave /\ ~past)
                 /\ letGo' = (letGo /\ ~past)
                 /\ letNow' = (letNow /\ ~past)
                 /\ knows' = (knows /\ word')
                 \* A step past Limited after a result of it (task 407).
                 /\ back' = (back \/ (reviewed > 0 /\ Idx(stage) <= Idx(Limited) /\ Idx(k) > Idx(Limited)))

(* set_task review with a reason: the session calls the owner on any stage *)
(* (TrackerDesk.agentStatus, task 72). A stop the owner has not answered   *)
(* stays the stop, their Stop with it (the codex review of task 72, round  *)
(* 2); the call on a stop for time waits for their word as their Stop      *)
(* does (round 3).                                                         *)
Call ==
    /\ status = "working"
    /\ status' = "review"
    /\ over' = IF over = "none" THEN "stuck" ELSE over
    /\ overStage' = IF over = "none" THEN stage ELSE overStage
    /\ halted' = (halted \/ over = "time")
    /\ word' = FALSE
    /\ said' = FALSE
    /\ acted' = "call"
    \* A new wait: an acceptance pressed or said before it no longer counts.
    /\ kept' = FALSE
    /\ acceptWord' = FALSE
    /\ resumedAt' = FALSE
    /\ letNow' = FALSE
    /\ knows' = FALSE
    /\ UNCHANGED <<stage, rounds, reviewed, extra, spent, begun, granted, grave, letGo, back>>

(* set_task review with no reason at a gate (task 231): a new wait, as the  *)
(* call is; it ends the session's own call, and a stop at a limit stays.    *)
HandOver ==
    /\ status \in {"working", "review"}
    /\ stage \in Gates
    /\ status' = "review"
    /\ over' = IF over = "stuck" THEN "none" ELSE over
    /\ halted' = (halted \/ over = "time")
    /\ word' = FALSE
    /\ said' = FALSE
    /\ kept' = FALSE
    /\ acceptWord' = FALSE
    /\ resumedAt' = FALSE
    /\ acted' = "hand"
    /\ letNow' = FALSE
    /\ knows' = FALSE
    /\ UNCHANGED <<stage, overStage, rounds, reviewed, extra, spent, begun, granted, grave, letGo, back>>

(* set_task open: the session lets the task go; a stop stays. *)
Release ==
    /\ status \in {"working", "review"}
    /\ status' = "open"
    /\ acted' = "release"
    \* Let go, the header's acceptance goes with the wait.
    /\ kept' = FALSE
    /\ resumedAt' = FALSE
    /\ UNCHANGED <<stage, over, overStage, rounds, reviewed, extra, spent, word, said, halted, begun, granted,
                   acceptWord, fix>>

(* take_task of a task let go or returned. A task let go while it waited  *)
(* for the owner waits on, now held: a stop for rounds or a call, or one   *)
(* for time they pressed Stop on (the codex review of task 72, round 2).   *)
Take ==
    /\ status \in {"open", "returned"}
    /\ status' = IF over # "none" /\ (over # "time" \/ halted) THEN "review" ELSE "working"
    /\ acted' = "take"
    /\ resumedAt' = FALSE
    /\ UNCHANGED <<stage, over, overStage, rounds, reviewed, extra, spent, word, said, halted, begun, granted,
                   kept, acceptWord, fix>>

(* post_review {round: n} (task 269): the result of the open round closes *)
(* it, at work or handed over, on any stage; with none open the next      *)
(* round's is a forgotten step onto Limited, begun and closed at once      *)
(* within the limit; past it, or n another number, it is refused with     *)
(* nothing written. The acceptance of a gate is not its to change. The     *)
(* result has a grave defect fixed here (g) or not; the owner's word let   *)
(* go the result before it, not this one (task 332).                      *)
PostReview(n, g) ==
    /\ Findings
    /\ status \in {"working", "review"}
    /\ grave' = g
    /\ letGo' = FALSE
    /\ letNow' = FALSE
    \* "continue" said before a grave result was not said of it.
    /\ knows' = (knows /\ ~g)
    \* The task is on Limited since this result.
    /\ back' = FALSE
    /\ \/ /\ Open
          /\ n = rounds
          /\ reviewed' = rounds
          /\ UNCHANGED <<rounds, begun>>
       \/ /\ ~Open
          /\ stage = Limited
          /\ over = "none"
          /\ n = rounds + 1
          /\ n <= Rounds + extra
          /\ rounds' = n
          /\ reviewed' = n
          /\ begun' = begun + 1
    /\ acted' = "post"
    /\ UNCHANGED <<stage, status, over, overStage, extra, spent, word, said, halted, granted, kept, acceptWord,
                   resumedAt>>

(* post_review with no_round: the open round was not one, and is undone;  *)
(* it checks no fix.                                                      *)
NoRound ==
    /\ Open
    \* The bound of the world: the "continue" said already may give a round.
    /\ ((IF grave THEN knows ELSE back) /\ word /\ overStage = Limited) => extra < MostExtra
    /\ status \in {"working", "review"}
    /\ rounds' = reviewed
    /\ begun' = IF begun > 0 THEN begun - 1 ELSE 0
    /\ acted' = "noround"
    /\ UNCHANGED <<stage, status, over, overStage, reviewed, extra, spent, word, said, halted, granted, kept,
                   acceptWord, resumedAt, fix>>

(***************************************************************************)
(* The clock                                                               *)
(***************************************************************************)

(* The time of Limited runs out while the session works on it with no stop *)
(* (TrackerDesk.flushClock): the task stays at work and stops for time.    *)
Tick ==
    /\ status = "working"
    /\ stage = Limited
    /\ over = "none"
    /\ spent' = TRUE
    /\ over' = "time"
    /\ overStage' = Limited
    /\ word' = FALSE
    /\ said' = FALSE
    /\ halted' = FALSE
    /\ acted' = "tick"
    /\ letNow' = FALSE
    /\ knows' = FALSE
    /\ UNCHANGED <<stage, status, rounds, reviewed, extra, begun, granted, kept, acceptWord, resumedAt, grave,
                   letGo, back>>

(* The time of a gate the session works at runs out (a gate's own limit,  *)
(* the first review of task 231, finding 12): the task stays at work and   *)
(* stops for time there, a stop its acceptance answers. The owner's        *)
(* Continue before it answered another stop: their words since it no      *)
(* longer accept (TrackerDesk.resumedOnGate holds with no stop only).      *)
GateTick ==
    /\ status = "working"
    /\ stage \in Gates
    /\ over = "none"
    /\ over' = "time"
    /\ overStage' = stage
    /\ word' = FALSE
    /\ said' = FALSE
    /\ halted' = FALSE
    /\ resumedAt' = FALSE
    /\ acted' = "tick"
    /\ acceptWord' = FALSE
    /\ letNow' = FALSE
    /\ knows' = FALSE
    /\ UNCHANGED <<stage, status, rounds, reviewed, extra, spent, begun, granted, kept, grave, letGo, back>>

(***************************************************************************)
(* The owner                                                               *)
(***************************************************************************)

(* An entry in the task's feed since the stop: it says "continue" by its   *)
(* form (acc) or not, and the last ones decide (tasks 170 and 231): an     *)
(* entry that neither goes on nor accepts takes back "continue" and the    *)
(* acceptance in words before it.                                          *)
Say(acc) ==
    /\ acc => over # "none"
    \* The bound of the world, as More's: the word gives a round too.
    /\ (acc /\ PressGives = "rounds" /\ overStage = Limited) => extra < MostExtra
    /\ over # "none" \/ acceptWord \/ letGo
    /\ said' = acc
    /\ word' = acc
    /\ acceptWord' = (acc /\ acceptWord)
    /\ letGo' = (acc /\ letGo)
    /\ letNow' = (acc /\ letNow)
    /\ knows' = acc
    /\ <<said', word', acceptWord', letGo', knows'>> # <<said, word, acceptWord, letGo, knows>>
    /\ acted' = "say"
    /\ UNCHANGED <<stage, status, over, overStage, rounds, reviewed, extra, spent, halted, begun, granted, kept,
                   resumedAt, grave, back>>

(* An entry that accepts the gate the task stands on, handed over or let   *)
(* go on at it after the session's call (task 231): beside "continue" it   *)
(* takes nothing back, in either order.                                    *)
SayAccept ==
    /\ stage \in Gates
    /\ status = "review" \/ resumedAt
    /\ ~acceptWord
    /\ acceptWord' = TRUE
    /\ letGo' = FALSE
    /\ letNow' = FALSE
    /\ acted' = "say"
    /\ UNCHANGED <<stage, status, over, overStage, rounds, reviewed, extra, spent, word, said, halted, begun,
                   granted, kept, resumedAt, grave, knows, back>>

(* An entry that accepts Limited, on which a grave fix waits for a round   *)
(* (task 332): the owner lets the task go with it unchecked. Beside        *)
(* "continue" it takes nothing back.                                       *)
SayLetGo ==
    /\ grave
    /\ stage = Limited
    /\ status \in {"working", "review"}
    /\ ~letNow
    /\ letGo' = TRUE
    /\ letNow' = TRUE
    /\ acted' = "say"
    /\ UNCHANGED <<stage, status, over, overStage, rounds, reviewed, extra, spent, word, said, halted, begun,
                   granted, kept, acceptWord, resumedAt, grave, knows, back>>

(* "Accept stage" at a gate the task waits at with no stop, or with one of *)
(* the gate's own (the window's «Accept stage» beside «Continue», task      *)
(* 231): the task goes on working, the stop gone.                           *)
AcceptPress ==
    /\ stage \in Gates
    /\ status = "review"
    /\ over = "none" \/ (over \in {"stuck", "time"} /\ overStage = stage)
    /\ kept' = TRUE
    /\ status' = "working"
    /\ over' = "none"
    /\ word' = FALSE
    /\ said' = FALSE
    /\ halted' = FALSE
    /\ acted' = "accept"
    /\ UNCHANGED <<stage, overStage, rounds, reviewed, extra, spent, begun, granted, acceptWord, resumedAt, fix>>

(* "Stop", for a stop for time the session still works on: the owner's    *)
(* later word, a "continue" before it no longer counts.                   *)
Halt ==
    /\ over = "time"
    /\ status = "working"
    /\ status' = "review"
    /\ halted' = TRUE
    /\ word' = FALSE
    /\ said' = FALSE
    /\ acceptWord' = FALSE
    /\ acted' = "halt"
    /\ letNow' = FALSE
    /\ knows' = FALSE
    /\ UNCHANGED <<stage, over, overStage, rounds, reviewed, extra, spent, begun, granted, kept, resumedAt, grave,
                   letGo, back>>

(* "Continue › One more round" (TrackerStageLimits.oneMore): a round more  *)
(* past a stop that is not for time, and half an hour; a call of the       *)
(* session goes on with its count as it is.                                *)
More ==
    /\ over # "none"
    /\ status \in {"working", "review"}
    /\ PressGives = "rounds" => extra < MostExtra
    /\ LET limitedStop == overStage = Limited /\ PressGives # "stuck"
       IN /\ extra' = IF limitedStop /\ PressGives # "time" THEN extra + 1 ELSE extra
          /\ spent' = IF limitedStop THEN FALSE ELSE spent
          /\ granted' = IF overStage = Limited /\ PressGives = "rounds" THEN granted + 1 ELSE granted
    /\ over' = "none"
    /\ status' = "working"
    /\ word' = FALSE
    /\ said' = FALSE
    /\ halted' = FALSE
    /\ acted' = "more"
    \* Continue keeps the acceptance; on the gate's own stop the owner's
    \* words at it still accept it (task 231, Б1).
    /\ resumedAt' = (over \in {"stuck", "time"} /\ overStage = stage /\ stage \in Gates)
    /\ UNCHANGED <<stage, overStage, rounds, reviewed, begun, kept, acceptWord, fix>>

(* "Continue › Anew": the stopped stage's count from nothing. *)
AnewPress ==
    /\ over # "none"
    /\ status \in {"working", "review"}
    /\ rounds' = IF overStage = Limited THEN AnewOf(over) ELSE rounds
    /\ reviewed' = IF overStage = Limited THEN 0 ELSE reviewed
    /\ extra' = IF overStage = Limited THEN 0 ELSE extra
    /\ spent' = IF overStage = Limited THEN FALSE ELSE spent
    /\ begun' = IF overStage = Limited THEN AnewOf(over) ELSE begun
    /\ granted' = IF overStage = Limited THEN Rounds ELSE granted
    /\ over' = "none"
    /\ status' = "working"
    /\ word' = FALSE
    /\ said' = FALSE
    /\ halted' = FALSE
    /\ acted' = "anew"
    /\ resumedAt' = (over \in {"stuck", "time"} /\ overStage = stage /\ stage \in Gates)
    /\ UNCHANGED <<stage, overStage, kept, acceptWord, fix>>

(* "Return" to k, the stage or one before it: the counts from k on begin   *)
(* anew, the return being k's first round, and a stop goes with it.        *)
Return(k) ==
    /\ status \in {"working", "review"}
    /\ k \in Keys
    /\ Idx(k) <= Idx(stage)
    /\ stage' = k
    /\ status' = "returned"
    /\ over' = "none"
    /\ word' = FALSE
    /\ said' = FALSE
    /\ halted' = FALSE
    \* With Findings the return onto Limited is its first round, open.
    /\ IF Idx(k) <= Idx(Limited)
       THEN /\ rounds' = IF k = Limited THEN 1 ELSE 0
            /\ reviewed' = 0
            /\ extra' = 0
            /\ spent' = FALSE
       ELSE UNCHANGED <<rounds, reviewed, extra, spent>>
    /\ begun' = IF Idx(k) <= Idx(Limited) THEN (IF k = Limited THEN 1 ELSE 0) ELSE begun
    /\ granted' = IF Idx(k) <= Idx(Limited) THEN Rounds ELSE granted
    /\ acted' = "return"
    /\ kept' = FALSE
    /\ acceptWord' = FALSE
    /\ resumedAt' = FALSE
    \* A grave fix unchecked before it waits for a round still.
    /\ UNCHANGED <<overStage, fix>>

SessionNext ==
    (\E k \in Keys : Step(k)) \/ Call \/ HandOver \/ Release \/ Take
    \/ (\E n \in 1..(Rounds + MostExtra), g \in BOOLEAN : PostReview(n, g)) \/ NoRound
OwnerNext == (\E acc \in BOOLEAN : Say(acc)) \/ SayAccept \/ SayLetGo \/ AcceptPress \/ Halt \/ More \/ AnewPress
             \/ (\E k \in Keys : Return(k))
Next == SessionNext \/ Tick \/ GateTick \/ OwnerNext

Spec == Init /\ [][Next]_vars

(***************************************************************************)
(* Properties                                                              *)
(***************************************************************************)

(* The desk never counts more rounds than the limit and what the owner    *)
(* added.                                                                  *)
RoundsWithinLimit == rounds <= Rounds + extra

(* A round past the limit begins only on the owner's word: more rounds     *)
(* begun since their count than they allowed never.                       *)
NoRoundPastTheLimitWithoutOwner == begun <= granted

(* Whether the owner's acceptance of the gate the task stands on, read on  *)
(* review or after their Continue at it, or kept in the header.            *)
AcceptedHere == kept \/ (acceptWord /\ (status = "review" \/ resumedAt))

(* Whether the task stops at the gate's own stop that its acceptance       *)
(* answers (task 231): the session's call on it, or its time.              *)
OwnStopAccepted ==
    over \in {"stuck", "time"} /\ overStage = stage /\ stage \in Gates /\ acceptWord

(* While the task waits for the owner at a stop, the session moves it      *)
(* nowhere without their word: their "continue", or at the gate's own stop *)
(* their acceptance, as at Limited the one that lets a grave fix go.        *)
StopHoldsTheSession ==
    [][(status = "review" /\ over # "none" /\ ~said /\ ~OwnStopAccepted /\ ~letNow /\ acted' \in {"step", "held", "stop"})
       => stage' = stage /\ status' = status]_vars

(* The owner's "continue" lets the session go: on a stop with their word  *)
(* since it, a new round of the stopped stage is not held, the stop for    *)
(* time at work too (the codex review of task 170, rounds 1 and 2).        *)
ContinueLetsTheSessionGo ==
    (status \in {"working", "review"} /\ over # "none" /\ said
     /\ ~(stage \in Gates /\ Idx(overStage) > Idx(stage) /\ ~AcceptedHere))
        => ENABLED (Step(overStage) /\ acted' # "held")

(* A round the owner allows is taken: at work with no stop and time left,  *)
(* the session steps onto Limited and a round begins.                      *)
AllowedRoundTaken ==
    (status = "working" /\ over = "none" /\ begun < granted /\ ~spent /\ ~Open
     /\ (stage \in Gates /\ Idx(Limited) > Idx(stage) => AcceptedHere))
        => ENABLED (Step(Limited) /\ acted' = "step" /\ begun' = begun + 1)

(* Time out, no new round of the stage begins without the owner. The time *)
(* of a gate (GateTick) is the gate's: it holds no round of Limited.       *)
TimeOverHoldsARound ==
    [][(over = "time" /\ overStage = Limited /\ ~said /\ acted' = "step") => begun' = begun]_vars

(* The time used up, no round of Limited begins without the owner: not on *)
(* the stage, nor coming back to it from another (the codex review of task *)
(* 72, finding 2).                                                         *)
SpentHoldsARound ==
    [][(acted' = "step" /\ begun' > begun /\ ~(over # "none" /\ said)) => ~spent]_vars

(* The owner's Stop holds the session's every step till their word, the    *)
(* task let go and taken again too (the codex review of task 72, finding   *)
(* 6); at the gate's own stop their acceptance is that word (task 231).    *)
HaltHoldsTheSession ==
    [][(halted /\ ~said /\ ~(OwnStopAccepted /\ status = "review") /\ ~letNow
        /\ acted' \in {"step", "held", "stop"}) => stage' = stage]_vars

(* The time used up, the session steps onto Limited only on the owner's    *)
(* word for Limited: their word for another stage is not it (the codex     *)
(* review of task 72, round 2).                                           *)
SpentNeedsWordForLimited ==
    [][(acted' = "step" /\ spent /\ stage' = Limited)
       => (over # "none" /\ overStage = Limited /\ said)]_vars

(* The session's call keeps a stop the owner has not answered (the codex   *)
(* review of task 72, round 3).                                            *)
CallKeepsTheStop ==
    [][(acted' = "call" /\ over # "none") => (over' = over /\ overStage' = overStage)]_vars

(* After the session's call on a stop for time, let go and taken again,    *)
(* the session moves the task nowhere without the owner's word (the codex  *)
(* review of task 72, round 3).                                            *)
CallOnTimeHoldsTheSession ==
    [][(over = "time" /\ acted' = "call") => halted']_vars

(* A task let go while it waited for the owner, taken again, waits on.     *)
TakeKeepsTheWait ==
    [][(acted' = "take" /\ over # "none" /\ (over # "time" \/ halted)) => status' = "review"]_vars

(* Time out, going on to the next stage is open and taken; past a gate     *)
(* only on its acceptance (its own time, the second review of task 231,   *)
(* finding 4), and onto Limited only with a round of it open.              *)
TimeOverKeepsForward ==
    (over = "time" /\ status = "working" /\ ~halted /\ stage = overStage /\ After(stage) # stage
     /\ (stage \in Gates => kept)
     \* Limited itself is left with its rounds handed (task 269) and no
     \* grave fix unchecked (task 332).
     /\ (stage = Limited => (~Open /\ (grave => letGo)))
     \* A round of Limited open, else its own stop answers (the third review
     \* of task 231, finding 3).
     /\ (stage \in Gates /\ After(stage) = Limited => (rounds + 1 <= Rounds + extra /\ ~spent)))
        => ENABLED (Step(After(stage)) /\ stage' = After(stage))

(* The time of a gate itself out, the session steps past it only on its    *)
(* acceptance (the second review of task 231, finding 4).                 *)
GateTimeNeedsAcceptance ==
    [][(acted' = "step" /\ over = "time" /\ overStage = stage /\ stage \in Gates
        /\ Idx(stage') > Idx(stage))
       => (kept \/ acceptWord)]_vars

(* The owner's Return counts Limited anew when it goes to it or before it. *)
ReturnResets ==
    [][acted' = "return" /\ Idx(stage') <= Idx(Limited)
       => /\ rounds' = (IF stage' = Limited THEN 1 ELSE 0)
          /\ extra' = 0
          /\ ~spent'
          /\ over' = "none"]_vars

(* A session's step back and forth keeps the count: only the owner resets  *)
(* it.                                                                     *)
SessionKeepsTheCount ==
    [][acted' \in {"step", "stop", "held"} /\ ~(over # "none" /\ said)
       => rounds' >= rounds]_vars

(* The owner's "continue" read at a stop for rounds of Limited gives one   *)
(* round more, as their "One more round" does, and keeps the count: no     *)
(* count from nothing (task 288); so does one at the session's call there  *)
(* where a grave fix waits for a round and none is left (task 332).        *)
WordGivesOneRound ==
    [][(acted' \in {"step", "stop"} /\ word /\ ~word' /\ GoOnGives = "rounds" /\ overStage = Limited)
       => /\ extra' = extra + 1
          /\ rounds' >= rounds
          /\ reviewed' >= reviewed]_vars

(***************************************************************************)
(* The gate and the stop (task 231)                                        *)
(***************************************************************************)

(* The step forward from a gate goes only on the owner's acceptance of it. *)
GateNeedsTheOwnersAcceptance ==
    [][(acted' = "step" /\ stage \in Gates /\ Idx(stage') > Idx(stage)) => AcceptedHere]_vars

(* A stop at the stage ahead keeps the acceptance of the gate the step     *)
(* leaves: the owner says it once.                                         *)
StopKeepsTheAcceptance ==
    [][(acted' = "stop" /\ stage \in Gates /\ Idx(Limited) > Idx(stage) /\ AcceptedHere) => kept']_vars

(* The acceptance kept, the owner's "continue" alone lets the task on:     *)
(* the gate is not asked for again.                                        *)
ContinueAloneAfterTheAcceptance ==
    (status = "review" /\ over \in {"rounds", "time"} /\ overStage = After(stage) /\ stage \in Gates
     /\ kept /\ word)
        => ENABLED (Step(After(stage)) /\ acted' # "held")

(* At the gate's own stop the owner's acceptance alone lets the task on:  *)
(* no "continue" is needed.                                               *)
AcceptanceAnswersTheCall ==
    (status = "review" /\ OwnStopAccepted /\ After(stage) # stage)
        => ENABLED (Step(After(stage)) /\ acted' # "held")

(* The acceptance gives no round past the limit: rounds begun stay within *)
(* what the owner granted whatever they accepted (NoRoundPastTheLimitWith- *)
(* outOwner holds in every state); the acceptance never grants one.       *)
AcceptanceGrantsNoRound ==
    [][acted' \in {"say", "accept"} => granted' = granted]_vars

(* Task 269: no more results handed than rounds begun.                   *)
ReviewedWithinRounds == reviewed <= rounds

(* The session leaves Limited forward only with every round handed.       *)
ForwardOnlyHanded ==
    [][(acted' = "step" /\ stage = Limited /\ Idx(stage') > Idx(stage))
       => ~(Findings /\ rounds' > reviewed')]_vars

(* An open round can always be handed: the session is never stuck owing.  *)
OpenRoundCanBeHanded ==
    (Open /\ status \in {"working", "review"}) => ENABLED (\E g \in BOOLEAN : PostReview(rounds, g))

(* Task 332: with a grave fix no round has checked the session leaves      *)
(* Limited forward only on the owner's word that lets it go.               *)
ForwardOnlyChecked ==
    [][(acted' = "step" /\ grave /\ stage = Limited /\ Idx(stage') > Idx(stage)) => letGo]_vars

(* Only the result of a round, or that word, ends the wait: not a round    *)
(* that was none, a step through other stages or a count begun anew.       *)
GraveFixWaitsForARound ==
    [][(grave /\ ~grave') => (acted' = "post" \/ (acted' = "step" /\ letGo))]_vars

(* The owner's go on at the time run out gives the time alone, whatever    *)
(* fix waits for a round; nor does their "continue" at the call give one   *)
(* for a fix they had not heard of (task 332).                             *)
GoOnGivesWhatItWasSaidOf ==
    [][/\ (acted' \in {"step", "stop", "more"} /\ over = "time") => extra' = extra
       /\ (acted' \in {"step", "stop"} /\ over = "stuck" /\ ~knows) => extra' = extra]_vars

(* Task 407: the owner's "continue" at the session's call on Limited with  *)
(* no round left gives the round where the task came back onto it since    *)
(* its last result; on Limited it never left since, it goes on with the    *)
(* work alone (task 288).                                                  *)
CameBackWordGivesTheRound ==
    [][(acted' = "step" /\ word /\ ~word' /\ over = "stuck" /\ overStage = Limited /\ stage = Limited
        /\ ~grave /\ ~Open /\ rounds + 1 > Rounds + extra)
       => extra' = extra + (IF back THEN 1 ELSE 0)]_vars

(* A step onto Limited with a round open begins none.                      *)
OpenRoundGoesOn ==
    [][(acted' = "step" /\ stage' = Limited /\ Open /\ ~(over # "none" /\ said)) => rounds' = rounds]_vars
=============================================================================
