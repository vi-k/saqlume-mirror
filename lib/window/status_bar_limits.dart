import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../app/formatting.dart';
import '../app/localized_app.dart' show saqlumeDarkTheme, saqlumeTheme;
import '../core/model/agent_session.dart';
import '../core/model/rate_limits.dart';
import '../l10n/app_localizations.dart';
import '../panel/blocks/vendor_mark.dart';
import '../panel/card_beside.dart' show cardMargin, cardWidth;
import '../panel/hover_card.dart'
    show HoverCardSurface, cardLabelColour, cardQuietColour, sentenceAround;
import '../shared/charts/metric_chart.dart';
import '../shared/sign_beside.dart';
import 'status_bar.dart' show WindowStatusBar, statusBarQuiet;

/// The login whose limits the window's status bar shows, read at [now]:
/// the login of [centre], the session in the centre, when that is a session
/// of Claude and its login has a window still running; else none.
///
/// «показывай только текущий аккаунт сессии. не текущий может быть сильно
/// неактуальным. в окнах без сессии не показывай лимиты» (the owner,
/// 2026-12-04): the book keeps a login's numbers from the last status line
/// of any of its sessions, and once none of them runs, they stop moving
/// while its limits go on being used elsewhere.
LoginRateLimits? limitsInSight(
  List<LoginRateLimits> all,
  AgentSession? centre,
  DateTime now,
) {
  if (centre == null || centre.vendor != AgentVendor.claude) return null;
  for (final login in all) {
    if (login.accountSlot == centre.accountSlot &&
        _running(login, now).isNotEmpty) {
      return login;
    }
  }
  return null;
}

/// The colour of a limit used [percent]: the bar's quiet grey under 75, then
/// as [MetricChart.usedColour] says.
Color limitColour(ThemeData theme, double percent) =>
    MetricChart.usedColour(percent, calm: statusBarQuiet(theme));

/// [login]'s windows whose reset is still ahead at [now], in
/// [RateLimitWindowKind]'s order. Claude Code drops a window whose reset has
/// passed, and so does the bar; the helper's book keeps it until a status
/// line says otherwise, since it merges what the sessions of a login report.
List<(RateLimitWindowKind, RateLimitWindow)> _running(
  LoginRateLimits login,
  DateTime now,
) => [
  for (final kind in RateLimitWindowKind.values)
    if (login.windows[kind] case final window?
        when window.resetsAt.isAfter(now))
      (kind, window),
];

/// How much of the Claude subscription's limits the centre session's login
/// has used, the first of the right end's items in the window's status bar
/// ([WindowStatusBar]): Claude's spark, then `5ч 32% · 7д 57%`, each number
/// in its own colour ([limitColour]). The login is always the session's own
/// ([limitsInSight]), so the item does not name it. The owner's choices of
/// 2026-12-03: one item, the resets on hover, and a press that opens
/// nothing.
///
/// A pointer resting on it opens a card ([_LimitsCard]) that says the login,
/// each of its windows with when it resets, «при наведении на лимиты
/// показывай дату сброса» (the owner, 2026-12-03), and when its numbers last
/// changed. VoiceOver reads the same lines from the item.
final class StatusBarLimits extends StatelessWidget {
  const StatusBarLimits({super.key, required this.login, required this.now});

  /// The login the item says, with a window still running at [now].
  final LoginRateLimits login;

  /// When the windows are read: one whose reset is not after it is over.
  final DateTime now;

