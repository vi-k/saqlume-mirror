@testable import SaqlumeCore
import XCTest

extension TrackerWorkflowStandard38 {
    /// Version 38 as the standard of today has it: the release's Changes
    /// name add and checking a task's releases before the release is handed
    /// over (version 40, task 420, review 1, finding 8); Design, Plan and Build
    /// first do what the accepted documents named for their acceptance, and an
    /// answer to a gate's question takes the hand-over back by itself (version
    /// 41, task 436); the epic's Plan and Work and the task's Verify check
    /// tasks as a group, by one run (version 42, task 585); the sheet of a design
    /// is a page with the mockup on it (version 43, task 605); a section for a
    /// session without a task at the end (version 44, task 612); a session defers
    /// a task and puts it back as the owner's setting lets it (version 45, task
    /// 665); Requirements and Design propose a new title when the task has come to
    /// mean something else (version 46, task 669); a session lifts a wait as it
    /// defers (version 47, task 668). All else as 38, its version line too.
    static func asToday(_ language: AppLanguage.Resolved) -> String {
        let changes: [(old: String, new: String)] = switch language {
        case .en: [
            (
                #"""
                A deferred task the owner puts back into the plan, or you do on their order
                typed into your console since it was deferred: set_task open with quote,
                their line of the task's number and words of putting back alone ("#178
                back into the plan"). Do not put one back on your own reading of their
                words; for other words ask them to press Into the plan.
                """#,
                #"""
                You may defer a task nobody should take up now, put a deferred one back into
                the plan, and lift a task's wait on others, as the owner's setting lets you:
                deferring in the answers of take_task and describe_tracker says what set_task
                asks for it, your reason or the owner's words. What the owner says of a task
                goes before your own decision. Do not defer what you are stuck on: for that
                call the owner. Lift a wait when there is nothing left to wait for, not to
                get round a task the work cannot do without, and one the owner asked for only
                on their word. Tell the owner which task you deferred, put back or let wait
                no more, and why.
                """#),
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
            (
                #"""
                At the gate put a sheet for the owner into the task with put_file, as a
                picture. It does not retell the design but shows what to choose and where a
                mistake may be, top to bottom:
                """#,
                #"""
                At the gate put a sheet for the owner into the task with put_file: an HTML
                page. It is one `.html` file: its styles inside, its pictures embedded as
                `data:` addresses, nothing from the net; it reads in the light and the dark
                theme. Put it as a file, by path: text takes 1 MB at most. Make the sheet a
                picture only when the project's rules or the owner ask for one. The sheet does
                not retell the design but shows what to choose and where a mistake may be, top
                to bottom:
                """#),
            (
                #"""
                Draw the sheet with what the project has: a stand, HTML shot by a browser,
                Graphviz, Mermaid. The feed shows PNG, JPEG, GIF and WebP as pictures. When
                the project's rules or the owner ask for text graphics, print the steps in
                the console too: they do not go on the sheet. In auto still put the sheet
                into the task and follow the judge's advice; ask with ask_owner only a
                choice you can neither make yourself nor undo. A third round of review, in
                auto too, only on the owner's word.
                """#,
                #"""
                Lay out words, tables and simple diagrams on the page itself; draw its
                pictures with what the project has: a stand, a test, Graphviz, Mermaid. The
                feed shows a page as a link to it, and PNG, JPEG, GIF and WebP as pictures.
                When the project's rules or the owner ask for text graphics, print the steps
                in the console too: they do not go on the sheet. In auto still put the sheet
                into the task and follow the judge's advice; ask with ask_owner only a choice
                you can neither make yourself nor undo. A third round of review, in auto too,
                only on the owner's word.
                """#),
            (
                #"""
                this stage, and its design carries a mockup: a picture put into the task with
                put_file. Draw it as close to the real thing as the project allows: with the
                project's own components when it can draw them into a picture (a stand, a
                test), otherwise in HTML or as a drawing. The mockup shows, each with a
                """#,
                #"""
                this stage, and its design carries a mockup, which stands on the sheet. Draw
                it as close to the real thing as the project allows: with the project's own
                components when it can draw them into a picture (a stand, a test), otherwise
                laid out on the page itself or as a drawing. The mockup shows, each with a
                """#),
            (
                #"""
                way the mockup was drawn when the project can, and put a sheet
                "mockup | made" into the task with put_file. Name each difference in
                substance (what is there, where, its text, how it behaves), not in how the
                mockup was drawn, or say there are none.
                """#,
                #"""
                way the mockup was drawn when the project can, and put a sheet
                "mockup | made" into the task with put_file, as a picture. Take the mockup
                from the sheet: a picture embedded in the page out of it, what is laid out on
                the page shot by a browser. Name each difference in substance (what is there,
                where, its text, how it behaves), not in how the mockup was drawn, or say
                there are none.
                """#),
            (
                #"""
                takes it once the owner accepts.
                """#,
                #"""
                takes it once the owner accepts.
                When the task has come to mean something else, propose a new title with
                set_title.
                """#),
            (
                #"""
                judge's verdict, and hand over; in auto skip the stage and give the reason.

                Before the gate, have the design reviewed.
                """#,
                #"""
                judge's verdict, and hand over; in auto skip the stage and give the reason.
                When the task has come to mean something else, propose a new title with
                set_title.

                Before the gate, have the design reviewed.
                """#),
        ]
        case .ru: [
            (
                #"""
                Отложенную задачу возвращает в план владелец или ты по его распоряжению,
                набранному в твоей консоли после откладывания: set_task open с quote — его
                строкой из одних номеров задач и слов возврата («#178 верни в план»).
                По своему толкованию его слов задачу в план не возвращай; на другие слова
                попроси его нажать «В план».
                """#,
                #"""
                Задачу, за которую сейчас не стоит браться никому, можно отложить,
                отложенную — вернуть в план, а с ждущей — снять ожидание других задач, так,
                как разрешает настройка владельца: deferring в ответах take_task
                и describe_tracker говорит, что для этого нужно в set_task, твоя причина или
                слова владельца. Сказанное владельцем о задаче сильнее твоего решения.
                Не откладывай то, на чём застрял: для этого есть зов владельца. Ожидание
                снимай, когда ждать больше нечего, а не чтобы обойти задачу, без которой
                работе не обойтись; велел ждать владелец — только по его слову. Скажи
                владельцу, какую задачу ты отложил, вернул или избавил от ожидания и почему.
                """#),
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
            (
                #"""
                Владельцу на воротах положи лист — картинку через put_file. Он
                не пересказывает проектное решение, а показывает, что выбрать и где может
                быть ошибка, сверху вниз:
                """#,
                #"""
                Владельцу на воротах положи через put_file лист — страницу HTML. Это один файл
                `.html`: стили внутри, картинки вшиты адресами `data:`, из сети ничего;
                читается в светлой и тёмной теме. Клади его файлом, через path: у text предел
                1 МБ. Картинкой лист делай, только если её просят правила проекта или
                владелец. Лист не пересказывает проектное решение, а показывает, что выбрать
                и где может быть ошибка, сверху вниз:
                """#),
            (
                #"""
                Рисуй лист тем, что есть у проекта: стенд, HTML, снятый браузером,
                Graphviz, Mermaid. Лента показывает картинкой PNG, JPEG, GIF и WebP. Если
                правила проекта или владелец просят псевдографику, шаги напечатай ещё
                и в консоли: на лист она не идёт. В авто лист всё равно положи в задачу
                и иди по совету судьи; через ask_owner спроси только выбор, который
                не можешь ни сделать сам, ни отменить. Третий круг ревью и в авто — только
                по слову владельца.
                """#,
                #"""
                Слова, таблицы и простые схемы верстай на самой странице, картинки для неё
                рисуй тем, что есть у проекта: стенд, тест, Graphviz, Mermaid. Запись
                о странице лента показывает ссылкой, PNG, JPEG, GIF и WebP — картинкой. Если
                правила проекта или владелец просят псевдографику, шаги напечатай ещё
                и в консоли: на лист она не идёт. В авто лист всё равно положи в задачу и иди
                по совету судьи; через ask_owner спроси только выбор, который не можешь
                ни сделать сам, ни отменить. Третий круг ревью и в авто — только по слову
                владельца.
                """#),
            (
                #"""
                этап не пропускает, и её проектное решение несёт макет: картинку, положенную
                в задачу через put_file. Рисуй макет как можно ближе к настоящему: компонентами
                самого проекта, если он умеет рисовать их в картинку (стенд, тест), иначе HTML
                или рисунком. На макете
                """#,
                #"""
                этап не пропускает, и её проектное решение несёт макет: он стоит на листе.
                Рисуй макет как можно ближе к настоящему: компонентами самого проекта, если он
                умеет рисовать их в картинку (стенд, тест), иначе вёрсткой на самой странице
                или рисунком. На макете
                """#),
            (
                #"""
                рисовал макет, если проект так умеет, и положи через put_file лист
                «макет | сделано». Назови каждое расхождение по сути (что есть, где стоит,
                какой текст, как ведёт себя), а не по способу рисования, или скажи, что
                их нет.
                """#,
                #"""
                рисовал макет, если проект так умеет, и положи через put_file картинкой лист
                «макет | сделано». Макет возьми с листа: картинку, вшитую в страницу, достань
                из неё, свёрстанное на странице сними браузером. Назови каждое
                расхождение по сути (что есть, где стоит, какой текст, как ведёт себя), а не
                по способу рисования, или скажи, что их нет.
                """#),
            (
                #"""
                возьмёт задание ревьюеру.
                """#,
                #"""
                возьмёт задание ревьюеру.
                Смысл задачи изменился — предложи новое название через set_title.
                """#),
            (
                #"""
                причину.

                До ворот отдай проектное решение на ревью.
                """#,
                #"""
                причину.
                Смысл задачи изменился — предложи новое название через set_title.

                До ворот отдай проектное решение на ревью.
                """#),
        ]
        }
        var text = text(language)
        for change in changes {
            XCTAssertEqual(text.components(separatedBy: change.old).count, 2, "\(language): 38 changed")
            text = text.replacingOccurrences(of: change.old, with: change.new)
        }
        return text + "\n\n" + noTask(language)
    }

    /// What a session without a task is told (version 44, task 612).
    private static func noTask(_ language: AppLanguage.Resolved) -> String {
        switch language {
        case .en:
            #"""
            # Without a task
            If the owner asks for a change to the project, offer to run it as a task
            before your first edit. Look for one in the tracker (describe_tracker: open
            and deferred): found, offer to take it; not found, to add one. Ask and end
            the turn with no file changed; looking into it is fine. Give the
            answers in suggestions in the owner's manner, their words, their capitals or
            none: add a task; take #N; for a deferred one only "#N back into the plan"; do
            it without a task. No judge is needed.

            Do a trifle at once, unasked: a typo, a word of text, a comment. What changes
            behaviour or looks is no trifle, even one line; if it turns out to be more,
            stop and offer a task.

            Offer none for questions and talk. If the owner told you to add or take one,
            do not ask again. If they agree to add one: add_task and take_task; to take one:
            take_task; to put one back: set_task open with reason and quote, then
            take_task. Then go by its stages. If they decline, do it without a task and do
            not ask about this work again; about other work, ask.
            """#
        case .ru:
            #"""
            # Без задачи
            Если владелец просит изменить проект, до первой правки предложи ему вести это
            задачей. Поищи в трекере (describe_tracker: открытые и отложенные): нашёл —
            предложи взять, не нашёл — завести. Спроси и кончи ход, файлов не меняя;
            читать и разбираться можно. Ответы дай в suggestions в манере владельца,
            его словами, с прописной или со строчной: завести задачу; взять #N; отложенную —
            только «#N верни в план»; делать без задачи. Судья не нужен.

            Пустяк делай сразу, не спрашивая: опечатку, слово в тексте, комментарий. Что
            меняет поведение или вид, не пустяк, даже одна строка; оказалось больше —
            остановись и предложи задачу.

            На вопросы и разговор задачу не предлагай. Владелец сам велел завести или
            взять — не переспрашивай. Согласился завести — add_task и take_task;
            взять — take_task; вернуть — set_task open с reason и quote, потом
            take_task. Дальше по этапам. Отказался — делай без задачи и об этой
            работе не спрашивай, о другой спроси.
            """#
        }
    }
}
