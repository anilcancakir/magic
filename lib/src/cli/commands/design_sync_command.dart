import 'dart:io';

import 'package:dowel/dowel.dart';
import 'package:path/path.dart' as p;

import '../helpers/design_md_parser.dart';

/// `design:sync`: regenerates a wind theme source file from a `DESIGN.md`.
///
/// DESIGN.md is the single source of truth for the app theme. This command
/// parses its front-matter color roles (each carrying a single-file `dark:`
/// overlay), maps them onto the 17 property-prefixed wind alias keys (the
/// `MagicStarterTokens.defaultAliases` contract), and emits a Dart source file
/// exposing:
///
/// - a `Map<String, String>` of arbitrary-hex light+dark alias pairs
///   (`'bg-surface': 'bg-[#f9f9ff] dark:bg-[#0f1419]'`), drop-in compatible
///   with `WindThemeData(aliases: ...)`, and
/// - a brand `primary` [MaterialColor] with a generated 50-900 ramp seeded from
///   the DESIGN.md `primary` light hex, for `WindThemeData.toThemeData()`
///   Material interop.
///
/// When the DESIGN.md carries the block, three more maps follow (a block that
/// is absent emits nothing, so a colour-only DESIGN.md generates exactly the
/// two declarations above):
///
/// - `designBorderRadius` (`Map<String, double>`) from `rounded:`, keyed like
///   `WindThemeData.borderRadius` (`sm`, `DEFAULT`, `2xl`, `full`). Only `px`
///   values are read.
/// - `designFontFamilies` (`Map<String, String>`) from the distinct
///   `fontFamily` values of `typography:`. A single family takes the `sans`
///   key. With several, the family of the `body-*` styles (else of the first
///   style) takes `sans` and every other one is keyed by its lowercase,
///   hyphenated name (`Playfair Display` is `playfair-display`). A family
///   whose key would be `sans`, empty or already taken is left out and named
///   in a comment, since a duplicate key would not compile in a `const` map.
/// - `designTypographyAliases` (`Map<String, String>`), one alias per style
///   keyed `type-<style>`. The value uses only utilities wind's parser reads:
///   `text-[26px]` and `leading-[32px]` (wind reads a bare number as logical
///   pixels, so a `rem` value is converted at 16px per rem and any other unit,
///   a unitless line height included, is not expressible), a named weight
///   (`font-semibold`, 100 to 900 only), `tracking-[-0.02em]` (wind reads the
///   em unit, so it is kept as written), `tabular-nums` for
///   `fontFeature: tnum` and `font-<key>` for a family that is not `sans`.
///   Wind reads `font-<key>` with letters only, so a hyphenated or numbered
///   key gets no class, and neither does a weight name such as `black`,
///   which wind reads as a weight. Every value that cannot be expressed is left out and
///   named in a comment beside the alias, as
///   `// type-<style>: <property> "<value>" not expressible in wind`.
///
/// The emission keys are property-prefixed (`bg-surface`, `text-fg`,
/// `border-color-border`) and NOT bare role names: wind's alias expander only
/// expands a whole unprefixed token that exactly matches an alias key.
///
/// The generated file is written atomically (`.tmp` + rename) and is a pure
/// function of the DESIGN.md, so re-running on an unchanged input is
/// byte-identical (idempotent). It is emitted in the shape `dart format`
/// produces, so a consumer's format check leaves it unchanged.
class DesignSyncCommand extends DowelCommand {
  /// Creates a [DesignSyncCommand].
  ///
  /// @param projectRoot  Override for project-root resolution; defaults to
  ///                      [FileHelper.findProjectRoot]. Used by tests to run
  ///                      against a temp directory.
  DesignSyncCommand({String? projectRoot}) : _projectRootOverride = projectRoot;

  final String? _projectRootOverride;

