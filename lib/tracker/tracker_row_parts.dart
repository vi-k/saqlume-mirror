import 'dart:async' show unawaited;
import 'dart:convert' show utf8;
import 'dart:io' show File;
import 'dart:math';

import 'package:flutter_svg/flutter_svg.dart' show SvgLoader, SvgPicture;
import 'package:material_ui/material_ui.dart';

import '../app/action_log.dart';
import '../app/app_dialog.dart';
import '../core/model/agent_session.dart' show AgentVendor;
import '../l10n/app_localizations.dart';
import '../panel/block_menu.dart'
    show panelMenuDivider, panelMenuItemStyle, panelMenuStyle;
import '../panel/blocks/agent_marks.dart';
import '../panel/blocks/agents_block.dart' show markMoving;
import '../panel/blocks/section_colours.dart';
import '../panel/blocks/session_sections.dart' show sessionNameColour;
import '../panel/blocks/vendor_mark.dart';
import '../panel/compact_block.dart';
import '../panel/hover_card.dart'
    show SessionName, linkCursor, programMarkColour;
import '../shared/button_shape.dart' show smallButtonCorners;
import '../shared/row_parts.dart';
import '../shared/sign_beside.dart';
import '../shared/whole_commands.dart' show wholeCommands;
import '../shared/window_measure.dart';
import 'tracker_bar.dart';
import 'tracker_feed.dart' show TrackerActionWord;
import 'tracker_model.dart';
import 'tracker_pill.dart';
import 'tracker_type_dialog.dart'
    show TrackerTypeAccess, showTrackerTypeLookDialog;

// The parts of a tracker's rows ([TrackerRows]) that hold no state of the
// rows: the order of a list, the marks and colours, a field for words to
// come, and the dialogs.

/// The tasks in [epic]'s folder, or the loose ones. By the folder, not the
/// number: two epic folders may carry one number, and each holds its own.
List<TrackerItem> trackerTasksIn(TrackerList list, TrackerItem? epic) =>
    epic == null
    ? list.tasksOf(null)
    : [
        for (final item in list.items)
          if (!item.isEpic && item.folder.startsWith('${epic.folder}/')) item,
      ];

/// The epic whose folder holds [item]; none for a loose one.
TrackerItem? trackerEpicOf(TrackerList list, TrackerItem item) {
  final slash = item.folder.lastIndexOf('/');
  if (slash < 0) return null;
  final parent = item.folder.substring(0, slash);
  return list.items
      .where((epic) => epic.isEpic && epic.folder == parent)
      .firstOrNull;
}

bool trackerIsClosed(TrackerItem item) => trackerStatusClosed(item.status);

/// The signs of the app's set a type of task may wear (task 424), by the
/// word its file names one with (`sign: comment`): the signs no state of a
/// session, no epic and no periodic task wears. A table of its own, as the
/// helper's `TrackerTypeSigns`, not the names of [AgentSign]: a sign renamed
/// in the code must not break a user's file. A new sign of the set comes
/// with a new build of saqlume.
const trackerTypeSigns = <String, AgentSign>{
  'sparkles': AgentSign.sparkles,
  'bug': AgentSign.bug,
  'debt': AgentSign.debt,
  'comment': AgentSign.comment,
  'pencil': AgentSign.pencil,
  'magnifier': AgentSign.magnifier,
  'chart': AgentSign.chart,
  'code': AgentSign.code,
  'checklist': AgentSign.checklist,
  'globe': AgentSign.globe,
  'phone': AgentSign.phone,
  'person': AgentSign.person,
  'gauge': AgentSign.gauge,
  'chip': AgentSign.chip,
  'tree': AgentSign.tree,
  'branch': AgentSign.branch,
  'link': AgentSign.link,
  'tag': AgentSign.tag,
  'pin': AgentSign.pin,
  'eye': AgentSign.eye,
  'memory': AgentSign.memory,
  'clock': AgentSign.clock,
  'sliders': AgentSign.sliders,
};

/// How a type of task is drawn (task 424): its [sign] of the app's set, or
/// its own picture ([icon]), in its [hue]; [missing] for a key the project
/// has no type of — a task of a type gone from its list and its files, or
/// of one its list names and no file gives ([TrackerTypeInfo.missing]), an
/// archived row of a key the project no longer knows —, which wears the
/// warning sign in the quiet colour ([trackerTypeMissingColour]).
final class TrackerTypeLook {
  const TrackerTypeLook({
    required this.sign,
    required this.hue,
    this.icon,
    this.missing = false,
  });

  /// The sign of the set; the swatch, a solid circle in the type's colour,
  /// for a type that names none, one of no sign this build has, or a
  /// picture that did not pass. A picture that does not read is the swatch
  /// too ([TrackerTypeGlyph]).
  final AgentSign sign;
  final SectionHue hue;
  final TrackerTypeIcon? icon;
  final bool missing;

  /// Its colour on a ground of the theme.
  Color colour(Brightness ground) => missing
      ? trackerTypeMissingColour(ground)
      : sectionHueColour(hue, ground);
}

/// The look of a type of task of [workflow]'s project, as its list says it
/// ([TrackerWorkflowRef.types]). With no list of types — one not read yet,
/// a helper that says no workflow or one from before the types —, the
/// standard look (task 76): sparkles for a feature, a beetle for a bug, a
/// wrench for tech debt, the swatch in grey for another key.
TrackerTypeLook trackerTypeLook(
  TrackerWorkflowRef? workflow,
  TrackerTypeKey type,
) {
  if (workflow?.types == null) return _standardLook(type);
  final info = workflow!.type(type);
  if (info == null || info.missing) {
    return const TrackerTypeLook(
      sign: AgentSign.warning,
      hue: SectionHue.grey,
      missing: true,
    );
  }
  return TrackerTypeLook(
    // A sign naming a file whose picture did not pass comes with no icon:
    // the swatch, the helper's default sign, as for a word of no sign.
    sign: trackerTypeSigns[info.sign] ?? AgentSign.swatch,
    hue: info.hue,
    icon: info.icon,
  );
}

/// The standard types' look while no list of types is at hand, the hues of
/// task 101: sky for a feature, the colour of a task's title on its page,
/// so that a task of the kind most tasks are does not draw the eye there;
/// red for a bug, a trouble; yellow for tech debt, a warning that it mounts
/// up. «сейчас значки плохо видно. предложи цвета по смыслу. кажется,
/// фичам подойдёт небесный», then «берём А» (the owner, 2026-12-04); debt
/// orange till «цвет значка техдолга - желтым» (task 115, 2026-12-05). The
/// helper gives the standard types the same ones.
TrackerTypeLook _standardLook(TrackerTypeKey type) => switch (type) {
  TrackerTypeKey.feature => const TrackerTypeLook(
    sign: AgentSign.sparkles,
    hue: SectionHue.sky,
  ),
  TrackerTypeKey.bug => const TrackerTypeLook(
    sign: AgentSign.bug,
    hue: SectionHue.red,
  ),
  TrackerTypeKey.debt => const TrackerTypeLook(
    sign: AgentSign.debt,
    hue: SectionHue.yellow,
  ),
  _ => const TrackerTypeLook(sign: AgentSign.swatch, hue: SectionHue.grey),
};

