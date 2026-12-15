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
EXTENDS Naturals, FiniteSets

CONSTANTS
    N,            \* сколько событий и записок за прогон
    MaxClears,    \* сколько раз за прогон бывает /clear (на все сессии)
    MaxRestarts,  \* сколько раз helper останавливается штатно
    MaxCrashes,   \* сколько раз helper падает, ничего не сказав
    MaxDeaths,    \* сколько сессий умирает
    MaxSleeps,    \* сколько раз за прогон сессию выгружают
    MaxWinGone,   \* сколько раз окно уходит, не вернув одолженного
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
    asleep,      \* asleep[p]: процесса нет, серый ряд его беседы свой
    wake,        \* wake[id]: записки ящика id с отметкой «будит»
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
    clears, restarts, crashes, deaths, sleeps, winGone

sleepVars == <<asleep, wake, woken, tried, waking>>
noteVars == <<noted, again>>
lendVars == <<lent, got, relent>>

vars == <<conv, alive, handed, winConv, holder, lead, released, addr, owed,
          made, held, answer, console, box, heard, twice,
          sleepVars, noteVars, lendVars,
          clears, restarts, crashes, deaths, sleeps, winGone>>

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
    \* Консоль живёт, пока жив её процесс (`Sleep`, `Die`, `WindowGone`).
    /\ \A c \in console : alive[c[2]]
    /\ box \in [Ids -> SUBSET Evs]
    /\ heard \in [Procs -> SUBSET Evs]
    /\ twice \in BOOLEAN
    /\ asleep \in [Procs -> BOOLEAN]
    /\ \A p \in Procs : ~(alive[p] /\ asleep[p])
    /\ wake \in [Ids -> SUBSET Evs]
    /\ lent \in [Ids -> SUBSET Evs]
    /\ \A i \in Ids : wake[i] \subseteq box[i] \cup lent[i]
    /\ \A i \in Ids : box[i] \cap lent[i] = {}
    /\ woken \in [Procs -> SUBSET {"take", "bridge"}]
    /\ tried \in [Procs -> SUBSET Evs]
    /\ waking \in [Procs -> BOOLEAN]
    /\ noted \in [Procs -> SUBSET Evs]
    /\ again \in BOOLEAN
    /\ got \in [Procs -> SUBSET Evs]
    /\ relent \subseteq Evs
    /\ winGone \in 0..MaxWinGone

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
    /\ asleep = [p \in Procs |-> FALSE]
    /\ wake = [i \in Ids |-> {}]
    /\ woken = [p \in Procs |-> {}]
    /\ tried = [p \in Procs |-> {}]
    /\ waking = [p \in Procs |-> FALSE]
    /\ noted = [p \in Procs |-> {}]
    /\ again = FALSE
    /\ lent = [i \in Ids |-> {}]
    /\ got = [p \in Procs |-> {}]
    /\ relent = {}
    /\ clears = 0 /\ restarts = 0 /\ crashes = 0 /\ deaths = 0 /\ sleeps = 0
    /\ winGone = 0

(* Процесс есть или спит: для трекера он жив (задача 277).                *)
Up(p) == alive[p] \/ asleep[p]

(* Нынешний id процесса.                                                   *)
Cur(p) == <<p, conv[p]>>

(* Живой ли id для трекера: по реестру helper — старый разговор жив, пока *)
(* цикл не передал его новому, — или спит. Спит процесс только после      *)
(* передачи (`Sleep`), и его серый ряд несёт нынешний разговор.           *)
Live(i) ==
    /\ i # None
    /\ Up(i[1])
    /\ handed[i[1]] <= i[2] /\ i[2] <= conv[i[1]]

(* Кому сказать: живой держатель, иначе живая ведущая (`trackerRecipient`, *)
(* `setMode`); никого — лента.                                             *)
Recipient ==
    IF Live(holder) THEN holder ELSE IF Live(lead) THEN lead ELSE None

(* Куда ложится записка id [i]: при "follow" — к разговору, которому цикл *)
(* передал старый id.                                                      *)
(* Кому должно по правде мира, а не по реестру: живой или спящий процесс, *)
(* под любым своим id держащий задачу, а при свободной или мёртвом         *)
(* держателе живой или спящий процесс, ведущий эпик.                       *)
Owes ==
    IF holder # None /\ Up(holder[1]) THEN holder[1]
    ELSE IF lead # None /\ Up(lead[1]) THEN lead[1] ELSE "none"

