import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/scheduler.dart' show SchedulerBinding;
import 'package:material_ui/material_ui.dart';

import '../app/formatting.dart';
import '../app/localized_app.dart' show saqlumeDarkTheme, saqlumeTheme;
import '../core/model/agent_session.dart';
import '../core/model/limit_pace.dart';
import '../core/model/rate_limits.dart';
import '../core/model/window_values.dart';
import '../l10n/app_localizations.dart';
import '../launch/limits_poller.dart' show LimitsPoller;
import '../panel/blocks/vendor_mark.dart';
import '../panel/card_beside.dart' show cardMargin, cardWidth;
import '../panel/hover_card.dart'
    show HoverCardSurface, cardLabelColour, cardQuietColour, sentenceAround;
import '../shared/charts/metric_chart.dart';
import '../shared/shorter_beside.dart';
import '../shared/sign_beside.dart';
import '../shared/whole_commands.dart' show CopiedAsWritten;
import '../shared/window_measure.dart' show measuredTheme;
import 'status_bar.dart' show WindowStatusBar, statusBarQuiet;
import 'status_bar_row.dart' show StatusBarRow;

/// The logins whose limits the window's status bar shows, read at [now], in
/// the helper's order (the shared login first, then by alias): every login
/// with a window still running whose numbers were checked no longer than
/// they are kept for, whichever session the centre shows, and with none.
///
/// «лимиты cluade показывать всегда для всех аккаунтов … если данные
/// не обновлялись больше суток, не показывать» (the owner, 2026-12-08,
/// task 232), in place of the centre session's own login alone of
/// 2026-12-04. Numbers no longer fresh ([limitsFreshFor]) stand faded
/// ([limitsFaded]): the book keeps a login's numbers from the last poll
/// ([LimitsPoller]) or status line of its sessions, and with neither they
/// stop moving while its limits go on being used elsewhere.
List<LoginRateLimits> limitsInSight(
  List<LoginRateLimits> all,
  DateTime now, [
  WindowValues values = const WindowValues(),
]) => [
  for (final login in all)
    if (_running(login, now).isNotEmpty &&
        now.difference(login.checkedAt) <= limitsKeptFor(values))
      login,
];

/// How long after its numbers were last checked a login's limits stay in the
/// bar: «если данные не обновлялись больше суток, не показывать» (the
/// owner, 2026-12-08).
Duration limitsKeptFor(WindowValues values) =>
    values.time(WindowNumber.limitsGoneAfter);

/// How long after its numbers were last checked a login's limits stand in full:
/// «если данным больше часа, то показывать тусклым цветом (и текст,
/// и значок)» (the owner, 2026-12-08).
Duration limitsFreshFor(WindowValues values) =>
    values.time(WindowNumber.limitsDimAfter);

/// How much of itself a login's item is drawn with once its numbers are
/// older than [limitsFreshFor]: the fade of the panel's blocks whose
/// numbers the helper no longer refreshes.
const limitsFadedOpacity = 0.45;

/// Whether [login]'s numbers, read at [now], were checked longer than
/// [limitsFreshFor] ago, and its item stands faded.
bool limitsFaded(
  LoginRateLimits login,
  DateTime now, [
  WindowValues values = const WindowValues(),
]) => now.difference(login.checkedAt) > limitsFreshFor(values);

/// The first moment after [now] at which the bar says other things of
/// [inSight], the logins [limitsInSight] gave at [now], with no new numbers:
/// a login's item fades ([limitsFaded]) or leaves ([limitsKeptFor]), one of
/// its windows resets, or a forecast of one is past ([LimitPace]). None when nothing in sight changes with the clock.
DateTime? limitsNextChange(
  List<LoginRateLimits> inSight,
  DateTime now, [
  WindowValues values = const WindowValues(),
]) {
  // One microsecond past each age, as the ages compare strictly.
  const tick = Duration(microseconds: 1);
  DateTime? next;
  void consider(DateTime moment) {
    if (moment.isAfter(now) && (next == null || moment.isBefore(next!))) {
      next = moment;
    }
  }

  for (final login in inSight) {
    consider(login.checkedAt.add(limitsFreshFor(values) + tick));
    consider(login.checkedAt.add(limitsKeptFor(values) + tick));
    for (final (_, window) in _running(login, now)) {
      if (window.resetsAt case final reset?) consider(reset.add(resetGrace));
    }
    for (final (pace, reset) in _paces(login, now, values)) {
      consider(switch (pace) {
        LimitRunsOut(:final goesAt) => goesAt,
        LimitLasts() => reset,
      });
    }
    if (login.polled case final polled?) {
      consider(polled.at.add(limitsFreshFor(values) + tick));
      for (final model in _models(login, now, values)) {
        if (model.limit.resetsAt case final reset?) {
          consider(reset.add(resetGrace));
        }
      }
    }
  }
  return next;
}

