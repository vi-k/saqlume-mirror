------------------------------ MODULE Delivery ------------------------------
(***************************************************************************)
(* Доставка слова владельца сессии, которая держит задачу трекера:        *)
(* окно набирает его в консоль сессии или говорит helper «не набрано»,    *)
(* и helper оставляет записку.                                             *)
(*                                                                         *)
(* Источник: lib/tracker/tracker_book.dart (_change, _typing, _type,       *)
(*           _inFlight, _missed), lib/tracker/tracker_sessions.dart        *)
(*           (trackerRecipient), lib/window/window_tracker_sessions.dart   *)
(*           (_ClaudeInput: ready, send), lib/console/console_session.dart *)
(*           (type, _typeNow, _giveUp, _keyed, follow, dispose),           *)
(*           lib/console/console_conductor.dart (_letGo),                  *)
(*           native/Sources/SaqlumeCore/Runtime/                           *)
(*           LiveHelperDaemon+Tracker.swift (trackerChange,                *)
(*           trackerRecipient, trackerNote, holdTrackerEvents).            *)
(*                                                                         *)
(* Абстракции:                                                             *)
(*  - задача одна, без эпика: адресат — её держатель, если жив;            *)
(*  - слова владельца — Words, каждое — комментарий к задаче: держателя    *)
(*    он не меняет;                                                        *)
(*  - стол helper (TrackerDesk) — держатель holder; сессии берут задачу    *)
(*    и отпускают её одним шагом стола (сам take_task — модель             *)
(*    tool/tracker_model/TrackerHold.tla); число смен держателя — не       *)
(*    больше MaxMoves;                                                     *)
(*  - живость: alive — правда, reg — как её видит helper (реестр и ряды    *)
(*    снимка), wlive — как её видит окно (live_sessions последнего         *)
(*    снимка). Смерть доходит до reg на цикле обхода (Cycle), до окна —    *)
(*    со снимком (Snapshot). Новых сессий нет;                             *)
(*  - окно знает держателя по своему списку wholder: его приносит ответ    *)
(*    helper на изменение и чтение списка по ленте (WindowRead);           *)
(*  - консоль Claude в окне есть у сессий InWindow; занятость консоли      *)
(*    ходом агента набору не мешает (подсказка Claude Code берёт текст     *)
(*    посреди хода), мешает текст, ещё ждущий вставки или Enter            *)
(*    (typingWaits); asking — ряд ждёт разрешения владельца (askingOwner); *)
(*  - текст, отданный консоли, ждёт подсказку (pending), вставляется       *)
(*    (Paste) и ждёт Enter окна (entering), который уходит (Enter), когда  *)
(*    подсказка стоит — не при открытом разрешении. Владелец в строке      *)
(*    правит её (Draft), стирает (Clear: Ctrl+C) и отправляет (OwnerEnter);*)
(*    зритель уходит в другую беседу и обратно (Follow: away);             *)
(*  - консоль бросает ждущий вставки текст через 10 с (GiveUp), не         *)
(*    дождавшись подсказки для Enter — его ожидание (EnterTimeout), или    *)
(*    её отпускают (LetGoOf: лимит живых консолей, «Не отслеживать»,       *)
(*    зритель ушёл к списку). Отпущенную консоль владелец открывает снова  *)
(*    (Reopen). Окно закрывают (Close): его консоли и ожидания пропадают,  *)
(*    никому ничего не сказав;                                             *)
(*  - записки helper (LeaseNoticeBox) доходят ровно однажды: это доказано  *)
(*    в tool/notice_model/. Здесь ящик — множество, сессия забирает его    *)
(*    целиком на своём вызове Bash (ReadNotes);                            *)
(*  - ожидание окна (typingPause, typingPatience) — Patience шагов;        *)
(*  - put у консоли Claude всегда ложь: окно, не дождавшись, подаёт звук;  *)
(*  - события этапов (tracker_events_seen) и конец ведущей не              *)
(*    моделируются: слова идут тем же путём квитанций.                     *)
(*                                                                         *)
(* Устройства:                                                             *)
(*  - Desk = "split" — до 2026-12-04: helper читает индекс (before) одним  *)
(*    заходом к столу, применяет изменение другим; между ними стол         *)
(*    исполняет чужие вызовы. "atomic" — нынешнее;                         *)
(*  - Console = "silent" — до 2026-12-04: отпущенная консоль бросает       *)
(*    ждущий текст без onDropped. "told" — с onDropped;                    *)
(*  - Device = "old" — до задач 178 и 180: helper считает набираемое       *)
(*    окном слово доставленным и записки не держит; после вставки консоль  *)
(*    о тексте молчит; смена беседы уносит текст и Enter в новую беседу;   *)
(*    черновика владельца консоль не помнит. "new" — по их проекту: helper *)
(*    держит записку (held), окно подтверждает её снятие по Enter          *)
(*    (onSent) и отдаёт её при каждом срыве (onDropped, _missed);          *)
(*    без подтверждения записка уходит по терпению (Expire); смена беседы  *)
(*    и черновик бросают текст; при черновике окно не набирает;            *)
(*  - Slow = TRUE — терпение helper кончается когда угодно, и раньше       *)
(*    окна; FALSE — только когда окно слово уже не набирает (закрыто).     *)
(*                                                                         *)
(* Спящий держатель (задача 277, только SpecAsleep): процесса нет, серый   *)
(* ряд своей беседы есть (Sleep). Для helper и окна он жив                 *)
(* (trackerLive, sleeping_sessions снимка): перехвата нет, адресат —       *)
(* он. Консоли у него нет, окно не набирает, и слово идёт путём            *)
(* delivered: false в ящик. Записка, легшая спящему, будит (wake;          *)
(* отметка `.w` в имени файла). Окно будит должника с будящей запиской     *)
(* в ящике, ради которой в этом запуске ещё не будило (Wake, tried),       *)
(* одалживает его записки (TakeNotes, tracker_notes_take), набирает их     *)
(* (NotesSent, tracker_notes_done) или возвращает с прежней отметкой       *)
(* (NotesBack, tracker_notes_return); штатный выход окна возвращает        *)
(* одолженное тоже, и новое окно будит снова (Close, OpenWindow). Мост     *)
(* проснувшегося берёт ящик, как живой (ReadNotes); память подъёма и       *)
(* частичный займ — tool/event_model/.                                     *)
(***************************************************************************)
EXTENDS Naturals, FiniteSets, TLC

