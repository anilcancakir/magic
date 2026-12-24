import 'dart:async' show Zone, runZoned, unawaited;
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../database/eloquent/model.dart';
import '../../facades/event.dart';
import '../../facades/http.dart';
import '../../facades/log.dart';
import '../../facades/vault.dart';
import '../../support/same_value.dart';
import '../authenticatable.dart';
import '../contracts/guard.dart';
import '../contracts/refreshes_user.dart';
import '../contracts/replaces_user.dart';
import '../events/auth_events.dart';
import 'auth_state_notifier.dart';
import 'token_lineage.dart';
import 'token_refresh_outcome.dart';

/// A token refresh in the air. Its zone carries a value under it, by which code
/// tells that it runs inside.
class _RunningRefresh {
  late final Future<TokenRefreshOutcome> answer;

  /// How the last [BaseGuard.refreshToken] called inside this one ended: the
  /// reason behind the false of an override that calls it. Null when none did.
  TokenRefreshOutcome? inner;
}

/// Base Guard.
///
/// Provides common functionality for all guards:
/// - User state and caching
/// - Token management (with optional refresh token)
/// - Session restoration with cache-first strategy
///
/// ## Cache Strategy
///
/// On restore:
/// 1. Load user from cache (instant)
/// 2. Sync from API in background (fresh data)
///
/// ## Extending
///
/// ```dart
/// class MyGuard extends BaseGuard {
///   MyGuard() : super(
///     userEndpoint: '/api/me',
///     userFactory: (data) => User.fromMap(data),
///   );
///
///   @override
///   Future<void> login(Map<String, dynamic> data, Authenticatable user) async {
///     await startSession(user, token: data['token'] as String?);
///   }
/// }
/// ```
abstract class BaseGuard implements Guard, RefreshesUser, ReplacesUser {
  Authenticatable? _user;
  String? _cachedToken;

  /// The token of the last session whose writes all landed (or that a
  /// restore loaded), which a failed sign-in falls back to: [_cachedToken]
  /// may meanwhile hold the token of another sign-in still in flight.
  String? _committedToken;

  /// The epoch of a sign-in whose Vault writes are still outstanding, or
  /// null. A restore read queued among them sees the previous account's
  /// token and must not take it for the session.
  int? _signingIn;

  /// Moves, synchronously and before any await, whenever a session opens
  /// ([startSession]), ends ([logout], [clearTokens]) or is swapped for the
  /// one on disk ([loadTokenToCache] reading a different token). An in-flight
  /// boot sync or token refresh compares it against the value it captured,
  /// which [stateNotifier] cannot do alone: it bumps only once the user is
  /// set or cleared, after the Vault awaits. A refresh rotates the token
  /// inside one session and does not move it.
  int _sessionEpoch = 0;

  /// How many [logout]s still hold the user while they delete what is stored.
  int _signingOut = 0;

  /// The user [startSession] dropped for a sign-in to another account that is
  /// still storing its token, who comes back when it fails.
  Authenticatable? _droppedUser;

  /// Whether the held user was signed in before the token a restore read from
  /// the vault, or is about to (another browser tab signed in there). The
  /// token's account is unknown until a user is set, so [replaceUser] cannot
  /// tell whether [_user] is it.
  ///
  /// Stays set once [restore] has dropped that user, and is set when
  /// [clearTokens] ends the sign-in that had: no listener has heard yet that
  /// nobody is held, see [_announceDrop].
  bool _userPredatesToken = false;

  /// Whether a sign-in began to write or delete the stored access token and
  /// neither it nor another has settled what is stored since. Only then does
  /// one that fails put the earlier token back: until then the vault holds
  /// that one, or one another browser tab stored, which has to stay.
  bool _storedTokenUnsettled = false;

  /// Ties the cached user to the token it was cached under.
  late final TokenLineage _lineage = TokenLineage('${userCacheKey}_tokens');

  /// The id held when [storeToken] put its token in the session's place, until
  /// a user is cached. The call names no account, so the token is taken for a
  /// rotation until [cacheUser] shows that another account signed in.
  ({Object? id})? _storedOver;

  /// The user the last [replaceUser] put in place, see [_newestOf].
  Authenticatable? _replacement;

  /// User syncs numbered as they are sent, and the number of the newest one
  /// whose user was applied: an answer to an older question never replaces a
  /// newer one's.
  int _lastSyncSent = 0;
  int _lastSyncApplied = 0;

  /// How many of [stateNotifier]'s bumps a user sync made itself, so
  /// [_changesOutsideSync] counts the rest.
  int _syncBumps = 0;

  /// Moves when anything but a user sync changed the auth state. The boot
  /// sync landing must not make a [refreshUser] sent after it drop its own,
  /// newer answer.
  int get _changesOutsideSync => stateNotifier.value - _syncBumps;

  /// Auth state notifier.
  ///
  /// Bumped on every auth state change (setUser, logout, restore).
  /// Allows UI to reactively rebuild when auth state transitions.
  @override
  final ValueNotifier<int> stateNotifier = AuthStateNotifier();

  /// Release [stateNotifier]. `AuthManager` calls this on a guard it drops.
  @mustCallSuper
  void dispose() => stateNotifier.dispose();

  /// Vault keys.
  final String tokenKey;
  final String? refreshTokenKey;
  final String userCacheKey;

  /// API endpoint to fetch user data.
  final String? userEndpoint;

  /// API endpoint to refresh access token.
  final String? refreshEndpoint;

  /// Factory to create user from API response.
  final Authenticatable Function(Map<String, dynamic>)? userFactory;

  BaseGuard({
    this.tokenKey = 'auth_token',
    this.refreshTokenKey,
    this.userCacheKey = 'auth_user',
    this.userEndpoint,
    this.refreshEndpoint,
    this.userFactory,
  });

  // ---------------------------------------------------------------------------
  // User State
  // ---------------------------------------------------------------------------

  @override
  bool check() => _user != null;

  @override
  bool get guest => !check();

  @override
  T? user<T extends Model>() => _user as T?;

  @override
  dynamic id() => _user?.authIdentifier;

  @override
  @override
  void setUser(Authenticatable user) {
    _user = user;
    _droppedUser = null;
    _userPredatesToken = false;
    stateNotifier.value++;
  }

  /// Tell listeners that nobody is held, when the user was dropped in silence
  /// and no user is coming to be announced in their place. A running [logout]
  /// announces the end itself.
  void _announceDrop() {
    if (_signingOut > 0 || _user != null || !_userPredatesToken) return;

    _userPredatesToken = false;
    stateNotifier.value++;
  }

  /// Give up the user [startSession] dropped, whose session is gone. The caller
  /// has to [_announceDrop].
  void _abandonDroppedUser() {
    if (_droppedUser != null) _userPredatesToken = true;
    _droppedUser = null;
  }

  /// Whether [user] is the account held, by id. One without an id is nobody's.
  bool _isHeld(Authenticatable user) {
    final held = id();

    return held != null && '$held' == '${user.authIdentifier}';
  }

  // ---------------------------------------------------------------------------
  // Token Management
  // ---------------------------------------------------------------------------

  @override
  Future<bool> hasToken() async {
    final token = await Vault.get(tokenKey);
    return token != null && token.isNotEmpty;
  }

  @override
  Future<String?> getToken() => Vault.get(tokenKey);

