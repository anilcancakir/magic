# UI Helpers

The UI helpers are context-free UI feedback utilities, reactive widget builders, declarative page-title management, responsive layouts, form-processing helpers, and data-loading shortcuts that integrate with the controller state lifecycle.

- [Introduction](#introduction)
- [Snackbars](#snackbars)
    - [Typed Snackbars](#typed-snackbars)
- [Dialogs](#dialogs)
    - [Custom Dialogs](#custom-dialogs)
    - [Confirmation Dialogs](#confirmation-dialogs)
- [Loading Overlay](#loading-overlay)
- [Toast Messages](#toast-messages)
- [Configuration](#configuration)
- [MagicBuilder](#magic-builder)
- [MagicSelector](#magic-selector)
- [MagicTitle](#magic-title)
- [MagicResponsiveView](#magic-responsive-view)
    - [Extended Breakpoints](#extended-breakpoints)
    - [Context Helpers](#context-helpers)
- [Advanced MagicFormData](#advanced-magic-form-data)
    - [Processing State](#processing-state)
    - [Granular Rebuilds with processingListenable](#processing-listenable)
- [Data Loading Helpers](#data-loading-helpers)
    - [fetchList](#fetch-list)
    - [fetchOne](#fetch-one)
    - [Rendering State with renderState](#render-state)
- [Gotchas](#gotchas)
- [Related Documentation](#related-documentation)

<a name="introduction"></a>
## Introduction

The `Magic` facade shows snackbars, dialogs, confirmations, loading overlays and toasts from **anywhere** (controllers, services or callbacks) without passing `BuildContext`.

```dart
// No context needed
Magic.success('Done', 'User created successfully');
Magic.confirm(title: 'Delete?', message: 'This cannot be undone');
Magic.loading();
```

<a name="snackbars"></a>
## Snackbars

Show notification messages at the bottom of the screen, or at the top when `view.snackbar.position` is `'top'`.

### Basic Snackbar

```dart
Magic.snackbar('Title', 'Message');
```

<a name="typed-snackbars"></a>
### Typed Snackbars

Use typed helpers for semantic styling:

```dart
Magic.success('Success', 'Operation completed');  // Green
Magic.error('Error', 'Something went wrong');     // Red
Magic.snackbar('Info', 'New update available', type: 'info');        // Blue
Magic.snackbar('Warning', 'Low storage space', type: 'warning');     // Amber
```

`success` and `error` are shortcuts; `type` takes `'success'`, `'error'`, `'info'` (the default) or `'warning'`, the keys of `view.snackbar.style`.

### With Custom Duration

```dart
Magic.snackbar(
  'Custom',
  'Message',
  type: 'info',
  duration: Duration(seconds: 5),
);
```

<a name="dialogs"></a>
## Dialogs

<a name="custom-dialogs"></a>
### Custom Dialogs

Display any widget in a centred dialog:

```dart
Magic.dialog(
  WDiv(
    className: 'p-6 bg-white rounded-xl max-w-md',
    children: [
      WText('Custom Dialog', className: 'text-xl font-bold'),
      WText('Any content goes here.', className: 'text-gray-600 mt-2'),
      WDiv(
        className: 'flex justify-end gap-4 mt-6',
        children: [
          WButton(
            onTap: () => Magic.closeDialog(),
            className: 'px-4 py-2 text-gray-600',
            child: WText('Cancel'),
          ),
          WButton(
            onTap: () {
              // Handle action
              Magic.closeDialog();
            },
            className: 'px-4 py-2 bg-primary text-white rounded-lg',
            child: WText('Confirm'),
          ),
        ],
      ),
    ],
  ),
);
```

### Close Dialog

```dart
Magic.closeDialog();
```

Pass a value to answer the future `Magic.dialog<T>` returned; without one it completes with `null`, as a barrier tap does:

```dart
final String? name = await Magic.dialog<String>(RenameForm());

// Inside RenameForm:
Magic.closeDialog('Living room');
```

`Magic.closeDialog()` closes whatever is on top, a page too when no dialog is open. A `Magic.loading()` overlay in front goes together with the dialog beneath it, so a form that saves under the overlay calls `closeDialog()` and `closeLoading()` in either order; without a dialog beneath, the page stays. `MagicRoute.back()` closes an open dialog by itself, so do not call both for one dialog.

<a name="confirmation-dialogs"></a>
### Confirmation Dialogs

Ask the user to confirm an action:

```dart
final confirmed = await Magic.confirm(
  title: 'Delete Item',
  message: 'Are you sure you want to delete this item?',
  confirmText: 'Delete',
  cancelText: 'Cancel',
);

if (confirmed == true) {
  await deleteItem();
}
```

On every platform but iOS the dialog's route is named by `title`, so a screen reader has a name to announce when it opens. On iOS the route has no name, because the focus moves to the title and VoiceOver would read it twice. A dialog drawn by your own confirm builder on `MagicViewRegistry` sets its own semantics.

On Android the two buttons take a touch within 48 by 48 logical pixels around them, the size the platform asks for. They are drawn no larger, iOS is as drawn, and a touch on a drawn button goes to it even where the other one's area reaches that far.

### Dangerous Actions

Use `isDangerous: true` for destructive confirmations (styled in red):

```dart
final confirmed = await Magic.confirm(
  title: 'Delete Account',
  message: 'This action cannot be undone. All your data will be permanently removed.',
  confirmText: 'Delete Forever',
  isDangerous: true,
);

if (confirmed == true) {
  await deleteAccount();
  MagicRoute.to('/goodbye');
}
```

<a name="loading-overlay"></a>
## Loading Overlay

Show a blocking loading overlay during async operations.

### Show Loading

```dart
Magic.loading();

// With message
Magic.loading(message: 'Please wait...');
```

### Close Loading

```dart
Magic.closeLoading();
```

It closes the loading overlay and nothing else: a dialog opened over it stays, and with the overlay gone it does nothing. `MagicRoute.back()` takes the overlay away together with the page, so both can stand in one handler, in either order.

### Pattern: Wrap Async Operations

```dart
Future<void> submitForm() async {
  Magic.loading(message: 'Saving...');
  try {
    await api.save(data);
    Magic.success('Saved', 'Your changes have been saved');
  } catch (e) {
    Magic.error('Error', e.toString());
  } finally {
    Magic.closeLoading();
  }
}
```

### Controller Pattern

```dart
class OrderController extends MagicController with MagicStateMixin<Order> {
  Future<void> placeOrder(Map<String, dynamic> data) async {
    Magic.loading(message: trans('orders.processing'));
    
    try {
      final response = await Http.post('/orders', data: data);
      
      if (response.successful) {
        setSuccess(Order.fromMap(response.data));
        Magic.success(
          trans('common.success'),
          trans('orders.placed'),
        );
        MagicRoute.to('/orders/${response['id']}');
      } else {
        Magic.error(trans('common.error'), response.userMessage ?? trans('orders.failed'));
      }
    } finally {
      Magic.closeLoading();
    }
  }
}
```

<a name="toast-messages"></a>
## Toast Messages

Show brief, non-intrusive messages (centred, pill-shaped):

```dart
Magic.toast('Item added to cart');

// Custom duration
Magic.toast('Copied!', duration: Duration(seconds: 1));
```

Toasts are ideal for quick confirmations that don't require user interaction. A toast and a snackbar are live regions, so a screen reader speaks them as they appear; a builder registered on `MagicViewRegistry` sets its own semantics.

<a name="configuration"></a>
## Configuration

Customise appearance via `lib/config/view.dart`; any key you leave out keeps its default from `defaultViewConfig`. The defaults pair every neutral colour with a `dark:` peer, so the panels follow the app's `WindTheme` brightness:

```dart
Map<String, dynamic> get viewConfig => {
  'view': {
    // Snackbar styling
    'snackbar': {
      'position': 'bottom', // or 'top'
      'duration': 4000,
      'style': {
        'success': 'bg-green-500 text-white p-4 rounded-lg',
        'error': 'bg-red-500 text-white p-4 rounded-lg',
        'info': 'bg-blue-500 text-white p-4 rounded-lg',
        'warning': 'bg-amber-500 text-white p-4 rounded-lg',
      },
    },

    // Dialog container; the barrier keys also apply to Magic.confirm
    'dialog': {
      'barrier_dismissible': true,
      'barrier_color': 'bg-black/50 dark:bg-black/70',
      'class': 'bg-white dark:bg-gray-900 rounded-xl p-6 shadow-2xl max-w-lg',
    },

    // Confirmation dialog
    'confirm': {
      'container_class': 'bg-white dark:bg-gray-900 rounded-xl p-6 shadow-2xl w-80',
      'title_class': 'text-lg font-bold text-gray-900 dark:text-gray-100',
      'message_class': 'text-gray-600 dark:text-gray-400 mt-2',
      'actions_class': 'flex flex-row justify-end gap-2 mt-6 w-full',
      'button_cancel_class': 'px-4 py-2 text-gray-600 dark:text-gray-400',
      'button_confirm_class': 'px-4 py-2 bg-primary text-white rounded-lg',
      'button_confirm_text_class': 'text-white',
      'button_danger_class': 'px-4 py-2 bg-red-500 text-white rounded-lg',
      'button_danger_text_class': 'text-white',
    },

    // Loading overlay
    'loading': {
      'barrier_class': 'bg-black/50 dark:bg-black/70',
      'container_class': 'bg-white dark:bg-gray-900 rounded-xl p-6 shadow-2xl',
      'spinner_class': 'text-primary',
      'text_class': 'text-gray-600 dark:text-gray-400 text-sm mt-4',
    },

    // Toast
    'toast': {
      'duration': 2000,
      'class': 'bg-gray-800 dark:bg-gray-700 text-white px-6 py-3 rounded-full shadow-lg',
    },
  },
};
```

| Key | Effect |
|:---|:---|
| `snackbar.position` | `'bottom'` (the default) or `'top'`; toasts always show at the bottom, and what shows there stays above an open keyboard |
| `dialog.barrier_dismissible` | Whether a tap on the barrier closes `Magic.dialog` and `Magic.confirm`; an explicit `Magic.dialog(barrierDismissible:)` wins |
| `dialog.barrier_color`, `loading.barrier_class` | The barrier takes the `bg-*` colour of the className, `dark:` peers included; for a className without one, the dialog, confirm and loading overlays (all opened through `showDialog`) use the app's dialog theme `barrierColor` (an ambient `DialogTheme`, then `ThemeData.dialogTheme`), and `Colors.black54` when neither sets one |
| `confirm.actions_class` | The row that holds the two buttons, the space above it (`mt-6`) included; the string replaces the default whole, so keep `flex flex-row` in it |
| `confirm.button_confirm_text_class`, `confirm.button_danger_text_class` | The confirm label's className, picked by `isDangerous`; set it with the button class, since the label's own text colour wins over the button's |

> [!TIP]
> Use `wind_kit` utility classes in your config for consistent styling across all UI helpers.

<a name="magic-builder"></a>
## MagicBuilder

`MagicBuilder<T>` is a concise reactive widget that rebuilds a subtree whenever a `ValueListenable<T>` changes. It wraps `ValueListenableBuilder` but drops the unused `context` and `child` parameters so the builder closure stays focused on the value.

```dart
MagicBuilder<int>(
  listenable: controller.counterNotifier,
  builder: (count) => WText('$count'),
)
```

The two required parameters are:

| Parameter | Type | Purpose |
|:---|:---|:---|
| `listenable` | `ValueListenable<T>` | The notifier to observe |
| `builder` | `Widget Function(T value)` | Called on every change with the new value |

When you also need `BuildContext` inside the builder, wrap the `MagicBuilder` in a `Builder`:

```dart
Builder(
  builder: (context) {
    final theme = Theme.of(context);
    return MagicBuilder<bool>(
      listenable: controller.enabledNotifier,
      builder: (enabled) => Switch(
        value: enabled,
        activeThumbColor: theme.colorScheme.primary,
        onChanged: (_) => controller.toggle(),
      ),
    );
  },
)
```

The classic use case is a multi-section view where only one section depends on a notifier:

```dart
class MonitorShowView extends MagicView<MonitorController> {
  const MonitorShowView({super.key});

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        // Rebuilds only when checksNotifier fires
        MagicBuilder<List<MonitorCheck>>(
          listenable: controller.checksNotifier,
          builder: (checks) => _buildStatsSection(checks),
        ),

        // Rebuilds only when the toggle changes
        MagicBuilder<bool>(
          listenable: controller.realTimeEnabledNotifier,
          builder: (enabled) => Switch(
            value: enabled,
            onChanged: (_) => controller.toggleRealTime(),
          ),
        ),
      ],
    );
  }
}
```

> [!TIP]
> For E2E drivability, prefer `MagicBuilder` over `setState` on the parent widget. Targeted subtree rebuilds keep interactive element identity stable so E2E agents (tapir) do not lose their references mid-action.

<a name="magic-selector"></a>
## MagicSelector

`MagicSelector<C, T>` rebuilds one subtree when one part of a controller changes, and leaves it alone the rest of the time. Reach for it when `MagicBuilder` cannot help, which is whenever the thing you want to watch is a plain field on a `MagicController` rather than a `ValueListenable`.

```dart
MagicSelector<GuideController, String>(
  controller: controller,
  selector: (GuideController c) => c.countLabel,
  builder: (String label) => Text(label),
)
```

### What it is for

`refreshUI()` notifies every listener, and `MagicStatefulViewState` answers by calling `setState` on the whole view. That is the right default: a controller does not know which of its fields a screen reads, and a view that rebuilds is always correct.

It stops being cheap on a screen where one field changes often and most of the screen does not care. A search field is the worked example. Every keystroke is a notification, and one keystroke on a real screen was measured rebuilding 220 styled containers, almost none of which could have looked different.

### How it avoids the rebuild

It caches the widget the builder returned and, while the selected value compares equal, returns that same **instance**. `Element.updateChild` short circuits when the new widget is `==` to the mounted one, so an identical instance ends the descent there and the subtree is never visited.

That is what makes it work under a parent that rebuilds anyway. A widget that merely skipped its own `setState` would still be rebuilt from above, which is the situation inside every `MagicStatefulView`.

### The contract

`builder` must be a pure function of the value it is handed. A cached child cannot see anything else the closure captured:

```dart
// WRONG: `total` is captured and nothing here watches it, so the line reads
// a stale total for as long as `count` happens not to move.
MagicSelector<C, int>(
  controller: c,
  selector: (C c) => c.count,
  builder: (int count) => Text('$count of $total'),
)
```

Select both instead. A Dart record has value equality, so it compares by content and the cache still holds:

```dart
MagicSelector<C, (int, int)>(
  controller: c,
  selector: (C c) => (c.count, c.total),
  builder: ((int, int) v) => Text('${v.$1} of ${v.$2}'),
)
```

Reading an `InheritedWidget` inside the cached subtree needs no selection. `Theme.of`, `MediaQuery.of` and `WindTheme.of` register their own dependency, and the framework rebuilds a dependent element directly rather than through its parent.

The word doing the work there is **inside**. A lookup written in the enclosing `build` and captured by the closure is the captured-`total` hole wearing different clothes, and a dark-mode toggle is a likelier way to meet it:

```dart
// WRONG: `context` belongs to the view's build, so a theme change rebuilds the
// view, the cache is served, and this subtree keeps the old theme.
MagicSelector<C, int>(
  controller: c,
  selector: (C c) => c.count,
  builder: (int n) => WText(
    '$n',
    className: Theme.of(context).brightness == Brightness.dark ? 'text-white' : 'text-gray-900',
  ),
)

// Right: the lookup happens inside the built subtree, which registers its own
// dependency.
MagicSelector<C, int>(
  controller: c,
  selector: (C c) => c.count,
  builder: (int n) => Builder(
    builder: (BuildContext inner) => WText(
      '$n',
      className: Theme.of(inner).brightness == Brightness.dark ? 'text-white' : 'text-gray-900',
    ),
  ),
)
```

### Equality

Plain `==`, deliberately. A selector that returns a freshly built `List` or `Map` never matches its own cache, because Dart gives collections identity equality, and the subtree then rebuilds on every notification exactly as it would have without the widget.

Deep comparison was the alternative and is worse where it matters: walking a ten thousand element list on every keystroke costs more than the rebuild it prevents. Select a scalar, a record, or an object whose identity is stable across notifications.

> [!NOTE]
> `MagicSelector` does not replace `MagicBuilder`. Use `MagicBuilder` when the source already is a `ValueListenable`, such as `MagicFormData.processingListenable`; use `MagicSelector` when the source is the controller itself.

<a name="magic-title"></a>
## MagicTitle

`MagicTitle` is a declarative title-override widget. Wrap any part of the widget tree with it to push a page title through `TitleManager` while the widget is mounted. The configured app-name suffix is applied automatically.

```dart
class UserProfileView extends MagicView<UserController> {
  @override
  Widget build(BuildContext context) {
    return MagicTitle(
      title: 'Edit Profile',
      child: Column(
        children: [
          // page content
        ],
      ),
    );
  }
}
```

The constructor accepts two required parameters:

| Parameter | Type | Purpose |
|:---|:---|:---|
| `title` | `String` | The page title to display |
| `child` | `Widget` | The subtree to render |

`MagicTitle` sets the title override when it mounts, updates it when `title` changes, and clears its own in `dispose`, leaving the one another `MagicTitle` set since. This makes it safe for data-dependent titles that resolve after the route is already mounted:

```dart
MagicTitle(
  title: controller.isSuccess ? controller.rxState!.name : 'Loading...',
  child: _buildContent(),
)
```

> [!NOTE]
> `MagicTitle` updates the browser tab title on web and integrates with route-level title observers. It does not replace the `.title()` method on a route definition. Use `.title()` for static route titles and `MagicTitle` for dynamic or data-dependent ones.

<a name="magic-responsive-view"></a>
## MagicResponsiveView

`MagicResponsiveView<T extends MagicController>` is an abstract view base class that dispatches to a different widget method depending on the current screen width. Breakpoints are read from the active `WindThemeData.screens` so they stay consistent with your `wind_kit` utility classes.

Subclass it and override the layout methods you need:

```dart
class DashboardView extends MagicResponsiveView<DashboardController> {
  const DashboardView({super.key});

  @override
  Widget phone(BuildContext context) => MobileDashboard();

  @override
  Widget tablet(BuildContext context) => TabletDashboard();

  @override
  Widget desktop(BuildContext context) => DesktopDashboard();
}
```

The dispatch order is:

| Condition | Method called |
|:---|:---|
| `width < 320 px` | `watch(context)` |
| `width < sm` (default 640 px) | `phone(context)` |
| `width < lg` (default 1024 px) | `tablet(context)` |
| `width >= lg` | `desktop(context)` |

Only `phone` is abstract; the others fall back up the chain by default (`watch` calls `phone`, `tablet` calls `phone`, `desktop` calls `tablet`). Override only the breakpoints where your layout actually differs.

<a name="extended-breakpoints"></a>
### Extended Breakpoints

For fine-grained control over every Wind breakpoint, extend `MagicResponsiveViewExtended<T>` instead:

```dart
class AdminView extends MagicResponsiveViewExtended<AdminController> {
  const AdminView({super.key});

  @override
  Widget xs(BuildContext context) => MobileAdminView();   // < 320 px

  @override
  Widget sm(BuildContext context) => PhoneAdminView();    // >= 320, < sm

  @override
  Widget lg(BuildContext context) => TabletAdminView();   // >= md, < lg

  @override
  Widget xxl(BuildContext context) => WideAdminView();    // >= xl
}
```

Methods that you do not override cascade to the next smaller breakpoint, so you only implement the layouts where behaviour changes.

<a name="context-helpers"></a>
### Context Helpers

The `MagicResponsiveContext` extension on `BuildContext` exposes breakpoint checks for use inside any `build` method:

```dart
Widget build(BuildContext context) {
  if (context.isDesktop) {
    return Row(children: [_sidebar(), _content()]);
  }
  return _content();
}
```

Available getters:

| Getter | Type | Meaning |
|:---|:---|:---|
| `screenWidth` | `double` | `MediaQuery.of(context).size.width` |
| `screenHeight` | `double` | `MediaQuery.of(context).size.height` |
| `isPhone` | `bool` | Width is below the `md` breakpoint |
| `isTablet` | `bool` | Width is from `md` up to, but not including, `lg` |
| `isDesktop` | `bool` | Width is at or above `lg` |
| `activeBreakpoint` | `String` | Current Wind breakpoint name (e.g. `'md'`) |
| `isAtLeast(String)` | `bool` | True if screen is at or above the given breakpoint |

<a name="advanced-magic-form-data"></a>
## Advanced MagicFormData

The basics of `MagicFormData` are covered in the [Forms](forms.md) page. This section documents the processing-state API that powers submit flows.

<a name="processing-state"></a>
### Processing State

`process<T>()` wraps an async action with automatic processing-state management. It sets `isProcessing` to `true` before the action and back to `false` when it completes (whether it succeeds or throws). If `process()` is called again while already running, it throws a `StateError` to prevent duplicate submissions.

```dart
Future<void> _submit() async {
  if (!form.validate()) return;

  await form.process(() => controller.updateProfile(
    name: form.get('name'),
    email: form.get('email'),
  ));
}
```

| Member | Type | Description |
|:---|:---|:---|
| `process<T>(Future<T> Function() action)` | `Future<T>` | Runs `action` with automatic `isProcessing` tracking |
| `isProcessing` | `bool` | `true` while `process()` is executing |
| `processingListenable` | `ValueListenable<bool>` | Notifier backing `isProcessing`; use with `MagicBuilder` |

<a name="processing-listenable"></a>
### Granular Rebuilds with processingListenable

Use `form.processingListenable` together with `MagicBuilder<bool>` to rebuild only the submit button while the rest of the form stays static. This keeps the widget tree stable during the async operation:

```dart
MagicBuilder<bool>(
  listenable: form.processingListenable,
  builder: (isProcessing) => WButton(
    semanticLabel: 'Save profile',
    isLoading: isProcessing,
    onTap: isProcessing ? null : _submit,
    child: WText(trans('common.save')),
  ),
)
```

Passing `null` to `onTap` while `isProcessing` is `true` also prevents double-tap submissions because `form.process()` would throw a `StateError` on a concurrent call regardless.

<a name="data-loading-helpers"></a>
## Data Loading Helpers

Controllers that mix in `MagicStateMixin<T>` gain two convenience methods for the most common data-fetch patterns. Both methods handle the full loading/success/error/empty lifecycle automatically.

<a name="fetch-list"></a>
### fetchList

`fetchList<E>()` fetches a paginated or plain list from a URL and maps each item through a `fromMap` factory. It is generic over the element type `E` and expects the controller's state type `T` to be `List<E>`.

```dart
class UserController extends MagicController with MagicStateMixin<List<User>> {
  @override
  void onInit() {
    super.onInit();
    fetchList<User>('/api/users', User.fromMap);
  }
}
```

Signature:

```dart
Future<void> fetchList<E>(
  String url,
  E Function(Map<String, dynamic>) fromMap, {
  String dataKey = 'data',
  Map<String, dynamic>? query,
  Map<String, String>? headers,
})
```

| Parameter | Default | Description |
|:---|:---|:---|
| `url` | required | The endpoint to GET |
| `fromMap` | required | Factory that maps a JSON object to type `E` |
| `dataKey` | `'data'` | Key in the response payload that holds the list |
| `query` | `null` | Optional query-string parameters |
| `headers` | `null` | Optional request headers |

The helper sets `setLoading()` before the request. On success it calls `setSuccess(items)`. If the list is absent or empty it calls `setEmpty()`. On a failed response it calls `setError(message)`.

<a name="fetch-one"></a>
### fetchOne

`fetchOne()` fetches a single resource and maps it through a `fromMap` factory.

```dart
class UserController extends MagicController with MagicStateMixin<User> {
  @override
  void onInit() {
    super.onInit();
    fetchOne('/api/users/1', User.fromMap);
  }
}
```

Signature:

```dart
Future<void> fetchOne(
  String url,
  T Function(Map<String, dynamic>) fromMap, {
  String dataKey = 'data',
  Map<String, dynamic>? query,
  Map<String, String>? headers,
})
```

The parameters are identical to `fetchList`. The helper sets `setLoading()`, then on a successful response calls `setSuccess(fromMap(data[dataKey]))`. On failure or a malformed payload it calls `setError(message)`.

<a name="render-state"></a>
### Rendering State with renderState

After either fetch helper resolves, use `renderState` to build the UI declaratively against `rxStatus`:

```dart
class UserProfileView extends MagicView<UserController> {
  @override
  Widget build(BuildContext context) {
    return controller.renderState(
      (user) => UserCard(user: user),
      onLoading: const Center(child: CircularProgressIndicator()),
      onError: (msg) => WText('Error: $msg', className: 'text-red-500'),
      onEmpty: WText('No user found.', className: 'text-gray-400'),
    );
  }
}
```

`renderState` uses `AnimatedBuilder` on the controller so the view rebuilds automatically whenever status or state changes. `onLoading`, `onError` and `onEmpty` are optional; omitted states fall back to built-in default widgets.

<a name="gotchas"></a>
## Gotchas

| Mistake | Fix |
|:---|:---|
| Calling `Magic.info()` or `Magic.warning()` | Only `success` and `error` have shortcuts; use `Magic.snackbar(title, message, type: 'info')` or `type: 'warning'` |
| A light `button_confirm_class` with a white confirm label | The label has its own className; set `view.confirm.button_confirm_text_class` (or `button_danger_text_class`) to a text colour that reads on the button |
| Calling `Magic.loading()` and not closing it when the work throws | Close it in a `finally` block with `Magic.closeLoading()`, or the blocking overlay stays on screen |
| A `MagicSelector` builder that reads a value from the enclosing `build` | The cached subtree never sees it change; select every value the builder needs (a record compares by content) and do inherited lookups inside a `Builder` |
| A `MagicSelector` selector that returns a fresh `List` or `Map` | Collections compare by identity, so it rebuilds on every notification; select a scalar, a record or an object with a stable identity |
| Mixing `context.isPhone` with `MagicResponsiveView.phone` | They use different breakpoints: `isPhone` is below `md`, while `phone` runs below `sm`; pick one source of truth per screen |
| Calling `form.process()` again while it is running | It throws a `StateError`; disable the button with `isProcessing` from `processingListenable` |

<a name="related-documentation"></a>
## Related Documentation

- [Views](./views.md)
- [Forms](./forms.md)
- [Controllers](./controllers.md)
- [Routing](./routing.md)
