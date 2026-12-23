import 'dart:io';

import 'package:dowel/dowel.dart';
import 'package:path/path.dart' as p;

import '../helpers/design_md_parser.dart';
import '../helpers/design_token_scanner.dart';
import '../helpers/design_widget_scanner.dart';

/// The severity of a [_Finding].
enum _Severity {
  /// A correctness violation; fails the lint (nonzero exit).
  error,

  /// A quality concern; reported but does not fail the lint.
  warning,

  /// An informational note.
  info,
}

/// A single lint finding.
class _Finding {
  const _Finding(this.severity, this.path, this.message);

  final _Severity severity;
  final String path;
  final String message;
}

/// `design:lint`: validates a `DESIGN.md` against six rules ported from the
/// design.md reference linter, adapted to the wind-flavored superset.
///
/// Rules:
/// - **broken-ref** (error): a component references a token that does not
///   resolve.
/// - **missing-primary** (warning): colors are defined but `primary` is absent.
/// - **unknown-key** (warning): a top-level YAML key looks like a typo of a
///   schema key. The single-file `dark:` overlay lives inside `colors`, so it
///   is structurally never a top-level key and is never flagged.
/// - **section-order** (warning): markdown sections appear out of canonical
///   order.
/// - **missing-sections** (info): the optional `spacing` / `rounded` groups are
///   absent.
/// - **orphaned-tokens** (warning): a custom color token is defined but never
///   referenced (MD3 baseline families are exempt).
/// - **contrast-ratio** (warning): a component `backgroundColor` /`textColor`
///   pair falls below WCAG AA 4.5:1.
///
/// The Tailwind/DTCG export-conformance and rem-based spacing/rounded rules
/// from the reference linter are intentionally dropped; wind uses 4px logical
/// spacing and arbitrary-hex aliases, so those checks do not apply.
///
/// With `--dart` the command skips DESIGN.md and instead runs
/// [DesignTokenScanner] over `lib/**/*.dart`, failing on any raw colour
/// literal outside the `--allowlist` file.
///
/// With `--widgets` it likewise skips DESIGN.md and runs
/// [DesignWidgetScanner] over the `--paths` directories, failing on any native
/// Flutter layout widget constructor not marked `// wind: <reason>`. Given with
/// `--dart`, both scans run and either one's findings fail the command.
class DesignLintCommand extends DowelCommand {
  /// Creates a [DesignLintCommand].
  ///
  /// @param projectRoot  Override for project-root resolution; defaults to
  ///                      [FileHelper.findProjectRoot].
  DesignLintCommand({String? projectRoot}) : _projectRootOverride = projectRoot;

  final String? _projectRootOverride;

  /// Canonical DESIGN.md section order, with accepted aliases resolved.
  static const List<String> _canonicalOrder = <String>[
    'Overview',
    'Colors',
    'Typography',
    'Layout',
    'Elevation & Depth',
    'Shapes',
    'Components',
    "Do's and Don'ts",
  ];

  /// Section heading aliases that resolve to a canonical name.
  static const Map<String, String> _sectionAliases = <String, String>{
    'Brand & Style': 'Overview',
    'Layout & Spacing': 'Layout',
    'Elevation': 'Elevation & Depth',
  };

  /// MD3 baseline color families never flagged as orphaned even when unused.
  static const Set<String> _md3Families = <String>{
    'primary',
    'secondary',
    'tertiary',
    'error',
    'surface',
    'background',
    'outline',
    'fg',
    'accent',
    'border',
    'destructive',
    'success',
    'warning',
  };

  /// Maximum edit distance for the unknown-key typo heuristic.
  static const int _maxTypoDistance = 2;

  /// What the `--widgets` report asks for when Wind has a class of its own for
  /// the widget; any other hit gets the generic advice.
  static const Map<String, String> _windReplacements = <String, String>{
    'Wrap': 'use the Wind `wrap` class',
    'Flex': 'use the Wind `flex flex-row` or `flex flex-col` classes',
    'FractionallySizedBox':
        'use a Wind fraction size such as `w-1/2` or `h-1/3`',
  };

