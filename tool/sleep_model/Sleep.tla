------------------------------- MODULE Sleep -------------------------------
(***************************************************************************)
(* Как helper держит закрытую крышку: бит ядра, который стирает powerd,   *)
(* машинный флаг SleepDisabled с маркером владения, отложенное отпускание, *)
(* обновление бита раз в секунду и жизнь helper вокруг них: старт, первый  *)
(* обход, падение, выход.                                                  *)
(*                                                                         *)
(* Источник: native/Sources/SaqlumeCore/Runtime/SleepController.swift      *)
(*           (apply, applyLidHold, releaseLidIfPresent, raiseSleepFlag,    *)
(*           lowerSleepFlag, scheduleDebouncedRelease,                     *)
(*           performDebouncedRelease), Runtime/SystemSleepFlag.swift       *)
(*           (raise, lower), Runtime/IOKitSleepController.swift            *)
(*           (IOKitClamshellHold: hold, release, обновление),              *)
(*           Runtime/LiveHelperDaemon.swift (startSleep, shutdownSleep,    *)
(*           applySleep), Runtime/LiveHelperDaemon+Sampling.swift          *)
(*           (samplingLoop).                                               *)
(*                                                                         *)
(* Абстракции:                                                             *)
(*  - решение (SleepDecision) — выбор среды, want: держать крышку          *)
(*    ("hold"), агенты кончились и отпускание может подождать              *)
(*    ("waitable"), отпустить сразу ("now": режим выключен, крышку сняли   *)
(*    с галочки, предохранитель). Сами правила решения проверяют случаи    *)
(*    SleepDecisionTests;                                                  *)
(*  - агентов helper считает только первым обходом процессов (Scan). До    *)
(*    него он видит ноль: держать не просят, отпускание ждёт (View). С     *)
(*    WaitsForCount (код с 2026-12-02) этот ноль до контроллера не идёт;   *)
(*  - вызов apply — один шаг: исполнение помещено под замок контроллера;   *)
(*  - утверждения IOKit (idle и щит system) — счётчики, которые умирают    *)
(*    с процессом; от них в модели остаётся только idle, который входит    *)
(*    в условие отложенного отпускания;                                    *)
(*  - запись флага (sudo -n pmset) может не дойти (MaxFails на прогон):    *)
(*    команда кончилась отказом или не запустилась. Может и перерасти      *)
(*    предел (MaxHangs): helper её больше не ждёт, а pmset идёт дальше,    *)
(*    пишет позже (Land) или нет и кончается (Finish). С WaitsForWrite     *)
(*    (код с 2026-12-02) helper знает, что она идёт, и узнаёт её исход.    *)
(*    С LeavesTrace (код с 2026-12-02) она оставляет на диске след с       *)
(*    процессом, который её пишет: новый запуск, найдя его живым, считает  *)
(*    запись идущей, а исхода её не узнаёт. След пишется в миг запуска     *)
(*    команды: падение между ними модель не берёт. Вызовы бита не падают;  *)
(*  - ядро защёлкивает сон (Latch) в тот миг, когда крышка закрыта, а ни   *)
(*    бита, ни флага нет; в модели это просто разрешённый шаг, и поэтому   *)
(*    любой такой миг — сон;                                               *)
(*  - падение helper (Crash) оставляет бит, флаг и маркер: ядро и файл их  *)
(*    помнят. С CrashMidWrite он падает между маркером и записью флага     *)
(*    и оставляет маркер без флага. С GoneMidWrite падает или выходит,     *)
(*    пока запись идёт, и она приходит без него;                           *)
(*  - чужой pmset (OtherRaise, OtherLower) поднимает флаг без маркера      *)
(*    и опускает свой.                                                     *)
(***************************************************************************)
EXTENDS Naturals

