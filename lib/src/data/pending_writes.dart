import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../actions/action_request_failed.dart';
import '../facades/cache.dart';
import '../facades/http.dart';
import '../facades/log.dart';
import '../foundation/magic.dart';
import '../session/session_scope.dart';
import '../session/session_scoped.dart';
import '../support/carbon.dart';
import '../support/str.dart';
import '../validation/exceptions/validation_exception.dart';
import 'pending_write.dart';

/// A queue that keeps a write the server never answered, sealed on the device,
/// and sends it once it can.
///
/// [T] is the input of the write, [O] what [send] answers. Subclass with where
/// it is kept, how an input becomes a map and back, how it is sent, and how it
/// is sealed, then keep one instance per [store]:
///
/// ```dart
/// class MealWrites extends PendingWrites<Meal, Meal> {
///   static final MealWrites instance = MealWrites();
///
///   @override
///   String get store => 'meals.pending';
///
///   @override
///   Map<String, dynamic> toMap(Meal input) => input.toMap();
///
///   @override
///   Meal fromMap(Map<String, dynamic> map) => Meal.fromMap(map);
///
///   @override
///   Future<Meal> send(PendingWrite<Meal> write) =>
///       MagicAction.resolve(LogMeal.new).handle(write.input.withKey(write.key));
///
///   @override
///   Future<String> seal(String plain) => Crypt.encryptWithDeviceKey(plain);
///
///   @override
///   Future<String?> unseal(String sealed) async { ... }
/// }
/// ```
///
/// A write is held with [hold] after its first try got no answer. [resume]
/// picks up what an earlier run left. A pass then runs on [resume], when
/// `Http.online` turns true, and every [retryEvery] while something waits.
///
/// The payload belongs to the `SessionScope.identity` it was held under: it is
/// sent and shown to that identity alone, survives its sign-out, and is dropped
/// once another identity is in scope.
///
/// Each write lives for [ttl] from its first hold, or from its last refusal or
/// correction; after that it is removed, neither sent nor undone.
///
/// What the server owes: a key it holds is answered with the stored record
/// before any other check, a refusal stores nothing under the key, and keys
/// live longer than [ttl] by a day at least, since the first try starts before
/// [hold] and a send may be under way at the limit.
abstract class PendingWrites<T, O> extends ChangeNotifier
    implements SessionScoped {
  /// Registers this queue with [SessionScope], see [resetForSession].
  PendingWrites() {
    SessionScope.register(this);
  }

  /// The cache key the sealed payload is kept under, one per queue.
  String get store;

  /// [input] as JSON-encodable values.
  Map<String, dynamic> toMap(T input);

  /// The input [toMap] wrote. A row it throws on is dropped.
  T fromMap(Map<String, dynamic> map);

  /// Sends [write] under its key.
  ///
  /// Throw on failure: an [ActionRequestFailed] carrying the response, or a
  /// [ValidationException]. A normal return means the server stored it.
  Future<O> send(PendingWrite<T> write);

  /// [plain] as it may rest on the device. What waits is personal data, so
  /// there is no plain-text default.
  Future<String> seal(String plain);

  /// What [seal] wrote, or null when it can never be read again, which drops
  /// the payload. Throw when it cannot be read now (a locked keychain): the
  /// payload then stays on the device.
  Future<String?> unseal(String sealed);

  /// How often a pass runs while something waits.
  Duration get retryEvery => const Duration(seconds: 20);

  /// How long a newly held write is kept back, for as long as its undo is on
  /// offer. A pass skips it, [flush] included.
  Duration get holdFor => Duration.zero;

  /// How long a write is kept, counted per write. It is also how long the
  /// cache keeps the payload after its last change.
  Duration get ttl => const Duration(days: 30);

  /// Deletes what a taken back write stored, null when a write cannot be
  /// undone. Throw on failure the way [send] does.
  Future<void> Function(PendingWrite<T> write, O stored)? get undo => null;

  /// Runs once after a pass that stored at least one write.
  Future<void> onSent() async {}

  /// What becomes of a write whose send, or undo, threw [error].
  PendingWriteVerdict judge(Object error) {
    if (error is ValidationException) return PendingWriteVerdict.refuse;
    if (error is! ActionRequestFailed) return PendingWriteVerdict.keep;

    return switch (error.statusCode) {
      null => PendingWriteVerdict.keep,
      0 ||
      401 ||
      408 ||
      429 ||
      502 ||
      503 ||
      504 => PendingWriteVerdict.endPass,
      >= 400 && < 500 => PendingWriteVerdict.refuse,
      _ => PendingWriteVerdict.keep,
    };
  }

  List<_Row<T>> _rows = <_Row<T>>[];

  /// The identity [_rows] were held under, null while there are none to own.
  String? _owner;

  /// Whether the device has been read into [_rows].
  bool _read = false;

  /// From the first [resume] or [hold] until [forget] or [dispose].
  bool _inUse = false;

  /// Bumped by [forget] and [dispose]: a pass begun before sends nothing more.
  int _epoch = 0;

  /// Whether [resume] was called, so a reset goes on sending.
  bool _resumed = false;

  /// Nothing is notified or started once this is true.
  bool _disposed = false;

  Timer? _timer;

  /// One per write still inside [holdFor].
  final Map<String, Timer> _holding = <String, Timer>{};

  /// The keys the running pass has tried.
  final Set<String> _tried = <String>{};

  /// Whether the running pass stored a write, which is what [onSent] follows.
  bool _stored = false;

  /// The running pass, null between passes.
  Future<void>? _pass;

  /// Ends when the step under way does; every change of the rows and of the
  /// store waits for it, so an older payload never lands over a newer one.
  Future<void> _turn = Future<void>.value();

  /// The waiting and refused writes of the identity in scope, oldest first.
  /// Empty until the device is read, and for nobody or another identity.
  List<PendingWrite<T>> get writes {
    if (_owner == null || _owner != SessionScope.identity()) {
      return <PendingWrite<T>>[];
    }

    return <PendingWrite<T>>[
      for (final _Row<T> row in _rows)
        if (!row.takenBack) row.write,
    ];
  }

  /// Keeps [input], whose first try under [key] got no answer.
  ///
  /// Read [key] and [identity] (`SessionScope.identity()`) before that try.
  /// Answers null, keeping nothing, when [identity] is null or no longer the
  /// current one. A key already held is replaced.
  ///
  /// Throws what [unseal], [seal] or the cache throw, having held nothing, and
  /// a [StateError] once disposed.
  Future<PendingWrite<T>?> hold(
    T input, {
    required String key,
    required String? identity,
  }) async {
    _use();
    try {
      return await _inTurn(() async {
        if (identity == null || identity != SessionScope.identity()) {
          return null;
        }
        await _load();
        await _claim();
        if (identity != SessionScope.identity()) return null;

        // A row past its term is as good as gone: keeping its term would have
        // the next pass remove what was just held.
        final List<_Row<T>> next = <_Row<T>>[
          for (final _Row<T> row in _rows)
            if (row.key != key || !_expired(row)) row,
        ];
        final int at = next.indexWhere((_Row<T> row) => row.key == key);
        final DateTime now = _now();
        // A held key keeps its term: an earlier try may have been stored.
        final _Row<T> row = _Row<T>(
          key: key,
          input: input,
          heldAt: at < 0 ? now : next[at].heldAt,
          since: at < 0 ? now : next[at].since,
          version: Str.uuid(),
        );
        at < 0 ? next.add(row) : next[at] = row;
        if (!await _change(next, identity)) return null;

        _holdBack(key);
        return row.write;
      });
    } finally {
      _arm();
    }
  }

  /// Reads what an earlier run left and starts sending it. Call it once the
  /// session is confirmed.
  ///
  /// Completes when the device is read, not when the writes are sent. Throws
  /// what [unseal] throws, and the read is tried again later.
  Future<void> resume() async {
    _use();
    _resumed = true;
    try {
      await _inTurn(() async {
        await _load();
        await _claim();
      });
    } finally {
      _arm();
    }
    _sendInBackground();
  }

  /// Runs a pass now: each write is tried once, oldest first. While one runs,
  /// this answers its future.
  Future<void> flush() => _pass ??= _run();

  /// Puts a corrected [input] in place of the refused write under [key] and
  /// starts a pass.
  ///
  /// Throws a [StateError] when that write is not refused, since a waiting one
  /// may already be stored.
  Future<void> replace(String key, T input) async {
    await _inTurn(() async {
      await _load();
      await _claim();
      final _Row<T>? old = _own(key);
      if (old == null || !old.refused || old.takenBack) {
        throw StateError('replace() needs a refused write.');
      }

      final _Row<T> row = _Row<T>(
        key: key,
        input: input,
        heldAt: old.heldAt,
        since: _now(),
        version: Str.uuid(),
      );
      final List<_Row<T>> next = <_Row<T>>[
        for (final _Row<T> other in _rows) identical(other, old) ? row : other,
      ];
      if (await _change(next, _owner!)) _tried.remove(key);
    });
    _sendInBackground();
  }

  /// Forgets the write under [key] for good.
  Future<void> drop(String key) async {
    await _inTurn(() async {
      await _load();
      await _claim();
      final _Row<T>? row = _own(key);
      if (row == null) return;

      if (await _change(_without(row), _owner!)) {
        _holding.remove(key)?.cancel();
      }
    });
    _arm();
  }

  /// Undoes the write under [key]: it leaves [writes], is sent under its key
  /// because the first try may have been stored, and [undo] gets the answer.
  ///
  /// Answers false when the key is no longer held or is past its [ttl]: the
  /// caller then deletes the stored record itself. Throws an [UnsupportedError]
  /// while [undo] is null.
  Future<bool> takeBack(String key) async {
    if (undo == null) {
      throw UnsupportedError('takeBack() needs an undo hook.');
    }

    final bool taken = await _inTurn(() async {
      await _load();
      await _claim();
      final _Row<T>? row = _own(key);
      if (row == null) return false;
      // Past its term the queue may no longer send it, so the caller deletes
      // the record itself.
      if (!row.refused && _expired(row)) {
        await _change(_without(row), _owner!);
        return false;
      }

      // A refusal stored nothing under the key, so there is nothing to undo.
      final List<_Row<T>> next = row.refused
          ? _without(row)
          : <_Row<T>>[
              for (final _Row<T> other in _rows)
                identical(other, row) ? row.takeBack() : other,
            ];
      if (!await _change(next, _owner!)) return false;

      _holding.remove(key)?.cancel();
      return true;
    });
    if (taken) _sendInBackground();

    return taken;
  }

  /// Empties memory and device, whoever the payload belongs to, and leaves no
  /// timer or listener behind.
  Future<void> forget() {
    _stop();
    _epoch++;

    return _inTurn(() async {
      _rows = <_Row<T>>[];
      _owner = null;
      _notify();
      await Cache.forget(store);
      _read = false;
    });
  }

  /// Clears memory and reads the device again, then goes on sending if
  /// [resume] had been called. A payload of the same identity is kept.
  @override
  Future<void> resetForSession() async {
    try {
      await _inTurn(() async {
        _rows = <_Row<T>>[];
        _owner = null;
        _read = false;
        _notify();
        await _load();
        await _claim();
      });
    } catch (error) {
      // Logged here: `SessionScope` would log the error's text.
      _log('reset', error);
    }
    _arm();
    if (_resumed) _sendInBackground();
  }

  @override
  void dispose() {
    _disposed = true;
    _epoch++;
    _stop();
    SessionScope.unregister(this);
    super.dispose();
  }

  Future<R> _inTurn<R>(Future<R> Function() step) {
    final Future<R> result = _turn.then((_) => step());
    // The next step runs however this one ended; its caller hears the error.
    _turn = result.then<void>((_) {}, onError: (Object _) {});

    return result;
  }

  Future<void> _run() async {
    final int epoch = _epoch;
    String? owner;
    _tried.clear();
    _stored = false;
    try {
      while (true) {
        final (_Row<T>, String)? step = await _inTurn(_next);
        if (step == null || epoch != _epoch) break;
        // A pass belongs to one identity; another one's writes wait.
        if ((owner ??= step.$2) != step.$2) break;
        if (await _attempt(step.$1, step.$2)) break;
      }
    } finally {
      // Not after a sign-out, an account change, forget() or dispose(): the app
      // would read its lists for nobody, or for someone else.
      final bool stored =
          _stored && epoch == _epoch && owner == SessionScope.identity();
      // Cleared before onSent, which may well call flush().
      _pass = null;
      _arm();
      if (stored) await onSent();
    }
  }

  /// The oldest write this pass has not tried and may send, with the identity
  /// it was held under.
  Future<(_Row<T>, String)?> _next() async {
    if (_disposed || SessionScope.identity() == null) return null;
    await _load();
    await _claim();
    final String? owner = _owner;
    if (owner == null || owner != SessionScope.identity()) return null;
    await _expire(owner);
    if (!_stillOwns(owner)) return null;

    for (final _Row<T> row in _rows) {
      if (row.refused || _holding.containsKey(row.key)) continue;
      // A version of the app that dropped its hook must not store it again.
      if (row.takenBack && undo == null) continue;
      if (_tried.add(row.key)) return (row, owner);
    }

    return null;
  }

  /// Removes the writes past their term, from the device too.
  Future<void> _expire(String owner) async {
    final List<_Row<T>> kept = <_Row<T>>[
      for (final _Row<T> row in _rows)
        if (!_expired(row)) row,
    ];
    if (kept.length == _rows.length) return;

    _rows = kept;
    _notify();
    final String? sealed = await _seal(kept, owner);
    if (!_disposed && SessionScope.identity() == owner) await _put(sealed);
  }

  /// Sends [sent], and undoes it if it was taken back. True ends the pass.
  Future<bool> _attempt(_Row<T> sent, String owner) async {
    if (!_stillOwns(owner)) return true;
    if (_find(sent) == null) return false;

    // After an await only the identity is read outside a turn: a reset may be
    // reading the device, and the steps below wait for it.
    final PendingWrite<T> write = sent.write;
    final O answer;
    try {
      answer = await send(write);
    } catch (error) {
      return _failed(sent, owner, error);
    }
    if (SessionScope.identity() != owner) return true;

    // Decided in turn, so a takeBack() either finds the row gone or is seen.
    final bool takenBack = await _inTurn(() async {
      if (_find(sent)?.takenBack ?? false) return true;

      _stored = true;
      await _settle(sent, owner, null);
      return false;
    });
    if (!takenBack) return false;
    if (SessionScope.identity() != owner) return true;

    try {
      await undo!(write, answer);
    } catch (error) {
      return _failed(sent, owner, error);
    }
    await _inTurn(() => _settle(sent, owner, null));
    return false;
  }

  /// What a send or an undo that threw [error] does to [sent]. True ends the
  /// pass.
  Future<bool> _failed(_Row<T> sent, String owner, Object error) async {
    if (SessionScope.identity() != owner) return true;

    final PendingWriteVerdict verdict = judge(error);
    if (verdict == PendingWriteVerdict.refuse) {
      await _inTurn(() async {
        final _Row<T>? row = _find(sent);
        if (row == null) return;

        await _settle(
          row,
          owner,
          row.takenBack ? null : row.refuse(error, _now()),
        );
      });
    } else if (verdict == PendingWriteVerdict.keep) {
      _log('send', error);
    }

    return verdict == PendingWriteVerdict.endPass;
  }

  /// Puts [next] in place of [row], or removes it when [next] is null. Memory
  /// changes even when the store then fails: the server has answered.
  Future<void> _settle(_Row<T> row, String owner, _Row<T>? next) async {
    final _Row<T>? held = _find(row);
    if (held == null || _disposed || !_stillOwns(owner)) return;

    _rows = <_Row<T>>[
      for (final _Row<T> other in _rows)
        if (!identical(other, held)) other else ?next,
    ];
    _notify();
    final String? sealed = await _seal(_rows, owner);
    // A new instance may hold the store by now.
    if (!_disposed && SessionScope.identity() == owner) await _put(sealed);
  }

  /// Saves [next] as [owner]'s payload and only then takes it into memory, so
  /// a failure changes nothing. False when the identity moved meanwhile.
  ///
  /// Throws a [StateError] once disposed: a new instance may hold the store.
  Future<bool> _change(List<_Row<T>> next, String owner) async {
    _checkNotDisposed();
    final String? sealed = await _seal(next, owner);
    _checkNotDisposed();
    if (SessionScope.identity() != owner) return false;

    final Object? previous = Cache.get(store);
    try {
      await _put(sealed);
    } catch (_) {
      // A driver may keep a value it then failed to save, so the old one goes
      // back. The caller hears the first failure, not this one's.
      await (previous == null
              ? Cache.forget(store)
              : Cache.put(store, previous, ttl: ttl))
          .catchError((Object _) {});
      rethrow;
    }
    _rows = next;
    _owner = owner;
    _notify();

    return true;
  }

  /// The payload of [rows], or null when there is none to keep.
  Future<String?> _seal(List<_Row<T>> rows, String owner) async {
    if (rows.isEmpty) return null;

    return seal(
      jsonEncode(<String, dynamic>{
        'identity': owner,
        'writes': <Map<String, dynamic>>[
          for (final _Row<T> row in rows) row.toJson(toMap(row.input)),
        ],
      }),
    );
  }

  Future<void> _put(String? sealed) =>
      sealed == null ? Cache.forget(store) : Cache.put(store, sealed, ttl: ttl);

  Future<void> _load() async {
    if (_read) return;

    final Object? sealed = Cache.get(store);
    (String, List<_Row<T>>)? payload;
    if (sealed != null) {
      final String? plain = sealed is String ? await unseal(sealed) : null;
      payload = plain == null ? null : _decode(plain);
      if (payload == null && !_disposed) await Cache.forget(store);
    }

    _owner = payload?.$1;
    _rows = payload?.$2 ?? <_Row<T>>[];
    _read = true;
    _notify();
  }

  (String, List<_Row<T>>)? _decode(String plain) {
    final Object? json;
    try {
      json = jsonDecode(plain);
    } on FormatException catch (error) {
      // Its text quotes the payload, so only the type is logged.
      _log('payload', error);
      return null;
    }
    if (json is! Map<String, dynamic>) return null;

    final Object? owner = json['identity'];
    final Object? items = json['writes'];
    if (owner is! String || items is! List<dynamic>) return null;

    final List<_Row<T>> rows = <_Row<T>>[];
    for (final Object? item in items) {
      try {
        rows.add(_Row<T>.fromJson(item! as Map<String, dynamic>, fromMap));
      } catch (error) {
        _log('row', error);
      }
    }

    return (owner, rows);
  }

  /// Drops a payload held by another identity than the one in scope. Nobody
  /// is not another identity.
  Future<void> _claim() async {
    final String? current = SessionScope.identity();
    if (current == null || _owner == null || current == _owner) return;

    _rows = <_Row<T>>[];
    _owner = null;
    _notify();
    if (!_disposed) await Cache.forget(store);
  }

  void _checkNotDisposed() {
    if (_disposed) throw StateError('The queue was disposed.');
  }

  DateTime _now() => Carbon.now().toDateTime;

  bool _expired(_Row<T> row) => !_now().isBefore(row.since.add(ttl));

  bool _stillOwns(String owner) =>
      owner == _owner && owner == SessionScope.identity();

  _Row<T>? _own(String key) {
    if (_owner == null || _owner != SessionScope.identity()) return null;

    for (final _Row<T> row in _rows) {
      if (row.key == key) return row;
    }

    return null;
  }

  /// The row holding the same input as [sent], however it was marked since and
  /// whether or not it was read from the device again.
  _Row<T>? _find(_Row<T> sent) {
    for (final _Row<T> row in _rows) {
      if (row.key == sent.key && row.version == sent.version) return row;
    }

    return null;
  }

  List<_Row<T>> _without(_Row<T> row) => <_Row<T>>[
    for (final _Row<T> other in _rows)
      if (!identical(other, row)) other,
  ];

  void _holdBack(String key) {
    _holding.remove(key)?.cancel();
    if (!_inUse || holdFor <= Duration.zero) return;

    _holding[key] = Timer(holdFor, () => _holding.remove(key));
  }

  void _use() {
    if (_inUse || _disposed) return;

    _inUse = true;
    Http.online.addListener(_onLink);
  }

  void _stop() {
    if (_inUse) Http.online.removeListener(_onLink);
    _inUse = false;
    _resumed = false;
    _timer?.cancel();
    _timer = null;
    for (final Timer timer in _holding.values) {
      timer.cancel();
    }
    _holding.clear();
  }

  /// Runs the timer while something waits for the identity in scope, or while
  /// a payload is still to be read.
  void _arm() {
    final String? identity = _inUse ? SessionScope.identity() : null;
    final bool waiting =
        identity != null &&
        (_read
            ? identity == _owner && _rows.any((_Row<T> row) => !row.refused)
            : Cache.has(store));

    if (!waiting) {
      _timer?.cancel();
      _timer = null;
      return;
    }

    _timer ??= Timer.periodic(retryEvery, (_) => _sendInBackground());
  }

  void _onLink() {
    if (Http.online.value) _sendInBackground();
  }

  /// A pass nobody awaits: it logs what stopped it and the timer tries again.
  void _sendInBackground() {
    unawaited(flush().catchError((Object error) => _log('pass', error)));
  }

  /// The type alone: an error's text may quote what is being written.
  void _log(String step, Object error) {
    if (!Magic.bound('log')) return;

    Log.warning('[PendingWrites] $step failed: ${error.runtimeType}');
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }
}

