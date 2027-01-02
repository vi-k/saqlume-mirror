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
(*    heldBefore — кто держал её и отпустил (held_before заголовка и       *)
(*    строки архива). Архив модель не строит: строка архива несёт heldBy   *)
(*    и heldBefore закрытой задачи, перенос (rekeyHolder) правит их так    *)
(*    же, как заголовок, во всех трекерах helper, а возврат из архива      *)
(*    берёт их из строки; модель держит их у задачи, и они переживают      *)
(*    закрытие. Закрывает задачу в модели только владелец: done сессии,    *)
(*    в том числе ведущего эпика, и приёмка этапа пишут heldBy так же,     *)
(*    держателем задачи в миг закрытия, а не звонящим;                     *)
(*  - /resume старой беседы в другом процессе — тот же /clear этого        *)
(*    процесса, только на id, который уже был у другого: один id стоит в   *)
(*    IdsOf двух процессов (задача 179). Чей id сейчас, говорит pos.       *)
(*    Переезд и перенос помнят процесс, к которому id ушёл (третий элемент *)
(*    moved и pending): с ProcessRule стол подменяет id вызова только      *)
(*    для вызовов из этого процесса;                                       *)
(*  - спящий держатель (задача 277, Sleeping): процесс выгрузили, а серый  *)
(*    ряд его беседы свой (slept). Ряды снимка обновляет цикл (grey).      *)
(*    Для трекера спящий жив (trackerLive, LiveHelperDaemon.asleep):       *)
(*    перехват у него — tracker_taken, как у живого. С записанным          *)
(*    процессом, который не идёт, держатель жив по id, только если под     *)
(*    тем же id не идёт другой процесс (правило задачи 179). Беседу,       *)
(*    открытую в другом процессе (Clear на её id), серый ряд больше        *)
(*    не несёт. Чужая выгруженная беседа для трекера ушедшая — это Die.   *)
(*    Выгрузка бывает и раньше, чем цикл увидел новый id после /clear:     *)
(*    тогда свой серый ряд несёт новый id, а память «ряд → беседа» —       *)
(*    прежний, и цикл переносит держателя по серому ряду, как по живому    *)
(*    (первое ревью кода задачи 277, находка 6). Старый id такого переезда *)
(*    жив до переноса (goingOn), и процесс, открывший его /resume, не      *)
(*    усыновляет держателя, пока перенос не прошёл.                        *)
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
    CodexOnDisk, \* память окон Codex в SQLite, в коде с 2026-12-02
    ProcessRule, \* перенос — по процессу вызова, в коде с задачи 179
    HolderProcess, \* держатель — пара «id, процесс» (проект задачи 179)
    Shared,      \* две живые сессии в одной беседе: /resume открытой
    Sleeping     \* сессию выгружают, и её беседа спит (задача 277)

Items == {E, T, L}
Tasks == {T, L}
EpicOf(i) == IF i = T THEN E ELSE None

Ids == UNION {{IdsOf[p][k] : k \in 1..Len(IdsOf[p])} : p \in Procs}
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
    goingOn,  \* переезды, старые id которых живы до переноса:
              \* <<from, to, процесс>>
    pending,  \* переезды цикла, которые трекер ещё не перенёс:
              \* <<from, to, процесс>>
    handing,  \* цикл переносит: следующий цикл ждёт
    also,     \* реестр: прежняя нить, на которой цикл видел окно Codex
              \* рядом с нынешней; 0 — нет
    holder,   \* держатель задачи (session заголовка) или None
    heldBy,   \* кто держал задачу, когда её закрыли (held_by), или None
    heldBefore, \* кто держал задачу и отпустил её (held_before)
    hproc,    \* процесс держателя (session_process заголовка) или None;
              \* на диске, перезапуск helper его не теряет
    status,   \* статус задачи; у эпика — "open" или "working"
    req,      \* вызов сессии в пути: None или запись
    moved,    \* переносы, сделанные столом с запуска helper:
              \* <<from, to, процесс>>
    ownRefused, \* призрак: сессии отказали из-за её же процесса
    seenRefused, \* призрак: стол отказал держателю, которого вызов видел
    stolen,   \* призрак: задачу живого процесса взял другой
    takenBy,  \* призрак: процесс, который последним взял задачу. Чей
              \* держатель, по id не скажешь: после /resume в другом
              \* процессе один id был у двух. Без держателя — None:
              \* свойства читают его только у задачи с держателем, а память
              \* об ушедшем множила состояния (задача 250)
    slept,    \* мир: процесс выгружен, серый ряд его беседы свой
    grey      \* снимок: индекс id, который серый ряд процесса несёт; 0 —
              \* ряда нет

