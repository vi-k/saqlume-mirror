---------------------------- MODULE LeaseBook ----------------------------
(***************************************************************************)
(* Аренда телефонов Saqlume: правила DeviceLeaseBook и порядок, в котором *)
(* их применяет актор DeviceLeaseDesk.                                     *)
(*                                                                         *)
(* Источник: native/Sources/SaqlumeCore/Domain/DeviceLeaseBook.swift,      *)
(*           native/Sources/SaqlumeCore/Runtime/DeviceLeaseDesk.swift,     *)
(*           Runtime/LiveHelperDaemon+DeviceLease.swift (isLive, rekey,    *)
(*           oneCaller), Runtime/LiveStopAdapters.swift (goingOn).         *)
(*                                                                         *)
(* Абстракции:                                                             *)
(*  - время дискретное: у аренды, места в очереди и передачи вместо        *)
(*    абсолютного `until` остаток `left`, который убывает в Tick. left = 0 *)
(*    значит `until <= now`: срок вышел, а запись ещё ждёт settle;         *)
(*  - каждый вызов стола (take, drop, seize, handOver, rekey, таймер)      *)
(*    атомарен: в Swift книга меняется без await, а settle идёт сразу за   *)
(*    операцией, так что чередование внутри вызова невозможно;             *)
(*  - take_device сессии называет звонящего раньше, чем доходит до стола:  *)
(*    между ними в takeDevice два await. С CallsInFlight вызов идёт двумя  *)
(*    шагами: Ask называет его нынешним id, Land кладёт на стол;           *)
(*  - платформа, apps и takenAt не моделируются: на очередь они не влияют; *)
(*  - id сессии процесса меняет /clear (или /resume): IdsOf[p] — id одного *)
(*    процесса по порядку. Живость: как isLive, сессия жива, если её       *)
(*    текущий id виден трекеру. Старый id после /clear жив, пока его       *)
(*    аренды и места не перенесены (goingOn до handedOn);                  *)
(*  - перенос аренды на новый id (rekey) — отдельный шаг: цикл обхода      *)
(*    замечает смену беседы позже, чем хук её сообщает. Модель считает     *)
(*    смену замеченной сразу после /clear, а в коде новый id жив только с  *)
(*    цикла, который его увидел: модель допускает больше, чем код;         *)
(*  - от /clear до переноса оба id процесса — один звонящий (OneCaller,    *)
(*    Own): стол берёт вызов под тем из них, что держит телефон или ждёт   *)
(*    его. В коде предикат oneCaller шире промежутка: он говорит и о двух  *)
(*    нитях окна Codex после /new, которые цикл видит разом, и о паре,     *)
(*    которую цикл переносит (goingOn). Модель сводит оба случая к moves;  *)
(*  - память о сменах бесед (ClaudeRowConversations) лежит в SQLite        *)
(*    (claude_row_conversations) и переживает перезапуск хелпера; аренды   *)
(*    с признаком заявки и очереди берутся из SQLite (очереди — задача     *)
(*    467); передачи живут в памяти и пропадают;                           *)
(*  - ждущий, поднятый из SQLite, не найден (unfound), пока цикл обхода не *)
(*    увидит его живым: место стоит, а свободный телефон ждёт первого      *)
(*    в очереди до goneGrace от старта. В коде ждущего с известным         *)
(*    процессом первый же обход судит по таблице процессов, и мёртвый      *)
(*    уходит сразу; модель ждёт любого: допускает больше, чем код;         *)
(*  - умершего держателя замечает цикл обхода (Notice): с этого шага у его *)
(*    аренд отсчёт gone, и на нуле settle отпускает их, если он всё ещё    *)
(*    мёртв. В коде цикл начинает отсчёт не раньше goneGrace после старта  *)
(*    хелпера: реестр сессий пуст, пока цикл не обошёл процессы. Модель    *)
(*    знает живость всегда и начинает сразу: допускает больше, чем код;    *)
(*  - время, которое телефон простоял с вышедшим сроком, ожидание его      *)
(*    очереди не съедает: ждущие замирают, пока settle не свёл телефон.    *)
(*    В коде то же делает сдвиг: settle продлевает ждущим ожидание на      *)
(*    опоздание (freedAt).                                                 *)
(***************************************************************************)
EXTENDS Naturals, Sequences, FiniteSets, TLC

CONSTANTS
    Devices,        \* ключи телефонов
    Procs,          \* процессы агентов (ряды трекера)
    IdsOf,          \* [p \in Procs |-> <<id1, id2, ...>>]: id сессий процесса
    Owner,          \* владелец: арендатор, который всегда жив
    None,           \* «нет аренды», «нет передачи»
    MaxTerm,        \* defaultTerm (4 ч), он же самый длинный срок в модели
    Claim,          \* claim (10 мин): телефон, отданный из очереди
    Extra,          \* queuedExtension (час): на сколько держатель может
                    \* сдвинуть конец, пока телефон ждут (задача 601)
    Grace,          \* handoverGrace (5 мин)
    GoneGrace,      \* goneGrace (5 мин): сколько держатель может пропадать
    WritesMayFail,  \* может ли запись в SQLite не дойти (saved: false)
    AllowRestart,   \* перезапускается ли хелпер
    TimerMayBeLate, \* идёт ли время дальше наступившего срока до таймера
    CallsInFlight,  \* идёт ли take_device сессии двумя шагами (Ask, Land)
    RekeyRemembers, \* помнит ли стол переносы (правило с 2026-11-30)
    OneCaller,      \* один ли звонящий оба id процесса до переноса
                    \* (правило с 2026-12-02)
    ByProcess       \* держатель — пара «id, процесс» (задача 179)

ASSUME /\ MaxTerm >= 1 /\ Claim >= 1 /\ Grace >= 1 /\ GoneGrace >= 1
       /\ Claim <= MaxTerm /\ Grace <= MaxTerm /\ Extra >= 1

\* Метка ветки. В прогонах свойств она просто value. Прогон покрытия
\* (coverage.cfg) подменяет её печатью, и check.sh требует, чтобы каждая
\* метка напечаталась хоть раз: иначе ветка в этом мире недостижима,
\* и свойство над ней держится даром. Метку носит каждая ветвь IF в правилах
\* книги и шагах стола и следствие каждого свойства-импликации; арифметика
\* (Min, Max, MinGone, RemoveAt, DecL, DecLease, DecQ, DecN) и ветвь сбоя
\* записи (WritesMayFail в прогонах выключен) меток не носят.
Seen(label, value) == value

Range(s) == {s[i] : i \in DOMAIN s}
Min(a, b) == IF a < b THEN a ELSE b
Max(a, b) == IF a > b THEN a ELSE b

SessionIds == UNION {Range(IdsOf[p]) : p \in Procs}

\* Держатель i-го id процесса p. С ByProcess — пара «id, процесс» (задача
\* 179, пункт 1 второго решения): один id несут два процесса, когда беседу
\* открыли /resume в другом, и у каждого свои аренды и места. Перенос
\* сливает место только с местом того же процесса, отсчёт пропавшего идёт
\* по паре. Без ByProcess — id, как код до задачи 179. Миры с ByProcess
\* не прогонялись (слово владельца 2026-12-08: прогоны остановлены до
\* эпика 138).
Name(p, i) == IF ByProcess THEN <<IdsOf[p][i], p>> ELSE IdsOf[p][i]
SessionHolders == UNION {{Name(p, i) : i \in DOMAIN IdsOf[p]} : p \in Procs}
Holders == SessionHolders \cup {Owner}