  /// DESIGN.md color role name -> (wind alias key, wind utility prefix).
  ///
  /// The order is the stable emission order of the generated alias map. A role
  /// absent from the DESIGN.md is simply skipped (the consumer's
  /// [DesignSyncCommand] does not fabricate values for missing roles).
  static const List<_AliasMapping> _aliasMappings = <_AliasMapping>[
    _AliasMapping('surface', 'bg-surface', 'bg'),
    _AliasMapping('surface-container', 'bg-surface-container', 'bg'),
    _AliasMapping('surface-container-high', 'bg-surface-container-high', 'bg'),
    _AliasMapping('fg', 'text-fg', 'text', altRole: 'on-surface'),
    _AliasMapping('fg-muted', 'text-fg-muted', 'text'),
    _AliasMapping('fg-disabled', 'text-fg-disabled', 'text'),
    _AliasMapping('primary', 'bg-primary', 'bg'),
    _AliasMapping('on-primary', 'text-on-primary', 'text'),
    _AliasMapping('primary-container', 'bg-primary-container', 'bg'),
    _AliasMapping('accent', 'bg-accent', 'bg'),
    _AliasMapping('border', 'border-color-border', 'border'),
    _AliasMapping('border-subtle', 'border-color-border-subtle', 'border'),
    _AliasMapping('destructive', 'bg-destructive', 'bg'),
    _AliasMapping('on-destructive', 'text-on-destructive', 'text'),
    _AliasMapping('destructive-container', 'bg-destructive-container', 'bg'),
    _AliasMapping('success', 'bg-success', 'bg'),
    _AliasMapping('warning', 'bg-warning', 'bg'),
  ];

  /// DESIGN.md `fontWeight` -> wind's named weight utility.
  static const Map<int, String> _weightClasses = <int, String>{
    100: 'font-thin',
    200: 'font-extralight',
    300: 'font-light',
    400: 'font-normal',
    500: 'font-medium',
    600: 'font-semibold',
    700: 'font-bold',
    800: 'font-extrabold',
    900: 'font-black',
  };

  /// DESIGN.md `fontFeature` -> wind utility. Wind accepts `tabular-nums` as
  /// an inert token today; it is emitted so the intent survives in the class.
  static const Map<String, String> _featureClasses = <String, String>{
    'tnum': 'tabular-nums',
  };

  /// A `text-[...]` / `leading-[...]` source value in `px` or `rem`.
  static final RegExp _lengthPattern = RegExp(r'^(\d*\.?\d+)(px|rem)$');

  /// Logical pixels per `rem`: wind strips the unit and reads the number as
  /// pixels, so a `rem` value has to be converted before it is emitted.
  static const double _pixelsPerRem = 16;

  /// A `tracking-[...]` value: wind reads `px` and `em`, signed.
  static final RegExp _trackingPattern = RegExp(r'^-?\d*\.?\d+(px|em)$');

  /// The largest magnitude a length is written with: beyond it a double no
  /// longer holds every integer, wind may read the value as `Infinity`, and
  /// `truncate()` clamps or throws.
  static const double _maxLength = 9007199254740991;

  /// Whether [value] is a length design:sync can write as given.
  static bool _inRange(double value) =>
      value.isFinite && value.abs() <= _maxLength;

  /// Whether the number leading [value] (`-0.02em`, `24px`) is [_inRange].
  static bool _numberInRange(String value) => _inRange(
    double.parse(RegExp(r'^-?\d*\.?\d+').firstMatch(value)!.group(0)!),
  );

  /// A `rounded` value, in logical pixels.
  static final RegExp _radiusPattern = RegExp(r'^(\d*\.?\d+)px$');

  /// The only family keys wind's `font-<key>` utility can address.
  static final RegExp _classFamilyKey = RegExp(r'^[a-z]+$');

  /// The weight names behind `_weightClasses` (`font-black` is `black`): wind
  /// reads `font-<name>` as a weight before it reads it as a family.
  static final Set<String> _weightNames = <String>{
    for (final utility in _weightClasses.values)
      utility.substring('font-'.length),
  };

  @override
  String get signature =>
      'design:sync '
      '{--input=DESIGN.md : Path to the DESIGN.md source, relative to the project root} '
      '{--output=lib/config/wind_theme.g.dart : Path for the generated wind theme file}';

  @override
  String get description =>
      'Generate the wind theme (semantic aliases + brand seed) from DESIGN.md.';

