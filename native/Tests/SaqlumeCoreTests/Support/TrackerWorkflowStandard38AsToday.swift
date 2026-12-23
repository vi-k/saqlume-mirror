@testable import SaqlumeCore
import XCTest

extension TrackerWorkflowStandard38 {
    /// Version 38 as the standard of today has it: the release's Changes
    /// name add and checking a task's releases before the release is handed
    /// over (version 40, task 420, review 1, finding 8); Design, Plan and Build
    /// first do what the accepted documents named for their acceptance, and an
    /// answer to a gate's question takes the hand-over back by itself (version
    /// 41, task 436). All else as 38, its version line too.
    static func asToday(_ language: AppLanguage.Resolved) -> String {
        let changes: [(old: String, new: String)] = switch language {
        case .en: [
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
        ]
        case .ru: [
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