/// The sign of a task's type of [workflow]'s project ([trackerTypeLook]).
AgentSign trackerTypeSign(TrackerWorkflowRef? workflow, TrackerTypeKey type) =>
    trackerTypeLook(workflow, type).sign;

/// The hue of a task's type of [workflow]'s project ([trackerTypeLook]).
SectionHue trackerTypeHue(TrackerWorkflowRef? workflow, TrackerTypeKey type) =>
    trackerTypeLook(workflow, type).hue;

/// The sign of a task's kind in its hue on a ground of the theme, the
/// palette's colour as is: in the panel's rows, the cards, the filters, and
/// on the window's pages, a task's heading, the plates over the
/// Conversation and a new task's choice. «во вкладках Беседы и Задачи цвет
/// значков задачи не соответствует тому, что в панели», «это должны быть
/// цвета из палитры (и в панели тоже)» (the owner's task 126, 2026-12-05):
/// the pages wore the kind's hue as their words, brightened and brought to
/// the console's ground, from task 101 till then. A type the project has
/// not is quiet ([trackerTypeMissingColour]).
Color trackerTypeColour(
  TrackerWorkflowRef? workflow,
  TrackerTypeKey type,
  Brightness ground,
) => trackerTypeLook(workflow, type).colour(ground);

/// The quiet colour of the warning a task of a type its project has not
/// wears (task 424): the palette's grey, dimmed, so that it reads apart
/// from a type of the grey.
Color trackerTypeMissingColour(Brightness ground) =>
    sectionHueColour(SectionHue.grey, ground).withValues(alpha: 0.6);

/// A task's type's sign (task 424) in a square of [size], as [AgentMark]
/// draws one: its sign of the set ([trackerTypeLook]), or its own picture
/// from the file beside its type's, a silhouette in [color] — by default
/// the type's ([trackerTypeColour]) —, its opacity alone taken
/// ([BlendMode.srcIn]) and fitted inside the sign's margin. A PNG Flutter
/// draws, an SVG `flutter_svg`. The picture is keyed by its path and stamp,
/// its size and time of change: a picture changed while the window is open
/// is read anew ([_StampedFileImage], [_StampedSvgLoader]). One that does
/// not read is the swatch in the same colour.
class TrackerTypeGlyph extends StatelessWidget {
  const TrackerTypeGlyph({
    super.key,
    required this.type,
    required this.workflow,
    this.size = 14,
    this.color,
  });

  final TrackerTypeKey type;
  final TrackerWorkflowRef? workflow;
  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final look = trackerTypeLook(workflow, type);
    final colour = color ?? look.colour(Theme.of(context).brightness);
    final icon = look.icon;
    if (icon == null) return AgentMark(look.sign, size: size, color: colour);
    final cell = WindowMeasure.of(context)(size);
    final side = cell - 2 * AgentMark.margin;
    Widget swatch() => OverflowBox(
      maxWidth: cell,
      maxHeight: cell,
      child: AgentMark(AgentSign.swatch, size: size, color: colour),
    );
    return SizedBox.square(
      dimension: cell,
      child: Center(
        child: SizedBox.square(
          dimension: side,
          child: icon.path.endsWith('.svg')
              ? SvgPicture(
                  _StampedSvgLoader(icon),
                  key: ValueKey(icon),
                  width: side,
                  height: side,
                  colorFilter: ColorFilter.mode(colour, BlendMode.srcIn),
                  errorBuilder: (_, _, _) => swatch(),
                )
              : Image(
                  key: ValueKey(icon),
                  image: _StampedFileImage(icon),
                  width: side,
                  height: side,
                  fit: BoxFit.contain,
                  color: colour,
                  colorBlendMode: BlendMode.srcIn,
                  errorBuilder: (_, _, _) => swatch(),
                ),
        ),
      ),
    );
  }
}

/// A type's own PNG, keyed by its path and stamp: Flutter's cache keeps a
/// [FileImage] by its path alone, and a picture changed on disk would be
/// drawn as it was.
final class _StampedFileImage extends FileImage {
  _StampedFileImage(this.icon) : super(File(icon.path));

  final TrackerTypeIcon icon;

  @override
  bool operator ==(Object other) =>
      other is _StampedFileImage && other.icon == icon;

  @override
  int get hashCode => icon.hashCode;
}

/// A type's own SVG, keyed by its path and stamp, as [_StampedFileImage]:
/// `flutter_svg` keeps the pictures it read by their loader, and its file
/// loader's [File] is a new key on each build.
final class _StampedSvgLoader extends SvgLoader<void> {
  const _StampedSvgLoader(this.icon);

  final TrackerTypeIcon icon;

  @override
  String provideSvg(void message) =>
      utf8.decode(File(icon.path).readAsBytesSync(), allowMalformed: true);

  @override
  bool operator ==(Object other) =>
      other is _StampedSvgLoader && other.icon == icon;

  @override
  int get hashCode => icon.hashCode;
}

/// The colour of a periodic task's alarm clock (task 324): the palette's
/// violet, worn by no other sign or state, so that a periodic task stands
/// out from the grey of a list's signs. «Б. Фиолетовый палитры» (the owner,
/// 2026-12-14).
Color trackerRoutineColour(Brightness ground) =>
    sectionHueColour(SectionHue.violet, ground);

/// A routine's sign by what starts it: one run by hand wears the person of a
/// task worked on with its owner (task 522), one of one run the alarm clock,
/// a repeating one the two arrows round (task 393).
AgentSign trackerRoutineSign(RoutineKind kind) => switch (kind) {
  RoutineKind.manual => AgentSign.person,
  RoutineKind.once => AgentSign.alarm,
  RoutineKind.event => AgentSign.bolt,
  RoutineKind.periodic => AgentSign.repeat,
};