  /// Cached token for sync access.
  String? get cachedToken => _cachedToken;

  /// The session [_sessionEpoch] names, for `AuthInterceptor` to tell a
  /// refreshed token of the session a request was refused under from another
  /// session's token. Only equality between two reads means anything.
  @internal
  int get sessionEpoch => _sessionEpoch;

  /// Store token (and optional refresh token).
  ///
  /// The in-memory token moves BEFORE the Vault writes, not after them. A
  /// boot sync still in the air judges a 401 by whether the token it was sent
  /// with is still the one held, and with the writes first a 401 about the
  /// old token landing between them read as a verdict on the current session:
  /// its logout deleted the token just written. A sign-in goes through
  /// [startSession] instead.
  ///
  /// Marks a new session, as [startSession] does: a token stored from outside
  /// is taken to be a sign-in, so a refresh or a boot sync in the air is
  /// discarded rather than written over it, and a stored refresh token is
  /// deleted unless [refreshToken] replaces it. A guard that rotates its own
  /// token through this pays that: its in-flight boot sync is discarded and
  /// the interceptor hands the refused request back instead of retrying it.
  /// [refreshToken]'s rotation path, which keeps the session, is the one that
  /// keeps both.
  ///
  /// The held user stays: this names no account, so it cannot tell whether the
  /// token is another one's. Until the caller's [setUser], requests carry the
  /// new token beside the old user, which [startSession] avoids. The cached
  /// user stays with it, until [cacheUser] is given one of another account.
  /// An app killed before that call therefore restores the earlier user beside
  /// the new token, until a sync answers. A sign-in goes through
  /// [startSession], which names the account.
  ///
  /// Moves [stateNotifier] only when a [restore] had already dropped the held
  /// user, whom it can no longer announce, and no [setUser] came during the
  /// writes.
  Future<void> storeToken(String token, [String? refreshToken]) async {
    final previous = _cachedToken;
    if (previous != null) _storedOver ??= (id: id());

    final epoch = ++_sessionEpoch;
    await _holdThenPersist(
      token,
      refreshToken,
      epoch: epoch,
      newSession: true,
      takesOver: previous,
    );

    if (_sessionEpoch == epoch) _announceDrop();
  }

  /// Open a session: mark it opened and move the in-memory token, persist
  /// [token] and its [refreshToken] (deleting the stored one of each that is
  /// not given), then set [user] and cache it, unless a newer sign-in or a
  /// sign-out began in the meantime.
  ///
  /// Everything an in-flight boot sync reads moves before the first await.
  /// The sync ignores its answer once [_sessionEpoch] has moved, so neither of
  /// the two windows a sign-in used to open is reachable: with the user set a
  /// few awaits after the token, a late 200 applied the PREVIOUS account
  /// against the NEW token (0.0.17), and with the Vault writes ahead of the
  /// in-memory token, a late 401 logged out and deleted the token the sign-in
  /// had just written (0.0.18). Use this from [login] rather than
  /// [storeToken] followed by [setUser].
  ///
  /// A held user of another account is dropped in the turn the token changes,
  /// so nobody reads that account beside this one's token: until [user] is
  /// set, [check] is false and [id] null. [stateNotifier] does not move for
  /// the drop, only once [user] is set. A listener told in between would take
  /// it for a sign-out: a router guard would leave the page, and what waits
  /// for the next session would be thrown away. A write that fails brings the
  /// earlier user back beside the earlier token and moves [stateNotifier]
  /// once, for whoever read nobody meanwhile. The same account signing in
  /// again keeps its user until [user] replaces it. [AuthLogout] is dispatched
  /// for neither: that session was replaced, not signed out.
  ///
  /// Dispatches [AuthLogin] last, and awaits its listeners (a throwing one is
  /// logged by the dispatcher, never rethrown here), so a listener doing slow
  /// work should not await it. It carries the user held then, which a
  /// [refreshUser] or a [setUser] for the same account may have replaced. Not
  /// dispatched when the session ended or was replaced while the user was
  /// being cached, nor when a logout that was already mid-[clearTokens] when
  /// this login began finishes and clears [_user] before this check runs. A
  /// sign-in that a second one overtakes before its user is cached dispatches
  /// none, even when the second one then fails.
  @protected
  Future<void> startSession(
    Authenticatable user, {
    String? token,
    String? refreshToken,
  }) async {
    final sameAccount = _isHeld(user);
    final previous = sameAccount && !_userPredatesToken ? _cachedToken : null;
    final held = _user;
    if (held != null && !sameAccount) {
      _droppedUser = held;
      _user = null;
    }
    _storedOver = null;

    final epoch = ++_sessionEpoch;

    await _holdThenPersist(
      token,
      refreshToken,
      epoch: epoch,
      newSession: true,
      takesOver: previous,
    );

    // A newer sign-in or a sign-out began during the writes, and the user is
    // theirs to set.
    if (_sessionEpoch != epoch) return;

    // A sign-out or a [clearTokens] already running when this began cleared
    // memory during the writes and won. Its deletes landed before them, so
    // nothing it did removes this sign-in's tokens from disk.
    if (_cachedToken != token) {
      if (_cachedToken == null && _signingIn == null) await _forgetTokens();

      return;
    }

    setUser(user);

    await cacheUser(_newestOf(user));

    // The cache write is an await, and a sign-out or another sign-in can begin
    // inside it. Neither should hear `AuthLogin` for this session after it has
    // ended, and a sign-out that cleared the cache before this write landed
    // would find the user back on disk. The same guard as the boot sync's.
    //
    // The epoch alone misses one case: a [logout] already inside its own
    // Vault deletes when this sign-in began. It bumped the epoch before this
    // login did, so this login's epoch is still the newest, but its
    // `_user = null` (see [logout]) can still land between `setUser` above
    // and this check, after the cached-user write yields. Comparing the
    // account catches that: a session this login no longer owns, even with a
    // matching epoch, no longer holds its user. A [replaceUser], a
    // [refreshUser] or a [setUser] of the same account in the meantime keeps
    // the session, so its user counts. One without an id is known by instance.
    final signedIn = _user;
    if (_sessionEpoch != epoch ||
        signedIn == null ||
        !(identical(signedIn, user) || _isHeld(user))) {
      if (cachedToken == null) await clearUserCache();

      // A sign-out that won took this sign-in's token out of memory, but its
      // writes landed after the sign-out's deletes. No session holds a token
      // and none is opening, so neither may be left on disk.
      if (cachedToken == null && _signingIn == null) await _forgetTokens();

      return;
    }

    await Event.dispatch(AuthLogin(signedIn));
  }

  /// Delete both stored tokens of a sign-in that a sign-out won over, whose
  /// writes landed after the sign-out's deletes.
  ///
  /// Runs only while no token is held and no sign-in is writing, so the
  /// session it ends belongs to nobody; [_sessionEpoch] still moves first,
  /// or a refresh that read the lost sign-in's refresh token in the meantime
  /// would find its session unchanged and write the refreshed pair back.
  ///
  /// The user that sign-in dropped has no session to come back to, which
  /// listeners hear once the deletes are done: one of them may sign in.
  Future<void> _forgetTokens() async {
    final epoch = ++_sessionEpoch;
    _storedTokenUnsettled = false;
    _abandonDroppedUser();

    try {
      await Vault.delete(tokenKey);
      if (refreshTokenKey != null) await Vault.delete(refreshTokenKey!);
    } finally {
      // Whoever moved the session since announces its user, or the drop.
      if (_sessionEpoch == epoch) _announceDrop();
    }
  }

