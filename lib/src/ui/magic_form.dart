import 'dart:async';
import 'dart:ui' show FlutterView;

import 'package:flutter/foundation.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../concerns/validates_requests.dart';
import '../http/magic_controller.dart';
import '../routing/magic_overlay_page.dart';
import 'magic_form_data.dart';

/// A Form widget that integrates with Magic's validation system.
///
/// `MagicForm` wraps Flutter's [Form] widget and shows the controller's
/// server-side validation errors on their fields.
///
/// While such an error stands, every field validates live, and a field that
/// still shows an error when the last one goes does so until it is clean. A
/// screen reader hears an error once, when it arrives (all that arrive together
/// in one announcement), and again when its text changes or a new submit is
/// refused.
///
/// ## Usage with MagicFormData (Recommended)
///
/// ```dart
/// class _RegisterViewState extends MagicStatefulViewState<AuthController, RegisterView> {
///   late final form = MagicFormData({
///     'email': '',
///     'password': '',
///     'accept_terms': false,
///   }, controller: controller);
///
///   @override
///   Widget build(BuildContext context) {
///     return MagicForm(
///       formData: form,  // Auto-extracts formKey and controller
///       child: Column(
///         children: [
///           form.field('email', rules: [Required(), Email()]),
///           form.checkbox('accept_terms'),
///           WButton(
///             onTap: () {
///               if (form.validate()) {
///                 controller.register(form.data);
///               }
///             },
///             child: Text('Submit'),
///           ),
///         ],
///       ),
///     );
///   }
/// }
/// ```
///
/// ## Usage with explicit formKey (Legacy)
///
/// ```dart
/// MagicForm(
///   formKey: _formKey,
///   controller: controller,
///   child: Column(...),
/// )
/// ```
class MagicForm extends StatefulWidget {
  /// The form data manager (recommended).
  ///
  /// When provided, `formKey` and `controller` are automatically extracted.
  final MagicFormData? formData;

  /// The form key for accessing form state.
  ///
  /// Optional when `formData` is provided.
  final GlobalKey<FormState>? formKey;

  /// The controller that may contain server-side validation errors.
  ///
  /// Optional when `formData` is provided.
  final MagicController? controller;

  /// The form content.
  final Widget child;

  /// When the form validates by itself, [AutovalidateMode.disabled] if null.
  ///
  /// While the controller has a server error for this form, every field
  /// validates on every change instead, whatever the mode.
  final AutovalidateMode? autovalidateMode;

  /// Called when one of the form fields changes.
  final VoidCallback? onChanged;

  /// Enables the form to veto attempts by the user to dismiss the
  /// [ModalRoute] that contains the form.
  ///
  /// Asked on a back attempt (system back, `Navigator.maybePop`); the route
  /// pops only when the future answers `true`, and a second attempt while
  /// one is pending is not asked again. While it is set the route cannot be
  /// swiped away: the route holds one pop veto (a `PopEntry`) for every
  /// guarded `MagicForm` on it. A back attempt asks each form's callback in
  /// turn, in the order the forms mounted, and stops at the first refusal.
  /// When all approve, the veto is lifted only while `Navigator.maybePop`
  /// runs again (microtasks, no frame, unless the route also carries a
  /// legacy async `willPop` callback), so the route's own pop logic decides: a
  /// web overlay that closes through the browser steps the browser back. As
  /// with `maybePop`, an answer that arrives after the route, or the page
  /// holding its navigator, left the top of the stack is dropped, and an
  /// approved back on the first route bubbles through each enclosing
  /// navigator, then out of the app (on Android that closes it, including
  /// for a programmatic `maybePop`); the veto is back before the exit goes to
  /// the platform. A route that another pop entry still vetoes (a
  /// `PopScope(canPop: false)`) is not asked again: that entry was notified by
  /// the back itself and keeps its own answer.
  ///
  /// Three differences from Flutter's deprecated `Form.onWillPop`, which come
  /// with the move to pop entries: `Navigator.maybePop` answers `true` at once
  /// rather than after the callback, an exception the callback throws is
  /// reported through `FlutterError.reportError` instead of from the
  /// `maybePop` call, and a legacy `willPop` callback on the same route is
  /// asked a second time by the approved back. `Navigator.pop` is never
  /// vetoed, as before.
  final Future<bool> Function()? onWillPop;

  /// Restoration ID to save and restore the state of the [Form].
  final String? restorationId;