/// A held write as the queue keeps it.
class _Row<T> {
  _Row({
    required this.key,
    required this.input,
    required this.heldAt,
    required this.since,
    required this.version,
    this.takenBack = false,
    this.refused = false,
    this.refusal,
    this.errors = const <String, String>{},
  });

  /// Throws on a row of another shape, and whatever [fromMap] throws.
  factory _Row.fromJson(
    Map<String, dynamic> json,
    T Function(Map<String, dynamic>) fromMap,
  ) {
    return _Row<T>(
      key: json['key'] as String,
      input: fromMap(json['input'] as Map<String, dynamic>),
      heldAt: DateTime.parse(json['held_at'] as String).toLocal(),
      since: DateTime.parse(json['since'] as String).toLocal(),
      version: json['version'] as String,
      takenBack: json['taken_back'] as bool,
      refused: json['refused'] as bool,
      refusal: json['refusal'] as String?,
      errors: (json['errors'] as Map<String, dynamic>).cast<String, String>(),
    );
  }

  final String key;
  final T input;
  final DateTime heldAt;

  /// Where the term starts: the first hold, the last refusal or correction.
  final DateTime since;

  /// Undone by the person: no longer listed, still to be sent and undone.
  final bool takenBack;

  final bool refused;
  final String? refusal;
  final Map<String, String> errors;