/// The sign of what tracker [item] is where it stands by its name with no
/// column of kinds, as in Ctrl-Tab's list: a periodic task's alarm clock
/// (task 324), a task's kind's sign of [workflow]'s project
/// ([TrackerTypeGlyph]), each in its colour; none for a task of no kind,
/// an epic, a release or no item.
Widget? trackerItemMark(
  TrackerItem? item,
  TrackerWorkflowRef? workflow,
  Brightness ground,
) {
  if (item == null || item.isEpic || item.isRelease) return null;
  if (item.isRoutine) {
    return AgentMark(
      trackerRoutineSign(item.routineKind),
      color: trackerRoutineColour(ground),
    );
  }
  return switch (item.type) {
    final type? => TrackerTypeGlyph(
      type: type,
      workflow: workflow,
      color: trackerTypeColour(workflow, type, ground),
    ),
    null => null,
  };
}

/// The kind a press on a task's sign turns it to (task 82): the next of
/// [workflow]'s project's [trackerTypeChoices] and round again — feature,
/// bug, tech debt for the standard ones —; none, or a type the choices do
/// not hold, becomes the first (task 424). None when the project offers no
/// type.
TrackerTypeKey? trackerNextType(
  TrackerWorkflowRef? workflow,
  TrackerTypeKey? type,
) {
  final choices = trackerTypeChoices(workflow);
  if (choices.isEmpty) return null;
  final at = type == null ? -1 : choices.indexOf(type);
  return choices[(at + 1) % choices.length];
}

/// The name of [type] of [workflow]'s project in the app's language: its
/// list's ([TrackerTypeInfo.name]); while no list of types is at hand, or
/// for a key the list does not have, the standard name, else the key.
String trackerTypeName(
  AppLocalizations words,
  TrackerWorkflowRef? workflow,
  TrackerTypeKey type,
) => workflow?.type(type)?.name ?? words.trackerTaskType(type.key);

/// The width of the column of a task's kind before its number: the sign
/// and the air between it and the number.
const trackerTypeColumn = 14.0;

/// The side of the sign in that column.
const trackerTypeSignSize = 10.0;

int trackerByOrder(TrackerItem a, TrackerItem b) {
  final byOrder = a.order.compareTo(b.order);
  return byOrder != 0 ? byOrder : a.number.compareTo(b.number);
}

/// Whether the owner closes [item], which a session works on.
Future<bool> trackerCloseUnderWay(
  BuildContext context,
  TrackerItem item, {
  int lapsing = 0,
}) => _trackerCloseAsk(
  context,
  title: (words) => words.trackerCloseUnderWay,
  lines: [item.title],
  lapsing: lapsing,
);

/// Whether the owner closes [item], which stands at the stage [stage] of
/// its workflow, not at its last; with [underWay], one a session works
/// on, the question says both.
Future<bool> trackerCloseAtStage(
  BuildContext context,
  TrackerItem item,
  String stage, {
  bool underWay = false,
  int lapsing = 0,
}) => _trackerCloseAsk(
  context,
  title: (words) => underWay
      ? words.trackerCloseAtStageUnderWay(stage)
      : words.trackerCloseAtStage(stage),
  lines: [item.title],
  lapsing: lapsing,
);

/// Whether the owner closes an epic and with it [tasks], its tasks on
/// review off their last stage, each said as `#N title · stage` by
/// [stageOf].
Future<bool> trackerCloseEpicOffLast(
  BuildContext context,
  List<TrackerItem> tasks,
  String Function(TrackerItem task) stageOf, {
  int lapsing = 0,
}) => _trackerCloseAsk(
  context,
  title: (words) => words.trackerCloseEpicOffLast,
  lines: [
    for (final task in tasks)
      '#${task.number} ${task.title} · ${stageOf(task)}',
  ],
  lapsing: lapsing,
);

/// Asks [title] over [lines], with «Cancel» and «Close»: true for «Close».
/// The questions the close takes away unanswered, [lapsing] of them, are
/// said under the lines (task 267).
Future<bool> _trackerCloseAsk(
  BuildContext context, {
  required String Function(AppLocalizations words) title,
  required List<String> lines,
  int lapsing = 0,
}) async {
  final closes = await showAppDialog<bool>(
    dialog: ActOf.itemClose,
    context: context,
    builder: (context) {
      final words = AppLocalizations.of(context)!;
      return AppDialog(
        title: title(words),
        actions: [
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(words.stopCancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(words.trackerClose),
          ),
        ],
        children: [
          for (final line in lines) Text(wholeCommands(line)),
          if (lapsing > 0) Text(words.trackerQuestionsLapse(lapsing)),
        ],
      );
    },
  );
  return closes ?? false;
}

String trackerGlyph(TrackerStatus? status) => switch (status) {
  TrackerStatus.open => '○',
  TrackerStatus.working => '●',
  TrackerStatus.review => '◎',
  TrackerStatus.returned => '↩',
  TrackerStatus.done => '✓',
  TrackerStatus.dropped => '—',
  TrackerStatus.deferred => '◌',
  TrackerStatus.waiting => '◔',
  null => '?',
};

/// The words in their row, the first line in the middle of the row's
/// height, as a task file's rows lay them out.
EdgeInsets trackerWordsPadding(BuildContext context, TextStyle? style) {
  final painter = TextPainter(
    text: TextSpan(text: ' ', style: style),
    textDirection: TextDirection.ltr,
    textScaler: MediaQuery.textScalerOf(context),
  )..layout();
  final line = WindowMeasure.of(context)(rowActionHeight);
  final room = max(0.0, (line - painter.height) / 2);
  painter.dispose();
  return EdgeInsets.only(top: room, bottom: room, right: caretRoom);
}

/// The colour of a grey section of the Agents block: the quiet words of a
/// row on no colour ([trackerQuiet]) and the ground of a kind the filter
/// shows ([trackerLit]) take it.
Color trackerHue(ThemeData theme) =>
    sectionHueColour(SectionHue.grey, theme.brightness);

/// The ground of a kind the filter of kinds shows ([TrackerTypeFilter]).
Color trackerLit(ThemeData theme) => tintedGround(theme, trackerHue(theme));

/// How strong the faint blue under the frame «here» is in the tracker's
/// blocks — a task's row, an epic's or a release's whole section: half the
/// Agents block's [hereTintStrength]. A task shown in its epic's section,
/// with the epic here too, lies under two of it, and on an epic's colour the
/// words read badly: «фон выделения в блоках трекера сделать более
/// прозрачным … сейчас на таком фоне плохо видно содержимое»; 0.05 on the
/// mock, and 0.08 again once seen in the window: «сделай 0.08» (the owner,
/// task 301).
const trackerHereTintStrength = 0.08;

/// The faint blue under the frame «here» in the tracker's blocks: the
/// frame's blue at [trackerHereTintStrength].
Color trackerHereTint(ThemeData theme) =>
    hereFrame(theme).withValues(alpha: trackerHereTintStrength);

