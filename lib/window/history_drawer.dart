import 'dart:async';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/gestures.dart' show HitTestResult;
import 'package:flutter/scheduler.dart' show SchedulerBinding, SchedulerPhase;
import 'package:flutter/services.dart' show KeyDownEvent, LogicalKeyboardKey;
import 'package:material_ui/material_ui.dart';

import '../app/action_log.dart';
import '../console/chosen_ways.dart' show agentAtWork;
import '../console/console_keys.dart' show FindInHistoryIntent;
import '../console/console_link.dart';
import '../console/console_palette.dart' show consoleTheme, panelGround;
import '../console/conversation_offers.dart';
import '../console/conversation_prompt.dart';
import '../console/conversation_view.dart';
import '../console/drawer_colour.dart';
import '../console/drawer_line.dart';
import '../console/drawer_menu.dart';
import '../console/history_slot.dart';
import '../console/offers_place.dart';
import '../console/picker_card.dart' show PickerCard, PickerKeys;
import '../console/picker_drafts.dart';
import '../console/prompt_drafts.dart';
import '../console/sent_prompts.dart' show SentPrompt, sentKeyOf, sentPrompts;
import '../console/session_end_card.dart';
import '../console/session_words.dart' show HeldTasks;
import '../core/model/agent_session.dart';
import '../core/model/codex_question.dart';
import '../core/model/conversation.dart';
import '../core/model/pending_picker.dart';
import '../core/platform/platform_keys.dart';
import '../l10n/app_localizations.dart';
import '../markdown/md_find_bar.dart' show MenuFindStepIntent;
import '../markdown/md_grid_view.dart' show MdGridChosen;
import '../panel/block_menu.dart' show panelMenuDivider;
import 'history_drawer_place.dart';

/// Where the keys go back to in History's drawer and the console under
/// it, as the centre shows them again from under a file
/// ([HistoryDrawer.keys]): the drawer knows which of its own is seen.
final class HistoryKeys {
  bool Function(FocusNode? had)? _give;

  /// Gives the keys back: to [had], what had them as the file came, while
  /// it is still in sight; else to History's own prompt while its tab is
  /// shown, or to the console under History. False with no drawer to take
  /// them.
  bool give({FocusNode? had}) => _give?.call(had) ?? false;
}

/// The session's conversation on History's tab, over the whole agent, the
/// summary its header and its own prompt at its foot: «беседу сделать
/// отдельной вкладкой наравне с Консолью» (the owner's task 74,
/// 2026-12-03). The frame round the agent places its page, its filters and
/// its prompt ([HistorySlot]); this widget keeps what they hold. Its first
/// show said what it is and asked where the conversations are kept till
/// «Беседу хранить всегда на диске» (the owner's task 296, 2026-12-13).
///
/// It stood under the console as a drawer too, between the summary and the
/// bottom terminal's strip, its handle there, a drag of its line sizing it:
/// «перемести историю вниз между сводкой и терминалом» (the owner,
/// 2026-11-26), till «убери Беседу из Консоли» (2026-12-04).
class HistoryDrawer extends StatefulWidget {
  const HistoryDrawer({
    super.key,
    required this.session,
    required this.place,
    required this.onPlace,
    this.turned = true,
    this.tabsKey,
    required this.read,
    required this.links,
    this.conversationPlace,
    this.onConversationPlace,
    this.trackerTasks,
    this.heldTasks,
    this.offers,
    this.offersPlace = const OffersPlace(),
    this.onOffersPlace,
    this.onAnswerPicker,
    this.onDeclinePicker,
    this.onAnswerCodex,
    this.onCodexAnswersBack,
    this.pickerDrafts,
    this.promptDrafts,
    this.keys,
    this.onConsole,
    this.onOpenFile,
    this.onAnswerPermission,
    this.question,
    this.ending,
    required this.child,
  });

  /// Shows the session's console, as a press on its tab does: a press on
  /// the question of permission the session waits on, at its page's end
  /// ([ConversationView.onConsole]). The owner's task 195.
  final VoidCallback? onConsole;

  /// Whether the session's console asks a question where its input line
  /// was, said over History's prompt ([ConversationPrompt.question], task
  /// 411).
  final ConsoleQuestion? question;

  /// Sends the owner's answer to the question of permission the session
  /// waits on, pressed under it on its page
  /// ([ConversationView.onAnswerPermission]); null when it did not reach
  /// the helper.
  final Future<bool?> Function(PermissionAsk ask, int option)?
  onAnswerPermission;

  /// Whether the owner is asked to end the session, which has finished, at
  /// the foot of its page ([SessionEndCard], task 583); null, not asked.
  final SessionEndAsk? ending;

  /// Asks it where the keys go back to ([HistoryKeys.give]).
  final HistoryKeys? keys;

  /// Sends the owner's answers to the picker the session waits on, shown at
  /// the foot of its page ([ConversationView.onAnswerPicker]), null for a
  /// question left unanswered; null when they did not reach it.
  final Future<bool?> Function(PendingPicker picker, List<String?> answers)?
  onAnswerPicker;

  /// Takes that picker back from its session, the owner's Esc on its card
  /// ([ConversationView.onDeclinePicker]); null when it did not reach the
  /// helper.
  final Future<bool?> Function(PendingPicker picker)? onDeclinePicker;

