---------------------------- MODULE TrackerHold ----------------------------
(***************************************************************************)
(* Кто держит задачу трекера: take_task и set_task сессий, отпуск эпика   *)
(* владельцем и перенос держателя на новый id, когда сессия делает /clear *)
(* (Codex — /new).                                                         *)
(*                                                                         *)
(* Источник: native/Sources/SaqlumeCore/Runtime/TrackerDesk.swift          *)
(*           (agentStatus, release, releaseHolder, rekeyHolder,            *)
(*           setStatus),                                                   *)
(*           Runtime/LiveHelperDaemon+TrackerAgent.swift (setTaskStatus,   *)
(*           heldElsewhere, trackerAgent), Runtime/LiveHelperDaemon+       *)
(*           DeviceLease.swift (callerLeaseHolder, isLive,                 *)
(*           handTheLeasesToTheirNewSessions,                              *)
(*           handTheTrackerToTheNewSession), Runtime/LiveStopAdapters.swift *)
(*           (goingOn), Runtime/LiveHelperDaemon+Sampling.swift (порядок   *)
(*           цикла), Domain/CodexWindowThreads.swift,                      *)
(*           Processes/SessionTracker.swift (на какой нити стоит окно      *)
(*           Codex).                                                       *)
(*                                                                         *)
(* Абстракции:                                                             *)
(*  - задач три: эпик E, его задача T и задача L вне эпиков; заголовок     *)
(*    задачи — держатель (session) и статус, лента и файлы не нужны;       *)
(*  - вызов стола атомарен: TrackerDesk — актор, apply не ждёт внутри;     *)
(*  - вызов сессии — два шага, как в setTaskStatus: демон читает держателя *)
(*    и спрашивает реестр, жив ли он (Check), а стол позже сверяет         *)
(*    держателя с прочитанным (Apply, expecting). Между ними идёт всё      *)
(*    остальное: в коде там два await;                                     *)
(*  - id сессии процесса меняет /clear: IdsOf[p] — id одного процесса      *)
(*    по порядку, pos[p] — нынешний. Реестр сессий знает тот id, что видел *)
(*    последний цикл (seen); Claude Code называет звонящего id из реестра, *)
(*    Codex — нитью вызова, то есть нынешним;                              *)
(*  - окно Codex стоит на последней нити, которую Codex записал (wrote):   *)
(*    первым ходом или /rename. После /new окно стоит на прежней, пока     *)
(*    Codex не запишет новую, даже когда сервер прежнюю выгрузил, а свежее *)
(*    окно до первой записи — ни на какой. Записанную новую цикл видит     *)
(*    на окне сразу, а прежнюю — ещё рядом с ней (also): несколько циклов, *)
(*    пока хуки окна держат прежнюю нить, и один, если ни один цикл        *)
(*    не видел новую нить незаписанной. Замер случаем SessionTracker       *)
(*    2026-12-02: с хуками и без, с SessionStart новой нити, с выгрузкой   *)
(*    прежней; второе — случаем TrackerRouteTests. Инструменты Codex зовёт *)
(*    только в ходе, а ход записывает нить. Окно одно в своём каталоге:    *)
(*    два окна в одном каталоге и окно со своим сервером (--no-daemon)     *)
(*    модель не строит. После перезапуска helper окно стоит на записанной  *)
(*    нити, а видит ли его первый цикл и на прежней (stay), модель         *)
(*    не решает: допускает оба случая;                                     *)
(*  - звонящего Codex — сервер MCP под общим сервером — реестр ставит      *)
(*    в окно только по его нити (CallerSession.place). Нить, которой       *)
(*    не показывает ни одно окно, пишет в трекер отказом                   *)
(*    threadFolderUnknown: в модели такой вызов не идёт;                   *)
(*  - цикл (Observe) сразу отдаёт реестру новые id и запоминает переезды:  *)
(*    Claude Code — по памяти «ряд → беседа», Codex — когда окно встало    *)
(*    на записанную нить, не ту, что помнит CodexWindowThreads (known).    *)
(*    Старые id Claude Code реестр держит живыми (goingOn), пока трекер    *)
(*    их не перенёс (Hand), старые нити Codex — только с CodexRules.       *)
(*    Переносы идут по одному, между ними — что угодно: в коде перед ними  *)
(*    await чтения заданий, нитей и аренд;                                 *)
(*  - память «ряд → беседа» у Claude Code лежит в SQLite и переживает      *)
(*    перезапуск helper, у окон Codex (CodexWindowThreads) — тоже, с       *)
(*    CodexOnDisk (код с 2026-12-02), а без неё — только в памяти;         *)
(*  - перезапуск helper теряет реестр, goingOn, ждущие переносы и вызовы   *)
(*    в пути; до первого цикла вызовы сессий отказывают;                   *)
(*  - память о прежних держателях (задача 182): heldBy — кто держал        *)
(*    задачу, когда её закрыли (held_by заголовка и строки архива),        *)
(*    heldBefore — кто держал её и отпустил (held_before). Архив модель    *)
(*    не строит: строка архива несёт heldBy закрытой задачи, и перенос     *)
(*    (rekeyHolder) правит её так же, как заголовок. Закрывает задачу      *)
(*    в модели только владелец: done сессии и приёмка этапа пишут heldBy   *)
(*    так же, держателем в миг закрытия.                                   *)
(***************************************************************************)
EXTENDS Naturals, Sequences, FiniteSets, TLC

