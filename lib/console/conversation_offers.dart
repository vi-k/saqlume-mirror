import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart' show TapGestureRecognizer;
import 'package:flutter/rendering.dart' show RenderAbstractViewport;
import 'package:flutter/scheduler.dart' show SchedulerBinding, SchedulerPhase;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/app_localizations.dart';
import '../markdown/md_doc.dart' show MdLook;
import '../markdown/md_glyphs.dart' show timeColour;
import '../markdown/md_grid_view.dart';
import '../markdown/md_text.dart' show consoleWrap, mdColumns;
import '../panel/blocks/agents_block.dart' show markCalling;
import '../tracker/tracker_answer.dart';
import '../tracker/tracker_edits.dart';
import '../tracker/tracker_feed.dart' show TrackerActionWord;
import '../tracker/tracker_grid.dart';
import '../tracker/tracker_model.dart'
    show TrackerChange, TrackerEditDecision, TrackerOfferDecision;
import '../tracker/tracker_offers.dart';
import '../tracker/tracker_questions.dart' show trackerQuestionPresses;
import '../tracker/tracker_session_offers.dart';
import '../tracker/tracker_stage_actions.dart';
import 'console_font.dart';
import 'console_link.dart';
import 'console_palette.dart';
import 'console_tabs.dart';
import 'drawer_colour.dart';
import 'drawer_line.dart';
import 'held_sends.dart';
import 'offers_place.dart';
import 'prompt_rule.dart';

/// What waits for the owner's decision on the items a session holds or
/// leads ([trackerSessionOffers]): its questions, its findings and the
/// stages handed over, for its Conversation to list under its prompt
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

  /// Sends the owner's answer to the question [offer] is: [option] pressed,
  /// counted from 1, whose words [said] are, or [said], their own (task
  /// 267). The refusal, or none, as [decide].
  Future<String?> answer(SessionOffer offer, int? option, String said);

  /// Sends [change], the acceptance [offer] is, the same.
  Future<String?> accept(SessionOffer offer, TrackerChange change);

  /// Sends the owner's [decision] on the edit of a periodic task [offer]
  /// is (task 334), the same.
  Future<String?> decideEdit(SessionOffer offer, TrackerEditDecision decision);

  /// The owner's own answer typed to the question [offer] is, not sent.
  TrackerAnswerTyped typed(SessionOffer offer);

  /// Opens the tab of item [item] of [project], as `#12` on the page does.
  void open(String project, int item);

  /// Whose they are, the session's row: History's drawer hands the block
  /// on to another session's, whose tabs stand in an order of their own
  /// (codex review of task 283, finding 5).
  Object? get session;
}

/// A decision on an offer held a few seconds ([heldSends]) or on its way,
/// by the row and the offer ([_offerSends]): a block built again meanwhile
/// — its session shown again — stands as the one that pressed it, quiet,
/// and hears the refusal (task 258).
final class _OfferSend {
  _OfferSend(this.lit);

  /// The press the keys lit as it went: lit again, taken back.
  final int? lit;

  /// Held still: Esc takes it back.
  var held = true;

  /// The tracker's word came: [refused], or none.
  var answered = false;
  String? refused;
}

final _offerSends = <(String, SessionOfferKey), _OfferSend>{};

/// Tells the blocks shown that a decision held went, was answered, or was
/// taken back.
final class _OfferSendsTold extends ChangeNotifier {
  void tell() => notifyListeners();
}

final _offerSendsTold = _OfferSendsTold();

/// The block shown of each row, told a decision taken back: open on its
/// tab, the keys in it and the press lit as before it.
final _offerBacks = <String, void Function(SessionOfferKey key, int? lit)>{};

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

/// A tab's label: `#<item>/<offer>`; `#<item>` of an acceptance.
String offerTabLabel(SessionOffer offer) =>
    offer.kind == SessionOfferKind.acceptance
    ? '#${offer.item}'
    : '#${offer.item}/${offer.offer}';

/// The title of [offer]'s tab: its note's, or «Finding 1» or «Question 1»
/// while the feed is not read; the stage an acceptance is of.
String offerTitle(AppLocalizations words, SessionOffer offer) =>
    switch (offer.kind) {
      SessionOfferKind.question =>
        offer.question?.title ?? words.trackerQuestionNumber(offer.offer),
      SessionOfferKind.finding =>
        offer.note?.title ?? words.trackerOfferNumber(offer.offer),
      SessionOfferKind.acceptance => switch (offer.actions) {
        final actions? when !actions.accept && actions.stage != null =>
          words.conversationAcceptStage(actions.nameOf(actions.stage!)),
        _ => words.conversationAcceptTask,
      },
      SessionOfferKind.edit =>
        offer.edit?.reason ??
            offer.reason ??
            words.trackerEditHeading(offer.offer, '?'),
    };