/// The ground of a row of the tracker's blocks lit under the pointer or
/// while its card is open — a task's, an epic's or a release's heading, an
/// archived one's: as the Agents block lights a row, the faint
/// [ThemeData.hoverColor] laid over the ground the row stands on, no line
/// round it. A row in an epic's section keeps the epic's colour under it:
/// «должно быть также у агентов» (the owner, 2026-12-10 16:59, task 260). A
/// grey ground with a grey line round it until then, which covered the
/// colour.
BoxDecoration trackerLitRow(ThemeData theme, {required bool lit}) =>
    BoxDecoration(
      color: lit ? theme.hoverColor : null,
      borderRadius: const BorderRadius.all(Radius.circular(rowTabRadius)),
    );

/// How far every quiet colour inside a tracker's coloured plate goes toward
/// the plate's colour ([trackerQuiet]) — its quiet words, signs and buttons,
/// the pills of a grey state, the words of the archive's band, a skipped
/// stage's struck name: «во многих местах, кажется, ещё остался серый»
/// (the owner, 2026-12-11 20:54), «сделай 0.1. на пробе надо будет ещё раз
/// посмотреть» (21:42, task 265); twice that since «хочу теперь изменить
/// и поставить 0.2» (the owner, 2026-12-13 15:43), twice as far as the
/// Agents block's quiet words go ([quietIn]). One number, so that the
/// owner's next word on it is one line. The Agents block keeps its own.
const double trackerQuietLean = 0.2;

/// The quiet colour inside a plate or a section in [tint], a grey one with
/// none: a grey taken [trackerQuietLean] of the way to [tint]. The one
/// colour of everything quiet a tracker's plate holds — words, numbers,
/// signs, buttons, separators, the pills of a grey state — so that none of
/// it reads as the theme's grey on a coloured plate (task 265).
///
/// [from] is the grey it starts from: the quiet words' ([quieted]) unless
/// said. A grey state's pill starts from `onSurfaceVariant`, which holds
/// the contrast of its small words on its fill in the light theme
/// ([trackerQuietState]); a skipped stage's struck name from its time
/// colour, on the fill of a passed stage.
Color trackerQuiet(ThemeData theme, Color? tint, {Color? from}) => Color.lerp(
  from ??
      quieted(theme, theme.textTheme.bodySmall)?.color ??
      theme.colorScheme.onSurfaceVariant,
  tint ?? trackerHue(theme),
  trackerQuietLean,
)!;

/// The theme of what stands on a plate in [tint] and reads the colours of
/// its context — a card's paths, buttons and rules, the buttons of the bar
/// of a tab:
///
/// - its `onSurfaceVariant` is [trackerQuiet]'s;
/// - its `disabledColor`, of a grey ▶ while a session starts and of the
///   holder's sign when its console is not in the window, is the same quiet
///   colour let through at [_trackerOffAlpha]: seen on the plate and told
///   from the sign that a press answers (task 265);
/// - its `outline` and `outlineVariant` are [tintedOutline], so the line
///   between a card's buttons and its facts ([panelRule]) and the ground of
///   an epic card's bar take the plate's colour from the theme.
///
/// The Agents block's cards keep [cardTheme].
ThemeData trackerCardTheme(ThemeData theme, Color? tint) => tint == null
    ? theme
    : theme.copyWith(
        disabledColor: trackerQuiet(
          theme,
          tint,
        ).withValues(alpha: _trackerOffAlpha),
        colorScheme: theme.colorScheme.copyWith(
          onSurfaceVariant: trackerQuiet(theme, tint),
          outline: tintedOutline(tint),
          outlineVariant: tintedOutline(tint),
        ),
      );

/// The part done of an epic's bar on a plate in [tint]: the colour of the
/// epic's name beside it ([loudIn]), on the principle of the Conversation's
/// band, whose bar is in its own words (`heldProgress`); on its track of
/// [tintedOutline] it is seen on every colour. The palette's green of work sank into a green, a yellow or a sky
/// plate (task 273: «в зеленом прогресс почти не видно»). Off a plate, the
/// green of work.
Color trackerBarDone(ThemeData theme, Color? tint) => switch (tint) {
  final tint? => loudIn(theme, theme.textTheme.bodySmall, tint)!.color!,
  null => markMoving(theme.brightness),
};

/// How much of the quiet colour a button that does nothing here lets through
/// on a plate. Material's 0.38 left a sign hard to find on the light plates;
/// the theme's own disabled colour was all but the quiet one there.
const double _trackerOffAlpha = 0.6;

/// The name of a row on the ground of a section in [tint] — a task's title,
/// an epic's, a release's — in [style]: as the Agents block writes a row's
/// name in its section ([loudIn]), the same word of the owner's as
/// [trackerQuiet]'s.
TextStyle? trackerName(ThemeData theme, Color tint, [TextStyle? style]) =>
    (style ?? theme.textTheme.bodySmall)?.copyWith(
      color: loudIn(theme, theme.textTheme.bodySmall, tint)?.color,
    );

/// [child], a task's or an epic's title, after its number `#12` in [style]
/// made quiet: «показывай номера задач и эпиков в панели» (the owner,
/// 2026-11-29). The number is the title's first words, its second line
/// under the number (task 245): [child] lays it with [TrackerLead].
class TrackerNumbered extends StatelessWidget {
  const TrackerNumbered({
    super.key,
    required this.number,
    required this.style,
    required this.child,
    this.dim = false,
    this.typed = false,
    this.type,
    this.workflow,
    this.tint,
    this.epic,
    this.routine,
    this.routineKind = RoutineKind.periodic,
  });

  final int number;
  final TextStyle? style;
  final Widget child;

  /// The colour of the section the row stands in: the number is in its
  /// quiet words ([trackerQuiet]).
  final Color? tint;

  /// The number of a closed task is dimmed with its title.
  final bool dim;

  /// Whether a column of the task's kind stands before the number: in a
  /// list where some task has a kind, every task's row has it, empty for one
  /// of none, so that the numbers stand in a column (task 76).
  final bool typed;

  /// The task's kind, whose sign the column shows.
  final TrackerTypeKey? type;

  /// The workflow of the task's project, whose types say how its kind
  /// looks ([trackerTypeLook]).
  final TrackerWorkflowRef? workflow;

  /// An epic's colour: the row is an epic's, and its column, there whether
  /// or not [typed], shows the epic's peak in it (task 245).
  final Color? epic;

  /// A periodic task's colour: the row is a periodic task's, and its column,
  /// there whether or not [typed], shows its sign in it (task 324).
  final Color? routine;