  /// Creates a MagicForm.
  ///
  /// Either `formData` or both `formKey` and `controller` must be provided.
  const MagicForm({
    super.key,
    this.formData,
    this.formKey,
    this.controller,
    required this.child,
    this.autovalidateMode,
    this.onChanged,
    this.onWillPop,
    this.restorationId,
  }) : assert(
         formData != null || controller != null,
         'Either formData or controller must be provided',
       );

  @override
  State<MagicForm> createState() => _MagicFormState();
}

class _MagicFormState extends State<MagicForm> {
  /// How long Flutter's own form waits on iOS, where VoiceOver drops an
  /// announcement made while it still reads what the tap did.
  static const Duration _iosAnnouncementDelay = Duration(seconds: 1);

  /// The guard of the route this form vetoes on, while it has a callback.
  _RouteGuard? _guard;

  /// The key of the [Form] when the widget brings none.
  final GlobalKey<FormState> _ownFormKey = GlobalKey<FormState>();

  /// The error map of the refusal on show, null while there is none.
  ///
  /// Every refusal brings a map of its own, so another instance is a new
  /// refusal even with the same texts. Editing a field only removes its key.
  Map<String, String>? _refusal;

  /// What a screen reader last heard of each field since [_refusal] arrived,
  /// null for a field without an error.
  final Map<FormFieldState<dynamic>, String?> _heard =
      <FormFieldState<dynamic>, String?>{};

  /// Server errors that were heard from a field that has left the page. It
  /// comes back as another [FormFieldState], known only by its text.
  final List<String> _heardFromLeft = <String>[];

  /// The fields that still showed an error when the last server error went.
  ///
  /// The person is correcting one of them, so each validates on every change
  /// until it is clean, also where the form's own mode waits for a submit.
  final Set<FormFieldState<dynamic>> _uncorrected = <FormFieldState<dynamic>>{};

  /// The fields that validated since [_refusal] arrived.
  final Set<FormFieldState<dynamic>> _validated = <FormFieldState<dynamic>>{};

  /// Whether [_validateLateFields] is waiting for the end of a frame.
  bool _watching = false;

  GlobalKey<FormState> get _formKey =>
      widget.formData?.formKey ?? widget.formKey ?? _ownFormKey;

  Iterable<FormFieldState<dynamic>> get _fields =>
      _formKey.currentState?.fields ?? const <FormFieldState<dynamic>>[];

