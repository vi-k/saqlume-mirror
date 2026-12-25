------------------------------ MODULE Sleepers ------------------------------
(* Мир MC, в котором сессию выгружают за простой и возвращают (задача      *)
(* 480): правила книги для ждущего без процесса. Не прогонялся: прогоны    *)
(* остановлены словом владельца 2026-12-08, модуль только разобран SANY.   *)
(*                                                                         *)
(* LeaseBook.tla остаётся миром, где ждущий без процесса мёртв             *)
(* (LeaseSleepers.none в коде). Здесь его правила подменяет sleepers.cfg:  *)
(* Stands, SettleDev, Take и Looked — на Sleep*.                           *)
(*                                                                         *)
(* Абстракции:                                                             *)
(*  - держатель — id без процесса (ByProcess = FALSE), а беседа            *)
(*    возвращается под тем же id. Поэтому перехода места и выдачи          *)
(*    к новому процессу (follow, takeOver) здесь не видно: его держат      *)
(*    случаи DeviceLeaseSleepersTests;                                     *)
(*  - судьба «пока не понято» (LeaseFate.unsure) не моделируется: спящая   *)
(*    известна сразу. В коде место в эти минуты стоит, телефон ждёт;       *)
(*  - окно открыто или закрыто; короткого отсутствия (LeaseWindow.away)    *)
(*    нет: в коде оно значит то же, что открытое;                          *)
(*  - отсчёт goneGrace у выдачи, начатой уже пропавшему, в коде идёт       *)
(*    от неё (dueAt). Здесь телефон один, отсчёт заводит Notice после      *)
(*    выдачи, и разницы не видно;                                          *)
(*  - места сессии, законченной насовсем (End), снимает следующий settle,  *)
(*    а в коде сразу, leave: модель допускает больше, чем код.             *)
EXTENDS MC

CONSTANT OwnProcs   \* свои сессии: без процесса спят, а не умирают

VARIABLES
    closed,         \* окна нет, будить некому
    over,           \* свои сессии, законченные насовсем
    woken           \* вспомогательная: кого вернули после последнего Notice

sleepVars == <<vars, closed, over, woken>>

SleepOwnProcs == {B}

Asleep(h) == \E p \in OwnProcs : ~alive[p] /\ p \notin over /\ Me(p) = h

\* standingPlaces: место спящей стоит и не кончается; вышедшему сроку settle
\* даёт ещё Claim.
StandsBy(u, w) ==
    \/ Asleep(w.holder)
    \/ w.left > 0 /\ (IsLive(w.holder) \/ Waited(u, w.holder))

SleepStands(w) == StandsBy(unfound, w)

\* Turn: берёт ли ждущий свободный телефон, ждёт ли телефон его, или телефон
\* идёт мимо, а место стоит.
Turn(u, w) ==
    IF Waited(u, w.holder) THEN "wait"
    ELSE IF Asleep(w.holder) /\ closed THEN "skip"
    ELSE "take"