vars == <<pos, alive, wrote, seen, also, rowed, cycled, known, goingOn,
          pending, handing, holder, hproc, heldBy, heldBefore, status, req, moved,
          ownRefused, seenRefused, stolen, takenBy, slept, grey>>

(* Память о прежних держателях: шаг, который её не трогает, держит её.    *)
memory == <<heldBy, heldBefore>>

(* Спящие: мир и серые ряды снимка (задача 277).                           *)
sleepers == <<slept, grey>>

(* Процесс p уже назывался id или называется им сейчас. После /resume в    *)
(* другом процессе id был у двух процессов.                                *)
HasBeen(p, id) == \E k \in 1..pos[p] : IdAt(p, k) = id

TypeOK ==
    /\ \A p \in Procs : pos[p] \in 1..Len(IdsOf[p])
    /\ alive \in [Procs -> BOOLEAN]
    /\ \A p \in Procs : wrote[p] \in 0..Len(IdsOf[p])
    /\ \A p \in Procs : seen[p] \in 0..Len(IdsOf[p])
    /\ rowed \in [Procs -> BOOLEAN]
    /\ \A p \in Procs : known[p] \in 0..Len(IdsOf[p])
    /\ \A p \in Procs : also[p] \in 0..Len(IdsOf[p])
    /\ cycled \in BOOLEAN
    /\ goingOn \subseteq (Ids \X Ids \X Procs)
    /\ moved \subseteq (Ids \X Ids \X Procs)
    /\ pending \subseteq (Ids \X Ids \X Procs)
    /\ handing \in BOOLEAN
    /\ holder \in [Items -> Ids \cup {None}]
    /\ heldBy \in [Items -> Ids \cup {None}]
    /\ heldBefore \in [Items -> SUBSET Ids]
    /\ hproc \in [Items -> Procs \cup {None}]
    /\ status \in [Items -> Statuses]
    /\ \A p \in Procs : req[p] = None \/ req[p].item \in Items
    /\ takenBy \in [Items -> Procs \cup {None}]
    /\ slept \in [Procs -> BOOLEAN]
    /\ \A p \in Procs : ~(alive[p] /\ slept[p])
    /\ \A p \in Procs : grey[p] \in 0..Len(IdsOf[p])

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
    /\ hproc = [i \in Items |-> None]
    /\ status = [i \in Items |-> "open"]
    /\ req = [p \in Procs |-> None]
    /\ moved = {}
    /\ ownRefused = FALSE
    /\ seenRefused = FALSE
    /\ stolen = FALSE
    /\ takenBy = [i \in Items |-> None]
    /\ slept = [p \in Procs |-> FALSE]
    /\ grey = [p \in Procs |-> 0]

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
(* пишет держателем новый. С ProcessRule — только вызов из процесса,      *)
(* к которому id ушёл: тот же id из другого процесса — беседа, открытая   *)
(* там /resume, и она пишет себя. Цепочку из двух /clear мир MC           *)
(* не строит.                                                              *)
HandedFor(id, p) == {m \in moved : m[1] = id /\ (ProcessRule => m[3] = p)}
Resolved(id, p) == IF HandedFor(id, p) # {}
                   THEN (CHOOSE m \in HandedFor(id, p) : TRUE)[2] ELSE id

(* Правило 2: держатель, который сейчас переезжает к звонящему, — сам      *)
(* звонящий. С ProcessRule — пока стол его не перенёс: после переноса      *)
(* старым id держит уже другой процесс, открывший беседу /resume.          *)
GoesOnAs(held, me) ==
    \E m \in goingOn :
        /\ m[1] = held /\ m[2] = me
        /\ ProcessRule => ~\E o \in moved : o[1] = held /\ o[3] = m[3]

(* Правило 3 (CodexRules): держатель, которого цикл видел на окне          *)
(* звонящего рядом с его нитью, — сам звонящий: хуки ещё держат окно       *)
(* на прежней нити.                                                        *)
OwnWindow(held, p) ==
    CodexRules /\ p \in Codex /\ also[p] # 0 /\ IdAt(p, also[p]) = held

(* Старый id держателя уезжает от его же процесса (goingOn): процесс       *)
(* перешёл к новой беседе и спит в её сером ряду, а перенос ещё не прошёл. *)
(* Без выгрузки процесс такого переезда реестр видит, и правило ничего     *)
(* не меняет: переезд берётся из ряда, который несёт процесс.              *)
GoesOnFrom(i) ==
    \E m \in goingOn : m[1] = holder[i] /\ m[3] = hproc[i]

