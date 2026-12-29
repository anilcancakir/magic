import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:magic/magic.dart';
import 'package:magic/testing.dart';
import 'package:material_ui/material_ui.dart';

/// A page is on screen in its first frame wherever nothing has to be awaited
/// (#501).
void main() {
  MagicTest.init();

  int builds = 0;

  setUp(() {
    MagicRouter.reset();
    Kernel.flush();
    builds = 0;
  });

  /// `/`, and a `/target` behind [middlewares], pushed and pumped once.
  Future<void> push(
    WidgetTester tester, [
    List<dynamic> middlewares = const [],
  ]) async {
    MagicRoute.page('/', () => const Text('home'));
    MagicRoute.page('/target', () {
      builds++;
      return const Text('target');
    }).middleware(middlewares);
    await tester.pumpWidget(
      MaterialApp.router(routerConfig: MagicRouter.instance.routerConfig),
    );
    await tester.pumpAndSettle();

    MagicRoute.push('/target');
    await tester.pump();
  }

  void expectShown() {
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text('target'), findsOneWidget);
  }

  void expectNeverBuilt() {
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text('target', skipOffstage: false), findsNothing);
    expect(builds, 0);
  }

  group('in the first frame', () {
    testWidgets('a page without middleware', (tester) async {
      await push(tester);

      expectShown();
    });

    testWidgets('behind guards that only redirect, none of them changed', (
      tester,
    ) async {
      Kernel.global([_RedirectsNothing.new]);

      await push(tester, [
        _RedirectsNothing.new,
        _RedirectsNothingByUri.new,
        AllowAllMiddleware.new,
      ]);

      expectShown();
    });

    testWidgets('behind a guard that answers at once', (tester) async {
      await push(tester, [() => _AnswersAtOnce(true)]);

      expectShown();
    });
  });

  testWidgets('a guard that refuses at once leaves the page unbuilt', (
    tester,
  ) async {
    await push(tester, [() => _AnswersAtOnce(false)]);
    await tester.pumpAndSettle();

    expectNeverBuilt();
  });

  testWidgets('a Hero flies on the way in', (tester) async {
    Widget hero(Key key, double width, double height) => Center(
      child: Hero(
        tag: 'picture',
        child: SizedBox(key: key, width: width, height: height),
      ),
    );
    MagicRoute.page('/', () => hero(const Key('small'), 80, 60));
    MagicRoute.page(
      '/target',
      () => hero(const Key('big'), 400, 240),
    ).transition(RouteTransition.platform);
    await tester.pumpWidget(
      MaterialApp.router(routerConfig: MagicRouter.instance.routerConfig),
    );
    await tester.pumpAndSettle();

    MagicRoute.push('/target');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    final double width = tester.getSize(find.byKey(const Key('big'))).width;
    expect(width, greaterThan(80));
    expect(width, lessThan(400));
  });

  group('a guard that overrides handle', () {
    testWidgets('keeps the page unbuilt until it answers', (tester) async {
      final answer = Completer<void>();

      await push(tester, [() => _Waits(answer.future)]);
      for (int frame = 0; frame < 3; frame++) {
        expectNeverBuilt();
        await tester.pump(const Duration(milliseconds: 16));
      }

      answer.complete();
      await tester.pump();
      await tester.pump();

      expectShown();
    });

    testWidgets('keeps the page unbuilt when it never calls next', (
      tester,
    ) async {
      await push(tester, [_Blocks.new]);
      await tester.pumpAndSettle();

      expectNeverBuilt();
    });

    testWidgets('keeps it unbuilt behind guards that answered at once', (
      tester,
    ) async {
      await push(tester, [_RedirectsNothing.new, _Blocks.new]);
      await tester.pumpAndSettle();

      expectNeverBuilt();
    });

    testWidgets('that only implements the class is asked too', (tester) async {
      await push(tester, [_Implements.new]);
      await tester.pumpAndSettle();

      expectNeverBuilt();
    });

    testWidgets('may still navigate from it', (tester) async {
      MagicRoute.page('/away', () => const Text('away'));

      await push(tester, [_SendsAway.new]);
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('away'), findsOneWidget);
      expect(builds, 0);
    });
  });

  testWidgets('a pending check draws what the app supplies', (tester) async {
    MagicRoute.usePendingPage((_) => const Text('pending'));
    final answer = Completer<void>();

    await push(tester, [() => _Waits(answer.future)]);

    expect(find.text('pending'), findsOneWidget);
    expectNeverBuilt();

    answer.complete();
    await tester.pumpAndSettle();

    expect(find.text('pending'), findsNothing);
    expectShown();
  });

  test('the default answer is to ask handle only when it was overridden', () {
    expect(_RedirectsNothing().handleSync(), isTrue);
    expect(AllowAllMiddleware().handleSync(), isTrue);
    expect(_Blocks().handleSync(), isNull);
    expect(_Waits(Future<void>.value()).handleSync(), isNull);
  });

  test('Kernel.execute takes the answer given at once', () async {
    expect(await Kernel.execute([_AnswersAtOnce(false)]), isFalse);
    expect(await Kernel.execute([_AnswersAtOnce(true), _Blocks()]), isFalse);
    expect(await Kernel.execute([_AnswersAtOnce(true)]), isTrue);
  });
}

class _RedirectsNothing extends MagicMiddleware {
  @override
  String? redirectTarget(String location) => null;
}

class _RedirectsNothingByUri extends MagicMiddleware {
  @override
  String? redirectTargetFor(Uri uri, String location) => null;
}

/// Answers without being handed `next`: its `handle` is never to be called.
class _AnswersAtOnce extends MagicMiddleware {
  _AnswersAtOnce(this.answer);

  final bool answer;

  @override
  bool? handleSync() => answer;

  @override
  Future<void> handle(void Function() next) async =>
      fail('handle() was called');
}

class _Waits extends MagicMiddleware {
  _Waits(this.answer);

  final Future<void> answer;

  @override
  Future<void> handle(void Function() next) async {
    await answer;
    next();
  }
}

class _Blocks extends MagicMiddleware {
  @override
  Future<void> handle(void Function() next) async {}
}

class _SendsAway extends MagicMiddleware {
  @override
  Future<void> handle(void Function() next) async => MagicRoute.to('/away');
}

class _Implements implements MagicMiddleware {
  @override
  bool? handleSync() => null;

  @override
  Future<void> handle(void Function() next) async {}

  @override
  String? redirectTarget(String location) => null;

  @override
  String? redirectTargetFor(Uri uri, String location) => null;
}
