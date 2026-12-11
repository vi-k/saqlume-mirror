/// The colour each section of the agents block is drawn in.
///
/// By the owner's word of 2026-10-21: «не только заголовку, а всему разделу.
/// чтобы пользователю проще было ориентироваться» — a mark of the project, found
/// by eye without reading the name. Grey until he picks one, as a section was
/// drawn before: «добавь серый, чтобы был вариант, похожий на предыдущий. и он
/// пусть будет по умолчанию. т.е. убери случайный выбор цвета для папки».
/// Worked out here from the tree of places and what the settings hold, so that
/// the window and the compact panel draw one answer from one snapshot. See
/// `docs/records/2026-10-21-section-colours-design.md`.
library;

import 'dart:ui';

import '../../core/model/settings.dart';

/// The colours of the set, in the order the owner is offered them: grey, and
/// twelve around the wheel — «надо больше разнообразия в цветах», and then
/// «зелёный добавь» — and the same twelve muted, a second row under the first:
/// «второй ряд — приглушённые, делай» (task 54, the owner, 2026-12-03). The
/// settings keep the name, never the colour: the theme picks the shade, and a
/// choice outlives a new one. A build before the muted row reads one of its
/// names as nothing stored, and draws grey.
enum SectionHue {
  grey,
  red,
  orange,
  yellow,
  lime,
  green,
  teal,
  sky,
  blue,
  indigo,
  violet,
  magenta,
  pink,
  mutedRed,
  mutedOrange,
  mutedYellow,
  mutedLime,
  mutedGreen,
  mutedTeal,
  mutedSky,
  mutedBlue,
  mutedIndigo,
  mutedViolet,
  mutedMagenta,
  mutedPink;

  /// Whether it is of the second row: a hue of the first with less colour.
  /// There is no muted grey: it would be the grey.
  bool get muted => index > pink.index;

  /// The hue of the second row under it: itself for the grey and for one
  /// of that row already.
  SectionHue get mutedOne =>
      muted || this == grey ? this : SectionHue.values[index + pink.index];
}

/// The colour a settings key names, or `null` for a key this build does not
/// know — which reads as nothing stored.
SectionHue? sectionHueNamed(String key) {
  for (final hue in SectionHue.values) {
    if (hue.name == key) return hue;
  }
  return null;
}

