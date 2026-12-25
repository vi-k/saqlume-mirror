------------------------------ MODULE Trace ------------------------------
(* Трассы для теста кода. TLC в режиме симуляции (-simulate) проходит      *)
(* случайные поведения модели, а trace.py сводит их в файл, который тест  *)
(* DeviceLeaseTraceTests проигрывает на настоящем DeviceLeaseBook.        *)
(*                                                                         *)
(* Шаги здесь — шаги LeaseBook, только каждый подписан: step говорит, что  *)
(* сделано и с чем, а live — кто жив в этом состоянии. Тест зовёт книгу    *)
(* с живостью состояния до шага и сверяет её с состоянием после.          *)
(*                                                                         *)
(* take_device сессии идёт двумя шагами (CallsInFlight): ask называет     *)
(* звонящего, land кладёт вызов на стол. У take, drop и land подписаны     *)
(* as — id, которым назван вызов (у land — при ask), и who — под каким id  *)
(* стол его берёт (Resolve, затем Own). У land ещё resolved — за кем стол  *)
(* держит as (Resolve), у всех трёх mates — другой id процесса до переноса *)
(* (Mates). Книга берёт за who, стол (DeviceLeaseDeskTraceTests) получает  *)
(* as, о другом id спрашивает mates, как код спрашивает реестр, и сам      *)
(* называет who.                                                           *)
(*                                                                         *)
(* Время модели здесь — минуты, чтобы сроки кода ложились на него целыми:  *)
(* goneGrace и handoverGrace — 5, claim — 10, defaultTerm — 240.           *)
EXTENDS LeaseBook

CONSTANTS A, B, C, a1, a2, a3, b1, b2, c1, d1, d2,
          TraceTerms,   \* какие сроки сессия просит у take
          TickWeight,   \* доля шага времени
          FailOdds      \* сбой записи — один шаг стола из стольких

VARIABLES step, live,
          up            \* сколько минут helper работает, не больше GoneGrace

TraceProcs   == {A, B, C}
TraceDevices == {d1, d2}
TraceIdsOf   == (A :> <<a1, a2, a3>>) @@ (B :> <<b1, b2>>) @@ (C :> <<c1>>)

LiveSet == {h \in Holders : IsLive(h)}

TraceInit ==
    /\ Init
    /\ step = [act |-> "init"]
    /\ live = LiveSet
    /\ up = GoneGrace

\* Первые GoneGrace минут после перезапуска стол пропавших не считает
\* (DeviceLeaseDesk.startedAt), а модель считает с первого шага: она
\* позволяет больше, чем код. Трассу проигрывает и стол, поэтому цикл в эти
\* минуты проходит, только когда считать некого: ждущих он ищет, а отсчётов
\* не начинает. До первого перезапуска helper работает давно.
CountsNobodyYet == up < GoneGrace => Noticed(Book, gone) = gone

\* TLC в симуляции берёт следующее состояние поровну из всех, и у take
\* с его параметрами их больше всего: время почти не шло бы. Поэтому
\* параметры шага случайны, а долю шага задаёт число копий k: шаг с весом
\* W даёт W следующих состояний, различных по step.k. Случайное значение
\* привязывает \E x \in Pick(S): RandomElement в LET тянется заново
\* на каждое обращение, и подпись называла бы не тот срок, что взял шаг.
Pick(S) == {RandomElement(S)}

\* Доля меньше одной копии: шаг доступен в одном состоянии из n. Без этого
\* руки владельца на двух телефонах обрывали бы каждый отсчёт пропавшего
\* раньше, чем пройдут его минуты.
Rare(n) == RandomElement(1..n) = 1

\* Телефоны, которые держит или ждёт какой-нибудь id процесса p: сессия
\* после /clear продолжает с тем, что у неё было, и только так в трассы
\* попадают заявка, которую продлевают при очереди, и вызов, который стол
\* берёт под другим id процесса (Own).
Mine(p) ==
    {d \in Devices : \E i \in 1..idx[p] :
        \/ lease[d] # None /\ lease[d].holder = IdsOf[p][i]
        \/ IdsOf[p][i] \in Waiters(queue[d])}

\* Подпись вызова, названного id h, о телефоне d.
Called(h, d) == [as |-> h, who |-> Own(h, d), mates |-> Mates(h), d |-> d]

TakeStep(k, p, d, term, joins) ==
    /\ SessionTake(p, d, term, joins)
    /\ step' = [act |-> "take", k |-> k, term |-> term, queue |-> joins] @@ Called(Cur(p), d)

DropStep(k, p, d) ==
    /\ SessionDrop(p, d)
    /\ step' = [act |-> "drop", k |-> k] @@ Called(Cur(p), d)

