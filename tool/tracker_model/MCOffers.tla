------------------------------ MODULE MCOffers ------------------------------
\* actions: Accept AddLater AgentDone Answer Ask Close CloseEpic Decide Die HandOver Offer Say Step Take Tell Withdraw
(* A small world for TLC: the session A, the epic's tasks T1 and T2, two   *)
(* offer slots on each, the last stage 1 and two deferred tasks at most.   *)
(* Two slots show that every offer is asked, not the first; two tasks     *)
(* show the epic closing one on review with another closed.                *)
EXTENDS TrackerOffers

CONSTANTS A, T1, T2

MCSessions == {A}
MCTasks == {T1, T2}

(* The tasks are alike. *)
MCSymmetry == Permutations(MCTasks)
=============================================================================