  /// Move the in-memory token to [token], then persist it and [refreshToken]
  /// for the session [epoch] names.
  ///
  /// A sign-in ([newSession]) keeps nothing of the previous session: the
  /// stored refresh token is deleted first, then [token] is written (or the
  /// stored access token deleted when it is null), and [refreshToken] goes
  /// last, so no step can leave the new access token beside the previous
  /// account's refresh token. A refresh that answers no new refresh token
  /// keeps the stored one.
  ///
  /// A sign-in that a sign-out or a newer sign-in overtakes during its
  /// refresh-token delete stops there: its access-token write would land
  /// after theirs and put a token back on disk that they had removed.
  ///
  /// When a step throws ([MagicVaultException] on a locked keychain or a
  /// missing entitlement), the in-memory token goes back to what it was (for
  /// a sign-in, the token of the last session whose writes all landed), as
  /// long as the session has not changed since, and the failure propagates:
  /// a token whose session could not be stored must not ride on later
  /// requests. A sign-in also puts that token back as the stored access token
  /// (best effort, see [_restoreStoredToken]), when one had begun to write
  /// there, and then brings back the user [startSession] dropped; after a
  /// failure past the first step its stored refresh token is already gone.
  /// When a [clearTokens] emptied memory meanwhile there is no session to go
  /// back to: what the sign-in wrote as the stored access token is deleted, and
  /// [stateNotifier] says that nobody is held.
  ///
  /// While a sign-in's writes are outstanding, [_signingIn] names it, and a
  /// restore's token read stands down rather than commit the previous
  /// account's token it may read from among them.
  ///
  /// A refresh's failed refresh-token write does NOT move it back. By then
  /// the new access token is on disk, and the server has already rotated the
  /// old one away, so reverting would sign requests with a token nobody
  /// accepts while the Vault holds the one that works.
  ///
  /// The refresh token is written only while the session is still [epoch]: a
  /// session opened during the access-token write may have no refresh token
  /// of its own, and must not inherit this one.
  ///
  /// [takesOver] is the token a sign-in replaces without a change of account,
  /// so the user cached under it stays valid beside [token]. That is recorded
  /// just before [token] is written, while [_signingIn] keeps a restore from
  /// taking the older one.
  Future<void> _holdThenPersist(
    String? token,
    String? refreshToken, {
    required int epoch,
    bool newSession = false,
    String? takesOver,
  }) async {
    final previous = _cachedToken;
    _cachedToken = token;
    var revertible = true;
    var reverted = false;
    var abandoned = false;
    var beganToWrite = false;
    if (newSession) _signingIn = epoch;

    try {
      if (newSession && refreshTokenKey != null) {
        await Vault.delete(refreshTokenKey!);

        // A sign-out or a newer sign-in queued its own writes during the
        // delete; this one's access-token write would land after them.
        if (_sessionEpoch != epoch) return;
      }

      if (takesOver != null && token != null) {
        await _lineage.extend(takesOver, token);
        if (_sessionEpoch != epoch) return;
      }

      if (newSession) _storedTokenUnsettled = true;
      beganToWrite = true;
      if (token == null) {
        await Vault.delete(tokenKey);
      } else {
        await Vault.put(tokenKey, token);
      }

      revertible = newSession;

      // A refresh rotates the committed session, whoever began since: their
      // writes are queued after this one.
      if (!newSession) _committedToken = token;
      if (_sessionEpoch != epoch) return;

      if (refreshToken != null && refreshTokenKey != null) {
        await Vault.put(refreshTokenKey!, refreshToken);
      }

      // Committed only while memory still holds it: a sign-out that cleared
      // memory during these writes owns the session.
      if (_sessionEpoch == epoch && _cachedToken == token) {
        _committedToken = token;
        _storedTokenUnsettled = false;

        // The session the dropped user would come back to is gone.
        if (newSession) _droppedUser = null;
      }
    } catch (error, stack) {
      if (revertible && _sessionEpoch == epoch && _cachedToken == token) {
        // A sign-in falls back to the last committed session, never to a
        // token another sign-in in flight held, on disk as in memory.
        final fallback = newSession ? _committedToken : previous;
        _cachedToken = fallback;
        if (newSession && _storedTokenUnsettled) {
          await _restoreStoredToken(fallback);
        }
        reverted = _sessionEpoch == epoch;
      } else if (newSession && _sessionEpoch == epoch && _cachedToken == null) {
        _abandonDroppedUser();

        // Written after the deletes of the [clearTokens] that emptied memory.
        if (beganToWrite) await _restoreStoredToken(null);
        abandoned = _sessionEpoch == epoch;
      }

      Error.throwWithStackTrace(error, stack);
    } finally {
      if (_signingIn == epoch) _signingIn = null;

      // Last, so a listener finds a session it can use. Not through [setUser],
      // which would clear [_userPredatesToken]: the token that came back is no
      // better known than before.
      final dropped = _droppedUser;
      if (reverted && dropped != null) {
        _user = dropped;
        _droppedUser = null;
        stateNotifier.value++;
      } else if (reverted || abandoned) {
        // The restore this sign-in stopped may have dropped the user already.
        _announceDrop();
      }
    }
  }

  /// Put [token] back as the stored access token after a failed sign-in, so
  /// the Vault pairs no account's cached user with another account's token.
  /// A failure here is logged, not thrown: the sign-in's own error is the one
  /// the caller has to see.
  Future<void> _restoreStoredToken(String? token) async {
    final epoch = _sessionEpoch;

    try {
      if (token == null) {
        await Vault.delete(tokenKey);
      } else {
        await Vault.put(tokenKey, token);
      }

      // A sign-in that began meanwhile may have written there again.
      if (_sessionEpoch == epoch) _storedTokenUnsettled = false;
    } catch (e) {
      Log.warning('Auth: could not restore the stored token: $e');
    }
  }

  /// Get refresh token.
  Future<String?> getRefreshToken() async {
    if (refreshTokenKey == null) return null;
    return Vault.get(refreshTokenKey!);
  }

  /// Load token into cache.
  ///
  /// A token other than the one held is another session (another account's,
  /// or none), so [_sessionEpoch] moves with it. The same token is the same
  /// session: `Auth.restore()` after a profile save must not discard a
  /// refresh in the air that the server has already rotated to.
  ///
  /// When the session changed (a sign-in, a sign-out) or the in-memory token
  /// moved (a refresh) while the read was in the air, memory is newer than
  /// what the read saw, so nothing changes: putting the read back would undo
  /// a refresh the server already rotated.
  ///
  /// The held user stays, whoever the token belongs to: this reads no user to
  /// put in their place. [restore] does, and drops them. When one had and this
  /// finds yet another token, [stateNotifier] moves to say that nobody is held.
  Future<void> loadTokenToCache() async {
    await _loadTokenToCache();
  }

