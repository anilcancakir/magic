import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:magic/magic.dart';
import 'package:magic/testing.dart';
import 'package:material_ui/material_ui.dart';

class _FormController extends MagicController with ValidatesRequests {}

/// A form with an email and a password field, and what it tells a screen
/// reader.
class _Harness {
  _Harness(this.tester);

  final WidgetTester tester;
  final _FormController controller = _FormController();
  late final MagicFormData form = MagicFormData({
    'email': 'ann@example.com',
    'password': 'secret',
  }, controller: controller);

  /// The key of a form that has no [MagicFormData].
  final GlobalKey<FormState> legacyKey = GlobalKey<FormState>();

  final List<String> spoken = <String>[];

  Finder get email => find.byType(TextFormField).first;

  Finder get password => find.byType(TextFormField).last;

  Future<void> pump({
    bool supportsAnnounce = true,
    bool legacy = false,
    bool listens = true,
    AutovalidateMode? autovalidateMode,
    ValueListenable<bool>? showEmail,
    List<Rule>? emailRules,
  }) async {
    tester.binding.defaultBinaryMessenger.setMockDecodedMessageHandler<Object?>(
      SystemChannels.accessibility,
      (Object? message) async {
        if (message case {
          'type': 'announce',
          'data': {'message': final String text},
        }) {
          spoken.add(text);
        }
        return null;
      },
    );
    addTearDown(() {
      tester.binding.defaultBinaryMessenger
          .setMockDecodedMessageHandler<Object?>(
            SystemChannels.accessibility,
            null,
          );
      form.dispose();
      controller.dispose();
    });

    Widget field(String name, List<Rule> rules) => TextFormField(
      controller: form[name],
      validator: FormValidator.rules(
        rules,
        field: name,
        controller: controller,
      ),
    );

    final ValueListenable<bool> emailShown =
        showEmail ?? ValueNotifier<bool>(true);

    Widget build() => MagicForm(
      formData: legacy ? null : form,
      formKey: legacy ? legacyKey : null,
      controller: legacy ? controller : null,
      autovalidateMode: autovalidateMode,
      child: Column(
        children: [
          ValueListenableBuilder<bool>(
            valueListenable: emailShown,
            builder: (_, bool shown, _) => shown
                ? field('email', emailRules ?? [Required()])
                : const SizedBox.shrink(),
          ),
          field('password', [Min(6)]),
        ],
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (BuildContext context) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(supportsAnnounce: supportsAnnounce),
            child: Material(
              child: listens
                  ? ListenableBuilder(
                      listenable: controller,
                      builder: (_, _) => build(),
                    )
                  : build(),
            ),
          ),
        ),
      ),
    );
  }

  /// Lets the frame run and the delay Flutter keeps on iOS pass.
  Future<void> settle() async {
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
  }

  Future<void> refuse(Map<String, List<String>> errors) async {
    controller.setErrorsFromMap(errors);
    await settle();
  }

  Future<void> type(Finder field, List<String> texts) async {
    for (final String text in texts) {
      await tester.enterText(field, text);
      await settle();
    }
  }

  List<String> takeSpoken() {
    final List<String> taken = List<String>.of(spoken);
    spoken.clear();

    return taken;
  }
}

