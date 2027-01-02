import 'dart:async';
import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show Theme;

import '../../core/model/sign_style.dart';
import '../../shared/window_measure.dart';

/// The signs the mark column of the agents block is drawn in, and the buttons
/// of its rows.
///
/// Ours rather than Material's, by the owner's word of 2026-10-13: «хочу
/// поменять значки. сделать их нашими, а не из набора Icons / на место
/// бегущего человечка, например, поместить нашу чашу кофе (значок
/// программы)». They are drawn in the hand of the app's own icon,
/// `assets/branding/app-icon.svg` — its cup, its prompt, its steam, at the
/// stroke widths «View → Signs» draws the same cup at — so the column speaks in
/// the app's own shapes rather than in a borrowed set.
///
/// He chose them from sheets drawn at the size the column draws them, the same
/// day: the cup, the bell and the prompt in the first round, «принимаю
/// предложение: работает, зовёт, ждёт, спит»; the prompt's frame, the crossed
/// cup and the question in the third and fourth; the cup upside down in the
/// fifth, and with it a cezve on a burner, which the cup in a window took the
/// place of off the thirty-first. The buttons followed, «дальше значки кнопок
/// сессий»,
/// and of the ninth sheet he took what was put to him: «согласен с твоей
/// рекомендацией». Seeing them in the panel he sent two of them back, and
/// took the folder and the power sign that stand there now off the eleventh.
/// The pin of the processes block came off the sixteenth and the seventeenth,
/// the signs of the Devices block off the twenty-third and the twenty-fourth.
enum AgentSign {
  /// The robot at work: its head solid with the eyes cut out of it, its
  /// antenna up and a yellow lamp on it, [AgentMark.accent]. It blinks with
  /// both eyes every four seconds where signs move ([SignMotion]).
  ///
  /// Every state of a row is this robot since the owner's word of
  /// 2026-10-17, «у нас есть классный значок робота на кнопке "Не спать, пока
  /// работают агенты". можно было бы с ним обыграть все состояния. и более
  /// того, сделать их анимированными», and his picks off the robot sheet that
  /// night and the next: «работает - вариант с обоими моргающими глазами.
  /// только добавь жёлтый фонарик на антене». Solid, as the cup was with its
  /// prompt cut out: a row is the robot, and a button of the Sleep block an
  /// outline of it.
  ///
  /// It keeps the cup's name: the cup of the app's icon stood here from
  /// 2026-10-13, steam and all, «на место бегущего человечка, например,
  /// поместить нашу чашу кофе (значок программы)».
  cup,

  /// The robot calling: two rings on either side of its antenna's knob, set
  /// well apart, «зовёт - сделай вариант, когда волны разнесены чуть дальше
  /// от антены и друг друга», and his pick of it, «зовёт - вариант Б». The
  /// rings are [AgentMark.accent] and flash twice and rest; the knob is the
  /// yellow lamp of the robot at work, [AgentMark.lamp], by his word of
  /// 2026-10-18: «сделай жёлтый фонарик у призывающего».
  ///
  /// The cup ringing stood here from 2026-10-14, a bell on a counter before
  /// it, and before that a bubble.
  ringing,

  /// The robot at work, crossed out: a session he stopped watching, and the
  /// button that stops it. The line of the crossed cup it replaced, thin, up
  /// from the bottom left, the robot cut away on both its sides — his word of
  /// 2026-10-13, «не отслеж: перечёркнутая "работает"». The line is drawn in
  /// [AgentMark.accent] when there is one, by his word of 2026-10-14:
  /// «сделай неотслеживаемой черту ярче».
  unwatched,

  /// The robot with its antenna bent into a question, its head the dot: a
  /// session the helper suspects is stuck. Now and then the picture breaks up
  /// into bands and snow, as a set losing its signal: «завис - анимация:
  /// периодически рябь как на старых телевизорах, когда пропадал сигнал», and
  /// coarse enough to read at fourteen points, «на мелкой значок просто
  /// моргает. нужен крупный шум». A bare question stood here before it.
  stuck,

  /// The robot at work, smaller, in a terminal's window: a job left running
  /// under a turn that ended. The frame and the size are the cup's, which
  /// stood here from 2026-10-14 — «давай сделаем 0.6» — and the lamp is the
  /// robot's at work, [AgentMark.accent]: «фоновая задача - жёлтый огонёк и
  /// анимация моргания». Its eyes are drawn larger than the robot's, or at
  /// this size they are gone.
  windowed,

  /// The same window, the robot in it calling with the rings of [ringing]:
  /// a job that has held long enough to call him, «фоновая задача зовёт -
  /// волны как в "зовёт"». The rings are [AgentMark.accent], and the knob
  /// [AgentMark.lamp], as on [ringing].
  windowedRinging,

  /// The robot waiting for him once he has seen it: its antenna bent, the
  /// knob in [AgentMark.accent], its eyes open on him. The bent end swings
  /// from the right to the left and back, «ждёт - сделай анимацию: антена
  /// справа налево, через время обратно. без наклона».
  ///
  /// It and [asleep] and [ended] were one cup upside down with its drop, in
  /// three colours, from 2026-10-14.
  waiting,

  /// The waiting robot asleep: the same bent antenna, its eyes shut, in the
  /// dull colour of sleep. Its head stays straight, «спит - А». Where signs
  /// move, at each beat it snaps its left eye open and lets it shut slowly,
  /// by the owner's word of 2026-10-24: «резко открывает один глаз
  /// и медленно его закрывает - проснулся и уходит снова в сон».
  ///
  /// A session the helper calls idle wore it from 2026-10-14; since the
  /// owner's word of 2026-10-24 it is a conversation Claude Code unloaded.
  asleep,

  /// A robot whose session has ended: its eyes shut and its antenna a stub,
  /// with no knob to light.
  ended,

  /// The robot calling, red, its eyes crossed out: a turn an API error
  /// ended, the connection lost or a limit reached, that he has not seen.
  /// The owner's word of 2026-12-06 off the sheet of task 130: «не увидено
  /// - как сейчас, только красный, глаза как у Е». The rings are
  /// [AgentMark.accent] and the knob [AgentMark.lamp], as on [ringing].
  failedRinging,

  /// The waiting robot with its eyes crossed out: the same turn once he has
  /// seen it, «увидено - Е». The knob is [AgentMark.accent], and the bent end
  /// swings as the waiting robot's does.
  failed,

  /// A terminal's window with a list in it, three lines and a dot before
  /// each: a tab that shows the conversations Claude Code runs in the
  /// background and holds none of its own — `claude agents`, `claude attach`
  /// — while it stands in its list, or in a conversation nobody can name. The
  /// owner's pick of 2026-10-15 off the forty-fourth sheet, «б — окно со
  /// списком». The frame is the thin one of [windowed].
  viewer,

  /// A terminal's window with a prompt in it, `>_`: a terminal of the window
  /// with no agent, before its name, and the button that opens one. The frame
  /// is the thin one of [windowed]. Drawn without the owner on 2026-10-22,
  /// for him to see: see
  /// `docs/records/2026-10-22-terminals-without-an-agent-design.md`.
  shell,

  /// [shell] solid, as wide as its frame, with the prompt cut out of it: the
  /// sign of the section of terminals, before its name. The owner's word of
  /// 2026-10-23: «сделай значок в заголовке Терминалы сплошным».
  shellSolid,

  /// [shellSolid] with the working robot's yellow lamp on its top right
  /// corner, [AgentMark.accent], the corner cut away round it: a terminal of
  /// the window whose shell runs something. The owner's word of 2026-10-23,
  /// off the sheet of signs for it: «работающий - сплошной значок
  /// с фонарём».
  shellLit,

  /// A folder with its tab: a section the panel made out of a folder, before
  /// its name. It was drawn for the button that moves a session into a
  /// section, by the owner's word of 2026-10-13, looking at the arrow going
  /// into a section that stood there first: «папка нашей рукой - давай
  /// попробуем просто папку». Of six folders he tried the open one in the
  /// panel first, and then: «поменяй на папку с краем». Then he gave it to
  /// the sections: «разделам/папкам дай значок папки (как в кнопке)», and the
  /// button took the [tag]; and in a heading the edge of its front came off
  /// again: «у папки убери внутреннюю линию». It came back, cut across the
  /// solid folder short of its sides, by his word of 2026-10-23: «сделай
  /// значок папки с горизонтальной линией (как ты предлагал когда-то)».
  folder,

  /// A tag, its hole by the point: a section the owner made, before its name.
  /// By his word of 2026-10-13, «предложи значок пользовательским разделам»,
  /// the first of five on the twenty-seventh sheet: what he sorted by hand,
  /// and nothing like the folder of the section around it. The button that
  /// moves a session into a section wears it too, by his word of the same
  /// minute: «поменяй значок на кнопке - теперь там больше подходит ярлык».
  tag,

  /// A gear, outlined, six teeth round a hole: the section the sessions a
  /// program started stand in. The owner's word of 2026-10-13, «Служебные -
  /// 3, только полегче/потоньше» — the third of the twenty-seventh sheet was
  /// a solid gear of eight teeth.
  gear,

  /// The power sign, in the hand of the cup: the button that stops a session,
  /// in the red of a failure. The cup upside down stood here first, and the
  /// owner sent it back: «значок остановки тоже не подходит - сделай вариант
  /// "питание нашей рукой". вертикальную палку попробуй пониже». Of six bars
  /// he took the one whose top came down and whose foot stayed, «60-116».
  power,

  /// A pushpin, tilted, in the hand of the cup: the button that pins a process
  /// to the top of its block. The owner's word of 2026-10-13, «затем давай
  /// сделаем кнопки в процессах. выключение у нас уже есть, осталась
  /// булавка»; of five pins on the sixteenth sheet he took the second,
  /// «попробуй булавку 2». Outlined, as Material's was, while the process is
  /// not pinned. Its head is a quarter smaller and its point longer than on
  /// that sheet, and it stands level with the power sign beside it: the second
  /// of the seventeenth, «давай попробуем 2».
  pin,

  /// The same pin filled: the button on a pinned process, that lets it go.
  pinned,

  /// A tick, in the hand of the cup: the button that says he has seen a call.
  tick,

  /// An arrow up, and one down: the buttons on a section's heading that move
  /// it past its neighbour. The owner's pick of the tenth sheet, «стрелки
  /// нашей рукой».
  up,
  down,

  /// An open tray and an arrow rising out of it: a project's tracker has
  /// something its remote lacks, and a press on the item of the status bar
  /// under the window saves it there (task 88). As the owner saw it on the
  /// sheet he chose the place from, 2026-12-15.
  upload,

  /// An open eye: the button on the heading of a section he hid, that brings
  /// it back into sight.
  eye,

  /// An eye shut, its lashes down: the button on a section's heading that
  /// hides it. His pick of the tenth sheet, «закрытый глаз», over an eye
  /// crossed out the way the unwatched cup is.
  eyeShut,

  /// The robot of [robot] asleep, its eyes shut and its antenna bowed: the
  /// button of the Sleep block that lets the Mac sleep. The buttons of the
  /// block are the robot since the owner's word of 2026-10-17: «раз будет
  /// текст, то не обязательно, чтобы знакок явно говорил о назначении. можно
  /// сделать значки также с роботами. например, в "не спать" робота с
  /// большими глазами», and his pick, «сон - вариант А». A crescent moon stood
  /// here first, the eighteenth sheet's «луна, робот, солнце».
  robotAsleep,

  /// A robot's head, its antenna up: the button that keeps the Mac awake while
  /// agents are at work. Of the eighteenth sheet, over the cup at work and a
  /// bare prompt; an outline, where the rows are the robot solid.
  robot,

  /// The robot wide awake, its eyes two rings with the pupils in them: the
  /// button that keeps the Mac awake whatever runs. A sun stood here first.
  robotStaring,

  /// The robot flattened shut like a laptop's lid, and still staring: the
  /// button that keeps the Mac awake with its lid shut too. A laptop shut,
  /// its lid a robot's face, stood here first — «мне понравился ноутбук из
  /// 5д», «давай 5».
  lid,

  /// A plug on its cable: a phone on the cable. The signs of the Devices
  /// block are the owner's picks off the twenty-third sheet, by his word of
  /// 2026-10-13, «дальше значки устройств»; this one «1. б», over the
  /// trident of USB, which at fourteen points runs into a blot.
  plug,

  /// The plug crossed out: a phone gone from the cable. The line of the
  /// unwatched cup, shorter and a point higher, by his word on the same sheet:
  /// «3. б, но черту сделать меньше, и поднять на 1п».
  plugCrossed,

  /// A dot and two arcs: a phone on Wi-Fi, and the button that puts one there,
  /// «2. б» and «9. =2».
  wifi,

  /// Wi-Fi crossed out: a phone gone from the network or only remembered,
  /// and the button that takes one off it, «4. б» and «10. =4». The line is
  /// the cup's a point higher, its lower end shorter: «4. б1, но левый нижний
  /// угол черты короче», and of three lengths on the twenty-fifth sheet,
  /// «4. на 12».
  wifiCrossed,

  /// A phone's outline with `< >` on its screen: an Android emulator, which
  /// wore [wifi] before and read as one more phone on the network. By the
  /// owner's word of 2026-11-05, «да, делай как рекомендуешь», to a sign of
  /// its own; the drawing waits for his look at the live panel.
  emulator,

  /// A dot and two arcs on either side of it, a radio sending: a phone on
  /// Android's «Wireless debugging», which announces itself on the network and
  /// which the adb server reaches by itself. The same phone on `adb tcpip`
  /// wears [wifi] beside it under the same name; the owner, seeing the two on
  /// 2026-10-15, «два realme C53», asked for a sign that tells them apart, and
  /// of eight on the forty-fifth sheet took «ж».
  radio,

  /// A padlock, outlined, a dot for its keyhole: a phone that does not trust
  /// this Mac, «5. б».
  padlock,

  /// [padlock] solid, its keyhole cut out of it: a phone someone holds, at
  /// the right edge of its row before the time the lease ends, and the button
  /// in its card that takes a free one for the owner. Drawn without the owner on
  /// 2026-11-05, for him to see: see
  /// `docs/records/2026-11-04-device-lease-design.md`.
  ///
  /// One sign in two colours rather than two signs: whose the phone is is
  /// said the way the panel already says it — a session's in the yellow of a
  /// session's name ([flaggedColour]), the owner's in the blue of the section
  /// he made himself ([headingByTheOwner]). Solid, so that it is not read as
  /// the outlined [padlock] of a phone that does not trust this Mac.
  padlockSolid,

  /// [padlockSolid] crossed out, with the line of [wifiCrossed]: the button in
  /// a held phone's card that ends the lease, whoever holds it.
  padlockCrossed,

  /// An exclamation in a triangle: a phone that does not answer as it should.
  /// «6. в, но сделать углы более округлыми» — its corners bent round, the
  /// rounder of the two the twenty-fourth sheet offered, «6. в2».
  warning,

  /// A cross: the button that takes away what a press could not do, «7. а».
  cross,

  /// A speech bubble, outlined, its tail at the bottom left: the button
  /// beside a task's [cross] that opens the task's comment. The
  /// owner's word of 2026-10-30: «добавь значок комментария рядом с ×».
  comment,

  /// A triangle, solid: the button that starts the adb server, «8. а».
  play,

  /// Two bars standing side by side, solid, their corners round: the pause of
  /// a player, [play]'s pair. The button of the runs block that holds the
  /// queue, the mark «held» beside its heading, and the mark of a waiting run
  /// that waits for the hold (task 151). Drawn by the agent off the sheet of
  /// the task's design.
  pause,

  /// A person, head and shoulders, solid, and a round arrow at their foot:
  /// the button that opens the logins to move a conversation of Saqlume's
  /// to. The owner's word of 2026-10-28, «предложи значки для смены
  /// акаунта: сплошной без ...», and «поменяй на Б» — «Б» of the sheet
  /// `.git/wip/2026-10-28-login-sign-solid-sheet.png`. The person alone,
  /// the outlined one with an ellipsis, and the triangle of «play» with one
  /// before it, stood here first.
  login,

  /// A square with its corners rounded, solid, the stop of a player: the
  /// button that unloads a background conversation at work, in the red of
  /// the power sign. The owner's word of 2026-10-19, «давай не призрака,
  /// значок stop. сделаем не по состоянию, а по действию» — the ghost the
  /// row would wear stood there first.
  stop,

  /// Two sheets, the front one over the back: the button that copies a
  /// phone's name. «11. а, но листы ближе друг к другу, и прямоугольные,
  /// а не квадратные».
  copy,

  /// Two links of a chain: the button that pairs an iPhone, «13. а».
  link,

  /// A wrench: the button that prepares an iPhone, «14. а»; the kind of a
  /// tracker's task that is tech debt till task 324 gave it [debt].
  wrench,

  /// Two four-pointed stars, a large one and a small one over its right
  /// shoulder: the kind of a tracker's task that is a feature (task 76),
  /// filling its box since task 324.
  sparkles,

  /// A beetle from above: its head and feelers, its body split down the
  /// middle into wing cases, three legs a side. The kind of a tracker's
  /// task that is a bug (task 76).
  bug,

  /// Two mountains on one foot, a small one before a large one whose summit
  /// stands right of the middle: a tracker's epic, where a task wears the
  /// sign of its kind, in the epic's colour (task 245). The owner chose it
  /// from four on 2026-12-12, «В. Вершина», after turning down the folder,
  /// which is a section of sessions and the button of a task's folder
  /// already, and the diamond: «а ромб не спорит с целями в Беседе?», the
  /// ◆ of a session's task there. The epic's button of a task's bar wears
  /// it too, grey for a task in no epic: «Да, тем же знаком».
  peak,

  /// A magnifier: the button that looks for a remembered phone at its address
  /// again. Bare, by the owner's word of 2026-10-13 looking at Wi-Fi with a
  /// lens three ways: «давай попробуем просто лупу».
  magnifier,

  /// An eraser rubbing out a line: the button that forgets a phone, in the red
  /// of a failure. Of the bins and the eraser of the twenty-fourth sheet he
  /// took the eraser, «е, только черту сдвинь на 1 вправо».
  eraser,

  /// Two chevrons pointing away from each other, and towards: the button on a
  /// block's heading that makes it larger, and the one that makes it smaller.
  /// The same sheet, «2 а» — Material's glyphs in the cup's strokes.
  larger,
  smaller,

  /// A globe: its rim, one meridian and the equator: «Open on GitHub» in the
  /// card of a commit of the Git block.
  globe,