  @override
  CommandBoot get boot => CommandBoot.none;

  @override
  Future<int> handle(DowelContext ctx) async {
    // 1. Resolve the input/output paths under the host project root.
    final root = _projectRootOverride ?? FileHelper.findProjectRoot();
    final inputPath = p.join(
      root,
      (ctx.input.option('input') as String?) ?? 'DESIGN.md',
    );
    final outputPath = p.join(
      root,
      (ctx.input.option('output') as String?) ?? 'lib/config/wind_theme.g.dart',
    );

    if (!FileHelper.fileExists(inputPath)) {
      ctx.output.error('DESIGN.md not found at $inputPath.');
      return 1;
    }

    // 2. Parse the DESIGN.md into the shared spec model.
    final spec = DesignMdParser.parse(FileHelper.readFile(inputPath));
    if (!spec.hasFrontMatter) {
      ctx.output.error(
        'DESIGN.md has no parseable YAML front matter; nothing to emit.',
      );
      return 1;
    }
    if (!spec.colors.containsKey('primary')) {
      ctx.output.error(
        "DESIGN.md defines no 'primary' color; a brand seed is required.",
      );
      return 1;
    }

    // 3. Render the theme source (pure function of the spec) and write it
    //    atomically so open editors never observe a partial file.
    final source = _renderTheme(spec);
    final outFile = File(outputPath);
    if (!outFile.parent.existsSync()) {
      outFile.parent.createSync(recursive: true);
    }
    final tmpPath = '$outputPath.tmp';
    File(tmpPath).writeAsStringSync(source);
    File(tmpPath).renameSync(outputPath);

    ctx.output.success(
      'Synced wind theme from ${p.relative(inputPath, from: root)} -> '
      '${p.relative(outputPath, from: root)}',
    );
    return 0;
  }

  /// Renders the generated wind theme Dart source.
  ///
  /// Pure: no I/O, no clock reads, so the output is fully determined by [spec]
  /// (the idempotence guarantee).
  String _renderTheme(DesignSpec spec) {
    final buf = StringBuffer()
      ..writeln('// GENERATED: do not edit by hand.')
      ..writeln('// Regenerate via: dart run magic:dowel design:sync')
      ..writeln('//')
      ..writeln('// Source of truth: DESIGN.md')
      ..writeln()
      ..writeln("import 'package:material_ui/material_ui.dart';")
      ..writeln()
      ..writeln('/// Semantic wind alias map generated from DESIGN.md.')
      ..writeln('///')
      ..writeln('/// Drop-in for `WindThemeData(aliases: designAliases)`; the')
      ..writeln('/// keys match the magic_starter token contract.')
      ..writeln('const Map<String, String> designAliases = <String, String>{');

    for (final mapping in _aliasMappings) {
      final color =
          spec.colors[mapping.role] ??
          (mapping.altRole != null ? spec.colors[mapping.altRole!] : null);
      if (color == null) continue;

      final light = '${mapping.prefix}-[${color.light}]';
      final dark = 'dark:${mapping.prefix}-[${color.dark}]';
      buf.writeln(_stringEntry(mapping.aliasKey, _escape('$light $dark')));
    }
    buf
      ..writeln('};')
      ..writeln()
      ..writeln('/// The brand `primary` color with a generated 50-900 ramp.')
      ..writeln('///')
      ..writeln(
        '/// Seeded from the DESIGN.md `primary` light hex; consumed by',
      )
      ..writeln('/// `WindThemeData.toThemeData()` Material interop.')
      ..writeln(
        'final Map<String, MaterialColor> designColors = '
        '<String, MaterialColor>{',
      );

    final primary = spec.colors['primary']!.light;
    buf
      ..writeln("  'primary': ${_renderMaterialColor(primary)},")
      ..writeln('};');

    // 4. Token families that exist only when their DESIGN.md block does.
    final familyKeys = _resolveFamilyKeys(spec.typography);
    _writeBorderRadius(buf, spec.rounded);
    _writeFontFamilies(buf, familyKeys);
    _writeTypographyAliases(buf, spec.typography, familyKeys);

    return buf.toString();
  }