CONSTANTS
    Granted,          \* стоит ли разрешение sudoers на две команды pmset
    MaxRestarts,      \* сколько раз helper падает или выходит
    MaxFails,         \* сколько записей флага не доходит
    MaxHangs,         \* сколько записей флага перерастает предел
    MaxOthers,        \* сколько раз чужой pmset трогает флаг
    WaitsForCount,    \* до первого счёта «отпусти погодя» в контроллер не идёт
    Exits,            \* helper выходит штатно (shutdownSleep)
    RetryLower,       \* неудачное опускание флага — долг, его повторяют
    DropsStaleMarker, \* маркер снимается, когда нашим флаг быть не может
    CrashMidWrite,    \* helper падает между маркером и записью флага
    GoneMidWrite,     \* helper уходит, пока запись флага идёт
    WaitsForWrite,    \* запись, переросшую предел, helper ждёт в стороне
    LeavesTrace       \* идущая запись видна и следующему запуску

ASSUME /\ Granted \in BOOLEAN /\ WaitsForCount \in BOOLEAN
       /\ Exits \in BOOLEAN /\ RetryLower \in BOOLEAN
       /\ DropsStaleMarker \in BOOLEAN /\ CrashMidWrite \in BOOLEAN
       /\ GoneMidWrite \in BOOLEAN
       /\ WaitsForWrite \in BOOLEAN /\ LeavesTrace \in BOOLEAN
       /\ LeavesTrace => WaitsForWrite
       /\ MaxRestarts \in Nat /\ MaxFails \in Nat /\ MaxHangs \in Nat
       /\ MaxOthers \in Nat
       \* Без WaitsForWrite helper пишет поверх идущей записи, а модель
       \* держит одну.
       /\ WaitsForWrite \/ MaxHangs <= 1

Wants == {"hold", "waitable", "now"}

VARIABLES
    \* мир
    lid,           \* "open" или "closed"
    asleep,        \* ядро защёлкнуло сон по крышке
    want,          \* что решило бы решение, знай оно агентов
    \* что помнят ядро и диск, а не процесс
    bit,           \* clamshellSleepDisable: 1 — крышка не повод для сна
    flag,          \* SleepDisabled: сон отключён целиком
    flagBy,        \* кто поднял стоящий флаг: "none", "us", "other"
    marker,        \* файл run/lid-flag-owned
    \* запись флага, переросшая предел: её pmset живёт сам по себе
    inflight,      \* "none" или что она пишет: "up", "down"
    landed,        \* она уже записала
    \* helper
    pc,            \* "down", "boot" (до startSleep), "run"
    scanned,       \* первый обход процессов прошёл
    settled,       \* hasSettledTheLid
    needs,         \* lidNeedsRelease
    owesFlag,      \* flagNeedsLowering: опустить флаг не удалось
    idle,          \* assertionID: стоит утверждение idle
    pending,       \* releaseCancellation: ждёт отложенное отпускание
    renewing,      \* таймер IOKitClamshellHold обновляет бит
    tracked,       \* этот процесс ждёт идущую запись (WaitsForWrite)
    mayLand,       \* writeMayLand: брошенная запись может прийти
    \* счётчики
    restarts, fails, hangs, others,
    \* призраки
    established,   \* крышку держали твёрдо, пока её просят держать
    broke,         \* сон под крышкой, которую держали твёрдо и просят держать
    loweredOthers  \* helper опустил чужой флаг

writeVars == <<inflight, landed, tracked, mayLand, hangs>>

vars == <<lid, asleep, want, bit, flag, flagBy, marker, inflight, landed, pc,
          scanned, settled, needs, owesFlag, idle, pending, renewing, tracked,
          mayLand, restarts, fails, hangs, others, established, broke,
          loweredOthers>>

TypeOK ==
    /\ lid \in {"open", "closed"} /\ asleep \in BOOLEAN /\ want \in Wants
    /\ bit \in {0, 1} /\ flag \in BOOLEAN /\ flagBy \in {"none", "us", "other"}
    /\ marker \in BOOLEAN
    /\ inflight \in {"none", "up", "down"} /\ landed \in BOOLEAN
    /\ pc \in {"down", "boot", "run"}
    /\ scanned \in BOOLEAN /\ settled \in BOOLEAN /\ needs \in BOOLEAN
    /\ owesFlag \in BOOLEAN
    /\ idle \in BOOLEAN /\ pending \in BOOLEAN /\ renewing \in BOOLEAN
    /\ tracked \in BOOLEAN /\ mayLand \in BOOLEAN
    /\ restarts \in 0..MaxRestarts /\ fails \in 0..MaxFails
    /\ hangs \in 0..MaxHangs /\ others \in 0..MaxOthers
    /\ established \in BOOLEAN /\ broke \in BOOLEAN
    /\ loweredOthers \in BOOLEAN

