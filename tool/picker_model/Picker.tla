------------------------------- MODULE Picker --------------------------------
(***************************************************************************)
(* Выбор Claude Code (`AskUserQuestion`) в Беседе окна Saqlume.           *)
(*                                                                         *)
(* Источник: `PickerGuard` и `UnixSocketPickerGuardLine` моста хуков,      *)
(* `PickerDesk` и `LiveHelperDaemon+Picker` helper, маршрут                *)
(* `answer_picker` и `decline_picker` окна; дизайн                         *)
(* `docs/records/2026-12-02-picker-in-conversation-design.md`, Esc —       *)
(* проект задачи 209.                                                      *)
(*                                                                         *)
(* Одна сессия задаёт пикеры по одному: 1, 2, … N. Пикер живёт в           *)
(* терминале, и рядом с ним Claude Code запускает сторожа (хук             *)
(* PermissionRequest). Сторож берёт время и просит helper; helper держит   *)
(* вопрос на столе, и окно показывает карточку, пока он там. Отвечает      *)
(* первый: терминал или окно через сторожа; поздний ответ Claude Code      *)
(* пропускает. Ответ в терминале шлёт событие PostToolUse, конец хода —    *)
(* Stop; событие снимает вопрос, заданный не позже его времени, и helper   *)
(* помнит время снятия (`letGo`). Новый вопрос сессии вытесняет прежний.   *)
(* Esc убивает сторожа, helper видит выход процесса и снимает вопрос.      *)
(* Esc в окне отдаёт сторожу отказ: он печатает `deny` с `interrupt`,      *)
(* и Claude Code, если пикер ещё ждёт, снимает его и обрывает ход без      *)
(* событий.                                                                *)
(*                                                                         *)
(* Helper может лечь и подняться: стол и память `letGo` пропадают,         *)
(* сторож без helper просит снова с тем же временем, событие без helper    *)
(* пропадает (мост шлёт его один раз), ответ сторожу, не дошедший до       *)
(* падения, тоже.                                                          *)
(*                                                                         *)
(* Устройства, которые задаёт cfg:                                         *)
(*   Stamp = "late"  — до 2026-12-04: сторож берёт `Date()`, когда процесс *)
(*                     уже поднялся; между запуском и временем владелец    *)
(*                     успевает ответить в терминале;                      *)
(*   Stamp = "early" — нынешнее: время запуска процесса сторожа, его даёт  *)
(*                     ядро, раньше любого ответа на этот пикер;           *)
(*   Order = "any"   — до 2026-12-04: `ask` вытесняет ждущий вопрос, чей   *)
(*                     бы ни был старше;                                   *)
(*   Order = "since" — нынешнее: вопрос старше ждущего снят сразу          *)
(*                     и ждущего не трогает.                               *)
(***************************************************************************)
EXTENDS Naturals, FiniteSets

CONSTANTS
    N,            \* сколько пикеров задаёт сессия
    MaxRestarts,  \* сколько раз helper ложится
    Stamp,        \* "late" | "early"
    Order         \* "any" | "since"

ASSUME N \in Nat \ {0} /\ MaxRestarts \in Nat
ASSUME Stamp \in {"late", "early"} /\ Order \in {"any", "since"}

P == 1..N

(* Все времена, какие берутся: по сторожу и по событию ответа на пикер,   *)
(* Stop, и одно сверх — часы после последнего. Квантор по постоянному     *)
(* множеству, чтобы TLC называл шаги доставки их именами.                  *)
Times == 1..(2 * N + 2)

(* Пикер в терминале. *)
(* declined — снят отказом окна (Esc в карточке).                          *)
TermStates == {"none", "live", "terminal", "window", "esc", "declined"}
(* Сторож пикера: started — процесс поднят, времени нет; asking — просит  *)
(* helper; waiting — его вопрос на столе; answers, declined и nil — ответ *)
(* helper в пути к нему; done — процесс вышел.                             *)
GuardStates == {"none", "started", "asking", "waiting", "answers", "declined", "nil", "done"}