  /// Writes `designBorderRadius`; nothing when no `rounded` value is in `px`.
  /// A value out of [_inRange] is left out and named in a comment; a block
  /// with only such values emits a map holding just the comments.
  void _writeBorderRadius(StringBuffer buf, Map<String, String> rounded) {
    final radii = <String, double>{};
    final notes = <String>[];
    for (final entry in rounded.entries) {
      final match = _radiusPattern.firstMatch(entry.value.trim());
      if (match == null) continue;

      final radius = double.parse(match.group(1)!);
      if (_inRange(radius)) {
        radii[entry.key] = radius;
      } else {
        notes.add(
          '  // rounded ${_showLineBreaks(entry.key)}: '
          '"${entry.value.trim()}" out of range',
        );
      }
    }
    if (radii.isEmpty && notes.isEmpty) return;

    buf
      ..writeln()
      ..writeln(
        '/// Border radius scale generated from the DESIGN.md `rounded`.',
      )
      ..writeln('///')
      ..writeln(
        '/// Keys follow `WindThemeData.borderRadius` (`sm`, `DEFAULT`,',
      )
      ..writeln('/// `2xl`, `full`); drop-in for')
      ..writeln('/// `WindThemeData(borderRadius: designBorderRadius)`.')
      ..writeln(
        'const Map<String, double> designBorderRadius = <String, double>{',
      );
    for (final entry in radii.entries) {
      buf.writeln("  '${_escape(entry.key)}': ${entry.value},");
    }
    notes.forEach(buf.writeln);
    buf.writeln('};');
  }

  /// Maps each distinct `fontFamily` to its `designFontFamilies` key, `sans`
  /// first. Empty when no typography style names a family.
  ///
  /// A single family is `sans`. With several, the family of the first `body-*`
  /// style (else the first style's) is `sans` and the others take a lowercase,
  /// hyphenated slug of their name. A family whose slug is `sans`, empty or
  /// already taken maps to null: it gets no key, because a duplicate key is a
  /// compile error in a `const` map.
  Map<String, String?> _resolveFamilyKeys(
    Map<String, Map<String, String>> typography,
  ) {
    final families = <String>{
      for (final style in typography.values)
        if (style['fontFamily']?.trim().isNotEmpty ?? false)
          style['fontFamily']!.trim(),
    }.toList();
    if (families.isEmpty) return const <String, String?>{};

    final bodyStyle = typography.entries
        .where(
          (e) =>
              e.key.startsWith('body-') &&
              (e.value['fontFamily']?.trim().isNotEmpty ?? false),
        )
        .firstOrNull;
    final sans = bodyStyle?.value['fontFamily']!.trim() ?? families.first;

    final keys = <String, String?>{sans: 'sans'};
    final taken = <String>{'sans'};
    for (final family in families) {
      if (family == sans) continue;

      final slug = _slug(family);
      keys[family] = slug.isEmpty || !taken.add(slug) ? null : slug;
    }

    return keys;
  }

  /// Lowercases [family] and hyphenates every run of non-alphanumerics.
  String _slug(String family) => family
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');

  /// Writes `designFontFamilies`; nothing when [familyKeys] is empty.
  void _writeFontFamilies(StringBuffer buf, Map<String, String?> familyKeys) {
    if (familyKeys.isEmpty) return;

    buf
      ..writeln()
      ..writeln('/// Font families generated from the DESIGN.md `typography`.')
      ..writeln('///')
      ..writeln(
        '/// The body family (the `body-*` styles, else the first style)',
      )
      ..writeln('/// takes the `sans` key; every other family is keyed by its')
      ..writeln('/// lowercase, hyphenated name; a family with no free key is')
      ..writeln('/// named in a comment. Drop-in for')
      ..writeln('/// `WindThemeData(fontFamilies: designFontFamilies)`.')
      ..writeln(
        'const Map<String, String> designFontFamilies = <String, String>{',
      );
    for (final entry in familyKeys.entries) {
      final key = entry.value;
      if (key == null) {
        buf.writeln(
          '  // font family "${_showLineBreaks(entry.key)}": no free key',
        );
        continue;
      }
      buf.writeln(_stringEntry(_escape(key), _escape(entry.key)));
    }
    buf.writeln('};');
  }

