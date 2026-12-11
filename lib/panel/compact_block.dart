import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart' show kPrimaryButton;
import 'package:material_ui/material_ui.dart';

import '../core/model/agent_session.dart';
import '../core/model/incident.dart';
import '../l10n/app_localizations.dart';
import '../shared/oklch.dart';
import '../shared/path_cut_text.dart';
import '../shared/saqlume_rule.dart';
import '../shared/sign_beside.dart';
import 'block_arrangement.dart';
import 'block_carry.dart';
import 'block_colour.dart';
import 'block_fold.dart';
import 'block_menu.dart';
import 'blocks/agent_marks.dart';
import 'blocks/section_colours.dart';
import 'blocks/vendor_mark.dart';
import 'side_fit.dart';

/// One row of a compact block: a label, a mark before it, a value after it.
/// How tall a row's action marks are, and therefore how tall every row is.
const double rowActionHeight = 18;

/// The air under each row, inside its ground.
const double _rowGapBelow = 2;

/// How tall a row of one line stands: its action marks and the air under
/// it.
const double oneRowHeight = rowActionHeight + _rowGapBelow;

/// Space from the panel edge to block content.
///
/// Eight. The owner's word of 2026-10-14 took it to four — «сделай общие левый
/// и правый паддинги меньше - как сейчас в блоке агентов» — and half an hour
/// later back up for everything but the sections of the Agents block: «увеличь
/// общие боковые паддинги везде, кроме разделов агентов». Those stand nearer
/// the edge, by [agentsSectionReach].
const double panelSidePadding = 8;

/// How much nearer the panel's edge the sections of the Agents block may
/// stand than everything else: one point from the edge rather than eight.
/// The block gives them back what the edge needs as
/// [CompactBlock.sectionSides]. See [panelSidePadding] and
/// [CompactBlock.sectionReach].
const double agentsSectionReach = 7;

/// How far the line of a held block keeps from the sections inside it, on
/// either hand: the owner's word of 2026-10-21, «сейчас линия заморозки справа
/// прижимается к разделам, а справа на расстоянии от них. сделай одинаково.
/// хорошо бы, чтобы между ними был хотя бы 1pt». The line stood at the block's
/// edge, five points off them by the window's edge and against them by the
/// divider.
const double _frameGap = 1;

/// The line that separates two groups of rows, and with it the most that can
/// stand between one row and the next.
///
/// Named rather than written twice because the card that opens beside a row
/// steps over it as well: it clears a whole row so the neighbour stays visible,
/// and at a group boundary the neighbour is one row *and* this line away.
const double rowGroupGap = 9;

/// What the list of a compact block is made of: rows, and the sections that
/// hold runs of them.
sealed class CompactEntry {
  const CompactEntry();
}

class CompactRow extends CompactEntry {
  const CompactRow({
    this.key,
    required this.label,
    this.lead,
    this.leadIsSession = false,
    this.leadColour,
    this.nameMark,
    this.tag,
    this.count,
    this.mark,
    this.secondMark,
    this.markColumn = true,
    this.markBesideWords = false,
    this.trailing,
    this.onHover,
    this.dimmed = false,
    this.slanted = false,
    this.labelColour,
    this.labelLetters,
    this.labelField,
    this.inked = true,
    this.carries,
    this.takes,
    this.faded = false,
    this.wraps = false,
    this.small = false,
    this.failure = false,
    this.flagged = false,
    this.here = false,
    this.foreign = false,
    this.startsGroup = false,
    this.groupLabel,
    this.nesting = 0,
    this.onTap,
    this.onSecondaryTap,
    this.lit = false,
    this.tint,
    this.loudPart,
    this.hint,
  });

  /// What the row stands for, when the rows can change places. A press that
  /// began on a row has to end on the same row even if a snapshot moved it
  /// meanwhile; without a key the tap goes to whatever is standing there when
  /// the button comes up, and the owner saw another session's window come
  /// forward.
  final Key? key;

  final String label;

  /// Whose the row is, said before the label and in [flaggedColour]: `skills`
  /// in `skills: grep`, the session a process is the work of.
  ///
  /// Before and in colour because it is the part the owner reads first — his
  /// word of 2026-10-19, «сделай название сессии жёлтым. оно важнее, чем
  /// название процесса. и давай его вперёд в формате: "сессия: процесс"». So a
  /// long one is not spared: the label behind it is what goes to the ellipsis
  /// first.
  final String? lead;

  /// Whether [lead] names a session: a session is said one way all over the
  /// panel, its program's sign ([nameMark]) and its name, in [sessionColour]
  /// and a step smaller than the label — the owner's words of 2026-11-06,
  /// «цвет сессии, наоборот, надо приглушить … чтобы сессии везде были
  /// одинаковыми и строились по одному принципу: значок + имя». A lead that
  /// is no session — the plugin that started one — keeps the yellow.
  final bool leadIsSession;

  /// The colour of [lead] when it names a session, which its block works out
  /// from the session's section on the Agents block ([sessionNameColour]).
  final Color? leadColour;

  /// The sign of the program of the session the row names, right before its
  /// words: before [lead] when that is the session, before the label on a
  /// session's own row. Beside the name rather than in a column of its own,
  /// and as much smaller as the name is ([VendorMark.scaleBeside]) — the
  /// owner's words of 2026-11-06, «значок claude/codex пусть будет рядом с
  /// именем, а не отдельной колонкой», «у уменьшенных названий сессий пусть
  /// и значок будет меньше», and of the agents' rows, «надо тоже сделать
  /// значок рядом с названием, а не отдельной колонкой».
  final Widget? nameMark;

  /// A word that belongs to the name rather than to the right edge, shown right
  /// after it at a step quieter — which of the owner's logins a session signs in
  /// with, `c1`.
  ///
  /// Never cut: a long name gives way to it and ends in an ellipsis first. The
  /// word is two or three letters and the name is a paragraph at worst, and a
  /// row that lost the word to the name would say nothing about the one thing
  /// the owner put the word there to see. Not in [trailing]: that edge says
  /// one thing, a number, and the numbers line up down it.
  final String? tag;

  /// How many of one thing the row stands for, `×3` in `skills: node ×3`:
  /// low and small beside the name, as a subscript, so it reads as a count
  /// of the name rather than as a word after it — the owner's word of
  /// 2026-11-06, «x3 сделай subscript и меньше шрифт». Never cut, as [tag].
  final String? count;

  /// Shown before the label, in a column of its own width.
  ///
  /// Before rather than after because it is what the eye is looking for: a row
  /// that needs the owner is found by running down the left edge, not by reading
  /// every name to its end. The column is there whether or not a row has a mark,
  /// so the names line up under each other — and a nested row takes its mark
  /// column with it, so within one step they still do.
  final Widget? mark;

  /// A second column after [mark], before the label — the program a session
  /// runs in. Like [mark]'s, it is there for a row that sets it at all, an
  /// empty widget included, so the names of such rows line up: by the
  /// owner's word of 2026-10-24, «перенеси значки в отдельную колонку между
  /// значком состояния и названием». A row that leaves it null has none.
  final Widget? secondMark;

  /// Whether the row has [mark]'s column at all; without it [mark] is not
  /// drawn.
  ///
  /// For a block whose marks are rare, which drops it on all its rows at once
  /// while none of them has a mark. The processes did so until 2026-10-26,
  /// when their lights and their programs' marks came to share one column
  /// that always stands.
  final bool markColumn;

  /// Whether [mark] stands level with the middle of the row's letters
  /// ([SignBeside]), as [secondMark] and [nameMark] do, rather than in the
  /// middle of the row.
  final bool markBesideWords;

  /// How deep under another row this one stands, in steps: zero for a row that
  /// stands for itself.
  ///
  /// The step moves the whole row — the mark column with it — rather than the
  /// label alone, by the owner's word of 2026-09-14. The label-only step he saw
  /// first put the mark of a child level with the mark of its parent and its
  /// name out of line with everything, which reads as a name that slipped
  /// rather than as a row that stands under another.
  final int nesting;

  /// Shown after the label, pushed to the right edge.
  final Widget? trailing;

  /// Called when the pointer comes over the row and when it leaves, with the
  /// bounds of the row itself.
  ///
  /// It used to be a [Tooltip] with one sentence in it. The panel answers with a
  /// card of its own instead — one that holds everything known about the row
  /// rather than one line — and it stands level with this row, beside the side.
  final void Function(bool inside, Rect row)? onHover;

  /// A line shown over the row's words while the pointer rests on them, as
  /// a button's: what the row leaves out to stay short, such as the whole
  /// path of a file the row names by its name alone (the owner's word of
  /// 2026-11-30, «достаточно имён файлов. а путь можно показывать через
  /// тултип»). Not for a row with a card: see [onHover].
  final String? hint;

  /// The colour of the section the row stands in, which its quiet words
  /// lean to: see [quietIn].
  final Color? tint;

  /// When the [label] is a path, the part of it said loud — the folder the
  /// block names it by — with the rest quiet, and a label too long for the
  /// row cut round that part rather than at its end: see [PathCutText].
  ///
  /// A path's end said the most before the owner's word of 2026-10-22, and
  /// the path was cut in its middle; then, «хочу делать тихим неважную часть,
  /// а громким важную».
  final TextRange? loudPart;

  /// Whether the label is drawn in a quieter colour.
  ///
  /// The second thing a row can say, and the reason it is said in colour is the
  /// mark column: that column answers one question — what the row is doing —
  /// and a second answer had nowhere to stand beside it. The column is nearly
  /// full, now that every state the panel can name wears a sign of its own, and
  /// what keeps it readable is weight rather than room: the signs that call for
  /// the owner are drawn in a colour, the rest at the weight of the small print.
  final bool dimmed;

  /// Whether the label is drawn slanted: a fleeting tab's file, as its
  /// tab writes its name.
  final bool slanted;

  /// The colour the label is written in over the row's own: a file's name
  /// in the colour git marks it with, as VS Code writes it.
  final Color? labelColour;

  /// Whether the row answers the pointer and a press with ink across it:
  /// not the row of a field, which shows its own frame and nothing round
  /// it, by the owner's word of 2026-11-30 on the tree's filter, «убери
  /// подсветку поля».
  final bool inked;

  /// The places of the label's letters drawn marked, bold in the scheme's
  /// primary colour: those a filter's query matched, as VS Code marks them.
  final List<int>? labelLetters;

  /// What stands in place of the label while the row's name is typed: a
  /// field in the label's own style, given to it.
  final Widget Function(TextStyle? style)? labelField;

  /// Whether the row takes what another row carries ([carries]) let go over
  /// it, and what it does with it: a folder of the Explorer's tree takes
  /// the files moved into it. The row is lit while it would take what is
  /// over it. None: it takes nothing.
  final ({
    bool Function(Object carried) takes,
    void Function(Object carried) take,
  })?
  takes;

  /// What the row carries when the pointer drags it out of the block, its
  /// label going along under the pointer: a file's row carries the file, to
  /// be let go over a console. None: the row stays where it is.
  final Object? carries;

  /// Whether the whole row — mark, name and number — is drawn at
  /// [fadedStrength]: a row of a section the owner hid, while it is in sight
  /// all the same.
  ///
  /// Not [dimmed], which is about the session and leaves the mark its colour:
  /// this is about where the row stands, and says it over everything the row
  /// says about itself.
  final bool faded;

  /// Whether the label runs on to as many lines as it needs rather than ending
  /// in an ellipsis.
  ///
  /// For a sentence, not a name. A name cut short is still a name; a sentence
  /// about what went wrong keeps its cure at the end, and cut short it is the
  /// «Сервер adb отказал. Его слова — …» the owner met on 2026-09-24 and could
  /// do nothing with.
  ///
  /// A row that wraps stands on its first line: the mark and the button keep
  /// level with where the sentence begins rather than drifting to the middle of
  /// however many lines it took.
  final bool wraps;

  /// Whether the label is a step smaller ([smaller]) than a row's name.
  ///
  /// For a line read as one of a list rather than as a name of its own: the
  /// Git block's commits, whose subjects run long. By the owner's word of
  /// 2026-11-06, «уменьши шрифт».
  final bool small;

  /// Whether the label says what a press could not do, drawn in [failed]
  /// rather than in the ordinary colour or the quiet one.
  ///
  /// By the owner's word of 2026-09-24 — «давай ошибку выделим красным, но не
  /// ярким». Quiet, the refusal under a phone read as one more line about the
  /// phone, the way the words of a press on its way do; in the full red it
  /// would outshout the rows that call him, and it does not call — it answers.
  final bool failure;

  /// Whether the label is a name the panel knows and the program behind the
  /// row does not, drawn in [flaggedColour]: the name the owner gave a Claude
  /// Code session that Claude Code lost when the session went to the
  /// background. What happened and what to type is said under the pointer.
  final bool flagged;

  /// Whether this is the row the owner is working in right now.
  ///
  /// A band behind the whole row rather than a third thing in the mark column:
  /// that column answers one question already, and colour of the name answers
  /// the second. «You are here» is about the row, not about the session's state,
  /// so it is said by the row's own ground. See
  /// `docs/records/2026-09-09-owner-terminal-highlight-design.md`.
  final bool here;

  /// Whether the row stands for a session that is not Saqlume's: not launched
  /// from its window nor made its own by the owner. Said by the row's ground,
  /// hatched across, as [here] is said by its colour, and the two stand
  /// together: first by the owner's word of 2026-10-19 for a row in another
  /// program's terminal, «он должен явно отличаться от остальных, потому что
  /// он для программы чужой. как вариант: у всей строки сделать другой фон»,
  /// then by their word of the same night for every session not Saqlume's,
  /// «пусть все чужие сессии, не только со своим терминалом, становятся
  /// заштрихованными».
  final bool foreign;

  /// Whether a line is drawn above this row.
  ///
  /// A line rather than a second heading: at this width a heading costs as much
  /// room as the rows it introduces, and «below this is a different kind of
  /// thing» is all the room is worth. A group that starts at the top of a block
  /// draws nothing — a line with nothing above it separates a thing from
  /// nothing.
  final bool startsGroup;

  /// The name of the group this row starts, said on the line itself, in its
  /// middle: `──── Влитые ────`. Only with [startsGroup]. A named line stands
  /// at the top of a block too: it no longer separates a thing from nothing
  /// but says what the rows under it are. The owner's word of 2026-11-09,
  /// «название влитых перенести на сам разделитель. также перенести название
  /// на разделитель у процесс-сирот».
  final String? groupLabel;

  /// What the left button does on this row, when the row has a place of its
  /// own to go. The block around it opens the section; a row that says nothing
  /// here leaves the click to the block.
  final void Function()? onTap;

  /// What the right button does on this row, given where it was pressed.
  ///
  /// The left button belongs to the block — it opens the section — so a row
  /// that wants a hand of its own gets the other button. Nothing when the row
  /// has nothing to offer.
  final void Function(Offset globalPosition)? onSecondaryTap;

  /// Whether the row wears the ground of a row under the pointer, though the
  /// pointer may be elsewhere: the card beside it is open for this row, and
  /// the ground says which row the card is about.
  final bool lit;
}

/// A run of rows on a ground of its own, under a heading that folds it.
///
/// The owner's word of 2026-10-12 — «может стоит раздела оформить визуально
/// отдельным блоком», and «блоки бери в дизайн». A heading that was only a
/// line across the list left it to the eye to find where its part ended, and a
/// row after a section inside it read as the section's own. A ground says
/// where it ends.
///
/// A thin grey line stood around it from his word of 2026-10-13, «сделай
/// разделы без заливки с тонкой серой рамкой», until his word of 2026-10-21,
/// looking at sections in colour: «без рамки лучше. убери её вообще». See
/// `docs/records/2026-10-12-sections-in-the-agents-block-design.md`.
class CompactSection extends CompactEntry {
  const CompactSection({
    required this.id,
    required this.label,
    required this.entries,
    this.colour,
    this.tint,
    this.mark,
    this.folded = false,
    this.folds = true,
    this.faded = false,
    this.putAway = 0,
    this.depth = 0,
    this.byOwner = false,
    this.onTap,
    this.onHover,
    this.actions = const [],
    this.carry,
  });

  /// What the section stands for, and the keys it is drawn under:
  /// `section-<id>` for the ground, `section-heading-<id>` for the heading,
  /// `section-mark-<id>` for its arrow.
  ///
  /// A section is drawn once wherever its rows stand, so these are unique by
  /// construction — which is the one thing the list cannot do without: two
  /// siblings under one key take the whole panel down.
  final String id;

  /// The heading's words: the name and nothing more.
  final String label;

  /// How many of its rows are put away, written after [label] as «+3» in
  /// smaller type; nothing at none. The owner's word of 2026-10-20: «убери
  /// кол-во сессий из заголовка раздела. показывай только кол-во скрытых
  /// в виде +3 мелким шрифтом».
  final int putAway;

