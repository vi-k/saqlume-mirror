import 'package:saqlume/launch/launch_controller.dart';

/// A launch memory a case can read back, and make refuse.
final class FakeLaunchStore implements LaunchStore {
  FakeLaunchStore([this.stored]);

  String? stored;
  final writes = <String>[];
  bool throws = false;

  @override
  Future<String?> read() async {
    if (throws) throw StateError('no memory');
    return stored;
  }

  @override
  Future<void> write(String memory) async {
    if (throws) throw StateError('no memory');
    writes.add(memory);
    stored = memory;
  }
}