VARIABLES
    term,      \* [P -> TermStates]
    turn,      \* "working" | "ended"
    g,         \* [P -> GuardStates]
    since,     \* [P -> Nat]: время сторожа, 0 — ещё не взял
    clock,     \* часы: каждое время берётся новым
    up,        \* helper жив
    restarts,  \* сколько раз он уже ложился
    waiting,   \* пикер, чей вопрос на столе; 0 — никакого
    letGo,     \* время последнего снятия событием; 0 — не помнит
    inflight   \* времена событий, ещё не дошедших до helper

vars == <<term, turn, g, since, clock, up, restarts, waiting, letGo, inflight>>

Init ==
    /\ term = [p \in P |-> "none"]
    /\ turn = "working"
    /\ g = [p \in P |-> "none"]
    /\ since = [p \in P |-> 0]
    /\ clock = 1
    /\ up = TRUE
    /\ restarts = 0
    /\ waiting = 0
    /\ letGo = 0
    /\ inflight = {}

Max(a, b) == IF a >= b THEN a ELSE b

NoneLive == \A q \in P : term[q] # "live"

(***************************************************************************)
(* Сессия и владелец у терминала.                                          *)
(***************************************************************************)

(* Claude Code задаёт пикер p: следующий по счёту, когда прежний решён, и *)
(* запускает сторожа. Раннее время берётся тут же.                        *)
Show(p) ==
    /\ turn = "working"
    /\ term[p] = "none"
    /\ IF p = 1 THEN TRUE ELSE term[p - 1] # "none"
    /\ NoneLive
    /\ term' = [term EXCEPT ![p] = "live"]
    /\ IF Stamp = "early"
         THEN /\ g' = [g EXCEPT ![p] = "asking"]
              /\ since' = [since EXCEPT ![p] = clock]
              /\ clock' = clock + 1
         ELSE /\ g' = [g EXCEPT ![p] = "started"]
              /\ UNCHANGED <<since, clock>>
    /\ UNCHANGED <<turn, up, restarts, waiting, letGo, inflight>>

(* Владелец отвечает в терминале: событие PostToolUse со своим временем.  *)
TerminalAnswer(p) ==
    /\ term[p] = "live"
    /\ term' = [term EXCEPT ![p] = "terminal"]
    /\ inflight' = inflight \cup {clock}
    /\ clock' = clock + 1
    /\ UNCHANGED <<turn, g, since, up, restarts, waiting, letGo>>

(* Esc: пикер снят, хук тоже — процесс сторожа выходит. Событий нет.      *)
Esc(p) ==
    /\ term[p] = "live"
    /\ term' = [term EXCEPT ![p] = "esc"]
    /\ g' = [g EXCEPT ![p] = IF @ = "none" THEN @ ELSE "done"]
    /\ UNCHANGED <<turn, since, clock, up, restarts, waiting, letGo, inflight>>

(* Конец хода: событие Stop.                                               *)
EndTurn ==
    /\ turn = "working"
    /\ NoneLive
    /\ turn' = "ended"
    /\ inflight' = inflight \cup {clock}
    /\ clock' = clock + 1
    /\ UNCHANGED <<term, g, since, up, restarts, waiting, letGo>>

(***************************************************************************)
(* Сторож.                                                                 *)
(***************************************************************************)

(* Позднее время: процесс поднялся и прочёл вход.                          *)
GuardStamp(p) ==
    /\ g[p] = "started"
    /\ g' = [g EXCEPT ![p] = "asking"]
    /\ since' = [since EXCEPT ![p] = clock]
    /\ clock' = clock + 1
    /\ UNCHANGED <<term, turn, up, restarts, waiting, letGo, inflight>>

(* `ask_picker` дошёл до живого helper (`PickerDesk.ask`, под замком).    *)
(* Снятый событием после времени сторожа — сразу без ответа. Иначе вопрос *)
(* встаёт на стол, а прежний вопрос сессии уходит без ответа.             *)
GuardAsk(p) ==
    /\ up
    /\ g[p] = "asking"
    /\ IF letGo >= since[p]
         THEN /\ g' = [g EXCEPT ![p] = "nil"]
              /\ UNCHANGED waiting
         ELSE IF Order = "since" /\ waiting # 0 /\ since[waiting] > since[p]
           THEN /\ g' = [g EXCEPT ![p] = "nil"]
                /\ UNCHANGED waiting
           ELSE /\ waiting' = p
                /\ g' = [q \in P |->
                          IF q = p THEN "waiting"
                          ELSE IF q = waiting /\ g[q] = "waiting" THEN "nil"
                          ELSE g[q]]
    /\ UNCHANGED <<term, turn, since, clock, up, restarts, letGo, inflight>>