  /// Three sliders, each with its knob: the settings. The same sheet, «5 б»,
  /// over the gear the service sections already wear and the wrench the
  /// iPhone does.
  sliders,

  /// A funnel, its cone over a spout cut on the slant: the filter of the
  /// tracker block's heading, whose menu ticks the statuses, kinds and tags
  /// it shows (task 82, «меню-воронка», the owner's pick of 2026-12-04).
  funnel,

  /// Two arrows side by side, up on the left, down on the right: the order
  /// of the tracker's Archive, by the time closed or by number, its own
  /// button in the block's heading (task 136, «надо сделать отдельную кнопку
  /// для сортировки», the owner's word of 2026-12-14).
  sort,

  /// A leaf of a calendar: its page with two rings over its top, a line
  /// under its heading and six days in two rows. Before the value of a
  /// date field on the bar of a task's tab (task 425, the plan's
  /// «Уточнения»: «date — новый AgentSign.calendar»).
  calendar,

  /// A clock, its hands at four: what the panel shows has stopped being
  /// fresh, and the notice says how long ago. The owner's pick of 2026-10-19
  /// off the forty-seventh sheet, «а», once the cup had left the rows; the
  /// cup without its steam, gone cold, had stood here since his pick of
  /// 2026-10-14 off the fortieth sheet, «1 г», over this clock.
  clock,

  /// A plus in the cup's strokes: a section of his own, new. The same sheet,
  /// «4 а», over a tag, which beside the tags already in the menu would read
  /// as one more of them.
  plus,

  // The window's signs, the owner's word of 2026-10-14 off the forty-first
  // sheet, «согласен»: each one Material's glyph it replaces, drawn in the
  // cup's strokes. Rings with something in them, as Material's are, where the
  // window has a family of them.

  /// «!» in a ring: an error in the notice over the window, and a critical
  /// incident in the window's list of them.
  error,

  /// Two arrows chasing each other round a «!»: the helper and the app do not
  /// speak the same version.
  mismatch,

  /// A tick in a ring: an incident whose condition has ended.
  tickRing,

  /// A pause in a ring: an incident cut short before its condition ended.
  pauseRing,

  /// «i» in a ring: what this means, on an incident and on a chart.
  info,

  /// A barrier, and an arrow that arcs over it rather than through: a
  /// session's heavy run that went past the queue, in the mark column of
  /// the Runs block (task 150).
  bypass,

  /// A pencil, its point down and to the left: rename a section of his own.
  /// Turned that way by his word of 2026-10-14, «разверни карандаш
  /// редактирования вниз влево»; it stood point up first.
  pencil,

  /// Two bars: the handle a block is dragged by in the order of the panel.
  grip,

  /// An hourglass between its plates, its sand run down: waiting for the
  /// helper's first answer. The owner's pick off the forty-second sheet,
  /// «4 а», after the first one, «эти не очень».
  hourglass,

  /// A bin drawn solid, its lid lifted off it and two slits cut down it:
  /// delete a section of his own. The same sheet, «10 б», of six bins he
  /// asked for, «дай варианты корзин, разных».
  bin,

  /// Three dots in a row: the ⋯ at the end of a block's heading in the
  /// window, which moves the block or hides it. The window's spec names the
  /// menu by this glyph, and Material's has been gone from the app since
  /// 2026-10-14, so it is drawn in the cup's hand like the rest. Drawn for the
  /// first step of the one window (2026-10-16) without a sheet of its own.
  more,

  /// A disc, and a ring: the circle on a section's heading that opens the
  /// set of its colours, in the section's colour — filled when the owner
  /// chose it, a ring when the panel did or the section takes its parent's:
  /// «где-то должна быть пометка, что цвет выбран». A disc is also each
  /// colour of the set, and a ring the one the section shows.
  swatch,
  swatchRing,

  /// An arrow turning back on itself, ↺: «as it was», which takes the
  /// owner's colour of a section away.
  undo,

  /// Two arrows chasing each other round a circle, 🔁: the rule a periodic
  /// task runs by (task 84), on its button in the task's tab.
  repeat,

  /// An alarm clock: its face, the hands at twelve and four, a solid dome of
  /// a bell over each shoulder flush with the rim, two short legs. A periodic
  /// task, which rings at its time: before its number where another task
  /// wears the sign of its kind, and over its block (task 324). The owner's
  /// words: «таймер, кажется, лучше подойдёт», then of a stopwatch «это
  /// скорость. а нам нужен таймер. давай будильник или часы. у нынешнего
  /// надо поправить верхние "рога"», and the pick «Б1. Будильник,
  /// колокола-купола». Drawn to fill its box as the bug does: «увеличь все
  /// до полного поля» (the owner, 2026-12-14).
  alarm,

  /// A solid bolt of lightning: a routine that runs when something happens,
  /// and its block (task 383).
  bolt,

  /// The [wrench] grown to fill its box as the bug does: the kind of a
  /// tracker's task that is tech debt, in the column of the kinds' signs
  /// (task 324: «увеличь все до полного поля», the owner, 2026-12-14). The
  /// buttons keep the [wrench] of their size.
  debt,

  /// A section's outline and a solid one standing under it, flush with it:
  /// the button that sets a folder apart from the sections of the folders
  /// inside it, which then stand after it. By the owner's word of
  /// 2026-10-23, «нужна кнопка, по которой родительскую папку можно сделать
  /// самостоятельной (отделить от дочерних)». Drawn by the agent, with no
  /// sheet.
  sectionsApart,

  /// A section's outline with a solid one inside it, set in from its left:
  /// the button that takes them back inside, «и кнопка - вернуть обратно».
  sectionsInside,

  /// `</>`, the two angles of a tag and the stroke between them, in the
  /// frame of [shell]: the button that opens a session's folder in a code
  /// editor, by the owner's word of 2026-10-24, «нужна кнопка в карточке»,
  /// in the light theme; [codeSolid] in the dark. Framed so as to stand by
  /// [finder] as one of a pair, off the owner's sheet: «Б в тёмной, А
  /// в светлой. но сделай квадрат одного размера с лицом». Until then the
  /// tag stood with no frame.
  code,

  /// [code] solid, as wide as its frame, with the tag cut out of it.
  codeSolid,

  /// Finder's face in lines: the frame of [shell], the line between its two
  /// faces, eyes and smile. The button that shows a session's folder in
  /// Finder, in the light theme; [finderSolid] in the dark. By the owner's
  /// word of 2026-10-24, «можем мы сделать для Finder значок самого Finder?
  /// только в нашем стиле», and of the three off his sheet, «в тёмной теме
  /// мне ближе вариант Б, в светлой - В». The line was traced off Finder's
  /// own icon: one straight slope from the top to the tip of the nose, the
  /// nose's underside level, «в оригинале строго горизонтальна», and straight
  /// down the middle from there.
  finder,

  /// [finder] solid, as wide as its frame, with the eyes, the smile and the
  /// line between the faces cut out of it, the line right through, top to
  /// bottom: «линия насквозь».
  finderSolid,

  /// A person, head and shoulders, solid, the person of [login] without its
  /// arrow, in the middle: the author and each co-author in the card of a
  /// commit. The owner's word of 2026-11-06, «нарисуй значки автора, ветки
  /// и коммита», after the card as VS Code draws it.
  person,

  /// A branch of git: a trunk with a ring at either end, and a ring at the
  /// upper right whose line bends down into the trunk. A branch on a commit,
  /// in the card of the commit; the same word of the owner.
  branch,

  /// A commit of git: a ring on a level line through it. The short hash in
  /// the card of a commit; the same word of the owner.
  commit,

  /// A pull request of git: at the left a trunk with a ring at either end,
  /// at the right a ring at the foot whose line climbs and turns left into
  /// an arrow at the trunk's top. The button of a commit's card that opens
  /// the pull request it came in by (the owner's word of 2026-11-09, «да,
  /// добавь кнопку «Открыть PR»»).
  pullRequest,

  /// A line that climbs over the corner of two axes: before the name of the
  /// Charts block. The marks of the blocks, each its own, by the owner's word
  /// of 2026-11-09: «добавь блокам значки по примеру разделов агентов, только
  /// каждому собственные». See [blockSign].
  chart,

  /// A chip: a solid square, a square cut out of its middle, and three pins
  /// on each side. Before the name of the Processes block.
  chip,

  /// A phone, solid, its screen cut out and a dot cut under it. Before the
  /// name of the Devices block.
  phone,

  /// A gauge: three quarters of a ring open at its foot, a needle from the
  /// hub towards the upper right, at a high load, and the hub a solid dot.
  /// Before the name of the Runs block (task 151, the owner's choice of
  /// 2026-12-14): the kettlebell before it read as [padlockSolid], the lock
  /// of a leased phone in the Devices block just above.
  gauge,

  /// A line of those who wait: three rows, a dot before each, the first dot a
  /// step larger, whose turn it is. Before the name of the Queues block (task
  /// 544).
  queue,

  /// Two lines of a list, a tick before each. Before the name of the
  /// Backlog block.
  checklist,

  /// A tree: a solid crown of three rounds on a trunk. Before the name of
  /// the Worktrees block.
  tree,

  /// A plus over a minus, ±: what was added and what was taken. Before the
  /// name of the Changes block.
  plusMinus,

  /// A stick of memory: a solid board lying on its side, three chips cut
  /// out of it and a row of pins under it, parted in the middle by the key.
  /// Before the machine's memory in the status bar under the window.
  memory,

  /// The views of the tasks, their tabs' signs (task 619): «проработай значки.
  /// сейчас они похожи друг на друга» (the owner, 2026-12-29). Each draws what
  /// it shows. This one, a card in outline, a title and two stages in it: each
  /// task in full.
  heldFull,

  /// Three thick rows, a short piece at the right of each, its stage: a task
  /// in a line. Of the set the owner picked, made thicker by «второй -
  /// потолще».
  heldCompact,

  /// Solid chips of different lengths in two lines: the tasks one after
  /// another. Thinned by «третий значок - потоньше плашки».
  heldLine,

  /// Three solid bars of different heights on one line: how much of the
  /// machine is taken. Before the name of the Load block (task 606).
  bars,

  /// GitHub's mark, the cat in a round, solid: the row of a project whose
  /// repository is on GitHub (task 41). The owner's word of 2026-12-11,
  /// «для значка можем взять значок GitHub/GitLab для GitHub/GitLab
  /// проектов». The host's own picture rather than ours, as [VendorMark]'s,
  /// as wide as [info]'s round.
  github,

  /// GitLab's mark, the tanuki's head, solid: the row of a project whose
  /// repository is on GitLab (task 41), as [github].
  gitlab,

  /// The states of a merge or pull request beside its number (task 645),
  /// with [tick] for checks that passed and [cross] for what its author has
  /// to mend. This one, the request's line run into the trunk: merged.
  reviewMerged,

  /// A ring struck through: closed, not merged.
  reviewClosed,

  /// A ring in dashes: a draft.
  reviewDraft,

  /// A ring not closed yet round a dot: the checks go. It stands still: a
  /// moving sign draws the whole window anew ([SignMotion]).
  reviewRunning,

  /// A disc with a tick cut out of it: approved.
  reviewApproved,

  /// A ring: open, with nothing more to say.
  reviewOpen,
}

/// The signs that stand beside words, where `SignBeside` sets their middle
/// level with the middle of the letters: each has its ink in the middle of
/// its square, or it would stand off by as much
/// (`test/shared/sign_beside_test.dart`).
const signsBesideWords = [
  AgentSign.chip,
  AgentSign.memory,
  // A task's kind beside its name in the menu of «Type ▾» (task 160).
  AgentSign.sparkles,
  AgentSign.bug,
  AgentSign.wrench,
  // A project's row in Agents (task 41).
  AgentSign.github,
  AgentSign.gitlab,
  AgentSign.info,
  // «held» in the Runs block's heading and before a waiting run's time
  // (task 151).
  AgentSign.pause,
  // The tracker's saving on the status bar (task 88).
  AgentSign.upload,
  AgentSign.tick,
];

/// Finder's face on a button that shows a folder in Finder, as the theme of
/// [brightness] wears it: solid in the dark, in lines in the light.
AgentSign finderSign(Brightness brightness) =>
    brightness == Brightness.dark ? AgentSign.finderSolid : AgentSign.finder;

/// `</>` on the button that opens a folder in a code editor, as [finderSign]
/// wears Finder's face beside it.
AgentSign codeSign(Brightness brightness) =>
    brightness == Brightness.dark ? AgentSign.codeSolid : AgentSign.code;

/// One sign of the mark column, in [color], in a cell [size] points square.
///
/// Shaped like an [Icon] where the column reads it — a [color] that falls back
/// to the surrounding icon theme, and a cell larger than the ink in it — so a
/// row lays it out exactly as it laid out the glyph it replaced.
class AgentMark extends StatelessWidget {
  const AgentMark(
    this.sign, {
    super.key,
    this.color,
    this.accent,
    this.lamp,
    this.steam,
    this.size = 14,
  });

  final AgentSign sign;

  /// The colour the sign is drawn in; the icon theme's when null.
  final Color? color;

  /// The second colour of a sign, where it has one; the sign's own when null.
  ///
  /// The lamp on the antenna of [AgentSign.cup] and of the robot in [AgentSign.windowed], the lamp of
  /// [AgentSign.shellLit], and the knob of [AgentSign.waiting] and
  /// [AgentSign.asleep]. The line through [AgentSign.unwatched] is drawn in
  /// it too, a step louder than the quiet robot it crosses, and so is the
  /// line through [AgentSign.plugCrossed] and [AgentSign.wifiCrossed]: «у
  /// перечёркнутых значков в устройствах сделай цвета как у
  /// неотслеживаемой». The rings of [AgentSign.ringing] and
  /// [AgentSign.windowedRinging] take it as well, by his words of 2026-10-14
  /// that gave each its own colour. No other sign reads it.
  final Color? accent;

  /// The lamp on the antenna of a calling robot, [AgentSign.ringing] and
  /// [AgentSign.windowedRinging], whose [accent] the rings take; the sign's
  /// own colour when null. No other sign reads it.
  final Color? lamp;

  /// The steam of the working cup, of the cup in a window and of the stuck
  /// cup, under [SignStyle.cups]; the sign's own colour when null. The robots
  /// do not read it.
  final Color? steam;

  /// The side of the cell the sign takes at the window's usual font size, the
  /// way an icon's size is its box and not its ink. The sign itself is drawn [margin] inside it.
  final double size;

  /// How far inside its cell the sign is drawn, on every side. A glyph of
  /// Material's leaves about this much of its own box empty, and a sign that
  /// filled the cell stood a size larger than the marks beside it: the owner's
  /// word of 2026-10-13, looking at the first build, «значки большие, хочу
  /// поменьше. сделай на 2 п меньше».
  static const double margin = 1;

  /// The colour the sign is drawn in: [color], or the icon theme's.
  Color _ink(BuildContext context) =>
      color ?? IconTheme.of(context).color ?? const Color(0xFF000000);

  @override
  Widget build(BuildContext context) {
    final style = SignStyleScope.of(context);
    final hollow = Theme.of(context).brightness == Brightness.light;
    final side = WindowMeasure.of(context)(size);
    return SizedBox.square(
      dimension: side,
      // Centred, and so sized by itself rather than by the row: a row hands its
      // mark a column sixteen points wide and tells it to fill it, and a sign
      // painted to what it was handed came out a seventh wider than it is tall.
      child: Center(
        child:
            _SignPainter.periodOf(sign, style) != null &&
                SignMotion.movesIn(context)
            ? _MovingSign(
                sign: sign,
                style: style,
                colour: _ink(context),
                accent: accent ?? _ink(context),
                lamp: lamp ?? _ink(context),
                steam: steam ?? _ink(context),
                hollow: hollow,
                size: side - 2 * margin,
              )
            : CustomPaint(
                size: Size.square(side - 2 * margin),
                painter: _SignPainter(
                  sign,
                  _ink(context),
                  accent ?? _ink(context),
                  lamp: lamp ?? _ink(context),
                  steam: steam ?? _ink(context),
                  style: style,
                  hollow: hollow,
                ),
              ),
      ),
    );
  }
}

/// Lets the signs that move move, below it.
///
/// Off unless an ancestor puts this in: the app does, and a test does not, so a
/// panel under test still settles. Off as well while the system asks for less
/// motion.
class SignMotion extends InheritedWidget {
  /// [moves] is the owner's «View → Animation»: false stills the signs below
  /// as if there were no SignMotion at all.
  const SignMotion({super.key, this._moves = true, required super.child});

  /// Stills the signs below it again, under an ancestor that lets them move:
  /// the buttons of the panel's card, by the owner's word of 2026-10-20,
  /// «значок робота в карточке агента анимируется. это не нужно».
  const SignMotion.still({super.key, required super.child}) : _moves = false;

  final bool _moves;

  static bool movesIn(BuildContext context) =>
      (context.dependOnInheritedWidgetOfExactType<SignMotion>()?._moves ??
          false) &&
      !(MediaQuery.maybeDisableAnimationsOf(context) ?? false);

  @override
  bool updateShouldNotify(SignMotion oldWidget) => _moves != oldWidget._moves;
}

/// Tells the signs below it what to draw the states of a session as.
///
/// Not reset by [SignMotion.still]: a card's cup stands still, but it is a cup.
class SignStyleScope extends InheritedWidget {
  const SignStyleScope({super.key, required this.style, required super.child});

  final SignStyle style;

  /// The style below [context]: the robots, with no scope above it.
  static SignStyle of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SignStyleScope>()?.style ??
      SignStyle.robots;

  @override
  bool updateShouldNotify(SignStyleScope oldWidget) => style != oldWidget.style;
}

/// How far round its cycle [sign] has to go from [moment] before it next
/// moves: 0 while it is moving, and 0 always for a sign at rest.
double signRest(
  AgentSign sign,
  double moment, {
  SignStyle style = SignStyle.robots,
}) {
  final moves = _SignPainter.movesOf(sign, style);
  var rest = moves.isEmpty ? 0.0 : 1.0;
  for (final (from, to) in moves) {
    if (moment >= from && moment < to) return 0;
    rest = math.min(rest, (from - moment) % 1);
  }
  return rest;
}

/// A sign that moves, on a clock of its own that runs round its period.
class _MovingSign extends StatefulWidget {
  const _MovingSign({
    required this.sign,
    required this.style,
    required this.colour,
    required this.accent,
    required this.lamp,
    required this.steam,
    required this.hollow,
    required this.size,
  });

  final AgentSign sign;
  final SignStyle style;
  final Color colour;
  final Color accent;
  final Color lamp;
  final Color steam;
  final bool hollow;
  final double size;

