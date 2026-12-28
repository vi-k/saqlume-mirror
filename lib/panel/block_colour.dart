import 'package:flutter/foundation.dart' show mapEquals;
import 'package:material_ui/material_ui.dart';

import '../app/action_log.dart';
import '../console/drawer_colour.dart';
import '../core/native/native_control.dart' show StatusAppearance;
import '../l10n/app_localizations.dart';
import 'block_arrangement.dart';
import 'blocks/section_colours.dart';
import 'blocks/session_sections.dart';
import 'palette_strip.dart';

/// Whether a block of [kind] wears a colour the owner chooses: every block
/// of the panels but the agents and the project's queues, which have their
/// sections' colours. «дать
/// выбор цвета всем блокам в панелях, по умолчанию серый, и, как в беседе,
/// возможность выбрать цвет сессии» (task 54, the owner, 2026-12-01).
bool blockTakesColour(CompactBlockKind kind) => !blockIsPinned(kind);

/// Whether a block of [kind] may wear the machine's colour
/// ([DrawerColour.machine]): the blocks that tell of the machine. «добавь
/// графикам, происшествиям и процессам возможность автоматически менять
/// цвет в зависимости от состояния машины: красный, оранжевый, серый»
/// (task 54, the owner, 2026-12-03).
bool blockTakesMachine(CompactBlockKind kind) => switch (kind) {
  CompactBlockKind.charts ||
  CompactBlockKind.alerts ||
  CompactBlockKind.processes => true,
  _ => false,
};

/// The colour the machine's state [appearance] gives a block that wears it:
/// red for a critical incident open, orange for a warning, and grey for none
/// and for a machine not measured, whose helper is silent or whose
/// monitoring is off. Green a day was taken back: «цвет блоков в спокойном
/// состоянии машины: вернуть серый» (task 85, the owner, 2026-12-04). The
/// status bar's incidents wear the same red and orange
/// (`WindowStatusBar`), so that a block and the sign say one colour; on the
/// light bar in the shades of the words beside them (task 506). By the
/// incidents alone: a hook waiting for the owner leaves it.
SectionHue machineHue(StatusAppearance appearance) => switch (appearance) {
  StatusAppearance.critical => SectionHue.red,
  StatusAppearance.warning => SectionHue.orange,
  StatusAppearance.healthy || StatusAppearance.disconnected => SectionHue.grey,
};

/// The window's choices of the blocks' colours ([WindowLayout.blockColours]),
/// how to change one, the session whose colour a block may wear, and the
/// machine's colour, handed down to the blocks of a side and their cards.
/// With no scope above, a block wears grey and its card offers no colours.
///
/// A block depends on its own kind only ([blockPaint]): a change of the
/// session in the centre rebuilds the blocks that wear the session's colour,
/// a change of the machine's state those that wear the machine's, and
/// leaves the others, which the panel keeps built on purpose, alone. What
/// offers the strip, a block's ⋯ and card, asks [of] and is rebuilt on any
/// change: it is small, and its robot and triangle wear the colours of now.
final class BlockColoursScope extends InheritedModel<CompactBlockKind> {
  const BlockColoursScope({
    super.key,
    required this.chosen,
    required this.onChoose,
    required this.session,
    this.machine = SectionHue.grey,
    required super.child,
  });

  final Map<CompactBlockKind, DrawerColour> chosen;

  /// Takes a choice for a block; `null` puts its grey back.
  final void Function(CompactBlockKind kind, DrawerColour? colour) onChoose;

  /// The session the centre shows, whose section's colour a block chosen to
  /// wear the session's colour wears; none for a page or a terminal with no
  /// agent.
  final String? session;

  /// The colour the machine's state gives now ([machineHue]), which a block
  /// chosen to wear the machine's colour wears.
  final SectionHue machine;

  /// The scope, rebuilding [context] on any change of it: for a block's card,
  /// whose robot wears the session's colour whatever the block wears.
  static BlockColoursScope? of(BuildContext context) =>
      InheritedModel.inheritFrom<BlockColoursScope>(context);

  @override
  bool updateShouldNotify(BlockColoursScope oldWidget) =>
      !mapEquals(chosen, oldWidget.chosen) ||
      onChoose != oldWidget.onChoose ||
      session != oldWidget.session ||
      machine != oldWidget.machine;

  @override
  bool updateShouldNotifyDependent(
    BlockColoursScope oldWidget,
    Set<CompactBlockKind> dependencies,
  ) => dependencies.any(
    (kind) =>
        chosen[kind] != oldWidget.chosen[kind] ||
        (chosen[kind]?.session ?? false) && session != oldWidget.session ||
        (chosen[kind]?.machine ?? false) && machine != oldWidget.machine,
  );
}

