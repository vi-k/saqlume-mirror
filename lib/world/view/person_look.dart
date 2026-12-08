import 'dart:ui';

import '../sim/preset.dart';

/// Artistic clothing groups for the World's environments, not ethnic labels.
enum PersonClimate { cold, mild, hot, dry }

/// Stable visual variation, independent of simulation randomness and movement.
final class PersonLook {
  const PersonLook({
    this.climate = PersonClimate.mild,
    this.skin = const Color(0xffb77c54),
    this.hide = const Color(0xff967650),
    this.hair = const Color(0xff30261e),
    this.hairStyle = 0,
  });

  factory PersonLook.forPreset(Preset preset, int id) {
    final climate = switch (preset) {
      Preset.tundra || Preset.taiga || Preset.highlands => PersonClimate.cold,
      Preset.jungle ||
      Preset.savanna ||
      Preset.volcanicIsland => PersonClimate.hot,
      Preset.desert ||
      Preset.drySubtropics ||
      Preset.delta => PersonClimate.dry,
      _ => PersonClimate.mild,
    };
    final h = (id * 37 ^ (id >> 3)) & 0xffff;
    final skins = switch (climate) {
      PersonClimate.cold => const [
        0xffc59470,
        0xffb6815b,
        0xff9c6847,
        0xffd2a17d,
      ],
      PersonClimate.mild => const [
        0xffba8057,
        0xffd09c76,
        0xff93603e,
        0xffad734d,
      ],
      PersonClimate.hot => const [
        0xff74492f,
        0xff945d3b,
        0xff563723,
        0xff804b2e,
      ],
      PersonClimate.dry => const [
        0xff9b6844,
        0xffb78053,
        0xff7c5034,
        0xffa8734b,
      ],
    };
    final hides = switch (climate) {
      PersonClimate.cold => const [
        0xff87715b,
        0xffa18b70,
        0xff6e6559,
        0xffaa957c,
      ],
      PersonClimate.mild => const [
        0xff9b764e,
        0xffac8c61,
        0xff80603f,
        0xffa77a4d,
      ],
      PersonClimate.hot => const [
        0xffb69b64,
        0xff9b7744,
        0xffb08a51,
        0xff8d6940,
      ],
      PersonClimate.dry => const [
        0xffc5ae82,
        0xffb29b73,
        0xffd0ba91,
        0xffa88c61,
      ],
    };
    return PersonLook(
      climate: climate,
      skin: Color(skins[h % 4]),
      hide: Color(hides[(h ~/ 5) % 4]),
      hair: Color(
        const [0xff29221b, 0xff3b2d21, 0xff231e19, 0xff4b3525][(h ~/ 3) % 4],
      ),
      hairStyle: (h ~/ 7) % 3,
    );
  }

  final PersonClimate climate;
  final Color skin, hide, hair;
  final int hairStyle;
}
