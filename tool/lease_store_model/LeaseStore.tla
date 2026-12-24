---------------------------- MODULE LeaseStore ----------------------------
(***************************************************************************)
(* Как стол аренды пишет свою книгу в SQLite: пачки записей цепочкой      *)
(* writeTail, повтор упавших через unwritten, ответ вызову после его       *)
(* пачки, записка granted ждущему, которому отошёл телефон, падение helper *)
(* в любой момент и load() после.                                         *)
(*                                                                         *)
(* Источник: native/Sources/SaqlumeCore/Runtime/DeviceLeaseDesk.swift      *)
(*           (commit, wrote, settle, tick, timerFired, load),              *)
(*           Runtime/LiveHelperDaemon+DeviceLease.swift (startDeviceLeases,*)
(*           saved, settleTheDeviceLeases).                                *)
(*                                                                         *)
(* Абстракции:                                                             *)
(*  - что именно решил стол, модели не важно: решение о телефоне — новая   *)
(*    версия его строки. Версии растут по всем телефонам сразу (ver), так  *)
(*    что «новее» — значит «больше». Версия 0 — строки нет, как в пустой   *)
(*    SQLite. Правила аренды проверяет tool/lease_model/. Строка — аренда  *)
(*    телефона и очередь к нему: они пишутся одной транзакцией;            *)
(*  - вызов стола (take, drop, seize, handOver) — один шаг актора: решение *)
(*    о своём телефоне, settle, который может изменить и другие (истёкшая  *)
(*    аренда ушла ждущему — записка granted), и commit до первого await;   *)
(*  - обход (tick) и таймер — тот же шаг без вызывающего и без ответа;     *)
(*  - пачка пишет телефоны по одному; после каждой записи задача пачки     *)
(*    ждёт хода актора (wrote), и между записью и пометкой unwritten актор *)
(*    успевает принять другие вызовы. Пачки идут строго по очереди;        *)
(*  - запись телефона может не дойти (MaxFails на весь прогон);            *)
(*  - падение helper (Restart) теряет книгу, пачки и ждущих ответа;        *)
(*    SQLite и записки сессиям (файлы) остаются. load() читает SQLite      *)
(*    или, если чтение упало (LoadMayFail), оставляет пустую книгу;        *)
(*  - стол, чей load() упал (Reloads), повторяет его на обходе: чтение     *)
(*    (ReadStart) и сведение (ReadDone) — два хода актора, между ними      *)
(*    идут вызовы. Строку телефона, о котором стол с тех пор не решал      *)
(*    (decided), книга берёт; у остальных права книга, и расходящаяся      *)
(*    строка идёт в unwritten. Повтор, который тоже упал, — тот же         *)
(*    ReadStart позже: модель считает, что чтение когда-то пройдёт;        *)
(*  - вызов о телефоне, который книгу не меняет (Idle): drop аренды,       *)
(*    которой книга не знает. Он ничего не пишет, но телефон решён         *)
(*    (новая версия в книге, которую никто не пишет).                      *)
(*                                                                         *)
(* Записка granted уходит в settle, до записи. Она приглашение, а не    *)
(* аренда: ждущий подтверждает её вызовом take_device, и ответ ему идёт   *)
(* после записи.                                                           *)
(*                                                                         *)
(* Устройства (Design):                                                    *)
(*  - "code" — до 2026-12-02: ответ вызову — ошибка lease_not_saved, если  *)
(*    упала любая запись его пачки, и чужого телефона тоже;                *)
(*  - "own" — ошибка, только если упала запись телефона самого вызова.     *)
(*    Ошибка исхода не несёт: вызов не знает, что решил стол;              *)
(*  - "outcome" — с 2026-12-02: как "own", но вместо ошибки исход вызова   *)
(*    с пометкой «не сохранено».                                           *)
(***************************************************************************)
EXTENDS Naturals, Sequences, FiniteSets, TLC

CONSTANTS
    Devices,      \* телефоны: 1..N
    Procs,        \* вызывающие: процессы MCP, окно
    MaxVer,       \* сколько решений за прогон
    MaxFails,     \* сколько записей может не дойти
    MaxRestarts,  \* сколько раз helper падает
    LoadMayFail,  \* может ли load() не прочесть SQLite
    Reloads,      \* повторяет ли стол упавший load() на обходе
    Design        \* "code", "own" или "outcome"

ASSUME Design \in {"code", "own", "outcome"}
ASSUME Reloads \in BOOLEAN
ASSUME Devices \subseteq Nat \ {0}

\* Обход и таймер: ни своего телефона, ни вызывающего.
Nobody == 0
NoProc == "noproc"
Versions == 0..MaxVer
Kinds == {"answer", "notice"}

Max(a, b) == IF a >= b THEN a ELSE b