(* Что helper видит: до первого обхода агентов ноль, и в режиме «до конца  *)
(* задач» это «агенты кончились», отпускание ждёт. Режим «выключен» от     *)
(* счёта не зависит.                                                       *)
View == IF scanned THEN want
        ELSE IF want = "now" THEN "now" ELSE "waitable"

(* Исход записи флага на этом вызове: дошла, отказ, переросла предел. *)
Outcomes ==
    {"ok"} \cup (IF fails < MaxFails THEN {"fail"} ELSE {})
           \cup (IF hangs < MaxHangs THEN {"hang"} ELSE {})

Count(o) ==
    /\ fails' = fails + (IF o = "fail" THEN 1 ELSE 0)
    /\ hangs' = hangs + (IF o = "hang" THEN 1 ELSE 0)

(* С WaitsForWrite, пока своя запись идёт, флаг не пишется и маркер        *)
(* не убирается: одна запись за раз, и чем она кончится, ещё неизвестно.   *)
(* С LeavesTrace так же и с записью прошлого запуска, пока её процесс жив. *)
Busy == WaitsForWrite /\ (tracked \/ (LeavesTrace /\ inflight # "none"))
BusyAfter ==
    WaitsForWrite /\ (tracked' \/ (LeavesTrace /\ inflight' # "none"))

(* applyLidHold: флаг (raiseSleepFlag), щит, бит и его таймер обновления. *)
(* raise: нет разрешения — ничего; флаг стоит, чей бы ни был, — ничего;    *)
(* иначе маркер, потом запись. Запись, которая кончилась отказом, с        *)
(* DropsStaleMarker (код с 2026-12-02) забирает маркер: флаг перед ней     *)
(* лежал, и поднять его нашей записи больше нечему, — если раньше никакая  *)
(* брошенная не может прийти (mayLand). Запись, переросшая предел, маркер  *)
(* держит; без WaitsForWrite она ставит mayLand до первой дошедшей.         *)
(* Долг флага удержание забирает себе: флаг опустит отпускание, которое    *)
(* оно задолжало.                                                           *)
Hold(o) ==
    /\ settled' = TRUE /\ needs' = TRUE /\ renewing' = TRUE /\ bit' = 1
    /\ owesFlag' = FALSE
    /\ IF Granted /\ ~flag /\ ~Busy
         THEN /\ marker' = ~(o = "fail" /\ DropsStaleMarker /\ ~mayLand)
              /\ CASE o = "ok" ->
                        /\ flag' = TRUE /\ flagBy' = "us" /\ mayLand' = FALSE
                        /\ UNCHANGED <<inflight, landed, tracked>>
                   [] o = "hang" ->
                        /\ inflight' = "up" /\ landed' = FALSE
                        /\ tracked' = TRUE
                        /\ mayLand' = (mayLand \/ ~WaitsForWrite)
                        /\ UNCHANGED <<flag, flagBy>>
                   [] OTHER ->
                        UNCHANGED <<flag, flagBy, inflight, landed, tracked,
                                    mayLand>>
         ELSE UNCHANGED <<marker, flag, flagBy, inflight, landed, tracked,
                          mayLand>>
    /\ UNCHANGED loweredOthers

(* Есть ли что отпускать: стоящее удержание или неразобранное наследство  *)
(* прошлого запуска.                                                       *)
Owes == needs \/ ~settled

(* lowerSleepFlag: только при своём маркере и разрешении — запись,        *)
(* проверка чтением, маркер прочь. Запись, которая не дошла, оставляет     *)
(* флаг и маркер; с RetryLower она остаётся долгом. С DropsStaleMarker     *)
(* флаг, который уже лежит, не пишется: маркер прочь без записи            *)
(* и без разрешения, если никакая брошенная запись не может прийти. С      *)
(* WaitsForWrite, пока своя запись идёт, ничего не пишется и маркер        *)
(* стоит, а опускание остаётся долгом.                                      *)
LowerFlag(o) ==
    IF Busy
      THEN /\ owesFlag' = (RetryLower /\ marker)
           /\ UNCHANGED <<flag, flagBy, marker, loweredOthers, inflight,
                          landed, tracked, mayLand>>
    ELSE IF DropsStaleMarker /\ marker /\ ~flag /\ ~mayLand
      THEN /\ marker' = FALSE /\ owesFlag' = FALSE
           /\ UNCHANGED <<flag, flagBy, loweredOthers, inflight, landed,
                          tracked, mayLand>>
    ELSE
      /\ owesFlag' = (RetryLower /\ marker /\ Granted /\ o # "ok")
      /\ CASE marker /\ Granted /\ o = "ok" ->
                /\ flag' = FALSE /\ flagBy' = "none" /\ marker' = FALSE
                /\ loweredOthers' =
                     (loweredOthers \/ (flag /\ flagBy = "other"))
                /\ UNCHANGED <<inflight, landed, tracked, mayLand>>
           [] marker /\ Granted /\ o = "hang" ->
                /\ inflight' = "down" /\ landed' = FALSE /\ tracked' = TRUE
                /\ UNCHANGED <<flag, flagBy, marker, loweredOthers, mayLand>>
           [] OTHER ->
                UNCHANGED <<flag, flagBy, marker, loweredOthers, inflight,
                            landed, tracked, mayLand>>

(* releaseLidIfPresent: бит и таймер, щит, потом флаг. Удержание снято,     *)
(* когда снят бит. Без RetryLower упавшее опускание флага никто            *)
(* не повторяет; с ним (код с 2026-12-02) долг гасит следующее решение     *)
(* не держать, и только флагом: бит уже снят, и запись нуля поверх него    *)
(* сбивала бы того, кто держит крышку теперь.                               *)
ReleaseLid(o) ==
    IF Owes
      THEN /\ settled' = TRUE /\ bit' = 0 /\ renewing' = FALSE
           /\ needs' = FALSE
           /\ LowerFlag(o)
      ELSE IF owesFlag
        THEN /\ LowerFlag(o)
             /\ UNCHANGED <<settled, needs, bit, renewing>>
        ELSE UNCHANGED <<settled, needs, bit, renewing, flag, flagBy, marker,
                         loweredOthers, owesFlag, inflight, landed, tracked,
                         mayLand>>

(* SleepController.apply с намерением v. *)
Apply(v, o) ==
    /\ IF v = "hold"
         THEN /\ pending' = FALSE /\ idle' = TRUE /\ Hold(o)
         ELSE LET pend == v = "waitable" /\ (idle \/ needs \/ ~settled)
              IN /\ pending' = pend
                 /\ idle' = (v = "waitable" /\ idle)
                 /\ IF pend
                      THEN UNCHANGED <<settled, needs, owesFlag, bit, renewing,
                                       flag, flagBy, marker, loweredOthers,
                                       inflight, landed, tracked, mayLand>>
                      ELSE ReleaseLid(o)
    /\ Count(o)

(* Твёрдое удержание взято: его просят, а флаг и бит стоят. С              *)
(* WaitsForWrite, пока запись идёт, удержание не твёрдое: чем она          *)
(* кончится, неизвестно, и raise так и отвечает.                            *)
Est(v) ==
    established' =
      (established \/ (want = "hold" /\ v = "hold" /\ flag' /\ bit' = 1
                       /\ ~BusyAfter))

---------------------------------------------------------------------------
(* helper *)

(* launchd поднимает helper: свежий контроллер. Запись прошлого запуска,  *)
(* которая ещё идёт, он видит только по следу (LeavesTrace).               *)
Start ==
    /\ pc = "down" /\ ~asleep
    /\ pc' = "boot"
    /\ scanned' = FALSE /\ settled' = FALSE /\ needs' = FALSE
    /\ owesFlag' = FALSE /\ tracked' = FALSE /\ mayLand' = FALSE
    /\ idle' = FALSE /\ pending' = FALSE /\ renewing' = FALSE
    /\ UNCHANGED <<lid, asleep, want, bit, flag, flagBy, marker, inflight,
                   landed, restarts, fails, hangs, others, established, broke,
                   loweredOthers>>

(* applySleep с тем счётом, что есть. С WaitsForCount helper, ещё не       *)
(* считавший агентов, решение «агенты кончились» в контроллер не отдаёт:   *)
(* ноль до счёта — не ноль агентов.                                         *)
ApplyView ==
    IF WaitsForCount /\ ~scanned /\ View = "waitable"
      THEN UNCHANGED <<settled, needs, owesFlag, idle, pending, renewing, bit,
                       flag, flagBy, marker, fails, loweredOthers,
                       established, writeVars>>
      ELSE \E o \in Outcomes : Apply(View, o) /\ Est(View)

(* startSleep: первое решение, агентов ноль. *)
Boot ==
    /\ pc = "boot" /\ ~asleep
    /\ ApplyView
    /\ pc' = "run"
    /\ UNCHANGED <<lid, asleep, want, scanned, restarts, others, broke>>

(* Ход цикла: applySleep с тем счётом, что есть в снимке. *)
Cycle ==
    /\ pc = "run" /\ ~asleep
    /\ ApplyView
    /\ UNCHANGED <<lid, asleep, want, pc, scanned, restarts, others, broke>>

(* Первый обход процессов: applySleep с настоящим счётом. *)
Scan ==
    /\ pc = "run" /\ ~scanned /\ ~asleep
    /\ scanned' = TRUE
    /\ \E o \in Outcomes : Apply(want, o)
    /\ Est(want)
    /\ UNCHANGED <<lid, asleep, want, pc, restarts, others, broke>>

(* performDebouncedRelease: через пять секунд после решения «агенты      *)
(* кончились» — когда угодно, хоть раньше первого обхода.                  *)
TimerFire ==
    /\ pc = "run" /\ pending /\ ~asleep
    /\ pending' = FALSE /\ idle' = FALSE
    /\ \E o \in Outcomes : ReleaseLid(o) /\ Count(o)
    /\ UNCHANGED <<lid, asleep, want, pc, scanned, restarts, others,
                   established, broke>>

(* Таймер IOKitClamshellHold: бит снова 1, раз в секунду. *)
Renew ==
    /\ pc = "run" /\ renewing /\ ~asleep /\ bit = 0
    /\ bit' = 1
    /\ UNCHANGED <<lid, asleep, want, flag, flagBy, marker, pc, scanned,
                   settled, needs, owesFlag, idle, pending, renewing, restarts,
                   fails, others, established, broke, loweredOthers,
                   writeVars>>

(* Падение: процесс и его таймеры исчезают, бит, флаг и маркер остаются.  *)
(* С CrashMidWrite убитый между маркером и записью флага (идёт Hold, флаг  *)
(* опущен) оставляет маркер без флага. С GoneMidWrite идущая запись        *)
(* переживает его; без него, пока она идёт, helper не падает.               *)
Crash ==
    /\ pc # "down" /\ ~asleep /\ restarts < MaxRestarts
    /\ (inflight = "none" \/ GoneMidWrite)
    /\ pc' = "down" /\ restarts' = restarts + 1
    /\ pending' = FALSE /\ renewing' = FALSE /\ idle' = FALSE
    /\ marker' \in IF CrashMidWrite /\ pc = "run" /\ View = "hold"
                      /\ Granted /\ ~flag
                      THEN {marker, TRUE} ELSE {marker}
    /\ UNCHANGED <<lid, asleep, want, bit, flag, flagBy, scanned, settled,
                   needs, owesFlag, fails, others, established, broke,
                   loweredOthers, writeVars>>

(* Штатный выход: shutdownSleep — apply(.none), отпустить сразу. Запись,  *)
(* переросшая предел, процесс не держит: без GoneMidWrite её при выходе    *)
(* нет.                                                                     *)
Exit ==
    /\ Exits /\ pc = "run" /\ ~asleep /\ restarts < MaxRestarts
    /\ (inflight = "none" \/ GoneMidWrite)
    /\ \E o \in Outcomes \ (IF GoneMidWrite THEN {} ELSE {"hang"}) :
         Apply("now", o)
    /\ pc' = "down" /\ restarts' = restarts + 1
    /\ established' = FALSE
    /\ UNCHANGED <<lid, asleep, want, scanned, others, broke>>

---------------------------------------------------------------------------
(* среда *)

SetWant ==
    /\ \E w \in Wants \ {want} : want' = w
    /\ established' = FALSE
    /\ UNCHANGED <<lid, asleep, bit, flag, flagBy, marker, pc, scanned,
                   settled, needs, owesFlag, idle, pending, renewing, restarts,
                   fails, others, broke, loweredOthers, writeVars>>

(* Крышку закрыли или открыли; открытая будит Mac. *)
ToggleLid ==
    /\ lid' = IF lid = "open" THEN "closed" ELSE "open"
    /\ asleep' = (asleep /\ lid' = "closed")
    /\ UNCHANGED <<want, bit, flag, flagBy, marker, pc, scanned, settled,
                   needs, owesFlag, idle, pending, renewing, restarts, fails,
                   others, established, broke, loweredOthers, writeVars>>

(* powerd пересчитал решение о крышке и записал ноль поверх бита. *)
Wipe ==
    /\ bit = 1 /\ bit' = 0
    /\ UNCHANGED <<lid, asleep, want, flag, flagBy, marker, pc, scanned,
                   settled, needs, owesFlag, idle, pending, renewing, restarts,
                   fails, others, established, broke, loweredOthers,
                   writeVars>>

(* Ядро защёлкнуло Clamshell Sleep. *)
Latch ==
    /\ lid = "closed" /\ bit = 0 /\ ~flag /\ ~asleep
    /\ asleep' = TRUE
    /\ broke' = (broke \/ (established /\ want = "hold"))
    /\ UNCHANGED <<lid, want, bit, flag, flagBy, marker, pc, scanned, settled,
                   needs, owesFlag, idle, pending, renewing, restarts, fails,
                   others, established, loweredOthers, writeVars>>

(* Владелец сам: sudo pmset -a disablesleep 1 или 0. *)
OtherRaise ==
    /\ others < MaxOthers /\ ~flag /\ ~asleep
    /\ flag' = TRUE /\ flagBy' = "other" /\ others' = others + 1
    /\ UNCHANGED <<lid, asleep, want, bit, marker, pc, scanned, settled,
                   needs, owesFlag, idle, pending, renewing, restarts, fails,
                   established, broke, loweredOthers, writeVars>>

(* Владелец опустил флаг, на котором держалось удержание: оно хрупкое,    *)
(* пока следующий ход цикла не поднимет флаг своим.                         *)
OtherLower ==
    /\ others < MaxOthers /\ flag /\ flagBy = "other" /\ ~asleep
    /\ flag' = FALSE /\ flagBy' = "none" /\ others' = others + 1
    /\ established' = FALSE
    /\ UNCHANGED <<lid, asleep, want, bit, marker, pc, scanned, settled,
                   needs, owesFlag, idle, pending, renewing, restarts, fails,
                   broke, loweredOthers, writeVars>>

(* pmset переросшей предел записи пишет. Наша единица на флаге, который   *)
(* поднял владелец, пока она шла, делает флаг и нашим: счётчика у флага   *)
(* нет, и так же было бы, приди она раньше владельца. Ноль опускает то,    *)
(* что стоит.                                                               *)
Land ==
    /\ inflight # "none" /\ ~landed /\ ~asleep
    /\ landed' = TRUE
    /\ IF inflight = "up"
         THEN /\ flag' = TRUE /\ flagBy' = "us"
              /\ UNCHANGED loweredOthers
         ELSE /\ flag' = FALSE /\ flagBy' = "none"
              /\ loweredOthers' =
                   (loweredOthers \/ (flag /\ flagBy = "other"))
    /\ UNCHANGED <<lid, asleep, want, bit, marker, inflight, pc, scanned,
                   settled, needs, owesFlag, idle, pending, renewing, tracked,
                   mayLand, restarts, fails, hangs, others, established,
                   broke>>

(* Команда переросшей предел записи кончилась, записав или нет. С          *)
(* WaitsForWrite helper, который её ждал, узнаёт исход, и маркер уходит,   *)
(* когда флаг лежит не нашей единицей: единица не дошла, как при отказе,   *)
(* или дошёл ноль, как при опускании. Иначе он назвал бы нашим флаг,        *)
(* который владелец поднимет после. Следующий запуск, видевший запись по   *)
(* следу, исхода не узнаёт: маркер решит чтение флага.                      *)
Finish ==
    /\ inflight # "none" /\ ~asleep
    /\ inflight' = "none" /\ landed' = FALSE /\ tracked' = FALSE
    /\ marker' = IF (WaitsForWrite /\ tracked /\ pc # "down" /\ ~mayLand
                     /\ (inflight = "up") = ~landed)
                   THEN FALSE ELSE marker
    /\ UNCHANGED <<lid, asleep, want, bit, flag, flagBy, pc, scanned, settled,
                   needs, owesFlag, idle, pending, renewing, mayLand, restarts,
                   fails, hangs, others, established, broke, loweredOthers>>

---------------------------------------------------------------------------

(* Начало: helper ещё не поднят, а мир — какой угодно, что мог оставить    *)
(* прошлый запуск: удержание твёрдое, хрупкое или никакого, маркер без     *)
(* флага, если падение бывает посреди записи; чужой флаг — без маркера:     *)
(* устаревший маркер под чужим флагом модель выводит сама. Mac не спит:     *)
(* крышку держит бит или флаг, или она открыта.                             *)
Init ==
    /\ lid \in {"open", "closed"} /\ asleep = FALSE /\ want \in Wants
    /\ bit \in {0, 1} /\ flag \in BOOLEAN
    /\ flagBy \in IF ~flag THEN {"none"}
                   ELSE IF MaxOthers > 0 THEN {"us", "other"} ELSE {"us"}
    /\ marker \in IF flagBy = "us" THEN {TRUE}
                  ELSE IF flag \/ ~CrashMidWrite THEN {FALSE} ELSE BOOLEAN
    /\ Granted \/ (flagBy # "us" /\ ~marker)
    /\ ~(lid = "closed" /\ bit = 0 /\ ~flag)
    /\ inflight = "none" /\ landed = FALSE
    /\ pc = "down" /\ scanned = FALSE /\ settled = FALSE /\ needs = FALSE
    /\ owesFlag = FALSE
    /\ idle = FALSE /\ pending = FALSE /\ renewing = FALSE
    /\ tracked = FALSE /\ mayLand = FALSE
    /\ restarts = 0 /\ fails = 0 /\ hangs = 0 /\ others = 0
    /\ established = (want = "hold" /\ flag /\ bit = 1)
    /\ broke = FALSE /\ loweredOthers = FALSE

Next ==
    \/ Start \/ Boot \/ Cycle \/ Scan \/ TimerFire \/ Renew \/ Crash \/ Exit
    \/ SetWant \/ ToggleLid \/ Wipe \/ Latch \/ OtherRaise \/ OtherLower
    \/ Land \/ Finish

(* Шаги helper сильно справедливы: Mac, который засыпает и просыпается     *)
(* без конца, всё равно даёт helper ходить, пока не спит. Так же и конец   *)
(* переросшей предел команды: повисшая навсегда в модель не входит.        *)
Spec ==
    /\ Init /\ [][Next]_vars
    /\ SF_vars(Start) /\ SF_vars(Boot) /\ SF_vars(Cycle) /\ SF_vars(Scan)
    /\ SF_vars(TimerFire) /\ SF_vars(Renew) /\ SF_vars(Finish)

---------------------------------------------------------------------------
(* Свойства *)

(* Твёрдо взятое удержание, которое всё ещё просят, не кончается сном:    *)
(* ни перезапуск helper, ни его ожидание, ни обновление бита его не       *)
(* роняют. Хрупкое (без флага) powerd рвёт по замыслу — о нём говорит      *)
(* правило lid_hold_at_risk.                                               *)
KeepsHold == ~broke

(* Чужой флаг helper не опускает. *)
NeverLowersOthers == ~loweredOthers

(* Свой поднятый флаг всегда помечен: иначе опустить его некому. *)
FlagHasMarker == (flag /\ flagBy = "us") => marker

(* Таймер обновления живёт только при удержании, которое надо снять. *)
RenewsOnlyWhatItOwes == renewing => needs

(* Удержание, которого больше не просят, снимается: бит опущен, свой      *)
(* флаг опущен. Флаг — это сон, отключённый целиком, и с открытой крышкой. *)
Converges ==
    (<>[](want # "hold")) => <>[](bit = 0 /\ ~(flag /\ flagBy = "us"))
=============================================================================
