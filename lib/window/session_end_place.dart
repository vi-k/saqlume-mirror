import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../app/action_log.dart';
import '../app/app_controller.dart';
import '../app/app_scope.dart';
import '../console/chosen_ways.dart';
import '../console/held_sends.dart';
import '../console/session_end_card.dart';
import '../core/ipc/helper_client.dart' show HelperProtocolException;
import '../core/model/agent_session.dart';
import '../l10n/app_localizations.dart';
import '../panel/panel_host.dart';
import '../panel/session_presses.dart';
import '../shared/dialogs/session_held_lines.dart';
import 'session_ender.dart';

/// Hands [builder] what the owner is asked of [session], the one the centre
/// shows, once it has finished (task 583), and carries their answer out:
/// «End it» as the bin of its row does, its question answered already, «Keep
/// it» at the helper ([SessionEnder.keep]).
class SessionEndPlace extends StatefulWidget {
  const SessionEndPlace({
    super.key,
    required this.controller,
    required this.host,
    required this.ender,
    required this.session,
    required this.console,
    required this.builder,
  });

  final AppController controller;
  final PanelHost host;

  /// Null where the window asks nothing.
  final SessionEnder? ender;

  /// The session as it stands now, its last hook's time with it, by which its
  /// turn is over; null for none.
  final AgentSession? Function() session;

  /// The console or the terminal of the session, where the owner's words may
  /// stand too.
  final Listenable? console;

  final Widget Function(BuildContext context, SessionEndAsk? ask) builder;

  @override
  State<SessionEndPlace> createState() => _SessionEndPlaceState();
}

/// What the question is made of, for the place to be built again only when
/// it changed: the console tells of much more.
typedef _Facts = ({
  bool asks,
  bool drafted,
  bool listed,
  bool busy,
  HelperProtocolException? refusal,
  String? id,
  int? number,
});

class _SessionEndPlaceState extends State<SessionEndPlace>
    with SessionPresses<SessionEndPlace> {
  @override
  AppController get sessionsController => widget.controller;

  @override
  PanelHost get sessionsHost => widget.host;

  /// The question stands till the session goes.
  @override
  void closeSessionCard() {}

  /// The sessions being ended from here, by their rows: a second click asks
  /// nothing more.
  final _ending = <String>{};

  late Listenable _changes = _listenTo(widget);
  late _Facts _built = _facts();

  static Listenable _listenTo(SessionEndPlace widget) =>
      Listenable.merge([?widget.ender, ?widget.console, chosenWays, heldSends]);

  @override
  void initState() {
    super.initState();
    _changes.addListener(_look);
  }

  @override
  void didUpdateWidget(SessionEndPlace old) {
    super.didUpdateWidget(old);
    if (old.ender == widget.ender && old.console == widget.console) return;
    _changes.removeListener(_look);
    _changes = _listenTo(widget)..addListener(_look);
  }

  @override
  void dispose() {
    _changes.removeListener(_look);
    super.dispose();
  }

  _Facts _facts() {
    final session = widget.session();
    final ender = widget.ender;
    if (session == null || ender == null || !ender.of(session)) {
      return (
        asks: false,
        drafted: false,
        listed: false,
        busy: false,
        refusal: null,
        id: null,
        number: null,
      );
    }
    return (
      asks: true,
      drafted: ender.drafted(session),
      listed: ender.listed(session),
      busy: _ending.contains(session.id),
      refusal: ender.refusal(session),
      id: session.id,
      number: session.ending?.finishedNumber,
    );
  }

  void _look() {
    if (mounted && _facts() != _built) setState(() {});
  }

  /// The session as it stands at the press, which may have begun a turn or
  /// taken a task since the last frame: nothing is ended then.
  Future<void> _end(AgentSession session, ActBy? by) async {
    final ender = widget.ender;
    final now = widget.controller.agentRows
        .where((row) => row.id == session.id)
        .firstOrNull;
    if (ender == null ||
        now == null ||
        !ender.of(now) ||
        ender.drafted(now) ||
        ender.listed(now)) {
      _look();
      return;
    }
    if (!_ending.add(session.id)) return;
    act(Act(OwnerAction.sessionEnd, by: by, session: now));
    setState(() {});
    try {
      await removeSession(now, asked: true);
    } finally {
      _ending.remove(session.id);
      if (mounted) setState(() {});
    }
  }

  void _keep(AgentSession session, ActBy? by) {
    if (_ending.contains(session.id)) return;
    act(Act(OwnerAction.sessionKeep, by: by, session: session));
    widget.ender?.keep(session);
  }

  @override
  Widget build(BuildContext context) {
    final facts = _built = AppScope.select(context, (_) => _facts());
    final session = widget.session();
    if (!facts.asks || session == null) return widget.builder(context, null);
    final words = AppLocalizations.of(context)!;
    final holding = widget.host.trackerHolding;
    return widget.builder(
      context,
      SessionEndAsk(
        number: facts.number,
        codex: session.vendor == AgentVendor.codex,
        drafted: facts.drafted,
        listed: facts.listed,
        busy: facts.busy,
        held: holding == null
            ? null
            : SessionHeld(
                Listenable.merge([holding, widget.controller]),
                () => holding.heldBy(session),
              ),
        problem: switch (facts.refusal) {
          HelperProtocolException(code: 'unknown_request') =>
            words.sessionKeepOldHelper,
          final refusal? => words.sessionKeepRefused(refusal.message),
          null => null,
        },
        onEnd: (by) => unawaited(_end(session, by)),
        onKeep: (by) => _keep(session, by),
      ),
    );
  }
}