(* Ответ окна дошёл до сторожа: он печатает его Claude Code. Пикер ещё    *)
(* ждёт — ответ принят, и Claude Code шлёт PostToolUse; уже решён —       *)
(* пропущен.                                                               *)
GuardPrint(p) ==
    /\ g[p] = "answers"
    /\ g' = [g EXCEPT ![p] = "done"]
    /\ IF term[p] = "live"
         THEN /\ term' = [term EXCEPT ![p] = "window"]
              /\ inflight' = inflight \cup {clock}
              /\ clock' = clock + 1
         ELSE UNCHANGED <<term, inflight, clock>>
    /\ UNCHANGED <<turn, since, up, restarts, waiting, letGo>>

(* Отказ окна дошёл до сторожа: он печатает `deny` с `interrupt`. Пикер    *)
(* ещё ждёт — Claude Code снимает его и обрывает ход, событий не шлёт:     *)
(* ход за helper обрывает он сам (`cutTheTurn`), стол уже пуст. Уже        *)
(* решён — отказ пропущен.                                                 *)
GuardDeny(p) ==
    /\ g[p] = "declined"
    /\ g' = [g EXCEPT ![p] = "done"]
    /\ IF term[p] = "live"
         THEN /\ term' = [term EXCEPT ![p] = "declined"]
              /\ turn' = "ended"
         ELSE UNCHANGED <<term, turn>>
    /\ UNCHANGED <<since, clock, up, restarts, waiting, letGo, inflight>>

(* Ответа нет: сторож молчит и выходит, пикер остаётся терминалу.          *)
GuardSilent(p) ==
    /\ g[p] = "nil"
    /\ g' = [g EXCEPT ![p] = "done"]
    /\ UNCHANGED <<term, turn, since, clock, up, restarts, waiting, letGo, inflight>>

(***************************************************************************)
(* Helper и окно.                                                          *)
(***************************************************************************)

(* Владелец отвечает на карточку в окне (`answer_picker`).                 *)
WindowAnswer(p) ==
    /\ up
    /\ waiting = p
    /\ waiting' = 0
    /\ g' = [g EXCEPT ![p] = "answers"]
    /\ UNCHANGED <<term, turn, since, clock, up, restarts, letGo, inflight>>

(* Владелец жмёт Esc на карточке (`decline_picker`): стол отдаёт сторожу   *)
(* отказ, первый ответ выигрывает, как у `WindowAnswer`.                   *)
WindowDecline(p) ==
    /\ up
    /\ waiting = p
    /\ waiting' = 0
    /\ g' = [g EXCEPT ![p] = "declined"]
    /\ UNCHANGED <<term, turn, since, clock, up, restarts, letGo, inflight>>

(* Процесс сторожа, чей вопрос на столе, вышел (`PickerDesk.watch`).      *)
Watch(p) ==
    /\ up
    /\ waiting = p
    /\ g[p] = "done"
    /\ waiting' = 0
    /\ UNCHANGED <<term, turn, g, since, clock, up, restarts, letGo, inflight>>

(* Событие дошло (`PickerDesk.release`).                                   *)
Deliver(t) ==
    /\ up
    /\ t \in inflight
    /\ inflight' = inflight \ {t}
    /\ letGo' = Max(letGo, t)
    /\ IF waiting # 0 /\ since[waiting] <= t
         THEN /\ waiting' = 0
              /\ g' = [g EXCEPT ![waiting] = IF @ = "waiting" THEN "nil" ELSE @]
         ELSE UNCHANGED <<waiting, g>>
    /\ UNCHANGED <<term, turn, since, clock, up, restarts>>

(* Событие не застало helper: мост его не повторяет.                       *)
Lose(t) ==
    /\ ~up
    /\ t \in inflight
    /\ inflight' = inflight \ {t}
    /\ UNCHANGED <<term, turn, g, since, clock, up, restarts, waiting, letGo>>

