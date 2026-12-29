import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../console/console_palette.dart' show panelGround;
import '../l10n/app_localizations.dart';
import '../panel/blocks/agents_block.dart' show markCalling, markMoving;
import '../shared/app_buttons.dart' show PlainPress;
import 'tracker_found.dart';
import 'tracker_model.dart';
import 'tracker_row_parts.dart' show trackerQuiet;

// The status of a tracker's task or epic as a pill: the status in words on a
// tint of its colour, and the layout that gives room to the pill on the first
// line of a title only, the rest of the title wrapping under it at the full
// width.

/// How an epic stands: [closed] once its header says so, [working] while a
/// session leads it, [open] otherwise. An epic has no status of its own,
/// nor does a release, which stands as an epic does and wears its pill.
enum TrackerEpicState { open, working, closed }

/// Whether [release] has a name of its own ([trackerReleaseName]): not the
/// title the helper gives one with none, after its folder.
bool trackerReleaseTitled(TrackerItem release) {
  final title = release.title.trim();
  return title.isNotEmpty &&
      !(title == 'release' && release.folder == '${release.number}-release');
}

/// The name of [release]: its title, its version once the lead set one;
/// before it has one, «Next release» while it is the next one and «Release
/// 9», by its number, once its lead started it. A release with no title in
/// its header is titled by the helper after its folder, `<number>-release`,
/// as the next one is made (`TrackerScan.slugTitle`), and that title is no
/// name.
String trackerReleaseName(AppLocalizations words, TrackerItem release) {
  if (trackerReleaseTitled(release)) return release.title;
  return release.next
      ? words.trackerReleaseNext
      : words.trackerReleaseUntitled(release.number);
}

/// The state of [epic]: closed beats led, led beats open.
TrackerEpicState trackerEpicState(TrackerItem epic) {
  if (epic.closed != null) return TrackerEpicState.closed;
  if (epic.session != null) return TrackerEpicState.working;
  return TrackerEpicState.open;
}

/// The colour of the word of [status]: open is outlined in the quiet colour,
/// deferred is a tint of it without the contour, waiting a tint with it
/// (task 135), working and done are green,
/// a task waiting to be shown calls, a returned one is red. Done and dropped
/// are dimmed by the pill itself ([TrackerPill.dim]). The grey ones lean to
/// the colour [tint] of the plate they stand on ([trackerQuietState]).
Color trackerStatusColour(
  ThemeData theme,
  TrackerStatus status, {
  Color? tint,
}) => switch (status) {
  TrackerStatus.open ||
  TrackerStatus.deferred ||
  TrackerStatus.waiting ||
  TrackerStatus.dropped => trackerQuietState(theme, tint),
  TrackerStatus.working || TrackerStatus.done => markMoving(theme.brightness),
  TrackerStatus.review => markCalling(theme.brightness),
  TrackerStatus.returned => theme.colorScheme.error,
};

/// The colour of the word of an epic in [state]: the colours of a task that is
/// open, in work, and done.
Color trackerEpicColour(
  ThemeData theme,
  TrackerEpicState state, {
  Color? tint,
}) => trackerStatusColour(theme, switch (state) {
  TrackerEpicState.open => TrackerStatus.open,
  TrackerEpicState.working => TrackerStatus.working,
  TrackerEpicState.closed => TrackerStatus.done,
}, tint: tint);

/// The colour of a grey state — open, deferred, waiting, dropped — on a
/// plate in [tint]: the plate's quiet colour ([trackerQuiet]) from
/// `onSurfaceVariant`, which keeps its small words readable on the fill;
/// `onSurfaceVariant` itself off a plate (task 265).
Color trackerQuietState(ThemeData theme, Color? tint) => tint == null
    ? theme.colorScheme.onSurfaceVariant
    : trackerQuiet(theme, tint, from: theme.colorScheme.onSurfaceVariant);

/// Whether [status] closes a task: done or dropped. A closed task is dimmed,
/// not struck out (owner, 2026-11-30).
bool trackerStatusClosed(TrackerStatus? status) =>
    status == TrackerStatus.done || status == TrackerStatus.dropped;