/// The shade of [hue] on a [ground] of the theme. Grey is a colour like the
/// rest, by the owner's word of 2026-10-21: «серый должен быть полноценным
/// цветом. т.е. у заголовка должен быть другой цвет фона».
///
/// The dark ones stand 3.7 to 7.1 from the ground of a section. The light ones
/// are the same hues, darkened until they stand 4.5 from a light section's
/// ground. The muted row keeps [mutedChroma] of the first row's saturation in
/// HSL at the same lightness; its light blue, indigo and violet, which that
/// left nearer the ground, are darkened until they stand 4.5 from the same
/// ground too.
Color sectionHueColour(SectionHue hue, Brightness ground) =>
    switch ((hue, ground)) {
      (SectionHue.grey, Brightness.dark) => const Color(0xFF7A7A7A),
      (SectionHue.red, Brightness.dark) => const Color(0xFFE5534B),
      (SectionHue.orange, Brightness.dark) => const Color(0xFFE8833A),
      (SectionHue.yellow, Brightness.dark) => const Color(0xFFD9B23A),
      (SectionHue.lime, Brightness.dark) => const Color(0xFF8DC63F),
      (SectionHue.green, Brightness.dark) => const Color(0xFF3FB950),
      (SectionHue.teal, Brightness.dark) => const Color(0xFF2BB5A8),
      (SectionHue.sky, Brightness.dark) => const Color(0xFF39A9DB),
      (SectionHue.blue, Brightness.dark) => const Color(0xFF4C7FE8),
      (SectionHue.indigo, Brightness.dark) => const Color(0xFF7A6FF0),
      (SectionHue.violet, Brightness.dark) => const Color(0xFFA66EE8),
      (SectionHue.magenta, Brightness.dark) => const Color(0xFFD563C8),
      (SectionHue.pink, Brightness.dark) => const Color(0xFFE8679A),
      (SectionHue.grey, Brightness.light) => const Color(0xFF767676),
      (SectionHue.red, Brightness.light) => const Color(0xFFD0271E),
      (SectionHue.orange, Brightness.light) => const Color(0xFFAB5314),
      (SectionHue.yellow, Brightness.light) => const Color(0xFF826819),
      (SectionHue.lime, Brightness.light) => const Color(0xFF527523),
      (SectionHue.green, Brightness.light) => const Color(0xFF2A7A35),
      (SectionHue.teal, Brightness.light) => const Color(0xFF1C776F),
      (SectionHue.sky, Brightness.light) => const Color(0xFF1C739A),
      (SectionHue.blue, Brightness.light) => const Color(0xFF2664E3),
      (SectionHue.indigo, Brightness.light) => const Color(0xFF6053ED),
      (SectionHue.violet, Brightness.light) => const Color(0xFF8B42E1),
      (SectionHue.magenta, Brightness.light) => const Color(0xFFB631A6),
      (SectionHue.pink, Brightness.light) => const Color(0xFFCD1F64),
      (SectionHue.mutedRed, Brightness.dark) => const Color(0xFFB87B78),
      (SectionHue.mutedOrange, Brightness.dark) => const Color(0xFFB68B6C),
      (SectionHue.mutedYellow, Brightness.dark) => const Color(0xFFAB9B68),
      (SectionHue.mutedLime, Brightness.dark) => const Color(0xFF879F66),
      (SectionHue.mutedGreen, Brightness.dark) => const Color(0xFF62966A),
      (SectionHue.mutedTeal, Brightness.dark) => const Color(0xFF538D88),
      (SectionHue.mutedSky, Brightness.dark) => const Color(0xFF6897AC),
      (SectionHue.mutedBlue, Brightness.dark) => const Color(0xFF798FBB),
      (SectionHue.mutedIndigo, Brightness.dark) => const Color(0xFF9994CB),
      (SectionHue.mutedViolet, Brightness.dark) => const Color(0xFFA991C5),
      (SectionHue.mutedMagenta, Brightness.dark) => const Color(0xFFB484AE),
      (SectionHue.mutedPink, Brightness.dark) => const Color(0xFFC38CA2),
      (SectionHue.mutedRed, Brightness.light) => const Color(0xFF9C5552),
      (SectionHue.mutedOrange, Brightness.light) => const Color(0xFF7F5A40),
      (SectionHue.mutedYellow, Brightness.light) => const Color(0xFF645937),
      (SectionHue.mutedLime, Brightness.light) => const Color(0xFF4F5D3B),
      (SectionHue.mutedGreen, Brightness.light) => const Color(0xFF416346),
      (SectionHue.mutedTeal, Brightness.light) => const Color(0xFF365D59),
      (SectionHue.mutedSky, Brightness.light) => const Color(0xFF416575),
      (SectionHue.mutedBlue, Brightness.light) => const Color(0xFF526BA0),
      (SectionHue.mutedIndigo, Brightness.light) => const Color(0xFF6A62B2),
      (SectionHue.mutedViolet, Brightness.light) => const Color(0xFF7E5CA9),
      (SectionHue.mutedMagenta, Brightness.light) => const Color(0xFF8F5889),
      (SectionHue.mutedPink, Brightness.light) => const Color(0xFF9B516E),
    };

/// How much of its colour a hue of the muted row keeps: its shade is the
/// first row's with this much of the saturation in HSL, as on the sheet the
/// owner chose it from (`palette-rows.png` in task 54), and a section's ground
/// and heading's band in it keep this much of their chroma ([isMutedTint]).
const double mutedChroma = 0.42;

/// Whether [tint] is the colour of a section in a hue of the muted row, at
/// its own step or one a nested section stands on ([SectionPaint.colour]):
/// what a section's ground and band, which take only [Color]s, ask to keep
/// [mutedChroma] of their chroma. Every place that wears a section's colour
/// draws it from a [SectionPaint], so that the set is all there is.
bool isMutedTint(Color tint) => _mutedTints.contains(tint.toARGB32());

/// The colours a section in [hue] stands in on [ground], at its own step and
/// every one a nested section takes, up to the first that repeats the one
/// before: every step below it keeps it ([SectionPaint.colour]).
Iterable<int> _stepsOf(SectionHue hue, Brightness ground) sync* {
  int? last;
  for (var step = 0; ; step++) {
    final colour = SectionPaint(
      hue: hue,
      step: step,
      byOwner: false,
    ).colour(ground).toARGB32();
    if (colour == last) return;
    yield last = colour;
  }
}

final Set<int> _mutedTints = {
  for (final hue in SectionHue.values)
    if (hue.muted)
      for (final ground in Brightness.values) ..._stepsOf(hue, ground),
};

