/// The sign of a merge or pull request beside its link in a task's fields,
/// and the card under the link (task 645).
library;

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show BoxHeightStyle;

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import '../app/formatting.dart';
import '../app/localized_app.dart' show saqlumeDarkTheme, saqlumeTheme;
import '../core/model/window_values.dart';
import '../l10n/app_localizations.dart';
import '../panel/blocks/agent_marks.dart';
import '../panel/blocks/agents_block.dart' show markMoving;
import '../panel/card_beside.dart' show cardMargin, cardWidth;
import '../panel/hover_card.dart' show HoverCardSurface, cardQuietColour;
import '../project/review_answer.dart';
import '../project/review_link.dart';
import '../project/review_states.dart';
import '../project/worktree_list.dart' show RepoHost;
import '../shared/cut_line.dart' show PartCardNotification, SizedWidgetSpan;
import '../shared/window_measure.dart';

/// The states of the requests the links below may show; with none above, or
/// [states] null as the owner has them off, a link has no sign and nothing is
/// asked.
class ReviewsScope extends InheritedWidget {
  const ReviewsScope({super.key, required this.states, required super.child});

  final ReviewStates? states;

  static ReviewStates? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ReviewsScope>()?.states;

  @override
  bool updateShouldNotify(ReviewsScope old) => old.states != states;
}

/// Tells [states] when the owner is back in the app, where a login made in a
/// terminal is looked for at once.
class ReviewsHost extends StatefulWidget {
  const ReviewsHost({
    super.key,
    required this.states,
    required this.shown,
    required this.child,
  });

  final ReviewStates states;
  final bool shown;
  final Widget child;

  @override
  State<ReviewsHost> createState() => _ReviewsHostState();
}

class _ReviewsHostState extends State<ReviewsHost> {
  late final _life = AppLifecycleListener(
    onResume: () => widget.states.returned(),
  );

  @override
  void initState() {
    super.initState();
    _life;
  }

  @override
  void dispose() {
    _life.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ReviewsScope(
    states: widget.shown ? widget.states : null,
    child: widget.child,
  );
}

const _markSize = 14.0;
const _markGap = 2.0;

/// The place of a request's sign after its link: as wide before the first
/// answer as with a sign, or the words after it would jump.
const reviewMarkSize = Size(_markGap + _markSize, _markSize);

/// The sign of [link] after its words. The link says by [over] where the
/// pointer came onto it, null once it has left; [onEnter] and [onExit] say the
/// same of the sign itself, and a press on it is [onTap].
SizedWidgetSpan reviewMarkSpan(
  ReviewLink link, {
  required bool asks,
  required ValueListenable<Offset?> over,
  required ValueChanged<Offset> onEnter,
  required VoidCallback onExit,
  required VoidCallback onTap,
}) => SizedWidgetSpan(
  size: reviewMarkSize,
  child: SizedBox.fromSize(
    size: reviewMarkSize,
    child: MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (event) => onEnter(event.position),
      onExit: (_) => onExit(),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTap: onTap,
        child: ReviewMark(link, asks: asks, over: over),
      ),
    ),
  ),
);

/// The sign of [link], and its card while the pointer stays over the link.
class ReviewMark extends StatefulWidget {
  const ReviewMark(
    this.link, {
    super.key,
    required this.asks,
    required this.over,
  });

  final ReviewLink link;

  /// Whether its state is asked for while it is on the screen; else by the
  /// card alone, as of a task that is closed.
  final bool asks;

  /// Where the pointer came onto the link, in the window.
  final ValueListenable<Offset?> over;

  @override
  State<ReviewMark> createState() => _ReviewMarkState();
}

class _ReviewMarkState extends State<ReviewMark> {
  final _card = OverlayPortalController();
  Timer? _opening;
  ReviewStates? _states;
  ReviewClaim? _claim;

  /// Whether the tab or page it is in is the one shown.
  var _shown = true;

  /// The lists it stands in, the nearest first.
  var _lists = <ScrollableState>[];

  /// How long the pointer stays before the card opens and asks: as over a
  /// commit, or the cards' own wait where the owner made that longer.
  static const _wait = Duration(milliseconds: 400);