Target(i) ==
    IF Notes = "follow" /\ i[2] < handed[i[1]] THEN <<i[1], handed[i[1]]>> ELSE i

Post(b, es) == [i \in Ids |-> IF es = {} THEN b[i]
                              ELSE b[i] \cup {e \in es : Target(addr[e]) = i}]

(* Записка, легшая в ящик спящего, будит его: отметку ставит тот же       *)
(* `tellTracker`, что кладёт, по тому, спит ли адресат сейчас.             *)
Mark(w, es) == [i \in Ids |-> IF es = {} \/ ~asleep[i[1]] THEN w[i]
                             ELSE w[i] \cup {e \in es : Target(addr[e]) = i}]

Hear(p, es) ==
    /\ twice' = (twice \/ (es \cap heard[p] # {}))
    /\ heard' = [heard EXCEPT ![p] = @ \cup es]

(* Услышано запиской из ящика: мостом или набрано окном после подъёма.    *)
(* Повтор того, что вернулось в ящик само, пока окно его держало            *)
(* (relent), — по замыслу: текст несёт id события.                          *)
HearNote(p, es) ==
    /\ Hear(p, es)
    /\ again' = (again \/ ((es \cap noted[p]) \ relent # {}))
    /\ noted' = [noted EXCEPT ![p] = @ \cup es]

(***************************************************************************)
(* Владелец меняет задачу в окне: событие держит helper и несёт ответ.     *)
(***************************************************************************)
OwnerChange ==
    /\ made < N
    /\ LET e == made + 1 IN
       /\ made' = e
       /\ addr' = [addr EXCEPT ![e] = Recipient]
       /\ owed' = [owed EXCEPT ![e] = Owes]
       \* Спящему печатать некуда: helper кладёт запиской сразу, будя его,
       \* и окну не даёт ничего (`holdTrackerEvents`, задача 277).
       /\ IF Recipient = None THEN UNCHANGED <<held, answer, box, wake>>
          ELSE IF asleep[Recipient[1]]
          THEN /\ box' = [box EXCEPT ![Target(Recipient)] = @ \cup {e}]
               /\ wake' = [wake EXCEPT ![Target(Recipient)] = @ \cup {e}]
               /\ UNCHANGED <<held, answer>>
          ELSE /\ held' = held \cup {e}
               /\ answer' = answer \cup {e}
               /\ UNCHANGED <<box, wake>>
    /\ UNCHANGED <<conv, alive, handed, winConv, holder, lead, released,
                   console, heard, twice, asleep, woken, tried, waking, noteVars,
                   clears, restarts, crashes, deaths, sleeps,
                   lendVars, winGone>>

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
       /\ wake' = IF r = None \/ ~asleep[r[1]] THEN wake
                  ELSE [wake EXCEPT ![Target(r)] = @ \cup {e}]
    /\ UNCHANGED <<conv, alive, handed, winConv, holder, lead, released,
                   held, answer, console, heard, twice,
                   asleep, woken, tried, waking, noteVars,
                   clears, restarts, crashes, deaths, sleeps,
                   lendVars, winGone>>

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
                   made, held, box, heard, twice, sleepVars, noteVars,
                   clears, restarts, crashes, deaths, sleeps,
                   lendVars, winGone>>

(* Консоль вставила текст: процесс его услышал, окно говорит helper.       *)
Paste(c) ==
    /\ c \in console
    /\ console' = console \ {c}
    /\ held' = held \ {c[1]}
    /\ Hear(c[2], {c[1]})
    /\ UNCHANGED <<conv, alive, handed, winConv, holder, lead, released, addr, owed,
                   made, answer, box, sleepVars, noteVars,
                   clears, restarts, crashes, deaths, sleeps,
                   lendVars, winGone>>

(* Консоль не взяла текст или бросила его: занята, ждёт ответа владельца, *)
(* окно набирает ей другое слово или вставка не дождалась подсказки.       *)
(* Окно helper ничего не говорит.                                          *)
Drop(c) ==
    /\ c \in console
    /\ console' = console \ {c}
    /\ UNCHANGED <<conv, alive, handed, winConv, holder, lead, released, addr, owed,
                   made, held, answer, box, heard, twice, sleepVars, noteVars,
                   clears, restarts, crashes, deaths, sleeps,
                   lendVars, winGone>>

