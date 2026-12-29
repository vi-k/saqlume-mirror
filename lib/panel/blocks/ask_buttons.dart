import 'dart:async';

import 'package:flutter/services.dart' show SystemSound, SystemSoundType;
import 'package:material_ui/material_ui.dart';

import '../../app/action_log.dart';
import '../../l10n/app_localizations.dart';

/// The ground of what waits for the owner's press, and its words in the light
/// theme.
const askTint = Color(0xFFE0912F);
const askWords = Color(0xFF7A4A00);

/// «Decline» and «Allow» under what a session asks. They take no press for
/// [armDelay] after they came, what stands over them changed or they moved on
/// screen: a press meant for what stood there must not land on «Allow».
class AskButtons extends StatefulWidget {
  const AskButtons({
    super.key,
    required this.id,
    required this.over,
    required this.armDelay,
    required this.onAnswer,
  });

  /// Of the proposal answered: the keys of the buttons.
  final String id;

  /// What stands over the buttons and moves them when it changes.
  final String over;
  final Duration armDelay;

  /// Null while the answer is on its way: both stand at rest.
  final void Function(bool allow)? onAnswer;

  @override
  State<AskButtons> createState() => _AskButtonsState();
}

class _AskButtonsState extends State<AskButtons> {
  var _armed = false;
  Timer? _arming;

  /// Whether the press going on began before the buttons were armed: it is
  /// refused however long it is held.
  var _tooSoon = false;

  /// Where the buttons stood on screen after the last frame.
  Offset? _stood;

  @override
  void initState() {
    super.initState();
    _arm();
    _watchPlace();
  }

  /// Arms the buttons anew once a frame drew them elsewhere: whatever came or
  /// went above, in this block or in another of the tab, the pointer now rests
  /// on a button it was not aimed at. Asks for no frame of its own.
  void _watchPlace() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!mounted) return;
    if (context.findRenderObject() case final RenderBox box
        when box.attached && box.hasSize) {
      final at = box.localToGlobal(Offset.zero);
      if (_stood case final stood? when stood != at) _arm();
      _stood = at;
    }
    _watchPlace();
  });

  @override
  void didUpdateWidget(AskButtons old) {
    super.didUpdateWidget(old);
    if (old.over != widget.over) _arm();
  }

  @override
  void dispose() {
    _arming?.cancel();
    super.dispose();
  }

  void _arm() {
    _armed = false;
    _arming?.cancel();
    _arming = Timer(widget.armDelay, () => _armed = true);
  }

  void _pressBegan(PointerDownEvent _) => _tooSoon = !_armed;

  /// After the button was told of the press, which this event does too. A key
  /// presses a button without a pointer, and has only [_armed] to ask.
  void _pressEnded(PointerEvent _) => scheduleMicrotask(() => _tooSoon = false);

  void _press(bool allow) {
    if (!_armed || _tooSoon) {
      unawaited(SystemSound.play(SystemSoundType.alert));
      return;
    }
    widget.onAnswer?.call(allow);
  }

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final style = ButtonStyle(
      visualDensity: VisualDensity.compact,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      minimumSize: const WidgetStatePropertyAll(Size(0, 24)),
      padding: const WidgetStatePropertyAll(
        EdgeInsets.symmetric(horizontal: 10),
      ),
      textStyle: WidgetStatePropertyAll(
        Theme.of(context).textTheme.labelMedium,
      ),
    );
    final atRest = widget.onAnswer == null;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Listener(
        onPointerDown: _pressBegan,
        onPointerUp: _pressEnded,
        onPointerCancel: _pressEnded,
        // One under the other where the panel is too narrow for both.
        child: Wrap(
          alignment: WrapAlignment.end,
          spacing: 6,
          runSpacing: 4,
          children: [
            OutlinedButton(
              key: Key('queue-decline-${widget.id}'),
              style: style,
              onPressed: atRest
                  ? null
                  : acted(
                      const Act(
                        OwnerAction.loadPress,
                        what: ActOf.queueAnswer,
                        on: false,
                      ),
                      () => _press(false),
                    ),
              child: Text(words.queueDecline),
            ),
            FilledButton(
              key: Key('queue-allow-${widget.id}'),
              style: style,
              onPressed: atRest
                  ? null
                  : acted(
                      const Act(
                        OwnerAction.loadPress,
                        what: ActOf.queueAnswer,
                        on: true,
                      ),
                      () => _press(true),
                    ),
              child: Text(words.queueAllow),
            ),
          ],
        ),
      ),
    );
  }
}
