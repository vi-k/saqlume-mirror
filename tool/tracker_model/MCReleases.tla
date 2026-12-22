----------------------------- MODULE MCReleases -----------------------------
\* actions: Accept AcceptWord Add Close Done Drop Hand Mode Move NewRelease Reopen Stage Switch TakeOut
(* A small world for TLC: tasks T1 and T2, slots for two releases R1 and  *)
(* R2. The release's cycle is r1, acc, pub: acc is the gate before        *)
(* publishing, without optional; pub is the last stage. Which task has    *)
(* the workflow sign is chosen at the start (Init), so the world walks    *)
(* both, either and neither.                                              *)
EXTENDS TrackerReleases

CONSTANTS T1, T2, R1, R2

MCTaskSet == {T1, T2}
MCReleaseSet == {R1, R2}
MCCycle == <<"r1", "acc", "pub">>

(* Tasks are alike, and so are the slots of releases: the desk finds or   *)
(* creates a release with \E, never by a name.                            *)
MCSymmetry == Permutations(MCTaskSet) \cup Permutations(MCReleaseSet)
=============================================================================