  @override
  void initState() {
    super.initState();
    widget.over.addListener(_pointer);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _shown = TickerMode.valuesOf(context).enabled && Visibility.of(context);
    final lists = <ScrollableState>[];
    var list = Scrollable.maybeOf(context);
    while (list != null) {
      lists.add(list);
      list = Scrollable.maybeOf(list.context);
    }
    _unlisten();
    _lists = lists;
    for (final list in _lists) {
      list.position.addListener(_scrolled);
    }
    final states = ReviewsScope.of(context);
    if (states != _states) {
      _states = states;
      _claimAnew();
    }
    _states?.looked();
  }

  @override
  void didUpdateWidget(ReviewMark old) {
    super.didUpdateWidget(old);
    if (old.over != widget.over) {
      old.over.removeListener(_pointer);
      widget.over.addListener(_pointer);
    }
    if (old.link != widget.link || old.asks != widget.asks) _claimAnew();
  }

  @override
  void dispose() {
    widget.over.removeListener(_pointer);
    _opening?.cancel();
    _unlisten();
    _claim?.release();
    super.dispose();
  }

  void _claimAnew() {
    _claim?.release();
    _claim = widget.asks
        ? _states?.claim(widget.link, seen: () => mounted && _seen)
        : null;
  }

  void _unlisten() {
    for (final list in _lists) {
      list.position.removeListener(_scrolled);
    }
  }

  void _scrolled() {
    _states?.looked();
    _opening?.cancel();
    if (_card.isShowing) _card.hide();
  }

  /// Whether the owner can see it: on a tab shown, and inside what each list
  /// round it shows.
  bool get _seen {
    if (!_shown) return false;
    final at = _rectOf(context);
    return at != null &&
        _lists.every((list) {
          final window = list.mounted ? _rectOf(list.context) : null;
          return window != null && window.overlaps(at);
        });
  }

  static Rect? _rectOf(BuildContext context) =>
      switch (context.findRenderObject()) {
        final RenderBox box when box.attached && box.hasSize =>
          switch (box.localToGlobal(Offset.zero) & box.size) {
            // A row its list keeps and does not draw has no place.
            final rect when rect.isFinite => rect,
            _ => null,
          },
        _ => null,
      };

  void _pointer() {
    _opening?.cancel();
    PartCardNotification(over: widget.over.value != null).dispatch(context);
    if (widget.over.value == null) {
      if (_card.isShowing) _card.hide();
      return;
    }
    final wait = WindowValues.now(context).time(WindowNumber.cardWait);
    _opening = Timer(wait > _wait ? wait : _wait, () {
      if (!mounted) return;
      _states?.askByCard(widget.link);
      _card.show();
    });
  }

  @override
  Widget build(BuildContext context) {
    final states = _states;
    final mark = Align(
      alignment: Alignment.centerRight,
      child: states == null
          ? null
          : ValueListenableBuilder(
              valueListenable: states.of(widget.link),
              builder: (context, seen, _) => switch (seen.state) {
                final state? => _signed(
                  context,
                  reviewSign(state),
                  stale: seen.trouble != null,
                ),
                null => const SizedBox.square(dimension: _markSize),
              },
            ),
    );
    return OverlayPortal(
      controller: _card,
      overlayChildBuilder: (context) => IgnorePointer(
        child: WindowSized(child: Builder(builder: _cardUnder)),
      ),
      child: mark,
    );
  }

  static Widget _signed(
    BuildContext context,
    ReviewSign sign, {
    required bool stale,
  }) => Semantics(
    label: AppLocalizations.of(context)!.reviewSignWord(sign.name),
    child: ReviewSignMark(sign, stale: stale),
  );

  Widget _cardUnder(BuildContext context) {
    final overlay = Overlay.of(context).context.findRenderObject();
    final states = _states;
    final at = _line();
    if (overlay is! RenderBox || states == null || at == null) {
      return const SizedBox.shrink();
    }
    return Theme(
      data: measuredTheme(
        context,
        Theme.of(context).brightness == Brightness.dark
            ? saqlumeDarkTheme
            : saqlumeTheme,
      ),
      child: CustomSingleChildLayout(
        delegate: _UnderLine(overlay.globalToLocal(at.topLeft) & at.size),
        child: ValueListenableBuilder(
          valueListenable: states.of(widget.link),
          builder: (context, seen, _) => ReviewCard(
            link: widget.link,
            seen: seen,
            waitsUntil: states.waitsUntil(widget.link),
          ),
        ),
      ),
    );
  }