/// Where [offer] comes from: `#209 The task · finding from saqlume#207`,
/// the number the link to its task.
String offerFrom(AppLocalizations words, SessionOffer offer) {
  final title = offer.itemTitle;
  final from = switch (offer.kind) {
    SessionOfferKind.question => switch (offer.question) {
      final question? => words.conversationQuestionFrom(title, question.by),
      null => title,
    },
    SessionOfferKind.finding => switch (offer.note) {
      final note? => words.conversationOfferFrom(title, note.by),
      null => title,
    },
    SessionOfferKind.acceptance => switch (offer.by) {
      final by? => words.conversationAcceptanceFrom(title, by),
      null => words.conversationAcceptanceOf(title),
    },
    SessionOfferKind.edit => switch (offer.edit) {
      final edit? => words.conversationEditFrom(title, edit.by),
      null => words.conversationEditOf(title),
    },
  };
  return '#${offer.item} $from'
      '${offer.optional ? ' · ${words.trackerQuestionOptional}' : ''}';
}

/// The quiet line under where [offer] comes from: the project a finding is
/// for when another, or the words that accept the stage as its press does
/// ([trackerStageByWordLine]); none for any other.
String? offerAside(AppLocalizations words, SessionOffer offer) =>
    switch (offer.kind) {
      SessionOfferKind.question => null,
      SessionOfferKind.finding => switch (offer.note?.project) {
        final project? => words.trackerOfferInto(project),
        null => null,
      },
      SessionOfferKind.acceptance => switch (offer.actions) {
        final actions? => trackerStageByWordLine(words, actions),
        null => null,
      },
      // A stale one can only be rejected; one of the command is accepted
      // in the task's tab (review of the design, finding 9).
      SessionOfferKind.edit => switch (offer.edit) {
        _ when offer.editStale => words.trackerEditStale,
        final edit? when edit.touchesCommand => words.conversationEditInTab,
        _ => null,
      },
    };

/// The words [offer]'s session wrote under its title; an edit's, what it
/// changes ([trackerEditSummary]).
String? offerText(AppLocalizations words, SessionOffer offer) =>
    offer.question?.text ??
    offer.note?.text ??
    switch (offer.edit) {
      final edit? => trackerEditSummary(words, edit),
      null => null,
    };

/// The lines the presses of [offer] take, [columns] cells wide.
int offerPressLines(AppLocalizations words, SessionOffer offer, int columns) =>
    switch (offer.kind) {
      SessionOfferKind.question => trackerQuestionPresses(
        offer.question,
        columns,
      ).lines,
      SessionOfferKind.finding => trackerOfferPresses(
        words,
        offer.note?.advice,
        columns,
      ).lines,
      SessionOfferKind.acceptance => trackerAcceptancePresses(
        words,
        offer.actions ?? TrackerStageActions.none,
        columns,
      ).lines,
      SessionOfferKind.edit => _editPresses(words, offer, columns).lines,
    };

/// The presses of the edit [offer] is, [columns] cells wide: «Open the
/// task» in place of «Accept» for one of the command or the script.
({
  List<({TrackerEditPress press, String label, int column, int line})> presses,
  int lines,
})
_editPresses(AppLocalizations words, SessionOffer offer, int columns) =>
    trackerEditPresses(
      words,
      offer.edit,
      stale: offer.editStale,
      columns: columns,
      opensInstead: offer.edit?.touchesCommand ?? true,
    );