CONSTANTS
    Procs,       \* процессы сессий
    IdsOf,       \* IdsOf[p]: id процесса p по порядку /clear
    Codex,       \* процессы Codex; остальные — Claude Code
    None,
    E, T, L,     \* эпик, его задача, задача вне эпиков
    AllowRestart, \* перезапуск helper
    HandOverRules, \* правила переноса держателя, в коде с 2026-11-30
    CodexRules,  \* правила нити Codex
    CodexOnDisk  \* память окон Codex в SQLite, в коде с 2026-12-02

Items == {E, T, L}
Tasks == {T, L}
EpicOf(i) == IF i = T THEN E ELSE None

Ids == UNION {{IdsOf[p][k] : k \in 1..Len(IdsOf[p])} : p \in Procs}
ProcOf(id) == CHOOSE p \in Procs : \E k \in 1..Len(IdsOf[p]) : IdsOf[p][k] = id
IdAt(p, k) == IdsOf[p][k]

Statuses == {"open", "working", "review", "done", "deferred"}

VARIABLES
    pos,      \* мир: нынешний id процесса (индекс в IdsOf[p])
    alive,    \* мир: процесс жив
    wrote,    \* мир: последняя нить, которую записал Codex; 0 — ни одной
    seen,     \* реестр: индекс id, на котором последний цикл видел процесс;
              \* 0 — ни на каком
    rowed,    \* реестр: у процесса есть ряд
    cycled,   \* реестр обошёл процессы с запуска helper
    known,    \* память «ряд → беседа» и CodexWindowThreads: индекс; 0 —
              \* не помнит
    goingOn,  \* переезды, старые id которых живы до переноса
    pending,  \* переезды цикла, которые трекер ещё не перенёс: <<from, to>>
    handing,  \* цикл переносит: следующий цикл ждёт
    also,     \* реестр: прежняя нить, на которой цикл видел окно Codex
              \* рядом с нынешней; 0 — нет
    holder,   \* держатель задачи (session заголовка) или None
    heldBy,   \* кто держал задачу, когда её закрыли (held_by), или None
    heldBefore, \* кто держал задачу и отпустил её (held_before)
    status,   \* статус задачи; у эпика — "open" или "working"
    req,      \* вызов сессии в пути: None или запись
    moved,    \* переносы, сделанные столом с запуска helper: <<from, to>>
    ownRefused, \* призрак: сессии отказали из-за её же процесса
    stolen    \* призрак: задачу живого процесса взял другой

