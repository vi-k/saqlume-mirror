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
(* набирает, а не набранное возвращает без отметки                        *)
(* (`tracker_notes_return`). Забравшего helper не зовёт снова, пока тот   *)
(* не прочёл пункт подъёма (`woken`, `reviewWokenTrackerHolders`).        *)
(***************************************************************************)
EXTENDS Naturals, FiniteSets

CONSTANTS
    N,            \* сколько событий и записок за прогон
    MaxClears,    \* сколько раз за прогон бывает /clear (на все сессии)
    MaxRestarts,  \* сколько раз helper останавливается штатно
    MaxCrashes,   \* сколько раз helper падает, ничего не сказав
    MaxDeaths,    \* сколько сессий умирает
    MaxSleeps,    \* сколько раз за прогон сессию выгружают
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
    woken,       \* woken[p]: helper помнит, что окно забрало записки p
                 \* (`TrackerState.woken`), и до чтения не зовёт его снова
    tried,       \* tried[p]: будящие записки, ради которых окно уже будило
                 \* p (`SleeperWaker._woken`, по `serial`)
    waking,      \* waking[p]: окно подняло p и ждёт его строку ввода
    noted,       \* noted[p]: события, которые p услышал запиской
    again,       \* кто-то дважды услышал запиской одно событие
    clears, restarts, crashes, deaths, sleeps

sleepVars == <<asleep, wake, woken, tried, waking>>
noteVars == <<noted, again>>

vars == <<conv, alive, handed, winConv, holder, lead, released, addr, owed,
          made, held, answer, console, box, heard, twice,
          sleepVars, noteVars,
          clears, restarts, crashes, deaths, sleeps>>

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
    /\ asleep \in [Procs -> BOOLEAN]
    /\ \A p \in Procs : ~(alive[p] /\ asleep[p])
    /\ wake \in [Ids -> SUBSET Evs]
    /\ \A i \in Ids : wake[i] \subseteq box[i]
    /\ woken \in [Procs -> BOOLEAN]
    /\ tried \in [Procs -> SUBSET Evs]
    /\ waking \in [Procs -> BOOLEAN]
    /\ noted \in [Procs -> SUBSET Evs]
    /\ again \in BOOLEAN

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
    /\ woken = [p \in Procs |-> FALSE]
    /\ tried = [p \in Procs |-> {}]
    /\ waking = [p \in Procs |-> FALSE]
    /\ noted = [p \in Procs |-> {}]
    /\ again = FALSE
    /\ clears = 0 /\ restarts = 0 /\ crashes = 0 /\ deaths = 0 /\ sleeps = 0

(* Процесс есть или спит: для трекера он жив (задача 277).                *)
Up(p) == alive[p] \/ asleep[p]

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
HearNote(p, es) ==
    /\ Hear(p, es)
    /\ again' = (again \/ (es \cap noted[p] # {}))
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
                   clears, restarts, crashes, deaths, sleeps>>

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
                   clears, restarts, crashes, deaths, sleeps>>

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
                   clears, restarts, crashes, deaths, sleeps>>

(* Консоль вставила текст: процесс его услышал, окно говорит helper.       *)
Paste(c) ==
    /\ c \in console
    /\ console' = console \ {c}
    /\ held' = held \ {c[1]}
    /\ IF alive[c[2]] THEN Hear(c[2], {c[1]}) ELSE UNCHANGED <<heard, twice>>
    /\ UNCHANGED <<conv, alive, handed, winConv, holder, lead, released, addr, owed,
                   made, answer, box, sleepVars, noteVars,
                   clears, restarts, crashes, deaths, sleeps>>

(* Консоль не взяла текст или бросила его: занята, ждёт ответа владельца, *)
(* окно набирает ей другое слово или вставка не дождалась подсказки.       *)
(* Окно helper ничего не говорит.                                          *)
Drop(c) ==
    /\ c \in console
    /\ console' = console \ {c}
    /\ UNCHANGED <<conv, alive, handed, winConv, holder, lead, released, addr, owed,
                   made, held, answer, box, heard, twice, sleepVars, noteVars,
                   clears, restarts, crashes, deaths, sleeps>>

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
                   clears, restarts, crashes, deaths, sleeps>>

Restart ==
    /\ restarts < MaxRestarts
    /\ restarts' = restarts + 1
    /\ held' = {}
    /\ box' = Post(box, held)
    /\ wake' = Mark(wake, held)
    \* Память о разбуженных — в helper: перезапуск её стирает.
    /\ woken' = [p \in Procs |-> FALSE]
    /\ UNCHANGED <<conv, alive, handed, winConv, holder, lead, released, addr, owed,
                   made, answer, console, heard, twice,
                   asleep, tried, waking, noteVars,
                   clears, crashes, deaths, sleeps>>