(* HolderProcess: держатель i — звонящего p, названного me. Процесс         *)
(* держателя, который реестр видит живым, — по процессу при любом id;      *)
(* мёртвый — по id: беседу открыли заново, и звонящий её усыновляет. Но    *)
(* не тот, чей старый id уезжает от своего процесса (GoesOnFrom): процесс  *)
(* спит в новой беседе, а /resume открыл прежнюю. Без процесса — по id,    *)
(* как раньше.                                                             *)
MineAt(i, p, me) ==
    IF hproc[i] # None
    THEN hproc[i] = p \/ (~rowed[hproc[i]] /\ ~GoesOnFrom(i) /\ holder[i] = me)
    ELSE holder[i] = me

(* Спит ли id: серый ряд последнего снимка несёт его беседу (asleep).      *)
Asleep(id) == \E p \in Procs : grey[p] # 0 /\ IdAt(p, grey[p]) = id

(* Под id реестр видит идущий процесс (processUnder).                      *)
Under(id) == \E q \in Procs : rowed[q] /\ seen[q] # 0 /\ IdAt(q, seen[q]) = id

(* Жив ли держатель: его процесс, если он известен, иначе его id. Спящий   *)
(* жив (задача 277): без процесса — по id; с записанным процессом, который *)
(* не идёт, — по id, если под ним не идёт другой процесс (heardLive,       *)
(* правило задачи 179), или пока его старый id уезжает от него             *)
(* (GoesOnFrom; isLive кода видит goingOn).                                *)
HeldLive(i) ==
    IF hproc[i] # None
    THEN \/ rowed[hproc[i]]
         \/ GoesOnFrom(i)
         \/ Asleep(holder[i]) /\ ~Under(holder[i])
    ELSE Live(holder[i]) \/ Asleep(holder[i])

----------------------------------------------------------------------------
(* Мир *)

(* /resume берёт беседу, которую её процесс уже оставил (/clear) или с     *)
(* которой умер: одну беседу два живых процесса разом модель не ведёт.     *)
(* Беседу, которая спит, /resume открывает здесь: серый ряд её больше      *)
(* не несёт, её процесс — этот.                                            *)
Clear(p) ==
    /\ alive[p] /\ pos[p] < Len(IdsOf[p])
    /\ ~Shared => ~\E q \in Procs \ {p} : alive[q] /\ IdAt(q, pos[q]) = IdAt(p, pos[p] + 1)
    /\ pos' = [pos EXCEPT ![p] = @ + 1]
    /\ slept' = [q \in Procs |->
                   IF slept[q] /\ IdAt(q, pos[q]) = IdAt(p, pos[p] + 1) THEN FALSE
                   ELSE slept[q]]
    /\ UNCHANGED <<alive, wrote, seen, also, rowed, cycled, known, goingOn,
                   pending, handing, holder, hproc, status, req, moved, ownRefused, seenRefused,
                   stolen, memory, takenBy, grey>>

(* Codex записывает нынешнюю нить: первый ход или /rename.                 *)
Write(p) ==
    /\ p \in Codex /\ alive[p] /\ wrote[p] # pos[p]
    /\ wrote' = [wrote EXCEPT ![p] = pos[p]]
    /\ UNCHANGED <<pos, alive, seen, also, rowed, cycled, known, goingOn,
                   pending, handing, holder, hproc, status, req, moved, ownRefused, seenRefused,
                   stolen, memory, takenBy, sleepers>>

(* Умирает и спящий: его серый ряд убрали.                                 *)
Die(p) ==
    /\ alive[p] \/ slept[p]
    /\ alive' = [alive EXCEPT ![p] = FALSE]
    /\ slept' = [slept EXCEPT ![p] = FALSE]
    /\ req' = [req EXCEPT ![p] = None]
    /\ UNCHANGED <<pos, wrote, seen, also, rowed, cycled, known, goingOn,
                   pending, handing, holder, hproc, status, moved, ownRefused, seenRefused,
                   stolen, memory, takenBy, grey>>

(* Выгрузка (задача 277): процесса нет, его беседа спит в своём сером      *)
(* ряду. Claude Code — когда угодно, и раньше, чем цикл увидел новый id    *)
(* после /clear: тогда переносит цикл по серому ряду (Observe). Окно Codex *)
(* — только когда цикл видит его на нынешней нити и всё перенёс: переезд   *)
(* нити по серому ряду модель не строит (README).                          *)
Sleep(p) ==
    /\ Sleeping
    /\ alive[p]
    /\ p \in Codex => seen[p] = pos[p] /\ also[p] = 0 /\ ~handing
    /\ alive' = [alive EXCEPT ![p] = FALSE]
    /\ slept' = [slept EXCEPT ![p] = TRUE]
    /\ req' = [req EXCEPT ![p] = None]
    /\ UNCHANGED <<pos, wrote, seen, also, rowed, cycled, known, goingOn,
                   pending, handing, holder, hproc, status, moved, ownRefused, seenRefused,
                   stolen, memory, takenBy, grey>>

----------------------------------------------------------------------------
(* Цикл helper *)

