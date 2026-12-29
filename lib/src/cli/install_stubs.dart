/// Install command stub templates for Magic.
///
/// All methods return valid Dart code strings ready to be written to files.
/// Unlike model_stubs.dart (which uses const String), these methods accept
/// parameters to generate dynamic content based on active feature flags.
library;

import 'package:dowel/dowel.dart';

/// Install command stub templates.
///
/// All methods are static and return valid Dart source code strings.
class InstallStubs {
  /// Prevent instantiation — this is a pure static utility class.
  const InstallStubs._();

  // ---------------------------------------------------------------------------
  // main.dart
  // ---------------------------------------------------------------------------

  /// Generates the `lib/main.dart` bootstrap file.
  ///
  /// Produces a full main.dart with `WidgetsFlutterBinding.ensureInitialized()`,
  /// `Magic.init()` with dynamic config factories, and `MagicApplication`.
  ///
  /// Stub loading is routed through the per-install [StubDriver] supplied by
  /// the caller (the active [InstallContext]'s `stubs` field) and an explicit
  /// [searchPaths] list pointing at magic's bundled `assets/stubs/`. The
  /// static [StubLoader] defaults resolve to dowel's own
  /// `assets/stubs/`, where magic-only stubs do not exist; routing through
  /// the driver preserves multi-publisher correctness and lets in-memory test
  /// drivers serve fixture content without touching the host filesystem.
  ///
  /// [stubs] — the active [StubDriver] (production: [RealStubDriver];
  ///   tests: an in-memory fixture driver). Required so resolution honours
  ///   the magic-side stub bundle rather than the substrate's default.
  /// [searchPaths] — directories to search before the driver's defaults.
  ///   In production the caller resolves magic's stub directory via the
  ///   consumer's `package_config.json` and passes it here; pass `null`
  ///   when the test driver ignores [searchPaths].
  /// [appName] — the human-readable application name (e.g. `My App`).
  /// [configImports] — list of import statements (one per config file).
  /// [configFactories] — list of factory lambda strings (e.g. `() => appConfig`).
  static String mainDartContent({
    required StubDriver stubs,
    required String appName,
    required List<String> configImports,
    required List<String> configFactories,
    List<String>? searchPaths,
  }) {
    final imports = configImports.join('\n');
    final factories = configFactories.map((f) => '      $f,').join('\n');

    return stubs.replace(stubs.load('install/main', searchPaths: searchPaths), {
      'configImports': imports,
      'configFactories': factories,
      'appName': appName,
    });
  }

  // ---------------------------------------------------------------------------
  // Config files
  // ---------------------------------------------------------------------------

  /// Generates `lib/config/app.dart` with a dynamic providers list.
  ///
  /// Stub loading is routed through the per-install [StubDriver] supplied by
  /// the caller (the active [InstallContext]'s `stubs` field) and an explicit
  /// [searchPaths] list pointing at magic's bundled `assets/stubs/`. The
  /// static [StubLoader] defaults resolve to dowel's own
  /// `assets/stubs/`, where magic-only stubs do not exist; routing through
  /// the driver preserves multi-publisher correctness and lets in-memory test
  /// drivers serve fixture content without touching the host filesystem.
  ///
  /// [stubs] — the active [StubDriver] (production: [RealStubDriver];
  ///   tests: an in-memory fixture driver). Required so resolution honours
  ///   the magic-side stub bundle rather than the substrate's default.
  /// [searchPaths] — directories to search before the driver's defaults.
  ///   In production the caller resolves magic's stub directory via the
  ///   consumer's `package_config.json` and passes it here; pass `null`
  ///   when the test driver ignores [searchPaths].
  /// [providerImports] — additional provider import statements beyond the
  ///   always-present `RouteServiceProvider` and `AppServiceProvider`.
  /// [providerEntries] — infrastructure `(app) => Provider(app),` strings.
  ///   These boot BEFORE AppServiceProvider and AuthServiceProvider.
  /// [authProviderEntries] — auth-related providers that must boot AFTER
  ///   AppServiceProvider (which registers `setUserFactory`).
  static String appConfigContent({
    required StubDriver stubs,
    required List<String> providerImports,
    required List<String> providerEntries,
    List<String> authProviderEntries = const [],
    List<String>? searchPaths,
  }) {
    final allImports = [
      "import 'package:magic/magic.dart';",
      "import '../app/providers/app_service_provider.dart';",
      "import '../app/providers/route_service_provider.dart';",
      ...providerImports,
    ].join('\n');

    // Boot order matters:
    // 1. RouteServiceProvider — routes
    // 2. Infrastructure providers — cache, network, vault, etc.
    // 3. AppServiceProvider — registers userFactory via setUserFactory()
    // 4. AuthServiceProvider — calls Auth.restore() (needs userFactory)
    final allProviders = [
      '      (app) => RouteServiceProvider(app),',
      ...providerEntries.map((e) => '      $e'),
      '      (app) => AppServiceProvider(app),',
      ...authProviderEntries.map((e) => '      $e'),
    ].join('\n');

    return stubs.replace(
      stubs.load('install/app_config', searchPaths: searchPaths),
      {'allImports': allImports, 'allProviders': allProviders},
    );
  }

  // ---------------------------------------------------------------------------
  // Test files
  // ---------------------------------------------------------------------------

  /// Generates a Magic-compatible smoke test for `test/widget_test.dart`.
  static String widgetTestContent() {
    return '''import 'package:flutter_test/flutter_test.dart';
import 'package:magic/magic.dart';

void main() {
  testWidgets('Magic app boots smoke test', (WidgetTester tester) async {
    await tester.pumpWidget(
      const MagicApplication(
        title: 'Test App',
      ),
    );

    expect(find.byType(MagicApplication), findsOneWidget);
  });
}
  ''';
  }
}