  @override
  State<_MovingSign> createState() => _MovingSignState();
}

/// The clock steps only while the sign moves, and sleeps between its moves
/// to the start of the next. By the owner's word of 2026-10-19, «теперь
/// почини анимацию»: a clock on the ticker asked for a frame at every
/// refresh of the screen, and every frame drew the whole window again, the
/// console in it too, whatever layer the sign had of its own. The window held
/// 58% of a core for a robot that changes a quarter of a second in six.
///
/// Every sign stands where the wall clock puts it in its cycle, the cycles
/// counted from the same moment for all, so that signs of a kind move at
/// once and every sign steps on the same beats: by the owner's word of
/// 2026-10-19, «давай сделаем, чтобы движение у всех значков было в одно
/// время». Rows had phases of their own, and each sign counted its cycle from
/// when it came; on clocks of their own, two robots drew forty frames a
/// second.
class _MovingSignState extends State<_MovingSign> {
  /// Where the sign stands in its cycle, from 0 to 1.
  final _clock = ValueNotifier<double>(0);
  Timer? _wake;

  /// How often a sign steps while it moves: twenty times a second, smooth
  /// enough at fourteen points.
  static const _step = 50 * Duration.microsecondsPerMillisecond;

  static int _beatOf(int time) => time - time % _step;

  int get _period =>
      _SignPainter.periodOf(widget.sign, widget.style)!.inMicroseconds;

  /// Sets the clock to now, and to wake on the beat of the sign's next
  /// change: the next beat while it moves, the first at the start of its next
  /// move while it rests. Not at all while the sign is hidden, the way a
  /// ticker is muted.
  void _go() {
    _wake?.cancel();
    _wake = null;
    if (!TickerMode.valuesOf(context).enabled) return;
    final now = clock.now().microsecondsSinceEpoch;
    _clock.value = now % _period / _period;
    final rest =
        signRest(widget.sign, _clock.value, style: widget.style) * _period;
    final next = rest < 1
        ? _beatOf(now) + _step
        : _beatOf(now + rest.ceil() + _step - 1);
    _wake = Timer(Duration(microseconds: next - now), _go);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _go();
  }

  @override
  void didUpdateWidget(_MovingSign old) {
    super.didUpdateWidget(old);
    if (widget.sign != old.sign || widget.style != old.style) _go();
  }

  @override
  void dispose() {
    _wake?.cancel();
    _clock.dispose();
    super.dispose();
  }

  /// A layer of its own, so that a step of the clock records the sign alone
  /// and not everything up to the nearest boundary above. By the owner's word
  /// of 2026-10-18, on the panel saying saqlume held 57% of a core for three
  /// hours: «сначала давай 2».
  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: CustomPaint(
      size: Size.square(widget.size),
      painter: _SignPainter(
        widget.sign,
        widget.colour,
        widget.accent,
        lamp: widget.lamp,
        steam: widget.steam,
        style: widget.style,
        hollow: widget.hollow,
        clock: _clock,
      ),
    ),
  );
}

class _SignPainter extends CustomPainter {
  _SignPainter(
    this.sign,
    this.colour,
    this.accent, {
    required this.lamp,
    Color? steam,
    this.style = SignStyle.robots,
    this.hollow = false,
    this.clock,
  }) : steam = steam ?? colour,
       super(repaint: clock);

  final AgentSign sign;
  final Color colour;
  final Color accent;

  /// What the states of a session are drawn as.
  final SignStyle style;

  /// The steam of the working, windowed and stuck cups, under
  /// [SignStyle.cups].
  final Color steam;

  /// The knob of a calling robot, whose [accent] its rings take.
  final Color lamp;

  /// Whether the rows' robots are drawn for a light ground: their heads in
  /// outline over a wash of their colour, the eyes solid ([_head]), and the
  /// knobs of their antennas in their own colour ([_knob]).
  final bool hollow;

  /// Where in its cycle a sign that moves stands; null for a sign at rest,
  /// which is drawn as its first moment.
  final ValueListenable<double>? clock;

  /// How long one cycle of a sign that moves takes; null for one that stands
  /// still. One cycle for all, and every sign moves at its start: by the
  /// owner's word of 2026-10-19, «сейчас ждущие двигаются очень редко.
  /// сделай один цикл на все значки. допустим раз в 4 сек». They had six
  /// seconds, four and a fifth, thirty and five. The waiting robot's cycle is
  /// two of them, its antenna over at one and back at the next: «ждущий:
  /// антенна перекидывается в одну сторону вместе со всеми. в другую сторону
  /// - на следующем цикле».
  ///
  /// A waiting cup's drop falls once a beat, where the waiting robot's antenna
  /// swings over at one and back at the next.
  static Duration? periodOf(AgentSign sign, SignStyle style) => switch (sign) {
    AgentSign.waiting ||
    AgentSign.failed when style == SignStyle.robots => _beat * 2,
    _ when movesOf(sign, style).isNotEmpty => _beat,
    _ => null,
  };

  /// The cycle every sign moves at the start of.
  static const _beat = Duration(seconds: 4);

  /// The parts of its cycle in which a sign that moves changes, each from
  /// where it starts to where it stands still again; between them it holds.
  /// Each matches the keys the sign is drawn with: the blink, the rings'
  /// flashes, the antenna's swing and the broken frames.
  static List<(double, double)> movesOf(AgentSign sign, SignStyle style) =>
      style == SignStyle.cups && _isCupDrawn(sign)
      ? switch (sign) {
          AgentSign.cup ||
          AgentSign.windowed ||
          AgentSign.ringing ||
          AgentSign.failedRinging ||
          AgentSign.windowedRinging => const [(0, 0.3)],
          AgentSign.waiting ||
          AgentSign.failed ||
          AgentSign.asleep => const [(0, 0.32)],
          AgentSign.stuck => const [(_glitchFrom, _glitchTo)],
          _ => const [],
        }
      : switch (sign) {
          AgentSign.cup || AgentSign.windowed => const [(0, 0.135)],
          AgentSign.ringing ||
          AgentSign.failedRinging ||
          AgentSign.windowedRinging => const [(0, 0.3)],
          AgentSign.waiting ||
          AgentSign.failed => const [(0, 0.075), (0.5, 0.575)],
          AgentSign.stuck => const [(_glitchFrom, _glitchTo)],
          AgentSign.asleep => const [(0, _winkShut)],
          _ => const [],
        };

  /// Where in its cycle the sign stands now, from 0 to 1; null at rest.
  double? get _moment => clock?.value;

  /// The square of the icon's 256-unit canvas every sign is drawn into: the one
  /// the cup fills, steam and handle included.
  static const _frame = Rect.fromLTWH(56, 37, 168, 168);

  /// The signs of a kind grown to fill their box (task 324): the middle of
  /// the ink drawn, which goes to the frame's middle, and the scale that
  /// makes the ink as wide or high as the bug's, measured on a box of 200
  /// points.
  static const _fits = <AgentSign, ({Offset middle, double scale})>{
    AgentSign.alarm: (middle: Offset(140, 126.9), scale: 196 / 166),
    AgentSign.debt: (middle: Offset(142.5, 118.5), scale: 196 / 158),
    AgentSign.sparkles: (middle: Offset(137.9, 121.4), scale: 196 / 193),
    // A repeating routine's sign (task 393).
    AgentSign.repeat: (middle: Offset(140, 121), scale: 196 / 222.5),
  };

  /// A four-pointed star of [AgentSign.sparkles] at [at], its points
  /// [reach] from it, its sides drawn in towards the middle.
  static Path _sparkle(Offset at, double reach) {
    final waist = reach * 0.18;
    return Path()
      ..moveTo(at.dx, at.dy - reach)
      ..quadraticBezierTo(at.dx + waist, at.dy - waist, at.dx + reach, at.dy)
      ..quadraticBezierTo(at.dx + waist, at.dy + waist, at.dx, at.dy + reach)
      ..quadraticBezierTo(at.dx - waist, at.dy + waist, at.dx - reach, at.dy)
      ..quadraticBezierTo(at.dx - waist, at.dy - waist, at.dx, at.dy - reach)
      ..close();
  }

  static final _sparkleLarge = _sparkle(const Offset(124, 135), 68);
  static final _sparkleSmall = _sparkle(const Offset(190, 70), 30);

  /// The legs of [AgentSign.bug], three a side from the edge of its body,
  /// and its feelers from its head, which stands apart from the body.
  static const _bugLegs = [
    (Offset(104, 122), Offset(72, 104)),
    (Offset(94, 154), Offset(66, 154)),
    (Offset(100, 184), Offset(72, 202)),
    (Offset(176, 122), Offset(208, 104)),
    (Offset(186, 154), Offset(214, 154)),
    (Offset(180, 184), Offset(208, 202)),
  ];
  static const _bugFeelers = [
    (Offset(130, 60), Offset(116, 42)),
    (Offset(150, 60), Offset(164, 42)),
  ];
  static const _bugHead = Offset(140, 74);
  static const _bugHeadRadius = 19.0;
  static final _bugBody = Rect.fromCenter(
    center: const Offset(140, 154),
    width: 100,
    height: 104,
  );

  /// The tag of [AgentSign.code] in its window: the angles either side and
  /// the stroke between them.
  static final _codeLeft = Path()
    ..moveTo(112, 95)
    ..lineTo(88, 121)
    ..lineTo(112, 147);
  static final _codeRight = Path()
    ..moveTo(168, 95)
    ..lineTo(192, 121)
    ..lineTo(168, 147);
  static const _codeStroke = (Offset(151, 88), Offset(129, 154));

  /// The clock's face: its centre, where the hands meet, and its rim.
  /// The calendar's page, the line under its heading, its rings over the
  /// top and its days, two rows of three.
  static final _calendarPage = RRect.fromLTRBR(
    68,
    58,
    212,
    196,
    const Radius.circular(18),
  );
  static const _calendarHeading = 100.0;
  static const _calendarRings = [106.0, 174.0];
  static const _calendarDays = [
    Offset(104, 134),
    Offset(140, 134),
    Offset(176, 134),
    Offset(104, 166),
    Offset(140, 166),
    Offset(176, 166),
  ];

  static const _clockAt = Offset(140, 121);
  static const _clockRim = 72.0;

  /// The alarm clock's face, set low enough for its bells: its centre and
  /// its rim; the bells' domes stand on a ring [_alarmBellsOut] past the
  /// rim, [_alarmBellAngle] off twelve, so that they meet the rim's line.
  static const _alarmAt = Offset(140, 132);
  static const _alarmRim = 56.0;
  static const _alarmBellsOut = 10.0;
  static const _alarmBellAngle = 42 * math.pi / 180;
  static const _alarmBell = 26.0;
  static const _alarmLegAngle = 140 * math.pi / 180;

  /// The point [r] from the alarm clock's centre at [angle] clockwise from
  /// twelve.
  static Offset _alarmAround(double r, double angle) =>
      _alarmAt + Offset(r * math.sin(angle), -r * math.cos(angle));

  /// The terminal's window the job's robot stands in — the frame the waiting
  /// session's prompt stood in until the cups, and then the robots, took its
  /// place.
  ///
  /// Drawn thin, by the owner's word of 2026-10-13 looking at it in the
  /// panel: «рамку у ожидающей можешь сделать тоньше?»; of the four widths he
  /// was shown then — 15, 13, 11 and 9 — he took the last, «рамку для "ждёт"
  /// - самую тонкую».
  static final _window = RRect.fromLTRBR(
    63,
    44,
    217,
    198,
    const Radius.circular(33),
  );
  static const _windowStroke = 9.0;

  /// The line across the crossed sign, from the bottom left up to the top
  /// right, thin, and the sign cut away on both its sides so that it reads as
  /// laid over the cup rather than as a crack in it. The owner's pick of
  /// eleven crossings drawn for him, «последний вариант»: he had asked to play
  /// with the line, «можем ещё как-то обыграть зачёркнутую линию?», and then
  /// for the cut on both sides the other way across.
  ///
  /// A little shorter at the top right since his word of 2026-10-14, «черту
  /// сверху справа сделай чуть короче или, наоборот, снизу слева сделай чуть
  /// длиннее»: the bottom left end already stands at the square's edge.
  static const _slashFrom = Offset(68, 204);
  static const _slashTo = Offset(202, 70);
  static const _slashStroke = 10.0;
  static const _cutStroke = 32.0;

  /// The folder with its tab, as thin as the cup's steam was.
  static final _folder = Path()
    ..moveTo(60, 94)
    ..lineTo(60, 76)
    ..arcToPoint(const Offset(74, 62), radius: const Radius.circular(14))
    ..lineTo(104, 62)
    ..lineTo(120, 78)
    ..lineTo(206, 78)
    ..arcToPoint(const Offset(220, 92), radius: const Radius.circular(14))
    ..lineTo(220, 170)
    ..arcToPoint(const Offset(204, 186), radius: const Radius.circular(16))
    ..lineTo(76, 186)
    ..arcToPoint(const Offset(60, 170), radius: const Radius.circular(16))
    ..close();

  /// The folder a point narrower than it was first drawn, its bottom where it
  /// was: the owner's word of 2026-10-13, «сделай папку на 1п меньше, но так,
  /// чтобы низ папки остался на том же месте». On a button the square is 12
  /// points, so a point is 14 units, and the folder with its line was 172
  /// units wide. It shrinks towards the middle of its bottom, and its lines
  /// keep their width.
  static const _folderFoot = Offset(140, 186);

  /// The edge of the folder's front, cut across it under the tab and short
  /// of its sides, so that the folder stays one piece.
  static const _folderEdgeFrom = Offset(82, 106);
  static const _folderEdgeTo = Offset(198, 106);

  /// The section above, an outline, and the one that stood in it: beside it
  /// for [AgentSign.sectionsApart], inside it for [AgentSign.sectionsInside].
  static final _sectionAbove = RRect.fromLTRBR(
    62,
    50,
    218,
    104,
    const Radius.circular(14),
  );
  static final _sectionBeside = RRect.fromLTRBR(
    56,
    128,
    224,
    192,
    const Radius.circular(16),
  );
  static final _sectionAround = RRect.fromLTRBR(
    62,
    50,
    218,
    186,
    const Radius.circular(18),
  );
  static final _sectionWithin = RRect.fromLTRBR(
    100,
    96,
    204,
    172,
    const Radius.circular(10),
  );
  static const _folderScale = (172 - 14) / 172;

  /// The tag lying on its side, its point to the left, and the hole by it.
  /// It was drawn as tall as the folder, by the owner's word of 2026-10-13,
  /// «ярлык, но сделай его тоньше, чтобы по высоте он соответствовал папке»,
  /// and then longer than the folder is wide, «ярлык сделай длинней»: of four
  /// lengths on the twenty-ninth sheet, the one that reaches half a point
  /// past either edge of the square. Then lower at that length, «ширину
  /// оставь как сейчас, но сделай высоту на 2 меньше», and back up by one,
  /// «увеличь высоту ярлыка на 1»: in a heading the square is 14 points, so
  /// a point is 12 units, and the tag is a point lower than the folder, its
  /// hole and its corners as they were. And then it went down a point,
  /// «опусти ярлык ниже на 1п»: its middle a point under the folder's.
  static final _tag = Path()
    ..moveTo(104, 90)
    ..lineTo(210, 90)
    ..arcToPoint(const Offset(224, 104), radius: const Radius.circular(14))
    ..lineTo(224, 178)
    ..arcToPoint(const Offset(210, 192), radius: const Radius.circular(14))
    ..lineTo(104, 192)
    ..lineTo(56, 141)
    ..close();
  static const _tagHole = Offset(109, 141);
  static final _tagSolid = Path.combine(
    PathOperation.difference,
    _tag,
    Path()..addOval(Rect.fromCircle(center: _tagHole, radius: 11)),
  );

  /// The gear in the folder's line too, its middle level with the folder's.
  /// Each tooth is a trapezoid from the root circle to the tip, its foot
  /// three fifths of its share of the round and its top a third.
  static const _gearMiddle = Offset(140, 129);
  static final _gear = Path()
    ..addPolygon([
      for (var tooth = 0; tooth < 6; tooth++)
        for (final (shift, radius) in const [
          (-0.30, 48.0),
          (-0.17, 64.0),
          (0.17, 64.0),
          (0.30, 48.0),
        ])
          _gearMiddle +
              Offset.fromDirection(
                (tooth + shift) * math.pi / 3 - math.pi / 2,
                radius,
              ),
    ], true);
  static const _gearHole = 20.0;

  /// The power sign's ring, open at the top by [_ringGap] radians on either
  /// side, and the bar through the opening. The bar's foot is where the ninth
  /// sheet had it, its top twelve units lower, as the owner chose.
  static final _ring = Rect.fromCircle(
    center: const Offset(140, 132),
    radius: 64,
  );
  static const _ringGap = 0.62;
  static const _barTop = Offset(140, 60);
  static const _barFoot = Offset(140, 116);

  /// The pushpin's head — its cap, its body widening to the collar — standing
  /// up, with the middle of the collar's bottom at the origin, and the length
  /// of the point under it. The second of the seventeenth sheet, by the
  /// owner's word «сделай булавку поменьше, а жало побольше»: the head of the
  /// sixteenth's at three quarters of its size, the point 84 for its 54.
  static final _pinHead = Path()
    ..addPolygon(const [
      Offset(-30, -73.5),
      Offset(30, -73.5),
      Offset(30, -60),
      Offset(19.5, -60),
      Offset(19.5, -24),
      Offset(39, 0),
      Offset(-39, 0),
      Offset(-19.5, -24),
      Offset(-19.5, -60),
      Offset(-30, -60),
    ], true);
  static const _pinPoint = 84.0;

  /// The pin is tilted an eighth of a turn to the right, as it stood on the
  /// sheets.
  static const _pinTilt = math.pi / 4;

  /// The middle of the power sign's ink: its bar's top at 52 with the cap, its
  /// ring's bottom at 204, and 68 to 212 across. The pin stands beside it on a
  /// process's row, and stood higher — the owner's word, «рядом со значком
  /// остановки как будто булавка расположена выше».
  static const _powerMiddle = Offset(140, 128);

  /// Where the tilted pin's origin goes so that the middle of its ink is the
  /// middle of the power sign's.
  static final _pinAt =
      _powerMiddle -
      (Path()
            ..addPath(_pinHead, Offset.zero)
            ..moveTo(0, 0)
            ..lineTo(0, _pinPoint))
          .transform(Matrix4.rotationZ(_pinTilt).storage)
          .getBounds()
          .center;

