import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../../facades/log.dart';
import '../../facades/vault.dart';

/// Which tokens belong to one session, so a cached user can be tied to the
/// token it was cached under.
///
/// On the web every tab writes the same vault while it holds a user and a
/// token of its own. A tab whose session another tab has replaced can still
/// cache its user, who must not be restored beside the other one's token. So
/// a copy carries a stamp ([stampFor]), and [covers] tells whether a token is
/// of the session the stamp names.
///
/// A rotation changes the token and keeps the account. [extend] records it
/// under [vaultKey] BEFORE the new token is stored, so an app killed between
/// any two writes finds a record that knows the token it left behind. The
/// stamp and the record have one shape: fingerprints, the session's first
/// token first, which is what a stamp of any age has in common with a record
/// however many rotations followed.
///
/// Tokens are stored as their SHA-256 only, beside the token itself.
class TokenLineage {
  TokenLineage(this.vaultKey);

  /// The key a stamp has inside the stored user.
  static const String stampKey = '_magic_session';

  /// How many tokens the record keeps after the first one: the stored token,
  /// the one about to replace it, and those of tabs rotating at the same time.
  static const int _kept = 8;

  final String vaultKey;

  /// The newest record this guard has written or read. Its first entry is
  /// what a stamp needs; a token it does not list starts a session of its own.
  List<String> _known = const <String>[];

  /// The stamp of a user cached under [token].
  List<String> stampFor(String token) {
    final fingerprint = _fingerprint(token);

    return <String>{
      if (_known.contains(fingerprint)) _known.first,
      fingerprint,
    }.toList();
  }

  /// Whether [token] is of the session [stamp] names. Reads the vault only for
  /// a token the stamp does not list, one rotated since it was made.
  Future<bool> covers(List<String> stamp, String token) async {
    final fingerprint = _fingerprint(token);
    if (stamp.contains(fingerprint)) {
      _known = stamp;

      return true;
    }

    final record = await _read();
    if (!record.contains(fingerprint)) return false;

    _known = record;

    return stamp.any(record.contains);
  }

  /// Whether the vault records [stored] as a token of the session [held] is of.
  ///
  /// The record is then the newest this guard knows. Without it the stamp of
  /// [stored] would miss the session's first token, and match nothing once the
  /// record has dropped [stored] itself. [held] may be gone from it already.
  Future<bool> joins(String held, String stored) async {
    final record = await _read();
    final joined =
        record.contains(_fingerprint(stored)) &&
        stampFor(held).any(record.contains);
    if (joined) _known = <String>{...record, _fingerprint(held)}.toList();

    return joined;
  }

  /// Record that [to] takes over the session of [from], before [to] is stored.
  ///
  /// The caller checks its session again afterwards. The record needs no such
  /// check: a sign-out issues [forget] after a delete it has awaited, so that
  /// one lands last. A failure is logged, not thrown: the token matters more,
  /// and the next cached user is stamped with [to] itself.
  Future<void> extend(String from, String to) async {
    if (from == to) return;

    try {
      final origin = _fingerprint(from);
      final record = await _read();
      final session = record.contains(origin) ? record : stampFor(from);
      final tokens = [...session.skip(1), _fingerprint(to)];
      final extended = [
        session.first,
        ...tokens.skip(tokens.length > _kept ? tokens.length - _kept : 0),
      ];
      await Vault.put(vaultKey, jsonEncode(extended));
      _known = extended;
    } catch (e) {
      Log.warning('Auth: Failed to record the rotated token: $e');
    }
  }

  /// Forget the record, in memory at once and in the vault.
  Future<void> forget() {
    _known = const <String>[];

    return Vault.delete(vaultKey);
  }

  Future<List<String>> _read() async {
    final record = await Vault.get(vaultKey);

    return record == null
        ? const <String>[]
        : (jsonDecode(record) as List<dynamic>).cast<String>();
  }

  static String _fingerprint(String token) =>
      sha256.convert(utf8.encode(token)).toString();
}