  /// The word of the link the pointer came onto, on its line, in the window;
  /// the sign where the words around it cannot be asked.
  Rect? _line() {
    final over = widget.over.value;
    if (!mounted || over == null) return null;
    RenderObject? object = context.findRenderObject();
    while (object != null && object is! RenderParagraph) {
      object = object.parent;
    }
    if (object is RenderParagraph && object.attached) {
      final place = object.getPositionForOffset(object.globalToLocal(over));
      final word = object.getWordBoundary(place);
      final boxes = object.getBoxesForSelection(
        TextSelection(baseOffset: word.start, extentOffset: word.end),
        boxHeightStyle: BoxHeightStyle.max,
      );
      if (boxes.isNotEmpty) {
        final box = boxes.first.toRect();
        return object.localToGlobal(box.topLeft) & box.size;
      }
    }
    return _rectOf(context);
  }
}

/// [sign] in its colour, fainter where it is [stale]: the last ask brought
/// nothing newer.
class ReviewSignMark extends StatelessWidget {
  const ReviewSignMark(
    this.sign, {
    super.key,
    this.stale = false,
    this.size = _markSize,
  });

  final ReviewSign sign;
  final bool stale;
  final double size;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: size,
    // The text round it grows it with the words: of its own it has one size.
    child: FittedBox(
      child: AgentMark(
        switch (sign) {
          ReviewSign.merged => AgentSign.reviewMerged,
          ReviewSign.closed => AgentSign.reviewClosed,
          ReviewSign.draft => AgentSign.reviewDraft,
          ReviewSign.broken => AgentSign.cross,
          ReviewSign.running => AgentSign.reviewRunning,
          ReviewSign.approved => AgentSign.reviewApproved,
          ReviewSign.passed => AgentSign.tick,
          ReviewSign.open => AgentSign.reviewOpen,
        },
        color: reviewSignColour(
          Theme.of(context),
          sign,
        ).withValues(alpha: stale ? 0.45 : 1),
      ),
    ),
  );
}

/// The colour of [sign]: never the one thing that tells it from another.
Color reviewSignColour(ThemeData theme, ReviewSign sign) {
  final dark = theme.brightness == Brightness.dark;
  return switch (sign) {
    ReviewSign.merged =>
      dark ? const Color(0xFFB48CFF) : const Color(0xFF8250DF),
    ReviewSign.broken => theme.colorScheme.error,
    ReviewSign.running =>
      dark ? const Color(0xFFE6B84A) : const Color(0xFFA86B00),
    ReviewSign.approved || ReviewSign.passed => markMoving(theme.brightness),
    ReviewSign.closed ||
    ReviewSign.draft ||
    ReviewSign.open => theme.colorScheme.onSurfaceVariant,
  };
}

/// What is known of a request, in words: where it is, its title, its state
/// with the sign, what stands in its way, and when the site said so or why it
/// did not.
class ReviewCard extends StatelessWidget {
  const ReviewCard({
    super.key,
    required this.link,
    required this.seen,
    this.waitsUntil,
  });

  final ReviewLink link;
  final ReviewSeen seen;