  /// Writes `designTypographyAliases`; nothing when no style yields a class.
  void _writeTypographyAliases(
    StringBuffer buf,
    Map<String, Map<String, String>> typography,
    Map<String, String?> familyKeys,
  ) {
    final body = StringBuffer();
    for (final entry in typography.entries) {
      final (:classes, :notes) = _typographyClasses(entry.value, familyKeys);
      for (final note in notes) {
        body.writeln(
          '  // type-${_showLineBreaks(entry.key)}: '
          '${_showLineBreaks(note)}',
        );
      }
      if (classes.isEmpty) continue;
      body.writeln(
        _stringEntry(_escape('type-${entry.key}'), classes.join(' ')),
      );
    }
    if (body.isEmpty) return;

    buf
      ..writeln()
      ..writeln('/// Wind aliases generated from the DESIGN.md `typography`.')
      ..writeln('///')
      ..writeln('/// One `type-<style>` alias per style, built only from')
      ..writeln(
        '/// utilities wind reads: an arbitrary size and line height, a',
      )
      ..writeln(
        '/// named weight, em letter spacing and the `font-<key>` class',
      )
      ..writeln('/// of a family other than `sans`. Merge into')
      ..writeln('/// `WindThemeData(aliases: ...)`.')
      ..writeln(
        'const Map<String, String> designTypographyAliases = '
        '<String, String>{',
      )
      ..write(body)
      ..writeln('};');
  }

  /// The wind classes of one typography [style] plus a note for each property
  /// wind cannot express (left out of the classes).
  ({List<String> classes, List<String> notes}) _typographyClasses(
    Map<String, String> style,
    Map<String, String?> familyKeys,
  ) {
    final classes = <String>[];
    final notes = <String>[];

    // Adds the utility [toClass] derives from the style's [property], or a
    // note when the property is present and [toClass] has none for it.
    void express(String property, String? Function(String value) toClass) {
      final value = style[property]?.trim();
      if (value == null) return;

      final utility = toClass(value);
      if (utility == null) {
        notes.add('$property "$value" not expressible in wind');
      } else {
        classes.add(utility);
      }
    }

    express('fontSize', (v) => _lengthClass('text', v));
    express('lineHeight', (v) => _lengthClass('leading', v));
    express('fontWeight', (v) => _weightClasses[int.tryParse(v)]);
    express(
      'letterSpacing',
      (v) => _trackingPattern.hasMatch(v) && _numberInRange(v)
          ? 'tracking-[$v]'
          : null,
    );

    final family = style['fontFamily']?.trim();
    if (family != null && family.isNotEmpty) {
      final familyKey = familyKeys[family];
      if (familyKey == null) {
        notes.add('no font class for "$family": it has no free family key.');
      } else if (familyKey != 'sans') {
        if (_weightNames.contains(familyKey)) {
          notes.add(
            'no font class for "$family": wind reads font-$familyKey as a '
            'weight.',
          );
        } else if (_classFamilyKey.hasMatch(familyKey)) {
          classes.add('font-$familyKey');
        } else {
          notes.add(
            'no font class for "$family": wind reads font-<key> with letters '
            'only.',
          );
        }
      }
    }

    express('fontFeature', (v) => _featureClasses[v]);

    return (classes: classes, notes: notes);
  }

  /// The `<prefix>-[<px>]` utility for a `px` or `rem` [value] (`1.5rem` is
  /// `24px`), or null for any other unit and for a length out of
  /// [_inRange].
  String? _lengthClass(String prefix, String value) {
    final match = _lengthPattern.firstMatch(value);
    if (match == null) return null;
    if (match.group(2) == 'px') {
      return _numberInRange(value) ? '$prefix-[$value]' : null;
    }

    final pixels = double.parse(match.group(1)!) * _pixelsPerRem;
    if (!_inRange(pixels)) return null;

    final text = pixels == pixels.truncateToDouble()
        ? pixels.truncate().toString()
        : pixels.toString();

    return '$prefix-[${text}px]';
  }

