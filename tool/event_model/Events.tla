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
(* Ящик записок ведётся по id сессии, и мост берёт из него на вызове       *)
(* `Bash` по id, который называет вызов (`DeviceGuard.takeNotice`). С      *)
(* задачи 179 записка несёт и процесс сессии, а мост берёт записки своего  *)
(* ближайшего корня (`NoticeReader.own`). Здесь id — пара «процесс, номер  *)
(* разговора» (`Ids`), одну беседу два процесса не несут, и ящик по id —   *)
(* тот же ящик по паре. Беседа в двух процессах — в мирах `holder`         *)
(* (`tool/tracker_model`) и `shared` (`tool/lease_model`).                 *)
(* `/clear` даёт процессу Claude Code новый id; цикл helper передаёт       *)
(* задачи и эпики старого id новому (`handTheTrackerToTheNewSession`), а   *)
(* до передачи старый id в реестре жив. Окно ищет консоль по строке        *)
(* панели, а строка несёт id из последнего снимка.                         *)
(*                                                                         *)
(* Устройство `Notes`: "id" — ящик и записка по id, как в коде до          *)
(* починки; "follow" — записка старому id после передачи идёт новому, и    *)
(* передача уносит непрочитанное из ящика старого id.                     *)
(***************************************************************************)
EXTENDS Naturals, FiniteSets

CONSTANTS
    N,            \* сколько событий и записок за прогон
    MaxClears,    \* сколько раз за прогон бывает /clear (на все сессии)
    MaxRestarts,  \* сколько раз helper останавливается штатно
    MaxCrashes,   \* сколько раз helper падает, ничего не сказав
    MaxDeaths,    \* сколько сессий умирает
    Notes         \* "id" или "follow"

ASSUME Notes \in {"id", "follow"}

Procs == {"h", "l"}          \* держатель задачи и ведущая эпика
Ks == 0..MaxClears           \* номер разговора процесса: k-й /clear
Ids == Procs \X Ks           \* id сессии: процесс и номер разговора
None == <<"none", 0>>
Evs == 1..N

VARIABLES
    conv,        \* conv[p]: номер нынешнего разговора процесса p
    alive,       \* alive[p]: процесс жив
    handed,      \* handed[p]: до какого разговора helper передал p
    winConv,     \* winConv[p]: разговор p в последнем снимке окна
    holder,      \* держатель задачи в её файле, None — свободна
    lead,        \* ведущая эпика в его файле
    released,    \* держатель уже отпускал задачу
    addr,        \* addr[e]: адресат события e, None — лента
    owed,        \* owed[e]: процесс, который на миг события держал задачу
                 \* или, при свободной, вёл эпик, "none" — никакой
    made,        \* сколько событий сделано
    held,        \* события, которые helper держит на терпении
    answer,      \* события в ответе, ещё не разобранные окном
    console,     \* пары <<e, p>>: текст ждёт вставки в консоль p
    box,         \* box[id]: записки в ящике этого id
    heard,       \* heard[p]: события, которые процесс p услышал
    twice,       \* кто-то услышал событие дважды
    clears, restarts, crashes, deaths

vars == <<conv, alive, handed, winConv, holder, lead, released, addr, owed,
          made, held, answer, console, box, heard, twice,
          clears, restarts, crashes, deaths>>

TypeOK ==
    /\ conv \in [Procs -> Ks]
    /\ alive \in [Procs -> BOOLEAN]
    /\ handed \in [Procs -> Ks]
    /\ winConv \in [Procs -> Ks]
    /\ holder \in Ids \cup {None}
    /\ lead \in Ids \cup {None}
    /\ released \in BOOLEAN
    /\ addr \in [Evs -> Ids \cup {None}]
    /\ owed \in [Evs -> Procs \cup {"none"}]
    /\ made \in 0..N
    /\ held \subseteq Evs
    /\ answer \subseteq Evs
    /\ console \subseteq Evs \X Procs
    /\ box \in [Ids -> SUBSET Evs]
    /\ heard \in [Procs -> SUBSET Evs]
    /\ twice \in BOOLEAN

