import 'dart:io';

/// A folder or a file could not be kept to the owner alone. Whoever asked
/// says it in its own words: a capture that failed, a run that could not
/// start.
final class OwnerOnlyFailure implements Exception {
  const OwnerOnlyFailure(this.reason);

  final String reason;

  @override
  String toString() => reason;
}

/// `0600` and `0700`: what the agents' folders hold is the owner's — his
/// window, his commands' output — and nobody else on the machine is to read
/// it off a file.
const ownerOnlyFileMode = '600';
const ownerOnlyDirectoryMode = '700';
const _directoryModeBits = 0x1C0;

/// Makes [directory] if it is missing and leaves it the owner's alone.
///
/// Not recursive: the folder above is the helper's, and it is there whenever
/// the helper is there to ask.
Future<void> keepOwnerOnlyDirectory(Directory directory) async {
  try {
    if (!await directory.exists()) await directory.create();
    final mode = (await directory.stat()).mode & 0x1FF;
    if (mode != _directoryModeBits) {
      await keepOwnerOnly(ownerOnlyDirectoryMode, directory.path);
    }
  } on FileSystemException catch (error) {
    throw OwnerOnlyFailure('no folder ${directory.path}: ${error.message}');
  }
}

/// `dart:io` reads a file's mode and cannot set one, so the system's own
/// `chmod` does. A mode that did not take is a failure, not a file left
/// readable.
Future<void> keepOwnerOnly(String mode, String path) async {
  final ProcessResult done;
  try {
    done = await Process.run('/bin/chmod', [mode, path]);
  } on ProcessException catch (error) {
    throw OwnerOnlyFailure('chmod did not run: ${error.message}');
  }
  if (done.exitCode != 0) {
    throw OwnerOnlyFailure('chmod $mode failed: ${done.stderr}');
  }
}