  static final _tick = Path()
    ..moveTo(70, 126)
    ..lineTo(114, 168)
    ..lineTo(210, 74);

  /// The arrow up; the one down is the same turned over.
  static final _arrowUp = Path()
    ..moveTo(140, 192)
    ..lineTo(140, 56)
    ..moveTo(96, 100)
    ..lineTo(140, 56)
    ..lineTo(184, 100);

  /// [AgentSign.upload]'s arrow and its tray, the ink about the middle of
  /// the square.
  static final _upload = Path()
    ..moveTo(140, 143)
    ..lineTo(140, 56)
    ..moveTo(104, 92)
    ..lineTo(140, 56)
    ..lineTo(176, 92)
    ..moveTo(74, 141)
    ..lineTo(74, 186)
    ..lineTo(206, 186)
    ..lineTo(206, 141);

  /// Where the arrow down is turned over from the arrow up: the line through
  /// the middle of the square.
  static const _turnOverAt = 242.0;

  /// The eye's outline, its pupil, and the shut eye's lid and lashes.
  static final _eye = Path()
    ..moveTo(58, 121)
    ..quadraticBezierTo(140, 34, 222, 121)
    ..quadraticBezierTo(140, 208, 58, 121)
    ..close();
  static const _pupil = Offset(140, 121);
  static final _eyeShut = Path()
    ..moveTo(58, 104)
    ..quadraticBezierTo(140, 176, 222, 104)
    ..moveTo(98, 136)
    ..lineTo(84, 162)
    ..moveTo(140, 141)
    ..lineTo(140, 170)
    ..moveTo(182, 136)
    ..lineTo(196, 162);

  /// The Sleep block's robot: its head drawn as an outline, its two eyes, and
  /// the antenna on top with its knob.
  ///
  /// A point higher than the sheet drew it, at the 18 points the Sleep block
  /// draws it at — 10.5 units: the owner's word of 2026-10-13, «робота "Не
  /// спать" на 1п вверх».
  static final _robotHead = RRect.fromLTRBR(
    68,
    73.5,
    212,
    183.5,
    const Radius.circular(30),
  );
  static const _robotEyes = [Offset(112, 125.5), Offset(168, 125.5)];
  static const _antennaFoot = Offset(140, 73.5);
  static const _antennaTop = Offset(140, 49.5);
  static const _antennaKnob = Offset(140, 39.5);

  /// The robot of the agents' rows, which stands in for the cups since the
  /// owner's word of 2026-10-17 — «у нас есть классный значок робота на кнопке
  /// "Не спать, пока работают агенты". можно было бы с ним обыграть все
  /// состояния. и более того, сделать их анимированными». Its head solid and
  /// its eyes cut out of it, so that at 14 points they still read: the
  /// outline robot of the Sleep block shuts them up there. What each state
  /// does to it is the owner's pick of 2026-10-18 off the robots' sheet.
  static final _face = RRect.fromLTRBR(
    74,
    92,
    206,
    196,
    const Radius.circular(28),
  );
  static const _faceEyes = [Offset(113, 140), Offset(167, 140)];
  static const _faceEye = 15.0;

  /// The eyes shut, each a slit under where the open eye stood.
  static const _slit = Size(34, 9);
  static const _slitDrop = 4.0;

  /// The antenna upright, and its knob: the lamp of a robot at work.
  static const _stalkFoot = Offset(140, 92);
  static const _stalkTop = Offset(140, 68);
  static const _stalkKnob = Offset(140, 56);
  static const _knobRadius = 13.0;
  static const _stalkStroke = 12.0;

  /// The antenna bent: where it bends, and the bent end and its knob counted
  /// from there. The ended robot keeps the stub under the bend.
  static const _bendAt = Offset(140, 80);
  static const _bentEnd = Offset(30, -18);
  static const _bentKnob = Offset(38, -23);

  /// How far the waiting robot swings the bent end across: from leaning right
  /// to the same lean on the left, «антена справа налево, через время
  /// обратно. без наклона».
  static final _swing = -(math.pi - 2 * math.atan2(18, 30));

  /// The stuck robot's antenna, bent over into a question's hook.
  static final _hookedStalk = Path()
    ..moveTo(140, 92)
    ..lineTo(140, 82)
    ..cubicTo(140, 72, 162, 70, 162, 55)
    ..cubicTo(162, 43, 152, 36, 140, 36)
    ..cubicTo(128, 36, 118, 43, 118, 54);

  /// The rings of a call, about the knob on both its sides: set wide apart and
  /// away from it, the owner's «вариант Б».
  static const _callRings = [36.0, 62.0];
  static const _callSpread = 26 * math.pi / 180;

  /// The robot in a job's window: drawn smaller about a point a little above
  /// the window's middle, its eyes wider and its antenna thicker than the
  /// scale alone would leave them.
  static const _inWindowAt = Offset(140, 124);
  static const _inWindowFrom = Offset(140, 120);
  static const _inWindowScale = 0.62;
  static const _inWindowEye = 19.0;
  static const _inWindowStroke = _stalkStroke / _inWindowScale * 0.8;

  /// When in its cycle the stuck robot loses its picture, and how long each
  /// broken frame of it holds.
  static const _glitchFrom = 0.0;
  static const _glitchTo = 0.25;
  static const _glitchStep = 0.05;

  /// The Sleep block's robots past the one at work, the owner's «сон -
  /// вариант А»: the eyes say which. Asleep, its antenna bowed and its eyes
  /// shut; staring, «робота с большими глазами»; and the lid, the robot shut
  /// flat as a laptop is, still staring.
  static final _bowedStalk = Path()
    ..moveTo(140, 73.5)
    ..lineTo(140, 62)
    ..lineTo(164, 48);
  static const _bowedKnob = Offset(171, 44);
  static final _flatHead = RRect.fromLTRBR(
    52,
    104,
    228,
    180,
    const Radius.circular(22),
  );
  static const _flatEyes = [Offset(108, 142), Offset(172, 142)];

  /// The list in [AgentSign.viewer]: the height of each line, where its dot
  /// stands and where the line runs, as thick as the prompt in the cup.
  static const _listLines = [88.0, 121.0, 154.0];
  static const _listDot = 98.0;
  static const _listFrom = 124.0;
  static const _listTo = 184.0;

  /// The prompt in [AgentSign.shell]: the chevron's three points and the
  /// cursor's line after it, as thick as the list's lines. Its ink runs from
  /// 101 to 199, right of the window's middle: the chevron is two thin
  /// strokes and the cursor one long one, and centred by its ends the prompt
  /// stood to the left of the window, the owner's word of 2026-10-22,
  /// «значок терминала не отцентрирован внутри выреза по горизонтали».
  static const _promptChevron = [
    Offset(108, 94),
    Offset(136, 121),
    Offset(108, 148),
  ];
  static const _promptCursor = (Offset(152, 148), Offset(192, 148));

  /// The line between the two faces of [AgentSign.finder], from above the
  /// window to below it: the slope down to the tip of the nose, just below
  /// the middle, its underside level, and straight down the middle.
  static final _finderProfile = Path()
    ..moveTo(152, 30)
    ..lineTo(123, 131)
    ..lineTo(140, 131)
    ..lineTo(140, 212);

  /// The eyes and the smile of [AgentSign.finder].
  static const _finderEyes = [
    (Offset(100, 82), Offset(100, 104)),
    (Offset(180, 82), Offset(180, 104)),
  ];
  static final _finderSmile = Path()
    ..moveTo(88, 156)
    ..quadraticBezierTo(140, 192, 192, 156);

  /// The lamp of [AgentSign.shellLit] on the window's top right corner, and
  /// how wide the window is cut away round it: as drawn on the sheet the
  /// owner picked it off.
  static const _shellLamp = Offset(200, 60);
  static const _shellLampRadius = 19.0;
  static const _shellLampGap = 7.0;

  /// The plug: its tip with the two holes in it, its body, and its cable.
  static final _plugTip = RRect.fromLTRBR(
    114,
    42,
    166,
    88,
    const Radius.circular(4),
  );
  static const _plugHoles = [
    Rect.fromLTRB(126, 56, 135, 66),
    Rect.fromLTRB(145, 56, 154, 66),
  ];
  static final _plugBody = RRect.fromLTRBR(
    100,
    88,
    180,
    152,
    const Radius.circular(14),
  );
  static const _cableFrom = Offset(140, 152);
  static const _cableTo = Offset(140, 196);

  /// The lines a lost link is crossed out with: the unwatched cup's a point
  /// higher — 14 units at the 14 points of the mark column. Over the plug it
  /// is three quarters as long; over Wi-Fi it runs up to where the cup's
  /// would, and its lower end is 12 units shorter. The plug's line runs on
  /// up to where the Wi-Fi's ends, by the owner's word of 2026-10-14:
  /// «верхний правый конец черты у plugCrossed надо поднять», and, when the
  /// first try raised the end alone, «он должен быть 45 градусов».
  static const _plugGone = (Offset(86, 172), Offset(212, 46));

  /// The ring the window's signs stand in, and what goes in it.
  static const _ringCentre = Offset(140, 121);

  /// [AgentSign.bypass] in its 256 square: the barrier, the arc over it and
  /// the arrow's head at its end.
  static final _bypassBarrier = RRect.fromLTRBR(
    114,
    128,
    142,
    232,
    const Radius.circular(12),
  );
  static final _bypassArc = Path()
    ..moveTo(36, 214)
    ..cubicTo(36, 40, 220, 40, 220, 196);
  static final _bypassHead = Path()
    ..moveTo(176, 168)
    ..lineTo(220, 224)
    ..lineTo(252, 160);
  static const _ringRadius = 74.0;
  static const _mismatchRadius = 72.0;
  static final _tickInRing = Path()
    ..moveTo(104, 123)
    ..lineTo(130, 149)
    ..lineTo(178, 99);

  /// The pencil, lying along its own axis before it is turned to stand on
  /// its point.
  static final _pencilBody = RRect.fromLTRBR(
    -70,
    -20,
    44,
    20,
    const Radius.circular(6),
  );
  static final _pencilTip = Path()
    ..moveTo(44, -20)
    ..lineTo(84, 0)
    ..lineTo(44, 20);

  /// The hourglass's two rounded bulbs, meeting at a neck in the middle.
  static final _glass = Path()
    ..moveTo(94, 59)
    ..cubicTo(94, 96.2, 133, 105.5, 133, 121)
    ..cubicTo(133, 136.5, 94, 145.8, 94, 183)
    ..lineTo(186, 183)
    ..cubicTo(186, 145.8, 147, 136.5, 147, 121)
    ..cubicTo(147, 105.5, 186, 96.2, 186, 59)
    ..close();

  /// The bin: its lid, the handle on the lid, and its body narrowing down.
  static final _binLid = RRect.fromLTRBR(
    72,
    57,
    208,
    75,
    const Radius.circular(7),
  );
  static final _binHandle = Path()
    ..moveTo(118, 61)
    ..lineTo(118, 45)
    ..lineTo(162, 45)
    ..lineTo(162, 61);
  static final _binBody = Path()
    ..moveTo(90, 83)
    ..lineTo(101, 197)
    ..lineTo(179, 197)
    ..lineTo(190, 83)
    ..close();
  static const _wifiGone = (Offset(80, 178), Offset(212, 46));

  /// Wi-Fi: the dot, and the radii of the two arcs about it.
  static const _wifiDot = Offset(140, 170);
  static const _wifiArcs = [58.0, 106.0];

  /// The emulator: a phone upright in the frame, as tall as the plug and
  /// its cable, and on its screen the angles code is written between.
  static final _emulatorBody = RRect.fromLTRBR(
    94,
    40,
    186,
    202,
    const Radius.circular(18),
  );
  static final _emulatorAngles = Path()
    ..moveTo(127, 99)
    ..lineTo(107, 121)
    ..lineTo(127, 143)
    ..moveTo(153, 99)
    ..lineTo(173, 121)
    ..lineTo(153, 143);

  /// The radio: its dot in the middle, and the radii of the arcs on either
  /// side of it.
  static const _radioDot = Offset(140, 121);
  static const _radioArcs = [46.0, 78.0];

  static final _shackle = Path()
    ..moveTo(108, 110)
    ..lineTo(108, 94)
    ..arcToPoint(const Offset(172, 94), radius: const Radius.circular(32))
    ..lineTo(172, 110);
  static final _padlock = RRect.fromLTRBR(
    91,
    111,
    189,
    181,
    const Radius.circular(14),
  );
  static const _keyhole = Offset(140, 142);

  /// The triangle a little larger than the square's middle would have it, so
  /// that its rounded corners do not leave it a size smaller than the rest.
  static final _warning = _rounded(const [
    Offset(140, 38),
    Offset(228, 196),
    Offset(52, 196),
  ], 34);
  static const _warningBarTop = Offset(140, 100);
  static const _warningBarFoot = Offset(140, 146);
  static const _warningDot = Offset(140, 172);

  /// The bubble of [AgentSign.comment]: as wide as the [AgentSign.warning]
  /// triangle, its tail down from the bottom edge left of the middle.
  static final _comment = Path()
    ..moveTo(88, 60)
    ..lineTo(192, 60)
    ..arcToPoint(const Offset(218, 86), radius: const Radius.circular(26))
    ..lineTo(218, 136)
    ..arcToPoint(const Offset(192, 162), radius: const Radius.circular(26))
    ..lineTo(130, 162)
    ..lineTo(92, 198)
    ..lineTo(102, 162)
    ..lineTo(88, 162)
    ..arcToPoint(const Offset(62, 136), radius: const Radius.circular(26))
    ..lineTo(62, 86)
    ..arcToPoint(const Offset(88, 60), radius: const Radius.circular(26))
    ..close();

  /// The two mountains of [AgentSign.peak], on the foot of the frame.
  static final _peak = Path()
    ..moveTo(62, 196)
    ..lineTo(106, 108)
    ..lineTo(134, 150)
    ..lineTo(168, 46)
    ..lineTo(218, 196)
    ..close();

  static final _play = Path()
    ..moveTo(110, 62)
    ..lineTo(196, 121)
    ..lineTo(110, 180)
    ..close();

  /// The two bars of [AgentSign.pause], as tall as [_play] with its stroke,
  /// around the middle of the square.
  static final _pauseBars = [
    RRect.fromLTRBR(92, 56, 126, 186, const Radius.circular(10)),
    RRect.fromLTRBR(154, 56, 188, 186, const Radius.circular(10)),
  ];

  /// The gauge of [AgentSign.gauge]: its ring's middle and radius, as wide
  /// as [_clockRim] less the stroke it gains; its ink from 58 to 183 down,
  /// 60 to 220 across, around the middle of the square. Its lines are a
  /// step heavier than the heaviest of the signs in lines beside it,
  /// [AgentSign.chart] and [AgentSign.plusMinus] at 18, for three quarters of
  /// a ring hold less ink than a whole one: at 12 points it is then not
  /// paler than [AgentSign.clock] or the solid [AgentSign.phone] above it,
  /// in the light theme as in the dark.
  static const _gaugeAt = Offset(140, 138);
  static const _gaugeRim = 70.0;
  static const _gaugeStroke = 20.0;
  static const _gaugeNeedle = 58.0;
  static const _gaugeHub = 19.0;

  /// The rows of [AgentSign.queue]: where each stands.
  static const _queueRows = [66.0, 121.0, 176.0];

  /// The person of [AgentSign.login]: the head, and the shoulders the upper
  /// half of an oval, a gap between them. Left of the middle, to leave room
  /// for the round arrow at the right of their foot, which the person is
  /// cut away around.
  static const _loginHead = Offset(110, 62);
  static const _loginHeadRadius = 38.0;
  static final _loginShoulders = Rect.fromCenter(
    center: const Offset(110, 179),
    width: 154,
    height: 128,
  );

  /// The round arrow of [AgentSign.login]: three quarters of a ring from its
  /// left round over the top to its foot, and a head there pointing back
  /// left.
  static const _loginTurn = Offset(197, 158);
  static const _loginTurnRadius = 38.0;

  /// The stop: a square a little smaller than the triangle is tall, since a
  /// square fills its height and the triangle does not.
  static final _stop = RRect.fromLTRBR(
    92,
    73,
    188,
    169,
    const Radius.circular(14),
  );

  /// The back sheet, upright, and how far down and to the right of it the
  /// front one lies.
  static final _sheet = RRect.fromLTRBR(
    81,
    47,
    169,
    165,
    const Radius.circular(14),
  );
  static const _sheetShift = Offset(30, 30);

  /// The two links, laid along the square's rising diagonal.
  static final _links = [
    RRect.fromLTRBR(-76, -24, 12, 24, const Radius.circular(24)),
    RRect.fromLTRBR(-12, -24, 76, 24, const Radius.circular(24)),
  ];

  /// The magnifier's lens, and the end of the handle that comes out of its
  /// rim down to the right.
  static const _lens = Offset(124, 105);
  static const _lensRadius = 52.0;
  static const _handleEnd = Offset(205, 186);

  /// The eraser, laid along the square's falling diagonal with its rubber end
  /// down to the left, where it stands, and how far that end runs; and the
  /// line it rubs, a point to the right of where the sheet first drew it.
  static const _eraserAt = Offset(148, 108);
  static final _eraser = RRect.fromLTRBR(
    -62,
    -26,
    62,
    26,
    const Radius.circular(12),
  );
  static const _rubber = Rect.fromLTRB(-62, -26, -14, 26);
  static const _rubbedFrom = Offset(78, 194);
  static const _rubbedTo = Offset(142, 194);

  /// A chevron pointing up, and one down, both centred on the frame's middle;
  /// [AgentSign.larger] and [AgentSign.smaller] shift them apart.
  static final _chevronUp = Path()
    ..moveTo(98, 141)
    ..lineTo(140, 101)
    ..lineTo(182, 141);
  static final _chevronDown = Path()
    ..moveTo(98, 101)
    ..lineTo(140, 141)
    ..lineTo(182, 101);

  /// The person of [AgentSign.person]: the head of [AgentSign.login]'s, a
  /// little smaller, and the upper half of an oval for the shoulders, a gap
  /// between them, the two in the middle of the frame.
  static const _personHead = Offset(140, 84);
  static const _personHeadRadius = 34.0;
  static final _personShoulders = Rect.fromCenter(
    center: const Offset(140, 193),
    width: 140,
    height: 120,
  );

  /// The rings of [AgentSign.branch]: the trunk's top and foot, and the
  /// branch's at the upper right, and the radius of each.
  static const _branchTop = Offset(104, 64);
  static const _branchFoot = Offset(104, 178);
  static const _branchSide = Offset(176, 64);
  static const _branchRing = 18.0;

