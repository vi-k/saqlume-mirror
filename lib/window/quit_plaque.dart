import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/services.dart' show SystemSound, SystemSoundType;
import 'package:material_ui/material_ui.dart';

import '../app/action_log.dart';
import '../console/console_session.dart';
import '../core/model/settings.dart' show defaultConsentArmDelay;
import '../l10n/app_localizations.dart';

/// A place where a command runs that the quit would end: a console's bottom
/// terminal, or a terminal of the window. [name] and [programs] are what the
/// quit's question says of it, `format — flutter`.
sealed class QuitPlace {
  const QuitPlace({required this.name, required this.programs});

  final String name;
  final List<String> programs;

  /// `format — flutter`, or `format — flutter, dart` for two programs.
  String get label => '$name — ${programs.join(', ')}';
}

/// A command in the bottom terminal of [console].
final class ConsoleBottomPlace extends QuitPlace {
  const ConsoleBottomPlace({
    required super.name,
    required super.programs,
    required this.console,
  });

  final ConsoleSession console;
}

/// A command in the terminal of the window [id]: in its own shell, or in
/// its [bottom] terminal.
final class TerminalPlace extends QuitPlace {
  const TerminalPlace({
    required super.name,
    required super.programs,
    required this.id,
    required this.bottom,
  });

  final String id;
  final bool bottom;
}

/// What the quit's plaque asks: where commands run, and the codex windows
/// whose words would be lost, by name.
@immutable
final class QuitAsk {
  const QuitAsk({required this.places, this.unsent = const []});

  final List<QuitPlace> places;
  final List<String> unsent;
}

/// The quit's question while it waits for the owner: asked by the host
/// ([open]), answered by the plaque ([answer]). The places are asked anew
/// while it waits ([update]): a command the owner went to end leaves it.
final class QuitAsking extends ChangeNotifier {
  QuitAsk? _ask;
  Completer<bool>? _answer;

  /// The question waiting, none when the quit asks nothing.
  QuitAsk? get ask => _ask;

  /// Shows [ask] and waits for the owner: true for «Quit». A question
  /// asked while one waits shows the new places and waits for the same
  /// answer: the host asks once a quit.
  Future<bool> open(QuitAsk ask) {
    _ask = ask;
    final answer = _answer ??= Completer<bool>();
    notifyListeners();
    return answer.future;
  }

  /// The places as they are now; nothing while no question waits.
  void update(List<QuitPlace> places) {
    final ask = _ask;
    if (ask == null) return;
    _ask = QuitAsk(places: places, unsent: ask.unsent);
    notifyListeners();
  }

  /// The owner's answer: true for «Quit». The plaque goes.
  void answer(bool quit) {
    final answer = _answer;
    if (answer == null) return;
    _answer = null;
    _ask = null;
    answer.complete(quit);
    notifyListeners();
  }
}

/// The question a quit asks over running commands, as the window's own
/// plaque over the centre rather than a modal alert. While it waits the
/// window is the owner's: he goes where a command runs — a press on the
/// place shows its console or terminal, with the keys in the terminal that
/// runs it — ends it, and answers when he is back. His word of 2026-11-13:
/// «дай возможность и окно оставить на экране, и перейти в сессию/терминал,
/// чтобы завершить работу. ещё хорошо бы из окна сразу переходить туда, где
/// что-то работает».
///
/// As the consent plaque's, its answers never hold the keyboard — the owner
/// types into the console beside it, and Return must not end a build — and
/// they arm [armDelay] after the plaque appears or the window comes back
/// into sight. Nor does a click on it take the keys from a field: on the
/// desktop a click beside a field does, and the quit's own left a picker's
/// card with nothing to give back after the restart, «курсор в консоли»
/// (the owner, 2026-12-02).
class QuitPlaque extends StatefulWidget {
  const QuitPlaque({
    super.key,
    required this.ask,
    required this.onAnswer,
    required this.onGo,
    this.inSight,
    this.armDelay = defaultConsentArmDelay,
  });

