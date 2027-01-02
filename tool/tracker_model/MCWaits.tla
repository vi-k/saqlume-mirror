------------------------------- MODULE MCWaits -------------------------------
\* actions: AgentLift AgentWait Close Defer GiveUp HandOver Lead Lift OwnerWait Return Say SayLift Step Take
(* A small world for TLC: the sessions A and B, tasks T1 and T2 of the    *)
(* epic and L outside it, stages 0 and 1. Three tasks give a wait on two   *)
(* at once and a circle through a third. Two sessions, for a wait asks who *)
(* holds the task: with one, every holder is the caller, and a desk        *)
(* letting any session set a task at work to wait passed OnlyRightWaits    *)
(* (the second review of task 135, finding N1). The sessions are alike.    *)
EXTENDS TrackerWaits

CONSTANTS A, B, T1, T2, L

MCSessions == {A, B}
MCTasks == {T1, T2, L}
MCEpicTasks == {T1, T2}

(* The epic's tasks are alike, and so are the sessions. *)
MCSymmetry == Permutations(MCEpicTasks) \cup Permutations(MCSessions)
=============================================================================
