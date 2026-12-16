---------------------------- MODULE MCStageLimits ----------------------------
\* actions: AcceptPress AnewPress Call GateTick Halt HandOver More NoRound PostReview Release Return Say SayAccept SayLetGo Step Take Tick
(* A small world for TLC: the stages build, trial, review and verify; the *)
(* trial is a gate (task 231), review has a limit of two rounds and a time *)
(* limit, and the owner adds at most two rounds. A step may go to any      *)
(* stage, so build to review passes no gate as a cycle without one would.  *)
EXTENDS TrackerStageLimits

MCCycle == <<"build", "trial", "review", "verify">>
MCGates == {"trial"}
=============================================================================
