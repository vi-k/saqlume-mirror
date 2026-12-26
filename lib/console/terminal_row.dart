/// A terminal of the window with no agent as its row at the top of the block
/// of agents shows it: its id, what it goes by, the folder its name begins
/// with, see [namedByFolder] — home written `~`, as the sessions' folders are — and what its
/// shell runs now, null at its prompt; whether its shell waits for the
/// owner to come in, see `BottomTerminal.asleep`; and what its card says. See
/// `docs/records/2026-10-22-terminals-without-an-agent-design.md`.
typedef TerminalRow = ({
  String id,
  String name,
  String folder,
  String? running,
  bool asleep,
  TerminalFacts? facts,
});

/// What the card of a terminal's row says beyond its name: the project its
/// folder is in, by the last part of its path, when that is a checkout above
/// the folder; the branch git stands on there; the shell, by name; when the
/// shell started; when the command it runs now began; the command that ran
/// last, see `BottomTerminal.lastCommand`; and how many commands the
/// project's history holds, null while it has none.
typedef TerminalFacts = ({
  String? project,
  String? branch,
  String shell,
  DateTime? openedAt,
  DateTime? runningSince,
  ({String command, int? status, DateTime endedAt})? last,
  int? commands,
});

/// [rows] in the order the section of terminals shows them: by folder, a
/// folder at a time from the root, so a folder stands right above the
/// folders in it and they above its neighbours — `/a`, `/a/b`, `/a-b`; home
/// first, the folders outside it after; and two in one folder by the number
/// that tells them apart. Names by the alphabet whatever the case, and a run
/// of digits by its value: `app9` before `app10`. The owner's word of
/// 2026-10-23: «сортируй терминалы в Терминалах по алфавиту и номеру,
/// с учётом разделителей, так, чтобы /a-b не оказался раньше /a/b, и чтобы
/// /a был выше /a/b».
List<TerminalRow> inFolderOrder(Iterable<TerminalRow> rows) =>
    rows.toList()..sort((a, b) {
      final folder = compareFolders(a.folder, b.folder);
      if (folder != 0) return folder;
      final number = _numberOf(a).compareTo(_numberOf(b));
      return number != 0 ? number : a.id.compareTo(b.id);
    });

/// The order of [inFolderOrder] for two folders as a terminal's name begins
/// with them, home written `~`.
int compareFolders(String a, String b) {
  final home = (a == '~' || a.startsWith('~/')) ? 0 : 1;
  final other = (b == '~' || b.startsWith('~/')) ? 0 : 1;
  if (home != other) return home - other;
  final left = a.split('/');
  final right = b.split('/');
  for (var at = 0; at < left.length && at < right.length; at++) {
    final order = compareNatural(left[at], right[at]);
    if (order != 0) return order;
  }
  return left.length - right.length;
}

/// [a] and [b] by the alphabet whatever the case, a run of digits by its
/// value; the case only when nothing else tells them apart.
int compareNatural(String a, String b) {
  var i = 0;
  var j = 0;
  while (i < a.length && j < b.length) {
    if (_isDigit(a, i) && _isDigit(b, j)) {
      final startA = i;
      final startB = j;
      while (i < a.length && _isDigit(a, i)) {
        i++;
      }
      while (j < b.length && _isDigit(b, j)) {
        j++;
      }
      final digitsA = _withoutZeros(a.substring(startA, i));
      final digitsB = _withoutZeros(b.substring(startB, j));
      if (digitsA.length != digitsB.length) {
        return digitsA.length - digitsB.length;
      }
      final order = digitsA.compareTo(digitsB);
      if (order != 0) return order;
      continue;
    }
    final order = a[i].toLowerCase().compareTo(b[j].toLowerCase());
    if (order != 0) return order;
    i++;
    j++;
  }
  final rest = (a.length - i) - (b.length - j);
  return rest != 0 ? rest : a.compareTo(b);
}

bool _isDigit(String text, int at) {
  final unit = text.codeUnitAt(at);
  return unit >= 0x30 && unit <= 0x39;
}

String _withoutZeros(String digits) {
  final kept = digits.replaceFirst(RegExp('^0+'), '');
  return kept.isEmpty ? '0' : kept;
}

/// Whether [row] goes by its folder; one opened for a routine goes by the
/// routine's title (task 522).
bool namedByFolder(TerminalRow row) => row.name.startsWith(row.folder);

/// The number after the folder in [row]'s name, 1 for none: see
/// `terminalNames`.
int _numberOf(TerminalRow row) {
  if (!namedByFolder(row) || row.name.length == row.folder.length) return 1;
  return int.tryParse(row.name.substring(row.folder.length).trim()) ?? 1;
}