  /// What the heading's words are written in, when the block has more than
  /// one kind of section to tell apart. Nothing writes them quietly, in the
  /// colour of the arrow beside them — which stays that colour either way: it
  /// is a control, and the colour is about the name.
  final Color? colour;

  /// The section's own colour: its ground at a fourteenth of it over the
  /// grey and its heading on a band of it. By the owner's word of 2026-10-21,
  /// «не только заголовку, а всему разделу», and the third of six ways on the
  /// sheet. Its words are written in [colour] when there is one, and in this
  /// when not; the sign is the block's to colour. See
  /// `docs/records/2026-10-21-section-colours-design.md`.
  final Color? tint;

  /// The sign before the heading's words, in the column the rows' marks stand
  /// in, so that the name starts where the names of its rows do. What kind of
  /// section it is, by the owner's word of 2026-10-13: «разделам/папкам дай
  /// значок папки (как в кнопке)». Nothing leaves the column out.
  final Widget? mark;

  /// What stands on its ground, in order. Folded, it is what must stay in sight
  /// all the same — the block decides that; this only draws it.
  final List<CompactEntry> entries;

  /// Which way the arrow points: down while it is folded, up while the press
  /// would fold it.
  final bool folded;

  /// Whether the heading folds the section: an arrow at its right end, and a
  /// press. Without it the heading is a name and nothing more — no arrow, and
  /// a press on it is nobody's, not the block's either.
  ///
  /// For a section that is in sight only for what calls in it, and not by its
  /// own fold: inside a folded one, or hidden. The arrow there would point the
  /// way of a fold that is not what keeps its rows out of sight.
  final bool folds;

  /// Whether the heading is drawn at [fadedStrength]: a section the owner
  /// hid, while it is in sight all the same. The buttons on it are not — they
  /// are what he came to it for.
  final bool faded;

  /// How many sections it stands inside, which picks its ground.
  final int depth;

  /// Whether the owner chose [tint] for this section himself. A section inside
  /// another wears the band under its heading only then, as one at the top
  /// does: his word of 2026-10-23, «если у внутренней карточки свой цвет, то
  /// и заголовок пусть будет с фоном как у разделов первого уровня. если,
  /// цвет не установлен, то цвет фона заголовка остаётся как сейчас». And the
  /// line round it only when not, by his word the same morning: «контур
  /// остаётся только у разделов без своего цвета».
  final bool byOwner;

  /// What a press on the heading does. Nothing leaves it to the block, like a
  /// row with no place of its own.
  final VoidCallback? onTap;

  /// The pointer came onto the heading, or left it, with where the heading
  /// stands on screen: the block puts «+» on the heading under the pointer,
  /// and the panel the section's card beside it.
  final void Function(bool inside, Rect heading)? onHover;

  /// Buttons on the heading, before its arrow, in the room the heading
  /// already has — [BlockAction]s, which are made for it. A press on one is
  /// not a press on the heading.
  final List<Widget> actions;

  /// What lets the owner carry the section by its heading among its
  /// neighbours with the mouse: his word of 2026-10-23, «сделай перенос
  /// разделов мышкой, а не по кнопкам». Nothing leaves it where it stands,
  /// and no section is dropped on it.
  final SectionCarry? carry;
}

/// How a section is carried by its heading: up and down, and dropped before
/// or after another section of the same run.
final class SectionCarry {
  const SectionCarry({required this.among, required this.onDrop, this.fits});

  /// Which run of neighbours the section moves among: one is dropped only on
  /// a section whose [among] is the same.
  final Object? among;

  /// The section [moved] was dropped on this one: before it, or after it.
  final void Function(String moved, {required bool before}) onDrop;

  /// Whether [moved] dropped before this section, or after it, would stand
  /// anywhere else than it stands: where it would not, no copy of it shows.
  /// None says every drop moves it.
  final bool Function(String moved, {required bool before})? fits;
}

/// What a carried heading holds: which section it is, its run, and the
/// heading as it would stand where it is put down ([_SectionDrop]).
final class _Carried {
  const _Carried(this.id, this.among, {required this.placed});

  final String id;
  final Object? among;
  final Widget placed;
}

/// The ground of a section [depth] sections deep: a step above the panel's own
/// at the top, and a step more for every section inside another.
///
/// Two steps and no more. The scheme had three between the panel and the
/// ground of the owner's own row, and the third was the row's; a section three
/// deep is drawn like one two deep and told apart by where it stands. The row
/// had a ground of another colour then — [hereGround] — and a frame alone
/// since, and the steps stayed.
///
/// The second step is the scheme's in the light theme and a grey of its own in
/// the dark one. The owner, looking at the dark panel on 2026-10-12: «вложенный
/// можно чуть поярче» — the scheme's step stood 1.07 from the section around
/// it, the quietest of all the grounds. This one stands 1.12 from it; the
/// light theme's step stands 1.05 from its section.
Color sectionGround(ThemeData theme, int depth) {
  if (depth == 0) return theme.colorScheme.surfaceContainer;
  return theme.brightness == Brightness.dark
      ? const Color(0xFF323232)
      : theme.colorScheme.surfaceContainerHigh;
}

/// The colour of a rule that parts what a panel shows: the line beside a
/// card's buttons and the one between a menu's groups. Halfway from a
/// divider to an outline: «линию чуть ярче» was the owner's word of
/// 2026-10-19 for the card's, and the menu's took it at the next, «сделай её
/// такой же, как в карточке».
Color panelRule(ThemeData theme) => saqlumeRule(theme.colorScheme);

/// The two colours a section is named in, which say who made it: the panel,
/// out of the folders his sessions work in, or the owner. His word of
/// 2026-10-13: «давай названиям разделов дадим цвет: один для автоматических,
/// другой для пользовательских».
///
/// Written out per ground, like the marks of the Agents block and for their
/// reason, and chosen against them: a heading stands at the left edge of its section,
/// where the eye runs down the mark column, and must not be read as a mark.
/// The warm hues are the call's and the seen wait's, green is the agent at
/// work, the light theme's violet is its seen wait, and a red-grey is a name
/// that failed. What is left on the wheel is blue, magenta, and the teal
/// between blue and the agent's green.
///
/// Blue and magenta came first, a step above the quiet grey a heading was
/// written in before, and the owner looked at them on the dark panel: «синий
/// сделай потемнее. пурпурный замени чем-нибудь другим». So the dark theme's
/// blue came down to the loudness that grey had, and the magenta gave way to
/// teal — the nearest of the three to a mark: 18 in CIELAB from the agent's
/// green on the dark ground, where the blue stands 49 from it.
///
/// Then he looked at that pair, blue on the panel's sections and teal on his,
/// and said: «поменяй цвета заголовков местами. бирюзовый сделай потемнее». So
/// the teal is the panel's and the blue is his, and the dark theme's teal came
/// down by the step the blue had come down by, seven of CIELAB's lightness —
/// and stands no nearer to the agent's green for it, 19 from it now. That
/// puts the panel's heading under the grey of a quiet word, which
/// measures 4.0 and 3.6 on these grounds: the sections the panel makes are
/// most of the headings, and his own are the ones he named. The light theme's
/// pair has changed places with it and has not been before his eye.
///
/// Contrast to the ground of a section and of a section inside one:
///
/// | made by   | light     |           | dark      |           |
/// | --------- | --------- | --------- | --------- | --------- |
/// | the panel | `#07756B` | 4.8 · 4.6 | `#01837B` | 3.1 · 2.8 |
/// | the owner | `#136EA3` | 4.8 · 4.5 | `#3889C8` | 3.8 · 3.4 |
///
/// The two stand 41 apart in the light theme and 46 in the dark one. The
/// numbers are a net and not a verdict, as they are for the marks: whether
/// the two read apart is for the eye they are drawn for.
///
/// The folders his sessions work in — and the section a program's sessions
/// stand under too: the panel made that one as well.
Color headingByThePanel(Brightness ground) => ground == Brightness.dark
    ? const Color(0xFF01837B)
    : const Color(0xFF07756B);

/// The section he made himself and named.
Color headingByTheOwner(Brightness ground) => ground == Brightness.dark
    ? const Color(0xFF3889C8)
    : const Color(0xFF136EA3);

/// How strongly a colour with no hue of its own — the grey section's —
/// lies over its ground and its heading's band: the third way on the
/// owner's sheet of 2026-10-21. The ground went grey at his word «сделай фон
/// внутри пока как раньше» and came back at «добавь фон разделам, как ты
/// делал». A colour with a hue is worked out in OKLCH instead
/// ([_SectionTones]).
const double _tintGround = 0.07;
const double _tintBand = 0.22;

/// Below this chroma a section's colour has no hue, and lies over the grey
/// by [_tintGround] and [_tintBand] as it did: the grey's, which has none.
/// Every other colour of the palette keeps more at every step
/// ([SectionPaint.colour]): the least, muted sky at its deepest on the dark
/// ground, about 0.006. A nested section that went grey here would stand
/// nearer the panel than its parent, as five deep on the dark ground the
/// first row did under the 0.02 this was: its colours keep 0.014 to 0.019
/// there («почини заодно и яркие на пятом уровне вложенности», the owner,
/// 2026-12-03).
const double _greyChroma = 0.003;

/// A section's ground and band in OKLCH: every hue of one chroma, so that
/// one colour does not look stronger or duller than the next, and lighter
/// for a hue the palette has lighter. «сейчас цвет фона оранжевого раздела
/// не похож на оранжевый», then «сделай фоны разделов в OKLCH с одинаковой
/// насыщенностью» and of the sheet's columns «бери четвёртую колонку (×1,6
/// и светлота по тону)» (the owner, 2026-11-13). Laid over a grey by alpha,
/// as before, orange went brown: a dark orange of little chroma is what the
/// eye calls brown.
///
/// The numbers are what the alpha gave on average over the twelve hues,
/// the chroma 1.6 times that, and the lightness moved 1.2 times as far as
/// the hue's own colour stands from the palette's mean.
final class _SectionTones {
  const _SectionTones({
    required this.groundLift,
    required this.groundChroma,
    required this.bandLift,
    required this.bandChroma,
    required this.meanLightness,
    required this.mostLift,
  });

  /// How much lighter than its grey a section's ground stands (darker,
  /// below nought).
  final double groundLift;
  final double groundChroma;

  /// How much lighter than the section's ground its heading's band stands.
  final double bandLift;
  final double bandChroma;

  /// The mean lightness of the first row's colours on this ground
  /// ([sectionHueColour]), from which a hue's own lightness is measured; a
  /// muted one is measured from it too.
  final double meanLightness;

  static const _strength = 1.6;
  static const _byHue = 1.2;

  /// The share of a hue's lift the ground takes; the band takes the rest.
  static const _groundShare = 0.3;

  static const dark = _SectionTones(
    groundLift: 0.029,
    groundChroma: 0.0151 * _strength,
    bandLift: 0.114 - 0.029,
    bandChroma: 0.0546 * _strength,
    meanLightness: 0.684,
    mostLift: 0.12,
  );

  static const light = _SectionTones(
    groundLift: -0.030,
    groundChroma: 0.0118 * _strength,
    bandLift: -0.118 + 0.030,
    bandChroma: 0.0444 * _strength,
    meanLightness: 0.538,
    mostLift: 0.03,
  );

  static _SectionTones of(ThemeData theme) =>
      theme.brightness == Brightness.dark ? dark : light;

  /// The most a hue moves a ground and its band: about the farthest the
  /// palette's own hues go (yellow on the dark ground, 0.11). A colour from
  /// outside the palette, or a nested section's a few steps on, stops at it
  /// rather than melting into the ground around it.
  final double mostLift;

  /// How far [tint]'s hue moves a ground and its band from the mean.
  double lift(Oklch tint) =>
      (_byHue * (tint.lightness - meanLightness)).clamp(-mostLift, mostLift);

  /// The ground in [tint] over [under], [depth] sections in: a step
  /// stronger for each, as the alpha was ([_tintGroundStep]). [share] of the
  /// chroma: less than all of it for a hue of the muted row.
  Color ground(Oklch tint, Color under, int depth, double share) {
    final step = (_tintGround + _tintGroundStep * depth) / _tintGround;
    return fromOklch(
      toOklch(under).lightness +
          (groundLift + _groundShare * lift(tint)) * step,
      groundChroma * step * share,
      tint.hue,
    );
  }

  /// The band in [tint] over [ground], the section's own, in [share] of the
  /// chroma.
  Color band(Oklch tint, Color ground, double share) => fromOklch(
    toOklch(ground).lightness + bandLift + (1 - _groundShare) * lift(tint),
    bandChroma * share,
    tint.hue,
  );
}

/// How much of the chroma of a section's ground and band [tint] lies in: all
/// of it, and [mutedChroma] of it for a hue of the muted row, so that a
/// section in muted red does not stand on red's ground («второй ряд —
/// приглушённые», task 54, the owner, 2026-12-03).
double _chromaShare(Color tint) => isMutedTint(tint) ? mutedChroma : 1;

/// The band of a section's heading in its colour [tint], laid on the grey
/// of a section's ground: opaque, as [tintedGround] is.
Color tintedBand(ThemeData theme, Color tint) => headingBand(theme, tint);

/// The band of a section's heading as the section draws it: its colour
/// [tint] over the section's own ground ([tintedGround]). [depth] and
/// [under] are the ground's.
Color headingBand(ThemeData theme, Color tint, {int depth = 0, Color? under}) {
  final ground = tintedGround(theme, tint, depth: depth, under: under);
  final tone = toOklch(tint);
  if (tone.chroma < _greyChroma) {
    return Color.alphaBlend(tint.withValues(alpha: _tintBand), ground);
  }
  return _SectionTones.of(theme).band(tone, ground, _chromaShare(tint));
}

/// How much stronger a section lies in its colour over the same grey for
/// every section it stands inside, or a colour taken from around it would
/// melt into its parent's — the owner's word of 2026-10-23, «нужно делать
/// чуть ярче цвет вложенных разделов - сейчас они сливаются с родительским»,
/// and then «отсветлять в зависимости от уровня надо».
const double _tintGroundStep = 0.05;

/// The ground of a section in its colour [tint], and the grey one with none.
/// The card of a session in it is drawn on the same ground: his word of
/// 2026-10-21, «сделай карточку сессий цвета раздела».
///
/// A section inside another stands on a ground of its own too, by the owner's
/// word of 2026-10-23, «у внутренних разделов пусть будет собственный фон, а
/// не прозрачный», and on the same grey as one at the top. Its colour lies a
/// step stronger for each section it stands inside, [depth]: see
/// [_tintGroundStep].
///
/// [under] is the grey the colour lies over, a section's own when left out:
/// the console's for the line of state under it, «фон строки сделай ближе
/// к цвету консоли» (the owner, 2026-11-09).
Color tintedGround(
  ThemeData theme,
  Color? tint, {
  int depth = 0,
  Color? under,
}) {
  final ground = under ?? sectionGround(theme, 0);
  if (tint == null) return ground;
  final tone = toOklch(tint);
  if (tone.chroma < _greyChroma) {
    return Color.alphaBlend(
      tint.withValues(alpha: _tintGround + _tintGroundStep * depth),
      ground,
    );
  }
  return _SectionTones.of(theme)
      .ground(tone, ground, depth, _chromaShare(tint));
}

/// How strongly a section's colour draws the line round a section inside
/// another, which has no band unless the owner chose its colour
/// ([CompactSection.byOwner]): the owner's word of 2026-10-21, «раздел my
/// перегружен из-за внутренних разделов. попробуй внутренние сделай только
/// одним контуром без фона, в том числе без фона заголовка». Its ground came
/// back on 2026-10-23: see [tintedGround].
const double _tintOutline = 0.5;

/// The line round a section inside another in its colour [tint]: see
/// [_tintOutline].
Color tintedOutline(Color tint) => tint.withValues(alpha: _tintOutline);

/// The room between two sections, and between the rows above a section and
/// its ground. Four before the colours, between two frames; eight by the
/// owner's word of 2026-10-21, «сделай между разделами больше расстояние»,
/// and six once the frames were gone, by his «сделай 6pt».
const double _sectionGap = 6;

/// The room between a section's ground and a row standing under it — a row
/// hatched, which stands after the sections of its place. The owner's word of
/// 2026-10-20: «дай воздух в 1p между разделом и сессиями».
const double _rowAfterSectionGap = 1;

/// How far in from its ground a section's heading and rows stand. Every level
/// pays it on both sides, so it is kept to what lets the ground show.
///
/// A row's ground does not pay it: the band of the row the owner is working
/// in runs from edge to edge, by his word of 2026-10-14 — «лента выделенного
/// агента сейчас имеет внешние паддинги - убери их».
const double _sectionInset = 4;

/// [_sectionGap] and [_sectionInset] for a section of another block laid
/// as the Agents block lays one inside another: a task in its epic on the
/// tracker's blocks (task 260).
const double sectionGap = _sectionGap;