CONSTANTS
    Sessions,   \* сессии агентов
    Words,      \* слова владельца о задаче
    InWindow,   \* сессии, чья консоль Claude есть в окне
    None,       \* нет сессии
    NoWord,     \* нет слова
    MaxMoves,   \* сколько раз задача может сменить держателя
    MaxDeaths,  \* сколько сессий может умереть
    MaxSleeps,  \* сколько раз сессию могут выгрузить (SpecAsleep)
    Patience,   \* сколько раз окно ждёт консоль, прежде чем сдаться
    Desk,       \* "split" | "atomic"
    Console,    \* "silent" | "told"
    Device,     \* "old" | "new"
    Slow        \* терпение helper кончается раньше окна

ASSUME InWindow \subseteq Sessions
ASSUME None \notin Sessions /\ NoWord \notin Words
ASSUME Desk \in {"split", "atomic"} /\ Console \in {"silent", "told"}
ASSUME Device \in {"old", "new"} /\ Slow \in BOOLEAN

Holders == Sessions \cup {None}
Phases == {"idle", "sent", "read", "answered", "typing", "done"}

VARIABLES
    holder,     \* держатель задачи на столе helper
    moves,      \* сколько раз держатель сменился
    alive,      \* процесс сессии жив
    deaths,     \* сколько сессий умерло
    asleep,     \* процесса нет, серый ряд своей беседы есть (задача 277)
    sleeps,     \* сколько раз сессию выгружали
    reg,        \* жива ли сессия для helper (trackerLive: и спящая)
    wlive,      \* жива ли сессия для окна (live_sessions и
                \* sleeping_sessions снимка)
    wholder,    \* держатель по списку окна
    open,       \* окно открыто
    cons,       \* "live" | "none": консоль сессии в окне
    asking,     \* ряд сессии ждёт разрешения владельца
    pending,    \* текст, ждущий вставки в консоль сессии
    entering,   \* текст, вставленный и ждущий Enter окна
    draft,      \* в строке Claude черновик владельца (по вводу окна)
    left,       \* слово окна, оставшееся в черновике владельца
    away,       \* зритель консоли показывает другую беседу
    phase,      \* где слово: окно решает, helper читает, применяет, ...
    typing,     \* сессия, в чью консоль окно собралось набрать слово
    inFlight,   \* _inFlight: кому окно ещё набирает слово
    waited,     \* сколько раз окно ждало консоль
    before,     \* держатель, которого helper прочёл до изменения
    named,      \* helper назвал другого адресата (recipient)
    answered,   \* держатель в списке, который принёс ответ helper
    held,       \* кому helper держит записку о слове до квитанции окна
    box,        \* записки, ждущие сессию
    heard,      \* сколько раз сессия услышала слово
    alerted,    \* окно подало владельцу звук о слове (_missed)
    strayed,    \* слово ушло в другую беседу
    glued,      \* слово ушло одним сообщением с черновиком владельца
    resent,     \* владелец отправил слово, оставшееся в его черновике
    rcpt,       \* призрак: адресат слова на миг применения
    wake,       \* записки ящика (и одолженные окну) с отметкой «будит»
    due,        \* призрак: слова, легшие сессии, пока она спала, — им
                \* положено будить, что бы ни стало с отметкой
    got,        \* записки, которые окно одолжило у helper (tracker_notes_take)
    tried,      \* будящие записки, ради которых окно в этом запуске уже будило
    waking      \* окно подняло сессию и ждёт её строку ввода

worldVars == <<holder, moves, alive, deaths, asleep, sleeps, reg, wlive>>
winVars == <<wholder, open, phase, typing, inFlight, waited>>
lineVars == <<cons, asking, pending, entering, draft, left, away>>
helperVars == <<before, named, answered, held, rcpt>>
outVars == <<box, heard, alerted, strayed, glued, resent>>
wakeVars == <<wake, due, got, tried, waking>>
vars == <<worldVars, winVars, lineVars, helperVars, outVars, wakeVars>>

TypeOK ==
    /\ holder \in Holders
    /\ moves \in 0..MaxMoves
    /\ alive \in [Sessions -> BOOLEAN]
    /\ deaths \in 0..MaxDeaths
    /\ asleep \in [Sessions -> BOOLEAN]
    /\ \A s \in Sessions : ~(alive[s] /\ asleep[s])
    /\ sleeps \in 0..MaxSleeps
    /\ reg \in [Sessions -> BOOLEAN]
    /\ wlive \in [Sessions -> BOOLEAN]
    /\ wholder \in Holders
    /\ open \in BOOLEAN
    /\ cons \in [Sessions -> {"live", "none"}]
    /\ asking \in [Sessions -> BOOLEAN]
    /\ pending \in [Sessions -> Words \cup {NoWord}]
    /\ entering \in [Sessions -> Words \cup {NoWord}]
    /\ draft \in [Sessions -> BOOLEAN]
    /\ left \in [Sessions -> Words \cup {NoWord}]
    /\ away \in [Sessions -> BOOLEAN]
    /\ phase \in [Words -> Phases]
    /\ typing \in [Words -> Holders]
    /\ inFlight \subseteq Sessions
    /\ waited \in [Words -> 0..Patience]
    /\ before \in [Words -> Holders]
    /\ named \in [Words -> BOOLEAN]
    /\ answered \in [Words -> Holders]
    /\ held \in [Words -> Holders]
    /\ box \in [Sessions -> SUBSET Words]
    /\ heard \in [Sessions -> [Words -> 0..3]]
    /\ alerted \in [Words -> BOOLEAN]
    /\ strayed \in [Words -> BOOLEAN]
    /\ glued \in [Words -> BOOLEAN]
    /\ resent \in [Words -> BOOLEAN]
    /\ rcpt \in [Words -> Holders]
    /\ wake \in [Sessions -> SUBSET Words]
    /\ \A s \in Sessions : wake[s] \subseteq box[s] \cup got[s]
    /\ due \in [Sessions -> SUBSET Words]
    /\ got \in [Sessions -> SUBSET Words]
    /\ tried \in [Sessions -> SUBSET Words]
    /\ waking \in [Sessions -> BOOLEAN]

