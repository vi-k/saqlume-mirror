/// How long a case waits for a real shell to do what it was asked: show
/// its prompt, report a line, write its history, exit, answer what it was
/// asked after the owner's files.
///
/// The app's own patience with a shell is shorter, and a case about what
/// `.zshrc` does is not about it: past the app's patience the shell is
/// killed and asked again without `.zshrc`, and the case sees the wrong
/// answer instead of a slow one.
///
/// A shell reads the owner's files before its first prompt, and beside
/// other sessions' builds and checks it does so many seconds late: two
/// cases waiting five seconds failed in a 51-minute check and passed alone,
/// and with seven seconds of `sleep` in `.zshrc` they fail at five and pass
/// at twelve (task 276). A shell that does not come at all fails the case
/// all the same, only later; `dart_test.yaml` gives a case 90 seconds.
const shellPatience = Duration(seconds: 30);

/// Whether [test] holds within [shellPatience], asked every [every].
///
/// The time is the clock's, not a count of ticks, so the patience is the
/// same however long one tick takes.
Future<bool> shellSoon(
  bool Function() test, {
  Duration every = const Duration(milliseconds: 25),
}) async {
  final clock = Stopwatch()..start();
  while (clock.elapsed < shellPatience) {
    if (test()) return true;
    await Future<void>.delayed(every);
  }
  return test();
}