vars == <<pos, alive, wrote, seen, also, rowed, cycled, known, goingOn,
          pending, handing, holder, heldBy, heldBefore, status, req, moved,
          ownRefused, stolen>>

(* Память о прежних держателях: шаг, который её не трогает, держит её.    *)
memory == <<heldBy, heldBefore>>

TypeOK ==
    /\ \A p \in Procs : pos[p] \in 1..Len(IdsOf[p])
    /\ alive \in [Procs -> BOOLEAN]
    /\ \A p \in Procs : wrote[p] \in 0..Len(IdsOf[p])
    /\ \A p \in Procs : seen[p] \in 0..Len(IdsOf[p])
    /\ rowed \in [Procs -> BOOLEAN]
    /\ \A p \in Procs : known[p] \in 0..Len(IdsOf[p])
    /\ \A p \in Procs : also[p] \in 0..Len(IdsOf[p])
    /\ cycled \in BOOLEAN
    /\ goingOn \subseteq (Ids \X Ids)
    /\ moved \subseteq (Ids \X Ids)
    /\ pending \subseteq (Ids \X Ids)
    /\ handing \in BOOLEAN
    /\ holder \in [Items -> Ids \cup {None}]
    /\ heldBy \in [Items -> Ids \cup {None}]
    /\ heldBefore \in [Items -> SUBSET Ids]
    /\ status \in [Items -> Statuses]
    /\ \A p \in Procs : req[p] = None \/ req[p].item \in Items

Init ==
    /\ pos = [p \in Procs |-> 1]
    /\ alive = [p \in Procs |-> TRUE]
    \* Свежее окно Codex запишет свою нить первым ходом.
    /\ wrote = [p \in Procs |-> IF p \in Codex THEN 0 ELSE 1]
    /\ seen = [p \in Procs |-> 0]
    /\ rowed = [p \in Procs |-> FALSE]
    /\ cycled = FALSE
    /\ known = [p \in Procs |-> 0]
    /\ goingOn = {}
    /\ pending = {}
    /\ handing = FALSE
    /\ also = [p \in Procs |-> 0]
    /\ holder = [i \in Items |-> None]
    /\ heldBy = [i \in Items |-> None]
    /\ heldBefore = [i \in Items |-> {}]
    /\ status = [i \in Items |-> "open"]
    /\ req = [p \in Procs |-> None]
    /\ moved = {}
    /\ ownRefused = FALSE
    /\ stolen = FALSE

(* isLive: id, на котором реестр видит процесс, и старый id, ещё           *)
(* не перенесённый.                                                        *)
Live(id) ==
    \/ \E p \in Procs : seen[p] # 0 /\ IdAt(p, seen[p]) = id
    \/ \E p \in Procs : also[p] # 0 /\ IdAt(p, also[p]) = id
    \/ \E m \in goingOn : m[1] = id

(* trackerAgent / callerLeaseHolder: имя звонящего. Codex назван нитью     *)
(* вызова, когда цикл видел её на окне.                                    *)
Named(p) == cycled /\ rowed[p] /\ (p \in Codex => seen[p] = pos[p])
NameOf(p) == IF p \in Codex THEN IdAt(p, pos[p]) ELSE IdAt(p, seen[p])

(* Правило 1: стол помнит, кого перенёс, и вызов, названный старым id,     *)
(* пишет держателем новый. Цепочку из двух /clear мир MC не строит.        *)
Resolved(id) == IF \E m \in moved : m[1] = id
                THEN (CHOOSE m \in moved : m[1] = id)[2] ELSE id

(* Правило 2: держатель, который сейчас переезжает к звонящему, — сам      *)
(* звонящий.                                                               *)
GoesOnAs(held, me) == \E m \in goingOn : m[1] = held /\ m[2] = me

