import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show BoxHeightStyle;

import 'package:clock/clock.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart' show RenderParagraph, SelectedContent;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xterm2/xterm.dart' show prefersTextPresentation;

import '../app/formatting.dart';
import '../app/localized_app.dart' show saqlumeDarkTheme, saqlumeTheme;
import '../core/model/agent_session.dart';
import '../core/model/picker_questions.dart';
import '../core/native/native_control.dart';
import '../l10n/app_localizations.dart';
import '../markdown/md_doc.dart';
import '../markdown/md_glyphs.dart'
    show MdFrameInks, MdGlyphs, MdPaint, timeColour;
import '../markdown/md_grid_view.dart';
import '../markdown/md_inline.dart' show MdInk, mdRuns;
import '../markdown/md_layout.dart';
import '../panel/blocks/agents_block.dart'
    show agentStateColour, isCalling, panelLabel, sessionMark;
import '../panel/blocks/section_colours.dart' show defaultSectionPaint;
import '../panel/blocks/session_sections.dart';
import '../panel/blocks/vendor_mark.dart';
import '../panel/card_beside.dart' show cardMargin, cardWidth;
import '../panel/compact_block.dart'
    show CardActions, hereGround, loudIn, quietIn, tintedGround;
import '../panel/hover_card.dart'
    show AgentHoverCard, HoverCardButtons, HoverCardSurface, cardQuietColour;
import '../project/git_watch.dart';
import '../shared/charts/metric_chart.dart' show MetricChart;
import '../shared/sign_beside.dart';
import '../tracker/tracker_grid.dart' show trackerHeadingSignSize;
import '../tracker/tracker_model.dart' show TrackerStatus, TrackerTaskType;
import '../tracker/tracker_row_parts.dart' show TrackerTypeSign, trackerGlyph;
import 'console_file_menu.dart';
import 'console_font.dart';
import 'console_link.dart';
import 'console_palette.dart';
import 'conversation_view.dart' show ConversationShow, historyTaskWords;
import 'drawer_colour.dart' show trackerTaskPaint;
import 'session_heading.dart';

/// The sign before what a session recommends: a way to go on under its
/// console and in History, and the decision on its offer in a tracker
/// task's feed and in the dialog of a close (task 185), one sign for all.
const recommendedSign = '★';

/// What the agent in the centre says about its work, at the top of its
/// Conversation, under the Conversation's line and over its page: what it
/// works on, as it said it through `set_summary`, the owner's latest
/// messages to it, which its hook brings, and how many answers it gave
/// since. «перенеси сводку на верх беседы» (the owner, 2026-11-28); it stood
/// under the page from 2026-11-27, and under the agent's console before
/// that. The owner's word of 2026-11-06: «вот эту информацию уже надо не
/// в карточку. сделай отдельное поле ниже окна сессии, выше нижнего
/// терминала». The line Claude Code's classifier writes about a job went
/// back to the card the same day: «убери из сводки detail, верни его
/// в карточку»; the message came in its place, «попроси передавать чрез mcp
/// последний промпт пользователя. добавь его в сводку».
///
/// The task first, the messages under it, then «ответов: 3» from the second
/// answer on ([_lines]), each after History's sign for it — `◆` the task,
/// `❯` the owner's message, `⏺` the answers — in History's colours:
/// «переработай сводку под нынешний стиль истории: убери подписи, поставить
/// значки. цвет, как в истории» (the owner, 2026-11-12). Before, a label and
/// a colon stood in a column of their own. A line the session has not given
/// is left out, and the field with no line at all. A line wraps under its
/// own text, not under its sign. The step, `◇`, stood among them until
/// «"Сейчас" в сводку не надо» (2026-11-28).
///
/// The owner's messages take three lines at most. Cut short, each is first
/// put on one line, its lines a quiet ` / ` apart ([_oneLine]): «в
/// многострочных промптах, если они сокращаются - склеивай строки
/// предварительно в одну строку через /» (the owner, 2026-11-28). Nothing
/// opens over the field under the pointer, neither the messages whole nor
/// an answer, and nothing in it has a tooltip: «тултипы нигде не нужы»
/// (the same word). The page under the field has them all.
///
/// «ответов: 3» says how many answers there are since the owner's last
/// message; a press on it shows the first of them on the page
/// ([onShow]): «при нажатии на ответы переместить на первый ответ» (the
/// owner, 2026-11-28). Until then a box for each, «ответ 1», «ответ 2»,
/// opened its answer over the console under the pointer: «был вопрос, как
/// найти ответ, который убежал … возможно это будет ряд блоков: [ответ 1],
/// [ответ 2], [ответ 3]. при наведении каждый раскрывается. если ответ один
/// и он в конце, то я его вижу в консоли, и строка не нужна» (2026-11-09).
/// The line still stands from the second answer on.
///
/// The task's words and each message's are links too: a click shows that
/// entry on the page ([onShow]), «в сводке беседы Задачу и Промпты сделай
/// ссылками» (the owner, 2026-11-29). A Command-click on a link in them
/// opens the link, as before.
///
/// Over the task, the tracker's tasks the session holds ([held]), a line
/// each: «первой строкой над "Задачей" поместить задачу трекера с её
/// состоянием и этапом. подобрать цвет из палитры. по нажатию открывать
/// задачу» (the owner's task 80, 2026-12-04). Among them, in a line that
/// wraps, the tasks it held when they closed ([HeldTasks.closed]), each by
/// a sign of how and its number: «кратко показать остальные задачи этой
/// сессии — выполненные и снятые: номер и состояние, нажатие открывает
/// вкладку задачи, при наведении — полное название» (the owner's task 182,
/// 2026-12-08); those of an epic named right under its line, the others
/// over the lines held ([_laidClosed]). The tooltip with its title is the
/// one tooltip of the field: the owner asked for it in task 182 over the
/// word of 2026-11-28 above.
///
/// The session's name and its facts are not here: they are its line of state
/// at the bottom of the centre ([SessionStatusLine]).
final class SessionWordsField extends StatelessWidget {
  const SessionWordsField({
    super.key,
    required this.session,
    required this.links,
    this.selection,
    this.onShow,
    this.held,
    this.drawsRule = true,
    this.blank = false,
    this.frame,
    this.inks,
  });

  final AgentSession session;

  /// Where a line's words start: a sign and a space, as History's frames
  /// lead, two cells of the console's type, not rounded up to a pixel, so
  /// that the field's words start where an answer's open over them do:
  /// «кажется, текст в ответе смещён на 1 pt влево» (the owner,
  /// 2026-11-16).
  static double lead(BuildContext context) {
    final said = ConsoleFont.of(context)
        .toTextStyle()
        .copyWith(letterSpacing: 0);
    final painter = TextPainter(
      text: TextSpan(
        text: '00',
        style: DefaultTextStyle.of(context).style.merge(said),
      ),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    final width = painter.width;
    painter.dispose();
    return width;
  }

  /// The tracker's tasks, epics and releases the session holds, first in
  /// the field, over its task: the sign of a task's kind in the palette's
  /// colour of the kind, each one's number, title and stages as its tab has them
  /// in the palette's sky, a task's ([heldTaskWords]), and the panel's pill
  /// of its state and stage where the other lines have their times. A press
  /// on one opens its tab. None, none shown.
  final HeldTasks? held;

  /// History's colours, as its page draws its entries: the task in its
  /// words on its band, the step on its quieter band, the owner's message
  /// in History's words on its band, on the console's ground. «цвета
  /// в сводке приведи в соответсвие цветам истории» (the owner,
  /// 2026-11-26). Without them, the task and the step in the window
  /// theme's green and the owner's message on its grey, on the side
  /// panels' ground.
  final MdFrameInks? inks;

  /// Whether the field draws its own double rule over it; not under the
  /// summary's line ([DrawerLine]), which stands there instead.
  final bool drawsRule;

  /// Whether the field stands with nothing to show too, a row of the
  /// console's high and empty, rather than taking no room: as History's
  /// header, «чтобы она показывалась даже, если пустая» (the owner,
  /// 2026-11-28).
  final bool blank;

  /// The colour of the summary's line over the field, which the lines of
  /// an answer open and of the owner's messages whole wear: «давай цвет
  /// рамок в ответах и промпте сделаем цветом рамки сводки» (the owner,
  /// 2026-11-16). The field's own rule ([fieldRule]) without it. In the
  /// text's colour before, «сделай линии у открытых ответов и промптов
  /// ярче, цветом текста» (2026-11-15).
  final Color? frame;

  /// Whether the field has anything to show for [session]: with nothing,
  /// it takes no room unless it is [blank].
  static bool shows(AgentSession session) => _lines(session).isNotEmpty;

  /// Shows on the page under the field the entry a press names: the first
  /// of the answers since the owner's last message, as «ответов: 3» asks,
  /// the task, or one of the owner's messages. With none, nothing takes a
  /// press.
  final ValueChanged<ConversationShow>? onShow;

  /// Where the words chosen in the field go, its console's; none chosen
  /// without it.
  final WordsSelection? selection;

  /// What a Command-click on an answer opens, from the session's folder.
  final ConsoleLinks links;

  /// How far apart the field's paragraphs and its lines stand, of a line of
  /// its type: everywhere in the field, the one measure of its own it
  /// keeps not: «исключение: в сводке везде отступы между абзацами в 0.5
  /// от высоты строки» (the owner, 2026-11-16). A third of a line between
  /// paragraphs and 4 points between the lines before.
  static const paragraphGap = 0.5;

  /// Air between a line and its time, [lead] being the two cells of the
  /// type before a line: History's, [MdFrame.beforeAside] cells. It was
  /// 8 points (the owner's word of 2026-11-16 in [_build]).
  static double _beforeTime(double lead) =>
      lead / MdFrame.lead * MdFrame.beforeAside;

  /// The task first, whenever it was said, the owner's messages under it,
  /// and under them how many answers there are since the last of them, from
  /// two: «первой всегда стоит задача (если есть). дальше три строки
  /// промптов. и потом: "ответов: 3" (если их больше одного)» (the owner,
  /// 2026-11-28). No step: «"Сейчас" в сводку не надо» (the same word);
  /// History has it. Until then the task, the step and the messages stood by
  /// their times, the oldest first, «порядок между всеми тремя - по
  /// времени» (2026-11-12).
  static List<(_Line, String, DateTime)> _lines(AgentSession session) {
    final summary = session.summary;
    if (summary == null) return const [];
    return [
      if (summary.overall case final overall?)
        (_Line.overall, overall, summary.overallAt ?? summary.at),
      if (summary.ask case final ask?)
        (
          _Line.ask,
          switch (summary.askBefore) {
            final before? => '$before\n\n$ask',
            null => ask,
          },
          summary.askAt ?? summary.at,
        ),
      if (summary.answers case [_, _, ...] && final answers)
        (_Line.answer, '', answers.last.at),
      // No ways to go on: «убери подсказки» (the owner, 2026-11-26). They
      // stood under them all from 2026-11-12; the folded summary's line
      // keeps them.
    ];
  }

  /// When a line was said, in the column on the right: the clock for today,
  /// «вчера» before it for yesterday, the day for an older one
  /// ([formatTimeNear]). The owner's word of 2026-11-06, «время сообщений!
  /// добавь отдельной колонкой справа».
  static String _time(AppLocalizations words, DateTime moment) =>
      formatTimeNear(words, moment, now: clock.now());

  /// Rebuilt as [held] changes: the tracker read anew, a task taken or let
  /// go. Of one shape with tasks held or none: another would mount the
  /// field's selection anew, and the console's Command-C would copy the
  /// words chosen in the one gone ([WordsSelection]).
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: held ?? const _NoTasks(),
    builder: (context, _) =>
        _build(context, held?.tasks ?? const [], held?.closed ?? const []),
  );

  Widget _build(
    BuildContext context,
    List<HeldTask> tasks,
    List<ClosedTask> closed,
  ) {
    final lines = _lines(session);
    if (lines.isEmpty && tasks.isEmpty && closed.isEmpty && !blank) {
      return const SizedBox.shrink();
    }
    final words = AppLocalizations.of(context)!;
    final brightness = Theme.of(context).brightness;
    // Grey whatever the session's section: «цвета у сводки делаем серыми
    // всегда. не используем палитру раздела» (the owner, 2026-11-11).
    // Before, the lines wore the section's heading and its row's name, on
    // a ground leaning to its colour.
    // In the console's type at the field's own size, and in its colours, the
    // owner's message bold and the labels in its grey: «сделай сводку тем же
    // шрифтом, что и консоль. только размер сохрани как сейчас», «цвет
    // текста как сейчас в консоли. но Промпт жирным», «подписи консольным
    // серым» (the owner, 2026-11-11).
    final console = consoleTheme(brightness);
    final font = ConsoleFont.of(context);
    // The console's measures but its size, as History and an answer open
    // have them: no spacing between the letters but the type's own, where
    // the field took Material's 0.25 from the text theme, «есть ощущение,
    // что разрядка шрифта в сводке и ответах разная»; the console's line
    // height, where the field had 1.3 of its own, «между строками в ответах
    // и сводке разное расстояние. чтобы такое не повторялось, сделай все
    // величины в истории, сводке, ответах, промптах общими. пусть
    // отличается только размер шрифта. выровняй все величины по консоли
    // claude» (both the owner's, 2026-11-16).
    // At the console's size, as History is: «размер шрифта тоже» (the
    // owner, 2026-11-26), where the field kept 12 points of its own.
    final said = font
        .toTextStyle(color: console.foreground)
        .copyWith(letterSpacing: 0);
    final label = said.copyWith(color: console.brightBlack);
    // As History draws them: the task and the step in the tasks' colour,
    // the message in History's, the answers in the console's text: «в
    // сводке цвета такие же: как в истории у всех строк» (the owner,
    // 2026-11-27).
    final accent = consoleAccent(brightness);
    final inks = this.inks;
    Color colourOf(_Line line) => switch (line) {
      _Line.overall => inks?.task ?? accent,
      // In History, on no band, in its line's colour: «промпт в сводке
      // пусть будет без фона - а текст как сейчас фон», then «промпт
      // в сводке сделай ярче» (both the owner's, 2026-11-27).
      _Line.ask => inks?.said ?? console.foreground,
      _ => console.foreground,
    };
    final labelWidth = lead(context);
    final times = [for (final (_, _, at) in lines) _time(words, at)];
    // On the side panels' ground, as History is: «цвет фона сводки - как
    // у панелей» (the owner, 2026-11-13), after the console's own, «цвет
    // фона сводки такой же как у консоли» (2026-11-11).
    // On the side panels' ground still: «фон у сводки верни как был» (the
    // owner, 2026-11-26), the console's for an evening.
    final ground = panelGround(brightness);
    // Read as markdown, as a file is: «прогоняй тексты сводки через
    // markdown как в файлах». Its headings not green: that is a file's
    // alone, «в файле только!» (both the owner's, 2026-11-11). Its links
    // as Claude Code's, blue with no line under them (2026-11-13). A
    // picker's question in the Conversation's colour ([inks]).
    final paint = MdPaint(
      brightness,
      font: font,
      claudeLinks: true,
      frameInks: inks,
    );
    return _drawn(
      context,
      lines: lines,
      tasks: tasks,
      closed: closed,
      words: words,
      said: said,
      label: label,
      labelWidth: labelWidth,
      times: times,
      ground: ground,
      colourOf: colourOf,
      paint: paint,
    );
  }