  /// The line of [AgentSign.branch] from under its side ring down into the
  /// trunk.
  static final _branchBend = Path()
    ..moveTo(_branchSide.dx, _branchSide.dy + _branchRing)
    ..cubicTo(_branchSide.dx, 126, _branchTop.dx, 112, _branchTop.dx, 150);

  /// The rings of [AgentSign.pullRequest]: the trunk's top and foot at the
  /// left, the request's foot at the right, and the radius of each.
  static const _pullTop = Offset(92, 64);
  static const _pullFoot = Offset(92, 186);
  static const _pullSide = Offset(188, 186);
  static const _pullRing = 18.0;

  /// The line of [AgentSign.pullRequest] from over its right ring up and
  /// left to the arrow, and the arrow's head pointing at the trunk.
  static final _pullLine = Path()
    ..moveTo(_pullSide.dx, _pullSide.dy - _pullRing)
    ..lineTo(_pullSide.dx, 100)
    ..quadraticBezierTo(_pullSide.dx, 64, 152, 64)
    ..lineTo(128, 64);
  static final _pullHead = Path()
    ..moveTo(154, 38)
    ..lineTo(128, 64)
    ..lineTo(154, 90);

  /// The round of the signs of a request's state, and the tick cut out of
  /// [AgentSign.reviewApproved].
  static const _reviewRing = 66.0;
  static final _reviewTick = Path()
    ..moveTo(105, 124)
    ..lineTo(130, 149)
    ..lineTo(175, 97);

  /// The rings of [AgentSign.reviewMerged], the trunk's at the left and the
  /// request's at the right, and the line from one into the other.
  static const _mergedTop = Offset(101, 70);
  static const _mergedFoot = Offset(101, 172);
  static const _mergedSide = Offset(182, 128);
  static const _mergedRing = 21.0;
  static final _mergedLine = Path()
    ..moveTo(_mergedTop.dx, _mergedTop.dy + _mergedRing)
    ..quadraticBezierTo(108, 128, _mergedSide.dx - _mergedRing, 128);

  /// The ring of [AgentSign.commit] and the reach of its line either side.
  static const _commitAt = Offset(140, 121);
  static const _commitRing = 36.0;
  static const _commitReach = 76.0;

  /// The axes of [AgentSign.chart] and the line that climbs over them.
  static final _chartAxes = Path()
    ..moveTo(64, 48)
    ..lineTo(64, 196)
    ..lineTo(216, 196);
  static final _chartLine = Path()
    ..moveTo(92, 160)
    ..lineTo(128, 112)
    ..lineTo(160, 140)
    ..lineTo(208, 68);

  /// The body of [AgentSign.chip], the square cut out of it, and where its
  /// pins stand along each side.
  static final _chipBody = RRect.fromLTRBR(
    84,
    65,
    196,
    177,
    const Radius.circular(14),
  );
  static final _chipCore = RRect.fromLTRBR(
    116,
    97,
    164,
    145,
    const Radius.circular(6),
  );
  static const _chipPins = [104.0, 140.0, 176.0];
  static const _chipPinsDown = [85.0, 121.0, 157.0];
  static const _chipPin = 22.0;

  /// The board of [AgentSign.memory], the chips cut out of it, and its pins,
  /// three on either side of the key in the middle. The board and the pins
  /// with their round ends stand in the middle of the frame, top to bottom,
  /// as a sign beside words must ([signsBesideWords]).
  static final _memoryBoard = RRect.fromLTRBR(
    62,
    78,
    218,
    136,
    const Radius.circular(10),
  );
  static final _memoryChips = [
    for (final left in [80.0, 124.0, 168.0])
      RRect.fromLTRBR(left, 94, left + 32, 120, const Radius.circular(4)),
  ];
  static const _memoryPins = [80.0, 100.0, 120.0, 160.0, 180.0, 200.0];
  static const _memoryPin = 22.0;

  /// The card of [AgentSign.heldFull] and the lines in it: the left end, the
  /// height and the right end of each, and how thick it is.
  static final _heldCard = RRect.fromLTRBR(
    67,
    56,
    213,
    186,
    const Radius.circular(26),
  );
  static const _heldCardLines = [
    (102.0, 97.0, 144.0, 16.0),
    (102.0, 143.0, 130.0, 22.0),
    (164.0, 143.0, 178.0, 22.0),
  ];

  /// The rows of [AgentSign.heldCompact]: where each stands.
  static const _heldRows = [67.0, 121.0, 175.0];

  /// The chips of [AgentSign.heldLine].
  static final _heldChips = [
    for (final (left, top, right) in [
      (60.0, 73.0, 120.0),
      (138.0, 73.0, 220.0),
      (60.0, 133.0, 142.0),
      (160.0, 133.0, 220.0),
    ])
      RRect.fromLTRBR(left, top, right, top + 36, const Radius.circular(18)),
  ];

  /// The bars of [AgentSign.bars]: where each stands and how high it is.
  static final _bars = [
    for (final (left, top) in [(66.0, 110.0), (120.0, 48.0), (174.0, 82.0)])
      RRect.fromLTRBR(left, top, left + 40, 196, const Radius.circular(8)),
  ];

  /// The body of [AgentSign.phone], its screen and the dot under it.
  static final _phoneBody = RRect.fromLTRBR(
    94,
    37,
    186,
    205,
    const Radius.circular(18),
  );
  static final _phoneScreen = RRect.fromLTRBR(
    106,
    58,
    174,
    168,
    const Radius.circular(4),
  );
  static const _phoneDot = Offset(140, 186);

  /// The two lines of [AgentSign.checklist]: where each stands.
  static const _checklistRows = [80.0, 160.0];

  /// The three rounds of the crown of [AgentSign.tree], and its trunk.
  static const _treeCrown = [
    (Offset(104, 116), 38.0),
    (Offset(176, 116), 38.0),
    (Offset(140, 78), 44.0),
  ];
  static const _treeTop = Offset(140, 120);
  static const _treeFoot = Offset(140, 205);

  /// The plus of [AgentSign.plusMinus] and the minus under it.
  static const _plusAt = Offset(140, 82);
  static const _plusReach = 46.0;
  static const _minusAt = 180.0;

  /// The globe's rim, its meridian and its equator, the rim's width.
  static const _globeAt = Offset(140, 140);
  static const _globeRim = 76.0;
  static final _meridian = Rect.fromCenter(
    center: _globeAt,
    width: 64,
    height: 2 * _globeRim,
  );

  /// The funnel's corners: the rim across the top, the cone down to the
  /// spout, the spout's end cut on the slant.
  static final _funnel = _rounded(const [
    Offset(68, 60),
    Offset(212, 60),
    Offset(158, 126),
    Offset(158, 178),
    Offset(122, 194),
    Offset(122, 126),
  ], 10);

  /// The order's two arrows: up on the left, down on the right, their
  /// heads as wide as the up arrow's, over the funnel's height.
  static final _sort = Path()
    ..moveTo(98, 192)
    ..lineTo(98, 58)
    ..moveTo(62, 94)
    ..lineTo(98, 58)
    ..lineTo(134, 94)
    ..moveTo(182, 58)
    ..lineTo(182, 192)
    ..moveTo(146, 156)
    ..lineTo(182, 192)
    ..lineTo(218, 156);

  static const _sliderFrom = 66.0;
  static const _sliderTo = 214.0;
  static const _knobs = [Offset(104, 71), Offset(172, 121), Offset(122, 171)];

  /// A polygon whose every corner is bent round: the sides stop [cut] short
  /// of it and a curve through the corner joins them.
  static Path _rounded(List<Offset> corners, double cut) {
    final path = Path();
    for (final (index, corner) in corners.indexed) {
      final before = corners[(index - 1) % corners.length];
      final after = corners[(index + 1) % corners.length];
      final into =
          corner + (before - corner) / (before - corner).distance * cut;
      final out = corner + (after - corner) / (after - corner).distance * cut;
      if (index == 0) {
        path.moveTo(into.dx, into.dy);
      } else {
        path.lineTo(into.dx, into.dy);
      }
      path.quadraticBezierTo(corner.dx, corner.dy, out.dx, out.dy);
    }
    return path..close();
  }

  /// The tag of [AgentSign.code], in [paint] of a width.
  void _codeTag(Canvas canvas, Paint Function(double width) paint) {
    canvas
      ..drawPath(_codeLeft, paint(13))
      ..drawPath(_codeRight, paint(13))
      ..drawLine(_codeStroke.$1, _codeStroke.$2, paint(13));
  }

  static final _githubMark = _hostMark(_githubPath);
  static final _gitlabMark = _hostMark(_gitlabPath);

  /// A host's mark, traced in a square of 24, laid over the square
  /// [AgentSign.info]'s round and its line fill.
  static Path _hostMark(Path traced) {
    const side = 2 * _ringRadius + 14;
    return traced.transform(
      (Matrix4.identity()
            ..translateByDouble(
              _ringCentre.dx - side / 2,
              _ringCentre.dy - side / 2,
              0,
              1,
            )
            ..scaleByDouble(side / 24, side / 24, 1, 1))
          .storage,
    );
  }

  /// GitHub's mark in a 24-unit square, Simple Icons' path (CC0), line for
  /// line.
  static final _githubPath = Path()
    ..moveTo(12, 0.297)
    ..cubicTo(5.37, 0.297, 0, 5.67, 0, 12.297)
    ..cubicTo(0, 17.6, 3.438, 22.097, 8.205, 23.682)
    ..cubicTo(8.805, 23.795, 9.025, 23.424, 9.025, 23.105)
    ..cubicTo(9.025, 22.82, 9.015, 22.065, 9.01, 21.065)
    ..cubicTo(5.672, 21.789, 4.968, 19.455, 4.968, 19.455)
    ..cubicTo(4.422, 18.07, 3.633, 17.7, 3.633, 17.7)
    ..cubicTo(2.546, 16.956, 3.717, 16.971, 3.717, 16.971)
    ..cubicTo(4.922, 17.055, 5.555, 18.207, 5.555, 18.207)
    ..cubicTo(6.625, 20.042, 8.364, 19.512, 9.05, 19.205)
    ..cubicTo(9.158, 18.429, 9.467, 17.9, 9.81, 17.6)
    ..cubicTo(7.145, 17.3, 4.344, 16.268, 4.344, 11.67)
    ..cubicTo(4.344, 10.36, 4.809, 9.29, 5.579, 8.45)
    ..cubicTo(5.444, 8.147, 5.039, 6.927, 5.684, 5.274)
    ..cubicTo(5.684, 5.274, 6.689, 4.952, 8.984, 6.504)
    ..cubicTo(9.944, 6.237, 10.964, 6.105, 11.984, 6.099)
    ..cubicTo(13.004, 6.105, 14.024, 6.237, 14.984, 6.504)
    ..cubicTo(17.264, 4.952, 18.269, 5.274, 18.269, 5.274)
    ..cubicTo(18.914, 6.927, 18.509, 8.147, 18.389, 8.45)
    ..cubicTo(19.154, 9.29, 19.619, 10.36, 19.619, 11.67)
    ..cubicTo(19.619, 16.28, 16.814, 17.295, 14.144, 17.59)
    ..cubicTo(14.564, 17.95, 14.954, 18.686, 14.954, 19.81)
    ..cubicTo(14.954, 21.416, 14.939, 22.706, 14.939, 23.096)
    ..cubicTo(14.939, 23.411, 15.149, 23.786, 15.764, 23.666)
    ..cubicTo(20.565, 22.092, 24, 17.592, 24, 12.297)
    ..cubicTo(24, 5.67, 18.627, 0.297, 12, 0.297);

  /// GitLab's mark in a 24-unit square, Simple Icons' path (CC0), line for
  /// line.
  static final _gitlabPath = Path()
    ..moveTo(23.6004, 9.5927)
    ..lineTo(23.5667, 9.5065)
    ..lineTo(20.3, 0.9814)
    ..arcToPoint(
      Offset(19.9638, 0.5764),
      radius: Radius.elliptical(0.851, 0.851),
      clockwise: false,
    )
    ..arcToPoint(
      Offset(18.9641, 0.6303),
      radius: Radius.elliptical(0.8748, 0.8748),
      clockwise: false,
    )
    ..arcToPoint(
      Offset(18.6741, 1.0702),
      radius: Radius.elliptical(0.8748, 0.8748),
      clockwise: false,
    )
    ..lineTo(16.4686, 7.8182)
    ..lineTo(7.5375, 7.8182)
    ..lineTo(5.3318, 1.0702)
    ..arcToPoint(
      Offset(5.0418, 0.629),
      radius: Radius.elliptical(0.8573, 0.8573),
      clockwise: false,
    )
    ..arcToPoint(
      Offset(4.0421, 0.5753),
      radius: Radius.elliptical(0.8748, 0.8748),
      clockwise: false,
    )
    ..arcToPoint(
      Offset(3.7059, 0.9802),
      radius: Radius.elliptical(0.8585, 0.8585),
      clockwise: false,
    )
    ..lineTo(0.4332, 9.5015)
    ..lineTo(0.4007, 9.5877)
    ..arcToPoint(
      Offset(2.4126, 16.5982),
      radius: Radius.elliptical(6.0657, 6.0657),
      clockwise: false,
    )
    ..lineTo(2.4239, 16.6069)
    ..lineTo(2.4539, 16.6282)
    ..lineTo(7.4299, 20.3546)
    ..lineTo(9.8919, 22.2179)
    ..lineTo(11.3914, 23.35)
    ..arcToPoint(
      Offset(12.6111, 23.35),
      radius: Radius.elliptical(1.0085, 1.0085),
      clockwise: false,
    )
    ..lineTo(14.1106, 22.2179)
    ..lineTo(16.5725, 20.3546)
    ..lineTo(21.5785, 16.6057)
    ..lineTo(21.591, 16.5957)
    ..arcToPoint(
      Offset(23.6004, 9.5927),
      radius: Radius.elliptical(6.0682, 6.0682),
      clockwise: false,
    )
    ..close();

  /// The eyes and the smile of [AgentSign.finder], in [paint] of a width.
  void _finderFace(Canvas canvas, Paint Function(double width) paint) {
    for (final (from, to) in _finderEyes) {
      canvas.drawLine(from, to, paint(16));
    }
    canvas.drawPath(_finderSmile, paint(14));
  }

  static final _bolt = Path()
    ..moveTo(158, 37)
    ..lineTo(84, 133)
    ..lineTo(132, 133)
    ..lineTo(118, 205)
    ..lineTo(196, 105)
    ..lineTo(146, 105)
    ..close();

  Paint get _fill => Paint()..color = colour;

