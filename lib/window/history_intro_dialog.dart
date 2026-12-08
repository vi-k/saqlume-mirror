import 'package:material_ui/material_ui.dart';
import 'package:xterm2/xterm.dart' show TerminalStyle;

import '../app/app_dialog.dart';
import '../console/console_font.dart';
import '../console/conversation_view.dart'
    show historyStepWords, historyTaskWords;
import '../console/drawer_colour.dart' show tasksPaint;
import '../console/drawer_line.dart' show drawerLineColours;
import '../l10n/app_localizations.dart';

/// Says, on the History drawer's first open, what the drawer is — the
/// session's conversation, its Task and its Now — and where it is kept, and
/// asks the owner to leave that so or to change it: the owner's word of
/// 2026-11-12 in `TODO.md`, «при первом открытии Истории показывать
/// сообщение о том, что это такое (в том числе о Задаче и Сейчас), и что
/// история сохраняется только в памяти, если не включено сохранение на
/// диск. предложить оставить так или включить сохранение на диск», and the
/// words he cut it down to the same day.
///
/// [keepsOnDisk] is the setting as it stands; [font] is the console's,
/// which the Task and Now lines are drawn in, as the page draws them. The
/// answer is whether to keep conversations on disk and whether to ask again
/// («Больше не спрашивать», off at first: the owner's word the same day);
/// none when the dialog went away unanswered, which leaves the setting as it
/// was and asks again in time.
Future<HistoryIntroAnswer?> showHistoryIntro(
  BuildContext context, {
  required bool keepsOnDisk,
  TerminalStyle? font,
}) {
  final style = font ?? ConsoleFont.of(context);
  return showDialog<HistoryIntroAnswer>(
    context: context,
    builder: (context) =>
        HistoryIntroDialog(keepsOnDisk: keepsOnDisk, font: style),
  );
}

/// What the owner pressed: where conversations are kept, and whether the
/// dialog is not to come again.
typedef HistoryIntroAnswer = ({bool keepOnDisk, bool askNoMore});

class HistoryIntroDialog extends StatefulWidget {
  const HistoryIntroDialog({
    super.key,
    required this.keepsOnDisk,
    required this.font,
  });

  final bool keepsOnDisk;
  final TerminalStyle font;

  @override
  State<HistoryIntroDialog> createState() => _HistoryIntroDialogState();
}

class _HistoryIntroDialogState extends State<HistoryIntroDialog> {
  var _askNoMore = false;

  void _answer(bool keepOnDisk) => Navigator.of(context)
      .pop<HistoryIntroAnswer>((keepOnDisk: keepOnDisk, askNoMore: _askNoMore));

  @override
  Widget build(BuildContext context) {
    final keepsOnDisk = widget.keepsOnDisk;
    final font = widget.font;
    final words = AppLocalizations.of(context)!;
    // The Task and the Now as the page has them: the console's type, on
    // the tasks' bands, the palette's green ([tasksPaint]) — «Задачу
    // и Сейчас показать шрифтом консоли и зеленым цветом», then «убери
    // жирный. добавь цвета фона. сделай цвета как в Истории 2» (the owner,
    // 2026-11-23), sky from task 74, green again since task 115.
    final brightness = Theme.of(context).brightness;
    final tasks = drawerLineColours(brightness, tasksPaint).words;
    final taskWords = historyTaskWords(brightness, tasks);
    return AppDialog(
      title: words.historyIntroTitle,
      actions: [
        // «Оставить так» first and in focus.
        TextButton(
          key: const Key('history-intro-stay'),
          autofocus: true,
          onPressed: () => _answer(keepsOnDisk),
          child: Text(words.historyIntroStay),
        ),
        FilledButton(
          key: const Key('history-intro-switch'),
          onPressed: () => _answer(!keepsOnDisk),
          child: Text(
            keepsOnDisk ? words.historyIntroToMemory : words.historyIntroToDisk,
          ),
        ),
      ],
      children: [
        Text(words.historyIntroWhat),
        const SizedBox(height: 8),
        // As History draws them: on no ground, in the tasks' duller words
        // (2026-11-27).
        Text(
          '◆ ${words.historyIntroTask}',
          style: font.toTextStyle(color: taskWords),
        ),
        Text(
          '◇ ${words.historyIntroNow}',
          style: font.toTextStyle(color: historyStepWords(brightness, tasks)),
        ),
        Text(words.historyIntroByAgent),
        const SizedBox(height: 8),
        Text(
          keepsOnDisk ? words.historyIntroOnDisk : words.historyIntroInMemory,
        ),
        const SizedBox(height: 4),
        CheckboxListTile(
          key: const Key('history-intro-ask-no-more'),
          value: _askNoMore,
          dense: true,
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          title: Text(words.historyIntroAskNoMore),
          onChanged: (value) => setState(() => _askNoMore = value ?? false),
        ),
      ],
    );
  }
}
