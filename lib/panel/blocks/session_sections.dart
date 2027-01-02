import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show Theme;

import '../../core/model/settings.dart' show SectionColourEntry;
import '../../window/session_decisions.dart' show SessionDecision;
import '../compact_block.dart' show RowCardActions;
import 'agent_sections.dart' show agentsTerminalsFold;
import 'agents_block.dart' show StartedSessions;
import 'section_colours.dart';

/// The section of the Agents block a session stands in, as far as its colours
/// go: the section's paint and how many sections it stands inside.
typedef SessionSection = ({SectionPaint paint, int depth});

/// What a session's card needs from the Agents block when it opens outside
/// it: the buttons the session's row hands its card, none where the row has
/// none, the folder every session on screen works under, which the card
/// writes quieter, whether the session has finished
/// (`PanelHost.hasFinished`), what it waits for the owner's decision on
/// (`PanelHost.decisionsOf`), and the sessions it started, if any. See
/// [SessionCardsOf].
typedef SessionCardParts = ({
  RowCardActions? actions,
  String commonRoot,
  bool finished,
  List<SessionDecision> decisions,
  StartedSessions? started,
});

/// The section every session stands in, by the session's id, as the Agents
/// block last laid them out. The block works the sections and their colours
/// out from what only it holds — the folders, the owner's sections, the order
/// they stand in — and tells them here, so that what stands elsewhere in the
/// window can wear a session's colours: the line of state, «сделай цвета
/// статуса как раздела в Агентах» (the owner, 2026-11-09).
final class SessionSections extends ValueNotifier<Map<String, SessionSection>> {
  SessionSections() : super(const {});

  /// The sessions the owner stopped watching, as the block last told them:
  /// a row of one wears what he pressed rather than what it does, and so
  /// does the session's sign in the line of state.
  Set<String> get muted => _muted;
  Set<String> _muted = const {};

  /// Takes [sections] and [muted] when they differ from the ones held: the
  /// block tells them on every build, and most builds move nothing.
  void take(
    Map<String, SessionSection> sections, {
    Set<String> muted = const {},
  }) {
    final mutedMoved = !setEquals(muted, _muted);
    if (mutedMoved) _muted = Set.unmodifiable(muted);
    if (!mapEquals(sections, value)) {
      value = sections;
    } else if (mutedMoved) {
      notifyListeners();
    }
  }

  /// The colour of the Agents block's section of terminals, which the strip
  /// over a console's terminal wears: «цвет для всей плашки заголовка
  /// возьми из раздела терминалов» (TODO.md, the owner's, 2026-11-11). The
  /// window reads it from the settings, see [terminalsPaint]: the strip
  /// stands whether the panel shows the section or not.
  SectionPaint get terminals => _terminals;
  SectionPaint _terminals = defaultSectionPaint;

  /// Takes [paint] for [terminals], telling the ones listening only when it
  /// differs.
  void paintTerminals(SectionPaint paint) {
    if (paint == _terminals) return;
    _terminals = paint;
    notifyListeners();
  }

  /// The sessions whose card offers a «+» like them, as the Agents block
  /// last laid them out: one standing under a heading of another folder than
  /// its own, which has no «+» of its own to start one there. The card over
  /// the session's name in the line of state ([SessionCardsOf]) offers it on
  /// the same ones. A plain field rather than part of [value]: the card reads
  /// it as it is drawn, and nothing is rebuilt when it is set.
  Set<String> likeable = const {};

  /// The sessions whose card offers «Make it a section», as the Agents block
  /// last laid them out, each with the folder it would pin: the folder of
  /// its project when no section of that folder holds it (task 41, Г1).
  Map<String, String> sectionable = const {};
}

/// What answers for the cards of sessions by id: the window's
/// (`SessionHeldCards`), which it holds over its line of state.
abstract interface class SessionCardsOf {
  /// The parts of the card of session [session]; none for a session the
  /// window does not know.
  SessionCardParts? partsOf(String session);
}

/// Hands [cards] down to the card over the session's name in the window's
/// line of state: «при наведении на название сессии в статусе
/// открывать карточку как в агентах» (the owner, 2026-11-09).
final class SessionCardsScope extends InheritedWidget {
  const SessionCardsScope({
    super.key,
    required this.cards,
    required super.child,
  });

  final SessionCardsOf cards;

  /// The cards above [context], without listening: they are asked as the
  /// card is drawn.
  static SessionCardsOf? of(BuildContext context) =>
      context.getInheritedWidgetOfExactType<SessionCardsScope>()?.cards;

  @override
  bool updateShouldNotify(SessionCardsScope old) => false;
}

/// Hands the window's [SessionSections] down to both the Agents block, which
/// tells them, and what wears them.
final class SessionSectionsScope extends InheritedNotifier<SessionSections> {
  const SessionSectionsScope({
    super.key,
    required SessionSections super.notifier,
    required super.child,
  });

  /// The sections to tell, without listening to them: the block tells them
  /// and has no use for hearing them back.
  static SessionSections? teller(BuildContext context) =>
      context.getInheritedWidgetOfExactType<SessionSectionsScope>()?.notifier;

  /// The section [session] stands in, rebuilding [context] when the sections
  /// change; none with no scope above, or before the block has told it.
  static SessionSection? of(BuildContext context, String session) => context
      .dependOnInheritedWidgetOfExactType<SessionSectionsScope>()
      ?.notifier
      ?.value[session];

  /// [SessionSections.terminals], rebuilding [context] when it changes; grey
  /// with no scope above.
  static SectionPaint terminalsOf(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<SessionSectionsScope>()
          ?.notifier
          ?.terminals ??
      defaultSectionPaint;

  /// The sessions the owner stopped watching, rebuilding [context] when they
  /// change; none with no scope above.
  static Set<String> mutedOf(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<SessionSectionsScope>()
          ?.notifier
          ?.muted ??
      const {};
}

/// The paint of the Agents block's section of terminals by the colours
/// [stored] in the settings: the owner's, or grey. It stands at the top of
/// the block, where a section takes no colour from another.
SectionPaint terminalsPaint(List<SectionColourEntry> stored) => paintSections(
  top: const [agentsTerminalsFold],
  parentOf: const {},
  stored: stored,
)[agentsTerminalsFold]!;

/// The colour [session]'s name is written in outside its own row: the words
/// of the heading of the section it stands in on the Agents block, so that
/// a session reads as the one there — «цвет названия агента в процессах
/// и карточках (и везде, где мы пишем название сессии, кроме названия
/// карточки агента) бери из цветов в панели агентов» (the owner,
/// 2026-11-09). For a session the block has not placed, or with no block to
/// ask, the words of a section with no colour of the owner's, grey: «цвет
/// сессии, если блок Агентов ещё не разместил сессию, можно сделать цветом
/// раздела по умолчанию - серым» (the owner, 2026-11-09).
Color sessionNameColour(BuildContext context, String? session) =>
    sessionPaint(context, session).words(Theme.of(context).brightness);

/// The paint of the section [session] stands in on the Agents block, grey
/// for a session the block has not placed or for none at all, as
/// [sessionNameColour] has it: what a place that wears the session's colour
/// wears.
SectionPaint sessionPaint(BuildContext context, String? session) =>
    (session == null ? null : SessionSectionsScope.of(context, session))
        ?.paint ??
    defaultSectionPaint;
