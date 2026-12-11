import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart' show TapGestureRecognizer;
import 'package:flutter/scheduler.dart' show SchedulerBinding, SchedulerPhase;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/app_localizations.dart';
import '../markdown/md_doc.dart' show MdLook;
import '../markdown/md_glyphs.dart' show timeColour;
import '../markdown/md_grid_view.dart';
import '../markdown/md_text.dart' show mdColumns;
import '../panel/blocks/agents_block.dart' show markCalling;
import '../tracker/tracker_feed.dart' show TrackerActionWord;
import '../tracker/tracker_grid.dart';
import '../tracker/tracker_model.dart' show TrackerOfferDecision;
import '../tracker/tracker_offers.dart';
import '../tracker/tracker_session_offers.dart';
import 'console_font.dart';
import 'console_link.dart';
import 'console_palette.dart';
import 'console_tabs.dart';
import 'drawer_colour.dart';
import 'drawer_line.dart';
import 'offers_place.dart';
import 'prompt_rule.dart';

/// The open offers of the items a session holds or leads
/// ([trackerSessionOffers]), for its Conversation to list under its prompt
/// ([ConversationOffers]), told anew as they change wherever they were
/// decided (task 219).
abstract interface class SessionOffers implements Listenable {
  List<SessionOffer> get offers;

  /// Whether the lists [offers] come from are read: no offer then is none
  /// left, not none read yet. The rule that folds them for the next
  /// («Н-А») waits for it: a window started with them kept open keeps them
  /// so till they come (requirement 13).
  bool get known;

  /// Sends the owner's [decision] on [offer], as a press under it in its
  /// feed does: the refusal in the owner's words, or none once it went.
  Future<String?> decide(SessionOffer offer, TrackerOfferDecision decision);

  /// Opens the tab of item [item] of [project], as `#12` on the page does.
  void open(String project, int item);
}

/// [text] in lines of [columns] cells, as the console's grid sets them: a
/// word that does not fit after another on the next line, one longer than
/// a line cut at its edge. The block lays its plain lines so, and counts
/// them so ([offersHeight]): its height is the same as what it draws.
List<String> consoleWrap(String text, int columns) {
  final most = math.max(1, columns);
  final lines = <String>[];
  for (final paragraph in text.split('\n')) {
    var line = '';
    var width = 0;
    for (final word in paragraph.split(' ')) {
      var rest = word;
      var restWidth = mdColumns(rest);
      final room = width == 0 ? most : most - width - 1;
      if (restWidth <= room) {
        line = width == 0 ? rest : '$line $rest';
        width += (width == 0 ? 0 : 1) + restWidth;
        continue;
      }
      if (width > 0) {
        lines.add(line);
        line = '';
        width = 0;
      }
      // Longer than a line: cut at its edge.
      while (restWidth > most) {
        var cut = '';
        var cutWidth = 0;
        for (final rune in rest.runes) {
          final char = String.fromCharCode(rune);
          final charWidth = mdColumns(char);
          if (cutWidth + charWidth > most && cut.isNotEmpty) break;
          cut += char;
          cutWidth += charWidth;
        }
        lines.add(cut);
        rest = rest.substring(cut.length);
        restWidth = mdColumns(rest);
      }
      line = rest;
      width = restWidth;
    }
    lines.add(line);
  }
  return lines;
}

/// The lines the [labels] of [ConsoleTabs] take in [columns] cells: each a
/// cell wider either side, from a cell before the column of the words.
int consoleTabsLines(List<String> labels, int columns) {
  final most = math.max(1, columns - (PromptFrame.lead - 1));
  var lines = 1;
  var width = 0;
  for (final label in labels) {
    final tab = mdColumns(label) + 2;
    if (width > 0 && width + tab > most) {
      lines++;
      width = 0;
    }
    width += tab;
  }
  return lines;
}

/// A tab's label: `#<item>/<offer>`.
String offerTabLabel(SessionOffer offer) => '#${offer.item}/${offer.offer}';

/// The title of [offer]'s tab: its note's, or «Offer 1» while the feed is
/// not read.
String offerTitle(AppLocalizations words, SessionOffer offer) =>
    offer.note?.title ?? words.trackerOfferNumber(offer.offer);

/// Where [offer] comes from: `#209 The task · by saqlume#207`, the number
/// the link to its task.
String offerFrom(AppLocalizations words, SessionOffer offer) =>
    '#${offer.item} ${switch (offer.note) {
      final note? => words.conversationOfferFrom(offer.itemTitle, note.by),
      null => offer.itemTitle,
    }}';

