import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:magic/magic.dart';

/// Covers the overlay-delivered toast path: it must render in a Scaffold-less
/// (Wind-only) view, replace a previous toast, and auto-dismiss without the
/// late timer throwing on an already-detached entry.
void main() {
  setUp(() => Magic.flush());
  tearDown(() => Magic.flush());

  // WindTheme sits ABOVE MaterialApp so the Navigator overlay (where the toast
  // is inserted) can resolve it; the home is Scaffold-less on purpose.
  Widget harness({Brightness brightness = Brightness.light}) {
    return WindTheme(
      data: WindThemeData(brightness: brightness, syncWithSystem: false),
      child: MaterialApp(
        navigatorKey: MagicRouter.instance.navigatorKey,
        home: const SizedBox.shrink(),
      ),
    );
  }

  testWidgets('shows in a Scaffold-less view and auto-dismisses cleanly', (
    tester,
  ) async {
    await tester.pumpWidget(harness());

    MagicFeedback.info('Heads up', 'It works without a Scaffold');
    await tester.pump();

    expect(find.text('Heads up'), findsOneWidget);
    expect(find.text('It works without a Scaffold'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // Auto-dismiss after the duration; the late timer must not throw on the
    // (now removed) entry.
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.text('Heads up'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a toast replaced or timed out before it was drawn goes too', (
    tester,
  ) async {
    await tester.pumpWidget(harness());

    // 1. Two in one frame: the first was never built when the second came.
    MagicFeedback.toast('First');
    MagicFeedback.toast('Second');
    await tester.pump();
    expect(find.text('First'), findsNothing);
    expect(find.text('Second'), findsOneWidget);

    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(find.text('Second'), findsNothing);

    // 2. A window that draws no frame until the time is up.
    MagicFeedback.toast('Unseen');
    await tester.binding.delayed(const Duration(seconds: 3));
    await tester.pump();
    expect(find.text('Unseen'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a toast outlived by its overlay is dropped without a throw', (
    tester,
  ) async {
    await tester.pumpWidget(harness());

    MagicFeedback.toast('Orphan');
    await tester.pump();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 3));

    expect(tester.takeException(), isNull);
  });

  testWidgets('a second toast replaces the first', (tester) async {
    await tester.pumpWidget(harness());

    MagicFeedback.success('First', '');
    await tester.pump();
    expect(find.text('First'), findsOneWidget);

    MagicFeedback.error('Second', '');
    await tester.pump();
    expect(find.text('First'), findsNothing);
    expect(find.text('Second'), findsOneWidget);

    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  test('degrades without throwing when no context and the log service is '
      'unbound', () {
    // No harness pumped (so no navigator context) and `log` is unbound (setUp
    // only flushes). The degrade path must fall back to debugPrint, not throw
    // "Service [log] is not registered" into the caller.
    expect(
      () => MagicFeedback.error('No context', 'should not throw'),
      returnsNormally,
    );
  });

  group('closeDialog result', () {
    testWidgets('Magic.dialog completes with the value passed to closeDialog', (
      tester,
    ) async {
      await tester.pumpWidget(harness());

      final Future<String?> answer = Magic.dialog<String>(const Text('Pick'));
      await tester.pumpAndSettle();
      expect(find.text('Pick'), findsOneWidget);

      Magic.closeDialog('x');
      await tester.pumpAndSettle();

      expect(await answer, 'x');
      expect(find.text('Pick'), findsNothing);
    });

    testWidgets('closeDialog without a result completes with null', (
      tester,
    ) async {
      await tester.pumpWidget(harness());

      final Future<String?> answer = Magic.dialog<String>(const Text('Pick'));
      await tester.pumpAndSettle();

      Magic.closeDialog();
      await tester.pumpAndSettle();

      expect(await answer, isNull);
    });
  });

  group('confirm touch targets', () {
    tearDown(Config.flush);

    Finder button(String label) =>
        find.ancestor(of: find.text(label), matching: find.byType(WAnchor));

    Future<List<bool>> open(
      WidgetTester tester, {
      String confirmText = 'Confirm',
      String cancelText = 'Cancel',
    }) async {
      await tester.pumpWidget(harness());
      final List<bool> answers = <bool>[];
      unawaited(
        MagicFeedback.confirm(
          title: 'Delete?',
          message: 'Sure?',
          confirmText: confirmText,
          cancelText: cancelText,
        ).then(answers.add),
      );
      await tester.pumpAndSettle();

      return answers;
    }

    /// The point [below] the drawn button.
    Offset under(WidgetTester tester, String label, double below) =>
        tester.getRect(button(label)).bottomCenter + Offset(0, below);

    testWidgets('are 48 tall on Android, around the drawn button', (
      tester,
    ) async {
      final List<bool> answers = await open(tester);
      final Rect drawn = tester.getRect(button('Confirm'));
      expect(drawn.height, lessThan(48));
      final double reach = (48 - drawn.height) / 2;

      await tester.tapAt(under(tester, 'Confirm', reach - 1));
      await tester.pumpAndSettle();

      expect(answers, [true]);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    testWidgets('leave the buttons where they were', (tester) async {
      await open(tester);
      final Rect android = tester.getRect(button('Confirm'));
      await tester.tap(button('Cancel'));
      await tester.pumpAndSettle();

      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      await open(tester);
      expect(tester.getRect(button('Confirm')), android);
      debugDefaultTargetPlatformOverride = null;
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    testWidgets('stay as drawn on iOS', (tester) async {
      final List<bool> answers = await open(tester);

      await tester.tapAt(under(tester, 'Confirm', 3));
      await tester.pumpAndSettle();

      expect(answers, isEmpty);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets('give a drawn button the touch where two areas overlap', (
      tester,
    ) async {
      Config.set('view.confirm.actions_class', 'flex flex-row justify-end');
      Config.set('view.confirm.button_cancel_class', 'p-1');
      Config.set('view.confirm.button_confirm_class', 'p-1');
      final List<bool> answers = await open(
        tester,
        confirmText: 'y',
        cancelText: 'n',
      );
      final Rect no = tester.getRect(button('n'));
      expect(no.width, lessThan(48));
      expect(no.right, tester.getRect(button('y')).left);

      // Within the reach of `y`, and drawn as `n`.
      await tester.tapAt(no.centerRight - const Offset(1, 0));
      await tester.pumpAndSettle();

      expect(answers, [false]);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  });

  group('confirm label colour', () {
    testWidgets('defaults to text-white', (tester) async {
      await tester.pumpWidget(harness());

      unawaited(MagicFeedback.confirm(title: 'Delete?', message: 'Sure?'));
      await tester.pumpAndSettle();

      expect(textColor(tester, 'Confirm'), const Color(0xffffffff));
    });

    testWidgets('reads view.confirm.button_confirm_text_class', (tester) async {
      Config.set('view.confirm.button_confirm_text_class', 'text-gray-900');
      await tester.pumpWidget(harness());

      unawaited(MagicFeedback.confirm(title: 'Delete?', message: 'Sure?'));
      await tester.pumpAndSettle();

      expect(textColor(tester, 'Confirm'), gray(900));
    });

    testWidgets('reads view.confirm.button_danger_text_class when dangerous', (
      tester,
    ) async {
      Config.set('view.confirm.button_confirm_text_class', 'text-gray-900');
      Config.set('view.confirm.button_danger_text_class', 'text-gray-100');
      await tester.pumpWidget(harness());

      unawaited(
        MagicFeedback.confirm(
          title: 'Delete?',
          message: 'Sure?',
          isDangerous: true,
        ),
      );
      await tester.pumpAndSettle();

      expect(textColor(tester, 'Confirm'), gray(100));
    });
  });

  group('confirm semantics', () {
    testWidgets('names the dialog route by its title', (tester) async {
      final SemanticsHandle semantics = tester.ensureSemantics();
      await tester.pumpWidget(harness());

      unawaited(MagicFeedback.confirm(title: 'Delete?', message: 'Sure?'));
      await tester.pumpAndSettle();

      final SemanticsNode route = find.semantics
          .byPredicate((node) => node.flagsCollection.namesRoute)
          .evaluate()
          .single;
      expect(route.label, 'Delete?');
      expect(route.flagsCollection.scopesRoute, isTrue);
      expect(route.role, SemanticsRole.alertDialog);

      // The title (beside the route it names), the message and both buttons
      // stay nodes of their own.
      expect(find.semantics.byLabel('Delete?'), findsExactly(2));
      for (final String text in ['Sure?', 'Cancel', 'Confirm']) {
        expect(find.semantics.byLabel(text), findsOne, reason: text);
      }
      semantics.dispose();
    });

    testWidgets('leaves the name to the focused title on iOS', (tester) async {
      final SemanticsHandle semantics = tester.ensureSemantics();
      await tester.pumpWidget(harness());

      unawaited(MagicFeedback.confirm(title: 'Delete?', message: 'Sure?'));
      await tester.pumpAndSettle();

      expect(
        find.semantics.byPredicate((node) => node.flagsCollection.namesRoute),
        findsNothing,
      );
      expect(
        find.semantics.byPredicate(
          (node) =>
              node.role == SemanticsRole.alertDialog &&
              node.flagsCollection.scopesRoute,
        ),
        findsOne,
      );
      // The dialog's own label, and the title the focus moves to.
      expect(find.semantics.byLabel('Delete?'), findsExactly(2));
      semantics.dispose();
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
  });

  group('announcement', () {
    for (final (String name, void Function() show, String label) in [
      ('a toast', () => MagicFeedback.toast('Copied'), 'Copied'),
      ('a snackbar', () => MagicFeedback.error('Oops', 'Again'), 'Oops\nAgain'),
    ]) {
      testWidgets('$name is a live region a screen reader speaks', (
        tester,
      ) async {
        final SemanticsHandle semantics = tester.ensureSemantics();
        await tester.pumpWidget(harness());

        show();
        await tester.pumpAndSettle();

        final SemanticsNode region = find.semantics
            .byPredicate((node) => node.flagsCollection.isLiveRegion)
            .evaluate()
            .single;
        expect(region.label, label);

        await tester.pump(const Duration(seconds: 5));
        semantics.dispose();
      });
    }
  });

  testWidgets('a toast builder with a live region of its own is read once', (
    tester,
  ) async {
    final SemanticsHandle semantics = tester.ensureSemantics();
    MagicViewRegistry.instance.setToastBuilder(
      (message) => Semantics(liveRegion: true, child: Text('Own $message')),
    );
    addTearDown(MagicViewRegistry.instance.reset);
    await tester.pumpWidget(harness());

    MagicFeedback.toast('Copied');
    await tester.pumpAndSettle();

    final Iterable<SemanticsNode> regions = find.semantics
        .byPredicate((node) => node.flagsCollection.isLiveRegion)
        .evaluate();
    expect(regions.map((node) => node.label), ['Own Copied']);

    await tester.pump(const Duration(seconds: 3));
    semantics.dispose();
  });

  group('the keyboard', () {
    /// How far the toast ends above the bottom of the screen.
    double gapBelow(WidgetTester tester) {
      final Finder toast = find.ancestor(
        of: find.text('Copied'),
        matching: find.byType(WDiv),
      );

      return tester.view.physicalSize.height / tester.view.devicePixelRatio -
          tester.getBottomLeft(toast.first).dy;
    }

    void openKeyboard(WidgetTester tester) {
      tester.view.viewInsets = FakeViewPadding(
        bottom: 260 * tester.view.devicePixelRatio,
      );
      addTearDown(tester.view.resetViewInsets);
    }

    testWidgets('closed leaves a toast at the bottom', (tester) async {
      await tester.pumpWidget(harness());
      MagicFeedback.toast('Copied');
      await tester.pumpAndSettle();

      expect(gapBelow(tester), 24);
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('open puts a toast above it', (tester) async {
      openKeyboard(tester);
      await tester.pumpWidget(harness());
      MagicFeedback.toast('Copied');
      await tester.pumpAndSettle();

      expect(gapBelow(tester), 284);
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('lifts a builder that pads itself once', (tester) async {
      MagicViewRegistry.instance.setToastBuilder(
        (message) => Builder(
          builder: (context) => Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.viewInsetsOf(context).bottom,
            ),
            child: WDiv(child: Text(message)),
          ),
        ),
      );
      addTearDown(MagicViewRegistry.instance.reset);
      openKeyboard(tester);
      await tester.pumpWidget(harness());
      MagicFeedback.toast('Copied');
      await tester.pumpAndSettle();

      expect(gapBelow(tester), 284);
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('opening lifts the toast that shows', (tester) async {
      await tester.pumpWidget(harness());
      MagicFeedback.toast('Copied');
      await tester.pumpAndSettle();

      openKeyboard(tester);
      await tester.pump();

      expect(gapBelow(tester), 284);
      await tester.pump(const Duration(seconds: 3));
    });
  });

  group('confirm actions row', () {
    double gapAboveButtons(WidgetTester tester) =>
        tester.getTopLeft(find.text('Cancel')).dy -
        tester.getBottomLeft(find.text('Sure?')).dy;

    Future<void> open(WidgetTester tester) async {
      await tester.pumpWidget(harness());
      unawaited(MagicFeedback.confirm(title: 'Delete?', message: 'Sure?'));
      await tester.pumpAndSettle();
    }

    testWidgets('sits 24 px under the message by default', (tester) async {
      await open(tester);

      // mt-6 and the button's own py-2.
      expect(gapAboveButtons(tester), 24 + 8);
    });

    testWidgets('reads view.confirm.actions_class', (tester) async {
      Config.set(
        'view.confirm.actions_class',
        'flex flex-row justify-end gap-2 mt-2 w-full',
      );
      await open(tester);

      expect(gapAboveButtons(tester), 8 + 8);
    });
  });

  group('snackbar position', () {
    testWidgets('defaults to the bottom of the screen', (tester) async {
      await tester.pumpWidget(harness());

      MagicFeedback.info('Heads up', '');
      await tester.pump();

      final Positioned positioned = toastPosition(tester, 'Heads up');
      expect(positioned.bottom, 0);
      expect(positioned.top, isNull);

      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
    });

    testWidgets('view.snackbar.position top pins it to the top', (
      tester,
    ) async {
      Config.set('view.snackbar.position', 'top');
      await tester.pumpWidget(harness());

      MagicFeedback.info('Heads up', '');
      await tester.pump();

      final Positioned positioned = toastPosition(tester, 'Heads up');
      expect(positioned.top, 0);
      expect(positioned.bottom, isNull);

      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
    });

    testWidgets('a toast stays at the bottom when snackbars move to the top', (
      tester,
    ) async {
      Config.set('view.snackbar.position', 'top');
      await tester.pumpWidget(harness());

      MagicFeedback.toast('Copied');
      await tester.pump();

      expect(toastPosition(tester, 'Copied').bottom, 0);

      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
    });
  });

  group('dialog barrier', () {
    testWidgets('defaults to a dismissible black/50 barrier', (tester) async {
      await tester.pumpWidget(harness());

      final Future<String?> answer = Magic.dialog<String>(const Text('Pick'));
      await tester.pumpAndSettle();

      expect(barrierColor(tester), blackAt(0.5));

      await tester.tapAt(const Offset(4, 4));
      await tester.pumpAndSettle();
      expect(find.text('Pick'), findsNothing);
      expect(await answer, isNull);
    });

    testWidgets('reads view.dialog.barrier_color and barrier_dismissible', (
      tester,
    ) async {
      Config.set('view.dialog.barrier_color', 'bg-black/80');
      Config.set('view.dialog.barrier_dismissible', false);
      await tester.pumpWidget(harness());

      unawaited(Magic.dialog<String>(const Text('Pick')));
      await tester.pumpAndSettle();

      expect(barrierColor(tester), blackAt(0.8));

      await tester.tapAt(const Offset(4, 4));
      await tester.pumpAndSettle();
      expect(find.text('Pick'), findsOneWidget);

      Magic.closeDialog();
      await tester.pumpAndSettle();
    });

    testWidgets('an explicit barrierDismissible wins over the config', (
      tester,
    ) async {
      Config.set('view.dialog.barrier_dismissible', true);
      await tester.pumpWidget(harness());

      unawaited(
        Magic.dialog<String>(const Text('Pick'), barrierDismissible: false),
      );
      await tester.pumpAndSettle();

      await tester.tapAt(const Offset(4, 4));
      await tester.pumpAndSettle();
      expect(find.text('Pick'), findsOneWidget);

      Magic.closeDialog();
      await tester.pumpAndSettle();
    });

    testWidgets('confirm reads the dialog barrier keys', (tester) async {
      Config.set('view.dialog.barrier_color', 'bg-black/80');
      Config.set('view.dialog.barrier_dismissible', false);
      await tester.pumpWidget(harness());

      unawaited(MagicFeedback.confirm(title: 'Delete?', message: 'Sure?'));
      await tester.pumpAndSettle();

      expect(barrierColor(tester), blackAt(0.8));

      await tester.tapAt(const Offset(4, 4));
      await tester.pumpAndSettle();
      expect(find.text('Delete?'), findsOneWidget);

      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
    });

    testWidgets('loading reads view.loading.barrier_class', (tester) async {
      Config.set('view.loading.barrier_class', 'bg-black/80');
      await tester.pumpWidget(harness());

      MagicFeedback.showLoading();
      // The loading dialog's spinner never settles: pump the open transition.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(barrierColor(tester), blackAt(0.8));

      MagicFeedback.closeLoading();
      await tester.pump(const Duration(milliseconds: 500));
    });

    testWidgets('the default barrier darkens under a dark WindTheme', (
      tester,
    ) async {
      Config.merge(defaultViewConfig);
      await tester.pumpWidget(harness(brightness: Brightness.dark));

      unawaited(Magic.dialog<String>(const Text('Pick')));
      await tester.pumpAndSettle();

      expect(barrierColor(tester), blackAt(0.7));

      Magic.closeDialog();
      await tester.pumpAndSettle();
    });
  });

  group('closeDialog under a loading overlay', () {
    testWidgets('closes the overlay and answers the dialog', (tester) async {
      await tester.pumpWidget(harness());
      final Future<String?> answer = Magic.dialog<String>(const Text('form'));
      await tester.pumpAndSettle();
      MagicFeedback.showLoading(message: 'saving');
      await tester.pump(const Duration(milliseconds: 500));

      Magic.closeDialog('saved');
      MagicFeedback.closeLoading();
      await tester.pumpAndSettle();

      expect(find.text('saving'), findsNothing);
      expect(find.text('form'), findsNothing);
      expect(await answer, 'saved');
    });

    testWidgets('leaves the page when no dialog is open', (tester) async {
      MagicRoute.page('/', () => const Text('home'));
      MagicRoute.page('/edit', () => const Text('edit'));
      addTearDown(MagicRouter.reset);
      await tester.pumpWidget(
        WindTheme(
          data: WindThemeData(),
          child: MaterialApp.router(
            routerConfig: MagicRouter.instance.routerConfig,
          ),
        ),
      );
      MagicRoute.push('/edit');
      await tester.pumpAndSettle();
      MagicFeedback.showLoading(message: 'saving');
      await tester.pump(const Duration(milliseconds: 500));

      Magic.closeDialog();
      await tester.pumpAndSettle();

      expect(find.text('saving'), findsNothing);
      expect(find.text('edit'), findsOneWidget);
    });

    testWidgets('leaves a page pushed through the Navigator itself', (
      tester,
    ) async {
      await tester.pumpWidget(harness());
      unawaited(
        MagicRouter.instance.navigatorKey.currentState!.push(
          MaterialPageRoute<void>(builder: (_) => const Text('edit')),
        ),
      );
      await tester.pumpAndSettle();
      MagicFeedback.showLoading(message: 'saving');
      await tester.pump(const Duration(milliseconds: 500));

      Magic.closeDialog();
      await tester.pumpAndSettle();

      expect(find.text('saving'), findsNothing);
      expect(find.text('edit'), findsOneWidget);
    });

    final Map<String, PageRoute<String> Function()> pageRouteDialogs = {
      'a full-screen dialog': () => MaterialPageRoute<String>(
        fullscreenDialog: true,
        builder: (_) => const Text('form'),
      ),
      // The shape of a Cupertino sheet: a PageRoute the page shows behind.
      'a sheet over its page': () => PageRouteBuilder<String>(
        opaque: false,
        pageBuilder: (_, _, _) => const Text('form'),
      ),
    };
    for (final MapEntry(key: name, value: route) in pageRouteDialogs.entries) {
      testWidgets('closes $name with its value', (tester) async {
        await tester.pumpWidget(harness());
        final Future<String?> answer = MagicRouter
            .instance
            .navigatorKey
            .currentState!
            .push(route());
        await tester.pumpAndSettle();
        MagicFeedback.showLoading(message: 'saving');
        await tester.pump(const Duration(milliseconds: 500));

        Magic.closeDialog('saved');
        MagicFeedback.closeLoading();
        await tester.pumpAndSettle();

        expect(find.text('saving'), findsNothing);
        expect(find.text('form'), findsNothing);
        expect(await answer, 'saved');
      });
    }
  });

  group('closeLoading', () {
    Future<void> settle(WidgetTester tester) =>
        tester.pump(const Duration(milliseconds: 500));

    testWidgets('leaves a dialog opened over the overlay', (tester) async {
      await tester.pumpWidget(harness());
      MagicFeedback.showLoading(message: 'saving');
      await settle(tester);
      unawaited(Magic.dialog<void>(const Text('failed')));
      await settle(tester);

      MagicFeedback.closeLoading();
      await tester.pumpAndSettle();

      expect(find.text('saving'), findsNothing);
      expect(find.text('failed'), findsOneWidget);
      expect(MagicFeedback.isLoading, isFalse);

      Magic.closeDialog();
      await tester.pumpAndSettle();
      expect(find.text('failed'), findsNothing);
    });

    testWidgets('closes an overlay that was never drawn', (tester) async {
      await tester.pumpWidget(harness());

      MagicFeedback.showLoading(message: 'saving');
      expect(MagicFeedback.isLoading, isTrue);
      MagicFeedback.closeLoading();
      await tester.pumpAndSettle();

      expect(find.text('saving'), findsNothing);
      expect(MagicFeedback.isLoading, isFalse);
    });

    testWidgets('closes nothing once the overlay is gone, and it opens again', (
      tester,
    ) async {
      await tester.pumpWidget(harness());
      unawaited(Magic.dialog<void>(const Text('form')));
      await settle(tester);
      MagicFeedback.showLoading(message: 'saving');
      await settle(tester);

      Navigator.of(tester.element(find.text('saving'))).pop();
      MagicFeedback.closeLoading();
      await tester.pumpAndSettle();
      expect(find.text('saving'), findsNothing);
      expect(find.text('form'), findsOneWidget);

      MagicFeedback.showLoading(message: 'again');
      await settle(tester);
      expect(find.text('again'), findsOneWidget);

      MagicFeedback.closeLoading();
      Magic.closeDialog();
      await tester.pumpAndSettle();
    });
  });

  group('default styles in dark mode', () {
    testWidgets('the confirm container and title resolve dark colours', (
      tester,
    ) async {
      Config.merge(defaultViewConfig);
      await tester.pumpWidget(harness(brightness: Brightness.dark));

      unawaited(MagicFeedback.confirm(title: 'Sign out?', message: 'Sure?'));
      await tester.pumpAndSettle();

      expect(textColor(tester, 'Sign out?'), gray(100));
      expect(textColor(tester, 'Sure?'), gray(400));
      expect(backgroundColor(tester, 'Sign out?'), gray(900));
    });

    testWidgets('the confirm container and title stay light in light mode', (
      tester,
    ) async {
      Config.merge(defaultViewConfig);
      await tester.pumpWidget(harness());

      unawaited(MagicFeedback.confirm(title: 'Sign out?', message: 'Sure?'));
      await tester.pumpAndSettle();

      expect(textColor(tester, 'Sign out?'), gray(900));
      expect(backgroundColor(tester, 'Sign out?'), const Color(0xffffffff));
    });
  });
}

/// The resolved text colour of the [RenderParagraph] showing [text].
Color? textColor(WidgetTester tester, String text) {
  final RenderParagraph paragraph = tester.renderObject(find.text(text));

  return paragraph.text.style?.color;
}

/// The nearest background colour painted behind [text].
Color? backgroundColor(WidgetTester tester, String text) {
  final Iterable<DecoratedBox> boxes = tester.widgetList<DecoratedBox>(
    find.ancestor(of: find.text(text), matching: find.byType(DecoratedBox)),
  );

  for (final DecoratedBox box in boxes) {
    final Decoration decoration = box.decoration;
    if (decoration is BoxDecoration && decoration.color != null) {
      return decoration.color;
    }
  }

  return null;
}

/// The colour of the topmost modal barrier.
Color? barrierColor(WidgetTester tester) {
  return tester.widgetList<ModalBarrier>(find.byType(ModalBarrier)).last.color;
}

/// The [Positioned] wrapping the overlay entry that shows [text].
Positioned toastPosition(WidgetTester tester, String text) {
  return tester.widget<Positioned>(
    find.ancestor(of: find.text(text), matching: find.byType(Positioned)).first,
  );
}

/// Matches black at [alpha], within the 8-bit quantisation of a parsed `/NN`.
Matcher blackAt(double alpha) {
  return isSameColorAs(
    const Color(0xff000000).withValues(alpha: alpha),
    threshold: 0.01,
  );
}

/// The default wind palette's gray at [shade].
Color gray(int shade) => (colors['gray'] as Map<int, Color>)[shade]!;
