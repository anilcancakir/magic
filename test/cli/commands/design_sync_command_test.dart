import 'dart:io';

import 'package:dowel/dowel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:magic/src/cli/commands/design_sync_command.dart';
import 'package:path/path.dart' as p;

/// A clean DESIGN.md covering every semantic role the emitter maps, plus the
/// brand `primary` color the MaterialColor seed is derived from.
const String _design = '''
---
name: Acme
colors:
  surface:
    light: "#f9f9ff"
    dark: "#0f1419"
  surface-container:
    light: "#f0f3ff"
    dark: "#161b22"
  surface-container-high:
    light: "#e2e8f8"
    dark: "#1d242d"
  fg:
    light: "#151c27"
    dark: "#e6e9f0"
  fg-muted:
    light: "#534434"
    dark: "#9aa4b2"
  fg-disabled:
    light: "#867461"
    dark: "#5b6470"
  primary:
    light: "#7c3aed"
    dark: "#a78bfa"
  on-primary: "#ffffff"
  primary-container:
    light: "#ede9fe"
    dark: "#4c1d95"
  accent:
    light: "#4f46e5"
    dark: "#6366f1"
  border:
    light: "#d8c3ad"
    dark: "#30363d"
  border-subtle:
    light: "#e7eefe"
    dark: "#21262d"
  destructive:
    light: "#ba1a1a"
    dark: "#f87171"
  on-destructive: "#ffffff"
  destructive-container:
    light: "#ffdad6"
    dark: "#7f1d1d"
  success:
    light: "#15803d"
    dark: "#22c55e"
  warning:
    light: "#b45309"
    dark: "#f59e0b"
---

## Colors
''';

/// The Watchools app's DESIGN.md front matter, verbatim: one font family, a
/// `DEFAULT` radius, a numeric-keyed radius scale and a `fontFeature` style.
const String _watchoolsDesign = '''
---
version: alpha
name: Watchools
description: "One client for the media a user already has, from their own servers, shares and IPTV providers. Direction Perde: the artwork sets the room, the interface is white type and glass over it, and desktop behaves like the 10-foot app."
colors:
  surface:
    light: "#F7F7F5"
    dark: "#08080A"
  surface-container:
    light: "#FFFFFF"
    dark: "#121216"
  surface-container-high:
    light: "#EEEEF0"
    dark: "#1C1C22"
  fg:
    light: "#0B0B0D"
    dark: "#FAFAF7"
  fg-muted:
    light: "#5A5A63"
    dark: "#B3B3BA"
  fg-disabled:
    light: "#A6A6AE"
    dark: "#6E6E76"
  primary:
    light: "#0B0B0D"
    dark: "#F5F3EE"
  on-primary:
    light: "#FAFAF7"
    dark: "#0B0B0D"
  primary-container:
    light: "#E7E7EA"
    dark: "#26262C"
  accent:
    light: "#5E6B7D"
    dark: "#8C9AAE"
  border:
    light: "#DCDCE0"
    dark: "#2A2A30"
  border-subtle:
    light: "#ECECEF"
    dark: "#18181D"
  destructive:
    light: "#C42A33"
    dark: "#F2555F"
  on-destructive:
    light: "#FFFFFF"
    dark: "#0B0B0D"
  destructive-container:
    light: "#FDE5E7"
    dark: "#4A1216"
  success:
    light: "#1E8E45"
    dark: "#3FC46B"
  warning:
    light: "#B77400"
    dark: "#F0A93A"
  live:
    light: "#D92D20"
    dark: "#FF3B30"
  recording:
    light: "#D92D20"
    dark: "#FF3B30"
  catchup:
    light: "#0369A1"
    dark: "#30ABE8"
  epg-now:
    light: "#0B0B0D"
    dark: "#F5F3EE"
  focus-ring:
    light: "#1D6FD0"
    dark: "#6FA8FF"
typography:
  display:
    fontFamily: Inter
    fontSize: 56px
    fontWeight: 700
    lineHeight: 60px
    letterSpacing: -0.03em
  headline-lg:
    fontFamily: Inter
    fontSize: 32px
    fontWeight: 700
    lineHeight: 40px
    letterSpacing: -0.025em
  headline-md:
    fontFamily: Inter
    fontSize: 26px
    fontWeight: 600
    lineHeight: 32px
    letterSpacing: -0.02em
  title-lg:
    fontFamily: Inter
    fontSize: 20px
    fontWeight: 600
    lineHeight: 28px
    letterSpacing: -0.01em
  body-lg:
    fontFamily: Inter
    fontSize: 17px
    fontWeight: 400
    lineHeight: 26px
  body-md:
    fontFamily: Inter
    fontSize: 15px
    fontWeight: 400
    lineHeight: 24px
  label-md:
    fontFamily: Inter
    fontSize: 15px
    fontWeight: 600
    lineHeight: 20px
  label-sm:
    fontFamily: Inter
    fontSize: 13px
    fontWeight: 500
    lineHeight: 18px
  metric:
    fontFamily: Inter
    fontSize: 13px
    fontWeight: 500
    lineHeight: 18px
    fontFeature: "tnum"
rounded:
  sm: 4px
  DEFAULT: 8px
  md: 10px
  lg: 14px
  xl: 18px
  2xl: 22px
  3xl: 28px
  full: 9999px
spacing:
  xs: 4px
  sm: 8px
  md: 16px
  lg: 24px
  xl: 32px
  2xl: 48px
  3xl: 64px
  gutter: 64px
  section: 40px
components:
  button-primary:
    backgroundColor: "{colors.primary}"
    textColor: "{colors.on-primary}"
    typography: "{typography.label-md}"
    rounded: "{rounded.lg}"
    height: 56px
    padding: 28px
---

## Overview
''';

