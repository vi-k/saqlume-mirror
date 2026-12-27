import 'package:material_ui/material_ui.dart';

/// What a tab of the right panel says in place of its blocks while the project
/// has nothing for them (tasks 588, 591 and 593), in the middle of its width
/// and at one height from its top: a line come under the button moves no button from under the pointer.
class TabOfferSaid extends StatelessWidget {
  const TabOfferSaid({
    super.key,
    required this.title,
    this.children = const [],
  });

  static const _top = 48.0;
  static const _widest = 280.0;

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.topCenter,
    child: SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, _top, 20, 20),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: _widest),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              title,
              style: Theme.of(context).textTheme.titleSmall,
              textAlign: TextAlign.center,
            ),
            ...children,
          ],
        ),
      ),
    ),
  );
}

/// A line under [TabOfferSaid.title]; [failed] in the colour of a refusal.
class TabOfferLine extends StatelessWidget {
  const TabOfferLine(this.says, {super.key, this.failed = false});

  final String says;
  final bool failed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Text(
        says,
        style: theme.textTheme.bodySmall?.copyWith(
          color: failed ? scheme.error : scheme.onSurfaceVariant,
        ),
        textAlign: TextAlign.center,
      ),
    );
  }
}

/// The button of such a tab, small as the panel's own.
ButtonStyle tabOfferButton(BuildContext context) => ButtonStyle(
  textStyle: WidgetStatePropertyAll(Theme.of(context).textTheme.bodySmall),
  visualDensity: VisualDensity.compact,
  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
);