  /// Sends the owner's answers to a question codex asked while it works on
  /// ([ConversationView.onAnswerCodex]).
  final Future<bool?> Function(CodexQuestion question, List<String?> answers)?
  onAnswerCodex;

  /// Has such answers taken back after their card went
  /// ([ConversationView.onCodexAnswersBack]).
  final bool Function(CodexQuestion question, List<String?> answers)?
  onCodexAnswersBack;

  /// Where that picker's card keeps its draft over a restart of the window
  /// ([ConversationView.pickerDrafts]).
  final PickerDrafts? pickerDrafts;

  /// Where its prompt keeps what is written and not sent over a restart of
  /// the window ([ConversationPrompt.drafts]).
  final PromptDrafts? promptDrafts;

  /// The agent's row whose conversation History shows; none over a page,
  /// a launch, a terminal with no agent.
  final AgentSession? session;

  /// The tasks of the session's tracker, named on its page by number
  /// ([ConversationView.trackerTasks]).
  final ConversationTasks? trackerTasks;

  /// The tracker's tasks the session holds, which the summary over its page
  /// names first ([HistorySlot.held]) and whose files its page names by
  /// their names alone ([ConversationView.heldTasks]).
  final HeldTasks? heldTasks;

  /// The offers waiting for the owner on the tasks the session holds or
  /// leads, listed under History's own prompt ([ConversationOffers], task
  /// 219); none, none listed.
  final SessionOffers? offers;

  /// How the session left them, open or folded, and their tab
  /// ([WindowLayout.offersOf]).
  final OffersPlace offersPlace;

  /// Told the owner opened, folded or turned them.
  final ValueChanged<OffersPlace>? onOffersPlace;

  /// How History was left: its tab shown or not, its filter
  /// ([WindowLayout.historyDrawerOf]).
  final HistoryDrawerPlace place;

  /// Whether the owner turned its tab themselves. One that comes to show
  /// with a session just started takes the keys from its console alone, not
  /// from where the owner types elsewhere (task 565).
  final bool turned;

  /// What the centre's tabs go by, the same before the launch's row comes
  /// and after.
  final String? tabsKey;

  /// Told History's tab shown, or another filter chosen, by the owner.
  final ValueChanged<HistoryDrawerPlace> onPlace;

  final Future<List<ConversationEntry>?> Function(String key) read;
  final ConsoleLinks links;

  /// Opens a picture of a prompt pressed on the page beside the console
  /// (task 405), as a task's feed opens one.
  final void Function(String path)? onOpenFile;

  /// Where History's page was left scrolled up: see
  /// [ConversationView.place].
  final int? conversationPlace;
  final ValueChanged<int?>? onConversationPlace;

  /// The console, or the terminal codex runs in.
  final Widget child;

  @override
  State<HistoryDrawer> createState() => _HistoryDrawerState();
}

class _HistoryDrawerState extends State<HistoryDrawer> {
  /// Around History: keys taken in it go back to the console as the
  /// console's tab shows.
  final _drawerArea = FocusNode(canRequestFocus: false, skipTraversal: true);

  /// The page's own render object, under all it shows: a press on it
  /// leaves History's own prompt its keys ([_onPage]).
  final _pageArea = GlobalKey(debugLabel: 'history-page');

  /// The header's own render object, the summary over the page: a press on
  /// it leaves History's own prompt its keys, as one on the page does
  /// ([_onHeader]).
  final _headerArea = GlobalKey(debugLabel: 'history-header');
  final _childArea = FocusNode(debugLabel: 'history-area', skipTraversal: true);

  /// The keys of History's own prompt over the whole agent
  /// ([ConversationPrompt]).
  final _prompt = FocusNode(debugLabel: 'conversation-prompt');

  /// The keys of the offers under History's own prompt, which come to
  /// them with a press in them ([ConversationOffers.focusNode]).
  final _offersKeys = FocusNode(
    debugLabel: 'conversation-offers',
    skipTraversal: true,
  );

  /// The keys of «End the session?» over the prompt, which come to it with ↑
  /// in the prompt, empty ([_toEnding]).
  final _endKeys = FocusNode(debugLabel: 'session-end', skipTraversal: true);

  /// The question's own render object ([_onEnding]).
  final _endArea = GlobalKey(debugLabel: 'session-end');

  /// Types into History's own prompt what was typed over the question.
  final _typing = PromptTyping();

  /// The offers' own render object, under all they show ([_onOffers]).
  final _offersArea = GlobalKey(debugLabel: 'conversation-offers');

  /// The picker the owner opened the offers under with a press on their
  /// line: the picker's card folds them till then («П-Б», «Ч-А», task 219).
  String? _offersUnder;

  /// Gives the keys to the picker's card on the page, where the prompt
  /// stands hidden under it ([_picking]).
  late final _pickerKeys = PickerKeys(
    onRefused: _pickerRefused,
    canResume: () => _childArea.hasPrimaryFocus,
    onSent: () {
      if (widget.place.full) _childArea.requestFocus();
    },
  );

  /// The picker whose card is gone, its answers refused, while the
  /// snapshot still says it waits: the prompt is back over it.
  String? _refusedPicker;