  /// Whether Flutter's form validates, and announces, on a change by itself.
  bool get _validatesLive => switch (widget.autovalidateMode) {
    null || AutovalidateMode.disabled || AutovalidateMode.onUnfocus => false,
    AutovalidateMode.always ||
    AutovalidateMode.onUserInteraction ||
    AutovalidateMode.onUserInteractionIfError => true,
  };

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _attach();
  }

  @override
  void didUpdateWidget(MagicForm oldWidget) {
    super.didUpdateWidget(oldWidget);
    _attach();
  }

  @override
  void dispose() {
    _guard?.remove(this);
    super.dispose();
  }

  /// Joins the guard of the enclosing route while [MagicForm.onWillPop] is
  /// set, and leaves it otherwise.
  void _attach() {
    final ModalRoute<Object?>? route = widget.onWillPop == null
        ? null
        : ModalRoute.of(context);
    if (_guard?.route == route) return;
    _guard?.remove(this);
    _guard = route == null ? null : (_RouteGuard.of(route)..add(this));
  }

  /// The controller's server errors when this form has to show them.
  ///
  /// With form data only an error of one of its fields counts, so the errors
  /// of another form on the same controller leave this one alone.
  Map<String, String>? get _serverErrors {
    final MagicFormData? formData = widget.formData;
    final MagicController? controller =
        formData?.controller ?? widget.controller;
    if (controller is! ValidatesRequests) return null;

    final bool relevant = formData?.hasRelevantErrors ?? controller.hasErrors;

    return relevant ? controller.validationErrors : null;
  }

  /// Validates the fields as [AutovalidateMode.always] would, without its
  /// announcement: that one repeats the first error on every rebuild.
  void _showServerErrors(Map<String, String>? errors) {
    // 1. The last error is gone: take it off its field, and leave the fields
    //    that show nothing to the form's own mode.
    if (errors == null) {
      if (_refusal != null) {
        _refusal = null;
        _validated.clear();
        _uncorrected.addAll(
          _fields.where((FormFieldState<dynamic> field) => field.hasError),
        );
      }
      _validateUncorrected();

      return;
    }

    // 2. A new refusal is news, also when it says the same.
    _uncorrected.clear();
    if (!identical(errors, _refusal)) {
      _refusal = errors;
      _forgetHeard();
    }

    // 3. Show what stands now, and say what is new in it.
    for (final FormFieldState<dynamic> field in _fields) {
      field.validate();
    }
    _validated
      ..clear()
      ..addAll(_fields);
    _announceNewErrors(_fields, errors);
    _watchForLateFields();
  }

  /// Validates the [_uncorrected] fields and lets go of those that are clean.
  void _validateUncorrected() {
    if (_uncorrected.isEmpty) return;

    _uncorrected.retainAll(_fields.toSet());
    for (final FormFieldState<dynamic> field in _uncorrected) {
      field.validate();
    }
    if (_validatesLive) {
      _uncorrected.clear();
    } else {
      _announceNewErrors(_uncorrected, const <String, String>{});
      _uncorrected.removeWhere(
        (FormFieldState<dynamic> field) => !field.hasError,
      );
    }
    if (_uncorrected.isEmpty) _forgetHeard();
  }

  /// Asks for one look at the end of the next frame, whenever that comes.
  void _watchForLateFields() {
    if (_watching) return;
    _watching = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _watching = false;
      _validateLateFields();
    });
  }

  /// Validates a field that mounted after the errors arrived (the first build,
  /// a lazy list, a section that opens), which needs no rebuild of this form.
  void _validateLateFields() {
    final Map<String, String>? errors = _refusal;
    if (!mounted || errors == null) return;

    for (final FormFieldState<dynamic> field in _fields) {
      if (!_validated.add(field)) continue;
      if (field.widget.enabled && !field.isValid) field.validate();
    }
    _announceNewErrors(_fields, errors);
    _watchForLateFields();
  }

  void _forgetHeard() {
    _heard.clear();
    _heardFromLeft.clear();
  }

  /// Announces the error texts on [fields] that were not heard from them yet,
  /// where [errors] are the server errors that stand.
  void _announceNewErrors(
    Iterable<FormFieldState<dynamic>> fields,
    Map<String, String> errors,
  ) {
    // 1. A server error stays heard while its field is scrolled away; a client
    //    error that went and came back is new.
    final Set<FormFieldState<dynamic>> present = _fields.toSet();
    _heard.removeWhere((FormFieldState<dynamic> field, String? text) {
      if (present.contains(field)) return false;
      if (text != null) _heardFromLeft.add(text);

      return true;
    });
    _heardFromLeft.removeWhere((String text) => !errors.containsValue(text));

    // 2. A text is new per field: two fields can say the same.
    final Set<String> fresh = <String>{};
    for (final FormFieldState<dynamic> field in fields) {
      final bool isNew = !_heard.containsKey(field);
      final String? before = _heard[field];
      final String? text = field.hasError ? field.errorText : null;
      _heard[field] = text;
      if (text == null || text.isEmpty || text == before) continue;
      if (isNew && _heardFromLeft.remove(text)) continue;
      fresh.add(text);
    }

    // Where a platform takes no announcements (Android), the error text has to
    // be a live region, which is up to the field.
    if (fresh.isEmpty || !MediaQuery.supportsAnnounceOf(context)) return;
    unawaited(_announce(fresh.join('\n')));
  }

  Future<void> _announce(String message) async {
    final FlutterView view = View.of(context);
    final TextDirection direction = Directionality.of(context);

    if (defaultTargetPlatform == TargetPlatform.iOS) {
      await Future<void>.delayed(_iosAnnouncementDelay);
      if (!mounted) return;
    }

    // As Flutter's own form does: a failing platform call is reported, not
    // left as an unhandled zone error.
    try {
      await SemanticsService.sendAnnouncement(
        view,
        message,
        direction,
        assertiveness: Assertiveness.assertive,
      );
    } catch (error, stack) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stack,
          library: 'magic',
          context: ErrorDescription('while announcing a form error'),
        ),
      );
    }
  }

  /// Flutter's form rebuilds itself on a change, but this widget validates.
  void _handleChanged() {
    widget.onChanged?.call();
    if (_refusal != null || _uncorrected.isNotEmpty) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final Map<String, String>? errors = _serverErrors;
    _showServerErrors(errors);

    return Form(
      key: _formKey,
      autovalidateMode: errors == null
          ? widget.autovalidateMode ?? AutovalidateMode.disabled
          : AutovalidateMode.disabled,
      onChanged: _handleChanged,
      child: widget.child,
    );
  }
}

