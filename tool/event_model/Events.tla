------------------------------- MODULE Events -------------------------------
(***************************************************************************)
(* Доставка событий этапов и записок трекера сессиям.                     *)
(*                                                                         *)
(* Владелец меняет задачу в окне (закрыл, вернул, принял этап, сменил     *)
(* режим). Стол helper в той же операции выбирает адресата: живого        *)
(* держателя задачи, а без него живую ведущую эпика; без живых — текст     *)
(* ложится в ленту (`TrackerDesk.cycleEvent`, `setMode`). Ответ окну несёт *)
(* события; окно печатает каждое в консоль адресата, найденную по его id   *)
(* (`TrackerBook._printEvents`, `_input`), и после Enter говорит helper    *)
(* `tracker_events_seen`. Неподтверждённое за терпение helper кладёт       *)
(* запиской в ящик `tracker-notices` (`holdTrackerEvents`,                 *)
(* `tellUnseenTrackerEvents`); останавливаясь, helper кладёт всё, что      *)
(* держит (`stopTrackers`). Изменения сессий, записки о переносе и правки  *)
(* без коммита идут запиской сразу (`tellTrackerEvents`,                   *)
(* `trackerMoveNotes`, `Self.tell`).                                       *)
(*                                                                         *)
(* Id беседы и процесс — разное (задачи 179 и 243). `/clear` даёт          *)
(* процессу Claude Code новый id, `/resume` — беседу, которую оставил или  *)
(* ещё ведёт другой процесс: тогда один id несут двое. Событие и записка   *)
(* несут id и процесс адресата. Цикл helper узнаёт новый id и переносит    *)
(* двумя шагами: сперва записки и события на терпении (`handNotices`),     *)
(* потом задачу и эпик (`rekeyHolders`); сказанное между ними ложится под  *)
(* старый id. Окно ищет консоль по процессу, а без его ряда — по id        *)
(* из последнего снимка (`_rowOf`).                                        *)
(*                                                                         *)
(* Правило доставки `Notes`:                                               *)
(* "id" — до 2026-12-04: записка и ящик по id, передача ящика не трогает;  *)
(* "follow" — до задачи 179: по id, но передача уносит непрочитанное       *)
(* из ящика старого id и события на терпении;                              *)
(* "process" — нынешнее: мост берёт записки своего процесса под любым id,  *)
(* а под своим id — и записки процесса, которого нет, и ничьи              *)
(* (`LeaseNoticeBox.take`, `NoticeReader`); передача уносит то же самое    *)
(* (`LeaseNoticeBox.handOn`).                                              *)
(*                                                                         *)
(* С задачи 277 сессия бывает и спящей: процесса нет, а серый ряд своей   *)
(* выгруженной беседы есть (`LiveHelperDaemon.asleep`). Для трекера       *)
(* спящий жив (`trackerLive`, `isLive` стола). Сказанное спящему helper   *)
(* кладёт в ящик сразу, с отметкой «будит» (`tellTracker(...about:)`,     *)
(* `holdTrackerEvents`); окно будит должника (`SleeperWaker`,             *)
(* `tracker_owed`), забирает его записки (`tracker_notes_take`) и         *)
(* набирает. Helper записки не удаляет, а одалживает: файл переименован,  *)
(* мост его не видит, отметка «будит» в имени. Набранное окно             *)
(* подтверждает (`tracker_notes_done`), и helper одолженное удаляет;       *)
(* брошенное консолью или при закрытии окна — возвращает                   *)
(* (`tracker_notes_return`), и helper кладёт файл под прежним именем,      *)
(* с прежней отметкой. Одолженное дольше займа и всё одолженное при       *)
(* старте helper возвращается само, как `return`. Разбуженного helper     *)
(* не зовёт снова, пока тот сам не прочёл пункт подъёма (`woken`): память  *)
(* ставит `take` будящей записки и мост, забравший будящую записку из      *)
(* ящика; `return` забывает память, поставленную `take` (первое ревью      *)
(* кода задачи 277, находки 2–4).                                          *)
(***************************************************************************)
EXTENDS Integers, FiniteSets

CONSTANTS
    N,            \* сколько событий и записок за прогон
    MaxClears,    \* сколько раз за прогон бывает /clear (на все сессии)
    MaxResumes,   \* сколько раз за прогон открывают чужую или прежнюю беседу
    MaxRestarts,  \* сколько раз helper останавливается штатно
    MaxCrashes,   \* сколько раз helper падает, ничего не сказав
    MaxDeaths,    \* сколько сессий умирает
    MaxSleeps,    \* сколько раз за прогон сессию выгружают
    MaxWinGone,   \* сколько раз окно уходит, не вернув одолженного
    Between,      \* говорит ли helper между двумя шагами переезда
    Notes         \* "id", "follow" или "process"

ASSUME Notes \in {"id", "follow", "process"} /\ Between \in BOOLEAN

Procs == {"h", "l"}          \* сессии: держатель задачи и ведущая эпика
Ids == 0..(1 + MaxClears)    \* беседы: 0 — держателя, 1 — ведущей,
                             \* дальше — новые от /clear
Gens == 0..(MaxSleeps + MaxWinGone)  \* который процесс сессии: разбуженная
                                     \* после выгрузки идёт в новом
NoP == <<"none", 0>>         \* процесс не назван
Pids == (Procs \X Gens) \cup {NoP}
None == <<-1, NoP>>
Helds == (Ids \X Pids) \cup {None}   \* держатель и адресат: id и процесс
Evs == 1..N