/// See [sectionGap].
const double sectionInset = _sectionInset;

/// How round a section's corners are.
const double _sectionRadius = 6;

/// How tall a section's heading is: a row's text, without a row's buttons.
const double _sectionHeadingHeight = 16;

/// How much of itself a heading carried by the mouse leaves where it stood.
const double carriedFade = 0.35;

/// How much of itself the heading under the pointer shows, while its copy
/// stands in full where it would go: the owner's word of 2026-11-01 for the
/// To Do, «копию сделай полноценной по цвету, а переносимый раздел-задачу
/// полупрозрачной», and «перенос разделов агентов по образцу ToDo - без
/// зеленой полосы».
const double carriedAloftFade = 0.6;

/// The room between a block's name and the body beside it, when the two
/// stand on one line: the step between a mark and its name, three times.
const double _inlineGap = 12;

/// How much of itself a thing the owner hid is drawn with while it is in
/// sight all the same: half, the step [quieted] takes toward the ground, and
/// taken by everything at once — the colour of a mark with the name.
const double fadedStrength = 0.5;

Widget _fadedIf(bool faded, Widget child) =>
    faded ? Opacity(opacity: fadedStrength, child: child) : child;

/// What a block opens when it is clicked where nothing closer has a place of
/// its own: its section in the dashboard. Handed down rather than passed
/// through every block, because every block answers the same way.
class SectionOpener extends InheritedWidget {
  const SectionOpener({super.key, required this.open, required super.child});

  final VoidCallback open;

  static VoidCallback? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SectionOpener>()?.open;

  @override
  bool updateShouldNotify(SectionOpener oldWidget) => open != oldWidget.open;
}

/// The mark an incident is known by, the same one the Telegram bot puts before
/// its sentence (`TelegramPhrasebook.mark` on the helper's side): a red light
/// for critical, an orange one for a warning. One vocabulary in both places,
/// so the owner reads the panel with the eye he already reads the bot with.
String severityMark(IncidentSeverity severity) =>
    severity.isCritical ? '🔴' : '🟠';

/// The mark drawn small enough for the mark column, where a coloured circle at
/// text size would push the name off its line.
Widget severityMarkWidget(IncidentSeverity severity, {Key? key}) => Text(
  severityMark(severity),
  key: key,
  style: const TextStyle(fontSize: 10),
);

/// How far a quiet colour is moved toward the background. One number, because
/// two things that are meant to read as equally quiet have to be.
const double _quietStep = 0.5;

/// The same text, drawn as something quieter than what stands beside it.
///
/// Mixed toward the background rather than taken from a colour-scheme token.
/// The token that means «quieter» in the light theme is nearly as bright as the
/// text itself in the dark one: measured on this build, `onSurfaceVariant`
/// stands 1.83 away from a normal name in light and 1.32 in dark, and the owner
/// could not see the difference at all. A fixed step toward the background is
/// the same step whichever way the theme runs.
TextStyle? quieted(ThemeData theme, TextStyle? style) => style?.copyWith(
  color: Color.lerp(style.color, theme.colorScheme.surface, _quietStep),
);

/// The quiet text turned halfway to the theme's red: something went wrong,
/// said at the loudness of the name it stands under.
///
/// Mixed with the quiet colour rather than with the background. Toward the
/// background the red kept its hue and lost its light: measured on this build,
/// halfway there it stands 2.34 from the dark ground where a quiet name stands
/// 4.67 — a line darker than the rows around it. Toward the quiet grey it keeps
/// the grey's light and takes the red's hue: 4.81 on the dark ground, beside the
/// grey's 4.67, and 5.20 on the light one where the grey stands 3.27. The light
/// theme gets the louder of the two on purpose: a red held down to the grey's
/// 3.27 on a near-white ground is `#D27471`, a salmon rather than a red.
/// The yellow of the hover card's values, on a row: a name to look at twice.
/// See [CompactRow.flagged].
Color flaggedColour(ThemeData theme) => theme.brightness == Brightness.dark
    ? const Color(0xFFF7CE46)
    : const Color(0xFF806000);

/// The colour a session is named in wherever the panel names one that is not
/// the row itself: a muted lilac, a hue no other part of the panel speaks in —
/// blue is the owner's, green work, yellow «look twice», red a failure, orange
/// Claude. Quieter than the label it stands beside, so the session says whose
/// a thing is without outshouting the thing. The owner's choice of 2026-11-06
/// from four drawn on one sheet, «В. Лиловый».
Color sessionColour(ThemeData theme) => theme.brightness == Brightness.dark
    ? const Color(0xFFA99CCB)
    : const Color(0xFF6E5F99);

TextStyle? failed(ThemeData theme, TextStyle? style) {
  final quiet = quieted(theme, style);
  return quiet?.copyWith(
    color: Color.lerp(theme.colorScheme.error, quiet.color, _quietStep),
  );
}

/// How much smaller a line is than the one it explains. One number, so that two
/// lines meant to read as the same step down do.
const double _smallerStep = 11 / 12;

/// The same text, one step smaller: a path under the name it belongs to.
///
/// A path is read only when the name above it is not enough — which `node` this
/// is, which plugin that daemon belongs to — and at the size of everything
/// around it a path of two lines was the loudest thing in the card. By the
/// owner's word of 2026-09-12.
///
/// A style with no size of its own is left alone rather than guessed at: the
/// only sizes worth stepping down from are the ones the theme actually states.
TextStyle? smaller(ThemeData theme, TextStyle? style) {
  final size = style?.fontSize ?? theme.textTheme.bodySmall?.fontSize;
  return size == null ? style : style?.copyWith(fontSize: size * _smallerStep);
}

/// The same step twice, for a mark that has to read as quieter than the quiet
/// text beside it.
///
/// A dimmed row draws its own name at one step, so a mark drawn at one step is
/// the same colour as the name — and a mark from the colour scheme's token came
/// out level with it too: measured on this build, `onSurfaceVariant` stands 1.27
/// from a dimmed name in the dark theme, which is the distance this file already
/// knows reads as one colour. A second step of the same number puts the mark
/// under its row rather than beside it.
///
/// Two steps of the one number rather than a second constant: «quieter than the
/// quiet» is a relation, and a number of its own would let the two drift.
TextStyle? quietedFurther(ThemeData theme, TextStyle? style) =>
    quieted(theme, quieted(theme, style));

/// The quiet words of a row in a section, the quiet grey taken
/// [lean] of the way to the section's colour [tint]; the grey itself with
/// none. [further] is [quietedFurther]'s step.
///
/// His word of 2026-10-21: «сейчас цвет текста в рядах кажется серый. мы
/// можем сделать, чтобы цвет соответствовал цвету раздела. т.е., видимо,
/// белый, но с прозрачностью. ну или как посчитаешь нужным». Not the text
/// let through, as he guessed: the ground holds its colour at
/// [_tintGround], and a word let half through holds half of that, which no
/// eye tells from the grey.
TextStyle? quietIn(
  ThemeData theme,
  TextStyle? style,
  Color? tint, {
  bool further = false,
  double lean = _quietTint,
}) {
  final quiet = further ? quietedFurther(theme, style) : quieted(theme, style);
  if (tint == null) return quiet;
  return quiet?.copyWith(color: Color.lerp(quiet.color, tint, lean));
}

/// The words of a row in a section that are not quiet, its name, their
/// colour taken [_loudTint] of the way to the section's colour [tint]; the
/// style itself with none. His word of 2026-10-21: «добавь немного цвета
/// раздела белому цвету рядов».
TextStyle? loudIn(ThemeData theme, TextStyle? style, Color? tint) {
  if (tint == null) return style;
  final colour = style?.color ?? theme.colorScheme.onSurface;
  return style?.copyWith(color: Color.lerp(colour, tint, _loudTint));
}

/// How far the name of a row goes toward its section's colour: see
/// [loudIn]. As far as its quiet words go, [_quietTint].
const double _loudTint = 0.1;

/// How far the quiet words of a row go toward its section's colour: see
/// [quietIn]. Halfway first, then a quarter and a tenth at his words of
/// 2026-10-21, «0.25» and «0.1».
const double _quietTint = 0.1;

/// How far the count of the hidden rows on a section's heading goes toward
/// the section's colour: further than the words of its rows, by his word of
/// 2026-10-21, «для кол-ва давай 0.3».
const double countTint = 0.3;

/// Where rows the owner moved with a press go among the rows a block holds
/// still under the pointer: the place that leaves the fewest of the held rows
/// on the wrong side of them.
///
/// [movingRank] is where the moved rows stand in the order the list has now,
/// and [rank] is where a held row stands in it — nothing for a row that order
/// no longer has, which then counts on neither side. The held rows keep the
/// order the hold found them in, and it need not be the order any more: no
/// single neighbour can say where the moved rows belong, because the row that
/// now follows them may be standing near the top, and they would land beside it
/// in the wrong part of the list. Counting everyone left on the wrong side asks
/// the whole list instead. The first of two equal places wins.
int placeAmongHeld<T>(List<T> held, int movingRank, int? Function(T row) rank) {
  var best = 0;
  int? fewest;
  for (var at = 0; at <= held.length; at++) {
    var wrong = 0;
    for (final (index, row) in held.indexed) {
      final standing = rank(row);
      if (standing == null) continue;
      if (index < at ? standing > movingRank : standing < movingRank) wrong++;
    }
    if (fewest == null || wrong < fewest) {
      fewest = wrong;
      best = at;
    }
  }
  return best;
}

/// One thing the owner can do to a row. It stands on the row for a button that
/// is always there, and in the row's card, as a sign in a column, for one
/// that appears under the pointer.
///
/// Shared by every block: a button on the row has the pointer already on it,
/// and one in the card is reached along the path that keeps the card open.
/// Sized to [rowActionHeight] so that a row with buttons is exactly as tall as
/// one without, and the list does not jump as the pointer runs down it.
class RowAction extends StatelessWidget {
  /// A button that wears a sign its block draws itself rather than a glyph of
  /// the icon font. Where a press changes what the row is, the sign is the
  /// one the row will wear once it is pressed, so that the row says back what
  /// he did. The last glyph, the hooks' repair, left on 2026-10-14.
  const RowAction.sign({
    super.key,
    required this.sign,
    required this.tooltip,
    required this.onPressed,
  });

  final Widget sign;

  /// What the press does, in the owner's language, by his word of
  /// 2026-10-19: «давай добавим тултипы ко всем кнопкам в рядах». Required, so
  /// that no button comes to a row without one; the wait is the heading's
  /// [BlockAction]'s, so that a hand running down the rows raises none.
  final String tooltip;

  /// What a press does; `null` leaves the button dead, on a row and in a card.
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    if (context.getInheritedWidgetOfExactType<_InCard>() != null) {
      return _cardButton(context);
    }
    return Tooltip(
      message: tooltip,
      waitDuration: const Duration(milliseconds: 600),
      child: SizedBox(
        width: 22,
        height: rowActionHeight,
        child: IconButton(
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(),
          iconSize: 14,
          // The row under it does the row's own thing; a press on the button
          // is not a press on the row.
          onPressed: onPressed,
          icon: sign,
        ),
      ),
    );
  }

  /// The button as the card shows it: the sign alone, with its word in the
  /// tooltip as on a row. The word left the card on the owner's word of
  /// 2026-10-19, «кнопки без подписей (но с тултипами)»: a column of words
  /// was a wide strip the hand had to cross. The frame it wore for an hour
  /// left the same evening: the line between the column and the facts says
  /// that these are the buttons.
  Widget _cardButton(BuildContext context) {
    final theme = Theme.of(context);
    final resting = onPressed == null;
    // The sign at rest is drawn faint rather than in the disabled colour: a
    // sign that brings its own, as the red bin does, would keep it.
    final sign = IconTheme.merge(
      data: IconThemeData(size: 14, color: theme.colorScheme.onSurfaceVariant),
      child: this.sign,
    );
    return Tooltip(
      message: tooltip,
      waitDuration: const Duration(milliseconds: 600),
      child: IconButton(
        onPressed: onPressed,
        iconSize: 14,
        style: IconButton.styleFrom(
          foregroundColor: theme.colorScheme.onSurfaceVariant,
          padding: EdgeInsets.zero,
          minimumSize: const Size.square(_cardButtonSize),
          fixedSize: const Size.square(_cardButtonSize),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          visualDensity: VisualDensity.compact,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
        ),
        icon: resting ? Opacity(opacity: _resting, child: sign) : sign,
      ),
    );
  }
}

/// How strongly the sign of a button in a card is drawn while it rests: the
/// strength Material gives what is disabled.
const _resting = 0.38;

/// How wide and tall a button in a card stands: larger than one on a row,
/// which keeps to the row's height, so that the hand has a target worth
/// aiming at.
const _cardButtonSize = 26.0;

/// Lays the buttons of a row out in the panel's card: one column, along the
/// card's edge that faces the side, each right under the one before — four
/// points apart until the owner's word of 2026-10-23, «в карточках сделаем
/// кнопки ближе друг к другу. можно, думаю, вообще убрать расстояние между
/// ними».
///
/// The mark that tells a [RowAction] it is in a card rather than on a row.
class CardActions extends StatelessWidget {
  const CardActions({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return _InCard(
      // Still, whatever the row's own sign does: a button says what a press
      // does, and one that blinks only draws the eye from the words.
      child: SignMotion.still(
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: Column(mainAxisSize: MainAxisSize.min, children: children),
        ),
      ),
    );
  }
}

class _InCard extends InheritedWidget {
  const _InCard({required super.child});

  @override
  bool updateShouldNotify(_InCard oldWidget) => false;
}

/// What a block hands the panel's card for one of its rows: the buttons the row
/// would show under the pointer, now shown in the card beside it.
///
/// [build] is read when the card builds, not once, so the buttons see the
/// block's state as it is then. [keepsOpen] says whether the card must stay
/// where it is, for as long as it answers true — a menu opened from one of its
/// buttons is still open, and a card that shut under it would take it away.
class RowCardActions {
  const RowCardActions(this.build, {this.keepsOpen});

  final List<Widget> Function(BuildContext context) build;
  final bool Function()? keepsOpen;
}

/// The colour of a control on a block's heading: the heading's words where
/// it stands on a section's band ([_HeadingWords]), quiet otherwise. A
/// control of words, not only a sign, wears it too.
Color? blockActionColour(BuildContext context) =>
    _HeadingWords.of(context) ??
    quieted(Theme.of(context), Theme.of(context).textTheme.labelSmall)?.color;

/// A control on a block's heading: quiet, small, and the same size whichever way
/// it points, so the heading does not move when it is pressed.
///
/// Its own widget rather than a [RowAction]: that one is sized to a row of the
/// list, and a button that tall in a heading would push the whole block down by
/// as much as it has of its own.
class BlockAction extends StatelessWidget {
  const BlockAction({
    super.key,
    required IconData this.icon,
    required this.tooltip,
    required this.onPressed,
  }) : sign = null;

  /// A control that wears a sign its block draws itself rather than a glyph
  /// of the icon font. The sign takes its colour and size from the icon theme
  /// the control puts around it, as a glyph would.
  const BlockAction.sign({
    super.key,
    required Widget this.sign,
    required this.tooltip,
    required this.onPressed,
  }) : icon = null;

  /// The cell every control takes, whatever its sign.
  static const size = Size(18, 14);

  final IconData? icon;
  final Widget? sign;

  /// What the press does, in the owner's language: the icon is 12 points, and
  /// twelve points of arrow cannot say «half the height» on its own.
  final String tooltip;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      waitDuration: const Duration(milliseconds: 600),
      child: InkWell(
        // The block behind it opens a section; a press on the button is not a
        // press on the block.
        onTap: onPressed,
        child: SizedBox.fromSize(
          size: size,
          child: IconTheme(
            data: IconThemeData(size: 12, color: blockActionColour(context)),
            child: Center(child: sign ?? Icon(icon)),
          ),
        ),
      ),
    );
  }
}

/// A button of the rows on a ground of its own while the pointer is on it:
/// the owner's word of 2026-11-02, «в ToDo выделяй кнопки при наведении».
/// The ink of the button's own [InkWell] is drawn on the [Material] under
/// the rows, and the ground of a lit row and of its tab hides it; this one
/// stands over them. The button at the end of a session's heading under its
/// console wears it too: «у нас уже много кнопок. не изобретай новую. возьми
/// пример в карточках или на ручке задач ToDo» (the owner, 2026-11-07).
class HoverGround extends StatefulWidget {
  const HoverGround({super.key, required this.child});

  final Widget child;

  /// The ground's colour: the words' a little stronger than the lit row's,
  /// so that it shows on the tab too.
  static Color colour(ThemeData theme) =>
      theme.colorScheme.onSurface.withValues(alpha: 0.14);

  @override
  State<HoverGround> createState() => _HoverGroundState();
}

class _HoverGroundState extends State<HoverGround> {
  var _over = false;