  @override
  String get signature =>
      'design:lint '
      '{--input=DESIGN.md : Path to the DESIGN.md to validate, relative to the project root} '
      '{--dart : Scan lib/**/*.dart for raw colour literals instead of validating DESIGN.md} '
      '{--allowlist=.design-token-allowlist : Paths the --dart scan skips, relative to the project root} '
      '{--widgets : Scan the --paths for native Flutter layout widgets instead of validating DESIGN.md} '
      '{--paths=lib/ui,lib/resources/views : Comma-separated directories the --widgets scan reads, relative to the project root} '
      '{--widget-allowlist=.design-widget-allowlist : Paths the --widgets scan skips, relative to the project root}';

  @override
  String get description =>
      'Validate a DESIGN.md against the design rules, or with --dart scan lib/ '
      'for raw colour literals, or with --widgets scan the UI paths for '
      'native layout widgets.';

  @override
  CommandBoot get boot => CommandBoot.none;

  @override
  Future<int> handle(DowelContext ctx) async {
    final root = _projectRootOverride ?? FileHelper.findProjectRoot();
    final dart = (ctx.input.option('dart') as bool?) ?? false;
    final widgets = (ctx.input.option('widgets') as bool?) ?? false;
    if (dart || widgets) {
      // Both scans always run and report, so one pass shows every finding.
      final dartCode = dart ? _lintDart(ctx, root) : 0;
      final widgetsCode = widgets ? _lintWidgets(ctx, root) : 0;
      return dartCode != 0 || widgetsCode != 0 ? 1 : 0;
    }

    // 1. Resolve the input path and read it.
    final inputPath = p.join(
      root,
      (ctx.input.option('input') as String?) ?? 'DESIGN.md',
    );
    if (!FileHelper.fileExists(inputPath)) {
      ctx.output.error('DESIGN.md not found at $inputPath.');
      return 1;
    }

    final spec = DesignMdParser.parse(FileHelper.readFile(inputPath));

    // 2. Run every rule and collect findings.
    final findings = <_Finding>[
      if (spec.parseWarning != null)
        _Finding(_Severity.warning, '', spec.parseWarning!),
      ..._brokenRef(spec),
      ..._missingPrimary(spec),
      ..._unknownKey(spec),
      ..._sectionOrder(spec),
      ..._missingSections(spec),
      ..._orphanedTokens(spec),
      ..._contrastRatio(spec),
    ];

    // 3. Report and decide the exit code on error-severity findings.
    return _report(ctx, findings);
  }

  /// `--dart`: reports every raw colour literal under `lib/` outside the
  /// allowlist as `path:line` and exits 1 on any. DESIGN.md is not read.
  int _lintDart(DowelContext ctx, String root) {
    if (!Directory(p.join(root, 'lib')).existsSync()) {
      ctx.output.error('No lib/ directory under $root; nothing was scanned.');
      return 1;
    }

    final allowlist = DesignTokenAllowlist.load(
      p.join(
        root,
        (ctx.input.option('allowlist') as String?) ?? '.design-token-allowlist',
      ),
    );
    final hits = DesignTokenScanner.scan(root, allowlist);

    if (hits.isEmpty) {
      ctx.output.success('No raw colour literals found outside the allowlist.');
      return 0;
    }

    // Plain `path:line:` lines on stdout, so editors and CI annotators can
    // parse them; `error` would prefix each one with a colour code and a glyph.
    for (final hit in hits) {
      ctx.output.writeln(
        '${hit.path}:${hit.line}: raw colour literal; use a DESIGN.md token.',
      );
    }
    ctx.output.error(
      '${hits.length} raw colour literal(s) found outside the allowlist.',
    );
    return 1;
  }

  /// `--widgets`: reports every native layout widget constructor under the
  /// `--paths` directories outside the `--widget-allowlist` file as
  /// `path:line` and exits 1 on any. DESIGN.md and the `--dart` allowlist are
  /// not read.
  int _lintWidgets(DowelContext ctx, String root) {
    final paths = ((ctx.input.option('paths') as String?) ?? '')
        .split(',')
        .map((path) => path.trim())
        .where((path) => path.isNotEmpty)
        .toList();

    if (!paths.any((path) => Directory(p.join(root, path)).existsSync())) {
      ctx.output.error(
        'None of the scan paths (${paths.join(', ')}) exist under $root; '
        'nothing was scanned.',
      );
      return 1;
    }

    final allowlist = DesignTokenAllowlist.load(
      p.join(
        root,
        (ctx.input.option('widget-allowlist') as String?) ??
            '.design-widget-allowlist',
      ),
    );
    final hits = DesignWidgetScanner.scan(root, paths, allowlist: allowlist);

    if (hits.isEmpty) {
      ctx.output.success('No native layout widgets found in the scan paths.');
      return 0;
    }

    // Plain lines for the same reason as in `_lintDart`.
    for (final hit in hits) {
      final replacement =
          _windReplacements[hit.widget.split('.').first] ??
          'use a Wind className or W widget';
      ctx.output.writeln(
        '${hit.path}:${hit.line}: native ${hit.widget}(...); $replacement, or '
        'mark it // wind: <reason>.',
      );
    }
    ctx.output.error('${hits.length} native widget constructor(s) found.');
    return 1;
  }