  /// One `'key': 'value',` map entry, wrapped after the colon when it would
  /// pass 80 columns: the shape `dart format` leaves unchanged.
  String _stringEntry(String key, String value) {
    final line = "  '$key': '$value',";
    if (line.length <= 80) return line;

    return "  '$key':\n      '$value',";
  }

  /// Escapes [value] for a single-quoted Dart string literal.
  String _escape(String value) => _showLineBreaks(
    value
        .replaceAll(r'\', r'\\')
        .replaceAll("'", r"\'")
        .replaceAll(r'$', r'\$'),
  );

  /// Writes each CR and LF of [text] as `\r` and `\n`, so the value stays on
  /// the one line of a string literal or a `//` comment that carries it.
  String _showLineBreaks(String text) =>
      text.replaceAll('\r', r'\r').replaceAll('\n', r'\n');

  /// Renders a [MaterialColor] literal with a 50-900 ramp generated from the
  /// seed [hex], mirroring the ramp shape used by the starter install command.
  String _renderMaterialColor(String hex) {
    final rgb = _hexToRgb(hex);
    final seed = 0xFF000000 | (rgb[0] << 16) | (rgb[1] << 8) | rgb[2];

    // Tint towards white for light shades, shade towards black for dark ones.
    // 500 is the seed itself; this keeps the brand hue recognizable across the
    // ramp without depending on a color-science package.
    const ramp = <int, double>{
      50: 0.92,
      100: 0.84,
      200: 0.66,
      300: 0.48,
      400: 0.26,
      500: 0.0,
      600: -0.12,
      700: -0.24,
      800: -0.36,
      900: -0.48,
    };

    final buf = StringBuffer()
      ..writeln(
        'MaterialColor(0x${seed.toRadixString(16).toUpperCase().padLeft(8, '0')}, '
        '<int, Color>{',
      );
    for (final entry in ramp.entries) {
      final shade = _applyTint(rgb, entry.value);
      final argb = 0xFF000000 | (shade[0] << 16) | (shade[1] << 8) | shade[2];
      buf.writeln(
        '    ${entry.key}: Color(0x${argb.toRadixString(16).toUpperCase().padLeft(8, '0')}),',
      );
    }
    buf.write('  })');
    return buf.toString();
  }

  /// Tints [rgb] towards white (positive [factor]) or black (negative).
  List<int> _applyTint(List<int> rgb, double factor) {
    int channel(int c) {
      if (factor >= 0) {
        return (c + (255 - c) * factor).round().clamp(0, 255);
      }
      return (c * (1 + factor)).round().clamp(0, 255);
    }

    return <int>[channel(rgb[0]), channel(rgb[1]), channel(rgb[2])];
  }

  /// Parses a `#RGB` / `#RRGGBB` string into `[r, g, b]`; defaults to black on
  /// a malformed value (the lint pass is responsible for rejecting bad hex).
  List<int> _hexToRgb(String hex) {
    var body = hex.trim().toLowerCase().replaceFirst('#', '');
    if (body.length == 3) {
      body = '${body[0]}${body[0]}${body[1]}${body[1]}${body[2]}${body[2]}';
    }
    if (body.length != 6 || !RegExp(r'^[0-9a-f]{6}$').hasMatch(body)) {
      return <int>[0, 0, 0];
    }
    return <int>[
      int.parse(body.substring(0, 2), radix: 16),
      int.parse(body.substring(2, 4), radix: 16),
      int.parse(body.substring(4, 6), radix: 16),
    ];
  }
}

/// Maps a DESIGN.md color role onto a wind alias key + utility prefix.
class _AliasMapping {
  const _AliasMapping(this.role, this.aliasKey, this.prefix, {this.altRole});

  /// The DESIGN.md role name (e.g. `surface`).
  final String role;

  /// An alternative role name accepted when [role] is absent (e.g. `on-surface`
  /// satisfies the `text-fg` key).
  final String? altRole;

  /// The wind alias key (e.g. `bg-surface`).
  final String aliasKey;

  /// The wind utility prefix used for both the light and `dark:` token
  /// (`bg`, `text`, or `border`).
  final String prefix;
}
