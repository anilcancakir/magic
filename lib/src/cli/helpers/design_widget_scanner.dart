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

  /// The marker as the only thing on its line, the form that may exempt the
  /// line below it.
  static final RegExp _commentOnlyMarker = RegExp(r'^\s*// wind:\s*\S');

  /// The one constructor of a flagged widget that draws nothing and takes no
  /// className.
  static const String _exemptConstructor = 'SizedBox.shrink';

  /// Scans every `*.dart` under each of [relativePaths] (relative to
  /// [projectRoot]; one that does not exist is skipped), sorted by path, and
  /// returns one hit per constructor call, in source order.
  ///
  /// A file [allowlist] allows is not read; null skips nothing. A hit is
  /// dropped when its own line ends in a `// wind: <reason>` comment, or the
  /// line directly above is a comment-only `// wind: <reason>` line. `test/` is
  /// never read unless a path names it.
  static List<DesignWidgetHit> scan(
    String projectRoot,
    Iterable<String> relativePaths, {
    DesignTokenAllowlist? allowlist,
  }) {
    final files = DesignTokenScanner.dartFiles(projectRoot, relativePaths);

    final hits = <DesignWidgetHit>[];
    for (final MapEntry(key: path, value: file) in files.entries) {
      if (allowlist?.allows(path) ?? false) continue;

      final source = DesignTokenScanner.readSource(file);
      final rawLines = source.split('\n');
      final code = DesignTokenScanner.stripComments(source, blankStrings: true);
      final codeLines = code.split('\n');

      var line = 1;
      var offset = 0;
      for (final match in pattern.allMatches(code)) {
        for (; offset < match.start; offset++) {
          if (code.codeUnitAt(offset) == 0x0A) line++;
        }

        final widget = match.group(1)!;
        if (widget == _exemptConstructor) continue;
        if (_isExempt(rawLines, codeLines, line)) continue;

        hits.add((path: path, line: line, widget: widget));
      }
    }

    return hits;
  }

  /// Whether the hit on 1-based [line] carries a marker: a trailing comment on
  /// the line itself, or a comment-only line directly above.
  ///
  /// A trailing marker counts only from the column where the line's code (the
  /// stripped source in [codeLines], strings blanked to the same length) ends,
  /// so `Text('// wind: x')` is no exemption.
  static bool _isExempt(
    List<String> rawLines,
    List<String> codeLines,
    int line,
  ) {
    final codeEnd = codeLines[line - 1].length;
    if (_marker.allMatches(rawLines[line - 1]).any((m) => m.start >= codeEnd)) {
      return true;
    }

    return line > 1 && _commentOnlyMarker.hasMatch(rawLines[line - 2]);
  }
}