  @override
  Widget build(BuildContext context) => MouseRegion(
    onEnter: (_) => setState(() => _over = true),
    onExit: (_) => setState(() => _over = false),
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: _over ? HoverGround.colour(Theme.of(context)) : null,
        borderRadius: BorderRadius.circular(3),
      ),
      child: widget.child,
    ),
  );
}

/// The colour of the words of a section's heading, which the controls on it
/// wear too: the owner's word of 2026-10-21, «кнопки в заголовке раздела
/// такого же цвета, как текст заголовка». A sign given a colour of its own,
/// the circle and the set under it, keeps it.
class _HeadingWords extends InheritedWidget {
  const _HeadingWords({required this.color, required super.child});

  final Color? color;

  static Color? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_HeadingWords>()?.color;

  @override
  bool updateShouldNotify(_HeadingWords old) => old.color != color;
}

/// The mark at the end of a heading that folds: a chevron down while what
/// is under it is folded away, and up while it is open — the way the press
/// on the heading will move it.
///
/// Drawn rather than taken from the icon font, in the hand of the app's own
/// icon, by the owner's word of 2026-10-13 choosing the headings' controls:
/// «шеврон нашей рукой».
class FoldMark extends StatelessWidget {
  const FoldMark({super.key, required this.folded, this.color, this.size = 12});

  final bool folded;

  /// The colour it is drawn in; the icon theme's when null.
  final Color? color;

  /// The side of the cell it takes, the way an icon's size is its box and not
  /// its ink.
  final double size;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: size,
    child: Center(
      child: CustomPaint(
        // A point inside its cell on every side, as the signs of the agents
        // block are drawn, so that it stands the size of the marks beside it.
        size: Size.square(size - 2),
        painter: _ChevronPainter(
          folded: folded,
          colour:
              color ?? IconTheme.of(context).color ?? const Color(0xFF000000),
        ),
      ),
    ),
  );
}

class _ChevronPainter extends CustomPainter {
  const _ChevronPainter({required this.folded, required this.colour});

  final bool folded;
  final Color colour;

  /// The chevron in a square 168 units across, pointing down; up is the same
  /// turned over.
  static final _down = Path()
    ..moveTo(28, 57)
    ..lineTo(84, 113)
    ..lineTo(140, 57);

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..save()
      ..scale(size.width / 168, size.height / 168);
    if (!folded) {
      canvas
        ..translate(0, 168)
        ..scale(1, -1);
    }
    canvas
      ..drawPath(
        _down,
        Paint()
          ..color = colour
          ..style = PaintingStyle.stroke
          ..strokeWidth = 20
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      )
      ..restore();
  }

  @override
  bool shouldRepaint(_ChevronPainter old) =>
      old.folded != folded || old.colour != colour;
}

/// The mark in front of a block's heading, the way VS Code's explorer marks
/// a folder: «>» while the block is folded, a chevron down while it is open,
/// turning between the two while «View → Animation» lets signs move. The
/// owner's word of 2026-11-09: «сделать как в vscode: закрытый блок - >,
/// открытый - стрелка вниз … попорот стрелки - анимированный (если включена
/// анимация)».
///
/// The ink stands at the left edge of its cell, whichever way it points and
/// at every step of the turn: «левый край стрелки был ровно над левым краем
/// текста внутри блока». The heading puts the cell where the block's rows
/// start.
///
/// The chevron is the one [FoldMark] draws, at the same weight.
///
/// [centred] stands the ink in the middle of the cell instead, for a mark at
/// the end of a heading, where no text under it gives it an edge to keep:
/// the sections of the agents, by the owner's word of 2026-11-09, «в Агентах
/// тоже поменяй значки раскрытия/сворачивания».
class BlockFoldMark extends StatelessWidget {
  const BlockFoldMark({
    super.key,
    required this.folded,
    this.color,
    this.size = 12,
    this.centred = false,
  });

  final bool folded;

  /// Whether the ink stands in the middle of its cell rather than at its
  /// left edge.
  final bool centred;

  /// The colour it is drawn in; the icon theme's when null.
  final Color? color;

  /// The side of the cell it takes, as [FoldMark]'s.
  final double size;

  /// How long the chevron takes to turn: VS Code's own turn is a tenth of a
  /// second, and a little longer reads as a turn here, at twelve points.
  static const turnTime = Duration(milliseconds: 150);

  @override
  Widget build(BuildContext context) {
    final colour =
        color ?? IconTheme.of(context).color ?? const Color(0xFF000000);
    return SizedBox.square(
      dimension: size,
      child: TweenAnimationBuilder<double>(
        tween: Tween(end: folded ? 0 : 1),
        duration: SignMotion.movesIn(context) ? turnTime : Duration.zero,
        curve: Curves.easeInOut,
        builder: (_, turn, _) => CustomPaint(
          painter: _TurningChevronPainter(
            turn: turn,
            // Drawn in a square a point inside the cell, as [FoldMark] is.
            scale: (size - 2) / 168,
            colour: colour,
            centred: centred,
          ),
        ),
      ),
    );
  }
}

/// The box the ink of a [BlockFoldMark] of [size] covers, [turn] of the way
/// from pointing right to pointing down: what the tests hold its left edge
/// by.
@visibleForTesting
Rect blockFoldInk({
  required double turn,
  double size = 12,
  bool centred = false,
}) {
  final scale = (size - 2) / 168;
  final points = _TurningChevronPainter.pointsFor(
    turn,
    scale,
    Size.square(size),
    centred: centred,
  );
  final half = _TurningChevronPainter._stroke * scale / 2;
  final xs = points.map((p) => p.dx);
  final ys = points.map((p) => p.dy);
  return Rect.fromLTRB(
    xs.reduce(math.min) - half,
    ys.reduce(math.min) - half,
    xs.reduce(math.max) + half,
    ys.reduce(math.max) + half,
  );
}

/// The chevron of [_ChevronPainter] turned by [turn]: 0 points right, 1
/// down. Its ink keeps the left edge of the canvas, or its middle when
/// [centred], and its middle at the canvas's middle height.
class _TurningChevronPainter extends CustomPainter {
  const _TurningChevronPainter({
    required this.turn,
    required this.scale,
    required this.colour,
    this.centred = false,
  });

  final double turn;
  final double scale;
  final Color colour;
  final bool centred;

  /// The chevron pointing down, about the middle of its ink, in the units of
  /// [_ChevronPainter]: x 28 to 140, y 57 to 113.
  static const _down = [Offset(-56, -28), Offset(0, 28), Offset(56, -28)];

  /// The stroke in those units.
  static const _stroke = 20.0;

  /// The three points of the chevron on a canvas of [size], turned by
  /// [turn] and drawn at [scale].
  static List<Offset> pointsFor(
    double turn,
    double scale,
    Size size, {
    bool centred = false,
  }) {
    // A quarter turn back from down is right.
    final angle = -math.pi / 2 * (1 - turn);
    final cos = math.cos(angle);
    final sin = math.sin(angle);
    final turned = [
      for (final p in _down)
        Offset(p.dx * cos - p.dy * sin, p.dx * sin + p.dy * cos) * scale,
    ];
    final half = _stroke * scale / 2;
    final left = turned.map((p) => p.dx).reduce(math.min);
    final right = turned.map((p) => p.dx).reduce(math.max);
    final top = turned.map((p) => p.dy).reduce(math.min);
    final bottom = turned.map((p) => p.dy).reduce(math.max);
    final shift = Offset(
      centred ? size.width / 2 - (left + right) / 2 : half - left,
      size.height / 2 - (top + bottom) / 2,
    );
    return [for (final p in turned) p + shift];
  }

  @override
  void paint(Canvas canvas, Size size) {
    final points = pointsFor(turn, scale, size, centred: centred);
    canvas.drawPath(
      Path()
        ..moveTo(points[0].dx, points[0].dy)
        ..lineTo(points[1].dx, points[1].dy)
        ..lineTo(points[2].dx, points[2].dy),
      Paint()
        ..color = colour
        ..style = PaintingStyle.stroke
        ..strokeWidth = _stroke * scale
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(_TurningChevronPainter old) =>
      old.turn != turn ||
      old.scale != scale ||
      old.colour != colour ||
      old.centred != centred;
}

/// The frost that hangs from the line of a held block: a cluster of icicles at
/// the right end of its top edge, and the same cluster at the left end of its
/// bottom edge, hanging over whatever stands below.
///
/// In place of the snowflake that stood beside the heading, by the owner's
/// words of 2026-10-13: «нарисовать свисающие с верхней линии блока сосульки»,
/// then «сверху справа, снизу слева, до 8», a row of large ones and then small
/// ones, with uneven sides — and «нижние сосульки отрази горизонтально». Always
/// in the same place, whatever the heading holds at its right end, so that it
/// reads the same in every block. See
/// `docs/records/2026-10-13-the-panels-own-marks-design.md`.
///
/// Painted and never laid out: the bottom cluster hangs past the block's edge,
/// and a block that grew by it would push everything below down the moment
/// the pointer arrived. It takes no presses either.
///
/// Each icicle is of a size thrown when the frost arrives and kept while it
/// stays; the next frost throws again. The owner's word of 2026-10-23,
/// «сделай сосульки случайного размера. запоминай размер только на время
/// заморозки. повторный заморозка - новая генерация». The frost going takes
/// this widget out of the tree, and its state with the sizes.
class Icicles extends StatefulWidget {
  const Icicles({
    super.key,
    required this.colour,
    this.top = true,
    this.bottom = true,
  });

  final Color colour;

  /// Whether the cluster at the right end of the top edge hangs.
  final bool top;

  /// Whether the cluster at the left end of the bottom edge hangs too: a
  /// section hangs the top one alone, by the owner's word of 2026-10-23,
  /// «нижние сосульки у разделов убери».
  final bool bottom;

  /// Where the sizes come from: a fixed seed where they are pictured — the
  /// golden tests and the catalog of icons in tool/.
  static math.Random Function() dice = math.Random.new;

  @override
  State<Icicles> createState() => IciclesState();
}

final class IciclesState extends State<Icicles> {
  /// The cluster at the top and the one at the bottom, thrown apart.
  late final List<IcicleCluster> clusters = () {
    final dice = Icicles.dice();
    return [_IciclePainter.roll(dice), _IciclePainter.roll(dice)];
  }();

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: CustomPaint(
      painter: _IciclePainter(
        widget.colour,
        clusters,
        top: widget.top,
        bottom: widget.bottom,
        dark: Theme.of(context).brightness == Brightness.dark,
      ),
    ),
  );
}

/// A cluster left to right, in points: where each icicle hangs from the
/// cluster's left end, how long it is, how wide at the line, and which way
/// its tip leans.
typedef IcicleCluster = List<(double, double, double, double)>;

/// White ice rather than the frost's colour, by the owner's words of
/// 2026-10-24, «сделай сосульки более реальными. кажется, они должны быть
/// белее», and from a sheet of six, «давай без талых кончиков - 4 в темной,
/// 2 в светлой»: on the dark ground the icicles are lit white and shaded blue
/// on their right side, with snow lying on the line over each cluster; on the
/// light one, where white alone would vanish, they are plain white with an
/// edge of the frost's colour.
class _IciclePainter extends CustomPainter {
  const _IciclePainter(
    this.colour,
    this.clusters, {
    this.top = true,
    required this.bottom,
    required this.dark,
  });

  /// The frost's colour: the icicles' edge.
  final Color colour;
  final List<IcicleCluster> clusters;
  final bool top;
  final bool bottom;
  final bool dark;

  static const _white = Color(0xFFFFFFFF);

  /// Across an icicle on the dark ground, left to right: lit, then the blue
  /// of its shaded side.
  static const _shade = [_white, Color(0xFFE6F8FC), Color(0xFF8FDDEE)];

  /// Where each icicle of a cluster hangs: seven, a little unevenly, with no
  /// wide gap among them — the owner's word of 2026-10-23, «оставь по 7
  /// сосулей; большого расстояния между ними не делай». Ten stood here, a gap
  /// of eleven after the sixth.
  static const _places = [0.0, 6.0, 12.5, 19.0, 25.0, 31.5, 38.0];

  /// One cluster's sizes from [dice]: as long as the hand-drawn ones were,
  /// one and a half to eight, and the longer the wider at the line.
  static IcicleCluster roll(math.Random dice) => [
    for (final at in _places)
      () {
        final length = 1.5 + dice.nextDouble() * 6.5;
        final half = 1.0 + (length - 1.5) / 6.5 * 1.2 + dice.nextDouble() * 0.3;
        final lean = (dice.nextDouble() - 0.5) * 0.7;
        return (at, length, half, lean);
      }(),
  ];

  /// How far the cluster keeps from the corner of its edge: clear of the
  /// line's rounding, which is eight.
  static const _inset = 15.0;

  /// Points down each side of an icicle.
  static const _steps = 18;

  @override
  void paint(Canvas canvas, Size size) {
    final span = _places.last;
    // The light ground's edge: the dark one has none, its shade is enough.
    final edge = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.4
      ..color = colour.withValues(alpha: 0.7);
    final white = Paint()..color = _white;
    // The line is a point wide inside the block's edge, so its middle is half
    // a point in from it.
    for (final (cluster, left, line) in [
      if (top) (clusters[0], size.width - _inset - span, 0.5),
      if (bottom) (clusters[1], _inset, size.height - 0.5),
    ]) {
      if (dark) canvas.drawPath(_snow(left - 4, left + span + 4, line), white);
      for (final (index, (at, length, half, lean)) in cluster.indexed) {
        final x = left + at;
        final icicle = _icicle(x, line, length, half, lean, index);
        if (dark) {
          canvas.drawPath(
            icicle,
            Paint()
              ..shader = ui.Gradient.linear(
                Offset(x - half, line),
                Offset(x + half, line),
                _shade,
                const [0, 0.45, 1],
              ),
          );
        } else {
          canvas
            ..drawPath(icicle, white)
            ..drawPath(icicle, edge);
        }
      }
    }
  }

  /// Snow lying on the line from [from] to [to]: thickest in the middle and
  /// going to nothing at its ends, its lower edge uneven.
  static Path _snow(double from, double to, double line) {
    const steps = 30;
    final path = Path()..moveTo(from, line);
    for (var step = 0; step <= steps; step++) {
      final t = step / steps;
      path.lineTo(from + (to - from) * t, line - 0.5 - math.sin(math.pi * t));
    }
    for (var step = steps; step >= 0; step--) {
      final t = step / steps;
      final lower = (0.8 + 0.4 * math.sin(t * 23)) * math.sin(math.pi * t);
      path.lineTo(from + (to - from) * t, line + lower);
    }
    return path..close();
  }

  /// One icicle from the top of the line down: thick under it and narrowing,
  /// a ripple or two along each side, its tip rounded and leaning a little.
  Path _icicle(
    double x,
    double line,
    double length,
    double half,
    double lean,
    int index,
  ) {
    // Each side ripples out of step with the other and with the neighbours.
    final right = index * 1.7;
    final left = index * 2.3 + 1;
    double width(double t, double phase) => math.max(
      half *
          math.pow(1 - t, 0.8) *
          (1 + 0.16 * math.sin(2 * math.pi * 2.2 * t + phase)),
      0.28,
    );
    double middle(double t) => x + lean * t * t;
    const last = 0.96;
    final tip = line + length;
    final path = Path()
      ..moveTo(x - half, line - 0.5)
      ..lineTo(x + half, line - 0.5);
    for (var step = 1; step <= _steps; step++) {
      final t = step / _steps * last;
      path.lineTo(middle(t) + width(t, right), line + t * length);
    }
    path
      ..quadraticBezierTo(middle(1) + 0.3, tip + 0.1, middle(1), tip + 0.15)
      ..quadraticBezierTo(
        middle(1) - 0.3,
        tip + 0.1,
        middle(last) - width(last, left),
        line + last * length,
      );
    for (var step = _steps - 1; step >= 1; step--) {
      final t = step / _steps * last;
      path.lineTo(middle(t) - width(t, left), line + t * length);
    }
    return path..close();
  }