  /// [loadTokenToCache], answering false when the session changed while the
  /// read was in the air, so [restore] stops rather than apply what it reads
  /// next to a session that is no longer the one it began under.
  ///
  /// With [dropsUser], a held user the token is not known to belong to goes in
  /// the turn the token changes, so no request pairs the two. As in
  /// [startSession], [stateNotifier] does not move for it: the caller has to
  /// set a user or [_announceDrop]. A token another tab rotated within the
  /// session keeps its user.
  Future<bool> _loadTokenToCache({bool dropsUser = false}) async {
    final held = _cachedToken;
    final epoch = _sessionEpoch;
    final token = await Vault.get(tokenKey);
    final rotated =
        held != null &&
        token != null &&
        token != held &&
        await _lineage.joins(held, token);

    if (_sessionEpoch != epoch || _signingIn != null) return false;

    final moves = _cachedToken == held && token != held;
    if (moves) {
      _sessionEpoch++;
      if (!rotated) _userPredatesToken = _userPredatesToken || check();
    }
    if (_cachedToken == held) {
      _cachedToken = token;
      _committedToken = token;
      _storedTokenUnsettled = false;
    }

    // The restore that dropped the user stops at the move.
    if (moves && !dropsUser) _announceDrop();

    if (dropsUser && _cachedToken != null && _userPredatesToken) _user = null;

    return true;
  }

  /// Clear all tokens, and last the record of which were of one session.
  ///
  /// Every delete is attempted even when an earlier one fails, and the first
  /// failure is rethrown once all have been tried. A vault delete throws
  /// [MagicVaultException] on a platform error (a locked keychain, a lost
  /// entitlement), and stopping at the first would leave the refresh token
  /// behind, which is a live session on the next launch.
  ///
  /// Ends the session, so [_sessionEpoch] moves before the first await, and a
  /// refresh in the air does not put its token back. The held user stays. When
  /// a sign-in to another account had dropped them, nobody is coming any more,
  /// and [stateNotifier] moves once at the end.
  Future<void> clearTokens() async {
    _sessionEpoch++;
    _abandonDroppedUser();

    Object? failure;
    StackTrace? failureStack;

    try {
      await Vault.delete(tokenKey);
      _storedTokenUnsettled = false;
    } catch (e, stack) {
      failure = e;
      failureStack = stack;
    }
    _cachedToken = null;
    _committedToken = null;

    if (refreshTokenKey != null) {
      try {
        await Vault.delete(refreshTokenKey!);
      } catch (e, stack) {
        failure ??= e;
        failureStack ??= stack;
      }
    }

    try {
      await _lineage.forget();
    } catch (e, stack) {
      failure ??= e;
      failureStack ??= stack;
    }

    _announceDrop();

    if (failure != null) Error.throwWithStackTrace(failure, failureStack!);
  }

  // ---------------------------------------------------------------------------
  // User Caching
  // ---------------------------------------------------------------------------

  /// Cache user data to Vault, stamped with the session of the token held.
  ///
  /// The stamp is a hash of the token and goes in the same write as the user.
  /// Another browser tab may have signed in without this one knowing, and
  /// [loadCachedUser] ignores a copy whose session is not the stored token's.
  /// A guard that holds no token writes no stamp, and its copy is always read.
  ///
  /// A failure is logged, not thrown. The copy cached before stays when it is
  /// of the same user, and is removed otherwise.
  Future<void> cacheUser(Authenticatable user) async {
    // Issued with the write below, before any await: what a sign-out or a
    // sign-in stores or deletes during the write has to come last.
    final forgetting = _forgetReplacedAccount(user);

    try {
      final token = _cachedToken;
      final data = Model.encodable(user, user.toMap());
      await Vault.put(
        userCacheKey,
        jsonEncode({
          ...data,
          if (token != null) TokenLineage.stampKey: _lineage.stampFor(token),
        }),
      );
    } catch (e) {
      Log.warning('Auth: Failed to cache user: $e');
      await _dropOtherCachedUser(user);
    }

    await forgetting;
  }

  /// Part the token [storeToken] stored from the one before it when [user] is
  /// not the account held then: it was a sign-in, not a rotation.
  Future<void> _forgetReplacedAccount(Authenticatable user) async {
    final storedOver = _storedOver;
    if (storedOver == null) return;

    _storedOver = null;
    final replaced = storedOver.id;
    if (replaced != null && '$replaced' == '${user.authIdentifier}') return;

    try {
      await _lineage.forget();
    } catch (e) {
      Log.warning('Auth: Failed to remove the record of older tokens: $e');
    }
  }

  /// Remove the copy a failed [cacheUser] left, unless it is of [user]. A
  /// failure here is logged as well: the session itself is stored and stays.
  Future<void> _dropOtherCachedUser(Authenticatable user) async {
    try {
      if (await _isCached(user)) return;

      await clearUserCache();
    } catch (e) {
      Log.warning('Auth: Failed to remove the older cached user: $e');
    }
  }

  /// Whether the cached copy carries the id of [user]. One that cannot be read
  /// does not.
  Future<bool> _isCached(Authenticatable user) async {
    try {
      final id = user.authIdentifier;
      final cached = jsonDecode(await Vault.get(userCacheKey) ?? 'null');

      return id != null &&
          cached is Map &&
          '${cached[user.authIdentifierName]}' == '$id';
    } catch (e) {
      // The type only: a FormatException quotes the user data it stopped at.
      Log.warning('Auth: Older cached user unreadable (${e.runtimeType})');

      return false;
    }
  }

  /// Load user from cache.
  ///
  /// Null as well when the copy was cached under a token of another session
  /// than the one held, or than the stored one while none is held. A copy
  /// without a stamp, which an earlier version wrote, is taken as it is; the
  /// next copy is still stamped with the session the vault records.
  Future<Authenticatable?> loadCachedUser() async {
    if (userFactory == null) return null;

    final held = _cachedToken;

    try {
      final cached = await Vault.get(userCacheKey);
      if (cached == null || cached.isEmpty) return null;

      final data = jsonDecode(cached) as Map<String, dynamic>;
      final stamp = data.remove(TokenLineage.stampKey) as List<dynamic>?;
      final token = held ?? await Vault.get(tokenKey);
      if (token != null &&
          !await _lineage.covers([...?stamp], token) &&
          stamp != null) {
        Log.debug('Auth: Cached user is of another session; ignoring it');

        return null;
      }

      return userFactory!(data);
    } catch (e) {
      Log.warning('Auth: Failed to load cached user: $e');
      return null;
    }
  }

  /// Clear cached user.
  Future<void> clearUserCache() async {
    await Vault.delete(userCacheKey);
  }

  // ---------------------------------------------------------------------------
  // Token Refresh
  // ---------------------------------------------------------------------------