(* На каком id цикл видит процесс: Claude Code — на нынешнем, окно         *)
(* Codex — на последней записанной нити.                                   *)
Shown(p) ==
    IF ~alive[p] THEN 0
    ELSE IF p \notin Codex THEN pos[p]
    ELSE wrote[p]

(* Какой id несёт ряд процесса: живой — тот, на котором его видит цикл;    *)
(* свой серый ряд выгруженного Claude Code — его беседу. Ряд и задание —   *)
(* те же, что у живого, и память «ряд → беседа» их узнаёт                  *)
(* (ClaudeRowConversations, первое ревью кода задачи 277, находка 6).      *)
Carried(p) ==
    IF Shown(p) # 0 THEN Shown(p)
    ELSE IF slept[p] /\ p \notin Codex THEN pos[p] ELSE 0

(* Окно, которое цикл видит на нити не той, что помнит, переезжает, и ряд  *)
(* Claude Code, живой или серый, с беседой не той, что помнит память.      *)
(* Окно Codex цикл может видеть и на прежней нити рядом с новой (stay):    *)
(* тогда переезда нет и память стоит.                                      *)
Moving == {q \in Procs : Carried(q) # 0 /\ known[q] \notin {0, Carried(q)}}

(* Беседу, которую другой ряд несёт и нёс прошлый цикл, переезд не        *)
(* трогает: она того ряда (ClaudeRowConversations, окно-зритель). Ряд,      *)
(* взявший её только в этом цикле, — /resume там, и переезд идёт (первое   *)
(* ревью задачи 179). Мир MC двух процессов на одном id не строит, так что  *)
(* условие здесь — ради сверки с кодом.                                     *)
CarriedBefore(p, id) ==
    \E q \in Procs \ {p} :
        /\ Shown(q) # 0 /\ IdAt(q, Shown(q)) = id
        /\ seen[q] # 0 /\ IdAt(q, seen[q]) = id

MovesOf(stay) ==
    {<<IdAt(p, known[p]), IdAt(p, Carried(p)), p>> :
        p \in {q \in Moving \ stay :
                 HolderProcess \/ ~CarriedBefore(q, IdAt(q, known[q]))}}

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
                        ELSE IF alive[p] \/ slept[p] THEN pos[p] ELSE known[p]]
         /\ cycled' = TRUE
         /\ goingOn' = {m \in moves : CodexRules \/ m[3] \notin Codex}
         /\ pending' = moves
         /\ handing' = (moves # {})
         \* Серые ряды снимка: беседа выгруженного — та, на которой он
         \* стоял (окно Codex — записанная нить).
         /\ grey' = [p \in Procs |->
                       IF ~slept[p] THEN 0
                       ELSE IF p \in Codex THEN wrote[p] ELSE pos[p]]
    /\ UNCHANGED <<pos, alive, wrote, holder, hproc, status, req, moved, ownRefused, seenRefused,
                   stolen, memory, takenBy, slept>>

(* rekeyHolder: всё, что держал старый id, переходит к новому, и память   *)
(* о нём тоже: heldBy закрытой задачи и её строки архива, heldBefore       *)
(* (задача 182). Items — пункты всех трекеров, что знает helper: и тех,    *)
(* чей стол он после перезапуска ещё не открыл (TrackerState.projects,     *)
(* второе ревью задачи 182, находка 2). Трекер недоступного проекта (диск  *)
(* отключён) получает перенос долгом и пишет его первым, когда вернётся   *)
(* (третье ревью, находка 2): для модели это тот же мгновенный Hand.       *)
(* Стол забывает прежний перенос нового id: он снова чей-то               *)
(* id. С ProcessRule — только перенос того же процесса (его /resume        *)
(* назад), и id, который процесс оставляет, переносится раньше, чем        *)
(* другой процесс на него переезжает: иначе держатель возобновившей        *)
(* беседы ушёл бы следом.                                                  *)
Renamed(id, m) == IF id = m[1] THEN m[2] ELSE id

Hand(m) ==
    /\ m \in pending
    \* HolderProcess: все переезды цикла разом (HandAll).
    /\ ~HolderProcess
    /\ ProcessRule => ~\E o \in pending : o # m /\ o[1] = m[2]
    /\ holder' = [i \in Items |-> Renamed(holder[i], m)]
    /\ heldBy' = [i \in Items |-> Renamed(heldBy[i], m)]
    /\ heldBefore' = [i \in Items |-> {Renamed(id, m) : id \in heldBefore[i]}]
    /\ pending' = pending \ {m}
    /\ moved' = {o \in moved : ~(o[1] = m[2] /\ (ProcessRule => o[3] = m[3]))}
                 \cup {m}
    /\ UNCHANGED <<pos, alive, wrote, seen, also, rowed, cycled, known,
                   goingOn, handing, hproc, status, req, ownRefused, seenRefused, stolen, takenBy,
                   sleepers>>

