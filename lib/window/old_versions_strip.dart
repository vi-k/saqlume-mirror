import 'package:material_ui/material_ui.dart';

import '../app/action_log.dart';
import '../app/formatting.dart';
import '../l10n/app_localizations.dart';
import '../panel/blocks/agent_marks.dart';
import '../panel/compact_block.dart' show panelSidePadding;
import 'agent_versions.dart';

/// Says over the Health tab's blocks that old versions of Claude Code or of
/// Codex's server lie unused, which and how much they take; a press opens
/// «Tools → Claude and Codex Versions…» in a terminal, where the script
/// asks before it deletes anything. Nothing to say, no strip. The owner's
/// word of 2026-11-09 «давай В».
class OldVersionsStrip extends StatelessWidget {
  const OldVersionsStrip({
    required this.free,
    required this.onPress,
    super.key,
  });

  final List<FreeVersion> free;
  final VoidCallback onPress;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final foreground = scheme.onSurfaceVariant;
    final small = theme.textTheme.bodySmall?.copyWith(color: foreground);
    final bytes = free.fold(0, (sum, version) => sum + version.bytes);
    // The heading names only whose old versions lie there: a Claude alone
    // is not «Claude and Codex» (the owner, 2026-11-09).
    final claude = free.any((version) => version.product == 'claude');
    final codex = free.any((version) => version.product != 'claude');
    final products = claude && codex
        ? 'both'
        : claude
        ? 'claude'
        : 'codex';
    final names = [
      for (final version in free)
        switch (version.product) {
          'claude' => words.oldVersionClaude(version.version),
          'codex-server' => words.oldVersionCodexServer(version.version),
          _ => '${version.product} ${version.version}',
        },
    ].join(', ');
    return Tooltip(
      message: words.oldVersionsTooltip,
      child: Material(
        color: scheme.surfaceContainerHigh,
        child: InkWell(
          key: const Key('old-versions-strip'),
          onTap: acted(
            const Act(OwnerAction.menuPress, what: ActOf.agentVersions),
            onPress,
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              panelSidePadding - 1,
              5,
              panelSidePadding - 1,
              5,
            ),
            child: Row(
              children: [
                AgentMark(AgentSign.wrench, size: 16, color: foreground),
                const SizedBox(width: 6),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        words.oldVersionsStrip(
                          products,
                          formatBytes(words, bytes),
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: small?.copyWith(fontWeight: FontWeight.w600),
                      ),
                      Text(
                        names,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: small,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