/// The words of [status] on its pill, in capitals, in the app's language;
/// «accepted» on review once the owner accepted the last stage while its
/// holder lives ([TrackerPill.status]).
///
/// A waiting task's pill names what it waits on, «WAITS #10, #12» ([waits],
/// task 135); past three of them, how many more: «WAITS #1, #2, #3 +17», so
/// the pill keeps its place before the stage in a narrow card (the codex
/// review of task 135, finding M3). Its card and tab name them all.
String trackerPillWords(
  AppLocalizations words,
  TrackerStatus status, {
  bool accepted = false,
  List<int> waits = const [],
}) => _acceptedOn(status, accepted)
    ? words.trackerAcceptedPill
    : status == TrackerStatus.waiting && waits.isNotEmpty
    ? words.trackerWaitsPill(
        waits.length > _waitsShown
            ? '${trackerTaskNumbers(waits.take(_waitsShown).toList())} '
                  '+${waits.length - _waitsShown}'
            : trackerTaskNumbers(waits),
      )
    : words.trackerStatusPill(status.name);

/// How many of a waiting task's numbers its pill names.
const _waitsShown = 3;

/// Whether a task on [status] says it is [accepted]: only on review.
bool _acceptedOn(TrackerStatus status, bool accepted) =>
    accepted && status == TrackerStatus.review;

/// The words of an epic's [state] on its pill, in capitals.
String trackerEpicPillWords(AppLocalizations words, TrackerEpicState state) =>
    words.trackerEpicPill(state.name);

/// The pill's type: 9 pt, so that the word stays below the title's own.
const trackerPillStyle = TextStyle(
  fontSize: 9,
  height: 1.2,
  fontWeight: FontWeight.w600,
  letterSpacing: 0.4,
);

// The pill's alphas, from the mock the owner approved (2026-11-30): the tint
// of a pill, of a dimmed one, the word of a dimmed one, the contour.
const _tint = 0.18;
const _dimTint = 0.10;
const _dimWord = 0.6;
const _outline = 0.45;

const _pillPadding = EdgeInsets.fromLTRB(4, 1.5, 4, 1);

/// Whether [epic] waits for the owner at a gate of its workflow: it stands
/// at one ([TrackerItem.atGate]) and is not closed. A stage the file made
/// no gate after the epic was handed in there still holds the wait: its
/// lead waits for the owner's word (owner, 2026-12-03).
bool trackerEpicWaits(TrackerItem epic) =>
    epic.atGate != null && epic.closed == null;

/// The words of [epic]'s pill: «waits for you» while it waits at a gate
/// ([trackerEpicWaits]), otherwise its state's.
String trackerEpicPillText(AppLocalizations words, TrackerItem epic) =>
    trackerEpicWaits(epic)
    ? words.trackerEpicWaitsPill
    : trackerEpicPillWords(words, trackerEpicState(epic));

/// The words on a pill of [fill] drawn on a plate ([TrackerPill.onPlate]):
/// of the theme's two inks, its text and the panel's ground, the one
/// further from [fill], by the contrast of WCAG; the dark one in either
/// theme on the colours of the states.
Color trackerPillInk(ThemeData theme, Color fill) {
  final ink = theme.colorScheme.onSurface;
  final ground = panelGround(theme.brightness);
  return trackerContrast(ink, fill) >= trackerContrast(ground, fill)
      ? ink
      : ground;
}

/// The contrast of WCAG between [one] and [other], from 1 to 21.
double trackerContrast(Color one, Color other) {
  final a = one.computeLuminance();
  final b = other.computeLuminance();
  return (math.max(a, b) + 0.05) / (math.min(a, b) + 0.05);
}