/// The colour of a limit used [percent]: the bar's quiet grey under 75, then
/// as [MetricChart.usedColour] says.
Color limitColour(ThemeData theme, double percent) => MetricChart.usedColour(
  percent,
  calm: statusBarQuiet(theme),
  ground: theme.brightness,
);

/// How long a window whose reset has passed still stands: a poll goes out
/// right after the reset ([LimitsPoller]), and its answer takes the number's
/// place without the item leaving the bar and coming back.
const resetGrace = Duration(minutes: 1);

/// Whether [window] still says something at [now]: its reset is ahead, or
/// no longer than [resetGrace] behind, or it has not begun.
bool _stands(RateLimitWindow window, DateTime now) =>
    window.resetsAt?.add(resetGrace).isAfter(now) ?? true;

/// [login]'s windows that still stand at [now], in [RateLimitWindowKind]'s
/// order. The helper's book keeps a window past its reset until a poll or a
/// status line says otherwise.
List<(RateLimitWindowKind, RateLimitWindow)> _running(
  LoginRateLimits login,
  DateTime now,
) => [
  for (final kind in RateLimitWindowKind.values)
    if (login.windows[kind] case final window? when _stands(window, now))
      (kind, window),
];

/// What the last poll said of [login], while it is no older than
/// [limitsFreshFor] at [now]: no session refreshes it.
PolledLimits? _polled(
  LoginRateLimits login,
  DateTime now,
  WindowValues values,
) => switch (login.polled) {
  final polled? when now.difference(polled.at) <= limitsFreshFor(values) =>
    polled,
  _ => null,
};

/// The limits of single models that still stand at [now].
List<ModelLimit> _models(
  LoginRateLimits login,
  DateTime now,
  WindowValues values,
) => [
  for (final model
      in _polled(login, now, values)?.models ?? const <ModelLimit>[])
    if (_stands(model.limit, now)) model,
];

/// The pace of [login]'s window of [kind] at [now]; none on numbers that
/// stand faded.
LimitPace? _paceOf(
  LoginRateLimits login,
  RateLimitWindowKind kind,
  RateLimitWindow window,
  DateTime now,
  WindowValues values,
) => limitsFaded(login, now, values)
    ? null
    : limitPace(window, kind, readAt: login.checkedAt, now: now);

/// The pace of a [model]'s own week at [now], by the poll that said it.
LimitPace? _paceOfModel(
  LoginRateLimits login,
  ModelLimit model,
  DateTime now,
) => switch (login.polled) {
  final polled? => limitPace(
    model.limit,
    RateLimitWindowKind.sevenDay,
    readAt: polled.at,
    now: now,
  ),
  null => null,
};

/// Every pace [login]'s card says at [now], with the reset of its window.
List<(LimitPace, DateTime)> _paces(
  LoginRateLimits login,
  DateTime now,
  WindowValues values,
) => [
  for (final (kind, window) in _running(login, now))
    if ((_paceOf(login, kind, window, now, values), window.resetsAt) case (
      final pace?,
      final reset?,
    ))
      (pace, reset),
  for (final model in _models(login, now, values))
    if ((_paceOfModel(login, model, now), model.limit.resetsAt) case (
      final pace?,
      final reset?,
    ))
      (pace, reset),
];

/// The one limit of [login] whose end the bar itself says: of those used
/// from 75% that run out before their reset, the one that does so first. The
/// bar says no other: under 75% a week worked on weekdays alone would often
/// read as running out.
RateLimitWindow? _soonestOut(
  LoginRateLimits login,
  DateTime now,
  WindowValues values,
) {
  (RateLimitWindow, DateTime)? soonest;
  void consider(RateLimitWindow window, LimitPace? pace) {
    if (pace is! LimitRunsOut || window.usedPercentage.round() < 75) return;
    if (soonest case (_, final at) when !pace.at.isBefore(at)) return;
    soonest = (window, pace.at);
  }

  for (final (kind, window) in _running(login, now)) {
    consider(window, _paceOf(login, kind, window, now, values));
  }
  for (final model in _models(login, now, values)) {
    consider(model.limit, _paceOfModel(login, model, now));
  }
  return soonest?.$1;
}

