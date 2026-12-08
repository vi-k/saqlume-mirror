import 'package:saqlume/console/bottom_memory.dart';

/// The bottom terminals' memory a case can read back.
final class FakeBottomStore implements BottomStore {
  FakeBottomStore([this.stored]);

  String? stored;
  final writes = <String>[];

  @override
  Future<String?> read() async => stored;

  @override
  Future<void> write(String memory) async {
    writes.add(memory);
    stored = memory;
  }
}