  void _pickerRefused(String picker) {
    if (!mounted) return;
    final hadKeys = PickerCard.holdsKeys() || _childArea.hasPrimaryFocus;
    setState(() => _refusedPicker = picker);
    if (!hadKeys) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && widget.place.full) _keysToPrompt();
    });
  }

  /// Set by Command-F in the console, which shows History's tab, let go by
  /// the page as it opens its find bar: [ConversationView.findAsked].
  final _findAsked = ValueNotifier(false);

  /// Set by the summary's «ответов: 3», let go by the page as it shows the
  /// first of them: [ConversationView.shownAsked].
  final _shownAsked = ValueNotifier<ConversationShow?>(null);

  /// What the page has chosen: it takes no keys, the console under it
  /// copies ([HistorySlot.chosen]).
  final _chosen = MdGridChosen();

  /// The entry a press on a filtered page opened the whole conversation at,
  /// for the page it opens to light up: «из minimap загорается, а если
  /// нажать из Промптов, то не загорается» (the owner, 2026-11-18). Handed
  /// to the page it opens and let go after that frame: a page opened again
  /// later lights nothing.
  int? _opened;

  /// The session's conversation as last read while History's tab is not
  /// shown, for the field under the console to offer the window's own ways
  /// under the error its last turn ended on ([HistorySlot.windowWays]):
  /// with its tab not shown, no page reads it. Of the session and the
  /// conversation [_entriesOf] names ([_conversationOf]).
  List<ConversationEntry> _entries = const [];
  ({String? session, String? conversation})? _entriesOf;

  /// Whose conversation [_entries] are to be of: the session's row and its
  /// conversation's key. `/resume` takes the row to another conversation,
  /// and the ways under the error of the one before stood on the strip,
  /// sent to the other at a click (the review of task 208, round 4,
  /// finding 1).
  static ({String? session, String? conversation}) _conversationOf(
    AgentSession? session,
  ) => (session: session?.id, conversation: session?.conversation?.key);

  /// The latest read asked ([_readEntries]): an answer to an earlier one
  /// that comes after it is let go.
  var _asked = 0;

  /// Reads the session's conversation again for [_entries] while History's
  /// tab is not shown: the page reads its own while it is. Called as the
  /// widget is made or changed, before it builds: what changes before the
  /// read needs no rebuild of its own.
  Future<void> _readEntries() async {
    final session = widget.session;
    final mark = session?.conversation;
    final asked = ++_asked;
    // On its tab, nothing is kept: shown again, none of before stands
    // till it is read. Of another session or conversation, none either.
    final of = _conversationOf(session);
    if (of != _entriesOf || mark == null || widget.place.full) {
      _entries = const [];
      _entriesOf = of;
    }
    if (session == null || mark == null || widget.place.full) return;
    final read = await widget.read(mark.key);
    if (!mounted || asked != _asked || read == null) return;
    final entries = turnTextsInPlace(pickerAnswersInPlace(read));
    if (listEquals(entries, _entries)) return;
    setState(() => _entries = entries);
  }

  /// The window's ways [_entries] end with ([windowWaysLast]), in [goOn]'s
  /// and [again]'s words, as [session] stands now: its latest list, the
  /// prompts the window sent it ([sentPrompts]), its agent at work. Made
  /// again only when those change.
  WindowWays? _windowWays(AgentSession session, String goOn, String again) {
    final by = (
      goOn: goOn,
      again: again,
      latest: latestWaysOf(session),
      sent: sentPrompts.of(sentKeyOf(session)),
      working: agentAtWork(session),
    );
    final was = _waysBy;
    if (!identical(_waysOf, _entries) ||
        was == null ||
        was.goOn != by.goOn ||
        was.again != by.again ||
        was.latest?.at != by.latest?.at ||
        !listEquals(was.latest?.ways, by.latest?.ways) ||
        !identical(was.sent, by.sent) ||
        was.working != by.working) {
      _waysOf = _entries;
      _waysBy = by;
      _ways = windowWaysLast(
        _entries,
        ways: [goOn, again],
        recommended: [goOn],
        latest: by.latest,
        sent: [for (final each in by.sent) each.entry],
        working: by.working,
      );
    }
    return _ways;
  }

  List<ConversationEntry>? _waysOf;
  ({
    String goOn,
    String again,
    LatestWays? latest,
    List<SentPrompt> sent,
    bool working,
  })?
  _waysBy;
  WindowWays? _ways;

  /// The window's book of prompts sent changed: the strip may offer other
  /// ways ([_windowWays]). After the frame when told while it is built: a
  /// codex terminal under the drawer moves its prompts as it is updated.
  void _sentChanged() {
    if (!mounted || widget.place.full) return;
    if (SchedulerBinding.instance.schedulerPhase !=
        SchedulerPhase.persistentCallbacks) {
      setState(() {});
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void initState() {
    super.initState();
    unawaited(_readEntries());
    sentPrompts.addListener(_sentChanged);
    widget.keys?._give = _give;
    // Built on its tab: the keys go to its own prompt, as when it is shown.
    if (widget.session != null && widget.place.full) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.place.full) _keysToPrompt();
      });
    }
  }

  @override
  void didUpdateWidget(HistoryDrawer old) {
    super.didUpdateWidget(old);
    if (old.session?.id != widget.session?.id ||
        old.session?.conversation != widget.session?.conversation ||
        old.place.full != widget.place.full) {
      unawaited(_readEntries());
    }
    if (!identical(old.keys, widget.keys)) {
      if (old.keys?._give == _give) old.keys?._give = null;
      widget.keys?._give = _give;
    }
    // Not shown, it finds nothing: the ask does not wait for its next show.
    if (!widget.place.full) {
      _findAsked.value = false;
      _shownAsked.value = null;
    }
    // Its tab shown, the keys go to its own prompt; the console's tab
    // shown, to the console, wherever they stood in the window: «на Консоль
    // переключает только сам пользователь» (the owner's task 74,
    // 2026-12-03), «при переключении в Консоль возвращай ей фокус»
    // (2026-12-04); from its prompt or its page alone till then. A dialog
    // over the window keeps its own ([_underADialog]).
    final wasFull = old.session != null && old.place.full;
    final full = widget.session != null && widget.place.full;
    final wasPicking = _picking(old);
    final picking = _picking(widget);
    if (full && (!wasFull || old.session?.id != widget.session?.id)) {
      final itself =
          !wasFull &&
          !widget.turned &&
          widget.tabsKey != null &&
          old.tabsKey == widget.tabsKey &&
          !(_console()?.hasFocus ?? false) &&
          FocusManager.instance.primaryFocus is! FocusScopeNode;
      if (itself) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.place.full && !_underADialog()) {
          _keysToPrompt();
        }
      });
    } else if (wasFull && !full && old.session?.id == widget.session?.id) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_underADialog()) _console()?.requestFocus();
      });
    } else if (full &&
        picking &&
        (!wasPicking ||
            old.session?.picker?.id != widget.session?.picker?.id) &&
        (_prompt.hasFocus || _offersKeys.hasFocus)) {
      // The picker come on the page hides the prompt: its keys to the card.
      // So from the offers under it, which it folds («П-Б»), opened under
      // the picker before it too («Ч-А»): requirement 21 (the review of
      // task 219, round 1, finding 1).
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.place.full) _keysToPrompt();
      });
    } else if (full &&
        wasPicking &&
        !picking &&
        (_childArea.hasPrimaryFocus ||
            _drawerArea.hasFocus && PickerCard.holdsKeys())) {
      // Gone, the card gives the keys back to the prompt come back.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.place.full) _keysToPrompt();
      });
    } else if (full && widget.ending == null && _endKeys.hasFocus) {
      // So does the question answered or gone.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.place.full) _keysToPrompt();
      });
    }
  }

  @override
  void dispose() {
    sentPrompts.removeListener(_sentChanged);
    if (widget.keys?._give == _give) widget.keys?._give = null;
    _prompt.dispose();
    _offersKeys.dispose();
    _endKeys.dispose();
    _drawerArea.dispose();
    _childArea.dispose();
    _findAsked.dispose();
    _shownAsked.dispose();
    _chosen.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    final full = session != null && widget.place.full;
    final brightness = Theme.of(context).brightness;
    final words = AppLocalizations.of(context)!;
    return Actions(
      // Always there, its map empty with no session: the console keeps its
      // place in the tree.
      actions: {
        if (session != null) ...{
          FindInHistoryIntent: CallbackAction<FindInHistoryIntent>(
            onInvoke: (_) => _find(),
          ),
          MenuFindStepIntent: _FindStep(_chosen),
        },
      },
      child: Focus(
        focusNode: _childArea,
        // Escape come up from what holds the keys here, the prompt or the
        // picker's card, closes a menu open over the page first: the page
        // takes none (the fourth review of task 86, finding 1). With none
        // open, it takes back everything the window holds that was sent
        // from the Conversation (the owner's task 258); with none held, from
        // the card it takes the picker's question back from the session
        // (the owner's task 209); else the key goes on its way.
        onKeyEvent: (_, event) =>
            _chosen.dismissOn(event) ??
            _undoHeld(event) ??
            _toEnding(event) ??
            _declinePicker(event),
        // The frame round the agent places the page, its filters and its
        // prompt ([HistorySlot]).
        child: HistorySlot(
          full: full,
          chosen: _chosen,
          show: _show,
          held: session == null ? null : widget.heldTasks,
          // Hidden, not gone, while the picker's card stands on the page:
          // what is written waits in it, and the ways pressed meanwhile,
          // sent or not.
          // «не показывай промпт во время показа пикера» (the owner,
          // 2026-12-04): Claude Code takes no paste while its picker is up,
          // and a prompt sent then came back unsent.
          prompt: full
              ? Visibility(
                  visible: !_picking(widget),
                  maintainState: true,
                  child: ConversationPrompt(
                    key: const ValueKey('conversation-prompt-place'),
                    session: session,
                    focusNode: _prompt,
                    chosen: _chosen,
                    holds: _picking(widget),
                    drafts: widget.promptDrafts,
                    typing: _typing,
                    // A press on the offers under it moves the keys to
                    // them, not nowhere (task 219).
                    keeps: (press) =>
                        _onPage(press) ||
                        _onHeader(press) ||
                        _onOffers(press) ||
                        _pressOn(_endArea, press) ||
                        _onMenu(press),
                    colours: _colours(context),
                    question: widget.question,
                  ),
                )
              : null,
          offers: full ? _offers(context) : null,
          // As quiet as the filters' line: «у сводки цвет нижней черты
          // сделай, как сейчас линия фильтров» (the owner, 2026-11-28); in
          // History's line's colour from «разделитель между сводкой
          // и беседой цвета беседы» (2026-11-27), the tasks' before. The
          // ground of the filter chosen, which hangs from it over the page
          // ([_filters]): on the header's ground, the summary's.
          rule: DrawerChoice.lineOf(_colours(context), panelGround(brightness)),
          // The console's, either page's: «фон у истории сделай таким же,
          // как у консоли» (the owner, 2026-11-26).
          ground: consoleTheme(brightness).background,
          page: !full ? null : _withEnding(_page(context, session)),
          header: _header,
          // In the window's language, as the page's under the error: sent
          // to the session as the owner's own words.
          windowWays:
              session == null || full || _entriesOf != _conversationOf(session)
              ? null
              : _windowWays(
                  session,
                  words.conversationFailureGoOn,
                  words.conversationFailureAgain,
                ),
          child: widget.child,
        ),
      ),
    );
  }

  /// [page] with «End the session?» under it, in sight whatever the page's
  /// scroll, and no higher than a picker of the session's
  /// (`ConversationView`).
  Widget _withEnding(Widget page) => LayoutBuilder(
    builder: (context, place) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(child: page),
        if (widget.ending case final ask?)
          ConstrainedBox(
            key: _endArea,
            constraints: BoxConstraints(maxHeight: place.maxHeight * 0.7),
            child: SingleChildScrollView(
              physics: const ClampingScrollPhysics(),
              child: SessionEndCard(
                ask: ask,
                focusNode: _endKeys,
                onLeave: (typed) {
                  _keysToPrompt();
                  if (typed != null) _typing.type(typed);
                },
              ),
            ),
          ),
      ],
    ),
  );

  /// ↑ in History's own prompt, empty: the keys go to «End the session?» over
  /// it. Null where there is nothing for them there.
  KeyEventResult? _toEnding(KeyEvent event) {
    final session = widget.session;
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.arrowUp ||
        widget.ending == null ||
        session == null ||
        !_prompt.hasPrimaryFocus ||
        !(conversationPromptDrafts[promptDraftKey(session)]?.isEmpty ?? true)) {
      return null;
    }
    _endKeys.requestFocus();
    return KeyEventResult.handled;
  }

  /// The offers under History's own prompt ([HistorySlot.offers]): folded
  /// while the picker's card stands over them, whatever the session kept
  /// («П-Б»), till a press on their line opens them under this picker
  /// («Ч-А»). Escape in them folds them, open, and gives the keys back to
  /// the prompt, or to the card while it stands.
  Widget? _offers(BuildContext context) {
    final offers = widget.offers;
    final onPlace = widget.onOffersPlace;
    if (offers == null || onPlace == null) return null;
    final picker = widget.session?.picker?.id;
    return ValueListenableBuilder(
      valueListenable: PickerCard.hidden,
      builder: (context, hidden, _) => ConversationOffers(
        ruled: _picking(widget) && picker != null && hidden == picker,
        key: _offersArea,
        offers: offers,
        heldFor: widget.session?.id,
        links: widget.links,
        place: widget.offersPlace,
        onPlace: onPlace,
        folded: _picking(widget) && _offersUnder != picker,
        onUnfold: () {
          setState(() => _offersUnder = picker);
          final place = widget.offersPlace;
          if (!place.open) {
            onPlace(place.opened);
          }
        },
        focusNode: _offersKeys,
        onKeysBack: _keysToPrompt,
      ),
    );
  }

  /// Whether the page's find bar had the keys as the pointer went down on
  /// the page.
  var _barHadKeys = false;

  /// The page under the summary, all it is given ([HistorySlot.page]).
  Widget _page(BuildContext context, AgentSession session) {
    return KeyedSubtree(
      key: const Key('history-drawer'),
      child: Focus(
        focusNode: _drawerArea,
        // The page takes no keys ([ConversationView.chosen]) but its
        // find bar's.
        child: Listener(
          key: _pageArea,
          behavior: HitTestBehavior.translucent,
          // Read before the press lets the find bar's keys go.
          onPointerDown: (_) => _barHadKeys = _drawerArea.hasFocus,
          // A Command-click opens a link: the keys go with what it opens.
          // From the find bar, which a press on the page lets go, they went
          // nowhere till it opened something, and Escape and Command-C did
          // nothing over the menu of files it found (beside the fourth
          // review of task 86): back to the prompt where none took them.
          onPointerUp: (_) {
            if (!primaryHeld()) {
              _keysBack();
            } else if (_barHadKeys) {
              _keysBack(lost: true);
            }
          },
          child: ConversationView(
            // Another filter is another page, opened where its
            // place says: at its end, or at the entry pressed.
            key: ValueKey((session.id, widget.place.filter)),
            filter: widget.place.filter,
            onWhole: (start) {
              act(const Act(OwnerAction.conversationView, what: ActOf.entry));
              _filter(HistoryFilter.all, at: start);
            },
            onConsole: widget.onConsole,
            onOpenFile: widget.onOpenFile,
            onAnswerPermission: widget.onAnswerPermission,
            lit: _opened,
            findAsked: _findAsked,
            shownAsked: _shownAsked,
            chosen: _chosen,
            ground: consoleTheme(Theme.of(context).brightness).background,
            edge: _colours(context).line,
            colours: _colours(context),
            tasks: _tasksColours(context),
            session: session,
            read: widget.read,
            links: widget.links,
            place: widget.conversationPlace,
            onPlace: widget.onConversationPlace,
            trackerTasks: widget.trackerTasks,
            heldTasks: widget.heldTasks,
            onAnswerPicker: widget.onAnswerPicker,
            onDeclinePicker: widget.onDeclinePicker,
            onAnswerCodex: widget.onAnswerCodex,
            onCodexAnswersBack: widget.onCodexAnswersBack,
            onKeysToPrompt: _keysToPrompt,
            pickerDrafts: widget.pickerDrafts,
            pickerKeys: _pickerKeys,
            // On the page, a press on them one on the page: History's own
            // prompt keeps its keys ([_onPage]). In the header they took
            // them, «сейчас после переключения вкладок уходит фокус из
            // поля промпта. не надо так» (the owner's task 225,
            // 2026-12-08).
            tabs: _filters(context),
          ),
        ),
      ),
    );
  }

  /// Whether [press] fell on the page, as the window's tap regions tell it:
  /// there History's own prompt keeps its keys ([ConversationPrompt.keeps]).
  /// A mouse's press outside a text field lets them go, and they came back
  /// only at the next frame ([_keysBack]): Command-C pressed before it
  /// copied nothing, «в Беседе почему-то не срабатывает первый Cmd-C, второй
  /// срабатывает» (the owner's task 124, 2026-12-05).
  ///
  /// By where it fell, not by the pointer the page heard: a tap from
  /// accessibility comes to the regions alone, with no pointer at all, and
  /// took the keys from the prompt (the second review of task 124).
  bool _onPage(PointerDownEvent press) => _pressOn(_pageArea, press);

  /// Whether [press] fell on the header, the summary over the page: it
  /// takes no keys, the frame round the console copies its words with
  /// Command-C in the prompt (`WordsSelection`). A press on it let the
  /// prompt's keys go, and Command-C found them nowhere: «могу выделить
  /// текст в шапке Беседы, но он не копируется со Cmd-C» (the owner's task
  /// 381, 2026-12-16).
  bool _onHeader(PointerDownEvent press) => _pressOn(_headerArea, press);

  /// The summary as History's header ([HistorySlot.header]): a press on it
  /// leaves History's own prompt its keys ([_onHeader]), and its release
  /// brings them back from wherever they went, as one on the page does
  /// ([_keysBack]). With Command down a link may open what takes them: back
  /// only from nowhere then.
  Widget _header(Widget summary) => Listener(
    key: _headerArea,
    behavior: HitTestBehavior.translucent,
    onPointerUp: (_) => _keysBack(lost: primaryHeld()),
    child: summary,
  );

  /// Whether [press] fell on the offers under the prompt: they take the
  /// keys from it with the press, and the prompt letting them go after
  /// that left them nowhere (task 219).
  bool _onOffers(PointerDownEvent press) => _pressOn(_offersArea, press);

  /// Whether [press] fell on a menu: the page's own, of its right button,
  /// stands in the overlay and not on the page. An item takes the keys as
  /// the mouse moves over it, and gives them back; pressed where the menu
  /// came up, with no move, it took none, and the press let the prompt's go
  /// for good (task 491). Where the keys were to go, the press that opened
  /// the menu has said already.
  ///
  /// What a menu hangs from is in its tap region too, a whole page of links
  /// among them, but in the route, where no menu open is.
  bool _onMenu(PointerDownEvent press) {
    final route = ModalRoute.of(context)?.subtreeContext?.findRenderObject();
    if (route == null) return false;
    final result = HitTestResult();
    WidgetsBinding.instance.hitTestInView(result, press.position, press.viewId);
    return result.path.any(
          (entry) => switch (entry.target) {
            RenderTapRegion(groupId: MenuController()) => true,
            _ => false,
          },
        ) &&
        !result.path.any((entry) => entry.target == route);
  }

  /// Whether [press] fell on what [area] keys, as the window's tap regions
  /// tell it.
  static bool _pressOn(GlobalKey area, PointerDownEvent press) {
    final box = area.currentContext?.findRenderObject();
    if (box == null || !box.attached) return false;
    final result = HitTestResult();
    WidgetsBinding.instance.hitTestInView(result, press.position, press.viewId);
    return result.path.any((entry) => entry.target == box);
  }

  /// A press on the page gives the keys back to History's own prompt,
  /// unless its find bar took them: «нажатие на страницу Беседы возвращает
  /// их полю, а не консоли» (the design of the owner's task 74,
  /// 2026-12-03); to the console under it from «при нажатии на беседу
  /// возвращай фокус в консоль» (the owner, 2026-11-29) till then. The page
  /// takes none of its own ([ConversationView.chosen]), and the keys could
  /// stand anywhere else in the window, a file's tab, the summary over it.
  ///
  /// At the next frame, asked for here: a release changes nothing on the
  /// page, and the frame waited for the next key. Command-C pressed till
  /// then found the keys nowhere and copied nothing, the second one the
  /// keys it had brought back: «в Беседе почему-то не срабатывает первый
  /// Cmd-C, второй срабатывает» (the owner's task 124, 2026-12-05).
  ///
  /// Only where they stand nowhere when [lost]: what a Command-click opened
  /// keeps those it took.
  void _keysBack({bool lost = false}) {
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        if (!mounted || _drawerArea.hasFocus || !widget.place.full) return;
        final keys = FocusManager.instance.primaryFocus;
        if (lost && keys != null && keys is! FocusScopeNode) return;
        _keysToPrompt();
      })
      ..ensureVisualUpdate();
  }

  /// Whether [drawer]'s page shows the picker its session waits on, its
  /// card at the foot ([ConversationView.onAnswerPicker]): History's own
  /// prompt stands hidden under it. Not once the card is gone, its answers
  /// refused: neither card nor prompt would stand there.
  bool _picking(HistoryDrawer drawer) => switch (drawer.session?.picker) {
    final picker? =>
      drawer.onAnswerPicker != null && picker.id != _refusedPicker,
    null => false,
  };

  /// Escape in the Conversation shown: all its session was sent and has not
  /// got yet taken back, put where it was sent from ([takeBackSends]). Not
  /// on the console's tab: the console has its own Esc, and a send of a Conversation not shown goes at its time (task 258,
  /// requirements 4 and 7). Null where it takes none.
  KeyEventResult? _undoHeld(KeyEvent event) {
    final session = widget.session;
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.escape ||
        session == null ||
        !widget.place.full) {
      return null;
    }
    if (!takeBackSends(session.id)) return null;
    act(Act(OwnerAction.sendCancel, by: ActBy.key, session: session));
    return KeyEventResult.handled;
  }

  /// Escape from the picker's card, wherever on it the keys are: the
  /// question taken back from the session, as Esc in Claude Code's terminal
  /// takes it ([PickerKeys.decline]). Not from elsewhere in the drawer: the
  /// console under it has its own Esc for the session.
  KeyEventResult _declinePicker(KeyEvent event) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.escape ||
        !_picking(widget) ||
        !PickerCard.holdsKeys()) {
      return KeyEventResult.ignored;
    }
    return _pickerKeys.decline()
        ? KeyEventResult.handled
        : KeyEventResult.ignored;
  }

  /// The keys to History's own prompt, or, hidden under the picker's card,
  /// to the card: true where one took them.
  bool _keysToPrompt() {
    if (_picking(widget)) {
      if (!_pickerKeys.take()) _childArea.requestFocus();
      return true;
    }
    if (_prompt.context == null) return false;
    if (!_prompt.hasPrimaryFocus) _prompt.requestFocus();
    return true;
  }

  /// The keys back from under a file ([HistoryKeys.give]): to [had], or
  /// else to what has them in the drawer already, while what it is in is
  /// seen — the prompt or the page's find bar on History's tab, the console
  /// or the page under it on the console's; else to the prompt on History's
  /// tab, the console on the console's. Not to the console unseen under
  /// History, nor to a prompt gone with its tab.
  bool _give(FocusNode? had) {
    final full = widget.session != null && widget.place.full;
    bool seen(FocusNode? node) {
      if (node == null || !_childArea.descendants.contains(node)) {
        return false;
      }
      if (node.ancestors.contains(_drawerArea)) return true;
      if (node == _offersKeys || node.ancestors.contains(_offersKeys)) {
        return full;
      }
      if (node == _endKeys) return full;
      return node == _prompt ? full && !_picking(widget) : !full;
    }

    final now = FocusManager.instance.primaryFocus;
    final keys = seen(had)
        ? had
        : seen(now)
        ? now
        : full
        ? null
        : _console();
    if (keys == null) return full && _keysToPrompt();
    if (keys.context == null) return false;
    if (!keys.hasPrimaryFocus) keys.requestFocus();
    return true;
  }

  /// The console's keys under History: the first of the agent's, neither
  /// on the page nor History's own prompt.
  /// Whether a route stands over the window's, a dialog, its keys its own:
  /// ⌘Y from the menu bar switches the tab under it, and the keys stay.
  bool _underADialog() => !(ModalRoute.of(context)?.isCurrent ?? true);

  FocusNode? _console() => _childArea.traversalDescendants
      .where(
        (node) =>
            node != _prompt &&
            node != _offersKeys &&
            !node.ancestors.contains(_drawerArea) &&
            !node.ancestors.contains(_offersKeys),
      )
      .firstOrNull;

  /// Shows on the page the entry the summary names ([HistorySlot.show]):
  /// under «Всё» where the filter shown leaves it out.
  void _show(ConversationShow show) {
    if (widget.session == null || !widget.place.full) return;
    act(Act(OwnerAction.conversationView, what: show.kind));
    _shownAsked.value = show;
    final filter = widget.place.filter;
    _filter(filter.shows(show.kind) ? filter : HistoryFilter.all);
  }

  /// Shows the entries of [filter]: from the end of its page, or with the
  /// source offset [at] at its top.
  void _filter(HistoryFilter filter, {int? at}) {
    final place = widget.place;
    if (filter == place.filter) return;
    widget.onConversationPlace?.call(at);
    if (at != null) {
      setState(() => _opened = at);
      WidgetsBinding.instance.addPostFrameCallback((_) => _opened = null);
    }
    widget.onPlace(place.copyWith(filter: filter));
  }

  /// History's filters, hanging from the line under its header over the
  /// page's text ([ConversationView.tabs]), on the header's ground, the
  /// line's: «переверни вкладки верх ногами, что бы они были направлены
  /// в беседу» (the owner's task 225, 2026-12-08). They stood on a line as
  /// the terminal's handle does from «переверни кнопки фильтров, нижнюю
  /// линию убери» (2026-11-28), there in a row of their own at the foot of
  /// the header from «вкладки Фильтров перенеси в шапку отдельной строкой»
  /// (2026-12-04) till «и убери освободившуюся строку в шапке Беседы»
  /// (task 225).
  Widget _filters(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final ground = panelGround(Theme.of(context).brightness);
    final menu = _menu(context, words);
    return DrawerChoice(
      key: const Key('history-filters'),
      name: 'history-filter',
      colours: _colours(context),
      choices: [
        for (final filter in HistoryFilter.values)
          (key: filter.name, label: _filterLabel(words, filter)),
      ],
      chosen: widget.place.filter.name,
      ground: ground,
      menu: menu,
      onChoose: (key) {
        final filter = HistoryFilter.fromName(key);
        act(Act(OwnerAction.conversationView, what: ActOf.filter, to: filter));
        _filter(filter);
      },
    );
  }

  /// History's menu ([historyMenu]), on its filters.
  DrawerMenuBuilder _menu(BuildContext context, AppLocalizations words) =>
      historyMenu(context, filter: widget.place.filter, onFilter: _filter);

  /// History's colours, the palette's orange ([historyPaint]): «у Истории
  /// сделай цвета из палитры» (the owner, 2026-11-13); the owner's choice
  /// from its menu till «закрепи цвета Беседы и Задач и убери настройки из
  /// меню» (task 74, 2026-12-04), and from its tab's again since «цвет таба
  /// влияет на обе разделительные полосы (над шапкой и под шапкой), на цвет
  /// табов фильтров» (task 115, 2026-12-05): its filters and the line under
  /// them wear it, the owner's prompts keep the orange.
  DrawerLineColours _colours(BuildContext context) => drawerLineColours(
    Theme.of(context).brightness,
    drawerPaint(context, DrawerKind.historyTab, byDefault: historyPaint),
  );

  /// The colours of History's tasks and steps, the palette's green
  /// ([tasksPaint]), fixed as History's own.
  DrawerLineColours _tasksColours(BuildContext context) =>
      drawerLineColours(Theme.of(context).brightness, tasksPaint);

  /// Command-F in the console: History's tab shown with all the entries,
  /// and its page's find bar. Shown, it finds in the page it shows, its
  /// filter kept: «поиск как в Истории» (2026-11-21). The owner's word of
  /// 2026-11-19: «сделай перехват Cmd-F в консоли - открывай историю, если
  /// она закрыта, в фильтре "Всё" и ищи там».
  void _find() {
    _findAsked.value = true;
    final place = widget.place;
    if (place.full) return;
    if (place.filter != HistoryFilter.all) {
      widget.onConversationPlace?.call(null);
    }
    widget.onPlace(place.copyWith(full: true, filter: HistoryFilter.all));
  }
}