  /// Trade the stored refresh token for a new access token.
  ///
  /// The answer belongs to the session the request was sent for. When a
  /// sign-in, a sign-out or a restore of another token moved [_sessionEpoch]
  /// while the request was in the air, the new token is discarded and this
  /// returns false: storing it would hand the session now held the previous
  /// account's token. The same holds for a change during the access-token
  /// write, which also skips the refresh-token write.
  ///
  /// Nor does a refresh run, or store its answer, for a session another
  /// browser tab replaced in the vault. It returns false and the guard goes on
  /// as the stored session, restored in the background, so the caller must not
  /// sign out for it. A token that tab rotated within the session is no such
  /// change: the new one takes over from it, and the cached user stays valid.
  ///
  /// Callers of one session share the request in the air and its answer, the
  /// interceptor and a user sync included. A call from inside a running
  /// refresh, as an interceptor may make on the 401 of its request, answers
  /// false. An override that does not call this one is shared through
  /// `Auth.refreshToken()`, the interceptor and a user sync only: a call on the
  /// guard itself runs it again.
  ///
  /// With no refresh token stored it answers false, and the guard holds the
  /// token stored for the session, which another tab may have replaced.
  ///
  /// Of two tabs that send the same refresh token, a server that takes it once
  /// refuses the later one. That one answers true as well, with the token the
  /// other stored since it began: see [_rotatedMeanwhile]. One that failed with
  /// nothing newer stored answers false, in a browser after [_rotationWait]. A
  /// token stored before it began is then held all the same, as nobody has
  /// refused it yet.
  ///
  /// False does not say that the server refused: nobody may have answered, and
  /// then the interceptor and a user sync keep the session. An override that
  /// calls this one passes the reason on to them. The false of any other
  /// override reads as a refusal, so one that got no answer has to throw, which
  /// also reaches a direct caller.
  @override
  Future<bool> refreshToken() async {
    if (_tokenRefreshes.values.any(_isInside)) return false;

    // Undecided as well when it throws: an override may catch that and answer
    // false.
    var outcome = TokenRefreshOutcome.undecided;
    try {
      outcome = await _shareRefresh(_tokenRefreshes, (_) => _refresh());
    } finally {
      for (final refresh in _requestRefreshes.values.where(_isInside)) {
        refresh.inner = outcome;
      }
    }

    return outcome == TokenRefreshOutcome.refreshed;
  }

  Future<TokenRefreshOutcome> _refresh() async {
    if (refreshEndpoint == null || refreshTokenKey == null) {
      return TokenRefreshOutcome.refused;
    }

    // The epoch moved when the sign-out began, so nothing below would see it.
    if (_signingOut > 0) return TokenRefreshOutcome.refused;

    final epoch = _sessionEpoch;

    // Read before the refresh token: another tab may have rotated the token
    // long ago, and only what it stores from here on answers a refusal.
    final began = await _storedInSession(epoch);
    if (began == null) return TokenRefreshOutcome.refused;

    final refreshTokenValue = await getRefreshToken();

    // Read again after it: a sign-in writes its own last, so a token of the
    // held session here proves the refresh token is of it as well.
    final held = _cachedToken;
    final stored = await _storedInSession(epoch);
    if (stored == null) return TokenRefreshOutcome.refused;

    if (refreshTokenValue == null) {
      Log.warning('Auth: No refresh token available');
      _takeOver(stored.token, from: held);

      return TokenRefreshOutcome.refused;
    }

    try {
      final response = await Http.post(
        refreshEndpoint!,
        data: {'refresh_token': refreshTokenValue},
      );

      if (!response.successful) {
        return await _rotatedMeanwhile(
          epoch,
          began: began.token,
          sent: refreshTokenValue,
          failure: TokenRefreshOutcome.ofFailure(response.statusCode),
        );
      }

      // Again, for a tab that signed in while the request was in the air.
      final current = await _storedInSession(epoch);
      if (current == null) {
        Log.debug('Auth: refresh answered for an ended session; discarded');

        return TokenRefreshOutcome.refused;
      }

      // Extract new tokens from response
      final data = response.data;
      final newToken =
          data?['token'] ??
          data?['access_token'] ??
          data?['data']?['token'] ??
          data?['data']?['access_token'];
      final newRefreshToken =
          data?['refresh_token'] ?? data?['data']?['refresh_token'];

      // A server that refuses says so with a 4xx. This may not even be ours: a
      // Wi-Fi sign-in page answers any request with a 200.
      if (newToken is! String) {
        Log.warning('Auth: Token refresh answered without a token');

        return TokenRefreshOutcome.undecided;
      }

      // Before the token moves in memory: a restore that read the vault in
      // between would take the older token there for another session.
      final stored = current.token;
      if (stored != null) {
        await _lineage.extend(stored, newToken);
        if (_sessionEpoch != epoch) return TokenRefreshOutcome.refused;
      }

      await _holdThenPersist(
        newToken,
        newRefreshToken as String?,
        epoch: epoch,
      );
      if (_sessionEpoch != epoch) return TokenRefreshOutcome.refused;

      Log.info('Auth: Token refreshed');

      return TokenRefreshOutcome.refreshed;
    } catch (e) {
      // No answer, or one this device could not store.
      Log.error('Auth: Token refresh error: $e');

      return TokenRefreshOutcome.undecided;
    }
  }

  /// How long a refused refresh waits for another tab to store its answer.
  /// The two were sent together, so their answers arrive close together too.
  static const Duration _rotationWait = Duration(seconds: 1);

  /// Replaces whether another guard may write the same vault: the tab beside
  /// this one, in a browser. `null` asks the platform.
  @visibleForTesting
  static bool? debugVaultIsShared;

  /// Whether another tab rotated the session [epoch] names while a refresh that
  /// found the token [began] stored and [sent] its refresh token ended in
  /// [failure], which stays the outcome when none did. The token stored for the
  /// session is the one held afterwards, either way.
  ///
  /// The server spends the refresh token before the other answer is stored, so
  /// a vault that still holds the refused one is read once more after
  /// [_rotationWait], where another tab can be. Not after a failure that
  /// decides nothing: the session stays, and the next refresh reads the vault
  /// again. A session another tab stored in the meantime is no rotation, nor is
  /// a sign-out there: see [_storedInSession].
  Future<TokenRefreshOutcome> _rotatedMeanwhile(
    int epoch, {
    required String? began,
    required String sent,
    required TokenRefreshOutcome failure,
  }) async {
    final waits = [
      Duration.zero,
      if (failure == TokenRefreshOutcome.refused &&
          (debugVaultIsShared ?? kIsWeb))
        _rotationWait,
    ];
    for (final wait in waits) {
      if (wait > Duration.zero) await Future<void>.delayed(wait);

      // Read first, as in [refreshToken]: the token read after it tells whose
      // it is. None is stored while another tab signs in or out.
      final refreshToken = await getRefreshToken();
      final before = _cachedToken;
      final stored = await _storedInSession(epoch);
      if (stored == null) return TokenRefreshOutcome.refused;

      _takeOver(stored.token, from: before);
      if (before == null) break;

      final spent = refreshToken == null || refreshToken == sent;
      if (stored.token == began && spent) continue;

      Log.info('Auth: Token refreshed by another request');

      return TokenRefreshOutcome.refreshed;
    }

    Log.warning('Auth: Token refresh failed (${failure.name})');

    return failure;
  }

  /// Hold [stored], the token of this session that [_storedInSession] read
  /// while the guard held [from], unless this tab moved its own during the
  /// read. Without one the guard cannot tell whose the stored is.
  void _takeOver(String? stored, {required String? from}) {
    if (from == null || _cachedToken != from) return;

    _cachedToken = stored;
    _committedToken = stored;
  }

