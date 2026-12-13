--------------------------------- MODULE MC ---------------------------------
\* actions: Apply Check Clear Die HandedOn Handing Observe OwnerSets Release ReleaseHolder Restart Sleep Write
(* Маленький мир для TLC: процесс A делает /clear (a1 -> a2), процесс B   *)
(* без /clear. Codex задаёт cfg: пусто — обе сессии Claude Code, {A} —     *)
(* A окно Codex, его /new меняет нить.                                     *)
EXTENDS TrackerHold

CONSTANTS A, B, a1, a2, b1

MCProcs == {A, B}
MCIdsOf == (A :> <<a1, a2>>) @@ (B :> <<b1>>)
\* Мир resume (задача 179): A делает /clear (a1 -> a2), B открывает
\* старую беседу A через /resume (b1 -> a1).
MCIdsResume == (A :> <<a1, a2>>) @@ (B :> <<b1, a1>>)
\* Мир ring (задача 179): A и B открывают беседы друг друга /resume.
MCIdsRing == (A :> <<a1, b1>>) @@ (B :> <<b1, a1>>)
MCNoCodex == {}
MCCodexA == {A}
=============================================================================
