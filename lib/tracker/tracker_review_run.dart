import '../core/model/agent_session.dart' show AgentVendor;

// The review the app runs of a task (task 390): its reviewer's and its
// judge's programs, which the helper starts, and what stands in their way.
// The helper sends it with the task's item, `review_run`, as the task's
// header keeps it. See `docs/records/2026-12-17-app-runs-review-design.md`,
// «Что видит владелец».

/// Where the review stands.
enum TrackerReviewPhase {
  /// The reviewer's program goes.
  reviewer,

  /// The judge's.
  judge,

  /// Nobody is left to start: by itself at [TrackerReviewRun.until], or at
  /// the owner's word with none.
  waiting,

  /// The owner stopped it.
  stopped,

  /// The result is written into the feed.
  judged;

  static TrackerReviewPhase? fromWire(Object? value) => switch (value) {
    'reviewer' => reviewer,
    'judge' => judge,
    'waiting' => waiting,
    'stopped' => stopped,
    'judged' => judged,
    _ => null,
  };
}

/// Why an agent does not do this step.
enum TrackerReviewOutWhy {
  notInstalled,
  limit,
  login,
  silent,
  crashed,
  badReport;

  static TrackerReviewOutWhy? fromWire(Object? value) => switch (value) {
    'not_installed' => notInstalled,
    'limit' => limit,
    'login' => login,
    'silent' => silent,
    'crashed' => crashed,
    'bad_report' => badReport,
    _ => null,
  };
}

/// An agent of a review: its vendor, and its model and effort when named.
final class TrackerReviewAgent {
  const TrackerReviewAgent(this.vendor, {this.model, this.effort});

  /// None for an object this build cannot read.
  static TrackerReviewAgent? tryFromJson(Object? json) {
    if (json is! Map<String, Object?>) return null;
    final vendor = switch (json['vendor']) {
      'codex' => AgentVendor.codex,
      'claude' => AgentVendor.claude,
      _ => null,
    };
    if (vendor == null) return null;
    return TrackerReviewAgent(
      vendor,
      model: _text(json['model']),
      effort: _text(json['effort']),
    );
  }

  final AgentVendor vendor;
  final String? model;
  final String? effort;
}

/// An agent out of this step, why, and till when for a spent limit.
typedef TrackerReviewOut = ({
  TrackerReviewAgent agent,
  TrackerReviewOutWhy why,
  DateTime? until,
});

/// The review the app runs of a task, as its header keeps it.
final class TrackerReviewRun {
  const TrackerReviewRun({
    required this.id,
    required this.phase,
    required this.judging,
    required this.stage,
    required this.since,
    this.agent,
    this.reviewer,
    this.found,
    this.until,
    this.unheard = false,
    this.out = const [],
  });

  /// None for none, and for one this build cannot read.
  static TrackerReviewRun? tryFromJson(Object? json) {
    if (json is! Map<String, Object?>) return null;
    final id = _text(json['id']);
    final phase = TrackerReviewPhase.fromWire(json['phase']);
    final stage = _text(json['stage']);
    final since = _moment(json['since']);
    if (id == null || phase == null || stage == null || since == null) {
      return null;
    }
    return TrackerReviewRun(
      id: id,
      phase: phase,
      judging: json['step'] == 'judge',
      stage: stage,
      since: since,
      agent: TrackerReviewAgent.tryFromJson(json['agent']),
      reviewer: TrackerReviewAgent.tryFromJson(json['reviewer']),
      found: switch (json['found']) {
        final num found when found >= 0 => found.toInt(),
        _ => null,
      },
      until: _moment(json['until']),
      unheard: json['unheard'] == true,
      out: List.unmodifiable(<TrackerReviewOut>[
        for (final out in switch (json['out']) {
          final List<Object?> list => list,
          _ => const <Object?>[],
        })
          if (out case final Map<String, Object?> out)
            if ((
                  TrackerReviewAgent.tryFromJson(out['agent']),
                  TrackerReviewOutWhy.fromWire(out['why']),
                )
                case (final agent?, final why?))
              (agent: agent, why: why, until: _moment(out['until'])),
      ]),
    );
  }

  /// Its folder's name among the helper's runs, and its log's.
  final String id;
  final TrackerReviewPhase phase;

  /// Whether the step is the judge's: what a wait or a stop holds up.
  final bool judging;

  /// The stage the review is of.
  final String stage;

  /// When the phase began.
  final DateTime since;

  /// Who goes; none in a phase where nobody does.
  final TrackerReviewAgent? agent;

  /// Who reviewed, once the report lies in the task.
  final TrackerReviewAgent? reviewer;

  /// How many findings the reviewer's report lists, once it lies in the
  /// task.
  final int? found;

  /// When a waiting review starts by itself; none for only at the owner's
  /// word.
  final DateTime? until;

  /// The words about it do not reach the session, whose turn is over: a
  /// draft in its console, a terminal the window does not type into.
  final bool unheard;

  /// Who does not do this step, and why.
  final List<TrackerReviewOut> out;

  /// Whether a program goes.
  bool get goes =>
      phase == TrackerReviewPhase.reviewer || phase == TrackerReviewPhase.judge;

  /// Whether it waits with nobody to start it but the owner: what the
  /// window tells them of out loud.
  bool get stuck => phase == TrackerReviewPhase.waiting && until == null;

  /// Whether its result is there and the session does not know: the owner is
  /// called to it (task 632).
  bool get undelivered => phase == TrackerReviewPhase.judged && unheard;
}

String? _text(Object? value) => switch (value) {
  final String text when text.isNotEmpty => text,
  _ => null,
};

DateTime? _moment(Object? value) => switch (_text(value)) {
  final String text => DateTime.tryParse(text),
  null => null,
};