  /// What starts the routine, by which its column's sign is.
  final RoutineKind routineKind;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      if (typed || epic != null || routine != null)
        TrackerTypeMark(
          key: ValueKey('tracker-type-$number'),
          type: type,
          workflow: workflow,
          epic: epic,
          routine: routine,
          routineKind: routineKind,
          style: style,
          dim: dim,
        ),
      // The number is the title's first words, its lines under it
      // ([TrackerLead], task 245).
      Expanded(
        child: TrackerLead(
          number: number,
          style: (style ?? const TextStyle()).copyWith(
            color: trackerQuiet(
              Theme.of(context),
              tint,
            ).withValues(alpha: dim ? 0.5 : 1),
          ),
          child: child,
        ),
      ),
    ],
  );
}

/// The session that holds a task or leads an epic, as the panel names a
/// session everywhere ([SessionName]): the sign of its program in the
/// program's own colour ([programMarkColour]) and its [name] in the colour
/// of its row's section ([sessionNameColour]; [rowId] is null once the panel
/// has no row for it), set in [style], then [after]. The row and the card
/// say it alike. The sign stood in the name's colour until the owner's word
/// of 2026-11-30 (task 34): «цвет значка везде одинаковый. не зависит от
/// цвета сессии».
class TrackerHolderLine extends StatelessWidget {
  const TrackerHolderLine({
    super.key,
    required this.vendor,
    required this.name,
    required this.rowId,
    required this.style,
    this.onPressed,
    this.after,
    this.tint,
  });

  final AgentVendor vendor;
  final String name;
  final String? rowId;
  final TextStyle? style;

  /// The colour of the section or plate it stands in: codex's sign then lies
  /// halfway between the section's loud words and its quiet ones
  /// ([trackerQuiet]), as the Agents block draws it on a session's row;
  /// none, between the style's words and the card's quiet colour
  /// ([programMarkColour]). Claude's sign keeps its own colour (task 265).
  final Color? tint;

  /// What a press on the name does, as a press on the session's row; none,
  /// the name is no link.
  final VoidCallback? onPressed;
  final Widget? after;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = (this.style ?? const TextStyle()).copyWith(
      color: sessionNameColour(context, rowId),
    );
    final after = this.after;
    final named = SessionName(
      name: name,
      mark: VendorMark(
        vendor,
        color: switch (tint) {
          final tint? when vendor != AgentVendor.claude => Color.lerp(
            loudIn(theme, theme.textTheme.bodySmall, tint)!.color,
            trackerQuiet(theme, tint),
            0.5,
          )!,
          _ => programMarkColour(theme, vendor, text: this.style?.color),
        },
      ),
      style: style,
      onPressed: onPressed,
      ellipsis: true,
    );
    if (after == null) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [Flexible(child: named)],
      );
    }
    // [after] is as wide as it says, up to [afterShare] of the line, and the
    // name has the rest: a stage the project's workflow names at length is
    // cut, not run past the line.
    return LayoutBuilder(
      builder: (context, constraints) {
        final room = constraints.maxWidth;
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(child: named),
            const SizedBox(width: 6),
            ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: room.isFinite
                    ? max(0, room * afterShare)
                    : double.infinity,
              ),
              child: after,
            ),
          ],
        );
      },
    );
  }

  /// The most of the line [after] takes.
  static const afterShare = 0.6;
}

/// The tags of a task, each `#tag`, side by side and wrapping, in [style]
/// tinted [colour]; those ticked in the tracker's filter ([shown]) in
/// [shownColour] and underlined, whatever their case. A press on a tag calls [onTag] with it and
/// goes no further, so the row it stands on does not open: «при нажатии на
/// тег, показывать все задачи по этому тегу» (task 30 of the tracker,
/// 2026-11-30). Nothing when there are no tags.
class TrackerTags extends StatelessWidget {
  const TrackerTags({
    super.key,
    required this.tags,
    required this.style,
    required this.colour,
    required this.shownColour,
    this.shown = const {},
    this.onTag,
    this.keyOf,
    this.spacing = 6,
    this.strutStyle,
    this.lines = 2,
  });

  final List<String> tags;

  /// The most lines the tags stand in; the ones past them are not drawn.
  /// Twenty tags of forty characters took the whole of a tab's heading,
  /// the feed left at no height, and pushed a card's buttons out of it
  /// (codex's review of task 30, 2026-11-30). The owner reads them all in
  /// the tab's field.
  final int lines;

  /// The room between two tags, and the strut each tag's line stands on.
  final double spacing;
  final StrutStyle? strutStyle;
  final TextStyle? style;
  final Color colour;
  final Color shownColour;
  final Set<String> shown;
  final void Function(String tag)? onTag;

  /// The key of each tag's word, for tests to find it by.
  final Key Function(String tag)? keyOf;

  @override
  Widget build(BuildContext context) {
    if (tags.isEmpty) return const SizedBox.shrink();
    final lower = {for (final tag in shown) tag.toLowerCase()};
    final onTag = this.onTag;
    final line = TextPainter(
      text: TextSpan(text: '#', style: style),
      strutStyle: strutStyle,
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    final height = line.height * lines;
    line.dispose();
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: height),
      child: Wrap(
        spacing: spacing,
        clipBehavior: Clip.hardEdge,
        children: [
          for (final tag in tags)
            Builder(
              builder: (context) {
                final isShown = lower.contains(tag.toLowerCase());
                final word = Text(
                  '#$tag',
                  key: keyOf?.call(tag),
                  strutStyle: strutStyle,
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.ellipsis,
                  style: style?.copyWith(
                    color: isShown ? shownColour : colour,
                    decoration: isShown ? TextDecoration.underline : null,
                    decorationColor: shownColour,
                  ),
                );
                if (onTag == null) return word;
                return MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: acted(
                      const Act(OwnerAction.trackerView, what: ActOf.filterTag),
                      () => onTag(tag),
                    ),
                    // A link, as a card's other links: in a card's selection
                    // its word stays selectable, with the hand over it, not
                    // the text cursor — «теги в карточке тоже сделай с
                    // рукой» (the owner, 2026-12-03).
                    child: linkCursor(word),
                  ),
                );
              },
            ),
        ],
      ),
    );
  }
}

/// The column of a task's kind before its number: its sign in the kind's
/// colour ([trackerTypeColour]), the kind's name under the pointer, or the
/// column empty for a task of none; for an epic, its peak in [epic], its
/// colour, «Эпик» under the pointer (task 245); for a periodic task, its
/// alarm clock in [routine], «Периодическая задача» under the pointer
/// (task 324). A line of [style] high, so that the sign stands in the
/// middle of the title's first line.
class TrackerTypeMark extends StatelessWidget {
  const TrackerTypeMark({
    super.key,
    required this.type,
    required this.style,
    this.workflow,
    this.dim = false,
    this.epic,
    this.routine,
    this.routineKind = RoutineKind.periodic,
  });