/// The cells of the text of an offer [width] wide in [cell]s: as
/// `RenderMdGrid` lays it a cell in, inside its insets.
int offerTextColumns(double width, Size cell) => math.max(
  1,
  ((width - cell.width - 2 * RenderMdGrid.inset) / cell.width).floor(),
);

/// The height of the open offers, in lines, above their line and its rule,
/// [columns] cells wide, the text [textColumns] ([offerTextColumns]): that
/// of the longest tab — its tabs' row, title, where it comes from, the
/// project it is for, its text, the presses and the refusal [refused] says
/// it got — the presses as high as the highest of any tab. «Х-Б»: the owner
/// chose a height that does not change as the tabs do (task 219,
/// 2026-12-10). None with no offer.
int offersHeight({
  required List<SessionOffer> offers,
  required int columns,
  required int textColumns,
  required AppLocalizations words,
  Map<SessionOfferKey, String> refused = const {},
}) {
  if (offers.isEmpty) return 0;
  final wide = columns - PromptFrame.lead;
  final presses = offersPressLines(offers, wide, words);
  final tabs = offers.length < 2
      ? 0
      : consoleTabsLines([
          for (final offer in offers) offerTabLabel(offer),
        ], columns);
  var most = 0;
  for (final offer in offers) {
    final note = offer.note;
    final lines =
        tabs +
        consoleWrap(offerTitle(words, offer), wide).length +
        consoleWrap(offerFrom(words, offer), wide).length +
        switch (note?.project) {
          final project? => consoleWrap(
            words.trackerOfferInto(project),
            wide,
          ).length,
          null => 0,
        } +
        offerTextLines(note?.text, textColumns) +
        presses +
        switch (refused[offer.key]) {
          final refusal? => consoleWrap(refusal, wide).length,
          null => 0,
        };
    most = math.max(most, lines);
  }
  return most;
}

/// The lines the presses of the offers take, [columns] cells wide: as
/// many as those of the tab whose presses take the most
/// ([trackerOfferPresses]).
int offersPressLines(
  List<SessionOffer> offers,
  int columns,
  AppLocalizations words,
) => offers.fold(
  1,
  (most, offer) => math.max(
    most,
    trackerOfferPresses(words, offer.note?.advice, columns).lines,
  ),
);

/// The lines of an offer's [text] on the grid, [columns] cells wide
/// ([mdLaidOut]); none with no text.
int offerTextLines(String? text, int columns) {
  if (text == null || text.isEmpty) return 0;
  return mdLaidOut(
    mdParsed(text),
    look: MdLook.text,
    columns: columns,
  ).lineCount;
}

/// The offers waiting for the owner on the items the session holds or
/// leads, under History's own prompt (task 219): «нужен где-то в Беседе
/// в одном месте список предложений, чтобы не искать их по задачам» (the
/// owner, 2026-12-08). See the design of task 219.
///
/// Folded, one line under the prompt's lower rule, `▸ Offers · 3` in the
/// colour that calls the owner, as the offers pill, and the prompt's rule
/// under it. A press on the line opens them over it: the line stays where
/// it was, its sign `▴`, «Р-Б» (the owner, 2026-12-10), the prompt goes up.
/// An offer a tab ([ConsoleTabs]), the one shown filled with that colour
/// («В-А»): its title, where it comes from — the task's number a link to
/// its tab —, the project it is for, its text, and the presses of the feed
/// at the foot, the one its session recommends after a star, its reason
/// on hover. As high as the longest tab, no higher than [place] lets it
/// ([offersHeight], «Х-Б»): ←/→ move neither the prompt nor the page.
///
/// A press decides as the feed's does ([SessionOffers.decide]), the offer's
/// presses quiet till it went; then its tab goes with the list that says it
/// decided, and the one that stood right of it is shown, or the one left
/// of the last. A refusal stays in red under the presses. The last decided,
/// the whole block goes, and is folded when the next comes («Н-А»).
///
/// The keys come to it with a press in it ([focusNode]): ←/→ and Tab over
/// the tabs, ↓/↑ over the presses, Enter or Space presses the one lit,
/// Escape folds them, open, and gives the keys back ([onKeysBack]), as a
/// press on their line that folds them does, Command-C copies what the text has chosen. Nothing hints at them: «убери их» (the owner, 2026-12-10).
class ConversationOffers extends StatefulWidget {
  const ConversationOffers({
    super.key,
    required this.offers,
    required this.links,
    required this.onPlace,
    this.place = const OffersPlace(),
    this.folded = false,
    this.onUnfold,
    this.focusNode,
    this.onKeysBack,
  });