(* Перенос одного переезда цикла. *)
HandOne == \E m \in pending : Hand(m)

(* HolderProcess: переезды цикла — одним отображением (задача 179, второе  *)
(* решение, пункт 18). Держимое переходит по процессу, старый id не ищут;  *)
(* память (heldBy, heldBefore) — по старому id, но всё сразу: кольцо        *)
(* A → B, B → A — обмен, и каждая запись встаёт под нынешний id своего     *)
(* процесса, а не уезжает дважды. Процесса память не несёт: она уезжает,   *)
(* только когда старый id покидает один процесс и никакой другой живой     *)
(* его не несёт; иначе ничто не говорит, чья она, и она остаётся под id    *)
(* (пятое ревью задачи 179; `rekeyHolders`, `bare`). Носителя смотрят по  *)
(* снимку цикла (rowed, seen), как Swift по его списку сессий: процесс,    *)
(* умерший между Observe и HandAll, всё ещё несёт id (шестое ревью).       *)
(* Не прогонялось (слово владельца 2026-12-08: прогоны остановлены до      *)
(* эпика 138).                                                             *)
CarriedElsewhere(id, p) ==
    \E q \in Procs \ {p} : rowed[q] /\ seen[q] # 0 /\ IdAt(q, seen[q]) = id

RenamedBy(id, ms) ==
    LET leaving == {m \in ms : m[1] = id} IN
    IF Cardinality(leaving) = 1
       /\ ~CarriedElsewhere(id, (CHOOSE m \in leaving : TRUE)[3])
    THEN (CHOOSE m \in leaving : TRUE)[2] ELSE id

HandAll ==
    /\ HolderProcess /\ pending # {}
    /\ holder' = [i \in Items |->
                    IF \E m \in pending : m[3] = hproc[i]
                    THEN (CHOOSE m \in pending : m[3] = hproc[i])[2]
                    ELSE holder[i]]
    /\ heldBy' = [i \in Items |-> RenamedBy(heldBy[i], pending)]
    /\ heldBefore' = [i \in Items |-> {RenamedBy(id, pending) : id \in heldBefore[i]}]
    /\ pending' = {}
    /\ moved' = {o \in moved : ~\E m \in pending : o[1] = m[2] /\ (ProcessRule => o[3] = m[3])}
                 \cup pending
    /\ UNCHANGED <<pos, alive, wrote, seen, also, rowed, cycled, known,
                   goingOn, handing, hproc, status, req, ownRefused, seenRefused, stolen, takenBy,
                   sleepers>>

(* Перенос переездов цикла: по одному без HolderProcess, разом с ним.     *)
(* Одно действие, чтобы покрытие TLC требовало перенос в каждом мире, а не *)
(* прощало тот из двух, которого мир не знает (задача 250).                *)
Handing == IF HolderProcess THEN HandAll ELSE HandOne

(* handedOn, в defer: старые id больше не живы. Без ProcessRule стол       *)
(* забывает и перенос id, который этот цикл видит живым                    *)
(* (forgetTheHandOvers): беседу открыли /resume в другом процессе. С ним   *)
(* перенос держится: вызов чужого процесса он и так не трогает.            *)
HandedOn ==
    /\ handing /\ pending = {}
    /\ goingOn' = {}
    /\ handing' = FALSE
    /\ moved' = IF ProcessRule THEN moved
                ELSE {o \in moved : ~\E q \in Procs : seen[q] # 0 /\ IdAt(q, seen[q]) = o[1]}
    /\ UNCHANGED <<pos, alive, wrote, seen, also, rowed, cycled, known,
                   pending, holder, hproc, status, req, ownRefused, seenRefused, stolen, memory,
                   takenBy, sleepers>>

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
                   ELSE IF \E m \in pending : m[3] = p
                        THEN CHOOSE k \in 1..Len(IdsOf[p]) :
                               \E m \in pending : m[3] = p /\ m[1] = IdAt(p, k)
                        ELSE known[p]]
    /\ goingOn' = {}
    /\ pending' = {}
    /\ handing' = FALSE
    /\ also' = [p \in Procs |-> 0]
    /\ req' = [p \in Procs |-> None]
    /\ moved' = {}
    \* Снимка нет до первого цикла: серых рядов helper не знает.
    /\ grey' = [p \in Procs |-> 0]
    \* Память о держателях лежит в заголовках и архиве, на диске.
    /\ UNCHANGED <<pos, alive, wrote, holder, hproc, status, ownRefused, seenRefused, stolen,
                   memory, takenBy, slept>>

----------------------------------------------------------------------------
(* Вызов сессии: take_task (working), set_task review, open или deferred,  *)
(* который отпускает держателя, как open (задача 665).                     *)

