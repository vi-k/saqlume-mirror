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
/// going.
class SessionTurnLine extends StatelessWidget {
  const SessionTurnLine({
    super.key,
    required this.turn,
    required this.text,
    this.otherwise,
  });

  final SessionTurn? turn;
  final String text;
  final String? otherwise;

  @override
  Widget build(BuildContext context) {
    Widget line(bool going) => switch (going ? text : otherwise) {
      final said? => Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Text(said),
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
class SessionHeldLines extends StatelessWidget {
  const SessionHeldLines({super.key, required this.held, required this.letGo});

  final SessionHeld? held;
  final bool letGo;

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

  /// [item] by its kind, number and title; as the object of a sentence
  /// when [object], which some languages say otherwise.
  static String _name(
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
}