  @override
  bool shouldRepaint(_IciclePainter old) =>
      old.colour != colour ||
      old.top != top ||
      old.bottom != bottom ||
      old.dark != dark ||
      !identical(old.clusters, clusters);
}

/// The air over and under the ground of a block that folds, inside its
/// one-point border: three points each, six between two blocks — the gap
/// between two sections of the agents.
const double _groundAir = 2;

/// The air a block that folds stands in over its ground, border and all:
/// half the gap between two of them. The side lays as much again over the
/// first, so that the top of the side stands as far from it as one block
/// from the next.
const double blockGroundAir = _groundAir + 1;

/// How far the ground of a block that folds stands from the side's edges on
/// either hand: the block's padding less what its heading's ground spreads
/// into it ([_headingSpread]).
const double blockSideAir = panelSidePadding - _sectionInset;

/// How far a block's ground lies from the side's own colour towards a
/// section's grey: half way. Nearer the side than a section's, by the
/// owner's word of 2026-11-09, «цвета фона блоков правой панели сделай ближе
/// к цвету панели», on the left as much as on the right by his next,
/// «блоки должны выглядеть одинаково и на левой, и на правой панели».
const double _blockGround = 0.5;

/// How large a block's own sign stands before its name: a little smaller
/// than a section's folder, by the owner's word of 2026-11-09, «значки
/// сделай чуть меньше».
const double _blockSignSize = 12;

/// How wide the column of marks is. One number, because rows only line up if
/// they all reserve the same room.
const double _markWidth = 16;

/// The room between the mark and the name. Without it the two touched, and a
/// mark read as the first letter of the name beside it.
const double _markGap = 4;

/// The width of [CompactRow.secondMark]'s column: the largest sign it holds.
const double _secondMarkWidth = 12;

/// How far one step of nesting moves a row.
///
/// Half the mark column: enough that the eye sees a step at a glance, little
/// enough that a name two hundred points wide does not pay for it. The panel is
/// as narrow as the owner cares to drag it, and the label is what it is read
/// for.
const double _nestingStep = 8;

/// The most of a row a value may take before it starts giving way to the name.
///
/// Half, because that is the point at which the two stop being a name with a
/// value beside it and become two columns. Below the ceiling the value is as
/// wide as it needs and no wider: reserving the half outright is what cut the
/// process names off to leave room nothing used.
const double _trailingCeiling = 0.5;

/// The air between a heading's title and its [CompactBlock.titleEnd]: about
/// a space of the heading's words.
const double _titleEndGap = 3;

/// One block of the compact panel: a title and its rows.
///
/// Whether the panel has been told anything at all yet.
///
/// Ambient rather than a field on every block: it is one fact about the whole
/// panel, and each empty block has to answer a different question depending on
/// it. «No agents» is a claim about the machine, and before the first snapshot
/// there is no claim to make — saying one anyway is this panel's only way to
/// lie, and it did, for as long as the helper took to come up.
///
/// A block built outside the panel gets `false`, which is the behaviour every
/// block had before this existed.
class PanelIsWaiting extends InheritedWidget {
  const PanelIsWaiting({
    required this.waiting,
    required super.child,
    super.key,
  });

  final bool waiting;

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PanelIsWaiting>()?.waiting ??
      false;

  @override
  bool updateShouldNotify(PanelIsWaiting oldWidget) =>
      oldWidget.waiting != waiting;
}

/// A block with nothing in it says so rather than disappearing. A block that
/// vanishes reads as «no data», which is a different claim than «nothing is
/// happening» — and the owner keeps this panel open precisely to tell those two
/// apart at a glance.
class CompactBlock extends StatelessWidget {
  const CompactBlock({
    super.key,
    required this.title,
    required this.empty,
    required this.rows,
    this.framed = false,
    this.sectionReach = 0,
    this.sectionSides = EdgeInsets.zero,
    this.titleFontSize,
    this.titleAction,
    this.titleEnd,
    this.tail,
    this.onEmptyPress,
    this.padding = const EdgeInsets.fromLTRB(
      panelSidePadding - 1,
      6,
      panelSidePadding - 1,
      6,
    ),
  }) : body = null,
       inline = false,
       lazy = false;

  /// A block whose body is a widget of its own rather than a list of rows.
  ///
  /// The heading, the padding and the press that opens the section stay exactly
  /// as they are, and that is the whole point: the owner arranges these as
  /// equals, and a block that drew its own frame would be one he could tell
  /// apart before he had read it.
  const CompactBlock.body({
    this.titleFontSize,
    this.titleAction,
    this.titleEnd,
    super.key,
    required this.title,
    required Widget this.body,
    this.inline = false,
    this.lazy = false,
    this.padding = const EdgeInsets.fromLTRB(
      panelSidePadding - 1,
      6,
      panelSidePadding - 1,
      6,
    ),
  }) : empty = '',
       rows = const [],
       framed = false,
       sectionReach = 0,
       sectionSides = EdgeInsets.zero,
       tail = null,
       onEmptyPress = null;

  /// Content padding inside the one-point border.
  final EdgeInsets padding;

  final String title;

  /// Words after [title] that never give way: where the heading is too
  /// narrow, the title is cut and these stand whole beside it. The tracker's
  /// «· скрыто M» is one (task 82): at the panel's narrowest a project's name
  /// is what the heading can spare, the count of the hidden is not.
  final String? titleEnd;

  final String empty;
  final List<CompactEntry> rows;

  /// Drawn under the heading in place of the rows. See [CompactBlock.body].
  final Widget? body;

  /// Whether [body] builds its rows itself as they show, in
  /// [FitRows.slivers] with the slot [FitRows.lazySlotOf] hands it: in a
  /// side the block puts no window of its own around it, and what the body
  /// draws over that window stands with the heading (task 82).
  final bool lazy;

  /// The press of the line saying there are no rows, when it has one of its
  /// own; else it is the heading's. The incidents' «Происшествий нет» opens
  /// their page while their heading folds them: «при нажатии на
  /// "Происшествий нет" тоже переходи» (the owner, 2026-11-12).
  final VoidCallback? onEmptyPress;

  /// Under the last row, in the rows' window: what asks for the next part of
  /// a list drawn a part at a time ([LazyTail]), so that it asks of the
  /// window the rows scroll in.
  final Widget? tail;

  /// Whether [body] stands beside the heading rather than under it: a block
  /// that is one short row of buttons spends a line on its name otherwise.
  /// The press on the heading is the name's alone then, so that a button
  /// beside it does not open the section too.
  final bool inline;

  /// How much nearer the block's edge its own sections stand than its
  /// heading and its rows. The heading and rows keep [padding]; a section at
  /// the top of the list takes this much of it back on either side. A row's
  /// ground reaches as far as the sections do, the way it reaches a section's
  /// frame inside one.
  final double sectionReach;

  /// The room the block's own sections leave inside [sectionReach], one side
  /// apart from the other: a side of the window has its edge on one hand and
  /// a divider on the other, and the divider's strip is air already.
  final EdgeInsets sectionSides;

  /// Whether the block is drawn inside a line with [Icicles] hanging from it,
  /// and from the top edge of each of its top sections, which is how a list
  /// says it is holding still rather than showing the machine as it is.
  ///
  /// The room for the line is taken whether or not it is drawn, and the padding
  /// around the rows is short by exactly its width — so turning it on changes a
  /// colour and not a single position. A border that appeared into the layout
  /// would move every row in the block at the moment the pointer arrived, which
  /// is the jump this whole part of the panel is built to avoid.
  final bool framed;
  final double? titleFontSize;

  /// A control of the block's own, at the right end of its heading.
  ///
  /// The heading opens the section behind the block; this changes the block
  /// itself, so the press has to be the innermost one. See [BlockAction]. The
  /// window's ⋯ stands after it, at the very end: see [BlockMenuSlot].
  final Widget? titleAction;

  /// The colour of that line, and of the icicles hanging from it: frost.
  ///
  /// Its own colour rather than any of the panel's: the three warm ones are
  /// levels — green calm, orange warning, red critical — and a frame in one of
  /// them would say a level it does not mean. The chart's blue was the first
  /// try and it was the wrong kind of blue: that one means a reading, and this
  /// means cold. Light enough to be seen on the dark ground the panel usually
  /// stands on, saturated enough not to vanish on the light one.
  static const Color frameColour = Color(0xFF3FC7E0);

  /// The line: the frost's colour at half; the icicles hanging from it are
  /// white ice (see [Icicles]).
  /// The owner's word of 2026-10-23, «сделай прозрачность контура 0.5»; the
  /// icicles went to half and to four fifths with it, and came back: «верни
  /// сосулькам непрозрачность».
  static const Color lineColour = Color(0x803FC7E0);

  /// The ground inside that line: the frost's colour, faint. The owner's
  /// words of 2026-10-23, «добавь немного синего фону замороженного блока»,
  /// at a tenth «фон сделай ярче», then «сделай 0.5», «верни 0.1», and
  /// «фон - 0.05».
  static final Color frostColour = frameColour.withValues(alpha: 0.05);

  /// The heading's words: [title] cut where it must be, then [titleEnd]
  /// whole, right after it.
  Widget _titleWords(TextStyle? style) {
    final words = Text(
      title,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: style,
    );
    final end = titleEnd;
    if (end == null) return words;
    return Row(
      children: [
        Flexible(child: words),
        const SizedBox(width: _titleEndGap),
        Text(end, maxLines: 1, style: style),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final menu = BlockMenuSlot.take(context);
    final carried = BlockMenuSlot.carriedOf(context);
    final fold = BlockFold.take(context);
    final theme = Theme.of(context);
    final open = SectionOpener.maybeOf(context);
    // Settled here, where the context is, and drawn below: what an empty block
    // says depends on whether the panel has heard anything at all.
    final emptyLine = PanelIsWaiting.of(context)
        ? AppLocalizations.of(context)!.compactWaitingForHelper
        : empty;
    // In a side, the rows stand in the room it gives them: see [SideFit].
    final fit = BlockFit.of(context);
    final block = Stack(
      // The icicles at the bottom hang past the block's edge.
      clipBehavior: Clip.none,
      fit: StackFit.passthrough,
      children: [
        // Behind the block, so that the rows' words are not tinted by it.
        if (framed)
          Positioned(
            key: const ValueKey('block-frost'),
            top: 0,
            bottom: 0,
            left: math.max(0, sectionSides.left - _frameGap),
            right: math.max(0, sectionSides.right - _frameGap),
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: frostColour,
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
            ),
          ),
        Container(
          // Keyed, so that the frost arriving before it leaves it the same
          // element: unkeyed, it was built anew under the pointer, and the
          // rows lost what they held — the card beside a row among it.
          key: const ValueKey('block-body'),
          // Room for the line, which is drawn over the block: see
          // [_frameGap].
          decoration: BoxDecoration(
            border: Border.all(color: Colors.transparent),
          ),
          // Six above and below rather than nine, by the owner's word
          // (2026-09-08). The panel is a column of headings, and three points
          // at each end of each of them is a block's worth of window spent on
          // air. The border still takes its width out of this, so turning the
          // frame on moves nothing.
          // The heading's ground spreads past its words into this padding:
          // see [_headingSpread]. What it lends, the rest takes back.
          padding: padding.copyWith(
            top: fold != null && !inline
                ? _groundAir
                : padding.top - _headingLift,
            left: padding.left - sectionReach - _lent,
            right: padding.right - sectionReach - _lent,
            bottom: fold != null && !inline ? _groundAir : padding.bottom,
          ),
          child: LayoutBuilder(
            builder: (_, constraints) => _rows(
              theme,
              (constraints.maxWidth - 2 * (sectionReach + _lent)) *
                  _trailingCeiling,
              open,
              emptyLine,
              menu,
              carried,
              fold,
              // Asked here, where the context is: the block's colour, which
              // its heading and card wear.
              fold == null
                  ? defaultSectionPaint
                  : blockPaint(context, fold.kind),
              fit,
            ),
          ),
        ),
        // After the block and not around it, so that the frost coming and
        // going leaves the block's own widgets where they were — rows under
        // the pointer included.
        if (framed)
          Positioned(
            key: const ValueKey('block-frame'),
            top: 0,
            bottom: 0,
            left: math.max(0, sectionSides.left - _frameGap),
            right: math.max(0, sectionSides.right - _frameGap),
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  border: Border.all(color: lineColour),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Icicles(colour: frameColour),
              ),
            ),
          ),
      ],
    );
    // Taken here, so none of the blocks inside this one wears it too.
    final menuTaken = menu == null && carried == null
        ? block
        : BlockMenuSlot(button: null, child: block);
    final taken = fit == null ? menuTaken : BlockFit.none(child: menuTaken);
    if (fold == null) return taken;
    return BlockFold.none(child: taken);
  }

  /// How far the ground the heading lights under the pointer reaches past its
  /// words, on either hand: the inset of the name of a section of the agents
  /// in its band. Out of the block's own padding, which is never less than
  /// this but in a test.
  double get _headingSpread =>
      math.min(_sectionInset, math.min(padding.left, padding.right));

  /// What of [_headingSpread] the heading borrows from the block's padding
  /// rather than finds in its [sectionReach].
  double get _lent => math.max(0, _headingSpread - sectionReach);

  /// How far that ground reaches above the words, out of the air over them.
  /// None beside a body that stands in line with the heading: the row is as
  /// tall as the taller of the two, and air taken from over it would be lost.
  double get _headingLift => inline ? 0 : math.min(2, padding.top);

  /// How far it reaches below them: out of the air under the heading, or,
  /// folded, out of the air under the block.
  double get _headingDrop => inline ? 0 : math.min(2, padding.bottom);