  /// Until when the server asked to be left alone.
  final DateTime? waitsUntil;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final plain = theme.textTheme.bodySmall;
    final quiet = plain?.copyWith(color: cardQuietColour(theme));
    final measure = WindowMeasure.of(context);
    final state = seen.state;
    final foot = _foot(words);
    return HoverCardSurface(
      children: [
        Text(
          '${link.server} · ${link.project} ${reviewNumber(link)}',
          style: quiet,
        ),
        if (state != null) ...[
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
              state.title,
              style: plain?.copyWith(fontWeight: FontWeight.w600),
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                ReviewSignMark(
                  reviewSign(state),
                  stale: seen.trouble != null,
                  size: measure(_markSize),
                ),
                const SizedBox(width: 6),
                Flexible(child: Text(_said(words, state), style: plain)),
              ],
            ),
          ),
          for (final (:text, :bad) in _facts(words, state))
            Padding(
              padding: EdgeInsets.only(left: measure(_markSize) + 6, top: 1),
              child: Text(
                text,
                style: bad
                    ? plain?.copyWith(color: theme.colorScheme.error)
                    : quiet,
              ),
            ),
        ],
        for (final (index, line) in foot.indexed)
          Padding(
            padding: EdgeInsets.only(top: index == 0 ? 6 : 1),
            child: Text(line, style: quiet),
          ),
      ],
    );
  }

  /// «Approved, CI passed»; of an open request its checks alone.
  static String _said(AppLocalizations words, ReviewState state) {
    final stage = words.reviewStage(
      state.stage == ReviewStage.open && state.approved
          ? 'approved'
          : state.stage.name,
    );
    final ci = switch (state) {
      ReviewState(:final checksSeen?) => words.reviewCiSeen(
        checksSeen.seen,
        checksSeen.of,
      ),
      ReviewState(ci: ReviewCi.other, :final ciWord?) => words.reviewCiOther(
        ciWord,
      ),
      // Over, it says nothing of checks it never had.
      ReviewState(ci: ReviewCi.none, over: true) => null,
      _ => words.reviewCi(state.ci.name),
    };
    return switch (ci) {
      null => stage,
      final ci
          when state.stage == ReviewStage.open &&
              !state.approved &&
              (state.checksSeen != null || state.ci != ReviewCi.none) =>
        ci,
      final ci => '$stage, $ci',
    };
  }

  /// What stands in the way first, and that there is no conflict last.
  static List<({String text, bool bad})> _facts(
    AppLocalizations words,
    ReviewState state,
  ) => [
    if (!state.over && state.conflict == ReviewConflict.conflict)
      (text: words.reviewConflict(state.conflict.name), bad: true),
    if (!state.over && state.changesAsked)
      (text: words.reviewChangesAsked, bad: true),
    switch (state) {
      ReviewState(:final approvedBy?, :final approvalsNeeded?) => (
        text: words.reviewApprovals(approvedBy, approvalsNeeded),
        bad: false,
      ),
      ReviewState(:final approvedBy?) when approvedBy > 0 => (
        text: words.reviewApproved(approvedBy),
        bad: false,
      ),
      _ => null,
    },
    if (state.threads case final threads? when threads > 0)
      (text: words.reviewThreads(threads), bad: false),
    if (!state.over &&
        (state.conflict == ReviewConflict.none ||
            state.conflict == ReviewConflict.checking))
      (text: words.reviewConflict(state.conflict.name), bad: false),
  ].nonNulls.toList();

  List<String> _foot(AppLocalizations words) {
    final now = clock.now();
    final trouble =
        seen.trouble ??
        (seen.state == null && waitsUntil != null
            ? ReviewTrouble.limited
            : null);
    final at = switch (seen.at) {
      final at? => formatTimeNear(words, at, now: now),
      null => null,
    };
    if (trouble == null) {
      return at == null
          ? [words.reviewAsking(link.server)]
          : [
              words.reviewUpdated(at),
              if (link.host == RepoHost.gitHub &&
                  !(seen.state?.signedIn ?? true))
                words.reviewApprovalsNeedLogin,
            ];
    }
    return [
      switch ((trouble, waitsUntil)) {
        (ReviewTrouble.limited, final until?) => words.reviewWaits(
          link.server,
          formatClockTimeAhead(words, until, now: now),
        ),
        _ => words.reviewTrouble(trouble.name, link.server),
      },
      if (trouble == ReviewTrouble.noLogin ||
          trouble == ReviewTrouble.loginRefused)
        words.reviewSignIn(switch (link.host) {
          RepoHost.gitHub => 'gh auth login',
          RepoHost.gitLab => 'glab auth login --hostname ${link.server}',
        }),
      if (at != null) words.reviewStateOf(at),
    ];
  }
}

/// Lays the card out under [line], its left edge at the line's, as wide as
/// what it says up to a card's width, inside the window; over the line where
/// there is no room under it.
final class _UnderLine extends SingleChildLayoutDelegate {
  const _UnderLine(this.line);

  final Rect line;

  static const _gap = 4.0;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final Size(:width, :height) = constraints.biggest;
    return BoxConstraints(
      maxWidth: math.max(0, math.min(cardWidth, width - 2 * cardMargin)),
      maxHeight: math.max(0, height - 2 * cardMargin),
    );
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final under = line.bottom + _gap;
    final over = line.top - _gap - childSize.height;
    final fits = under + childSize.height + cardMargin <= size.height;
    return Offset(
      line.left.clamp(
        cardMargin,
        math.max(cardMargin, size.width - childSize.width - cardMargin),
      ),
      fits || over < cardMargin ? under : over,
    );
  }

  @override
  bool shouldRelayout(_UnderLine old) => old.line != line;
}