AgentStatuses(i) ==
    IF i = E THEN {"working", "open"} ELSE {"working", "review", "open", "deferred"}

(* С ProcessRule звонящего, чей id цикл видит уходящим из другого          *)
(* процесса, код не называет, пока цикл не перенёс всё (sessionUnsettled): *)
(* до переноса держатель с этим id — того процесса, не звонящего, а беседа *)
(* открыта /resume посреди цикла.                                          *)
Unsettled(p) ==
    ~HolderProcess /\ ProcessRule /\ \E m \in goingOn : m[1] = NameOf(p) /\ m[3] # p

(* setTaskStatus до стола: держатель, живой и не звонящий, — отказ taken.  *)
(* Звонящего код читает со стола вместе с держателем (holder(of:for:)).   *)
Check(p, i, s) ==
    /\ alive[p] /\ req[p] = None /\ Named(p) /\ ~Unsettled(p)
    /\ s \in AgentStatuses(i)
    /\ LET me == IF HolderProcess THEN NameOf(p)
                 ELSE IF HandOverRules THEN Resolved(NameOf(p), p) ELSE NameOf(p)
           held == holder[i]
       IN IF IF HolderProcess
             THEN held # None /\ ~MineAt(i, p, me) /\ HeldLive(i) /\ ~OwnWindow(held, p)
             ELSE /\ held # None /\ held # me /\ (Live(held) \/ Asleep(held))
                  /\ ~(HandOverRules /\ GoesOnAs(held, me))
                  /\ ~OwnWindow(held, p)
          THEN /\ ownRefused' = (ownRefused \/ takenBy[i] = p)
               /\ UNCHANGED <<req, stolen, seenRefused>>
          ELSE /\ req' = [req EXCEPT ![p] = [item |-> i, st |-> s, me |-> me,
                                              expecting |-> held,
                                              eproc |-> hproc[i],
                                              handed |-> HandedFor(held, p)]]
               /\ UNCHANGED <<ownRefused, seenRefused, stolen>>
    /\ UNCHANGED <<pos, alive, wrote, seen, also, rowed, cycled, known,
                   goingOn, pending, handing, holder, hproc, status, moved, memory,
                   takenBy, sleepers>>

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
           \* С ProcessRule и прочитанный держатель — как звонящий, но только
           \* переносом после чтения: старый id звонящего, перенесённый
           \* столом с тех пор, теперь его новый, а тот же id на столе — уже
           \* беседа, открытая /resume в другом процессе. Перенесённый
           \* до чтения id на столе уже тогда был чужим.
           since == HandedFor(r0.expecting, p) \ r0.handed
           r == IF HolderProcess \/ ~HandOverRules THEN r0
                ELSE IF ProcessRule
                     THEN [r0 EXCEPT !.me = Resolved(r0.me, p),
                                     !.expecting =
                                        IF since # {}
                                        THEN (CHOOSE m \in since : TRUE)[2]
                                        ELSE r0.expecting]
                     ELSE [r0 EXCEPT !.me = Resolved(r0.me, p)]
           i == r.item
           held == holder[i]
           \* HolderProcess: держатель свой по процессу, без процесса — по id;
           \* иначе тот, которого вызов видел, — пара целиком.
           refused == IF HolderProcess
                      THEN /\ held # None
                           /\ hproc[i] # p
                           /\ ~(hproc[i] = None /\ held = r.me)
                           /\ ~(held = r.expecting /\ hproc[i] = r.eproc)
                      ELSE held # None /\ held # r.me /\ held # r.expecting
           \* Стол пишет id, под которым реестр сейчас видит процесс
           \* звонящего: опоздавший вызов старым id не возвращает держателя
           \* назад после переименования.
           named == IF HolderProcess /\ seen[p] # 0 THEN IdAt(p, seen[p]) ELSE r.me
       IN \/ /\ i \in Tasks /\ status[i] \in {"done", "deferred"}
             /\ UNCHANGED <<holder, hproc, status, ownRefused, seenRefused, stolen,
                            heldBefore, takenBy>>
          \/ /\ ~(i \in Tasks /\ status[i] \in {"done", "deferred"})
             /\ refused
             /\ ownRefused' = (ownRefused \/ takenBy[i] = p)
             \* Держатель тот, которого вызов видел, и стол с тех пор этот
             \* id для звонящего не переносил: отказывать не в чем.
             /\ seenRefused' = (seenRefused \/
                    (held = r0.expecting /\ HandedFor(held, p) = r0.handed
                     /\ (HolderProcess => hproc[i] = r0.eproc)))
             /\ UNCHANGED <<holder, hproc, status, stolen, heldBefore, takenBy>>
          \/ /\ ~(i \in Tasks /\ status[i] \in {"done", "deferred"})
             /\ ~refused
             /\ status' = [status EXCEPT ![i] = r.st]
             /\ holder' = [holder EXCEPT ![i] =
                             CASE r.st = "working" -> named
                               [] r.st \in {"open", "deferred"} -> None
                               [] OTHER -> held]
             /\ heldBefore' =
                  CASE r.st \in {"open", "deferred"} -> Remember(i, held)
                    [] r.st = "working" /\ held # r.me -> Remember(i, held)
                    [] OTHER -> heldBefore
             \* Спящий — тоже живой (задача 277).
             /\ stolen' = (stolen \/
                    (r.st = "working" /\ held # None
                     /\ takenBy[i] \notin {None, p}
                     /\ (alive[takenBy[i]] \/ slept[takenBy[i]])))
             /\ takenBy' = CASE r.st = "working" -> [takenBy EXCEPT ![i] = p]
                              [] r.st \in {"open", "deferred"} -> [takenBy EXCEPT ![i] = None]
                              [] OTHER -> takenBy
             /\ hproc' = [hproc EXCEPT ![i] =
                            CASE r.st = "working" -> IF HolderProcess THEN p ELSE None
                              [] r.st \in {"open", "deferred"} -> None
                              [] OTHER -> hproc[i]]
             /\ UNCHANGED <<ownRefused, seenRefused>>
    /\ req' = [req EXCEPT ![p] = None]
    /\ UNCHANGED <<pos, alive, wrote, seen, also, rowed, cycled, known,
                   goingOn, pending, handing, moved, heldBy, sleepers>>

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
         /\ hproc' = [i \in Items |-> IF holder'[i] = None THEN None ELSE hproc[i]]
         /\ takenBy' = [i \in Items |-> IF holder'[i] = None THEN None ELSE takenBy[i]]
         /\ status' = [i \in Items |->
                         IF i = E THEN "open"
                         ELSE IF EpicOf(i) = E /\ holder[i] = h
                                 /\ status[i] = "working"
                              THEN "open" ELSE status[i]]
    /\ UNCHANGED <<pos, alive, wrote, seen, also, rowed, cycled, known,
                   goingOn, pending, handing, req, moved, ownRefused, seenRefused, stolen,
                   heldBy, sleepers>>

