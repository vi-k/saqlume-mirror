import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart' show sha256;

/// The name a picture of the page [page] is kept by, from its [address] in
/// the page: its path from the page's folder, which goes where the page
/// goes, else its whole path. Null for one that is no file of this machine.
String? pagePictureName(String address, String page) {
  final uri = Uri.tryParse(address);
  if (uri == null || !uri.isScheme('file')) return null;
  final String path;
  try {
    path = Uri(scheme: 'file', path: uri.path).toFilePath();
  } on FormatException {
    return null;
    // An escape that is none: `Uri` says so by an error.
    // ignore: avoid_catching_errors
  } on ArgumentError {
    return null;
  }
  final folder = _folderOf(page);
  return path.startsWith(folder) ? path.substring(folder.length) : path;
}

/// Where the picture [name] of the page [page] is ([pagePictureName]).
String pagePicturePath(String name, String page) =>
    name.startsWith('/') ? name : '${_folderOf(page)}$name';

String _folderOf(String path) => path.substring(0, path.lastIndexOf('/') + 1);

/// The largest picture read for its stamp, in bytes.
const _largest = 64 << 20;

/// What the files of [paths] hold, each as the sha256 of its bytes; empty for
/// one that is not there or is no file to read. A page says a picture's name
/// and never that it was drawn anew under it.
Future<Map<String, String>> pictureStamps(List<String> paths) =>
    Isolate.run(() => {for (final path in paths) path: _stampOf(path)});

String _stampOf(String path) {
  try {
    final FileStat(:type, :size) = FileStat.statSync(path);
    if (type != FileSystemEntityType.file || size > _largest) return '';
    return '${sha256.convert(File(path).readAsBytesSync())}';
  } on FileSystemException {
    return '';
  }
}
