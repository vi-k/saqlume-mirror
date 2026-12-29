import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/core/model/settings.dart';
import 'package:saqlume/panel/blocks/agent_sections.dart';
import 'package:saqlume/shared/fnv.dart';

/// The headings standing directly under [parent], in the order they are drawn.
List<String> _labels(AgentSectionTree tree, [String? parent]) => [
  for (final section in tree.under(parent)) section.label,
];

void main() {
  group('fnv1a64', () {
    /// The published vectors: a fold made by one build has to be the fold the
    /// next one reads, so the hash is the standard one rather than whatever
    /// `String.hashCode` happens to be this year.
    test('matches the published vectors', () {
      expect(fnv1a64(''), 'cbf29ce484222325');
      expect(fnv1a64('a'), 'af63dc4c8601ec8c');
      expect(fnv1a64('foobar'), '85944171f73967e8');
    });

    /// The helper counts it too, for the settings file (task 565).
    test('is the helper\'s', () {
      final fixture = jsonDecode(
        File('protocol/fixtures/fnv1a64.json').readAsStringSync(),
      ) as Map<String, Object?>;
      expect({for (final text in fixture.keys) text: fnv1a64(text)}, fixture);
    });

    /// The helper takes letters, digits and `-_.:` and nothing else; a path has
    /// slashes, a tilde, spaces and whatever alphabet the owner names folders in.
    test('a folder fold is a name the helper accepts', () {
      final name = agentsFolderFold('~/development/my project/кир');
      expect(name, matches(RegExp(r'^agents_folder:[0-9a-f]{16}$')));
      expect(name, isNot(agentsFolderFold('~/development/my project')));
    });
  });

  group('AgentSectionTree', () {
    /// By the owner's word of 2026-10-14: «любая сессия должна показываться
    /// в своей папке. и без папки не должно быть сессий».
    test('one folder for everyone is one heading over them', () {
      final tree = AgentSectionTree.of(['~/d/tez', '~/d/tez', '~/d/tez']);

      expect(_labels(tree), ['tez']);
      expect(tree.sectionOf('~/d/tez'), '~/d/tez');
      expect(_labels(AgentSectionTree.of(['~/d/tez'])), ['tez']);
    });

    test('a folder with one family gets no heading of its own', () {
      final tree = AgentSectionTree.of(['~/d/my/solo', '~/d/codex']);

      expect(_labels(tree), ['d']);
      expect(tree.sectionOf('~/d/my/solo'), '~/d');
      expect(tree.at('~/d/my'), isNull);
      expect(tree.at('~/d/my/solo'), isNull);
    });

    /// The owner's case of 2026-10-14: codex and «что нового?» work in
    /// `~/development` itself — «должна быть папка development (0+2)». And the
    /// sections under the folder stand inside its heading, by his word of
    /// 2026-10-23: «пусть по умолчанию внутренние папки становятся разделами
    /// внутри». Until then they stood beside it.
    test('the block\'s own folder holds the sections under it', () {
      final tree = AgentSectionTree.of([
        '~/d',
        '~/d',
        '~/d/my/a',
        '~/d/my/b',
        '~/d/tez',
      ]);

      expect(tree.top, '~/d');
      expect(_labels(tree), ['d']);
      expect(_labels(tree, '~/d'), ['my']);
      expect(tree.sectionOf('~/d'), '~/d');
      expect(tree.sectionOf('~/d/tez'), '~/d');
      expect(tree.sectionOf('~/d/my/a'), '~/d/my');
      expect(tree.at('~/d')?.depth, 0);
      expect(tree.at('~/d/my')?.parent, '~/d');
      expect(tree.at('~/d/my')?.depth, 1);
      expect(tree.isWithin('~/d/my', '~/d'), isTrue);
      expect(tree.partsOf('~/d'), ['~/d/my']);
      expect(tree.isApart('~/d'), isFalse);
    });

    /// His word of 2026-10-23: «нужна кнопка, по которой родительскую папку
    /// можно сделать самостоятельной (отделить от дочерних)» — and then they
    /// stand «сначала родитель, затем дети, как они были внутри родителя».
    test('a folder set apart has the sections inside it stand after it', () {
      final tree = AgentSectionTree.of([
        '~/d/zz/a',
        '~/d/zz/a',
        '~/d/zz/b',
        '~/d/my/x',
        '~/d/my/y',
        '~/d/my',
        '~/d/my/z',
        '~/d/my/z',
        '~/d/my/k',
        '~/d/my/k',
      ], apart: {'~/d/my'}.contains);

      expect(_labels(tree, '~/d'), ['my', 'k', 'z', 'zz']);
      expect(tree.under('~/d/my'), isEmpty);
      expect(tree.at('~/d/my/k')?.parent, '~/d');
      expect(tree.at('~/d/my/k')?.depth, 1);
      expect(tree.isWithin('~/d/my/k', '~/d/my'), isFalse);
      expect(tree.sectionOf('~/d/my/k'), '~/d/my/k');
      expect(tree.sectionOf('~/d/my/x'), '~/d/my');
      expect(tree.partsOf('~/d/my'), ['~/d/my/k', '~/d/my/z']);
      expect(tree.isApart('~/d/my'), isTrue);
      expect(tree.isApart('~/d'), isFalse);
      // Who held each by its folders, set apart or not: what the card of a
      // section asks to take it back inside (task 409).
      expect(tree.holderOf('~/d/my/k'), '~/d/my');
      expect(tree.holderOf('~/d/my/z/'), '~/d/my');
      expect(tree.holderOf('~/d/my'), '~/d');
      expect(tree.holderOf('~/d'), isNull, reason: 'the top of the block');
      expect(tree.holderOf('~/d/my/x'), isNull, reason: 'no heading');
    });

    /// What it held goes on to the section it stands in, past a second one
    /// set apart, and in his order there.
    test('a folder set apart inside one set apart hands on to the next', () {
      final tree = AgentSectionTree.of([
        '~/d/a/b/x',
        '~/d/a/b/x',
        '~/d/a/b/y',
        '~/d/a/c',
        '~/d/a/c',
        '~/d/e',
        '~/d/e',
      ], apart: {'~/d', '~/d/a/b'}.contains);

      expect(_labels(tree), ['d', 'a', 'e']);
      expect(_labels(tree, '~/d/a'), ['b', 'x', 'c']);
    });

    /// Spelled from the section it stands in, a neighbour named like the
    /// block's own folder would leave that folder no name at all.
    test('the block\'s own folder keeps its name beside a namesake', () {
      final tree = AgentSectionTree.of([
        '~/d',
        '~/d/x/d',
        '~/d/x/d',
      ], apart: {'~/d'}.contains);

      expect(_labels(tree), ['d', 'x/d']);
      expect(_labels(AgentSectionTree.of(['~/d', '~/d/x/d', '~/d/x/d'])), [
        'd',
      ]);
    });

    /// With no folder all of them share there is no heading for what stands
    /// alone, and each family is headed by its own folder.
    test('with no folder in common a family alone is its own heading', () {
      final tree = AgentSectionTree.of(['/a/x', '~/d', '~/e/f', '~/e/g']);

      expect(tree.top, isNull);
      expect(_labels(tree), ['x', '~']);
      expect(_labels(tree, '~'), ['e']);
      expect(tree.sectionOf('/a/x'), '/a/x');
      expect(tree.sectionOf('~/d'), '~');
      expect(_labels(AgentSectionTree.of(['/a/x', '~/d'])), ['d', 'x']);
    });

    /// The owner's own example, 2026-10-12 18:20: `my/solo`, `my/scopo` and
    /// `my/enarche` open `my`, and a second session in `my/solo` opens `solo`
    /// inside it.
    test('three projects of one parent open the parent, and a second '
        'session in one of them opens it inside', () {
      final three = AgentSectionTree.of([
        '~/d/my/solo',
        '~/d/my/scopo',
        '~/d/my/enarche',
        '~/d',
      ]);
      expect(_labels(three), ['d']);
      expect(_labels(three, '~/d'), ['my']);
      expect(three.sectionOf('~/d/my/solo'), '~/d/my');
      expect(three.sectionOf('~/d'), '~/d');

      final four = AgentSectionTree.of([
        '~/d/my/solo',
        '~/d/my/solo',
        '~/d/my/scopo',
        '~/d/my/enarche',
        '~/d',
      ]);
      expect(_labels(four, '~/d'), ['my']);
      expect(_labels(four, '~/d/my'), ['solo']);
      expect(four.sectionOf('~/d/my/solo'), '~/d/my/solo');
      expect(four.sectionOf('~/d/my/scopo'), '~/d/my');
      expect(four.at('~/d/my')?.depth, 1);
      expect(four.under('~/d/my').single.depth, 2);
      expect(four.under('~/d/my').single.parent, '~/d/my');
    });

    /// `tez` holds nothing but `tez-taxi-monorepo`: two headings one inside
    /// the other would say the same thing twice.
    test('a chain with no fork is one heading, named by its last folder', () {
      final tree = AgentSectionTree.of([
        '~/d/tez/tez-taxi-monorepo',
        '~/d/tez/tez-taxi-monorepo',
        '~/d/my/kj',
      ]);

      expect(_labels(tree), ['d']);
      expect(_labels(tree, '~/d'), ['tez-taxi-monorepo']);
      expect(
        tree.sectionOf('~/d/tez/tez-taxi-monorepo'),
        '~/d/tez/tez-taxi-monorepo',
      );
    });

    test('two neighbours of one name are called by their chains', () {
      final tree = AgentSectionTree.of([
        '~/d/x/app',
        '~/d/x/app',
        '~/d/y/app',
        '~/d/y/app',
      ]);

      expect(_labels(tree, '~/d'), ['x/app', 'y/app']);
    });

    test('a session with no folder stands at the top', () {
      final tree = AgentSectionTree.of([null, '~/d/a', '~/d/a', '~/d/b']);

      expect(_labels(tree), ['d']);
      expect(_labels(tree, '~/d'), ['a']);
      expect(tree.sectionOf(null), isNull);
    });

    /// Until the owner orders them himself, which is the second step.
    test('neighbours stand by name, case aside', () {
      final tree = AgentSectionTree.of([
        '~/d/zeta',
        '~/d/zeta',
        '~/d/Beta',
        '~/d/Beta',
        '~/d/alpha',
        '~/d/alpha',
      ]);

      expect(_labels(tree, '~/d'), ['alpha', 'Beta', 'zeta']);
    });

    /// What the hold asks of a tree built before the session arrived.
    test('a folder that arrives later finds the deepest section above it', () {
      final tree = AgentSectionTree.of(['~/d/my/a', '~/d/my/b', '~/d/c']);

      expect(tree.sectionOf('~/d/my/new/deep'), '~/d/my');
      expect(
        tree.sectionOf('~/d/myself'),
        '~/d',
        reason: 'by folder, not by letters',
      );
      expect(tree.sectionOf('/elsewhere'), isNull);
      expect(tree.isWithin('~/d/my', '~/d/my'), isTrue);
      expect(tree.isWithin(null, '~/d/my'), isFalse);
    });

    /// The owner's word of 2026-10-22: a terminal's row says loud the folder
    /// of the deepest section it stands in — «~/development/saqlume/lib -
    /// выделяется saqlume (есть сессия в папке saqlume, но нет сессии в папке
    /// lib)».
    test('names a folder by the deepest folder of the block holding it', () {
      final tree = AgentSectionTree.of([
        '~/development',
        '~/development/my/a',
        '~/development/my/b',
        '~/development/my/saqlume',
        '~/development/my/saqlume',
      ]);

      expect(tree.namedDepthOf('~/development'), 2);
      expect(tree.namedDepthOf('~/development/my'), 3);
      expect(tree.namedDepthOf('~/development/my/saqlume'), 4);
      expect(tree.namedDepthOf('~/development/my/saqlume/lib'), 4);
      expect(tree.namedDepthOf('~/development/elsewhere'), 2, reason: 'top');
      expect(
        tree.namedDepthOf('~/development/my/a/lib'),
        4,
        reason: 'a session works in a, with no section of its own',
      );
      expect(tree.namedDepthOf('~'), 1, reason: 'held by nothing: its last');
      expect(tree.namedDepthOf('/opt/data'), 3);
    });

    test('a section is within every section above it', () {
      final tree = AgentSectionTree.of([
        '~/d/my/solo',
        '~/d/my/solo',
        '~/d/my/kj',
        '~/d/tez',
        '~/d/tez',
      ]);

      expect(tree.isWithin('~/d/my/solo', '~/d/my'), isTrue);
      expect(tree.isWithin('~/d/my', '~/d/my/solo'), isFalse);
      expect(tree.isWithin('~/d/tez', '~/d/my'), isFalse);
    });

    test('a trailing slash is the same folder', () {
      final tree = AgentSectionTree.of(['~/d/a/', '~/d/a', '~/d/b']);

      expect(_labels(tree), ['d']);
      expect(_labels(tree, '~/d'), ['a']);
      expect(tree.sectionOf('~/d/a/'), '~/d/a');
    });

    /// Outside the home folder the tree climbs to the root of the disk, and
    /// the root has a name of its own rather than nothing at all.
    test('folders on two sides of the disk keep their names', () {
      final tree = AgentSectionTree.of(['/tmp/a', '/tmp/b', '~/d', '~/e']);
      expect(_labels(tree), ['tmp', '~']);

      final forked = AgentSectionTree.of(['/a/x', '/b/y', '~/d', '~/e']);
      expect(_labels(forked), ['/', '~']);
      expect(forked.sectionOf('/a/x'), '/');
    });

    /// A folder with a section of the owner's in use stands as a heading even
    /// with one family in it, so that his section has somewhere to stand.
    test('a folder kept for the owner\'s section gets a heading alone', () {
      final tree = AgentSectionTree.of(
        ['~/d/tez', '~/d/my'],
        kept: {'~/d/tez'},
      );

      expect(_labels(tree), ['d']);
      expect(_labels(tree, '~/d'), ['tez']);
      expect(tree.sectionOf('~/d/tez'), '~/d/tez');
      expect(tree.at('~/d/tez')?.depth, 1);
      expect(tree.at('~/d/my'), isNull);
      expect(tree.top, '~/d');
    });

    test('a kept folder at the end of a chain is still one heading', () {
      final tree = AgentSectionTree.of(
        ['~/d/tez/tez-taxi-monorepo', '~/d/my/kj'],
        kept: {'~/d/tez/tez-taxi-monorepo'},
      );

      expect(_labels(tree), ['d']);
      expect(_labels(tree, '~/d'), ['tez-taxi-monorepo']);
    });

    /// By the owner's word of 2026-11-20: «нужно сделать возможность
    /// зафиксировать раздел проекта, даже когда в нём одна сессия или даже
    /// нет сессий».
    test('a pinned folder gets a heading with one family in it', () {
      final tree = AgentSectionTree.of(
        ['~/d/tez', '~/d/my', '~/d/my'],
        pinned: {'~/d/tez'},
      );

      expect(_labels(tree), ['d']);
      expect(_labels(tree, '~/d'), ['my', 'tez']);
      expect(tree.sectionOf('~/d/tez'), '~/d/tez');
    });

    test('a pinned folder with no family stands where a project would', () {
      final tree = AgentSectionTree.of(
        ['~/d/my', '~/d/my'],
        pinned: {'~/d/tez'},
      );

      expect(tree.top, '~/d');
      expect(_labels(tree), ['d']);
      expect(_labels(tree, '~/d'), ['my', 'tez']);
      expect(tree.at('~/d/tez')?.depth, 1);

      final alone = AgentSectionTree.of(const [], pinned: {'~/d/tez'});
      expect(_labels(alone), ['tez']);
      expect(alone.top, '~/d/tez');
    });

    test('a pinned folder takes no heading from a section inside it', () {
      final tree = AgentSectionTree.of(
        ['~/d/tez/app', '~/d/tez/app'],
        pinned: {'~/d/tez'},
      );

      expect(_labels(tree), ['tez']);
      expect(_labels(tree, '~/d/tez'), ['app']);
    });

    test('the block\'s own folder is the deepest one holding every family', () {
      final tree = AgentSectionTree.of(
        ['~/d/tez', '~/d/tez'],
        kept: {'~/d/tez'},
      );

      expect(_labels(tree), ['tez']);
      expect(tree.top, '~/d/tez');
      expect(AgentSectionTree.of(['~/d/tez']).top, '~/d/tez');
      expect(AgentSectionTree.of([null, null]).top, isNull);
      expect(AgentSectionTree.of([null, null]).under(null), isEmpty);
      expect(AgentSectionTree.of(['/a/x', '~/d']).top, isNull);
    });
  });

  group('the owner\'s sections', () {
    const regress = AgentSectionChoice(
      id: 's1',
      folder: '~/d/tez',
      name: 'регресс',
    );
    const urgent = AgentSectionChoice(
      id: 's2',
      folder: '~/d/tez',
      name: 'срочные',
    );

    List<String> ids(AgentPlaces places, [String? parent]) => [
      for (final place in places.under(parent)) place.id,
    ];

    test('a folder of one session with a section in use gets a heading', () {
      final tree = AgentSectionTree.of(
        ['~/d/tez', '~/d/my'],
        kept: {'~/d/tez'},
      );
      final places = AgentPlaces.of(tree: tree, sections: const [regress]);

      expect(ids(places), ['folder:~/d']);
      expect(ids(places, 'folder:~/d'), ['folder:~/d/tez']);
      expect(ids(places, 'folder:~/d/tez'), ['section:s1']);
      expect(places.placeOf('~/d/tez', section: 's1'), 'section:s1');
      expect(places.placeOf('~/d/tez'), 'folder:~/d/tez');
      final section = places.under('folder:~/d/tez').single;
      expect(section.depth, 2);
      expect(section.label, 'регресс');
      expect(section.fold, ownerSectionFold('s1'));
      expect(section.owners, isTrue);
      expect(places.at('folder:~/d/tez')?.fold, agentsFolderFold('~/d/tez'));
    });

    /// His word of 2026-10-23, over `development` jumping up and down the
    /// panel: «сделай единый механизм, чтобы не было разных мест в разных
    /// случаях». A session in `~/x` makes `~` the block's folder and
    /// `development` a section inside it; it keeps its place in his order.
    test('the block\'s own folder is ordered by its folder\'s name, a '
        'section or not', () {
      final order = [agentsFolderFold('~/d/my'), agentsFolderFold('~/d')];
      final heading = AgentPlaces.of(
        tree: AgentSectionTree.of([
          '~/d/tez',
          '~/d/tez',
          '~/d/my',
          '~/d/my',
          '~/d',
        ]),
        order: order,
      );
      final section = AgentPlaces.of(
        tree: AgentSectionTree.of([
          '~/d/tez',
          '~/d/tez',
          '~/d/my',
          '~/d/my',
          '~/d',
          '~/x',
        ], apart: (path) => path == '~' || path == '~/d'),
        order: order,
      );

      expect(heading.at('folder:~/d')?.fold, agentsFolderFold('~/d'));
      expect(section.at('folder:~/d')?.fold, agentsFolderFold('~/d'));
      expect(
        [for (final place in section.under(null)) place.id],
        ['folder:~/d/my', 'folder:~/d', 'folder:~', 'folder:~/d/tez'],
      );
    });

    /// The owner's word of 2026-10-22: «все самостоятельные терминалы
    /// объединить в раздел, который также можно будет свободно перемещать».
    test('the terminals stand first at the top until his order moves them', () {
      final tree = AgentSectionTree.of(
        ['~/d/tez', '~/d/my'],
        kept: {'~/d/tez'},
        apart: {'~/d'}.contains,
      );
      final first = AgentPlaces.of(tree: tree, terminals: 'Terminals');
      expect(ids(first), [
        agentsTerminalsPlace,
        'folder:~/d',
        'folder:~/d/tez',
      ]);
      final place = first.at(agentsTerminalsPlace)!;
      expect(place.fold, agentsTerminalsFold);
      expect(place.label, 'Terminals');
      expect(place.depth, 0);
      expect(place.parent, isNull);
      expect(first.placeOf('~/d/tez'), 'folder:~/d/tez');

      final moved = AgentPlaces.of(
        tree: tree,
        terminals: 'Terminals',
        order: [
          first.at('folder:~/d')!.fold,
          agentsTerminalsFold,
          first.at('folder:~/d/tez')!.fold,
        ],
      );
      expect(ids(moved), [
        'folder:~/d',
        agentsTerminalsPlace,
        'folder:~/d/tez',
      ]);
      expect(ids(AgentPlaces.of(tree: tree)), ['folder:~/d', 'folder:~/d/tez']);

      // An order made before there were terminals does not name them: they
      // stand first all the same, not after all he named.
      final before = AgentPlaces.of(
        tree: tree,
        terminals: 'Terminals',
        order: [first.at('folder:~/d/tez')!.fold, first.at('folder:~/d')!.fold],
      );
      expect(ids(before), [
        agentsTerminalsPlace,
        'folder:~/d/tez',
        'folder:~/d',
      ]);
    });

    test('the sections of the block\'s own folder stand under its heading', () {
      final tree = AgentSectionTree.of(
        ['~/d/tez', '~/d/tez'],
        kept: {'~/d/tez'},
      );
      expect(tree.top, '~/d/tez');
      final places = AgentPlaces.of(tree: tree, sections: const [regress]);

      expect(ids(places), ['folder:~/d/tez']);
      expect(ids(places, 'folder:~/d/tez'), ['section:s1']);
      expect(places.at('section:s1')?.depth, 1);
      expect(places.placeOf('~/d/tez', section: 's1'), 'section:s1');
      expect(places.placeOf('~/d/tez'), 'folder:~/d/tez');
    });

    test('a section of another folder is no place for the session', () {
      final tree = AgentSectionTree.of(
        ['~/d/tez', '~/d/my', '~/d/my'],
        kept: {'~/d/tez'},
      );
      final places = AgentPlaces.of(tree: tree, sections: const [regress]);

      expect(ids(places, 'folder:~/d/tez'), ['section:s1']);
      expect(places.placeOf('~/d/my', section: 's1'), 'folder:~/d/my');
      expect(places.placeOf('~/d/tez', section: 'deleted'), 'folder:~/d/tez');
    });

    test('subfolders by name, then the owner\'s sections as made', () {
      final tree = AgentSectionTree.of(
        [
          '~/d/tez/b',
          '~/d/tez/b',
          '~/d/tez/a',
          '~/d/tez/a',
          '~/d/tez',
          '~/d/my',
        ],
        kept: {'~/d/tez'},
      );
      final places = AgentPlaces.of(
        tree: tree,
        sections: const [urgent, regress],
      );

      expect(ids(places, 'folder:~/d/tez'), [
        'folder:~/d/tez/a',
        'folder:~/d/tez/b',
        'section:s2',
        'section:s1',
      ]);
    });

    test('his order first, the rest after it as they would stand', () {
      final tree = AgentSectionTree.of(
        [
          '~/d/tez/b',
          '~/d/tez/b',
          '~/d/tez/a',
          '~/d/tez/a',
          '~/d/tez',
          '~/d/my',
        ],
        kept: {'~/d/tez'},
      );
      final places = AgentPlaces.of(
        tree: tree,
        sections: const [urgent, regress],
        order: [ownerSectionFold('s1'), agentsFolderFold('~/d/tez/b')],
      );

      expect(ids(places, 'folder:~/d/tez'), [
        'section:s1',
        'folder:~/d/tez/b',
        'folder:~/d/tez/a',
        'section:s2',
      ]);
    });

    test('a place inside a section is within it, and within what holds it', () {
      final tree = AgentSectionTree.of(
        ['~/d/tez', '~/d/my', '~/d/my'],
        kept: {'~/d/tez'},
      );
      final places = AgentPlaces.of(tree: tree, sections: const [regress]);

      expect(places.isWithin('section:s1', 'folder:~/d/tez'), isTrue);
      expect(places.isWithin('section:s1', 'section:s1'), isTrue);
      expect(places.isWithin('section:s1', 'folder:~/d/my'), isFalse);
      expect(places.isWithin(null, 'folder:~/d/tez'), isFalse);
    });

    test('the menu offers every section of the folder, the empty ones too', () {
      final tree = AgentSectionTree.of(['~/d/tez', '~/d/my']);
      final places = AgentPlaces.of(
        tree: tree,
        sections: const [regress, urgent],
      );

      expect(places.sectionsOf('~/d/tez').map((s) => s.id), ['s1', 's2']);
      expect(places.sectionsOf('~/d/my'), isEmpty);
      expect(ids(places), isNot(contains('section:s1')));
    });
  });
}