  final TrackerTypeKey? type;
  final TextStyle? style;

  /// The workflow of the task's project ([trackerTypeLook]).
  final TrackerWorkflowRef? workflow;
  final bool dim;
  final Color? epic;
  final Color? routine;

  /// What starts the routine, by which its sign is.
  final RoutineKind routineKind;

  @override
  Widget build(BuildContext context) {
    final type = this.type;
    final words = AppLocalizations.of(context)!;
    final brightness = Theme.of(context).brightness;
    // An epic's peak and a periodic task's alarm clock: the sign of what the
    // item is, in its own colour, where a task wears its kind's.
    final own = switch ((epic, routine)) {
      (final Color colour, _) => (
        sign: AgentSign.peak,
        colour: colour,
        tip: words.trackerEpicSign,
        key: 'tracker-epic-sign',
      ),
      (null, final Color colour) => (
        sign: trackerRoutineSign(routineKind),
        colour: colour,
        tip: words.trackerRoutineSign,
        key: 'tracker-periodic-mark',
      ),
      _ => null,
    };
    final measure = WindowMeasure.of(context);
    if (own != null) {
      return Tooltip(
        message: own.tip,
        child: Text.rich(
          TextSpan(
            children: [
              WidgetSpan(
                alignment: PlaceholderAlignment.middle,
                child: SizedBox(
                  width: measure(trackerTypeColumn),
                  height: measure(trackerTypeSignSize),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: AgentMark(
                      own.sign,
                      key: ValueKey(own.key),
                      size: trackerTypeSignSize,
                      color: own.colour.withValues(alpha: dim ? 0.5 : 1),
                    ),
                  ),
                ),
              ),
            ],
          ),
          style: style,
        ),
      );
    }
    final line = Text.rich(
      TextSpan(
        children: [
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: SizedBox(
              width: measure(trackerTypeColumn),
              height: measure(trackerTypeSignSize),
              child: type == null
                  ? null
                  : Align(
                      alignment: Alignment.centerLeft,
                      child: TrackerTypeGlyph(
                        type: type,
                        workflow: workflow,
                        size: trackerTypeSignSize,
                        color: trackerTypeColour(
                          workflow,
                          type,
                          brightness,
                        ).withValues(alpha: dim ? 0.5 : 1),
                      ),
                    ),
            ),
          ),
        ],
      ),
      style: style,
    );
    if (type == null) return line;
    return Tooltip(
      message: trackerTypeLook(workflow, type).missing
          ? words.trackerTypeMissing(type.key)
          : trackerTypeName(words, workflow, type),
      child: line,
    );
  }
}

/// The signs of the types its project offers ([trackerTypeChoices]), each
/// in its colour and a switch:
/// on its ground while the tasks of its kind are shown, dimmed without one
/// while [hidden] holds it. The tab of the deferred tasks wears them over its
/// rows (task 76).
class TrackerTypeFilter extends StatelessWidget {
  const TrackerTypeFilter({
    super.key,
    required this.hidden,
    required this.onToggle,
    required this.workflow,
    this.keyPrefix = 'tracker-filter',
  });

  final Set<TrackerTypeKey?> hidden;

  /// The workflow of the project whose tasks it filters
  /// ([trackerTypeLook]).
  final TrackerWorkflowRef? workflow;
  final void Function(TrackerTypeKey type) onToggle;

