import 'package:material_ui/material_ui.dart';

import '../../app/action_log.dart';
import '../../app/formatting.dart';
import '../../core/model/window_values.dart';
import '../../l10n/app_localizations.dart';
import '../../launch/launch_controller.dart';
import '../../launch/launch_login.dart';
import '../../launch/launch_memory.dart' show LaunchMemory;
import '../../launch/new_session_rules.dart';
import '../desktop_controls.dart';

/// The «Launch» card of Settings: the logins new sessions start with, in the
/// order the new session dialog shows them, and the way to add one.
///
/// A login's word is not typed here: it is the helper's rule on the folder's
/// name, so the page and the rows say the same word. A folder whose name
/// gives none, or gives one already on the list, is not added, and the card
/// says why under the list.
///
/// Under them, whether the limits of those logins are asked for
/// ([LaunchMemory.pollLimits]).
final class LaunchLogins extends StatefulWidget {
  const LaunchLogins({
    super.key,
    required this.launches,
    required this.chooseFolder,
  });

  final LaunchController launches;

  /// «Добавить вход…»: the system's panel, with hidden files, since the
  /// folders of logins start with a dot, open where the logins already are.
  final FolderChooser chooseFolder;

  @override
  State<LaunchLogins> createState() => _LaunchLoginsState();
}

class _LaunchLoginsState extends State<LaunchLogins> {
  /// Why the folder last offered was not added; null once one was.
  String Function(AppLocalizations words)? _refusal;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final launches = widget.launches;
    return ListenableBuilder(
      listenable: launches,
      builder: (context, _) {
        final shown = launches.shownLogins;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final login in launches.logins)
              _LoginRow(
                login: login,
                home: launches.home,
                // The page needs a login to start with. Taking the last one
                // off the list is another matter: the shared one comes back.
                last: shown.length == 1 && !login.hidden,
                launches: launches,
              ),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton(
                key: const Key('launch-login-add'),
                onPressed: acted(
                  const Act(OwnerAction.settingsPress, what: ActOf.loginAdd),
                  _add,
                ),
                child: Text(words.settingsLaunchAdd),
              ),
            ),
            if (_refusal case final refusal?)
              Text(
                refusal(words),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
            DesktopSwitchTile(
              key: const Key('launch-poll-limits'),
              contentPadding: EdgeInsets.zero,
              value: launches.memory.pollLimits,
              act: (on) => Act(
                OwnerAction.settingChange,
                what: ActOf.limitsPoll,
                on: on,
              ),
              onChanged: launches.setPollLimits,
              title: Text(words.settingsLaunchPollLimits),
              subtitle: Text(
                words.settingsLaunchPollLimitsMeans(
                  WindowValues.of(context)[WindowNumber.limitsEvery],
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Future<void> _add() async {
    final home = widget.launches.home;
    final directory = await widget.chooseFolder(
      hidden: true,
      startingAt: loginStartFolder(widget.launches.logins, home: home),
    );
    if (directory == null || !mounted) return;
    final addition = widget.launches.addLogin(directory);
    setState(
      () => _refusal = switch (addition) {
        LoginAddition.added => null,
        LoginAddition.noWord => (words) => words.settingsLaunchNoWord(
          formatHomePath(directory, home: home),
        ),
        LoginAddition.taken => (words) => words.settingsLaunchTaken(
          loginWord(directory) ?? directory,
        ),
      },
    );
  }
}

class _LoginRow extends StatelessWidget {
  const _LoginRow({
    required this.login,
    required this.home,
    required this.last,
    required this.launches,
  });

  final LaunchLogin login;
  final String home;

  /// The last login shown: its switch stays on.
  final bool last;
  final LaunchController launches;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final directory = login.directory;
    return ListTile(
      key: Key('launch-login-${login.key}'),
      contentPadding: EdgeInsets.zero,
      title: Text(login.isShared ? words.loginShared : login.word ?? login.key),
      subtitle: directory == null
          ? null
          : Text(formatHomePath(directory, home: home)),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          // The shared login has no folder, and nothing to bring it back
          // with once taken away: it is only hidden.
          if (!login.isShared)
            TextButton(
              key: Key('launch-login-remove-${login.key}'),
              onPressed: acted(
                const Act(OwnerAction.settingsPress, what: ActOf.loginRemove),
                () => launches.removeLogin(login),
              ),
              child: Text(words.settingsLaunchRemove),
            ),
          const SizedBox(width: 8),
          Tooltip(
            message: words.settingsLaunchShown,
            child: DesktopSwitch(
              key: Key('launch-login-shown-${login.key}'),
              value: !login.hidden,
              act: (v) =>
                  Act(OwnerAction.settingChange, what: ActOf.loginShown, on: v),
              onChanged: last
                  ? null
                  : (shown) => launches.setHidden(login, !shown),
            ),
          ),
        ],
      ),
    );
  }
}