Acts ==
    \/ \E k \in 1..8 :
          \E p \in Pick(Procs), d \in Pick(Devices),
             term \in Pick(TraceTerms), joins \in Pick(BOOLEAN) :
              TakeStep(k, p, d, term, joins)
    \/ \E k \in 9..14 :
          \E p \in Pick(Procs) :
              /\ Mine(p) # {}
              /\ \E d \in Pick(Mine(p)),
                    term \in Pick(TraceTerms), joins \in Pick(BOOLEAN) :
                    TakeStep(k, p, d, term, joins)
    \/ \E k \in 1..3 :
          \E p \in Pick(Procs), d \in Pick(Devices) : DropStep(k, p, d)
    \* drop по телефону, который процесс держит или ждёт: только так в трассы
    \* попадает место, снятое самой сессией.
    \/ \E k \in 4..5 :
          \E p \in Pick(Procs) :
              /\ Mine(p) # {}
              /\ \E d \in Pick(Mine(p)) : DropStep(k, p, d)
    \/ \E k \in 1..2 :
          \E p \in Pick(Procs), d \in Pick(Devices) :
              SessionAsk(p, d) /\ step' = [act |-> "ask", k |-> k, who |-> Cur(p), d |-> d]
    \* Вызов в пути садится реже, чем начинается: так между ними успевают
    \* /clear и перенос, и вызов приходит под старым id.
    \/ \E p \in Procs :
          /\ call[p] # None
          /\ \E term \in Pick(TraceTerms), joins \in Pick(BOOLEAN) :
                /\ SessionLand(p, term, joins)
                /\ step' = [act |-> "land", k |-> 1, as |-> call[p].as,
                            resolved |-> Resolve(call[p].as), term |-> term, queue |-> joins]
                           @@ Called(Resolve(call[p].as), call[p].d)
    \/ Rare(4) /\ \E d \in Pick(Devices) :
          \/ OwnerTake(d) /\ step' = [act |-> "owner take", k |-> 1, d |-> d]
          \/ OwnerDrop(d) /\ step' = [act |-> "owner drop", k |-> 1, d |-> d]
          \/ OwnerSeize(d) /\ step' = [act |-> "seize", k |-> 1, d |-> d]
    \/ Rare(2) /\ \E d \in Pick(Devices), t \in Pick({"owner", "queue"}) :
              OwnerHandOver(d, t) /\ step' = [act |-> "hand over", k |-> 1, d |-> d, to |-> t]
    \/ \E k \in 1..3 : Timer /\ step' = [act |-> "timer", k |-> k]
    \/ \E k \in 1..4 : CountsNobodyYet /\ Notice /\ step' = [act |-> "notice", k |-> k]
    \/ \E k \in 1..TickWeight : Tick /\ step' = [act |-> "tick", k |-> k]
    \/ \E p \in Pick(Procs) : Die(p) /\ step' = [act |-> "die", k |-> 1, who |-> Cur(p)]
    \* Смерть между /clear и переносом: только так отсчёт пропавшего,
    \* начатый на старом id, переезжает на новый.
    \/ \E p \in Pick({m[1] : m \in moves}) :
          Die(p) /\ step' = [act |-> "die", k |-> 2, who |-> Cur(p)]
    \/ \E k \in 1..3 :
          \E p \in Pick(Procs) : Clear(p) /\ step' = [act |-> "clear", k |-> k, who |-> Cur(p)]
    \/ \E k \in 1..2 : \E m \in moves :
          /\ Rekey(m)
          /\ step' = [act |-> "rekey", k |-> k,
                      old |-> IdsOf[m[1]][m[2]], new |-> IdsOf[m[1]][m[2] + 1]]
    \/ Rare(3) /\ Restart /\ step' = [act |-> "restart", k |-> 1]
    \* Перезапуск при очереди в SQLite: сама она бывает редко, и без этого
    \* её почти никогда не поднимали бы.
    \/ /\ \E d \in Devices : places[d] # << >>
       /\ Restart /\ step' = [act |-> "restart", k |-> 2]

\* Шаги стола, которые пишут в SQLite: вызовы, таймер, цикл, перенос
\* и перезапуск.
Writing == {"take", "land", "drop", "owner take", "owner drop", "seize",
            "hand over", "timer", "notice", "rekey", "restart"}

\* Сбой записи (WritesMayFail) редок. Commit даёт по следующему состоянию
\* на каждый набор недошедших записей, и TLC выбирал бы сбой чаще, чем
\* запись: шаг стола, после которого SQLite отстал от книги, проходит
\* только в одном случае из FailOdds.
WrittenOrRare ==
    step'.act \in Writing /\ (store' # lease' \/ places' # queue') => Rare(FailOdds)

TraceNext ==
    /\ Acts
    /\ WrittenOrRare
    /\ live' = LiveSet'
    /\ up' = CASE step'.act = "restart" -> 0
              [] step'.act = "tick" -> Min(up + 1, GoneGrace)
              [] OTHER -> up

TraceSpec == TraceInit /\ [][TraceNext]_<<vars, step, live, up>>

\* live держится за IsLive: тест верит ему, а не пересказу живости.
LiveIsLiveSet == live = LiveSet
=============================================================================