/// [words] on a tint (18 %) of [colour]; [outlined] draws the contour instead
/// of the tint (an open task), or beside it with [tinted], [dim] softens a closed one: closed items are not
/// struck out, they are dimmed (owner, 2026-11-30). A [stage] follows the
/// words after a dot, `IN PROGRESS · Build`, and is the first to be cut
/// when the pill is given less room than it asks.
///
/// [onPlate] draws it on a coloured plate, as the Conversation's header
/// stands its tasks (task 237): solid in [colour], its words in
/// [trackerPillInk], whatever the state. The tint was lost on a plate of
/// the same lightness: «плашки "В работе" и "Ждёт тебя" плохо видно» (the
/// owner, 2026-12-09 22:03); of the four ways the sixth mock drew, the
/// owner took the solid one, «#237 А, проект принимаю» (22:25). The rows of
/// the panel and their cards draw it so too, whatever they stand on:
/// «сделать плашки "В РАБОТЕ" и другие таким же, как во вкладке задачи»
/// (the owner's task 499); a periodic task's pill and that of what waits
/// for a decision too, in the panel and in the tab.
class TrackerPill extends StatelessWidget {
  const TrackerPill({
    super.key,
    required this.words,
    required this.colour,
    this.outlined = false,
    this.tinted = false,
    this.dim = false,
    this.stage,
    this.onPlate = false,
    this.flush = false,
  });

  /// The pill of a task's [status], as its row and its card draw it: its
  /// words in [text], its colour, outlined while open, dimmed once closed
  /// ([trackerStatusClosed]), with its [stage] after them. A task on review
  /// the owner accepted on its last stage while its holder lives
  /// ([accepted], `trackerAcceptedLast`) waits for its session, not for
  /// the owner: «accepted», in the colour of work, not in the calling one.
  /// On a plate or a section in [tint], a grey state leans to it
  /// ([trackerQuietState], task 265).
  TrackerPill.status(
    ThemeData theme,
    AppLocalizations text,
    TrackerStatus status, {
    super.key,
    this.stage,
    bool accepted = false,
    List<int> waits = const [],
    this.onPlate = false,
    this.flush = false,
    Color? tint,
  }) : words = trackerPillWords(text, status, accepted: accepted, waits: waits),
       colour = _acceptedOn(status, accepted)
           ? markMoving(theme.brightness)
           : trackerStatusColour(theme, status, tint: tint),
       outlined =
           status == TrackerStatus.open || status == TrackerStatus.waiting,
       tinted = status == TrackerStatus.waiting,
       dim = trackerStatusClosed(status);

  /// The pill of [epic], as its heading and its card draw it: «waits for
  /// you» in the colour of a task waiting to be shown while it waits at a
  /// gate ([trackerEpicWaits]), otherwise its state's words and colour,
  /// outlined while open, dimmed once closed; with its [stage] after them.
  /// An open one leans to [tint] as [TrackerPill.status] does.
  TrackerPill.epic(
    ThemeData theme,
    AppLocalizations text,
    TrackerItem epic, {
    super.key,
    this.stage,
    this.onPlate = false,
    this.flush = false,
    Color? tint,
  }) : words = trackerEpicPillText(text, epic),
       colour = trackerEpicWaits(epic)
           ? markCalling(theme.brightness)
           : trackerEpicColour(theme, trackerEpicState(epic), tint: tint),
       outlined =
           !trackerEpicWaits(epic) &&
           trackerEpicState(epic) == TrackerEpicState.open,
       tinted = false,
       dim = trackerEpicState(epic) == TrackerEpicState.closed;

  final String words;
  final Color colour;
  final bool outlined;

  /// With [outlined], the tint too: a waiting task, told from an open one
  /// by the tint and from a deferred one by the contour (task 135).
  final bool tinted;
  final bool dim;

  /// The name of the stage the item stands at; none, the words alone.
  final String? stage;

  /// Whether it is solid, as on a coloured plate, in a row of the panel
  /// and on its card ([TrackerPill]); a tint of its colour without it.
  final bool onPlate;

  /// Whether it stands where a task's stage now stands on its plate in a
  /// line (`HeldLinePlate`): solid as on a plate, square, as high as the
  /// line and flush with it, with the room round its words the stage has:
  /// «вид открытых задач (#263, #264) сделай как работающие, т.е. без
  /// отступа между контуром и состоянием» (the owner, 2026-12-11 13:32,
  /// task 261).
  final bool flush;

