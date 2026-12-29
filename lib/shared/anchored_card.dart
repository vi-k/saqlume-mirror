/// A card under the pointer over the words it is the card of: the
/// session's over its name in Conversation, the stage's over its plate
/// (task 322).
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../app/localized_app.dart' show saqlumeDarkTheme, saqlumeTheme;
import '../core/model/window_values.dart';
import '../panel/card_beside.dart' show cardMargin, cardWidth;
import 'window_measure.dart';

/// A card over [child], the words it is the card of.
///
/// It stands over the words — or over [anchor] among them, the part the
/// pointer is on — its left edge at theirs, so that the pointer goes up
/// from the one onto the other with nothing between them; under them where
/// the window has no room above. It opens after the panel's first card's
/// wait, closes when the pointer has left both, when [of] changes (the
/// card is another's then) and when a list it stands in scrolls (it would
/// stay where the words were). A pointer resting over the words opens the
/// next one's only once it moves, as it does words that appear under it.
final class AnchoredCard extends StatefulWidget {
  const AnchoredCard({
    super.key,
    required this.of,
    required this.region,
    required this.card,
    this.keepsOpen,
    this.fitsWords = false,
    this.maxWidth = cardWidth,
    this.beside = false,
    this.anchor,
    this.over,
    this.refresh,
    this.onShow,
    required this.child,
  });

  /// Whether the card is as wide as what it says, up to [maxWidth], as the
  /// limits' card is: «размер карточки сделай плавающим как у карточки
  /// лимитов» (the owner, 2026-12-07, of the context's). Else it is as wide
  /// as [maxWidth].
  final bool fitsWords;

  /// The widest the card is; a card of the panel's width by default.
  final double maxWidth;

  /// Whether the card stands at the right of the words, level with them, as
  /// the panel's cards beside their rows: over a row of a list it would hide
  /// the rows next to it. Over the words where the window has no room there.
  final bool beside;

  /// What the card is of.
  final Object of;

  /// The key of the region the card stands in.
  final Key region;

  /// The card, built in the panel's theme, as the panel's cards are; none,
  /// none shown.
  final Widget? Function(BuildContext context) card;

  /// Whether a menu opened from the card still stands: the card stays.
  final bool Function()? keepsOpen;

  /// The part of [child] the card stands over now, the plate under the
  /// pointer among a strip's; none, the whole of [child]. Read when the
  /// card is laid out.
  final GlobalKey? Function()? anchor;

  /// Whether a pointer at a place of the window is over a part of [child]
  /// that has a card: elsewhere over [child] it is as off the words, opens
  /// nothing and closes the card (task 542). None, the whole of [child] has
  /// it. Asked of the place, not kept from what the pointer entered: a part
  /// that goes from under a resting pointer never says that it left.
  final bool Function(Offset position)? over;

  /// Says when the card or [anchor] changed while it is open: the pointer
  /// went onto a neighbour, whose card shows at once, with no new wait.
  final Listenable? refresh;

  /// Called as the card opens, after the wait: a card that reads what it
  /// says reads it then, and a pointer crossing the words reads nothing.
  final VoidCallback? onShow;

  final Widget child;

  @override
  State<AnchoredCard> createState() => _AnchoredCardState();
}

final class _AnchoredCardState extends State<AnchoredCard> {
  final _portal = OverlayPortalController();
  final _words = GlobalKey();
  Timer? _opening;
  Timer? _closing;
  bool _onWords = false;
  bool _onCard = false;

  /// The positions of the lists the words stand in, whose scroll closes
  /// the card.
  final _scrolls = <ScrollPosition>[];

  /// The card shown was another's: it says nothing until it goes, after
  /// the frame that found it so.
  bool _shut = false;

  /// The wait of the panel's first card: a pointer crossing the line on its
  /// way elsewhere opens nothing.
  Duration get _wait => WindowValues.now(context).time(WindowNumber.cardWait);