  final SessionOffers offers;
  final ConsoleLinks links;

  /// Open or folded, and the tab shown, as the session's row keeps them.
  final OffersPlace place;

  /// Told the owner opened, folded or turned them to another tab.
  final ValueChanged<OffersPlace> onPlace;

  /// Drawn folded whatever [place] says: the picker's card stands over
  /// them («П-Б»). A press on their line then calls [onUnfold].
  final bool folded;
  final VoidCallback? onUnfold;

  /// Their keys; their own when none.
  final FocusNode? focusNode;

  /// Escape in them: the keys back where they came from.
  final VoidCallback? onKeysBack;

  @override
  State<ConversationOffers> createState() => _ConversationOffersState();
}

class _ConversationOffersState extends State<ConversationOffers> {
  FocusNode? _ownFocus;
  FocusNode get _focus =>
      widget.focusNode ??
      (_ownFocus ??= FocusNode(
        debugLabel: 'conversation-offers',
        skipTraversal: true,
      ));

  /// What the text has chosen, for Command-C: the text takes no keys.
  final _chosen = MdGridChosen();

  /// The link of the task's number in the line under the title.
  final _itemLink = TapGestureRecognizer();

  /// The decisions on their way, by offer.
  final _deciding = <SessionOfferKey>{};

  /// The refusals, by offer, till its next press or till it is decided.
  final _refused = <SessionOfferKey, String>{};

  /// The press the keys lit.
  TrackerOfferDecision? _lit;

  /// The offers as they were told last: the tab that stood right of one
  /// gone is found here.
  List<SessionOfferKey> _order = const [];

  /// The tab shown after the one shown went, till [ConversationOffers.place]
  /// says it.
  SessionOfferKey? _shownNow;

  @override
  void initState() {
    super.initState();
    widget.offers.addListener(_changed);
    _focus.addListener(_keysMoved);
    _order = [for (final offer in widget.offers.offers) offer.key];
    _forgetDone(building: true);
  }

  @override
  void didUpdateWidget(ConversationOffers old) {
    super.didUpdateWidget(old);
    if (!identical(old.offers, widget.offers)) {
      old.offers.removeListener(_changed);
      widget.offers.addListener(_changed);
      if (old.offers != widget.offers) _changed(building: true);
    }
    if (old.focusNode != widget.focusNode) {
      (old.focusNode ?? _ownFocus)?.removeListener(_keysMoved);
      _focus.addListener(_keysMoved);
    }
    if (old.place.shown != widget.place.shown) _shownNow = null;
    // Another session's, as History's drawer hands them on, or another
    // place: whatever stood before.
    _forgetDone(building: true);
  }

  @override
  void dispose() {
    widget.offers.removeListener(_changed);
    _focus.removeListener(_keysMoved);
    _ownFocus?.dispose();
    _chosen.dispose();
    _itemLink.dispose();
    super.dispose();
  }

  void _keysMoved() {
    if (!mounted) return;
    if (!_focus.hasFocus) _lit = null;
    setState(() {});
  }

  /// The offers changed: a refusal of one gone goes with it; the tab shown
  /// gone, the one right of it is shown, or the last; none left, they are
  /// folded again for the next ([_forgetDone]).
  void _changed({bool building = false}) {
    if (!mounted) return;
    final keys = [for (final offer in widget.offers.offers) offer.key];
    final was = _order;
    _order = keys;
    _refused.removeWhere((key, _) => !keys.contains(key));
    _deciding.removeWhere((key) => !keys.contains(key));
    final place = widget.place;
    if (keys.isEmpty) {
      _lit = null;
      _forgetDone(building: building);
    } else if (place.shown case final shown?
        when !keys.contains(shown) && !keys.contains(_shownNow)) {
      final at = was.indexOf(shown);
      final next = at < 0
          ? null
          : was.skip(at + 1).where(keys.contains).firstOrNull ??
                was.take(at).where(keys.contains).lastOrNull;
      _shownNow = next ?? keys.first;
      _tell(
        OffersPlace(open: place.open, shown: _shownNow),
        building: building,
      );
    }
    if (!building) setState(() {});
  }

