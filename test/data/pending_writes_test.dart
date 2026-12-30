import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:magic/magic.dart';
import 'package:magic/testing.dart';

const String _store = 'test.pending';

/// A queue over plain strings, whose send, sealing and undo a test scripts.
class _Queue extends PendingWrites<String, String> {
  _Queue({this.window = Duration.zero, this.hook});

  final Duration window;

  /// The `undo` hook, null like the default.
  Future<void> Function(PendingWrite<String> write, String stored)? hook;

  /// Every try, as `key:input`.
  final List<String> tries = <String>[];

  Future<String> Function(PendingWrite<String> write) onSend = (
    PendingWrite<String> write,
  ) async => 'stored:${write.key}';

  /// Thrown by [unseal] while set, the way a locked keychain throws.
  Object? locked;

  /// Makes [unseal] answer null, the way a lost key does.
  bool keyLost = false;

  /// Keeps [unseal] from answering until it completes.
  Completer<void>? slow;

  /// Thrown by [seal] while set.
  Object? unsealable;

  /// Runs as [seal] or [unseal] is called, for what happens meanwhile.
  void Function()? onSeal;
  void Function()? onUnseal;

  /// Keeps [seal] from answering until it completes.
  Completer<void>? sealing;

  int seals = 0;

  Duration term = const Duration(days: 30);

  Duration pace = const Duration(seconds: 20);

  @override
  Duration get ttl => term;

  @override
  Duration get retryEvery => pace;

  /// Inputs whose [fromMap] throws.
  final Set<String> unreadable = <String>{};

  int passesThatStored = 0;

  @override
  String get store => _store;

  @override
  Duration get holdFor => window;

  @override
  Map<String, dynamic> toMap(String input) => <String, dynamic>{'text': input};

  @override
  String fromMap(Map<String, dynamic> map) {
    final String text = map['text'] as String;
    if (unreadable.contains(text)) throw const FormatException('old shape');

    return text;
  }

  @override
  Future<String> send(PendingWrite<String> write) {
    tries.add('${write.key}:${write.input}');

    return onSend(write);
  }

  @override
  Future<String> seal(String plain) async {
    seals++;
    onSeal?.call();
    await sealing?.future;
    final Object? error = unsealable;
    if (error != null) throw error;

    return 'sealed:${base64Encode(utf8.encode(plain))}';
  }

  @override
  Future<String?> unseal(String sealed) async {
    onUnseal?.call();
    await slow?.future;
    final Object? error = locked;
    if (error != null) throw error;
    if (keyLost) return null;

    return utf8.decode(base64Decode(sealed.substring('sealed:'.length)));
  }

  @override
  Future<void> Function(PendingWrite<String> write, String stored)? get undo =>
      hook;

  @override
  Future<void> onSent() async => passesThatStored++;
}

/// Treats a [StateError] as the server saying no.
class _StrictQueue extends _Queue {
  @override
  PendingWriteVerdict judge(Object error) =>
      error is StateError ? PendingWriteVerdict.refuse : super.judge(error);
}

/// A cache that keeps a value and then fails to save it, as `FileStore` does.
class _FailingCache extends FakeCacheManager {
  bool failing = false;

  Duration? ttl;

  @override
  Future<void> put(String key, dynamic value, {Duration? ttl}) async {
    this.ttl = ttl;
    await super.put(key, value, ttl: ttl);
    if (failing) throw StateError('disk full');
  }
}

ActionRequestFailed _refused(int status, [Map<String, dynamic>? body]) =>
    ActionRequestFailed(
      'send',
      Http.response(body ?? <String, dynamic>{}, status),
    );

ActionRequestFailed _unanswered() =>
    ActionRequestFailed('send', Http.failure(MagicNetworkFailure.connection));

List<String> _held(PendingWrites<String, String> queue) => <String>[
  for (final PendingWrite<String> write in queue.writes) write.key,
];