\* told, к которому добавлено сказанное о каждом d из ds.
Tell(t, k, ds, v(_)) ==
    [t EXCEPT ![k] = [x \in Devices |-> IF x \in ds THEN Max(@[x], v(x)) ELSE @[x]]]

VARIABLES
    book,       \* [Devices -> Versions]: решение стола в памяти
    store,      \* [Devices -> Versions]: строка в SQLite
    unwritten,  \* телефоны, чья последняя запись упала
    batches,    \* очередь пачек; голова пишется
    hop,        \* запись головы, ждущая хода актора: <<d, дошла>> или <<>>
    ver,        \* последняя выданная версия
    pc,         \* [Procs -> {"idle", "wait"}]: ждёт ли вызов ответа
    told,       \* [как -> [d -> v]]: новейшая версия, о которой сессии
                \* сказано «твоё» без оговорки, ответом вызову ("answer")
                \* или запиской ("notice"). Ответ с пометкой «не сохранено»
                \* оговорку несёт и сюда не входит. SQLite не идёт назад,
                \* так что хватает новейшей
    lost,       \* как сказанное потеряно перезапуском
    alarms,     \* ответы «не сохранено» при записанном своём телефоне
    blind,      \* был ли ответ, который не сказал вызову его исход
    fails,      \* сколько записей не дошло
    restarts,   \* сколько раз helper падал
    loaded,     \* прочёл ли стол SQLite после старта
    decided,    \* о каких телефонах стол решал, пока не прочёл
    read        \* прочитанное повтором load(), ещё не сведённое, или <<>>

vars == <<book, store, unwritten, batches, hop, ver, pc, told, lost, alarms,
          blind, fails, restarts, loaded, decided, read>>

IsBatch(b) ==
    /\ DOMAIN b = {"items", "left", "failed", "own", "proc", "grants"}
    /\ DOMAIN b.items \subseteq Devices
    /\ \A x \in DOMAIN b.items : b.items[x] \in Versions
    /\ b.left \subseteq DOMAIN b.items
    /\ b.failed \subseteq DOMAIN b.items
    /\ b.own \in Devices \cup {Nobody}
    /\ b.proc \in Procs \cup {NoProc}
    /\ b.grants \subseteq DOMAIN b.items

\* Пачка: версии, как их держит книга сейчас, у changed и у тех, чья
\* прошлая запись упала (unwritten, как его знает актор в этот ход).
NewBatch(b, changed, own, p, grants) ==
    LET devs == changed \cup unwritten
    IN [items |-> [x \in devs |-> b[x]], left |-> devs, failed |-> {},
        own |-> own, proc |-> p, grants |-> grants]

\* Версии решению: свой телефон — первым.
Assign(own, side) ==
    LET first == IF own = Nobody THEN {} ELSE {own}
        others == side \ first
    IN [x \in Devices |->
          IF x \in first THEN ver + 1
          ELSE IF x \in others
               THEN ver + Cardinality(first) + Cardinality({y \in others : y <= x})
               ELSE book[x]]

\* Ход актора: решение own (Nobody — обход или таймер), settle меняет side,
\* из них grants отданы ждущим, и записка им уходит сразу.
Turn(p, own, side, grants) ==
    LET first == IF own = Nobody THEN {} ELSE {own}
        changed == first \cup side
        b == Assign(own, side)
        devs == changed \cup unwritten
    IN /\ ver + Cardinality(changed) <= MaxVer
       /\ devs # {}
       /\ book' = b
       /\ ver' = ver + Cardinality(changed)
       /\ batches' = Append(batches, NewBatch(b, changed, own, p, grants))
       /\ told' = Tell(told, "notice", grants, LAMBDA x : b[x])
       /\ pc' = IF p = NoProc THEN pc ELSE [pc EXCEPT ![p] = "wait"]
       /\ decided' = IF loaded THEN decided ELSE decided \cup changed
       /\ UNCHANGED <<store, unwritten, hop, lost, alarms, blind, fails,
                      restarts, loaded, read>>

Call(p) ==
    /\ pc[p] = "idle"
    /\ \E d \in Devices, side \in SUBSET Devices, grants \in SUBSET Devices :
          /\ d \notin side
          /\ grants \subseteq side
          /\ Turn(p, d, side, grants)

\* Вызов о телефоне, который книгу не меняет: отпускание аренды, которой
\* пустая книга не знает. Книга считает телефон свободным и после вызова,
\* так что код ничего не пишет и отвечает сразу. Но это решение, новее
\* строки в SQLite, — в модели новая версия, которую не пишет никто,
\* и сведение должно её сохранить. Так бывает только с телефоном, о котором
\* стол не решал: решённый книга знает, и вызов, её не меняющий, оставляет
\* то, что пишет его пачка. У стола, прочитавшего SQLite, такого вызова нет.
Idle(p) ==
    /\ pc[p] = "idle"
    /\ ~loaded
    /\ ver < MaxVer
    /\ \E d \in Devices \ decided :
          /\ book' = [book EXCEPT ![d] = ver + 1]
          /\ decided' = decided \cup {d}
    /\ ver' = ver + 1
    /\ UNCHANGED <<store, unwritten, batches, hop, pc, told, lost,
                   alarms, blind, fails, restarts, loaded, read>>