  /// The stored token while it is of the session [epoch] names, or null when
  /// that session is over. Holds a null token when none is stored nor held.
  ///
  /// A session another tab stored in its place ends the one held here:
  /// [_sessionEpoch] moves, so what is in the air for it is discarded, and the
  /// stored one is restored. No token stored is a sign-out in another tab, and
  /// is left to the caller.
  Future<({String? token})?> _storedInSession(int epoch) async {
    final held = _cachedToken;
    final stored = await Vault.get(tokenKey);
    if (_sessionEpoch != epoch) return null;
    if (held == null || stored == held) return (token: stored);

    // This tab's own sign-in has not written its token yet.
    if (stored == null || _signingIn != null) return null;

    final rotated = await _lineage.joins(held, stored);
    if (_sessionEpoch != epoch) return null;
    if (rotated) return (token: stored);

    Log.debug('Auth: another session is stored; restoring it');
    final restoring = ++_sessionEpoch;
    _userPredatesToken = _userPredatesToken || check();

    // Not awaited: the refresh this runs in has its answer. A vault that fails
    // it leaves the held pair, and the next refresh retries. A restore this one
    // overtook may have dropped the user already.
    unawaited(
      _outsideRefresh(restore).catchError((Object e) {
        Log.error('Auth: Could not restore the stored session: $e');
        if (_sessionEpoch == restoring) _announceDrop();
      }),
    );

    return null;
  }

  /// Run [refreshToken] for `Auth.refreshToken()`, through [refreshOutcome].
  /// Answers false inside any running refresh: the one it would share may wait
  /// for that one.
  @internal
  Future<bool> refreshForRequest() async =>
      !isInsideRefresh &&
      await refreshOutcome() == TokenRefreshOutcome.refreshed;

  /// Run [refreshToken] for the interceptor, which refreshes for one refused
  /// request at a time and hands every other 401 back, and say how it ended. A
  /// user sync among those waits for this one before it reads its refusal as
  /// the server's verdict, when both are of one session, and runs its own
  /// through this otherwise.
  ///
  /// Its callers share the refresh of a guard that overrides [refreshToken]
  /// too, which [refreshToken] itself then cannot promise. Not to be called
  /// inside a running refresh, see [isInsideRefresh].
  @internal
  Future<TokenRefreshOutcome> refreshOutcome() =>
      _shareRefresh(_requestRefreshes, (running) async {
        if (await refreshToken()) return TokenRefreshOutcome.refreshed;

        return running.inner == TokenRefreshOutcome.undecided
            ? TokenRefreshOutcome.undecided
            : TokenRefreshOutcome.refused;
      });

  /// Whether the caller runs inside a running refresh. That one may be waiting
  /// for it, so it must neither wait for it, nor start another, nor sign out
  /// before it has its answer. Of any session: an override of [refreshToken]
  /// that calls [storeToken] opens the next one while it runs.
  @internal
  bool get isInsideRefresh => _runningRefreshes.any(_isInside);

  Iterable<_RunningRefresh> get _runningRefreshes => [
    ..._tokenRefreshes.values,
    ..._requestRefreshes.values,
  ];

  /// The refreshes in the air by the [_sessionEpoch] each began under. Two
  /// maps, because an override of [refreshToken] that [refreshForRequest] runs
  /// may call the one of this class, which must not answer with the very future
  /// that waits for it.
  final Map<int, _RunningRefresh> _tokenRefreshes = <int, _RunningRefresh>{};
  final Map<int, _RunningRefresh> _requestRefreshes = <int, _RunningRefresh>{};

  /// Moves when a refresh of the session held now ends undecided, or throws. A
  /// user sync in the air meanwhile learns from it that this session had its
  /// refresh, although the one that ran it handed the 401 back.
  int _undecidedRefreshes = 0;

  /// The refresh of this session in [running], or [refresh] when there is none.
  /// Not to be called inside one of [running], which waits for its caller.
  Future<TokenRefreshOutcome> _shareRefresh(
    Map<int, _RunningRefresh> running,
    Future<TokenRefreshOutcome> Function(_RunningRefresh running) refresh,
  ) {
    final epoch = _sessionEpoch;
    final shared = running[epoch];
    if (shared != null) return shared.answer;

    Future<TokenRefreshOutcome> run(_RunningRefresh self) async {
      var outcome = TokenRefreshOutcome.undecided;
      try {
        return outcome = await runZoned(
          () => refresh(self),
          zoneValues: {self: true},
        );
      } finally {
        running.remove(epoch);
        if (outcome == TokenRefreshOutcome.undecided &&
            _sessionEpoch == epoch) {
          _undecidedRefreshes++;
        }
      }
    }

    // Known before it runs: an override may ask for a refresh in its first turn.
    final started = running[epoch] = _RunningRefresh();

    return started.answer = run(started);
  }

  static bool _isInside(_RunningRefresh refresh) =>
      Zone.current[refresh] != null;

  /// Run [work] as no part of the refreshes the caller is inside: none of them
  /// waits for it, so a refusal it meets is its own to answer.
  Future<void> _outsideRefresh(Future<void> Function() work) => runZoned(
    work,
    zoneValues: {for (final refresh in _runningRefreshes) refresh: null},
  );

  // ---------------------------------------------------------------------------
  // Session
  // ---------------------------------------------------------------------------

  /// End the session.
  ///
  /// Every step is attempted, whatever the earlier ones did, and the first
  /// failure is rethrown at the end. Vault deletes throw on a platform error,
  /// and running these in sequence without that meant a locked keychain on the
  /// first delete left the cached user on disk, left the user in memory, and
  /// never bumped [stateNotifier], so the app went on rendering a signed-in
  /// session while the caller was told the logout had failed.
  ///
  /// The in-memory clear is last and unconditional on purpose: it is the part
  /// that cannot fail, so it is the part that must not be skipped. The throw
  /// still reaches the caller, because a logout that could not remove a
  /// credential is not a logout, and only the caller can decide what to say
  /// about it.
  ///
  /// [_sessionEpoch] moves first, before any await, so a boot sync answering
  /// while the deletes run is not applied to a session that is ending.
  ///
  /// [AuthLogout] means "the in-memory session ended", not "the credentials
  /// are gone": it follows the notifier bump even when a delete failed, so
  /// listeners never disagree with [stateNotifier], and it goes out before the
  /// rethrow. A listener releasing server-side state still has to gate on
  /// [hasToken]. It carries the user held when the logout began (Laravel's
  /// `SessionGuard::logout` takes it at entry the same way), which is null for
  /// a guest, and a guest logout still dispatches.
  @override
  Future<void> logout() async {
    _sessionEpoch++;
    _signingOut++;
    final previous = _user ?? _droppedUser;

    Object? failure;
    StackTrace? failureStack;

    try {
      await clearTokens();
    } catch (e, stack) {
      failure = e;
      failureStack = stack;
    }

    try {
      await clearUserCache();
    } catch (e, stack) {
      failure ??= e;
      failureStack ??= stack;
    }

    _user = null;
    _droppedUser = null;
    _replacement = null;
    _userPredatesToken = false;
    _storedOver = null;
    _signingOut--;
    stateNotifier.value++;

    await Event.dispatch(AuthLogout(previous));

    if (failure != null) Error.throwWithStackTrace(failure, failureStack!);
  }