/// How much of the Claude subscription's limits one login has used, an item
/// of the right end of the window's status bar ([WindowStatusBar]), one for
/// each login in sight ([limitsInSight]): Claude's spark, the login's alias,
/// «название аккаунта сразу после значка claude» (the owner, 2026-12-08),
/// then `5ч 32% · 7д 57%`, each number in its own colour ([limitColour]), and
/// a model's own limit from 75%, `Fable 82%` («И в полосе, когда он от 75%»,
/// the owner, 2026-12-22, task 385), and after the limit that runs out first
/// when it does, `7д 80%, до ~пт` ([_soonestOut], task 648), while [pace]:
/// «с возможностью выключить в строке для тех, у кого места мало» (the
/// owner, 2027-01-02). In a bar too narrow the forecasts go before any limit
/// does ([StatusBarRow]).
/// Its numbers older than [limitsFreshFor], the spark and the words alike
/// stand faded ([limitsFaded]). The owner's choices of 2026-12-03: the
/// resets on hover, and a press that opens nothing.
///
/// A pointer resting on it opens a card ([StatusBarCard]) that says the login,
/// each of its windows with when it resets, «при наведении на лимиты
/// показывай дату сброса» (the owner, 2026-12-03), and when its numbers last
/// changed. VoiceOver reads the same lines from the item.
///
/// codex's limits (task 79) stand the same way, after Claude's logins:
/// OpenAI's knot for the spark, in the bar's quiet colour as a codex
/// session's name has it in the words' colour, and no account, since the
/// helper knows one codex account; its card names codex where Claude's
/// names the login.
final class StatusBarLimits extends StatelessWidget {
  const StatusBarLimits({
    super.key,
    required this.login,
    required this.now,
    this.vendor = AgentVendor.claude,
    this.pace = true,
  });

  /// The login the item says, with a window still running at [now].
  final LoginRateLimits login;

  /// Whose subscription the limits are: Claude's, a login each, or codex's.
  final AgentVendor vendor;

  /// Whether the item itself says when a limit runs out; its card does
  /// either way.
  final bool pace;

  /// When the windows are read: one whose reset is not after it is over.
  final DateTime now;

  /// The side of the bar's type, the session line's.
  static const _size = 11.0;

