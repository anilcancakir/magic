/// Magic's hooks for the dowel tinker REPL: `MagicTinkerIntegration.install()`.
///
/// An entry of its own, because it reaches `dart:io` through `dowel`, which the
/// web and WASM cannot load, and imports Flutter, which `package:magic/cli.dart`
/// (run under plain Dart) cannot.
library;

export 'src/cli/tinker_integration.dart';
