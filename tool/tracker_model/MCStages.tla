------------------------------ MODULE MCStages ------------------------------
\* actions: Accept AgentDefer AgentUndefer Close Defer DoneBegin DoneEnd Drop GiveUp HandOver LetGoEpic Mode NamingWords NamingWordsEpic NamingWordsGate Release ReturnTo Retype SayBack See SetStageBegin SetStageEnd TakeTask Undefer Words WordsEpic WordsGate
(* A small world for TLC: sessions A and B, the epic E with its task T and *)
(* the task L outside epics. The cycle is s1..s4: s1 and s2 are optional   *)
(* gates, s1 one that holds only once entered (the trial, task 121), s3 a  *)
(* plain stage, s4 the gate of acceptance. The trial is s1, not s2: a full *)
(* gate must lie between two others, or a gate passed over on the owner's  *)
(* word at the one before has no gate to pass over. L is old: it starts    *)
(* without the workflow sign.                                              *)
(*                                                                         *)
(* The three cycles together are too many states for TLC, and they do not  *)
(* meet: an item's actions read of the others only who leads the epic and *)
(* its mode, and every property speaks of one item at a time. So the world *)
(* walks one cycle at a time (OneCycle): L alone; T with the epic's lead   *)
(* and mode but the epic's own cycle at rest; the epic alone. Every        *)
(* behaviour of the three together is, item by item, a behaviour of one of *)
(* these.                                                                  *)
EXTENDS TrackerStages

CONSTANTS A, B, Walk

MCSessions == {A, B}
MCCycle == <<"s1", "s2", "s3", "s4">>
MCGates == {"s1", "s2", "s4"}
MCOptional == {"s1", "s2"}
MCOnEntry == {"s1"}
(* stages_trial.cfg: the trial is s2, as in the standard, behind a full    *)
(* gate: a redo goes back from it to s1 and can come to pass it over       *)
(* again, and a word at s1 passes over it (task 121's review).             *)
MCOnEntryTrial == {"s2"}

MCOld == {L}

(* A task's type takes out s2, an optional gate before a plain stage: the  *)
(* design in the standard's bug (task 104). In stages_trial.cfg it is the  *)
(* trial.                                                                   *)
MCGone == "s2"

(* The small worlds (task 143): each walks one cycle (Walk) with the       *)
(* features it checks (Typing, Naming, Deferring); the two whole worlds of *)
(* T have every feature on the cycle without the flat s3. The owner's      *)
(* order to put a task back waits (OrderWaits) in stages_l and             *)
(* stages_t_back alone. A session defers and puts back on its own decision *)
(* (DeferPolicy) in stages_t_trial, in the rest on the owner's words (task  *)
(* 665). README.md, "World and its cuts", says which world  *)
(* checks what.                                                            *)
(* An optional gate before the last stage: the owner's word at it, the     *)
(* type taking it out.                                                      *)
MCCycle2 == <<"s2", "s4">>
(* A gate between two stages: the trial or a full gate to pass over.       *)
MCCycle3 == <<"s1", "s2", "s4">>
MCOnEntryNone == {}
(* stages_l_gone: s2 a required gate, which the type takes out (MCGone).   *)
(* A task the type let pass s2 has it behind when the type gives it back,  *)
(* and goes through it before it goes on (tracker_stage_missed; the review *)
(* of task 104, finding 14). s3 taken out would hold nothing: after it     *)
(* comes only the last stage, and no step forward goes from there.         *)
MCOptionalGone == {"s1"}

(* Sessions are alike: A and B may change places. *)
MCSymmetry == Permutations(MCSessions)

NoCall(i) == \A s \in Sessions : pending[s] = None \/ pending[s].item # i

(* The item's own cycle has not left the start. *)
AtRest(i) ==
    /\ stage[i] = "none" /\ entered[i] = {} /\ skipped[i] = {}
    /\ accepted[i] = "none" /\ waitSince[i] = 0 /\ clicked[i] = NoClick
    /\ visited[i] = {} /\ handedAt[i] = "none"
    /\ ~sinceEntry[i] /\ ~passedGate[i] /\ ~seenOver[i]
    /\ i \in Tasks => closedAs[i] = "none"
    /\ i \in Tasks => status[i] = "open" /\ ~cut[i]
    \* The epic's own words too (task 213): its feed's words to it.
    /\ ~spoke[i] /\ ~word[i]
    /\ named[i] = {} /\ wordNamed[i] = {}
    /\ i = T => ~spokeEpic /\ ~wordEpic
    /\ i = E => atGate = "none"
    /\ NoCall(i)

(* Nobody holds the item and its mode is the start's; for the epic, no     *)
(* release is behind either. The next release needs take_task of the epic, *)
(* which clears the ghost, so the world loses nothing by it.               *)
Idle(i) ==
    /\ AtRest(i) /\ holder[i] = None
    /\ i \in {L, E} => mode[i] = "interactive" /\ chosen[i] = "interactive"
    /\ i = E => ~released

(* One call of a session in flight at a time. The desk checks the holder  *)
(* and the rules again when it writes, so a second call read earlier       *)
(* either finds what a call read then would find, or writes nothing.       *)
OneCall ==
    \A s1, s2 \in Sessions : pending[s1] # None /\ pending[s2] # None => s1 = s2

OneCycle ==
    /\ OneCall
    /\ \/ Walk \in {"L", "all"} /\ Idle(E) /\ Idle(T)
       \/ Walk \in {"T", "all"} /\ Idle(L) /\ AtRest(E)
       \/ Walk \in {"E", "all"} /\ Idle(L) /\ Idle(T)
=============================================================================