(***************************************************************************)
(* Helper: терпение вышло — записка; остановка — записки всему, что       *)
(* держит; падение — держимое пропало.                                     *)
(***************************************************************************)
Patience(e) ==
    /\ e \in held
    /\ held' = held \ {e}
    /\ box' = Post(box, {e})
    /\ wake' = Mark(wake, {e})
    /\ UNCHANGED <<conv, alive, handed, winConv, holder, lead, released, addr, owed,
                   made, answer, console, heard, twice,
                   asleep, woken, tried, waking, noteVars,
                   clears, restarts, crashes, deaths, sleeps,
                   lendVars, winGone>>

(* Одолженное при старте helper возвращается в ящик под прежним именем,    *)
(* с прежней отметкой; то, что окно ещё держит, оно наберёт, и мост даст    *)
(* его второй раз (relent).                                                *)
GiveBack ==
    /\ lent' = [i \in Ids |-> {}]
    /\ relent' = relent \cup UNION {lent[i] \cap got[i[1]] : i \in Ids}

Restart ==
    /\ restarts < MaxRestarts
    /\ restarts' = restarts + 1
    /\ held' = {}
    /\ box' = [i \in Ids |-> Post(box, held)[i] \cup lent[i]]
    /\ wake' = Mark(wake, held)
    /\ GiveBack
    \* Память о разбуженных — в helper: перезапуск её стирает.
    /\ woken' = [p \in Procs |-> {}]
    /\ UNCHANGED <<conv, alive, handed, winConv, holder, lead, released, addr, owed,
                   made, answer, console, heard, twice,
                   asleep, tried, waking, noteVars, got,
                   clears, crashes, deaths, sleeps, winGone>>

(* Падение: держимое пропало; новый helper при старте возвращает          *)
(* одолженное, как после остановки.                                        *)
Crash ==
    /\ crashes < MaxCrashes
    /\ crashes' = crashes + 1
    /\ held' = {}
    /\ box' = [i \in Ids |-> box[i] \cup lent[i]]
    /\ GiveBack
    /\ woken' = [p \in Procs |-> {}]
    /\ UNCHANGED <<conv, alive, handed, winConv, holder, lead, released, addr, owed,
                   made, answer, console, heard, twice,
                   asleep, wake, tried, waking, noteVars, got,
                   clears, restarts, deaths, sleeps, winGone>>

(***************************************************************************)
(* Цикл helper: разговор, пошедший дальше, получает задачи и эпики старого *)
(* id; старый id больше не жив. При "follow" непрочитанное из ящиков       *)
(* старых id уходит к новому, и одолженное окну тоже, одолженным же       *)
(* (`LeaseNoticeBox.handOn`): вернётся оно уже под новый id.               *)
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
       /\ lent' = IF Notes = "follow"
                  THEN [i \in Ids |->
                          IF old(i) THEN {}
                          ELSE IF i = now
                               THEN lent[i] \cup UNION {lent[j] : j \in {k \in Ids : old(k)}}
                               ELSE lent[i]]
                  ELSE lent
       \* Отметка «будит» едет с запиской: она в имени её файла (`handOn`).
       /\ wake' = IF Notes = "follow"
                  THEN [i \in Ids |->
                          IF old(i) THEN {}
                          ELSE IF i = now
                               THEN wake[i] \cup UNION {wake[j] : j \in {k \in Ids : old(k)}}
                               ELSE wake[i]]
                  ELSE wake
    /\ UNCHANGED <<conv, alive, winConv, released, addr, owed, made, held, answer,
                   console, heard, twice, asleep, woken, tried, waking, noteVars,
                   clears, restarts, crashes, deaths, sleeps,
                   got, relent, winGone>>

(* Окно получает снимок: строка панели несёт нынешний id процесса.         *)
Snapshot(p) ==
    /\ alive[p]
    /\ winConv[p] # conv[p]
    /\ winConv' = [winConv EXCEPT ![p] = conv[p]]
    /\ UNCHANGED <<conv, alive, handed, holder, lead, released, addr, owed, made,
                   held, answer, console, box, heard, twice, sleepVars, noteVars,
                   clears, restarts, crashes, deaths, sleeps,
                   lendVars, winGone>>