  /// The press lights what is under the pointer and nothing wider: the heading
  /// as one target, each row as its own. One ink over the whole block, with the
  /// rows catching their own taps inside it, lit the whole block for the
  /// hundred milliseconds before the row won the gesture, and the owner could
  /// not tell what he had pressed.
  Widget _rows(
    ThemeData theme,
    double trailingCeiling,
    VoidCallback? open,
    String emptyLine,
    Widget? menu,
    CompactBlockKind? carried,
    BlockFold? fold,
    SectionPaint paint,
    FitSlot? fit,
  ) {
    final titleStyle = quieted(
      theme,
      theme.textTheme.labelSmall,
    )?.copyWith(fontSize: titleFontSize);
    final folded = fold?.folded ?? false;
    // In front of the name, in the cell the rows keep their marks in, so the
    // name stands over the rows' labels: the owner's word of 2026-11-06,
    // «знак сворачивания впереди». Its ink starts where the rows do: «левый
    // край стрелки был ровно над левым краем текста внутри блока» (2026-11-09).
    // A press of its own, the way the fold of a heading of To Do is: the
    // heading of a block with a section opens it.
    final foldMark = switch (fold) {
      final fold? => GestureDetector(
        key: const ValueKey('block-fold'),
        behavior: HitTestBehavior.opaque,
        onTap: fold.turn,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: SizedBox(
            width: _markWidth + _markGap,
            child: Align(
              alignment: Alignment.centerLeft,
              child: BlockFoldMark(folded: folded, color: titleStyle?.color),
            ),
          ),
        ),
      ),
      null => null,
    };
    // The ground the heading lights under the pointer is the shape of the
    // band of a section of the agents: its top corners rounded, its bottom
    // square, a little wider than the words. The owner's word of 2026-11-09:
    // «сгладь верхние углы, чтобы по форме заголовк был как заголовок
    // разделов в Агентах». Folded, nothing hangs under it, and its bottom
    // corners round too: «когда блок свёрнут, выделение заголовка пусть
    // округляется и снизу».
    final lit = folded
        ? BorderRadius.circular(_sectionRadius)
        : const BorderRadius.vertical(top: Radius.circular(_sectionRadius));
    final spread = _headingSpread;
    final lent = _lent;
    // What the heading spreads into on either hand: the [sectionReach] it
    // stands in, and what the block's padding lent it.
    final outer = sectionReach + lent - spread;
    // The heading of a block with no section behind it folds the block, as
    // the heading of a section of the agents does.
    final press = open ?? fold?.turn;
    // The heading as it is carried and as it would stand where it is put
    // down: the block's name on a ground of its own, as wide as the block.
    Widget look({required double elevation, required double side}) => Padding(
      padding: EdgeInsets.symmetric(horizontal: side, vertical: 2),
      child: Material(
        color: theme.colorScheme.surfaceContainerHigh,
        elevation: elevation,
        borderRadius: BorderRadius.circular(6),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: titleStyle,
          ),
        ),
      ),
    );
    // Carried by the heading when the side takes blocks carried: see
    // [BlockCarry].
    Widget carriable(Widget Function(MouseCursor? cursor) heading) =>
        switch (carried) {
          final kind? => BlockCarriedHeading(
            key: ValueKey('block-carry-${kind.name}'),
            data: CarriedBlock(
              kind,
              placed: look(elevation: 0, side: padding.left - _frameGap),
            ),
            heading: heading,
            feedback: Opacity(
              opacity: carriedAloftFade,
              child: look(elevation: 2, side: 0),
            ),
          ),
          null => heading(null),
        };
    Widget held(Widget child) => sectionReach + lent == 0
        ? child
        : Padding(
            padding: EdgeInsets.symmetric(horizontal: sectionReach + lent),
            child: child,
          );
    // The heading, spread past its words by [spread] on either hand.
    Widget spreadOut(Widget Function(EdgeInsets inside) heading) => Padding(
      padding: EdgeInsets.symmetric(horizontal: outer),
      child: heading(EdgeInsets.symmetric(horizontal: spread)),
    );
    List<Widget> entries(List<CompactEntry> rows) {
      final listed = _entries(
        theme,
        rows,
        trailingCeiling,
        open,
        inset: sectionReach,
        sectionSides: sectionSides,
      );
      return lent == 0
          ? listed
          : [
              for (final entry in listed)
                Padding(
                  // Keyed by the row's own key: the column matches its
                  // children by theirs, and a row that moved — pinned to
                  // the top — would leave its state behind otherwise, the
                  // pointer on it among it.
                  key: switch (entry.key) {
                    final key? => ValueKey(('lent', key)),
                    null => null,
                  },
                  padding: EdgeInsets.symmetric(horizontal: lent),
                  child: entry,
                ),
            ];
    }

    if (fold case final fold? when !inline) {
      return _grounded(
        theme,
        fold,
        paint,
        trailingCeiling,
        open,
        emptyLine,
        menu,
        carriable,
        held,
        fit,
      );
    }
    // In line with its body, the heading is the whole line, and the ground it
    // lights is too: the owner's word of 2026-11-09, «панель происшествий при
    // наведении пусть охватывает всю строку, а не только название». Nothing
    // hangs under that line, so its bottom corners round as well.
    if (body case final body? when inline) {
      return spreadOut(
        (inside) => carriable(
          (cursor) => InkWell(
            onTap: press,
            mouseCursor: cursor,
            borderRadius: BorderRadius.circular(_sectionRadius),
            child: Padding(
              padding: inside,
              child: Row(
                children: [
                  ?foldMark,
                  Text(title, maxLines: 1, style: titleStyle),
                  if (titleEnd case final end?) ...[
                    const SizedBox(width: _titleEndGap),
                    Text(end, maxLines: 1, style: titleStyle),
                  ],
                  const SizedBox(width: _inlineGap),
                  Expanded(child: folded ? const SizedBox.shrink() : body),
                  ?titleAction,
                  ?menu,
                ],
              ),
            ),
          ),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        spreadOut(
          (inside) => carriable(
            (cursor) => InkWell(
              onTap: press,
              mouseCursor: cursor,
              borderRadius: lit,
              child: Padding(
                // Its ground a little above and below the words too, out of
                // the air that stood there: nothing under it moves.
                padding: inside.copyWith(
                  top: _headingLift,
                  bottom: _headingDrop,
                ),
                child: Row(
                  children: [
                    ?foldMark,
                    // The heading takes the room, and the block's own control
                    // keeps the right end: an [Expanded] rather than a [Spacer]
                    // beside a flexible title, which would have shared the
                    // width with it and cut a short title in half.
                    Expanded(child: _titleWords(titleStyle)),
                    ?titleAction,
                    ?menu,
                  ],
                ),
              ),
            ),
          ),
        ),
        if (!folded) SizedBox(height: 4 - _headingDrop),
        // Under the heading's ground rather than on it, so the ground is the
        // heading's shape alone; the press still opens what the heading
        // opens.
        if (!folded && rows.isEmpty && body == null)
          held(
            GestureDetector(
              key: const ValueKey('block-empty'),
              behavior: HitTestBehavior.opaque,
              onTap: onEmptyPress ?? press,
              child: MouseRegion(
                cursor: (onEmptyPress ?? press) == null
                    ? MouseCursor.defer
                    : SystemMouseCursors.click,
                child: Padding(
                  // Indented like the labels beside it, so an empty block
                  // does not start further left than a full one.
                  padding: const EdgeInsets.only(left: _markWidth + _markGap),
                  child: Text(emptyLine, style: theme.textTheme.bodySmall),
                ),
              ),
            ),
          ),
        // Outside the heading's ink on purpose: the body has targets of its own,
        // and a press on one of them must not also open the section behind it.
        if (!folded)
          ..._fitted(fit, switch (body) {
            final body? => held(body),
            null => null,
          }, entries),
      ],
    );
  }

  /// The [body] and the [rows] under the heading, and the [tail] under them:
  /// in a side, in one window as tall as the side gives them ([FitRows]).
  /// Out of a side, as they are.
  List<Widget> _fitted(
    FitSlot? fit,
    Widget? body,
    List<Widget> Function(List<CompactEntry> rows) entries,
  ) {
    final tail = this.tail;
    final rows = entries(this.rows);
    if (fit == null) return [?body, ...rows, ?tail];
    if (body == null && rows.isEmpty) return [?tail];
    if (lazy && body != null && rows.isEmpty) {
      return [FitRows.lazyScope(slot: fit, child: body), ?tail];
    }
    return [
      FitRows(
        key: const ValueKey('block-rows'),
        slot: fit,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [?body, ...rows, ?tail],
        ),
      ),
    ];
  }

  /// A block that folds, drawn as a section of the agents: a ground with
  /// rounded corners, a band across its top with the name on it and the
  /// chevron at the band's right end, and the rows on the ground. The
  /// owner's word of 2026-11-09: «давай блоки сделаем как разделы серого
  /// цвета. убери разделители между ними. значок вынеси вправо». The ⋯ is
  /// not on the band: what it offered stands in the card the heading opens.
  /// In [paint], grey unless the owner chose the block a colour of its own
  /// in that card: see [blockPaint].
  Widget _grounded(
    ThemeData theme,
    BlockFold fold,
    SectionPaint paint,
    double trailingCeiling,
    VoidCallback? open,
    String emptyLine,
    Widget? menu,
    Widget Function(Widget Function(MouseCursor? cursor) heading) carriable,
    Widget Function(Widget child) held,
    FitSlot? fit,
  ) {
    final folded = fold.folded;
    final tint = paint.colour(theme.brightness);
    final named = quieted(
      theme,
      theme.textTheme.bodySmall,
    )?.copyWith(color: paint.words(theme.brightness), fontSize: titleFontSize);
    final ground = Color.lerp(
      theme.colorScheme.surface,
      tintedGround(theme, tint),
      _blockGround,
    )!;
    // The band in a section's colour on either side, over whatever ground:
    // darker on the right for a moment, by the owner's word of 2026-11-09,
    // «заголовки блоков сделай тоже потемнее», and back at «верни цвет
    // заголовков».
    final band = tint.withValues(alpha: _tintBand);
    // The words stand where a row's mark does, as far in as the rows'.
    final inset = _headingSpread;
    final press = open ?? fold.turn;
    Widget heading(MouseCursor? cursor) => InkWell(
      key: const ValueKey('block-heading'),
      onTap: press,
      mouseCursor: cursor,
      child: Container(
        // The band's whole height, so the ink of a press reaches its top
        // edge: a point under it before, the owner's word of 2026-11-09,
        // «почему ripple effect ниже на 1pt верхней кромки блоков?». The
        // words stand where they stood, a point in.
        height: _sectionHeadingHeight + 2,
        padding: EdgeInsets.symmetric(horizontal: inset, vertical: 1),
        child: Row(
          children: [
            // The block's own sign, where a section's folder stands.
            if (fold.sign case final sign?) ...[
              SizedBox(
                width: _markWidth,
                child: AgentMark(
                  sign,
                  key: const ValueKey('block-sign'),
                  color: named?.color,
                  size: _blockSignSize,
                ),
              ),
              const SizedBox(width: _markGap),
            ],
            Expanded(child: _titleWords(named)),
            if (titleAction case final action?)
              _HeadingWords(color: named?.color, child: action),
            // A press of its own, so that it folds where the heading opens a
            // section.
            GestureDetector(
              key: const ValueKey('block-fold'),
              behavior: HitTestBehavior.opaque,
              onTap: fold.turn,
              child: MouseRegion(
                cursor: SystemMouseCursors.click,
                child: BlockFoldMark(
                  folded: folded,
                  color: named?.color,
                  centred: true,
                ),
              ),
            ),
          ],
        ),
      ),
    );
    List<Widget> entries(List<CompactEntry> rows) =>
        _entries(theme, rows, trailingCeiling, open, inset: inset);
    final card = _BlockCardHeading(
      fold: fold,
      onOpen: switch (menu) {
        final BlockMenuButton menu => menu.onOpen,
        _ => null,
      },
      card: (context) => BlockHoverCard(
        title: title,
        items: switch (menu) {
          final BlockMenuButton menu => menu.items(context),
          final menu? => [menu],
          null => const [],
        },
        tint: tint,
        ground: ground,
      ),
      child: carriable(heading),
    );
    return DecoratedBox(
      key: const ValueKey('block-ground'),
      decoration: BoxDecoration(
        color: ground,
        borderRadius: BorderRadius.circular(_sectionRadius),
      ),
      // What stands on the ground keeps to its corners, the ground a row
      // lights under the pointer among it.
      child: ClipRRect(
        borderRadius: BorderRadius.circular(_sectionRadius),
        // The ink of a press, too. A splash is painted on the nearest
        // [Material] above its [InkWell], and that one stood outside the
        // clip, so the ripple of the heading came out square at the
        // corners: the owner's word of 2026-11-09, «при нажатии на
        // заголовок сейчас ripple effect выходит за рамки заголовка (углы
        // становятся квадратными)». One inside the clip takes it.
        child: Material(
          key: const ValueKey('block-ink'),
          type: MaterialType.transparency,
          child: Padding(
            // A point under the last row, as under a section's; a body or the
            // empty line stands as far from the bottom as from the sides.
            padding: EdgeInsets.only(
              bottom: folded
                  ? 0
                  : rows.isEmpty
                  ? inset
                  : 1,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                DecoratedBox(
                  key: const ValueKey('block-band'),
                  decoration: BoxDecoration(color: band),
                  child: card,
                ),
                if (!folded && rows.isEmpty && body == null)
                  held(
                    GestureDetector(
                      key: const ValueKey('block-empty'),
                      behavior: HitTestBehavior.opaque,
                      onTap: onEmptyPress ?? press,
                      child: MouseRegion(
                        cursor: onEmptyPress == null
                            ? MouseCursor.defer
                            : SystemMouseCursors.click,
                        child: Padding(
                          padding: const EdgeInsets.only(top: 3),
                          child: Text(
                            emptyLine,
                            style: theme.textTheme.bodySmall,
                          ),
                        ),
                      ),
                    ),
                  ),
                // Outside the heading's ink: the body has targets of its own.
                if (!folded)
                  ..._fitted(fit, switch (body) {
                    final body? => held(
                      Padding(
                        padding: const EdgeInsets.only(top: 3),
                        child: body,
                      ),
                    ),
                    null => null,
                  }, entries),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// The rows and sections of one list, in order: the block's own, or the ones
  /// standing on a section's ground.
  ///
  /// [inset] is how far in from the sides the contents stand. A row takes it
  /// inside its own ground, so a ground runs the whole width of the list. A
  /// section stands [inset] in, unless [sectionSides] say otherwise: the
  /// block's own sections stand nearer its edge than its rows. See
  /// [sectionReach].
  List<Widget> _entries(
    ThemeData theme,
    List<CompactEntry> entries,
    double trailingCeiling,
    VoidCallback? open, {
    double inset = 0,
    EdgeInsets? sectionSides,
  }) => [
    for (final (index, entry) in entries.indexed)
      ...switch (entry) {
        CompactRow() => [
          if (index > 0 && entries[index - 1] is CompactSection)
            const SizedBox(height: _rowAfterSectionGap),
          if (entry.startsGroup && entry.groupLabel != null)
            _groupLine(
              theme,
              entry.groupLabel!,
              indent: inset + (entry.markColumn ? _markWidth + _markGap : 0),
              endIndent: inset,
            )
          else if (entry.startsGroup && index > 0)
            // `outline`, not `outlineVariant`: a hairline needs more
            // contrast than text to be seen at all, and the variant stands
            // 1.6 from the background in the light theme.
            Divider(
              height: rowGroupGap,
              thickness: 1,
              // From where the names start, not from the edge: a line that
              // ran under the mark column read as a border of the block
              // rather than a break in the list.
              indent: inset + (entry.markColumn ? _markWidth + _markGap : 0),
              endIndent: inset,
              color: theme.colorScheme.outline,
            ),
          if (sectionSides case final sides? when sides != EdgeInsets.zero)
            // A row at the top of a block whose sections stand nearer its
            // edge stands where they stand, and so does the ground of the
            // row the owner works in: run the whole width, it stood out of
            // the line of the held block on the left, the owner's word of
            // 2026-10-22. And without the ink, which only these rows showed:
            // a section's ground hides it from the rows on it, and the owner
            // took the rows better without, «без него вполне нормально».
            // The row's key on what stands among the other rows: a press held
            // while the rows change places stays with its row.
            Padding(
              key: entry.key,
              padding: EdgeInsets.only(left: sides.left, right: sides.right),
              child: _row(
                theme,
                entry,
                trailingCeiling,
                open,
                inset: math.max(0, inset - sides.left),
                insetRight: math.max(0, inset - sides.right),
                inked: false,
                keyed: false,
              ),
            )
          else
            _row(
              theme,
              entry,
              trailingCeiling,
              open,
              inset: inset,
              inked: entry.inked,
            ),
        ],
        CompactSection() => [
          Padding(
            padding: sectionSides ?? EdgeInsets.symmetric(horizontal: inset),
            child: _section(
              theme,
              entry,
              trailingCeiling,
              open,
              first: index == 0,
            ),
          ),
        ],
      },
  ];

  /// A section: its ground, its heading at the top left of it, and
  /// what stands on it.
  Widget _section(
    ThemeData theme,
    CompactSection section,
    double trailingCeiling,
    VoidCallback? open, {
    required bool first,
  }) {
    final words = quieted(theme, theme.textTheme.bodySmall);
    final tint = section.tint;
    final named = switch ((section.colour, tint)) {
      (final colour?, _) => words?.copyWith(color: colour),
      (null, final tint?) => words?.copyWith(color: tint),
      (null, null) => words,
    };
    // A section inside another is a line round what it holds, on a ground
    // of its own: see [_tintOutline] and [tintedGround]. One the owner
    // coloured himself has no line and a band, as one at the top: his word
    // of 2026-10-23, «у разделов с собственным цветом убери контур. контур
    // остаётся только у разделов без своего цвета».
    // The sign and the name, which the heading carried by the mouse shows
    // as well.
    final name = [
      if (section.mark case final mark?) ...[
        SizedBox(width: _markWidth, child: _fadedIf(section.faded, mark)),
        const SizedBox(width: _markGap),
      ],
      Expanded(
        child: _fadedIf(
          section.faded,
          // «+3» stands on the line the name stands on, not in the middle of
          // its height: the owner's word of 2026-10-20, «кол-во прижми
          // к низу».
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Flexible(
                child: Text(
                  section.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: named,
                ),
              ),
              if (section.putAway > 0) ...[
                const SizedBox(width: 3),
                Text(
                  '+${section.putAway}',
                  key: ValueKey('section-put-away-${section.id}'),
                  maxLines: 1,
                  // The quiet grey of the rows it counts, further toward the
                  // section's colour: see [countTint].
                  style: smaller(
                    theme,
                    smaller(
                      theme,
                      quietIn(
                        theme,
                        theme.textTheme.bodySmall,
                        tint,
                        lean: countTint,
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    ];
    // [cursor] is the closed hand while a heading that can be carried is held.
    Widget heading([MouseCursor? cursor]) => InkWell(
      key: ValueKey('section-heading-${section.id}'),
      onTap: section.folds ? section.onTap ?? open : null,
      mouseCursor: cursor,
      child: Container(
        // The band's whole height, as the heading of a block: see
        // [_grounded].
        height: _sectionHeadingHeight + 2,
        padding: const EdgeInsets.symmetric(
          horizontal: _sectionInset,
          vertical: 1,
        ),
        child: Row(
          children: [
            ...name,
            for (final action in section.actions)
              _HeadingWords(color: named?.color, child: action),
            if (section.folds)
              _fadedIf(
                section.faded,
                BlockFoldMark(
                  key: Key('section-mark-${section.id}'),
                  folded: section.folded,
                  color: named?.color,
                  centred: true,
                ),
              ),
          ],
        ),
      ),
    );
    final outlined = section.depth > 0 && !section.byOwner;
    final grounded = DecoratedBox(
      decoration: BoxDecoration(
        color: tintedGround(theme, tint, depth: section.depth),
        border: outlined
            ? Border.all(
                color: tint == null ? panelRule(theme) : tintedOutline(tint),
              )
            : null,
        borderRadius: BorderRadius.circular(_sectionRadius),
      ),
      // What stands on the ground keeps to its rounded corners: the ground
      // of the row he works in and the hatching of a session not Saqlume's,
      // last in a section, poked out of them — the owner's word of
      // 2026-10-21, «углами заходят за границы раздела».
      child: ClipRRect(
        key: ValueKey('section-clip-${section.id}'),
        borderRadius: BorderRadius.circular(_sectionRadius),
        // The ink of a press inside the clip too, as on a block's ground:
        // the owner's word of 2026-11-09, «в разделах Агентов тоже углы
        // квадратные при нажатии».
        child: Material(
          key: ValueKey('section-ink-${section.id}'),
          type: MaterialType.transparency,
          child: Padding(
            // A section of its own last on the ground stands as far from its
            // bottom as from its sides, by the owner's word of 2026-10-13:
            // «можешь только дочерним разделам снизу дать пространство, чтобы
            // расстояние было таким же как с боков». A row keeps one: two until
            // the owner's word of 2026-10-21, «можешь нижнюю границу раздела
            // поднять выше на 1pt?» for one in a line round it, and then «и
            // верхним разделам тоже подними низ на 1pt».
            padding: EdgeInsets.only(
              bottom: section.entries.lastOrNull is CompactSection
                  ? _sectionInset
                  : 1,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // The band runs from edge to edge and up to the top edge, and the
                // heading stands a point under it and a point over its bottom: two
                // under it before, where it stood in a frame, until the owner's
                // word of 2026-10-21, «текст и значок заголовка раздела низко.
                // можешь поднять на 1pt?».
                DecoratedBox(
                  key: ValueKey('section-band-${section.id}'),
                  decoration: BoxDecoration(
                    // Opaque and worked out in OKLCH ([headingBand]),
                    // where it lay over the ground by alpha before.
                    color: outlined || tint == null
                        ? null
                        : headingBand(theme, tint, depth: section.depth),
                    borderRadius: const BorderRadius.vertical(
                      top: Radius.circular(_sectionRadius),
                    ),
                  ),
                  child: _withHeadingHover(
                    section.onHover,
                    switch (section.carry) {
                      null => heading(),
                      final carry => _carriedHeading(
                        theme,
                        section,
                        carry,
                        heading,
                        name,
                      ),
                    },
                  ),
                ),
                ..._entries(
                  theme,
                  section.entries,
                  trailingCeiling,
                  open,
                  inset: _sectionInset,
                ),
              ],
            ),
          ),
        ),
      ),
    );
    // A section at the top of a held block wears the block's frost too: the
    // owner's word of 2026-10-23, «можем мы сосульки повешать на каждый раздел
    // первого уровня?». After the ground, so that it stays the same element
    // whether the frost is there or not.
    final frosted = Builder(
      builder: (context) => Stack(
        clipBehavior: Clip.none,
        fit: StackFit.passthrough,
        children: [
          grounded,
          if (framed && section.depth == 0)
            Positioned.fill(
              key: ValueKey('section-icicles-${section.id}'),
              child: const IgnorePointer(
                child: Icicles(colour: frameColour, bottom: false),
              ),
            ),
        ],
      ),
    );
    // A drop target with nothing to take too, so that a section keeps what
    // it holds when it comes to be carried or stops.
    return _SectionDrop(
      key: ValueKey('section-${section.id}'),
      carry: section.carry,
      id: section.id,
      gap: first ? 0 : _sectionGap,
      child: frosted,
    );
  }

  /// The [heading] of [section], carried up and down by the mouse: what
  /// moves is its [name] on the section's ground, and the heading left
  /// behind fades. A press that does not move still folds the section.
  Widget _carriedHeading(
    ThemeData theme,
    CompactSection section,
    SectionCarry carry,
    Widget Function([MouseCursor? cursor]) heading,
    List<Widget> name,
  ) {
    Widget look({required double elevation}) => Material(
      color: tintedGround(theme, section.tint, depth: section.depth),
      elevation: elevation,
      borderRadius: BorderRadius.circular(_sectionRadius),
      clipBehavior: Clip.antiAlias,
      child: ColoredBox(
        color: switch (section.tint) {
          final tint? => headingBand(theme, tint, depth: section.depth),
          null => Colors.transparent,
        },
        child: Container(
          height: _sectionHeadingHeight + 2,
          padding: const EdgeInsets.symmetric(horizontal: _sectionInset),
          child: Row(children: name),
        ),
      ),
    );
    return _CarriedHeading(
      data: _Carried(section.id, carry.among, placed: look(elevation: 0)),
      heading: heading,
      feedback: Opacity(opacity: carriedAloftFade, child: look(elevation: 2)),
    );
  }

  /// One row of the list, [inset] in from its left and [insetRight] — [inset]
  /// when not given — from its right; [inked] false draws no ink under a
  /// press or the pointer, and [keyed] false leaves the row's key to what
  /// wraps it.
  Widget _row(
    ThemeData theme,
    CompactRow row,
    double trailingCeiling,
    VoidCallback? open, {
    double inset = 0,
    double? insetRight,
    bool inked = true,
    bool keyed = true,
  }) => _carriedIf(
    theme,
    row,
    InkWell(
      key: keyed ? row.key : null,
      // On the row he works in the ink keeps inside its frame: the owner's
      // word of 2026-11-09, «в агентах ripple-effect сейчас выходит за границы
      // выделенного контура».
      customBorder: row.here ? const HereRowInk() : null,
      splashFactory: inked ? null : NoSplash.splashFactory,
      overlayColor: inked
          ? null
          : const WidgetStatePropertyAll(Colors.transparent),
      // The whole row, blank space included, takes the press: a target
      // the width of the text alone would miss half the time. A row
      // with no place of its own opens the section, like the heading.
      onTap: row.onTap ?? open,
      onSecondaryTapUp: row.onSecondaryTap == null
          ? null
          : (details) => row.onSecondaryTap!(details.globalPosition),
      // The whole row answers to the pointer, blank space included: a
      // card that had to be summoned by finding a fourteen-pixel icon is
      // a card nobody reads. The gap below the row is inside the region
      // too: measured without it, the pointer crossing from one row to
      // the next fell through the crack between them, and the card shut
      // and reopened on the way.
      child: _withHover(
        row.onHover,
        // The frame of the row he is working in: see [HereRowGround].
        _onTheGroundOfTheRow(
          here: row.here,
          lit: row.lit,
          foreign: row.foreign,
          theme: theme,
          child: _fadedIf(
            row.faded,
            Padding(
              padding: EdgeInsets.fromLTRB(
                inset,
                0,
                insetRight ?? inset,
                _rowGapBelow,
              ),
              child: Row(
                crossAxisAlignment: row.wraps
                    ? CrossAxisAlignment.start
                    : CrossAxisAlignment.center,
                children: [
                  // Zero wide, as tall as the marks that appear on a row
                  // under the pointer. Without it a row grew by four points
                  // when they came, and the rows below it jumped away from
                  // the pointer heading for them.
                  const SizedBox(width: 0, height: rowActionHeight),
                  // Before the mark, not after it: the step is about the
                  // whole row, and a row that stands under another stands
                  // under it whole.
                  if (row.nesting > 0)
                    SizedBox(width: _nestingStep * row.nesting),
                  if (row.markColumn) ...[
                    SizedBox(
                      width: _markWidth,
                      child: row.markBesideWords && row.mark != null
                          ? SignBeside(
                              style: _bodyOf(theme, row),
                              child: row.mark!,
                            )
                          : row.mark,
                    ),
                    const SizedBox(width: _markGap),
                  ],
                  if (row.secondMark case final second?) ...[
                    // Level with the letters rather than with the line they
                    // stand in: the owner's word of 2026-10-24, «давай оба
                    // значка на 1 pt ниже».
                    SignBeside(
                      style: _bodyOf(theme, row),
                      width: _secondMarkWidth,
                      child: second,
                    ),
                    const SizedBox(width: _markGap),
                  ],
                  Expanded(
                    child: switch (row.hint) {
                      final hint? => Tooltip(
                        message: hint,
                        waitDuration: const Duration(milliseconds: 600),
                        child: _label(theme, row),
                      ),
                      null => _label(theme, row),
                    },
                  ),
                  if (row.trailing case final trailing?) ...[
                    const SizedBox(width: 6),
                    // Sized to what it says, and nothing more. Given a share
                    // of the row instead, it took that share whether or not it
                    // needed it: «4%» sat in the middle of the row with the
                    // rest of it empty, and the process name was cut off to
                    // make space nothing used. A row laid out this way hands
                    // the value what it needs and the name everything else,
                    // which at this width is the only division worth making.
                    // Bounded, not shared: it takes the room it says it
                    // needs, and past the ceiling it gives way rather than
                    // pushing the name off the row. Without the ceiling a
                    // long value and a long name overflowed the row together,
                    // and the panel is as narrow as the owner cares to drag
                    // it.
                    ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: trailingCeiling),
                      child: trailing,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );

  /// The style of the row's words before their colour: a step smaller on
  /// a [CompactRow.small] row.
  static TextStyle? _bodyOf(ThemeData theme, CompactRow row) => row.small
      ? smaller(theme, theme.textTheme.bodySmall)
      : theme.textTheme.bodySmall;

  /// [CompactRow.nameMark] before the row's words, outside the text, so that
  /// what the row says is still its words. In a square as wide as the spark
  /// at the name's size, so that a knot's row and a spark's start their
  /// names at one place, level with the middle of the name's letters
  /// ([SignBeside]): a session's name in [CompactRow.lead] is a step smaller
  /// than the line it stands in, and its capitals lower.
  static Widget _withNameMark(ThemeData theme, CompactRow row, Widget words) {
    final mark = row.nameMark;
    if (mark == null) return words;
    final body = _bodyOf(theme, row);
    final size = row.lead != null && row.leadIsSession
        ? smaller(theme, theme.textTheme.bodySmall)?.fontSize
        : body?.fontSize;
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: row.wraps
          ? CrossAxisAlignment.start
          : CrossAxisAlignment.center,
      children: [
        SignBeside(
          style: body,
          letterSize: size,
          width:
              VendorMark.sideOf(AgentVendor.claude) *
              VendorMark.scaleBeside(size),
          child: mark,
        ),
        const SizedBox(width: 3),
        Flexible(child: words),
      ],
    );
  }

  /// The name, and the sign and the word that go with it when there are any.
  /// The name takes what they leave, so it is the name that ends in an
  /// ellipsis.
  /// The line above a group that has a name: the name in its middle, quiet
  /// and a step smaller, and the hairline of [rowGroupGap] running from it to
  /// both sides at the middle of the letters. The owner's word of 2026-11-09,
  /// «сделай заголовки по центру разделителя».
  Widget _groupLine(
    ThemeData theme,
    String label, {
    required double indent,
    required double endIndent,
  }) {
    // `outline`, as the unnamed line: see there.
    final line = Expanded(
      child: Divider(height: 1, thickness: 1, color: theme.colorScheme.outline),
    );
    return Padding(
      key: ValueKey('group-line-$label'),
      padding: EdgeInsets.fromLTRB(indent, 3, endIndent, 1),
      child: Row(
        spacing: 6,
        children: [
          line,
          Text(
            label,
            style: quietIn(
              theme,
              smaller(theme, theme.textTheme.bodySmall),
              null,
            ),
          ),
          line,
        ],
      ),
    );
  }

  /// [label] in runs, the letters at [at] bold in the primary colour.
  static List<TextSpan> _marked(String label, List<int> at, ThemeData theme) {
    final marked = at.toSet();
    final mark = TextStyle(
      color: theme.colorScheme.primary,
      fontWeight: FontWeight.bold,
    );
    final runs = <TextSpan>[];
    var from = 0;
    for (var i = 1; i <= label.length; i++) {
      if (i < label.length && marked.contains(i) == marked.contains(from)) {
        continue;
      }
      runs.add(
        TextSpan(
          text: label.substring(from, i),
          style: marked.contains(from) ? mark : null,
        ),
      );
      from = i;
    }
    return runs;
  }

  Widget _label(ThemeData theme, CompactRow row) {
    final body = _bodyOf(theme, row);
    final lettered = row.failure
        ? failed(theme, body)
        : row.flagged
        ? body?.copyWith(color: flaggedColour(theme))
        : row.dimmed
        ? quietIn(theme, body, row.tint)
        : loudIn(theme, body, row.tint);
    final coloured = switch (row.labelColour) {
      final colour? => lettered?.copyWith(color: colour),
      null => lettered,
    };
    final style = row.slanted
        ? coloured?.copyWith(fontStyle: FontStyle.italic)
        : coloured;
    if (row.labelField case final field?) return field(style);
    final overflow = row.wraps ? TextOverflow.clip : TextOverflow.ellipsis;
    // A row that quiets quiets all of it: the colour of a process that ended
    // would still call for an eye the row no longer asks for. The colon is the
    // lead's: it ends the session's name, by the owner's word of 2026-10-19,
    // «двоеточие тоже жёлтым» — in the session's colour now that the session
    // has one. A session's name is a step smaller than the label as well.
    final leadStyle = TextStyle(
      color: row.dimmed
          ? null
          : row.leadIsSession
          ? row.leadColour ?? sessionColour(theme)
          : flaggedColour(theme),
      fontSize: row.leadIsSession
          ? smaller(theme, theme.textTheme.bodySmall)?.fontSize
          : null,
    );
    final label = switch (row.lead) {
      final lead? => Text.rich(
        TextSpan(
          children: [
            TextSpan(text: '$lead:', style: leadStyle),
            TextSpan(text: ' ${row.label}'),
          ],
        ),
        style: style,
        overflow: overflow,
      ),
      null when row.loudPart != null => PathCutText(
        row.label,
        loud: row.loudPart!,
        style: style,
        quietStyle: TextStyle(
          color: quietIn(theme, theme.textTheme.bodySmall, row.tint)?.color,
        ),
      ),
      null when row.labelLetters != null => Text.rich(
        TextSpan(children: _marked(row.label, row.labelLetters!, theme)),
        style: style,
        overflow: overflow,
      ),
      null => Text(row.label, style: style, overflow: overflow),
    };
    final tag = row.tag;
    final count = row.count;
    if (tag == null && count == null) return _withNameMark(theme, row, label);
    // A step under the name it stands beside, whichever step the name is
    // drawn at: a word in the name's own colour reads as part of the name.
    final tagStyle = quietIn(
      theme,
      theme.textTheme.bodySmall,
      row.tint,
      further: row.dimmed,
    );
    return _withNameMark(
      theme,
      row,
      Row(
        // On the name's baseline, which a subscript is set from; a tag alone
        // keeps the middle it always stood in.
        crossAxisAlignment: count == null
            ? CrossAxisAlignment.center
            : CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          Flexible(child: label),
          if (count != null) ...[
            const SizedBox(width: 1),
            // In the yellow the panel says «look twice» in: several of one
            // program at once is what the owner wants to see — his word of
            // 2026-11-06, «добавь цвет кол-ва процессов - это должно быть
            // видно». Quiet on a quiet row, as the rest of it.
            Subscript(
              count,
              style: row.dimmed
                  ? tagStyle
                  : theme.textTheme.bodySmall?.copyWith(
                      color: flaggedColour(theme),
                    ),
              beside: style,
            ),
          ],
          if (tag != null) ...[
            const SizedBox(width: 4),
            Text(tag, style: tagStyle, maxLines: 1),
          ],
        ],
      ),
    );
  }
}

/// The ground the console's own strips of the owner's session stand on: the
/// blue of the frame round his row in the panel. The row itself stood on it
/// until the owner's word of 2026-11-09, «активную сессию в панели помечай
/// только синим контуром. убери синий фон»: see [HereRowGround].
///
/// The grey of the scheme's highest step stood here first, and it was the
/// next grey up from the sections' grounds: 1.06 from a section inside
/// another, and the owner's word of 2026-10-13 was «активный (выделенный)
/// агент теперь не видно - серый на сером. предложи другой цвет». Of five
/// grounds on the twenty-seventh sheet he took this one, «ряд - г», over the
/// panel's green; it stands 1.33 or more from every ground in both themes.
///
/// The blue the owner's headings were written in when he chose it, kept as
/// it was when the headings took their section's colour, and given up for
/// the brighter blue of the frame round it.
///
/// Inside a frame of the same blue at full strength ([hereFrame]): with the
/// headings on bands of their section's colour the ground alone was one band
/// more, and of five ways on the sheet of 2026-10-21 the owner took the
/// frame, «делай «в»». When the frame grew brighter, his word was «залей фон
/// цветом рамки», and of a thin layer of it, «фон сейчас не равен цвету
/// рамки»: the ground is the frame's blue itself.
Color hereGround(ThemeData theme) => hereFrame(theme);

/// The line round the row the owner is working in: see [HereRowGround]. Lighter
/// and fuller than the blue the headings were written in: in that blue it
/// still blended, and his word of 2026-10-21 was «сделай рамку ярче».
Color hereFrame(ThemeData theme) => theme.brightness == Brightness.dark
    ? const Color(0xFF5AB4FF)
    : const Color(0xFF0078D7);

/// The ground inside the frame of the row the owner is working in: the
/// frame's blue, faint enough that the row's own colours read on it as on
/// the panel's ground. The full blue went on 2026-11-09, «убери синий фон»,
/// and this came back the same day: «добавь синего фону выделенной сессии».
Color hereTint(ThemeData theme) =>
    hereFrame(theme).withValues(alpha: hereTintStrength);

/// How strong the blue of [hereTint] is.
const hereTintStrength = 0.16;

/// The name on a ground of [hereGround]: the frame's blue taken most of the
/// way to black, by the owner's word of 2026-10-21, «возьми цвет доп текста
/// и сделай его темнее», when the row he worked in stood on that ground.
Color hereName(ThemeData theme) =>
    Color.lerp(hereFrame(theme), const Color(0xFF000000), 0.75)!;

/// How far the frame of the row he is working in stands in from the row's
/// sides, and how round its corners are. The text stays where it stood: the
/// frame is drawn over the row, not around it.
const _hereInset = 2.0;

const _hereRadius = Radius.circular(4);

/// How far the frame of the row he is working in stops short of
/// the row's bottom, which leaves a gap under its text: his word of
/// 2026-10-21, «уменьши выделение снизу на 1pt».
const _hereLift = 1.0;

/// The hatching over the ground of a row of a session not Saqlume's: thin
/// lines across the row at the slant of a slash, in the
/// colour of the text at a tenth of its strength, so that the text over it
/// reads as before: the owner, looking at a sixth, «сделай её потусклее, а то
/// трудно прочитать тест», and at a fourteenth, «сделай штриховку чуть
/// поярче». Lines rather than a colour of their own, so
/// that the row the owner is working in keeps its colour under them, and
/// none of the grounds and marks around has to give one up.
Color foreignHatch(ThemeData theme) =>
    theme.colorScheme.onSurface.withValues(alpha: 0.10);

/// The row in a frame when the owner is working in it; hatched when it is a
/// session not Saqlume's.
///
/// A row the card beside it is about is [lit]: a faint ground laid over the
/// row's own, so that it shows on the row he is working in too, and under the
/// hatching, which stays as it reads.
Widget _onTheGroundOfTheRow({
  required bool here,
  required bool lit,
  required bool foreign,
  required ThemeData theme,
  required Widget child,
}) {
  final hatched = foreign
      ? CustomPaint(
          key: const Key('foreign-ground'),
          painter: _Hatching(foreignHatch(theme)),
          child: child,
        )
      : child;
  final shown = lit
      ? ColoredBox(color: theme.hoverColor, child: hatched)
      : hatched;
  return here ? HereRowGround(frame: hereFrame(theme), child: shown) : shown;
}

/// The frame of the row the owner is working in, drawn over the row rather
/// than around it, so that the text stays where it stood: round the whole
/// row, mark and all, to [_hereInset] short of the row's sides. The owner's
/// word of 2026-10-21, «к тому что есть добавь тонкую 1pt обводку вокруг
/// всего ряда»; and the frame alone, on the panel's own ground, by his word
/// of 2026-11-09: «активную сессию в панели помечай только синим контуром.
/// убери синий фон». The blue ground under the frame went with that, and
/// the dark name and words it took to read on it; a faint one came back
/// under the row the same day ([hereTint]), the row in its own colours.
///
/// A row with no air of its own at its sides, as a tracker's, has the frame
/// [around] it: on its very edges, where its ground lit under the pointer
/// ends — and its outline stood till task 260 — its sign inside. Drawn in from them, the frame ran through the
/// sign: «есть ощущение, что рамка уже, чем надо. значок выходит за границы
/// рамки… и с боков, и снизу» (the owner, task 125). Past them it stood
/// wider than the outline: «почему не можешь сделать рамку выделения
/// и рамку при наведении одного размера?» (the same); and past the bottom
/// the row under it, lit under the pointer, covered its line: «нижняя
/// задача при наведении теперь перекрывает верхнюю».
class HereRowGround extends StatelessWidget {
  const HereRowGround({
    super.key,
    required this.frame,
    required this.child,
    this.around = false,
  });

  final Color frame;
  final Widget child;
  final bool around;

  @override
  Widget build(BuildContext context) {
    final side = around ? 0.0 : _hereInset;
    final bottom = around ? 0.0 : _hereLift;
    return Stack(
      children: [
        // A faint blue under the row, inside the frame ([hereTint]).
        Positioned.fill(
          left: side,
          right: side,
          bottom: bottom,
          child: DecoratedBox(
            key: const Key('here-tint'),
            decoration: BoxDecoration(
              color: frame.withValues(alpha: hereTintStrength),
              borderRadius: const BorderRadius.all(_hereRadius),
            ),
          ),
        ),
        child,
        Positioned.fill(
          left: side,
          right: side,
          bottom: bottom,
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                border: Border.all(color: frame),
                borderRadius: const BorderRadius.all(_hereRadius),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// The shape the ink of a press takes on the row the owner is working in: the
/// inside of [HereRowGround]'s frame, [_hereInset] short of the row's sides,
/// [_hereLift] short of its bottom, with its corners. Square across the whole
/// row, the ink ran past the frame on either side and under it.
class HereRowInk extends ShapeBorder {
  const HereRowInk();

  /// The frame's rectangle in a row's [rect].
  static RRect frame(Rect rect) => RRect.fromRectAndRadius(
    Rect.fromLTRB(
      rect.left + _hereInset,
      rect.top,
      rect.right - _hereInset,
      rect.bottom - _hereLift,
    ),
    _hereRadius,
  );

  @override
  EdgeInsetsGeometry get dimensions => EdgeInsets.zero;

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) =>
      Path()..addRRect(frame(rect));

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) =>
      Path()..addRRect(frame(rect));

  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {}

  @override
  ShapeBorder scale(double t) => this;
}

/// Lines across the box at the slant of a slash, [_gap] apart, short of its
/// bottom by [_parting].
class _Hatching extends CustomPainter {
  const _Hatching(this.colour);

  final Color colour;

  static const _gap = 6.0;

  /// The clean line at the bottom of a hatched row, so that two hatched rows
  /// one under the other read as two. The owner's word of 2026-10-20:
  /// «заштрихованные между собой слипаются - как вариант, не штриховать
  /// полностью, оставить 1p для разделения сессий».
  static const _parting = 1.0;

  @override
  void paint(Canvas canvas, Size size) {
    final line = Paint()
      ..color = colour
      ..strokeWidth = 1.5;
    canvas
      ..save()
      ..clipRect(
        Rect.fromLTWH(0, 0, size.width, math.max(0, size.height - _parting)),
      );
    for (var x = 0.0; x < size.width + size.height; x += _gap) {
      canvas.drawLine(Offset(x, 0), Offset(x - size.height, size.height), line);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_Hatching old) => old.colour != colour;
}

Widget _withHover(
  void Function(bool inside, Rect row)? onHover,
  Widget child,
) => onHover == null ? child : _HoverRow(onHover: onHover, child: child);

/// [child], the widget of [row], dragged out of the block by the pointer
/// when the row carries something ([CompactRow.carries]): its label goes
/// along on a chip, and the row stays where it stands. A press that does
/// not move is the row's own.
Widget _carriedIf(ThemeData theme, CompactRow row, Widget child) {
  final takes = row.takes;
  final taking = takes == null
      ? child
      : DragTarget<Object>(
          onWillAcceptWithDetails: (details) => takes.takes(details.data),
          onAcceptWithDetails: (details) => takes.take(details.data),
          builder: (context, over, _) => DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: over.isEmpty
                ? const BoxDecoration()
                : BoxDecoration(
                    color: theme.colorScheme.primary.withValues(alpha: 0.12),
                    border: Border.all(color: theme.colorScheme.primary),
                    borderRadius: BorderRadius.circular(3),
                  ),
            child: child,
          ),
        );
  final carried = row.carries;
  if (carried == null) return taking;
  return Draggable<Object>(
    data: carried,
    dragAnchorStrategy: pointerDragAnchorStrategy,
    feedback: Transform.translate(
      offset: const Offset(10, 4),
      child: Material(
        elevation: 3,
        borderRadius: BorderRadius.circular(4),
        color: theme.colorScheme.surfaceContainerHighest,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          child: Text(row.label, style: theme.textTheme.bodySmall),
        ),
      ),
    ),
    child: taking,
  );
}

/// A section's heading that says when the pointer is on it, and the bare
/// heading when nobody asks.
/// A heading carried by the mouse, and the pointer over it: the open hand
/// until the button goes down, and the closed hand from then until it comes
/// up, over the carried heading the whole way. The owner's words of
/// 2026-10-23: «при нажатии - становится сжатой рукой и там сохраняется на
/// всё время переноса», and then «верни указатель руки при наведении».
class _CarriedHeading extends StatefulWidget {
  const _CarriedHeading({
    required this.data,
    required this.heading,
    required this.feedback,
  });

  final _Carried data;

  /// The heading under the pointer [cursor] gives it.
  final Widget Function([MouseCursor? cursor]) heading;

  /// What is carried, as wide as the heading.
  final Widget feedback;

  @override
  State<_CarriedHeading> createState() => _CarriedHeadingState();
}

class _CarriedHeadingState extends State<_CarriedHeading> {
  bool _held = false;

  void _hold(bool held) {
    if (held != _held) setState(() => _held = held);
  }

  @override
  Widget build(BuildContext context) {
    final heading = widget.heading(
      _held ? SystemMouseCursors.grabbing : SystemMouseCursors.grab,
    );
    // The button is followed by the pointer's own events, which come here
    // wherever the pointer goes once it went down on the heading.
    return Listener(
      onPointerDown: (event) {
        _hold(event.buttons & kPrimaryButton != 0);
      },
      onPointerUp: (_) => _hold(false),
      onPointerCancel: (_) => _hold(false),
      child: LayoutBuilder(
        builder: (context, box) => Draggable<_Carried>(
          data: widget.data,
          axis: Axis.vertical,
          affinity: Axis.vertical,
          // The carried heading is under the pointer the whole way and says
          // what it is over, passing everything else on to what is below it:
          // the sections it may be dropped on.
          ignoringFeedbackPointer: false,
          feedback: MouseRegion(
            cursor: SystemMouseCursors.grabbing,
            opaque: false,
            hitTestBehavior: HitTestBehavior.translucent,
            child: IgnorePointer(
              child: SizedBox(width: box.maxWidth, child: widget.feedback),
            ),
          ),
          childWhenDragging: Opacity(opacity: carriedFade, child: heading),
          child: heading,
        ),
      ),
    );
  }
}

/// A section that takes a heading of its run carried onto it, and shows where
/// it would go: a copy of the carried heading opens room over the section
/// while the carried heading's middle is over the section's upper half, and
/// under it over the lower half, so that it stands where it would go, out from
/// under the pointer: the owner's word of 2026-11-01, «перенос разделов
/// агентов по образцу ToDo - без зеленой полосы». The halves are the
/// section's own, without the copy, or the copy would move them; and a drop
/// that leaves the section where it stands shows no copy ([SectionCarry.fits]).
///
/// The [gap] over the section is its own, and the copy keeps one to the
/// section too. One that takes nothing passes the carried heading on to the
/// section around it, which may take it.
class _SectionDrop extends StatefulWidget {
  const _SectionDrop({
    super.key,
    required this.carry,
    required this.id,
    required this.gap,
    required this.child,
  });

  final SectionCarry? carry;
  final String id;
  final double gap;
  final Widget child;

  @override
  State<_SectionDrop> createState() => _SectionDropState();
}

class _SectionDropState extends State<_SectionDrop> {
  /// Where the carried heading would go, while one is over the section.
  bool? _before;

  /// The section itself, without the copy beside it.
  final _section = GlobalKey();

  bool _takes(_Carried carried) =>
      widget.carry != null &&
      carried.among == widget.carry!.among &&
      carried.id != widget.id;

  void _aim(Offset feedback) {
    final box = _section.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    // The carried heading's middle: the heading is carried by a point on it,
    // and that point is the target's to know, not where its feedback starts.
    final middle = box.globalToLocal(feedback).dy + _sectionHeadingHeight / 2;
    final before = middle < box.size.height / 2;
    if (before != _before) setState(() => _before = before);
  }

  @override
  Widget build(BuildContext context) => DragTarget<_Carried>(
    onWillAcceptWithDetails: (details) => _takes(details.data),
    onMove: (details) {
      if (_takes(details.data)) _aim(details.offset);
    },
    onLeave: (_) => setState(() => _before = null),
    onAcceptWithDetails: (details) {
      final before = _before ?? true;
      setState(() => _before = null);
      widget.carry!.onDrop(details.data.id, before: before);
    },
    builder: (context, candidates, _) {
      final carried = candidates.firstOrNull;
      final aimed = carried == null ? null : _before;
      final before = switch (aimed) {
        final before?
            when widget.carry?.fits?.call(carried!.id, before: before) ??
                true =>
          before,
        _ => null,
      };
      Widget copy() => IgnorePointer(
        key: ValueKey('section-drop-${widget.id}'),
        child: carried!.placed,
      );
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (before == true)
            Padding(
              padding: EdgeInsets.only(top: widget.gap),
              child: copy(),
            ),
          // Keyed, so that the copy opening over it leaves it its element.
          Padding(
            key: const ValueKey('section-body'),
            padding: EdgeInsets.only(
              top: before == true ? _sectionGap : widget.gap,
            ),
            child: KeyedSubtree(key: _section, child: widget.child),
          ),
          if (before == false)
            Padding(
              padding: const EdgeInsets.only(top: _sectionGap),
              child: copy(),
            ),
        ],
      );
    },
  );
}

Widget _withHeadingHover(
  void Function(bool inside, Rect heading)? onHover,
  Widget child,
) => onHover == null ? child : _HoverRow(onHover: onHover, child: child);

/// A row that says where it stands when the pointer arrives.
///
/// A widget rather than a bare [MouseRegion] for the sake of the context: the
/// card is placed against the row, and only the row's own element can measure
/// the row. The block was asked before, and a block knows the box of all its
/// rows at once, which is the one thing that box cannot tell apart.
/// The heading of a block that folds, which opens the block's card while the
/// pointer is on it: see [BlockFold.onHover].
///
/// A state of its own so that the card it hands the side reads the block as
/// it was last drawn — the length of the processes' list just picked ticked
/// in it — rather than as it was when the pointer came.
class _BlockCardHeading extends StatefulWidget {
  const _BlockCardHeading({
    required this.fold,
    required this.card,
    this.onOpen,
    required this.child,
  });

  final BlockFold fold;
  final WidgetBuilder card;

  /// Told as the card opens, before it is drawn: what an item offers may
  /// read the disk. See [BlockMenuButton.onOpen].
  final VoidCallback? onOpen;
  final Widget child;

  @override
  State<_BlockCardHeading> createState() => _BlockCardHeadingState();
}

class _BlockCardHeadingState extends State<_BlockCardHeading> {
  @override
  void didUpdateWidget(_BlockCardHeading old) {
    super.didUpdateWidget(old);
    if (widget.fold.cardOpen) widget.fold.onCardChanged?.call();
  }

  @override
  Widget build(BuildContext context) => switch (widget.fold.onHover) {
    null => widget.child,
    final onHover => _HoverRow(
      onHover: (inside, heading) {
        if (inside) widget.onOpen?.call();
        onHover(
          inside,
          heading,
          inside ? (context) => widget.card(context) : null,
        );
      },
      child: widget.child,
    ),
  };
}

class _HoverRow extends StatelessWidget {
  const _HoverRow({required this.onHover, required this.child});

  final void Function(bool inside, Rect row) onHover;
  final Widget child;

  @override
  Widget build(BuildContext context) => MouseRegion(
    onEnter: (_) => onHover(true, hoverBounds(context)),
    onExit: (_) => onHover(false, hoverBounds(context)),
    child: child,
  );
}

/// Where the row [context] stands for is on screen, so the card can be put
/// beside it: a block that lays its rows out itself reports its rows with it,
/// as [CompactRow] does.
Rect hoverBounds(BuildContext context) {
  final box = context.findRenderObject();
  if (box is! RenderBox || !box.hasSize) return Rect.zero;
  return box.localToGlobal(Offset.zero) & box.size;
}

/// A count set low and small beside the name it counts, `node ×3`.
///
/// Three quarters of the name's size, its baseline a fifth of the name's size
/// under the name's: what a subscript is in print. Moved by painting rather
/// than by layout, so the row keeps the height of its name and every row of
/// a block keeps one height.
class Subscript extends StatelessWidget {
  const Subscript(this.text, {super.key, this.style, this.beside});

  final String text;

  /// The colour and weight the count is said in, at any size.
  final TextStyle? style;

  /// The name the count stands beside: its size is what the count is a part
  /// of. The ambient text size when absent.
  final TextStyle? beside;

  /// How small a subscript is against its name.
  static const scale = 0.75;

  /// How far under the name's baseline its own stands, against the name's
  /// size.
  static const drop = 0.2;

  @override
  Widget build(BuildContext context) {
    final size =
        beside?.fontSize ?? DefaultTextStyle.of(context).style.fontSize ?? 13;
    return Transform.translate(
      offset: Offset(0, size * drop),
      child: Text(
        text,
        style: (style ?? const TextStyle()).copyWith(fontSize: size * scale),
        maxLines: 1,
      ),
    );
  }
}
