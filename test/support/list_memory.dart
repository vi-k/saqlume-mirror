import 'package:saqlume/window/window_controller.dart';

/// A memory a case can read back, and make refuse.
final class ListMemory implements WindowMemory {
  ListMemory([this.stored]);

  String? stored;
  final List<String> writes = [];
  bool refuses = false;

  @override
  Future<String?> read() async {
    if (refuses) throw StateError('no memory');
    return stored;
  }

  @override
  Future<void> write(String layout) async {
    if (refuses) throw StateError('no memory');
    writes.add(layout);
    stored = layout;
  }
}
