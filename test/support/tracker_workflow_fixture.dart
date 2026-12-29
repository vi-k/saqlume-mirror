import 'dart:convert';
import 'dart:io';

import 'fake_helper.dart';

/// The shapes of `tracker_workflow` the helper takes: each line of
/// `protocol/fixtures/requests/tracker_workflow.jsonl`, which the helper's
/// own decoder reads in `TrackerRouteTests.testTheWorkflowFixtureReads`,
/// as its keys, action and scope (the project's value aside).
Set<String> trackerWorkflowShapes() => {
  for (final line in File(
    'protocol/fixtures/requests/tracker_workflow.jsonl',
  ).readAsLinesSync())
    if (line.trim().isNotEmpty)
      trackerWorkflowShape(
        (jsonDecode(line) as Map<String, Object?>)['payload']!
            as Map<String, Object?>,
      ),
};

/// A payload's keys, action and scope, the project's value aside.
String trackerWorkflowShape(Map<String, Object?> payload) => [
  ...(payload.keys.toList()..sort()),
  payload['action'],
  payload['scope'],
].join(' ');

/// Makes [helper] refuse a `tracker_workflow` request whose shape is none
/// of the fixture's, `invalid_request`, as the helper's strict decoding
/// does: what the window sends is checked against what the helper reads.
void refuseWorkflowShapesTheHelperRefuses(FakeHelper helper) {
  final shapes = trackerWorkflowShapes();
  helper.refuseIf(
    'tracker_workflow',
    (payload) => !shapes.contains(trackerWorkflowShape(payload)),
    code: 'invalid_request',
    message: 'The request payload is not valid.',
  );
}

/// One type of a project as the helper's `workflowSummary` lists it under
/// `types` (task 424): its [key], [name], [sign], own picture ([icon]),
/// [colour], the level of its top file ([origin]: `project`, `user` or
/// `standard`, null when no file gives it), what its top file lies over
/// ([base]), the look it would take
/// without the tags of its file ([inherited]: its `sign`, `icon` and
/// `colour`), the tags of these its file names itself ([own]: none from
/// a helper of before), whether it is [offered] and why it does not apply
/// ([problem]), and its cycle by the
/// keys of its [stages], each named by its key, the last a gate; none for
/// a type that does not apply. Its [fields] as the summary declares them
/// (task 425): none from a helper of before. Whether the project's list
/// names it ([listed]), the project's own [file] of it and what is wrong
/// with that ([fileProblem]), task 534: none from a helper of before.
Map<String, Object?> trackerTypeJson(
  String key, {
  String? name,
  String? sign,
  Map<String, Object?>? icon,
  String colour = 'grey',
  String? base,
  Map<String, Object?>? inherited,
  List<String>? own,
  bool offered = true,
  String? origin = 'project',
  String? problem,
  List<String>? stages = const ['build'],
  List<Map<String, Object?>>? fields,
  bool? listed,
  String? file,
  String? fileProblem,
}) => {
  'key': key,
  'name': name ?? key,
  'sign': sign,
  'icon': icon,
  'colour': colour,
  'origin': origin,
  'base': base,
  'inherited': inherited,
  'own': ?own,
  'offered': offered,
  'listed': ?listed,
  'file': ?file,
  'file_problem': ?fileProblem,
  'problem': problem,
  'cycle': switch (stages) {
    final stages? => [
      for (final (index, id) in stages.indexed)
        {'id': id, 'name': id, if (index == stages.length - 1) 'gate': true},
    ],
    null => null,
  },
  'fields': ?fields,
};

/// One field of a type as the summary declares it (task 425): its [key],
/// [name], [kind], [options] by key, each named by its key unless named in
/// [names], and whether it is [important] and [owner]'s.
Map<String, Object?> trackerFieldJson(
  String key,
  String kind, {
  String? name,
  List<String> options = const [],
  Map<String, String> names = const {},
  bool important = false,
  bool owner = false,
  String hint = '',
  Map<String, String> links = const {},
}) => {
  'key': key,
  'name': name ?? key,
  'kind': kind,
  if (links.isNotEmpty)
    'links': [
      for (final MapEntry(key: pattern, value: address) in links.entries)
        {'pattern': pattern, 'address': address},
    ],
  'options': [
    for (final option in options)
      {'key': option, 'name': names[option] ?? option},
  ],
  'important': important,
  'owner': owner,
  'hint': hint,
};