(***************************************************************************)
(* Сессии.                                                                *)
(***************************************************************************)
(* Вызов Bash: мост берёт записки по нынешнему id; одолженных он не видит. *)
(* Взял будящую — helper видит, что она ушла из ящика не займом, и помнит  *)
(* сессию разбуженной (первое ревью кода задачи 277, находка 4).           *)
ReadBox(p) ==
    /\ alive[p]
    /\ box[Cur(p)] # {}
    /\ box' = [box EXCEPT ![Cur(p)] = {}]
    /\ wake' = [wake EXCEPT ![Cur(p)] = @ \cap lent[Cur(p)]]
    /\ woken' = [woken EXCEPT ![p] =
                    IF box[Cur(p)] \cap wake[Cur(p)] # {} THEN @ \cup {"bridge"} ELSE @]
    /\ HearNote(p, box[Cur(p)])
    /\ UNCHANGED <<conv, alive, handed, winConv, holder, lead, released, addr, owed,
                   made, held, answer, console, asleep, tried, waking, lendVars,
                   clears, restarts, crashes, deaths, sleeps, winGone>>

(* /clear: тот же процесс, новый id. В скрытую консоль разбуженного,       *)
(* пока окно его ждёт или набирает, владелец не пишет.                     *)
Clear(p) ==
    /\ alive[p]
    /\ ~waking[p] /\ got[p] = {}
    /\ clears < MaxClears
    /\ conv[p] < MaxClears
    /\ clears' = clears + 1
    /\ conv' = [conv EXCEPT ![p] = @ + 1]
    /\ UNCHANGED <<alive, handed, winConv, holder, lead, released, addr, owed, made,
                   held, answer, console, box, heard, twice, sleepVars, noteVars,
                   restarts, crashes, deaths, sleeps,
                   lendVars, winGone>>

(* Держатель отпускает задачу: события идут ведущей.                       *)
Release ==
    /\ ~released
    /\ holder # None
    /\ released' = TRUE
    /\ holder' = None
    /\ UNCHANGED <<conv, alive, handed, winConv, lead, addr, owed, made, held,
                   answer, console, box, heard, twice, sleepVars, noteVars,
                   clears, restarts, crashes, deaths, sleeps,
                   lendVars, winGone>>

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
    /\ ConsoleGone(p)
    /\ UNCHANGED <<conv, handed, winConv, holder, lead, released, addr, owed, made,
                   held, answer, box, heard, twice,
                   wake, woken, tried, waking, noteVars,
                   clears, restarts, crashes, sleeps,
                   lendVars, winGone>>

(***************************************************************************)
(* Спящий держатель (задача 277).                                          *)
(***************************************************************************)
(* Выгрузка: процесса нет, серый ряд своей беседы есть. Только после       *)
(* передачи: ряд несёт нынешний разговор, а старый id после /clear,        *)
(* не переданный циклом, у спящего не смоделирован (README).               *)
Sleep(p) ==
    /\ alive[p]
    /\ handed[p] = conv[p]
    /\ sleeps < MaxSleeps
    /\ sleeps' = sleeps + 1
    /\ alive' = [alive EXCEPT ![p] = FALSE]
    /\ asleep' = [asleep EXCEPT ![p] = TRUE]
    /\ ConsoleGone(p)
    /\ UNCHANGED <<conv, handed, winConv, holder, lead, released, addr, owed, made,
                   held, answer, box, heard, twice,
                   wake, woken, tried, waking, noteVars,
                   clears, restarts, crashes, deaths,
                   lendVars, winGone>>

(* Должник: спит, в ящике его нынешнего id лежит будящая записка новее    *)
(* тех, ради которых этот запуск окна его уже будил, и helper не помнит    *)
(* его разбуженным (`trackerOwed`, `SleeperWaker`). Одолженное helper      *)
(* в ящике не видит.                                                       *)
Owed(p) ==
    /\ asleep[p]
    /\ woken[p] = {}
    /\ ~waking[p]
    /\ (wake[Cur(p)] \cap box[Cur(p)]) \ tried[p] # {}

