import 'design_token_scanner.dart';

/// A native layout widget constructor found by [DesignWidgetScanner.scan].
///
/// [widget] is the bare name with its named constructor and without any
/// import prefix or inner whitespace (`SizedBox.expand`).
typedef DesignWidgetHit = ({String path, int line, String widget});

/// Finds native Flutter layout widget constructors in an app's UI paths, where
/// a Wind `className` string or a W-prefixed widget belongs. A regex over
/// source stripped of comments and string contents, not an AST.
class DesignWidgetScanner {
  const DesignWidgetScanner._();

  /// The flagged widget names, as regex alternatives.
  static const String _widgets =
      'Padding|SizedBox|Row|Column|Center|Align|Expanded|Flexible|Spacer'
      '|ConstrainedBox|DecoratedBox|Stack|Positioned|Container|Text|Icon'
      '|Opacity|Flex|Wrap|FractionallySizedBox';

  /// An import with an `as <prefix>`: group 1 holds its uri and any
  /// conditional `if (...) 'uri'` clauses, group 2 the prefix. A `show` or
  /// `hide` clause after the prefix is not read.
  static final RegExp _importPrefix = RegExp(
    r'''^\s*import\s+((?:'[^'\n]*'|"[^"\n]*")'''
    r'''(?:\s*if\s*\([^)]*\)\s*(?:'[^'\n]*'|"[^"\n]*"))*)'''
    r'\s+(?:deferred\s+)?as\s+([A-Za-z_$][A-Za-z0-9_$]*)',
    multiLine: true,
  );

  /// A quoted uri of a library that exports the flagged widgets.
  static final RegExp _widgetLibrary = RegExp(
    r'''(['"])(?:package:flutter/(?:widgets|material|cupertino)\.dart'''
    r'|package:material_ui/material_ui\.dart'
    r'''|package:cupertino_ui/cupertino_ui\.dart)\1''',
  );

  /// A `// wind:` line comment followed by its reason. A bare marker is no
  /// exemption, and `/// wind:` is a doc comment, not a marker.
  static final RegExp _marker = RegExp(r'^// wind:\s*\S');

  /// The one constructor of a flagged widget that draws nothing and takes no
  /// className.
  static const String _exemptConstructor = 'SizedBox.shrink';

  /// Builds the call pattern for a file whose Flutter imports carry
  /// [prefixes]: an optional `<prefix>.`, a flagged widget, then either an
  /// optional named constructor (group 2), optional whitespace and `(`, or a
  /// `.new` tear-off (group 3). Whitespace (a comment has already become a
  /// space) may sit around either dot.
  ///
  /// The left boundary keeps `AnimatedContainer(`, `IconButton(`, `WText(`,
  /// `ImageIcon(` and `RichText(` out, and rejects a member access such as
  /// `foo.Text(` unless `foo` is one of [prefixes]. A `const` or `new` prefix
  /// is not a boundary, so it still hits.
  static RegExp _callPattern(Set<String> prefixes) {
    final qualifier = prefixes.isEmpty
        ? ''
        : r'(?:(?:'
              '${prefixes.map(RegExp.escape).join('|')}'
              r')\s*\.\s*)?';

    return RegExp(
      r'(?<![A-Za-z0-9_$]|\.\s*)'
      '$qualifier($_widgets)'
      r'(?:(?:\s*\.\s*([A-Za-z_][A-Za-z0-9_]*))?\s*\('
      r'|\s*\.\s*(new)(?![A-Za-z0-9_$]))',
    );
  }

  /// Scans every `*.dart` under each of [relativePaths] (relative to
  /// [projectRoot]; one that does not exist is skipped), sorted by path, and
  /// returns one hit per constructor call or `.new` tear-off, in source order.
  ///
  /// A file [allowlist] allows is not read; null skips nothing. A hit is
  /// dropped when a real `// wind: <reason>` line comment ends its own line, or
  /// stands in the run of comment-only `//` lines directly above; a marker in a
  /// string, a block comment or a `///` doc comment is not one. `test/` is never
  /// read unless a path names it.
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

      // The import URIs sit in strings, so the prefixes come from the pass
      // that keeps string content; the calls come from the one that blanks it.
      // Both passes keep every offset, so an import line that is itself the
      // content of a string reads as blanks in the blanked pass and is skipped.
      final lineComments = <DesignLineComment>[];
      final withStrings = DesignTokenScanner.stripComments(
        source,
        lineComments: lineComments,
      );
      final code = DesignTokenScanner.stripComments(source, blankStrings: true);
      final prefixes = <String>{
        for (final match in _importPrefix.allMatches(withStrings))
          if (_widgetLibrary.hasMatch(match.group(1)!) &&
              _isCode(code, match.start + match.group(0)!.indexOf('import')))
            match.group(2)!,
      };

      final comments = <int, DesignLineComment>{
        for (final comment in lineComments) comment.line: comment,
      };

      var line = 1;
      var offset = 0;
      for (final match in _callPattern(prefixes).allMatches(code)) {
        for (; offset < match.start; offset++) {
          if (code.codeUnitAt(offset) == 0x0A) line++;
        }

        final constructor = match.group(2) ?? match.group(3);
        final widget = constructor == null
            ? match.group(1)!
            : '${match.group(1)}.$constructor';
        if (widget == _exemptConstructor) continue;
        if (_isExempt(rawLines, comments, line)) continue;

        hits.add((path: path, line: line, widget: widget));
      }
    }

    return hits;
  }

  /// Whether the `import` keyword at [offset] survives in the string-blanked
  /// [code], that is, whether it is a directive rather than string content.
  static bool _isCode(String code, int offset) =>
      code.startsWith('import', offset);

  /// Whether the hit on 1-based [line] carries a real marker comment: one that
  /// ends the line itself, or sits in the run of comment-only `//` lines
  /// directly above, so a reason may wrap. [comments] maps a line to its line
  /// comment.
  static bool _isExempt(
    List<String> rawLines,
    Map<int, DesignLineComment> comments,
    int line,
  ) {
    final own = comments[line];
    if (own != null && _marker.hasMatch(own.text)) return true;

    for (var above = line - 1; ; above--) {
      final comment = comments[above];
      if (comment == null || comment.text.startsWith('///')) return false;

      final before = rawLines[above - 1].substring(0, comment.column);
      if (before.trim().isNotEmpty) return false;
      if (_marker.hasMatch(comment.text)) return true;
    }
  }
}