  /// broken-ref: every unresolved component reference is an error.
  List<_Finding> _brokenRef(DesignSpec spec) {
    final findings = <_Finding>[];
    for (final entry in spec.components.entries) {
      for (final ref in entry.value.unresolvedRefs) {
        findings.add(
          _Finding(
            _Severity.error,
            'components.${entry.key}',
            'Reference $ref does not resolve to any defined token.',
          ),
        );
      }
    }
    return findings;
  }

  /// missing-primary: colors defined but no `primary`.
  List<_Finding> _missingPrimary(DesignSpec spec) {
    if (spec.colors.isNotEmpty && !spec.colors.containsKey('primary')) {
      return <_Finding>[
        const _Finding(
          _Severity.warning,
          'colors',
          "No 'primary' color defined. The agent will auto-generate key "
              'colors, reducing your control over the palette.',
        ),
      ];
    }
    return const <_Finding>[];
  }

  /// unknown-key: a top-level key within edit distance 2 of a schema key.
  List<_Finding> _unknownKey(DesignSpec spec) {
    final findings = <_Finding>[];
    for (final key in spec.unknownTopLevelKeys) {
      var bestMatch = '';
      var bestDistance = 1 << 30;
      for (final known in DesignMdParser.schemaKeys) {
        final distance = _levenshtein(key.toLowerCase(), known.toLowerCase());
        if (distance < bestDistance) {
          bestDistance = distance;
          bestMatch = known;
        }
      }
      if (bestDistance <= _maxTypoDistance && bestMatch.isNotEmpty) {
        findings.add(
          _Finding(
            _Severity.warning,
            key,
            'Unknown key "$key" - did you mean "$bestMatch"?',
          ),
        );
      }
    }
    return findings;
  }

  /// section-order: the first out-of-order known section pair.
  List<_Finding> _sectionOrder(DesignSpec spec) {
    final orderIndex = <String, int>{
      for (var i = 0; i < _canonicalOrder.length; i++) _canonicalOrder[i]: i,
    };
    final known = spec.sections
        .map((s) => _sectionAliases[s] ?? s)
        .where(orderIndex.containsKey)
        .toList();

    for (var i = 0; i < known.length - 1; i++) {
      final current = orderIndex[known[i]]!;
      final next = orderIndex[known[i + 1]]!;
      if (current > next) {
        return <_Finding>[
          _Finding(
            _Severity.warning,
            'sections',
            "Section '${known[i]}' appears before '${known[i + 1]}', which "
                'is out of order. Expected order: '
                '${_canonicalOrder.join(', ')}',
          ),
        ];
      }
    }
    return const <_Finding>[];
  }

  /// missing-sections: optional spacing / rounded groups absent.
  List<_Finding> _missingSections(DesignSpec spec) {
    final findings = <_Finding>[];
    if (spec.colors.isEmpty) return findings;
    if (spec.spacing.isEmpty) {
      findings.add(
        const _Finding(
          _Severity.info,
          'spacing',
          "No 'spacing' section defined. Layout spacing will fall back to "
              'agent defaults.',
        ),
      );
    }
    if (spec.rounded.isEmpty) {
      findings.add(
        const _Finding(
          _Severity.info,
          'rounded',
          "No 'rounded' section defined. Corner rounding will fall back to "
              'agent defaults.',
        ),
      );
    }
    return findings;
  }