  /// The side of the bar's type, the session line's.
  static const _size = 11.0;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final quiet = TextStyle(fontSize: _size, color: statusBarQuiet(theme));
    // The spark at the size it has beside a session's name set at the
    // bar's type: «у уменьшенных названий сессий пусть и значок будет
    // меньше. это общее правило» (the owner, 2026-11-06).
    final spark =
        VendorMark.sideOf(AgentVendor.claude) * VendorMark.scaleBeside(_size);
    final facts = _facts(words);
    // VoiceOver reads the card's lines from the item: the card opens only
    // under a resting pointer.
    return Semantics(
      tooltip: _said(words, facts),
      child: _LimitsCard(
        login: facts,
        child: Row(
          key: const ValueKey('status-bar-limits'),
          mainAxisSize: MainAxisSize.min,
          children: [
            SignBeside(
              style: quiet,
              child: VendorMark(
                AgentVendor.claude,
                size: spark,
                color: claudeColour,
              ),
            ),
            const SizedBox(width: 3),
            // At its own width, as every item of the right end stands.
            Text.rich(
              TextSpan(
                children: [
                  for (final (index, (kind, window)) in _running(
                    login,
                    now,
                  ).indexed) ...[
                    if (index > 0) TextSpan(text: ' · ', style: quiet),
                    _reading(words, theme, quiet, kind, window),
                  ],
                ],
              ),
              style: quiet,
              maxLines: 1,
              softWrap: false,
            ),
          ],
        ),
      ),
    );
  }

  /// The card's words for [login]: its account, each of its windows' number
  /// and reset, and when its numbers changed.
  _CardLogin _facts(AppLocalizations words) => (
    account: login.accountSlot ?? words.loginShared,
    windows: [
      for (final (kind, window) in _running(login, now))
        (
          used: words.limitCardUsed(
            _windowName(words, kind),
            formatWholePercent(window.usedPercentage),
          ),
          percent: window.usedPercentage.roundToDouble(),
          resets: words.limitCardResets(
            formatTimeAhead(words, window.resetsAt, now: now),
          ),
        ),
    ],
    changed: _received(words, login.receivedAt),
  );

  /// [login] as VoiceOver reads it: a line each, the account as the card
  /// heads it, a window's number before its reset.
  static String _said(AppLocalizations words, _CardLogin login) => [
    words.sessionAccount(login.account),
    for (final window in login.windows) ...[window.used, window.resets],
    login.changed,
  ].join('\n');

  /// When a login's numbers last changed, at [moment]: «обновились в 20:15»
  /// today, as the design says it (2026-12-03), and before today the day as
  /// the conversation's column says it ([formatTimeNear]).
  String _received(AppLocalizations words, DateTime moment) {
    final local = moment.toLocal();
    final today = now.toLocal();
    final isToday =
        local.year == today.year &&
        local.month == today.month &&
        local.day == today.day;
    return isToday
        ? words.limitsReceivedToday(formatClockTime(words, moment))
        : words.limitsReceived(formatTimeNear(words, moment, now: now));
  }

  /// [window]'s name and number in the number's colour, as the memory's stick
  /// and the processor's chip are: one reading, one colour — of the number
  /// said, rounded once.
  static TextSpan _reading(
    AppLocalizations words,
    ThemeData theme,
    TextStyle quiet,
    RateLimitWindowKind kind,
    RateLimitWindow window,
  ) {
    final said = window.usedPercentage.roundToDouble();
    return TextSpan(
      text: '${_windowName(words, kind)} ${formatWholePercent(said)}',
      style: quiet.copyWith(color: limitColour(theme, said)),
    );
  }

  static String _windowName(AppLocalizations words, RateLimitWindowKind kind) =>
      switch (kind) {
        RateLimitWindowKind.fiveHour => words.limitFiveHour,
        RateLimitWindowKind.sevenDay => words.limitSevenDay,
      };
}

/// A window's words in the card of [StatusBarLimits]: how much of it is
/// used, the whole percent the bar shows, and when it resets.
typedef _CardWindow = ({String used, double percent, String resets});

/// The login's words in the card of [StatusBarLimits]: its word, c1 or the
/// shared login's, its windows, and when its numbers changed.
typedef _CardLogin = ({
  String account,
  List<_CardWindow> windows,
  String changed,
});

/// The card [StatusBarLimits] opens over itself under a resting pointer:
/// «давай сделаем не тултипом, а в виде небольшой карточки серого цвета»
/// (the owner, 2026-12-04). A card of the panel ([HoverCardSurface]) on the
/// panel's grey, as the session's name opens its card on the same bar, with
/// that card's waits: it opens after the panel's first card's wait, so a
/// pointer crossing the bar opens nothing, and stays a moment once the
/// pointer has left the item, for it to go up onto the card. Its words can
/// be selected and copied, as in every card of the panel.
final class _LimitsCard extends StatefulWidget {
  const _LimitsCard({required this.login, required this.child});

  final _CardLogin login;
  final Widget child;

  @override
  State<_LimitsCard> createState() => _LimitsCardState();
}

final class _LimitsCardState extends State<_LimitsCard> {
  final _portal = OverlayPortalController();
  final _item = GlobalKey();
  Timer? _opening;
  Timer? _closing;
  bool _onItem = false;
  bool _onCard = false;

  /// The wait of the panel's first card, the name's card's too.
  static const _wait = Duration(milliseconds: 250);

  /// How long the card stays once the pointer has left it or the item.
  static const _grace = Duration(milliseconds: 150);

  @override
  void dispose() {
    _opening?.cancel();
    _closing?.cancel();
    super.dispose();
  }

  void _enterItem() {
    _onItem = true;
    _closing?.cancel();
    if (_portal.isShowing) return;
    _opening?.cancel();
    _opening = Timer(_wait, () {
      if (mounted && _onItem) _portal.show();
    });
  }