  /// The widest its card grows: two windows side by side, each with its
  /// forecast whole, «к сбросу будет занято ~84%». Wider than a card of the
  /// panel, as over the bar there is the whole window.
  static const _cardWidth = 440.0;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final quiet = TextStyle(fontSize: _size, color: statusBarQuiet(theme));
    // The spark at the size it has beside a session's name set at the
    // bar's type: «у уменьшенных названий сессий пусть и значок будет
    // меньше. это общее правило» (the owner, 2026-11-06).
    final scale = VendorMark.scaleBeside(_size);
    final values = WindowValues.of(context);
    final facts = _facts(words, values);
    final out = pace ? _soonestOut(login, now, values) : null;
    final row = Row(
      key: ValueKey(
        vendor == AgentVendor.claude
            ? 'status-bar-limits'
            : 'status-bar-${vendor.name}-limits',
      ),
      mainAxisSize: MainAxisSize.min,
      children: [
        SignBeside(
          style: quiet,
          // The spark's width for either sign, as beside a session's name.
          width: VendorMark.sideOf(AgentVendor.claude) * scale,
          child: VendorMark(
            vendor,
            size: VendorMark.sideOf(vendor) * scale,
            color: vendor == AgentVendor.claude
                ? claudeColour
                : statusBarQuiet(theme),
          ),
        ),
        const SizedBox(width: 3),
        // At its own width, as every item of the right end stands; without
        // the forecast where the bar has no room for it.
        Flexible(
          child: ShorterBeside(
            shorter: out == null
                ? null
                : _numbers(words, theme, quiet, facts.account, values),
            child: _numbers(
              words,
              theme,
              quiet,
              facts.account,
              values,
              out: out,
            ),
          ),
        ),
      ],
    );
    // VoiceOver reads the card's lines from the item: the card opens only
    // under a resting pointer. The card itself stands in full: it says when
    // the numbers changed.
    return Semantics(
      tooltip: _said(words, facts),
      child: StatusBarCard(
        cardKey: const ValueKey('status-bar-limits-card'),
        maxWidth: _cardWidth,
        card: (_) => _LimitsFacts(facts),
        child: limitsFaded(login, now, values)
            ? Opacity(opacity: limitsFadedOpacity, child: row)
            : row,
      ),
    );
  }

  /// The login's alias and its numbers, [out]'s with when it runs out.
  Widget _numbers(
    AppLocalizations words,
    ThemeData theme,
    TextStyle quiet,
    String? account,
    WindowValues values, {
    RateLimitWindow? out,
  }) {
    List<TextSpan> number(
      String name,
      RateLimitWindow window,
      LimitPace? pace,
    ) => [
      _reading(theme, quiet, name, window),
      if (pace is LimitRunsOut && identical(window, out))
        TextSpan(
          text: words.limitBarRunsOut(
            pace.byDay
                ? formatWeekday(words, pace.named)
                : formatClockTime(words, pace.named),
          ),
          style: quiet,
        ),
    ];
    return Text.rich(
      TextSpan(
        children: [
          if (vendor == AgentVendor.claude) TextSpan(text: '$account '),
          for (final (index, (kind, window)) in _running(
            login,
            now,
          ).indexed) ...[
            if (index > 0) TextSpan(text: ' · ', style: quiet),
            ...number(
              _windowName(words, kind),
              window,
              _paceOf(login, kind, window, now, values),
            ),
          ],
          for (final model in _models(login, now, values))
            if (model.limit.usedPercentage.round() >= 75) ...[
              TextSpan(text: ' · ', style: quiet),
              ...number(
                model.name,
                model.limit,
                _paceOfModel(login, model, now),
              ),
            ],
        ],
      ),
      style: quiet,
      maxLines: 1,
      softWrap: false,
    );
  }

  /// The card's words for [login]: its account, each of its windows' number
  /// and reset, and when its numbers changed.
  _CardLogin _facts(AppLocalizations words, WindowValues values) => (
    account: vendor == AgentVendor.claude
        ? login.accountSlot ?? words.loginShared
        : null,
    vendor: vendorLabel(words, vendor),
    windows: [
      for (final (kind, window) in _running(login, now))
        _cardWindow(
          words,
          _windowName(words, kind),
          window,
          _paceOf(login, kind, window, now, values),
        ),
    ],
    models: [
      for (final model in _models(login, now, values))
        _cardWindow(
          words,
          model.name,
          model.limit,
          _paceOfModel(login, model, now),
        ),
    ],
    credits: [
      if (_polled(login, now, values) case final polled?) ...[
        if (_credits(words, polled.credits) case final credits?)
          words.limitCredits(credits),
        if (polled.resetCredits case final count? when count > 0)
          words.limitResetCredits(count),
      ],
    ],
    changed: _received(words, login.checkedAt),
  );

  _CardWindow _cardWindow(
    AppLocalizations words,
    String name,
    RateLimitWindow window,
    LimitPace? pace,
  ) => (
    used: words.limitCardUsed(name, formatWholePercent(window.usedPercentage)),
    percent: window.usedPercentage.roundToDouble(),
    resets: switch (window.resetsAt) {
      final reset? => words.limitCardResets(
        formatTimeAhead(words, reset, now: now),
      ),
      null => words.limitCardNotBegun,
    },
    pace: switch (pace) {
      LimitRunsOut() => words.limitCardRunsOut(_nearly(words, pace)),
      LimitLasts(:final percent) => words.limitCardLasts(
        formatWholePercent(percent.toDouble()),
      ),
      null => null,
    },
  );

  /// When a limit runs out by [pace], as near as the forecast is: five
  /// hours by the clock; a week by its day, in the card «сегодня», «завтра»
  /// or «1 янв.».
  String _nearly(AppLocalizations words, LimitRunsOut pace) => pace.byDay
      ? formatDayAhead(words, pace.named, now: now)
      : formatClockTime(words, pace.named);

  /// «12.40 $», the ISO code for a currency whose sign is not one of the
  /// three; «250» for credits counted by the piece.
  static String? _credits(AppLocalizations words, CreditBalance? balance) {
    if (balance == null) return null;
    if (balance.unlimited) return words.limitCreditsUnlimited;
    final amount = balance.amount;
    if (amount == null) return null;
    return switch (balance.currency) {
      final currency? =>
        '${formatDecimal(amount, digits: 2, keepNoughts: true)} '
            '${const {'USD': r'$', 'EUR': '€', 'GBP': '£'}[currency] ?? currency}',
      null => formatDecimal(amount, digits: 2),
    };
  }

  /// [login] as VoiceOver reads it: a line each, the account or codex as
  /// the card heads it, a window's number before its reset.
  static String _said(AppLocalizations words, _CardLogin login) => [
    switch (login.account) {
      final account? => words.sessionAccount(account),
      null => login.vendor,
    },
    for (final window in [...login.windows, ...login.models]) ...[
      window.used,
      window.resets,
      // «~» is not read aloud.
      if (window.pace case final pace?)
        pace.replaceFirst('~', '${words.limitAbout} '),
    ],
    ...login.credits,
    login.changed,
  ].join('\n');

  /// When a login's numbers were last checked, at [moment]: «обновились в 20:15»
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

  /// A window's [name] and number in the number's colour, as the memory's stick
  /// and the processor's chip are: one reading, one colour — of the number
  /// said, rounded once.
  static TextSpan _reading(
    ThemeData theme,
    TextStyle quiet,
    String name,
    RateLimitWindow window,
  ) {
    final said = window.usedPercentage.roundToDouble();
    return TextSpan(
      text: '$name ${formatWholePercent(said)}',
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
/// used, the whole percent the bar shows, when it resets, and where it goes
/// at the pace so far ([LimitPace]).
typedef _CardWindow = ({
  String used,
  double percent,
  String resets,
  String? pace,
});

/// The login's words in the card of [StatusBarLimits]: its word, c1 or the
/// shared login's, none for codex's one account, whose program's name
/// heads the card instead; its windows, the limits of single models, a line
/// for each kind of credits, and when its numbers were checked.
typedef _CardLogin = ({
  String? account,
  String vendor,
  List<_CardWindow> windows,
  List<_CardWindow> models,
  List<String> credits,
  String changed,
});

/// The card an item of the status bar opens over itself under a resting
/// pointer, [StatusBarLimits]'s first:
/// «давай сделаем не тултипом, а в виде небольшой карточки серого цвета»
/// (the owner, 2026-12-04). A card of the panel ([HoverCardSurface]) on the
/// panel's grey, as the session's name opens its card on the same bar, with
/// that card's waits: it opens after the panel's first card's wait, so a
/// pointer crossing the bar opens nothing, and stays a moment once the
/// pointer has left the item, for it to go up onto the card. Its words can
/// be selected and copied, as in every card of the panel.
final class StatusBarCard extends StatefulWidget {
  const StatusBarCard({
    super.key,
    required this.card,
    required this.cardKey,
    this.maxWidth = cardWidth,
    required this.child,
  });

  /// What the card says, on its [HoverCardSurface].
  final WidgetBuilder card;

  /// The card's own key, for the tests to find it by.
  final Key cardKey;

  /// The widest the card grows for what it says.
  final double maxWidth;

  /// The item.
  final Widget child;

  @override
  State<StatusBarCard> createState() => _StatusBarCardState();
}

final class _StatusBarCardState extends State<StatusBarCard> {
  final _portal = OverlayPortalController();
  final _item = GlobalKey();
  Timer? _opening;
  Timer? _closing;
  bool _onItem = false;
  bool _onCard = false;

  /// The wait of the panel's first card, the name's card's too.
  Duration get _wait => WindowValues.now(context).time(WindowNumber.cardWait);

  /// How long the card stays once the pointer has left it or the item.
  Duration get _grace =>
      WindowValues.now(context).time(WindowNumber.cardLinger);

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
      if (!mounted || !_onItem) return;
      _portal.show();
      _watchItem();
    });
  }

  /// While the card is open, after each frame: the card goes with its item
  /// once the item is no longer painted, as a login the bar has no room for
  /// any more ([StatusBarRow]) — with the pointer on the card, nothing else
  /// would close it.
  void _watchItem() {
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_portal.isShowing) return;
      if (_itemPainted()) {
        _watchItem();
      } else {
        _onCard = false;
        _portal.hide();
      }
    });
  }

  /// Whether every render object over the item paints its way down to it.
  bool _itemPainted() {
    RenderObject? child = _item.currentContext?.findRenderObject();
    if (child == null || !child.attached) return false;
    for (var parent = child.parent; parent != null; parent = parent.parent) {
      if (!parent.paintsChild(child!)) return false;
      child = parent;
    }
    return true;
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

  // The card's place comes from the item's layout of the same frame, not of
  // the frame the card was built in: an item that moves under an open card,
  // as when a window resets and the item grows shorter or the logins before
  // it change, takes its card along.
  @override
  Widget build(BuildContext context) => OverlayPortal.overlayChildLayoutBuilder(
    controller: _portal,
    overlayChildBuilder: _card,
    child: MouseRegion(
      key: _item,
      onEnter: (_) => _enterItem(),
      onExit: (_) => _leaveItem(),
      child: widget.child,
    ),
  );

  Widget _card(BuildContext context, OverlayChildLayoutInfo info) {
    final at = MatrixUtils.transformRect(
      info.childPaintTransform,
      Offset.zero & info.childSize,
    );
    final panel = measuredTheme(
      context,
      Theme.of(context).brightness == Brightness.dark
          ? saqlumeDarkTheme
          : saqlumeTheme,
    );
    return Theme(
      data: panel,
      child: CustomSingleChildLayout(
        delegate: _OverItem(at, widget.maxWidth),
        child: MouseRegion(
          key: widget.cardKey,
          onEnter: (_) => _enterCard(),
          onExit: (_) => _leaveCard(),
          child: SelectionArea(
            child: CopiedAsWritten(child: Builder(builder: widget.card)),
          ),
        ),
      ),
    );
  }
}