(* Правило 3 (CodexRules): держатель, которого цикл видел на окне          *)
(* звонящего рядом с его нитью, — сам звонящий: хуки ещё держат окно       *)
(* на прежней нити.                                                        *)
OwnWindow(held, p) ==
    CodexRules /\ p \in Codex /\ also[p] # 0 /\ IdAt(p, also[p]) = held

----------------------------------------------------------------------------
(* Мир *)

Clear(p) ==
    /\ alive[p] /\ pos[p] < Len(IdsOf[p])
    /\ pos' = [pos EXCEPT ![p] = @ + 1]
    /\ UNCHANGED <<alive, wrote, seen, also, rowed, cycled, known, goingOn,
                   pending, handing, holder, status, req, moved, ownRefused,
                   stolen, memory>>

(* Codex записывает нынешнюю нить: первый ход или /rename.                 *)
Write(p) ==
    /\ p \in Codex /\ alive[p] /\ wrote[p] # pos[p]
    /\ wrote' = [wrote EXCEPT ![p] = pos[p]]
    /\ UNCHANGED <<pos, alive, seen, also, rowed, cycled, known, goingOn,
                   pending, handing, holder, status, req, moved, ownRefused,
                   stolen, memory>>

Die(p) ==
    /\ alive[p]
    /\ alive' = [alive EXCEPT ![p] = FALSE]
    /\ req' = [req EXCEPT ![p] = None]
    /\ UNCHANGED <<pos, wrote, seen, also, rowed, cycled, known, goingOn,
                   pending, handing, holder, status, moved, ownRefused,
                   stolen, memory>>

----------------------------------------------------------------------------
(* Цикл helper *)

(* На каком id цикл видит процесс: Claude Code — на нынешнем, окно         *)
(* Codex — на последней записанной нити.                                   *)
Shown(p) ==
    IF ~alive[p] THEN 0
    ELSE IF p \notin Codex THEN pos[p]
    ELSE wrote[p]

(* Окно, которое цикл видит на нити не той, что помнит, переезжает.        *)
(* Окно Codex цикл может видеть и на прежней нити рядом с новой (stay):    *)
(* тогда переезда нет и память стоит.                                      *)
Moving == {q \in Procs : Shown(q) # 0 /\ known[q] \notin {0, Shown(q)}}

MovesOf(stay) ==
    {<<IdAt(p, known[p]), IdAt(p, Shown(p))>> : p \in Moving \ stay}

Observe ==
    /\ ~handing
    /\ \E stay \in SUBSET (Moving \cap Codex) :
         LET moves == MovesOf(stay) IN
         /\ seen' = [p \in Procs |-> Shown(p)]
         /\ also' = [p \in Procs |-> IF p \in stay THEN known[p] ELSE 0]
         /\ rowed' = alive
         \* Память Codex забывает ушедшее окно и держит нить, пока окно ни
         \* на какой не стоит.
         /\ known' = [p \in Procs |->
                        IF p \in stay THEN known[p]
                        ELSE IF p \in Codex
                        THEN IF ~alive[p] THEN 0
                             ELSE IF Shown(p) # 0 THEN Shown(p) ELSE known[p]
                        ELSE IF alive[p] THEN pos[p] ELSE known[p]]
         /\ cycled' = TRUE
         /\ goingOn' = {m \in moves : CodexRules \/ ProcOf(m[1]) \notin Codex}
         /\ pending' = moves
         /\ handing' = (moves # {})
    /\ UNCHANGED <<pos, alive, wrote, holder, status, req, moved, ownRefused,
                   stolen, memory>>

(* rekeyHolder: всё, что держал старый id, переходит к новому, и память   *)
(* о нём тоже: heldBy закрытой задачи и её строки архива, heldBefore       *)
(* (задача 182).                                                           *)
Renamed(id, m) == IF id = m[1] THEN m[2] ELSE id