(* Окно поднимает должника скрытой консолью; тот же разговор, тот же id.   *)
Wake(p) ==
    /\ Owed(p)
    /\ tried' = [tried EXCEPT ![p] = wake[Cur(p)] \cap box[Cur(p)]]
    /\ asleep' = [asleep EXCEPT ![p] = FALSE]
    /\ alive' = [alive EXCEPT ![p] = TRUE]
    /\ waking' = [waking EXCEPT ![p] = TRUE]
    /\ UNCHANGED <<conv, handed, winConv, holder, lead, released, addr, owed, made,
                   held, answer, console, box, heard, twice, wake, woken, noteVars,
                   clears, restarts, crashes, deaths, sleeps,
                   lendVars, winGone>>

(* Подъём не удался (`ConsoleAttachFailed`, ряд исчез): записки остаются  *)
(* в ящике, тот же `serial` второй раз не будит.                          *)
WakeFails(p) ==
    /\ Owed(p)
    /\ tried' = [tried EXCEPT ![p] = wake[Cur(p)] \cap box[Cur(p)]]
    /\ UNCHANGED <<conv, alive, handed, winConv, holder, lead, released, addr, owed,
                   made, held, answer, console, box, heard, twice,
                   asleep, wake, woken, waking, noteVars,
                   clears, restarts, crashes, deaths, sleeps,
                   lendVars, winGone>>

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
    /\ s \subseteq box[Cur(p)]
    /\ alive[p] \/ s = box[Cur(p)]
    /\ LET i == Cur(p)
           rest == box[i] \ s IN
       /\ box' = [box EXCEPT ![i] = {}]
       /\ lent' = [lent EXCEPT ![i] = @ \cup s]
       /\ got' = [got EXCEPT ![p] = @ \cup s]
       /\ wake' = [wake EXCEPT ![i] = @ \ rest]
       /\ woken' = [woken EXCEPT ![p] =
                      @ \cup (IF s \cap wake[i] # {} THEN {"take"} ELSE {})
                        \cup (IF rest \cap wake[i] # {} THEN {"bridge"} ELSE {})]
       /\ HearNote(p, rest)
    /\ waking' = [waking EXCEPT ![p] = FALSE]
    /\ UNCHANGED <<conv, alive, handed, winConv, holder, lead, released, addr, owed,
                   made, held, answer, console, asleep, tried, relent,
                   clears, restarts, crashes, deaths, sleeps, winGone>>

(* Окно набрало одолженное (Enter ушёл): проснувшийся слышит, окно         *)
(* говорит `tracker_notes_done`, и helper удаляет одолженные файлы. Набор  *)
(* и `done` — один шаг: перезапуск helper между ними вернул бы набранное   *)
(* в ящик, и мост дал бы его второй раз (это `relent`, но иным путём:      *)
(* README).                                                                *)
Drain(p) ==
    /\ got[p] # {}
    /\ alive[p]
    /\ HearNote(p, got[p])
    /\ lent' = [i \in Ids |-> IF i[1] = p THEN lent[i] \ got[p] ELSE lent[i]]
    /\ wake' = [i \in Ids |-> IF i[1] = p THEN wake[i] \ (got[p] \cap lent[i])
                              ELSE wake[i]]
    /\ got' = [got EXCEPT ![p] = {}]
    /\ UNCHANGED <<conv, alive, handed, winConv, holder, lead, released, addr, owed,
                   made, held, answer, console, box, asleep, woken, tried, waking,
                   relent, clears, restarts, crashes, deaths, sleeps, winGone>>

(* Консоль бросила набор (`onDropped`), процесс ушёл или окно закрывается: *)
(* окно возвращает одолженное (`tracker_notes_return`). Helper кладёт      *)
(* файлы под прежним именем, с прежней отметкой, и забывает память         *)
(* подъёма, поставленную займом: подъёма не было. Что уже вернулось само,  *)
(* helper не находит.                                                      *)
Return(p) ==
    /\ got[p] # {}
    /\ box' = [i \in Ids |-> IF i[1] = p THEN box[i] \cup (lent[i] \cap got[p])
                             ELSE box[i]]
    /\ lent' = [i \in Ids |-> IF i[1] = p THEN lent[i] \ got[p] ELSE lent[i]]
    /\ got' = [got EXCEPT ![p] = {}]
    /\ woken' = [woken EXCEPT ![p] = @ \ {"take"}]
    /\ UNCHANGED <<conv, alive, handed, winConv, holder, lead, released, addr, owed,
                   made, held, answer, console, heard, twice, asleep, wake, tried,
                   waking, noteVars, relent,
                   clears, restarts, crashes, deaths, sleeps, winGone>>