Init ==
    /\ holder \in Sessions
    /\ moves = 0
    /\ alive = [s \in Sessions |-> TRUE]
    /\ deaths = 0
    /\ asleep = [s \in Sessions |-> FALSE]
    /\ sleeps = 0
    /\ reg = alive
    /\ wlive = alive
    /\ wholder = holder
    /\ open = TRUE
    /\ cons = [s \in Sessions |-> IF s \in InWindow THEN "live" ELSE "none"]
    /\ asking = [s \in Sessions |-> FALSE]
    /\ pending = [s \in Sessions |-> NoWord]
    /\ entering = [s \in Sessions |-> NoWord]
    /\ draft = [s \in Sessions |-> FALSE]
    /\ left = [s \in Sessions |-> NoWord]
    /\ away = [s \in Sessions |-> FALSE]
    /\ phase = [w \in Words |-> "idle"]
    /\ typing = [w \in Words |-> None]
    /\ inFlight = {}
    /\ waited = [w \in Words |-> 0]
    /\ before = [w \in Words |-> None]
    /\ named = [w \in Words |-> FALSE]
    /\ answered = [w \in Words |-> None]
    /\ held = [w \in Words |-> None]
    /\ box = [s \in Sessions |-> {}]
    /\ heard = [s \in Sessions |-> [w \in Words |-> 0]]
    /\ alerted = [w \in Words |-> FALSE]
    /\ strayed = [w \in Words |-> FALSE]
    /\ glued = [w \in Words |-> FALSE]
    /\ resent = [w \in Words |-> FALSE]
    /\ rcpt = [w \in Words |-> None]
    /\ wake = [s \in Sessions |-> {}]
    /\ due = [s \in Sessions |-> {}]
    /\ got = [s \in Sessions |-> {}]
    /\ tried = [s \in Sessions |-> {}]
    /\ waking = [s \in Sessions |-> FALSE]

(* ---------------------------------------------------------------------- *)
(* Срыв набора                                                            *)
(* ---------------------------------------------------------------------- *)

\* Слова W не набраны: окно подаёт звук (_missed, onDropped), а в "new"
\* говорит helper «не набрано» (tracker_events_missed), и тот сразу отдаёт
\* записку, которую держал.
MissAlerted(W) == [w \in Words |-> alerted[w] \/ w \in W]
MissBox(W) ==
    IF Device = "new"
    THEN [s \in Sessions |-> box[s] \cup {w \in W : held[w] = s}]
    ELSE box
MissHeld(W) ==
    IF Device = "new"
    THEN [w \in Words |-> IF w \in W THEN None ELSE held[w]]
    ELSE held

\* Ждущее консоли s: текст до вставки и текст до Enter.
Waiting(s) == {pending[s], entering[s]} \ {NoWord}

\* Для трекера сессия жива и спящей (задача 277).
Up(s) == alive[s] \/ asleep[s]

\* Записка, легшая в ящик спящего, будит: отметку ставит тот же
\* tellTracker, что кладёт, по тому, спит ли адресат сейчас. Призрак due
\* помнит, что ей положено будить. Ставится после box'.
Marks ==
    LET fresh(s) == IF asleep[s] THEN box'[s] \ box[s] ELSE {} IN
    /\ wake' = [s \in Sessions |-> wake[s] \cup fresh(s)]
    /\ due' = [s \in Sessions |-> due[s] \cup fresh(s)]
    /\ UNCHANGED <<got, tried, waking>>

(* ---------------------------------------------------------------------- *)
(* Окно                                                                   *)
(* ---------------------------------------------------------------------- *)

\* _ClaudeInput.ready: консоль жива, показывает беседу сессии, ничего
\* не ждёт; в "new" и строка не держит черновика владельца.
Ready(s) ==
    /\ cons[s] = "live"
    /\ ~away[s]
    /\ pending[s] = NoWord
    /\ entering[s] = NoWord
    /\ Device = "old" \/ ~draft[s]

\* trackerRecipient окна: держатель по своему списку, живой по снимку.
WindowRecipient == IF wholder # None /\ wlive[wholder] THEN wholder ELSE None

\* _change до отправки: _typing выбирает консоль, иначе delivered: false.
Press(w) ==
    /\ open
    /\ phase[w] = "idle"
    /\ LET r == WindowRecipient
           t == IF r # None /\ r \notin inFlight /\ Ready(r) /\ ~asking[r]
                THEN r ELSE None
       IN /\ typing' = [typing EXCEPT ![w] = t]
          /\ inFlight' = IF t # None THEN inFlight \cup {t} ELSE inFlight
    /\ phase' = [phase EXCEPT ![w] = "sent"]
    /\ UNCHANGED <<worldVars, wholder, open, waited, lineVars, helperVars,
                   outVars,
                   wakeVars>>

\* Ответ helper пришёл: список окна берёт держателя из ответа. Окно, что
\* не набирало, кому helper назвал другого адресата, или закрытое, кончает.
Answer(w) ==
    /\ phase[w] = "answered"
    /\ IF open THEN wholder' = answered[w] ELSE UNCHANGED wholder
    /\ IF typing[w] = None \/ named[w] \/ ~open
       THEN /\ phase' = [phase EXCEPT ![w] = "done"]
            /\ inFlight' = inFlight \ {typing[w]}
       ELSE /\ phase' = [phase EXCEPT ![w] = "typing"]
            /\ UNCHANGED inFlight
    /\ UNCHANGED <<worldVars, open, typing, waited, lineVars, helperVars,
                   outVars,
                   wakeVars>>

