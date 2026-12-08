/// What the panel knows about the Telegram channel.
///
/// Two facts, and deliberately nothing more: the token and the chat id stay in
/// the helper's keychain and never travel. They are a sibling of the settings
/// rather than part of them, because settings are what the owner sets and go
/// back to the helper whole on every change.
class TelegramChannelState {
  const TelegramChannelState({
    this.hasToken = false,
    this.chatLinked = false,
    this.bindPending = false,
  });

  final bool hasToken;
  final bool chatLinked;

  /// Whether a bind code the panel handed out is still waiting to be used. The
  /// panel cannot tell for itself: a bind is answered in Telegram, and
  /// relinking an already linked chat changes nothing else it could watch.
  final bool bindPending;

  /// An absent key reads as an unconfigured channel rather than as a refusal:
  /// the protocol adds fields without changing its version, and a panel meeting
  /// a helper from before this field should not fail to draw.
  factory TelegramChannelState.fromJson(Map<String, Object?> json) =>
      TelegramChannelState(
        hasToken: _flag(json, 'has_token'),
        chatLinked: _flag(json, 'chat_linked'),
        bindPending: _flag(json, 'bind_pending'),
      );

  static bool _flag(Map<String, Object?> json, String key) {
    final value = json[key];
    return value is bool ? value : false;
  }

  @override
  bool operator ==(Object other) =>
      other is TelegramChannelState &&
      other.hasToken == hasToken &&
      other.chatLinked == chatLinked &&
      other.bindPending == bindPending;

  @override
  int get hashCode => Object.hash(hasToken, chatLinked, bindPending);
}
