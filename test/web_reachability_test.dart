import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:magic/tinker.dart';
import 'package:path/path.dart' as p;

/// The `.dart` files [entry] reaches through relative imports and exports, as a
/// web build resolves them.
Set<String> _reachedFrom(String entry) {
  final RegExp directive = RegExp(
    r'^(?:import|export)\s[^;]*;',
    multiLine: true,
  );
  final RegExp web = RegExp(r"if \(dart\.library\.js_interop\)\s*'([^']+)'");
  final RegExp quoted = RegExp(r"'([^']+)'");
  final Set<String> reached = <String>{};
  final List<String> open = <String>[p.normalize(entry)];

  while (open.isNotEmpty) {
    final String file = open.removeLast();
    if (!reached.add(file)) continue;

    for (final RegExpMatch match in directive.allMatches(
      File(file).readAsStringSync(),
    )) {
      final String text = match[0]!;
      final String uri = (web.firstMatch(text) ?? quoted.firstMatch(text))![1]!;
      if (uri.startsWith('package:magic/')) {
        open.add(p.join('lib', uri.substring('package:magic/'.length)));
        continue;
      }
      if (uri.startsWith('package:') || uri.startsWith('dart:')) continue;

      open.add(p.normalize(p.join(p.dirname(file), uri)));
    }
  }

  return reached;
}

void main() {
  // pub.dev reads the platforms and WASM readiness from the main library, and
  // `package:dowel` imports `dart:io`.
  test('the main library reaches neither dowel nor an unguarded dart:io', () {
    final RegExp barred = RegExp(
      r"^(?:import|export)\s+'(package:dowel/|dart:io'|dart:html')",
      multiLine: true,
    );

    final List<String> offenders = <String>[
      for (final String file in _reachedFrom('lib/magic.dart'))
        if (barred.hasMatch(File(file).readAsStringSync())) file,
    ];

    expect(offenders, isEmpty);
  });

  test('package:magic/tinker.dart carries the tinker integration', () {
    expect(MagicTinkerIntegration.install, isA<void Function()>());
  });
}