\* claim: заявка из очереди, на которой держатель ещё не начал срок.
\* SQLite хранит её с арендой (с 2026-11-28; до того — только память).
\* Место в очереди держится не меньше конца аренды плюс Claim (HoldPlaces).
LongestPlace == MaxTerm + Claim

\* spare: на сколько ещё сдвинется конец при очереди. В коде это предел
\* furthest, момент; здесь — расстояние от конца до него: Tick не трогает
\* его, пока срок идёт, и убавляет, когда срок вышел (DecLease). Без очереди
\* предела нет (nil): он на Extra дальше конца.
Lease    == [holder : Holders, left : 0..MaxTerm, claim : BOOLEAN, spare : 0..(MaxTerm + Extra)]
Waiter   == [holder : Holders, left : 0..LongestPlace]
Handover == [to : {"owner", "queue"}, left : 0..MaxTerm]

VARIABLES
    lease,      \* книга: телефон -> аренда или None
    queue,      \* книга: телефон -> очередь ждущих (в памяти)
    handover,   \* книга: телефон -> начатая передача или None (в памяти)
    store,      \* таблица device_leases в SQLite
    places,     \* таблица device_lease_queue в SQLite: телефон -> очередь
    unfound,    \* id ждущего, поднятого из SQLite -> сколько ещё ждать, что
                \* цикл его найдёт, или None (в памяти)
    idx,        \* процесс -> номер его текущего id в IdsOf[p]
    alive,      \* процесс -> жив ли
    moves,      \* замеченные хуком, но ещё не перенесённые смены id: <<p, i>>
    watch,      \* вспомогательная: места в очереди старых id на момент /clear
    gone,       \* id -> сколько осталось до отпуска его аренд или None (в памяти)
    call,       \* процесс -> take_device в пути: [d, as] или None
    renamed,    \* переносы стола с запуска хелпера: <<old, new>> (в памяти)
    quit        \* вспомогательная: место, которое сессия сняла сама этим
                \* шагом (drop_device), <<h, d>>, или None

vars == <<lease, queue, handover, store, places, unfound, idx, alive, moves, watch, gone, call, renamed, quit>>

Cur(p) == IdsOf[p][idx[p]]

\* Под каким держателем процесс p зовёт стол сейчас.
Me(p) == Name(p, idx[p])

\* DeviceLeaseDesk.current: вызов, названный id, который стол уже
\* перенёс, держит под новым. renamed хранит переносы уже сведёнными:
\* у каждого старого id — последний.
Resolve(h) ==
    IF RekeyRemembers /\ \E r \in renamed : r[1] = h
    THEN Seen("Resolve: an id handed on", (CHOOSE r \in renamed : r[1] = h)[2])
    ELSE Seen("Resolve: an id as it is", h)

\* LiveHelperDaemon.isLive: владелец жив всегда, сессия — если трекер видит
\* её текущий id или если её смена замечена, но ещё не перенесена
\* (LiveStopSessionRegistry.isGoingOn).
IsLive(h) ==
    \/ h = Owner
    \/ \E p \in Procs : alive[p] /\ Me(p) = h
    \/ \E m \in moves : alive[m[1]] /\ Name(m[1], m[2]) = h

Waiters(q) == {q[i].holder : i \in DOMAIN q}
IndexOf(q, h) == CHOOSE i \in DOMAIN q : q[i].holder = h

\* Другой id того же процесса, пока смена не перенесена: окно Codex после
\* /new стоит на старой нити рядом с новой, сессия Claude Code между циклом,
\* назвавшим новый id, и переносом. Оба id живы, и это одна сессия.
Mates(h) ==
    {Name(m[1], m[2] + 1) : m \in {m \in moves : Name(m[1], m[2]) = h}}
    \cup {Name(m[1], m[2]) : m \in {m \in moves : Name(m[1], m[2] + 1) = h}}

\* DeviceLeaseDesk.caller: под каким id стол берёт вызов h о телефоне d.
\* С OneCaller — под тем id процесса, который держит телефон в силе или ждёт
\* его, иначе под своим: окно не встаёт в очередь за своим же телефоном
\* и отпускает его с любой нити. Без OneCaller — всегда под своим, как код
\* до 2026-12-02 (two_callers.cfg). Срок вышел — аренда уже не его: take
\* снимет её сам, drop оставит settle.
Own(h, d) ==
    IF ~OneCaller THEN h
    ELSE IF lease[d] # None /\ lease[d].left > 0 /\ lease[d].holder \in Mates(h)
    THEN Seen("Own: the lease of its other id", lease[d].holder)
    ELSE IF \E i \in DOMAIN queue[d] : queue[d][i].holder \in Mates(h) /\ queue[d][i].left > 0
    THEN Seen("Own: the place of its other id",
              (CHOOSE w \in Range(queue[d]) : w.holder \in Mates(h) /\ w.left > 0).holder)
    ELSE Seen("Own: its own id", h)
RemoveAt(q, k) == [i \in 1..(Len(q) - 1) |-> IF i < k THEN q[i] ELSE q[i + 1]]

Book == [lease |-> lease, queue |-> queue, handover |-> handover]

\* Держатель аренды пропал на весь goneGrace и не вернулся: settle её снимет.
GoneDue(l, g) == l.holder # Owner /\ g[l.holder] = 0 /\ ~IsLive(l.holder)

\* Срок телефона наступил, а settle его ещё не свёл: аренда вышла, или её
\* держатель пропал. Пока так, ожидание очереди не идёт.
Overdue(d) == lease[d] # None /\ (lease[d].left = 0 \/ GoneDue(lease[d], gone))

\* Свободный телефон с очередью ждёт первого, кого после перезапуска ещё
\* не нашли (awaited): иначе settle его уже отдал бы. Аренды, которая держала
\* бы места, у него нет, и терпение ждущих не идёт, сколько бы ни спал Mac.
Awaited(d) == lease[d] = None /\ queue[d] # << >>

---------------------------------------------------------------------------
(* Правила книги: чистые функции от книги, как в DeviceLeaseBook.          *)

DropExpired(b, g, d) ==
    IF b.lease[d] # None /\ b.lease[d].left = 0
    THEN Seen("DropExpired: expired", [b EXCEPT !.lease[d] = None])
    ELSE IF b.lease[d] # None /\ GoneDue(b.lease[d], g)
    THEN Seen("DropExpired: its holder gone", [b EXCEPT !.lease[d] = None])
    ELSE Seen("DropExpired: in force or none", b)

\* Ждущего h не нашли с перезапуска, и время на это не вышло. Отсчёт
\* на нуле — уже не ждём: settle его снимет.
MayCome(h) == unfound[h] # None /\ unfound[h] > 0

\* stands: ждущий на месте или ещё может найтись.
Stands(w) == w.left > 0 /\ (IsLive(w.holder) \/ MayCome(w.holder))

\* pruneQueue: выбывают мёртвые и те, чьё ожидание вышло.
Prune(b, d) == [b EXCEPT !.queue[d] = SelectSeq(@, Stands)]