\* Обход раз в цикл и таймер: settle может ничего не менять, и тогда
\* пачка несёт только unwritten. Обход ходит раз в пять секунд, а пачка
\* пишется за миллисекунды: пока впереди стоят Backlog пачек, обход
\* не ходит, иначе повтор упавшего растил бы очередь без предела.
Backlog == 2

Cycle ==
    /\ Len(batches) < Backlog
    /\ \E side \in SUBSET Devices, grants \in SUBSET Devices :
          /\ grants \subseteq side
          /\ Turn(NoProc, Nobody, side, grants)

\* Только повтор упавшего: обход, которому settle ничего не дал.
Retry ==
    /\ Len(batches) < Backlog
    /\ Turn(NoProc, Nobody, {}, {})

Front == batches[1]

\* Пачка пишет следующий телефон; запись доходит или нет.
Write ==
    /\ batches # << >>
    /\ hop = << >>
    /\ \E x \in Front.left :
          /\ batches' = [batches EXCEPT ![1].left = @ \ {x}]
          /\ \/ /\ store' = [store EXCEPT ![x] = Front.items[x]]
                /\ hop' = <<x, TRUE>>
                /\ UNCHANGED fails
             \/ /\ fails < MaxFails
                /\ fails' = fails + 1
                /\ hop' = <<x, FALSE>>
                /\ UNCHANGED store
    /\ UNCHANGED <<book, unwritten, ver, pc, told, lost, alarms, blind,
                   restarts, loaded, decided, read>>

\* wrote: ход актора отмечает, дошла ли запись.
Wrote ==
    /\ hop # << >>
    /\ LET x == hop[1]
           ok == hop[2]
       IN /\ unwritten' = IF ok THEN unwritten \ {x} ELSE unwritten \cup {x}
          /\ batches' = IF ok THEN batches
                        ELSE [batches EXCEPT ![1].failed = @ \cup {x}]
    /\ hop' = << >>
    /\ UNCHANGED <<book, store, ver, pc, told, lost, alarms, blind, fails,
                   restarts, loaded, decided, read>>

\* Говорит ли ответ на пачку h «не сохранено». code: если упала любая
\* запись пачки; own и outcome: только своя.
NotSaved(h) == IF Design = "code" THEN h.failed # {} ELSE h.own \in h.failed

\* Пачка дописана: вызов получает ответ. code и own: «не сохранено» —
\* ошибка без исхода; outcome: исход с этой пометкой.
Finish ==
    /\ batches # << >>
    /\ hop = << >>
    /\ Front.left = {}
    /\ LET h == Front
           notSaved == NotSaved(h)
           ok == ~notSaved
           answered == IF h.proc # NoProc /\ ok THEN {h.own} ELSE {}
       IN /\ told' = Tell(told, "answer", answered, LAMBDA x : h.items[x])
          /\ alarms' = (alarms \/ (h.proc # NoProc /\ notSaved /\ h.own \notin h.failed))
          /\ blind' = (blind \/ (h.proc # NoProc /\ notSaved /\ Design # "outcome"))
          /\ pc' = IF h.proc = NoProc THEN pc ELSE [pc EXCEPT ![h.proc] = "idle"]
    /\ batches' = Tail(batches)
    /\ UNCHANGED <<book, store, unwritten, hop, ver, lost, fails, restarts,
                   loaded, decided, read>>

\* Падение helper и load(): пачки и ждущие ответа пропадают, книга —
\* из SQLite или пустая. Что сессиям сказано «твоё», а SQLite не держит,
\* потеряно.
Restart ==
    /\ restarts < MaxRestarts
    /\ restarts' = restarts + 1
    /\ lost' = lost \cup {k \in Kinds : \E x \in Devices : store[x] < told[k][x]}
    /\ \/ book' = store /\ loaded' = TRUE
       \/ LoadMayFail /\ book' = [x \in Devices |-> 0] /\ loaded' = FALSE
    /\ batches' = << >>
    /\ hop' = << >>
    /\ unwritten' = {}
    /\ pc' = [p \in Procs |-> "idle"]
    /\ decided' = {}
    /\ read' = << >>
    /\ UNCHANGED <<store, ver, told, alarms, blind, fails>>