(* releaseHolder (задача 193): владелец удалил сессию, и всё, что держал   *)
(* её id, отпущено — эпик, как Release, задача в работе — в open, на       *)
(* сдаче так и ждёт. Окно зовёт его после удаления, когда процесса уже    *)
(* нет; модель позволяет и живого держателя — шире, чем бывает в коде.    *)
(* Удалённую сессию задачи не помнят: её Беседы больше нет.               *)
ReleaseHolder(h) ==
    /\ \E i \in Items : holder[i] = h
    /\ holder' = [i \in Items |-> IF holder[i] = h THEN None ELSE holder[i]]
    /\ hproc' = [i \in Items |-> IF holder[i] = h THEN None ELSE hproc[i]]
    /\ takenBy' = [i \in Items |-> IF holder[i] = h THEN None ELSE takenBy[i]]
    /\ status' = [i \in Items |->
                    IF holder[i] = h /\ (i = E \/ status[i] = "working")
                    THEN "open" ELSE status[i]]
    /\ UNCHANGED <<pos, alive, wrote, seen, also, rowed, cycled, known,
                   goingOn, pending, handing, req, moved, ownRefused, seenRefused, stolen,
                   memory, sleepers>>

(* setStatus: done снимает держателя и запоминает его в heldBy; open       *)
(* и deferred отпускают задачу, и её держатель уходит в heldBefore, как    *)
(* и heldBy закрытой задачи, открытой снова (задача 182). Прежняя строка   *)
(* модели «done держателя оставляет» расходилась с кодом: закрытие         *)
(* снимало session и до задачи 182.                                        *)
OwnerSets(i, s) ==
    /\ i \in Tasks /\ s \in {"open", "done", "deferred"} /\ status[i] # s
    /\ status' = [status EXCEPT ![i] = s]
    /\ holder' = [holder EXCEPT ![i] = None]
    /\ hproc' = [hproc EXCEPT ![i] = None]
    /\ takenBy' = [takenBy EXCEPT ![i] = None]
    /\ heldBy' = [heldBy EXCEPT ![i] = IF s = "done" THEN holder[i] ELSE None]
    /\ heldBefore' =
         IF s = "done" THEN heldBefore
         ELSE [heldBefore EXCEPT ![i] =
                 @ \cup ({holder[i], heldBy[i]} \ {None})]
    /\ UNCHANGED <<pos, alive, wrote, seen, also, rowed, cycled, known,
                   goingOn, pending, handing, req, moved, ownRefused, seenRefused, stolen,
                   sleepers>>

----------------------------------------------------------------------------