/// The paint the block of [kind] wears: the owner's choice, or the grey of
/// a section with none. The session's colour is that of the section the
/// session in the centre stands in, grey with none, as [sessionPaint] has
/// it; the machine's is [BlockColoursScope.machine].
SectionPaint blockPaint(BuildContext context, CompactBlockKind? kind) {
  if (kind == null) return defaultSectionPaint;
  final scope = InheritedModel.inheritFrom<BlockColoursScope>(
    context,
    aspect: kind,
  );
  final colour = scope?.chosen[kind];
  return switch (colour) {
    DrawerColour(session: true) => sessionPaint(context, scope?.session),
    DrawerColour(machine: true) when scope != null => SectionPaint(
      hue: scope.machine,
      step: 0,
      byOwner: true,
    ),
    DrawerColour(:final hue?) => SectionPaint(hue: hue, step: 0, byOwner: true),
    _ => defaultSectionPaint,
  };
}

/// The colours of the block of [kind] for its card and ⋯, under the places
/// it can go to: none with no [BlockColoursScope] above, or for the agents;
/// the machine's triangle for the blocks that tell of the machine
/// ([blockTakesMachine]). A press paints the block at once and leaves the
/// card open, the ring going to the colour taken, as in the card of
/// a section of the agents.
List<Widget> blockColourItems(BuildContext context, CompactBlockKind kind) {
  final scope = BlockColoursScope.of(context);
  if (scope == null || !blockTakesColour(kind)) return const [];
  final words = AppLocalizations.of(context)!;
  final chosen = scope.chosen[kind];
  final brightness = Theme.of(context).brightness;
  return [
    // The first colour stands where the words of the items over it do.
    Padding(
      key: Key('block-colours-${kind.name}'),
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
      child: PaletteStrip(
        place: kind,
        hueKey: (hue) => Key('block-colour-${kind.name}-${hue.name}'),
        ringed: switch (chosen) {
          null => defaultSectionPaint.hue,
          DrawerColour(:final hue?) => hue,
          _ => null,
        },
        onHue: (hue) => scope.onChoose(kind, DrawerColour.hue(hue)),
        session: (
          sign: (
            key: Key('block-colour-${kind.name}-session'),
            tooltip: words.drawerColourSession,
            onPressed: acted(
              Act(OwnerAction.colourChoice, place: kind, what: ActOf.session),
              () => scope.onChoose(kind, const DrawerColour.session()),
            )!,
          ),
          colour: sessionPaint(context, scope.session).colour(brightness),
          chosen: chosen?.session ?? false,
        ),
        machine: blockTakesMachine(kind)
            ? (
                sign: (
                  key: Key('block-colour-${kind.name}-machine'),
                  tooltip: words.blockColourMachine,
                  onPressed: acted(
                    Act(
                      OwnerAction.colourChoice,
                      place: kind,
                      what: ActOf.machine,
                    ),
                    () => scope.onChoose(kind, const DrawerColour.machine()),
                  )!,
                ),
                colour: sectionHueColour(scope.machine, brightness),
                chosen: chosen?.machine ?? false,
              )
            : null,
        reset: chosen == null
            ? null
            : (
                key: Key('block-colour-${kind.name}-default'),
                tooltip: words.drawerColourDefault,
                onPressed: acted(
                  Act(OwnerAction.colourChoice, place: kind, on: false),
                  () => scope.onChoose(kind, null),
                )!,
              ),
        // The card stays open over a press, and the strip is its widest line.
        holdsResetPlace: true,
      ),
    ),
  ];
}

/// The blocks' colours kept in a layout, read from [value]: a block this
/// build does not know, one that takes no colour, a colour it does not
/// know, and the machine's for a block that cannot wear it are dropped.
Map<CompactBlockKind, DrawerColour> blockColoursFromJson(Object? value) {
  if (value is! Map) return const {};
  return Map.unmodifiable({
    for (final MapEntry(:key, :value) in value.entries)
      if (compactBlockNamed(key) case final kind? when blockTakesColour(kind))
        if (DrawerColour.fromWire(value) case final colour?
            when blockTakesMachine(kind) || !colour.machine)
          kind: colour,
  });
}

/// [colours] as a layout keeps them.
Map<String, String> blockColoursToJson(
  Map<CompactBlockKind, DrawerColour> colours,
) => {
  for (final MapEntry(:key, :value) in colours.entries) key.name: value.wire,
};