/// Lays the card out over [item], its middle over the item's, as wide as
/// what it says up to [maxWidth], and kept inside the window; under
/// the item where there is no room above.
final class _OverItem extends SingleChildLayoutDelegate {
  const _OverItem(this.item, this.maxWidth);

  final Rect item;
  final double maxWidth;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final window = constraints.biggest;
    return BoxConstraints(
      maxWidth: math.max(
        0.0,
        math.min(maxWidth, window.width - 2 * cardMargin),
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
  bool shouldRelayout(_OverItem oldDelegate) =>
      item != oldDelegate.item || maxWidth != oldDelegate.maxWidth;
}

/// What the card of [StatusBarLimits] says, in a column: «тултип сделай
/// в колонку: c1 / 7д: 0% / сброс ... / обновились ... 5-часовой и недельный
/// в одной строке» and «c1 замени на "аккаунт c1" как в карточке агентов»
/// (the owner, 2026-12-04). The login's account as the card of an agent says
/// it, the login in the cards' yellow; its windows side by side, each number
/// over its reset and its forecast and in the bar's colour from 75
/// ([limitColour]), the card's own words under it; each model's own limit and the credits, a line
/// each; then when its numbers were checked. The resets and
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
        switch (login.account) {
          final account? => Text.rich(
            sentenceAround(
              words.sessionAccount,
              account,
              valueStyle: TextStyle(color: cardLabelColour(theme)),
            ),
            style: body,
          ),
          null => Text(login.vendor, style: body),
        },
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
            if (login.windows.any((window) => window.pace != null))
              TableRow(
                children: [
                  for (final (column, window) in login.windows.indexed)
                    cell(column, Text(window.pace ?? '', style: quiet)),
                ],
              ),
          ],
        ),
        // A line each and not a third column, which would break the resets
        // over two lines in a card of the panel's width.
        for (final model in login.models) ...[
          Text.rich(
            TextSpan(
              children: [
                TextSpan(text: '${model.used}  ', style: used(model.percent)),
                TextSpan(text: model.resets, style: quiet),
              ],
            ),
            style: body,
          ),
          if (model.pace case final pace?) Text(pace, style: quiet),
        ],
        for (final credits in login.credits) Text(credits, style: body),
        Text(login.changed, style: quiet),
      ],
    );
  }
}
