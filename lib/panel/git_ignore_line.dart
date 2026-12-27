import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../app/action_log.dart';
import '../l10n/app_localizations.dart';
import '../project/git_ignore_offers.dart';
import '../shared/path_names.dart';

/// The offer over the tasks while git neither keeps nor ignores the file at
/// [path]: its name, and buttons that put it in `.gitignore`
/// ([GitIgnoreOffers.add]) and take the offer away ([GitIgnoreOffers.dismiss]). After
/// a write that failed it says so in place of the offer.
class GitIgnoreLine extends StatelessWidget {
  const GitIgnoreLine({super.key, required this.ignore, required this.path});

  final GitIgnoreOffers ignore;
  final String path;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final text = Theme.of(context).textTheme;
    final name = pathBaseName(path);
    final button = TextButton.styleFrom(
      textStyle: text.bodySmall,
      visualDensity: VisualDensity.compact,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      minimumSize: Size.zero,
    );
    return Column(
      key: const Key('git-ignore-offer'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          ignore.failed(path)
              ? words.gitIgnoreFailed(name)
              : words.gitIgnoreOffer(name),
          style: text.bodySmall,
        ),
        Wrap(
          spacing: 4,
          children: [
            TextButton(
              key: const Key('git-ignore-add'),
              style: button,
              onPressed: acted(
                const Act(OwnerAction.trackerPress, what: ActOf.ignore),
                () => unawaited(ignore.add(path)),
              ),
              child: Text(words.gitIgnoreAdd),
            ),
            TextButton(
              key: const Key('git-ignore-dismiss'),
              style: button,
              onPressed: acted(
                const Act(OwnerAction.trackerPress, what: ActOf.dismiss),
                () => ignore.dismiss(path),
              ),
              child: Text(words.gitIgnoreDismiss),
            ),
          ],
        ),
      ],
    );
  }
}