  /// Load the stored token and the user cached for it, then sync that user
  /// from [userEndpoint].
  ///
  /// When the token is of another session than the held one (another browser
  /// tab signed in), the held user is dropped in the turn the token changes:
  /// until the cached user is read, [check] is false and [id] null.
  /// [stateNotifier] moves once, with that user, or with nobody when none can
  /// be read. A token another tab refreshed keeps the held user.
  ///
  /// Throws when the vault fails the token or the record of the session's
  /// tokens, with the held user and token as they were. What an override of
  /// [loadCachedUser] throws is passed on, once listeners know that the user
  /// was dropped.
  @override
  Future<void> restore() async {
    Log.debug(
      'Auth: Restoring session (tokenKey=$tokenKey, hasFactory=${userFactory != null})',
    );
    // A sign-in or a sign-out that begins during either read owns the
    // session from then on, and what the reads saw belongs to the one before
    // it, so the restore stops there. The token read's own move of the epoch
    // (it loaded another token) is the session this restore continues under.
    // A refresh moves the token without changing the session, so a token
    // read that yielded to one still restores.
    if (!await _loadTokenToCache(dropsUser: true)) return;

    if (cachedToken == null) {
      Log.debug('Auth: No token found in storage');
      _announceDrop();

      return;
    }

    Log.debug('Auth: Token loaded from storage');
    _unheardRestore = _sessionEpoch;

    // 1. Load from cache first (instant)
    final epoch = _sessionEpoch;
    final changes = stateNotifier.value;
    final Authenticatable? cachedUser;
    try {
      cachedUser = await loadCachedUser();
    } catch (_) {
      if (_sessionEpoch == epoch) _announceDrop();

      rethrow;
    }
    if (_sessionEpoch != epoch) return;

    // A [replaceUser] during the read is newer than the copy it read.
    final replacement = _replacement;
    final replaced =
        stateNotifier.value != changes &&
        replacement != null &&
        identical(_user, replacement);

    if (replaced) {
      Log.debug('Auth: User replaced during the cache read; keeping it');
    } else if (cachedUser != null) {
      setUser(cachedUser);
      Log.debug('Auth: Cached user restored');
    } else {
      Log.debug('Auth: No cached user found');

      _announceDrop();
    }

    // 2. Sync from API (fresh data).
    //
    // Awaited only when the cache had nothing to show. `AuthServiceProvider`
    // awaits `restore()`, which holds `Magic.init()`, which holds `runApp`, so
    // anything awaited here is time the user spends looking at a blank window.
    // Against a backend that accepts the connection and then says nothing (a
    // captive portal, a dead mobile link) that is the whole client timeout: on
    // an app configured for 120s it measured as roughly two minutes of white
    // screen on a cold start, with the console stopping dead on the line above.
    //
    // With a cached user already set the screen can render now and correct
    // itself when the sync lands, which is what this class has documented as
    // its cache strategy from the start ("2. Sync from API in background").
    // Without one there is nothing to render and no honest way to route, so the
    // API is the only answer and waiting for it is the point.
    if (cachedUser != null) {
      unawaited(_syncUserFromApi());

      return;
    }

    await _syncUserFromApi();
  }

  /// Read the signed-in user again from [userEndpoint], through the sync
  /// [restore] uses, and hold the answer.
  ///
  /// Answers the new user, having cached it, bumped [stateNotifier] once and
  /// awaited the listeners of [AuthRestored]. Answers null when nothing was
  /// applied:
  ///
  /// - Nobody is signed in or a sign-in is still storing its token (no request
  ///   is sent), or the guard has no [userEndpoint] or [userFactory].
  /// - The backend could not be reached, failed, or answered without a user.
  ///   The held user stays, with no notification.
  /// - A sign-in, a sign-out, a [setUser] or a newer refresh landed before
  ///   this answered. Theirs is the state that stays.
  /// - The backend refused the current token with a 401 or a 403. That is its
  ///   verdict on the session, so the guard signs out, as [restore] does. A
  ///   refusal of a token that was refreshed meanwhile, or is being refreshed
  ///   for another request, is asked once more under the current one. When
  ///   nobody answered that refresh the user stays: the session was not judged.
  /// - It was called from inside a running refresh, by an override of
  ///   [refreshToken] or an interceptor of its request, and the token was
  ///   refused. The session stays: that refresh and its caller decide.
  @override
  Future<T?> refreshUser<T extends Model>() async {
    // The token of a sign-in still being stored goes back if a write fails,
    // and its user must not be left behind under the previous one.
    if (cachedToken == null || _signingIn != null) return null;

    return await _syncUserFromApi(requested: true) as T?;
  }

  /// Put [user], the account a write answered, in place of the signed-in user
  /// and cache it as [cacheUser] does.
  ///
  /// Answers false and changes nothing when:
  ///
  /// - Nobody is signed in, or another account is. Ids are compared as
  ///   strings, and a user without an id is nobody's account.
  /// - A sign-in is still storing its token, or a sign-out is still deleting
  ///   what is stored. The session [user] belongs to is ending.
  /// - A [restore] or a [refreshToken] found another token stored than the one
  ///   [user] was signed in with, and no user has been set for it yet: the
  ///   token may be another account's. A restore that could not reach the
  ///   server leaves it so until a later [restore], [refreshUser] or sign-in
  ///   sets one.
  ///
  /// Answers true when the session and the account were still the same once
  /// the cache write finished, whether or not the write succeeded: a failed one
  /// is logged, and the older copy of the same account stays for the next
  /// start. A sign-in, a sign-out or a [setUser] of another account during the
  /// write makes it false, although listeners have seen [user] by then. The
  /// vault finishes its operations in the order
  /// they were issued, so what the other one stores or deletes comes last and
  /// nothing of [user] is left in its session.
  ///
  /// Of two calls close together the last one stays, in memory and in the
  /// cache, and both answer true. That is the last call, not the last write:
  /// when another change may have landed since the write was sent, call
  /// [refreshUser] instead. A [refreshUser] or a [restore]'s sync that
  /// was sent before this call is dropped when it answers, because it may have
  /// read the user as it was before the write; one sent later is applied.
  ///
  /// [stateNotifier] moves once, with [user] already held. [AuthRestored] is
  /// not dispatched: it says that a sync confirmed the session, and a listener
  /// may remount the app on it while the page that made the write is still
  /// open. When this drops the sync of a [restore], the next [refreshUser] or
  /// [restore] dispatches the event that sync would have.
  @override
  Future<bool> replaceUser(Authenticatable user) async {
    if (!_isHeld(user)) return false;
    if (_signingIn != null || _signingOut > 0 || _userPredatesToken) {
      return false;
    }

    final epoch = _sessionEpoch;

    // Named first: a listener [setUser] notifies may replace the user again,
    // and the cache write below then has to store that one.
    _replacement = user;
    setUser(user);
    await cacheUser(_newestOf(user));

    return _sessionEpoch == epoch && _isHeld(user);
  }

  /// [user], or the one a [replaceUser] has put in its place since.
  ///
  /// A listener can call [replaceUser] from inside [setUser], before whoever
  /// set the user has cached it. Caching [user] then would put the older one
  /// back on disk.
  Authenticatable _newestOf(Authenticatable user) {
    final replacement = _replacement;

    return replacement != null && identical(_user, replacement)
        ? replacement
        : user;
  }

  /// The [_sessionEpoch] of a [restore] no [AuthRestored] has followed yet.
  int? _unheardRestore;