/// History's menu, on its tab over the centre and on its filters: the
/// filters, [filter] ticked, and the keeping of the conversations. Its
/// heights and what ⌘Y turned it between, there from «надо придумать как
/// через саму ручку беседы разворачивать до полной, сворачивать до
/// половины или сводки» (the owner, 2026-11-28), gave way to the handle's
/// buttons. On the tab from «правая кнопка на табе Беседы должна вызывать
/// контекстное меню Беседы» (the owner's task 74, 2026-12-03). The colours
/// of its line and of its tasks, and the session's among them, under the
/// keeping till «закрепи цвета Беседы и Задач и убери настройки из меню»
/// (2026-12-04); it was there only where they could be chosen. Its tab's
/// colour at its foot since «по правой кнопке на табе дай меню, где можно
/// будет поменять цвет таба» (task 115, 2026-12-05), where the window lets
/// it be chosen ([DrawerColoursScope]).
DrawerMenuBuilder historyMenu(
  BuildContext context, {
  required HistoryFilter filter,
  required ValueChanged<HistoryFilter> onFilter,
}) {
  final words = AppLocalizations.of(context)!;
  return (context, close) {
    final theme = Theme.of(context);
    Widget item(DrawerAction action) =>
        drawerActionItem(context, 'history', action);
    return [
      // The filters of its page, here too, the one chosen ticked; a press
      // on one shows History's tab on it.
      for (final each in HistoryFilter.values)
        item((
          key: 'filter-${each.name}',
          label: _filterLabel(words, each),
          shortcut: null,
          on: filter == each,
          onPressed: acted(
            Act(
              OwnerAction.conversationView,
              place: ActOf.menu,
              what: ActOf.filter,
              to: each,
            ),
            () => onFilter(each),
          ),
        )),
      if (drawerMenu(
            context,
            DrawerKind.historyTab,
            byDefault: historyPaint,
            close: close,
          )
          case final colours?) ...[
        panelMenuDivider(theme),
        ...colours,
      ],
    ];
  };
}

/// Each filter's word.
String _filterLabel(AppLocalizations words, HistoryFilter filter) =>
    switch (filter) {
      HistoryFilter.all => words.historyFilterAll,
      HistoryFilter.tasks => words.historyFilterTasks,
      HistoryFilter.prompts => words.historyFilterPrompts,
    };

/// «Find Next» and «Find Previous» with the keys in the console or in the
/// prompt: the next match in the page over them, the keys left where they
/// are. With its tab not shown, or nothing looked for in it, nothing (task
/// 514).
final class _FindStep extends Action<MenuFindStepIntent> {
  _FindStep(this.page);

  final MdGridChosen page;

  @override
  bool isEnabled(MenuFindStepIntent intent) => page.finds;

  @override
  void invoke(MenuFindStepIntent intent) =>
      page.findStep(forward: intent.forward);
}