Init ==
    /\ conv = [p \in Procs |-> 0]
    /\ alive = [p \in Procs |-> TRUE]
    /\ handed = [p \in Procs |-> 0]
    /\ winConv = [p \in Procs |-> 0]
    /\ holder = <<"h", 0>>
    /\ lead = <<"l", 0>>
    /\ released = FALSE
    /\ addr = [e \in Evs |-> None]
    /\ owed = [e \in Evs |-> "none"]
    /\ made = 0
    /\ held = {}
    /\ answer = {}
    /\ console = {}
    /\ box = [i \in Ids |-> {}]
    /\ heard = [p \in Procs |-> {}]
    /\ twice = FALSE
    /\ clears = 0 /\ restarts = 0 /\ crashes = 0 /\ deaths = 0

(* Живой ли id по реестру helper: старый разговор жив, пока цикл не       *)
(* передал его новому.                                                    *)
Live(i) ==
    /\ i # None
    /\ alive[i[1]]
    /\ handed[i[1]] <= i[2] /\ i[2] <= conv[i[1]]

(* Кому сказать: живой держатель, иначе живая ведущая (`trackerRecipient`, *)
(* `setMode`); никого — лента.                                             *)
Recipient ==
    IF Live(holder) THEN holder ELSE IF Live(lead) THEN lead ELSE None

(* Куда ложится записка id [i]: при "follow" — к разговору, которому цикл *)
(* передал старый id.                                                      *)
(* Кому должно по правде мира, а не по реестру: живой процесс, под любым  *)
(* своим id держащий задачу, а при свободной или мёртвом держателе живой   *)
(* процесс, ведущий эпик.                                                  *)
Owes ==
    IF holder # None /\ alive[holder[1]] THEN holder[1]
    ELSE IF lead # None /\ alive[lead[1]] THEN lead[1] ELSE "none"

Target(i) ==
    IF Notes = "follow" /\ i[2] < handed[i[1]] THEN <<i[1], handed[i[1]]>> ELSE i

Post(b, es) == [i \in Ids |-> IF es = {} THEN b[i]
                              ELSE b[i] \cup {e \in es : Target(addr[e]) = i}]

Hear(p, es) ==
    /\ twice' = (twice \/ (es \cap heard[p] # {}))
    /\ heard' = [heard EXCEPT ![p] = @ \cup es]

(***************************************************************************)
(* Владелец меняет задачу в окне: событие держит helper и несёт ответ.     *)
(***************************************************************************)
OwnerChange ==
    /\ made < N
    /\ LET e == made + 1 IN
       /\ made' = e
       /\ addr' = [addr EXCEPT ![e] = Recipient]
       /\ owed' = [owed EXCEPT ![e] = Owes]
       /\ IF Recipient = None THEN UNCHANGED <<held, answer>>
          ELSE /\ held' = held \cup {e}
               /\ answer' = answer \cup {e}
    /\ UNCHANGED <<conv, alive, handed, winConv, holder, lead, released,
                   console, box, heard, twice, clears, restarts, crashes, deaths>>

(* Изменение сессии, записка о переносе, правка без коммита: записка сразу. *)
DirectNote ==
    /\ made < N
    /\ LET e == made + 1
           r == Recipient IN
       /\ made' = e
       /\ addr' = [addr EXCEPT ![e] = r]
       /\ owed' = [owed EXCEPT ![e] = Owes]
       /\ box' = IF r = None THEN box
                 ELSE [box EXCEPT ![Target(r)] = @ \cup {e}]
    /\ UNCHANGED <<conv, alive, handed, winConv, holder, lead, released,
                   held, answer, console, heard, twice,
                   clears, restarts, crashes, deaths>>