  /// Sync user data from API, answering the user it applied, or null.
  ///
  /// [restore] fires this unawaited when the cache had a user, so the session
  /// can change while it is in the air, and two kinds of change need two
  /// different answers.
  ///
  /// A sign-in or a sign-out makes the answer about a session that no longer
  /// exists, so nothing of it is applied. Either is seen from its first line,
  /// through [_sessionEpoch], and a [setUser] from anywhere else through
  /// [_changesOutsideSync]. A 401 used to run [logout], whose [clearTokens]
  /// deleted the token the sign-in had just stored, and a 200 used to put the
  /// previous account back in memory and on disk.
  ///
  /// Another sync is no such change: the one sent last wins, whichever order
  /// the answers arrive in.
  ///
  /// A token rotation (a refresh, which bumps nothing) keeps the account, so
  /// a 200 is still applied: the interceptor's own refresh-and-retry of this
  /// very request lands here as a 200 under a new token, and on a cold start
  /// with no cached user that 200 is the only thing that can sign the user
  /// in. A 401 or 403 under a rotated token is about the token it replaced,
  /// so it ends nothing by itself: the sync is re-checked once under the
  /// current token ([afterRotation]), and that answer decides. Keeping the
  /// session on the first refusal alone left a viewer holding a token the
  /// server had just refused, when the interceptor's own refresh-and-retry of
  /// this request was the thing refused.
  ///
  /// The interceptor hands a 401 back without a refresh while it runs one for
  /// an earlier session, or still retries a request of it. This session's
  /// refresh token has not been tried then, so the sync runs one refresh of its
  /// own before the 401 counts. A refresh the interceptor did run has moved the
  /// token, signed out and moved [_sessionEpoch], or moved
  /// [_undecidedRefreshes].
  ///
  /// A 401 beside a refresh that nobody answered ends nothing: the token may
  /// only have expired. That holds for the re-check too, which passes on the
  /// count this sync began with ([undecidedBefore]). A 403 is about the account
  /// and no refresh cures it, so it ends the session, unless the sync waited
  /// for a refresh that then decided nothing.
  ///
  /// An applied 200 dispatches [AuthRestored] with `changed` false when the
  /// answer serializes the same as the user held before it, so a listener
  /// that remounts or refetches on it can skip a sync that only confirmed the
  /// cache. Its `refreshed` is true for a sync [refreshUser] [requested],
  /// except when it is the first to be heard after a [restore].
  Future<Authenticatable?> _syncUserFromApi({
    bool afterRotation = false,
    bool requested = false,
    int? undecidedBefore,
  }) async {
    if (userEndpoint == null || userFactory == null) {
      Log.debug(
        'Auth: Skipping API sync '
        '(endpoint=${userEndpoint ?? 'null'}, hasFactory=${userFactory != null})',
      );
      return null;
    }

    final sentToken = cachedToken;
    final sentChanges = _changesOutsideSync;
    final sentEpoch = _sessionEpoch;
    final sentUndecided = undecidedBefore ?? _undecidedRefreshes;
    final sync = ++_lastSyncSent;

    try {
      final response = await Http.get(userEndpoint!);

      if (_sessionEpoch != sentEpoch ||
          _changesOutsideSync != sentChanges ||
          _lastSyncApplied > sync) {
        Log.debug(
          'Auth: user sync answered for a session that has since changed; '
          'ignoring it',
        );

        return null;
      }

      if (!response.successful) {
        // Only the server may end a session. A transport failure (a timeout, a
        // DNS miss, a dead mobile link) reaches here as statusCode 0, because
        // `DioNetworkDriver._handleError` has no response to report: that is
        // "nobody answered", not "your token is bad". Logging out on it threw
        // away a valid session because the phone went through a tunnel, and
        // said "Token invalid" about a server that never spoke.
        if (response.statusCode == 401 || response.statusCode == 403) {
          // A refresh another caller started decides about this same token.
          // One that this sync runs inside of may be waiting for its answer.
          final inside = isInsideRefresh;
          final running = inside
              ? null
              : _requestRefreshes[sentEpoch] ?? _tokenRefreshes[sentEpoch];
          TokenRefreshOutcome? answer;
          if (running != null) {
            answer = await running.answer;
          } else if (!inside &&
              response.unauthorized &&
              !afterRotation &&
              cachedToken == sentToken &&
              _undecidedRefreshes == sentUndecided) {
            answer = await refreshOutcome();
          }
          if (_sessionEpoch != sentEpoch) return null;

          if (cachedToken != sentToken && !afterRotation) {
            Log.debug(
              'Auth: user sync refused a token the guard has since replaced; '
              're-checking under the current one',
            );

            return await _syncUserFromApi(
              afterRotation: true,
              requested: requested,
              undecidedBefore: sentUndecided,
            );
          }

          if (inside) {
            Log.debug(
              'Auth: user sync refused inside a refresh, which decides',
            );

            return null;
          }

          if (answer != TokenRefreshOutcome.refused &&
              _undecidedRefreshes != sentUndecided &&
              (response.unauthorized || running != null)) {
            Log.warning(
              'Auth: user sync refused, but nobody answered the refresh; '
              'keeping the cached session',
            );

            return null;
          }

          Log.warning('Auth: Token rejected by the server, logging out');
          await logout();

          return null;
        }

        Log.warning(
          'Auth: user sync failed (status ${response.statusCode}); '
          'keeping the cached session',
        );

        return null;
      }

      final userData = extractUserData(response.data);
      if (userData == null) return null;

      final user = userFactory!(userData);

      // Read before [setUser] replaces the held user. The session checks
      // above passed, so [_user] is still this session's.
      final held = _user?.toMap();

      // Counted first: a listener [setUser] notifies may start a sync of its
      // own, which has to read this bump as a sync's.
      _lastSyncApplied = sync;
      _syncBumps++;
      setUser(user);
      await cacheUser(_newestOf(user));

      // The cache write is an await, and a sign-in or sign-out can begin
      // inside it. Neither should hear `AuthRestored` for the session this
      // answer was about, and a sign-out that cleared the cache before this
      // write landed would find the user back on disk. A sign-out that was
      // already deleting its tokens when this sync was sent has moved the
      // epoch before that, and shows only as the user being gone.
      if (_sessionEpoch != sentEpoch || guest) {
        if (cachedToken == null) await clearUserCache();

        return null;
      }

      Log.info('Auth: User synced from API');

      final refreshed = requested && _unheardRestore != _sessionEpoch;
      _unheardRestore = null;
      final newest = _newestOf(user);
      final changed = held == null || !sameValue(held, newest.toMap());
      await Event.dispatch(
        AuthRestored(newest, changed: changed, refreshed: refreshed),
      );

      // A listener of either notification may have set another user since.
      return identical(_user, user) ? user : null;
    } catch (e) {
      // Keep cached user if sync fails
      Log.error('Auth: Sync failed: $e');

      return null;
    }
  }

  // ---------------------------------------------------------------------------
  // Helpers
  // ---------------------------------------------------------------------------

  /// Extract user data from API response.
  ///
  /// Supports common Laravel response formats:
  /// - `{ "data": { "user": {...} } }`
  /// - `{ "data": {...} }`
  /// - `{ "user": {...} }`
  /// - `{ "id": ... }` (root level)
  Map<String, dynamic>? extractUserData(Map<String, dynamic>? data) {
    if (data == null) return null;

    // Try: data.user
    if (data['data'] is Map && data['data']['user'] is Map) {
      return data['data']['user'] as Map<String, dynamic>;
    }
    // Try: data (with id)
    if (data['data'] is Map && data['data']['id'] != null) {
      return data['data'] as Map<String, dynamic>;
    }
    // Try: user
    if (data['user'] is Map) {
      return data['user'] as Map<String, dynamic>;
    }
    // Try: root level
    if (data['id'] != null) {
      return data;
    }
    return null;
  }
}
