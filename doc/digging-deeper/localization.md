# Localization

Magic provides a Laravel-style localisation system that lets you retrieve and switch translation strings at runtime without needing BuildContext.

- [Introduction](#introduction)
- [Configuration](#configuration)
- [Package Catalogues](#package-catalogues)
- [Defining Translation Strings](#defining-translation-strings)
- [Retrieving Translations](#retrieving-translations)
    - [The trans() Helper](#the-trans-helper)
    - [Pluralization](#pluralization)
    - [Checking Key Existence](#checking-key-existence)
- [Locale State](#locale-state)
    - [Current Locale](#current-locale)
    - [Loaded State](#loaded-state)
    - [Supported Locales](#supported-locales)
- [Changing Locale](#changing-locale)
    - [Setting the Locale](#setting-the-locale)
    - [Auto-Detecting Locale](#auto-detecting-locale)
    - [Remembering the Locale](#remembering-the-locale)
    - [Setting Supported Locales at Runtime](#setting-supported-locales-at-runtime)
- [Reacting to Locale Changes](#reacting-to-locale-changes)
- [Flutter Integration (Delegate)](#flutter-integration-delegate)
- [Automatic HTTP Headers](#automatic-http-headers)
- [CLI Commands](#cli-commands)
- [Development: Hot Restart](#development-hot-restart)
- [Related Documentation](#related-documentation)

<a name="introduction"></a>
## Introduction

Magic provides a Laravel-style localisation system that allows you to retrieve strings in various languages **without needing BuildContext**.

```dart
// Anywhere in your code, no context needed
Text(trans('welcome', {'name': 'Magic'}))  // "Welcome, Magic!"
Text(trans('auth.failed'))                  // "Authentication failed."
```

<a name="configuration"></a>
## Configuration

### Enabling Localization

Add `LocalizationServiceProvider` to your providers in `config/app.dart`:

```dart
'providers': [
  (app) => LocalizationServiceProvider(app),
  // ... other providers
],
```

### Localization Configuration

Create `lib/config/localization.dart`:

```dart
Map<String, dynamic> get localizationConfig => {
  'localization': {
    'locale': 'en',
    'fallback_locale': 'en',
    'supported_locales': ['en', 'tr', 'es', 'de'],
    'auto_detect_locale': true,
    'path': 'assets/lang',
  },
};
```

### Configuration Options

| Key | Default | Description |
|:---|:---|:---|
| `locale` | `'en'` | Default locale |
| `fallback_locale` | `'en'` | Fallback when translation is missing |
| `supported_locales` | `['en']` | Supported locale codes |
| `auto_detect_locale` | `false` | Auto-detect from device on boot |
| `send_device_locale` | `false` | Send the device language as [`X-Device-Locale`](#automatic-http-headers) |
| `remember_key` | `'magic_locale'` | Vault key a [remembered locale](#remembering-the-locale) is stored under |
| `path` | `'assets/lang'` | Translation JSON files path |

### Register Assets

Add translation files to your `pubspec.yaml`:

```yaml
flutter:
  assets:
    - assets/lang/en.json
    - assets/lang/tr.json
    - assets/lang/es.json
```

> [!NOTE]
> A catalogue that does not load is not an error: every key then renders as
> itself, because `Lang.get` answers the key when it has no sentence. That is
> deliberate, so a broken file never blanks an interface, but it means the
> symptom of a missing asset and the symptom of a missing key look identical.
> `JsonAssetLoader` logs a warning naming the path when it gives up, which is
> the difference between the two; the warning is skipped when no `log` service
> is bound, so it is silent in a widget test that never calls `Magic.init`.

<a name="package-catalogues"></a>
## Package Catalogues

A package that renders text ships its own catalogue and registers it with `Lang.addSource` from its provider's `register()`, which runs before the localisation provider's `boot()` loads the strings. Flutter bundles a package's asset under `packages/<package>/`, so a package that declares `assets/lang/` in its own `pubspec.yaml` reads it through `JsonAssetLoader.package` with that base path:

```dart
class StarterServiceProvider extends ServiceProvider {
  StarterServiceProvider(super.app);

  @override
  void register() {
    Lang.addSource(
      'magic_starter',
      const JsonAssetLoader.package(
        basePath: 'packages/magic_starter/assets/lang',
      ),
    );
  }
}
```

Keys stay flat: a package's `common.back` answers `trans('common.back')`, exactly like the host's own key. For a requested locale L with fallback locale F, the catalogues merge in this order, the later layer winning a key:

| Layer | Catalogue |
|:---|:---|
| 1 (lowest) | every package source for F, in registration order |
| 2 | the host catalogue for F |
| 3 | every package source for L, in registration order |
| 4 (highest) | the host catalogue for L |

So the host's value beats a package's in the same locale, a package's L string beats the host's F string, and F is the floor. When L is F, the layers collapse to the packages, then the host. Layer 4 is whatever the host's loader answers for L: the stock `JsonAssetLoader` answers a locale it has no file for with its fallback file, so for such a locale the host's English stands in as layer 4 and beats a package's string for L. Give each supported locale a host file (`{}` will do) to avoid it.

- Two packages may carry the same key; the one registered later wins. Equal values are normal and silent; nested and dotted forms of a key count as one, and different values log one warning per key and locale naming the packages, when a `log` service is bound.
- Calling `Lang.addSource` again with the same package name replaces its loader and keeps its place in the order.
- A package loader that throws contributes nothing for that locale and logs a warning when a `log` service is bound; it never blocks the host's strings.
- A source added after the catalogue has loaded shows from the next load, for example `await Lang.setLocale(Lang.current)`.

> [!NOTE]
> Use `JsonAssetLoader.package` for a package's JSON, as above. The plain constructor answers a missing locale file with its whole `en.json`, so a package that ships `en.json` but no `tr.json` would serve its English strings in layer 3 for `tr`, above the host's own English in layer 2 and ahead of a fallback locale that is not `en`. The package loader gives a locale with no file an empty layer, quietly, and the translator's own key-by-key fallback does the rest; a file that is there but will not parse is logged.

<a name="defining-translation-strings"></a>
## Defining Translation Strings

Translation strings are stored as JSON files in `assets/lang/`:

```json
{
  "welcome": "Welcome, :name!",
  "auth": {
    "login": "Login",
    "register": "Register",
    "logout": "Logout",
    "failed": "These credentials do not match our records.",
    "throttle": "Too many login attempts. Please try again in :seconds seconds."
  },
  "validation": {
    "required": "The :attribute field is required.",
    "email": "The :attribute must be a valid email address.",
    "min": {
      "string": "The :attribute must be at least :min characters."
    }
  },
  "attributes": {
    "email": "email address",
    "password": "password",
    "password_confirmation": "password confirmation"
  }
}
```

### Nested Keys

Use dot notation to access nested translations:

```dart
trans('auth.failed')           // "These credentials do not match..."
trans('validation.required')   // "The :attribute field is required."
```

<a name="retrieving-translations"></a>
## Retrieving Translations

### Basic Usage

```dart
// Simple translation
WText(trans('auth.login'))

// With parameters
WText(trans('welcome', {'name': user.name}))
// Output: "Welcome, John!"

// Nested keys
WText(trans('auth.throttle', {'seconds': '60'}))
// Output: "Too many login attempts. Please try again in 60 seconds."
```

<a name="the-trans-helper"></a>
### The trans() Helper

The `trans()` function is a globally available helper that delegates to `Lang.get`:

```dart
String trans(String key, [Map<String, dynamic>? replace])
```

- Returns the translation for the current locale
- Falls back to `fallback_locale` **per key**, so a key missing from the
  current locale's catalogue is served from the fallback's rather than
  rendering raw
- Returns the key itself if neither catalogue defines it
- Replaces `:param` placeholders with provided values

Placeholders are replaced in one pass over the sentence, taking the longest
matching key at each `:`, as in Laravel. So `:first` never eats into
`:first_day`, the order of the map does not matter, and a value that holds
`:other` is not replaced again. There is no word boundary: with only `count`
given, `:counts` renders the number followed by `s`. `transChoice` replaces
the same way.

The fallback catalogue is loaded once, alongside the locale's own, and the
locale's strings are layered over it. A fallback that will not load is a
logged warning rather than a failure: the locale's own strings still render.

You can also call `Lang.get` directly, which is equivalent:

```dart
final message = Lang.get('welcome', {'name': 'Magic'});
```

<a name="pluralization"></a>
### Pluralization

A sentence carrying a number needs more than one wording, and `trans()` cannot give it one: it is a lookup plus a replacement, so the same line renders at every count. Use `transChoice()`, Laravel's `trans_choice`, which takes the count and picks a segment from a pipe-separated line.

```dart
String transChoice(String key, int number, [Map<String, dynamic>? replace])
```

```json
{
  "apples": "There is one apple|There are :count apples"
}
```

```dart
transChoice('apples', 1); // "There is one apple"
transChoice('apples', 4); // "There are 4 apples"
```

`:count` is substituted from the number you pass, so you never pass it twice. An explicit `count` in `replace` still wins, which is how you render a spelled-out number.

#### Inline conditions

Segments may carry an explicit count or range, and the first that matches wins. A range accepts `*` on either bound.

```json
{
  "inbox": "{0} Nothing here|[1,19] :count messages|[20,*] Lots of messages"
}
```

```dart
transChoice('inbox', 0);  // "Nothing here"
transChoice('inbox', 7);  // "7 messages"
transChoice('inbox', 99); // "Lots of messages"
```

Write a line that is **all** conditions or none. A half-conditional line shifts its own positional segments, because a condition that matched nothing is stripped and what remains is read by index.

#### The plural rules are per language

This is the part that surprises people, and it is why the count is not simply compared to one.

| Language | Forms | Rule |
|:---|:---|:---|
| `tr`, `ja`, `ko`, `zh`, `id`, `vi` and others | 1 | every count takes segment 0 |
| `en`, `de`, `es`, `nl`, `pt`, `sv` and others | 2 | `n == 1` takes segment 0 |
| `fr`, `hi`, `fil`, `am` and others | 2 | `n == 0 \|\| n == 1` takes segment 0 |
| `ru`, `uk`, `hr`, `sr`, `bs`, `be` | 3 | by the last digit |
| `ar` | 6 | zero, one, two, few, many, other |

Other languages (for example `cs`, `pl` and `ro`) carry rules of their own.

Turkish has no plural agreement after a number, so a Turkish line's second segment is never reached. If your app's first locale is Turkish, Japanese or Chinese, a two-segment English line will look correct throughout development and be wrong the first time the second locale renders.

An unlisted language answers segment 0, which is Laravel's own default: it reads as "this language does not agree with its number" rather than as English. The full table lives in `MessageSelector`, ported from Laravel's `getPluralIndex`.

`Lang.choice` is the facade form and is equivalent:

```dart
Lang.choice('apples', 4);
```

<a name="checking-key-existence"></a>
### Checking Key Existence

Use `Lang.has` to check whether a translation key exists for the current locale before retrieving it:

```dart
if (Lang.has('errors.payment_declined')) {
  return trans('errors.payment_declined');
}
```

<a name="locale-state"></a>
## Locale State

<a name="current-locale"></a>
### Current Locale

`Lang.current` returns the active `Locale`:

```dart
final locale = Lang.current; // Locale('tr')
print(locale.languageCode);  // "tr"
```

<a name="loaded-state"></a>
### Loaded State

`Lang.isLoaded` returns `true` once translations have been loaded for the current locale. Use this to guard against calling `trans()` before the localisation service has finished booting:

```dart
if (Lang.isLoaded) {
  print(trans('welcome'));
}
```

<a name="supported-locales"></a>
### Supported Locales

`Lang.supportedLocales` returns the list of `Locale` objects your app supports, as configured in `localization.supported_locales`:

```dart
final locales = Lang.supportedLocales;
// [Locale('en'), Locale('tr'), Locale('es')]
```

<a name="changing-locale"></a>
## Changing Locale

<a name="setting-the-locale"></a>
### Setting the Locale

Call `Lang.setLocale` to switch the active locale at runtime. By default it also triggers `Magic.reload()` so all widgets rebuild with the new strings:

```dart
// Change locale and rebuild the app
await Lang.setLocale(Locale('tr'));

// Load translations without triggering app reload
await Lang.setLocale(Locale('tr'), reload: false);
```

### Language Picker Example

```dart
WFormSelect<String>(
  value: Lang.current.languageCode,
  options: [
    SelectOption(value: 'en', label: 'English'),
    SelectOption(value: 'tr', label: 'Türkçe'),
    SelectOption(value: 'es', label: 'Español'),
  ],
  onChange: (code) async {
    await Lang.setLocale(Locale(code!));
    Magic.toast(trans('common.language_changed'));
  },
  label: trans('settings.language'),
)
```

<a name="auto-detecting-locale"></a>
### Auto-Detecting Locale

`Lang.detectLocale` returns the best matching `Locale` from the device or browser without changing the current locale. It compares device preferences against `supported_locales` and returns the closest match:

```dart
final detected = Lang.detectLocale();
print(detected); // e.g., Locale('tr')
```

`Lang.detectAndSetLocale` combines detection and activation in one call. It returns the locale that was set:

```dart
// On app start, pick the user's device language automatically
final locale = await Lang.detectAndSetLocale();
print(locale); // e.g., Locale('tr')
```

You can also use `auto_detect_locale: true` in the localisation config to have `LocalizationServiceProvider` call this automatically during boot.

<a name="remembering-the-locale"></a>
### Remembering the Locale

With `auto_detect_locale: true`, every boot picks the device language again, so a language the user chose in a menu would be overwritten on the next launch. Pass `remember: true` to keep the choice:

```dart
await Lang.setLocale(Locale('tr'), remember: true);
```

The locale is stored in the [Vault](../security/vault.md) under `localization.remember_key` (default `magic_locale`), so `VaultServiceProvider` has to be registered. On the next boot `LocalizationServiceProvider` applies a remembered locale first; only without one does it auto-detect or use `localization.locale`. A stored value that is no longer in `supported_locales` is ignored and cleared, and `remember` defaults to `false`, so nothing is stored unless you ask.

`Lang.forgetLocale` clears the stored choice. The current locale stays as it is; the next boot auto-detects (or uses `localization.locale`) again:

```dart
await Lang.forgetLocale();
```

<a name="setting-supported-locales-at-runtime"></a>
### Setting Supported Locales at Runtime

If you need to change the supported locale list after boot (for example, after loading user preferences from the server), use `Lang.setSupportedLocales`:

```dart
Lang.setSupportedLocales([Locale('en'), Locale('fr'), Locale('de')]);
```

<a name="reacting-to-locale-changes"></a>
## Reacting to Locale Changes

The `Translator` underlying `Lang` extends Flutter's `ChangeNotifier`. Use `Lang.addListener` and `Lang.removeListener` to subscribe to locale changes without a `BuildContext`:

```dart
class LocaleAwareService {
  LocaleAwareService() {
    Lang.addListener(_onLocaleChanged);
  }

  void _onLocaleChanged() {
    // Re-format any locale-sensitive values
    print('Locale changed to: ${Lang.current}');
  }

  void dispose() {
    Lang.removeListener(_onLocaleChanged);
  }
}
```

Listeners fire after every successful `setLocale` or `detectAndSetLocale` call, so they are a reliable hook for updating any state that depends on the current locale outside the widget tree.

<a name="flutter-integration-delegate"></a>
## Flutter Integration (Delegate)

When you use a plain `MaterialApp` from `package:material_ui/material_ui.dart` (rather than `MagicApp`), you must pass `Lang.delegate` to `localizationsDelegates` so Flutter's localisation lifecycle triggers translation reloads when the device locale changes. `GlobalMaterialLocalizations.delegates` already carries the Material, Cupertino and Widgets delegates:

```dart
MaterialApp(
  localizationsDelegates: [
    Lang.delegate,
    ...GlobalMaterialLocalizations.delegates,
  ],
  supportedLocales: Lang.supportedLocales,
  home: const HomePage(),
)
```

`Lang.delegate` is a `const LocalizationsDelegate<Translator>`. It implements `isSupported` by checking against `localization.supported_locales` from config and delegates `load` to the `Translator` singleton.

> [!NOTE]
> When you use `MagicApp`, the delegate is wired automatically by the framework when `LocalizationServiceProvider` is registered. You only need to add it manually when bypassing `MagicApp`.

<a name="automatic-http-headers"></a>
## Automatic HTTP Headers

When `LocalizationServiceProvider` is registered, Magic automatically attaches `Accept-Language` and `X-Timezone` to every outgoing HTTP request via `LocalizationInterceptor`, and `X-Device-Locale` when you turn it on. No other setup is required.

| Header | Value | Example |
|:---|:---|:---|
| `Accept-Language` | Current locale language code | `en`, `tr`, `es` |
| `X-Timezone` | Current IANA timezone identifier | `Europe/Istanbul`, `America/New_York` |
| `X-Device-Locale` | The device's first preferred language, as a BCP 47 tag (only with `send_device_locale: true`) | `pt-BR`, `de`, `zh-Hans-CN` |

Every value is resolved at request-time, so it always reflects the locale and timezone that are active when the request is dispatched.

`Accept-Language` carries the language code of the app's current locale. `X-Device-Locale` carries what the device or browser prefers, even a language the app does not ship, which is what a backend needs to learn which languages its users speak. It is read from `PlatformDispatcher.locale` (the browser's `navigator.languages` on the web) and left out when the platform reports no language (`und`).

`X-Device-Locale` is off until `send_device_locale` is `true` in `config/localization.dart`. A web app calling an API on another origin has its requests preflighted, and a server that lists its allowed headers (as it already must for `X-Timezone`) refuses a header it does not list, so add `X-Device-Locale` to that list before you turn it on.

```dart
// When the current locale is 'tr', the timezone is 'Europe/Istanbul', the
// device prefers Brazilian Portuguese and send_device_locale is true, every
// Http.get/post/put/delete call automatically includes:
//
//   Accept-Language: tr
//   X-Timezone: Europe/Istanbul
//   X-Device-Locale: pt-BR
//
// This works transparently, no configuration needed.
final response = await Http.get('/api/profile');
```

> [!NOTE]
> `LocalizationInterceptor` is registered automatically by `LocalizationServiceProvider`. You do not need to add it to your provider list or network configuration manually.

### Timezone Detection

Set `auto_detect_timezone` to `true` in `config/localization.dart` (it defaults to
`false`) and Magic resolves the device's real IANA timezone identifier on boot,
reading it from the platform's native APIs via the `flutter_timezone` package. The
resolved value is sent as the `X-Timezone` header on every outgoing request, so the
backend can interpret the client's timestamps.

```dart
// config/localization.dart
'auto_detect_timezone': true,
'timezone': 'UTC', // the fallback when detection cannot resolve a zone
```

You do not need any timezone detection code of your own. When detection cannot
resolve a valid identifier, the configured `timezone` stays in place; Magic does
not guess a zone from the device's UTC offset, because an offset does not identify
a zone (many zones share an offset and differ in DST rules). On tvOS and under
`flutter run -d flutter-tester` detection is bypassed entirely, so the configured
`timezone` always applies.

<a name="cli-commands"></a>
## CLI Commands

### Create Translation File

```bash
dart run magic:dowel make:lang fr
dart run magic:dowel make:lang de
dart run magic:dowel make:lang tr
```

This command creates `assets/lang/<code>.json`. When `assets/lang/en.json` exists, the new file gets a copy of its key tree with every value copied verbatim, ready for a translator; otherwise the file is an empty `{}`. Use `--from=<code>` to copy another catalogue and `--force` to overwrite an existing file:

```bash
dart run magic:dowel make:lang tr --from=en
```

The command does not edit `pubspec.yaml`: add the new file under `flutter: assets:` yourself (see Register Assets under [Configuration](#configuration)).

> [!TIP]
> Keep your translation keys organised by feature (auth, validation, users, etc.) for easier maintenance.

<a name="development-hot-restart"></a>
## Development: Hot Restart

During development, Magic attempts to bypass Flutter's asset bundle cache so that translation JSON changes can be picked up on **hot restart** (`Shift+R`) without a full rebuild.

| Platform | Mechanism | Reliability |
|:---|:---|:---|
| Web (Chrome) | Fetches JSON via HTTP with cache-busting query parameter | Verified |
| macOS / Linux / Windows | Reads JSON from disk via `dart:io` | Best-effort (works when `flutter run` sets the working directory to the project root) |
| iOS / Android | Attempts disk read via `dart:io`, falls back to `rootBundle` | Limited (asset files are typically not on disk) |

This behaviour is **debug-mode only** (`kDebugMode`). Release builds use Flutter's standard `rootBundle` with full caching for optimal performance.

> [!NOTE]
> Hot **reload** (lowercase `r`) only reloads Dart code and cannot pick up asset changes. Use hot **restart** (`Shift+R`) to see translation updates.

<a name="related-documentation"></a>
## Related Documentation

- [Validation](./validation.md)
- [Carbon](./carbon.md)
- [Configuration](../getting-started/configuration.md)
- [HTTP Client](../basics/http-client.md)