RemoveWaiter(b, h, d) ==
    [b EXCEPT !.queue[d] = SelectSeq(@, LAMBDA w : w.holder # h)]

\* refused: с wait ставит в очередь, без wait ничего не меняет. Срок wait
\* ни на что не влияет (слово владельца 2026-12-01, «вариант 3»): место
\* держится, пока телефон в аренде (HoldPlaces), и встаёт на Claim, чтобы
\* дожить до неё, если аренды в силе нет (впереди ждущие). Место уже
\* стоящего остаётся как было.
Refuse(b, d, h, joins) ==
    IF ~joins THEN Seen("Refuse: no wait", b)
    ELSE LET q == b.queue[d] IN
         IF h \in Waiters(q)
         THEN Seen("Refuse: already queued", b)
         ELSE Seen("Refuse: queued",
                   [b EXCEPT !.queue[d] = Append(q, [holder |-> h, left |-> Claim])])

\* Аренда, у которой никто ещё не продлевал конца при очереди.
Fresh(h, left) == [holder |-> h, left |-> left, claim |-> FALSE, spare |-> Extra]

\* completeHandover: передача свободного телефона завершена. Владельцу —
\* его аренда на defaultTerm; очереди — передача снимается, а телефон
\* раздаёт обычное правило очереди.
CompleteHO(b, d) ==
    IF b.handover[d] # None /\ b.lease[d] = None
    THEN [b EXCEPT !.handover[d] = None,
                   !.lease[d] = IF b.handover[d].to = "owner"
                                THEN Seen("CompleteHO: to the owner",
                                          Fresh(Owner, MaxTerm))
                                ELSE Seen("CompleteHO: to the queue", None)]
    ELSE Seen("CompleteHO: nothing to complete", b)

\* Повторный take держателя: конец и то, что от прибавки осталось. Пока за
\* ним ждёт живой (queued), конец уходит дальше не больше чем на Extra,
\* сразу или по частям (слово владельца 2026-12-28, задача 601); укоротить
\* можно, и предел от этого не сдвинется. Заявка из очереди — не продление:
\* первый take на ней начинает срок. Предел у заявки бывает только от
\* просьбы вернуть телефон (HandOver ставит spare 0): перезапуск просьбу
\* забывает, и при очереди срок не уйдёт дальше назначенного ею конца.
\* Держатель под передачей сохраняет её конец, он же и предел. take без
\* срока при очереди конца не трогает; для модели это шаг, который ничего не
\* меняет.
Extended(cur, ho, queued, term) ==
    LET limit == cur.left + cur.spare
        asked == IF cur.claim /\ ~(queued /\ cur.spare < Extra)
                 THEN Seen("Take: a claim started", [left |-> term, spare |-> Extra])
                 ELSE IF queued
                 THEN Seen("Take: the queue keeps the limit",
                           [left |-> Min(term, limit), spare |-> limit - Min(term, limit)])
                 ELSE Seen("Take: extended", [left |-> term, spare |-> Extra])
    IN IF ho # None
       THEN Seen("Take: under a handover",
                 [left |-> Min(asked.left, ho.left), spare |-> ho.left - Min(asked.left, ho.left)])
       ELSE Seen("Take: no handover", asked)

\* take сперва снимает истёкшую аренду и аренду пропавшего держателя
\* и доводит до конца передачу, чей конец прошёл, как сделал бы таймер,
\* потом чистит очередь.
Take(b0, g, d, h, term, joins) ==
    LET b == Prune(CompleteHO(DropExpired(b0, g, d), d), d)
        cur == b.lease[d]
        q == b.queue[d]
    IN IF cur # None
       THEN IF cur.holder = h
            THEN LET end == Extended(cur, b.handover[d], \E i \in DOMAIN q : q[i].holder # h, term)
                 IN RemoveWaiter([b EXCEPT !.lease[d] =
                                     [holder |-> h, left |-> end.left, claim |-> FALSE,
                                      spare |-> end.spare]], h, d)
            ELSE Seen("Take: held by another", Refuse(b, d, h, joins))
       ELSE IF q # << >> /\ q[1].holder # h     \* впереди есть живые ждущие
            THEN Seen("Take: waiters ahead", Refuse(b, d, h, joins))
            ELSE Seen("Take: granted",
                      RemoveWaiter([b EXCEPT !.lease[d] = Fresh(h, term)], h, d))

\* drop(by: holder): сессия отпускает только своё. Место в очереди
\* телефона, который она ждёт, снимает тоже: телефон ей больше не нужен.
\* Иначе забытое место стояло, пока сессия жива, и освободившийся телефон
\* уходил ей на Claim (слово владельца 2026-12-01).
DropOwn(b, d, h) ==
    IF b.lease[d] # None /\ b.lease[d].holder = h
    THEN Seen("DropOwn: let go", [b EXCEPT !.lease[d] = None])
    ELSE IF h \in Waiters(b.queue[d])
    THEN Seen("DropOwn: left the queue", RemoveWaiter(b, h, d))
    ELSE Seen("DropOwn: not the holder", b)

\* drop(by: nil): рука владельца снимает любую аренду и передачу.
DropAny(b, d) ==
    IF b.lease[d] # None
    THEN Seen("DropAny: taken off", [b EXCEPT !.lease[d] = None, !.handover[d] = None])
    ELSE Seen("DropAny: nothing held", b)

Seize(b, d) ==
    [b EXCEPT !.handover[d] = None,
              !.lease[d] = Fresh(Owner, MaxTerm)]

HandOver(b, d, target) ==
    LET cur == IF b.lease[d] # None /\ b.lease[d].left > 0 THEN b.lease[d] ELSE None
    IN IF cur = None THEN Seen("HandOver: nothing in force", b)
       ELSE IF cur.holder = Owner \/ ~IsLive(cur.holder)
       THEN (IF target = "owner" THEN Seen("HandOver: seized at once", Seize(b, d))
             ELSE Seen("HandOver: freed at once",
                       [b EXCEPT !.lease[d] = None, !.handover[d] = None]))
       ELSE LET end == IF b.handover[d] # None
                       THEN Seen("HandOver: the end kept", b.handover[d].left)
                       ELSE Seen("HandOver: the end set", Min(cur.left, Grace))
            IN [b EXCEPT !.lease[d] = [cur EXCEPT !.left = end, !.spare = 0],
                         !.handover[d] = [to |-> target, left |-> end]]

\* settle для одного телефона: снять истёкшее и аренду пропавшего
\* держателя, завершить передачу, отдать свободный телефон первому живому
\* ждущему на Claim. Первого, кого после перезапуска ещё не нашли (u),
\* телефон ждёт. Телефоны независимы, а живость в пределах шага
\* не меняется, так что порядок обхода не важен.
Waited(u, h) == u[h] # None /\ u[h] > 0

SettleDev(l0, q0, h0, g, u) ==
    LET l1 == IF l0 # None /\ l0.left = 0
              THEN Seen("Settle: expired", None)
              ELSE IF l0 # None /\ GoneDue(l0, g)
              THEN Seen("Settle: its holder gone", None)
              ELSE Seen("Settle: in force or none", l0)
        l2 == IF h0 # None /\ l1 = None /\ h0.to = "owner"
              THEN Seen("Settle: handed to the owner", Fresh(Owner, MaxTerm))
              ELSE Seen("Settle: not handed to the owner", l1)
        h2 == IF h0 # None /\ l1 = None
              THEN Seen("Settle: handover ended", None)
              ELSE Seen("Settle: handover stands or none", h0)
        q1 == SelectSeq(q0, LAMBDA w : w.left > 0 /\ (IsLive(w.holder) \/ Waited(u, w.holder)))
    IN IF l2 = None /\ q1 # << >> /\ Waited(u, Head(q1).holder)
       THEN Seen("Settle: waits for one not found yet", [l |-> l2, q |-> q1, h |-> h2])
       ELSE IF l2 = None /\ q1 # << >>
       THEN Seen("Settle: claimed by the first waiter",
                 [l |-> [holder |-> Head(q1).holder, left |-> Claim, claim |-> TRUE,
                          spare |-> Extra],
                  q |-> SelectSeq(q1, LAMBDA w : w.holder # Head(q1).holder),
                  h |-> h2])
       ELSE Seen("Settle: nobody to claim", [l |-> l2, q |-> q1, h |-> h2])

Settle(b, g, u) ==
    LET r == [d \in Devices |-> SettleDev(b.lease[d], b.queue[d], b.handover[d], g, u)]
    IN [lease    |-> [d \in Devices |-> r[d].l],
        queue    |-> [d \in Devices |-> r[d].q],
        handover |-> [d \in Devices |-> r[d].h]]

\* rename: всё, что держит и чего ждёт old, — new. Если new уже стоит в той
\* же очереди, два места сливаются в более раннее. Там, где new теперь
\* держит телефон, его место в очереди за ним снимается. Аренда, срок которой
\* вышел, не переезжает: её снимет settle, и место new за ней цело.
RenameQueue(q, old, new) ==
    IF old \notin Waiters(q) THEN Seen("Rename: old waits not", q)
    ELSE LET mine == IndexOf(q, old) IN
         IF new \in Waiters(q)
         THEN LET theirs == IndexOf(q, new)
                  merged == [holder |-> new,
                             left |-> Max(q[mine].left, q[theirs].left)]
              IN Seen("Rename: two places merged",
                      RemoveAt([q EXCEPT ![Min(mine, theirs)] = merged], Max(mine, theirs)))
         ELSE Seen("Rename: place moved",
                   [q EXCEPT ![mine] = [holder |-> new, left |-> q[mine].left]])

RenameIds(b, old, new) ==
    [lease    |-> [d \in Devices |->
                     IF b.lease[d] # None /\ b.lease[d].holder = old
                     THEN IF b.lease[d].left > 0
                          THEN Seen("Rename: lease moved", [b.lease[d] EXCEPT !.holder = new])
                          ELSE Seen("Rename: an expired lease stays", b.lease[d])
                     ELSE Seen("Rename: old holds not", b.lease[d])],
     queue    |-> [d \in Devices |-> RenameQueue(b.queue[d], old, new)],
     handover |-> b.handover]

Rename(b, old, new) ==
    LET r == RenameIds(b, old, new) IN
    [r EXCEPT !.queue = [d \in Devices |->
        IF r.lease[d] # None /\ r.lease[d].holder = new /\ r.lease[d].left > 0
        THEN Seen("Rename: new holds, its place dropped",
                  SelectSeq(r.queue[d], LAMBDA w : w.holder # new))
        ELSE Seen("Rename: new holds not", r.queue[d])]]

---------------------------------------------------------------------------
(* Стол: каждый вызов — операция, settle и запись разницы в SQLite.        *)

\* commit: пишет телефоны, чья аренда или очередь изменилась в этом вызове,
\* и те, чья прошлая запись не дошла (unwritten): каждый вызов дописывает
\* всё, чем SQLite отстал от книги. Аренда и очередь телефона идут одной
\* транзакцией: доходят обе или ни одна.
Commit(l, q) ==
    LET changed == {d \in Devices : l[d] # store[d] \/ q[d] # places[d]}
        Written(S) ==
            /\ store' = [d \in Devices |-> IF d \in S THEN l[d] ELSE store[d]]
            /\ places' = [d \in Devices |-> IF d \in S THEN q[d] ELSE places[d]]
    IN IF WritesMayFail THEN \E S \in SUBSET changed : Written(S) ELSE Written(changed)

\* Отсчёт пропавших — только у тех, кто что-то держит.
Holding(l, h) == \E d \in Devices : l[d] # None /\ l[d].holder = h

\* holdPlaces: место в очереди не кончается раньше аренды, за которой стоит,
\* и заявки на телефон после неё (задача 46 трекера, 2026-12-01). Новая аренда, начатая при очереди (заявка, отданная
\* первому, её первый take, рука владельца), продлевает места оставшихся.
\* Истёкшая аренда мест не держит: settle её уже снял.
\* Очередь без аренды в силе после Settle бывает только у телефона, который
\* ждёт ненайденного (Waited): её места продлевает сам перезапуск. Пустая
\* очередь остаётся <<>>: отображение по пустому DOMAIN TLC печатает << >>,
\* и записанные контрпримеры lost_* разошлись бы с ним.
HoldPlaces(l, q) ==
    IF q # <<>> /\ l # None /\ l.left > 0
    THEN Seen("HoldPlaces: places outlast the lease",
              [i \in DOMAIN q |-> [q[i] EXCEPT !.left = Max(@, l.left + Claim)]])
    ELSE q
KeptGone(l, g) == [h \in SessionHolders |-> IF Holding(l, h) THEN g[h] ELSE None]

\* Не найденным числится только ждущий; кого цикл нашёл или чей отсчёт
\* вышел, тот судится как все.
KeptUnfound(q, u) ==
    [h \in SessionHolders |->
        IF Waited(u, h) /\ \E d \in Devices : h \in Waiters(q[d]) THEN u[h] ELSE None]

DeskWith(b, g, u) ==
    LET s == Settle(b, g, u)
        q == [d \in Devices |-> HoldPlaces(s.lease[d], s.queue[d])] IN
    /\ lease' = s.lease
    /\ queue' = q
    /\ handover' = s.handover
    /\ gone' = KeptGone(s.lease, g)
    /\ unfound' = KeptUnfound(q, u)
    /\ Commit(s.lease, q)

Desk(b) == DeskWith(b, gone, unfound)

SessionTake(p, d, term, joins) ==
    /\ alive[p]
    /\ Desk(Take(Book, gone, d, Own(Me(p), d), term, joins))
    /\ UNCHANGED <<idx, alive, moves, watch, call, renamed>>
    /\ quit' = None

SessionDrop(p, d) ==
    /\ alive[p]
    /\ LET h == Own(Me(p), d)
       IN /\ Desk(DropOwn(Book, d, h))
          /\ quit' = IF h \in Waiters(queue[d]) THEN <<h, d>> ELSE None
    /\ UNCHANGED <<idx, alive, moves, watch, call, renamed>>

\* take_device в пути: звонящий назван, до стола вызов ещё не дошёл. Срок
\* и ожидание выбирает Land: они не зависят от того, что случилось между.
SessionAsk(p, d) ==
    /\ CallsInFlight
    /\ alive[p] /\ call[p] = None
    /\ call' = [call EXCEPT ![p] = [d |-> d, as |-> Me(p)]]
    /\ UNCHANGED <<lease, queue, handover, store, places, unfound, idx, alive, moves, watch, gone,
                   renamed>>
    /\ quit' = None

\* Вызов, названный старым id до /clear, может приземлиться до переноса
\* и встать в очередь под ним: обещание PlaceKeptStep берёт место, каким его
\* оставил стол.
SessionLand(p, term, joins) ==
    /\ call[p] # None
    /\ LET d == call[p].d
           h == Own(Resolve(call[p].as), d)
       IN /\ Desk(Take(Book, gone, d, h, term, joins))
          /\ watch' = {IF r.h = h /\ r.d = d /\ h \in Waiters(queue'[d])
                        THEN Seen("SessionLand: a watched place waits anew",
                                  [r EXCEPT !.left = queue'[d][IndexOf(queue'[d], h)].left])
                        ELSE r : r \in watch}
    /\ call' = [call EXCEPT ![p] = None]
    /\ UNCHANGED <<idx, alive, moves, renamed>>
    /\ quit' = None

OwnerTake(d) ==         \* set_device_lease: defaultTerm, без очереди
    /\ Desk(Take(Book, gone, d, Owner, MaxTerm, FALSE))
    /\ UNCHANGED <<idx, alive, moves, watch, call, renamed>>
    /\ quit' = None

OwnerDrop(d) ==         \* drop_device_lease
    /\ Desk(DropAny(Book, d))
    /\ UNCHANGED <<idx, alive, moves, watch, call, renamed>>
    /\ quit' = None

OwnerSeize(d) ==        \* seize_device_lease
    /\ Desk(Seize(Book, d))
    /\ UNCHANGED <<idx, alive, moves, watch, call, renamed>>
    /\ quit' = None

OwnerHandOver(d, t) ==  \* hand_over_device_lease
    /\ Desk(HandOver(Book, d, t))
    /\ UNCHANGED <<idx, alive, moves, watch, call, renamed>>
    /\ quit' = None

\* Срок аренды, пропавшего держателя или ожидания наступил, а settle его
\* ещё не видел.
TimerDue ==
    \E d \in Devices :
        \/ Overdue(d)
        \/ \E i \in DOMAIN queue[d] : queue[d][i].left = 0 \/ unfound[queue[d][i].holder] = 0

\* Таймер стола просыпается к ближайшему сроку (nextDeadline) и делает settle.
\* С TimerMayBeLate он может и опоздать: Tick его не ждёт. Без неё время
\* мимо наступившего срока не идёт: так в коде, где таймер опаздывает
\* на миллисекунды, а не на шаг времени модели.
Timer ==
    /\ TimerDue
    /\ Desk(Book)
    /\ UNCHANGED <<idx, alive, moves, watch, call, renamed>>
    /\ quit' = None

\* DeviceLeaseBook.notice: цикл обхода смотрит, кто из держателей пропал.
\* Пропавшему отсчёт начинается с GoneGrace, вернувшемуся снимается.
Noticed(b, g) ==
    [h \in SessionHolders |->
        IF ~Holding(b.lease, h) THEN Seen("Notice: holds nothing", None)
        ELSE IF IsLive(h) THEN Seen("Notice: there", None)
        ELSE IF g[h] = None THEN Seen("Notice: gone from now", GoneGrace)
        ELSE Seen("Notice: still gone", g[h])]

\* DeviceLeaseBook.look: цикл обхода смотрит, кто из поднятых ждущих жив.
Looked(u) ==
    [h \in SessionHolders |->
        IF u[h] # None /\ IsLive(h) THEN Seen("Look: found", None)
        ELSE Seen("Look: not found or not looked for", u[h])]

NoticeDue == Noticed(Book, gone) # gone \/ Looked(unfound) # unfound

\* Ход стола в цикле обхода (DeviceLeaseDesk.tick): look, notice и settle. Цикл
\* идёт раз в несколько секунд, так что без TimerMayBeLate время мимо
\* неувиденного пропавшего не идёт, как и мимо наступившего срока.
Notice ==
    /\ DeskWith(Book, Noticed(Book, gone), Looked(unfound))
    /\ UNCHANGED <<idx, alive, moves, watch, call, renamed>>
    /\ quit' = None

---------------------------------------------------------------------------
(* Мир вокруг стола.                                                       *)

DecL(x) == IF x = None THEN None ELSE [x EXCEPT !.left = IF @ > 0 THEN @ - 1 ELSE 0]
\* Аренда, чей срок вышел, а таймер опоздал: left стоит на 0, и к пределу
\* время идёт в spare. Иначе предел, в коде момент, отодвигался бы сам
\* (задача 603).
DecLease(x) == IF x # None /\ x.left = 0
               THEN [x EXCEPT !.spare = IF @ > 0 THEN @ - 1 ELSE 0]
               ELSE DecL(x)
DecQ(q) == [i \in DOMAIN q |-> [q[i] EXCEPT !.left = IF @ > 0 THEN @ - 1 ELSE 0]]
DecN(n) == IF n = None THEN None ELSE IF n > 0 THEN n - 1 ELSE 0

\* Очередь просроченного телефона не ждёт: её ожидание замерло (Overdue).
\* Замерло оно и у телефона, который ждёт ненайденного (Awaited).
Frozen(d) == Overdue(d) \/ Awaited(d)

Tick ==
    \* Не \/: TLC перебрал бы его ветви дважды.
    /\ ~TimerMayBeLate => ~TimerDue /\ ~NoticeDue
    /\ \/ \E d \in Devices : lease[d] # None /\ lease[d].left > 0
       \/ \E d \in Devices : \E i \in DOMAIN queue[d] : queue[d][i].left > 0
    /\ lease' = [d \in Devices |-> DecLease(lease[d])]
    /\ store' = [d \in Devices |-> DecLease(store[d])]
    /\ places' = [d \in Devices |-> IF Frozen(d) THEN places[d] ELSE DecQ(places[d])]
    /\ unfound' = [h \in SessionHolders |-> DecN(unfound[h])]
    /\ handover' = [d \in Devices |-> DecL(handover[d])]
    /\ queue' = [d \in Devices |-> IF Frozen(d) THEN queue[d] ELSE DecQ(queue[d])]
    /\ watch' = {IF Frozen(r.d) THEN r
                 ELSE [r EXCEPT !.left = IF @ > 0 THEN @ - 1 ELSE 0] : r \in watch}
    /\ gone' = [h \in SessionHolders |-> DecN(gone[h])]
    /\ UNCHANGED <<idx, alive, moves, call, renamed>>
    /\ quit' = None

\* Сессия кончилась: её аренды стоят до срока, места в очереди выбудут.
Die(p) ==
    /\ alive[p]
    /\ alive' = [alive EXCEPT ![p] = FALSE]
    /\ watch' = {r \in watch : r.p # p}
    /\ call' = [call EXCEPT ![p] = None]
    /\ UNCHANGED <<lease, queue, handover, store, places, unfound, idx, moves, gone, renamed>>
    /\ quit' = None

\* /clear или /resume: тот же процесс продолжает под следующим id. Хук сразу
\* говорит новый id, а перенос аренды и мест (rekey) случится позже.
\* Следующий — только после переноса: стол называет звонящего по реестру,
\* реестр меняет только цикл, и тот же цикл переносит. Два /clear между
\* циклами в коде — один перенос со старого id на последний.
Clear(p) ==
    /\ alive[p]
    /\ idx[p] < Len(IdsOf[p])
    /\ \A m \in moves : m[1] # p
    /\ idx' = [idx EXCEPT ![p] = @ + 1]
    /\ moves' = moves \cup {<<p, idx[p]>>}
    /\ watch' = watch \cup
          {[p |-> p, d |-> d, h |-> Me(p),
            left |-> queue[d][IndexOf(queue[d], Me(p))].left] :
              d \in {e \in Devices : Me(p) \in Waiters(queue[e])}}
    /\ UNCHANGED <<lease, queue, handover, store, places, unfound, alive, gone, call, renamed>>
    /\ quit' = None

\* Отсчёт пропавшего идёт за ним на новый id: это та же сессия, и пропала
\* она тогда же. Если пропадали оба id, остаётся меньший остаток.
MinGone(a, b) == IF a = None THEN b ELSE IF b = None THEN a ELSE Min(a, b)

CarryGone(g, old, new) ==
    IF g[old] = None THEN Seen("Rekey: no countdown to carry", g)
    ELSE Seen("Rekey: the countdown carried",
              [g EXCEPT ![new] = MinGone(g[old], @), ![old] = None])

\* Ненайденный остаётся ненайденным и под новым id: место его, а цикл
\* нового id ещё не видел.
CarryUnfound(u, old, new) ==
    IF u[old] = None THEN Seen("Rekey: nobody unfound to carry", u)
    ELSE Seen("Rekey: one not found yet carried", [u EXCEPT ![new] = u[old], ![old] = None])

\* DeviceLeaseDesk.rekey: ничего не изменилось — ни settle, ни записи.
Rekey(m) ==
    /\ m \in moves
    /\ LET old == Name(m[1], m[2])
           new == Name(m[1], m[2] + 1)
           b == Rename(Book, old, new)
       IN /\ IF b = Book
             THEN Seen("Rekey: nothing moved",
                       UNCHANGED <<lease, queue, handover, store, places, unfound, gone>>)
             ELSE Seen("Rekey: moved",
                       DeskWith(b, CarryGone(gone, old, new), CarryUnfound(unfound, old, new)))
          /\ watch' = {r \in watch : r.h # old}
          /\ renamed' = {IF r[2] = old THEN <<r[1], new>> ELSE r : r \in renamed}
                         \cup {<<old, new>>}
    /\ moves' = moves \ {m}
    /\ UNCHANGED <<idx, alive, call>>
    /\ quit' = None

\* Перезапуск хелпера: load() берёт из SQLite аренды с заявками и очереди;
\* передачи и отсчёт пропавших начинаются пустыми. Ждущие ещё не найдены,
\* и никому из них load() телефона не отдаёт. Место, срок которого вышел,
\* стоит дальше (adopt): в коде — claim от старта, а claim дольше goneGrace,
\* так что место переживает ожидание ненайденного; здесь это GoneGrace + 1.
\* Память о сменах бесед читается из SQLite до первого цикла, так что
\* незавершённые переносы (moves) остаются. Обещание месту (watch)
\* перезапуск держит там, где SQLite не отстал.
NoneGone == [h \in SessionHolders |-> None]

Adopted(q) ==
    [i \in DOMAIN q |-> [q[i] EXCEPT !.left = Max(@, Max(Claim, GoneGrace + 1))]]

Restart ==
    /\ AllowRestart
    /\ DeskWith([lease |-> store,
                 queue |-> [d \in Devices |->
                              IF places[d] = << >> THEN Seen("Restart: no queue", << >>)
                              ELSE Seen("Restart: a queue taken up", Adopted(places[d]))],
                 handover |-> [d \in Devices |-> None]],
                NoneGone,
                [h \in SessionHolders |->
                    IF \E d \in Devices : h \in Waiters(places[d]) THEN GoneGrace ELSE None])
    /\ watch' = {r \in watch : store[r.d] = lease[r.d] /\ places[r.d] = queue[r.d]}
    /\ call' = [p \in Procs |-> None]
    /\ renamed' = {}
    /\ UNCHANGED <<idx, alive, moves>>
    /\ quit' = None

---------------------------------------------------------------------------

Init ==
    /\ lease = [d \in Devices |-> None]
    /\ queue = [d \in Devices |-> << >>]
    /\ handover = [d \in Devices |-> None]
    /\ store = [d \in Devices |-> None]
    /\ places = [d \in Devices |-> << >>]
    /\ unfound = NoneGone
    /\ idx = [p \in Procs |-> 1]
    /\ alive = [p \in Procs |-> TRUE]
    /\ moves = {}
    /\ watch = {}
    /\ gone = NoneGone
    /\ call = [p \in Procs |-> None]
    /\ renamed = {}
    /\ quit = None

OwnerNext ==
    \/ \E d \in Devices : OwnerTake(d) \/ OwnerDrop(d) \/ OwnerSeize(d)
    \/ \E d \in Devices, t \in {"owner", "queue"} : OwnerHandOver(d, t)

\* Всё, кроме рук владельца.
SessionsNext ==
    \/ \E p \in Procs, d \in Devices, term \in 1..MaxTerm, joins \in BOOLEAN :
          SessionTake(p, d, term, joins)
    \/ \E p \in Procs, d \in Devices : SessionAsk(p, d)
    \/ \E p \in Procs, term \in 1..MaxTerm, joins \in BOOLEAN : SessionLand(p, term, joins)
    \/ \E p \in Procs, d \in Devices : SessionDrop(p, d)
    \/ Timer
    \/ Notice
    \/ Tick
    \/ \E p \in Procs : Die(p) \/ Clear(p)
    \/ \E m \in moves : Rekey(m)
    \/ Restart

Next == SessionsNext \/ OwnerNext

Spec == Init /\ [][Next]_vars

\* Честность — только тому, что делает сам helper или мир: время идёт,
\* таймер стола рано или поздно просыпается, цикл обхода рано или поздно
\* замечает смену беседы и переносит её и замечает пропавшего держателя.
\* Сессиям и владельцу честности нет:
\* агент вправе никогда не звать drop_device, и свойство, которое держится
\* на их честности, держалось бы на допущении, а не на устройстве стола.
Fairness ==
    /\ WF_vars(Timer)
    /\ WF_vars(Notice)
    /\ WF_vars(Tick)
    /\ WF_vars(\E m \in moves : Rekey(m))

FairSpec == Spec /\ Fairness

\* Мир без рук владельца: Seize и HandOver обходят очередь по праву,
\* а не по недосмотру. На нём гоняют обещание самим сессиям (patient.cfg).
FairSessionsSpec == Init /\ [][SessionsNext]_vars /\ Fairness

---------------------------------------------------------------------------
(* Свойства, которые должны держаться.                                     *)

TypeOK ==
    /\ \A d \in Devices :
          /\ lease[d] \in Lease \cup {None}
          /\ store[d] \in Lease \cup {None}
          /\ handover[d] \in Handover \cup {None}
          /\ \A i \in DOMAIN queue[d] : queue[d][i] \in Waiter
          /\ \A i \in DOMAIN places[d] : places[d][i] \in Waiter
    /\ \A p \in Procs : idx[p] \in DOMAIN IdsOf[p]
    /\ \A h \in SessionHolders : gone[h] \in {None} \cup 0..GoneGrace
    /\ \A h \in SessionHolders : unfound[h] \in {None} \cup 0..GoneGrace
    /\ \A p \in Procs : call[p] \in {None} \cup [d : Devices, as : SessionHolders]
    /\ renamed \subseteq SessionHolders \X SessionHolders
    /\ quit \in {None} \cup (SessionHolders \X Devices)

\* Сколько осталось ждать месту h в очереди d.
WaitLeft(h, d) == queue[d][IndexOf(queue[d], h)].left

\* Одно место на ждущего в очереди телефона.
QueueDistinct ==
    \A d \in Devices : \A i, j \in DOMAIN queue[d] :
        i # j => Seen("QueueDistinct: two waiters",
                      queue[d][i].holder # queue[d][j].holder)

\* Свободный телефон не простаивает, пока его ждёт живой, — кроме телефона,
\* первого в очереди к которому ещё не нашли после перезапуска. Отсчёт
\* ненайденного на нуле снимает settle, так что здесь довольно # None.
NoIdlePhoneWithLiveWaiter ==
    \A d \in Devices :
        (lease[d] = None /\ (queue[d] = << >> \/ unfound[Head(queue[d]).holder] = None)) =>
        Seen("NoIdlePhoneWithLiveWaiter: a free phone",
             ~\E i \in DOMAIN queue[d] : queue[d][i].left > 0 /\ IsLive(queue[d][i].holder))

\* Передача бывает только у телефона сессии, и держатель не продлит аренду
\* дальше её конца, ни сейчас, ни после перезапуска, который её забудет.
HandoverOnLease ==
    \A d \in Devices : handover[d] # None =>
        Seen("HandoverOnLease: a handover",
             /\ lease[d] # None
             /\ lease[d].holder # Owner
             /\ lease[d].left + lease[d].spare <= handover[d].left)

\* Без сбоев записи SQLite совпадает с книгой, заявки и очереди тоже.
StoreMatchesBook ==
    ~WritesMayFail =>
        Seen("StoreMatchesBook: writes never fail", store = lease /\ places = queue)

\* Аренду живого держателя правило пропавших не трогает: отсчёт идёт только
\* у мёртвого, а settle проверяет живость ещё раз.
GoneOnlyDead ==
    \A h \in SessionHolders : gone[h] # None =>
        Seen("GoneOnlyDead: a countdown", Holding(lease, h) /\ ~IsLive(h))

\* Держатель не стоит в очереди за своим же телефоном. Иначе, отпустив его,
\* он тут же получит его обратно на Claim.
HolderNotQueued ==
    \A d \in Devices : lease[d] # None =>
        Seen("HolderNotQueued: a lease", lease[d].holder \notin Waiters(queue[d]))

\* Сессия не стоит в очереди за самой собой: ни за арендой своего другого id,
\* ни вторым местом рядом с ним (Own). Без правила окно Codex после /new,
\* взяв телефон новой нитью, вставало в очередь за своей же старой нитью
\* (two_callers.cfg).
NotQueuedBehindItself ==
    \A d \in Devices : \A i \in DOMAIN queue[d] :
        Seen("NotQueuedBehindItself: a waiter",
             /\ lease[d] # None => lease[d].holder \notin Mates(queue[d][i].holder)
             /\ Waiters(queue[d]) \cap Mates(queue[d][i].holder) = {})

\* Место в очереди не кончается раньше аренды, за которой стоит (HoldPlaces):
\* у телефона в аренде остаток каждого места длиннее её остатка (задача 46
\* трекера).
PlaceOutlastsTheLease ==
    \A d \in Devices : (lease[d] # None /\ lease[d].left > 0) =>
        Seen("PlaceOutlastsTheLease: a lease in force",
             \A i \in DOMAIN queue[d] : queue[d][i].left > lease[d].left)

\* rekey обещает перенести место в очереди со старого id на новый. Свойство
\* шага: место старого id, ожидание которого не вышло, не пропадает ни на
\* каком шаге, кроме того, что отдаёт ему телефон, и того, которым сессия
\* сама ушла из очереди: drop_device новым id снимает место старого (Own).
\* rekey и Die снимают запись из watch сами: на них обещание кончается,
\* а Restart — только там, где SQLite отстал. Инвариант «до rekey место на месте» не годится: место законно
\* становится арендой, а аренду законно снимает рука владельца.
PlaceKeptStep ==
    [][\A r \in watch :
         (r.left > 0 /\ r.h \in Waiters(queue[r.d]) /\ r \in watch')
         => Seen("PlaceKeptStep: a watched place",
                 \/ r.h \in Waiters(queue'[r.d])
                 \/ lease'[r.d] # None /\ lease'[r.d].holder = r.h
                 \/ quit' = <<r.h, r.d>>)]_vars

\* Предел сессии, за которой ждёт живой, не отодвигается ни на каком шаге:
\* сколько бы раз она ни продлевала аренду, всего выходит не больше Extra
\* (слово владельца 2026-12-28, задача 601). Заявка — ещё не срок, пока её
\* не попросили вернуть, а рука владельца начинает аренду заново. При сбоях
\* записи перезапуск может поднять из SQLite аренду старше последнего
\* продления, как и всё прочее.
QueueKeepsTheLimit ==
    [][\A d \in Devices :
         (/\ ~WritesMayFail
          /\ lease[d] # None /\ lease[d].holder # Owner /\ lease[d].left > 0
          /\ (~lease[d].claim \/ lease[d].spare < Extra)
          /\ \E i \in DOMAIN queue[d] : IsLive(queue[d][i].holder)
          /\ lease'[d] # None /\ lease'[d].holder = lease[d].holder)
         => Seen("QueueKeepsTheLimit: a lease with a live waiter",
                 lease'[d].left + lease'[d].spare <= lease[d].left + lease[d].spare)]_vars

\* rekey не отнимает места и у нового id: место живого нового id, ожидание
\* которого не вышло, остаётся в очереди, или new держит этот телефон после
\* переноса. PlaceKeptStep этого не видит: watch знает только старые id.
\* Шаг переноса узнаётся по moves: запись из неё убирает только Rekey.
RekeyKeepsNewPlace ==
    [][\A m \in moves \ moves' :
         LET new == Name(m[1], m[2] + 1) IN
         \A d \in Devices :
             (new \in Waiters(queue[d]) /\ WaitLeft(new, d) > 0 /\ IsLive(new))
             => Seen("RekeyKeepsNewPlace: a place of the new id",
                     \/ new \in Waiters(queue'[d])
                     \/ lease'[d] # None /\ lease'[d].holder = new /\ lease'[d].left > 0)]_vars

\* rekey переносит место старого id на новый: место живого старого id,
\* ожидание которого не вышло, после переноса стоит в очереди под новым id,
\* или новый id держит этот телефон. PlaceKeptStep держит место до rekey,
\* а сам перенос не проверяет: шаг Rekey снимает запись из watch. Без этого
\* свойства модель принимала rename, оставляющий места под старым id.
RekeyMovesOldPlace ==
    [][\A m \in moves \ moves' :
         LET old == Name(m[1], m[2])
             new == Name(m[1], m[2] + 1) IN
         \A d \in Devices :
             (old \in Waiters(queue[d]) /\ WaitLeft(old, d) > 0 /\ IsLive(old))
             => Seen("RekeyMovesOldPlace: a place of the old id",
                     \/ new \in Waiters(queue'[d])
                     \/ lease'[d] # None /\ lease'[d].holder = new /\ lease'[d].left > 0)]_vars

\* Перезапуск никому не отдаёт телефон, которого тот перед ним не держал:
\* отпущенный, снятый или переданный телефон не возвращается прежнему
\* держателю. Условие шага, а не свойство: RestartGivesNothingBack спрашивает
\* его на шагах Restart, прогон lost_drop — на помеченном перезапуске (Lost.tla).
GivesNothingBack ==
    \A d \in Devices : lease'[d] # None =>
        Seen("GivesNothingBack: a lease after a restart",
             lease[d] # None /\ lease[d].holder = lease'[d].holder)

\* Перезапуск не теряет аренду, срок которой не вышел: она остаётся та же.
LosesNothing ==
    \A d \in Devices : (lease[d] # None /\ lease[d].left > 0) =>
        Seen("LosesNothing: a lease before a restart", lease'[d] = lease[d])

\* Пока SQLite не отстаёт от книги, оба условия держатся на каждом
\* перезапуске. При сбое записи (WritesMayFail) оба нарушаются, и это
\* принято: решение действует до перезапуска (docs/architecture.md, «Правила
\* и порядок»). Прогоны lost_drop, lost_take и lost_rekey записывают, как
\* именно.
RestartGivesNothingBack == [][Restart => GivesNothingBack]_vars
RestartLosesNothing == [][Restart => LosesNothing]_vars

\* Перезапуск не трогает очередей: те же ждущие в том же порядке, кто бы
\* из них ни умер, пока хелпера не было (задача 467). Мёртвого снимет цикл
\* или конец ожидания ненайденных.
HoldersOf(q) == [i \in DOMAIN q |-> q[i].holder]

KeepsTheQueues ==
    \A d \in Devices :
        Seen("KeepsTheQueues: a queue before a restart",
             HoldersOf(queue'[d]) = HoldersOf(queue[d]))

RestartKeepsTheQueue == [][Restart => KeepsTheQueues]_vars

\* Аренда живого процесса не остаётся под его старым id без переноса.
NoStrandedLease ==
    \A d \in Devices, p \in Procs :
        (alive[p] /\ lease[d] # None /\ lease[d].left > 0
         /\ \E i \in 1..(idx[p] - 1) : lease[d].holder = Name(p, i))
        => Seen("NoStrandedLease: a lease under an old id", \E m \in moves : m[1] = p)

---------------------------------------------------------------------------
(* Свойства живости: держатся при FairSpec. Метки во временной формуле     *)
(* TLC не берёт (подмена Seen зовёт TLCGet и TLCSet), поэтому посылки      *)
(* для прогона покрытия повторяет инвариант LivenessPremises.             *)

Held(d) == lease[d] # None /\ lease[d].left > 0

LiveWaiting(d) ==
    \E i \in DOMAIN queue[d] : queue[d][i].left > 0 /\ IsLive(queue[d][i].holder)

\* Начатая передача кончается: телефон уходит владельцу или очереди.
HandoverPending(d) == handover[d] # None

HandoverCompletes ==
    \A d \in Devices : HandoverPending(d) ~> handover[d] = None

\* Истёкшая, но ещё не снятая аренда при живом ждущем не стоит вечно:
\* телефон получает кто-то, или ждать становится некому. Посылка не
\* «свободный телефон при живом ждущем»: такого состояния нет
\* (NoIdlePhoneWithLiveWaiter), и свойство было бы пустым. Телефон, который
\* ждёт ненайденного после перезапуска, в следствии назван сам: перезапуски
\* подряд начинают это ожидание заново, и мёртвый первый держал бы его
\* сколько угодно.
WaitsForUnfound(d) ==
    lease[d] = None /\ queue[d] # << >> /\ unfound[Head(queue[d]).holder] # None

ExpiredWithWaiter(d) == lease[d] # None /\ lease[d].left = 0 /\ LiveWaiting(d)

ExpiredPhoneServes ==
    \A d \in Devices :
        ExpiredWithWaiter(d) ~> (Held(d) \/ ~LiveWaiting(d) \/ WaitsForUnfound(d))

\* Живой ждущий у телефона в аренде рано или поздно получает телефон:
\* держатель при живой очереди продлевает аренду всего не больше чем на Extra
\* (QueueKeepsTheLimit), а место не кончается раньше аренды (HoldPlaces),
\* и той, что начнёт стоящий впереди, тоже. До задачи 46 трекера (2026-12-01)
\* посылка требовала ожидания дольше остатка аренды и исключала заявку:
\* первый take на ней начинал срок, который переживал ждущего за ней.
\* В следствии нарочно нет «ждущий ушёл из очереди»: голодание и выглядит
\* как ожидание, которое истекло. Есть только уход по своей воле,
\* drop_device по телефону, которого ждал (LeftOnItsOwn): его отличает
\* вспомогательная quit. Мир урезан до самих сессий (patient.cfg).
\*
\* Сессия этим шагом сама сняла своё место: обещание ей на этом кончается.
LeftOnItsOwn(d, h) == quit = <<h, d>>

PatientWaiting(d, h) ==
    /\ Held(d)
    /\ lease[d].holder # h
    /\ h \in Waiters(queue[d])
    /\ IsLive(h)

PatientWaiterServed ==
    \A d \in Devices, h \in SessionHolders :
        PatientWaiting(d, h)
            ~> ((lease[d] # None /\ lease[d].holder = h) \/ ~IsLive(h) \/ LeftOnItsOwn(d, h))

\* Держатель пропал (слово владельца 2026-11-28: «Отпускать через 5 минут»):
\* живой первый в очереди, чьё ожидание дольше того, что осталось
\* пропавшему, получает телефон, хоть срок аренды и дальше. Мир patient.cfg.
GoneLeft(h) == IF gone[h] = None THEN GoneGrace ELSE gone[h]

GoneHolderWaiting(d, h) ==
    /\ Held(d)
    /\ lease[d].holder \notin {Owner, h}
    /\ ~IsLive(lease[d].holder)
    /\ queue[d] # << >> /\ queue[d][1].holder = h
    /\ IsLive(h)
    /\ WaitLeft(h, d) > GoneLeft(lease[d].holder)

GoneHolderYields ==
    \A d \in Devices, h \in SessionHolders :
        GoneHolderWaiting(d, h)
            ~> ((lease[d] # None /\ lease[d].holder = h) \/ ~IsLive(h) \/ LeftOnItsOwn(d, h))

\* Таймер опоздал, как после сна Mac (слово владельца 2026-11-28: «Отдать
\* ждавшему»): живой первый в очереди, который ждал, когда срок телефона
\* наступил, получает его, как бы поздно settle ни пришёл. Мир late.cfg:
\* без рук владельца, они идут мимо очереди по праву.
OverdueWaiting(d, h) ==
    /\ Overdue(d)
    /\ queue[d] # << >> /\ queue[d][1].holder = h /\ queue[d][1].left > 0
    /\ IsLive(h)

OverdueServesTheWaiter ==
    \A d \in Devices, h \in SessionHolders :
        OverdueWaiting(d, h)
            ~> ((lease[d] # None /\ lease[d].holder = h) \/ ~IsLive(h) \/ LeftOnItsOwn(d, h))

\* Не свойство: всегда истинно. Прогон покрытия видит по меткам, что
\* посылка каждого свойства живости бывает истинной.
LivenessPremises ==
    \A d \in Devices :
        /\ HandoverPending(d) => Seen("HandoverCompletes: a handover", TRUE)
        /\ ExpiredWithWaiter(d)
           => Seen("ExpiredPhoneServes: an expired lease, a live waiter", TRUE)
        /\ \A h \in SessionHolders :
              /\ PatientWaiting(d, h)
                 => Seen("PatientWaiterServed: a live waiter at a held phone", TRUE)
              /\ GoneHolderWaiting(d, h)
                 => Seen("GoneHolderYields: a live waiter outwaits a gone holder", TRUE)
              /\ OverdueWaiting(d, h)
                 => Seen("OverdueServesTheWaiter: a live waiter at an overdue phone", TRUE)

=============================================================================