VARIABLES
    conv,        \* conv[p]: нынешняя беседа сессии p
    alive,       \* alive[p]: процесс жив
    gen,         \* gen[p]: который это процесс сессии p
    handed,      \* handed[p]: беседа p, какой её видел последний цикл
    inherited,   \* inherited[p]: беседу ушедшей p helper видел у другой
                 \* сессии, и та — её наследница, куда бы ни ушла потом
    moving,      \* переезды цикла <<id, новый id, процесс>>, записки которых
                 \* перенесены, а задача и эпик ещё нет
    winConv,     \* winConv[p]: беседа p в последнем снимке окна
    holder,      \* держатель задачи в её файле, None — свободна
    lead,        \* ведущая эпика в его файле
    released,    \* держатель уже отпускал задачу
    addr,        \* addr[e]: адресат события e, None — лента
    under,       \* under[e]: под каким id helper держит событие на терпении
    owed,        \* owed[e]: сессия, которой событие должно: на его миг
                 \* держала задачу или, при свободной, вела эпик
    made,        \* сколько событий сделано
    held,        \* события, которые helper держит на терпении
    answer,      \* события в ответе, ещё не разобранные окном
    console,     \* пары <<e, p>>: текст ждёт вставки в консоль p
    box,         \* box[id]: записки в ящике этого id
    heard,       \* heard[p]: события, которые процесс p услышал
    twice,       \* кто-то услышал событие дважды
    stray,       \* живой сессии должно, а услышала другая
    asleep,      \* asleep[p]: процесса нет, серый ряд его беседы свой
    wake,        \* записки с отметкой «будит»
    woken,       \* woken[p]: чем helper помнит p разбуженным: "take" —
                 \* окно одолжило будящую записку, "bridge" — её взял мост
                 \* (`TrackerState.woken`); пока помнит, не зовёт снова
    tried,       \* tried[p]: будящие записки, ради которых окно уже будило
                 \* p (`SleeperWaker._woken`, по `serial`)
    waking,      \* waking[p]: окно подняло p и ждёт его строку ввода
    noted,       \* noted[p]: события, которые p услышал запиской
    again,       \* кто-то дважды услышал запиской одно событие
    lent,        \* lent[id]: записки ящика id, одолженные окну
                 \* (`tracker_notes_take`), ещё не удалённые и не возвращённые
    got,         \* got[p]: одолженные записки p, которые держит окно
    relent,      \* события, вернувшиеся в ящик сами (займ истёк, helper
                 \* перезапустился), пока окно их держало: окно ещё наберёт
                 \* их, и мост даст их второй раз — повтор по замыслу
    clears, resumes, restarts, crashes, deaths, sleeps, winGone

sleepVars == <<asleep, wake, woken, tried, waking>>
noteVars == <<noted, again>>
lendVars == <<lent, got, relent>>

countVars == <<clears, resumes, restarts, crashes, deaths, sleeps, winGone>>
\* Кто где живёт и кто что держит.
worldVars == <<conv, alive, gen, handed, inherited, moving, winConv, holder, lead, released>>
hearVars == <<heard, twice, stray>>

vars == <<worldVars, addr, under, owed, made, held, answer, console, box,
          hearVars, sleepVars, noteVars, lendVars, countVars>>

(* Процесс сессии p и идёт ли процесс x.                                  *)
Pid(p) == <<p, gen[p]>>
Running(x) == x # NoP /\ alive[x[1]] /\ gen[x[1]] = x[2]

TypeOK ==
    /\ conv \in [Procs -> Ids]
    /\ alive \in [Procs -> BOOLEAN]
    /\ gen \in [Procs -> Gens]
    /\ handed \in [Procs -> Ids]
    /\ inherited \in [Procs -> BOOLEAN]
    /\ moving \subseteq Ids \X Ids \X Pids
    /\ winConv \in [Procs -> Ids]
    /\ holder \in Helds
    /\ lead \in Helds
    /\ released \in BOOLEAN
    /\ addr \in [Evs -> Helds]
    /\ under \in [Evs -> Ids]
    /\ owed \in [Evs -> Procs \cup {"none"}]
    /\ made \in 0..N
    /\ held \subseteq Evs
    /\ answer \subseteq Evs
    /\ console \subseteq Evs \X Procs
    \* Консоль живёт, пока жив её процесс (`Sleep`, `Die`, `WindowGone`).
    /\ \A c \in console : alive[c[2]]
    /\ box \in [Ids -> SUBSET Evs]
    /\ heard \in [Procs -> SUBSET Evs]
    /\ twice \in BOOLEAN
    /\ stray \in BOOLEAN
    /\ asleep \in [Procs -> BOOLEAN]
    /\ \A p \in Procs : ~(alive[p] /\ asleep[p])
    /\ lent \in [Ids -> SUBSET Evs]
    \* Записка лежит в одном месте: в одном ящике или одолженной.
    /\ \A i \in Ids : box[i] \cap lent[i] = {}
    /\ \A i, j \in Ids : i # j => (box[i] \cup lent[i]) \cap (box[j] \cup lent[j]) = {}
    /\ wake \subseteq UNION {box[i] \cup lent[i] : i \in Ids}
    /\ woken \in [Procs -> SUBSET {"take", "bridge"}]
    /\ tried \in [Procs -> SUBSET Evs]
    /\ waking \in [Procs -> BOOLEAN]
    /\ noted \in [Procs -> SUBSET Evs]
    /\ again \in BOOLEAN
    /\ got \in [Procs -> SUBSET Evs]
    /\ relent \subseteq Evs
    /\ resumes \in 0..MaxResumes
    /\ winGone \in 0..MaxWinGone

