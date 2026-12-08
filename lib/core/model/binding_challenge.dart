import '../ipc/protocol_codec.dart';

/// The code the owner sends to the Telegram bot to bind it to this machine.
class BindingChallenge {
  const BindingChallenge({required this.displayCode, required this.expiresAt});

  final String displayCode;
  final DateTime expiresAt;

  factory BindingChallenge.fromJson(Map<String, Object?> json) =>
      BindingChallenge(
        displayCode: requiredString(json, 'display_code'),
        expiresAt: requiredDateTime(json, 'expires_at'),
      );
}