Crash ==
    /\ crashes < MaxCrashes
    /\ crashes' = crashes + 1
    /\ held' = {}
    /\ woken' = [p \in Procs |-> FALSE]
    /\ UNCHANGED <<conv, alive, handed, winConv, holder, lead, released, addr, owed,
                   made, answer, console, box, heard, twice,
                   asleep, wake, tried, waking, noteVars,
                   clears, restarts, deaths, sleeps>>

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
                   clears, restarts, crashes, deaths, sleeps>>

(* Окно получает снимок: строка панели несёт нынешний id процесса.         *)
Snapshot(p) ==
    /\ alive[p]
    /\ winConv[p] # conv[p]
    /\ winConv' = [winConv EXCEPT ![p] = conv[p]]
    /\ UNCHANGED <<conv, alive, handed, holder, lead, released, addr, owed, made,
                   held, answer, console, box, heard, twice, sleepVars, noteVars,
                   clears, restarts, crashes, deaths, sleeps>>

(***************************************************************************)
(* Сессии.                                                                *)
(***************************************************************************)
(* Вызов Bash: мост берёт записки по нынешнему id.                         *)
ReadBox(p) ==
    /\ alive[p]
    /\ box[<<p, conv[p]>>] # {}
    /\ box' = [box EXCEPT ![<<p, conv[p]>>] = {}]
    /\ wake' = [wake EXCEPT ![<<p, conv[p]>>] = {}]
    /\ HearNote(p, box[<<p, conv[p]>>])
    /\ UNCHANGED <<conv, alive, handed, winConv, holder, lead, released, addr, owed,
                   made, held, answer, console, asleep, woken, tried, waking,
                   clears, restarts, crashes, deaths, sleeps>>

(* /clear: тот же процесс, новый id.                                       *)
Clear(p) ==
    /\ alive[p]
    /\ clears < MaxClears
    /\ conv[p] < MaxClears
    /\ clears' = clears + 1
    /\ conv' = [conv EXCEPT ![p] = @ + 1]
    /\ UNCHANGED <<alive, handed, winConv, holder, lead, released, addr, owed, made,
                   held, answer, console, box, heard, twice, sleepVars, noteVars,
                   restarts, crashes, deaths, sleeps>>

(* Держатель отпускает задачу: события идут ведущей.                       *)
Release ==
    /\ ~released
    /\ holder # None
    /\ released' = TRUE
    /\ holder' = None
    /\ UNCHANGED <<conv, alive, handed, winConv, lead, addr, owed, made, held,
                   answer, console, box, heard, twice, sleepVars, noteVars,
                   clears, restarts, crashes, deaths, sleeps>>

(* Умирает и спящий: его серый ряд убрали, беседы больше нет.             *)
Die(p) ==
    /\ Up(p)
    /\ deaths < MaxDeaths
    /\ deaths' = deaths + 1
    /\ alive' = [alive EXCEPT ![p] = FALSE]
    /\ asleep' = [asleep EXCEPT ![p] = FALSE]
    /\ UNCHANGED <<conv, handed, winConv, holder, lead, released, addr, owed, made,
                   held, answer, console, box, heard, twice,
                   wake, woken, tried, waking, noteVars,
                   clears, restarts, crashes, sleeps>>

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
    /\ UNCHANGED <<conv, handed, winConv, holder, lead, released, addr, owed, made,
                   held, answer, console, box, heard, twice,
                   wake, woken, tried, waking, noteVars,
                   clears, restarts, crashes, deaths>>

(* Должник: спит, в ящике его нынешнего id лежит будящая записка новее    *)
(* тех, ради которых окно его уже будило, и helper не помнит его          *)
(* разбуженным (`trackerOwed`, `SleeperWaker`).                            *)
Owed(p) ==
    /\ asleep[p]
    /\ ~woken[p]
    /\ ~waking[p]
    /\ wake[<<p, conv[p]>>] \ tried[p] # {}

(* Окно поднимает должника скрытой консолью; тот же разговор, тот же id.   *)
Wake(p) ==
    /\ Owed(p)
    /\ tried' = [tried EXCEPT ![p] = wake[<<p, conv[p]>>]]
    /\ asleep' = [asleep EXCEPT ![p] = FALSE]
    /\ alive' = [alive EXCEPT ![p] = TRUE]
    /\ waking' = [waking EXCEPT ![p] = TRUE]
    /\ UNCHANGED <<conv, handed, winConv, holder, lead, released, addr, owed, made,
                   held, answer, console, box, heard, twice, wake, woken, noteVars,
                   clears, restarts, crashes, deaths, sleeps>>