Init ==
    /\ conv = [p \in Procs |-> IF p = "h" THEN 0 ELSE 1]
    /\ alive = [p \in Procs |-> TRUE]
    /\ gen = [p \in Procs |-> 0]
    /\ handed = conv
    /\ inherited = [p \in Procs |-> FALSE]
    /\ moving = {}
    /\ winConv = conv
    /\ holder = <<0, <<"h", 0>>>>
    /\ lead = <<1, <<"l", 0>>>>
    /\ released = FALSE
    /\ addr = [e \in Evs |-> None]
    /\ under = [e \in Evs |-> 0]
    /\ owed = [e \in Evs |-> "none"]
    /\ made = 0
    /\ held = {}
    /\ answer = {}
    /\ console = {}
    /\ box = [i \in Ids |-> {}]
    /\ heard = [p \in Procs |-> {}]
    /\ twice = FALSE
    /\ stray = FALSE
    /\ asleep = [p \in Procs |-> FALSE]
    /\ wake = {}
    /\ woken = [p \in Procs |-> {}]
    /\ tried = [p \in Procs |-> {}]
    /\ waking = [p \in Procs |-> FALSE]
    /\ noted = [p \in Procs |-> {}]
    /\ again = FALSE
    /\ lent = [i \in Ids |-> {}]
    /\ got = [p \in Procs |-> {}]
    /\ relent = {}
    /\ clears = 0 /\ resumes = 0 /\ restarts = 0 /\ crashes = 0
    /\ deaths = 0 /\ sleeps = 0 /\ winGone = 0

(* Сессия идёт или спит: для трекера она жива (задача 277).               *)
Up(p) == alive[p] \/ asleep[p]

(***************************************************************************)
(* Кому сказать.                                                          *)
(***************************************************************************)
(* Живёт ли под id сессия по реестру helper (`isLive`, `asleep`): её ряд  *)
(* несёт этот id с последнего цикла, или она с него съезжает, а задача    *)
(* ещё не перенесена (`isGoingOn`). О смерти helper здесь узнаёт сразу,    *)
(* и посреди переезда тоже: сказанное ушедшему до цикла, который это       *)
(* увидит, в модели не ведётся (README).                                   *)
IdLive(i) ==
    \/ \E p \in Procs : Up(p) /\ handed[p] = i
    \/ \E m \in moving : m[1] = i /\ Up(m[3][1])

(* Чей процесс идёт под id, если он там один (`processUnder`).            *)
ProcessUnder(i) ==
    LET ps == {p \in Procs : alive[p] /\ handed[p] = i} IN
    IF Cardinality(ps) = 1 THEN Pid(CHOOSE p \in ps : TRUE) ELSE NoP

(* Адресат события у стола (`TrackerDesk.live`): держатель, пока идёт его  *)
(* процесс; нет процесса — сессия под его id, со своим процессом.          *)
DeskLive(x) ==
    IF x = None THEN None
    ELSE IF Notes = "process" /\ Running(x[2]) THEN x
    ELSE IF IdLive(x[1]) THEN <<x[1], IF Notes = "process" THEN ProcessUnder(x[1]) ELSE x[2]>>
    ELSE None

(* Адресат записки, которая идёт без окна (`trackerRecipient`): живость по *)
(* id, процесс — каким он записан, хотя бы его уже не было.                *)
NoteLive(x) == IF x # None /\ IdLive(x[1]) THEN x ELSE None

(* Держатель, иначе ведущая; никого — лента.                              *)
EventRecipient == IF DeskLive(holder) # None THEN DeskLive(holder) ELSE DeskLive(lead)
NoteRecipient == IF NoteLive(holder) # None THEN NoteLive(holder) ELSE NoteLive(lead)

(* Кому должно по правде мира, а не по записи задачи: держателю — пока    *)
(* задачу не отпустили, ведущей — эпик. Сессия, пока она идёт или спит,    *)
(* под любым своим id. Её нет — наследница: другая сессия, у которой       *)
(* helper видел её беседу, когда её уже не было или в тот же миг, и та     *)
(* остаётся наследницей, куда бы ни ушла потом (`inherited`). Что сессия   *)
(* открыла после последнего цикла, helper ещё не знает, и сказанное        *)
(* ложится в ленту, где его найдёт следующая.                              *)
Other(p) == CHOOSE q \in Procs : q # p
Truth(p) ==
    IF Up(p) THEN p
    ELSE IF Up(Other(p)) /\ inherited[p] THEN Other(p)
    ELSE "none"
(* Наследство, как его застаёт шаг, после которого [h2] — беседы, а [up] —  *)
(* кто идёт или спит.                                                      *)
Inherits(h2, up) ==
    [p \in Procs |-> inherited[p] \/ (~up[p] /\ up[Other(p)] /\ h2[Other(p)] = h2[p])]
Owes == IF ~released /\ Truth("h") # "none" THEN Truth("h") ELSE Truth("l")

(* Под id спит беседа: сказанное ей ложится в ящик сразу и будит.         *)
AsleepId(i) == \E p \in Procs : asleep[p] /\ handed[p] = i

(***************************************************************************)
(* Чьи записки.                                                           *)
(***************************************************************************)
Of(e) == addr[e][2]          \* процесс записки [e]

(* Процессы, записки которых мост сессии p считает своими: ближайшая       *)
(* сессия над мостом, и только она (`NoticeReader.reading`). Ведущая могла *)
(* быть запущена командой держателя: его процесс над мостом тоже есть,     *)
(* но он не её.                                                            *)
OwnPids(p) == {Pid(p)}

(* Что мост сессии p берёт из ящиков на вызове Bash.                       *)
Readable(p) ==
    IF Notes = "process"
    THEN {e \in box[conv[p]] : Of(e) \in OwnPids(p) \/ ~Running(Of(e))}
         \cup UNION {{e \in box[i] : Of(e) \in OwnPids(p)} : i \in Ids}
    ELSE box[conv[p]]

(* Под каким id окажется записка или событие [e], ждущее под [i], когда    *)
(* цикл перенесёт переезды [ms]. По процессу (`handOn`): своё — под любым  *)
(* id; под старым id — и то, чей процесс не идёт; ничьё — если старый id   *)
(* не несёт другая живая сессия (`bare`).                                  *)
Bare(m) == ~\E q \in Procs : alive[q] /\ q # m[3][1] /\ conv[q] = m[1]
Leaves(m, i, e) ==
    \/ m[3] = Of(e)
    \/ m[1] = i /\ (IF Of(e) = NoP THEN Bare(m) ELSE ~Running(Of(e)))