/// A DESIGN.md with three families: `Inter` is the `body-*` family (so it takes
/// `sans` although it is not the first style's), `Lora` has a letters-only
/// slug, `Playfair Display` has a hyphenated one, and one style carries a
/// `fontFeature` that has no wind class.
const String _multiFamilyDesign = '''
---
name: Multi
colors:
  primary: "#112233"
typography:
  headline-md:
    fontFamily: Lora
    fontSize: 26px
    fontWeight: 600
    lineHeight: 32px
  hero:
    fontFamily: Playfair Display
    fontSize: 48px
    fontWeight: 800
    lineHeight: 52px
  body-md:
    fontFamily: Inter
    fontSize: 15px
    fontWeight: 400
    lineHeight: 24px
    fontFeature: "ss01"
---
''';

DowelContext _ctx(List<String> args) {
  final parser = ArgParser()
    ..addOption('input')
    ..addOption('output');
  final input = ArgvInput.parse(parser, args);
  return DowelContext.bare(input, BufferedOutput());
}

void main() {
  group('DesignSyncCommand metadata', () {
    final cmd = DesignSyncCommand();

    test('declares name design:sync', () {
      expect(cmd.name, 'design:sync');
    });

    test('declares CommandBoot.none', () {
      expect(cmd.boot, CommandBoot.none);
    });

    test('extends DowelCommand', () {
      expect(cmd, isA<DowelCommand>());
    });
  });

  group('DesignSyncCommand.handle()', () {
    late Directory root;
    late String inputPath;
    late String outputPath;

    setUp(() {
      root = Directory.systemTemp.createTempSync('design_sync_');
      inputPath = p.join(root.path, 'DESIGN.md');
      outputPath = p.join(root.path, 'lib', 'config', 'wind_theme.g.dart');
      File(inputPath).writeAsStringSync(_design);
    });

    tearDown(() {
      if (root.existsSync()) root.deleteSync(recursive: true);
    });

    Future<String> run() async {
      final cmd = DesignSyncCommand(projectRoot: root.path);
      final code = await cmd.handle(
        _ctx(<String>[
          '--input=DESIGN.md',
          '--output=lib/config/wind_theme.g.dart',
        ]),
      );
      expect(code, 0);
      return File(outputPath).readAsStringSync();
    }

    test('emits the 17 property-prefixed alias keys from Step 7', () async {
      final generated = await run();

      const keys = <String>[
        'bg-surface',
        'bg-surface-container',
        'bg-surface-container-high',
        'text-fg',
        'text-fg-muted',
        'text-fg-disabled',
        'bg-primary',
        'text-on-primary',
        'bg-primary-container',
        'bg-accent',
        'border-color-border',
        'border-color-border-subtle',
        'bg-destructive',
        'text-on-destructive',
        'bg-destructive-container',
        'bg-success',
        'bg-warning',
      ];
      for (final key in keys) {
        expect(generated, contains("'$key':"), reason: 'missing alias $key');
      }
    });

    test('emits arbitrary-hex light+dark pairs for a surface role', () async {
      final generated = await run();

      expect(
        generated,
        contains("'bg-surface': 'bg-[#f9f9ff] dark:bg-[#0f1419]'"),
      );
      expect(
        generated,
        contains("'text-fg': 'text-[#151c27] dark:text-[#e6e9f0]'"),
      );
      expect(
        generated,
        contains(
          "'border-color-border': 'border-[#d8c3ad] dark:border-[#30363d]'",
        ),
      );
    });

    test('emits a brand primary MaterialColor with a 50-900 ramp', () async {
      final generated = await run();

      expect(generated, contains('MaterialColor('));
      for (final shade in <int>[
        50,
        100,
        200,
        300,
        400,
        500,
        600,
        700,
        800,
        900,
      ]) {
        expect(generated, contains('$shade:'), reason: 'missing shade $shade');
      }
      // The 500 shade is seeded from the primary light hex (#7c3aed).
      expect(generated, contains('0xFF7C3AED'));
    });

    test('exposes the aliases map and brand color as a public API', () async {
      final generated = await run();

      expect(generated, contains('Map<String, String>'));
      expect(generated, contains("'primary'"));
    });

    test('is idempotent: byte-identical output on re-run', () async {
      final first = await run();
      final second = await run();

      expect(second, first);
    });

    test('writes atomically with no .tmp leftover', () async {
      await run();

      expect(File('$outputPath.tmp').existsSync(), isFalse);
    });

    test(
      'a colour-only DESIGN.md generates only the colour declarations',
      () async {
        final generated = await run();

        expect(
          generated,
          File('test/fixtures/design_sync/colour_only_theme.txt')
              .readAsStringSync(),
        );
        expect(generated, isNot(contains('designBorderRadius')));
        expect(generated, isNot(contains('designFontFamilies')));
        expect(generated, isNot(contains('designTypographyAliases')));
      },
    );
  });

  group('DesignSyncCommand.handle() token families', () {
    late Directory root;
    late String outputPath;

    setUp(() {
      root = Directory.systemTemp.createTempSync('design_sync_tokens_');
      outputPath = p.join(root.path, 'lib', 'config', 'wind_theme.g.dart');
    });

    tearDown(() {
      if (root.existsSync()) root.deleteSync(recursive: true);
    });

    Future<String> run(String design) async {
      File(p.join(root.path, 'DESIGN.md')).writeAsStringSync(design);
      final code = await DesignSyncCommand(projectRoot: root.path).handle(
        _ctx(<String>[
          '--input=DESIGN.md',
          '--output=lib/config/wind_theme.g.dart',
        ]),
      );
      expect(code, 0);
      return File(outputPath).readAsStringSync();
    }

    test('emits the rounded scale as designBorderRadius', () async {
      final generated = await run(_watchoolsDesign);

      expect(
        generated,
        contains(
          'const Map<String, double> designBorderRadius = <String, double>{\n'
          "  'sm': 4.0,\n"
          "  'DEFAULT': 8.0,\n"
          "  'md': 10.0,\n"
          "  'lg': 14.0,\n"
          "  'xl': 18.0,\n"
          "  '2xl': 22.0,\n"
          "  '3xl': 28.0,\n"
          "  'full': 9999.0,\n"
          '};\n',
        ),
      );
    });

    test('maps a single font family to sans', () async {
      final generated = await run(_watchoolsDesign);

      expect(
        generated,
        contains(
          'const Map<String, String> designFontFamilies = <String, String>{\n'
          "  'sans': 'Inter',\n"
          '};\n',
        ),
      );
    });

    test('emits one type-<style> alias per typography style', () async {
      final generated = await run(_watchoolsDesign);

      expect(
        generated,
        contains(
          "  'type-headline-md':\n"
          "      'text-[26px] leading-[32px] font-semibold tracking-[-0.02em]',\n",
        ),
      );
      expect(
        generated,
        contains(
          "  'type-display': "
          "'text-[56px] leading-[60px] font-bold tracking-[-0.03em]',\n",
        ),
      );
      expect(
        generated,
        contains(
          "  'type-body-md': 'text-[15px] leading-[24px] font-normal',\n",
        ),
      );
      expect(generated, contains("const Map<String, String> designTypography"));
      expect(
        RegExp(r"^  'type-", multiLine: true).allMatches(generated),
        hasLength(9),
      );
    });

    test('maps the tnum font feature to tabular-nums', () async {
      final generated = await run(_watchoolsDesign);

      expect(
        generated,
        contains(
          "  'type-metric': 'text-[13px] leading-[18px] font-medium tabular-nums',\n",
        ),
      );
    });

    test(
      'keeps the colour output of a DESIGN.md that has the new blocks',
      () async {
        final generated = await run(_watchoolsDesign);

        expect(
          generated,
          contains("'bg-surface': 'bg-[#F7F7F5] dark:bg-[#08080A]'"),
        );
        expect(generated, contains('0xFF0B0B0D'));
      },
    );

    test('wraps a map entry past 80 columns after its colon', () async {
      final generated = await run(_watchoolsDesign);

      expect(
        generated,
        contains(
          "  'type-headline-lg':\n"
          "      'text-[32px] leading-[40px] font-bold tracking-[-0.025em]',\n",
        ),
      );
    });

    test('emits designColors in the shape dart format keeps', () async {
      final generated = await run(_watchoolsDesign);

      expect(
        generated,
        contains(
          'final Map<String, MaterialColor> designColors = '
          '<String, MaterialColor>{\n'
          "  'primary': MaterialColor(0xFF0B0B0D, <int, Color>{\n"
          '    50: Color(0xFFEBEBEC),\n',
        ),
      );
      expect(generated, contains('    900: Color(0xFF060607),\n  }),\n};\n'));
    });

    for (final (name, design) in <(String, String)>[
      ('a colour-only DESIGN.md', _design),
      ('the Watchools DESIGN.md', _watchoolsDesign),
      ('a multi-family DESIGN.md', _multiFamilyDesign),
    ]) {
      test('dart format leaves the output of $name unchanged', () async {
        await run(design);

        final result = await Process.run('dart', <String>[
          'format',
          '--output=none',
          '--set-exit-if-changed',
          outputPath,
        ]);

        expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
      });
    }

    test('is idempotent with every token family', () async {
      final first = await run(_watchoolsDesign);
      final second = await run(_watchoolsDesign);

      expect(second, first);
    });

    test(
      'gives sans to the body family and a slug key to the others',
      () async {
        final generated = await run(_multiFamilyDesign);

        expect(
          generated,
          contains(
            'const Map<String, String> designFontFamilies = <String, String>{\n'
            "  'sans': 'Inter',\n"
            "  'lora': 'Lora',\n"
            "  'playfair-display': 'Playfair Display',\n"
            '};\n',
          ),
        );
        expect(
          generated,
          contains(
            "  'type-headline-md': "
            "'text-[26px] leading-[32px] font-semibold font-lora',\n",
          ),
        );
        expect(
          generated,
          contains(
            "  'type-body-md': 'text-[15px] leading-[24px] font-normal',\n",
          ),
        );
      },
    );

    test('skips what wind cannot express and says so in a comment', () async {
      final generated = await run(_multiFamilyDesign);

      expect(
        generated,
        contains(
          '  // type-body-md: fontFeature "ss01" has no wind class; skipped.\n',
        ),
      );
      expect(
        generated,
        contains('  // type-hero: no font class for "Playfair Display"'),
      );
      expect(
        generated,
        contains(
          "  'type-hero': 'text-[48px] leading-[52px] font-extrabold',\n",
        ),
      );
    });
  });
}