  Widget _drawn(
    BuildContext context, {
    required List<(_Line, String, DateTime)> lines,
    required List<HeldTask> tasks,
    required List<ClosedTask> closed,
    required AppLocalizations words,
    required TextStyle said,
    required TextStyle label,
    required double labelWidth,
    required List<String> times,
    required Color ground,
    required Color Function(_Line) colourOf,
    required MdPaint paint,
  }) {
    return DecoratedBox(
      key: const ValueKey('session-words'),
      // In the colours of the session's section: «сделай цвет разделителя
      // и фона сводки как в агентах», and then nearer the console under
      // a brighter line, «сделай цвет фона в сводке ближе к консоли, а цвет
      // разделителя между консолью ярче» (the owner, 2026-11-09). For a
      // session the
      // Agents block has not placed, the console's own ground, so that the
      // terminal's strip under it is the one band of its kind — «терминал
      // потерялся. подумай, как его выделить» — and the step's violet over it.
      decoration: BoxDecoration(color: ground),
      // The line between it and the console, the console's own double rule
      // in its grey, as wide as the field: «разделительную полосу не рисуй,
      // а сделай её из псевдографики - двойной горизонтальной черты»
      // (the owner, 2026-11-11). In the text's colour it was too bright, and
      // single for a while: «если да, то сделай одинарную черту»; then
      // «сделай её серым консольным», «сделай двойную черту. цвет оставь»
      // (2026-11-12). It was two green lines drawn a point apart, «давай
      // попробуем двойную зеленую».
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (drawsRule)
            Text(
              _ruleLine,
              key: const ValueKey('session-words-rule'),
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.clip,
              // A row of the console's, as the lines under it.
              style: label,
            ),
          _Chosen(
            selection: selection,
            said: (
              session.summary,
              [
                for (final task in tasks)
                  '${task.type?.name} ${task.label} ${task.state}',
              ].join('\n'),
            ),
            colour: consoleTheme(paint.brightness).selection,
            child: _rows(
              lines: lines,
              tasks: tasks,
              closed: closed,
              words: words,
              said: said,
              label: label,
              labelWidth: labelWidth,
              times: times,
              colourOf: colourOf,
              paint: paint,
            ),
          ),
        ],
      ),
    );
  }

  /// The owner's message, the ones before it first, each read as markdown.
  ///
  /// Each on a ground of its own, as Claude Code shows the owner's words,
  /// rather than bold: «убери жирный у промпта. выдели его фоном как делает
  /// claude. но промпты между собой фоном не объединяй. пусть будет видно,
  /// что это разные промпты» (the owner, 2026-11-11).
  ///
  /// Each with its sign [mark] at its left and its time [time] at its
  /// right, by its first line, on its ground across the whole line, as
  /// History draws them: «у промптов - время у каждого. и фон у промптов
  /// как в истории - выделяется все строка со значком и временем» (the
  /// owner in TODO.md, 2026-11-13). [lead] is the sign's column.
  Widget _asked({
    required Key textKey,
    required TextStyle style,
    required Color ground,
    required MdPaint paint,
    required double lead,
    required Widget Function(int message, {required bool latest}) mark,
    required Widget Function(int message, String time, {required bool latest})
    time,
    required TextStyle timeStyle,
    required AppLocalizations words,
  }) {
    final summary = session.summary!;
    final said = [
      ...summary.asksBeforeAt,
      (summary.ask ?? '', summary.askAt ?? summary.at),
    ];
    final times = [
      for (final (_, at) in said) at == null ? null : _time(words, at),
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        // The times' column: as wide as the widest of them, and the air
        // before it.
        var timesWidth = 0.0;
        for (final shown in times.nonNulls) {
          final painter = TextPainter(
            text: TextSpan(
              text: shown,
              style: DefaultTextStyle.of(context).style.merge(timeStyle),
            ),
            textDirection: Directionality.of(context),
            textScaler: MediaQuery.textScalerOf(context),
          )..layout();
          timesWidth = math.max(timesWidth, painter.width.ceilToDouble());
          painter.dispose();
        }
        final trail = timesWidth == 0 ? 0.0 : timesWidth + _beforeTime(lead);
        final columns = _columnsIn(
          context,
          style,
          math.max(0, constraints.maxWidth - lead - trail),
        );
        final laid = [
          for (final (message, _) in said)
            _markdown(_unpasted(message), columns),
        ];
        // Cut short, each on one line: what the owner wrote over several
        // lines would show its first alone.
        final messages =
            laid.fold(0, (sum, message) => sum + _linesOf(message)) <=
                _Folded.askLines
            ? laid
            : [
                for (final (message, _) in said)
                  _oneLine(_markdown(_unpasted(message), _wide)),
              ];
        var text = messages.first;
        final starts = [0];
        for (final message in messages.skip(1)) {
          starts.add(text.text.length + 2);
          text = _joined(text, message);
        }
        final latest = said.length - 1;
        return _Folded(
          text,
          textKey: textKey,
          shortLines: _Folded.askLines,
          // One block, as History joins the prompts the agent did not
          // answer between: «в промптах в сводке убери разделение между
          // промптами - пусть идут цельным блоком» (the owner, 2026-11-16).
          // Half a line apart before.
          messageGap: 0,
          starts: starts,
          ground: ground,
          style: style,
          paint: paint,
          links: links,
          folder: session.cwd,
          lead: lead,
          trail: trail,
          mark: (message) => mark(message, latest: message == latest),
          onMessage: switch (onShow) {
            final show? => (message) => show(
              ConversationShow.prompt(latest - message),
            ),
            null => null,
          },
          aside: (message) => switch (times[message]) {
            final shown? => time(message, shown, latest: message == latest),
            null => null,
          },
        );
      },
    );
  }

  Widget _rows({
    required List<(_Line, String, DateTime)> lines,
    required List<HeldTask> tasks,
    required List<ClosedTask> closed,
    required AppLocalizations words,
    required TextStyle said,
    required TextStyle label,
    required double labelWidth,
    required List<String> times,
    required Color Function(_Line) colourOf,
    required MdPaint paint,
  }) {
    final laidClosed = _laidClosed(tasks, closed);
    // History's sign, not a word: «убери подписи, поставить значки» (the
    // owner, 2026-11-12).
    Widget sign(_Line line, {required Key key}) => SizedBox(
      width: labelWidth,
      child: SelectionContainer.disabled(
        child: Text(
          line.mark,
          key: key,
          semanticsLabel: line.label(words),
          maxLines: 1,
          softWrap: false,
          style: _signStyle(
            line.mark,
            label.copyWith(color: colourOf(line)),
            paint,
          ),
        ),
      ),
    );
    // Quiet in History's own grey, its frames' times
    // (`MdPaint.marker`): «цвет, как в истории» (the owner, 2026-11-12),
    // and «соответственно цвет времени такой же как в истории» (the
    // owner in TODO.md, 2026-11-13); it was the console's grey.
    final timeStyle = label.copyWith(
      color: paint.marker.color,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    // The task's, the step's and the prompt's in their words, quieter, as
    // History draws the task's ([timeColour]): «поправь в сводке и время
    // у промпта» (the owner, 2026-11-27), in the grey of the answers'
    // before.
    Widget timeOf(String shown, {required Key key, _Line? line}) =>
        SelectionContainer.disabled(
          child: Text(
            shown,
            key: key,
            style: switch (line) {
              _Line.overall ||
              _Line.ask when inks != null => timeStyle.copyWith(
                color: timeColour(paint.brightness, colourOf(line!)),
              ),
              _ => timeStyle,
            },
          ),
        );
    // Air under the summary's line too: «сделай у сводки сверху отступ
    // 4 pt» (the owner's TODO.md, 2026-11-16), two since, as under the
    // last line (`topAir`). Up against it before,
    // «линия сводки пусть прижимается к тексту - надо убрать пробел»
    // (2026-11-13); the field's own rule kept its air under it all along.
    // No air over the first line nor under the last: the field's lines are
    // the console's rows, «убери отступы в сводке сверху и снизу» (the
    // owner, 2026-11-26). Two points stood there.
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: _rowsInset),
      child: SizedBox(
        width: double.infinity,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            // Those of no epic the field names, over the tasks held and
            // their epics; those of one, right under its line.
            if (laidClosed.over.isNotEmpty)
              _closedRow(
                laidClosed.over,
                key: const ValueKey('session-words-closed'),
                labelWidth: labelWidth,
                said: said,
                paint: paint,
              ),
            for (var index = 0; index < tasks.length; index++) ...[
              _heldRow(
                tasks[index],
                index: index,
                label: label,
                labelWidth: labelWidth,
                said: said,
                paint: paint,
              ),
              if (laidClosed.under[index] case final under?)
                _closedRow(
                  under,
                  key: ValueKey('session-words-held-$index-closed'),
                  labelWidth: labelWidth,
                  said: said,
                  paint: paint,
                ),
            ],
            // Nothing said, a row of the type saying so in the labels'
            // grey, where a line's words start ([blank]): «в пустой сводке
            // пиши подсказку как предложил» (the owner, 2026-11-28). Not
            // under a task held: the field is not empty then.
            if (lines.isEmpty && tasks.isEmpty && closed.isEmpty)
              Padding(
                padding: EdgeInsets.only(left: labelWidth),
                child: SelectionContainer.disabled(
                  child: Text(
                    words.sessionWordsNothing,
                    key: const ValueKey('session-words-blank'),
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                    style: label,
                  ),
                ),
              ),
            for (final (index, (line, text, _)) in lines.indexed)
              Padding(
                padding: EdgeInsets.only(
                  // The step right under its task, as History stands it
                  // (`MdFrame.close`): «в сводке также соединяй Задачи
                  // и Сейчас» (the owner, 2026-11-16).
                  // None between any: «убери отступы между строками» (the
                  // owner, 2026-11-26), where half a line stood.
                  top: 0,
                ),
                // The task and the step on no ground, as History draws them
                // since 2026-11-27; on their bands before.
                // Each time by its line's first line, as History has it:
                // «в сводке сейчас время прижимается к нижней строке, а
                // надо как в истории - к первой» (the owner in TODO.md,
                // 2026-11-13). It stood by the last of the message and
                // the answers, «время стоит у первой строки» being taken
                // the other way on 2026-11-07.
                child: line == _Line.ask
                    ? _asked(
                        textKey: ValueKey('session-words-${line.name}'),
                        // In History, on no band, in its line's colour
                        // ([colourOf]).
                        style: said.copyWith(color: colourOf(line)),
                        ground: inks == null
                            ? promptGround(paint.brightness)
                            : const Color(0x00000000),
                        paint: paint,
                        lead: labelWidth,
                        mark: (message, {required latest}) => sign(
                          line,
                          key: ValueKey(
                            latest
                                ? 'session-words-ask-mark'
                                : 'session-words-ask-mark-$message',
                          ),
                        ),
                        time: (message, shown, {required latest}) => timeOf(
                          shown,
                          key: ValueKey(
                            latest
                                ? 'session-words-ask-time'
                                : 'session-words-ask-time-$message',
                          ),
                          line: line,
                        ),
                        timeStyle: timeStyle,
                        words: words,
                      )
                    : Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                sign(
                                  line,
                                  key: ValueKey(
                                    'session-words-${line.name}-mark',
                                  ),
                                ),
                                Expanded(
                                  child: line == _Line.answer
                                      ? SelectionContainer.disabled(
                                          child: _AnswerCount(
                                            session.summary!.answers.length,
                                            style: said.copyWith(
                                              color: colourOf(line),
                                            ),
                                            onPressed: switch (onShow) {
                                              final show? => () => show(
                                                ConversationShow.answers,
                                              ),
                                              null => null,
                                            },
                                          ),
                                        )
                                      : _markedText(
                                          text,
                                          paint: paint,
                                          links: links,
                                          folder: session.cwd,
                                          key: ValueKey(
                                            'session-words-${line.name}',
                                          ),
                                          onPressed: switch ((line, onShow)) {
                                            (_Line.overall, final show?) =>
                                              () => show(ConversationShow.task),
                                            _ => null,
                                          },
                                          // A step from before the owner's last
                                          // message is drawn as any other:
                                          // «зачеркивать и делать серым "Сейчас"
                                          // в сводке теперь не надо» (the owner,
                                          // 2026-11-12); the order by time says
                                          // it.
                                          style: said.copyWith(
                                            color: colourOf(line),
                                          ),
                                        ),
                                ),
                              ],
                            ),
                          ),
                          if (times[index].isNotEmpty)
                            Padding(
                              padding: EdgeInsets.only(
                                left: _beforeTime(labelWidth),
                              ),
                              child: timeOf(
                                times[index],
                                line: line,
                                key: ValueKey(
                                  'session-words-${line.name}-time',
                                ),
                              ),
                            ),
                        ],
                      ),
              ),
          ],
        ),
      ),
    );
  }

  /// The line of [task], one the session holds ([held]): the sign of its
  /// kind in the signs' column, which a press turns, none for an epic or a
  /// release; its number and title, which a click opens the tab of; and the
  /// panel's pill of its state and stage where the other lines' times
  /// stand, on no more than [stateShare] of the line, its stage cut first.
  Widget _heldRow(
    HeldTask task, {
    required int index,
    required TextStyle label,
    required double labelWidth,
    required TextStyle said,
    required MdPaint paint,
  }) {
    final colour = heldTaskWords(paint.brightness);
    final turnType = task.turnType;
    final row = LayoutBuilder(
      builder: (context, constraints) {
        // A line of the words, for the sign and the pill to stand in.
        final painter = TextPainter(
          text: TextSpan(
            text: ' ',
            style: DefaultTextStyle.of(context).style.merge(said),
          ),
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
        )..layout();
        final line = painter.height;
        painter.dispose();
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              key: ValueKey('session-words-held-$index-mark'),
              width: labelWidth,
              height: line,
              child: turnType == null
                  ? null
                  // In the first of the column's two characters, as the
                  // other lines' signs and its page's heading stand it,
                  // not across both: «сейчас значок в шапке Беседы
                  // занимает 2 символа, а в шапке Задачи 1 символ» (the
                  // owner's task 115, 2026-12-05).
                  : Align(
                      alignment: Alignment.topLeft,
                      child: TrackerTypeSign(
                        type: task.type,
                        keyPrefix: 'session-words-held-$index-type',
                        onChange: (_) => turnType(),
                        // As large as its page's heading has it (task
                        // 115), not of the line's own height.
                        size: trackerHeadingSignSize(ConsoleFont.of(context)),
                        cell: Size(labelWidth / 2, line),
                      ),
                    ),
            ),
            Expanded(
              child: _markedText(
                _literal(task.label),
                paint: paint,
                links: links,
                folder: session.cwd,
                key: ValueKey('session-words-held-$index'),
                onPressed: task.open,
                style: said.copyWith(color: colour),
              ),
            ),
            Padding(
              padding: EdgeInsets.only(left: _beforeTime(labelWidth)),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: constraints.maxWidth * stateShare,
                ),
                child: SelectionContainer.disabled(
                  child: SizedBox(
                    key: ValueKey('session-words-held-$index-state'),
                    height: line,
                    child: Align(
                      alignment: Alignment.centerRight,
                      widthFactor: 1,
                      child: Semantics(
                        label: task.state,
                        excludeSemantics: true,
                        child: task.pill,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
    final stages = task.stages;
    if (stages == null) return row;
    // Under the line, in the task's sky, where the words start.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        row,
        Padding(
          key: ValueKey('session-words-held-$index-stages'),
          padding: EdgeInsets.only(left: labelWidth),
          child: SelectionContainer.disabled(child: stages(colour)),
        ),
      ],
    );
  }

  /// Where the tasks the session closed ([closed]) stand among those it
  /// holds ([tasks]): [under] an epic's line, by its index, the tasks of
  /// that epic, before the epic's tasks at work; [over], over the lines
  /// held, the others, of no epic or of one whose line the field has not.
  /// «выполненные задачи должны становиться или НАД работающими задачами,
  /// или сразу под строкой своего эпика (если они в эпике). если есть эпик,
  /// но задачи не в эпике, то они становятся НАД эпиком» (the owner's task
  /// 182, 2026-12-08); all under the tasks held before. Each group keeps
  /// the order they closed in.
  static ({List<ClosedTask> over, Map<int, List<ClosedTask>> under})
  _laidClosed(List<HeldTask> tasks, List<ClosedTask> closed) {
    final lineOf = <({String project, int number}), int>{};
    for (final (index, task) in tasks.indexed) {
      if (task.epic case final epic?) lineOf.putIfAbsent(epic, () => index);
    }
    final over = <ClosedTask>[];
    final under = <int, List<ClosedTask>>{};
    for (final task in closed) {
      switch (lineOf[task.epic]) {
        case final index?:
          (under[index] ??= []).add(task);
        case null:
          over.add(task);
      }
    }
    return (over: over, under: under);
  }

  /// The tasks the session held when they closed ([closed]), in the order
  /// they closed, where the other lines' words start: each the strip of
  /// stages' sign of how it ended (`TrackerStageStrip`, task 89), a tick
  /// for done, a cross for dropped, before its number; two cells apart,
  /// wrapping to the next line. A click opens its tab; the pointer over it
  /// shows its title.
  ///
  /// In the grey of what is quiet, History's times' and a page's stages
  /// gone by ([MdPaint.marker]), the sign before the number: «цвет -
  /// серый. галочка перед задачей, а не после» (the owner's task 182,
  /// 2026-12-08). The number was in its kind's colour, the tick green and
  /// the cross red after it; the two signs' shapes tell them apart now.
  Widget _closedRow(
    List<ClosedTask> closed, {
    required Key key,
    required double labelWidth,
    required TextStyle said,
    required MdPaint paint,
  }) => Padding(
    key: key,
    padding: EdgeInsets.only(left: labelWidth),
    child: SelectionContainer.disabled(
      child: Wrap(
        spacing: labelWidth,
        children: [
          for (final task in closed)
            Tooltip(
              message: task.title,
              waitDuration: const Duration(milliseconds: 400),
              child: MouseRegion(
                cursor: SystemMouseCursors.click,
                child: GestureDetector(
                  onTap: task.open,
                  child: Text(
                    '${task.done ? trackerGlyph(TrackerStatus.done) : '✗'} '
                    '#${task.number}',
                    // By its project too: two projects' tasks may have
                    // one number.
                    key: ValueKey(
                      'session-words-closed-${task.project}#${task.number}',
                    ),
                    style: said.copyWith(color: paint.marker.color),
                    maxLines: 1,
                    softWrap: false,
                  ),
                ),
              ),
            ),
        ],
      ),
    ),
  );

  /// The most of a line a held task's state and stage take, cut short with
  /// an ellipsis past it: its title has the rest.
  static const stateShare = 0.4;
}

/// A task, an epic or a release of the tracker a session holds, as its
/// summary names it ([SessionWordsField.held]): [type], a task's kind, none
/// yet or none at all; [label], its number and title as its tab has them,
/// `#80 Title`; [state], its state in words, for speech; [pill], the
/// panel's pill of its state and stage; [open] opens its tab; [turnType]
/// gives the task the next kind, null for an epic and a release, whose
/// sign's column stays empty (task 82); [stages], its stages in a colour
/// given, under its line where the others' words start, none with no
/// cycle: «в Беседе под Задачей помести информацию про этапы, как они
/// сейчас показываются в Задаче. только цвет возьми небесный, как у
/// Задачи» (the owner's task 115, 2026-12-05). No card stands over its
/// line: «убери показ карточки задачи из Беседы, из Задачи, из таба
/// Задачи» (the same day), after one from «при наведении на задачу в шапке
/// Беседы показывай карточку задачи» (task 74, 2026-12-04). [epic], for an
/// epic's line, the epic it is, by its project and number: the tasks of it
/// the session closed stand under its line ([ClosedTask.epic]); null for a
/// task and a release.
typedef HeldTask = ({
  TrackerTaskType? type,
  String label,
  String state,
  Widget pill,
  VoidCallback open,
  VoidCallback? turnType,
  Widget Function(Color colour)? stages,
  ({String project, int number})? epic,
});

/// A task a session held when it closed, as its summary names it in short
/// ([HeldTasks.closed], task 182): its [project] and [number], which name
/// it together: a session may close tasks of several projects, a number
/// in each; whether it is [done] or dropped; its [title], shown over it;
/// [open] opens its tab; [epic], the epic it is in, by its project and
/// number, under whose line it stands when the summary names the epic
/// ([HeldTask.epic]), none for a task of no epic.
typedef ClosedTask = ({
  String project,
  int number,
  bool done,
  String title,
  VoidCallback open,
  ({String project, int number})? epic,
});

/// The tracker's tasks, epics and releases a session holds, in the order
/// their tabs stand beside its console, for its summary to name first; told
/// when they may have changed.
abstract interface class HeldTasks implements Listenable {
  List<HeldTask> get tasks;

  /// The tasks the session held when they closed, done or dropped, in the
  /// order they closed, for its summary to name in short among [tasks]
  /// (task 182).
  List<ClosedTask> get closed;

  /// The folders of the tasks held, absolute, with their numbers, in their
  /// tabs' order, a task whose list is not read yet left out: where
  /// `put_file` lays a task's files, which the session's conversation names
  /// by their names alone. After them, the folders of the tasks it held
  /// before: those it let go of, and those it closed, in their snapshots
  /// (task 182, the owner's offer 1 of task 86).
  List<MdTaskFolder> get folders;

  /// Done once the folders of the tasks it held before that [folders]
  /// still waits for, the snapshots the helper is laying out, are told or
  /// refused; null when it waits for none. A Command-click or the right
  /// button on a file named alone waits for it before it chooses the
  /// folder: the first opened the session's file of the name, the second
  /// the snapshot's (the second review of task 182, finding 1), and the
  /// right button's menu left the snapshot out (the third review).
  Future<void>? get foldersPending;
}

/// No tasks held, ever: the field's [ListenableBuilder] with none.
final class _NoTasks implements Listenable {
  const _NoTasks();

  @override
  void addListener(VoidCallback listener) {}

  @override
  void removeListener(VoidCallback listener) {}
}

/// The words of a task the session holds in the summary
/// ([SessionWordsField.held]): the palette's sky as is, a tracker's task's
/// ([trackerTaskPaint]), a feature's sign's, and so of the title on the
/// task's page. «небесный цвет задачи не совпадает с цветом значка», «дай
/// посмотреть на А» (the owner's task 126, 2026-12-05): till then brought
/// as near the console's ground as the session's task is to its green
/// ([historyTaskWords]), from its words brightened on the dark ground.
Color heldTaskWords(Brightness brightness) =>
    trackerTaskPaint.colour(brightness);

/// [text] as markdown that reads as [text] itself: each mark CommonMark
/// lets a backslash escape escaped, so that a title's `*` or `_` is not
/// read as emphasis.
String _literal(String text) => text.replaceAllMapped(
  RegExp(r'''[!"#$%&'()*+,\-./:;<=>?@\[\\\]^_`{|}~]'''),
  (match) => '\\${match[0]}',
);

/// The words chosen in a [SessionWordsField], held by its console:
/// Command-C there copies them, and a choice in one lets the other's go.
/// «давай автоматическое копирование уберём, но при Cmd+C будет копировать
/// из сводки, если там есть выделенное. а при выделении в консоли будем
/// снимать выделение в сводке, и наоборот» (the owner, 2026-11-12); the
/// words went to the clipboard on the button's release for a few minutes
/// before.
final class WordsSelection {
  WordsSelection({required this.onChosen});

  /// Called as the field's words are chosen: the console lets its own
  /// selection go.
  final VoidCallback onChosen;

  String _text = '';
  VoidCallback? _letGo;

  /// The words chosen, a line apart; empty with none.
  String get text => _text;

  /// Lets the field's selection go: the console chose its own.
  void letGo() => _letGo?.call();

  /// Command-C, with Shift or Option too, while words are chosen: they go
  /// to the clipboard, and the key goes no further. Null for any other key,
  /// or with none chosen: the console's own way then.
  KeyEventResult? copyOn(KeyEvent event) {
    final down = HardwareKeyboard.instance;
    if (_text.isEmpty ||
        event.logicalKey != LogicalKeyboardKey.keyC ||
        !down.isMetaPressed ||
        down.isControlPressed) {
      return null;
    }
    if (event is KeyDownEvent) {
      unawaited(Clipboard.setData(ClipboardData(text: _text)));
    }
    return KeyEventResult.handled;
  }

  /// Forgets [field], if it is the one told, its words with it.
  void _forget(_ChosenState field) {
    if (_letGo != field._letGo) return;
    _letGo = null;
    _text = '';
  }
}

/// Lets [selection]'s words go as the mouse drags over [child], a console:
/// its program may hear the mouse and select by itself, as Claude Code
/// does, where the terminal's own selection never comes. «есть выделение
/// в сводке. выделяю в консоли, выделение в сводке не пропадает» (the
/// owner, 2026-11-12). So does a second press soon after the first, near
/// it, a double or a triple click choosing a word or a line: «двойной/
/// тройной щелчок в консоли не снимают выделение в сводке». A plain click
/// keeps them: it may be the way to Command-C.
///
/// Nothing in it is set for one Mac: «это приложение для публикации. под
/// меня не надо подстраивать» (the owner, 2026-11-12). The wait of a double
/// click is the one the Mac's own owner set, which the host tells
/// ([NativeControl.doubleClickInterval]); with none told, no double click
/// is heard. How far is a drag, and how near a second press, are Flutter's
/// for a mouse.
final class WordsLetGoOnDrag extends StatefulWidget {
  const WordsLetGoOnDrag({
    super.key,
    required this.selection,
    this.alsoLetGo,
    required this.child,
  });

  final WordsSelection selection;

  /// Lets go, with [selection], what else is chosen out of the console:
  /// History's page over it (`HistorySlot.chosen`).
  final VoidCallback? alsoLetGo;

  final Widget child;

  @override
  State<WordsLetGoOnDrag> createState() => _WordsLetGoOnDragState();
}

final class _WordsLetGoOnDragState extends State<WordsLetGoOnDrag> {
  /// Where the button went down, until the drag is heard or the button
  /// let go.
  Offset? _from;

  /// The last press, for a double click.
  ({Duration at, Offset where})? _pressed;

  /// The wait of a double click the host told last; null before it has.
  Duration? _doubleClick;

  @override
  void initState() {
    super.initState();
    _ask();
  }

  /// Asks the host the wait again: its owner may change it any time.
  void _ask() => unawaited(
    const NativeControl().doubleClickInterval().then((wait) {
      if (mounted) _doubleClick = wait;
    }),
  );

  void _down(PointerDownEvent event) {
    if (event.kind != PointerDeviceKind.mouse ||
        event.buttons != kPrimaryMouseButton) {
      _from = null;
      return;
    }
    _from = event.position;
    final last = _pressed;
    _pressed = (at: event.timeStamp, where: event.position);
    final wait = _doubleClick;
    _ask();
    if (last != null &&
        wait != null &&
        event.timeStamp - last.at <= wait &&
        (event.position - last.where).distance <= kDoubleTapSlop) {
      _letGo();
    }
  }

  void _letGo() {
    widget.selection.letGo();
    widget.alsoLetGo?.call();
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: _down,
    onPointerMove: (event) {
      final from = _from;
      final slop = computeHitSlop(
        PointerDeviceKind.mouse,
        MediaQuery.maybeGestureSettingsOf(context),
      );
      if (from == null || (event.position - from).distance <= slop) return;
      _from = null;
      _letGo();
    },
    onPointerUp: (_) => _from = null,
    onPointerCancel: (_) => _from = null,
    child: widget.child,
  );
}

/// The field's words, to be dragged over as a page's are, told to
/// [selection] as they are chosen.
///
/// The selection never takes the keys: they stay the console's, which
/// copies the words on Command-C. Only a selection in the console lets them
/// go, or a press in the field: a press in the console on its way to
/// Command-C does not.
final class _Chosen extends StatefulWidget {
  const _Chosen({
    required this.selection,
    required this.said,
    required this.colour,
    required this.child,
  });

  final WordsSelection? selection;

  /// What the field says: another lets the selection go, which would
  /// otherwise stand on other words, «при изменении сводки убирай
  /// выделение - сейчас выделение смещается на другой текст» (the owner's
  /// TODO.md, 2026-11-15).
  final Object? said;

  /// The selection's colour, the console's.
  final Color colour;
  final Widget child;

  @override
  State<_Chosen> createState() => _ChosenState();
}

final class _ChosenState extends State<_Chosen> {
  final _area = GlobalKey<SelectionAreaState>();
  final _lines = _LinesApart();
  final _keys = FocusNode(
    debugLabel: 'session words',
    canRequestFocus: false,
    skipTraversal: true,
  );

  @override
  void initState() {
    super.initState();
    widget.selection?._letGo = _letGo;
  }

  @override
  void didUpdateWidget(_Chosen old) {
    super.didUpdateWidget(old);
    if (old.said != widget.said) _letGo();
    if (identical(old.selection, widget.selection)) return;
    old.selection?._forget(this);
    widget.selection?._letGo = _letGo;
  }

  @override
  void dispose() {
    widget.selection?._forget(this);
    _lines.dispose();
    _keys.dispose();
    super.dispose();
  }

  void _letGo() => _area.currentState?.selectableRegion.clearSelection();

  void _changed(SelectedContent? content) {
    final selection = widget.selection;
    if (selection == null) return;
    final was = selection._text;
    selection._text = content?.plainText ?? '';
    if (was.isEmpty && selection._text.isNotEmpty) selection.onChosen();
  }

  @override
  Widget build(BuildContext context) => DefaultSelectionStyle(
    selectionColor: widget.colour,
    child: SelectionArea(
      key: _area,
      focusNode: _keys,
      onSelectionChanged: _changed,
      child: SelectionContainer(delegate: _lines, child: widget.child),
    ),
  );
}

/// The field's lines copied a line apart, where a page's run on into one
/// another: each line is a text of its own.
final class _LinesApart extends StaticSelectionContainerDelegate {
  @override
  SelectedContent? getSelectedContent() {
    final said = [
      for (final selectable in selectables)
        if (selectable.getSelectedContent()?.plainText case final text?
            when text.isNotEmpty)
          text,
    ];
    return said.isEmpty ? null : SelectedContent(plainText: said.join('\n'));
  }
}

/// The session's line of state, in the window's status bar
/// ([WindowStatusBar]) since 2026-11-11: its name with its program's sign,
/// then what the owner wants at hand. Its settings open from the bar's menu.
/// Once the heading of the field over the strip, it is a line
/// of its own by the owner's word of 2026-11-09: «линию заголовка сделай
/// самостоятельной: перенеси в самый низ (ниже Терминала), шрифт меньше. она
/// станет строкой состояния, а не заголовком».
///
/// The name stands on the blue ground the panel gives the row of the
/// session the owner is working in ([hereGround]), with the row's name and
/// sign colours on it: «попробуй каким-то образом выделить название.
/// добавить яркий фон?». It is that session whose console is in the centre.
///
/// The name came first by the owner's word of 2026-11-06, «первой строчкой
/// название сессии со значком», and after it what he wants at hand, «давай
/// первые три»: its state and how long it has been in it, its folder — the
/// main checkout's for a worktree — and its branch with what is not pushed,
/// as the Git block says it. One line, whatever the width: a fact that does
/// not fit at the end is left out, and the name, which may take half of the
/// line, ends in an ellipsis.
///
/// The branch comes from a [GitWatch] of the line's own, following the
/// session's folder while the line is there.
final class SessionStatusLine extends StatefulWidget {
  const SessionStatusLine({super.key, required this.session, this.watch});

  /// The line's height in the window's status bar ([WindowStatusBar]),
  /// which draws the ground and the line over it.
  static const height = 20.0;

  final AgentSession session;

  /// Makes the line's watch; the window's own by default, a double in the
  /// tests.
  final GitWatch Function()? watch;

  @override
  State<SessionStatusLine> createState() => _SessionStatusLineState();
}

final class _SessionStatusLineState extends State<SessionStatusLine> {
  late final GitWatch _watch = (widget.watch ?? GitWatch.new)();

  @override
  void dispose() {
    _watch.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _watch,
    builder: (context, _) {
      // Told while building, as the Git block tells its own.
      _watch.follow(_folder(widget.session.cwd));
      return _SessionStatus(session: widget.session, git: _watch);
    },
  );

  /// The session's folder whole: the helper writes the owner's home `~`.
  static String? _folder(String? cwd) {
    if (cwd == null) return null;
    if (cwd != '~' && !cwd.startsWith('~/')) return cwd;
    final home = Platform.environment['HOME'];
    return home == null ? null : '$home${cwd.substring(1)}';
  }
}

final class _SessionStatus extends StatelessWidget {
  const _SessionStatus({required this.session, required this.git});

  final AgentSession session;
  final GitWatch git;

  /// The side of the line's type: the terminal strip's, smaller than the
  /// field's 12, «шрифт меньше».
  static const _size = 11.0;

  /// The line height of the name on its ground: the panel's rows', as it
  /// was taken when the sign was set by hand, a point under the middle as
  /// on a row; [SignBeside] now sets it at any height. Read from the panel
  /// theme's type geometry, which
  /// [Theme.of] lays over its text theme: the text theme itself carries no
  /// heights. English and Russian are both of its English-like scripts.
  static final _nameHeight =
      saqlumeTheme.typography.englishLike.bodySmall!.height!;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final brightness = theme.brightness;
    // In the words of the panels the bar stands under, not in the section's:
    // «фон такой же как у панелей. цвета текста обычные (не из палитры
    // разделов)» (the owner, 2026-11-11). The theme is the panels' own: the
    // window hands it down to the bar.
    final body = theme.textTheme.bodySmall;
    final plain = TextStyle(
      fontSize: _size,
      color: loudIn(theme, body, null)?.color ?? theme.colorScheme.onSurface,
    );
    final quiet = plain.copyWith(
      color:
          quietIn(theme, body, null)?.color ??
          theme.colorScheme.onSurfaceVariant,
    );
    final facts = _facts(
      words,
      brightness,
      plain,
      quiet,
      SessionHeadingScope.of(context),
      _mark(context, quiet),
    );
    Widget inLine(Widget child) => SizedBox(
      height: SessionStatusLine.height,
      child: Center(widthFactor: 1, child: child),
    );
    // No button at the end: the bar's right button opens its menu, and the
    // settings are there, «кнопку настроек убрать. сделать меню по правой
    // кнопке. оттуда в настройки» (the owner, 2026-11-11).
    return SizedBox(
      height: SessionStatusLine.height,
      child: Row(
        children: [
          Expanded(
            // The name takes what it needs, up to half the line, and the
            // facts all the rest. A Flexible name beside Expanded facts
            // halved the line whatever the name's length, and a short name
            // left the branch out of a line with room to spare: «почему это
            // не видно в статусбаре?» (the owner, 2026-11-15).
            child: LayoutBuilder(
              builder: (context, room) => Row(
                key: const ValueKey('session-status'),
                children: [
                  ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: room.maxWidth / 2),
                    child: _NameCard(
                      session: session,
                      child: _named(
                        quiet,
                        sessionNameColour(context, session.id),
                      ),
                    ),
                  ),
                  Expanded(
                    // The facts that do not fit go to a second run, which
                    // the line's height leaves out of sight.
                    child: Wrap(
                      clipBehavior: Clip.hardEdge,
                      children: [
                        for (final (index, (fact, tip, card)) in facts.indexed)
                          inLine(
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                // A dot after the name as between the facts:
                                // «после названия сессии добавь среднюю точку»
                                // (the owner, 2026-11-11), now that the name
                                // has no ground of its own to end on.
                                Text(
                                  '  ·  ',
                                  key: index == 0
                                      ? const ValueKey(
                                          'session-status-first-dot',
                                        )
                                      : null,
                                  style: quiet,
                                ),
                                Flexible(
                                  child: _Explained(
                                    tip,
                                    card: card,
                                    of: session.id,
                                    child: Text.rich(
                                      fact,
                                      maxLines: 1,
                                      softWrap: false,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

extension on _SessionStatus {
  /// The side of the session's sign before its state.
  static const _markSize = 12.0;

  /// The sign of the session's state as its row on the Agents block wears
  /// it — the robot at work, waiting or calling, the cup of a launch, the
  /// crossed robot of one the owner stopped watching — before the state's
  /// words: «добавь в строку статуса значок состояния сессии (робота/чашку)»
  /// (the owner, 2026-11-09). None for a state this build cannot name, as
  /// the row has none.
  Widget? _mark(BuildContext context, TextStyle quiet) {
    final muted = SessionSectionsScope.mutedOf(context);
    final brightness = Theme.of(context).brightness;
    final mark = sessionMark(
      session,
      brightness == Brightness.dark ? saqlumeDarkTheme : saqlumeTheme,
      isMuted: muted.contains(session.id),
      unseen: isCalling(session, muted: muted),
      still: quiet.color,
      mutedAccent: quiet.color,
    );
    if (mark == null) return null;
    return Padding(
      key: const ValueKey('session-status-mark'),
      padding: const EdgeInsets.only(right: 4),
      child: SizedBox.square(
        dimension: _markSize,
        child: FittedBox(child: mark),
      ),
    );
  }

  /// The session's name with its program's sign, on the bar's own ground in
  /// the colour of its section, [named]: «название сессии на обычном фоне,
  /// но цветом раздела (как названия сессий в карточках)» (the owner,
  /// 2026-11-11). Until then it stood on its row's blue, a block from the
  /// line's left edge. As its row on the panel sets them ([CompactRow]'s name
  /// mark): the sign in a square as wide as the spark at the name's size,
  /// three points before the name, in a line as tall as the row's
  /// ([_SessionStatus._nameHeight]).
  Widget _named(TextStyle quiet, Color named) {
    const size = _SessionStatus._size;
    final vendor = session.vendor;
    final style = quiet.copyWith(
      color: named,
      fontWeight: FontWeight.w600,
      height: _SessionStatus._nameHeight,
    );
    final name = Text(
      panelLabel(session),
      maxLines: 1,
      softWrap: false,
      overflow: TextOverflow.ellipsis,
      style: style,
    );
    final scale = VendorMark.scaleBeside(size);
    return SizedBox(
      key: const ValueKey('session-status-name'),
      height: SessionStatusLine.height,
      // As wide as the name, not as the room it may take.
      child: Align(
        widthFactor: 1,
        alignment: Alignment.centerLeft,
        child: !VendorMark.draws(vendor)
            ? name
            : Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SignBeside(
                    style: style,
                    width: VendorMark.sideOf(AgentVendor.claude) * scale,
                    child: VendorMark(
                      vendor,
                      size: VendorMark.sideOf(vendor) * scale,
                      // In colour: Claude's spark in its own, «значок агента
                      // сделай цветным» (the owner, 2026-11-09). OpenAI's
                      // knot, white in the original, in the name's.
                      color: vendor == AgentVendor.claude
                          ? claudeColour
                          : named,
                    ),
                  ),
                  const SizedBox(width: 3),
                  Flexible(child: name),
                ],
              ),
      ),
    );
  }

  /// What stands after the name, in the order and with the parts the owner
  /// set in the settings ([SessionHeading]): «нужны настройки этой линии со
  /// всеми возможными параметрами, чтобы пользователь сам мог выбрать»
  /// (2026-11-07), each with what it means: «дай тултипы значениям заголовка
  /// сессии с объяснением: сейчас непонятно, почему в заголовке два раза
  /// saqlume» (the owner, 2026-11-07) — the session's name and its folder,
  /// which are often one word.
  ///
  /// Two lives beside the state's time, which says only how long this turn
  /// has gone: the process's, «покажи полное время жизни сессии
  /// в заголовке», and the conversation's, which a resumed session began
  /// before its process, «нужно и время от начала беседы». The branch and
  /// what it has against its upstream and main read as one, as the Git block
  /// says them, when they stand side by side.
  /// Stands for the time in the conversation's words while they are cut
  /// round it: no language writes it.
  static const _timeMark = '\u{1}';

  List<_Fact> _facts(
    AppLocalizations words,
    Brightness brightness,
    TextStyle plain,
    TextStyle quiet,
    SessionHeading heading,
    Widget? mark,
  ) {
    String time(DateTime since) => heading.exactTimes
        ? formatExactDuration(words, _since(since))
        : formatDuration(words, _since(since));
    final state = agentSessionStateLabel(words, session);
    final stateColour = agentStateColour(session.state, brightness);
    final checkout = git.checkout;
    final branch = checkout?.branch ?? checkout?.commit?.substring(0, 7);
    final upstream = git.facts.upstream;
    final base = git.facts.base;
    final spans = <_Fact>[];
    // Whether the last span is the branch's, which its marks join, and their
    // explanations with them.
    var onBranch = false;
    // Everything but the state in the quiet words: «тексты в статусе, кроме
    // текущего состояния, сделай тихими» (the owner, 2026-11-09).
    void add(
      String? text,
      String tip, {
      TextStyle? style,
      bool git = false,
      List<InlineSpan>? parts,
      WidgetBuilder? card,
    }) {
      if (text == null || text.isEmpty) return;
      if (parts != null) {
        spans.add((
          TextSpan(style: style ?? quiet, children: parts),
          tip,
          card,
        ));
      } else if (git && onBranch) {
        final (last, lastTip, _) = spans.removeLast();
        spans.add((
          TextSpan(text: '${last.text} $text', style: last.style),
          '$lastTip\n$tip',
          null,
        ));
      } else {
        spans.add((TextSpan(text: text, style: style ?? quiet), tip, card));
      }
      onBranch = git;
    }

    for (final part in heading.shown) {
      switch (part) {
        case SessionHeadingPart.state:
          final said = switch (session.stateSince) {
            final since? => '$state ${time(since)}',
            null => state,
          };
          final style = stateColour == null
              ? plain
              : plain.copyWith(color: stateColour);
          add(
            said,
            words.sessionTipState,
            style: style,
            parts: mark == null
                ? null
                : [
                    WidgetSpan(
                      alignment: PlaceholderAlignment.middle,
                      child: mark,
                    ),
                    TextSpan(text: said, style: style),
                  ],
          );
        case SessionHeadingPart.conversation:
          if (session.conversationStartedAt case final since?) {
            final said = words.sessionWordsConversation(time(since));
            final started = session.startedAt;
            if (started != null && since.isAfter(started)) {
              // Begun after its process: /clear, a new conversation, or a
              // first message a while after the start. A quiet ↻ before the
              // time says so, and its tip why: «беседа ↻ 25 мин», the owner's
              // pick of 2026-11-09 after «как может так получиться, что время
              // беседы меньше, чем время процесса?».
              final [before, after] = words
                  .sessionWordsConversation(_timeMark)
                  .split(_timeMark);
              add(
                said,
                '${words.sessionTipConversation}\n'
                '${words.sessionTipConversationLater}',
                parts: [
                  TextSpan(text: before),
                  TextSpan(text: '↻ ', style: quiet),
                  TextSpan(text: '${time(since)}$after'),
                ],
              );
            } else {
              add(said, words.sessionTipConversation);
            }
          }
        case SessionHeadingPart.process:
          if (session.startedAt case final since?) {
            add(
              words.sessionWordsProcess(time(since)),
              words.sessionTipProcess,
            );
          }
        case SessionHeadingPart.folder:
          add(
            _lastPart(session.project ?? session.cwd) ?? session.cwdBasename,
            words.sessionTipFolder,
          );
        case SessionHeadingPart.branch:
          add(branch, words.sessionTipBranch, git: true);
        case SessionHeadingPart.pushed:
          if (upstream case (:final ahead, :final behind)) {
            add(
              [if (ahead > 0) '↑$ahead', if (behind > 0) '↓$behind'].join(' '),
              words.sessionTipPushed,
              git: true,
            );
          }
        case SessionHeadingPart.againstMain:
          if (checkout?.isMain == false) {
            if (base case (:final ahead, behind: _)) {
              add(
                ahead > 0 ? '+$ahead' : words.worktreeMerged,
                words.sessionTipAgainstMain,
                git: true,
              );
            }
          }
        case SessionHeadingPart.context:
          // Claude Code's alone: no other agent's line says it.
          if ((session.vendor, session.contextWindow) case (
            AgentVendor.claude,
            final context?,
          )) {
            // Rounded once, so that the colour and the number agree.
            final said = context.usedPercentage.roundToDouble();
            final shown = words.sessionWordsContext(formatWholePercent(said));
            final tokens = words.sessionContextTokens(
              formatTokens(context.totalInputTokens),
              formatTokens(context.contextWindowSize),
            );
            // Said only where the numbers show it: with auto-compact off
            // the share is of the whole window, and nothing compacts.
            // «показывай окно сжатия в карточке» (the owner, 2026-12-08,
            // task 94): where the percent tells it, about how many tokens.
            final compacts = switch (context.compactionWindow) {
              final window? => words.sessionContextCompactsNear(
                formatTokens(window),
              ),
              null when context.ofTheCompaction => words.sessionContextCompacts,
              null => null,
            };
            add(
              shown,
              // What VoiceOver reads for the words: the card opens only
              // under a pointer.
              [shown, tokens, ?compacts].join('\n'),
              // The quiet words always carry a colour (see `build`).
              style: quiet.copyWith(
                color: MetricChart.usedColour(said, calm: quiet.color!),
              ),
              // «сделай карточку, а не тултип», «и покороче» (the owner,
              // 2026-12-07, task 94): the tokens of the window, and when
              // Claude Code compacts; the percent stands on the bar.
              card: (context) {
                final theme = Theme.of(context);
                final body = theme.textTheme.bodySmall;
                return HoverCardSurface(
                  children: [
                    Text(tokens, style: body),
                    if (compacts != null)
                      Text(
                        compacts,
                        style: body?.copyWith(color: cardQuietColour(theme)),
                      ),
                  ],
                );
              },
            );
          }
      }
    }
    return spans;
  }

  Duration _since(DateTime since) {
    final length = clock.now().difference(since);
    return length.isNegative ? Duration.zero : length;
  }

  static String? _lastPart(String? path) =>
      path?.split('/').where((part) => part.isNotEmpty).lastOrNull;
}

/// The owner's messages, at most [shortLines] lines of them. Nothing shows
/// them whole: «тултипы нигде не нужы» (the owner, 2026-11-28); History
/// has them. Under the pointer they showed over the console from
/// 2026-11-13, as an answer did. Its paragraphs stand apart
/// by a third of a line, as a commit's do in the Git card, rather than by
/// the empty line the owner typed: «можешь вместо двойных переводов строки
/// сделать пробел между абзацами, как сейчас в коммитах?» (2026-11-06).
final class _Folded extends StatefulWidget {
  const _Folded(
    this.text, {
    required this.textKey,
    required this.shortLines,
    this.messageGap = SessionWordsField.paragraphGap,
    required this.style,
    required this.paint,
    this.starts = const [0],
    this.ground,
    required this.links,
    required this.folder,
    this.lead = 0,
    this.trail = 0,
    this.mark,
    this.aside,
    this.onMessage,
  });

  /// Told the index of the message a click on its words fell on; none,
  /// they take no click.
  final ValueChanged<int>? onMessage;

  /// The most lines the owner's message takes: «у промптов в сводке
  /// ограничение сделай 3 строки» (the owner, 2026-11-27). Five from
  /// «в сводке промпты расширь до 5 строк» (the owner's TODO.md,
  /// 2026-11-13); three before that, «да, 3 строки максимум».
  static const askLines = 3;

  /// The key of each message's ground, its index after a dash.
  static const groundKey = 'session-words-ask-ground';

  /// What the markdown draws: the cuts below are made in it, so a mark is
  /// never cut in two.
  final _Marked text;

  /// The key of its text, by which the tests find it.
  final Key textKey;

  /// The most lines it takes.
  final int shortLines;

  /// How far apart two messages stand, of a line: none, one block.
  final double messageGap;
  final TextStyle style;
  final MdPaint paint;

  /// What a Command-click on a link opens, from the session's [folder].
  final ConsoleLinks links;
  final String? folder;

  /// Where in [text] each message starts, the first at 0: each stands a
  /// paragraph after the one before it.
  final List<int> starts;

  /// The ground each message stands on, its own; none when null. With
  /// one, it reaches across [lead] and [trail] to the field's edges.
  final Color? ground;

  /// The room on the left of the text, where each message's [mark] stands
  /// by its first line, and on the right, where its [aside] does.
  final double lead;
  final double trail;
  final Widget Function(int message)? mark;
  final Widget? Function(int message)? aside;

  @override
  State<_Folded> createState() => _FoldedState();
}

/// A piece of a [_Marked] text, [to] exclusive, an ellipsis [before] or
/// [after] it where the text goes on.
typedef _Cut = ({int from, int to, bool before, bool after});

final class _FoldedState extends State<_Folded> {
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final lead = widget.lead, trail = widget.trail;
      final whole = constraints.maxWidth;
      final width = math.max(0.0, whole - lead - trail);
      final cuts = _short(context, width);
      final ground = widget.ground;
      if (ground == null) return _text(cuts);
      final grounds = _grounds(context, cuts, width);
      // Each message's first piece: its sign and its time stand by it.
      final firsts = <int, double>{};
      for (final (message, rect) in grounds) {
        firsts.putIfAbsent(message, () => rect.top);
      }
      // Across the whole line with the sign and the time, as History's
      // frames: past the text's own edges only where nothing stands
      // beside it.
      final over = lead == 0 && trail == 0 ? _groundOver : _rowsInset;
      return Stack(
        clipBehavior: Clip.none,
        children: [
          for (final (index, (_, rect)) in grounds.indexed)
            Positioned.fromRect(
              rect: Rect.fromLTRB(
                lead == 0 && trail == 0 ? rect.left : -over,
                rect.top,
                lead == 0 && trail == 0 ? rect.right : whole + over,
                rect.bottom,
              ),
              child: DecoratedBox(
                key: ValueKey('${_Folded.groundKey}-$index'),
                decoration: BoxDecoration(color: ground),
              ),
            ),
          SizedBox(
            width: whole,
            child: Padding(
              padding: EdgeInsets.only(left: lead, right: trail),
              child: _text(cuts),
            ),
          ),
          if (cuts.firstOrNull?.before ?? false) _hanging(lead),
          for (final MapEntry(key: message, value: top) in firsts.entries) ...[
            if (widget.mark case final mark?)
              Positioned(left: 0, top: top, child: mark(message)),
            if (widget.aside?.call(message) case final aside?)
              Positioned(right: 0, top: top, child: aside),
          ],
        ],
      );
    },
  );

  /// Where each message of [cuts] stands laid out at [width], by its index
  /// in [_Folded.starts]: as wide as the line and a little over, from the
  /// top of its first line to the bottom of its last, its paragraphs one
  /// ground; the gap between two messages [_Folded.messageGap].
  List<(int, Rect)> _grounds(
    BuildContext context,
    List<_Cut> cuts,
    double width,
  ) {
    final painter = TextPainter(
      text: TextSpan(
        style: DefaultTextStyle.of(context).style.merge(widget.style),
        children: [_span(cuts)],
      ),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout(maxWidth: width);
    try {
      final starts = widget.starts;
      final grounds = <(int, Rect)>[];
      // Where each cut stands in the span: an ellipsis after it is one unit,
      // and the gap between two cuts [_gapUnits]. The one before hangs outside.
      final spans = <(int, int)>[];
      var at = 0;
      for (final cut in cuts) {
        if (spans.isNotEmpty) at += _gapUnits;
        final end = at + cut.to - cut.from + (cut.after ? 1 : 0);
        spans.add((at, end));
        at = end;
      }
      final spanEnd = at;
      // The lines' own edges, from the top: a glyph's box runs over its
      // line's, and a ground on it stood 0.4 pt over the line, its stripe
      // wider than the gap under it, «визуально кажется, что меньше»
      // (the owner, 2026-11-16).
      final edges = [0.0];
      for (final line in painter.computeLineMetrics()) {
        edges.add(edges.last + line.height);
      }
      (double, double) lineOf(TextBox box) {
        final middle = (box.top + box.bottom) / 2;
        for (var i = 1; i < edges.length; i++) {
          if (middle < edges[i]) return (edges[i - 1], edges[i]);
        }
        return (box.top, box.bottom);
      }

      for (final (index, cut) in cuts.indexed) {
        final (cutStart, cutEnd) = spans[index];
        // From the text's units to the span's.
        final shift = cutStart - cut.from;
        for (var message = 0; message < starts.length; message++) {
          final start = starts[message];
          final end = message + 1 < starts.length
              ? starts[message + 1] - 2
              : widget.text.text.length;
          final from = start <= cut.from ? cutStart : start + shift;
          final to = end >= cut.to ? cutEnd : end + shift;
          if (to <= from) continue;
          final boxes = painter.getBoxesForSelection(
            TextSelection(baseOffset: from, extentOffset: to),
            boxHeightStyle: BoxHeightStyle.max,
          );
          if (boxes.isEmpty) continue;
          // The first and the last reach the text's own edges, the leading
          // of a line with them.
          grounds.add((
            message,
            Rect.fromLTRB(
              -_groundOver,
              from == 0
                  ? 0
                  : boxes.map((box) => lineOf(box).$1).reduce(math.min),
              width + _groundOver,
              to == spanEnd
                  ? painter.height
                  : boxes.map((box) => lineOf(box).$2).reduce(math.max),
            ),
          ));
        }
      }
      return grounds;
    } finally {
      painter.dispose();
    }
  }

  /// The ellipsis ahead of the first message shown, where there are more
  /// before it: in the cell before its words, between its sign and them,
  /// so that its words stand where they stand shown whole: «в текущих
  /// промтах видно, что первая строка (с ...) не совпадает по позиции
  /// с этой же строкой в открытом промпте. нижние совпадают» (the owner,
  /// 2026-11-16). It was a unit of the words, and moved them a cell on.
  Widget _hanging(double lead) => Positioned(
    left: lead - lead / MdFrame.lead,
    top: 0,
    child: ExcludeSemantics(
      child: Text(
        '…',
        key: ValueKey('${_Folded.groundKey}-before'),
        style: widget.style,
      ),
    ),
  );

  Widget _text(List<_Cut> cuts) => _Linked(
    text: widget.text,
    links: widget.links,
    folder: widget.folder,
    unitAt: (offset) => _unitOf(cuts, offset, gap: _gapUnits),
    onPressed: switch (widget.onMessage) {
      final told? => (unit) => told(
        widget.starts
            .lastIndexWhere((start) => start <= unit)
            .clamp(0, widget.starts.length - 1),
      ),
      null => null,
    },
    builder: (pointed) => Text.rich(
      _span(cuts, pointed: pointed),
      key: widget.textKey,
      style: widget.style,
    ),
  );

  /// [cuts] one after another, a paragraph's gap between two; the ellipsis
  /// ahead of the first hangs outside them ([_hanging]).
  TextSpan _span(List<_Cut> cuts, {int? pointed}) => TextSpan(
    children: [
      for (final (index, cut) in cuts.indexed) ...[
        if (index > 0) ..._messageGap(),
        _marks(
          widget.text,
          widget.style,
          widget.paint,
          from: cut.from,
          to: cut.to,
          after: cut.after,
          pointed: pointed,
        ),
      ],
    ],
  );

  /// The gap between two messages ([_Folded.messageGap]): a line break, and
  /// an empty line that much of a line high where they stand apart.
  List<InlineSpan> _messageGap() {
    final gap = widget.messageGap;
    if (gap == 0) return const [TextSpan(text: '\n')];
    return [
      const TextSpan(text: '\n'),
      TextSpan(
        text: '\n',
        style: gap == 1
            ? null
            : TextStyle(fontSize: (widget.style.fontSize ?? 12) * gap),
      ),
    ];
  }

  /// The units of the span [_messageGap] takes.
  int get _gapUnits => widget.messageGap == 0 ? 1 : 2;

  /// The unit of the text at [offset] of [_span]: null on an ellipsis or
  /// the gap between two cuts, [gap] units.
  static int? _unitOf(List<_Cut> cuts, int offset, {required int gap}) {
    var at = 0;
    for (final (index, cut) in cuts.indexed) {
      if (index > 0) at += gap;
      final length = cut.to - cut.from;
      if (offset >= at && offset < at + length) return cut.from + offset - at;
      at += length;
      if (cut.after) at += 1;
    }
    return null;
  }

  /// Each message from its start, [_Folded.shortLines] lines in all, an
  /// ellipsis at a message's end where it goes on: «последний промпт всегда
  /// показывай с начала, если не вмещается, обрезай с конца» (the owner,
  /// 2026-11-10). Several share the lines: «если промптов несколько, то
  /// одна строка на промпт. если больше 3-х, то у верхнего в начале
  /// многоточие. если два, то первому одна строка, второму две. если второй
  /// вмещается на одну, то первому две или одна, второму одна» (the owner,
  /// 2026-11-12). That was said of three lines; at five each message
  /// still has a line, and the lines left over go to the latest as far as
  /// it needs them, then to the one before it, and so on up: at three
  /// lines it comes to the same. Until then the ones before showed their
  /// end as far as there was room, the latest taking all the lines when it
  /// could. The gap between paragraphs is not counted: «в данном случае
  /// было бы лучше оставить третью строку и на ней многоточие».
  List<_Cut> _short(BuildContext context, double width) {
    final text = widget.text.text;
    final starts = widget.starts;
    final messages = [
      for (var index = 0; index < starts.length; index++)
        (
          from: starts[index],
          to: index + 1 < starts.length ? starts[index + 1] - 2 : text.length,
        ),
    ];
    final lines = widget.shortLines;
    if (messages.length == 1) {
      return [_lead(context, width, messages.single, lines)];
    }
    final more = messages.length > lines;
    final shown = more ? messages.sublist(messages.length - lines) : messages;
    var spare = lines - shown.length;
    final cuts = <_Cut>[];
    for (var index = shown.length - 1; index >= 0; index--) {
      final before = index == 0 && more;
      var taken = 1;
      var cut = _lead(context, width, shown[index], taken, before: before);
      while (cut.after && taken <= spare) {
        taken++;
        cut = _lead(context, width, shown[index], taken, before: before);
      }
      spare -= taken - 1;
      cuts.insert(0, cut);
    }
    return cuts;
  }

  /// [message] from its start cut to [lines] lines, with an ellipsis at its
  /// end where it goes on; [before], an ellipsis ahead of it too, where
  /// there are more messages before it.
  _Cut _lead(
    BuildContext context,
    double width,
    ({int from, int to}) message,
    int lines, {
    bool before = false,
  }) {
    final text = widget.text.text;
    final from = message.from;
    var end = message.to;
    // Each round takes at least one character off.
    for (var round = 0; round <= message.to - from; round++) {
      var to = end;
      if (end < message.to) {
        while (to > from && text[to - 1].trim().isEmpty) {
          to--;
        }
      }
      final shown = (
        from: from,
        to: to,
        before: before,
        after: end < message.to,
      );
      final cut = _measure(context, [shown], width, (painter, said) {
        if (said.length <= lines) return null;
        // Where the last line kept ends, in the text's units.
        return from +
            painter
                .getPositionForOffset(Offset(width, said[lines - 1].baseline))
                .offset;
      });
      if (cut == null) return shown;
      end = cut < end ? cut : end - 1;
      if (end <= from) return shown;
    }
    return (from: from, to: message.to, before: before, after: false);
  }

  /// What [read] makes of [cuts] laid out at [width]: its painter and the
  /// lines of its words, the gaps between paragraphs left out.
  T? _measure<T>(
    BuildContext context,
    List<_Cut> cuts,
    double width,
    T? Function(TextPainter painter, List<LineMetrics> said) read,
  ) {
    final painter = TextPainter(
      text: TextSpan(
        style: DefaultTextStyle.of(context).style.merge(widget.style),
        children: [_span(cuts)],
      ),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout(maxWidth: width);
    try {
      final lines = painter.computeLineMetrics();
      if (lines.isEmpty) return null;
      final tallest = lines.map((line) => line.height).reduce(math.max);
      // A gap is a line in a type half the size.
      return read(painter, [
        for (final line in lines)
          if (line.height >= tallest * 0.75) line,
      ]);
    } finally {
      painter.dispose();
    }
  }
}

/// A line of the field read as markdown ([_markdown]), in [style], laid
/// out at the field's width; its links open with a Command-click
/// ([_Linked]).
Widget _markedText(
  String source, {
  required MdPaint paint,
  required TextStyle style,
  required ConsoleLinks links,
  required String? folder,
  Key? key,
  VoidCallback? onPressed,
}) => LayoutBuilder(
  builder: (context, constraints) {
    final text = _markdown(
      source,
      _columnsIn(context, style, constraints.maxWidth),
    );
    return _Linked(
      text: text,
      links: links,
      folder: folder,
      unitAt: (offset) => offset,
      onPressed: onPressed == null ? null : (_) => onPressed(),
      builder: (pointed) => Text.rich(
        _marks(text, style, paint, pointed: pointed),
        key: key,
        style: style,
      ),
    );
  },
);

/// A text of the field whose links open as History's do: a Command-click
/// on a link opens it, and on a path written bare, what it names, read
/// from [folder]. The link under the mouse is underlined, as Claude Code
/// underlines its links in the console (2.1.323), and with Command held a
/// hand stands over it. «в сводке ссылки не работают» (the owner,
/// 2026-11-13), then «как консоль».
final class _Linked extends StatefulWidget {
  const _Linked({
    required this.text,
    required this.links,
    required this.folder,
    required this.unitAt,
    required this.builder,
    this.onPressed,
  });

  /// Told the unit a plain click on the words fell on, a click with no
  /// key held that did not move; none, the words take none, and the
  /// selection's cursor stands over them.
  final ValueChanged<int>? onPressed;

  final _Marked text;
  final ConsoleLinks links;

  /// The session's folder, which relative paths are read from.
  final String? folder;

  /// The unit of [text] drawn at [offset] of the text [builder] draws;
  /// null where it draws one of its own, an ellipsis or a gap.
  final int? Function(int offset) unitAt;

  /// The text, the link [pointed] at underlined ([_marks]).
  final Widget Function(int? pointed) builder;

  @override
  State<_Linked> createState() => _LinkedState();
}

final class _LinkedState extends State<_Linked> {
  final _seeker = ConsoleFileMenuController();

  /// Where the mouse is over the text, globally; null away from it.
  Offset? _hoverAt;

  /// The link under the mouse, by its number.
  int? _pointed;

  /// Whether Command is held: the hand over [_pointed]. The hand is the
  /// selection's cursor, not the spans': a paragraph takes a span whose
  /// cursor alone changed for the same ([TextSpan.compareTo]) and keeps
  /// the old one.
  var _command = false;

  /// Where a press with Command went down, until it comes up.
  Offset? _pressAt;

  /// Where a plain press went down, until it comes up
  /// ([_Linked.onPressed]).
  Offset? _plainAt;

  /// Whether the mouse is over the words: the hand there, with
  /// [_Linked.onPressed].
  var _overWords = false;

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_keyChanged);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_keyChanged);
    super.dispose();
  }

  bool _keyChanged(KeyEvent event) {
    _point();
    return false;
  }

  void _hover(PointerEvent event) {
    _hoverAt = event.position;
    _point();
  }

  /// Takes [_pointed] anew, the link under [_hoverAt], and [_command].
  void _point() {
    final at = _hoverAt;
    final unit = at == null ? null : _unitUnder(at);
    final command = HardwareKeyboard.instance.isMetaPressed;
    final link = unit == null ? -1 : widget.text.linkOf[unit];
    final pointed = link < 0 ? null : link;
    final over = unit != null;
    if ((pointed == _pointed && command == _command && over == _overWords) ||
        !mounted) {
      return;
    }
    setState(() {
      _pointed = pointed;
      _command = command;
      _overWords = over;
    });
  }

  /// The unit of [_Linked.text] whose glyph is under [global].
  int? _unitUnder(Offset global) {
    final paragraph = _paragraphIn(context.findRenderObject());
    if (paragraph == null || !paragraph.attached) return null;
    final local = paragraph.globalToLocal(global);
    if (!(Offset.zero & paragraph.size).contains(local)) return null;
    final caret = paragraph.getPositionForOffset(local).offset;
    for (final offset in [caret, caret - 1]) {
      if (offset < 0) continue;
      final boxes = paragraph.getBoxesForSelection(
        TextSelection(baseOffset: offset, extentOffset: offset + 1),
      );
      if (!boxes.any((box) => box.toRect().contains(local))) continue;
      final unit = widget.unitAt(offset);
      if (unit == null || unit < 0 || unit >= widget.text.text.length) {
        return null;
      }
      return unit;
    }
    return null;
  }

  /// Opens what the unit under [global] names: its link, or a path the
  /// line holding it names, as the console finds one.
  void _open(Offset global) {
    final unit = _unitUnder(global);
    if (unit == null) return;
    final text = widget.text;
    final folder = widget.folder;
    final link = text.linkOf[unit];
    String? target;
    if (link >= 0) {
      final written = text.targets[link];
      // A section of a page the field does not show.
      if (written.startsWith('#')) return;
      target = folder == null ? written : mdLinkPath(written, folder: folder);
    } else {
      final words = text.text;
      target = _codeRunsAt(text, unit)
          .where((run) => widget.links.target(run, folder: folder) != null)
          .firstOrNull;
      if (target == null) {
        final start = unit == 0 ? 0 : words.lastIndexOf('\n', unit - 1) + 1;
        final end = words.indexOf('\n', unit);
        target = lineLinkAt(
          widget.links,
          words.substring(start, end < 0 ? words.length : end),
          unit - start,
          folder: folder,
        );
      }
    }
    if (target == null) return;
    _seeker.follow(target, global, folder: folder);
  }

  @override
  Widget build(BuildContext context) => ConsoleFileMenu(
    links: widget.links,
    controller: _seeker,
    child: MouseRegion(
      opaque: false,
      onEnter: _hover,
      onHover: _hover,
      onExit: (_) {
        _hoverAt = null;
        _point();
      },
      child: Listener(
        onPointerDown: (event) {
          final keys = HardwareKeyboard.instance;
          final primary = event.buttons == kPrimaryButton;
          _pressAt = primary && keys.isMetaPressed ? event.position : null;
          _plainAt =
              primary &&
                  !keys.isMetaPressed &&
                  !keys.isShiftPressed &&
                  !keys.isControlPressed &&
                  !keys.isAltPressed
              ? event.position
              : null;
        },
        onPointerUp: (event) {
          final at = _pressAt;
          final plain = _plainAt;
          _pressAt = null;
          _plainAt = null;
          if (at != null && (event.position - at).distance <= kTouchSlop) {
            _open(at);
          }
          final pressed = widget.onPressed;
          if (plain != null &&
              pressed != null &&
              (event.position - plain).distance <= kTouchSlop) {
            final unit = _unitUnder(plain);
            if (unit != null) pressed(unit);
          }
        },
        onPointerCancel: (_) => _pressAt = _plainAt = null,
        // The text under a selection area stands in a region of its own
        // with the selection's cursor ([Text]), over this one.
        child: DefaultSelectionStyle.merge(
          mouseCursor:
              (_pointed != null && _command) ||
                  (widget.onPressed != null && _overWords)
              ? SystemMouseCursors.click
              : null,
          child: widget.builder(_pointed),
        ),
      ),
    ),
  );
}

/// The first paragraph at or under [object].
RenderParagraph? _paragraphIn(RenderObject? object) {
  if (object == null || object is RenderParagraph) {
    return object as RenderParagraph?;
  }
  RenderParagraph? found;
  object.visitChildren((child) => found ??= _paragraphIn(child));
  return found;
}

/// How many of [style]'s cells go into [width]: the console's type has
/// one width for every character.
int _columnsIn(BuildContext context, TextStyle style, double width) {
  if (!width.isFinite) return 1000;
  const probe = 'mmmmmmmmmm';
  final painter = TextPainter(
    text: TextSpan(
      text: probe,
      style: DefaultTextStyle.of(context).style.merge(style),
    ),
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
  )..layout();
  final cell = painter.width / probe.length;
  painter.dispose();
  return cell <= 0 ? 1000 : math.max(1, (width / cell).floor());
}

/// The words in code's ink ([MdInk.code]) around [unit] of [text], without
/// the spaces at their ends, over a line the layout broke them at: what a
/// path in backticks was, its backticks gone; then the words of the line
/// alone. Nothing outside code.
///
/// A path in backticks may hold spaces, as the console's pattern's may not
/// before its first dot (the owner, 2026-11-24). A break the layout made
/// stands for a space, where the words broke; the caller asks the disk.
List<String> _codeRunsAt(_Marked text, int unit) {
  final words = text.text;
  final inks = text.inks;
  bool code(int at) =>
      at >= 0 && at < inks.length && inks[at] & MdInk.code != 0;
  bool breakAt(int at) =>
      at >= 0 && at < words.length && words.codeUnitAt(at) == 0x0A;
  if (!code(unit)) return const [];
  var lineStart = unit;
  while (code(lineStart - 1)) {
    lineStart--;
  }
  var lineEnd = unit + 1;
  while (code(lineEnd)) {
    lineEnd++;
  }
  var start = lineStart;
  while (breakAt(start - 1) && code(start - 2)) {
    start -= 2;
    while (code(start - 1)) {
      start--;
    }
  }
  var end = lineEnd;
  while (breakAt(end) && code(end + 1)) {
    end += 2;
    while (code(end)) {
      end++;
    }
  }
  return {
    words.substring(start, end).replaceAll('\n', ' ').trim(),
    words.substring(lineStart, lineEnd).trim(),
  }.where((run) => run.isNotEmpty).toList();
}

/// A text read as markdown: what the file view draws of it, the marks
/// gone, and the ink ([MdInk]) of each of its units. [linkOf] says, for
/// each unit, which of [targets] its link goes to: -1 outside every link.
typedef _Marked = ({
  String text,
  List<int> inks,
  List<int> linkOf,
  List<String> targets,
});

/// [source] read as markdown and laid out [columns] wide as the file view
/// lays it out ([MdLayout], [MdLook.text]): the marks gone, a heading's
/// `#`s with them, a quote's `>` a bar, its lines one to a line of text.
/// Blocks a blank line apart stand a paragraph apart.
///
/// Two things unlike a file, both as Claude Code shows the owner's words.
/// A table stays as written: «тогда таблицы тоже не рисуй. пусть будет как
/// в claude» (the owner, 2026-11-11). A line break stays a line break,
/// where a file makes it a space: the owner's message keeps the lines he
/// typed.
_Marked _markdown(String source, int columns) {
  // A picker answer's questions in their own colour: «в истории и сводке
  // в строке после пикера сделай вопрос со стрелкой другим цветом» (the
  // owner, 2026-11-13). Each after the first a quiet ` / ` after the one
  // before, as the lines of a message put on one line ([_oneLine]): «этот
  // же знак можно использовать и при склеивании данных от пикера» (the
  // owner, 2026-11-28), where the helper glues them with «; ».
  final said = pickerLines(
    unmarkQuestions(source.replaceAll(_lineBreak, '  \n')),
    lineBreak: _lineJoint,
  );
  final doc = MdDoc.parse(said.text);
  final layout = MdLayout(doc, look: MdLook.text, columns: columns);
  bool asked(int source) => said.questions.any(
    (question) => source >= question.start && source < question.end,
  );
  final joints = [
    for (final question in said.questions.skip(1))
      if (question.start >= _lineJoint.length &&
          said.text.startsWith(_lineJoint, question.start - _lineJoint.length))
        question.start - _lineJoint.length,
  ];
  int markOf(int source) => asked(source)
      ? MdInk.question
      : joints.any(
          (joint) => source >= joint && source < joint + _lineJoint.length,
        )
      ? MdInk.quiet
      : 0;
  final text = StringBuffer();
  final inks = <int>[];
  final linkOf = <int>[];
  final targets = <String>[];
  // A link by its node and its run there: its number in [targets].
  final numbers = <(int, int), int>{};
  void add(String words, List<int> wordInks, [List<int>? wordLinks]) {
    if (text.isNotEmpty || inks.isNotEmpty) {
      text.write('\n');
      inks.add(0);
      linkOf.add(-1);
    }
    text.write(words);
    inks.addAll(wordInks);
    linkOf.addAll(wordLinks ?? List.filled(words.length, -1));
  }

  // The link whose words hold [source] in [node], as History finds it.
  int linkAt(int node, int source, int ink) {
    if (ink & MdInk.link == 0 || source < 0) return -1;
    for (final (index, run) in mdRuns(doc, node).indexed) {
      final target = run.target;
      if (target == null || !run.sources.contains(source)) continue;
      return numbers[(node, index)] ??= (targets..add(target)).length - 1;
    }
    return -1;
  }

  for (var index = 0; index < layout.lineCount; index++) {
    final line = layout.line(index);
    final node = doc.nodes[line.node];
    final own = index - layout.firstLineOf(line.node);
    if (node.kind != MdNodeKind.table || own < 0) {
      add(
        line.text,
        [
          for (var i = 0; i < line.inks.length; i++)
            line.inks[i] | markOf(line.sources[i]),
        ],
        [
          for (var i = 0; i < line.inks.length; i++)
            linkAt(line.node, line.sources[i], line.inks[i]),
        ],
      );
    } else if (own == 0) {
      final written = doc.text
          .substring(node.start, node.end)
          .replaceAll(_beforeBreak, '\n');
      add(written, List.filled(written.length, 0));
    }
  }
  return (
    text: '$text',
    inks: List.unmodifiable(inks),
    linkOf: List.unmodifiable(linkOf),
    targets: List.unmodifiable(targets),
  );
}

/// The spaces at a line's end, which the hard breaks above put there.
final _beforeBreak = RegExp(r'[ \t]+\n');

/// The owner's message without the lines Claude Code wraps a pasted text
/// in, `<pasted_content id="…">` and its closing one: «почему я вижу в
/// промпте строку `<pasted_content>`? что это такое?» (the owner,
/// 2026-11-11). The pasted text stays.
String _unpasted(String message) => message.replaceAll(_pasteTag, '');

/// A line of a paste's tag alone, its line break with it.
final _pasteTag = RegExp(
  r'^[ \t]*</?pasted_content(?:\s[^>\n]*)?>[ \t]*(?:\n|$)',
  multiLine: true,
);

/// [before], then [after] a paragraph below it.
_Marked _joined(_Marked before, _Marked after) => (
  text: '${before.text}\n\n${after.text}',
  inks: List.unmodifiable([...before.inks, 0, 0, ...after.inks]),
  linkOf: List.unmodifiable([
    ...before.linkOf,
    -1,
    -1,
    for (final link in after.linkOf)
      link < 0 ? link : link + before.targets.length,
  ]),
  targets: List.unmodifiable([...before.targets, ...after.targets]),
);

/// How many lines [text] takes as laid out, the gaps between its
/// paragraphs left out.
int _linesOf(_Marked text) =>
    text.text.split('\n').where((line) => line.isNotEmpty).length;

/// The columns a message is laid out in to be put on one line ([_oneLine]):
/// wider than any line the owner writes, so that only the lines he broke
/// stand apart.
const _wide = 1 << 14;

/// What stands between two lines put on one ([_oneLine]) and between two
/// questions of a picker answer ([_markdown]): «склеивай строки
/// предварительно в одну строку через /» (the owner, 2026-11-28).
const _lineJoint = ' / ';

/// [text], laid out [_wide], on one line: its lines and its paragraphs a
/// quiet [_lineJoint] apart, each without the spaces at its ends, a rule's
/// line left out. For the owner's messages cut short: «в многострочных
/// промптах, если они сокращаются - склеивай строки предварительно в одну
/// строку через /» (the owner, 2026-11-28).
_Marked _oneLine(_Marked text) {
  final words = text.text;
  final said = StringBuffer();
  final inks = <int>[];
  final linkOf = <int>[];
  var start = 0;
  while (start <= words.length) {
    var end = words.indexOf('\n', start);
    if (end < 0) end = words.length;
    var from = start, to = end;
    while (from < to && words[from].trim().isEmpty) {
      from++;
    }
    while (to > from && words[to - 1].trim().isEmpty) {
      to--;
    }
    final line = words.substring(from, to);
    if (line.isNotEmpty && !_ruleOnly.hasMatch(line)) {
      if (said.isNotEmpty) {
        said.write(_lineJoint);
        inks.addAll(List.filled(_lineJoint.length, MdInk.quiet));
        linkOf.addAll(List.filled(_lineJoint.length, -1));
      }
      said.write(line);
      inks.addAll(text.inks.sublist(from, to));
      linkOf.addAll(text.linkOf.sublist(from, to));
    }
    start = end + 1;
  }
  return (
    text: '$said',
    inks: List.unmodifiable(inks),
    linkOf: List.unmodifiable(linkOf),
    targets: text.targets,
  );
}

/// A rule's line, as the layout draws one.
final _ruleOnly = RegExp(r'^─+$');

/// How many answers the agent gave since the owner's last message, «ответов:
/// 3»; a press shows the first of them on the page
/// ([SessionWordsField.onShow]). The words alone take it, not the line.
final class _AnswerCount extends StatelessWidget {
  const _AnswerCount(this.count, {required this.style, this.onPressed});

  final int count;
  final TextStyle style;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final text = Text(
      AppLocalizations.of(context)!.sessionWordsAnswerCount(count),
      key: const ValueKey('session-words-answers'),
      maxLines: 1,
      softWrap: false,
      overflow: TextOverflow.clip,
      style: style,
    );
    final pressed = onPressed;
    if (pressed == null) return text;
    return Align(
      alignment: AlignmentDirectional.centerStart,
      heightFactor: 1,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: pressed,
          child: text,
        ),
      ),
    );
  }
}

/// [text] from [from] to [to] in [style], each piece in its ink as the file
/// view draws it ([MdGlyphs.styleOf]), an ellipsis [before] or [after] it.
/// Its paragraphs stand [SessionWordsField.paragraphGap] of a line apart:
/// the empty line between them in a type that much of [style]'s size. The words of the link
/// [pointed] at, by its number in [_Marked.targets], are underlined: the
/// mouse is over it ([_Linked]).
TextSpan _marks(
  _Marked text,
  TextStyle style,
  MdPaint paint, {
  int from = 0,
  int? to,
  bool before = false,
  bool after = false,
  int? pointed,
}) {
  final words = text.text;
  final end = to ?? words.length;
  bool gapAt(int at) => at + 1 < end && words.startsWith('\n\n', at);
  int inkAt(int unit) =>
      text.inks[unit] |
      (pointed != null &&
              text.linkOf[unit] == pointed &&
              text.inks[unit] & MdInk.link != 0
          ? MdInk.pointed
          : 0);
  final pieces = <InlineSpan>[if (before) const TextSpan(text: '…')];
  var at = from;
  while (at < end) {
    if (gapAt(at)) {
      pieces.addAll(_paragraphGap(style));
      at += 2;
      continue;
    }
    final ink = inkAt(at);
    var next = at + 1;
    while (next < end && inkAt(next) == ink && !gapAt(next)) {
      next++;
    }
    pieces.add(
      TextSpan(
        text: words.substring(at, next),
        style: ink == 0 ? null : _inked(style, ink, paint),
      ),
    );
    at = next;
  }
  if (after) pieces.add(const TextSpan(text: '…'));
  return TextSpan(children: pieces);
}

/// The gap between two paragraphs: a line break, and an empty line in a
/// type [SessionWordsField.paragraphGap] the size of [style]'s, as high as
/// that much of one of its lines.
List<InlineSpan> _paragraphGap(TextStyle style) => [
  const TextSpan(text: '\n'),
  TextSpan(
    text: '\n',
    style: TextStyle(
      fontSize: (style.fontSize ?? 12) * SessionWordsField.paragraphGap,
    ),
  ),
];

/// [style] in [ink], as the file view's glyphs wear it
/// ([MdGlyphs.styleOf]), the line's own colour where the ink has none.
TextStyle _inked(TextStyle style, int ink, MdPaint paint) {
  var inked = style;
  if (ink & MdInk.heading != 0) {
    inked = inked.copyWith(color: paint.heading.color);
  }
  if (ink & (MdInk.code | MdInk.codeBlock) != 0) {
    inked = inked.copyWith(color: paint.code.color);
  } else if (ink & MdInk.quiet != 0 && ink & MdInk.heading == 0) {
    inked = inked.copyWith(color: paint.marker.color);
  }
  // A picker's question in the page's colour, not bold, with the page's
  // colours: «в шапке тоже крась бирюзовым» (the owner's task 100,
  // 2026-12-05); bold in the line's own with none.
  final question = ink & MdInk.question != 0;
  final coloured = question && paint.frameInks != null;
  if (coloured) inked = inked.copyWith(color: paint.question);
  if (paint.claudeLinks &&
      ink & MdInk.link != 0 &&
      ink & (MdInk.code | MdInk.codeBlock) == 0) {
    inked = inked.copyWith(color: paint.link.color);
  }
  final lines = <TextDecoration>[
    ?style.decoration,
    if (paint.underlines(ink)) TextDecoration.underline,
    if (ink & MdInk.strike != 0) TextDecoration.lineThrough,
  ];
  final bold = ink & (MdInk.bold | MdInk.heading) != 0 || question && !coloured;
  return inked.copyWith(
    fontWeight: bold ? paint.bold.fontWeight : null,
    fontVariations: bold ? paint.bold.fontVariations : null,
    fontStyle: ink & (MdInk.italic | MdInk.title) != 0
        ? FontStyle.italic
        : null,
    decoration: lines.isEmpty ? null : TextDecoration.combine(lines),
    // A line under or through a piece in the piece's own colour, not the
    // theme's.
    decorationColor: inked.color,
  );
}

/// [style] for a line's sign [mark]: a symbol Unicode gives both a text and
/// an emoji form in its text form, as History's grid draws it
/// (`styleOfGlyph`) — the answers' ⏺ in Apple Symbols, not Apple Color
/// Emoji's colour square.
TextStyle _signStyle(String mark, TextStyle style, MdPaint paint) {
  final runes = mark.runes;
  if (runes.isEmpty || !prefersTextPresentation(runes.first, null)) {
    return style;
  }
  return style.copyWith(
    fontFamilyFallback: paint.font.textPresentationFallback,
  );
}

/// A line break inside a paragraph, read as a hard one.
final _lineBreak = RegExp(r'(?<=\S)[ \t]*\n(?=[ \t]*\S)');

/// How far a message's ground reaches past its words on either side.
const _groundOver = 3.0;

/// The air on either side of the field's lines, which a message's ground
/// spans: none, the signs at the field's left edge and the times at its
/// right, as the console and History stand: «в сводке сейчас слева
/// и справа по пробелу. этого нет ни в истории, ни в консоли» (the owner,
/// 2026-11-14). It was 8 points.
const _rowsInset = 0.0;

/// The outline of the answers' and the ways' boxes, whose words are
/// [colour].
Color _boxOutline(Color colour) => colour.withValues(alpha: 0.4);

/// The line between the field and the console: the console's single rule,
/// longer than any field is wide, cut at its edge.
final _ruleLine = '═' * 600;

/// The ways the session offers the owner to go on: a box each, in the
/// colours the answers' boxes had, whole and wrapped. A click sends its words to
/// the session, a Command-click only puts them into its prompt
/// (`AgentFrame.onSuggestion`): «сделай в подсказках Cmd-click вместо
/// долгого нажатия» (the owner's TODO.md, 2026-11-13); before, a long press
/// put them in, «подсказки при обычном нажатии отправляй сразу. долгое
/// нажатие - только вставка». What is put in ends with a new line, so a few
/// ways gathered go as one message, a line each: «в подсказках при нажатии
/// Cmd-click добавляй перевод строки, чтобы можно было за раз выбрать
/// несколько вариантов» (the owner's TODO.md, 2026-11-13). The box under the
/// pointer is brighter, as an answer's open box is.
///
/// [inLine]: on one line, [height] high, as the folded summary's strip
/// carries them: «если сводка свернута, показывай подсказки на самой
/// строке, где стоит ручка сводки. шрифт такой же как у ручки» (the owner,
/// 2026-11-13). Each whole, and the line scrolled sideways when they do not
/// fit, by a trackpad or a wheel: «прижми к левому краю и не сокращай. если
/// не вмещаются, сделай скролл». Their keys are then
/// `strip-suggestion-<index>`.
///
/// A way the session [recommended] wears a star before its words: «агент сам
/// отмечает рекомендуемые. при показе их добавлять в начало звездочку» (the
/// owner in TODO.md, 2026-11-13). The order is the session's, «пусть решение
/// о порядке принимает агент», and a press sends the words without the star.
///
/// A way that is one of the session's [drafts] wears a pencil, and a click
/// on it only puts it into the prompt, as a Command-click does: «такой
/// промпт при нажатии не отправляется сразу, действует всегда как
/// Cmd-click» (the owner in TODO.md, 2026-11-13).
///
/// [spent] ways, as History's spent ones (`waysSpent`), are all quiet and
/// take a click with Command alone, which puts one into the prompt.
final class SessionSuggestions extends StatefulWidget {
  const SessionSuggestions(
    this.suggestions, {
    super.key,
    this.recommended = const [],
    this.drafts = const [],
    required this.style,
    this.onPressed,
    this.inLine = false,
    this.height,
    this.quiet = const {},
    this.spent = false,
  });

  final List<String> suggestions;
  final List<String> recommended;
  final List<String> drafts;

  /// The ways drawn quiet: chosen, or spent ([chosenWays]).
  final Set<String> quiet;

  /// Whether the ways are spent: see [SessionSuggestions].
  final bool spent;
  final TextStyle style;
  final void Function(String text, {required bool send})? onPressed;
  final bool inLine;
  final double? height;

  @override
  State<SessionSuggestions> createState() => _SessionSuggestionsState();
}

final class _SessionSuggestionsState extends State<SessionSuggestions> {
  int? _over;

  /// The line's, [SessionSuggestions.inLine].
  final _line = ScrollController();

  @override
  void dispose() {
    _line.dispose();
    super.dispose();
  }

  /// A wheel's turn, which goes up and down, moves the line sideways.
  void _wheel(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || !_line.hasClients) return;
    final delta = event.scrollDelta.dx != 0
        ? event.scrollDelta.dx
        : event.scrollDelta.dy;
    final position = _line.position;
    final to = (position.pixels + delta).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    if (to != position.pixels) _line.jumpTo(to);
  }

  Widget _box(BuildContext context, int index, String text) {
    final words = AppLocalizations.of(context)!;
    final colour = widget.style.color ?? const Color(0xFF808080);
    final pressed = widget.onPressed;
    final inLine = widget.inLine;
    final draft = widget.drafts.contains(text);
    final spent = widget.spent;
    return Tooltip(
      message: pressed == null || spent
          ? ''
          : draft
          ? words.sessionWordsDraftSuggestionTip
          : words.sessionWordsSuggestionTip,
      waitDuration: const Duration(milliseconds: 600),
      child: MouseRegion(
        cursor: pressed == null ? MouseCursor.defer : SystemMouseCursors.click,
        onEnter: (_) => setState(() => _over = index),
        onExit: (_) => setState(() {
          if (_over == index) _over = null;
        }),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: pressed == null
              ? null
              : () {
                  final meta = HardwareKeyboard.instance.isMetaPressed;
                  if (spent && !meta) return;
                  final send = !draft && !meta;
                  pressed(send ? text : '$text\n', send: send);
                },
          child: Container(
            key: ValueKey(
              inLine
                  ? 'strip-suggestion-$index'
                  : 'session-words-suggestion-$index',
            ),
            height: widget.height,
            alignment: inLine ? Alignment.center : null,
            decoration: BoxDecoration(
              color: colour.withValues(
                alpha: pressed != null && !spent && _over == index ? 0.28 : 0.1,
              ),
              border: Border.all(color: _boxOutline(colour)),
              borderRadius: BorderRadius.circular(3),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 5),
            child: Text(
              [
                if (widget.recommended.contains(text)) recommendedSign,
                if (draft) '✎',
                text,
              ].join(' '),
              style: spent || widget.quiet.contains(text.trim())
                  ? widget.style.copyWith(
                      color: colour.withValues(alpha: _quietAlpha),
                    )
                  : widget.style,
              maxLines: inLine ? 1 : null,
              softWrap: !inLine,
            ),
          ),
        ),
      ),
    );
  }

  /// How much of the words' colour a quiet way keeps.
  static const _quietAlpha = 0.45;

  @override
  Widget build(BuildContext context) {
    final boxes = [
      for (final (index, text) in widget.suggestions.indexed)
        _box(context, index, text),
    ];
    if (widget.inLine) {
      // No bar: the strip has no room for one under the boxes.
      return Listener(
        onPointerSignal: _wheel,
        child: ScrollConfiguration(
          behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
          child: SingleChildScrollView(
            key: const ValueKey('strip-suggestions-line'),
            controller: _line,
            scrollDirection: Axis.horizontal,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final (index, box) in boxes.indexed) ...[
                  if (index > 0) const SizedBox(width: 4),
                  box,
                ],
              ],
            ),
          ),
        ),
      );
    }
    return Wrap(spacing: 4, runSpacing: 4, children: boxes);
  }
}

/// The quiet colour of [session]: the colour its row on the Agents block
/// writes its load and its count of processes in, the quiet words of a row
/// leaning to its section's colour ([quietIn]), in the panel's theme. For
/// a session the block has not placed, the default section's, as
/// [sessionNameColour] has it.
Color sessionQuietColour(BuildContext context, String session) {
  final (:panel, :tint) = _rowOf(context, session);
  return quietIn(panel, panel.textTheme.bodySmall, tint)!.color!;
}

/// The colour [session]'s name is written in on its row on the Agents
/// block while the row is bright: the row's words leaning to its section's
/// colour ([loudIn]), in the panel's theme; the default section's for
/// a session the block has not placed. Not [sessionNameColour], the words
/// of its section's heading.
Color sessionRowNameColour(BuildContext context, String session) {
  final (:panel, :tint) = _rowOf(context, session);
  return loudIn(panel, panel.textTheme.bodySmall, tint)!.color!;
}

/// The panel's theme and the colour of [session]'s section, which its row
/// on the Agents block leans its words to.
({ThemeData panel, Color tint}) _rowOf(BuildContext context, String session) {
  final brightness = Theme.of(context).brightness;
  final paint =
      SessionSectionsScope.of(context, session)?.paint ?? defaultSectionPaint;
  return (
    panel: brightness == Brightness.dark ? saqlumeDarkTheme : saqlumeTheme,
    tint: paint.colour(brightness),
  );
}

/// The violet the agent's step wore in the field before it took the colour of
/// the session's name, «строку "сейчас" сделай цвета сессии» (the owner,
/// 2026-11-09): neither a state of a session nor the owner's message wears
/// it. The line over the field kept it until 2026-11-11.
Color nowColour(Brightness ground) => ground == Brightness.dark
    ? const Color(0xFFC39BFF)
    : const Color(0xFF7A3EC8);

/// The two lines between the console and the field: the window's green.
/// The strip's edge was nearly lost on the console's ground, «сделай
/// разделительную полосу между консолью и сводкой более видимой», a lighter
/// grey still faint, «всё равно слабо видно. давай какой-нибудь яркий цвет»,
/// then the step's violet (the owner, 2026-11-09); and, the field grey on the
/// status line's ground, «нужна очень явная линия разделителя, чтобы сводка
/// не сливалась с консолью. давай попробуем двойную зеленую» (2026-11-11).
Color fieldRule(Brightness ground) => consoleAccent(ground);

/// A line of the field, by who said it and of what.
enum _Line {
  overall,
  ask,
  answer;

  /// Its sign, History's for the same: see `conversationPage`.
  String get mark => switch (this) {
    overall => '◆',
    ask => '❯',
    answer => '⏺',
  };

  String label(AppLocalizations words) => switch (this) {
    answer => words.sessionWordsAnswers,
    overall => words.sessionWordsOverall,
    ask => words.sessionWordsAsk,
  };
}

/// A part of the heading with what it means under the pointer, after the
/// wait the rows' buttons keep.
/// A fact of the session's line: its words, what it means — a tooltip, or
/// all VoiceOver reads of the words when a card says it — and the card, if
/// any.
typedef _Fact = (TextSpan, String, WidgetBuilder?);

final class _Explained extends StatelessWidget {
  const _Explained(this.says, {this.card, this.of, required this.child});

  final String says;

  /// A card that says it instead of the tooltip, over the words
  /// ([_CardOver]). VoiceOver reads [says] then in place of the words,
  /// which must say them too: macOS reads no tooltip of a label.
  final WidgetBuilder? card;

  /// Whose line the words are of: the card closes when it changes.
  final Object? of;

  final Widget child;

  @override
  Widget build(BuildContext context) => switch (card) {
    final card? => Semantics(
      container: true,
      label: says,
      excludeSemantics: true,
      child: _CardOver(
        of: of ?? '',
        region: const ValueKey('session-status-fact-card'),
        // Its lines are in the label already: read once.
        card: (context) => ExcludeSemantics(child: card(context)),
        fitsWords: true,
        child: child,
      ),
    ),
    null => Tooltip(
      message: says,
      waitDuration: const Duration(milliseconds: 600),
      child: child,
    ),
  };
}

/// The session's card over its name, as its row on the Agents block opens
/// it: «при наведении на название сессии в статусе открывать карточку как
/// в агентах» (the owner, 2026-11-09). The same card, on its section's
/// ground, with the buttons the row hands it, made by the same code as the
/// row's: the window holds the cards of the sessions over its line of
/// state (`SessionHeldCards`), and the card asks them ([SessionCardsScope]) —
/// «сделай кнопки всегда, и у карточки сессии тоже», «сделай так же, как с
/// трекером» (the owner's task 74, 2026-12-04). With none above it, the card
/// says what it says and has no buttons.
final class _NameCard extends StatelessWidget {
  const _NameCard({required this.session, required this.child});

  final AgentSession session;
  final Widget child;

  SessionCardParts? _parts(BuildContext context) =>
      SessionCardsScope.of(context)?.partsOf(session.id);

  @override
  Widget build(BuildContext context) => _CardOver(
    of: session.id,
    region: const ValueKey('session-status-card'),
    // A menu opened from one of the card's buttons still stands over the
    // window: the card waits for it, as the panel's does.
    keepsOpen: () => _parts(context)?.actions?.keepsOpen?.call() ?? false,
    card: _card,
    child: child,
  );

  Widget _card(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final panel = brightness == Brightness.dark
        ? saqlumeDarkTheme
        : saqlumeTheme;
    final section = SessionSectionsScope.of(context, session.id);
    final tint = section?.paint.colour(brightness);
    final parts = _parts(context);
    // Its words can be selected and copied, as in every card of the panel.
    final card = SelectionArea(
      child: AgentHoverCard(
        session: session,
        now: clock.now(),
        commonRoot: parts?.commonRoot ?? '',
        tint: tint,
        ground: switch ((tint, section)) {
          (final tint?, final section?) => tintedGround(
            panel,
            tint,
            depth: section.depth,
          ),
          _ => null,
        },
      ),
    );
    final actions = parts?.actions;
    return actions == null
        ? card
        : HoverCardButtons(
            // Along the edge over the name, where the hand comes from.
            atLeft: true,
            // Read when the card is laid out, as the panel reads them:
            // the block's buttons as they are then.
            buttons: LayoutBuilder(
              builder: (context, _) => switch (actions.build(context)) {
                final List<Widget> buttons when buttons.isNotEmpty =>
                  CardActions(children: buttons),
                _ => const SizedBox.shrink(),
              },
            ),
            child: card,
          );
  }
}

/// A card over [child], the words it is the card of: the session's over its
/// name ([_NameCard]).
///
/// It stands over the words, its left edge
/// at theirs, so that the pointer goes up from the one onto the other with
/// nothing between them; under them where the window has no room above.
/// It opens after the panel's first card's wait, closes when the pointer
/// has left both, and when [of] changes: the card is another's then. A
/// pointer resting over the words opens the next one's only once it moves,
/// as it does words that appear under it.
final class _CardOver extends StatefulWidget {
  const _CardOver({
    required this.of,
    required this.region,
    required this.card,
    this.keepsOpen,
    this.fitsWords = false,
    required this.child,
  });

  /// Whether the card is as wide as what it says, up to a card of the
  /// panel, as the limits' card is: «размер карточки сделай плавающим как
  /// у карточки лимитов» (the owner, 2026-12-07, of the context's). Else
  /// it is a card of the panel's width, as the session's is.
  final bool fitsWords;

  /// What the card is of.
  final Object of;

  /// The key of the region the card stands in.
  final Key region;

  /// The card, built in the panel's theme, as the panel's cards are; none,
  /// none shown.
  final Widget? Function(BuildContext context) card;

  /// Whether a menu opened from the card still stands: the card stays.
  final bool Function()? keepsOpen;

  final Widget child;

  @override
  State<_CardOver> createState() => _CardOverState();
}

final class _CardOverState extends State<_CardOver> {
  final _portal = OverlayPortalController();
  final _words = GlobalKey();
  Timer? _opening;
  Timer? _closing;
  bool _onWords = false;
  bool _onCard = false;

  /// The card shown was another's: it says nothing until it goes, after
  /// the frame that found it so.
  bool _shut = false;

  /// The wait of the panel's first card: a pointer crossing the line on its
  /// way elsewhere opens nothing.
  static const _wait = Duration(milliseconds: 250);

  /// How long the card stays once the pointer has left it or the words, for
  /// the pointer going from one onto the other.
  static const _grace = Duration(milliseconds: 150);

  @override
  void didUpdateWidget(_CardOver old) {
    super.didUpdateWidget(old);
    // The centre shows another session: its card is not this one's. A
    // portal does not hide while the tree builds, and this is the build;
    // the region over the words stays, so a resting pointer opens nothing.
    if (old.of == widget.of) return;
    _opening?.cancel();
    _closing?.cancel();
    _onCard = false;
    if (!_portal.isShowing) return;
    _shut = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _shut = false;
      if (mounted && _portal.isShowing) _portal.hide();
    });
  }

  @override
  void dispose() {
    _opening?.cancel();
    _closing?.cancel();
    super.dispose();
  }

  void _enterWords() {
    _onWords = true;
    _closing?.cancel();
  }

  /// The wait starts as the pointer moves over the words, not as they come
  /// under it: words that appear under a resting pointer, or another
  /// session's after a switch, open their card once it moves.
  void _hoverWords() {
    _enterWords();
    if (_portal.isShowing || (_opening?.isActive ?? false)) return;
    _opening = Timer(_wait, () {
      if (mounted && _onWords) _portal.show();
    });
  }

  void _leaveWords() {
    _onWords = false;
    _opening?.cancel();
    _closeSoon();
  }

  void _enterCard() {
    _onCard = true;
    _closing?.cancel();
  }

  void _leaveCard() {
    _onCard = false;
    _closeSoon();
  }

  void _closeSoon() {
    _closing?.cancel();
    _closing = Timer(_grace, () {
      if (!mounted || _onWords || _onCard) return;
      if (widget.keepsOpen?.call() ?? false) {
        _closeSoon();
        return;
      }
      _close();
    });
  }

  void _close() {
    _opening?.cancel();
    _closing?.cancel();
    // The card's region goes with the card and says nothing as it goes.
    _onCard = false;
    if (_portal.isShowing) _portal.hide();
  }

  @override
  Widget build(BuildContext context) => OverlayPortal(
    controller: _portal,
    overlayChildBuilder: _card,
    child: MouseRegion(
      key: _words,
      onEnter: (_) => _enterWords(),
      onHover: (_) => _hoverWords(),
      onExit: (_) => _leaveWords(),
      child: widget.child,
    ),
  );

  Widget _card(BuildContext context) {
    final overlay = Overlay.of(context).context.findRenderObject();
    final words = _words.currentContext?.findRenderObject();
    if (_shut ||
        overlay is! RenderBox ||
        words is! RenderBox ||
        !words.hasSize) {
      return const SizedBox.shrink();
    }
    Rect inOverlay(RenderBox box) =>
        overlay.globalToLocal(box.localToGlobal(Offset.zero)) & box.size;
    final at = inOverlay(words);
    return Theme(
      data: Theme.of(context).brightness == Brightness.dark
          ? saqlumeDarkTheme
          : saqlumeTheme,
      child: Builder(
        builder: (context) => switch (widget.card(context)) {
          final card? => CustomSingleChildLayout(
            delegate: _OverName(at, fitsWords: widget.fitsWords),
            child: MouseRegion(
              key: widget.region,
              onEnter: (_) => _enterCard(),
              onExit: (_) => _leaveCard(),
              child: card,
            ),
          ),
          null => const SizedBox.shrink(),
        },
      ),
    );
  }
}

/// Lays the card out over [name], its left edge at the name's, as wide as a
/// card of the panel — or, [fitsWords], as wide as what it says up to that —
/// and kept inside the window; under the name where there is no room above.
/// The name, or the words the card is of ([_CardOver]).
final class _OverName extends SingleChildLayoutDelegate {
  const _OverName(this.name, {this.fitsWords = false});

  final Rect name;
  final bool fitsWords;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final window = constraints.biggest;
    final width = math.max(
      0.0,
      math.min(cardWidth, window.width - 2 * cardMargin),
    );
    return BoxConstraints(
      minWidth: fitsWords ? 0 : width,
      maxWidth: width,
      maxHeight: math.max(0.0, window.height - 2 * cardMargin),
    );
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final x = name.left
        .clamp(
          cardMargin,
          math.max(cardMargin, size.width - childSize.width - cardMargin),
        )
        .toDouble();
    final above = name.top - childSize.height;
    final y = above >= cardMargin
        ? above
        : math.max(
            0.0,
            math.min(name.bottom, size.height - childSize.height - cardMargin),
          );
    return Offset(x, y);
  }

  @override
  bool shouldRelayout(_OverName oldDelegate) =>
      name != oldDelegate.name || fitsWords != oldDelegate.fitsWords;
}