Dest(ms, i, e) ==
    LET mine == {m \in ms : IF Notes = "process" THEN Leaves(m, i, e) ELSE m[1] = i} IN
    IF Notes = "id" \/ mine = {} THEN i ELSE (CHOOSE m \in mine : TRUE)[2]
Moved(b, ms) ==
    [j \in Ids |-> UNION {{e \in b[i] : Dest(ms, i, e) = j} : i \in Ids}]

(* Задача или эпик [x] после переноса (`rekeyHolders`, `heldBy`).         *)
Renamed(x, ms) ==
    LET mine == {m \in ms :
                   /\ x # None
                   /\ IF Notes = "process"
                      THEN x[2] = m[3] \/ (x[1] = m[1] /\ ~Running(x[2]))
                      ELSE x[1] = m[1]} IN
    IF mine = {} THEN x
    ELSE LET m == CHOOSE m \in mine : TRUE IN
         <<m[2], IF Notes = "process" THEN m[3] ELSE x[2]>>

(***************************************************************************)
(* Слышат.                                                                *)
(***************************************************************************)
(* Чужое: должное другой сессии, которая идёт или спит, и названное её     *)
(* процессом, пока он идёт. Названное процессом, которого нет, или без     *)
(* процесса из двух под одним id берёт любой (`take`, `handOn`, задача     *)
(* 179): так и проснувшийся в новом процессе, и открывший его беседу.      *)
Hear(p, es) ==
    /\ twice' = (twice \/ (es \cap heard[p] # {}))
    /\ heard' = [heard EXCEPT ![p] = @ \cup es]
    /\ stray' = (stray \/ \E e \in es : Running(Of(e)) /\ owed[e] \notin {p, "none"} /\ Up(owed[e]))

(* Услышано запиской из ящика: мостом или набрано окном после подъёма.    *)
(* Повтор того, что вернулось в ящик само, пока окно его держало            *)
(* (relent), — по замыслу: текст несёт id события.                          *)
HearNote(p, es) ==
    /\ Hear(p, es)
    /\ again' = (again \/ ((es \cap noted[p]) \ relent # {}))
    /\ noted' = [noted EXCEPT ![p] = @ \cup es]

(* События [es] с терпения ложатся записками; спящему — с отметкой «будит» *)
(* (`tellTracker`).                                                        *)
Post(b, es) == [i \in Ids |-> b[i] \cup {e \in es : under[e] = i}]
Mark(es) == wake \cup {e \in es : AsleepId(under[e])}

(***************************************************************************)
(* Владелец меняет задачу в окне: событие держит helper и несёт ответ.     *)
(***************************************************************************)
OwnerChange ==
    /\ made < N
    /\ Between \/ moving = {}
    /\ LET e == made + 1
           r == EventRecipient IN
       /\ made' = e
       /\ addr' = [addr EXCEPT ![e] = r]
       /\ owed' = [owed EXCEPT ![e] = Owes]
       \* Спящему печатать некуда: helper кладёт запиской сразу, будя его,
       \* и окну не даёт ничего (`holdTrackerEvents`, задача 277).
       /\ IF r = None THEN UNCHANGED <<held, under, answer, box, wake>>
          ELSE IF AsleepId(r[1])
          THEN /\ box' = [box EXCEPT ![r[1]] = @ \cup {e}]
               /\ wake' = wake \cup {e}
               /\ UNCHANGED <<held, under, answer>>
          ELSE /\ held' = held \cup {e}
               /\ under' = [under EXCEPT ![e] = r[1]]
               /\ answer' = answer \cup {e}
               /\ UNCHANGED <<box, wake>>
    /\ UNCHANGED <<worldVars, console, hearVars, asleep, woken, tried, waking,
                   noteVars, lendVars, countVars>>

(* Изменение сессии, записка о переносе, правка без коммита: записка сразу. *)
DirectNote ==
    /\ made < N
    /\ Between \/ moving = {}
    /\ LET e == made + 1
           r == NoteRecipient IN
       /\ made' = e
       /\ addr' = [addr EXCEPT ![e] = r]
       /\ owed' = [owed EXCEPT ![e] = Owes]
       /\ box' = IF r = None THEN box ELSE [box EXCEPT ![r[1]] = @ \cup {e}]
       /\ wake' = IF r # None /\ AsleepId(r[1]) THEN wake \cup {e} ELSE wake
    /\ UNCHANGED <<worldVars, under, held, answer, console, hearVars,
                   asleep, woken, tried, waking, noteVars, lendVars, countVars>>

(***************************************************************************)
(* Окно разбирает ответ: печатает событие в консоль процесса адресата,     *)
(* под каким бы id тот сейчас ни шёл; процесса не видно — в консоль ряда   *)
(* с id адресата (`consoleOf`, `_rowOf`). Консоли нет — не печатает        *)
(* ничего, и событие скажет helper.                                       *)
(***************************************************************************)
Rows(e) ==
    IF Notes = "process" /\ Running(Of(e)) THEN {Of(e)[1]}
    ELSE {p \in Procs : alive[p] /\ winConv[p] = addr[e][1]}

Print(e) ==
    /\ e \in answer
    /\ answer' = answer \ {e}
    /\ IF Rows(e) = {} THEN console' = console
       ELSE \E p \in Rows(e) : console' = console \cup {<<e, p>>}
    /\ UNCHANGED <<worldVars, addr, under, owed, made, held, box, hearVars,
                   sleepVars, noteVars, lendVars, countVars>>