(* Helper ложится: стол и память пропадают, сторожа, что ждали или        *)
(* ждали ответа, просят снова.                                             *)
Down ==
    /\ up
    /\ restarts < MaxRestarts
    /\ up' = FALSE
    /\ restarts' = restarts + 1
    /\ waiting' = 0
    /\ letGo' = 0
    /\ g' = [q \in P |-> IF g[q] \in {"waiting", "answers", "declined", "nil"} THEN "asking" ELSE g[q]]
    /\ UNCHANGED <<term, turn, since, clock, inflight>>

Up ==
    /\ ~up
    /\ up' = TRUE
    /\ UNCHANGED <<term, turn, g, since, clock, restarts, waiting, letGo, inflight>>

(* Время при запуске: шага взятия времени нет.                            *)
NextEarly ==
    \/ \E p \in P : Show(p)
    \/ \E p \in P : TerminalAnswer(p)
    \/ \E p \in P : Esc(p)
    \/ EndTurn
    \/ \E p \in P : GuardAsk(p)
    \/ \E p \in P : GuardPrint(p)
    \/ \E p \in P : GuardDeny(p)
    \/ \E p \in P : GuardSilent(p)
    \/ \E p \in P : WindowAnswer(p)
    \/ \E p \in P : WindowDecline(p)
    \/ \E p \in P : Watch(p)
    \/ \E t \in Times : Deliver(t)
    \/ \E t \in Times : Lose(t)
    \/ Down
    \/ Up

(* Время после запуска: сторож берёт его своим шагом.                     *)
NextLate ==
    \/ \E p \in P : Show(p)
    \/ \E p \in P : TerminalAnswer(p)
    \/ \E p \in P : Esc(p)
    \/ EndTurn
    \/ \E p \in P : GuardStamp(p)
    \/ \E p \in P : GuardAsk(p)
    \/ \E p \in P : GuardPrint(p)
    \/ \E p \in P : GuardDeny(p)
    \/ \E p \in P : GuardSilent(p)
    \/ \E p \in P : WindowAnswer(p)
    \/ \E p \in P : WindowDecline(p)
    \/ \E p \in P : Watch(p)
    \/ \E t \in Times : Deliver(t)
    \/ \E t \in Times : Lose(t)
    \/ Down
    \/ Up

SpecEarly == Init /\ [][NextEarly]_vars
SpecLate == Init /\ [][NextLate]_vars

(***************************************************************************)
(* Свойства.                                                               *)
(***************************************************************************)

TypeOK ==
    /\ term \in [P -> TermStates]
    /\ turn \in {"working", "ended"}
    /\ g \in [P -> GuardStates]
    /\ since \in [P -> Nat]
    /\ clock \in Nat
    /\ up \in BOOLEAN
    /\ restarts \in 0..MaxRestarts
    /\ waiting \in 0..N
    /\ letGo \in Nat
    /\ inflight \subseteq Nat

(* Шаги системы: сторожа и helper, без владельца и сессии.                *)
SystemStep ==
    \/ \E p \in P : GuardStamp(p) \/ GuardAsk(p) \/ GuardPrint(p)
                     \/ GuardDeny(p) \/ GuardSilent(p) \/ Watch(p)
    \/ \E t \in Times : Deliver(t)

(* Всё улеглось: helper жив, события дошли или пропали, и системе больше  *)
(* нечего сделать самой — дальше ход только за владельцем. Шаг, которого  *)
(* в системе нет, оставляет её в застывшем состоянии, и оно проверяется.  *)
Quiet ==
    /\ up
    /\ inflight = {}
    /\ ~ENABLED SystemStep

(* Карточка в окне стоит только у пикера, который ждёт в терминале: ответ *)
(* на неё Claude Code не пропустит. Проверяется без падений helper: его    *)
(* память о снятом пропадает с ним (мир lost).                             *)
NoStaleCard ==
    Quiet /\ restarts = 0 => (waiting = 0 \/ term[waiting] = "live")

(* То же и через падение helper.                                           *)
NoStaleCardEver ==
    Quiet => (waiting = 0 \/ term[waiting] = "live")

(* У пикера, который ждёт в терминале, в окне карточка.                    *)
NoMissingCard ==
    Quiet => \A p \in P : term[p] = "live" => waiting = p
=============================================================================
