import 'console_link.dart' show mainFolderOf;
import 'project_files.dart' show checkoutOf;

/// The bottom terminal's shell stands in one copy of a repository and its
/// session works in another: the main checkout and a linked worktree of it,
/// or two worktrees of one checkout.
///
/// A session goes into a worktree, and the shell opened before stays where
/// it was, on the copy's older files: «нижний терминал: а если он уже открыт
/// в другой папке? можем мы сделать предупреждение, что работая папка
/// сменилась?» (the owner, 2026-11-13).
final class OtherCopy {
  const OtherCopy({
    required this.session,
    required this.shell,
    required this.to,
    required this.sessionIsMain,
    required this.shellIsMain,
  });

  /// The copy the session works in: its folder with `.git`.
  final String session;

  /// The copy the shell stands in.
  final String shell;

  /// Where `cd` takes the shell: the same folder in the session's copy when
  /// it is there, the copy itself otherwise.
  final String to;

  final bool sessionIsMain;
  final bool shellIsMain;

  /// The copy's folder's own name, as the owner knows a worktree by it.
  static String nameOf(String copy) =>
      copy.substring(copy.lastIndexOf('/') + 1);

  @override
  bool operator ==(Object other) =>
      other is OtherCopy &&
      other.session == session &&
      other.shell == shell &&
      other.to == to &&
      other.sessionIsMain == sessionIsMain &&
      other.shellIsMain == shellIsMain;

  @override
  int get hashCode =>
      Object.hash(session, shell, to, sessionIsMain, shellIsMain);

  @override
  String toString() => 'OtherCopy(session: $session, shell: $shell, to: $to)';
}

/// The copies when the shell in [shell] stands in another copy of the
/// repository the session in [session] works in; null when it stands in the
/// same copy, in another repository, or outside git. A folder of another
/// repository is the owner's own `cd`, and none of the session's.
OtherCopy? otherCopyOf({
  required String? session,
  required String? shell,
  required bool Function(String path) exists,
  required String? Function(String path) read,
}) {
  if (session == null || shell == null) return null;
  final sessionCopy = checkoutOf(session, exists: exists);
  final shellCopy = checkoutOf(shell, exists: exists);
  if (sessionCopy == null || shellCopy == null || sessionCopy == shellCopy) {
    return null;
  }
  final sessionMain = mainFolderOf(sessionCopy, exists: exists, read: read);
  final shellMain = mainFolderOf(shellCopy, exists: exists, read: read);
  if ((sessionMain ?? sessionCopy) != (shellMain ?? shellCopy)) return null;
  final same = sessionCopy + shell.substring(shellCopy.length);
  return OtherCopy(
    session: sessionCopy,
    shell: shellCopy,
    to: same != sessionCopy && exists(same) ? same : sessionCopy,
    sessionIsMain: sessionMain == null,
    shellIsMain: shellMain == null,
  );
}

/// [path] as one word of a POSIX shell: in single quotes, a quote in it
/// closed, escaped and opened again.
String shellWord(String path) => "'${path.replaceAll("'", r"'\''")}'";