void main() {
  MagicTest.init();

  late _FailingCache cache;
  late FakeLogManager log;
  late String? who;
  late bool up;
  late List<String> delivered;
  late String? Function() resolver;
  final List<_Queue> queues = <_Queue>[];

  _Queue make({
    Duration window = Duration.zero,
    Future<void> Function(PendingWrite<String>, String)? hook,
  }) {
    final _Queue queue = _Queue(window: window, hook: hook);
    queues.add(queue);

    return queue;
  }

  /// Sends one request, so `Http.online` follows [next].
  Future<void> link(bool next) async {
    up = next;
    await Http.get('/ping');
  }

  Future<PendingWrite<String>?> hold(
    _Queue queue,
    String key, [
    String? input,
  ]) => queue.hold(input ?? 'meal-$key', key: key, identity: who);

  /// The stored payload, opened, or null when nothing is stored.
  Map<String, dynamic>? payload() {
    final Object? sealed = Cache.get(_store);
    if (sealed == null) return null;

    final String encoded = (sealed as String).substring('sealed:'.length);

    return jsonDecode(utf8.decode(base64Decode(encoded)))
        as Map<String, dynamic>;
  }

  List<String> stored() => <String>[
    for (final Object? row in (payload()?['writes'] as List<dynamic>?) ?? [])
      (row! as Map<String, dynamic>)['key'] as String,
  ];

  setUp(() {
    cache = _FailingCache();
    Magic.app.setInstance('cache', cache);
    log = Log.fake();
    resolver = SessionScope.identity;
    who = '7';
    SessionScope.identity = () => who;
    up = true;
    delivered = <String>[];
    Http.fake((MagicRequest request) {
      if (!up) return Http.failure(MagicNetworkFailure.connection);
      final String? key = request.headers['Idempotency-Key'];
      if (key != null) delivered.add(key);

      return Http.response(<String, dynamic>{});
    });
  });

  tearDown(() {
    for (final _Queue queue in queues) {
      queue.dispose();
    }
    queues.clear();
    SessionScope.identity = resolver;
    Http.unfake();
  });

  group('hold', () {
    test('keeps the input, sealed, and answers it', () async {
      final _Queue queue = make();

      final PendingWrite<String>? write = await hold(queue, 'a', 'soup');

      expect(write!.key, 'a');
      expect(write.input, 'soup');
      expect(write.refused, isFalse);
      expect(write.refusal, isNull);
      expect(write.errors, isEmpty);
      expect(_held(queue), <String>['a']);
      expect(Cache.get(_store), isNot(contains('soup')));
      expect(payload()!['identity'], '7');
      expect(cache.ttl, const Duration(days: 30));
    });

    test('replaces a key it already holds, in place', () async {
      final _Queue queue = make();
      await hold(queue, 'a', 'soup');
      await hold(queue, 'b');

      await hold(queue, 'a', 'bread');

      expect(_held(queue), <String>['a', 'b']);
      expect(queue.writes.first.input, 'bread');
      expect(stored(), <String>['a', 'b']);
    });

    test('keeps both of two overlapping calls', () async {
      final _Queue queue = make();

      await Future.wait(<Future<Object?>>[hold(queue, 'a'), hold(queue, 'b')]);

      expect(_held(queue), <String>['a', 'b']);
      expect(stored(), <String>['a', 'b']);
    });

    test('keeps nothing for nobody or for an account that left', () async {
      final _Queue queue = make();

      expect(await queue.hold('soup', key: 'a', identity: null), isNull);
      who = null;
      expect(await queue.hold('soup', key: 'a', identity: '7'), isNull);
      who = '8';
      expect(await queue.hold('soup', key: 'a', identity: '7'), isNull);

      expect(queue.writes, isEmpty);
      expect(Cache.has(_store), isFalse);
    });

    test('throws and changes nothing when the store fails', () async {
      final _Queue queue = make();
      await hold(queue, 'a');
      cache.failing = true;

      await expectLater(hold(queue, 'b'), throwsStateError);

      expect(_held(queue), <String>['a']);
      cache.failing = false;
      expect(stored(), <String>['a']);
      await hold(queue, 'c');
      expect(stored(), <String>['a', 'c']);
    });
  });

  group('restart', () {
    test('sends what was held offline once, in order, under its key', () async {
      Future<String> post(PendingWrite<String> write) async {
        final MagicResponse response = await Http.post(
          '/meals',
          data: <String, dynamic>{'text': write.input},
          headers: <String, String>{'Idempotency-Key': write.key},
        );
        if (response.failed) throw ActionRequestFailed('send', response);

        return 'stored';
      }

      await link(false);
      final _Queue before = make()..onSend = post;
      await hold(before, 'a');
      await hold(before, 'b');
      before.dispose();
      queues.remove(before);

      final _Queue after = make()..onSend = post;
      await after.resume();
      await pumpEventQueue();
      expect(_held(after), <String>['a', 'b']);

      await link(true);
      await pumpEventQueue();

      expect(delivered, <String>['a', 'b']);
      expect(after.tries, <String>['a:meal-a', 'a:meal-a', 'b:meal-b']);
      expect(after.writes, isEmpty);
      expect(payload(), isNull);
    });

    test('drops a row it cannot read and keeps the others', () async {
      final _Queue before = make();
      await hold(before, 'a');
      await hold(before, 'b', 'old');
      await hold(before, 'c');

      final _Queue after = make()..unreadable.add('old');
      after.onSend = (_) async => throw _unanswered();
      await after.resume();

      expect(_held(after), <String>['a', 'c']);
    });

    test('drops a payload that is not the expected JSON', () async {
      for (final String plain in <String>['not json', '[1]', '{"a":1}']) {
        await Cache.put(_store, 'sealed:${base64Encode(utf8.encode(plain))}');

        final _Queue queue = make();
        await queue.resume();

        expect(queue.writes, isEmpty, reason: plain);
        expect(Cache.has(_store), isFalse, reason: plain);
      }
    });

    test('drops a payload unseal can never read again', () async {
      await hold(make(), 'a');

      final _Queue after = make()..keyLost = true;
      await after.resume();

      expect(after.writes, isEmpty);
      expect(Cache.has(_store), isFalse);
    });

    test('keeps a payload unseal throws on, then reads it', () async {
      await hold(make(), 'a');

      final _Queue after = make()..locked = StateError('keychain locked');
      after.onSend = (_) async => throw _unanswered();
      await expectLater(after.resume(), throwsStateError);
      after.locked = null;
      await hold(after, 'b');

      expect(_held(after), <String>['a', 'b']);
      expect(stored(), <String>['a', 'b']);
    });

    test('writes nothing over a payload while unseal throws', () async {
      await hold(make(), 'a');
      final Object? sealed = Cache.get(_store);

      final _Queue after = make()..locked = StateError('keychain locked');

      await expectLater(hold(after, 'b'), throwsStateError);
      await expectLater(after.drop('a'), throwsStateError);
      await expectLater(after.flush(), throwsStateError);
      expect(Cache.get(_store), sealed);
      expect(after.writes, isEmpty);
    });
  });

  group('a pass', () {
    test('tries each write once, and a refusal stops nothing', () async {
      final _Queue queue = make();
      queue.onSend = (PendingWrite<String> write) async {
        if (write.key == 'b') throw _refused(422);

        return 'stored';
      };
      for (final String key in <String>['a', 'b', 'c']) {
        await hold(queue, key);
      }

      await queue.flush();

      expect(queue.tries.length, 3);
      expect(_held(queue), <String>['b']);
      expect(queue.writes.single.refused, isTrue);

      await queue.flush();
      expect(queue.tries.length, 3);
    });

    for (final int status in <int>[0, 401, 408, 429, 502, 503, 504]) {
      test('ends at a $status and keeps the write', () async {
        final _Queue queue = make();
        queue.onSend = (_) async =>
            throw status == 0 ? _unanswered() : _refused(status);
        await hold(queue, 'a');
        await hold(queue, 'b');

        await queue.flush();

        expect(queue.tries, <String>['a:meal-a']);
        expect(_held(queue), <String>['a', 'b']);
        expect(queue.writes.first.refused, isFalse);
      });
    }

    final Map<String, Object> kept = <String, Object>{
      'a 500': _refused(500),
      'a 507': _refused(507),
      'a TypeError': TypeError(),
      'a refusal with no response': ActionRequestFailed('send'),
    };
    for (final MapEntry<String, Object> entry in kept.entries) {
      test('goes on after ${entry.key} and keeps the write', () async {
        final _Queue queue = make();
        queue.onSend = (PendingWrite<String> write) async {
          if (write.key == 'a') throw entry.value;

          return 'stored';
        };
        await hold(queue, 'a');
        await hold(queue, 'b');

        await queue.flush();

        expect(queue.tries.length, 2);
        expect(_held(queue), <String>['a']);
        expect(queue.writes.single.refused, isFalse);
      });
    }

    test('keeps a 403 without a sentence refused for good', () async {
      final _Queue queue = make();
      queue.onSend = (_) async => throw _refused(403, <String, dynamic>{
        'message': 'This action is unauthorized.',
      });
      await hold(queue, 'a');

      await queue.flush();
      await queue.flush();

      expect(queue.writes.single.refused, isTrue);
      expect(queue.writes.single.refusal, isNull);
      expect(queue.tries.length, 1);
    });

    test('says why a write was refused, across a restart', () async {
      final _Queue queue = make();
      queue.onSend = (PendingWrite<String> write) async {
        if (write.key == 'a') {
          throw _refused(422, <String, dynamic>{
            'errors': <String, dynamic>{
              'text': <String>['Too long.', 'Too odd.'],
            },
          });
        }
        if (write.key == 'b') {
          throw ValidationException(<String, String>{'text': 'Nope.'});
        }

        throw _refused(409, <String, dynamic>{'message': 'Day is closed.'});
      };
      for (final String key in <String>['a', 'b', 'c']) {
        await hold(queue, key);
      }
      await queue.flush();

      final _Queue after = make();
      await after.resume();

      expect(
        after.writes.map((PendingWrite<String> write) => write.refusal),
        <String>['Too long.', 'Nope.', 'Day is closed.'],
      );
      expect(after.writes.first.errors, <String, String>{'text': 'Too long.'});
      expect(after.writes[1].errors, <String, String>{'text': 'Nope.'});
    });

    test('lets a subclass decide what goes again', () async {
      final _StrictQueue queue = _StrictQueue();
      queues.add(queue);
      queue.onSend = (_) async => throw StateError('no');
      await hold(queue, 'a');

      await queue.flush();

      expect(queue.writes.single.refused, isTrue);
    });

    test('does not send a write dropped while another goes', () async {
      final _Queue queue = make();
      final Completer<String> first = Completer<String>();
      queue.onSend = (PendingWrite<String> write) => first.future;
      await hold(queue, 'a');
      await hold(queue, 'b');

      final Future<void> pass = queue.flush();
      await pumpEventQueue();
      await queue.drop('b');
      first.complete('stored');
      await pass;

      expect(queue.tries, <String>['a:meal-a']);
      expect(queue.writes, isEmpty);
      expect(payload(), isNull);
    });

    test('answers an overlapping flush with the running one', () async {
      final _Queue queue = make();
      final Completer<String> answer = Completer<String>();
      queue.onSend = (_) => answer.future;
      await hold(queue, 'a');

      final Future<void> first = queue.flush();
      final Future<void> second = queue.flush();
      expect(identical(first, second), isTrue);
      answer.complete('stored');
      await first;

      expect(queue.tries.length, 1);
    });

    test('runs onSent once for a pass that stored something', () async {
      final _Queue queue = make();
      await hold(queue, 'a');
      await hold(queue, 'b');

      await queue.flush();
      expect(queue.passesThatStored, 1);

      await queue.flush();
      queue.onSend = (_) async => throw _refused(422);
      await hold(queue, 'c');
      await queue.flush();
      expect(queue.passesThatStored, 1);
    });

    test('forgets a sent row even when the store fails', () async {
      final _Queue queue = make();
      queue.onSend = (_) async {
        cache.failing = true;

        return 'stored';
      };
      await hold(queue, 'a');
      await hold(queue, 'b');

      await expectLater(queue.flush(), throwsStateError);

      expect(_held(queue), <String>['b']);
      expect(queue.passesThatStored, 1);
    });

    test('from the link logs a failing store by type only', () async {
      final _Queue queue = make();
      queue.onSend = (_) async {
        cache.failing = true;
        throw _refused(422, <String, dynamic>{'message': 'secret reason'});
      };
      await link(false);
      await hold(queue, 'a', 'secret meal');

      await link(true);
      await pumpEventQueue();

      expect(queue.tries.length, 1);
      final String logged = log.entries.map((e) => e.message).join('\n');
      expect(logged, contains('StateError'));
      expect(logged, isNot(contains('secret')));
      expect(logged, isNot(contains('disk full')));
    });

    test('logs a send it keeps by type only', () async {
      final _Queue queue = make();
      queue.onSend = (_) async => throw StateError('secret meal');
      await hold(queue, 'a', 'secret meal');

      await queue.flush();

      final String logged = log.entries.map((e) => e.message).join('\n');
      expect(logged, contains('StateError'));
      expect(logged, isNot(contains('secret')));
    });
  });

  group('a pass met by something else', () {
    test('refuses on field errors that are not text', () async {
      final _Queue queue = make();
      queue.onSend = (PendingWrite<String> write) async {
        if (write.key == 'a') {
          throw _refused(422, <String, dynamic>{
            'errors': <String, dynamic>{
              'text': <Object>[
                <String, String>{'code': 'x'},
              ],
              'day': <Object>['Closed.'],
            },
          });
        }

        return 'stored';
      };
      await hold(queue, 'a');
      await hold(queue, 'b');

      await queue.flush();

      expect(_held(queue), <String>['a']);
      expect(queue.writes.single.errors, <String, String>{'day': 'Closed.'});
    });

    for (final bool slow in <bool>[false, true]) {
      test('keeps the answer of a send a reset met (slow: $slow)', () async {
        final _Queue queue = make();
        final Completer<String> answer = Completer<String>();
        queue.onSend = (_) => answer.future;
        await hold(queue, 'a');
        final Future<void> pass = queue.flush();
        await pumpEventQueue();

        if (slow) queue.slow = Completer<void>();
        final Future<void> reset = queue.resetForSession();
        await pumpEventQueue();
        answer.complete('stored');
        await pumpEventQueue();
        queue.slow?.complete();
        await reset;
        await pass;

        expect(queue.writes, isEmpty);
        expect(payload(), isNull);
        expect(queue.tries.length, 1);
        expect(queue.passesThatStored, 1);
      });
    }

    test('keeps the refusal of a send a reset met', () async {
      final _Queue queue = make();
      final Completer<String> answer = Completer<String>();
      queue.onSend = (_) => answer.future;
      await hold(queue, 'a');
      final Future<void> pass = queue.flush();
      await pumpEventQueue();

      await queue.resetForSession();
      answer.completeError(_refused(422));
      await pass;

      expect(queue.writes.single.refused, isTrue);
    });

    for (final String end in <String>['forget', 'dispose']) {
      test('sends nothing after $end while it reads', () async {
        await hold(make(), 'a');
        final _Queue queue = _Queue()..slow = Completer<void>();
        final Future<void> pass = queue.flush();
        await pumpEventQueue();

        final Future<void>? forgotten = end == 'forget' ? queue.forget() : null;
        if (end == 'dispose') queue.dispose();
        queue.slow!.complete();
        await pass;
        await forgotten;

        expect(queue.tries, isEmpty);
        expect(queue.passesThatStored, 0);
        if (end == 'forget') queue.dispose();
      });
    }

    test('writes nothing when sealing fails', () async {
      final _Queue queue = make();
      await hold(queue, 'a');
      final int before = cache.recorded
          .where((c) => c.operation == 'put')
          .length;
      queue.unsealable = StateError('no key');

      await expectLater(hold(queue, 'b'), throwsStateError);

      expect(cache.recorded.where((c) => c.operation == 'put').length, before);
      expect(_held(queue), <String>['a']);
    });

    testWidgets('leaves no holdFor timer for a dropped write', (tester) async {
      final _Queue queue = make(window: const Duration(seconds: 5));
      await hold(queue, 'a');

      await queue.drop('a');
      // No pending timer: testWidgets fails the case if one is left.
    });

    test('does not send a taken back write once undo is gone', () async {
      final _Queue queue = make(hook: (_, _) async => throw _unanswered());
      await hold(queue, 'a');
      await queue.takeBack('a');
      await pumpEventQueue();

      queue.hook = null;
      await queue.flush();

      expect(queue.tries.length, 1);
    });
  });

  group('a term', () {
    final DateTime start = DateTime.utc(2026, 1, 1, 12);

    void day(int days) =>
        Carbon.setTestNow(Carbon.fromDateTime(start.add(Duration(days: days))));

    Future<String> unanswered(PendingWrite<String> write) async =>
        throw _unanswered();

    setUp(() => day(0));
    tearDown(Carbon.setTestNow);

    test('ends for one write while a newer one keeps waiting', () async {
      final _Queue queue = make()..onSend = unanswered;
      await hold(queue, 'a');
      day(25);
      await hold(queue, 'b');
      day(30);
      int told = 0;
      queue.addListener(() => told++);

      await queue.flush();

      expect(queue.tries, <String>['b:meal-b']);
      expect(_held(queue), <String>['b']);
      expect(stored(), <String>['b']);
      expect(told, 1);
    });

    test('is as long as ttl says', () async {
      final _Queue queue = make()..term = const Duration(days: 1);
      await hold(queue, 'a');
      expect(cache.ttl, const Duration(days: 1));
      day(1);

      await queue.flush();

      expect(queue.tries, isEmpty);
      expect(queue.writes, isEmpty);
      expect(payload(), isNull);
    });

    test('is kept when a held key is held again', () async {
      final _Queue queue = make()..onSend = unanswered;
      await hold(queue, 'a');
      day(20);
      await hold(queue, 'a', 'bread');
      day(30);

      await queue.flush();

      expect(queue.tries, isEmpty);
      expect(payload(), isNull);
    });

    test('that is over does not end a key held anew', () async {
      final _Queue queue = make();
      queue.onSend = (_) async => throw _refused(422);
      await hold(queue, 'a');
      await hold(queue, 'b');
      await queue.flush();
      day(30);

      final PendingWrite<String>? write = await hold(queue, 'a', 'bread');
      queue.onSend = unanswered;
      await queue.flush();

      expect(queue.tries.last, 'a:bread');
      expect(write!.heldAt.isAtSameMomentAs(start), isFalse);
      // Oldest first, and b's term is over.
      expect(_held(queue), <String>['a']);
    });

    test('starts again at a refusal', () async {
      final _Queue queue = make();
      queue.onSend = (_) async => throw _refused(422);
      await hold(queue, 'a');
      day(29);
      await queue.flush();
      day(40);

      await queue.flush();

      expect(_held(queue), <String>['a']);
    });

    test('starts again for a corrected input', () async {
      final _Queue queue = make();
      queue.onSend = (_) async => throw _refused(422);
      await hold(queue, 'a');
      await queue.flush();
      day(29);
      queue.onSend = unanswered;
      await queue.replace('a', 'bread');
      await pumpEventQueue();
      day(40);

      await queue.flush();

      expect(queue.tries.last, 'a:bread');
      expect(queue.tries.length, 3);
      expect(queue.writes.single.heldAt.isAtSameMomentAs(start), isTrue);
    });

    test('over, a taken back write is neither sent nor undone', () async {
      int undone = 0;
      final _Queue queue = make(hook: (_, _) async => undone++)
        ..onSend = unanswered;
      await hold(queue, 'a');
      await queue.takeBack('a');
      await pumpEventQueue();
      day(30);
      queue.onSend = (_) async => 'stored';

      await queue.flush();

      expect(queue.tries.length, 1);
      expect(undone, 0);
      expect(payload(), isNull);
    });

    test('over, takeBack answers false', () async {
      final _Queue queue = make(hook: (_, _) async {});
      await hold(queue, 'a');
      day(30);

      expect(await queue.takeBack('a'), isFalse);
      expect(queue.tries, isEmpty);
      expect(payload(), isNull);
    });
  });

  group('a disposed queue', () {
    test('does not write what it was sealing', () async {
      final _Queue old = make();
      final Completer<String> answer = Completer<String>();
      old.onSend = (_) => answer.future;
      await hold(old, 'a');
      await hold(old, 'c');
      final Future<void> pass = old.flush();
      await pumpEventQueue();
      old.sealing = Completer<void>();
      answer.complete('stored');
      await pumpEventQueue();

      old.dispose();
      queues.remove(old);
      await hold(make(), 'b');
      old.sealing!.complete();
      await pass;

      expect(stored(), <String>['a', 'c', 'b']);
    });

    test('holds nothing, so sent rows stay gone', () async {
      final _Queue old = make();
      await hold(old, 'a');
      await make().flush();
      old.dispose();
      queues.remove(old);

      await expectLater(hold(old, 'b'), throwsStateError);

      expect(payload(), isNull);
    });

    test('writes nothing when disposed while it seals', () async {
      final _Queue queue = _Queue()..sealing = Completer<void>();
      final Future<Object?> held = hold(queue, 'a');
      final Future<void> thrown = expectLater(held, throwsStateError);
      await pumpEventQueue();

      queue.dispose();
      queue.sealing!.complete();
      await thrown;

      expect(payload(), isNull);
    });

    test('leaves another identity\'s payload alone', () async {
      final _Queue old = make();
      await hold(old, 'a');
      old.dispose();
      queues.remove(old);
      who = '8';
      await hold(make(), 'b');

      await expectLater(hold(old, 'c'), throwsStateError);

      expect(stored(), <String>['b']);
    });
  });

  group('onSent', () {
    for (final String change in <String>['sign-out', 'account', 'forget']) {
      test('does not run for a pass ended by a $change', () async {
        final _Queue queue = make();
        queue.onSend = (PendingWrite<String> write) async {
          if (write.key == 'b') {
            if (change == 'sign-out') who = null;
            if (change == 'account') who = '8';
            if (change == 'forget') unawaited(queue.forget());
          }

          return 'stored';
        };
        await hold(queue, 'a');
        await hold(queue, 'b');

        await queue.flush();

        expect(queue.tries.length, 2);
        expect(queue.passesThatStored, 0);
      });
    }

    test('does not run when the account changes between two sends', () async {
      final _Queue queue = make();
      await hold(queue, 'a');
      await hold(queue, 'b');
      queue.addListener(() {
        if (queue.tries.length == 1) who = '8';
      });

      await queue.flush();

      expect(queue.tries.length, 1);
      expect(queue.passesThatStored, 0);
    });
  });

  group('the identity changing', () {
    test('while hold seals writes nothing', () async {
      final _Queue queue = make()..onSeal = () => who = '8';

      expect(await hold(queue, 'a'), isNull);
      expect(payload(), isNull);
      who = '7';
      expect(queue.writes, isEmpty);
    });

    test('while hold reads seals nothing', () async {
      await hold(make(), 'a');
      final Object? sealed = Cache.get(_store);
      final _Queue queue = make()..onUnseal = () => who = null;

      expect(await queue.hold('soup', key: 'b', identity: '7'), isNull);
      expect(queue.seals, 0);
      expect(Cache.get(_store), sealed);
    });

    test('while a sent row is removed writes nothing', () async {
      final _Queue queue = make();
      await hold(queue, 'a');
      await hold(queue, 'b');
      queue.onSeal = () => who = null;

      await queue.flush();

      expect(stored(), <String>['a', 'b']);
    });
  });

  group('timers and reads', () {
    testWidgets('retries every retryEvery', (tester) async {
      final _Queue queue = make()..pace = const Duration(seconds: 5);
      queue.onSend = (_) async => throw _refused(503);
      await hold(queue, 'a');

      await tester.pump(const Duration(seconds: 5));

      expect(queue.tries.length, 1);
      queue.dispose();
      queues.remove(queue);
    });

    testWidgets('reads again after a locked read', (tester) async {
      await hold(make(), 'a');
      queues.removeLast().dispose();
      final _Queue queue = make()..locked = StateError('keychain locked');
      await expectLater(queue.resume(), throwsStateError);

      queue.locked = null;
      await tester.pump(const Duration(seconds: 20));

      expect(queue.tries.length, 1);
    });

    test('takeBack reads the device first', () async {
      await hold(make(), 'a');
      final _Queue queue = make(hook: (_, _) async {});

      expect(await queue.takeBack('a'), isTrue);
    });

    test('a corrected input goes in the running pass', () async {
      final _Queue queue = make();
      final Completer<String> second = Completer<String>();
      queue.onSend = (PendingWrite<String> write) async {
        if (write.input == 'long') throw _refused(422);
        if (write.key == 'b') return second.future;

        return 'stored';
      };
      await hold(queue, 'a', 'long');
      await hold(queue, 'b');
      final Future<void> pass = queue.flush();
      await pumpEventQueue();

      await queue.replace('a', 'short');
      second.complete('stored');
      await pass;

      expect(queue.tries, <String>['a:long', 'b:meal-b', 'a:short']);
    });

    for (final String call in <String>['drop', 'takeBack']) {
      test('$call on a failing store changes nothing', () async {
        final _Queue queue = make(hook: (_, _) async {});
        await hold(queue, 'a');
        await hold(queue, 'b');
        cache.failing = true;

        await expectLater(
          call == 'drop' ? queue.drop('a') : queue.takeBack('a'),
          throwsStateError,
        );

        expect(_held(queue), <String>['a', 'b']);
        cache.failing = false;
        expect(stored(), <String>['a', 'b']);
        expect(queue.tries, isEmpty);
      });
    }
  });

  group('replace and drop', () {
    test('a corrected input clears the refusal and goes', () async {
      final _Queue queue = make();
      queue.onSend = (PendingWrite<String> write) async {
        if (write.input == 'long') throw _refused(422);

        return 'stored';
      };
      await hold(queue, 'a', 'long');
      await queue.flush();

      await queue.replace('a', 'short');
      await pumpEventQueue();

      expect(queue.tries, <String>['a:long', 'a:short']);
      expect(queue.writes, isEmpty);
    });

    test('refuses to replace a write that is not refused', () async {
      final _Queue queue = make();
      await hold(queue, 'a');

      await expectLater(queue.replace('a', 'x'), throwsStateError);
      await expectLater(queue.replace('b', 'x'), throwsStateError);
      expect(queue.writes.single.input, 'meal-a');
    });

    test('drop forgets one for good', () async {
      final _Queue queue = make();
      await hold(queue, 'a');
      await hold(queue, 'b');

      await queue.drop('a');

      expect(_held(queue), <String>['b']);
      expect(stored(), <String>['b']);
    });
  });

  group('takeBack', () {
    late List<String> undone;

    Future<void> undo(PendingWrite<String> write, String answer) async {
      undone.add('${write.key}=$answer');
    }

    setUp(() => undone = <String>[]);

    test('needs an undo hook', () async {
      final _Queue queue = make();
      await hold(queue, 'a');

      await expectLater(queue.takeBack('a'), throwsUnsupportedError);
      expect(_held(queue), <String>['a']);
    });

    test('before the send, stores under the key and then undoes', () async {
      final _Queue queue = make(hook: undo);
      await hold(queue, 'a');

      expect(await queue.takeBack('a'), isTrue);
      expect(queue.writes, isEmpty);
      await pumpEventQueue();

      expect(queue.tries, <String>['a:meal-a']);
      expect(undone, <String>['a=stored:a']);
      expect(payload(), isNull);
      expect(queue.passesThatStored, 0);
    });

    test('during the send, undoes what that send answers', () async {
      final _Queue queue = make(hook: undo);
      final Completer<String> answer = Completer<String>();
      queue.onSend = (_) => answer.future;
      await hold(queue, 'a');
      final Future<void> pass = queue.flush();
      await pumpEventQueue();

      expect(await queue.takeBack('a'), isTrue);
      answer.complete('row-1');
      await pass;

      expect(queue.tries.length, 1);
      expect(undone, <String>['a=row-1']);
      expect(payload(), isNull);
    });

    test('after the send, answers false', () async {
      final _Queue queue = make(hook: undo);
      await hold(queue, 'a');
      await queue.flush();

      expect(await queue.takeBack('a'), isFalse);
      expect(undone, isEmpty);
    });

    test('forgets a refused write without sending it', () async {
      final _Queue queue = make(hook: undo);
      queue.onSend = (_) async => throw _refused(422);
      await hold(queue, 'a');
      await queue.flush();

      expect(await queue.takeBack('a'), isTrue);
      await pumpEventQueue();

      expect(queue.tries.length, 1);
      expect(payload(), isNull);
    });

    for (final int status in <int>[403, 404]) {
      test('forgets the write when the undo answers $status', () async {
        final _Queue queue = make(hook: (_, _) async => throw _refused(status));
        await hold(queue, 'a');

        await queue.takeBack('a');
        await pumpEventQueue();
        await queue.flush();

        expect(queue.tries.length, 1);
        expect(payload(), isNull);
      });
    }

    test('forgets the write when its send is refused', () async {
      final _Queue queue = make(hook: undo);
      queue.onSend = (_) async => throw _refused(422);
      await hold(queue, 'a');

      await queue.takeBack('a');
      await pumpEventQueue();

      expect(undone, isEmpty);
      expect(payload(), isNull);
    });

    test('keeps an undo that got no answer, across a restart', () async {
      final _Queue queue = make(hook: (_, _) async => throw _unanswered());
      await hold(queue, 'a');
      await queue.takeBack('a');
      await pumpEventQueue();
      expect(stored(), <String>['a']);

      final _Queue after = make(hook: undo);
      await after.resume();
      await pumpEventQueue();

      expect(after.writes, isEmpty);
      expect(undone, <String>['a=stored:a']);
      expect(payload(), isNull);
    });
  });

  group('session', () {
    test('keeps a write over a 401 sign-out and a new sign-in', () async {
      final _Queue queue = make();
      queue.onSend = (_) async {
        who = null;
        throw _refused(401);
      };
      await queue.resume();
      await hold(queue, 'a');
      SessionScope.sync();

      await queue.flush();
      SessionScope.sync();
      expect(queue.writes, isEmpty);
      expect(stored(), <String>['a']);

      queue.onSend = (_) async => 'stored';
      who = '7';
      SessionScope.sync();
      await pumpEventQueue();

      expect(queue.tries.length, 2);
      expect(payload(), isNull);
    });

    test('goes on after the same sign-in without attach', () async {
      final _Queue queue = make();
      await hold(queue, 'a');
      who = null;
      await queue.flush();
      expect(queue.tries, isEmpty);
      expect(stored(), <String>['a']);

      who = '7';
      await queue.resume();
      await pumpEventQueue();

      expect(queue.tries.length, 1);
    });

    test('never shows or sends one account under another', () async {
      final _Queue queue = make();
      await hold(queue, 'a');

      who = '8';
      expect(queue.writes, isEmpty);
      await queue.flush();

      expect(queue.tries, isEmpty);
      expect(Cache.has(_store), isFalse);
      who = '7';
      expect(queue.writes, isEmpty);
    });

    test('drops the payload another account left on the device', () async {
      await hold(make(), 'a');
      who = '8';

      final _Queue after = make();
      await after.resume();
      await pumpEventQueue();

      expect(after.writes, isEmpty);
      expect(after.tries, isEmpty);
      expect(Cache.has(_store), isFalse);
    });

    test('holds the new account\'s write alone', () async {
      final _Queue queue = make();
      await hold(queue, 'a');

      who = '8';
      await hold(queue, 'b');

      expect(_held(queue), <String>['b']);
      expect(stored(), <String>['b']);
    });

    for (final bool succeeds in <bool>[true, false]) {
      test(
        'writes nothing back when the account changes mid send ($succeeds)',
        () async {
          final _Queue queue = make();
          queue.onSend = (_) async {
            who = '8';
            if (!succeeds) throw _refused(422);

            return 'stored';
          };
          await hold(queue, 'a');
          await hold(queue, 'b');
          final Object? sealed = Cache.get(_store);

          await queue.flush();

          expect(queue.tries.length, 1);
          expect(Cache.get(_store), sealed);
          expect(queue.passesThatStored, 0);
        },
      );
    }

    test('does not undo once the account changed', () async {
      final List<String> undone = <String>[];
      final _Queue queue = make(
        hook: (write, _) async => undone.add(write.key),
      );
      queue.onSend = (_) async {
        who = '8';

        return 'stored';
      };
      await hold(queue, 'a');

      await queue.takeBack('a');
      await pumpEventQueue();

      expect(queue.tries.length, 1);
      expect(undone, isEmpty);
    });

    test(
      'a reset reads the device again and keeps the same identity',
      () async {
        final _Queue queue = make();
        queue.onSend = (_) async => throw _unanswered();
        await hold(queue, 'a');

        await queue.resetForSession();

        expect(_held(queue), <String>['a']);
        expect(queue.tries, isEmpty);
      },
    );

    test('a reset logs a locked keychain by type only', () async {
      await hold(make(), 'a');
      final _Queue queue = make()..locked = StateError('secret');

      await queue.resetForSession();

      expect(log.entries.single.message, contains('StateError'));
      expect(log.entries.single.message, isNot(contains('secret')));
      expect(Cache.has(_store), isTrue);
    });

    test('forget empties memory and device', () async {
      final _Queue queue = make();
      await hold(queue, 'a');

      await queue.forget();

      expect(queue.writes, isEmpty);
      expect(Cache.has(_store), isFalse);
    });
  });

  group('timers', () {
    testWidgets('retries every 20 seconds while something waits', (
      tester,
    ) async {
      final _Queue queue = make();
      queue.onSend = (_) async => throw _refused(503);
      await queue.resume();
      await hold(queue, 'a');

      await tester.pump(const Duration(seconds: 19));
      expect(queue.tries, isEmpty);
      await tester.pump(const Duration(seconds: 1));
      expect(queue.tries.length, 1);

      queue.onSend = (_) async => 'stored';
      await tester.pump(const Duration(seconds: 20));
      expect(queue.tries.length, 2);
      await tester.pump(const Duration(seconds: 60));
      expect(queue.tries.length, 2);
      // No pending timer: testWidgets fails the case if one is left.
    });

    testWidgets('stops the timer for nobody', (tester) async {
      final _Queue queue = make();
      await hold(queue, 'a');

      who = null;
      await tester.pump(const Duration(seconds: 20));
      who = '7';
      await tester.pump(const Duration(seconds: 60));

      expect(queue.tries, isEmpty);
    });

    testWidgets('holds a new write back for holdFor, flush included', (
      tester,
    ) async {
      final _Queue queue = make(window: const Duration(seconds: 5));
      await hold(queue, 'a');

      await queue.flush();
      expect(queue.tries, isEmpty);

      await tester.pump(const Duration(seconds: 5));
      await queue.flush();
      expect(queue.tries.length, 1);
    });

    testWidgets('ends holdFor when a write is taken back', (tester) async {
      final _Queue queue = make(
        window: const Duration(seconds: 5),
        hook: (_, _) async {},
      );
      await hold(queue, 'a');

      await queue.takeBack('a');
      await tester.pump();

      expect(queue.tries.length, 1);
    });

    testWidgets('leaves no timer or listener after forget', (tester) async {
      final _Queue queue = make(window: const Duration(seconds: 5));
      await link(false);
      await queue.resume();
      await hold(queue, 'a');

      await queue.forget();
      await hold(make(), 'b');
      queues.last.dispose();
      queues.removeLast();
      await link(true);
      await tester.pump();

      expect(queue.tries, isEmpty);
    });

    testWidgets('leaves no timer or listener after dispose', (tester) async {
      final _Queue queue = _Queue(window: const Duration(seconds: 5));
      await link(false);
      await queue.resume();
      await hold(queue, 'a');

      queue.dispose();
      await link(true);
      await tester.pump(const Duration(seconds: 60));

      expect(queue.tries, isEmpty);
    });
  });
}