\* _type: консоль спрошена снова. Ждёт разрешения или (в "new") держит
\* черновик — срыв; берёт текст — отдать его консоли; иначе ждать,
\* а дождавшись Patience — срыв.
Type(w) ==
    /\ phase[w] = "typing"
    /\ open
    /\ LET t == typing[w]
           missed == /\ alerted' = MissAlerted({w})
                     /\ box' = MissBox({w})
                     /\ held' = MissHeld({w})
                     /\ phase' = [phase EXCEPT ![w] = "done"]
                     /\ inFlight' = inFlight \ {t}
                     /\ UNCHANGED <<pending, waited>>
       IN IF asking[t] \/ (Device = "new" /\ draft[t])
          THEN missed
          ELSE IF cons[t] = "live" /\ ~away[t] /\ pending[t] = NoWord
                  /\ entering[t] = NoWord
          THEN /\ pending' = [pending EXCEPT ![t] = w]
               /\ phase' = [phase EXCEPT ![w] = "done"]
               /\ inFlight' = inFlight \ {t}
               /\ UNCHANGED <<alerted, box, held, waited>>
          ELSE IF waited[w] >= Patience
          THEN missed
          ELSE /\ waited' = [waited EXCEPT ![w] = @ + 1]
               /\ UNCHANGED <<pending, phase, inFlight, alerted, box, held>>
    /\ UNCHANGED <<worldVars, wholder, open, typing, cons, asking, entering,
                   draft, left, away, before, named, answered, rcpt, heard,
                   strayed, glued, resent>>
    /\ Marks

\* Список окна прочитан заново (лента трекера).
WindowRead ==
    /\ open
    /\ wholder # holder
    /\ wholder' = holder
    /\ UNCHANGED <<worldVars, open, phase, typing, inFlight, waited, lineVars,
                   helperVars, outVars,
                   wakeVars>>

\* Снимок helper принёс окну живых (live_sessions).
Snapshot ==
    /\ wlive # reg
    /\ wlive' = reg
    /\ UNCHANGED <<holder, moves, alive, deaths, asleep, sleeps, reg, winVars,
                   lineVars, helperVars, outVars,
                   wakeVars>>

\* Владелец закрыл окно: консоли закрылись, ждущее пропало, окно
\* никому ничего не сказало и ничего больше не набирает. Одолженные записки
\* штатный выход возвращает (beforeQuit, tracker_notes_return), с прежней
\* отметкой; разбуженная скрытой консолью сессия, ещё не набранная,
\* уходит с окном и снова спит.
Close ==
    /\ open
    /\ open' = FALSE
    /\ LET woke == {s \in Sessions : waking[s] \/ got[s] # {}} IN
       /\ alive' = [s \in Sessions |-> alive[s] /\ s \notin woke]
       /\ asleep' = [s \in Sessions |-> asleep[s] \/ (alive[s] /\ s \in woke)]
    /\ box' = [s \in Sessions |-> box[s] \cup got[s]]
    /\ got' = [s \in Sessions |-> {}]
    /\ waking' = [s \in Sessions |-> FALSE]
    /\ cons' = [s \in Sessions |-> "none"]
    /\ pending' = [s \in Sessions |-> NoWord]
    /\ entering' = [s \in Sessions |-> NoWord]
    /\ draft' = [s \in Sessions |-> FALSE]
    /\ left' = [s \in Sessions |-> NoWord]
    /\ away' = [s \in Sessions |-> FALSE]
    /\ phase' = [w \in Words |-> IF phase[w] = "typing" THEN "done"
                                 ELSE phase[w]]
    /\ inFlight' = {}
    /\ UNCHANGED <<holder, moves, deaths, sleeps, reg, wlive, wholder, typing,
                   waited, asking, helperVars, heard, alerted, strayed, glued,
                   resent, wake, due, tried>>

\* Окно открыли снова: новый запуск будит и ради тех записок, ради которых
\* будил прежний (SleeperWaker._woken живёт в окне).
OpenWindow ==
    /\ ~open
    /\ open' = TRUE
    /\ tried' = [s \in Sessions |-> {}]
    /\ UNCHANGED <<worldVars, wholder, phase, typing, inFlight, waited, lineVars,
                   helperVars, outVars, wake, due, got, waking>>

(* ---------------------------------------------------------------------- *)
(* Helper                                                                 *)
(* ---------------------------------------------------------------------- *)

\* trackerChange: let before = await desk.index() — отдельный заход.
Read(w) ==
    /\ phase[w] = "sent"
    /\ before' = [before EXCEPT ![w] = holder]
    /\ phase' = [phase EXCEPT ![w] = "read"]
    /\ UNCHANGED <<worldVars, wholder, open, typing, inFlight, waited,
                   lineVars, named, answered, held, rcpt, outVars,
                   wakeVars>>

\* desk.attempting применяет изменение; trackerNote берёт адресата
\* из before (typing жив: у окна его консоль); elsewhere — записка другому
\* и recipient в ответе; записка — при delivered: false или elsewhere.
\* В "new" слово, которое окно набирает адресату, helper держит до
\* квитанции (held).
Apply(w) ==
    /\ \/ Desk = "split" /\ phase[w] = "read"
       \/ Desk = "atomic" /\ phase[w] = "sent"
    /\ LET b == IF Desk = "split" THEN before[w] ELSE holder
           t == typing[w]
           to == IF b # None /\ (b = t \/ reg[b]) THEN b ELSE None
           elsewhere == t # None /\ to # None /\ to # t
       IN /\ box' = IF (t = None \/ elsewhere) /\ to # None
                    THEN [box EXCEPT ![to] = @ \cup {w}]
                    ELSE box
          /\ named' = [named EXCEPT ![w] = elsewhere]
          /\ held' = [held EXCEPT ![w] =
                        IF Device = "new" /\ t # None /\ to = t THEN t
                        ELSE None]
    /\ rcpt' = [rcpt EXCEPT ![w] = IF holder # None /\ Up(holder)
                                   THEN holder ELSE None]
    /\ answered' = [answered EXCEPT ![w] = holder]
    /\ phase' = [phase EXCEPT ![w] = "answered"]
    /\ UNCHANGED <<worldVars, wholder, open, typing, inFlight, waited,
                   lineVars, before, heard, alerted, strayed, glued,
                   resent>>
    /\ Marks