Hand(m) ==
    /\ m \in pending
    /\ holder' = [i \in Items |-> Renamed(holder[i], m)]
    /\ heldBy' = [i \in Items |-> Renamed(heldBy[i], m)]
    /\ heldBefore' = [i \in Items |-> {Renamed(id, m) : id \in heldBefore[i]}]
    /\ pending' = pending \ {m}
    /\ moved' = moved \cup {m}
    /\ UNCHANGED <<pos, alive, wrote, seen, also, rowed, cycled, known,
                   goingOn, handing, status, req, ownRefused, stolen>>

(* handedOn, в defer: старые id больше не живы.                            *)
HandedOn ==
    /\ handing /\ pending = {}
    /\ goingOn' = {}
    /\ handing' = FALSE
    /\ UNCHANGED <<pos, alive, wrote, seen, also, rowed, cycled, known,
                   pending, holder, status, req, moved, ownRefused, stolen,
                   memory>>

Restart ==
    /\ AllowRestart
    /\ seen' = [p \in Procs |-> 0]
    /\ rowed' = [p \in Procs |-> FALSE]
    /\ cycled' = FALSE
    \* Память в SQLite пишется после цикла: переезд, который трекер
    \* не успел перенести, первый цикл после запуска найдёт снова. Память
    \* окон Codex без CodexOnDisk пропадает.
    /\ known' = [p \in Procs |->
                   IF p \in Codex /\ ~CodexOnDisk THEN 0
                   ELSE IF \E m \in pending : ProcOf(m[1]) = p
                        THEN CHOOSE k \in 1..Len(IdsOf[p]) :
                               \E m \in pending : m[1] = IdAt(p, k)
                        ELSE known[p]]
    /\ goingOn' = {}
    /\ pending' = {}
    /\ handing' = FALSE
    /\ also' = [p \in Procs |-> 0]
    /\ req' = [p \in Procs |-> None]
    /\ moved' = {}
    \* Память о держателях лежит в заголовках и архиве, на диске.
    /\ UNCHANGED <<pos, alive, wrote, holder, status, ownRefused, stolen,
                   memory>>

----------------------------------------------------------------------------
(* Вызов сессии: take_task (working), set_task review или open *)

AgentStatuses(i) ==
    IF i = E THEN {"working", "open"} ELSE {"working", "review", "open"}

(* setTaskStatus до стола: держатель, живой и не звонящий, — отказ taken.  *)
(* Звонящего код читает со стола вместе с держателем (holder(of:for:)).   *)
Check(p, i, s) ==
    /\ alive[p] /\ req[p] = None /\ Named(p)
    /\ s \in AgentStatuses(i)
    /\ LET me == IF HandOverRules THEN Resolved(NameOf(p)) ELSE NameOf(p)
           held == holder[i]
       IN IF held # None /\ held # me /\ Live(held)
             /\ ~(HandOverRules /\ GoesOnAs(held, me))
             /\ ~OwnWindow(held, p)
          THEN /\ ownRefused' = (ownRefused \/ ProcOf(held) = p)
               /\ UNCHANGED <<req, stolen>>
          ELSE /\ req' = [req EXCEPT ![p] = [item |-> i, st |-> s, me |-> me,
                                              expecting |-> held]]
               /\ UNCHANGED <<ownRefused, stolen>>
    /\ UNCHANGED <<pos, alive, wrote, seen, also, rowed, cycled, known,
                   goingOn, pending, handing, holder, status, moved, memory>>

(* agentStatus на столе. Закрытая и отложенная задача — отказ: отложенную *)
(* поднимает в план только владелец (задача 76). Отпущенная (open) и       *)
(* перехваченная у ушедшего держателя (working) задача запоминает его      *)
(* в heldBefore (задача 182).                                              *)
Remember(i, held) ==
    IF held = None THEN heldBefore
    ELSE [heldBefore EXCEPT ![i] = @ \cup {held}]

