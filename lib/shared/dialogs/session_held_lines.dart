import 'package:material_ui/material_ui.dart';

import '../../l10n/app_localizations.dart';
import '../../tracker/tracker_holding.dart';
import '../whole_commands.dart' show wholeCommands;

/// What a question that takes a session away names of what it holds in the
/// trackers ([items]), asked again whenever [changes] tells: a tracker read
/// after the question came up adds its lines then.
final class SessionHeld {
  const SessionHeld(this.changes, this.items);

  final Listenable changes;
  final List<TrackerHeldItem> Function() items;
}

/// Whether a session's turn is going ([going]), asked again whenever
/// [changes] tells: a turn that begins while a question is up is said then,
/// and one that ended is no longer said.
final class SessionTurn {
  const SessionTurn(this.changes, this.going);

  final Listenable changes;
  final bool Function() going;
}

/// [text] after a gap while [turn] says a turn is going; [otherwise], when
/// given, when it does not; nothing else. Without a [turn], as if none were
/// going. [loud] draws [text] in the colour of an error and [otherwise] in
/// the quiet one: the questions that end a session say a turn lost so, and
/// what else they do as a line the eye may skip (task 395).
class SessionTurnLine extends StatelessWidget {
  const SessionTurnLine({
    super.key,
    required this.turn,
    required this.text,
    this.otherwise,
    this.loud = false,
  });

  final SessionTurn? turn;
  final String text;
  final String? otherwise;
  final bool loud;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    Widget line(bool going) => switch (going ? text : otherwise) {
      final said? => Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Text(
          said,
          style: loud
              ? TextStyle(color: going ? scheme.error : scheme.onSurfaceVariant)
              : null,
        ),
      ),
      null => const SizedBox.shrink(),
    };
    final turn = this.turn;
    if (turn == null) return line(false);
    return ListenableBuilder(
      listenable: turn.changes,
      builder: (context, _) => line(turn.going()),
    );
  }
}

/// What a session holds in the trackers, and what becomes of it: let go
/// once the session is deleted ([letGo]), or kept by it. One item is one
/// sentence, «Сессия держит задачу 170 «…» на этапе «…»»; more are a line
/// «Сессия держит:» and a line an item. None while it holds nothing. Task
/// 193: the owner deleted a session mid-turn that held #170, and the
/// question said nothing of it.
///
/// [brief] says it all in one quiet line, «Держит эпик 107 «…» — его
/// отпустят», «Держит: эпик 107, задачу 395 — их отпустят»: the questions
/// that delete and unload a session, which the owner found too long to read
/// (task 395, «сейчас диалог с удалением слишком громоздкий»).
class SessionHeldLines extends StatelessWidget {
  const SessionHeldLines({
    super.key,
    required this.held,
    required this.letGo,
    this.brief = false,
  });

  final SessionHeld? held;
  final bool letGo;
  final bool brief;

  @override
  Widget build(BuildContext context) {
    final held = this.held;
    if (held == null) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: held.changes,
      builder: (context, _) {
        final items = held.items();
        if (items.isEmpty) return const SizedBox.shrink();
        final words = AppLocalizations.of(context)!;
        final one = items.length == 1 ? items.single : null;
        if (brief) return _brief(context, words, items);
        return Column(
          key: const ValueKey('session-held-lines'),
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: 8),
            if (one != null)
              Text(switch ((_name(words, one, object: true), one.stage)) {
                (final name, final stage?) => words.sessionHeldOneAt(
                  name,
                  stage,
                ),
                (final name, null) => words.sessionHeldOne(name),
              })
            else ...[
              Text(words.sessionHeldHeading),
              for (final item in items)
                Padding(
                  padding: const EdgeInsets.only(left: 12, top: 2),
                  child: Text(switch ((_name(words, item), item.stage)) {
                    (final name, final stage?) => words.sessionHeldLine(
                      name,
                      stage,
                    ),
                    (final name, null) => name,
                  }),
                ),
            ],
            const SizedBox(height: 8),
            Text(switch ((one, letGo)) {
              (final one?, true) => words.sessionHeldLetGoOne(one.kind.name),
              (final one?, false) => words.sessionHeldStaysOne(one.kind.name),
              (null, true) => words.sessionHeldLetGoMany,
              (null, false) => words.sessionHeldStaysMany,
            }),
          ],
        );
      },
    );
  }

  /// The one quiet line of [brief].
  Widget _brief(
    BuildContext context,
    AppLocalizations words,
    List<TrackerHeldItem> items,
  ) {
    final theme = Theme.of(context);
    return Padding(
      key: const ValueKey('session-held-lines'),
      padding: const EdgeInsets.only(top: 8),
      child: Text(
        sessionHeldBriefly(words, items, letGo: letGo) ?? '',
        style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
      ),
    );
  }
}

/// What a session holds, [items], and what becomes of it in one line
/// ([SessionHeldLines.brief]); null while it holds nothing.
String? sessionHeldBriefly(
  AppLocalizations words,
  List<TrackerHeldItem> items, {
  required bool letGo,
}) {
  if (items.isEmpty) return null;
  if (items.length == 1) {
    final one = items.single;
    final name = _name(words, one, object: true);
    return letGo
        ? words.sessionHeldBriefLetGoOne(name, one.kind.name)
        : words.sessionHeldBriefStaysOne(name, one.kind.name);
  }
  final names = [
    for (final item in items)
      words.sessionHeldBriefShort(item.kind.name, item.number),
  ].join(', ');
  return letGo
      ? words.sessionHeldBriefLetGoMany(names)
      : words.sessionHeldBriefStaysMany(names);
}

/// [item] by its kind, number and title; as the object of a sentence
/// when [object], which some languages say otherwise.
String _name(
  AppLocalizations words,
  TrackerHeldItem item, {
  bool object = false,
}) => switch (item.title) {
  final title? => (object ? words.sessionHeldNameOf : words.sessionHeldName)(
    item.kind.name,
    item.number,
    // A command in it whole where it wraps (the owner's task 257).
    wholeCommands(title),
  ),
  null => words.sessionHeldRelease(item.number),
};

/// What the plate at the top of a question that ends a session names: the
/// sign of its row, its name as the row has it, and under it «state · folder
/// · job». Task 395: a bin meant for one row took the next one's session,
/// and the question named it by a job id nobody reads.
typedef SessionPlateFacts = ({Widget? mark, String name, String line});

/// Where the plate reads what it names ([facts]), asked again whenever
/// [changes] tells: a turn that begins while the question is up changes the
/// state word. A session gone from the list keeps the plate as the press
/// found it; null names nothing, and no plate is drawn.
final class SessionPlateSource {
  const SessionPlateSource(this.changes, this.facts);

  final Listenable changes;
  final SessionPlateFacts? Function(BuildContext context) facts;
}

/// The session a question ends, as its row shows it: the sign, the name in
/// bold, and «state · folder · job» quietly under it.
class SessionPlate extends StatelessWidget {
  const SessionPlate({super.key, required this.source});

  final SessionPlateSource? source;

  @override
  Widget build(BuildContext context) {
    final source = this.source;
    if (source == null) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: source.changes,
      builder: (context, _) {
        final facts = source.facts(context);
        if (facts == null) return const SizedBox.shrink();
        final theme = Theme.of(context);
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: DecoratedBox(
            key: const ValueKey('session-plate'),
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(6),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: Row(
                children: [
                  if (facts.mark case final mark?) ...[
                    SizedBox.square(
                      dimension: 22,
                      child: FittedBox(child: mark),
                    ),
                    const SizedBox(width: 10),
                  ],
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          facts.name,
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          facts.line,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
