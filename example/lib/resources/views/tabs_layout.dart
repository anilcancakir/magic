import 'package:magic/magic.dart';
import 'package:material_ui/material_ui.dart';

/// The layout of the `/lists` and `/notes` pages: a bar that switches between
/// the two branches and keeps the place in each.
class TabsLayout extends StatelessWidget {
  /// Creates the [TabsLayout].
  const TabsLayout({super.key, required this.child});

  /// The open branch.
  final Widget child;

  static const List<String> _labels = ['Lists', 'Notes'];

  @override
  Widget build(BuildContext context) {
    final MagicShell shell = MagicShell.of(context);

    return WDiv(
      className: 'w-full h-full flex flex-col bg-white dark:bg-gray-900',
      children: [
        WDiv(className: 'flex-1 w-full', child: child),
        WDiv(
          className: 'w-full flex flex-row p-2 gap-2',
          children: [
            for (final (int index, String label) in _labels.indexed)
              WButton(
                onTap: () => shell.open(index),
                className: 'px-4 py-3 rounded-lg',
                child: WText(
                  label,
                  className: index == shell.branch
                      ? 'text-sm font-bold text-primary'
                      : 'text-sm text-gray-500 dark:text-gray-400',
                ),
              ),
          ],
        ),
      ],
    );
  }
}

/// A page of rows long enough to scroll.
class RowsView extends StatelessWidget {
  /// Creates the [RowsView]; [detailPath] is where a tapped row leads.
  const RowsView({super.key, required this.label, this.detailPath});

  /// What each row is called.
  final String label;

  /// The path a row opens, its number appended, or null for plain rows.
  final String? detailPath;

  @override
  Widget build(BuildContext context) => ListView.builder(
    itemCount: 60,
    // A row is what the page it opens grows out of.
    itemBuilder: (_, int index) => GrowOrigin(
      child: WButton(
        onTap: detailPath == null
            ? null
            : () => MagicRoute.to('$detailPath/$index'),
        className: 'w-full px-6 py-4',
        child: WText(
          '$label $index',
          className: 'text-sm text-gray-900 dark:text-white',
        ),
      ),
    ),
  );
}
