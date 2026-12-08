/// [paths] as Terminal pastes files from the clipboard: each whole, the
/// characters a shell reads otherwise behind a backslash, one space
/// between them. Claude Code reads such a path to a picture as the
/// picture: «почему я не могу вставить картинку, скопированную из
/// телеграма?» (the owner, 2026-11-16) — Telegram copies a picture as its
/// file, with no text and no picture.
String pastedPaths(List<String> paths) => paths
    .map((path) => path.replaceAllMapped(_special, (m) => '\\${m[0]}'))
    .join(' ');

/// What a shell reads as more than itself in a word.
final _special = RegExp(r'''[\s\\'"`$!#&*?;|<>(){}\[\]~]''');