  /// Each sign is keyed `<keyPrefix>-<kind>`.
  final String keyPrefix;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final type in trackerTypeChoices(workflow))
          SmallButton(
            key: ValueKey('$keyPrefix-${type.key}'),
            // The sign's cell and the air on either side of it.
            size: Size(BlockAction.size.width + 2, BlockAction.size.height),
            tooltip: hidden.contains(type)
                ? words.trackerTypeShow(trackerTypeName(words, workflow, type))
                : words.trackerTypeHide(trackerTypeName(words, workflow, type)),
            act: Act(
              OwnerAction.trackerView,
              what: ActOf.filterType,
              toType: type,
              on: hidden.contains(type),
            ),
            onPressed: () => onToggle(type),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 1),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: hidden.contains(type) ? null : trackerLit(theme),
                  borderRadius: smallButtonCorners,
                ),
                child: SizedBox.expand(
                  child: Center(
                    child: Opacity(
                      opacity: hidden.contains(type) ? 0.35 : 1,
                      child: TrackerTypeGlyph(
                        type: type,
                        workflow: workflow,
                        size: trackerTypeSignSize,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// A task's kind as one sign, the task's own before its title (task 82,
/// «нынешние значки, кажется, прекрасно подходят на эту роль. а менять по
/// нажатию», the owner, 2026-12-04): a press gives [onChange] the next kind
/// ([trackerNextType]), and its tip names both. The sign is in its kind's
/// colour (task 101). A task without a kind has the feature's sign, dimmed.
/// Without [onChange] it takes no press and its tip is the kind's name. In
/// a [cell], keyed `<keyPrefix>-<kind>`, `none` without one.
class TrackerTypeSign extends StatelessWidget {
  const TrackerTypeSign({
    super.key,
    required this.type,
    required this.workflow,
    required this.keyPrefix,
    this.onChange,
    this.size = trackerTypeSignSize,
    this.cell = BlockAction.size,
    this.routine = false,
    this.routineKind = RoutineKind.periodic,
  });

  final TrackerTypeKey? type;

  /// The workflow of the task's project ([trackerTypeLook]); a task of no
  /// kind wears its default type's sign, dimmed.
  final TrackerWorkflowRef? workflow;
  final ValueChanged<TrackerTypeKey>? onChange;

  /// A periodic task's: its alarm clock in its colour, which takes no
  /// press, for a periodic task has no kind to turn (task 324).
  final bool routine;

  /// What starts the routine, by which its sign is.
  final RoutineKind routineKind;
  final String keyPrefix;
  final double size;
  final Size cell;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final brightness = Theme.of(context).brightness;
    final type = this.type;
    final workflow = this.workflow;
    final shown = type ?? workflow?.defaultType ?? TrackerTypeKey.feature;
    final missing = type != null && trackerTypeLook(workflow, type).missing;
    // The type a press gives it: none when the project offers none, and
    // then the sign takes no press.
    final next = routine ? null : trackerNextType(workflow, type);
    final onChange = next == null ? null : this.onChange;
    // A sign's box may stand past its [cell] by its margin, its ink within
    // the cell (`TrackerGrid.headingSign`): not squeezed to the cell.
    final measure = WindowMeasure.of(context);
    final (box, room) = (cell * measure.scale, measure(size));
    final sign = SizedBox.fromSize(
      size: box,
      child: OverflowBox(
        minWidth: 0,
        minHeight: 0,
        maxWidth: max(room, box.width),
        maxHeight: max(room, box.height),
        child: Center(
          child: routine
              ? AgentMark(
                  trackerRoutineSign(routineKind),
                  size: size,
                  color: trackerRoutineColour(brightness),
                )
              : Opacity(
                  opacity: type == null ? 0.35 : 1,
                  child: TrackerTypeGlyph(
                    type: shown,
                    workflow: workflow,
                    size: size,
                  ),
                ),
        ),
      ),
    );
    final key = ValueKey(
      '$keyPrefix-${routine ? 'periodic' : type?.key ?? 'none'}',
    );
    return Tooltip(
      message: routine
          ? words.trackerRoutineSign
          : missing
          ? words.trackerTypeMissing(type.key)
          : onChange != null
          ? switch (type) {
              final type? => words.trackerTypeTip(
                trackerTypeName(words, workflow, type),
              ),
              null => words.trackerTypeTipNone,
            }
          : type == null
          ? words.trackerTypeNone
          : trackerTypeName(words, workflow, type),
      child: switch ((onChange, next)) {
        (final onChange?, final next?) => PlainPress(
          key: key,
          act: null,
          onPressed: () => onChange(next),
          child: sign,
        ),
        _ => KeyedSubtree(key: key, child: sign),
      },
    );
  }
}

/// The open epics of [list] a task may be put in, by number: the menu of a
/// task's «Epic ▾» (task 82).
List<TrackerItem> trackerOpenEpics(TrackerList list) => [
  for (final item in list.items)
    if (item.isEpic && item.closed == null) item,
]..sort((a, b) => a.number.compareTo(b.number));

/// A task's «Epic: … ▾» (task 82): the epic [epic] it is in, `#8 Title`, or
/// «outside epics»; a press opens a menu of the open [epics] and «Outside
/// epics», the one it is in not to be chosen. A choice goes to [onChoose],
/// which sends the `place` the rows' carrying sent («убирай перенос, эпик —
/// в карточке», the owner, 2026-12-04). In a card a framed button, as
/// «Release ▾»; in a task's tab, [onGrid], a word of the console's grid.
/// On the [bar] of a tab's heading (task 261) its diamond and number in
/// the epic's [epicColour] ([trackerBarEpicButton]), the epic in the tip.
/// Keyed `<keyPrefix>-epic`, the items `<keyPrefix>-epic-to-<number>` and
/// `<keyPrefix>-epic-out`.
class TrackerEpicChoice extends StatefulWidget {
  const TrackerEpicChoice({
    super.key,
    required this.epic,
    required this.epics,
    required this.onChoose,
    required this.keyPrefix,
    this.onGrid = false,
    this.bar,
    this.epicColour,
    this.menu,
  });

  final int? epic;
  final List<TrackerItem> epics;
  final ValueChanged<int?> onChoose;
  final String keyPrefix;
  final bool onGrid;
  final TrackerBarLook? bar;

  /// The words' colour of the epic's block, for its diamond on the [bar].
  final Color? epicColour;

  /// The menu's controller, for the card to stay open while it is.
  final MenuController? menu;

  @override
  State<TrackerEpicChoice> createState() => _TrackerEpicChoiceState();
}

class _TrackerEpicChoiceState extends State<TrackerEpicChoice> {
  MenuController? _own;

  MenuController get _menu => widget.menu ?? (_own ??= MenuController());

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final prefix = widget.keyPrefix;
    final current = widget.epic;
    String named(TrackerItem epic) => '#${epic.number} ${epic.title}';
    final shown = [
      for (final epic in widget.epics)
        if (epic.number == current) epic,
    ].firstOrNull;
    final label = current == null
        ? words.trackerEpicOfTaskNone
        : words.trackerEpicOfTask(shown == null ? '#$current' : named(shown));
    Widget item(String key, String label, VoidCallback? onPressed) =>
        MenuItemButton(
          key: ValueKey(key),
          style: panelMenuItemStyle(theme),
          onPressed: onPressed,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 260),
            child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
        );
    void toggle(MenuController menu) =>
        menu.isOpen ? menu.close() : menu.open();
    return MenuAnchor(
      controller: _menu,
      style: panelMenuStyle(theme),
      menuChildren: WindowSized.all([
        for (final epic in widget.epics)
          item(
            '$prefix-epic-to-${epic.number}',
            named(epic),
            epic.number == current ? null : () => widget.onChoose(epic.number),
          ),
        item(
          '$prefix-epic-out',
          words.trackerEpicOutside,
          current == null ? null : () => widget.onChoose(null),
        ),
      ]),
      builder: (context, menu, _) => widget.bar != null
          ? trackerBarEpicButton(
              key: ValueKey('$prefix-epic'),
              look: widget.bar!,
              epic: current,
              epicColour: widget.epicColour,
              tip: words.trackerBarChoose(
                current == null
                    ? words.trackerBarEpicNone
                    : words.trackerBarEpic(
                        shown == null ? '#$current' : named(shown),
                      ),
              ),
              lit: menu.isOpen,
              onTap: () => toggle(menu),
            )
          : widget.onGrid
          ? TrackerActionWord(
              key: ValueKey('$prefix-epic'),
              word: label,
              onPressed: () => toggle(menu),
            )
          : TextButton(
              key: ValueKey('$prefix-epic'),
              style: TextButton.styleFrom(
                minimumSize: Size.zero,
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                visualDensity: VisualDensity.compact,
                side: BorderSide(color: theme.colorScheme.outlineVariant),
              ),
              onPressed: () => toggle(menu),
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall,
              ),
            ),
    );
  }
}

/// A task's or an epic's «Mode: … ▾» in its tab, a word of the console's
/// grid in the colour of «Epic ▾» and «Release ▾»: a press opens a menu of
/// the two modes, the one it works in not to be chosen, and a choice goes
/// to [onChoose]; with no [onChoose], «Mode: …» alone, quiet. «"Режим"
/// сделай тем же цветом, что "Эпик" и "Выпуск". и сделай такой же выбор,
/// как и в них, а кнопку ... убери» (the owner's task 115, 2026-12-05):
/// the ⋯ of its card set the mode there till then. Keyed
/// `<keyPrefix>-mode`, the items `<keyPrefix>-mode-<mode>`. On the [bar]
/// of a tab's heading (task 261) its two segments instead
/// ([TrackerModeToggle]), keyed the same.
class TrackerModeChoice extends StatefulWidget {
  const TrackerModeChoice({
    super.key,
    required this.mode,
    required this.keyPrefix,
    this.onChoose,
    this.bar,
  });