\* Терпение helper кончилось без квитанции окна: записка уходит. Не Slow —
\* только когда окно слово уже не набирает (оно закрыто или кончило).
Expire(w) ==
    /\ Device = "new"
    /\ held[w] # None
    /\ Slow \/ (phase[w] = "done" /\ \A s \in Sessions : w \notin Waiting(s))
    /\ box' = [box EXCEPT ![held[w]] = @ \cup {w}]
    /\ held' = [held EXCEPT ![w] = None]
    /\ UNCHANGED <<worldVars, winVars, lineVars, before, named, answered,
                   rcpt, heard, alerted, strayed, glued, resent>>
    /\ Marks

\* Цикл обхода: реестр узнаёт, кто умер, а снимок — кто спит.
Cycle ==
    /\ reg # [s \in Sessions |-> Up(s)]
    /\ reg' = [s \in Sessions |-> Up(s)]
    /\ UNCHANGED <<holder, moves, alive, deaths, asleep, sleeps, wlive, winVars,
                   lineVars, helperVars, outVars,
                   wakeVars>>

(* ---------------------------------------------------------------------- *)
(* Сессии                                                                 *)
(* ---------------------------------------------------------------------- *)

\* take_task: задача свободна или её держатель для helper мёртв; спящий
\* для него жив (tracker_taken).
Take(s) ==
    /\ alive[s]
    /\ moves < MaxMoves
    /\ holder # s
    /\ IF holder = None THEN TRUE ELSE ~reg[holder]
    /\ holder' = s
    /\ moves' = moves + 1
    /\ UNCHANGED <<alive, deaths, asleep, sleeps, reg, wlive, winVars, lineVars,
                   helperVars, outVars,
                   wakeVars>>

\* set_task open: сессия отпускает задачу.
Release(s) ==
    /\ holder = s
    /\ alive[s]
    /\ moves < MaxMoves
    /\ holder' = None
    /\ moves' = moves + 1
    /\ UNCHANGED <<alive, deaths, asleep, sleeps, reg, wlive, winVars, lineVars,
                   helperVars, outVars,
                   wakeVars>>

\* Вызов Bash: сторож моста отдаёт сессии её записки.
ReadNotes(s) ==
    /\ alive[s]
    /\ box[s] # {}
    /\ heard' = [heard EXCEPT ![s] = [w \in Words |->
                    IF w \in box[s] THEN @[w] + 1 ELSE @[w]]]
    /\ box' = [box EXCEPT ![s] = {}]
    \* Будящая отметка остаётся только у одолженного окну: мост его не видит.
    /\ wake' = [wake EXCEPT ![s] = @ \cap got[s]]
    /\ UNCHANGED <<worldVars, winVars, lineVars, helperVars, alerted, strayed,
                   glued, resent, due, got, tried, waking>>

\* Ряд сессии ждёт разрешения владельца или перестал ждать.
Ask(s) ==
    /\ alive[s]
    /\ asking' = [asking EXCEPT ![s] = ~@]
    /\ UNCHANGED <<worldVars, winVars, cons, pending, entering, draft, left,
                   away, helperVars, outVars,
                   wakeVars>>

\* Консоль сессии закрылась вместе с процессом, ждущее пропало молча.
LineGone(s) ==
    /\ cons' = [cons EXCEPT ![s] = "none"]
    /\ pending' = [pending EXCEPT ![s] = NoWord]
    /\ entering' = [entering EXCEPT ![s] = NoWord]
    /\ draft' = [draft EXCEPT ![s] = FALSE]
    /\ left' = [left EXCEPT ![s] = NoWord]
    /\ away' = [away EXCEPT ![s] = FALSE]
    /\ asking' = [asking EXCEPT ![s] = FALSE]

\* Процесс сессии кончился: консоль закрылась, ждущее пропало. Умирает
\* и спящая: её серый ряд убрали.
Die(s) ==
    /\ Up(s)
    /\ deaths < MaxDeaths
    /\ alive' = [alive EXCEPT ![s] = FALSE]
    /\ asleep' = [asleep EXCEPT ![s] = FALSE]
    /\ deaths' = deaths + 1
    /\ LineGone(s)
    /\ UNCHANGED <<holder, moves, sleeps, reg, wlive, winVars, helperVars,
                   outVars,
                   wakeVars>>

\* Сессию выгрузили (задача 277): процесса нет, серый ряд её беседы свой.
\* Консоль закрылась, как при смерти; то, что держит helper, дойдёт
\* по терпению или «не набрано» до ящика.
Sleep(s) ==
    /\ alive[s]
    /\ sleeps < MaxSleeps
    /\ alive' = [alive EXCEPT ![s] = FALSE]
    /\ asleep' = [asleep EXCEPT ![s] = TRUE]
    /\ sleeps' = sleeps + 1
    /\ LineGone(s)
    /\ UNCHANGED <<holder, moves, deaths, reg, wlive, winVars, helperVars,
                   outVars,
                   wakeVars>>

\* Окно разбудило должника скрытой консолью (SleeperWaker): тот же процесс
\* беседы снова идёт. Должник — спящий с будящей запиской в ящике, ради
\* которой этот запуск окна ещё не будил (tracker_owed, serial); записка
\* без отметки не будит. Одолженные окну helper не видит. Консоль зрителю
\* не показана — её открывает Reopen.
Wake(s) ==
    /\ asleep[s]
    /\ open
    /\ ~waking[s]
    /\ (wake[s] \cap box[s]) \ tried[s] # {}
    /\ tried' = [tried EXCEPT ![s] = wake[s] \cap box[s]]
    /\ waking' = [waking EXCEPT ![s] = TRUE]
    /\ asleep' = [asleep EXCEPT ![s] = FALSE]
    /\ alive' = [alive EXCEPT ![s] = TRUE]
    /\ UNCHANGED <<holder, moves, deaths, sleeps, reg, wlive, winVars, lineVars,
                   helperVars, outVars, wake, due, got>>