/// How far a section's name and sign stand from its colour toward white on
/// the dark ground.
const double _brighterWords = 0.35;

/// How one section is coloured: a colour of the set, and how many steps it
/// stands from the section that chose it.
class SectionPaint {
  const SectionPaint({
    required this.hue,
    required this.step,
    required this.byOwner,
  });

  final SectionHue hue;

  /// Nought for a section whose colour is its own; one more for each level a
  /// nested section stands below it — «немного менять цвет для вложенных
  /// папок», the way the grey of a nested section stood a step lighter.
  final int step;

  /// Whether the owner chose this section's colour, which the circle on its
  /// heading shows filled.
  final bool byOwner;

  /// The paint of a section inside this one that has no colour of its own:
  /// this colour a step on ([paintSections]). A task in its epic on the
  /// tracker's blocks and at the top of the Conversation wears it too, as a
  /// section inside another (task 260).
  SectionPaint get nested =>
      SectionPaint(hue: hue, step: step + 1, byOwner: false);

  /// The colour drawn, a step lighter on the dark ground and darker on the
  /// light one for each level below its own, up to [_deepest] of the way to
  /// white or black. Six deep on the dark ground and seven on the light the
  /// steps went all the way: the colour had no hue left, the section's
  /// ground was laid in it as in the grey and stood nearer the panel than
  /// its parent's.
  Color colour(Brightness ground) {
    final base = sectionHueColour(hue, ground);
    if (step == 0) return base;
    return switch (ground) {
      Brightness.dark => Color.lerp(
        base,
        const Color(0xFFFFFFFF),
        (0.18 * step).clamp(0.0, _deepest),
      )!,
      Brightness.light => Color.lerp(
        base,
        const Color(0xFF000000),
        (0.15 * step).clamp(0.0, _deepest),
      )!,
    };
  }

  /// How far toward white or black the colour of a section nested deepest
  /// goes. The steps reach it from the sixth on the dark ground and the
  /// seventh on the light: the fifth and sixth come short of it by a hair of
  /// floating point, a unit of a channel in some colours.
  static const double _deepest = 0.9;

  /// What the section's name and sign are written in: its colour, brighter
  /// on the dark ground than its band and frame. The owner's word of
  /// 2026-10-21, «цвет текста и значка ярче».
  Color words(Brightness ground) => switch (ground) {
    Brightness.dark => Color.lerp(
      colour(ground),
      const Color(0xFFFFFFFF),
      _brighterWords,
    )!,
    Brightness.light => colour(ground),
  };

  @override
  bool operator ==(Object other) =>
      other is SectionPaint &&
      other.hue == hue &&
      other.step == step &&
      other.byOwner == byOwner;

  @override
  int get hashCode => Object.hash(hue, step, byOwner);
}

/// The colour of every place of the agents block, by its fold name.
///
/// [top] names the places at the top, [parentOf] the parent of every nested
/// place. A place shows the owner's colour as it is; else a place at the top
/// is grey, and a nested one shows its parent's a step on.
/// The paint of a section the owner gave no colour: grey, a step from
/// nothing. A section at the top with no colour of his wears it, and so does
/// the name of a session the Agents block has not placed
/// ([sessionNameColour]).
const defaultSectionPaint = SectionPaint(
  hue: SectionHue.grey,
  step: 0,
  byOwner: false,
);

Map<String, SectionPaint> paintSections({
  required List<String> top,
  required Map<String, String?> parentOf,
  required List<SectionColourEntry> stored,
}) {
  final owners = <String, SectionHue>{
    for (final entry in stored) entry.name: ?sectionHueNamed(entry.colour),
  };

  const grey = defaultSectionPaint;
  final paints = <String, SectionPaint>{
    for (final name in top)
      name: switch (owners[name]) {
        final hue? => SectionPaint(hue: hue, step: 0, byOwner: true),
        null => grey,
      },
  };

  // A parent named nowhere, or a loop a tree should not have, ends in grey
  // rather than taking the panel down.
  SectionPaint nested(String name, Set<String> seen) {
    if (paints[name] case final paint?) return paint;
    final SectionPaint paint;
    if (owners[name] case final hue?) {
      paint = SectionPaint(hue: hue, step: 0, byOwner: true);
    } else if (parentOf[name] case final parent? when seen.add(parent)) {
      paint = nested(parent, seen).nested;
    } else {
      paint = grey;
    }
    return paints[name] = paint;
  }

  for (final name in parentOf.keys) {
    nested(name, {name});
  }
  return paints;
}
