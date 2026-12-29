import '../ipc/protocol_codec.dart';
import 'project_queue.dart';

/// A queue saqlume does not keep but shows (task 604): the owner allowed it by
/// a press, and [command] is a line for the shell that prints its state. See
/// `docs/architecture.md`, «Внешние очереди».
final class OutsideQueue {
  const OutsideQueue({
    required this.name,
    required this.command,
    required this.allowed,
  });

  final String name;
  final String command;
  final QueueAllowed allowed;

  /// Null for one this build cannot read: the rest stand.
  static OutsideQueue? tryFromJson(Object? json) {
    try {
      final map = objectMap(json);
      return OutsideQueue(
        name: requiredString(map, 'name'),
        command: requiredString(map, 'command'),
        allowed: QueueAllowed.fromJson(requiredObject(map, 'allowed')),
      );
    } on FormatException {
      return null;
    }
  }

  @override
  bool operator ==(Object other) =>
      other is OutsideQueue &&
      other.name == name &&
      other.command == command &&
      other.allowed == allowed;

  @override
  int get hashCode => Object.hash(name, command, allowed);
}