  /// Whether none is left of the lists read while the session keeps them
  /// open or on a tab: «Н-А», «после последнего решения запомненное
  /// "раскрыто" сбрасывается, новые предложения придут свёрнутой строкой»
  /// (the owner, 2026-12-10). By what stands, not by what went: the last
  /// may go while they are not there to see it — the console's tab shown,
  /// or this block another session's ([ConversationOffers.offers] handed
  /// on) —, and a window started before the lists are read has none yet
  /// ([SessionOffers.known], requirement 13).
  bool get _done =>
      !widget.place.isDefault &&
      widget.offers.known &&
      widget.offers.offers.isEmpty;

  /// The tell of [_forgetDone] waits for the frame.
  var _forgetting = false;

  /// Forgets what the session kept, [_done]: after the frame while one is
  /// built, if it is still so then — the block may be another session's by
  /// that time.
  void _forgetDone({bool building = false}) {
    if (!_done) return;
    if (!building &&
        SchedulerBinding.instance.schedulerPhase !=
            SchedulerPhase.persistentCallbacks) {
      widget.onPlace(const OffersPlace());
      return;
    }
    if (_forgetting) return;
    _forgetting = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _forgetting = false;
      if (mounted && _done) widget.onPlace(const OffersPlace());
    });
  }

  /// Tells [ConversationOffers.onPlace] of [place]: after the frame while
  /// one is built.
  void _tell(OffersPlace place, {bool building = false}) {
    if (!building &&
        SchedulerBinding.instance.schedulerPhase !=
            SchedulerPhase.persistentCallbacks) {
      widget.onPlace(place);
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onPlace(place);
    });
  }

  /// The tab shown among [offers]: as [ConversationOffers.place] says it,
  /// or the one that took the place of one gone, or the first.
  int _shownIn(List<SessionOffer> offers) {
    for (final key in [widget.place.shown, _shownNow]) {
      if (key == null) continue;
      final at = offers.indexWhere((offer) => offer.key == key);
      if (at >= 0) return at;
    }
    return 0;
  }

  bool get _open => widget.place.open && !widget.folded;

  void _press() {
    if (widget.folded) {
      if (widget.onUnfold case final unfold?) {
        unfold();
      } else {
        _tell(OffersPlace(open: true, shown: widget.place.shown));
      }
      return;
    }
    _lit = null;
    if (!widget.place.open) {
      // Opened with a press, they keep the keys it gave them (requirement
      // 14).
      _tell(OffersPlace(open: true, shown: widget.place.shown));
      return;
    }
    // Folded with a press, the keys go back as with Escape: the folded line
    // has nothing to do with them (the review of task 219, round 1,
    // finding 2).
    _tell(const OffersPlace());
    _keysBack();
  }

  /// The keys back where they came from ([ConversationOffers.onKeysBack]).
  void _keysBack() {
    if (widget.onKeysBack case final back?) {
      back();
    } else {
      _focus.unfocus();
    }
  }

  void _show(SessionOffer offer) {
    _lit = null;
    _tell(OffersPlace(open: true, shown: offer.key));
  }

  Future<void> _decide(
    SessionOffer offer,
    TrackerOfferDecision decision,
  ) async {
    final key = offer.key;
    if (!_deciding.add(key)) return;
    setState(() => _refused.remove(key));
    final refused = await widget.offers.decide(offer, decision);
    if (!mounted) return;
    setState(() {
      _deciding.remove(key);
      if (refused != null) _refused[key] = refused;
    });
  }

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    final offers = widget.offers.offers;
    final open = _open && offers.isNotEmpty;
    final at = _shownIn(offers);
    void go(int to) {
      if (!open || to < 0 || to >= offers.length || to == at) return;
      _show(offers[to]);
      setState(() {});
    }

    const decisions = TrackerOfferDecision.values;
    if (key == LogicalKeyboardKey.arrowLeft) {
      go(at - 1);
    } else if (key == LogicalKeyboardKey.arrowRight) {
      go(at + 1);
    } else if (key == LogicalKeyboardKey.tab) {
      go(HardwareKeyboard.instance.isShiftPressed ? at - 1 : at + 1);
    } else if (key == LogicalKeyboardKey.arrowDown) {
      if (!open) return KeyEventResult.handled;
      final lit = _lit;
      setState(
        () => _lit = lit == null
            ? decisions.first
            : decisions[math.min(lit.index + 1, decisions.length - 1)],
      );
    } else if (key == LogicalKeyboardKey.arrowUp) {
      if (!open) return KeyEventResult.handled;
      final lit = _lit;
      setState(
        () => _lit = lit == null
            ? decisions.last
            : decisions[math.max(lit.index - 1, 0)],
      );
    } else if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.space) {
      final lit = _lit;
      if (open && lit != null) unawaited(_decide(offers[at], lit));
    } else if (key == LogicalKeyboardKey.escape) {
      // Open, they fold as a press on their line folds them: «пусть Esc
      // сворачивает предложения» (the owner, 2026-12-10).
      if (_open) _tell(const OffersPlace());
      setState(() => _lit = null);
      _keysBack();
    } else {
      return _chosen.copyOn(event) ?? KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final offers = widget.offers.offers;
    if (offers.isEmpty) return const SizedBox.shrink();
    final words = AppLocalizations.of(context)!;
    final ink = _OffersInk.of(
      Theme.of(context).brightness,
      TrackerGrid.of(ConsoleFont.of(context)),
    );
    final open = _open;
    final grid = ink.grid;
    final line = MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        key: const ValueKey('conversation-offers-line'),
        behavior: HitTestBehavior.opaque,
        onTap: _press,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: grid.across(PromptFrame.lead),
              child: Text(
                open ? '▴' : '▸',
                key: const ValueKey('conversation-offers-sign'),
                style: grid.sign(ink.calling),
                strutStyle: grid.strut,
                maxLines: 1,
                softWrap: false,
              ),
            ),
            Flexible(
              child: Text(
                words.conversationOffers(offers.length),
                style: ink.calling,
                strutStyle: grid.strut,
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.clip,
              ),
            ),
          ],
        ),
      ),
    );
    return Focus(
      focusNode: _focus,
      onKeyEvent: _key,
      child: Listener(
        behavior: HitTestBehavior.translucent,
        // The keys come with a press in it.
        onPointerDown: (_) {
          if (!_focus.hasFocus) _focus.requestFocus();
        },
        child: ColoredBox(
          key: const ValueKey('conversation-offers'),
          color: ink.ground,
          child: LayoutBuilder(
            builder: (context, box) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (open) _tab(context, words, ink, offers, box),
                line,
                PromptRule(grid: grid, colour: ink.rule),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// The tab shown over the line, as high as the longest tab, no higher
  /// than [box] leaves over the line and its rule.
  Widget _tab(
    BuildContext context,
    AppLocalizations words,
    _OffersInk ink,
    List<SessionOffer> offers,
    BoxConstraints box,
  ) {
    final grid = ink.grid;
    final cell = grid.cell;
    final columns = (box.maxWidth / cell.width).floor();
    final wide = columns - PromptFrame.lead;
    final textColumns = offerTextColumns(box.maxWidth, cell);
    final room = box.maxHeight.isFinite
        ? (box.maxHeight / cell.height).floor() - 2
        : 1 << 20;
    final lines = math.max(
      0,
      math.min(
        room,
        offersHeight(
          offers: offers,
          columns: columns,
          textColumns: textColumns,
          words: words,
          refused: _refused,
        ),
      ),
    );
    final at = _shownIn(offers);
    final offer = offers[at];
    final note = offer.note;
    final deciding = _deciding.contains(offer.key);
    final refused = _refused[offer.key];
    final lead = grid.across(PromptFrame.lead);
    Widget plain(List<String> said, TextStyle style, {Key? key}) => Padding(
      key: key,
      padding: EdgeInsets.only(left: lead),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final each in said)
            Text(
              each,
              style: style,
              strutStyle: grid.strut,
              maxLines: 1,
              softWrap: false,
            ),
        ],
      ),
    );
    _itemLink.onTap = () => widget.offers.open(offer.project, offer.item);
    final number = '#${offer.item}';
    final from = consoleWrap(offerFrom(words, offer), wide);
    final presses = offersPressLines(offers, wide, words);
    final laid = trackerOfferPresses(words, note?.advice, wide);
    final labels = [for (final each in offers) offerTabLabel(each)];
    final tabKeys = <String>[];
    for (final (index, each) in offers.indexed) {
      final key = '${each.item}-${each.offer}';
      tabKeys.add(tabKeys.contains(key) ? '$key-$index' : key);
    }
    final fixed = <Widget>[
      if (offers.length > 1)
        ConsoleTabs(
          grid: grid,
          name: 'conversation-offers-tab',
          labels: labels,
          keys: tabKeys,
          shown: at,
          fill: ink.callingColour,
          onTap: (to) => _show(offers[to]),
        ),
      plain(
        consoleWrap(offerTitle(words, offer), wide),
        grid.bold.copyWith(color: ink.type.color),
        key: const ValueKey('conversation-offer-title'),
      ),
      Padding(
        key: const ValueKey('conversation-offer-from'),
        padding: EdgeInsets.only(left: lead),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (index, each) in from.indexed)
              Text.rich(
                index == 0 && each.startsWith(number)
                    ? TextSpan(
                        children: [
                          TextSpan(
                            text: number,
                            style: ink.quiet.copyWith(
                              decoration: TextDecoration.underline,
                              decorationColor: ink.quiet.color,
                            ),
                            recognizer: _itemLink,
                            mouseCursor: SystemMouseCursors.click,
                          ),
                          TextSpan(text: each.substring(number.length)),
                        ],
                      )
                    : TextSpan(text: each),
                key: index == 0
                    ? const ValueKey('conversation-offer-item')
                    : null,
                style: ink.quiet,
                strutStyle: grid.strut,
                maxLines: 1,
                softWrap: false,
              ),
          ],
        ),
      ),
      if (note?.project case final project?)
        plain(consoleWrap(words.trackerOfferInto(project), wide), ink.quiet),
    ];
    final foot = <Widget>[
      SizedBox(
        height: presses * cell.height,
        child: Stack(
          key: const ValueKey('conversation-offer-presses'),
          children: [
            for (final press in laid.presses)
              Positioned(
                left: lead + press.column * cell.width,
                top: press.line * cell.height,
                height: cell.height,
                child: trackerOfferTipped(
                  trackerOfferPressTip(words, press.decision, note?.advice),
                  TrackerActionWord(
                    key: ValueKey('conversation-offer-${press.decision.name}'),
                    word: press.label,
                    lit: _lit == press.decision && _focus.hasFocus,
                    enabled: !deciding,
                    onPressed: deciding
                        ? null
                        : () => unawaited(_decide(offer, press.decision)),
                  ),
                ),
              ),
          ],
        ),
      ),
      if (refused != null)
        plain(
          consoleWrap(refused, wide),
          ink.type.copyWith(color: ink.red),
          key: const ValueKey('conversation-offer-refused'),
        ),
    ];
    final text = note?.text ?? '';
    final body = text.isEmpty
        ? const SizedBox.shrink()
        : Padding(
            padding: EdgeInsets.only(left: cell.width),
            child: MdGridView(
              key: ValueKey(('conversation-offer-text', offer.key)),
              text: text,
              look: MdLook.text,
              links: widget.links,
              autofocus: false,
              chosen: _chosen,
            ),
          );
    final height = lines * cell.height;
    // What stands whatever the text: the text gives way first, then what
    // is over it, the presses keeping the foot.
    final least =
        (offers.length > 1
            ? consoleTabsLines(labels, columns) * cell.height
            : 0) +
        (consoleWrap(offerTitle(words, offer), wide).length +
                from.length +
                switch (note?.project) {
                  final project? => consoleWrap(
                    words.trackerOfferInto(project),
                    wide,
                  ).length,
                  null => 0,
                } +
                presses +
                (refused == null ? 0 : consoleWrap(refused, wide).length)) *
            cell.height;
    return SizedBox(
      key: const ValueKey('conversation-offers-open'),
      height: height,
      child: ClipRect(
        child: OverflowBox(
          alignment: Alignment.bottomCenter,
          minHeight: math.max(height, least),
          maxHeight: math.max(height, least),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ...fixed,
              Expanded(child: body),
              ...foot,
            ],
          ),
        ),
      ),
    );
  }
}

/// The colours and the type of the offers, on the console's grid.
final class _OffersInk {
  _OffersInk.of(this.brightness, this.grid);

  final Brightness brightness;
  final TrackerGrid grid;

  late final _console = consoleTheme(brightness);
  Color get ground => _console.background;
  Color get red => _console.red;
  late final type = grid.text.copyWith(color: _console.foreground);
  late final quiet = grid.text.copyWith(
    color: timeColour(brightness, _console.foreground),
  );

  /// The colour that calls the owner, as the offers pill's ([markCalling]).
  late final callingColour = markCalling(brightness);
  late final calling = grid.text.copyWith(color: callingColour);

  /// The prompt's rules' orange ([historyPaint]).
  late final rule = drawerLineColours(brightness, historyPaint).line;
}
