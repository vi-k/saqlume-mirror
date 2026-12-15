import 'dart:convert';

import 'package:saqlume/app/action_log_files.dart';

/// A process of its own that writes into the journal of the owner's actions,
/// as a second copy of the app would: the folder, the word its lines carry,
/// how many, and the longest file.
Future<void> main(List<String> arguments) async {
  final [folder, word, count, longest] = arguments;
  final files = ActionLogFiles(folder, longestFile: int.parse(longest));
  for (var index = 0; index < int.parse(count); index++) {
    await files.append(
      jsonEncode({
        'timestamp': DateTime.now().toUtc().toIso8601String(),
        'event': 'pressed',
        'word': word,
        'index': index,
      }),
    );
  }
}