(***************************************************************************)
(* Окно разбирает ответ: печатает событие в консоль адресата, если строка  *)
(* панели с его id есть и консоль берёт текст; иначе не печатает ничего,   *)
(* и событие скажет helper.                                               *)
(***************************************************************************)
Print(e) ==
    /\ e \in answer
    /\ answer' = answer \ {e}
    /\ LET i == addr[e] IN
       console' = IF alive[i[1]] /\ winConv[i[1]] = i[2]
                  THEN console \cup {<<e, i[1]>>} ELSE console
    /\ UNCHANGED <<conv, alive, handed, winConv, holder, lead, released, addr, owed,
                   made, held, box, heard, twice,
                   clears, restarts, crashes, deaths>>

(* Консоль вставила текст: процесс его услышал, окно говорит helper.       *)
Paste(c) ==
    /\ c \in console
    /\ console' = console \ {c}
    /\ held' = held \ {c[1]}
    /\ IF alive[c[2]] THEN Hear(c[2], {c[1]}) ELSE UNCHANGED <<heard, twice>>
    /\ UNCHANGED <<conv, alive, handed, winConv, holder, lead, released, addr, owed,
                   made, answer, box, clears, restarts, crashes, deaths>>

(* Консоль не взяла текст или бросила его: занята, ждёт ответа владельца, *)
(* окно набирает ей другое слово или вставка не дождалась подсказки.       *)
(* Окно helper ничего не говорит.                                          *)
Drop(c) ==
    /\ c \in console
    /\ console' = console \ {c}
    /\ UNCHANGED <<conv, alive, handed, winConv, holder, lead, released, addr, owed,
                   made, held, answer, box, heard, twice,
                   clears, restarts, crashes, deaths>>

(***************************************************************************)
(* Helper: терпение вышло — записка; остановка — записки всему, что       *)
(* держит; падение — держимое пропало.                                     *)
(***************************************************************************)
Patience(e) ==
    /\ e \in held
    /\ held' = held \ {e}
    /\ box' = Post(box, {e})
    /\ UNCHANGED <<conv, alive, handed, winConv, holder, lead, released, addr, owed,
                   made, answer, console, heard, twice,
                   clears, restarts, crashes, deaths>>

Restart ==
    /\ restarts < MaxRestarts
    /\ restarts' = restarts + 1
    /\ held' = {}
    /\ box' = Post(box, held)
    /\ UNCHANGED <<conv, alive, handed, winConv, holder, lead, released, addr, owed,
                   made, answer, console, heard, twice,
                   clears, crashes, deaths>>

Crash ==
    /\ crashes < MaxCrashes
    /\ crashes' = crashes + 1
    /\ held' = {}
    /\ UNCHANGED <<conv, alive, handed, winConv, holder, lead, released, addr, owed,
                   made, answer, console, box, heard, twice,
                   clears, restarts, deaths>>

(***************************************************************************)
(* Цикл helper: разговор, пошедший дальше, получает задачи и эпики старого *)
(* id; старый id больше не жив. При "follow" непрочитанное из ящиков       *)
(* старых id уходит к новому.                                              *)
(***************************************************************************)
Hand(p) ==
    /\ alive[p]
    /\ handed[p] < conv[p]
    /\ LET old(i) == i # None /\ i[1] = p /\ i[2] < conv[p]
           now == <<p, conv[p]>> IN
       /\ handed' = [handed EXCEPT ![p] = conv[p]]
       /\ holder' = IF old(holder) THEN now ELSE holder
       /\ lead' = IF old(lead) THEN now ELSE lead
       /\ box' = IF Notes = "follow"
                 THEN [i \in Ids |->
                         IF old(i) THEN {}
                         ELSE IF i = now
                              THEN box[i] \cup UNION {box[j] : j \in {k \in Ids : old(k)}}
                              ELSE box[i]]
                 ELSE box
    /\ UNCHANGED <<conv, alive, winConv, released, addr, owed, made, held, answer,
                   console, heard, twice, clears, restarts, crashes, deaths>>