Comers(u, q) == SelectSeq(q, LAMBDA w : Turn(u, w) # "skip")

\* returnClaim: окно закрыто, и телефон, отданный спящей и не взятый,
\* возвращается, а она встаёт в голову очереди.
Returned(l) == closed /\ l # None /\ l.claim /\ Asleep(l.holder)

SleepSettleDev(l0, q0, h0, g, u) ==
    LET back == Returned(l0)
        l1 == IF back \/ (l0 # None /\ (l0.left = 0 \/ GoneDue(l0, g))) THEN None ELSE l0
        l2 == IF h0 # None /\ l1 = None /\ h0.to = "owner"
              THEN [holder |-> Owner, left |-> MaxTerm, claim |-> FALSE]
              ELSE l1
        h2 == IF l1 = None THEN None ELSE h0
        q == SelectSeq(IF back THEN <<[holder |-> l0.holder, left |-> Claim]>> \o q0 ELSE q0,
                       LAMBDA w : StandsBy(u, w))
        q1 == [i \in DOMAIN q |-> IF q[i].left = 0 THEN [q[i] EXCEPT !.left = Claim] ELSE q[i]]
        first == Head(Comers(u, q1))
    IN IF l2 # None \/ Comers(u, q1) = << >> \/ Turn(u, first) = "wait"
       THEN [l |-> l2, q |-> q1, h |-> h2]
       ELSE [l |-> [holder |-> first.holder, left |-> Claim, claim |-> TRUE],
             q |-> SelectSeq(q1, LAMBDA w : w.holder # first.holder),
             h |-> h2]

\* Take книги, где очередь впереди и за спиной — только те, мимо кого
\* телефон не идёт.
SleepTake(b0, g, d, h, term, joins) ==
    LET b == Prune(CompleteHO(DropExpired(b0, g, d), d), d)
        cur == b.lease[d]
        q == Comers(unfound, b.queue[d])
        asked == IF ~cur.claim /\ \E i \in DOMAIN q : q[i].holder # h
                 THEN Min(term, cur.left) ELSE term
        end == IF b.handover[d] # None THEN Min(asked, b.handover[d].left) ELSE asked
        Given(left) ==
            RemoveWaiter([b EXCEPT !.lease[d] =
                             [holder |-> h, left |-> left, claim |-> FALSE]], h, d)
    IN IF cur # None
       THEN IF cur.holder = h THEN Given(end) ELSE Refuse(b, d, h, joins)
       ELSE IF q # << >> /\ q[1].holder # h THEN Refuse(b, d, h, joins)
            ELSE Given(term)

\* look: ждущий, поднятый из SQLite, найден и спящим.
SleepLooked(u) ==
    [h \in SessionHolders |-> IF u[h] # None /\ (IsLive(h) \/ Asleep(h)) THEN None ELSE u[h]]

---------------------------------------------------------------------------

\* Беседу вернули: окно разбудило или открыл владелец. id тот же, и всё, что
\* стояло за ней, её. Стол узнаёт об этом на ближайшем обходе: до Notice
\* отсчёт пропавшего ещё идёт, а свободный телефон, мимо которого её вели при
\* закрытом окне, ещё не её (woken).
Wake(p) ==
    /\ p \in OwnProcs /\ ~alive[p] /\ p \notin over
    /\ alive' = [alive EXCEPT ![p] = TRUE]
    /\ UNCHANGED <<lease, queue, handover, store, places, unfound, idx, moves, watch, gone, call,
                   renamed, closed, over>>
    /\ woken' = woken \cup {p}
    /\ quit' = None

End(p) ==
    /\ p \in OwnProcs /\ p \notin over
    /\ over' = over \cup {p}
    /\ alive' = [alive EXCEPT ![p] = FALSE]
    /\ watch' = {r \in watch : r.p # p}
    /\ call' = [call EXCEPT ![p] = None]
    /\ UNCHANGED <<lease, queue, handover, store, places, unfound, idx, moves, gone, renamed, closed,
                   woken>>
    /\ quit' = None

Window ==
    /\ closed' = ~closed
    /\ UNCHANGED <<vars, over, woken>>

SleepInit == Init /\ closed = FALSE /\ over = {} /\ woken = {}

SleepNext ==
    \/ Next /\ UNCHANGED <<closed, over, woken>>
    \/ Notice /\ woken' = {} /\ UNCHANGED <<closed, over>>
    \/ \E p \in OwnProcs : Wake(p) \/ End(p)
    \/ Window

SleepSpec == SleepInit /\ [][SleepNext]_sleepVars

---------------------------------------------------------------------------

JustWoken(h) == \E p \in woken : alive[p] /\ Me(p) = h

\* GoneOnlyDead, где пропавшего вернули: его отсчёт снимает Notice.
SleepGoneOnlyDead ==
    \A h \in SessionHolders : gone[h] # None =>
        Holding(lease, h) /\ (~IsLive(h) \/ JustWoken(h))

\* Свободный телефон не простаивает при живом ждущем, если впереди него нет
\* ненайденного: спящую за закрытым окном он обходит, а возвращённой
\* достаётся на ближайшем обходе.
SleepNoIdlePhone ==
    \A d \in Devices : lease[d] = None =>
        ~\E i \in DOMAIN queue[d] :
            /\ queue[d][i].left > 0 /\ IsLive(queue[d][i].holder)
            /\ ~JustWoken(queue[d][i].holder)
            /\ \A j \in 1..i : unfound[queue[d][j].holder] = None

\* Место спящей не пропадает ни на каком шаге: оно стоит или стало арендой.
SleeperKeepsPlace ==
    [][\A d \in Devices, h \in SessionHolders :
         (h \in Waiters(queue[d]) /\ Asleep(h) /\ Asleep(h)')
         => \/ h \in Waiters(queue'[d])
            \/ lease'[d] # None /\ lease'[d].holder = h]_sleepVars

\* Ход стола при закрытом окне не оставляет телефона за спящей, которая его
\* не взяла, а при открытом не оставляет его свободным, пока она ждёт.
CycleMindsTheWindow ==
    [][Notice =>
        \A d \in Devices :
            /\ closed => ~Returned(lease'[d])
            /\ (~closed /\ lease'[d] = None) =>
               ~\E i \in DOMAIN queue'[d] :
                   /\ Asleep(queue'[d][i].holder)
                   /\ \A j \in 1..i : unfound'[queue'[d][j].holder] = None]_sleepVars
=============================================================================