(* Подъём не удался (`ConsoleAttachFailed`, ряд исчез): записки остаются  *)
(* в ящике, тот же `serial` второй раз не будит.                          *)
WakeFails(p) ==
    /\ Owed(p)
    /\ tried' = [tried EXCEPT ![p] = wake[<<p, conv[p]>>]]
    /\ UNCHANGED <<conv, alive, handed, winConv, holder, lead, released, addr, owed,
                   made, held, answer, console, box, heard, twice,
                   asleep, wake, woken, waking, noteVars,
                   clears, restarts, crashes, deaths, sleeps>>

(* Окно забрало записки разбуженного (`tracker_notes_take`). `takeEach`   *)
(* берёт файл за файлом, и мост хука проснувшегося (`ReadBox`) мог взять  *)
(* часть раньше: окну достаётся любая часть оставшегося [s], и пустая —   *)
(* строка ввода не пришла в срок или всё взял мост. Забрало будящую —     *)
(* helper помнит держателя разбуженным (`rememberWoken`).                  *)
Taken(p, s) ==
    /\ wake' = [wake EXCEPT ![<<p, conv[p]>>] = @ \ s]
    /\ woken' = [woken EXCEPT ![p] = @ \/ (s \cap wake[<<p, conv[p]>>] # {})]
    /\ waking' = [waking EXCEPT ![p] = FALSE]

(* ...и набрало их: проснувшийся слышит.                                   *)
Drain(p, s) ==
    /\ waking[p]
    /\ alive[p]
    /\ s \subseteq box[<<p, conv[p]>>]
    /\ Taken(p, s)
    /\ box' = [box EXCEPT ![<<p, conv[p]>>] = @ \ s]
    /\ HearNote(p, s)
    /\ UNCHANGED <<conv, alive, handed, winConv, holder, lead, released, addr, owed,
                   made, held, answer, console, asleep, tried,
                   clears, restarts, crashes, deaths, sleeps>>

(* ...а консоль их бросила: окно возвращает их в ящик без отметки          *)
(* (`tracker_notes_return`). Взятие и возврат слиты в шаг: между ними      *)
(* записки у окна, и ни мост, ни helper их не видят.                       *)
DrainDropped(p, s) ==
    /\ waking[p]
    /\ s \subseteq box[<<p, conv[p]>>]
    /\ Taken(p, s)
    /\ UNCHANGED <<conv, alive, handed, winConv, holder, lead, released, addr, owed,
                   made, held, answer, console, box, heard, twice, asleep, tried, noteVars,
                   clears, restarts, crashes, deaths, sleeps>>

(* Разбуженный прочёл пункт подъёма дальше, через describe_tracker, или    *)
(* пункт закрылся: helper снова может его будить                          *)
(* (`reviewWokenTrackerHolders`, `noteWokenReading`).                      *)
Unwoken(p) ==
    /\ woken[p]
    /\ woken' = [woken EXCEPT ![p] = FALSE]
    /\ UNCHANGED <<conv, alive, handed, winConv, holder, lead, released, addr, owed,
                   made, held, answer, console, box, heard, twice,
                   asleep, wake, tried, waking, noteVars,
                   clears, restarts, crashes, deaths, sleeps>>

(***************************************************************************)
(* Шаги, которые система делает сама, без владельца и сессий.              *)
(***************************************************************************)
SystemStep ==
    \/ \E e \in Evs : Print(e) \/ Patience(e)
    \/ \E c \in console : Paste(c) \/ Drop(c)
    \/ \E p \in Procs : Hand(p) \/ Snapshot(p)
    \/ \E p \in Procs : Wake(p) \/ WakeFails(p)
    \/ \E p \in Procs : \E s \in SUBSET Evs : Drain(p, s) \/ DrainDropped(p, s)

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
    \/ \E p \in Procs : \E s \in SUBSET Evs : Drain(p, s)
    \/ \E p \in Procs : \E s \in SUBSET Evs : DrainDropped(p, s)
    \/ \E p \in Procs : Unwoken(p)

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

(* Событие услышал процесс, которому оно было должно, если он жив; спящему *)
(* оно лежит в ящике его нынешнего id или уже набрано. Должник, которого   *)
(* окно не подняло или helper помнит разбуженным, не будится, и записки    *)
(* копятся в ящике до моста или следующего подъёма.                        *)
NoLoss ==
    Quiet =>
        \A e \in 1..made :
            LET p == owed[e] IN
            p # "none" =>
                /\ alive[p] => e \in heard[p]
                /\ asleep[p] => e \in heard[p] \cup box[<<p, conv[p]>>]

(* Ни одно событие не услышано дважды.                                     *)
NeverTwice == ~twice

(* Ни одну записку не услышали дважды: мост проснувшегося и окно,         *)
(* забирающие из одного ящика наперегонки, берут каждую одним путём. В     *)
(* отличие от `NeverTwice`, держится и при вставке после терпения: та      *)
(* слышна раз напечатанной и раз запиской.                                 *)
NoteOnce == ~again
=============================================================================
