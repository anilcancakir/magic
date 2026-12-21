import 'design_token_scanner.dart';

/// A native layout widget constructor found by [DesignWidgetScanner.scan].
///
/// [widget] is the name as written, named constructor included
/// (`SizedBox.expand`).
typedef DesignWidgetHit = ({String path, int line, String widget});

/// Finds native Flutter layout widget constructors in an app's UI paths, where
/// a Wind `className` string or a W-prefixed widget belongs. A regex over
/// source stripped of comments and string contents, not an AST.
class DesignWidgetScanner {
  const DesignWidgetScanner._();

  /// A flagged widget name, an optional named constructor, optional whitespace
  /// and `(`. The left boundary keeps `AnimatedContainer(`, `IconButton(`,
  /// `WText(`, `ImageIcon(` and `RichText(` out, and rejects a member access
  /// such as `foo.Text(`. A `const` or `new` prefix is not a boundary, so it
  /// still hits.
  static final RegExp pattern = RegExp(
    r'(?<![A-Za-z0-9_$.])'
    r'((?:Padding|SizedBox|Row|Column|Center|Align|Expanded|Flexible|Spacer'
    r'|ConstrainedBox|DecoratedBox|Stack|Positioned|Container|Text|Icon'
    r'|Opacity)(?:\.[A-Za-z_][A-Za-z0-9_]*)?)\s*\(',
  );

  /// A `// wind:` marker followed by its reason. A bare marker is no exemption.
  static final RegExp _marker = RegExp(r'// wind:\s*\S');

  /// The one constructor of a flagged widget that draws nothing and takes no
  /// className.
  static const String _exemptConstructor = 'SizedBox.shrink';

  /// Scans every `*.dart` under each of [relativePaths] (relative to
  /// [projectRoot]; one that does not exist is skipped), sorted by path, and
  /// returns one hit per constructor call, in source order.
  ///
  /// A hit is dropped when its own raw source line, or the raw line directly
  /// above, carries a `// wind: <reason>` marker. `test/` is never read unless
  /// a path names it.
  static List<DesignWidgetHit> scan(
    String projectRoot,
    Iterable<String> relativePaths,
  ) {
    final files = DesignTokenScanner.dartFiles(projectRoot, relativePaths);

    final hits = <DesignWidgetHit>[];
    for (final MapEntry(key: path, value: file) in files.entries) {
      final source = DesignTokenScanner.readSource(file);
      final rawLines = source.split('\n');
      final code = DesignTokenScanner.stripComments(source, blankStrings: true);

      var line = 1;
      var offset = 0;
      for (final match in pattern.allMatches(code)) {
        for (; offset < match.start; offset++) {
          if (code.codeUnitAt(offset) == 0x0A) line++;
        }

        final widget = match.group(1)!;
        if (widget == _exemptConstructor) continue;
        if (_marker.hasMatch(rawLines[line - 1])) continue;
        if (line > 1 && _marker.hasMatch(rawLines[line - 2])) continue;

        hits.add((path: path, line: line, widget: widget));
      }
    }

    return hits;
  }
}