(* Событие ушло с терпения: под каким id оно ждало, больше неважно.        *)
Unheld(es) ==
    /\ held' = held \ es
    /\ under' = [e \in Evs |-> IF e \in es THEN 0 ELSE under[e]]

(* Консоль вставила текст: процесс его услышал, окно говорит helper.       *)
Paste(c) ==
    /\ c \in console
    /\ console' = console \ {c}
    /\ Unheld({c[1]})
    /\ Hear(c[2], {c[1]})
    /\ UNCHANGED <<worldVars, addr, owed, made, answer, box, sleepVars,
                   noteVars, lendVars, countVars>>

(* Консоль не взяла текст или бросила его: занята, ждёт ответа владельца, *)
(* окно набирает ей другое слово или вставка не дождалась подсказки.       *)
(* Окно helper ничего не говорит.                                          *)
Drop(c) ==
    /\ c \in console
    /\ console' = console \ {c}
    /\ UNCHANGED <<worldVars, addr, under, owed, made, held, answer, box,
                   hearVars, sleepVars, noteVars, lendVars, countVars>>

(***************************************************************************)
(* Helper: терпение вышло — записка; остановка — записки всему, что       *)
(* держит; падение — держимое пропало.                                     *)
(***************************************************************************)
Patience(e) ==
    /\ e \in held
    /\ Unheld({e})
    /\ box' = Post(box, {e})
    /\ wake' = Mark({e})
    /\ UNCHANGED <<worldVars, addr, owed, made, answer, console, hearVars,
                   asleep, woken, tried, waking, noteVars, lendVars, countVars>>

(* Одолженное при старте helper возвращается в ящик под прежним именем,    *)
(* с прежней отметкой; то, что окно ещё держит, оно наберёт, и мост даст    *)
(* его второй раз (relent).                                                *)
Borrowed == UNION {got[p] : p \in Procs}
GiveBack ==
    /\ lent' = [i \in Ids |-> {}]
    /\ relent' = relent \cup (Borrowed \cap UNION {lent[i] : i \in Ids})

(* Остановка между шагами цикла не смоделирована (README).                *)
Restart ==
    /\ restarts < MaxRestarts
    /\ moving = {}
    /\ restarts' = restarts + 1
    /\ Unheld(held)
    /\ box' = [i \in Ids |-> Post(box, held)[i] \cup lent[i]]
    /\ wake' = Mark(held)
    /\ GiveBack
    \* Память о разбуженных — в helper: перезапуск её стирает.
    /\ woken' = [p \in Procs |-> {}]
    /\ UNCHANGED <<worldVars, addr, owed, made, answer, console, hearVars,
                   asleep, tried, waking, noteVars, got,
                   clears, resumes, crashes, deaths, sleeps, winGone>>

(* Падение: держимое пропало; новый helper при старте возвращает          *)
(* одолженное, как после остановки.                                        *)
Crash ==
    /\ crashes < MaxCrashes
    /\ moving = {}
    /\ crashes' = crashes + 1
    /\ Unheld(held)
    /\ box' = [i \in Ids |-> box[i] \cup lent[i]]
    /\ GiveBack
    /\ woken' = [p \in Procs |-> {}]
    /\ UNCHANGED <<worldVars, addr, owed, made, answer, console, hearVars,
                   asleep, wake, tried, waking, noteVars, got,
                   clears, resumes, restarts, deaths, sleeps, winGone>>

