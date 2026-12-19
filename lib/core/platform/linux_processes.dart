import 'dart:io';

/// What the window asks the kernel about the processes of its consoles and
/// terminals, on Linux: the answers the Mac host gives from `libproc`
/// (`ShellChildren`, `ShellFolder`, `ViewerCommand` and `TerminalOwner` in
/// macos/Runner), read from `/proc` (task 111, design §3).
///
/// Only a process this window started is asked about, as on the Mac: a pid
/// Dart sends is read only while its parent is this window, so a stale one
/// the system gave to another process says nothing about that process.
class LinuxProcesses {
  LinuxProcesses({this.procRoot = '/proc', int? selfPid})
    : selfPid = selfPid ?? pid;

  /// `/proc`, or a folder laid out like it in the tests.
  final String procRoot;

  /// The window's own process.
  final int selfPid;

  /// The terminal [pid] runs on, `pts/N` as the helper names it
  /// (`ProcFileSystem.terminalName`); nothing for one without a
  /// pseudo-terminal or gone.
  String? terminalOf(int pid) {
    final stat = _stat(pid);
    return stat == null ? null : terminalName(stat.tty);
  }

  /// The programs the shell [pid] runs, by name: only its own children, and
  /// only those in its terminal's foreground, as Terminal sees it — a prompt
  /// theme's daemon or a job sent to the background would have the terminal
  /// busy forever. A shell without a terminal has all its children named.
  /// Empty at the prompt; nothing when [pid] is gone or not this window's.
  List<String>? shellChildren(int pid) {
    final shell = _ours(pid);
    if (shell == null) return null;
    final children = [
      for (final stat in _all())
        if (stat.ppid == pid) stat,
    ];
    final foreground = shell.tpgid;
    if (shell.tty == 0 || foreground <= 0) {
      return [for (final child in children) child.name];
    }
    if (foreground == shell.pgrp) return const [];
    final named = [
      for (final child in children)
        if (child.pgrp == foreground) child.name,
    ];
    if (named.isNotEmpty) return named;
    // The foreground is a group none of the shell's children leads any more:
    // its leader is named.
    final leader = _stat(foreground);
    return leader == null ? const [] : [leader.name];
  }

  /// The folder the shell [pid] stands in now; nothing when it is gone, not
  /// this window's, or its folder was removed.
  String? shellFolder(int pid) {
    if (_ours(pid) == null) return null;
    final String target;
    try {
      target = Link('$procRoot/$pid/cwd').targetSync();
    } on FileSystemException {
      return null;
    }
    if (!target.startsWith('/') || target.endsWith(' (deleted)')) return null;
    return target;
  }

  /// The first argument of the viewer [pid]: `attach` while it shows its
  /// job, `agents` once `←` has made it Claude Code's list. Empty for a
  /// command line of the program alone; nothing when it is gone, not this
  /// window's, or its command line cannot be read.
  String? viewerWord(int pid) {
    if (_ours(pid) == null) return null;
    final List<int> bytes;
    try {
      bytes = File('$procRoot/$pid/cmdline').readAsBytesSync();
    } on FileSystemException {
      return null;
    }
    if (bytes.isEmpty) return null;
    final words = String.fromCharCodes(bytes).split('\u0000');
    if (words.length < 2 || (words.length == 2 && words[1].isEmpty)) {
      return '';
    }
    return words[1];
  }

  /// `pts/N` for the device number [tty] of a pseudo-terminal: majors 136
  /// to 143, the minor split around the major as the kernel encodes it.
  static String? terminalName(int tty) {
    final major = (tty >> 8) & 0xfff;
    final minor = (tty & 0xff) | ((tty >> 12) & 0xfff00);
    if (major < 136 || major > 143) return null;
    return 'pts/${(major - 136) * 256 + minor}';
  }

  ProcessStat? _ours(int pid) {
    final stat = _stat(pid);
    return stat != null && stat.ppid == selfPid ? stat : null;
  }

  ProcessStat? _stat(int pid) {
    if (pid <= 0) return null;
    try {
      return ProcessStat.parse(File('$procRoot/$pid/stat').readAsStringSync());
    } on FileSystemException {
      return null;
    }
  }

  Iterable<ProcessStat> _all() sync* {
    final List<FileSystemEntity> entries;
    try {
      entries = Directory(procRoot).listSync(followLinks: false);
    } on FileSystemException {
      return;
    }
    for (final entry in entries) {
      final name = entry.uri.pathSegments.where((s) => s.isNotEmpty).last;
      final number = int.tryParse(name);
      if (number == null) continue;
      final stat = _stat(number);
      if (stat != null) yield stat;
    }
  }
}

/// The fields of `/proc/<pid>/stat` the window reads.
class ProcessStat {
  const ProcessStat({
    required this.pid,
    required this.name,
    required this.ppid,
    required this.pgrp,
    required this.tty,
    required this.tpgid,
  });

  final int pid;

  /// `comm`, the kernel's short name.
  final String name;
  final int ppid;
  final int pgrp;

  /// `tty_nr`, the controlling terminal's device number; 0 for none.
  final int tty;

  /// The terminal's foreground process group; -1 for none.
  final int tpgid;

  /// The name is in parentheses and may hold any byte, a `)` too: the
  /// fields start after the last `)`.
  static ProcessStat? parse(String text) {
    final open = text.indexOf('(');
    final close = text.lastIndexOf(')');
    if (open < 0 || close < open) return null;
    final pid = int.tryParse(text.substring(0, open).trim());
    final fields = text.substring(close + 1).trim().split(' ');
    if (pid == null || fields.length < 6) return null;
    final ppid = int.tryParse(fields[1]);
    final pgrp = int.tryParse(fields[2]);
    final tty = int.tryParse(fields[4]);
    final tpgid = int.tryParse(fields[5]);
    if (ppid == null || pgrp == null || tty == null || tpgid == null) {
      return null;
    }
    return ProcessStat(
      pid: pid,
      name: text.substring(open + 1, close),
      ppid: ppid,
      pgrp: pgrp,
      tty: tty,
      tpgid: tpgid,
    );
  }
}
