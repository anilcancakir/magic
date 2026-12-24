import 'package:flutter/foundation.dart' show SynchronousFuture;
import 'package:material_ui/material_ui.dart';
import 'package:wind_kit/wind_kit.dart';

import '../facades/config.dart';
import '../facades/lang.dart';
import '../facades/log.dart';
import '../facades/vault.dart';
import '../localization/translator.dart';
import '../routing/magic_router.dart';
import '../routing/not_found_route.dart';
import '../routing/tab_title_sync.dart';
import '../routing/title_manager.dart';

import 'magic.dart';

/// A wrapper widget that enables soft app restart.
class MagicAppWidget extends StatefulWidget {
  final Widget Function(BuildContext context) builder;
  final ThemeMode? themeMode;

  const MagicAppWidget({super.key, required this.builder, this.themeMode});

  static final GlobalKey<MagicAppWidgetState> _appKey =
      GlobalKey<MagicAppWidgetState>();

  static void restart() {
    _appKey.currentState?.restart();
  }

  static MagicAppWidgetState? get state => _appKey.currentState;

  @override
  State<MagicAppWidget> createState() => MagicAppWidgetState();
}

class MagicAppWidgetState extends State<MagicAppWidget> {
  Key _appKey = UniqueKey();

  void restart() {
    setState(() {
      _appKey = UniqueKey();
    });
  }

  @override
  Widget build(BuildContext context) {
    return KeyedSubtree(key: _appKey, child: widget.builder(context));
  }
}

/// The recommended way to bootstrap a Magic application.
///
/// Handles all internal initialization (environment, config, routing)
/// and wraps the app in WindTheme for Wind widget support.
///
/// Theme preference is automatically persisted to Vault.
/// A chosen dark or light theme is saved and restored on the next launch, and
/// so is a return to the system setting. With nothing saved the app starts
/// from [windTheme] as given.
///
/// ## Usage
///
/// ```dart
/// void main() {
///   runApp(
///     MagicApplication(
///       onInit: () {
///         registerRoutes();
///         Config.merge(appConfig);
///       },
///       windTheme: WindThemeData(
///         colors: {'primary': MaterialColor(0xFF3B82F6, {...})},
///       ),
///     ),
///   );
/// }
/// ```
class MagicApplication extends StatefulWidget {
  /// The app title.
  final String title;

  /// Optional title suffix appended to page titles (e.g. '- My App').
  final String? titleSuffix;

  /// Optional glue inserted between a page title and the suffix (e.g. ' | ').
  ///
  /// When `null`, the separator is sourced from `app.title_separator` in config
  /// and defaults to `' - '`.
  final String? titleSeparator;

  /// Wind theme data for styling.
  /// MaterialApp theme will be derived from this using controller.toThemeData().
  final WindThemeData? windTheme;

  /// Theme mode (light/dark/system).
  final ThemeMode themeMode;

  /// Locale override. When set it wins over every other source, forever:
  /// a runtime `Lang.setLocale()` no longer reaches [MaterialApp.locale].
  ///
  /// Leave it `null` (the recommended setup) to follow the runtime locale of
  /// the translator, falling back to config `localization.locale` while no
  /// locale has been loaded at runtime.
  final Locale? locale;

  /// Localization delegates override.
  final Iterable<LocalizationsDelegate<dynamic>>? localizationsDelegates;

  /// Callback fired when the user manually toggles the theme.
  ///
  /// This is called IN ADDITION to the built-in theme persistence.
  /// Use this for custom side-effects beyond storage:
  /// ```dart
  /// MagicApplication(
  ///   onThemeChanged: (brightness) => analytics.track('theme_changed'),
  /// )
  /// ```
  final ValueChanged<Brightness>? onThemeChanged;