  final TrackerMode mode;
  final String keyPrefix;
  final ValueChanged<TrackerMode>? onChoose;
  final TrackerBarLook? bar;

  @override
  State<TrackerModeChoice> createState() => _TrackerModeChoiceState();
}

class _TrackerModeChoiceState extends State<TrackerModeChoice> {
  final _menu = MenuController();

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final prefix = widget.keyPrefix;
    final choose = widget.onChoose;
    if (widget.bar case final bar?) {
      return TrackerModeToggle(
        mode: widget.mode,
        look: bar,
        keyPrefix: prefix,
        onChoose: choose,
      );
    }
    if (choose == null) {
      return TrackerActionWord(
        key: ValueKey('$prefix-mode'),
        word: words.trackerCardMode(widget.mode.name),
        onPressed: null,
      );
    }
    return MenuAnchor(
      controller: _menu,
      style: panelMenuStyle(theme),
      menuChildren: WindowSized.all([
        for (final (mode, label) in [
          (TrackerMode.interactive, words.trackerWorkWithMe),
          (TrackerMode.auto, words.trackerWorkOnItsOwn),
        ])
          MenuItemButton(
            key: ValueKey('$prefix-mode-${mode.name}'),
            style: panelMenuItemStyle(theme),
            onPressed: mode == widget.mode ? null : () => choose(mode),
            child: Text(label),
          ),
      ]),
      builder: (context, menu, _) => TrackerActionWord(
        key: ValueKey('$prefix-mode'),
        word: words.trackerModeOfTask(widget.mode.name),
        onPressed: () => menu.isOpen ? menu.close() : menu.open(),
      ),
    );
  }
}

/// A task's «Type: … ▾», in its tab and a new task's, a word of the
/// console's grid in the colour of «Epic ▾» and «Mode ▾»: a press opens a
/// menu of the types its project offers ([trackerTypeChoices], task 424),
/// each its sign beside its name in the kind's colour ([SignBeside]), the
/// kind it is not to be chosen, and a choice goes to [onChoose]; with no
/// [onChoose], or a project that offers no type, «Type: …» alone, quiet. «Тип
/// задачи меняется выпадающим списком, как сейчас меняются эпик, выпуск
/// и режим … В пунктах списка у каждого типа свой значок» (task 160): a
/// press on the sign turned the kind to the next till then. Keyed
/// `<keyPrefix>-type`, the items `<keyPrefix>-type-to-<kind>`. On the
/// [bar] of a tab's heading (task 261) the kind's sign and ▾, its name in
/// the tip, and a tick by the kind it is in the menu. With [look], a type
/// the project has ends the menu with «Sign and colour…»
/// (`<keyPrefix>-type-look`, task 424), its dialog
/// ([showTrackerTypeLookDialog]).
class TrackerTypeMenu extends StatefulWidget {
  const TrackerTypeMenu({
    super.key,
    required this.type,
    required this.workflow,
    required this.keyPrefix,
    this.onChoose,
    this.bar,
    this.look,
  });

  /// The kind; none for a task without one.
  final TrackerTypeKey? type;

  /// The workflow of the task's project ([trackerTypeLook]).
  final TrackerWorkflowRef? workflow;
  final String keyPrefix;
  final ValueChanged<TrackerTypeKey>? onChoose;
  final TrackerBarLook? bar;

  /// What «Sign and colour…» reaches; none where the type's look is not
  /// to be changed here.
  final TrackerTypeAccess? look;

  @override
  State<TrackerTypeMenu> createState() => _TrackerTypeMenuState();
}

class _TrackerTypeMenuState extends State<TrackerTypeMenu> {
  final _menu = MenuController();

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final prefix = widget.keyPrefix;
    final choose = widget.onChoose;
    final type = widget.type;
    final workflow = widget.workflow;
    final name = switch (type) {
      final type? => trackerTypeName(words, workflow, type),
      null => words.trackerTypeNoneName,
    };
    final choices = trackerTypeChoices(workflow);
    final bar = widget.bar;
    Widget barButton(VoidCallback? onTap, bool lit) {
      final shown = type ?? workflow?.defaultType ?? TrackerTypeKey.feature;
      final said = words.trackerTypeOfTaskShown(name);
      return TrackerBarButton(
        key: ValueKey('$prefix-type'),
        tip: onTap == null ? said : words.trackerBarChoose(said),
        menu: true,
        quiet: bar!.quiet,
        lit: lit,
        onTap: onTap,
        children: [
          Opacity(
            opacity: type == null ? 0.35 : 1,
            child: TrackerTypeGlyph(type: shown, workflow: workflow, size: 11),
          ),
        ],
      );
    }

    // A project that offers no type has nothing to choose (task 424).
    if (choose == null || choices.isEmpty) {
      if (bar != null) return barButton(null, false);
      return TrackerActionWord(
        key: ValueKey('$prefix-type'),
        word: words.trackerTypeOfTaskShown(name),
        onPressed: null,
      );
    }
    return MenuAnchor(
      controller: _menu,
      style: panelMenuStyle(theme),
      menuChildren: WindowSized.all([
        for (final kind in choices)
          MenuItemButton(
            key: ValueKey('$prefix-type-to-${kind.key}'),
            style: panelMenuItemStyle(theme),
            leadingIcon: SignBeside(
              child: TrackerTypeGlyph(
                type: kind,
                workflow: workflow,
                size: trackerTypeSignSize,
              ),
            ),
            trailingIcon: bar != null && kind == type
                ? Icon(Icons.check, size: 13, color: bar.quiet)
                : null,
            onPressed: kind == type ? null : () => choose(kind),
            child: Text(trackerTypeName(words, workflow, kind)),
          ),
        if ((widget.look, workflow, type)
            case (final look?, final workflow?, final type?)
            when workflow.type(type)?.missing == false) ...[
          panelMenuDivider(theme),
          MenuItemButton(
            key: ValueKey('$prefix-type-look'),
            style: panelMenuItemStyle(theme),
            onPressed: acted(
              Act(
                OwnerAction.workflowPress,
                what: ActOf.typeLook,
                toType: type,
              ),
              () => unawaited(
                showTrackerTypeLookDialog(
                  context,
                  workflow: workflow,
                  type: type,
                  access: look,
                ),
              ),
            ),
            child: Text(words.trackerTypeLookMenu),
          ),
        ],
      ]),
      builder: (context, menu, _) {
        void toggle() => menu.isOpen ? menu.close() : menu.open();
        if (bar != null) return barButton(toggle, menu.isOpen);
        return TrackerActionWord(
          key: ValueKey('$prefix-type'),
          word: words.trackerTypeOfTask(name),
          onPressed: toggle,
        );
      },
    );
  }
}
