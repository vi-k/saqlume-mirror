----------------------------- MODULE NoticeBox -----------------------------
(***************************************************************************)
(* Записки helper сессии (LeaseNoticeBox): helper оставляет слова, сторож *)
(* моста хуков забирает их перед командой сессии, окно вынимает записку,  *)
(* которую само впечатает в консоль, и возвращает её, если консоль слов   *)
(* не взяла.                                                               *)
(*                                                                         *)
(* Источник: native/Sources/SaqlumeCore/Hooks/LeaseNoticeBox.swift (post,  *)
(*           take, withdraw), Hooks/DeviceGuard.swift (takeNotice),        *)
(*           Runtime/LiveHelperDaemon+DeviceLease.swift (tell,             *)
(*           takeLeaseNotice, startDeviceLeases: granted).                 *)
(*                                                                         *)
(* Абстракции:                                                             *)
(*  - сессия одна, её записки — Notices, каждую helper пишет однажды;      *)
(*  - пишут записки два потока helper: актор демона H (отъём, передача,    *)
(*    напоминания, трекер и вызовы окна) и актор стола аренды D (granted:  *)
(*    телефон перешёл ждущему). Вызов одного потока идёт целиком, потоки   *)
(*    между собой — как угодно;                                            *)
(*  - забирают сторожа Guards: каждый вызов Bash сессии, её субагентов     *)
(*    и параллельные вызовы — отдельный процесс моста;                     *)
(*  - файл не меняется на месте: запись .atomic пишет новый файл и         *)
(*    переименовывает его поверх, rename(2) атомарен. Поэтому чтение файла *)
(*    и переименование — один шаг модели, а прочитанное — снимок;          *)
(*  - пустой файл и его отсутствие для сторожа одно и то же;               *)
(*  - окно (Window) просит вынуть записку (takeLeaseNotice), его вызов     *)
(*    исполняет H. Вынутую записку окно печатает в консоль (Type), отдаёт  *)
(*    назад (Back: withdraw и post той же записки) или helper её больше    *)
(*    не пишет, аренда ушла дальше (Stale);                                *)
(*  - сторож, умерший между забором и печатью, не моделируется: забранная  *)
(*    и не напечатанная записка пропадает в обоих устройствах.             *)
(*                                                                         *)
(* Устройства (Design):                                                    *)
(*  - "single" — нынешнее: файл на сессию. post читает файл и пишет его    *)
(*    заново с новой запиской в конце; take переименовывает файл к себе;   *)
(*    withdraw переименовывает к себе, вынимает абзац и пишет остаток      *)
(*    тем же post;                                                         *)
(*  - "files" — файл на записку под своим именем. post пишет новый файл,   *)
(*    старых не читает; take читает каталог и переименовывает к себе       *)
(*    файлы сессии по одному; withdraw читает каталог и переименовывает    *)
(*    к себе файл с этими словами, остальных не трогает.                   *)
(***************************************************************************)
EXTENDS Naturals, Sequences, FiniteSets, TLC

CONSTANTS
    Notices,   \* слова, которые helper оставляет сессии
    H,         \* актор демона: пишет и исполняет вызовы окна
    D,         \* актор стола аренды: пишет записки о выданном телефоне
    Posters,   \* потоки helper, которые пишут: часть {H, D}
    Guards,    \* процессы моста хуков, забирающие записки
    Window,    \* окно вынимает и возвращает записки
    Design     \* "single" или "files"

ASSUME Posters \subseteq {H, D}
ASSUME Window => H \in Posters
ASSUME Design \in {"single", "files"}

\* Задание потока helper: написать слова (post) или вынуть записку
\* (withdraw); keep — вынутое отдаётся окну, иначе выбрасывается (back).
Post(ws) == [kind |-> "post", words |-> ws, keep |-> FALSE]
Withdraw(n, keep) == [kind |-> "withdraw", words |-> <<n>>, keep |-> keep]

Has(s, n) == \E i \in 1..Len(s) : s[i] = n
Count(s, n) == Cardinality({i \in 1..Len(s) : s[i] = n})
First(s, n) == CHOOSE i \in 1..Len(s) : s[i] = n /\ \A j \in 1..(i - 1) : s[j] # n
Remove1(s, n) ==
    IF Has(s, n)
    THEN SubSeq(s, 1, First(s, n) - 1) \o SubSeq(s, First(s, n) + 1, Len(s))
    ELSE s