  @override
  Widget build(BuildContext context) {
    if (flush) {
      // As wide as its words, as high as the line.
      return Container(
        color: colour,
        padding: const EdgeInsets.fromLTRB(6, 2, 7, 2),
        child: Align(
          widthFactor: 1,
          child: Text(
            words,
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.ellipsis,
            style: trackerPillStyle.copyWith(
              color: trackerPillInk(Theme.of(context), colour),
            ),
          ),
        ),
      );
    }
    final style = trackerPillStyle.copyWith(
      color: onPlate
          ? trackerPillInk(Theme.of(context), colour)
          : dim
          ? colour.withValues(alpha: _dimWord)
          : colour,
    );
    final said = Text(words, maxLines: 1, softWrap: false, style: style);
    final stage = this.stage;
    return Container(
      padding: _pillPadding,
      decoration: BoxDecoration(
        color: onPlate
            ? colour
            : outlined && !tinted
            ? null
            : colour.withValues(alpha: dim ? _dimTint : _tint),
        // The same border on a plate, unseen: the pill as wide as on the
        // panel ([trackerPillWidth]).
        border: Border.all(
          color: outlined && !onPlate
              ? colour.withValues(alpha: _outline)
              : const Color(0x00000000),
        ),
        borderRadius: BorderRadius.circular(3),
      ),
      child: stage == null
          ? said
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                said,
                Flexible(
                  child: Text(
                    ' · $stage',
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                    style: style,
                  ),
                ),
              ],
            ),
    );
  }
}

/// How wide a [TrackerPill] of [words] and [stage] is, set in the type it
/// will be drawn in.
double trackerPillWidth(BuildContext context, String words, {String? stage}) {
  double measure(String text) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: DefaultTextStyle.of(context).style.merge(trackerPillStyle),
      ),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    final width = painter.width;
    painter.dispose();
    return width;
  }

  // The words and the stage are two texts, each measured as it is drawn;
  // the pill's padding and the two sides of its border.
  return measure(words) +
      (stage == null ? 0 : measure(' · $stage')) +
      _pillPadding.horizontal +
      2;
}

/// The pill of what waits for the owner's decision on an item, «TO DECIDE ·
/// 2» (tasks 167 and 267), calling the owner as a task on review does:
/// [count] of its findings, its sessions' questions and, beside them, the
/// acceptance of its stage ([trackerToDecide]). Nothing with none.
class TrackerOffersPill extends StatelessWidget {
  const TrackerOffersPill({super.key, required this.count, this.onPressed});

  final int count;

  /// Takes the owner to the first open question or finding in the item's
  /// feed, where it is decided: «кнопки нашёл, но найти их самостоятельно не просто»
  /// (the owner, 2026-12-07, task 167).
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    if (count == 0) return const SizedBox.shrink();
    final pill = TrackerPill(
      words: AppLocalizations.of(context)!.trackerOffersPill(count),
      colour: markCalling(Theme.of(context).brightness),
      onPlate: true,
    );
    final pressed = onPressed;
    if (pressed == null) return pill;
    return Tooltip(
      message: AppLocalizations.of(context)!.trackerOffersPillTip,
      child: PlainPress(act: null, onPressed: pressed, child: pill),
    );
  }
}

/// The title [text] with [beside] ([besideWidth] wide) on its first line, the
/// rest of the title under both at the full width. A word that does not fit
/// beside [beside] goes whole to the second line, and the first line is empty.
/// With [besideAtLeast], the width [beside] cannot do without, [beside]
/// takes no more than half the line beyond it: a pill's stage is cut
/// before the title is pushed out.
class TrackerFirstLineBeside extends StatelessWidget {
  const TrackerFirstLineBeside({
    super.key,
    required this.text,
    required this.style,
    required this.beside,
    required this.besideWidth,
    this.besideAtLeast,
  });

  final String text;
  final TextStyle? style;
  final Widget beside;
  final double besideWidth;
  final double? besideAtLeast;

  static const _gap = 6.0;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final atLeast = besideAtLeast;
      final besideWidth = atLeast == null
          ? this.besideWidth
          : math.min(
              this.besideWidth,
              math.max(atLeast, constraints.maxWidth / 2),
            );
      final room = constraints.maxWidth - besideWidth - _gap;
      final (:first, :rest) = _split(context, text, style, room);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: first),
              const SizedBox(width: _gap),
              // An explicit width, not Flexible: next to the Expanded it would
              // split the row evenly. A beside wider than the line is cut to
              // it, and the title goes whole under it.
              SizedBox(
                width: math.min(
                  besideWidth,
                  math.max(0, constraints.maxWidth - _gap),
                ),
                child: Padding(
                  padding: const EdgeInsets.only(top: 1),
                  child: beside,
                ),
              ),
            ],
          ),
          ?rest,
        ],
      );
    },
  );
}