\* Строка ввода разбуженного пришла (или не пришла в срок): окно одалживает
\* его записки (tracker_notes_take). Helper переименовывает файл, отметка
\* «будит» остаётся в имени; мост проснувшегося одолженного не видит. Что
\* мост взял раньше, в ящике уже нет: ответ бывает и пустым.
TakeNotes(s) ==
    /\ waking[s]
    /\ open
    /\ got' = [got EXCEPT ![s] = @ \cup box[s]]
    /\ box' = [box EXCEPT ![s] = {}]
    /\ waking' = [waking EXCEPT ![s] = FALSE]
    /\ UNCHANGED <<worldVars, winVars, lineVars, helperVars, heard, alerted,
                   strayed, glued, resent, wake, due, tried>>

\* Окно набрало одолженное (Enter ушёл): проснувшийся слышит, окно говорит
\* tracker_notes_done, и helper удаляет одолженные файлы.
NotesSent(s) ==
    /\ got[s] # {}
    /\ alive[s]
    /\ open
    /\ heard' = [heard EXCEPT ![s] = [w \in Words |->
                    IF w \in got[s] THEN @[w] + 1 ELSE @[w]]]
    /\ wake' = [wake EXCEPT ![s] = @ \ got[s]]
    /\ got' = [got EXCEPT ![s] = {}]
    /\ UNCHANGED <<worldVars, winVars, lineVars, helperVars, box, alerted,
                   strayed, glued, resent, due, tried, waking>>

\* Консоль бросила набор (onDropped) или процесс ушёл: окно возвращает
\* одолженное (tracker_notes_return), и helper кладёт файлы под прежним
\* именем, с прежней отметкой.
NotesBack(s) ==
    /\ got[s] # {}
    /\ box' = [box EXCEPT ![s] = @ \cup got[s]]
    /\ got' = [got EXCEPT ![s] = {}]
    /\ UNCHANGED <<worldVars, winVars, lineVars, helperVars, heard, alerted,
                   strayed, glued, resent, wake, due, tried, waking>>

(* ---------------------------------------------------------------------- *)
(* Консоль Claude в окне                                                  *)
(* ---------------------------------------------------------------------- *)

\* Подсказка Claude Code поднялась: текст вставлен (_typeNow) и ждёт Enter.
\* В "old" вставляется и к черновику владельца.
Paste(s) ==
    /\ pending[s] # NoWord
    /\ entering[s] = NoWord
    /\ cons[s] = "live"
    /\ alive[s]
    /\ entering' = [entering EXCEPT ![s] = pending[s]]
    /\ pending' = [pending EXCEPT ![s] = NoWord]
    /\ glued' = IF draft[s] THEN [glued EXCEPT ![pending[s]] = TRUE]
                ELSE glued
    /\ UNCHANGED <<worldVars, winVars, cons, asking, draft, left, away,
                   helperVars, box, heard, alerted, strayed, resent,
                   wakeVars>>

\* Строка ввода ушла сессией — той беседой, что на экране: с ней ушло
\* слово, ждавшее Enter, и слово окна, оставшееся в строке (его сессия
\* слышит ещё раз). За первое в "new" окно шлёт квитанцию (onSent), и helper
\* снимает записку.
SendLine(s) ==
    LET e == entering[s]
        l == left[s]
        ws == {e, l} \ {NoWord}
    IN
    /\ heard' = IF away[s] THEN heard
                ELSE [heard EXCEPT ![s] = [w \in Words |->
                        IF w \in ws THEN @[w] + 1 ELSE @[w]]]
    /\ strayed' = IF away[s] THEN [w \in Words |-> strayed[w] \/ w \in ws]
                  ELSE strayed
    /\ resent' = IF l # NoWord /\ ~away[s] THEN [resent EXCEPT ![l] = TRUE]
                 ELSE resent
    /\ glued' = IF draft[s] /\ e # NoWord THEN [glued EXCEPT ![e] = TRUE]
                ELSE glued
    /\ held' = IF Device = "new" /\ e # NoWord THEN [held EXCEPT ![e] = None]
               ELSE held
    /\ entering' = [entering EXCEPT ![s] = NoWord]
    /\ draft' = [draft EXCEPT ![s] = FALSE]
    /\ left' = [left EXCEPT ![s] = NoWord]

\* Enter окна: подсказка стоит (не разрешение).
Enter(s) ==
    /\ entering[s] # NoWord
    /\ cons[s] = "live"
    /\ alive[s]
    /\ ~asking[s]
    /\ SendLine(s)
    /\ UNCHANGED <<worldVars, winVars, cons, asking, pending, away, before,
                   named, answered, rcpt, box, alerted,
                   wakeVars>>

\* Ожидание Enter окна истекло (_dropTyping по таймеру): текст остался
\* в строке — черновиком, который владелец может отправить; в "old" молча.
EnterTimeout(s) ==
    /\ entering[s] # NoWord
    /\ cons[s] = "live"
    /\ entering' = [entering EXCEPT ![s] = NoWord]
    /\ left' = [left EXCEPT ![s] = entering[s]]
    /\ draft' = [draft EXCEPT ![s] = TRUE]
    /\ IF Device = "new"
       THEN /\ alerted' = MissAlerted({entering[s]})
            /\ box' = MissBox({entering[s]})
            /\ held' = MissHeld({entering[s]})
       ELSE UNCHANGED <<alerted, box, held>>
    /\ UNCHANGED <<worldVars, winVars, cons, asking, pending, away, before,
                   named, answered, rcpt, heard, strayed, glued, resent>>
    /\ Marks

