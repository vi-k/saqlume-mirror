import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../core/model/agent_session.dart';
import '../l10n/app_localizations.dart';
import '../marks/mark_place.dart';
import '../marks/marked_picture.dart';
import '../marks/marked_words.dart';
import 'chosen_ways.dart';
import 'conversation_prompt.dart';
import 'held_sends.dart';
import 'prompt_drafts.dart';
import 'prompt_pictures.dart';
import 'sent_prompts.dart' show isCommand;
import 'ways_blocked.dart';

/// The prompt of a session's Conversation as the place remarks go to from a
/// picture or a page opened in its tabs (task 647): its draft, whether the
/// field is there or not. Under the console's tab there is none, and the
/// Conversation opened after shows what was put in.
final class PromptMarkPlace extends ChangeNotifier implements MarkPlace {
  /// The prompt of [session], its drafts kept in [drafts].
  PromptMarkPlace(this.session, PromptDrafts drafts)
    : _disk = drafts,
      key = conversationPromptDrafts.keyNow(promptDraftKey(session)) {
    conversationPromptDrafts.listen(key, _heard);
    chosenWays.addListener(_ring);
    heldSends.addListener(_ring);
  }

  final AgentSession session;
  final PromptDrafts _disk;

  /// What the draft goes by: another, once the conversation is named, is
  /// another place.
  final String key;

  var _gone = false;
  var _ringing = false;

  void _heard(Object? by) => _ring();

  /// Rings at once, or after the frame where a field being built changed the
  /// draft.
  void _ring() {
    if (_gone || _ringing) return;
    if (SchedulerBinding.instance.schedulerPhase !=
        SchedulerPhase.persistentCallbacks) {
      notifyListeners();
      return;
    }
    _ringing = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _ringing = false;
      _ring();
    }, debugLabel: 'PromptMarkPlace.ring');
  }

  @override
  void dispose() {
    _gone = true;
    conversationPromptDrafts.unlisten(key, _heard);
    chosenWays.removeListener(_ring);
    heldSends.removeListener(_ring);
    super.dispose();
  }

  PromptDraft? get _draft => conversationPromptDrafts.find(key, disk: _disk);

  MarkedDrafts<String> get _marks =>
      promptMarksIn(conversationPromptDrafts, _disk, most: promptMostPictures);

  @override
  String label(AppLocalizations words) => words.markToPrompt;

  @override
  List<MarkedPicture> get marked {
    final draft = _draft;
    return [
      for (final picture in draft?.marked ?? const <MarkedPicture>[])
        picture.withMarks(picture.living(draft!.text)),
    ];
  }

  /// Not into a command, as a quote: nor while one is on its way to the
  /// agent, which may come back over the remark.
  @override
  MarkRefusal? refusal({String? source}) {
    if (isCommand(_draft?.text ?? '') ||
        waysBlocked(session.id) == WaysBlocked.all) {
      return MarkRefusal.command;
    }
    return _marks.isFull(key, source: source) ? MarkRefusal.pictures : null;
  }

  @override
  Future<MarkRefusal?> add(MarkRemark remark, AppLocalizations words) {
    final source = remark.page ? null : remark.source;
    return _marks.add(
      key,
      remark,
      markLineWords(words),
      refusal: () => refusal(source: source),
    );
  }
}