VARIABLES
    box,      \* single: слова в файле сессии, <<>> — файла нет
    dir,      \* files: сколько файлов несут каждую записку
    jobs,     \* очередь заданий потока helper
    pc,       \* "idle"; "write" — post прочёл файл; "scan" — withdraw прочёл каталог
    earlier,  \* single: что прочёл post
    listed,   \* files: что нашёл withdraw, прочтя каталог
    tpc,      \* сторож: "idle" или "taking"
    tlist,    \* files: файлы, найденные сторожем и ещё не взятые
    tgot,     \* забранное сторожем и ещё не напечатанное
    posted,   \* записки, которые helper написал
    got,      \* сколько раз сессия прочла записку (сторож или консоль)
    dropped,  \* вынутые окном и устаревшие
    win,      \* окно: "idle", "asking", "holding"
    wn        \* записка, о которой просит окно

vars == <<box, dir, jobs, pc, earlier, listed, tpc, tlist, tgot, posted, got,
          dropped, win, wn>>

Jobs == [kind : {"post", "withdraw"}, words : Seq(Notices), keep : BOOLEAN]

TypeOK ==
    /\ box \in Seq(Notices)
    /\ dir \in [Notices -> Nat]
    /\ jobs \in [Posters -> Seq(Jobs)]
    /\ pc \in [Posters -> {"idle", "write", "scan"}]
    /\ earlier \in [Posters -> Seq(Notices)]
    /\ listed \in [Posters -> SUBSET Notices]
    /\ tpc \in [Guards -> {"idle", "taking"}]
    /\ tlist \in [Guards -> SUBSET Notices]
    /\ tgot \in [Guards -> Seq(Notices)]
    /\ posted \subseteq Notices
    /\ got \in [Notices -> Nat]
    /\ dropped \subseteq Notices
    /\ win \in {"idle", "asking", "holding"}
    /\ wn \in Notices

Init ==
    /\ box = <<>>
    /\ dir = [n \in Notices |-> 0]
    /\ jobs = [t \in Posters |-> <<>>]
    /\ pc = [t \in Posters |-> "idle"]
    /\ earlier = [t \in Posters |-> <<>>]
    /\ listed = [t \in Posters |-> {}]
    /\ tpc = [g \in Guards |-> "idle"]
    /\ tlist = [g \in Guards |-> {}]
    /\ tgot = [g \in Guards |-> <<>>]
    /\ posted = {}
    /\ got = [n \in Notices |-> 0]
    /\ dropped = {}
    /\ win = "idle"
    /\ wn = CHOOSE n \in Notices : TRUE

Idle(t) == pc[t] = "idle" /\ jobs[t] # <<>>
Job(t) == Head(jobs[t])

\* Конец withdraw: окно узнаёт, вынута ли записка.
Answer(t, found) ==
    IF Job(t).keep
    THEN win' = IF found THEN "holding" ELSE "idle"
    ELSE UNCHANGED win

----------------------------------------------------------------------------
(* Helper решает оставить записку (tell): задание в очередь потока.        *)

Tell(t, n) ==
    /\ n \notin posted
    /\ posted' = posted \cup {n}
    /\ jobs' = [jobs EXCEPT ![t] = Append(@, Post(<<n>>))]
    /\ UNCHANGED <<box, dir, pc, earlier, listed, tpc, tlist, tgot, got,
                   dropped, win, wn>>

----------------------------------------------------------------------------
(* "single": файл на сессию.                                               *)

\* post, первая половина: String(contentsOf:) файла сессии.
PostRead(t) ==
    /\ Idle(t) /\ Job(t).kind = "post"
    /\ earlier' = [earlier EXCEPT ![t] = box]
    /\ pc' = [pc EXCEPT ![t] = "write"]
    /\ UNCHANGED <<box, dir, jobs, listed, tpc, tlist, tgot, posted, got,
                   dropped, win, wn>>

\* post, вторая половина: прочитанное и новые слова — новым файлом поверх
\* того, что лежит сейчас.
PostWrite(t) ==
    /\ pc[t] = "write"
    /\ box' = earlier[t] \o Job(t).words
    /\ jobs' = [jobs EXCEPT ![t] = Tail(@)]
    /\ pc' = [pc EXCEPT ![t] = "idle"]
    /\ earlier' = [earlier EXCEPT ![t] = <<>>]
    /\ UNCHANGED <<dir, listed, tpc, tlist, tgot, posted, got, dropped, win, wn>>