  /// Override what a [RouteTransition.platform] route animates like.
  ///
  /// That transition is deliberately not an animation of magic's own: its page
  /// mixes in `MaterialRouteTransitionMixin`, which reads
  /// `Theme.of(context).pageTransitionsTheme`, so an unset value gives each
  /// platform the animation its own operating system uses (the Cupertino slide
  /// and its edge swipe on iOS and macOS, predictive back on Android, the zoom
  /// on Windows and Linux). That default is the reason to reach for
  /// [RouteTransition.platform] at all, and most apps should leave this null.
  ///
  /// Set it when the default is wrong for a surface rather than for a route.
  /// The common case is a desktop or web build that wants no animation while
  /// the mobile builds keep theirs, which a per-route transition cannot express
  /// because [RouteTransition] is chosen once at registration:
  ///
  /// ```dart
  /// MagicApplication(
  ///   pageTransitionsTheme: const PageTransitionsTheme(
  ///     builders: {
  ///       TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
  ///       TargetPlatform.android: PredictiveBackPageTransitionsBuilder(),
  ///       TargetPlatform.macOS: FadeUpwardsPageTransitionsBuilder(),
  ///     },
  ///   ),
  /// )
  /// ```
  ///
  /// A platform left out of `builders` keeps its own default rather than
  /// falling through to a shared one: material_ui answers an unnamed platform
  /// with `CupertinoPageTransitionsBuilder` on iOS and
  /// `ZoomPageTransitionsBuilder` everywhere else
  /// (`material_ui/lib/src/page_transitions_theme.dart:1067-1076`). So a
  /// partial map is a partial override, and omitting `TargetPlatform.iOS`
  /// leaves the Cupertino slide AND its back gesture in place.
  ///
  /// Nothing else is affected. [RouteTransition.fade], `slideRight` and the
  /// rest build their own animation explicitly and never consult the theme.
  final PageTransitionsTheme? pageTransitionsTheme;

  /// Wrap the router's output in a layer that outlives every navigation.
  ///
  /// Passed straight to [MaterialApp.builder], so the contract is Flutter's:
  /// the builder runs inside the app's [Theme] and [Localizations] (which
  /// carry [Directionality]) and the [MediaQuery] the [View] supplies, and
  /// `child` is the [Router], which builds the root [Navigator]. A widget
  /// placed around `child` is therefore above the Navigator and inside no
  /// route, so no `to()`, push or `back()` remounts it: its State survives
  /// every route change.
  ///
  /// That is what a floating video player needs, whose platform view would
  /// restart the stream if it were ever remounted:
  ///
  /// ```dart
  /// MagicApplication(
  ///   builder: (context, child) => Stack(
  ///     children: [
  ///       child!,
  ///       const FloatingPlayer(),
  ///     ],
  ///   ),
  /// )
  /// ```
  ///
  /// Being above the Navigator cuts both ways: `Navigator.of` and `Overlay.of`
  /// find nothing from the layer's own context. Navigate through `MagicRoute`
  /// and open a dialog with `Magic.dialog`, which shows it on the root
  /// Navigator. Anything inside the layer that needs an [Overlay] of its own
  /// (a [Tooltip], wind's `WPopover` or `WSelect`) throws unless the layer
  /// puts an [Overlay] around it.
  ///
  /// A soft restart is not a navigation. `Magic.reload()` re-keys the whole
  /// [MaterialApp], so the layer is remounted with a new State, and
  /// `Lang.setLocale` calls it unless passed `reload: false`.
  ///
  /// Only the running app is wrapped: the boot and failure screens shown
  /// before initialization completes are separate [MaterialApp]s with no
  /// router. Left null, nothing is wrapped.
  final TransitionBuilder? builder;

  /// The screen shown while the app boots, in place of the plain ground.
  ///
  /// It gets the whole screen and is built under a [WindTheme] made from
  /// [windTheme], so `W` widgets, `dark:` classes and `context.windTheme` work
  /// in it:
  ///
  /// ```dart
  /// MagicApplication(
  ///   bootBuilder: (context) => const Center(
  ///     child: WText('Acme', className: 'text-black dark:text-white'),
  ///   ),
  /// )
  /// ```
  ///
  /// Left null the boot screen is the theme's page ground with nothing on it.
  ///
  /// The saved theme is still being read, so this screen follows [windTheme] as
  /// given: its brightness, or the platform's when it follows the system.
  /// Someone who chose another brightness than the platform's sees the
  /// platform's for these frames.
  ///
  /// The locale, and with it the text direction, is resolved as the running
  /// app's is: [locale], else the translator's loaded one, else config. Only
  /// material_ui's localizations are available, not [localizationsDelegates],
  /// so a language they lack falls back to the first supported one they have.
  ///
  /// It runs before [onInit] and outside the router, so it cannot use what
  /// [onInit] registers or navigate with `MagicRoute`. A new builder handed
  /// down by a parent rebuild is not picked up, so listen to a notifier inside
  /// it for anything that changes during the boot.
  final WidgetBuilder? bootBuilder;