\* Владелец набрал в строке (_lineEdited): черновик. В "new" ждущее
\* консоли с ним не уходит: оно брошено, и helper отдаёт записку; уже
\* вставленное остаётся в строке, в черновике владельца (left).
Draft(s) ==
    /\ cons[s] = "live"
    /\ alive[s]
    /\ ~draft[s]
    /\ draft' = [draft EXCEPT ![s] = TRUE]
    /\ IF Device = "new"
       THEN /\ pending' = [pending EXCEPT ![s] = NoWord]
            /\ entering' = [entering EXCEPT ![s] = NoWord]
            /\ left' = [left EXCEPT ![s] = entering[s]]
            /\ alerted' = MissAlerted(Waiting(s))
            /\ box' = MissBox(Waiting(s))
            /\ held' = MissHeld(Waiting(s))
       ELSE UNCHANGED <<pending, entering, left, alerted, box, held>>
    /\ UNCHANGED <<worldVars, winVars, cons, asking, away, before, named,
                   answered, rcpt, heard, strayed, glued, resent>>
    /\ Marks

\* Владелец стёр строку Ctrl+C (_lineCleared): вставленное не ушло никуда,
\* Enter окна за ним не идёт; в "old" молча.
Clear(s) ==
    /\ cons[s] = "live"
    /\ draft[s] \/ entering[s] # NoWord
    /\ draft' = [draft EXCEPT ![s] = FALSE]
    /\ left' = [left EXCEPT ![s] = NoWord]
    /\ entering' = [entering EXCEPT ![s] = NoWord]
    /\ IF Device = "new"
       THEN /\ alerted' = MissAlerted({entering[s]} \ {NoWord})
            /\ box' = MissBox({entering[s]} \ {NoWord})
            /\ held' = MissHeld({entering[s]} \ {NoWord})
       ELSE UNCHANGED <<alerted, box, held>>
    /\ UNCHANGED <<worldVars, winVars, cons, asking, pending, away, before,
                   named, answered, rcpt, heard, strayed, glued, resent>>
    /\ Marks

\* Владелец отправил строку Enter (_lineSent).
OwnerEnter(s) ==
    /\ cons[s] = "live"
    /\ alive[s]
    /\ ~asking[s]
    /\ draft[s] \/ entering[s] # NoWord
    /\ SendLine(s)
    /\ UNCHANGED <<worldVars, winVars, cons, asking, pending, away, before,
                   named, answered, rcpt, box, alerted,
                   wakeVars>>

\* Зритель консоли ушёл в другую беседу или вернулся (follow): строка
\* новой беседы пуста. В "old" ждущее идёт за зрителем; в "new" брошено.
\* Одним шагом, хотя окно узнаёт о смене со следующим снимком helper:
\* беседу меняет владелец клавишей или нажатием указателя, и консоль
\* бросает на них самих, до смены, текст `alone`, а клавишей или нажатием
\* вне подсказки — всякий ждущий (_keyed, _aloneLetGo, _ownerTookOver).
Follow(s) ==
    /\ cons[s] = "live"
    /\ alive[s]
    /\ away' = [away EXCEPT ![s] = ~@]
    /\ draft' = [draft EXCEPT ![s] = FALSE]
    /\ left' = [left EXCEPT ![s] = NoWord]
    /\ IF Device = "new"
       THEN /\ pending' = [pending EXCEPT ![s] = NoWord]
            /\ entering' = [entering EXCEPT ![s] = NoWord]
            /\ alerted' = MissAlerted(Waiting(s))
            /\ box' = MissBox(Waiting(s))
            /\ held' = MissHeld(Waiting(s))
       ELSE UNCHANGED <<pending, entering, alerted, box, held>>
    /\ UNCHANGED <<worldVars, winVars, cons, asking, before, named, answered,
                   rcpt, heard, strayed, glued, resent>>
    /\ Marks

\* _giveUp: подсказка не поднялась за 10 с — onDropped, окно подаёт звук.
GiveUp(s) ==
    /\ pending[s] # NoWord
    /\ cons[s] = "live"
    /\ alerted' = MissAlerted({pending[s]})
    /\ box' = MissBox({pending[s]})
    /\ held' = MissHeld({pending[s]})
    /\ pending' = [pending EXCEPT ![s] = NoWord]
    /\ UNCHANGED <<worldVars, winVars, cons, asking, entering, draft, left,
                   away, before, named, answered, rcpt, heard, strayed, glued,
                   resent>>
    /\ Marks

\* _letGo: консоль ушла из окна; ждущее пропадает. "told" говорит о
\* тексте до вставки, "new" — и о вставленном.
LetGoOf(s) ==
    /\ cons[s] = "live"
    /\ cons' = [cons EXCEPT ![s] = "none"]
    /\ pending' = [pending EXCEPT ![s] = NoWord]
    /\ entering' = [entering EXCEPT ![s] = NoWord]
    /\ draft' = [draft EXCEPT ![s] = FALSE]
    /\ left' = [left EXCEPT ![s] = NoWord]
    /\ away' = [away EXCEPT ![s] = FALSE]
    /\ LET told == IF Console = "silent" THEN {}
                   ELSE IF Device = "new" THEN Waiting(s)
                   ELSE {pending[s]} \ {NoWord}
       IN /\ alerted' = MissAlerted(told)
          /\ box' = MissBox(told)
          /\ held' = MissHeld(told)
    /\ UNCHANGED <<worldVars, winVars, asking, before, named, answered, rcpt,
                   heard, strayed, glued, resent>>
    /\ Marks

\* Владелец открыл консоль сессии снова.
Reopen(s) ==
    /\ open
    /\ s \in InWindow
    /\ alive[s]
    /\ cons[s] = "none"
    /\ cons' = [cons EXCEPT ![s] = "live"]
    /\ UNCHANGED <<worldVars, winVars, asking, pending, entering, draft, left,
                   away, helperVars, outVars,
                   wakeVars>>

\* Read — только у "split": там before читается отдельным шагом; Expire —
\* только у "new". Каждое отношение — плоская дизъюнкция действий, чтобы
\* покрытие TLC называло каждое.
NextSplit ==
    \/ \E w \in Words : Press(w) \/ Answer(w) \/ Type(w) \/ Read(w) \/ Apply(w)
    \/ WindowRead \/ Snapshot \/ Cycle \/ Close
    \/ \E s \in Sessions :
        \/ Take(s) \/ Release(s) \/ ReadNotes(s) \/ Ask(s) \/ Die(s)
        \/ Paste(s) \/ Enter(s) \/ EnterTimeout(s) \/ Draft(s) \/ Clear(s)
        \/ OwnerEnter(s) \/ Follow(s) \/ GiveUp(s) \/ LetGoOf(s) \/ Reopen(s)