  void _leaveItem() {
    _onItem = false;
    _opening?.cancel();
    _closeSoon();
  }

  void _enterCard() {
    _onCard = true;
    _closing?.cancel();
  }

  void _leaveCard() {
    _onCard = false;
    _closeSoon();
  }

  void _closeSoon() {
    _closing?.cancel();
    _closing = Timer(_grace, () {
      if (!mounted || _onItem || _onCard) return;
      if (_portal.isShowing) _portal.hide();
    });
  }

  @override
  Widget build(BuildContext context) => OverlayPortal(
    controller: _portal,
    overlayChildBuilder: _card,
    child: MouseRegion(
      key: _item,
      onEnter: (_) => _enterItem(),
      onExit: (_) => _leaveItem(),
      child: widget.child,
    ),
  );

  Widget _card(BuildContext context) {
    final overlay = Overlay.of(context).context.findRenderObject();
    final item = _item.currentContext?.findRenderObject();
    if (overlay is! RenderBox || item is! RenderBox || !item.hasSize) {
      return const SizedBox.shrink();
    }
    final at =
        overlay.globalToLocal(item.localToGlobal(Offset.zero)) & item.size;
    final panel = Theme.of(context).brightness == Brightness.dark
        ? saqlumeDarkTheme
        : saqlumeTheme;
    return Theme(
      data: panel,
      child: CustomSingleChildLayout(
        delegate: _OverItem(at),
        child: MouseRegion(
          key: const ValueKey('status-bar-limits-card'),
          onEnter: (_) => _enterCard(),
          onExit: (_) => _leaveCard(),
          child: SelectionArea(child: _LimitsFacts(widget.login)),
        ),
      ),
    );
  }
}

/// Lays the card out over [item], its middle over the item's, as wide as
/// what it says up to a card of the panel, and kept inside the window; under
/// the item where there is no room above.
final class _OverItem extends SingleChildLayoutDelegate {
  const _OverItem(this.item);

  final Rect item;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final window = constraints.biggest;
    return BoxConstraints(
      maxWidth: math.max(
        0.0,
        math.min(cardWidth, window.width - 2 * cardMargin),
      ),
      maxHeight: math.max(0.0, window.height - 2 * cardMargin),
    );
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final x = (item.center.dx - childSize.width / 2)
        .clamp(
          cardMargin,
          math.max(cardMargin, size.width - childSize.width - cardMargin),
        )
        .toDouble();
    final above = item.top - childSize.height;
    final y = above >= cardMargin
        ? above
        : math.max(
            0.0,
            math.min(item.bottom, size.height - childSize.height - cardMargin),
          );
    return Offset(x, y);
  }

  @override
  bool shouldRelayout(_OverItem oldDelegate) => item != oldDelegate.item;
}

/// What the card of [StatusBarLimits] says, in a column: «тултип сделай
/// в колонку: c1 / 7д: 0% / сброс ... / обновились ... 5-часовой и недельный
/// в одной строке» and «c1 замени на "аккаунт c1" как в карточке агентов»
/// (the owner, 2026-12-04). The login's account as the card of an agent says
/// it, the login in the cards' yellow; its windows side by side, each number
/// over its reset and in the bar's colour from 75 ([limitColour]), the
/// card's own words under it; then when its numbers changed. The resets and
/// the change in the card's quiet colour.
final class _LimitsFacts extends StatelessWidget {
  const _LimitsFacts(this.login);

  final _CardLogin login;

  /// The room between two windows' columns.
  static const _between = 16.0;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final body = theme.textTheme.bodySmall;
    final quiet = body?.copyWith(color: cardQuietColour(theme));
    TextStyle? used(double percent) => percent >= 75
        ? body?.copyWith(color: limitColour(theme, percent))
        : body;
    Widget cell(int column, Widget child) => Padding(
      padding: EdgeInsetsDirectional.only(start: column > 0 ? _between : 0),
      child: child,
    );
    return HoverCardSurface(
      children: [
        Text.rich(
          sentenceAround(
            words.sessionAccount,
            login.account,
            valueStyle: TextStyle(color: cardLabelColour(theme)),
          ),
          style: body,
        ),
        Table(
          defaultColumnWidth: const IntrinsicColumnWidth(),
          children: [
            TableRow(
              children: [
                for (final (column, window) in login.windows.indexed)
                  cell(column, Text(window.used, style: used(window.percent))),
              ],
            ),
            TableRow(
              children: [
                for (final (column, window) in login.windows.indexed)
                  cell(column, Text(window.resets, style: quiet)),
              ],
            ),
          ],
        ),
        Text(login.changed, style: quiet),
      ],
    );
  }
}
