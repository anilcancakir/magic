import 'package:flutter_test/flutter_test.dart';
import 'package:magic/magic.dart';
import 'package:magic/testing.dart';

/// A queue of notes as an app writes it. These notes hide nothing, so sealing
/// is written out as plain text; personal data takes `magic_encryption`.
class NoteWrites extends PendingWrites<String, void> {
  @override
  String get store => 'notes.pending';

  @override
  Map<String, dynamic> toMap(String input) => <String, dynamic>{'text': input};

  @override
  String fromMap(Map<String, dynamic> map) => map['text'] as String;

  @override
  Future<void> send(PendingWrite<String> write) async {
    final MagicResponse response = await Http.post(
      '/notes',
      data: toMap(write.input),
      headers: <String, String>{'Idempotency-Key': write.key},
    );
    if (response.failed) throw ActionRequestFailed('send note', response);
  }

  @override
  Future<String> seal(String plain) async => plain;

  @override
  Future<String?> unseal(String sealed) async => sealed;
}

/// Usage of `PendingWrites`, runnable with `flutter test` from `example/`.
void main() {
  MagicTest.init();

  final String? Function() identity = SessionScope.identity;
  tearDown(() => SessionScope.identity = identity);

  test('a note that got no answer is kept and sent later', () async {
    SessionScope.identity = () => '1';
    Cache.fake();
    Http.fake(
      (MagicRequest request) => Http.failure(MagicNetworkFailure.connection),
    );
    final NoteWrites queue = NoteWrites();
    addTearDown(queue.dispose);

    await queue.hold('milk', key: Str.uuid(), identity: '1');
    await queue.flush();
    expect(queue.writes.single.input, 'milk');

    Http.fake();
    await queue.flush();
    expect(queue.writes, isEmpty);
  });
}