(* Отложенную задачу никто не держит: агент её не берёт, а «отложить»      *)
(* владельца отпускает держателя (задача 76).                              *)
DeferredHeldByNobody ==
    \A i \in Tasks : status[i] = "deferred" => holder[i] = None

Next ==
    \/ \E p \in Procs : Clear(p) \/ Write(p) \/ Die(p) \/ Sleep(p) \/ Apply(p)
    \/ \E p \in Procs, i \in Items, s \in Statuses : Check(p, i, s)
    \/ Observe
    \/ Handing
    \/ HandedOn
    \/ Restart
    \/ Release
    \/ \E h \in Ids : ReleaseHolder(h)
    \/ \E i \in Tasks, s \in {"open", "done", "deferred"} : OwnerSets(i, s)

Spec == Init /\ [][Next]_vars

(* Вид для TLC (задача 250): память о держателях (heldBy, heldBefore)       *)
(* одним множеством id. Ни одно действие её не читает: она только          *)
(* пополняется, переходит из heldBy в heldBefore той же задачи и           *)
(* переименовывается по id одинаково у всех задач, а свойство              *)
(* NoStrandedMemory спрашивает о каждом id в ней одно и то же. Состояния   *)
(* с одним множеством ведут себя одинаково, и TLC считает их одним; иначе  *)
(* раскладка памяти по задачам умножала мир в десятки раз.                 *)
Remembered ==
    UNION {heldBefore[i] : i \in Items} \cup ({heldBy[i] : i \in Items} \ {None})

StateView ==
    <<pos, alive, wrote, seen, also, rowed, cycled, known, goingOn,
      pending, handing, holder, hproc, status, req, moved,
      ownRefused, seenRefused, stolen, takenBy, slept, grey, Remembered>>

----------------------------------------------------------------------------
(* Свойства *)

(* Сессии не отказывают в задаче из-за неё самой: держатель — её же        *)
(* процесс под прежним id. Иначе ведущий после /clear слышит tracker_taken *)
(* о своём эпике и, как велят инструкции сервера, бросает работу.          *)
NoOwnRefusal == ~ownRefused

(* Стол не отказывает держателю, которого вызов видел, когда с чтения он   *)
(* этот id для звонящего не переносил (первое ревью задачи 179): сессия,   *)
(* берущая задачу ушедшей беседы /resume, слышала бы taken снова и снова. *)
NoRefusalOfTheSeen == ~seenRefused

(* Задачу живого процесса не берёт другой процесс, пока её не отпустили.  *)
(* Живой и спящий: его беседа в своём сером ряду (задача 277).            *)
NoStealFromLive == ~stolen

(* Когда цикл всё перенёс и реестр видит каждый живой процесс под          *)
(* нынешним id и только под ним, живой процесс держит свои задачи под      *)
(* нынешним id.                                                            *)
Settled ==
    /\ ~handing /\ cycled
    /\ \A p \in Procs : alive[p] => seen[p] = pos[p] /\ also[p] = 0

(* id живого процесса стоит под его нынешним id: id, который живой        *)
(* процесс носил, — чей-то нынешний id. Умерший процесс оставляет id      *)
(* своим, даже если раньше его носил другой.                               *)
Kept(id) ==
    (\E q \in Procs : alive[q] /\ HasBeen(q, id)) =>
        \E q \in Procs : IdAt(q, pos[q]) = id

NoStrandedHold ==
    Settled =>
      \A i \in Items : Kept(holder[i])

(* Задача 182: живой процесс помнит закрытые и отпущенные задачи под       *)
(* нынешним id, как держит свои (NoStrandedHold): иначе после /clear       *)
(* его Беседа теряет выполненные задачи и папки отпущенных.               *)
NoStrandedMemory ==
    Settled =>
      \A i \in Items : Kept(heldBy[i]) /\ \A id \in heldBefore[i] : Kept(id)

(* Задачу держит процесс, который её взял (задача 179): когда цикл всё     *)
(* перенёс, держатель задачи — нынешний id процесса, который её взял, если *)
(* тот жив. Сессия, открывшая чужую старую беседу /resume, держит то, что  *)
(* взяла, а не отдаёт сессии, сделавшей /clear.                           *)
HeldByTaker ==
    Settled =>
      \A i \in Items : holder[i] # None /\ takenBy[i] # None /\ alive[takenBy[i]] =>
         holder[i] = IdAt(takenBy[i], pos[takenBy[i]])
(* HolderProcess: процесс держателя — процесс, который задачу взял, если   *)
(* тот жив.                                                                *)
HolderProcOfTaker ==
    HolderProcess /\ Settled =>
      \A i \in Items : holder[i] # None /\ takenBy[i] # None /\ alive[takenBy[i]] =>
         hproc[i] = takenBy[i]
=============================================================================