  /// orphaned-tokens: a custom color token never referenced by a component.
  List<_Finding> _orphanedTokens(DesignSpec spec) {
    if (spec.components.isEmpty) return const <_Finding>[];

    // Collect every color value a component resolved to. A reference resolves
    // to the role's light hex (see DesignMdParser symbol table), so match on
    // that to discover which roles are actually in use.
    final referencedHexes = <String>{};
    for (final component in spec.components.values) {
      referencedHexes.addAll(component.resolved.values);
    }

    final referencedFamilies = <String>{};
    for (final entry in spec.colors.entries) {
      if (referencedHexes.contains(entry.value.light)) {
        referencedFamilies.add(_colorFamily(entry.key));
      }
    }

    final findings = <_Finding>[];
    for (final entry in spec.colors.entries) {
      if (referencedHexes.contains(entry.value.light)) continue;
      final family = _colorFamily(entry.key);
      if (referencedFamilies.contains(family)) continue;
      if (_md3Families.contains(family)) continue;
      findings.add(
        _Finding(
          _Severity.warning,
          'colors.${entry.key}',
          "'${entry.key}' is defined but never referenced by any component.",
        ),
      );
    }
    return findings;
  }

  /// contrast-ratio: a component bg/text pair below WCAG AA 4.5:1.
  List<_Finding> _contrastRatio(DesignSpec spec) {
    final findings = <_Finding>[];
    for (final entry in spec.components.entries) {
      final bg = entry.value.resolved['backgroundColor'];
      final text = entry.value.resolved['textColor'];
      if (bg == null || text == null) continue;

      final ratio = DesignContrast.ratio(bg, text);
      if (ratio < DesignContrast.wcagAaMinimum) {
        findings.add(
          _Finding(
            _Severity.warning,
            'components.${entry.key}',
            'textColor ($text) on backgroundColor ($bg) has contrast ratio '
                '${ratio.toStringAsFixed(2)}:1, below the WCAG AA minimum of '
                '${DesignContrast.wcagAaMinimum}:1.',
          ),
        );
      }
    }
    return findings;
  }

  /// Reduces an MD3-style color token name to its family root.
  String _colorFamily(String name) {
    var n = name;
    n = n.replaceFirst(RegExp(r'^on-'), '');
    n = n.replaceFirst(RegExp(r'^inverse-'), '');
    n = n.replaceFirst(RegExp(r'^on-'), '');
    n = n.replaceFirst(RegExp(r'-container.*$'), '');
    n = n.replaceFirst(RegExp(r'-fixed.*$'), '');
    n = n.replaceFirst(
      RegExp(r'-(dim|bright|tint|variant|muted|disabled|subtle)$'),
      '',
    );
    return n;
  }

  /// The classic dynamic-programming Levenshtein edit distance.
  int _levenshtein(String a, String b) {
    if (a == b) return 0;
    if (a.isEmpty) return b.length;
    if (b.isEmpty) return a.length;

    var previous = List<int>.generate(b.length + 1, (i) => i);
    var current = List<int>.filled(b.length + 1, 0);

    for (var i = 0; i < a.length; i++) {
      current[0] = i + 1;
      for (var j = 0; j < b.length; j++) {
        final cost = a[i] == b[j] ? 0 : 1;
        current[j + 1] = <int>[
          current[j] + 1,
          previous[j + 1] + 1,
          previous[j] + cost,
        ].reduce((x, y) => x < y ? x : y);
      }
      final swap = previous;
      previous = current;
      current = swap;
    }
    return previous[b.length];
  }

  /// Prints findings grouped by severity and returns the exit code (nonzero
  /// when any error-severity finding is present).
  int _report(DowelContext ctx, List<_Finding> findings) {
    if (findings.isEmpty) {
      ctx.output.success('DESIGN.md passed all design rules.');
      return 0;
    }

    var errors = 0;
    for (final finding in findings) {
      final prefix = finding.path.isEmpty ? '' : '${finding.path}: ';
      switch (finding.severity) {
        case _Severity.error:
          errors++;
          ctx.output.error('$prefix${finding.message}');
        case _Severity.warning:
          ctx.output.warning('$prefix${finding.message}');
        case _Severity.info:
          ctx.output.info('$prefix${finding.message}');
      }
    }

    if (errors > 0) {
      ctx.output.error('DESIGN.md failed with $errors error(s).');
      return 1;
    }
    ctx.output.info(
      'DESIGN.md passed (with ${findings.length} non-error finding(s)).',
    );
    return 0;
  }
}