/// What the judge found of the offer [note] says, in the lines it takes in
/// [columns] cells, code's marks left out; none with no verdict (task 266).
/// It stands over the text, which scrolls and gives way first.
List<String> offerVerdictLines(
  AppLocalizations words,
  SessionOffer offer,
  int columns,
) => switch (offer.note?.verdict ??
    offer.question?.verdict ??
    offer.edit?.verdict) {
  final verdict? => consoleWrap(
    '${words.trackerOfferJudge} ${verdict.replaceAll('`', '')}',
    columns,
  ),
  null => const [],
};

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
    final lines =
        tabs +
        consoleWrap(offerTitle(words, offer), wide).length +
        consoleWrap(offerFrom(words, offer), wide).length +
        switch (offerAside(words, offer)) {
          final aside? => consoleWrap(aside, wide).length,
          null => 0,
        } +
        offerVerdictLines(words, offer, wide).length +
        offerTextLines(offerText(words, offer), textColumns) +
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
/// ([offerPressLines]).
int offersPressLines(
  List<SessionOffer> offers,
  int columns,
  AppLocalizations words,
) => offers.fold(
  1,
  (most, offer) => math.max(most, offerPressLines(words, offer, columns)),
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
/// A question's tab (task 267) has its answers at the foot, each on lines of
/// its own, and under them the field for the owner's own, whose words its
/// feed shows too ([SessionOffers.typed]); an acceptance's, the presses of
/// the item's card, quiet under the line that names the question they wait
/// for while one holds them.
///
/// A press decides as the feed's does ([SessionOffers.decide]), the offer's
/// presses quiet till it went; then its tab goes with the list that says it
/// decided, and the one that stood right of it is shown, or the one left
/// of the last. A refusal stays in red under the presses. The last decided,
/// the whole block goes, and is folded when the next comes («Н-А»).
///
/// The keys come to it with a press in it ([focusNode]): ←/→ and Tab over
/// the tabs, ↓/↑ over the presses, ↓ past a question's last answer into its
/// field and ↑ out of it, Enter or Space presses the one lit,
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
    this.heldFor,
  });

  final SessionOffers offers;

  /// The row (`AgentSession.id`) whose Conversation they stand in: a press
  /// is held a few seconds there before it goes ([heldSends]), Esc in the
  /// Conversation meanwhile giving it back (the owner's task 258). None, it
  /// goes at once.
  final String? heldFor;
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

  /// The keys of the field for the owner's own answer, within [_focus]'s.
  final _typing = FocusNode(debugLabel: 'conversation-answer');

  /// What the text has chosen, for Command-C: the text takes no keys.
  final _chosen = MdGridChosen();

  /// The link of the task's number in the line under the title.
  final _itemLink = TapGestureRecognizer();

  /// The decisions on their way, by offer.
  final _deciding = <SessionOfferKey>{};

  /// The refusals, by offer, till its next press or till it is decided.
  final _refused = <SessionOfferKey, String>{};

  /// The press the keys lit, by its place among those of the tab shown.
  int? _lit;

  /// The tab higher than its room, scrolled: a press the keys light is
  /// brought into sight with its foot (codex review of task 267, round 2).
  final _scroll = ScrollController();

  /// Lights the press at [to] in sight: Enter presses what is seen.
  void _light(int to) {
    setState(() => _lit = to);
    _adopt();
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (mounted) _reveal();
    });
  }

  /// Scrolls the tab as little as brings the press lit whole into sight, a
  /// press higher than the room from its top: an answer high in a long
  /// list as much as one at the foot (codex review of task 267, round 3).
  void _reveal() {
    if (!_scroll.hasClients) return;
    RenderObject? lit;
    void visit(Element element) {
      if (lit != null) return;
      final widget = element.widget;
      if (widget is TrackerActionWord && widget.lit) {
        lit = element.renderObject;
        return;
      }
      element.visitChildren(visit);
    }

    (context as Element).visitChildren(visit);
    final press = lit;
    if (press == null || !press.attached) return;
    final viewport = RenderAbstractViewport.maybeOf(press);
    if (viewport == null) return;
    final position = _scroll.position;
    final start = viewport.getOffsetToReveal(press, 0).offset;
    final end = viewport.getOffsetToReveal(press, 1).offset;
    final to = position.pixels
        .clamp(math.min(start, end), math.max(start, end))
        .clamp(position.minScrollExtent, position.maxScrollExtent)
        .toDouble();
    if (to != position.pixels) position.jumpTo(to);
  }

  /// The offers as they were told last: the tab that stood right of one
  /// gone is found here, and the stage of an acceptance chosen.
  List<SessionOffer> _was = const [];

  /// The place told [ConversationOffers.onPlace] last, till
  /// [ConversationOffers.place] says it: a second change before the frame
  /// goes on from the first's (codex review of task 283, finding 4).
  OffersPlace? _ahead;

  /// The place as it stands: as told last, or as the session's row keeps it.
  OffersPlace get _place => _ahead ?? widget.place;

  /// The question whose field took the keys last: an answer sent hands the
  /// keys back to the list only from its own field, not from the next
  /// question's the owner went on to (codex review of task 267, finding 4).
  SessionOfferKey? _typingFor;

  @override
  void initState() {
    super.initState();
    widget.offers.addListener(_changed);
    _focus.addListener(_keysMoved);
    _typing.addListener(_keysMoved);
    _was = widget.offers.offers;
    _forgetDone(building: true);
    _offerSendsTold.addListener(_sendsChanged);
    _hearBacks();
    _answeredSends();
  }

  /// Hears the decisions of [ConversationOffers.heldFor] taken back.
  void _hearBacks([String? before]) {
    if (before != null && _offerBacks[before] == _takenBack) {
      _offerBacks.remove(before);
    }
    if (widget.heldFor case final row?) _offerBacks[row] = _takenBack;
  }

  /// A decision held or on its way of this block's row on [key]: held
  /// still only while the book holds it, one it forgot is no more.
  _OfferSend? _sendOf(SessionOfferKey key) {
    final row = widget.heldFor;
    if (row == null) return null;
    final send = _offerSends[(row, key)];
    if (send == null || !send.held || heldSends.offerOf(row, key) != null) {
      return send;
    }
    _offerSends.remove((row, key));
    return null;
  }

  /// The tracker's words on decisions sent from this row's block, taken:
  /// a refusal stands under its tab as it does when the block waited.
  void _answeredSends() {
    final row = widget.heldFor;
    if (row == null) return;
    final answered = [
      for (final MapEntry(:key, :value) in _offerSends.entries)
        if (key.$1 == row && value.answered) (key, value),
    ];
    for (final ((_, offer), send) in answered) {
      _offerSends.remove((row, offer));
      if (send.refused case final refused?) _refused[offer] = refused;
    }
  }

  void _sendsChanged() {
    if (!mounted) return;
    setState(_answeredSends);
  }

  /// The decision on [key] taken back by Esc in the Conversation: the
  /// block open on its tab, the keys in it, the press lit that went, «как
  /// до нажатия» (the design of task 258).
  void _takenBack(SessionOfferKey key, int? lit) {
    if (!mounted) return;
    final offers = widget.offers.offers;
    if (!offers.any((offer) => offer.key == key)) return;
    _tell(OffersPlace(open: true, shown: key));
    setState(() => _lit = lit);
    _focus.requestFocus();
  }

  @override
  void didUpdateWidget(ConversationOffers old) {
    super.didUpdateWidget(old);
    // Another session's: its own place, not the one told for the one
    // before, and its own order of tabs.
    final anew =
        !identical(old.offers, widget.offers) &&
        old.offers.session != widget.offers.session;
    if (anew || old.place != widget.place) _ahead = null;
    if (!identical(old.offers, widget.offers)) {
      old.offers.removeListener(_changed);
      widget.offers.addListener(_changed);
      if (old.offers != widget.offers) _changed(building: true, anew: anew);
    }
    if (old.focusNode != widget.focusNode) {
      (old.focusNode ?? _ownFocus)?.removeListener(_keysMoved);
      _focus.addListener(_keysMoved);
    }
    if (old.heldFor != widget.heldFor) {
      _hearBacks(old.heldFor);
      _answeredSends();
    }
    // Another session's, as History's drawer hands them on, or another
    // place: whatever stood before.
    _forgetDone(building: true);
  }

  @override
  void dispose() {
    _offerSendsTold.removeListener(_sendsChanged);
    if (widget.heldFor case final row? when _offerBacks[row] == _takenBack) {
      _offerBacks.remove(row);
    }
    widget.offers.removeListener(_changed);
    _focus.removeListener(_keysMoved);
    _ownFocus?.dispose();
    _typing.dispose();
    _scroll.dispose();
    _chosen.dispose();
    _itemLink.dispose();
    super.dispose();
  }

  void _keysMoved() {
    if (!mounted) return;
    if (!_focus.hasFocus || _typing.hasFocus) _lit = null;
    final offers = widget.offers.offers;
    if (_typing.hasFocus && offers.isNotEmpty) {
      _typingFor = offers[_shownIn(offers)].key;
      _adopt();
    }
    setState(() {});
  }

  /// The offers changed: a refusal of one gone goes with it; the tab shown
  /// gone, the one right of it is shown, or the last, and the one gone is
  /// kept as chosen till it comes back ([OffersPlace.chosen]); none left,
  /// they are folded again for the next ([_forgetDone]). [anew]: another
  /// session's, whose tabs the ones before say nothing of.
  void _changed({bool building = false, bool anew = false}) {
    if (!mounted) return;
    final offers = widget.offers.offers;
    final keys = [for (final offer in offers) offer.key];
    final was = anew ? offers : _was;
    _was = offers;
    // The press lit was of the tab shown: by its place it would light one
    // of another, and a key held would press it (codex review of task 267,
    // finding 1).
    final before = anew ? null : _shownKeyIn(was);
    _refused.removeWhere((key, _) => !keys.contains(key));
    _deciding.removeWhere((key) => !keys.contains(key));
    final place = _place;
    if (keys.isEmpty) {
      _lit = null;
      _forgetDone(building: building);
    } else if (_back(offers) case final back?) {
      // The one chosen is back: shown again, where it stands now (task
      // 283).
      _tell(
        OffersPlace(open: place.open, shown: back.key),
        building: building,
      );
    } else if (place.shown case final shown? when !keys.contains(shown)) {
      // Looked for from the one seen: two gone before the frame leave the
      // place a step behind.
      final order = [for (final offer in was) offer.key];
      final at = order.indexOf(before ?? shown);
      final next = at < 0
          ? null
          : order.skip(at + 1).where(keys.contains).firstOrNull ??
                order.take(at).where(keys.contains).lastOrNull;
      // The neighbour stands in for the one the owner chose, which may
      // come back: a stage's acceptance goes as its session takes the
      // handover back, and comes again under the same key (task 283). One
      // not seen going, another session's, is not kept.
      final went = was.where((offer) => offer.key == shown).firstOrNull;
      _tell(
        OffersPlace(
          open: place.open,
          shown: next ?? keys.first,
          chosen: place.chosen ?? went?.key,
          chosenStage: place.chosen == null
              ? went?.actions?.stage
              : place.chosenStage,
        ),
        building: building,
      );
    } else if (place.open &&
        place.shown == null &&
        before != null &&
        keys.contains(before) &&
        keys.first != before) {
      // Opened with a press the place names no tab, and the first stood
      // shown by its place: one coming before it took that place (the
      // comparison of reviewers, N10). The one seen stays shown.
      _tell(OffersPlace(open: true, shown: before), building: building);
    }
    if (_shownKeyIn(offers) != before) _lit = null;
    if (!building) setState(() {});
  }

  /// The one the owner chose, back among [offers] while another stands in
  /// for it: an acceptance of the stage it was of, not of the next one the
  /// session handed over since (codex review of task 283, finding 2).
  SessionOffer? _back(List<SessionOffer> offers) {
    final place = _place;
    final chosen = place.chosen;
    if (chosen == null || chosen == place.shown) return null;
    return offers
        .where(
          (offer) =>
              offer.key == chosen && offer.actions?.stage == place.chosenStage,
        )
        .firstOrNull;
  }

  /// The key of the tab shown among [offers], as [_shownIn] finds it.
  SessionOfferKey? _shownKeyIn(List<SessionOffer> offers) =>
      offers.isEmpty ? null : offers[_shownIn(offers)].key;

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
    _ahead = place;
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

  /// The tab shown among [offers]: the one the owner chose, back before
  /// the place says so, the one the place shows, or the first.
  int _shownIn(List<SessionOffer> offers) {
    if (_back(offers) case final back?) return offers.indexOf(back);
    if (_place.shown case final shown?) {
      final at = offers.indexWhere((offer) => offer.key == shown);
      if (at >= 0) return at;
    }
    return 0;
  }

  bool get _open => _place.open && !widget.folded;

  void _press() {
    if (widget.folded) {
      if (widget.onUnfold case final unfold?) {
        unfold();
      } else {
        _tell(_place.opened);
      }
      return;
    }
    _lit = null;
    if (!_place.open) {
      // Opened with a press, they keep the keys it gave them (requirement
      // 14).
      _tell(_place.opened);
      return;
    }
    // Folded with a press, the keys go back as with Escape: the folded line
    // has nothing to do with them (the review of task 219, round 1,
    // finding 2).
    _tell(const OffersPlace());
    _keysBack();
  }

  /// The owner acts on the tab standing in for the one they chose, which
  /// is gone ([OffersPlace.chosen]): a press of it lit, its field, its
  /// answer sent. It is their choice now, and stays shown when the one
  /// gone comes back (task 283).
  void _adopt() {
    final place = _place;
    final offers = widget.offers.offers;
    if (place.chosen == null || offers.isEmpty) return;
    _tell(OffersPlace(open: place.open, shown: offers[_shownIn(offers)].key));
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

  // The offers read as it is pressed: held, it goes from a block gone.
  Future<void> _decide(SessionOffer offer, TrackerOfferDecision decision) {
    final offers = widget.offers;
    return _send(offer, () => offers.decide(offer, decision));
  }

  /// [press] under the edit [offer] is: its decision sent, or the task's
  /// tab opened (task 334).
  void _edit(SessionOffer offer, TrackerEditPress press) {
    final decision = press.decision;
    if (decision == null) {
      widget.offers.open(offer.project, offer.item);
      return;
    }
    final offers = widget.offers;
    unawaited(_send(offer, () => offers.decideEdit(offer, decision)));
  }

  Future<void> _answer(SessionOffer offer, int? option, String said) async {
    final offers = widget.offers;
    await _send(offer, () => offers.answer(offer, option, said));
    // The field goes with its question: the keys stay in the list.
    if (mounted &&
        _typing.hasFocus &&
        _typingFor == offer.key &&
        !_refused.containsKey(offer.key)) {
      _focus.requestFocus();
    }
  }

  void _accept(SessionOffer offer, TrackerAcceptance press) {
    final actions = offer.actions;
    if (actions == null) return;
    switch (press) {
      case TrackerAcceptance.answerFirst:
        final asked = actions.asked.firstOrNull;
        for (final other in widget.offers.offers) {
          if (other.project == offer.project &&
              other.item == offer.item &&
              other.offer == asked) {
            _show(other);
            return;
          }
        }
      case TrackerAcceptance.accept || TrackerAcceptance.acceptSkip:
        final change = press == TrackerAcceptance.accept
            ? actions.accepted
            : actions.acceptedSkipping;
        if (change == null) return;
        final offers = widget.offers;
        unawaited(_send(offer, () => offers.accept(offer, change)));
    }
  }

  /// The presses of [offer] the keys go over, in their order, each with
  /// what it does.
  List<VoidCallback> _pressesOf(SessionOffer offer) => switch (offer.kind) {
    SessionOfferKind.question => [
      for (final (index, option)
          in (offer.question?.options ?? const <String>[]).indexed)
        () => unawaited(_answer(offer, index + 1, option)),
    ],
    SessionOfferKind.finding => [
      for (final decision in TrackerOfferDecision.values)
        () => unawaited(_decide(offer, decision)),
    ],
    SessionOfferKind.acceptance => [
      for (final press in trackerAcceptancePresses(
        AppLocalizations.of(context)!,
        offer.actions ?? TrackerStageActions.none,
        1 << 20,
      ).presses)
        if (press.enabled) () => _accept(offer, press.kind),
    ],
    SessionOfferKind.edit => [
      for (final press in _editPresses(
        AppLocalizations.of(context)!,
        offer,
        1 << 20,
      ).presses)
        () => _edit(offer, press.press),
    ],
  };

  Future<void> _send(
    SessionOffer offer,
    Future<String?> Function() send,
  ) async {
    final key = offer.key;
    if (_sendOf(key) != null) return;
    if (widget.heldFor case final row?) {
      if (_deciding.contains(key)) return;
      _hold(row, key, send);
      return;
    }
    if (!_deciding.add(key)) return;
    _adopt();
    setState(() => _refused.remove(key));
    final refused = await send();
    if (!mounted) return;
    setState(() {
      _deciding.remove(key);
      if (refused != null) _refused[key] = refused;
    });
  }

  /// The decision on [key] held a few seconds before it goes ([heldSends]):
  /// the presses of its tab quiet, «Esc — вернуть» where a refusal would
  /// stand, the tab and the keys where they are. Gone, a refusal stands in
  /// red under its tab, in this block or in the one built since; taken
  /// back, [_takenBack].
  void _hold(String row, SessionOfferKey key, Future<String?> Function() send) {
    _adopt();
    final entry = _offerSends[(row, key)] = _OfferSend(_lit);
    setState(() => _refused.remove(key));
    heldSends.hold(
      row,
      HeldSend(
        kind: HeldKind.offer,
        offer: key,
        go: () {
          entry.held = false;
          _offerSendsTold.tell();
          unawaited(
            send().then((refused) {
              entry
                ..answered = true
                ..refused = refused;
              _offerSendsTold.tell();
            }),
          );
        },
        back: () {
          _offerSends.remove((row, key));
          _offerSendsTold.tell();
          _offerBacks[row]?.call(key, entry.lit);
        },
      ),
    );
  }

  /// Open, they fold as a press on their line folds them: «пусть Esc
  /// сворачивает предложения» (the owner, 2026-12-10).
  void _escape() {
    if (_open) _tell(const OffersPlace());
    setState(() => _lit = null);
    _keysBack();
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

    // The field takes its keys itself; Tab leaves it for the next tab.
    if (_typing.hasFocus) {
      if (key != LogicalKeyboardKey.tab) return KeyEventResult.ignored;
      _focus.requestFocus();
    }
    final presses = open ? _pressesOf(offers[at]) : const <VoidCallback>[];
    final asks = open && offers[at].kind == SessionOfferKind.question;
    if (key == LogicalKeyboardKey.arrowLeft) {
      go(at - 1);
    } else if (key == LogicalKeyboardKey.arrowRight) {
      go(at + 1);
    } else if (key == LogicalKeyboardKey.tab) {
      go(HardwareKeyboard.instance.isShiftPressed ? at - 1 : at + 1);
    } else if (key == LogicalKeyboardKey.arrowDown) {
      if (!open) return KeyEventResult.handled;
      final next = (_lit ?? -1) + 1;
      if (next < presses.length) {
        _light(next);
      } else if (asks) {
        _typing.requestFocus();
      }
    } else if (key == LogicalKeyboardKey.arrowUp) {
      if (!open) return KeyEventResult.handled;
      if (presses.isEmpty) return KeyEventResult.handled;
      _light(math.max(0, (_lit ?? presses.length) - 1));
    } else if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.space) {
      // A press is a key gone down, never one held: what it pressed may
      // have taken the tab away (codex review of task 267, finding 1).
      if (event is KeyRepeatEvent) return KeyEventResult.handled;
      final lit = _lit;
      if (lit != null && lit < presses.length) presses[lit]();
    } else if (key == LogicalKeyboardKey.escape) {
      _escape();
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
    // Under a tab, its refusal, or, its decision held, «Esc — вернуть» in
    // its place: as high as the tab with it.
    final said = {
      ..._refused,
      for (final each in offers)
        if (_sendOf(each.key)?.held ?? false)
          each.key: words.conversationHeldSend,
    };
    final lines = math.max(
      0,
      math.min(
        room,
        offersHeight(
          offers: offers,
          columns: columns,
          textColumns: textColumns,
          words: words,
          refused: said,
        ),
      ),
    );
    final at = _shownIn(offers);
    final offer = offers[at];
    final aside = offerAside(words, offer);
    final sending = _sendOf(offer.key);
    final deciding = _deciding.contains(offer.key) || sending != null;
    final held = sending?.held ?? false;
    final refused = said[offer.key];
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
    final verdict = offerVerdictLines(words, offer, wide);
    final presses = offersPressLines(offers, wide, words);
    final labels = [for (final each in offers) offerTabLabel(each)];
    final tabKeys = <String>[];
    for (final (index, each) in offers.indexed) {
      final key = '${each.item}-${each.offer}';
      tabKeys.add(tabKeys.contains(key) ? '$key-$index' : key);
    }
    // What stands whatever the text, in lines: the text gives way first,
    // then the verdict, which scrolls in the lines left to it, then what is
    // over it, the presses keeping the foot. A long verdict in a low room
    // would else push the title and the task's link out (codex review of
    // task 266, finding 1).
    final over =
        (offers.length > 1 ? consoleTabsLines(labels, columns) : 0) +
        consoleWrap(offerTitle(words, offer), wide).length +
        from.length +
        (aside == null ? 0 : consoleWrap(aside, wide).length) +
        presses +
        (refused == null ? 0 : consoleWrap(refused, wide).length);
    // The text keeps a line of its own, which scrolls: else a verdict in a
    // low room took the last line of it, and the owner chose with no word
    // of what the choice is about (codex review of task 266, round 3).
    final text = offerText(words, offer) ?? '';
    final textShown = text.isEmpty ? 0 : 1;
    final verdictShown = verdict.isEmpty
        ? 0
        : math.max(1, math.min(verdict.length, lines - over - textShown));
    final least = (over + verdictShown + textShown) * cell.height;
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
      if (aside != null) plain(consoleWrap(aside, wide), ink.quiet),
      if (verdict.isNotEmpty)
        SizedBox(
          key: const ValueKey('conversation-offer-verdict-scroll'),
          height: verdictShown * cell.height,
          // Each offer's own, opening at its verdict's start: a key shared
          // by the tabs carried one's scroll to the next (codex review of
          // task 266, round 2).
          child: SingleChildScrollView(
            key: ValueKey(('conversation-offer-verdict-scroll', offer.key)),
            child: plain(
              verdict,
              ink.type.copyWith(
                color: trackerJudgeColour(Theme.of(context).brightness),
              ),
              key: const ValueKey('conversation-offer-verdict'),
            ),
          ),
        ),
    ];
    final foot = <Widget>[
      SizedBox(
        height: presses * cell.height,
        child: Stack(
          key: const ValueKey('conversation-offer-presses'),
          children: _footOf(
            words,
            offer,
            grid: grid,
            wide: wide,
            lines: presses,
            deciding: deciding,
          ),
        ),
      ),
      if (refused != null)
        plain(
          consoleWrap(refused, wide),
          held ? ink.quiet : ink.type.copyWith(color: ink.red),
          key: ValueKey(
            held ? 'conversation-offer-held' : 'conversation-offer-refused',
          ),
        ),
    ];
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
    // The text at its own height: scrolled, the tab shows it whole, never
    // squeezed to nothing by what stands over and under it (codex review of
    // task 267, round 2).
    final textHeight = offerTextLines(text, textColumns) * cell.height;
    // Room for a few of its lines, the text scrolls in it as before; less,
    // and it takes its own height in the tab's scroll. A verdict takes the
    // lines left first, the text giving way to it (task 266), unless the
    // tab scrolls anyway.
    final squeezed =
        least > height ||
        (verdict.isEmpty &&
            height - least < math.min(textHeight, 3 * cell.height));
    final whole = squeezed ? least + textHeight : least;
    // Higher than its room, the tab scrolls, its foot in sight first: the
    // tabs and the answers over it stay within reach (codex review of task
    // 267, finding 3). Each tab scrolls on its own, from its foot.
    return SizedBox(
      key: const ValueKey('conversation-offers-open'),
      height: height,
      child: ClipRect(
        child: SingleChildScrollView(
          key: ValueKey(('conversation-offers-scroll', offer.key)),
          controller: _scroll,
          reverse: true,
          physics: whole > height
              ? const ClampingScrollPhysics()
              : const NeverScrollableScrollPhysics(),
          child: SizedBox(
            height: math.max(height, whole),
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
      ),
    );
  }

  /// The presses of [offer] at the foot of its tab, on the last of the
  /// [lines] the foot has, [wide] cells wide.
  List<Widget> _footOf(
    AppLocalizations words,
    SessionOffer offer, {
    required TrackerGrid grid,
    required int wide,
    required int lines,
    required bool deciding,
  }) {
    final cell = grid.cell;
    final lead = grid.across(PromptFrame.lead);
    final over = lines - offerPressLines(words, offer, wide);
    final lit = _focus.hasFocus ? _lit : null;
    Widget at(int column, int line, Widget press) => Positioned(
      left: lead + column * cell.width,
      top: (over + line) * cell.height,
      height: cell.height,
      child: press,
    );
    switch (offer.kind) {
      case SessionOfferKind.question:
        return [
          Positioned(
            key: ValueKey(('conversation-question', offer.key)),
            left: lead,
            top: over * cell.height,
            child: TrackerQuestionAnswers(
              number: offer.offer,
              question: offer.question,
              columns: wide,
              typed: widget.offers.typed(offer),
              answering: deciding,
              lit: lit == null ? null : lit + 1,
              focusNode: _typing,
              onAnswer: (option, said) =>
                  unawaited(_answer(offer, option, said)),
              onUp: () {
                final options = offer.question?.options.length ?? 0;
                _focus.requestFocus();
                setState(() => _lit = options == 0 ? null : options - 1);
              },
              onEscape: _escape,
              onTapOutside: _focus.requestFocus,
            ),
          ),
        ];
      case SessionOfferKind.finding:
        final advice = offer.note?.advice;
        final laid = trackerOfferPresses(words, advice, wide);
        return [
          for (final press in laid.presses)
            at(
              press.column,
              press.line,
              trackerOfferTipped(
                trackerOfferPressTip(words, press.decision, advice),
                TrackerActionWord(
                  key: ValueKey('conversation-offer-${press.decision.name}'),
                  word: press.label,
                  judged: advice?.judged ?? false,
                  lit: lit == press.decision.index,
                  enabled: !deciding,
                  onPressed: deciding
                      ? null
                      : () => unawaited(_decide(offer, press.decision)),
                ),
              ),
            ),
        ];
      case SessionOfferKind.acceptance:
        final laid = trackerAcceptancePresses(
          words,
          offer.actions ?? TrackerStageActions.none,
          wide,
        );
        return [
          for (final (index, press) in laid.presses.indexed)
            at(
              press.column,
              press.line,
              trackerOfferTipped(
                press.kind == TrackerAcceptance.answerFirst
                    ? null
                    : (offer.actions ?? TrackerStageActions.none).adviceTip(
                        words,
                        skipping: press.kind == TrackerAcceptance.acceptSkip,
                      ),
                TrackerActionWord(
                  key: ValueKey('conversation-accept-${press.kind.name}'),
                  word: press.label,
                  lit: press.enabled && lit == index,
                  enabled: press.enabled && !deciding,
                  onPressed: press.enabled && !deciding
                      ? () => _accept(offer, press.kind)
                      : null,
                ),
              ),
            ),
        ];
      case SessionOfferKind.edit:
        final laid = _editPresses(words, offer, wide);
        return [
          for (final (index, press) in laid.presses.indexed)
            at(
              press.column,
              press.line,
              trackerOfferTipped(
                trackerEditPressTip(words, press.press, offer.edit),
                TrackerActionWord(
                  key: ValueKey('conversation-edit-${press.press.name}'),
                  word: press.label,
                  judged: offer.edit?.verdict != null,
                  lit: lit == index,
                  enabled: !deciding,
                  onPressed: deciding ? null : () => _edit(offer, press.press),
                ),
              ),
            ),
        ];
    }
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
