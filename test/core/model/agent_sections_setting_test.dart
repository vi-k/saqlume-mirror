import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/core/model/settings.dart';

/// The sections the owner makes inside a folder of his sessions, where his
/// sessions stand in them, and the order of neighbouring sections.
///
/// Read here and never written back: the helper writes them on their own
/// narrow routes and keeps them through a whole write of the settings, so a
/// window that opened before a move in the panel cannot undo it. See
/// `docs/records/2026-10-12-sections-in-the-agents-block-design.md`.
void main() {
  const regress = AgentSectionChoice(
    id: 's1',
    folder: '~/d/tez',
    name: 'регресс',
  );

  test('absent means no sections and nobody placed', () {
    final settings = Settings.fromJson(const {'sleep_mode': 'off'});

    expect(settings.agentSections, isEmpty);
    expect(settings.sessionSections, isEmpty);
    expect(settings.sectionOrder, isEmpty);
  });

  test('the three fields are read as the helper wrote them', () {
    final settings = Settings.fromJson(const {
      'sleep_mode': 'off',
      'agent_sections': [
        {'id': 's1', 'folder': '~/d/tez', 'name': 'регресс'},
      ],
      'session_sections': {'process_X-1': 's1'},
      'section_order': ['agents_section:s1', 'agents_folder:85'],
    });

    expect(settings.agentSections, [regress]);
    expect(settings.sessionSections, {'process_X-1': 's1'});
    expect(settings.sectionOrder, ['agents_section:s1', 'agents_folder:85']);
  });

  test('anything unreadable is dropped and the rest kept', () {
    final settings = Settings.fromJson(const {
      'sleep_mode': 'off',
      'agent_sections': [
        {'id': 's1', 'folder': '~/d/tez', 'name': 'регресс'},
        {'id': 's2', 'folder': '~/d/tez'},
        'not a section',
      ],
      'session_sections': {'a': 's1', 'b': 7},
      'section_order': ['agents_section:s1', 7, null],
    });

    expect(settings.agentSections, [regress]);
    expect(settings.sessionSections, {'a': 's1'});
    expect(settings.sectionOrder, ['agents_section:s1']);
  });

  // The helper never writes one id twice, but a file edited by hand can: two
  // sections of one id are two grounds and two menu items under one key, and
  // a repeated key takes the whole panel down.
  test('a section whose id came already is dropped', () {
    final settings = Settings.fromJson(const {
      'sleep_mode': 'off',
      'agent_sections': [
        {'id': 's1', 'folder': '~/d/tez', 'name': 'регресс'},
        {'id': 's1', 'folder': '~/d/tez', 'name': 'спринт'},
        {'id': 's1', 'folder': '~/d/my', 'name': 'регресс'},
      ],
    });

    expect(settings.agentSections, [regress]);
  });

  test('a whole write leaves the sections to the helper', () {
    final settings = Settings.fromJson(const {
      'sleep_mode': 'off',
      'agent_sections': [
        {'id': 's1', 'folder': '~/d/tez', 'name': 'регресс'},
      ],
      'session_sections': {'a': 's1'},
      'section_order': ['agents_section:s1'],
    });

    expect(settings.toJson().keys, isNot(contains('agent_sections')));
    expect(settings.toJson().keys, isNot(contains('session_sections')));
    expect(settings.toJson().keys, isNot(contains('section_order')));
  });

  group('section colours', () {
    const owners = SectionColourEntry(name: 'agents_folder:85', colour: 'sea');

    test('absent means none', () {
      final settings = Settings.fromJson(const {'sleep_mode': 'off'});

      expect(settings.sectionColours, isEmpty);
    });

    test('are read as the helper wrote them, in order', () {
      final settings = Settings.fromJson(const {
        'sleep_mode': 'off',
        'section_colours': [
          {'name': 'agents_section:s1', 'colour': 'red'},
          {'name': 'agents_folder:85', 'colour': 'sea'},
        ],
      });

      expect(settings.sectionColours, [
        const SectionColourEntry(name: 'agents_section:s1', colour: 'red'),
        owners,
      ]);
    });

    /// A helper of an older build still sends the colours the panel once
    /// gave on its own, marked apart from the owner's.
    test('the panel\'s own colours of an older helper are not read', () {
      final settings = Settings.fromJson(const {
        'sleep_mode': 'off',
        'section_colours': [
          {'name': 'agents_folder:85', 'colour': 'rose', 'by_owner': false},
          {'name': 'agents_folder:85', 'colour': 'sea', 'by_owner': true},
        ],
      });

      expect(settings.sectionColours, [owners]);
    });

    test('a misshapen entry is dropped and the rest kept', () {
      final settings = Settings.fromJson(const {
        'sleep_mode': 'off',
        'section_colours': [
          {'name': 'agents_folder:85', 'colour': 'sea'},
          {'name': 'agents_folder:86'},
          {'name': 'agents_folder:87', 'colour': 7},
          'not an entry',
        ],
      });

      expect(settings.sectionColours, [owners]);
    });

    test('a whole write leaves them to the helper', () {
      final settings = const Settings(sleepMode: SleepMode.off)
          .copyWith(sectionColours: const [owners]);

      expect(settings.toJson().keys, isNot(contains('section_colours')));
    });

    test('ride copyWith and count as identity', () {
      const base = Settings(sleepMode: SleepMode.off);
      final coloured = base.copyWith(sectionColours: const [owners]);

      expect(coloured.copyWith(telegramEnabled: true).sectionColours, [owners]);
      expect(coloured == base, isFalse);
      expect(coloured.hashCode == base.hashCode, isFalse);
      expect(coloured, base.copyWith(sectionColours: const [owners]));
    });

    test('an entry goes to the wire as it came', () {
      expect(owners.toJson(), {'name': 'agents_folder:85', 'colour': 'sea'});
      expect(SectionColourEntry.fromJson(owners.toJson()), owners);
    });
  });

  test('the fields ride copyWith and count as identity', () {
    const base = Settings(sleepMode: SleepMode.off);
    final placed = base.copyWith(
      agentSections: const [regress],
      sessionSections: const {'a': 's1'},
      sectionOrder: const ['agents_section:s1'],
    );

    final carried = placed.copyWith(telegramEnabled: true);
    expect(carried.agentSections, [regress]);
    expect(carried.sessionSections, {'a': 's1'});
    expect(carried.sectionOrder, ['agents_section:s1']);
    for (final other in [
      base.copyWith(agentSections: const [regress]),
      base.copyWith(sessionSections: const {'a': 's1'}),
      base.copyWith(sectionOrder: const ['agents_section:s1']),
    ]) {
      expect(other == base, isFalse);
      expect(other.hashCode == base.hashCode, isFalse);
    }
    expect(
      base.copyWith(sessionSections: const {'a': 's1', 'b': 's1'}),
      base.copyWith(sessionSections: const {'b': 's1', 'a': 's1'}),
    );
  });
}