/// The one pop veto a route holds for every guarded [MagicForm] on it.
///
/// A `PopEntry` of its own rather than each form's `PopScope`: the forms are
/// asked in turn by one leader and the route pops once when all approve, and
/// the veto is lifted synchronously, only while that `maybePop` runs.
class _RouteGuard extends PopEntry<Object?> {
  _RouteGuard._(this.route);

  static final Expando<_RouteGuard> _guards = Expando<_RouteGuard>();

  /// The guard of [route], created and registered on first use.
  static _RouteGuard of(ModalRoute<Object?> route) =>
      _guards[route] ??= _RouteGuard._(route);

  final ModalRoute<Object?> route;
  final List<_MagicFormState> _forms = <_MagicFormState>[];
  final ValueNotifier<bool> _canPop = ValueNotifier<bool>(false);
  bool _running = false;

  @override
  ValueListenable<bool> get canPopNotifier => _canPop;

  void add(_MagicFormState form) {
    if (_forms.isEmpty) route.registerPopEntry(this);
    _forms.add(form);
  }

  void remove(_MagicFormState form) {
    _forms.remove(form);
    if (_forms.isNotEmpty) return;
    route.unregisterPopEntry(this);
    _guards[route] = null;
  }

  @override
  void onPopInvokedWithResult(bool didPop, Object? result) {
    if (didPop || _running || _forms.isEmpty) return;
    _running = true;
    _ask(result).whenComplete(() => _running = false);
  }

  /// Asks every form in turn and, when all approve, lets the route finish
  /// the pop with its own logic.
  Future<void> _ask(Object? result) async {
    // 1. Bind the attempt to its navigator chain before any await.
    final BuildContext context = _forms.first.context;
    final List<NavigatorState> chain = <NavigatorState>[
      for (
        NavigatorState? nav = Navigator.of(context);
        nav != null;
        nav = nav.context.findAncestorStateOfType<NavigatorState>()
      )
        nav,
    ];
    final List<ModalRoute<Object?>?> holders = <ModalRoute<Object?>?>[
      for (final NavigatorState nav in chain.take(chain.length - 1))
        ModalRoute.of(nav.context),
    ];

    // 2. One answer per form; a refusal or a throw ends the attempt.
    for (final _MagicFormState form in List<_MagicFormState>.of(_forms)) {
      final Future<bool> Function()? willPop = form.widget.onWillPop;
      if (!form.mounted || willPop == null) continue;
      try {
        if (!await willPop()) return;
      } catch (error, stack) {
        FlutterError.reportError(
          FlutterErrorDetails(
            exception: error,
            stack: stack,
            library: 'magic',
            context: ErrorDescription('while asking MagicForm.onWillPop'),
          ),
        );
        return;
      }
    }

    // 3. Like maybePop, drop a late approval: the route must still be on
    //    top, and so must the page holding each enclosing navigator (as
    //    go_router's walk over the current navigators reads it).
    if (!route.isCurrent) return;
    if (holders.any(
      (ModalRoute<Object?>? page) => !(page?.isCurrent ?? true),
    )) {
      return;
    }

    // 4. Lift the veto while the route decides (an overlay steps the browser
    //    back); a first route bubbles, the only case maybePop answers false.
    //    The exit goes to the platform after the veto is back, so a reply
    //    that never comes cannot leave the route unguarded.
    bool handled = false;
    _canPop.value = true;
    try {
      // Another pop entry that still vetoes (a PopScope) was notified by the
      // back that started this attempt and keeps its own answer; a second
      // maybePop would notify it twice. An overlay that steps the browser
      // back reads doNotPop by design and is asked again.
      if (route.popDisposition == RoutePopDisposition.doNotPop &&
          !routeStepsBrowserBack(route)) {
        return;
      }
      for (final NavigatorState nav in chain) {
        // Only the navigator of the form's own route gets the result, as in
        // go_router's walk: an outer page has its own result type.
        final Object? given = identical(nav, chain.first) ? result : null;
        if (nav.mounted && await nav.maybePop(given)) {
          handled = true;
          break;
        }
      }
    } finally {
      _canPop.value = false;
    }
    if (handled) return;
    // As Flutter's own binding hands the exit off: a failing platform call is
    // reported, not left as an unhandled zone error.
    unawaited(
      SystemNavigator.pop().catchError((Object error, StackTrace stack) {
        FlutterError.reportError(
          FlutterErrorDetails(
            exception: error,
            stack: stack,
            library: 'magic',
            context: ErrorDescription('while popping route'),
          ),
        );
      }),
    );
  }
}
