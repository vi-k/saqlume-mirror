import '../markdown/md_grid_view.dart' show MdGridView;
import '../markdown/md_text.dart';
import 'conversation_view.dart' show conversationFenceClosed;

/// [written], a field's words, with [quote] of its page after them
/// ([MdGridView.quoteTo]), and the line for the words under it: the cursor
/// goes to the end. A blank line stands on either side: markdown draws a line
/// right under a quote as the quote's own. A block of code left open in
/// [written] is closed first, or the quote would be code.
String quotedInto(String written, String quote) {
  final before = written.trim().isEmpty
      ? ''
      : '${conversationFenceClosed(written.trimRight())}\n\n';
  return '$before$quote\n\n';
}

/// [text], the owner's message, without the quotes in it: their own words,
/// for a place that shows the first of them. All of it when it has no other.
/// Lines that start with `>`, but in a block of code: as the helper reads
/// the owner's words (`TrackerFormat.withoutQuotes`).
String withoutQuotes(String text) {
  if (!text.contains('>')) return text;
  MdFence? fence;
  final own = <String>[];
  for (final line in text.split('\n')) {
    if (fence == null && _quoteLine.hasMatch(line)) continue;
    own.add(line);
    if (fence == null) {
      fence = mdFenceOpened(line);
    } else if (mdFenceCloses(fence, line)) {
      fence = null;
    }
  }
  final said = own.join('\n');
  return said.trim().isEmpty || said.length == text.length ? text : said.trim();
}

final _quoteLine = RegExp('^ {0,3}>');