/// A row's title [text] in [style] with no pill beside it: after the
/// number of the row it stands in ([TrackerLead]), its lines under the
/// number, as [TrackerFirstLineBeside] lays them.
class TrackerLeadTitle extends StatelessWidget {
  const TrackerLeadTitle({super.key, required this.text, required this.style});

  final String text;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final (:first, :rest) = _split(
        context,
        text,
        style,
        constraints.maxWidth,
      );
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [first, ?rest],
      );
    },
  );
}

/// The number of the row a title stands in, `#12 ` in its [style] keyed
/// [key]: [TrackerNumbered] hands it down, and the title's first line
/// ([TrackerFirstLineBeside], [TrackerLeadTitle]) starts with it, the lines
/// after it under it: «номер задачи пусть становится часть названия. т.е.
/// вторая строка начинается под номером» (the owner, task 245).
class TrackerLead extends InheritedWidget {
  const TrackerLead({
    super.key,
    required this.number,
    required this.style,
    required super.child,
  });

  final int number;
  final TextStyle? style;

  String get text => '#$number ';

  static TrackerLead? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<TrackerLead>();

  @override
  bool updateShouldNotify(TrackerLead old) =>
      old.number != number || old.style != style;
}

/// The first line of [text] in [style] that fits [room] after the row's
/// number ([TrackerLead]), as a widget: the number, then the words; and the
/// words left for the lines under it, none when all fit. What the search of
/// the block found in the number and the words is lit in both
/// ([TrackerFound]). The painter breaks a word longer than
/// the line in the middle; the word goes whole to the next line instead.
/// The number is never broken: one wider than [room] stands alone.
({Widget first, Widget? rest}) _split(
  BuildContext context,
  String text,
  TextStyle? style,
  double room,
) {
  final lead = TrackerLead.maybeOf(context);
  final base = DefaultTextStyle.of(context).style;
  final leading = lead?.text ?? '';
  final painter = TextPainter(
    text: TextSpan(
      children: [
        if (lead != null)
          TextSpan(text: leading, style: base.merge(lead.style)),
        TextSpan(text: text, style: base.merge(style)),
      ],
    ),
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
  )..layout(maxWidth: math.max(0, room));
  // An empty title has no line to measure.
  var end = text.isEmpty
      ? 0
      : math.max(
          0,
          painter.getLineBoundary(const TextPosition(offset: 0)).end -
              leading.length,
        );
  painter.dispose();
  if (end < text.length &&
      text[end] != ' ' &&
      end > 0 &&
      text[end - 1] != ' ') {
    final space = text.lastIndexOf(' ', end - 1);
    end = space < 0 ? 0 : space;
  }
  final search = TrackerFound.of(context);
  final found = search.inTitle(text);
  final brightness = Theme.of(context).brightness;
  final fits = text.substring(0, end).trimRight();
  final words = trackerFoundText(
    fits,
    trackerFoundWithin(found, 0, fits.length),
    brightness: brightness,
    style: style,
    maxLines: 1,
  );
  final left = text.substring(end).trimLeft();
  final rest = left.trim().isEmpty
      ? null
      : trackerFoundText(
          left,
          trackerFoundWithin(found, text.length - left.length, text.length),
          brightness: brightness,
          style: style,
          // A command in it whole where it wraps (the owner's task 257).
          whole: true,
        );
  if (lead == null) return (first: words, rest: rest);
  final lit = search.isNumber(lead.number);
  return (
    first: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        trackerFoundText(
          leading,
          [if (lit) (start: 0, end: leading.trimRight().length)],
          brightness: brightness,
          key: ValueKey('tracker-number-${lead.number}'),
          maxLines: 1,
          softWrap: false,
          // Its quiet words are lost on the ground of what was found.
          style: lit ? lead.style?.copyWith(color: style?.color) : lead.style,
        ),
        Expanded(child: words),
      ],
    ),
    rest: rest,
  );
}
