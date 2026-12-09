--------------------------------- MODULE MC ---------------------------------
(* Маленький мир для TLC: один телефон, процесс A, который делает /clear   *)
(* (a1 -> a2), и процесс B без /clear.                                     *)
EXTENDS LeaseBook

CONSTANTS A, B, a1, a2, b1, d1

MCProcs   == {A, B}
MCDevices == {d1}
MCIdsOf   == (A :> <<a1, a2>>) @@ (B :> <<b1>>)

\* B открывает /resume беседу a1, которую A ещё держит открытой: один id
\* в двух живых процессах (задача 179, shared.cfg).
MCIdsOfShared == (A :> <<a1, a2>>) @@ (B :> <<b1, a1>>)

\* Тот же мир без /clear, у каждого процесса один id.
MCIdsOfNoClear == (A :> <<a1>>) @@ (B :> <<b1>>)

\* Прогон покрытия (coverage.cfg: Seen <- SeenPrinted): метка ветки печатает
\* себя, когда рабочий поток TLC впервые вычисляет её ветвь. Напечатанные
\* метки лежат в регистре 1 TLC; CoverageInit заводит его пустым, и TLCSet
\* вне рабочих потоков задаёт регистр сразу всем рабочим.
SeenPrinted(label, value) ==
    IF label \in TLCGet(1) THEN value
    ELSE IF PrintT(<<"seen", label>>) /\ TLCSet(1, TLCGet(1) \cup {label})
         THEN value ELSE value

CoverageInit == TLCSet(1, {}) /\ Init

CoverageSpec == CoverageInit /\ [][Next]_vars /\ Fairness
=============================================================================
