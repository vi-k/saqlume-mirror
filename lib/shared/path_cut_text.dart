import 'package:flutter/widgets.dart';

/// A path on one line with one of its folders said loud and the rest quiet,
/// cut where it says least when it does not fit: `~/development/my/saqlume/lib`
/// with `saqlume` loud reads `…/saqlume/lib` in a narrower row.
///
/// By the owner's word of 2026-10-22: «хочу делать тихим неважную часть,
/// а громким важную… при необходимости сократить в первую очередь сокращается
/// часть слева от важной, во вторую - правая часть до последней части пути.
/// минимальный вариант: важная часть и последняя папка. если и это
/// не входит, то только важная: .../saqlume/... если и она не помещается, то
/// сокращаем: .../saq...». See [pathCut] for the steps.
final class PathCutText extends StatelessWidget {
  const PathCutText(
    this.path, {
    super.key,
    required this.loud,
    this.style,
    this.quietStyle,
  });

  final String path;

  /// The part of [path] said in [style]; the rest is in [quietStyle].
  final TextRange loud;

  final TextStyle? style;
  final TextStyle? quietStyle;

  @override
  Widget build(BuildContext context) {
    final base = DefaultTextStyle.of(context).style.merge(style);
    final quiet = base.merge(quietStyle);
    final scaler = MediaQuery.textScalerOf(context);
    final direction = Directionality.of(context);
    TextSpan spanOf(PathParts parts) => TextSpan(
      children: [
        TextSpan(text: parts.left, style: quiet),
        TextSpan(text: parts.loud, style: base),
        TextSpan(text: parts.right, style: quiet),
      ],
    );
    return LayoutBuilder(
      builder: (context, constraints) => Text.rich(
        spanOf(
          pathCut(path, loud, constraints.maxWidth, (parts) {
            final painter = TextPainter(
              text: spanOf(parts),
              textDirection: direction,
              textScaler: scaler,
              maxLines: 1,
            )..layout();
            final width = painter.width;
            painter.dispose();
            return width;
          }),
        ),
        maxLines: 1,
        softWrap: false,
        overflow: TextOverflow.clip,
      ),
    );
  }
}

/// A path in three parts: what stands before its loud folder, the folder,
/// and what stands after it.
typedef PathParts = ({String left, String loud, String right});

/// [path] as it fits [width] by [measure], its [loud] part kept longest.
///
/// Whole when it fits. Otherwise, a step at a time, each a letter at a time:
/// the left of the loud folder goes from its start, down to `…/`; then the
/// folders between it and the last one go from their end, down to `/…/`;
/// then the last folder goes too, leaving `…/saqlume/…`; then the loud folder
/// itself loses its end, `…/saq…`. What follows a path's last folder without
/// a slash — the number that tells two terminals in one folder apart — stays
/// with the last folder. With room for nothing more it is `…` alone.
PathParts pathCut(
  String path,
  TextRange loud,
  double width,
  double Function(PathParts) measure,
) {
  final whole = (
    left: loud.textBefore(path),
    loud: loud.textInside(path),
    right: loud.textAfter(path),
  );
  if (!width.isFinite || measure(whole) <= width) return whole;
  final forms = _cuts(whole);
  // The first form that fits, found by halving: the forms grow shorter.
  var low = 0;
  var high = forms.length - 1;
  while (low < high) {
    final middle = (low + high) ~/ 2;
    if (measure(forms[middle]) <= width) {
      high = middle;
    } else {
      low = middle + 1;
    }
  }
  return forms[low];
}

/// Every cut of [whole] in the order [pathCut] makes them, each shorter
/// than the one before.
List<PathParts> _cuts(PathParts whole) {
  final left = whole.left.characters;
  final loud = whole.loud.characters;
  final right = whole.right;
  final forms = <PathParts>[];
  var shortest = whole.left.length + whole.loud.length + right.length;
  void add(String left, String loud, String right) {
    final length = left.length + loud.length + right.length;
    if (length >= shortest) return;
    shortest = length;
    forms.add((left: left, loud: loud, right: right));
  }

  String cutLeft(int kept) =>
      left.isEmpty ? '' : '…${left.skip(left.length - kept)}';
  for (var kept = left.length - 1; kept >= 1; kept--) {
    add(cutLeft(kept), whole.loud, right);
  }
  final leftCut = left.length > 2 ? cutLeft(1) : whole.left;
  if (right.startsWith('/')) {
    final lastSlash = right.lastIndexOf('/');
    final last = right.substring(lastSlash + 1);
    final between = right
        .substring(1, lastSlash < 1 ? 1 : lastSlash)
        .characters;
    if (lastSlash > 0) {
      for (var kept = between.length - 1; kept >= 0; kept--) {
        add(leftCut, whole.loud, '/${between.take(kept)}…/$last');
      }
    }
    add(leftCut, whole.loud, '/…');
  }
  final tail = right.startsWith('/') ? '' : right;
  for (var kept = loud.length - 1; kept >= 1; kept--) {
    add(leftCut, '${loud.take(kept)}…', tail);
  }
  add('', '…', '');
  return forms;
}

/// Where the [count]th folder of [path] stands in it — `~` is the first
/// folder of `~/development`, the root of the disk the first of
/// `/opt/data` — and the whole path when it has no such folder.
TextRange folderIn(String path, int count) {
  var start = 0;
  var seen = 0;
  for (var at = 0; at <= path.length; at++) {
    if (at < path.length && path[at] != '/') continue;
    // A doubled slash, or the one after the root, leaves no folder.
    if (at > start || (seen == 0 && at == 0)) {
      seen++;
      if (seen == count) {
        return at > start ? TextRange(start: start, end: at) : _whole(path);
      }
    }
    start = at + 1;
  }
  return _whole(path);
}

TextRange _whole(String path) => TextRange(start: 0, end: path.length);
