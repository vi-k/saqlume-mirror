import 'protocol_codec.dart';

/// One thing the helper asks the window to do on an agent's behalf.
///
/// Some of what an agent asks for only the window can do — draw itself into a
/// file, say which build it runs, start a command as the owner's application —
/// so the helper sends it as an `app_call` event and waits for the window to
/// answer with the `app_call_done` route.
final class AppCall {
  const AppCall({
    required this.callId,
    required this.name,
    required this.arguments,
    this.expiresAt,
  });

  /// Reads the payload of an `app_call` event. A payload that is not a named
  /// call with object arguments is a [FormatException]: there is nothing to
  /// answer and no id to answer it by.
  factory AppCall.fromJson(Map<String, Object?> payload) {
    final callId = payload['call_id'];
    final name = payload['name'];
    final arguments = payload['arguments'];
    if (callId is! String || callId.isEmpty) {
      throw const FormatException('An app call names no call_id.');
    }
    if (name is! String || name.isEmpty) {
      throw const FormatException('An app call names no call.');
    }
    if (arguments is! Map) {
      throw const FormatException(
        'The arguments of an app call are an object.',
      );
    }
    final expiry = switch (payload['expires_at']) {
      null => null,
      final num moment => moment,
      _ => throw const FormatException('An app call expires at a number.'),
    };
    return AppCall(
      callId: callId,
      name: name,
      arguments: objectMap(arguments),
      expiresAt: expiry == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(expiry.toInt(), isUtc: true),
    );
  }

  final String callId;

  /// `capture`, `describe_app`, `run`, `describe_run`, `stop_run`,
  /// `privacy_prompt` or `privacy_prompt_done`.
  final String name;
  final Map<String, Object?> arguments;

  /// When the agent stops waiting. A helper that predates the field sends none,
  /// which is «cannot tell» and not «never»: such a call is still answered.
  final DateTime? expiresAt;
}