\* Обход стола, не прочитавшего SQLite: повтор load() читает её.
ReadStart ==
    /\ Reloads
    /\ ~loaded
    /\ read = << >>
    /\ read' = store
    /\ UNCHANGED <<book, store, unwritten, batches, hop, ver, pc, told, lost,
                   alarms, blind, fails, restarts, loaded, decided>>

\* Чтение вернулось: строки телефонов, о которых стол не решал, книга
\* берёт; у решённых права книга, и строка, расходящаяся с ней, идёт
\* в unwritten, чтобы следующая пачка её переписала.
ReadDone ==
    /\ read # << >>
    /\ book' = [x \in Devices |-> IF x \in decided THEN book[x] ELSE read[x]]
    /\ unwritten' = unwritten \cup {x \in decided : read[x] # book[x]}
    /\ loaded' = TRUE
    /\ decided' = {}
    /\ read' = << >>
    /\ UNCHANGED <<store, batches, hop, ver, pc, told, lost, alarms, blind,
                   fails, restarts>>

Init ==
    /\ book = [x \in Devices |-> 0]
    /\ store = [x \in Devices |-> 0]
    /\ unwritten = {}
    /\ batches = << >>
    /\ hop = << >>
    /\ ver = 0
    /\ pc = [p \in Procs |-> "idle"]
    /\ told = [k \in Kinds |-> [x \in Devices |-> 0]]
    /\ lost = {}
    /\ alarms = FALSE
    /\ blind = FALSE
    /\ fails = 0
    /\ restarts = 0
    /\ loaded = TRUE
    /\ decided = {}
    /\ read = << >>

Next ==
    \/ \E p \in Procs : Call(p)
    \/ \E p \in Procs : Idle(p)
    \/ Cycle
    \/ Write
    \/ Wrote
    \/ Finish
    \/ Restart
    \/ ReadStart
    \/ ReadDone

\* Пачки дописываются, обход ходит каждый цикл, дописывает упавшее
\* и повторяет упавший load().
Fairness ==
    /\ WF_vars(Write)
    /\ WF_vars(Wrote)
    /\ WF_vars(Finish)
    /\ WF_vars(Retry)
    /\ WF_vars(ReadStart)
    /\ WF_vars(ReadDone)

Spec == Init /\ [][Next]_vars /\ Fairness

---------------------------------------------------------------------------
(* Свойства.                                                               *)

TypeOK ==
    /\ book \in [Devices -> Versions]
    /\ store \in [Devices -> Versions]
    /\ unwritten \subseteq Devices
    /\ \A i \in 1..Len(batches) : IsBatch(batches[i])
    /\ ver \in Versions
    /\ pc \in [Procs -> {"idle", "wait"}]
    /\ told \in [Kinds -> [Devices -> Versions]]
    /\ lost \subseteq Kinds
    /\ alarms \in BOOLEAN
    /\ blind \in BOOLEAN
    /\ loaded \in BOOLEAN
    /\ decided \subseteq Devices
    /\ read \in {<< >>} \cup [Devices -> Versions]

\* SQLite не получает решения старше того, что уже держит.
StoreNeverGoesBack ==
    [][\A x \in Devices : store'[x] >= store[x]]_vars

\* Ответ вызову без ошибки перезапуск не отнимает.
NoAnswerLost == "answer" \notin lost

\* Записку «телефон твой» без оговорки перезапуск не отнимает.
NoNoticeLost == "notice" \notin lost

\* «Не сохранено» — только когда не записан свой телефон.
NoFalseAlarm == ~alarms

\* Каждый ответ называет исход вызова, и ответ «не сохранено» тоже.
NoBlindAnswer == ~blind

\* Пометка правдива в обе стороны: ответ без «не сохранено» дан, когда
\* решение вызова в SQLite, а с ней — когда SQLite его не держит.
SavedMeansSaved ==
    [][Finish /\ Front.proc # NoProc =>
         NotSaved(Front) = (store[Front.own] < Front.items[Front.own])]_vars

\* Пачек нет — каждый телефон, которым SQLite отстал от книги, стол
\* помнит в unwritten, и обход его допишет. Или стол ещё не прочёл SQLite:
\* тогда он должен сведение по каждому телефону, и проверяется оно сразу
\* после ReadDone.
KnowsWhatItOwes ==
    batches = << >> =>
        \A x \in Devices : store[x] = book[x] \/ x \in unwritten \/ ~loaded

\* Пачка не пишет версию старше той, что уже в книге у следующих пачек:
\* очередь в порядке решений.
BatchesInOrder ==
    \A i, j \in 1..Len(batches) :
        i < j => \A x \in DOMAIN batches[i].items \cap DOMAIN batches[j].items :
                    batches[i].items[x] <= batches[j].items[x]

\* Когда решения кончились, SQLite догоняет книгу.
Converges == <>[](batches = << >> /\ store = book)
=============================================================================