Apply(p) ==
    /\ req[p] # None
    /\ LET r0 == req[p]
           r == IF HandOverRules THEN [r0 EXCEPT !.me = Resolved(r0.me)] ELSE r0
           i == r.item
           held == holder[i]
       IN \/ /\ i \in Tasks /\ status[i] \in {"done", "deferred"}
             /\ UNCHANGED <<holder, status, ownRefused, stolen, heldBefore>>
          \/ /\ ~(i \in Tasks /\ status[i] \in {"done", "deferred"})
             /\ held # None /\ held # r.me /\ held # r.expecting
             /\ ownRefused' = (ownRefused \/ ProcOf(held) = p)
             /\ UNCHANGED <<holder, status, stolen, heldBefore>>
          \/ /\ ~(i \in Tasks /\ status[i] \in {"done", "deferred"})
             /\ ~(held # None /\ held # r.me /\ held # r.expecting)
             /\ status' = [status EXCEPT ![i] = r.st]
             /\ holder' = [holder EXCEPT ![i] =
                             CASE r.st = "working" -> r.me
                               [] r.st = "open" -> None
                               [] OTHER -> held]
             /\ heldBefore' =
                  CASE r.st = "open" -> Remember(i, held)
                    [] r.st = "working" /\ held # r.me -> Remember(i, held)
                    [] OTHER -> heldBefore
             /\ stolen' = (stolen \/
                    (r.st = "working" /\ held # None /\ ProcOf(held) # p
                     /\ alive[ProcOf(held)]))
             /\ UNCHANGED ownRefused
    /\ req' = [req EXCEPT ![p] = None]
    /\ UNCHANGED <<pos, alive, wrote, seen, also, rowed, cycled, known,
                   goingOn, pending, handing, moved, heldBy>>

----------------------------------------------------------------------------
(* Владелец *)

(* release: эпик теряет ведущего, его задачи у того же держателя — тоже;   *)
(* working становится open. Отпущенные помнят ведущего (задача 182).      *)
Release ==
    /\ holder[E] # None
    /\ LET h == holder[E] IN
         /\ holder' = [i \in Items |->
                         IF i = E \/ (EpicOf(i) = E /\ holder[i] = h) THEN None
                         ELSE holder[i]]
         /\ heldBefore' = [i \in Items |->
                         IF i = E \/ (EpicOf(i) = E /\ holder[i] = h)
                         THEN heldBefore[i] \cup {h} ELSE heldBefore[i]]
         /\ status' = [i \in Items |->
                         IF i = E THEN "open"
                         ELSE IF EpicOf(i) = E /\ holder[i] = h
                                 /\ status[i] = "working"
                              THEN "open" ELSE status[i]]
    /\ UNCHANGED <<pos, alive, wrote, seen, also, rowed, cycled, known,
                   goingOn, pending, handing, req, moved, ownRefused, stolen,
                   heldBy>>

(* releaseHolder (задача 193): владелец удалил сессию, и всё, что держал   *)
(* её id, отпущено — эпик, как Release, задача в работе — в open, на       *)
(* сдаче так и ждёт. Окно зовёт его после удаления, когда процесса уже    *)
(* нет; модель позволяет и живого держателя — шире, чем бывает в коде.    *)
(* Удалённую сессию задачи не помнят: её Беседы больше нет.               *)
ReleaseHolder(h) ==
    /\ \E i \in Items : holder[i] = h
    /\ holder' = [i \in Items |-> IF holder[i] = h THEN None ELSE holder[i]]
    /\ status' = [i \in Items |->
                    IF holder[i] = h /\ (i = E \/ status[i] = "working")
                    THEN "open" ELSE status[i]]
    /\ UNCHANGED <<pos, alive, wrote, seen, also, rowed, cycled, known,
                   goingOn, pending, handing, req, moved, ownRefused, stolen,
                   memory>>