(***************************************************************************)
(* Цикл helper увидел, что сессии пошли дальше под другим id: все переезды *)
(* разом. Первым шагом, до всякого ожидания, переезжают записки,           *)
(* одолженные тоже (`LeaseNoticeBox.handOn`), и события на терпении;       *)
(* вторым (Rename) — задача и эпик. До задачи 179 — всё одним шагом и по   *)
(* id.                                                                    *)
(***************************************************************************)
Cycle ==
    /\ moving = {}
    /\ LET ms == {<<handed[p], conv[p], Pid(p)>> :
                    p \in {q \in Procs : alive[q] /\ handed[q] # conv[q]}} IN
       /\ ms # {}
       /\ handed' = [p \in Procs |-> IF alive[p] THEN conv[p] ELSE handed[p]]
       /\ inherited' = Inherits(handed', [p \in Procs |-> Up(p)])
       /\ box' = Moved(box, ms)
       /\ lent' = Moved(lent, ms)
       /\ under' = [e \in Evs |-> IF e \in held THEN Dest(ms, under[e], e) ELSE under[e]]
       /\ IF Notes = "process"
          THEN moving' = ms /\ UNCHANGED <<holder, lead>>
          ELSE /\ holder' = Renamed(holder, ms)
               /\ lead' = Renamed(lead, ms)
               /\ UNCHANGED moving
    /\ UNCHANGED <<conv, alive, gen, winConv, released, addr, owed, made, held,
                   answer, console, hearVars, sleepVars, noteVars, got, relent,
                   countVars>>

Rename ==
    /\ moving # {}
    /\ moving' = {}
    /\ holder' = Renamed(holder, moving)
    /\ lead' = Renamed(lead, moving)
    /\ UNCHANGED <<conv, alive, gen, handed, inherited, winConv, released, addr, under, owed,
                   made, held, answer, console, box, hearVars, sleepVars, noteVars,
                   lendVars, countVars>>

(* Окно получает снимок: строка панели несёт нынешний id процесса.         *)
Snapshot(p) ==
    /\ alive[p]
    /\ winConv[p] # conv[p]
    /\ winConv' = [winConv EXCEPT ![p] = conv[p]]
    /\ UNCHANGED <<conv, alive, gen, handed, inherited, moving, holder, lead, released,
                   addr, under, owed, made, held, answer, console, box, hearVars,
                   sleepVars, noteVars, lendVars, countVars>>

(***************************************************************************)
(* Сессии.                                                                *)
(***************************************************************************)
(* Вызов Bash: мост берёт свои записки; одолженных он не видит. Взял       *)
(* будящую — helper видит, что она ушла из ящика не займом, и помнит       *)
(* сессию разбуженной (первое ревью кода задачи 277, находка 4).           *)
ReadBox(p) ==
    /\ alive[p]
    /\ Readable(p) # {}
    /\ LET es == Readable(p) IN
       /\ box' = [i \in Ids |-> box[i] \ es]
       /\ wake' = wake \ es
       /\ woken' = [woken EXCEPT ![p] = IF es \cap wake # {} THEN @ \cup {"bridge"} ELSE @]
       /\ HearNote(p, es)
    /\ UNCHANGED <<worldVars, addr, under, owed, made, held, answer, console,
                   asleep, tried, waking, lendVars, countVars>>

(* Сессия идёт дальше под id [i] в том же процессе. В скрытую консоль      *)
(* разбуженного, пока окно его ждёт или набирает, владелец не пишет.       *)
GoOn(p, i) ==
    /\ alive[p]
    /\ ~waking[p] /\ got[p] = {}
    /\ conv' = [conv EXCEPT ![p] = i]
    /\ UNCHANGED <<alive, gen, handed, inherited, moving, winConv, holder, lead, released,
                   addr, under, owed, made, held, answer, console, box, hearVars,
                   sleepVars, noteVars, lendVars>>

(* /clear: новый id.                                                      *)
Clear(p) ==
    /\ clears < MaxClears
    /\ clears' = clears + 1
    /\ GoOn(p, 2 + clears)
    /\ UNCHANGED <<resumes, restarts, crashes, deaths, sleeps, winGone>>

(* /resume беседы, которая уже была: оставленной другой сессией, её        *)
(* умершей, ещё идущей там или своей прежней. Спящую и разбуженную (она   *)
(* идёт в новом процессе) не открывают: выгруженная беседа, открытая в     *)
(* другом процессе, — вне модели (README).                                 *)
Resume(p, i) ==
    /\ resumes < MaxResumes
    /\ i < 2 + clears /\ i # conv[p]
    /\ ~\E q \in Procs : (asleep[q] \/ gen[q] > 0) /\ conv[q] = i
    /\ resumes' = resumes + 1
    /\ GoOn(p, i)
    /\ UNCHANGED <<clears, restarts, crashes, deaths, sleeps, winGone>>

(* Держатель отпускает задачу: события идут ведущей.                       *)
Release ==
    /\ ~released
    /\ holder # None
    /\ released' = TRUE
    /\ holder' = None
    /\ UNCHANGED <<conv, alive, gen, handed, inherited, moving, winConv, lead, addr, under,
                   owed, made, held, answer, console, box, hearVars, sleepVars,
                   noteVars, lendVars, countVars>>

(* Процесс ушёл, и его консоль кончилась: набранное, но не вставленное,    *)
(* она бросает (`ConsoleSession._ended`, `onDropped`), и событие говорит   *)
(* helper, как после `Drop`.                                               *)
ConsoleGone(p) == console' = {c \in console : c[2] # p}

(* Умирает и спящий: его серый ряд убрали, беседы больше нет.             *)
Die(p) ==
    /\ Up(p)
    /\ deaths < MaxDeaths
    /\ deaths' = deaths + 1
    /\ alive' = [alive EXCEPT ![p] = FALSE]
    /\ asleep' = [asleep EXCEPT ![p] = FALSE]
    /\ inherited' = Inherits(handed, [q \in Procs |-> q # p /\ Up(q)])
    /\ ConsoleGone(p)
    /\ UNCHANGED <<conv, gen, handed, moving, winConv, holder, lead, released,
                   addr, under, owed, made, held, answer, box, hearVars,
                   wake, woken, tried, waking, noteVars, lendVars,
                   clears, resumes, restarts, crashes, sleeps, winGone>>

(***************************************************************************)
(* Спящий держатель (задача 277).                                          *)
(***************************************************************************)
(* Выгрузка: процесса нет, серый ряд своей беседы есть. Только после       *)
(* передачи: ряд несёт нынешний разговор, а старый id после /clear,        *)
(* не переданный циклом, у спящего не смоделирован (README). Беседу,      *)
(* которую ведёт и другой процесс или в которой helper его ещё видит, не   *)
(* выгружают: как `Resume` не открывает спящую. Ответ helper окно печатает сразу, без ожидания (`_printEvents`  *)
(* после `trackerChange`), и выгрузка, которую helper ещё не видел, между   *)
(* ними не встаёт: увидевший её helper события окну не даёт.               *)
Sleep(p) ==
    /\ alive[p]
    /\ ~\E e \in answer : Of(e) = Pid(p)
    /\ handed[p] = conv[p]
    /\ ~\E q \in Procs : q # p /\ alive[q] /\ conv[p] \in {conv[q], handed[q]}
    /\ sleeps < MaxSleeps
    /\ sleeps' = sleeps + 1
    /\ alive' = [alive EXCEPT ![p] = FALSE]
    /\ asleep' = [asleep EXCEPT ![p] = TRUE]
    /\ ConsoleGone(p)
    /\ UNCHANGED <<conv, gen, handed, inherited, moving, winConv, holder, lead, released,
                   addr, under, owed, made, held, answer, box, hearVars,
                   wake, woken, tried, waking, noteVars, lendVars,
                   clears, resumes, restarts, crashes, deaths, winGone>>

(* Должник: спит, в ящике его нынешнего id лежит будящая записка новее    *)
(* тех, ради которых этот запуск окна его уже будил, и helper не помнит    *)
(* его разбуженным (`trackerOwed`, `SleeperWaker`). Одолженное helper      *)
(* в ящике не видит.                                                       *)
Waking(p) == wake \cap box[conv[p]]
Owed(p) ==
    /\ asleep[p]
    /\ woken[p] = {}
    /\ ~waking[p]
    /\ Waking(p) \ tried[p] # {}

(* Окно поднимает должника скрытой консолью: та же беседа, тот же id,      *)
(* процесс новый.                                                          *)
Wake(p) ==
    /\ Owed(p)
    /\ tried' = [tried EXCEPT ![p] = Waking(p)]
    /\ asleep' = [asleep EXCEPT ![p] = FALSE]
    /\ alive' = [alive EXCEPT ![p] = TRUE]
    /\ gen' = [gen EXCEPT ![p] = @ + 1]
    /\ waking' = [waking EXCEPT ![p] = TRUE]
    /\ UNCHANGED <<conv, handed, inherited, moving, winConv, holder, lead, released, addr,
                   under, owed, made, held, answer, console, box, hearVars,
                   wake, woken, noteVars, lendVars, countVars>>

(* Подъём не удался (`ConsoleAttachFailed`, ряд исчез): записки остаются  *)
(* в ящике, тот же `serial` второй раз не будит.                          *)
WakeFails(p) ==
    /\ Owed(p)
    /\ tried' = [tried EXCEPT ![p] = Waking(p)]
    /\ UNCHANGED <<worldVars, addr, under, owed, made, held, answer, console, box,
                   hearVars, asleep, wake, woken, waking, noteVars, lendVars,
                   countVars>>

(* Строка ввода разбуженного пришла (или не пришла в срок): окно          *)
(* одалживает его записки (`tracker_notes_take`). Helper переименовывает  *)
(* файл за файлом, а мост проснувшегося (`ReadBox`) забирает из того же    *)
(* ящика наперегонки: окну достаётся часть [s], и пустая, а мост в тот же  *)
(* миг берёт остальное. Мёртвому мост не берёт. Одолженное лежит у helper  *)
(* с отметкой «будит» в имени, мост его не видит. Одолжило будящую —       *)
(* helper помнит держателя разбуженным ("take", `rememberWoken`); мост     *)
(* взял будящую — тоже ("bridge").                                          *)
Take(p, s) ==
    /\ waking[p]
    /\ s \subseteq box[conv[p]]
    /\ alive[p] \/ s = box[conv[p]]
    /\ LET rest == IF alive[p] THEN Readable(p) \ s ELSE {} IN
       /\ box' = [i \in Ids |-> box[i] \ (s \cup rest)]
       /\ lent' = [lent EXCEPT ![conv[p]] = @ \cup s]
       /\ got' = [got EXCEPT ![p] = @ \cup s]
       /\ wake' = wake \ rest
       /\ woken' = [woken EXCEPT ![p] =
                      @ \cup (IF s \cap wake # {} THEN {"take"} ELSE {})
                        \cup (IF rest \cap wake # {} THEN {"bridge"} ELSE {})]
       /\ HearNote(p, rest)
    /\ waking' = [waking EXCEPT ![p] = FALSE]
    /\ UNCHANGED <<worldVars, addr, under, owed, made, held, answer, console,
                   asleep, tried, relent, countVars>>

(* Окно набрало одолженное (Enter ушёл): проснувшийся слышит, окно         *)
(* говорит `tracker_notes_done`, и helper удаляет одолженные файлы. Набор  *)
(* и `done` — один шаг: перезапуск helper между ними вернул бы набранное   *)
(* в ящик, и мост дал бы его второй раз (это `relent`, но иным путём:      *)
(* README).                                                                *)
Drain(p) ==
    /\ got[p] # {}
    /\ alive[p]
    /\ HearNote(p, got[p])
    /\ lent' = [i \in Ids |-> lent[i] \ got[p]]
    /\ wake' = wake \ (got[p] \cap UNION {lent[i] : i \in Ids})
    /\ got' = [got EXCEPT ![p] = {}]
    /\ UNCHANGED <<worldVars, addr, under, owed, made, held, answer, console, box,
                   asleep, woken, tried, waking, relent, countVars>>

(* Консоль бросила набор (`onDropped`), процесс ушёл или окно закрывается: *)
(* окно возвращает одолженное (`tracker_notes_return`). Helper кладёт      *)
(* файлы под прежним именем, с прежней отметкой, и забывает память         *)
(* подъёма, поставленную займом: подъёма не было. Что уже вернулось само,  *)
(* helper не находит.                                                      *)
Return(p) ==
    /\ got[p] # {}
    /\ box' = [i \in Ids |-> box[i] \cup (lent[i] \cap got[p])]
    /\ lent' = [i \in Ids |-> lent[i] \ got[p]]
    /\ got' = [got EXCEPT ![p] = {}]
    /\ woken' = [woken EXCEPT ![p] = @ \ {"take"}]
    /\ UNCHANGED <<worldVars, addr, under, owed, made, held, answer, console,
                   hearVars, asleep, wake, tried, waking, noteVars, relent,
                   countVars>>

(* Займ истёк (120 с): helper возвращает одолженное сам, как `return`.     *)
(* Окно, ещё держащее его, наберёт его, и мост даст его второй раз         *)
(* (relent).                                                               *)
LoanExpires(i) ==
    /\ lent[i] # {}
    /\ box' = [box EXCEPT ![i] = @ \cup lent[i]]
    /\ lent' = [lent EXCEPT ![i] = {}]
    /\ relent' = relent \cup (lent[i] \cap Borrowed)
    /\ woken' = [p \in Procs |-> IF handed[p] = i THEN woken[p] \ {"take"} ELSE woken[p]]
    /\ UNCHANGED <<worldVars, addr, under, owed, made, held, answer, console,
                   hearVars, asleep, wake, tried, waking, noteVars, got, countVars>>

(* Окно ушло, не вернув одолженного: убито или упало. Займ у helper стоит  *)
(* до срока. Скрытая консоль разбуженного ушла с окном, и он снова спит;   *)
(* напечатанное и неразобранное окном пропало (helper держит его на        *)
(* терпении). Новое окно будит и ради прежних записок.                     *)
WindowGone ==
    /\ winGone < MaxWinGone
    /\ winGone' = winGone + 1
    /\ LET woke == {p \in Procs : waking[p] \/ got[p] # {}} IN
       /\ alive' = [p \in Procs |-> alive[p] /\ p \notin woke]
       /\ asleep' = [p \in Procs |-> asleep[p] \/ (alive[p] /\ p \in woke)]
    /\ got' = [p \in Procs |-> {}]
    /\ waking' = [p \in Procs |-> FALSE]
    /\ tried' = [p \in Procs |-> {}]
    /\ console' = {}
    /\ answer' = {}
    /\ UNCHANGED <<conv, gen, handed, inherited, moving, winConv, holder, lead, released,
                   addr, under, owed, made, held, box, hearVars, wake, woken,
                   noteVars, lent, relent,
                   clears, resumes, restarts, crashes, deaths, sleeps>>

(* Разбуженный сам прочёл пункт подъёма через describe_tracker: helper     *)
(* снова может его будить (`reviewWokenTrackerHolders`,                    *)
(* `noteWokenReading`). Чужое чтение того же пункта памяти не трогает.     *)
ReadsItem(p) ==
    /\ alive[p]
    /\ woken[p] # {}
    /\ woken' = [woken EXCEPT ![p] = {}]
    /\ UNCHANGED <<worldVars, addr, under, owed, made, held, answer, console, box,
                   hearVars, asleep, wake, tried, waking, noteVars, lendVars,
                   countVars>>

(***************************************************************************)
(* Шаги, которые система делает сама, без владельца и сессий.              *)
(***************************************************************************)
SystemStep ==
    \/ \E e \in Evs : Print(e) \/ Patience(e)
    \/ \E c \in console : Paste(c) \/ Drop(c)
    \/ Cycle \/ Rename
    \/ \E p \in Procs : Snapshot(p)
    \/ \E p \in Procs : Wake(p) \/ WakeFails(p) \/ Drain(p) \/ Return(p)
    \/ \E p \in Procs : \E s \in SUBSET Evs : Take(p, s)
    \/ \E i \in Ids : LoanExpires(i)

(* Что бывает в каждом мире. Действие, которого в мире не бывает, в его    *)
(* шаг не входит: проверка требует, чтобы сработало каждое.                *)
NextAwake ==
    \/ OwnerChange
    \/ DirectNote
    \/ \E e \in Evs : Print(e)
    \/ \E c \in Evs \X Procs : Paste(c)
    \/ \E c \in Evs \X Procs : Drop(c)
    \/ \E e \in Evs : Patience(e)
    \/ Restart
    \/ Cycle
    \/ Rename
    \/ \E p \in Procs : Snapshot(p)
    \/ \E p \in Procs : ReadBox(p)
    \/ \E p \in Procs : Clear(p)
    \/ Release
    \/ \E p \in Procs : Die(p)

(* С выгрузкой, подъёмом и займом (задача 277).                            *)
NextSteady ==
    \/ NextAwake
    \/ \E p \in Procs : Sleep(p)
    \/ \E p \in Procs : Wake(p)
    \/ \E p \in Procs : WakeFails(p)
    \/ \E p \in Procs : \E s \in SUBSET Evs : Take(p, s)
    \/ \E p \in Procs : Drain(p)
    \/ \E p \in Procs : Return(p)
    \/ \E i \in Ids : LoanExpires(i)
    \/ WindowGone
    \/ \E p \in Procs : ReadsItem(p)

(* С падениями helper.                                                     *)
NextFalling == NextSteady \/ Crash

(* Одну беседу ведут двое (задачи 179 и 243).                              *)
NextShared ==
    \/ NextAwake
    \/ \E p \in Procs : \E i \in Ids : Resume(p, i)

SpecSteady == Init /\ [][NextSteady]_vars
SpecFalling == Init /\ [][NextFalling]_vars
SpecShared == Init /\ [][NextShared]_vars

(***************************************************************************)
(* Свойства.                                                              *)
(***************************************************************************)
(* Улеглось: система больше ничего не сделает сама — окно не будит,       *)
(* не одалживает, не набирает и не возвращает, займ не истекает, — и живые *)
(* сессии прочли свои ящики.                                               *)
Quiet ==
    /\ ~ENABLED SystemStep
    /\ \A p \in Procs : alive[p] => Readable(p) = {}

(* Событие услышала сессия, которой оно было должно, если она жива;        *)
(* спящей оно лежит в ящике её нынешнего id, одолжено окну или уже         *)
(* услышано.                                                               *)
(* Должник, которого окно не подняло или helper помнит разбуженным,        *)
(* не будится, и записки копятся в ящике до моста или следующего подъёма.  *)
(* Одолженное и потерянное окном не пропадает: займ возвращает его в ящик  *)
(* (первое ревью кода задачи 277, находка 2).                              *)
NoLoss ==
    Quiet =>
        \A e \in 1..made :
            LET p == owed[e] IN
            p # "none" =>
                /\ alive[p] => e \in heard[p]
                /\ asleep[p] => e \in heard[p] \cup box[conv[p]] \cup lent[conv[p]]

(* Должное живой или спящей сессии не услышала другая, хотя бы она вела    *)
(* ту же беседу (задача 179).                                              *)
NoStranger == ~stray

(* Ни одно событие не услышано дважды.                                     *)
NeverTwice == ~twice

(* Ни одну записку не услышали дважды: мост проснувшегося и окно,         *)
(* забирающие из одного ящика наперегонки, берут каждую одним путём. В     *)
(* отличие от `NeverTwice`, держится и при вставке после терпения: та      *)
(* слышна раз напечатанным и раз запиской.                                 *)
NoteOnce == ~again
=============================================================================