  final QuitAsk ask;

  /// True for «Quit».
  final void Function(bool quit) onAnswer;
  final void Function(QuitPlace place) onGo;

  /// Whether the window is in the owner's sight; always, when none is
  /// handed in.
  final ValueListenable<bool>? inSight;

  /// How long the answers wait before a press answers: the plaque pushes
  /// the centre down as it comes, and a click meant for what stood there
  /// must not land on «Quit».
  final Duration armDelay;

  @override
  State<QuitPlaque> createState() => _QuitPlaqueState();
}

class _QuitPlaqueState extends State<QuitPlaque> {
  var _armed = false;
  Timer? _arming;

  @override
  void initState() {
    super.initState();
    widget.inSight?.addListener(_arm);
    _arm();
  }

  @override
  void didUpdateWidget(QuitPlaque old) {
    super.didUpdateWidget(old);
    if (old.inSight != widget.inSight) {
      old.inSight?.removeListener(_arm);
      widget.inSight?.addListener(_arm);
      _arm();
    }
  }

  @override
  void dispose() {
    widget.inSight?.removeListener(_arm);
    _arming?.cancel();
    super.dispose();
  }

  void _arm() {
    _armed = false;
    _arming?.cancel();
    _arming = null;
    if (widget.inSight?.value ?? true) {
      _arming = Timer(widget.armDelay, () => _armed = true);
    }
  }

  /// A press before the plaque is armed answers nothing and says so by the
  /// error sound, as the consent plaque's does.
  void _answer(bool quit) {
    if (!_armed) {
      unawaited(SystemSound.play(SystemSoundType.alert));
      return;
    }
    act(Act(OwnerAction.quitAnswer, on: quit));
    widget.onAnswer(quit);
  }

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final background = scheme.errorContainer;
    final foreground = scheme.onErrorContainer;
    final body = theme.textTheme.bodyMedium?.copyWith(color: foreground);
    final ask = widget.ask;
    final places = ask.places;
    return TextFieldTapRegion(
      child: Material(
        key: const Key('quit-plaque'),
        color: background,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 12, 8),
          child: DefaultTextStyle.merge(
            style: body,
            // No key of the owner's reaches an answer or a place: see the
            // class.
            child: ExcludeFocus(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    words.quitBusyTitle,
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: foreground,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(switch (places.length) {
                    0 => words.quitPlaqueNothingRuns,
                    1 => words.quitPlaqueRunsOne,
                    _ => words.quitPlaqueRunsMany,
                  }),
                  for (final place in places)
                    Tooltip(
                      message: words.quitPlaqueGo,
                      child: TextButton.icon(
                        key: ValueKey('quit-place-${place.label}'),
                        onPressed: acted(switch (place) {
                          ConsoleBottomPlace() => const Act(
                            OwnerAction.sessionOpen,
                            place: ActOf.quit,
                          ),
                          TerminalPlace(:final id) => Act(
                            OwnerAction.terminalOpen,
                            place: ActOf.quit,
                            row: id,
                          ),
                        }, () => widget.onGo(place)),
                        style: TextButton.styleFrom(
                          foregroundColor: foreground,
                          visualDensity: VisualDensity.compact,
                        ),
                        icon: const Icon(Icons.arrow_forward, size: 16),
                        label: Text(
                          place.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  if (ask.unsent.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(words.quitUnsent(ask.unsent.join(', '))),
                    ),
                  const SizedBox(height: 6),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      OutlinedButton(
                        key: const Key('quit-plaque-cancel'),
                        onPressed: () => _answer(false),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: foreground,
                        ),
                        child: Text(words.quitBusyCancel),
                      ),
                      const SizedBox(width: 8),
                      FilledButton(
                        key: const Key('quit-plaque-quit'),
                        onPressed: () => _answer(true),
                        style: FilledButton.styleFrom(
                          backgroundColor: scheme.error,
                          foregroundColor: scheme.onError,
                        ),
                        child: Text(words.quitBusyQuit),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