\* withdraw: файл переименован к себе и прочтён, остаток уходит заданием
\* post впереди очереди: он пишется до ответа withdraw.
Grab(t) ==
    /\ Idle(t) /\ Job(t).kind = "withdraw"
    /\ LET n == Job(t).words[1]
           found == Has(box, n)
           rest == Remove1(box, n)
           more == IF rest = <<>> THEN <<>> ELSE <<Post(rest)>>
       IN IF box = <<>>
          THEN /\ jobs' = [jobs EXCEPT ![t] = Tail(@)]
               /\ Answer(t, FALSE)
               /\ UNCHANGED box
          ELSE /\ box' = <<>>
               /\ jobs' = [jobs EXCEPT ![t] = more \o Tail(@)]
               /\ Answer(t, found)
    /\ UNCHANGED <<dir, pc, earlier, listed, tpc, tlist, tgot, posted, got,
                   dropped, wn>>

\* take: файл переименован к себе и прочтён.
Take(g) ==
    /\ tpc[g] = "idle" /\ box # <<>>
    /\ tgot' = [tgot EXCEPT ![g] = box]
    /\ box' = <<>>
    /\ tpc' = [tpc EXCEPT ![g] = "taking"]
    /\ UNCHANGED <<dir, jobs, pc, earlier, listed, tlist, posted, got,
                   dropped, win, wn>>

----------------------------------------------------------------------------
(* "files": файл на записку.                                               *)

\* post: новый файл под новым именем, старые не читаются.
PostFile(t) ==
    /\ Idle(t) /\ Job(t).kind = "post"
    /\ Len(Job(t).words) = 1
    /\ dir' = [dir EXCEPT ![Job(t).words[1]] = @ + 1]
    /\ jobs' = [jobs EXCEPT ![t] = Tail(@)]
    /\ UNCHANGED <<box, pc, earlier, listed, tpc, tlist, tgot, posted, got,
                   dropped, win, wn>>

\* withdraw, первая половина: каталог прочтён.
WithdrawList(t) ==
    /\ Idle(t) /\ Job(t).kind = "withdraw"
    /\ listed' = [listed EXCEPT ![t] = {n \in Notices : dir[n] > 0}]
    /\ pc' = [pc EXCEPT ![t] = "scan"]
    /\ UNCHANGED <<box, dir, jobs, earlier, tpc, tlist, tgot, posted, got,
                   dropped, win, wn>>

\* withdraw, вторая половина: найденный файл с этими словами переименован
\* к себе; если его уже забрали, rename не удался и записки нет.
WithdrawTake(t) ==
    /\ pc[t] = "scan"
    /\ LET n == Job(t).words[1]
           found == n \in listed[t] /\ dir[n] > 0
       IN /\ dir' = IF found THEN [dir EXCEPT ![n] = @ - 1] ELSE dir
          /\ Answer(t, found)
    /\ jobs' = [jobs EXCEPT ![t] = Tail(@)]
    /\ pc' = [pc EXCEPT ![t] = "idle"]
    /\ listed' = [listed EXCEPT ![t] = {}]
    /\ UNCHANGED <<box, earlier, tpc, tlist, tgot, posted, got, dropped, wn>>

\* take, первая половина: каталог прочтён.
TakeList(g) ==
    /\ tpc[g] = "idle"
    /\ \E n \in Notices : dir[n] > 0
    /\ tlist' = [tlist EXCEPT ![g] = {n \in Notices : dir[n] > 0}]
    /\ tpc' = [tpc EXCEPT ![g] = "taking"]
    /\ UNCHANGED <<box, dir, jobs, pc, earlier, listed, tgot, posted, got,
                   dropped, win, wn>>

\* take: один найденный файл переименован к себе; если его забрал другой
\* сторож или окно, rename не удался.
TakeOne(g) ==
    /\ tpc[g] = "taking"
    /\ \E n \in tlist[g] :
        /\ tlist' = [tlist EXCEPT ![g] = @ \ {n}]
        /\ IF dir[n] > 0
           THEN /\ dir' = [dir EXCEPT ![n] = @ - 1]
                /\ tgot' = [tgot EXCEPT ![g] = Append(@, n)]
           ELSE UNCHANGED <<dir, tgot>>
    /\ UNCHANGED <<box, jobs, pc, earlier, listed, tpc, posted, got, dropped,
                   win, wn>>

