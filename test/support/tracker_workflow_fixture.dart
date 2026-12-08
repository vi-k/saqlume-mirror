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
