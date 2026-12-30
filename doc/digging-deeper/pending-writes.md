# Pending Writes

`PendingWrites` keeps a write the server never answered, sealed on the device, and sends it once the link is back.

- [Introduction](#introduction)
- [Writing a Queue](#writing-a-queue)
- [Holding a Write](#holding-a-write)
- [Sending](#sending)
- [Drawing the Queue](#drawing-the-queue)
- [Taking a Write Back](#taking-a-write-back)
- [Identity and Sealing](#identity-and-sealing)
- [What the Server Owes](#what-the-server-owes)
- [Testing](#testing)
- [Gotchas](#gotchas)
- [Related Documentation](#related-documentation)

<a name="introduction"></a>
## Introduction

A write that gets no answer (no connection, a dropped one, a timeout) may or may not have reached the server. A queue keeps it with the idempotency key of its first try, so sending it again stores it once. You write the subclass: where it is kept, how an input becomes a map and back, how it is sent, and how it is sealed. The queue does the rest.

The payload is kept through [`Cache`](./cache.md), so it survives a restart where your cache driver does.

<a name="writing-a-queue"></a>
## Writing a Queue

Sealing has no default, because what waits is personal data. This example seals with the device key of [`magic_encryption`](https://anilcancakir.com/magic/encryption):

```dart
import 'package:magic/magic.dart';
import 'package:magic_encryption/magic_encryption.dart';

class MealWrites extends PendingWrites<Meal, Meal> {
  static final MealWrites instance = MealWrites();

  @override
  String get store => 'meals.pending';

  @override
  Map<String, dynamic> toMap(Meal input) => input.toMap();

  @override
  Meal fromMap(Map<String, dynamic> map) => Meal.fromMap(map);

  @override
  Future<Meal> send(PendingWrite<Meal> write) =>
      MagicAction.resolve(LogMeal.new).handle(write.input.withKey(write.key));

  @override
  Future<String> seal(String plain) => Crypt.encryptWithDeviceKey(plain);

  @override
  Future<String?> unseal(String sealed) async {
    try {
      return await Crypt.decryptWithDeviceKey(sealed);
    } on MagicDecryptException {
      // The key is gone for good: drop the payload.
      return null;
    }
  }

  @override
  Future<void> onSent() => MealController.instance.reload();
}
```

`T` is the input, `O` what `send` answers. Keep one instance per `store`.

`send` reports a failure by throwing: an `ActionRequestFailed` carrying the response, or a `ValidationException` (see [Actions](../basics/actions.md#failure-modes)). A normal return means the server stored the write.

`unseal` answers `null` only when the payload can never be read again, and the queue then drops it. Let every other error through: a locked keychain is not a lost key, and the payload stays on the device until it reads.

An app with nothing to hide says so itself, with `seal` and `unseal` answering their argument.

| Override | Default | Meaning |
|:---|:---|:---|
| `retryEvery` | 20 seconds | How often a pass runs while something waits |
| `holdFor` | zero | How long a new write is kept back while its undo is on offer |
| `ttl` | 30 days | How long each write is kept, see [Identity and Sealing](#identity-and-sealing) |
| `undo` | `null` | Deletes what a taken back write stored |
| `onSent()` | does nothing | Runs once after a pass that stored at least one write |
| `judge(error)` | see [Sending](#sending) | What becomes of a write whose send or undo threw |

<a name="holding-a-write"></a>
## Holding a Write

Read the key and the identity **before** the first try, and hand both to `hold` when the try got no answer:

```dart
Future<void> log(Meal meal) async {
  final String key = Str.uuid();
  final String? identity = SessionScope.identity();

  try {
    await MagicAction.resolve(LogMeal.new).handle(meal.withKey(key));
  } on ActionRequestFailed catch (error) {
    if (!error.isTransportFailure) rethrow;

    await MealWrites.instance.hold(meal, key: key, identity: identity);
  }
}
```

`hold` answers the `PendingWrite`, or `null` when it kept nothing because `identity` is `null` or no longer the current one (the account signed out while the request was out). Holding a key it already has replaces that write. It throws when the payload cannot be read, sealed or stored, and has then held nothing.

<a name="sending"></a>
## Sending

Call `resume()` once the session is confirmed. It reads what an earlier run left and starts sending:

```dart
try {
  await MealWrites.instance.resume();
} catch (error) {
  // The payload stays on the device and the timer reads it again.
  Log.warning('Pending meals not read yet: ${error.runtimeType}');
}
```

`resume()` throws what `unseal` throws (a locked keychain), so an app that awaits it while it starts wraps it in a `try`, as above.

It completes when the device is read, not when the writes are sent. A pass runs then, when [`Http.online`](../basics/http-client.md#the-connectivity-signal) turns true, and every `retryEvery` while something waits. `flush()` starts one now, and a second call during a pass answers the running one's future. One pass tries each write once, oldest first.

What a failed send does, by default:

| `send` threw | The write | The pass |
|:---|:---|:---|
| Status 0, 401, 408, 429, 502, 503, 504 | waits | ends |
| 500, any other 5xx, or an error with no response | waits | goes on |
| Any other 4xx, or a `ValidationException` | is refused | goes on |

Override `judge` to decide otherwise, answering `PendingWriteVerdict.endPass`, `keep` or `refuse`:

```dart
@override
PendingWriteVerdict judge(Object error) {
  if (error is ActionRequestFailed && error.statusCode == 423) {
    return PendingWriteVerdict.keep;
  }

  return super.judge(error);
}
```

A refused write is not tried again until `replace(key, input)` puts a corrected input in its place, or `drop(key)` forgets it. `replace` on a write that is not refused throws a `StateError`, since a waiting one may already be stored.

A pass started by the timer or the link has no caller: a failure of the store or of `unseal` is logged by its type alone, and the timer tries again. No input, payload or server sentence reaches a log line.

<a name="drawing-the-queue"></a>
## Drawing the Queue

The queue is a `Listenable`, and `writes` lists what it holds, oldest first:

```dart
ListenableBuilder(
  listenable: MealWrites.instance,
  builder: (context, _) => WDiv(
    className: 'flex flex-col gap-2',
    children: [
      for (final write in MealWrites.instance.writes)
        PendingMealRow(write),
    ],
  ),
);
```

| `PendingWrite` | Meaning |
|:---|:---|
| `key` | The idempotency key of the first try |
| `input` | What is to be written |
| `heldAt` | When the key was first held |
| `refused` | Whether the server said no |
| `refusal` | Its sentence for the person, or the first field error, or `null` |
| `errors` | The first message per field |

Read `refused` for the state. A `null` `refusal` does not mean "waiting": a 403 can come without a sentence, so keep a fallback copy for a refused row.

<a name="taking-a-write-back"></a>
## Taking a Write Back

The undo needs a hook that deletes what was stored:

```dart
@override
Duration get holdFor => const Duration(seconds: 5);

@override
Future<void> Function(PendingWrite<Meal> write, Meal stored)? get undo =>
    (write, stored) => MagicAction.resolve(DeleteMeal.new).handle(stored);
```

```dart
final bool taken = await MealWrites.instance.takeBack(key);
if (!taken) await MagicAction.resolve(DeleteMeal.new).handle(meal);
```

`takeBack` removes the write from `writes` and ends its `holdFor`. Because the first try may have been stored, the queue still sends it under its key, then calls `undo` with the answer. A send or an undo that would be kept by the table above goes again, also after a restart; any other refusal of either forgets the write. A refused write stored nothing, so it is only forgotten.

It answers `false` when the key is no longer held, or is past its `ttl` and was not refused: delete the stored record yourself. It throws an `UnsupportedError` while `undo` is `null`. A write taken back before the app lost its hook waits, unsent, until the hook is back or its `ttl` ends.

`holdFor` keeps a new write back while the undo is on offer, so the undo rarely meets a stored record. A pass skips it, `flush()` included. It does not survive a restart: what the last run held back goes with the first pass.

<a name="identity-and-sealing"></a>
## Identity and Sealing

The payload carries the [`SessionScope.identity`](./session-scope.md#the-identity-resolver) it was held under.

| Identity in scope | What happens |
|:---|:---|
| The same one | The writes are listed and sent |
| `null` (signed out) | Nothing is sent or dropped, `writes` is empty, the timer stops |
| Another one | The payload is dropped |

So a 401 whose token refresh is refused signs the user out and their writes survive it: they go after the same person signs in again. With `SessionScope.attach()` the queue goes on by itself after that sign-in; without it, call `resume()` again. The identity is checked before every send and undo and after every wait, attached or not.

> [!WARNING]
> An identity that includes the team (`<userId>:<teamId>`) makes a team switch drop what waits.

`forget()` empties memory and device, for an app that wants nothing left after a sign-out:

```dart
await MealWrites.instance.forget();
await Auth.logout();
```

`ttl` is per write. It counts from the first `hold` of a key, and starts again when the write is refused or corrected with `replace`, since a refusal stored nothing. Holding a held key again does not restart it, because an earlier try may have been stored. A pass removes a write past its `ttl`, from the device too, and neither sends nor undoes it. The cache also keeps the payload no longer than `ttl` after its last change.

> [!WARNING]
> The payload lives in the cache, so `Cache.flush()` deletes what waits.

<a name="what-the-server-owes"></a>
## What the Server Owes

`replace` and `takeBack` rest on this contract for the key your `send` carries:

1. A key the server holds is answered with the stored record before any other check, validation included.
2. A refusal stores nothing under the key.
3. Keys live longer than `ttl` by a margin of a day at least: the first try starts before `hold`, and a send can be under way at the limit.

A server that answers 409 or 425 while the first try under a key is still in progress breaks the first point: the write would be marked refused although it may be stored. Keep those statuses with [`judge`](#sending).

<a name="testing"></a>
## Testing

No fake of the queue is needed: [`Http.fake()`](../testing/http-tests.md) scripts the server, `Cache.fake()` holds the payload, and `seal` and `unseal` are yours to override. Dispose the queue in `tearDown`, which stops its timer and its link listener.

```dart
SessionScope.identity = () => '7';
Http.fake((request) => Http.failure(MagicNetworkFailure.connection));
Cache.fake();

await queue.hold(meal, key: 'k1', identity: '7');
await queue.flush();

expect(queue.writes.single.refused, isFalse);
```

<a name="gotchas"></a>
## Gotchas

| Mistake | Fix |
|:---|:---|
| Reading the key or the identity after the first try | Read both before it: the account may have left while the request was out |
| A `send` that returns on a failed response | Throw `ActionRequestFailed` with the response; a normal return forgets the write |
| A new key on each try | Send `write.key`, or the server stores the write twice |
| `unseal` catching every error and answering `null` | Answer `null` only for a payload that can never be read; `null` drops it |
| Reading `refusal == null` as "still waiting" | Read `refused` |
| Two instances over one `store` | Keep one: they would write over each other |
| No `resume()` after a restart | What the last run left is not read until `resume()` or another change |
| Server keys that live exactly `ttl` | Keep them a day longer at least |
| `Cache.flush()` with writes waiting | It deletes them; call `Cache.forget(key)` for the other keys instead |
| Calling a disposed queue | `hold`, `replace`, `drop` and `takeBack` throw a `StateError` when they would write |

<a name="related-documentation"></a>
## Related Documentation

- [Actions](../basics/actions.md)
- [HTTP Client](../basics/http-client.md)
- [Session Scope](./session-scope.md)
- [Cache](./cache.md)