NextAtomic ==
    \/ \E w \in Words : Press(w) \/ Answer(w) \/ Type(w) \/ Apply(w)
    \/ WindowRead \/ Snapshot \/ Cycle \/ Close
    \/ \E s \in Sessions :
        \/ Take(s) \/ Release(s) \/ ReadNotes(s) \/ Ask(s) \/ Die(s)
        \/ Paste(s) \/ Enter(s) \/ EnterTimeout(s) \/ Draft(s) \/ Clear(s)
        \/ OwnerEnter(s) \/ Follow(s) \/ GiveUp(s) \/ LetGoOf(s) \/ Reopen(s)

NextNew ==
    \/ \E w \in Words : Press(w) \/ Answer(w) \/ Type(w) \/ Apply(w)
                        \/ Expire(w)
    \/ WindowRead \/ Snapshot \/ Cycle \/ Close
    \/ \E s \in Sessions :
        \/ Take(s) \/ Release(s) \/ ReadNotes(s) \/ Ask(s) \/ Die(s)
        \/ Paste(s) \/ Enter(s) \/ EnterTimeout(s) \/ Draft(s) \/ Clear(s)
        \/ OwnerEnter(s) \/ Follow(s) \/ GiveUp(s) \/ LetGoOf(s) \/ Reopen(s)

NextNewSplit ==
    \/ \E w \in Words : Press(w) \/ Answer(w) \/ Type(w) \/ Read(w) \/ Apply(w)
                        \/ Expire(w)
    \/ WindowRead \/ Snapshot \/ Cycle \/ Close
    \/ \E s \in Sessions :
        \/ Take(s) \/ Release(s) \/ ReadNotes(s) \/ Ask(s) \/ Die(s)
        \/ Paste(s) \/ Enter(s) \/ EnterTimeout(s) \/ Draft(s) \/ Clear(s)
        \/ OwnerEnter(s) \/ Follow(s) \/ GiveUp(s) \/ LetGoOf(s) \/ Reopen(s)

\* Нынешнее устройство со спящим держателем (задача 277).
NextAsleep ==
    \/ \E w \in Words : Press(w) \/ Answer(w) \/ Type(w) \/ Apply(w)
                        \/ Expire(w)
    \/ WindowRead \/ Snapshot \/ Cycle \/ Close
    \/ \E s \in Sessions :
        \/ Take(s) \/ Release(s) \/ ReadNotes(s) \/ Ask(s) \/ Die(s)
        \/ Paste(s) \/ Enter(s) \/ EnterTimeout(s) \/ Draft(s) \/ Clear(s)
        \/ OwnerEnter(s) \/ Follow(s) \/ GiveUp(s) \/ LetGoOf(s) \/ Reopen(s)
        \/ Sleep(s) \/ Wake(s) \/ TakeNotes(s) \/ NotesSent(s) \/ NotesBack(s)
    \/ OpenWindow

SpecSplit == Init /\ [][NextSplit]_vars
SpecAtomic == Init /\ [][NextAtomic]_vars
SpecNew == Init /\ [][NextNew]_vars
SpecNewSplit == Init /\ [][NextNewSplit]_vars
SpecAsleep == Init /\ [][NextAsleep]_vars

(* ---------------------------------------------------------------------- *)
(* Свойства                                                               *)
(* ---------------------------------------------------------------------- *)

\* Всё кончено: окно ничего не решает и не набирает, консоли не ждут,
\* helper ничего не держит, живые сессии прочли свои записки, окно
\* никого не будит и ничего не держит в займе.
Quiet ==
    /\ \A w \in Words : phase[w] = "done" /\ held[w] = None
    /\ \A s \in Sessions : Waiting(s) = {}
    /\ \A s \in Sessions : alive[s] => box[s] = {}
    /\ \A s \in Sessions : ~waking[s] /\ got[s] = {} /\ ~ENABLED Wake(s)

\* Слово не слышат дважды: набранное и записка, или две записки. Кроме
\* одного, принятого проектом 178 и 180: владелец отправил слово окна,
\* оставшееся в его черновике.
NeverTwice ==
    \A s \in Sessions, w \in Words : heard[s][w] <= 1 \/ resent[w]

\* Терпение helper короче окна: слово слышат не больше двух раз.
AtMostTwice == \A s \in Sessions, w \in Words : heard[s][w] <= 2

\* Слово слышит только его адресат на миг применения: держатель, живой
\* или спящий (задача 277).
OnlyRecipient ==
    \A s \in Sessions, w \in Words : heard[s][w] > 0 => s = rcpt[w]

\* Слово не уходит в беседу, которую зритель показал после того, как
\* консоль взяла текст.
NoStray == \A w \in Words : ~strayed[w]

\* Слово не уходит одним сообщением с черновиком владельца.
NoGlue == \A w \in Words : ~glued[w]

\* Когда всё кончено, живой адресат слово услышал: консолью или запиской.
\* Звук владельцу не в счёт: его сессия не слышит. Спящему адресату слово
\* лежит в ящике, если он его ещё не услышал, и при открытом окне — только
\* то, которое будить не должно: легло, пока адресат шёл (серый ряд
\* по проекту), или ради него этот запуск окна уже будил. Слово, легшее
\* спящему, при открытом окне будит его, и проснувшийся его слышит
\* (первое ревью кода задачи 277, находки 3 и 7).
NoLoss ==
    Quiet => \A w \in Words :
        LET r == rcpt[w] IN
        r # None =>
            /\ alive[r] => heard[r][w] > 0
            /\ asleep[r] =>
                 \/ heard[r][w] > 0
                 \/ /\ w \in box[r]
                    /\ w \notin due[r] \/ w \in tried[r] \/ ~open
=============================================================================