  /// How long the card stays once the pointer has left it or the words, for
  /// the pointer going from one onto the other.
  Duration get _grace =>
      WindowValues.now(context).time(WindowNumber.cardLinger);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _listenToScrolls();
  }

  /// Listens to every list the words stand in, the nearest first: any of
  /// them moves the words from under the card.
  void _listenToScrolls() {
    final positions = <ScrollPosition>[];
    var scrollable = Scrollable.maybeOf(context);
    while (scrollable != null) {
      positions.add(scrollable.position);
      scrollable = Scrollable.maybeOf(scrollable.context);
    }
    for (final position in _scrolls) {
      position.removeListener(_scrolled);
    }
    _scrolls
      ..clear()
      ..addAll(positions);
    for (final position in _scrolls) {
      position.addListener(_scrolled);
    }
  }

  void _scrolled() {
    if (_portal.isShowing || (_opening?.isActive ?? false)) _close();
  }

  @override
  void didUpdateWidget(AnchoredCard old) {
    super.didUpdateWidget(old);
    // The centre shows another session: its card is not this one's. A
    // portal does not hide while the tree builds, and this is the build;
    // the region over the words stays, so a resting pointer opens nothing.
    if (old.of == widget.of) return;
    _opening?.cancel();
    _closing?.cancel();
    _onCard = false;
    if (!_portal.isShowing) return;
    _shut = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _shut = false;
      if (mounted && _portal.isShowing) _portal.hide();
    });
  }

  @override
  void dispose() {
    for (final position in _scrolls) {
      position.removeListener(_scrolled);
    }
    _opening?.cancel();
    _closing?.cancel();
    super.dispose();
  }

  void _enterWords(PointerEvent event) {
    if (widget.over?.call(event.position) ?? true) {
      _onWords = true;
      _closing?.cancel();
    } else if (_onWords) {
      // Once: each move beside the parts would put the closing off.
      _leaveWords();
    }
  }

  /// The wait starts as the pointer moves over the words, not as they come
  /// under it: words that appear under a resting pointer, or another
  /// session's after a switch, open their card once it moves.
  void _hoverWords(PointerEvent event) {
    _enterWords(event);
    if (!_onWords) return;
    if (_portal.isShowing || (_opening?.isActive ?? false)) return;
    _opening = Timer(_wait, () {
      if (!mounted || !_onWords) return;
      widget.onShow?.call();
      _portal.show();
    });
  }

  void _leaveWords() {
    _onWords = false;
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
      if (!mounted || _onWords || _onCard) return;
      if (widget.keepsOpen?.call() ?? false) {
        _closeSoon();
        return;
      }
      _close();
    });
  }

  void _close() {
    _opening?.cancel();
    _closing?.cancel();
    // The card's region goes with the card and says nothing as it goes.
    _onCard = false;
    if (_portal.isShowing) _portal.hide();
  }

  @override
  Widget build(BuildContext context) => OverlayPortal(
    controller: _portal,
    overlayChildBuilder: (context) => WindowSized(
      child: switch (widget.refresh) {
        final refresh? => ListenableBuilder(
          listenable: refresh,
          builder: (context, _) => _card(context),
        ),
        null => Builder(builder: _card),
      },
    ),
    child: MouseRegion(
      key: _words,
      onEnter: _enterWords,
      onHover: _hoverWords,
      onExit: (_) => _leaveWords(),
      child: widget.child,
    ),
  );

  Widget _card(BuildContext context) {
    // Before [AnchoredCard.anchor] is asked: another's words may have taken
    // the place of the part it stood over in this very frame.
    if (_shut) return const SizedBox.shrink();
    final overlay = Overlay.of(context).context.findRenderObject();
    final words = _words.currentContext?.findRenderObject();
    final part = widget.anchor?.call()?.currentContext?.findRenderObject();
    if (overlay is! RenderBox || words is! RenderBox || !words.hasSize) {
      return const SizedBox.shrink();
    }
    Rect inOverlay(RenderBox box) =>
        overlay.globalToLocal(box.localToGlobal(Offset.zero)) & box.size;
    final whole = inOverlay(words);
    // Over the part under the pointer, and over or under the whole of the
    // words: a card under a strip of two lines leaves its second line free.
    final at = part is RenderBox && part.hasSize
        ? Rect.fromLTRB(
            inOverlay(part).left,
            whole.top,
            inOverlay(part).right,
            whole.bottom,
          )
        : whole;
    return Theme(
      data: measuredTheme(
        context,
        Theme.of(context).brightness == Brightness.dark
            ? saqlumeDarkTheme
            : saqlumeTheme,
      ),
      child: Builder(
        builder: (context) => switch (widget.card(context)) {
          final card? => CustomSingleChildLayout(
            delegate: _OverAnchor(
              at,
              fitsWords: widget.fitsWords,
              maxWidth: widget.maxWidth,
              beside: widget.beside,
            ),
            child: MouseRegion(
              key: widget.region,
              onEnter: (_) => _enterCard(),
              onExit: (_) => _leaveCard(),
              child: card,
            ),
          ),
          null => const SizedBox.shrink(),
        },
      ),
    );
  }
}

/// Lays the card out over [anchor], its left edge at the anchor's, as wide
/// as [maxWidth] — or, [fitsWords], as wide as what it says up to that —
/// and kept inside the window; under the anchor where there is no room
/// above. [beside] it stands at the anchor's right, where there is room.
final class _OverAnchor extends SingleChildLayoutDelegate {
  const _OverAnchor(
    this.anchor, {
    this.fitsWords = false,
    this.maxWidth = cardWidth,
    this.beside = false,
  });

  final Rect anchor;
  final bool fitsWords, beside;
  final double maxWidth;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final window = constraints.biggest;
    final width = math.max(
      0.0,
      math.min(maxWidth, window.width - 2 * cardMargin),
    );
    return BoxConstraints(
      minWidth: fitsWords ? 0 : width,
      maxWidth: width,
      maxHeight: math.max(0.0, window.height - 2 * cardMargin),
    );
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    // The gap is what a pointer crosses while the card waits for it.
    final right = anchor.right + 4, left = anchor.left - 4 - childSize.width;
    final side = !beside
        ? null
        : right + childSize.width + cardMargin <= size.width
        ? right
        : left >= cardMargin
        ? left
        : null;
    if (side != null) {
      return Offset(
        side,
        anchor.top.clamp(
          cardMargin,
          math.max(cardMargin, size.height - childSize.height - cardMargin),
        ),
      );
    }
    final x = anchor.left
        .clamp(
          cardMargin,
          math.max(cardMargin, size.width - childSize.width - cardMargin),
        )
        .toDouble();
    final above = anchor.top - childSize.height;
    final y = above >= cardMargin
        ? above
        : math.max(
            0.0,
            math.min(
              anchor.bottom,
              size.height - childSize.height - cardMargin,
            ),
          );
    return Offset(x, y);
  }

  @override
  bool shouldRelayout(_OverAnchor oldDelegate) =>
      anchor != oldDelegate.anchor ||
      fitsWords != oldDelegate.fitsWords ||
      beside != oldDelegate.beside ||
      maxWidth != oldDelegate.maxWidth;
}