----------------------------------------------------------------------------
(* Общее: печать сторожа и окно.                                           *)

\* Сторож печатает забранное агенту (additionalContext).
Hand(g) ==
    /\ tpc[g] = "taking"
    /\ Design = "files" => tlist[g] = {}
    /\ got' = [n \in Notices |-> got[n] + Count(tgot[g], n)]
    /\ tgot' = [tgot EXCEPT ![g] = <<>>]
    /\ tpc' = [tpc EXCEPT ![g] = "idle"]
    /\ UNCHANGED <<box, dir, jobs, pc, earlier, listed, tlist, posted,
                   dropped, win, wn>>

\* Окно просит вынуть записку: вызов исполнит H.
Ask(n) ==
    /\ Window /\ win = "idle" /\ n \in posted
    /\ win' = "asking"
    /\ wn' = n
    /\ jobs' = [jobs EXCEPT ![H] = Append(@, Withdraw(n, TRUE))]
    /\ UNCHANGED <<box, dir, pc, earlier, listed, tpc, tlist, tgot, posted,
                   got, dropped>>

\* Консоль взяла слова.
Type ==
    /\ win = "holding"
    /\ got' = [got EXCEPT ![wn] = @ + 1]
    /\ win' = "idle"
    /\ UNCHANGED <<box, dir, jobs, pc, earlier, listed, tpc, tlist, tgot,
                   posted, dropped, wn>>

\* Консоль слов не взяла: back — withdraw той же записки и post её.
Back ==
    /\ win = "holding"
    /\ jobs' = [jobs EXCEPT ![H] = @ \o <<Withdraw(wn, FALSE), Post(<<wn>>)>>]
    /\ win' = "idle"
    /\ UNCHANGED <<box, dir, pc, earlier, listed, tpc, tlist, tgot, posted,
                   got, dropped, wn>>

\* Консоль слов не взяла, но helper такой записки больше не пишет: аренда
\* ушла дальше, и слова устарели.
Stale ==
    /\ win = "holding"
    /\ dropped' = dropped \cup {wn}
    /\ win' = "idle"
    /\ UNCHANGED <<box, dir, jobs, pc, earlier, listed, tpc, tlist, tgot,
                   posted, got, wn>>

----------------------------------------------------------------------------

NextSingle ==
    \/ \E t \in Posters, n \in Notices : Tell(t, n)
    \/ \E t \in Posters : PostRead(t)
    \/ \E t \in Posters : PostWrite(t)
    \/ \E t \in Posters : Grab(t)
    \/ \E g \in Guards : Take(g)
    \/ \E g \in Guards : Hand(g)
    \/ \E n \in Notices : Ask(n)
    \/ Type
    \/ Back
    \/ Stale

NextFiles ==
    \/ \E t \in Posters, n \in Notices : Tell(t, n)
    \/ \E t \in Posters : PostFile(t)
    \/ \E t \in Posters : WithdrawList(t)
    \/ \E t \in Posters : WithdrawTake(t)
    \/ \E g \in Guards : TakeList(g)
    \/ \E g \in Guards : TakeOne(g)
    \/ \E g \in Guards : Hand(g)
    \/ \E n \in Notices : Ask(n)
    \/ Type
    \/ Back
    \/ Stale

SpecSingle == Init /\ [][NextSingle]_vars
SpecFiles == Init /\ [][NextFiles]_vars

----------------------------------------------------------------------------
(* Свойства.                                                               *)

\* Сколько раз записка лежит в ящике.
InBox(n) == IF Design = "single" THEN Count(box, n) ELSE dir[n]

\* Все дела кончены: ни заданий, ни сторожа с забранным, ни ждущего окна.
Quiet ==
    /\ \A t \in Posters : jobs[t] = <<>> /\ pc[t] = "idle"
    /\ \A g \in Guards : tpc[g] = "idle"
    /\ win = "idle"

\* Ни одну записку сессия не прочла дважды.
NoDoubleDelivery == \A n \in Notices : got[n] <= 1

\* Когда всё кончено, каждая написанная записка ровно в одном месте:
\* прочтена, ждёт в ящике или устарела у окна. Меньше — пропала, больше —
\* придёт ещё раз.
ExactlyOnce ==
    Quiet =>
        \A n \in posted :
            got[n] + InBox(n) + (IF n \in dropped THEN 1 ELSE 0) = 1
=============================================================================