(* Окно получает снимок: строка панели несёт нынешний id процесса.         *)
Snapshot(p) ==
    /\ alive[p]
    /\ winConv[p] # conv[p]
    /\ winConv' = [winConv EXCEPT ![p] = conv[p]]
    /\ UNCHANGED <<conv, alive, handed, holder, lead, released, addr, owed, made,
                   held, answer, console, box, heard, twice,
                   clears, restarts, crashes, deaths>>

(***************************************************************************)
(* Сессии.                                                                *)
(***************************************************************************)
(* Вызов Bash: мост берёт записки по нынешнему id.                         *)
ReadBox(p) ==
    /\ alive[p]
    /\ box[<<p, conv[p]>>] # {}
    /\ box' = [box EXCEPT ![<<p, conv[p]>>] = {}]
    /\ Hear(p, box[<<p, conv[p]>>])
    /\ UNCHANGED <<conv, alive, handed, winConv, holder, lead, released, addr, owed,
                   made, held, answer, console, clears, restarts, crashes, deaths>>

(* /clear: тот же процесс, новый id.                                       *)
Clear(p) ==
    /\ alive[p]
    /\ clears < MaxClears
    /\ conv[p] < MaxClears
    /\ clears' = clears + 1
    /\ conv' = [conv EXCEPT ![p] = @ + 1]
    /\ UNCHANGED <<alive, handed, winConv, holder, lead, released, addr, owed, made,
                   held, answer, console, box, heard, twice,
                   restarts, crashes, deaths>>

(* Держатель отпускает задачу: события идут ведущей.                       *)
Release ==
    /\ ~released
    /\ holder # None
    /\ released' = TRUE
    /\ holder' = None
    /\ UNCHANGED <<conv, alive, handed, winConv, lead, addr, owed, made, held,
                   answer, console, box, heard, twice,
                   clears, restarts, crashes, deaths>>

Die(p) ==
    /\ alive[p]
    /\ deaths < MaxDeaths
    /\ deaths' = deaths + 1
    /\ alive' = [alive EXCEPT ![p] = FALSE]
    /\ UNCHANGED <<conv, handed, winConv, holder, lead, released, addr, owed, made,
                   held, answer, console, box, heard, twice,
                   clears, restarts, crashes>>

(***************************************************************************)
(* Шаги, которые система делает сама, без владельца и сессий.              *)
(***************************************************************************)
SystemStep ==
    \/ \E e \in Evs : Print(e) \/ Patience(e)
    \/ \E c \in console : Paste(c) \/ Drop(c)
    \/ \E p \in Procs : Hand(p) \/ Snapshot(p)

(* Без падений helper: мир, где их нет, не должен ждать действия Crash.   *)
NextSteady ==
    \/ OwnerChange
    \/ DirectNote
    \/ \E e \in Evs : Print(e)
    \/ \E c \in Evs \X Procs : Paste(c)
    \/ \E c \in Evs \X Procs : Drop(c)
    \/ \E e \in Evs : Patience(e)
    \/ Restart
    \/ \E p \in Procs : Hand(p)
    \/ \E p \in Procs : Snapshot(p)
    \/ \E p \in Procs : ReadBox(p)
    \/ \E p \in Procs : Clear(p)
    \/ Release
    \/ \E p \in Procs : Die(p)

NextFalling == NextSteady \/ Crash

SpecSteady == Init /\ [][NextSteady]_vars
SpecFalling == Init /\ [][NextFalling]_vars

(***************************************************************************)
(* Свойства.                                                              *)
(***************************************************************************)
(* Улеглось: система больше ничего не сделает сама, и живые сессии         *)
(* прочли свои ящики.                                                     *)
Quiet ==
    /\ ~ENABLED SystemStep
    /\ \A p \in Procs : alive[p] => box[<<p, conv[p]>>] = {}

(* Событие услышал процесс, которому оно было должно, если он жив.        *)
NoLoss ==
    Quiet =>
        \A e \in 1..made :
            owed[e] # "none" /\ alive[owed[e]] => e \in heard[owed[e]]

(* Ни одно событие не услышано дважды.                                     *)
NeverTwice == ~twice
=============================================================================