  /// New with every input, kept when the row is only marked.
  final String version;

  PendingWrite<T> get write => PendingWrite<T>(
    key: key,
    input: input,
    heldAt: heldAt,
    refused: refused,
    refusal: refusal,
    errors: errors,
  );

  _Row<T> takeBack() => _Row<T>(
    key: key,
    input: input,
    heldAt: heldAt,
    since: since,
    takenBack: true,
    version: version,
  );

  /// The row as refused at [now], which starts its term again: a refusal
  /// stored nothing under the key.
  _Row<T> refuse(Object error, DateTime now) {
    final Map<String, String> fields = switch (error) {
      ValidationException() => error.errors,
      ActionRequestFailed(:final response?) => _textErrors(response.data),
      _ => const <String, String>{},
    };
    final String? sentence = error is ActionRequestFailed
        ? error.message
        : null;

    return _Row<T>(
      key: key,
      input: input,
      heldAt: heldAt,
      since: now,
      refused: true,
      refusal: sentence ?? fields.values.firstOrNull,
      errors: fields,
      version: version,
    );
  }

  /// The first message per field of a Laravel error bag. Read from the body,
  /// since `MagicResponse.errors` throws on a list that holds anything else.
  static Map<String, String> _textErrors(Object? body) {
    final Object? errors = body is Map<String, dynamic> ? body['errors'] : null;
    if (errors is! Map<String, dynamic>) return const <String, String>{};

    return <String, String>{
      for (final MapEntry<String, dynamic> field in errors.entries)
        if (field.value case final List<dynamic> messages)
          if (messages.whereType<String>().firstOrNull case final String first)
            field.key: first,
    };
  }

  Map<String, dynamic> toJson(Map<String, dynamic> input) => <String, dynamic>{
    'key': key,
    'version': version,
    'input': input,
    'held_at': heldAt.toUtc().toIso8601String(),
    'since': since.toUtc().toIso8601String(),
    'taken_back': takenBack,
    'refused': refused,
    'refusal': refusal,
    'errors': errors,
  };
}