void main() {
  MagicTest.init();

  const String taken = 'This email is taken.';

  group('MagicForm announces a server error', () {
    testWidgets(
      'once, however much is typed in another field',
      (tester) async {
        final harness = _Harness(tester);
        await harness.pump();

        await harness.refuse({
          'email': [taken],
        });
        expect(harness.takeSpoken(), [taken]);

        await harness.type(harness.password, ['secret1', 'secret12']);
        expect(harness.takeSpoken(), isEmpty);
        expect(find.text(taken), findsOneWidget);
      },
      variant: const TargetPlatformVariant(<TargetPlatform>{
        TargetPlatform.iOS,
        TargetPlatform.macOS,
      }),
    );

    testWidgets('never where the platform reads live regions instead', (
      tester,
    ) async {
      final harness = _Harness(tester);
      await harness.pump(supportsAnnounce: false);

      await harness.refuse({
        'email': [taken],
      });
      await harness.type(harness.password, ['secret1']);

      expect(harness.takeSpoken(), isEmpty);
      expect(find.text(taken), findsOneWidget);
    });

    testWidgets('again when its text changes', (tester) async {
      final harness = _Harness(tester);
      await harness.pump();
      await harness.refuse({
        'email': [taken],
      });
      harness.takeSpoken();

      harness.controller.validationErrors['email'] = 'This email is blocked.';
      harness.controller.refreshUI();
      await harness.settle();

      expect(harness.takeSpoken(), ['This email is blocked.']);
    });

    testWidgets('again when a new submit is refused with the same text', (
      tester,
    ) async {
      final harness = _Harness(tester);
      await harness.pump();
      await harness.refuse({
        'email': [taken],
      });
      harness.takeSpoken();

      expect(harness.form.validate(), isTrue);
      await harness.settle();
      expect(harness.takeSpoken(), isEmpty);
      await harness.refuse({
        'email': [taken],
      });
      expect(harness.takeSpoken(), [taken]);

      // The refusal can land before a frame has shown the form without it.
      expect(harness.form.validate(), isTrue);
      await harness.refuse({
        'email': [taken],
      });
      expect(harness.takeSpoken(), [taken]);
    });

    testWidgets('together with the errors that arrive with it', (tester) async {
      final harness = _Harness(tester);
      await harness.pump();

      await harness.refuse({
        'email': [taken],
        'password': ['This password has leaked.'],
      });
      expect(harness.takeSpoken(), ['$taken\nThis password has leaked.']);

      await harness.type(harness.email, ['ann@example.org']);
      expect(harness.takeSpoken(), isEmpty);
      expect(find.text(taken), findsNothing);
      expect(find.text('This password has leaked.'), findsOneWidget);
    });

    testWidgets('once in a form without form data', (tester) async {
      final harness = _Harness(tester);
      await harness.pump(legacy: true);

      await harness.refuse({
        'email': [taken],
      });
      await harness.type(harness.password, ['secret1', 'secret12']);

      expect(harness.takeSpoken(), [taken]);
    });

    testWidgets('once in a form that validates on interaction', (tester) async {
      final harness = _Harness(tester);
      await harness.pump(autovalidateMode: AutovalidateMode.onUserInteraction);

      await harness.refuse({
        'email': [taken],
      });
      await harness.type(harness.password, ['secret1', 'secret12']);

      expect(harness.takeSpoken(), [taken]);
    });

    testWidgets('once for a field that leaves and comes back', (tester) async {
      final harness = _Harness(tester);
      final showEmail = ValueNotifier<bool>(true);
      addTearDown(showEmail.dispose);
      await harness.pump(showEmail: showEmail);
      await harness.refuse({
        'email': [taken],
      });

      showEmail.value = false;
      await harness.settle();
      await harness.type(harness.password, ['secret1']);
      showEmail.value = true;
      await harness.settle();

      expect(harness.takeSpoken(), [taken]);
      expect(find.text(taken), findsOneWidget);
    });
  });

  group('MagicForm tells the same text on two fields apart', () {
    testWidgets('when the second shows it later', (tester) async {
      final harness = _Harness(tester);
      await harness.pump();
      await harness.refuse({
        'email': ['validation.min.string'],
      });
      expect(harness.takeSpoken(), ['validation.min.string']);

      await harness.type(harness.password, ['sec', 'secr']);
      expect(harness.takeSpoken(), ['validation.min.string']);
    });

    testWidgets('when the first has left the page', (tester) async {
      final harness = _Harness(tester);
      final showEmail = ValueNotifier<bool>(true);
      addTearDown(showEmail.dispose);
      await harness.pump(showEmail: showEmail);
      await harness.refuse({
        'email': ['validation.min.string'],
      });
      harness.takeSpoken();

      showEmail.value = false;
      await harness.settle();
      await harness.type(harness.password, ['sec']);
      expect(harness.takeSpoken(), ['validation.min.string']);

      showEmail.value = true;
      await harness.settle();
      expect(harness.takeSpoken(), isEmpty);
    });
  });

  group('MagicForm corrects the last refused field', () {
    for (final bool listens in [true, false]) {
      for (final AutovalidateMode? mode in [null, AutovalidateMode.onUnfocus]) {
        testWidgets('live until it is clean, mode ${mode?.name}, '
            '${listens ? 'rebuilt by the controller' : 'rebuilt by typing'}', (
          tester,
        ) async {
          final harness = _Harness(tester);
          harness.controller.setErrorsFromMap({
            'email': [taken],
          });
          await harness.pump(
            listens: listens,
            autovalidateMode: mode,
            emailRules: [Required(), Email()],
          );
          await harness.settle();
          expect(harness.takeSpoken(), [taken]);

          await harness.type(harness.email, ['b', 'bo', 'bob@']);
          expect(find.text('validation.email'), findsOneWidget);
          expect(harness.takeSpoken(), ['validation.email']);

          await harness.type(harness.email, ['']);
          expect(find.text('validation.required'), findsOneWidget);
          expect(harness.takeSpoken(), ['validation.required']);

          await harness.type(harness.email, ['bob@example.org']);
          expect(find.textContaining('validation.'), findsNothing);
          expect(harness.takeSpoken(), isEmpty);

          // Clean once, it waits for a submit like every other field.
          await harness.type(harness.email, ['bob@']);
          expect(find.textContaining('validation.'), findsNothing);
        });
      }
    }

    testWidgets('and leaves the announcing to a form that validates live', (
      tester,
    ) async {
      final harness = _Harness(tester);
      await harness.pump(
        autovalidateMode: AutovalidateMode.onUserInteraction,
        emailRules: [Required(), Email()],
      );
      await harness.refuse({
        'email': [taken],
      });
      harness.takeSpoken();

      await harness.type(harness.email, ['b']);
      expect(find.text('validation.email'), findsOneWidget);
      expect(harness.takeSpoken().toSet(), {'validation.email'});

      await harness.type(harness.email, ['bob@example.org']);
      expect(find.text('validation.email'), findsNothing);
      expect(harness.takeSpoken(), isEmpty);
    });
  });

  group('MagicForm shows a server error', () {
    testWidgets('on a field that mounts after it arrived', (tester) async {
      final harness = _Harness(tester);
      final showEmail = ValueNotifier<bool>(false);
      addTearDown(showEmail.dispose);
      await harness.pump(showEmail: showEmail);
      await harness.refuse({
        'email': [taken],
      });
      expect(harness.takeSpoken(), isEmpty);

      showEmail.value = true;
      await harness.settle();

      expect(find.text(taken), findsOneWidget);
      expect(harness.takeSpoken(), [taken]);
    });

    for (final bool listens in [true, false]) {
      testWidgets('until its field is edited, '
          '${listens ? 'rebuilt by the controller' : 'rebuilt by typing'}', (
        tester,
      ) async {
        final harness = _Harness(tester);
        harness.controller.setErrorsFromMap({
          'email': [taken],
        });
        await harness.pump(listens: listens);
        await harness.settle();
        await harness.type(harness.password, ['secret1']);
        expect(find.text(taken), findsOneWidget);

        await harness.type(harness.email, ['ann@example.org']);
        expect(find.text(taken), findsNothing);
      });
    }
  });

  group('MagicForm client validation', () {
    testWidgets('shows live while a server error stands, spoken once', (
      tester,
    ) async {
      final harness = _Harness(tester);
      await harness.pump();
      await harness.refuse({
        'email': [taken],
      });
      harness.takeSpoken();

      await harness.type(harness.password, ['sec', 'secr']);
      expect(find.text('validation.min.string'), findsOneWidget);
      expect(harness.takeSpoken(), ['validation.min.string']);

      await harness.type(harness.password, ['secret', 'secre']);
      expect(harness.takeSpoken(), ['validation.min.string']);
    });

    testWidgets('is announced on every submit that fails it', (tester) async {
      final harness = _Harness(tester);
      await harness.pump();
      await harness.refuse({
        'email': [taken],
      });
      await harness.type(harness.email, ['']);
      harness.takeSpoken();

      for (var i = 0; i < 2; i++) {
        expect(harness.form.validate(), isFalse);
        await harness.settle();
        expect(harness.takeSpoken(), ['validation.required']);
      }
    });

    testWidgets('waits for a submit once no server error is left', (
      tester,
    ) async {
      final harness = _Harness(tester);
      await harness.pump();
      await harness.refuse({
        'email': [taken],
      });
      await harness.type(harness.email, ['ann@example.org']);
      await harness.type(harness.password, ['sec']);

      expect(find.text('validation.min.string'), findsNothing);
    });
  });
}
