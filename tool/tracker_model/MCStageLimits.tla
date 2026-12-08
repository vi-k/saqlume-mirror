---------------------------- MODULE MCStageLimits ----------------------------
(* A small world for TLC: the stages build, review and verify; review has *)
(* a limit of two rounds and a time limit, and the owner adds at most two *)
(* rounds.                                                                  *)
EXTENDS TrackerStageLimits

MCCycle == <<"build", "review", "verify">>
=============================================================================
