import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// What «Copy» puts on the clipboard from the [SelectionArea] around
/// [within], with everything in it chosen.
Future<String> copiedWhole(WidgetTester tester, Finder within) async {
  // The words register with the area after the frame that draws them, and
  // the area within it a frame later.
  await tester.pump();
  _area(tester, within).selectAll();
  await tester.pump();
  return _copied(tester, within);
}

/// What «Copy» puts on the clipboard from the [SelectionArea] around
/// [within] after the mouse was dragged over its words [from] one point
/// [to] another.
Future<String> copiedByDrag(
  WidgetTester tester,
  Finder within, {
  required Offset from,
  required Offset to,
}) async {
  final mouse = await tester.startGesture(from, kind: PointerDeviceKind.mouse);
  await tester.pump();
  await mouse.moveTo(Offset.lerp(from, to, 0.5)!);
  await tester.pump();
  await mouse.moveTo(to);
  await tester.pump();
  await mouse.up();
  await tester.pump();
  await mouse.removePointer();
  return _copied(tester, within);
}

SelectableRegionState _area(WidgetTester tester, Finder within) => tester
    .state<SelectionAreaState>(
      find.ancestor(of: within, matching: find.byType(SelectionArea)).first,
    )
    .selectableRegion;

Future<String> _copied(WidgetTester tester, Finder within) async {
  final messenger = tester.binding.defaultBinaryMessenger;
  String? copied;
  messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'Clipboard.setData') {
      copied = (call.arguments as Map)['text'] as String;
    }
    return null;
  });
  Actions.invoke(tester.element(within.first), CopySelectionTextIntent.copy);
  await tester.pump();
  messenger.setMockMethodCallHandler(SystemChannels.platform, null);
  return copied ?? '';
}