  Paint _stroke(double width, [Color? ink]) => Paint()
    ..color = ink ?? colour
    ..style = PaintingStyle.stroke
    ..strokeWidth = width
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..save()
      ..scale(size.width / _frame.width, size.height / _frame.height)
      ..translate(-_frame.left, -_frame.top);
    // A kind's sign drawn smaller than its box, grown about its own middle
    // to fill it as the bug and the peak do (task 324).
    if (_fits[sign] case (:final middle, :final scale)) {
      canvas
        ..translate(_frame.center.dx, _frame.center.dy)
        ..scale(scale)
        ..translate(-middle.dx, -middle.dy);
    }
    if (style == SignStyle.cups && _isCupDrawn(sign)) {
      _paintCup(canvas);
      canvas.restore();
      return;
    }
    switch (sign) {
      case AgentSign.cup:
        _upright(canvas, accent);
        _head(canvas, blink: _blink(_moment));
      case AgentSign.unwatched:
        // The robot whole and the cut along the line taken out of it in one
        // layer, as the crossed cup was.
        canvas.saveLayer(_frame.inflate(16), Paint());
        _upright(canvas, colour);
        _head(canvas);
        canvas
          ..drawLine(
            _slashFrom,
            _slashTo,
            _stroke(_cutStroke)..blendMode = BlendMode.clear,
          )
          ..restore()
          ..drawLine(_slashFrom, _slashTo, _stroke(_slashStroke, accent));
      case AgentSign.ringing:
        _rings(canvas, _stalkStroke);
        _upright(canvas, lamp);
        _head(canvas);
      case AgentSign.failedRinging:
        _rings(canvas, _stalkStroke);
        _upright(canvas, lamp);
        _head(canvas, crossed: true);
      case AgentSign.stuck:
        _interfered(canvas, (canvas) {
          canvas.drawPath(_hookedStalk, _stroke(13));
          _head(canvas);
        });
      case AgentSign.windowed || AgentSign.windowedRinging:
        canvas
          ..drawRRect(_window, _stroke(_windowStroke))
          ..save()
          ..translate(_inWindowAt.dx, _inWindowAt.dy)
          ..scale(_inWindowScale)
          ..translate(-_inWindowFrom.dx, -_inWindowFrom.dy);
        if (sign == AgentSign.windowedRinging) {
          _rings(canvas, _inWindowStroke);
          _upright(canvas, lamp, _inWindowStroke);
          _head(canvas, eye: _inWindowEye);
        } else {
          _upright(canvas, accent, _inWindowStroke);
          _head(canvas, eye: _inWindowEye, blink: _blink(_moment));
        }
        canvas.restore();
      case AgentSign.waiting:
        _bent(canvas, _turn(_moment));
        _head(canvas);
      case AgentSign.failed:
        _bent(canvas, _turn(_moment));
        _head(canvas, crossed: true);
      case AgentSign.asleep:
        _bent(canvas, 0);
        _head(canvas, shut: true, wink: _wink(_moment));
      case AgentSign.ended:
        canvas.drawLine(_stalkFoot, _bendAt, _stroke(_stalkStroke));
        _head(canvas, shut: true);
      case AgentSign.folder:
        canvas
          ..save()
          ..translate(_folderFoot.dx, _folderFoot.dy)
          ..scale(_folderScale)
          ..translate(-_folderFoot.dx, -_folderFoot.dy)
          // In a layer of its own, so that the edge cuts the folder and not
          // what it stands on.
          ..saveLayer(_frame.inflate(16), Paint())
          ..drawPath(_folder, _stroke(12 / _folderScale))
          ..drawPath(_folder, _fill)
          ..drawLine(
            _folderEdgeFrom,
            _folderEdgeTo,
            _stroke(12 / _folderScale)..blendMode = BlendMode.clear,
          )
          ..restore()
          ..restore();
      case AgentSign.tag:
        // Solid, the hole cut through: the owner's word of 2026-10-21,
        // «сделай значки папки и ярлыка сплошными».
        canvas
          ..drawPath(_tag, _stroke(12))
          ..drawPath(_tagSolid, _fill);
      case AgentSign.gear:
        canvas
          ..drawPath(_gear, _stroke(12))
          ..drawCircle(_gearMiddle, _gearHole, _stroke(12));
      case AgentSign.power:
        canvas
          ..drawArc(
            _ring,
            -math.pi / 2 + _ringGap,
            2 * math.pi - 2 * _ringGap,
            false,
            _stroke(16),
          )
          ..drawLine(_barTop, _barFoot, _stroke(16));
      case AgentSign.pin || AgentSign.pinned:
        canvas
          ..translate(_pinAt.dx, _pinAt.dy)
          ..rotate(_pinTilt)
          // The filled one keeps its outline too, so it is as large.
          ..drawPath(_pinHead, _stroke(12))
          ..drawLine(Offset.zero, const Offset(0, _pinPoint), _stroke(12));
        if (sign == AgentSign.pinned) canvas.drawPath(_pinHead, _fill);
      case AgentSign.tick:
        canvas.drawPath(_tick, _stroke(18));
      case AgentSign.calendar:
        canvas
          ..drawRRect(_calendarPage, _stroke(14))
          ..drawLine(
            Offset(_calendarPage.left, _calendarHeading),
            Offset(_calendarPage.right, _calendarHeading),
            _stroke(14),
          );
        for (final x in _calendarRings) {
          canvas.drawLine(Offset(x, 42), Offset(x, 76), _stroke(16));
        }
        for (final day in _calendarDays) {
          canvas.drawCircle(day, 10, _fill);
        }
      case AgentSign.clock:
        canvas
          ..drawCircle(_clockAt, _clockRim, _stroke(16))
          ..drawLine(_clockAt, const Offset(140, 78), _stroke(16))
          ..drawLine(_clockAt, const Offset(172, 138), _stroke(16));
      case AgentSign.plus:
        canvas
          ..drawLine(const Offset(140, 61), const Offset(140, 181), _stroke(18))
          ..drawLine(
            const Offset(80, 121),
            const Offset(200, 121),
            _stroke(18),
          );
      case AgentSign.error:
        canvas
          ..drawCircle(_ringCentre, _ringRadius, _stroke(14))
          ..drawLine(const Offset(140, 81), const Offset(140, 129), _stroke(16))
          ..drawCircle(const Offset(140, 159), 10, _fill);
      case AgentSign.mismatch:
        _arcArrow(canvas, math.pi * 0.95, math.pi * 0.75);
        _arcArrow(canvas, -math.pi * 0.05, math.pi * 0.75);
        canvas
          ..drawLine(const Offset(140, 95), const Offset(140, 131), _stroke(16))
          ..drawCircle(const Offset(140, 155), 9, _fill);
      case AgentSign.tickRing:
        canvas
          ..drawCircle(_ringCentre, _ringRadius, _stroke(14))
          ..drawPath(_tickInRing, _stroke(16));
      case AgentSign.pauseRing:
        canvas
          ..drawCircle(_ringCentre, _ringRadius, _stroke(14))
          ..drawLine(const Offset(122, 95), const Offset(122, 147), _stroke(16))
          ..drawLine(
            const Offset(158, 95),
            const Offset(158, 147),
            _stroke(16),
          );
      case AgentSign.info:
        canvas
          ..drawCircle(_ringCentre, _ringRadius, _stroke(14))
          ..drawLine(
            const Offset(140, 113),
            const Offset(140, 161),
            _stroke(16),
          )
          ..drawCircle(const Offset(140, 83), 10, _fill);
      case AgentSign.bypass:
        // Drawn in a 256 square, as the owner saw it on the mock-up, set in
        // the frame.
        canvas
          ..save()
          ..translate(_frame.left, _frame.top)
          ..scale(_frame.width / 256)
          ..drawRRect(_bypassBarrier, _fill)
          ..drawPath(_bypassArc, _stroke(26))
          ..drawPath(_bypassHead, _stroke(26))
          ..restore();
      case AgentSign.pencil:
        canvas
          ..translate(145, 116)
          ..rotate(3 * math.pi / 4)
          ..drawRRect(_pencilBody, _stroke(14))
          ..drawLine(const Offset(-42, -20), const Offset(-42, 20), _stroke(12))
          ..drawPath(_pencilTip, _stroke(14))
          ..drawCircle(const Offset(78, 0), 5, _fill);
      case AgentSign.more:
        canvas
          ..drawCircle(const Offset(92, 121), 15, _fill)
          ..drawCircle(const Offset(140, 121), 15, _fill)
          ..drawCircle(const Offset(188, 121), 15, _fill);
      case AgentSign.swatch:
        canvas.drawCircle(_ringCentre, _ringRadius, _fill);
      case AgentSign.swatchRing:
        canvas.drawCircle(_ringCentre, _ringRadius - 10, _stroke(20));
      // Bolder than the arrows of [AgentSign.mismatch], by the owner's word of
      // 2026-10-30 on the buttons of the task list: «линии пожирнее».
      case AgentSign.undo:
        _arcArrow(canvas, math.pi * 0.75, -math.pi * 1.5, width: 20);
      case AgentSign.repeat:
        _arcArrow(canvas, -math.pi * 0.95, math.pi * 0.7, width: 18);
        _arcArrow(canvas, math.pi * 0.05, math.pi * 0.7, width: 18);
      case AgentSign.bolt:
        canvas.drawPath(_bolt, _fill);
      case AgentSign.alarm:
        canvas
          ..drawCircle(_alarmAt, _alarmRim, _stroke(16))
          ..drawLine(_alarmAt, _alarmAround(_alarmRim * 0.55, 0), _stroke(16))
          ..drawLine(
            _alarmAt,
            _alarmAround(_alarmRim * 0.45, 2 * math.pi / 3),
            _stroke(16),
          );
        for (final side in const [-1.0, 1.0]) {
          final angle = side * _alarmBellAngle;
          // A half disc, its flat side to the face, bulging away from it.
          final out = math.atan2(-math.cos(angle), math.sin(angle));
          canvas
            ..drawArc(
              Rect.fromCircle(
                center: _alarmAround(_alarmRim + _alarmBellsOut, angle),
                radius: _alarmBell,
              ),
              out - math.pi / 2,
              math.pi,
              true,
              _fill,
            )
            ..drawLine(
              _alarmAround(_alarmRim + 4, side * _alarmLegAngle),
              _alarmAround(_alarmRim + 18, side * _alarmLegAngle),
              _stroke(16),
            );
        }
      case AgentSign.sectionsApart:
        canvas
          ..drawRRect(_sectionAbove, _stroke(12))
          ..drawRRect(_sectionBeside, _fill);
      case AgentSign.sectionsInside:
        canvas
          ..drawRRect(_sectionAround, _stroke(12))
          ..drawRRect(_sectionWithin, _fill);
      case AgentSign.code:
        canvas.drawRRect(_window, _stroke(_windowStroke));
        _codeTag(canvas, _stroke);
      case AgentSign.codeSolid:
        // As [AgentSign.finderSolid] is solid: the tag cut through.
        canvas
          ..saveLayer(_frame.inflate(8), Paint())
          ..drawRRect(_window.inflate(_windowStroke / 2), _fill);
        _codeTag(
          canvas,
          (width) => _stroke(width)..blendMode = BlendMode.clear,
        );
        canvas.restore();
      case AgentSign.grip:
        canvas
          ..drawLine(const Offset(72, 101), const Offset(208, 101), _stroke(16))
          ..drawLine(
            const Offset(72, 141),
            const Offset(208, 141),
            _stroke(16),
          );
      case AgentSign.hourglass:
        canvas
          ..drawLine(const Offset(78, 49), const Offset(202, 49), _stroke(14))
          ..drawLine(const Offset(78, 193), const Offset(202, 193), _stroke(14))
          ..drawPath(_glass, _stroke(12))
          ..clipPath(_glass)
          ..drawRect(const Rect.fromLTRB(56, 155, 224, 190), _fill);
      case AgentSign.bin:
        // In a layer of its own, so that the slits cut the bin and not what
        // it stands on.
        canvas
          ..saveLayer(_frame.inflate(8), Paint())
          ..drawRRect(_binLid, _fill)
          ..drawPath(_binHandle, _stroke(12))
          ..drawPath(_binBody, _fill)
          ..drawLine(
            const Offset(120, 107),
            const Offset(122, 173),
            _stroke(12)..blendMode = BlendMode.clear,
          )
          ..drawLine(
            const Offset(160, 107),
            const Offset(158, 173),
            _stroke(12)..blendMode = BlendMode.clear,
          )
          ..restore();
      case AgentSign.up:
        canvas.drawPath(_arrowUp, _stroke(18));
      case AgentSign.down:
        canvas
          ..translate(0, _turnOverAt)
          ..scale(1, -1)
          ..drawPath(_arrowUp, _stroke(18));
      case AgentSign.upload:
        canvas.drawPath(_upload, _stroke(16));
      case AgentSign.eye:
        canvas
          ..drawPath(_eye, _stroke(12))
          ..drawCircle(_pupil, 25, _fill);
      case AgentSign.eyeShut:
        canvas.drawPath(_eyeShut, _stroke(12));
      case AgentSign.robot:
        canvas
          ..drawRRect(_robotHead, _stroke(14))
          ..drawLine(_antennaFoot, _antennaTop, _stroke(12))
          ..drawCircle(_antennaKnob, 11, _fill);
        for (final eye in _robotEyes) {
          canvas.drawCircle(eye, 14, _fill);
        }
      case AgentSign.robotAsleep:
        canvas
          ..drawRRect(_robotHead, _stroke(14))
          ..drawPath(_bowedStalk, _stroke(12))
          ..drawCircle(_bowedKnob, 11, _fill);
        for (final eye in _robotEyes) {
          canvas.drawPath(
            Path()
              ..moveTo(eye.dx - 17, eye.dy - 3)
              ..quadraticBezierTo(eye.dx, eye.dy + 14, eye.dx + 17, eye.dy - 3),
            _stroke(11),
          );
        }
      case AgentSign.robotStaring:
        canvas
          ..drawRRect(_robotHead, _stroke(14))
          ..drawLine(_antennaFoot, _antennaTop, _stroke(12))
          ..drawCircle(_antennaKnob, 11, _fill);
        _staring(canvas, _robotEyes, 22, 9);
      case AgentSign.viewer:
        // Solid, as wide as the frame it was, with the list cut out of it:
        // the owner's word of 2026-10-21, «сделай его сплошным, а не
        // контурным».
        final hole = Paint()..blendMode = BlendMode.clear;
        canvas
          ..saveLayer(_frame.inflate(8), Paint())
          ..drawRRect(_window.inflate(_windowStroke / 2), _fill);
        for (final line in _listLines) {
          canvas
            ..drawCircle(Offset(_listDot, line), 8, hole)
            ..drawLine(
              Offset(_listFrom, line),
              Offset(_listTo, line),
              _stroke(12)..blendMode = BlendMode.clear,
            );
        }
        canvas.restore();
      case AgentSign.shell:
        canvas
          ..drawRRect(_window, _stroke(_windowStroke))
          ..drawPath(Path()..addPolygon(_promptChevron, false), _stroke(14))
          ..drawLine(_promptCursor.$1, _promptCursor.$2, _stroke(14));
      case AgentSign.shellSolid || AgentSign.shellLit:
        // As [AgentSign.viewer] is solid: the prompt cut through.
        final cut = _stroke(14)..blendMode = BlendMode.clear;
        canvas
          ..saveLayer(_frame.inflate(8), Paint())
          ..drawRRect(_window.inflate(_windowStroke / 2), _fill)
          ..drawPath(Path()..addPolygon(_promptChevron, false), cut)
          ..drawLine(_promptCursor.$1, _promptCursor.$2, cut);
        if (sign == AgentSign.shellLit) {
          canvas
            ..drawCircle(
              _shellLamp,
              _shellLampRadius + _shellLampGap,
              Paint()..blendMode = BlendMode.clear,
            )
            ..drawCircle(_shellLamp, _shellLampRadius, Paint()..color = accent);
        }
        canvas.restore();
      case AgentSign.finder:
        canvas
          ..drawRRect(_window, _stroke(_windowStroke))
          ..save()
          ..clipRRect(_window)
          ..drawPath(_finderProfile, _stroke(10))
          ..restore();
        _finderFace(canvas, _stroke);
      case AgentSign.finderSolid:
        // As [AgentSign.shellSolid] is solid: the face cut through.
        Paint cut(double width) => _stroke(width)..blendMode = BlendMode.clear;
        canvas
          ..saveLayer(_frame.inflate(8), Paint())
          ..drawRRect(_window.inflate(_windowStroke / 2), _fill)
          ..drawPath(_finderProfile, cut(12));
        _finderFace(canvas, cut);
        canvas.restore();
      case AgentSign.lid:
        canvas
          ..drawRRect(_flatHead, _stroke(14))
          ..drawLine(const Offset(140, 104), const Offset(140, 80), _stroke(12))
          ..drawCircle(const Offset(140, 70), 11, _fill);
        _staring(canvas, _flatEyes, 19, 8);
      case AgentSign.plug:
        _plug(canvas);
      case AgentSign.plugCrossed:
        _crossedOut(canvas, _plug, _plugGone);
      case AgentSign.wifi:
        _wifi(canvas);
      case AgentSign.wifiCrossed:
        _crossedOut(canvas, _wifi, _wifiGone);
      case AgentSign.emulator:
        canvas
          ..drawRRect(_emulatorBody, _stroke(12))
          ..drawPath(_emulatorAngles, _stroke(12));
      case AgentSign.radio:
        canvas.drawCircle(_radioDot, 18, _fill);
        for (final radius in _radioArcs) {
          for (final start in const [-math.pi / 4, 3 * math.pi / 4]) {
            canvas.drawArc(
              Rect.fromCircle(center: _radioDot, radius: radius),
              start,
              math.pi / 2,
              false,
              _stroke(16),
            );
          }
        }
      case AgentSign.padlock:
        canvas
          ..drawPath(_shackle, _stroke(14))
          ..drawRRect(_padlock, _stroke(14))
          ..drawCircle(_keyhole, 12, _fill);
      case AgentSign.padlockSolid:
        _padlockSolid(canvas);
      case AgentSign.padlockCrossed:
        _crossedOut(canvas, _padlockSolid, _wifiGone);
      case AgentSign.warning:
        canvas
          ..drawPath(_warning, _stroke(14))
          ..drawLine(_warningBarTop, _warningBarFoot, _stroke(16))
          ..drawCircle(_warningDot, 10, _fill);
      case AgentSign.reviewMerged:
        canvas
          ..drawCircle(_mergedTop, _mergedRing, _stroke(17))
          ..drawCircle(_mergedFoot, _mergedRing, _stroke(17))
          ..drawCircle(_mergedSide, _mergedRing, _stroke(17))
          ..drawLine(
            _mergedTop.translate(0, _mergedRing),
            _mergedFoot.translate(0, -_mergedRing),
            _stroke(17),
          )
          ..drawPath(_mergedLine, _stroke(17));
      case AgentSign.reviewClosed:
        canvas
          ..drawCircle(_ringCentre, _reviewRing, _stroke(17))
          ..drawLine(const Offset(94, 167), const Offset(186, 75), _stroke(17));
      case AgentSign.reviewDraft:
        for (var dash = 0; dash < 6; dash++) {
          canvas.drawArc(
            Rect.fromCircle(center: _ringCentre, radius: _reviewRing),
            dash * math.pi / 3,
            math.pi / 6.5,
            false,
            _stroke(17),
          );
        }
      case AgentSign.reviewRunning:
        canvas
          ..drawArc(
            Rect.fromCircle(center: _ringCentre, radius: _reviewRing),
            -math.pi / 2,
            math.pi * 1.45,
            false,
            _stroke(20),
          )
          ..drawCircle(_ringCentre, 18, _fill);
      case AgentSign.reviewApproved:
        canvas
          ..saveLayer(_frame.inflate(8), Paint())
          ..drawCircle(_ringCentre, 76, _fill)
          ..drawPath(_reviewTick, _stroke(19)..blendMode = BlendMode.clear)
          ..restore();
      case AgentSign.reviewOpen:
        canvas.drawCircle(_ringCentre, _reviewRing, _stroke(17));
      case AgentSign.cross:
        canvas
          ..drawLine(const Offset(88, 69), const Offset(192, 173), _stroke(18))
          ..drawLine(const Offset(192, 69), const Offset(88, 173), _stroke(18));
      case AgentSign.comment:
        canvas.drawPath(_comment, _stroke(16));
      case AgentSign.play:
        // Filled and outlined both, so that its corners are round.
        canvas
          ..drawPath(_play, _fill)
          ..drawPath(_play, _stroke(16));
      case AgentSign.pause:
        for (final bar in _pauseBars) {
          canvas.drawRRect(bar, _fill);
        }
      case AgentSign.gauge:
        canvas
          ..drawArc(
            Rect.fromCircle(center: _gaugeAt, radius: _gaugeRim),
            math.pi * 5 / 6,
            math.pi * 4 / 3,
            false,
            _stroke(_gaugeStroke),
          )
          ..drawLine(
            _gaugeAt,
            _gaugeAt + Offset.fromDirection(-math.pi / 4, _gaugeNeedle),
            _stroke(_gaugeStroke),
          )
          ..drawCircle(_gaugeAt, _gaugeHub, _fill);
      case AgentSign.queue:
        for (final (at, row) in _queueRows.indexed) {
          canvas
            ..drawCircle(Offset(76, row), at == 0 ? 19 : 13, _fill)
            ..drawLine(Offset(116, row), Offset(208, row), _stroke(18));
        }
      case AgentSign.login:
        final tip = _loginTurn + const Offset(-30, _loginTurnRadius);
        canvas
          ..saveLayer(_frame.inflate(48), Paint())
          ..drawCircle(_loginHead, _loginHeadRadius, _fill)
          ..drawArc(_loginShoulders, math.pi, math.pi, true, _fill)
          ..drawCircle(_loginTurn, 66, Paint()..blendMode = BlendMode.clear)
          ..drawArc(
            Rect.fromCircle(center: _loginTurn, radius: _loginTurnRadius),
            math.pi,
            math.pi * 1.5,
            false,
            _stroke(22)..strokeCap = StrokeCap.butt,
          )
          ..drawPath(
            Path()
              ..moveTo(tip.dx, tip.dy)
              ..lineTo(tip.dx + 31, tip.dy - 23)
              ..lineTo(tip.dx + 31, tip.dy + 23)
              ..close(),
            _fill,
          )
          ..restore();
      case AgentSign.stop:
        canvas.drawRRect(_stop, _fill);
      case AgentSign.copy:
        // The back sheet cut away around the front one, so that the two read
        // as two even where they lie this close.
        final front = _sheet.shift(_sheetShift);
        canvas
          ..saveLayer(_frame.inflate(8), Paint())
          ..drawRRect(_sheet, _stroke(12))
          ..drawRRect(front.inflate(10), Paint()..blendMode = BlendMode.clear)
          ..restore()
          ..drawRRect(front, _stroke(12));
      case AgentSign.link:
        canvas
          ..translate(_frame.center.dx, _frame.center.dy)
          ..rotate(-math.pi / 4);
        for (final link in _links) {
          canvas.drawRRect(link, _stroke(14));
        }
      case AgentSign.wrench:
      case AgentSign.debt:
        final hole = Paint()..blendMode = BlendMode.clear;
        canvas
          ..saveLayer(_frame.inflate(8), Paint())
          ..translate(_frame.center.dx, _frame.center.dy)
          ..rotate(math.pi / 4)
          ..drawLine(const Offset(0, -20), const Offset(0, 72), _stroke(26))
          ..drawCircle(const Offset(0, -44), 38, _fill)
          // The jaw, open upward, and the round of its throat.
          ..drawRRect(
            RRect.fromLTRBR(-13, -92, 13, -48, const Radius.circular(3)),
            hole,
          )
          ..drawCircle(const Offset(0, -48), 13, hole)
          ..restore();
      case AgentSign.sparkles:
        canvas
          ..drawPath(_sparkleLarge, _fill)
          ..drawPath(_sparkleSmall, _fill);
      case AgentSign.peak:
        // Filled and outlined both, so that its corners are round.
        canvas
          ..drawPath(_peak, _fill)
          ..drawPath(_peak, _stroke(16));
      case AgentSign.bug:
        final cut = _stroke(10)
          ..blendMode = BlendMode.clear
          ..strokeCap = StrokeCap.butt;
        canvas.saveLayer(_frame.inflate(8), Paint());
        for (final (from, to) in _bugLegs) {
          canvas.drawLine(from, to, _stroke(18));
        }
        for (final (from, to) in _bugFeelers) {
          canvas.drawLine(from, to, _stroke(14));
        }
        canvas
          ..drawCircle(_bugHead, _bugHeadRadius, _fill)
          ..drawOval(_bugBody, _fill)
          // The seam of the wing cases.
          ..drawLine(const Offset(140, 96), const Offset(140, 212), cut)
          ..restore();
      case AgentSign.magnifier:
        canvas
          ..drawCircle(_lens, _lensRadius, _stroke(16))
          ..drawLine(
            _lens + const Offset(math.sqrt1_2, math.sqrt1_2) * _lensRadius,
            _handleEnd,
            _stroke(22),
          );
      case AgentSign.eraser:
        canvas
          ..drawLine(_rubbedFrom, _rubbedTo, _stroke(10))
          ..translate(_eraserAt.dx, _eraserAt.dy)
          ..rotate(-math.pi / 4)
          ..drawRRect(_eraser, _stroke(12))
          ..clipRRect(_eraser)
          ..drawRect(_rubber, _fill);
      case AgentSign.person:
        canvas
          ..drawCircle(_personHead, _personHeadRadius, _fill)
          ..drawArc(_personShoulders, math.pi, math.pi, true, _fill);
      case AgentSign.branch:
        canvas
          ..drawCircle(_branchTop, _branchRing, _stroke(14))
          ..drawCircle(_branchFoot, _branchRing, _stroke(14))
          ..drawCircle(_branchSide, _branchRing, _stroke(14))
          ..drawLine(
            _branchTop.translate(0, _branchRing),
            _branchFoot.translate(0, -_branchRing),
            _stroke(14),
          )
          ..drawPath(_branchBend, _stroke(14));
      case AgentSign.pullRequest:
        canvas
          ..drawCircle(_pullTop, _pullRing, _stroke(14))
          ..drawCircle(_pullFoot, _pullRing, _stroke(14))
          ..drawCircle(_pullSide, _pullRing, _stroke(14))
          ..drawLine(
            _pullTop.translate(0, _pullRing),
            _pullFoot.translate(0, -_pullRing),
            _stroke(14),
          )
          ..drawPath(_pullLine, _stroke(14))
          ..drawPath(_pullHead, _stroke(14)..strokeJoin = StrokeJoin.round);
      case AgentSign.commit:
        canvas
          ..drawCircle(_commitAt, _commitRing, _stroke(14))
          ..drawLine(
            _commitAt.translate(-_commitReach, 0),
            _commitAt.translate(-_commitRing, 0),
            _stroke(14),
          )
          ..drawLine(
            _commitAt.translate(_commitRing, 0),
            _commitAt.translate(_commitReach, 0),
            _stroke(14),
          );
      case AgentSign.chart:
        canvas
          ..drawPath(_chartAxes, _stroke(14))
          ..drawPath(_chartLine, _stroke(18)..strokeJoin = StrokeJoin.round);
      case AgentSign.chip:
        for (final at in _chipPins) {
          canvas
            ..drawLine(
              Offset(at, _chipBody.top - _chipPin),
              Offset(at, _chipBody.top),
              _stroke(12),
            )
            ..drawLine(
              Offset(at, _chipBody.bottom),
              Offset(at, _chipBody.bottom + _chipPin),
              _stroke(12),
            );
        }
        for (final at in _chipPinsDown) {
          canvas
            ..drawLine(
              Offset(_chipBody.left - _chipPin, at),
              Offset(_chipBody.left, at),
              _stroke(12),
            )
            ..drawLine(
              Offset(_chipBody.right, at),
              Offset(_chipBody.right + _chipPin, at),
              _stroke(12),
            );
        }
        canvas
          ..saveLayer(_frame.inflate(16), Paint())
          ..drawRRect(_chipBody, _fill)
          ..drawRRect(_chipCore, _fill..blendMode = BlendMode.clear)
          ..restore();
      case AgentSign.github:
        canvas.drawPath(_githubMark, _fill);
      case AgentSign.gitlab:
        canvas.drawPath(_gitlabMark, _fill);
      case AgentSign.memory:
        for (final at in _memoryPins) {
          canvas.drawLine(
            Offset(at, _memoryBoard.bottom),
            Offset(at, _memoryBoard.bottom + _memoryPin),
            _stroke(12),
          );
        }
        canvas.saveLayer(_frame.inflate(16), Paint());
        canvas.drawRRect(_memoryBoard, _fill);
        for (final chip in _memoryChips) {
          canvas.drawRRect(chip, _fill..blendMode = BlendMode.clear);
        }
        canvas.restore();
      case AgentSign.heldFull:
        canvas.drawRRect(_heldCard, _stroke(16));
        for (final (left, y, right, thick) in _heldCardLines) {
          canvas.drawLine(Offset(left, y), Offset(right, y), _stroke(thick));
        }
      case AgentSign.heldCompact:
        for (final y in _heldRows) {
          canvas
            ..drawLine(Offset(72, y), Offset(148, y), _stroke(25))
            ..drawLine(Offset(196, y), Offset(208, y), _stroke(25));
        }
      case AgentSign.heldLine:
        for (final chip in _heldChips) {
          canvas.drawRRect(chip, _fill);
        }
      case AgentSign.bars:
        for (final bar in _bars) {
          canvas.drawRRect(bar, _fill);
        }
      case AgentSign.phone:
        canvas
          ..saveLayer(_frame.inflate(16), Paint())
          ..drawRRect(_phoneBody, _fill)
          ..drawRRect(_phoneScreen, _fill..blendMode = BlendMode.clear)
          ..drawCircle(_phoneDot, 8, _fill..blendMode = BlendMode.clear)
          ..restore();
      case AgentSign.checklist:
        for (final at in _checklistRows) {
          canvas
            ..drawPath(
              Path()
                ..moveTo(60, at)
                ..lineTo(80, at + 20)
                ..lineTo(112, at - 22),
              _stroke(16)..strokeJoin = StrokeJoin.round,
            )
            ..drawLine(Offset(136, at), Offset(220, at), _stroke(16));
        }
      case AgentSign.tree:
        canvas.drawLine(
          _treeTop,
          _treeFoot,
          _stroke(22)..strokeCap = StrokeCap.butt,
        );
        for (final (at, radius) in _treeCrown) {
          canvas.drawCircle(at, radius, _fill);
        }
      case AgentSign.plusMinus:
        canvas
          ..drawLine(
            _plusAt.translate(-_plusReach, 0),
            _plusAt.translate(_plusReach, 0),
            _stroke(18),
          )
          ..drawLine(
            _plusAt.translate(0, -_plusReach),
            _plusAt.translate(0, _plusReach),
            _stroke(18),
          )
          ..drawLine(
            Offset(_plusAt.dx - _plusReach, _minusAt),
            Offset(_plusAt.dx + _plusReach, _minusAt),
            _stroke(18),
          );
      case AgentSign.globe:
        canvas
          ..drawCircle(_globeAt, _globeRim, _stroke(14))
          ..drawOval(_meridian, _stroke(12))
          ..drawLine(
            _globeAt.translate(-_globeRim, 0),
            _globeAt.translate(_globeRim, 0),
            _stroke(12),
          );
      case AgentSign.larger:
        canvas
          ..drawPath(_chevronUp.shift(const Offset(0, -46)), _stroke(16))
          ..drawPath(_chevronDown.shift(const Offset(0, 46)), _stroke(16));
      case AgentSign.smaller:
        canvas
          ..drawPath(_chevronDown.shift(const Offset(0, -46)), _stroke(16))
          ..drawPath(_chevronUp.shift(const Offset(0, 46)), _stroke(16));
      case AgentSign.funnel:
        canvas.drawPath(_funnel, _stroke(16));
      case AgentSign.sort:
        canvas.drawPath(_sort, _stroke(16));
      case AgentSign.sliders:
        // Each knob stands in a gap cut out of its line, so that it reads as
        // a knob on the line rather than a bead threaded on it.
        canvas.saveLayer(_frame.inflate(8), Paint());
        for (final knob in _knobs) {
          canvas
            ..drawLine(
              Offset(_sliderFrom, knob.dy),
              Offset(_sliderTo, knob.dy),
              _stroke(12),
            )
            ..drawCircle(knob, 27, Paint()..blendMode = BlendMode.clear)
            ..drawCircle(knob, 17, _fill);
        }
        canvas.restore();
    }
    canvas.restore();
  }

  void _plug(Canvas canvas) {
    canvas
      ..drawRRect(_plugTip, _stroke(10))
      ..drawRRect(_plugBody, _fill)
      ..drawLine(_cableFrom, _cableTo, _stroke(14));
    for (final hole in _plugHoles) {
      canvas.drawRect(hole, _fill);
    }
  }

  void _wifi(Canvas canvas) {
    canvas.drawCircle(_wifiDot, 16, _fill);
    for (final radius in _wifiArcs) {
      canvas.drawArc(
        Rect.fromCircle(center: _wifiDot, radius: radius),
        -3 * math.pi / 4,
        math.pi / 2,
        false,
        _stroke(18),
      );
    }
  }

  /// An arc of [_mismatchRadius] about the middle, from [start] through
  /// [sweep], with an arrowhead where it ends, in lines [width] wide.
  void _arcArrow(
    Canvas canvas,
    double start,
    double sweep, {
    double width = 14,
  }) {
    canvas.drawArc(
      Rect.fromCircle(center: _ringCentre, radius: _mismatchRadius),
      start,
      sweep,
      false,
      _stroke(width),
    );
    final end = start + sweep;
    final out = Offset(math.cos(end), math.sin(end));
    final tip = _ringCentre + out * _mismatchRadius;
    final back = tip - Offset(-out.dy, out.dx) * sweep.sign * 26;
    canvas.drawPath(
      Path()
        ..moveTo(back.dx + out.dx * 22, back.dy + out.dy * 22)
        ..lineTo(tip.dx, tip.dy)
        ..lineTo(back.dx - out.dx * 22, back.dy - out.dy * 22),
      _stroke(width),
    );
  }

  /// The rows' robot's head, its eyes open or shut to slits. [blink] is how
  /// open the open eyes stand, from 1 down; [eye] how large they are; [wink]
  /// how far the left of the shut eyes stands open, from its slit at 0 to the
  /// open eye at 1.
  ///
  /// On a dark ground the head is solid and the eyes cut out of it: holes
  /// rather than strokes in the ground's colour, for the reason the cup's
  /// prompt is. On a light one, [hollow], the head is an outline over a pale
  /// wash of its colour and the eyes are solid: the cut-out eyes there read
  /// as light holes in a dark head, the dark theme's negative, by the
  /// owner's word of 2026-11-13, «мне не нравится значки роботов в светлой
  /// теме. они выглядят просто как негативы темной темы», and his pick of
  /// the sheet that evening, «3 на форме Б».
  void _head(
    Canvas canvas, {
    bool shut = false,
    bool crossed = false,
    double blink = 1,
    double eye = _faceEye,
    double wink = 0,
  }) {
    final eyes = crossed
        ? _crossedEyes
        : _eyes(shut: shut, blink: blink, eye: eye, wink: wink);
    if (!hollow) {
      canvas.drawPath(
        Path()
          ..fillType = PathFillType.evenOdd
          ..addRRect(_face)
          ..addPath(eyes, Offset.zero),
        _fill,
      );
      return;
    }
    canvas
      ..drawRRect(
        _face,
        Paint()..color = colour.withValues(alpha: colour.a * _washAlpha),
      )
      ..drawRRect(_face.deflate(_outline / 2), _stroke(_outline))
      ..drawPath(eyes, Paint()..color = _eyeColour);
  }

  /// How thick the light theme's head is drawn round, and how much of its
  /// colour washes the inside of it: the sheet's «Б».
  static const _outline = 17.0;
  static const _washAlpha = 0.22;

  /// The light theme's eyes: the robot's colour taken a step toward black,
  /// «сделай глазки чуть потемнее у всех» (the owner, 2026-11-13). A quarter
  /// of the way for the green, «у зеленого глаза ок»; an eighth for the
  /// orange and the yellow, which a quarter took out of their hue, «у
  /// оранжевого и желтого слишком темные. из-за этого они перестают быть
  /// оранжевыми и желтыми»; and none for a grey, «у серого глаза верни
  /// обратно». The robot's colour says which it is.
  Color get _eyeColour {
    final hsl = HSLColor.fromColor(colour);
    final shade = hsl.saturation < _greyUnder
        ? 0.0
        : hsl.hue >= 15 && hsl.hue < 65
        ? 0.125
        : 0.25;
    return Color.lerp(colour, const Color(0xFF000000), shade)!;
  }

  /// Under this saturation a robot's colour is a grey: the ended robot's, the
  /// stopped one's and a button's.
  static const _greyUnder = 0.15;

  /// The eyes crossed out, each a cross of two round-ended bars laid
  /// corner to corner over where the open eye stands: the robot of a turn
  /// an API error ended.
  static final Path _crossedEyes = () {
    final into = Path();
    for (final at in _faceEyes) {
      final bar = Path()
        ..addRRect(
          RRect.fromRectAndRadius(
            Rect.fromCenter(
              center: Offset.zero,
              width: 2 * _crossReach * math.sqrt2 + _crossWidth,
              height: _crossWidth,
            ),
            const Radius.circular(_crossWidth / 2),
          ),
        );
      Path turned(double angle) => bar.transform(
        (Matrix4.translationValues(at.dx, at.dy, 0)..rotateZ(angle)).storage,
      );
      into.addPath(
        Path.combine(
          PathOperation.union,
          turned(math.pi / 4),
          turned(-math.pi / 4),
        ),
        Offset.zero,
      );
    }
    return into;
  }();

  /// How far each arm of a crossed eye reaches from its middle along either
  /// axis, and how thick it is.
  static const _crossReach = 14.0;
  static const _crossWidth = 10.0;

  /// The eyes of [_head], as shapes to fill or to cut.
  Path _eyes({
    required bool shut,
    required double blink,
    required double eye,
    required double wink,
  }) {
    final into = Path();
    for (final (index, at) in _faceEyes.indexed) {
      if (shut) {
        final open = index == 0 ? wink : 0.0;
        final width = _lerp(_slit.width, 2 * eye, open);
        final height = _lerp(_slit.height, 2 * eye, open);
        into.addRRect(
          RRect.fromRectAndRadius(
            Rect.fromCenter(
              center: at.translate(0, _slitDrop * (1 - open)),
              width: width,
              height: height,
            ),
            Radius.circular(math.min(width, height) / 2),
          ),
        );
      } else {
        into.addOval(
          Rect.fromCenter(center: at, width: 2 * eye, height: 2 * eye * blink),
        );
      }
    }
    return into;
  }

  /// The antenna upright with its knob in [knob]'s colour, or on a light
  /// ground in the robot's own ([_knob]).
  void _upright(Canvas canvas, Color knob, [double width = _stalkStroke]) =>
      canvas
        ..drawLine(_stalkFoot, _stalkTop, _stroke(width))
        ..drawCircle(_stalkKnob, _knobRadius, Paint()..color = _knob(knob));

  /// The antenna bent, its end turned [turn] across from leaning right, and
  /// its knob in the accent, or on a light ground in the robot's own colour.
  void _bent(Canvas canvas, double turn) => canvas
    ..drawLine(_stalkFoot, _bendAt, _stroke(_stalkStroke))
    ..save()
    ..translate(_bendAt.dx, _bendAt.dy)
    ..rotate(turn)
    ..drawLine(Offset.zero, _bentEnd, _stroke(_stalkStroke))
    ..drawCircle(_bentKnob, _knobRadius, Paint()..color = _knob(accent))
    ..restore();

  /// The colour of a robot's knob: [own] on a dark ground, and on a light one
  /// the colour of the robot's eyes, the green robot's lamp green and the
  /// yellow one's yellow, by the owner's word of 2026-11-13, «сделай
  /// у зеленого фонарик тоже зеленым, у желтого желтый и т.д.», and then
  /// «фонарик сделай цветом глаз».
  Color _knob(Color own) => hollow ? _eyeColour : own;

  /// The rings of a call about the knob, in the accent, each dimming twice
  /// at the start of the cycle and the far one a moment after the near, and
  /// lit between: by the owner's word of 2026-10-19, «верни волны
  /// призывающему значку, когда он в покое». That morning they were gone
  /// between the flashes, his «у призывающего в спокойном режиме убери
  /// волны», which this takes back.
  void _rings(Canvas canvas, double width) {
    for (final (order, radius) in _callRings.indexed) {
      final lit = _flash(_moment, order * 0.03);
      final paint = _stroke(width, accent.withValues(alpha: accent.a * lit));
      final box = Rect.fromCircle(center: _stalkKnob, radius: radius);
      canvas
        ..drawArc(box, -_callSpread, 2 * _callSpread, false, paint)
        ..drawArc(box, math.pi - _callSpread, 2 * _callSpread, false, paint);
    }
  }

  /// Two staring eyes: a ring each and a pupil in it.
  void _staring(Canvas canvas, List<Offset> eyes, double ring, double pupil) {
    for (final eye in eyes) {
      canvas
        ..drawCircle(eye, ring, _stroke(9))
        ..drawCircle(eye, pupil, _fill);
    }
  }

  /// [ink] as it is drawn, or, for the few broken frames of its cycle, as a
  /// set losing its signal draws it: bands of it slid sideways and holes
  /// of snow bitten out. Coarse on purpose, the owner's «нужен крупный шум»:
  /// at 14 points a finer noise only made the sign blink.
  void _interfered(Canvas canvas, void Function(Canvas) ink) {
    final moment = _moment;
    if (moment == null || moment < _glitchFrom || moment >= _glitchTo) {
      ink(canvas);
      return;
    }
    final frame = ((moment - _glitchFrom) / _glitchStep).floor();
    final dice = math.Random(frame * 7919);
    final room = _frame.inflate(40);
    canvas.saveLayer(room, Paint());
    for (var top = room.top; top < room.bottom;) {
      final height = 18 + dice.nextDouble() * 34;
      final shift = dice.nextBool()
          ? 0.0
          : (dice.nextBool() ? 1 : -1) * (14 + dice.nextDouble() * 22);
      canvas
        ..save()
        ..clipRect(Rect.fromLTRB(room.left, top, room.right, top + height))
        ..translate(shift, 0);
      ink(canvas);
      canvas.restore();
      top += height;
    }
    final snow = Paint()..blendMode = BlendMode.clear;
    for (var hole = 0; hole < 7; hole++) {
      final size = Size(
        26 + dice.nextDouble() * 60,
        10 + dice.nextDouble() * 8,
      );
      canvas.drawRect(
        Offset(
              _frame.left + dice.nextDouble() * (_frame.width - size.width),
              _frame.top + dice.nextDouble() * (_frame.height - size.height),
            ) &
            size,
        snow,
      );
    }
    canvas.restore();
  }

  /// How open the blinking eyes stand at [moment]: shut to a slit for a
  /// moment at the start of each cycle, open the rest of it. They stay shut
  /// three tenths of a second: by the owner's words of 2026-10-19, «не
  /// открываются медленнее, а закрыты чуть дольше» and «у моргающего -
  /// поменяй на 0,3».
  static double _blink(double? moment) => _keyed(moment, const [
    (0, 1),
    (0.03, 0.12),
    (0.105, 0.12),
    (0.135, 1),
    (1, 1),
  ]);

  /// How open the sleeping robot's left eye stands at [moment]: snapped open
  /// in a tenth of a second at the start of the beat, held a moment, and let
  /// shut over a second, ten times slower — shut again by the time the
  /// calling robot's rings rest, the longest move of the beat.
  static double _wink(double? moment) => _keyed(moment, const [
    (0, 0),
    (0.025, 1),
    (0.05, 1),
    (_winkShut, 0),
    (1, 0),
  ]);

  /// Where in its beat the sleeping robot's eye is shut again.
  static const _winkShut = 0.3;

  static double _lerp(double from, double to, double t) =>
      from + (to - from) * t;

  /// How lit a ring stands at [moment], [delay] into the cycle later than the
  /// cycle itself: two flashes, and lit again for the rest of it.
  static double _flash(double? moment, double delay) => _keyed(
    moment == null ? null : (moment - delay) % 1,
    const [(0, 1), (0.04, 0.15), (0.1, 1), (0.16, 0.15), (0.24, 1), (1, 1)],
  );

  /// How far across the waiting robot's antenna stands at [moment]: over to
  /// the left at the start of the cycle, back to the right at its middle.
  /// Each swing takes three fifths of a second of the eight.
  static double _turn(double? moment) =>
      _swing *
      Curves.easeInOut.transform(
        _keyed(moment, const [
          (0, 0),
          (0.075, 1),
          (0.5, 1),
          (0.575, 0),
          (1, 0),
        ]),
      );

  /// The value [keys] give at [moment], straight between the two either side
  /// of it; their first value at rest.
  static double _keyed(double? moment, List<(double, double)> keys) {
    if (moment == null) return keys.first.$2;
    for (var next = 1; next < keys.length; next++) {
      final (to, end) = keys[next];
      if (moment <= to) {
        final (from, start) = keys[next - 1];
        return start + (end - start) * (moment - from) / (to - from);
      }
    }
    return keys.last.$2;
  }

  /// [link] crossed out the way the unwatched robot is: cut away along the line
  /// on both its sides, and the thin line over the cut.
  void _crossedOut(
    Canvas canvas,
    void Function(Canvas) link,
    (Offset, Offset) line,
  ) {
    final (from, to) = line;
    canvas.saveLayer(_frame.inflate(8), Paint());
    link(canvas);
    canvas
      ..drawLine(from, to, _stroke(_cutStroke)..blendMode = BlendMode.clear)
      ..restore()
      ..drawLine(from, to, _stroke(_slashStroke, accent));
  }

  /// [AgentSign.padlockSolid]: the outlined padlock's shackle over its body
  /// filled out to the outline's outer edge, the keyhole cut through.
  void _padlockSolid(Canvas canvas) {
    canvas
      ..saveLayer(_frame.inflate(8), Paint())
      ..drawPath(_shackle, _stroke(14))
      ..drawRRect(_padlock.inflate(7), _fill)
      ..drawCircle(_keyhole, 13, Paint()..blendMode = BlendMode.clear)
      ..drawLine(
        _keyhole,
        _keyhole + const Offset(0, 22),
        _stroke(10)..blendMode = BlendMode.clear,
      )
      ..restore();
  }

  /// The signs [SignStyle.cups] draws as cups: the states of a session and
  /// the Sleep block's modes. Every other sign is the same at any choice.
  static bool _isCupDrawn(AgentSign sign) => switch (sign) {
    AgentSign.cup ||
    AgentSign.ringing ||
    AgentSign.unwatched ||
    AgentSign.stuck ||
    AgentSign.windowed ||
    AgentSign.windowedRinging ||
    AgentSign.waiting ||
    AgentSign.failedRinging ||
    AgentSign.failed ||
    AgentSign.asleep ||
    AgentSign.ended ||
    AgentSign.robot ||
    AgentSign.robotAsleep ||
    AgentSign.robotStaring ||
    AgentSign.lid => true,
    _ => false,
  };

  /// The cup of the app's icon in the same canvas: the body, the handle, and
  /// the prompt's chevron and cursor that are cut out of the body.
  static final _cupBody = Path()
    ..moveTo(60, 92)
    ..lineTo(173, 92)
    ..lineTo(173, 171)
    ..arcToPoint(const Offset(148, 196), radius: const Radius.circular(25))
    ..lineTo(85, 196)
    ..arcToPoint(const Offset(60, 171), radius: const Radius.circular(25))
    ..close();
  static final _cupHandle = Path()
    ..moveTo(172, 105)
    ..lineTo(185, 105)
    ..arcToPoint(const Offset(185, 159), radius: const Radius.circular(27))
    ..lineTo(172, 159);
  static final _cupChevron = Path()
    ..moveTo(84, 122)
    ..lineTo(103, 139)
    ..lineTo(84, 156);
  static const _cupCursor = (Offset(122, 158), Offset(146, 158));

  /// The two wisps of steam over the cup.
  static const _cupSteam = [
    (Offset(100, 52), Offset(100, 72)),
    (Offset(132, 52), Offset(132, 72)),
  ];

  /// The arcs of a ringing cup, round the middle of its rim.
  static final _cupRingNear = Rect.fromCircle(
    center: const Offset(116.5, 92),
    radius: 26,
  );
  static final _cupRingFar = Rect.fromCircle(
    center: const Offset(116.5, 92),
    radius: 48,
  );

  /// The stuck robot's hooked antenna is a question cut out of the cup where
  /// its prompt stands, and a dot under it.
  static final _cupQuestion = Path()
    ..moveTo(100, 124)
    ..arcToPoint(const Offset(133, 124), radius: const Radius.circular(16.5))
    ..quadraticBezierTo(133, 137, 116.5, 143)
    ..lineTo(116.5, 152);
  static const _cupQuestionDot = Offset(116.5, 173);

  /// The eyes of the Sleep block's cups, where the prompt stands.
  static const _cupEyes = [Offset(95, 140), Offset(138, 140)];

  /// The lid of the lidded cup: a bar over the rim and a knob on it.
  static const _cupLid = (Offset(52, 76), Offset(181, 76));
  static const _cupLidKnob = Offset(116.5, 62);

  /// How much bigger than the rows' cups the Sleep block's cups stand, and
  /// the middle of each, outline and lid included, that goes to the middle of
  /// the square.
  static const _cupEyedGrowth = 1.15;
  static const _cupEyedMiddle = Offset(136, 144);
  static const _cupLiddedMiddle = Offset(132, 127);

  /// Where the waiting cup's drop hangs, and how wide it is.
  static const _dropAt = 84.0;
  static const _dropHalf = 12.0;

  Paint _cutPaint(double width) =>
      _stroke(width, const Color(0xFF000000))..blendMode = BlendMode.clear;

  /// The cup's body and handle, solid: every cup has them so but the Sleep
  /// block's, which are outlines.
  void _cupSolid(Canvas canvas) => canvas
    ..drawPath(_cupBody, _fill)
    ..drawPath(_cupHandle, _stroke(16));

  /// The cup solid and its prompt cut out of it, in a layer of its own; the
  /// cursor too unless it is [cursor] false.
  void _cup(Canvas canvas, {bool cursor = true}) {
    canvas.saveLayer(_frame.inflate(30), Paint());
    _cupSolid(canvas);
    canvas.drawPath(_cupChevron, _cutPaint(12));
    if (cursor) {
      canvas.drawLine(
        _cupCursor.$1,
        _cupCursor.$2,
        _stroke(12, const Color(0xFF000000))..blendMode = BlendMode.dstOut,
      );
    }
    canvas.restore();
  }

  /// The wisps of steam in [ink], [width] thick, lifted by [rise] and [alpha] as
  /// opaque.
  void _cupSteamIn(
    Canvas canvas,
    Color ink, {
    double rise = 0,
    double alpha = 1,
    double width = 12,
  }) {
    for (final (from, to) in _cupSteam) {
      canvas.drawLine(
        from.translate(0, -rise),
        to.translate(0, -rise),
        _stroke(width, ink.withValues(alpha: ink.a * alpha)),
      );
    }
  }

  /// How far the working cup's steam has gone up, and how much of it is left:
  /// up and fading at the start of the beat, back after it.
  (double, double) get _cupRising {
    final moment = _moment ?? 1;
    return moment < 0.2
        ? (18 * moment / 0.2, 1 - moment / 0.2)
        : moment < 0.3
        ? (0, (moment - 0.2) / 0.1)
        : (0, 1);
  }

  /// The arcs of a call over the cup, flashing as the robot's rings do.
  void _cupRings(Canvas canvas, double width) {
    for (final (order, box) in [_cupRingNear, _cupRingFar].indexed) {
      final lit = _flash(_moment, order * 0.03);
      canvas.drawArc(
        box,
        math.pi * 1.25,
        math.pi / 2,
        false,
        _stroke(width, accent.withValues(alpha: accent.a * lit)),
      );
    }
  }

  /// The cup solid with a question cut out of it, and its steam.
  void _questioningCup(Canvas canvas) {
    canvas.saveLayer(_frame.inflate(30), Paint());
    _cupSolid(canvas);
    canvas
      ..drawPath(_cupQuestion, _cutPaint(13))
      ..drawCircle(_cupQuestionDot, 9, Paint()..blendMode = BlendMode.clear)
      ..restore();
    // Grey like the working cup's, by the owner's word of 2026-10-29.
    _cupSteamIn(canvas, steam);
  }

  /// The cup in a window, smaller, with its steam or its rings.
  void _windowedCup(Canvas canvas) {
    const scale = 0.6;
    canvas
      ..drawRRect(_window, _stroke(_windowStroke))
      ..save()
      ..translate(93, 75)
      ..scale(scale)
      ..translate(-60, -46);
    _cupSolid(canvas);
    if (sign == AgentSign.windowedRinging) {
      _cupRings(canvas, 9.5 / scale);
    } else {
      final (rise, alpha) = _cupRising;
      _cupSteamIn(canvas, steam, rise: rise, alpha: alpha, width: 9.5 / scale);
    }
    canvas.restore();
  }

  /// A drop hanging at [_dropAt], its tip at [tip], its belly at [base] and
  /// [half] wide.
  Path _drop(double tip, double base, double half) => Path()
    ..moveTo(_dropAt, tip)
    ..cubicTo(
      _dropAt + half * 1.1,
      tip + (base - tip) * 0.45,
      _dropAt + half,
      base,
      _dropAt,
      base,
    )
    ..cubicTo(
      _dropAt - half,
      base,
      _dropAt - half * 1.1,
      tip + (base - tip) * 0.45,
      _dropAt,
      tip,
    )
    ..close();

  /// The cup upside down, its prompt cut out, and the drop at its rim: it
  /// swells, lets go and falls, and a new one grows.
  void _waitingCup(Canvas canvas) {
    canvas
      ..saveLayer(_frame.inflate(8), Paint())
      ..translate(0, 245)
      ..scale(1, -1);
    _cupSolid(canvas);
    canvas
      ..translate(2 * 116.5, 0)
      ..scale(-1, 1)
      ..drawPath(_cupChevron, _cutPaint(12))
      ..drawLine(_cupCursor.$1, _cupCursor.$2, _cutPaint(12))
      ..restore();
    final paint = Paint()..color = accent;
    final moment = _moment ?? 1;
    if (moment < 0.08) {
      canvas.drawPath(_drop(161, 196 + 14 * moment / 0.08, _dropHalf), paint);
    } else if (moment < 0.18) {
      final fall = (moment - 0.08) / 0.1;
      canvas.drawPath(
        _drop(168 + 30 * fall, 206 + 30 * fall, _dropHalf),
        paint..color = accent.withValues(alpha: 1 - fall),
      );
    } else if (moment < 0.32) {
      final grown = (moment - 0.18) / 0.14;
      canvas.drawPath(_drop(161, 161 + 35 * grown, _dropHalf * grown), paint);
    } else {
      canvas.drawPath(_drop(161, 196, _dropHalf), paint);
    }
  }

  /// The cup in outline with eyes where its prompt stands: shut, open or
  /// staring, and under a lid if [lidded].
  void _eyedCup(Canvas canvas, {bool lidded = false}) {
    // Grown and lifted to the middle of the square, its outline as thin as
    // the robot's: at the size of the rows' cups it sat low and looked the
    // smaller beside the other signs of the Sleep menu, the owner's «в меню
    // роботы больше, чем обычные значки. хороши бы и чашки тоже увеличить»
    // of 2026-10-29.
    final middle = lidded ? _cupLiddedMiddle : _cupEyedMiddle;
    final outline = _stroke(12 / _cupEyedGrowth);
    canvas
      ..save()
      ..translate(_frame.center.dx, _frame.center.dy)
      ..scale(_cupEyedGrowth)
      ..translate(-middle.dx, -middle.dy)
      ..drawPath(_cupBody, outline)
      ..drawPath(_cupHandle, outline);
    for (final eye in _cupEyes) {
      switch (sign) {
        case AgentSign.robotAsleep:
          canvas.drawPath(
            Path()
              ..moveTo(eye.dx - 14, eye.dy - 4)
              ..quadraticBezierTo(eye.dx, eye.dy + 12, eye.dx + 14, eye.dy - 4),
            _stroke(10),
          );
        case AgentSign.robot:
          canvas.drawCircle(eye, 11, _fill);
        default:
          canvas
            ..drawCircle(eye, 16, _stroke(9))
            ..drawCircle(eye, 7, _fill);
      }
    }
    if (lidded) {
      canvas
        ..drawLine(_cupLid.$1, _cupLid.$2, outline)
        ..drawCircle(_cupLidKnob, 10, _fill);
    }
    canvas.restore();
  }

  /// [sign] as a cup, moving on the beats its robot moves on.
  void _paintCup(Canvas canvas) {
    switch (sign) {
      case AgentSign.cup:
        _cup(canvas);
        final (rise, alpha) = _cupRising;
        _cupSteamIn(canvas, steam, rise: rise, alpha: alpha);
      // A turn an API error ended is the calling and the waiting cup in the
      // red the row hands them: the cups have no eyes to cross.
      case AgentSign.ringing || AgentSign.failedRinging:
        _cup(canvas);
        _cupRings(canvas, 12);
      case AgentSign.unwatched:
        canvas.saveLayer(_frame.inflate(16), Paint());
        _cup(canvas);
        _cupSteamIn(canvas, colour);
        canvas
          ..drawLine(_slashFrom, _slashTo, _cutPaint(_cutStroke))
          ..restore()
          ..drawLine(_slashFrom, _slashTo, _stroke(_slashStroke, accent));
      case AgentSign.stuck:
        _interfered(canvas, _questioningCup);
      case AgentSign.windowed || AgentSign.windowedRinging:
        _windowedCup(canvas);
      // The unloaded cup is the waiting one in the dull colours of sleep the
      // row hands it, as the robot asleep is the waiting robot: the owner's
      // «чашка выгруженной сессии - пусть будет такая же, как ждущая, только
      // тусклая» of 2026-10-29.
      case AgentSign.waiting || AgentSign.asleep || AgentSign.failed:
        _waitingCup(canvas);
      case AgentSign.ended:
        _cup(canvas, cursor: false);
      case AgentSign.robotAsleep || AgentSign.robot || AgentSign.robotStaring:
        _eyedCup(canvas);
      case AgentSign.lid:
        _eyedCup(canvas, lidded: true);
      default:
        throw StateError('cup-for-$sign');
    }
  }

  @override
  bool shouldRepaint(_SignPainter old) =>
      old.sign != sign ||
      old.colour != colour ||
      old.accent != accent ||
      old.lamp != lamp ||
      old.steam != steam ||
      old.style != style ||
      old.hollow != hollow ||
      old.clock != clock;
}
