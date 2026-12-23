import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:magic/src/cli/helpers/design_token_scanner.dart';
import 'package:magic/src/cli/helpers/design_widget_scanner.dart';
import 'package:path/path.dart' as p;

/// Writes [content] to [relativePath] under [root], creating directories.
void _write(Directory root, String relativePath, String content) {
  File(p.join(root.path, relativePath))
    ..createSync(recursive: true)
    ..writeAsStringSync(content);
}

void main() {
  group('DesignWidgetScanner.scan', () {
    late Directory root;

    setUp(() {
      root = Directory.systemTemp.createTempSync('design_widget_scanner_');
    });

    tearDown(() {
      if (root.existsSync()) root.deleteSync(recursive: true);
    });

    /// Scans `lib/ui` and renders each hit as `line:Widget`.
    List<String> scanUi(String content) {
      _write(root, 'lib/ui/a.dart', content);

      return DesignWidgetScanner.scan(root.path, const <String>[
        'lib/ui',
      ]).map((hit) => '${hit.line}:${hit.widget}').toList();
    }

    for (final widget in <String>[
      'Padding',
      'SizedBox',
      'Row',
      'Column',
      'Center',
      'Align',
      'Expanded',
      'Flexible',
      'Spacer',
      'ConstrainedBox',
      'DecoratedBox',
      'Stack',
      'Positioned',
      'Container',
      'Text',
      'Icon',
      'Opacity',
      'Flex',
      'Wrap',
      'FractionallySizedBox',
    ]) {
      test('flags $widget( as a native layout widget', () {
        expect(scanUi('final w = $widget(child: x);\n'), <String>['1:$widget']);
      });
    }

    test('flags Flex, Wrap and FractionallySizedBox through const, a tear-off '
        'and an import prefix', () {
      expect(
        scanUi(
          "import 'package:flutter/widgets.dart' as w;\n"
          'final a = const Wrap(children: x);\n'
          'final b = items.map(Flex.new);\n'
          'final c = w.FractionallySizedBox(widthFactor: 0.5);\n',
        ),
        <String>['2:Wrap', '3:Flex.new', '4:FractionallySizedBox'],
      );
    });

    test('exempts Flex, Wrap and FractionallySizedBox marked // wind:', () {
      expect(
        scanUi(
          '// wind: a run alignment Wind has no class for\n'
          'final a = Wrap(children: x);\n'
          'final b = Flex(direction: axis); // wind: axis from a stream\n'
          'final c = FractionallySizedBox(widthFactor: v); // wind: animated\n',
        ),
        isEmpty,
      );
    });

    for (final identifier in <String>[
      'Flexbox(child: x)',
      'WrapAlignment.start',
      'WWrap(x)',
      'AnimatedFractionallySizedBox(widthFactor: v)',
    ]) {
      test('does not flag $identifier', () {
        expect(scanUi('final w = $identifier;\n'), isEmpty);
      });
    }

    test('flags a named constructor and reports the name as matched', () {
      expect(
        scanUi(
          'final a = SizedBox.expand(child: x);\n'
          'final b = SizedBox.square(dimension: 4);\n'
          'final c = Positioned.fill(child: x);\n',
        ),
        <String>['1:SizedBox.expand', '2:SizedBox.square', '3:Positioned.fill'],
      );
    });

    test('exempts SizedBox.shrink', () {
      expect(scanUi('final w = SizedBox.shrink();\n'), isEmpty);
      expect(scanUi('final w = items.map(SizedBox.shrink);\n'), isEmpty);
    });

    test('flags a constructor tear-off', () {
      expect(
        scanUi(
          'final a = names.map(Text.new);\n'
          'final b = names.map(Icon . new);\n',
        ),
        <String>['1:Text.new', '2:Icon.new'],
      );
    });

    test('does not flag a member of another object, whatever sits around the '
        'dot', () {
      expect(
        scanUi(
          'final a = model.Text.new;\n'
          'final b = model. /* domain type */ Text.new;\n'
          'final c = model\n    .\n    Text(x);\n',
        ),
        isEmpty,
      );
    });

    test('does not flag a member that only starts with new', () {
      expect(scanUi('final a = Text.newest;\n'), isEmpty);
    });

    test('still flags a const or new prefix', () {
      expect(
        scanUi(
          'final a = const Padding(padding: p);\n'
          'final b = new Text("x");\n',
        ),
        <String>['1:Padding', '2:Text'],
      );
    });

    test('allows whitespace and a newline between the name and (', () {
      expect(
        scanUi('final a = Row (\n  children: x);\nfinal b = Text\n(x);\n'),
        <String>['1:Row', '3:Text'],
      );
    });

    for (final identifier in <String>[
      'AnimatedContainer(duration: d)',
      'IconButton(onPressed: f)',
      'WText(x)',
      'ImageIcon(img)',
      'RichText(text: t)',
      'foo.Text(x)',
      r'$Text(x)',
      'Icons.add',
      'Text label',
      'TextStyle(fontSize: 1)',
    ]) {
      test('does not flag $identifier', () {
        expect(scanUi('final w = $identifier;\n'), isEmpty);
      });
    }

    test('ignores widget names in // and /// comments', () {
      expect(
        scanUi(
          '// Text(x)\n'
          '/// Wraps `Padding(child: x)`.\n'
          'final a = 1; // Row(\n',
        ),
        isEmpty,
      );
    });

    test('ignores widget names in block comments, nested ones included', () {
      expect(
        scanUi(
          '/* Text(x)\n'
          '   /* Row( */ Column( */\n'
          'final a = 1;\n',
        ),
        isEmpty,
      );
    });

    test('ignores widget names in single, double, triple and raw strings', () {
      expect(
        scanUi(
          "final a = 'Text(x)';\n"
          'final b = "Row(x)";\n'
          "final c = r'Column(x)';\n"
          "final d = '''\n"
          'Padding(x)\n'
          "''';\n"
          'final e = """Stack(x)""";\n'
          "final f = 'it\\'s Center(x)';\n",
        ),
        isEmpty,
      );
    });

    test('still flags code inside a string interpolation', () {
      expect(scanUi("final a = 'label \${Text(x)}';\n"), <String>['1:Text']);
    });

    test('keeps line numbers after a multi-line string', () {
      expect(
        scanUi(
          "const a = '''\n"
          'Text(\n'
          'Row(\n'
          "''';\n"
          'final w = Padding(child: x);\n',
        ),
        <String>['5:Padding'],
      );
    });

    test('reports every hit on one line', () {
      expect(scanUi('final w = Row(children: [Text(a), Icon(b)]);\n'), <String>[
        '1:Row',
        '1:Text',
        '1:Icon',
      ]);
    });

    group('the // wind: marker', () {
      test('on the same line exempts the hit', () {
        expect(
          scanUi('final w = Padding(child: x); // wind: no className yet\n'),
          isEmpty,
        );
      });

      test('on the line above exempts the hit', () {
        expect(
          scanUi('// wind: needs a native clip\nfinal w = Padding(x);\n'),
          isEmpty,
        );
      });

      test('exempts every hit of its line, not the next one down', () {
        expect(
          scanUi(
            '// wind: spacing\n'
            'final a = Row(children: [Text(a)]);\n'
            'final b = Icon(b);\n',
          ),
          <String>['3:Icon'],
        );
      });

      test('with no reason does not exempt', () {
        expect(scanUi('final w = Padding(x); // wind:\n'), <String>[
          '1:Padding',
        ]);
        expect(scanUi('// wind:   \nfinal w = Padding(x);\n'), <String>[
          '2:Padding',
        ]);
      });

      test('with a reason wrapped onto further lines exempts', () {
        expect(
          scanUi(
            '  // wind: a value only Dart can compute,\n'
            '  // measured per window width,\n'
            '  // so no className can say it\n'
            '  Padding(padding: p),\n',
          ),
          isEmpty,
        );
      });

      test('is not reached past a blank line, code or a doc comment', () {
        expect(scanUi('// wind: x\n\n// note\nText(a);\n'), <String>['4:Text']);
        expect(scanUi('final a = 1; // wind: x\n// note\nText(a);\n'), <String>[
          '3:Text',
        ]);
        expect(scanUi('// wind: x\n/// doc\nText(a);\n'), <String>['3:Text']);
      });

      test('two lines above does not exempt', () {
        expect(
          scanUi('// wind: reason\nfinal a = 1;\nfinal w = Padding(x);\n'),
          <String>['3:Padding'],
        );
      });

      test('trailing a code line exempts that line only, not the next', () {
        expect(
          scanUi(
            'const SizedBox(height: 8), // wind: gap computed\n'
            "Text('leaks'),\n",
          ),
          <String>['2:Text'],
        );
      });

      test('trailing an opening line does not exempt the child below', () {
        expect(
          scanUi(
            'Expanded( // wind: fills the pane\n'
            '  child: Row(children: x),\n'
            ')\n',
          ),
          <String>['2:Row'],
        );
      });

      test('indented on a comment-only line above exempts', () {
        expect(
          scanUi('  // wind: sliver padding\n  Padding(padding: p),\n'),
          isEmpty,
        );
      });

      test('inside a string is no marker', () {
        expect(scanUi("final b = Text('// wind: x');\n"), <String>['1:Text']);
        expect(
          scanUi("final b = Text('a', semanticsLabel: \"// wind: x\");\n"),
          <String>['1:Text'],
        );
      });

      test('after a string on the same line still exempts', () {
        expect(scanUi("final b = Text('a'); // wind: legacy\n"), isEmpty);
      });

      test('inside a block comment on the same line is no marker', () {
        expect(scanUi('Text(x); /* // wind: example */\n'), <String>['1:Text']);
      });

      test('inside a multi-line string on the line above is no marker', () {
        expect(
          scanUi(
            "final s = '''\n"
            '// wind: example\n'
            "'''; final w = Text(a);\n",
          ),
          <String>['3:Text'],
        );
      });

      test('inside a multi-line block comment above is no marker', () {
        expect(scanUi('/*\n// wind: example\n*/ Text(a);\n'), <String>[
          '3:Text',
        ]);
        expect(scanUi('/* start\n// wind: example */\nText(a);\n'), <String>[
          '3:Text',
        ]);
      });

      test('inside a string on the line above is no marker', () {
        expect(
          scanUi("final hint = '// wind: x';\nfinal w = Text('a');\n"),
          <String>['2:Text'],
        );
      });

      test('a doc comment is no marker', () {
        expect(scanUi('/// wind: x\nText(a);\n'), <String>['2:Text']);
        expect(scanUi('Text(a); /// wind: x\n'), <String>['1:Text']);
      });

      test('after other code or a block comment above does not exempt', () {
        expect(scanUi('final a = 1; // wind: x\nText(a);\n'), <String>[
          '2:Text',
        ]);
        expect(scanUi('/* note */ // wind: x\nText(a);\n'), <String>['2:Text']);
      });
    });

    group('a named constructor split by whitespace or a comment', () {
      test('is flagged and reported without the gap', () {
        expect(
          scanUi(
            'final a = SizedBox .expand(child: x);\n'
            'final b = Positioned. fill(child: x);\n'
            'final c = SizedBox /* note */ .expand(child: x);\n'
            'final d = SizedBox\n    .square(dimension: 4);\n',
          ),
          <String>[
            '1:SizedBox.expand',
            '2:Positioned.fill',
            '3:SizedBox.expand',
            '4:SizedBox.square',
          ],
        );
      });

      test('SizedBox . shrink stays exempt', () {
        expect(scanUi('final w = SizedBox . shrink();\n'), isEmpty);
      });
    });

    group('a Flutter import prefix', () {
      test('flags <prefix>.Widget( with the bare widget name', () {
        expect(
          scanUi(
            "import 'package:flutter/widgets.dart' as widgets;\n"
            'final w = widgets.Row(children: x);\n',
          ),
          <String>['2:Row'],
        );
      });

      test('flags <prefix>.Widget.constructor( and exempts .shrink', () {
        expect(
          scanUi(
            "import 'package:flutter/material.dart' as m;\n"
            'final a = m.SizedBox.expand(child: x);\n'
            'final b = m.SizedBox.shrink();\n',
          ),
          <String>['2:SizedBox.expand'],
        );
      });

      test('covers cupertino, material_ui and a deferred import', () {
        expect(
          scanUi(
            "import 'package:flutter/cupertino.dart' as c;\n"
            'import "package:material_ui/material_ui.dart" as mu;\n'
            "import 'package:flutter/widgets.dart' deferred as w;\n"
            'final a = c.Text(x);\n'
            'final b = mu.Padding(padding: p);\n'
            'final d = w.Center(child: x);\n',
          ),
          <String>['4:Text', '5:Padding', '6:Center'],
        );
      });

      test('covers cupertino_ui', () {
        expect(
          scanUi(
            "import 'package:cupertino_ui/cupertino_ui.dart' as cu;\n"
            'final w = cu.Row(children: x);\n',
          ),
          <String>['2:Row'],
        );
      });

      test('covers a conditional import by either uri', () {
        expect(
          scanUi(
            "import 'package:flutter/widgets.dart' "
            "if (dart.library.io) 'stub.dart' as m;\n"
            "import 'stub.dart'\n"
            "    if (dart.library.js_interop == 'true') "
            "'package:material_ui/material_ui.dart'\n"
            '    as n;\n'
            'final a = m.Row(children: x);\n'
            'final b = n.Text(x);\n',
          ),
          <String>['5:Row', '6:Text'],
        );
      });

      test('ignores a conditional import of other libraries', () {
        expect(
          scanUi(
            "import 'a.dart' if (dart.library.io) 'b.dart' as m;\n"
            'final a = m.Row(x);\n',
          ),
          isEmpty,
        );
      });

      test('flags a <prefix>.Widget.new tear-off', () {
        expect(
          scanUi(
            "import 'package:flutter/material.dart' as m;\n"
            'final a = names.map(m.Text.new);\n',
          ),
          <String>['2:Text.new'],
        );
      });

      test('still works with a show or hide clause after as', () {
        expect(
          scanUi(
            "import 'package:flutter/material.dart' as m show Row;\n"
            "import 'package:flutter/widgets.dart' as w hide Text;\n"
            'final a = m.Row(children: x);\n'
            'final b = w.Column(children: x);\n',
          ),
          <String>['3:Row', '4:Column'],
        );
      });

      test('ignores a prefix that is not a Flutter import', () {
        expect(
          scanUi(
            "import 'package:other/other.dart' as other;\n"
            "import 'package:flutter/material.dart' as m;\n"
            'final a = other.Text(x);\n'
            'final b = xm.Row(x);\n'
            'final c = foo.m.Row(x);\n',
          ),
          isEmpty,
        );
      });

      test('ignores a prefix named only in a comment or a string', () {
        expect(
          scanUi(
            "// import 'package:flutter/material.dart' as m;\n"
            "const s = \"import 'package:flutter/material.dart' as q;\";\n"
            'final a = m.Row(x);\n'
            'final b = q.Row(x);\n',
          ),
          isEmpty,
        );
      });

      test('ignores an import line inside a multi-line string', () {
        expect(
          scanUi(
            "const s = '''\n"
            "import 'package:flutter/material.dart' as m;\n"
            "''';\n"
            'final a = m.Row(x);\n',
          ),
          isEmpty,
        );
      });

      test('a prefix does not leak into the next file', () {
        _write(
          root,
          'lib/ui/a.dart',
          "import 'package:flutter/material.dart' as m;\n",
        );
        _write(root, 'lib/ui/b.dart', 'final w = m.Row(x);\n');

        expect(
          DesignWidgetScanner.scan(root.path, const <String>['lib/ui']),
          isEmpty,
        );
      });

      test('an unprefixed import leaves bare widgets flagged', () {
        expect(
          scanUi(
            "import 'package:flutter/material.dart';\n"
            'final w = Row(children: x);\n',
          ),
          <String>['2:Row'],
        );
      });
    });

    group('with an allowlist', () {
      DesignTokenAllowlist allow(String content) =>
          DesignTokenAllowlist.parse(content);

      test('skips an allowlisted file and a directory prefix', () {
        _write(root, 'lib/ui/legacy.dart', 'final w = Text(a);\n');
        _write(root, 'lib/ui/old/a.dart', 'final w = Text(a);\n');
        _write(root, 'lib/ui/new.dart', 'final w = Text(a);\n');

        final hits = DesignWidgetScanner.scan(root.path, const <String>[
          'lib/ui',
        ], allowlist: allow('lib/ui/legacy.dart | baseline\nlib/ui/old/\n'));

        expect(hits.map((hit) => hit.path), <String>['lib/ui/new.dart']);
      });

      test('an empty allowlist skips nothing', () {
        _write(root, 'lib/ui/a.dart', 'final w = Text(a);\n');

        final hits = DesignWidgetScanner.scan(root.path, const <String>[
          'lib/ui',
        ], allowlist: allow(''));

        expect(hits, hasLength(1));
      });
    });

    test('reports sorted posix paths across several scan paths', () {
      _write(root, 'lib/ui/b.dart', 'final w = Text(a);\n');
      _write(root, 'lib/resources/views/a/a.dart', 'final w = Icon(a);\n');
      _write(root, 'lib/ui/readme.md', 'Text(a)\n');

      final hits = DesignWidgetScanner.scan(root.path, const <String>[
        'lib/ui',
        'lib/resources/views',
      ]);

      expect(hits.map((hit) => '${hit.path}:${hit.line}'), <String>[
        'lib/resources/views/a/a.dart:1',
        'lib/ui/b.dart:1',
      ]);
    });

    test('skips a path that does not exist', () {
      _write(root, 'lib/ui/a.dart', 'final w = Text(a);\n');

      final hits = DesignWidgetScanner.scan(root.path, const <String>[
        'lib/missing',
        'lib/ui',
      ]);

      expect(hits, hasLength(1));
    });

    test('reads a file once when scan paths overlap', () {
      _write(root, 'lib/ui/a.dart', 'final w = Text(a);\n');

      final hits = DesignWidgetScanner.scan(root.path, const <String>[
        'lib',
        'lib/ui',
      ]);

      expect(hits, hasLength(1));
    });

    test('never reads outside the scan paths', () {
      _write(root, 'lib/other.dart', 'final w = Text(a);\n');
      _write(root, 'test/a_test.dart', 'final w = Text(a);\n');

      expect(
        DesignWidgetScanner.scan(root.path, const <String>['lib/ui']),
        isEmpty,
      );
    });

    test('CRLF and CR-only files keep their line numbers and markers', () {
      _write(
        root,
        'lib/ui/crlf.dart',
        'final a = 1;\r\n// wind: reason\r\nfinal b = Text(a);\r\nfinal c = Icon(a);\r\n',
      );
      _write(root, 'lib/ui/cr.dart', '// note\rfinal c = Text(a);\r');

      final hits = DesignWidgetScanner.scan(root.path, const <String>[
        'lib/ui',
      ]);

      expect(hits.map((hit) => '${hit.path}:${hit.line}'), <String>[
        'lib/ui/cr.dart:2',
        'lib/ui/crlf.dart:4',
      ]);
    });
  });
}