  /// Debug banner.
  final bool debugShowCheckedModeBanner;

  /// Optional callback to register routes and configs.
  final void Function()? onInit;

  /// Where the app opens (default: '/') when nothing else has chosen. These
  /// win over it: a [MagicRouter.setInitialLocation] made before the router is
  /// built, a navigation issued since the build (a boot-time listener's `to()`)
  /// and a deep link from the platform. The route's middleware applies.
  final String initialRoute;

  /// Create a Magic application.
  const MagicApplication({
    super.key,
    this.title = 'Magic App',
    this.titleSuffix,
    this.titleSeparator,
    this.windTheme,
    this.themeMode = ThemeMode.system,
    this.initialRoute = '/',
    this.locale,
    this.localizationsDelegates,
    this.pageTransitionsTheme,
    this.builder,
    this.bootBuilder,
    this.debugShowCheckedModeBanner = false,
    this.onInit,
    this.onThemeChanged,
  });

  @override
  State<MagicApplication> createState() => _MagicApplicationState();
}

class _MagicApplicationState extends State<MagicApplication>
    with WidgetsBindingObserver {
  /// Vault storage key for theme preference.
  static const _themeKey = 'theme_mode';

  bool _initialized = false;
  bool _hasError = false;

  /// Whether the locale-change title listener has been attached to [Lang].
  ///
  /// Tracked so [dispose] removes exactly what [_initialize] added, and never
  /// touches [Lang] when the translator was unbound at init time.
  bool _titleListenerAttached = false;

  /// Detaches the browser tab title sync that [_initialize] attached, or
  /// `null` before that.
  void Function()? _detachTabTitleSync;

  /// What the user chose, loaded from the Vault and updated on every change.
  /// `null` means nobody has chosen, so [MagicApplication.windTheme] decides.
  ThemeMode? _themeChoice;

  /// The data last handed to the [WindTheme] below. Kept across builds, so only
  /// a changed [MagicApplication.windTheme] hands it new data.
  WindThemeData? _themeData;

  /// The data of the boot screen's [WindTheme]. Held, because new data from a
  /// parent rebuild would replace the platform brightness it follows.
  late final WindThemeData _bootThemeData = widget.windTheme ?? WindThemeData();

  /// Set while a changed [MagicApplication.windTheme] reaches the controller,
  /// which is not a choice to remember.
  bool _applyingParentTheme = false;

  /// The controller of the [WindTheme] below, listened to for the changes
  /// [WindTheme.onThemeChanged] misses.
  WindThemeController? _themeController;

  /// The data and platform brightness at the last report of
  /// [_themeController].
  WindThemeData? _reportedData;
  Brightness? _reportedPlatformBrightness;

  /// The last link the platform sent before the router mounted.
  RouteInformation? _heldLink;

  @override
  void initState() {
    super.initState();
    // Ahead of the boot screen's own observer, which would take a link, find
    // no route for it and drop it.
    WidgetsBinding.instance.addObserver(this);
    _initialize();
  }

  @override
  void didUpdateWidget(MagicApplication oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Before the first build of the theme there is nothing to carry over.
    if (_themeController != null && widget.windTheme != oldWidget.windTheme) {
      _applyParentTheme(oldWidget.windTheme ?? WindThemeData());
    }
  }

  @override
  Future<bool> didPushRouteInformation(RouteInformation routeInformation) {
    _heldLink = routeInformation;

    return SynchronousFuture<bool>(true);
  }

  /// Stop holding links once the router is mounted and hears them itself, and
  /// hand it the one held.
  void _releaseHeldLink() {
    if (!mounted) return;

    // A localization delegate still loading, or a `builder` holding `child`
    // back, leaves the router out of the frame: look again after the next one.
    if (MagicRouter.instance.navigatorKey.currentContext == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _releaseHeldLink());
      return;
    }

    WidgetsBinding.instance.removeObserver(this);
    final RouteInformation? link = _heldLink;
    if (link != null) {
      MagicRouter.instance.routerConfig.go(
        PageGoRoute.withReadableQuery(link.uri).toString(),
      );
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (_titleListenerAttached) {
      Lang.removeListener(_reapplyTitle);
    }
    _detachTabTitleSync?.call();
    _themeController?.removeListener(_onThemeControllerChanged);
    super.dispose();
  }

  /// Re-emit the current page title through [TitleManager].
  ///
  /// Invoked on every locale change so a stored translation key re-resolves
  /// against the new locale without rebuilding the widget tree.
  void _reapplyTitle() => TitleManager.instance.reapply();

  /// Initialize the application and load saved theme preference.
  ///
  /// Loads theme preference from Vault before marking as initialized.
  /// If Vault is not available (no VaultServiceProvider registered),
  /// gracefully falls back to system default.
  Future<void> _initialize() async {
    try {
      // 1. Load saved theme preference from Vault.
      _themeChoice = await _loadThemePreference();
      if (!mounted) return;

      // 2. Configure initial route if different from default.
      if (widget.initialRoute != '/') {
        MagicRouter.instance.applyInitialRoute(widget.initialRoute);
      }

      // 3. Call the app's onInit callback.
      widget.onInit?.call();

      // 4. Configure TitleManager with app title, suffix, and separator.
      //    Suffix and separator fall back to config when their params are null,
      //    so the app name and glue can be set once in config/app.dart.
      TitleManager.instance.setAppTitle(widget.title);
      TitleManager.instance.setSuffix(
        widget.titleSuffix ?? Config.get<String?>('app.name', null),
      );
      TitleManager.instance.setSeparator(
        widget.titleSeparator ??
            Config.get<String>('app.title_separator', ' - ')!,
      );

      // 5. On the web, keep the browser tab title attached to the history
      //    entry the engine swaps in: the title written during a build reaches
      //    the tab only until the next `replaceState`, after which Chrome shows
      //    the previous entry's title or the bare host.
      _detachTabTitleSync = attachTabTitleSync();

      // 6. Re-apply the title on locale change so translation keys re-resolve.
      //    Magic.reload() already refreshes the MaterialApp title when a locale
      //    switch runs with reload:true; this listener covers the reload:false
      //    path, the OS-level locale change, and the app-switcher label, none
      //    of which rebuild MagicApplication. Guarded by an explicit bound
      //    check so it never runs when the translator is not registered.
      if (Magic.bound('translator')) {
        Lang.addListener(_reapplyTitle);
        _titleListenerAttached = true;
      }

      setState(() => _initialized = true);
      WidgetsBinding.instance.addPostFrameCallback((_) => _releaseHeldLink());
    } catch (e) {
      Log.error('MagicApplication: Init error', e);
      setState(() => _hasError = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_hasError) {
      return _buildBootApp(
        const ValueKey<String>('magic-boot-failed'),
        Scaffold(body: Center(child: Text('Failed to initialize app'))),
      );
    }

    if (!_initialized) return _buildLoadingApp();

    // 1. Apply the saved preference to WindThemeData, once.
    _themeData ??= _applyThemePreference(widget.windTheme ?? WindThemeData());

    return WindTheme(
      data: _themeData,
      onThemeChanged: _onThemeChanged,
      builder: (context, controller) {
        _watchThemeController(controller);

        return MagicAppWidget(
          key: MagicAppWidget._appKey,
          themeMode: widget.themeMode,
          builder: (context) => _buildLocalizedApp(controller),
        );
      },
    );
  }

  /// Build the boot screen under a [WindTheme] of its own, which reports and
  /// saves nothing.
  Widget _buildLoadingApp() {
    final WidgetBuilder? bootBuilder = widget.bootBuilder;
    final List<Locale> bootLocales = _getSupportedLocalesFromConfig()
        .where(GlobalMaterialLocalizations.delegate.isSupported)
        .toList();

    // The key keeps the app's [WindTheme] from taking over this one's State,
    // which would report and save the change to the saved theme as a choice.
    return WindTheme(
      key: const ValueKey<String>('magic-boot-theme'),
      data: _bootThemeData,
      builder: (context, controller) => _buildBootApp(
        const ValueKey<String>('magic-boot-loading'),
        Scaffold(
          resizeToAvoidBottomInset: false,
          body: bootBuilder == null
              ? null
              : SizedBox.expand(child: Builder(builder: bootBuilder)),
        ),
        theme: controller.toThemeData(),
        debugShowCheckedModeBanner: false,
        // The app's locale, for direction and casing. Without [Lang.delegate]
        // and the app's own delegates: one that loads async blanks the screen.
        // Flutter reports a supported locale those delegates have no texts for.
        locale: widget.locale ?? _resolveRuntimeLocale(),
        supportedLocales: bootLocales.isEmpty
            ? const <Locale>[Locale('en')]
            : bootLocales,
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
      ),
    );
  }

  /// Build the route-less [MaterialApp] shown while booting or after a failed
  /// boot.
  ///
  /// `home` alone would hand the platform's default route name to the
  /// navigator, which on web is the browser's deep path: no route matches it
  /// and Flutter's debug assert prints "Could not navigate to initial route".
  /// `onGenerateInitialRoutes` returns only [home], so the deep link is left to
  /// GoRouter, which captured it before `runApp` (`MagicRouter`). Flutter
  /// forbids `home` next to `onGenerateInitialRoutes` and still wants one route
  /// source, hence the `onGenerateRoute` that answers every name with [home].
  ///
  /// The initial routes are generated once per Navigator, so each boot state
  /// carries its own [key] and never shows the other's page.
  MaterialApp _buildBootApp(
    Key key,
    Widget home, {
    ThemeData? theme,
    bool debugShowCheckedModeBanner = true,
    Locale? locale,
    Iterable<Locale> supportedLocales = const <Locale>[Locale('en', 'US')],
    Iterable<LocalizationsDelegate<dynamic>>? localizationsDelegates,
  }) {
    Route<void> homeRoute() =>
        MaterialPageRoute<void>(builder: (BuildContext context) => home);

    return MaterialApp(
      key: key,
      theme: theme,
      locale: locale,
      supportedLocales: supportedLocales,
      localizationsDelegates: localizationsDelegates,
      debugShowCheckedModeBanner: debugShowCheckedModeBanner,
      onGenerateInitialRoutes: (String initialRoute) => <Route<dynamic>>[
        homeRoute(),
      ],
      onGenerateRoute: (RouteSettings settings) => homeRoute(),
    );
  }

  /// Build the router app so that it re-reads the locale on every change.
  ///
  /// The subscription lives here, below [WindTheme] and inside
  /// [MagicAppWidget], because `locale:` is read in exactly this build: a
  /// locale switch must re-run this closure and nothing above it, the same
  /// scope `Magic.reload()` refreshes. Two rejected alternatives, for the next
  /// reader: subscribing in [_MagicApplicationState] would rebuild [WindTheme]
  /// with a freshly constructed [WindThemeData] on every locale change (its
  /// `didUpdateWidget` pushes new data into the theme controller, so the live
  /// brightness toggle would be at stake), and a manual
  /// `Lang.addListener` + `setState` pair would add a second listener to
  /// tear down plus a `setState`-after-dispose hazard, both of which
  /// [ListenableBuilder] handles for us.
  ///
  /// When the translator is unbound there is nothing to follow, so the app is
  /// built directly and the config locale stays authoritative, as before.
  Widget _buildLocalizedApp(WindThemeController controller) {
    if (!Magic.bound('translator')) {
      return _buildRouterApp(controller);
    }

    return ListenableBuilder(
      listenable: Translator.instance,
      builder: (context, _) => _buildRouterApp(controller),
    );
  }

  /// Build the [MaterialApp.router] that drives the whole application.
  MaterialApp _buildRouterApp(WindThemeController controller) {
    // `copyWith` rather than a constructor argument, because the theme is
    // wind's: it owns the colors, the typography and the component defaults,
    // and this is the one field an app overrides without touching any of them.
    // Left null the theme keeps whatever wind produced, which today is
    // Flutter's per-platform default and is what `RouteTransition.platform`
    // exists to use.
    final ThemeData theme = widget.pageTransitionsTheme == null
        ? controller.toThemeData()
        : controller.toThemeData().copyWith(
            pageTransitionsTheme: widget.pageTransitionsTheme,
          );
    TitleManager.instance.setPrimaryColor(theme.primaryColor);

    return MaterialApp.router(
      onGenerateTitle: (_) => TitleManager.instance.effectiveTitle,
      theme: theme,
      themeMode: widget.themeMode,
      locale: widget.locale ?? _resolveRuntimeLocale(),
      supportedLocales: _getSupportedLocalesFromConfig(),
      localizationsDelegates:
          widget.localizationsDelegates ?? _getLocalizationsDelegates(),
      debugShowCheckedModeBanner: widget.debugShowCheckedModeBanner,
      builder: widget.builder,
      routerConfig: MagicRouter.instance.routerConfig,
    );
  }

  /// Resolve the locale to hand to [MaterialApp], runtime value first.
  ///
  /// The translator's loaded locale outranks the static config value, so a
  /// `Lang.setLocale()` survives every later rebuild instead of reverting to
  /// the value that was compiled into config. Config is consulted only while
  /// no locale has been loaded at runtime (translator unbound, or bound but
  /// not booted yet), which keeps the pre-translator behavior untouched.
  Locale? _resolveRuntimeLocale() {
    if (Magic.bound('translator') && Lang.isLoaded) {
      return Lang.current;
    }

    return _getLocaleFromConfig();
  }

  /// Get localization delegates based on translation service registration.
  ///
  /// Only includes [Lang.delegate] if [TranslationServiceProvider] is registered.
  List<LocalizationsDelegate<dynamic>> _getLocalizationsDelegates() {
    // material_ui's set carries its Material, Cupertino and Widgets delegates;
    // flutter_localizations' delegates register types material_ui never reads.
    final delegates = <LocalizationsDelegate<dynamic>>[
      ...GlobalMaterialLocalizations.delegates,
    ];

    // Only add Lang.delegate if localization service is enabled
    if (Magic.bound('localization.enabled')) {
      delegates.insert(0, Lang.delegate);
    }

    return delegates;
  }

  /// Get the locale from config.
  ///
  /// Reads `localization.locale` from config. Defaults to 'en'.
  Locale? _getLocaleFromConfig() {
    final localeStr = Config.get<String>('localization.locale', null);
    if (localeStr == null) return null;
    return Locale(localeStr);
  }

  /// Get supported locales from config.
  ///
  /// Reads `localization.supported_locales` from config. Defaults to `[Locale('en')]`.
  List<Locale> _getSupportedLocalesFromConfig() {
    final locales = Config.get<List<dynamic>>(
      'localization.supported_locales',
      null,
    );
    if (locales == null) return [const Locale('en')];
    return locales.map((code) {
      if (code is Locale) return code;
      return Locale(code.toString());
    }).toList();
  }

  // ---------------------------------------------------------------------------
  // Theme Persistence
  // ---------------------------------------------------------------------------

  /// Apply the saved preference to the theme data.
  ///
  /// A pinned choice overrides the brightness and disables system sync, the
  /// system choice enables it. With nothing saved the data is unchanged.
  WindThemeData _applyThemePreference(WindThemeData data) {
    return switch (_themeChoice) {
      null => data,
      ThemeMode.system => data.copyWith(syncWithSystem: true),
      ThemeMode.light => data.copyWith(
        brightness: Brightness.light,
        syncWithSystem: false,
      ),
      ThemeMode.dark => data.copyWith(
        brightness: Brightness.dark,
        syncWithSystem: false,
      ),
    };
  }

  /// Hand a changed [MagicApplication.windTheme] to the controller without
  /// losing what is on screen. Its brightness and sync apply only when it
  /// changed them from [previous] and nobody has chosen.
  void _applyParentTheme(WindThemeData previous) {
    final WindThemeData next = widget.windTheme ?? WindThemeData();
    final WindThemeData current = _themeController!.data;
    final bool parentDecides =
        _themeChoice == null &&
        (next.brightness != previous.brightness ||
            next.syncWithSystem != previous.syncWithSystem);
    final WindThemeData data = parentDecides
        ? next
        : next.copyWith(
            brightness: current.brightness,
            syncWithSystem: current.syncWithSystem,
          );
    if (data == _themeData) return;

    // Applied here rather than left to [WindTheme.didUpdateWidget], so the
    // callbacks it fires can tell this change from a choice.
    _themeData = data;
    _applyingParentTheme = true;
    _themeController!.setTheme(data);
    _applyingParentTheme = false;
  }

  /// Listen to [controller] once, however often the theme rebuilds.
  void _watchThemeController(WindThemeController controller) {
    if (identical(controller, _themeController)) return;

    _themeController?.removeListener(_onThemeControllerChanged);
    _themeController = controller..addListener(_onThemeControllerChanged);
    _reportedData = controller.data;
    _reportedPlatformBrightness =
        WidgetsBinding.instance.platformDispatcher.platformBrightness;
  }

  /// Save what [WindTheme.onThemeChanged] misses because the brightness stays
  /// the same: a switch between following the system and a pinned brightness,
  /// and `resetToSystem()` once the platform shows a brightness forced while
  /// following it.
  void _onThemeControllerChanged() {
    final WindThemeData data = _themeController!.data;
    final Brightness platform =
        WidgetsBinding.instance.platformDispatcher.platformBrightness;
    final bool switched = data.syncWithSystem != _reportedData!.syncWithSystem;
    // Such a reset changes nothing in the data. A platform change can look the
    // same, but it moves the platform brightness and is not a choice.
    final bool reset =
        data.syncWithSystem &&
        data == _reportedData &&
        platform == _reportedPlatformBrightness &&
        (_themeChoice == ThemeMode.light || _themeChoice == ThemeMode.dark);
    _reportedData = data;
    _reportedPlatformBrightness = platform;

    if (switched || reset) _rememberTheme(data);
  }

  /// Handle theme change: persist to Vault and forward to user callback.
  ///
  /// Not called for system brightness changes.
  void _onThemeChanged(Brightness brightness) {
    // 1. Persist the preference to Vault.
    _rememberTheme(_themeController!.data);

    // 2. Forward to user's callback if provided.
    widget.onThemeChanged?.call(brightness);
  }

  /// Keep [data] as the user's choice: the system setting when it follows the
  /// system and shows its brightness, else the brightness it shows.
  void _rememberTheme(WindThemeData data) {
    if (_applyingParentTheme) return;

    final bool isSystem =
        data.syncWithSystem &&
        data.brightness ==
            WidgetsBinding.instance.platformDispatcher.platformBrightness;
    final ThemeMode mode = isSystem
        ? ThemeMode.system
        : data.brightness == Brightness.dark
        ? ThemeMode.dark
        : ThemeMode.light;

    _themeChoice = mode;
    _saveThemePreference(mode);
  }

  /// Load theme preference from Vault.
  ///
  /// Returns the stored [ThemeMode], or `null` if nothing is stored.
  /// Gracefully handles missing VaultServiceProvider.
  Future<ThemeMode?> _loadThemePreference() async {
    try {
      if (!Magic.bound('vault')) {
        return null;
      }

      final saved = await Vault.get(_themeKey);

      final ThemeMode? mode = ThemeMode.values.asNameMap()[saved];
      if (mode != null) {
        Log.info('[MagicApplication] Theme preference loaded: ${mode.name}');
      }

      return mode;
    } catch (e) {
      Log.error('[MagicApplication] Failed to load theme preference: $e');
      return null;
    }
  }

  /// Save theme preference to Vault.
  ///
  /// Stores the [mode] name. Gracefully handles missing Vault. The Vault runs
  /// writes in the order they are issued, so the last change is the one kept.
  Future<void> _saveThemePreference(ThemeMode mode) async {
    try {
      if (!Magic.bound('vault')) {
        return;
      }

      await Vault.put(_themeKey, mode.name);
      Log.info('[MagicApplication] Theme preference saved: ${mode.name}');
    } catch (e) {
      Log.error('[MagicApplication] Failed to save theme preference: $e');
    }
  }
}
