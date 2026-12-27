@testable import SaqlumeCore
import XCTest

extension TrackerWorkflowStandard38 {
    /// Version 38 as the standard of today has it: the release's Changes
    /// name add and checking a task's releases before the release is handed
    /// over (version 40, task 420, review 1, finding 8); Design, Plan and Build
    /// first do what the accepted documents named for their acceptance, and an
    /// answer to a gate's question takes the hand-over back by itself (version
    /// 41, task 436); the epic's Plan and Work and the task's Verify check
    /// tasks as a group, by one run (version 42, task 585). All else as 38, its
    /// version line too.
    static func asToday(_ language: AppLanguage.Resolved) -> String {
        let changes: [(old: String, new: String)] = switch language {
        case .en: [
            (
                "out too, the first \"continue\" gives half an hour, the second the round.",
                "out too, the first \"continue\" gives more time, the second the round."),
            (
                #"""
                Gather what goes into the release: describe_tracker gives its tasks. Make
                sure each of them is done and sum up the changes for users. If the project's
                rules split releases, by package or by date, sort the tasks yourself: add a
                missing release with add_release, move a task with move_task {task, release}.
                A task whose change ships in several packages goes into the release of each,
                never into two releases of one package; the changes of a package say its part
                of it. The owner accepts the composition that ships at the gate.
                """#,
                #"""
                Gather what goes into the release: describe_tracker gives its tasks. Make
                sure each of them is done and sum up the changes for users. If the project's
                rules split releases, by package or by date, sort the tasks yourself: add a
                missing release with add_release, move a task with move_task {task, release},
                and put it into one more beside its releases with
                move_task {task, release, add: true}. A task whose change ships in several
                packages goes into the release of each, never into two releases of one
                package; the changes of a package say its part of it. Before you hand the
                release over, check the releases of each of its tasks. The owner accepts the
                composition that ships at the gate.
                """#),
            (
                #"""
                Work out how to do it: the approach, what it touches, the options and why
                this one. A check of the design the project's rules ask for is the review
                below. Put the design into the task with put_file: it is for agents. The
                stage ends with a design the owner approved. When there is nothing to
                design: in interactive mode enter the stage, propose to the owner to skip it
                with ask_owner, optional, the reason and the judge's verdict, and hand over;
                in auto skip the stage and give the reason.
                """#,
                #"""
                First do what the accepted requirements named to do the moment they were
                accepted: a request to the owner, some preparation. Work out how to do it: the
                approach, what it touches, the options and why this one. A check of the design
                the project's rules ask for is the review below. Put the design into the task
                with put_file: it is for agents. The stage ends with a design the owner
                approved. When there is nothing to design: in interactive mode enter the stage,
                propose to the owner to skip it with ask_owner, optional, the reason and the
                judge's verdict, and hand over; in auto skip the stage and give the reason.
                """#),
            (
                #"""
                  until each is answered. Wait for the last answer, then put them all in;
                  take the hand-over back (set_stage to this stage) only when an answer
                  changes what you handed over;
                """#,
                #"""
                  until each is answered. Wait for the last answer, then put them all in
                  and hand the stage over again: an answer takes the hand-over back by
                  itself;
                """#),
            (
                #"""
                Break the work into small steps and say how each one will be checked. Put
                the plan into the task with put_file. When the work is a single step, skip
                the stage and give the reason.
                """#,
                #"""
                First do what the accepted documents named to do the moment they were accepted
                and that is not done yet. The plan's first step is those actions, with a check
                that they were done. Break the work into small steps and say how each one will
                be checked. Put the plan into the task with put_file. When the work is a single
                step, skip the stage and give the reason.
                """#),
            (
                #"""
                Do the work by the plan and by the project's rules: code, tests,
                documentation. The stage ends with the change made and working, and the tests
                of what changed green. Here cover with tests how it behaves; what the owner
                will look at on the trial and may ask to redo (the look, the layout, the
                texts) gets its tests at the end of the trial. The project's full checks are
                not run here: they come last, after the trial and the review. After fixing failed tests, run
                those tests by name; run all the tests of what changed once, when they are
                green.
                """#,
                #"""
                Do the work by the plan and by the project's rules: code, tests, documentation.
                When the plan was skipped, begin with what the accepted documents named to do
                the moment they were accepted and that is not done yet, and check it was done.
                The stage ends with the change made and working, and the tests of what changed
                green. Here cover with tests how it behaves; what the owner will look at on the
                trial and may ask to redo (the look, the layout, the texts) gets its tests at
                the end of the trial. The project's full checks are not run here: they come
                last, after the trial and the review. After fixing failed tests, run those
                tests by name; run all the tests of what changed once, when they are green.
                """#),
            (
                #"""
                Name the failures not yours at Acceptance.
                """#,
                #"""
                Name the failures not yours at Acceptance.

                Tasks of one epic, or of one session, are checked as a group, by one run,
                unless the project's rules say otherwise. An epic's plan names its groups; a
                session with several tasks and no epic makes them itself, three to five tasks
                as a rule, those that change the same thing or depend on each other in one
                group, and says so in their feeds. A task here before the others waits for
                its group on this stage, the tests of what it changed green and its review
                passed: no full run for it alone, carry the others on. The run goes where the
                work of the whole group is together: on a shared branch, or on the main one
                when the work is already there. A group does not wait for a task that is
                stuck, such as one waiting for the owner: that one goes into the next group. Checked by itself is a task that is urgent, one that is risky (it
                changes how data is stored or fixes a loss of it), and one the owner asks to
                check so.

                When the group's run fails, repeat what failed once: a failure may be
                chance, and then name it in what you write of the run. Failed again, hold it
                against the main branch as above, or, when the group's work is already in it,
                against the main branch before the group. Green there, find the task that
                brought it, beginning with the one whose changes lie nearest; when each is
                green by itself, they break each other: put them together one at a time. Fix
                it in that task: a critical or important defect takes it alone back to
                Review. After the fix repeat what failed and what the fix touches, not the
                whole run, unless the project's rules say otherwise. What cannot be fixed
                soon leaves the group: take the task's work out, repeat without it what
                failed and the checks of the tasks that depended on it, and the others go on.
                Write into the feed of each task of the group what was run, together with
                which tasks, and what was found in it.
                """#),
            (
                #"""
                what can go in parallel and where the owner's word is needed. Post the plan
                into the epic's feed or put it in with put_file. The stage ends with a plan
                the owner approved.
                """#,
                #"""
                what can go in parallel and where the owner's word is needed. Sort the tasks
                into groups for the full check, three to five in each as a rule, a small epic
                whole: a group is checked by one run, as the task's Verify says. Tasks that
                change the same thing or depend on each other go into one group; urgent and
                risky ones are checked by themselves. Post the plan into the epic's feed or
                put it in with put_file. The stage ends with a plan the owner approved.
                """#),
            (
                #"""
                Carry the tasks through by the plan; each goes through its own stages. Keep
                the epic's feed up to date: what is done, what comes next, what is in the
                way. Whatever you offer the owner with offer_task a fresh judge judges
                first, and the offer carries the judge's verdict and recommendation.
                """#,
                #"""
                Carry the tasks through by the plan; each goes through its own stages. The
                full check of a group is yours to run, once, when its tasks have come to
                Verify. Keep the epic's feed up to date: what is done, what comes next, what
                is in the way. Whatever you offer the owner with offer_task a fresh judge
                judges first, and the offer carries the judge's verdict and recommendation.
                """#),
        ]
        case .ru: [
            (
                "первое «продолжай» даёт полчаса, второе —", "первое «продолжай» даёт время, второе —"),
            (
                #"""
                Собери, что входит в выпуск: его задачи отдаёт describe_tracker. Убедись,
                что каждая сделана, и сведи изменения в список для пользователей. Если
                правила проекта делят выпуски — по пакетам, по срокам, — разложи задачи сама:
                недостающий выпуск заведи add_release, задачу перенеси
                move_task {task, release}. Задачу, правка которой выходит в нескольких
                пакетах, положи в выпуск каждого из них, но не в два выпуска одного пакета;
                в изменениях пакета напиши её часть для него. Состав, который выйдет, владелец
                примет на воротах.
                """#,
                #"""
                Собери, что входит в выпуск: его задачи отдаёт describe_tracker. Убедись,
                что каждая сделана, и сведи изменения в список для пользователей. Если
                правила проекта делят выпуски — по пакетам, по срокам, — разложи задачи сама:
                недостающий выпуск заведи add_release, задачу перенеси
                move_task {task, release}, а в ещё один выпуск рядом с её выпусками положи
                move_task {task, release, add: true}. Задачу, правка которой выходит
                в нескольких пакетах, положи в выпуск каждого из них, но не в два выпуска
                одного пакета; в изменениях пакета напиши её часть для него. Перед сдачей
                проверь выпуски каждой задачи. Состав, который выйдет, владелец примет
                на воротах.
                """#),
            (
                #"""
                Продумай, как это сделать: подход, что он затрагивает, какие были варианты
                и почему выбран этот. Проверка проектного решения, которой просят правила
                проекта, — это ревью ниже. Положи проектное решение в задачу через
                put_file: оно для агентов. Итог этапа — проектное решение, одобренное
                владельцем. Если проектировать нечего: в интерактивном режиме войди на этап,
                предложи владельцу пропустить его через ask_owner с optional, причиной
                и вердиктом судьи, и сдай; в авто пропусти этап и назови причину.
                """#,
                #"""
                Сначала сделай действия, которые принятые требования назначили на миг своего
                принятия: просьбу владельцу, подготовку. Продумай, как это сделать: подход, что
                он затрагивает, какие были варианты и почему выбран этот. Проверка проектного
                решения, которой просят правила проекта, — это ревью ниже. Положи проектное
                решение в задачу через put_file: оно для агентов. Итог этапа — проектное
                решение, одобренное владельцем. Если проектировать нечего: в интерактивном
                режиме войди на этап, предложи владельцу пропустить его через ask_owner
                с optional, причиной и вердиктом судьи, и сдай; в авто пропусти этап и назови
                причину.
                """#),
            (
                #"""
                  на все, не может. Дождись последнего ответа и внеси все разом; сдачу
                  отзывай (set_stage на этот же этап), только если ответ меняет сданное;
                """#,
                #"""
                  на все, не может. Дождись последнего ответа, внеси все разом и сдай этап
                  снова: ответ сам снимает сдачу;
                """#),
            (
                #"""
                Разбей работу на небольшие шаги и для каждого скажи, как его проверить.
                Положи план в задачу через put_file. Если работа в один шаг, пропусти этап
                и назови причину.
                """#,
                #"""
                Сначала сделай ещё не сделанные действия, которые принятые документы назначили
                на миг своего принятия. Первый шаг плана — эти действия с проверкой, что они
                сделаны. Разбей работу на небольшие шаги и для каждого скажи, как его
                проверить. Положи план в задачу через put_file. Если работа в один шаг,
                пропусти этап и назови причину.
                """#),
            (
                #"""
                Сделай работу по плану и по правилам проекта: код, тесты, документацию.
                Итог этапа — изменение сделано и работает, тесты изменённого зелёные.
                Здесь покрой тестами поведение; то, что владелец будет смотреть на пробе
                и может попросить переделать (вид, расположение, тексты), покрывай тестами
                в конце пробы. Полные проверки проекта здесь не гоняют: они идут
                последними, после пробы и ревью. Упавшие тесты после правки гоняй поимённо; все тесты
                изменённого — один раз, когда они зелёные.
                """#,
                #"""
                Сделай работу по плану и по правилам проекта: код, тесты, документацию. Если
                план пропущен, начни с ещё не сделанных действий, которые принятые документы
                назначили на миг своего принятия, и проверь, что они сделаны. Итог этапа —
                изменение сделано и работает, тесты изменённого зелёные. Здесь покрой тестами
                поведение; то, что владелец будет смотреть на пробе и может попросить
                переделать (вид, расположение, тексты), покрывай тестами в конце пробы. Полные
                проверки проекта здесь не гоняют: они идут последними, после пробы и ревью.
                Упавшие тесты после правки гоняй поимённо; все тесты изменённого — один раз,
                когда они зелёные.
                """#),
            (
                #"""
                Чужие
                падения назови на Приёмке.
                """#,
                #"""
                Чужие
                падения назови на Приёмке.

                Задачи одного эпика или одной сессии проверяют группой, одним прогоном, если
                правила проекта не велят иного. Группы эпика называет его план; сессия
                с несколькими задачами без эпика составляет их сама, обычно по три–пять
                задач, а те, что правят одно и то же или зависят друг от друга, держит
                в одной группе, и пишет об этом в их ленты. Задача, которая пришла сюда
                раньше других, ждёт свою группу на этом этапе: тесты изменённого у неё
                зелёные, ревью пройдено. Полный прогон ради неё одной не гоняй, веди
                остальные. Прогон идёт там, где собрана работа всей группы: на общей ветке или
                на основной, если работа уже в ней. Группа не ждёт задачу, которая встала,
                например ждёт владельца: та идёт в следующую группу. Отдельно проверяют
                задачу срочную, рискованную (меняет хранение данных или чинит их потерю)
                и ту, о которой так просит владелец.

                Упал прогон группы — повтори упавшее один раз: сбой бывает случайным, и тогда
                назови его в записи о прогоне. Упало снова — сверь с основной веткой, как
                сказано выше, а если работа группы уже в ней — с основной веткой до группы.
                Там зелено — найди виновную задачу, начиная с той, чьи правки ближе; если
                по отдельности все зелёные, задачи мешают друг другу: собирай их по одной.
                Чини в виновной задаче: критичный или важный дефект возвращает на «Ревью»
                только её. После правки повтори упавшее и то, что правка задела, а не весь
                прогон, если правила проекта не велят иного. Что быстро не чинится, уходит
                из группы: вынь работу этой задачи, повтори без неё упавшее и проверки
                задач, которые от неё зависели, и остальные идут дальше. В ленту каждой
                задачи группы напиши, что прогнали, вместе с какими задачами и что нашли
                в ней.
                """#),
            (
                #"""
                можно делать параллельно и где нужно слово владельца. Напиши план в ленту
                эпика или положи его через put_file. Итог этапа — план, одобренный
                владельцем.
                """#,
                #"""
                можно делать параллельно и где нужно слово владельца. Раздели задачи
                на группы для полной проверки, обычно по три–пять, маленький эпик — целиком:
                группу проверяет один прогон, как сказано на «Проверке» задачи. Задачи,
                которые правят одно и то же или зависят друг от друга, держи в одной группе;
                срочные и рискованные проверяют отдельно. Напиши план в ленту эпика или
                положи его через put_file. Итог этапа — план, одобренный владельцем.
                """#),
            (
                #"""
                Веди задачи по плану; каждая проходит свои этапы. Держи ленту эпика
                в курсе
                """#,
                #"""
                Веди задачи по плану; каждая проходит свои этапы. Полную проверку группы
                гоняешь ты, один раз, когда её задачи дошли до «Проверки». Держи ленту эпика
                в курсе
                """#),
        ]
        }
        var text = text(language)
        for change in changes {
            XCTAssertEqual(text.components(separatedBy: change.old).count, 2, "\(language): 38 changed")
            text = text.replacingOccurrences(of: change.old, with: change.new)
        }
        return text
    }
}
