import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/changes/changes_side.dart';
import 'package:saqlume/changes/changes_words.dart';
import 'package:saqlume/changes/line_comments_book.dart';
import 'package:saqlume/changes/picture_view.dart';
import 'package:saqlume/changes/task_changes.dart';
import 'package:saqlume/changes/task_changes_book.dart';
import 'package:saqlume/changes/task_changes_view.dart';
import 'package:saqlume/console/console_link.dart';

/// The changes as the window shows them: the file in the centre and the list
/// of the work beside it in the right panel, on the same books, while it is
/// [listed].
class ChangesBeside extends StatelessWidget {
  const ChangesBeside({
    super.key,
    required this.book,
    this.comments,
    this.stageName = _same,
    this.onSpot,
    this.pictureView = const AlwaysStoppedAnimation(PictureView.diff),
    this.onPictureView,
    this.onTask,
    this.listed = const AlwaysStoppedAnimation(true),
    this.panel = 320,
  });

  final TaskChangesBook book;
  final LineCommentsBook? comments;
  final StageNames stageName;
  final ValueChanged<ChangesSpot>? onSpot;
  final ValueListenable<PictureView> pictureView;
  final ValueChanged<PictureView>? onPictureView;
  final ValueChanged<int>? onTask;
  final ValueListenable<bool> listed;
  final double panel;

  static String _same(String stage) => stage;

  @override
  Widget build(BuildContext context) => Material(
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: TaskChangesView(
            book: book,
            comments: comments,
            links: ConsoleLinks(
              opener: const _NoOpener(),
              home: '/Users/ann',
              hostNames: const {},
              note: (_) {},
              beep: () {},
            ),
            stageName: stageName,
            listed: listed,
            onSpot: onSpot,
            pictureView: pictureView,
            onPictureView: onPictureView,
          ),
        ),
        ValueListenableBuilder(
          valueListenable: listed,
          builder: (context, listed, _) => listed
              ? SizedBox(
                  width: panel,
                  child: ChangesSide(
                    book: book,
                    comments: comments,
                    stageName: stageName,
                    onTask: onTask,
                  ),
                )
              : const SizedBox.shrink(),
        ),
      ],
    ),
  );
}

final class _NoOpener implements LinkOpener {
  const _NoOpener();

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}
