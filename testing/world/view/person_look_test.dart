import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/world/sim/preset.dart';
import 'package:saqlume/world/view/person_look.dart';

void main() {
  test(
    'environment changes dress while personal variations stay repeatable',
    () {
      expect(
        PersonLook.forPreset(Preset.tundra, 7).climate,
        PersonClimate.cold,
      );
      expect(PersonLook.forPreset(Preset.jungle, 7).climate, PersonClimate.hot);
      expect(PersonLook.forPreset(Preset.desert, 7).climate, PersonClimate.dry);
      expect(
        PersonLook.forPreset(Preset.broadleaf, 7).climate,
        PersonClimate.mild,
      );
      for (final p in Preset.values) {
        final skins = <int>{}, clothes = <int>{};
        for (var id = 0; id < 20; id++) {
          final a = PersonLook.forPreset(p, id),
              b = PersonLook.forPreset(p, id);
          expect(a.skin, b.skin);
          expect(a.hide, b.hide);
          expect(a.hairStyle, b.hairStyle);
          skins.add(a.skin.toARGB32());
          clothes.add(a.hide.toARGB32());
        }
        expect(skins.length, greaterThan(2));
        expect(clothes.length, greaterThan(2));
      }
    },
  );
}
