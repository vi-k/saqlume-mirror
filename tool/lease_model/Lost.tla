--------------------------------- MODULE Lost --------------------------------
(* Мир MC для прогонов принятых потерь: тот же мир, перезапуск помечен.     *)
EXTENDS MC

\* Прогоны принятых потерь (lost_*.cfg): сбой записи и перезапуск до
\* следующей записи. Шаг, который ничем не отличается от перезапуска, TLC
\* назвал бы своим именем, и контрпример читался бы как take или drop.
\* Поэтому перезапуск здесь помечен: restarted истинно только после шага
\* Restart.
VARIABLE restarted

LostInit == Init /\ restarted = FALSE

\* Шаг модели в контрпримере зовётся Working: TLC делит на действия только
\* дизъюнкции, а Next здесь стоит под конъюнкцией. Какой это шаг, видно
\* по состояниям.
Restarting == Restart /\ restarted' = TRUE
Working == Next /\ restarted' = FALSE

LostNext == Restarting \/ Working

LostSpec == LostInit /\ [][LostNext]_<<vars, restarted>>

LostDrop == [][restarted' => GivesNothingBack]_<<vars, restarted>>
LostTake == [][restarted' => LosesNothing]_<<vars, restarted>>
=============================================================================