(* Займ истёк (120 с): helper возвращает одолженное сам, как `return`.     *)
(* Окно, ещё держащее его, наберёт его, и мост даст его второй раз         *)
(* (relent).                                                               *)
LoanExpires(i) ==
    /\ lent[i] # {}
    /\ box' = [box EXCEPT ![i] = @ \cup lent[i]]
    /\ lent' = [lent EXCEPT ![i] = {}]
    /\ relent' = relent \cup (lent[i] \cap got[i[1]])
    /\ woken' = [woken EXCEPT ![i[1]] = @ \ {"take"}]
    /\ UNCHANGED <<conv, alive, handed, winConv, holder, lead, released, addr, owed,
                   made, held, answer, console, heard, twice, asleep, wake, tried,
                   waking, noteVars, got,
                   clears, restarts, crashes, deaths, sleeps, winGone>>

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
    /\ UNCHANGED <<conv, handed, winConv, holder, lead, released, addr, owed,
                   made, held, box, heard, twice, wake, woken, noteVars,
                   lent, relent, clears, restarts, crashes, deaths, sleeps>>

(* Разбуженный сам прочёл пункт подъёма через describe_tracker: helper     *)
(* снова может его будить (`reviewWokenTrackerHolders`,                    *)
(* `noteWokenReading`). Чужое чтение того же пункта памяти не трогает.     *)
ReadsItem(p) ==
    /\ alive[p]
    /\ woken[p] # {}
    /\ woken' = [woken EXCEPT ![p] = {}]
    /\ UNCHANGED <<conv, alive, handed, winConv, holder, lead, released, addr, owed,
                   made, held, answer, console, box, heard, twice,
                   asleep, wake, tried, waking, noteVars, lendVars,
                   clears, restarts, crashes, deaths, sleeps, winGone>>

(***************************************************************************)
(* Шаги, которые система делает сама, без владельца и сессий.              *)
(***************************************************************************)
SystemStep ==
    \/ \E e \in Evs : Print(e) \/ Patience(e)
    \/ \E c \in console : Paste(c) \/ Drop(c)
    \/ \E p \in Procs : Hand(p) \/ Snapshot(p)
    \/ \E p \in Procs : Wake(p) \/ WakeFails(p) \/ Drain(p) \/ Return(p)
    \/ \E p \in Procs : \E s \in SUBSET Evs : Take(p, s)
    \/ \E i \in Ids : LoanExpires(i)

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
    \/ \E p \in Procs : Sleep(p)
    \/ \E p \in Procs : Wake(p)
    \/ \E p \in Procs : WakeFails(p)
    \/ \E p \in Procs : \E s \in SUBSET Evs : Take(p, s)
    \/ \E p \in Procs : Drain(p)
    \/ \E p \in Procs : Return(p)
    \/ \E i \in Ids : LoanExpires(i)
    \/ WindowGone
    \/ \E p \in Procs : ReadsItem(p)

NextFalling == NextSteady \/ Crash

SpecSteady == Init /\ [][NextSteady]_vars
SpecFalling == Init /\ [][NextFalling]_vars

(***************************************************************************)
(* Свойства.                                                              *)
(***************************************************************************)
(* Улеглось: система больше ничего не сделает сама — окно не будит,       *)
(* не одалживает, не набирает и не возвращает, займ не истекает, — и живые *)
(* сессии прочли свои ящики.                                               *)
Quiet ==
    /\ ~ENABLED SystemStep
    /\ \A p \in Procs : alive[p] => box[Cur(p)] = {}

(* Событие услышал процесс, которому оно было должно, если он жив; спящему *)
(* оно лежит в ящике его нынешнего id, одолжено окну или уже услышано.     *)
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
                /\ asleep[p] => e \in heard[p] \cup box[Cur(p)] \cup lent[Cur(p)]

(* Ни одно событие не услышано дважды.                                     *)
NeverTwice == ~twice

(* Ни одну записку не услышали дважды: мост проснувшегося и окно,         *)
(* забирающие из одного ящика наперегонки, берут каждую одним путём. В     *)
(* отличие от `NeverTwice`, держится и при вставке после терпения: та      *)
(* слышна раз напечатанной и раз запиской.                                 *)
NoteOnce == ~again
=============================================================================