(* setStatus: done снимает держателя и запоминает его в heldBy; open       *)
(* и deferred отпускают задачу, и её держатель уходит в heldBefore, как    *)
(* и heldBy закрытой задачи, открытой снова (задача 182). Прежняя строка   *)
(* модели «done держателя оставляет» расходилась с кодом: закрытие         *)
(* снимало session и до задачи 182.                                        *)
OwnerSets(i, s) ==
    /\ i \in Tasks /\ s \in {"open", "done", "deferred"} /\ status[i] # s
    /\ status' = [status EXCEPT ![i] = s]
    /\ holder' = [holder EXCEPT ![i] = None]
    /\ heldBy' = [heldBy EXCEPT ![i] = IF s = "done" THEN holder[i] ELSE None]
    /\ heldBefore' =
         IF s = "done" THEN heldBefore
         ELSE [heldBefore EXCEPT ![i] =
                 @ \cup ({holder[i], heldBy[i]} \ {None})]
    /\ UNCHANGED <<pos, alive, wrote, seen, also, rowed, cycled, known,
                   goingOn, pending, handing, req, moved, ownRefused, stolen>>

----------------------------------------------------------------------------

(* Отложенную задачу никто не держит: агент её не берёт, а «отложить»      *)
(* владельца отпускает держателя (задача 76).                              *)
DeferredHeldByNobody ==
    \A i \in Tasks : status[i] = "deferred" => holder[i] = None

Next ==
    \/ \E p \in Procs : Clear(p) \/ Write(p) \/ Die(p) \/ Apply(p)
    \/ \E p \in Procs, i \in Items, s \in Statuses : Check(p, i, s)
    \/ Observe
    \/ \E m \in pending : Hand(m)
    \/ HandedOn
    \/ Restart
    \/ Release
    \/ \E h \in Ids : ReleaseHolder(h)
    \/ \E i \in Tasks, s \in {"open", "done", "deferred"} : OwnerSets(i, s)

Spec == Init /\ [][Next]_vars

----------------------------------------------------------------------------
(* Свойства *)

(* Сессии не отказывают в задаче из-за неё самой: держатель — её же        *)
(* процесс под прежним id. Иначе ведущий после /clear слышит tracker_taken *)
(* о своём эпике и, как велят инструкции сервера, бросает работу.          *)
NoOwnRefusal == ~ownRefused

(* Задачу живого процесса не берёт другой процесс, пока её не отпустили.  *)
NoStealFromLive == ~stolen

(* Когда цикл всё перенёс и реестр видит каждый живой процесс под          *)
(* нынешним id и только под ним, живой процесс держит свои задачи под      *)
(* нынешним id.                                                            *)
Settled ==
    /\ ~handing /\ cycled
    /\ \A p \in Procs : alive[p] => seen[p] = pos[p] /\ also[p] = 0

NoStrandedHold ==
    Settled =>
      \A i \in Items : holder[i] # None /\ alive[ProcOf(holder[i])] =>
         holder[i] = IdAt(ProcOf(holder[i]), pos[ProcOf(holder[i])])

(* Нынешний id процесса, которому принадлежит id.                          *)
Current(id) == IdAt(ProcOf(id), pos[ProcOf(id)])

(* Задача 182: живой процесс помнит закрытые и отпущенные задачи под       *)
(* нынешним id, как держит свои (NoStrandedHold): иначе после /clear       *)
(* его Беседа теряет выполненные задачи и папки отпущенных.               *)
NoStrandedMemory ==
    Settled =>
      \A i \in Items :
        /\ heldBy[i] # None /\ alive[ProcOf(heldBy[i])] =>
             heldBy[i] = Current(heldBy[i])
        /\ \A id \in heldBefore[i] : alive[ProcOf(id)] => id = Current(id)
=============================================================================
