--------------------------------- MODULE Wide --------------------------------
(* Широкие миры для долгих прогонов (wide_*.cfg). Мир трасс — два телефона *)
(* и три процесса, один с двумя /clear, — TLC не обойдёт: в нём больше    *)
(* миллиарда состояний. Поэтому каждый широкий мир расширяет мир MC       *)
(* в одну сторону и обходится целиком: два телефона (wide_phones), три     *)
(* процесса, один с двумя /clear (wide_procs), сроки длиннее (wide_time).  *)
EXTENDS LeaseBook

CONSTANTS A, B, C, a1, a2, a3, b1, b2, c1, d1, d2

\* wide_phones: мир MC с двумя телефонами. Телефоны взаимозаменяемы, и TLC
\* считает одним состояния, различные только тем, какой телефон какой.
PhonesProcs    == {A, B}
PhonesDevices  == {d1, d2}
PhonesIdsOf    == (A :> <<a1, a2>>) @@ (B :> <<b1>>)
PhonesSymmetry == Permutations(PhonesDevices)

\* wide_procs: третий процесс, и A делает /clear дважды (a1 -> a2 -> a3).
ProcsProcs   == {A, B, C}
ProcsDevices == {d1}
ProcsIdsOf   == (A :> <<a1, a2, a3>>) @@ (B :> <<b1>>) @@ (C :> <<c1>>)

\* wide_traces: мир трасс со сроками MC — два телефона, A делает /clear
\* дважды, B однажды, C ни разу. Обход на недели, только по имени, вне wide.
TracesProcs    == {A, B, C}
TracesDevices  == {d1, d2}
TracesIdsOf    == (A :> <<a1, a2, a3>>) @@ (B :> <<b1, b2>>) @@ (C :> <<c1>>)
TracesSymmetry == Permutations(TracesDevices)

\* wide_time: мир MC, сроки длиннее (wide_time.cfg).
TimeProcs   == {A, B}
TimeDevices == {d1}
TimeIdsOf   == (A :> <<a1, a2>>) @@ (B :> <<b1>>)
=============================================================================
