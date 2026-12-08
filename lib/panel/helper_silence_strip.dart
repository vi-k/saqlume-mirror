import 'package:material_ui/material_ui.dart';

import '../app/formatting.dart';
import '../l10n/app_localizations.dart';
import 'blocks/agent_marks.dart';
import 'compact_block.dart' show panelSidePadding;

/// Says over the panel that the helper has stopped sending what the rows
/// below are made of, for how long, and when it last did.
///
/// The rows stay where they are, with what they last showed: the owner reads
/// them as they were, knowing now that they are not moving. On 2026-11-04 the
/// helper stood still for eleven minutes on a battery at 3 % and the panel
/// looked exactly as it does when nothing happens. Its own incident says it
/// afterwards; this says it while it lasts.
class HelperSilenceStrip extends StatelessWidget {
  const HelperSilenceStrip({
    required this.silence,
    required this.lastHeard,
    required this.connected,
    super.key,
  });

  final Duration silence;
  final DateTime lastHeard;

  /// Whether the socket is still up. A helper that takes the connection and
  /// sends nothing is slow; one that cannot be reached at all is not
  /// answering, and the strip says which.
  final bool connected;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final foreground = scheme.onTertiaryContainer;
    final length = formatDuration(words, silence);
    final small = theme.textTheme.bodySmall?.copyWith(color: foreground);
    return Container(
      width: double.infinity,
      color: scheme.tertiaryContainer,
      padding: const EdgeInsets.fromLTRB(
        panelSidePadding - 1,
        5,
        panelSidePadding - 1,
        5,
      ),
      child: Row(
        children: [
          AgentMark(AgentSign.warning, size: 16, color: foreground),
          const SizedBox(width: 6),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  connected
                      ? words.helperSlowStrip(length)
                      : words.helperGoneStrip(length),
                  style: small?.copyWith(fontWeight: FontWeight.w600),
                ),
                Text(
                  words.helperLastHeard(formatClockTime(words, lastHeard)),
                  style: small,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
