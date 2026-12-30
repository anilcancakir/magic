# HTTP & Network System

Magic provides a Laravel-inspired HTTP client built on Dio, with RESTful resource helpers, form validation error parsing, and a consistent response interface.

Import via:
```dart
import 'package:magic/magic.dart';
```

## Contents

- [Network Configuration](#network-configuration)
- [Http Facade](#http-facade)
- [MagicResponse API](#magicresponse-api)
- [Validation Error Example](#validation-error-example)
- [Interceptors](#interceptors)
- [Driver Plugin Hook](#driver-plugin-hook)
- [ValidatesRequests Mixin](#validatesrequests-mixin)
- [MagicStateMixin Fetch Helpers](#magicstatemixin-fetch-helpers)
- [Paginated Collections](#paginated-collections)
- [Common Patterns](#common-patterns)
- [Testing](#testing)
- [Gotchas](#gotchas)

## Network Configuration

Defined in `lib/config/network.dart`. The default configuration uses the `api` driver.

```dart
// lib/config/network.dart
Map<String, dynamic> defaultNetworkConfig = {
  'network': {
    'default': 'api',
    'drivers': {
      'api': {
        'driver': 'dio',
        'base_url': 'https://api.example.com/v1',
        'timeout': 10000,
        // The response header `MagicResponse.requestId` reads.
        'request_id_header': 'X-Request-Id',
        'interceptors': [
          // Optional: user-defined interceptor class names
          // 'AuthInterceptor',
        ],
        'headers': {
          'Accept': 'application/json',
          'Content-Type': 'application/json',
        },
      },
    },
  },
};
```

Configuration options:
- `base_url`: Root URL for all requests
- `timeout`: Request timeout in milliseconds
- `headers`: Default headers sent with every request. A `User-Agent` of `<App Name> (Flutter; <platform>)` is added when you do not supply one (case-insensitively), read from `app.name` plus `defaultTargetPlatform` (`tvOS` when `MagicPlatform.isTvOS`), and skipped on web where the browser sends its own. Dart's own default, `Dart/<sdk> (dart:io)`, is identical across every Flutter client, so a backend deriving anything from the agent answers wrongly rather than partially. The name is FOLDED to ASCII first (`Şirket Takip` goes out as `Sirket Takip`, `日本` falls back to the config default), because `dart:io` throws a `FormatException` on any header value above 127 and the app would lose every request. Every letter in Latin-1 Supplement and Latin Extended-A folds, checked by a test that walks both ranges; supply your own `User-Agent` if you need an exact string.
- `interceptors`: List of interceptor class names to register on boot

Outgoing header names keep their casing on mobile and desktop (`preserveHeaderCase: true` on the Dio driver), which is what a case-sensitive reader such as ExoPlayer needs. On the web they are still lowercased by the browser, so never build a web feature on a case-sensitive header. Response headers are the other direction: `MagicResponse.headers` keys are always lowercase, so read them with a lowercase key.

## Http Facade

The `Http` facade provides static access to the network driver for making requests.

### RESTful Resource Methods

These methods follow Laravel conventions, auto-constructing resource URLs.

#### `index(String resource, {Map<String, dynamic>? filters, Map<String, String>? headers})`

Fetch all resources via `GET /resource`.

```dart
final response = await Http.index('users');
// GET https://api.example.com/v1/users

final response = await Http.index('posts', filters: {'status': 'published'});
// GET https://api.example.com/v1/posts?status=published
```

#### `show(String resource, String id, {Map<String, String>? headers})`

Fetch a single resource via `GET /resource/{id}`.

```dart
final response = await Http.show('users', '123');
// GET https://api.example.com/v1/users/123
```

#### `store(String resource, Map<String, dynamic> data, {Map<String, String>? headers})`

Create a new resource via `POST /resource`.

```dart
final response = await Http.store('users', {
  'name': 'John Doe',
  'email': 'john@example.com',
});
// POST https://api.example.com/v1/users
```

#### `update(String resource, String id, Map<String, dynamic> data, {Map<String, String>? headers})`

Update a resource via `PUT /resource/{id}`.

```dart
final response = await Http.update('users', '123', {
  'name': 'Jane Doe',
});
// PUT https://api.example.com/v1/users/123
```

#### `destroy(String resource, String id, {Map<String, String>? headers})`

Delete a resource via `DELETE /resource/{id}`.

```dart
final response = await Http.destroy('users', '123');
// DELETE https://api.example.com/v1/users/123
```

### Raw HTTP Methods

Use these for full control over URL paths and request bodies.

#### `get(String url, {Map<String, dynamic>? query, Map<String, String>? headers})`

Perform a GET request with optional query parameters.

```dart
final response = await Http.get('/users');

final response = await Http.get('/search', query: {'q': 'flutter', 'limit': 10});
// GET /search?q=flutter&limit=10
```

#### `post(String url, {dynamic data, Map<String, String>? headers})`

Perform a POST request with a request body.

```dart
final response = await Http.post('/register', data: {
  'email': 'user@example.com',
  'password': 'secret123',
});
```

#### `put(String url, {dynamic data, Map<String, String>? headers})`

Perform a PUT request to update a resource.

```dart
final response = await Http.put('/profile', data: {
  'bio': 'Updated bio',
});
```

#### `patch(String url, {dynamic data, Map<String, String>? headers})`

Perform a PATCH request for a partial update.

```dart
final response = await Http.patch('/profile', data: {'bio': 'Updated bio'});
```

#### `delete(String url, {dynamic data, Map<String, dynamic>? query, Map<String, String>? headers})`

Perform a DELETE request, with a body or query parameters when the route wants them.

```dart
final response = await Http.delete('/notifications/123');

final response = await Http.delete('/user', data: {'password': password});
```

#### `upload(String url, {required Map<String, dynamic> data, required Map<String, dynamic> files, Map<String, String>? headers})`

Upload files via multipart form data. Automatically sets `Content-Type: multipart/form-data`.

```dart
final response = await Http.upload('/teams/123', data: {
  'name': 'Team Name',
  '_method': 'PUT', // Laravel method spoofing (optional)
}, files: {
  'logo': logoFile, // MagicFile, String (path), Uint8List, or List<int>
});
```

Files parameter accepts:
- `MagicFile`: Magic's file wrapper (supports bytes and paths); a `magic_picker` pick is already one
- `String`: File path
- `Uint8List` or `List<int>`: Raw bytes (filename derived from field name)
- `MultipartFile`: Dio's multipart type (advanced)

### Timeout and Retry per Request

`Http.timeout(Duration)`, `Http.retry(int times, {Duration? delay})` and the getter `Http.withoutSession` return an immutable `PendingRequest` with `timeout`, `retry`, `withoutSession`, `get`, `bytes`, `post`, `put`, `patch` and `delete`.

```dart
final response = await Http.timeout(const Duration(seconds: 4))
    .retry(3)
    .get('/orders');
```

- `timeout` limits connect, send and each wait for data (first byte, next chunk), per attempt; it is not a limit on the whole call. `Duration.zero` is no limit.
- `retry(times)` is the TOTAL number of attempts and works with the reads, `get` and `bytes`, only. A write after `retry` throws a `StateError` and sends nothing, since repeating it may act twice.
- Tried again: `MagicNetworkFailure.connection`, `MagicNetworkFailure.timeout`, 502, 503, 504. Final: every other status (500 and all 4xx included), `certificate`, `unknown`. The last answer is returned as it is.
- The wait is `delay` (default 200 ms), doubled per attempt, plus up to half as jitter. A `Retry-After` in seconds replaces it up to 10; a longer one ends the retries.
- Interceptors hear a retried request ONCE: one `onRequest`, then `onResponse` or `onError` with the final answer, all attempts under one request id and with the headers of that `onRequest`. A token another request refreshed during a wait is not picked up: that attempt ends in a 401 the caller reads.
- `withoutSession` is for a public request sent while a session is open (a sign-in, a one-time code): `await Http.withoutSession.post('/auth/login', data: payload)`. No token is attached whoever signs in or out meanwhile, and a 401 comes back without a refresh or a sign-out. An auth header passed in `headers` is kept, and its 401 leaves the open session alone too. App interceptors still run and read `MagicRequest.withoutSession`; one that attaches a session credential must skip such a request, and one that repeats it uses `Http.withoutSession` again. A cookie is not removed. Never build a second driver for this.
- `patch`, `timeout`, `retry` and a `delete` with `data` or `query` need a driver that implements `SendsRequests` (`send(MagicRequest, MagicRequestOptions)`) beside `NetworkDriver`; `DioNetworkDriver` and `FakeNetworkDriver` do. Any other driver gets an `UnsupportedError`. `withoutSession` needs `LeavesSessionOut` (extends `SendsRequests`, adds no member), which a custom driver implements once it copies `withoutSession` onto every `MagicRequest` it builds for its interceptors; without it the call throws and sends nothing. Never add a member or a parameter to `NetworkDriver` itself: every class that implements it would stop compiling.

## MagicResponse API

All `Http` methods return a `MagicResponse`, which wraps the HTTP response and provides helper methods for error handling.

### Status Checks

| Property | Type | Description |
|:---------|:-----|:------------|
| `successful` | `bool` | Status code 200-299 |
| `failed` | `bool` | Status code >= 400, or 0 (nobody answered) |
| `clientError` | `bool` | Status code 400-499 |
| `serverError` | `bool` | Status code >= 500 |
| `unauthorized` | `bool` | Status code 401 |
| `forbidden` | `bool` | Status code 403 |
| `notFound` | `bool` | Status code 404 |
| `isValidationError` | `bool` | Status code 422 |

### Response Data

| Property | Type | Description |
|:---------|:-----|:------------|
| `data` | `dynamic` | Raw response body (Map, List, String, etc.) |
| `statusCode` | `int` | HTTP status code |
| `headers` | `Map<String, dynamic>` | Response headers |
| `message` | `String?` | Optional status message |
| `failure` | `MagicNetworkFailure?` | Why nobody answered: `connection`, `timeout`, `certificate` or `unknown`. `null` for an answer of any status, set when `statusCode` is `0`; a body that cannot be decoded (HTML labelled as JSON) is status `0` and `unknown`. Branch on it, never on `message`. An interceptor reads `MagicError.failure`. On the web a refused certificate and a CORS refusal are both `connection`. |
| `id` | `int?` | The id `DioNetworkDriver` stamped on the request this answers; equal to `MagicRequest.id` and `MagicError.id` for the same request. Pairs concurrent requests regardless of completion order. `null` from `Http.fake` or a hand-built response. |
| `operator[]` | `dynamic` | Shorthand for `data[key]` when data is a Map |

```dart
final response = await Http.get('/users/123');

if (response.successful) {
  print(response.data); // Raw data
  print(response.statusCode); // 200
  print(response['name']); // Equivalent to response.data['name']
}
```

### Binary Answers, the Request Id and Connectivity

```dart
final response = await Http.retry(2).bytes('/exports/1');
final Uint8List? file = response.bytes;      // null unless a 2xx bytes answer
final String? code = response.requestId;     // the server's X-Request-Id

ValueListenableBuilder<bool>(
  valueListenable: Http.online,
  builder: (context, online, child) => online ? child! : const OfflineBanner(),
  child: const Orders(),
);
```

- `Http.bytes(url, query:, headers:)` is a GET, also on `PendingRequest`. A 2xx `data` is a `Uint8List`; any other answer is decoded as usual, so `errors` and `errorMessage` work, and an empty or broken JSON body keeps its status. Needs a driver that implements `ReadsBytes` (extends `SendsRequests`, adds no member), else `UnsupportedError`. A custom driver copies `MagicRequest.wantsBytes` onto the requests it hands its interceptors.
- `toString()` and an interceptor's `onResponse` get `<N bytes>` instead of the body. An interceptor that repeats a request with `wantsBytes` uses `Http.bytes`.
- `requestId` reads `X-Request-Id` case-insensitively, or `network.drivers.api.request_id_header`; `null` when missing, empty or status 0. Not `response.id`, the app's own number. A cross-origin web server must list the header in `Access-Control-Expose-Headers`.
- `Http.online` starts `true`; `connection` and `timeout` turn it `false`, any answer `true`; `certificate` and `unknown` (cancelled) leave it. A retried request counts once. Only requests of the facade are seen. It is not a network check or a promise. `Http.fake()`, `Http.unfake()` and `Magic.flush()` reset it.

### Writes That Got No Answer (`PendingWrites`)

Subclass `PendingWrites<T, O>` (input, answer of `send`) with `store`, `toMap`, `fromMap`, `send`, `seal` and `unseal`; keep one instance per store. Sealing has no default: what waits is personal data.

```dart
final String key = Str.uuid();                          // both read BEFORE the first try
final String? identity = SessionScope.identity();
try {
  await MagicAction.resolve(LogMeal.new).handle(meal.withKey(key));
} on ActionRequestFailed catch (error) {
  if (!error.isTransportFailure) rethrow;
  await MealWrites.instance.hold(meal, key: key, identity: identity);
}
```

- `resume()` once the session is confirmed; passes then run when `Http.online` turns true and every `retryEvery` (20 s). `flush()`, `writes` (`key`, `input`, `heldAt`, `refused`, `refusal`, `errors`), `replace(key, input)` (refused only, else `StateError`), `drop(key)`, `forget()`. The queue is a `Listenable`.
- `send` throws `ActionRequestFailed` (with the response) or `ValidationException`; a normal return means stored. 0, 401, 408, 429, 502, 503, 504 end the pass; 500, other 5xx and errors without a response keep the write and go on; other 4xx refuse it. `judge(error)` overrides.
- `takeBack(key)` needs the `undo` hook (else `UnsupportedError`): the write is still sent under its key, then `undo` gets the answer. `false`: no longer held, delete the record yourself. `holdFor` delays new writes while the undo is offered.
- `unseal` answers `null` only for a payload that can never be read (dropped); it throws for a locked keychain (kept). With `magic_encryption`: `on MagicDecryptException { return null; }` around `Crypt.decryptWithDeviceKey`.
- The payload belongs to `SessionScope.identity`: survives the same account's sign-out, dropped for another (a team in the identity drops it on a team switch).
- `ttl` (30 days) is per write: from the first hold of a key, again after a refusal or `replace`, not when a held key is held again. A write past it is removed, never sent or undone, and `takeBack` answers `false` for it.
- `resume()` throws what `unseal` throws: wrap it in a `try` at startup, the timer reads again. `holdFor` does not survive a restart. `Cache.flush()` deletes what waits. A disposed queue writes nothing (`StateError` from a change).
- Server contract: a held key is answered with the stored record before any other check, a refusal stores nothing under it, keys live longer than `ttl` by a day at least.

### Validation Error Parsing

Magic automatically parses Laravel's validation error format: `{"errors": {"field": ["message"]}}`.

| Property | Type | Description |
|:---------|:-----|:------------|
| `errors` | `Map<String, List<String>>` | Validation errors by field |
| `errorsList` | `List<String>` | Flat list of all error messages |
| `firstError` | `String?` | First error message or root `message` key |
| `errorMessage` | `String?` | Top-level `message` field from response, or the HTTP client's text without a JSON body. Raw, for a log |
| `userMessage` | `String?` | What a screen may show: the app's `message` on a 4xx. `null` for a transport failure, any 5xx, a sentence Laravel wrote itself ("Unauthenticated.", "This action is unauthorized.", "Not Found", "No query results for model [...]", "Too Many Attempts."), a non-JSON body and a blank message, so write `userMessage ?? yourCopy` |

```dart
final response = await Http.post('/register', data: formData);

if (response.isValidationError) {
  // Access all errors by field
  response.errors.forEach((field, messages) {
    print('$field: ${messages.join(", ")}');
  });

  // Or get the first error, raw (on a screen: handleApiError, or userMessage ?? yourCopy)
  print(response.firstError); // "The email field is required."

  // Or flatten all errors
  print(response.errorsList); // ["email required", "password required"]
}
```

### Type Casting

```dart
// Cast the entire data response to a specific type
final users = response.dataAs<List>();

// Or access nested data via the [] operator
final userName = response['user']['name'];
```

## Validation Error Example

When a Laravel API returns a 422 response:

```json
{
  "errors": {
    "email": ["The email field is required."],
    "password": ["The password must be at least 8 characters."]
  }
}
```

Access in Dart:

```dart
final res = await Http.post('/register', data: formData);

if (res.isValidationError) {
  print(res.errors);
  // {"email": ["The email field is required."], "password": [...]}

  print(res.firstError);
  // "The email field is required."

  print(res.errorsList);
  // ["The email field is required.", "The password must be at least 8 characters."]
}
```

## Interceptors

Implement `MagicNetworkInterceptor` to hook into the request/response lifecycle for logging, auth injection, or error recovery.

```dart
import 'package:magic/magic.dart';

class LoggingInterceptor extends MagicNetworkInterceptor {
  @override
  Future<dynamic> onRequest(MagicRequest request) async {
    print('HTTP Request: ${request.method} ${request.url}');
    print('Headers: ${request.headers}');
    return request; // Return modified request or original
  }

  @override
  Future<dynamic> onResponse(MagicResponse response) async {
    print('HTTP Response: ${response.statusCode}');
    return response;
  }

  @override
  Future<dynamic> onError(MagicError error) async {
    print('HTTP Error: ${error.statusCode} ${error.message}');
    // Return a MagicResponse to resolve the error (e.g., after retry)
    // Or return error to propagate it
    return error;
  }
}
```

Register in a `ServiceProvider.boot()` or directly:

```dart
// In a service provider
boot() {
  Magic.make<NetworkDriver>('network').addInterceptor(LoggingInterceptor());
}

// Or directly after Magic.init()
await Magic.init();
Magic.make<NetworkDriver>('network').addInterceptor(LoggingInterceptor());
```

## Driver Plugin Hook

For SDK integrations that need direct Dio access (e.g., `sentry_dio`, certificate pinning), use `configureDriver()`:

```dart
// In a service provider boot()
final driver = Magic.make<DioNetworkDriver>('network');
driver.configureDriver((dio) {
  dio.addSentry(); // sentry_dio integration
});
```

This is a `DioNetworkDriver`-specific method (not on the `NetworkDriver` contract). Cast or resolve as `DioNetworkDriver` to access it.

## ValidatesRequests Mixin

Use the `ValidatesRequests` mixin in controllers to simplify validation error mapping from HTTP responses.

```dart
import 'package:magic/magic.dart';

class RegisterController extends MagicController with ValidatesRequests {
  Future<void> submit(Map<String, dynamic> data) async {
    final res = await Http.post('/register', data: data);

    if (res.isValidationError) {
      setErrorsFromResponse(res); // Populates validationErrors map
      return;
    }

    if (res.successful) {
      // Handle success
    }
  }
}
```

The mixin provides:
- `validationErrors`: Map of field errors
- `setErrorsFromResponse(MagicResponse)`: Parse 422 response into validationErrors
- `hasError(String field)`: Check if a field has errors
- `fieldError(String field)`: Get error message for a field

## MagicStateMixin Fetch Helpers

`MagicStateMixin<T>` ships `fetchList()` and `fetchOne()` to eliminate boilerplate loading/success/error state transitions for HTTP fetches.

### `fetchList<E>(url, fromMap, {dataKey, query, headers})`

Fetches a JSON array under `dataKey` (default `'data'`) and calls `setSuccess(items)`, `setEmpty()`, or `setError(message)` automatically.

```dart
class ProjectController extends MagicController
    with MagicStateMixin<List<Project>> {
  Future<void> loadProjects(String teamId) =>
      fetchList('teams/$teamId/projects', Project.fromMap);
}
```

Signature:
```dart
Future<void> fetchList<E>(
  String url,
  E Function(Map<String, dynamic>) fromMap, {
  String dataKey = 'data',
  Map<String, dynamic>? query,
  Map<String, String>? headers,
})
```

Note: `E` is the element type of the list. The resulting `List<E>` is cast to `T` (the mixin's type parameter), so declare the controller as `MagicStateMixin<List<E>>`.

### `fetchOne(url, fromMap, {dataKey, query, headers})`

Fetches a single object under `dataKey` (default `'data'`) and calls `setSuccess(item)` or `setError(message)` automatically.

```dart
class ProjectDetailController extends MagicController
    with MagicStateMixin<Project> {
  Future<void> loadProject(String id) =>
      fetchOne('projects/$id', Project.fromMap);
}
```

Signature:
```dart
Future<void> fetchOne(
  String url,
  T Function(Map<String, dynamic>) fromMap, {
  String dataKey = 'data',
  Map<String, dynamic>? query,
  Map<String, String>? headers,
})
```

State transition table (both helpers):

| Condition | State |
|-----------|-------|
| Response `failed` (>= 400, or status `0`) | `setError(response.userMessage ?? trans('magic.load_failed'))`, English `'Failed to load'` while no catalogue has the key |
| Response body is not a JSON object (`Map`) | `fetchList`: `setEmpty()` / `fetchOne`: `setError('Invalid response format')` |
| `fetchList`: `dataKey` value is not a `List`, is empty, or contains no valid `Map` elements | `setEmpty()` |
| `fetchOne`: `dataKey` value is `null` | `setError('Resource not found')` |
| `fetchOne`: `dataKey` value is not a `Map<String, dynamic>` | `setError('Invalid response: "<dataKey>" must contain a JSON object')` (interpolates actual key) |
| Data present and valid | `setSuccess(parsed)` |

Testing with `Http.fake()`:
```dart
Http.fake({
  'teams/*/projects': Http.response({
    'data': [
      {'id': 1, 'name': 'Project A'},
    ],
  }, 200),
});

await controller.loadProjects('team-1');

expect(controller.isSuccess, isTrue);
expect(controller.rxState?.length, 1);
```

## Paginated Collections

`fetchList` replaces the whole list and ignores the pagination envelope. For a collection long enough that rendering all of it is the problem (a log, a check history, a feed), use `MagicPaginator<E>` plus `MagicPaginatedListView<E>`.

### `MagicPaginator<E>`

```dart
final checks = MagicPaginator<CheckRow>(
  url: 'monitors/$id/checks',   // no pagination parameter; it adds its own
  fromMap: CheckRow.fromMap,
  perPage: 50,                  // sent as `per_page`; omit to let the server decide
  query: {'region': 'eu-central'},  // travels with every page
  dataKey: 'data',
);

await checks.loadFirst();
await checks.loadMore();
await checks.refresh();
```

| Member | Meaning |
|---|---|
| `items` | every row so far, oldest page first. A live `UnmodifiableListView`, not a copy |
| `total` | `meta.total`: how many rows MATCH, not how many are fetched. Null on a cursor collection, since `cursorPaginate()` does not count. A page omitting the key leaves the last value alone |
| `hasMore` | the server reported a page after the last one read |
| `loadedPages` | how many pages are HELD. A `refresh()` puts it back to 1; a failed page counts nothing. This, not the cursor, is what a screen writes into a URL |
| `isLoading` | a request is in flight, of any kind |
| `isRefreshing` | rebuilding page one UNDER rows already on screen. Keep the rows, do not blank them |
| `isLoadingMore` | fetching the page after the last one. This is the state a footer belongs to |
| `error` | last failure message, cleared by the next success |
| `isEmpty` | a first page arrived and held nothing (false before the first load) |
| `mode` | `PaginationMode.cursor` / `.offset` / `.single` read from the response, or `.fetcher` on the fetcher path, where the source is behind a callback and the paginator does not know |
| `generation` | increments on every landed reset. Lets a view tell "the same rows again" from "a fresh first page of the same length" |

It is a `ChangeNotifier`; listen to it directly.

### A source that is not a url

`MagicPaginator.fetcher` pages anything: a rail or driver behind a swappable contract, a store, an assembled query. Reach for it instead of pointing the url constructor at the endpoint a service wraps.

```dart
MagicPaginator<Invoice>.fetcher(
  fetch: (MagicPageRequest request) async {
    // `billingService` is any service of your own that pages by cursor.
    final page = await billingService.getInvoices(cursor: request.cursor);

    return MagicPage<Invoice>(items: page.invoices, nextCursor: page.nextCursor);
  },
)
```

`MagicPage` carries the rows plus either `nextCursor` (paged by token) or `hasMore` (paged by something the paginator never sees). The request carries `cursor` and `isFirst`; a source keeping its own page number must branch on `isFirst`, or a `refresh()` is indistinguishable from a `loadMore()` and renders whatever page it was up to as the whole list. A fetcher signals failure by throwing: an `Exception` becomes `error` with the rows kept and `hasMore` untouched, an `Error` propagates because it is the fetcher being wrong. `mode` reports `PaginationMode.fetcher`. A refused fetch throws `ActionRequestFailed(action, response)`: `error` shows its `message`, and `magic.load_failed` for any other exception, which stays on `exception` for a log.

### Mode is read, not configured

| Response `meta` | Mode | Next request |
|---|---|---|
| `next_cursor` | `cursor` | `?cursor=<token>` |
| `current_page` + `last_page` | `offset` | `?page=<n+1>` |
| neither | `single` | none; the collection is complete |

The `next_cursor` KEY selects the mode and its VALUE decides `hasMore`, because it is present and null on the last cursor page.

**Recommend `cursorPaginate()` server-side for data that grows at the head.** Offset counts from the start, so a row inserted at the top between two requests shifts everything down and page two repeats the last row of page one. A cursor names a position, so it cannot drift, and the query stays cheap at any depth. The cost is no total and no page jumping.

### `MagicPaginatedListView<E>`

```dart
WDiv(
  className: 'h-[600px]',            // REQUIRED: it is a ListView
  child: MagicPaginatedListView<CheckRow>(
    paginator: controller.checks,
    itemBuilder: (context, row, index) => CheckHistoryRow(row: row),
    separatorBuilder: (_, _) => const WDiv(className: 'h-px bg-gray-200'),
    emptyState: const MSEmptyState(title: 'No checks yet'),
    loadingFooter: const WDiv(className: 'p-4', child: WText('Loading...')),
    loadMoreExtent: 400,             // px from the end that triggers the fetch
  ),
)
```

Builds only what the viewport shows and calls `loadMore()` as the tail approaches. Measured: 500 rows in a 300px viewport cost under 30 `itemBuilder` calls.

### Gotchas

- **It needs a bounded height.** Unbounded throws; `shrinkWrap: true` "fixes" that by measuring every row, which builds all of them and saves nothing. Bound it, or move the page to a sliver scaffold.
- **`loadMore()` is safe to call every frame.** It refuses while a request is in flight and when `hasMore` is false. Without that guard a scroll callback fetches the same page repeatedly and appends each row two or three times.
- **A failed page does not clear the list.** Rows stay, `error` is set, `hasMore` is untouched so a retry has a target.
- **A transport failure is a failure.** statusCode 0 (timeout, dead link) is neither `failed` nor `successful`, so the check is `!response.successful`; an offline first page sets `error` instead of reporting the collection empty.
- **A short first page still loads the next, and knows when to stop.** Scroll notifications need a scroll, so the widget also checks `maxScrollExtent` after the frame; a small `perPage` cannot strand the reader. The fill stops on an `error` (a failure is not a reason to retry every frame) and on a page that added no rows **to that collection** (a cursor beside an empty `data` array never fills the viewport). Without both, the check re-arms per build and fetches per frame. The second brake is keyed on `(generation, count)`, not on the count alone: a `refresh()` rebuilds page one at the same length, and a brake keyed on length would read that as "nothing was added" and strand the reader on the retry path.
- **A deferred refresh still reports `isLoadingMore`.** `refresh()` arriving while a `loadMore()` is in flight waits for that page rather than starting, so until it lands the flags describe the REQUEST (a next page is genuinely on its way) rather than the caller's most recent ask. It is the one path where they diverge. A screen that must show its refresh indicator immediately owns that state itself.
- **The footer is `isLoadingMore`, not `isLoading`.** It means "there is more, and it is on its way", which a refresh is not: those rows are being replaced rather than added to. Read off the general flag, every refresh over a non-empty list grows a footer promising a page nothing asked for.
- **`refresh()` during an in-flight `loadMore()` really refreshes.** It waits for that page, then starts over, so pull-to-refresh cannot retract having done nothing.
- **Disposing mid-request is safe.** Every notify is guarded, the way `MagicController.refreshUI` is.
- **`items` is a live view.** Reading it does not copy, and it cannot be written through.

## Common Patterns

### Error Handling with Network Requests

```dart
final response = await Http.post('/users', data: userData);

if (response.successful) {
  print('User created: ${response['id']}');
} else if (response.isValidationError) {
  print('Validation failed: ${response.firstError}');
} else if (response.unauthorized) {
  // Redirect to login
} else if (response.serverError) {
  print('Server error: ${response.statusCode}');
}
```

### Custom Headers per Request

```dart
final response = await Http.get('/protected', headers: {
  'Authorization': 'Bearer $token',
  'X-Custom-Header': 'value',
});
```

### File Upload with Additional Data

```dart
final response = await Http.upload('/posts', data: {
  'title': 'My Post',
  'description': 'A great post',
}, files: {
  'featured_image': imageFile,
  'attachment': documentFile,
});
```

### Handling Data Wrapping

Many APIs wrap responses in a `data` key. Use the `[]` operator or access `data['data']`:

```dart
final response = await Http.get('/users');
// Response: {"data": [{"id": 1, "name": "John"}], "meta": {...}}

final users = response['data']; // [{"id": 1, "name": "John"}]
// Or: response.data['data']
```

## Testing

Magic provides a built-in `Http.fake()` API that swaps the real `NetworkDriver` with a `FakeNetworkDriver`. No third-party mock libraries are required.

### `Http.fake([dynamic stubs])` → `FakeNetworkDriver`

Registers a fake driver in the IoC container and returns it for assertion.

- No args: all requests return 200 with `null` data.
- `Map<String, MagicResponse>` - URL pattern to response mapping (`*` wildcard supported).
- `FakeRequestHandler`: callback receiving `MagicRequest`, returning `MagicResponse` or `Future<MagicResponse>`. An `async` handler lets a test hold a request open while the caller acts, which is the only way to script a concurrency case.
- Anything else throws an `ArgumentError` naming both types, a callback with a branch that answers `null` included: answer `Http.response()` there.

```dart
setUp(() {
  MagicApp.reset();
  Magic.flush();

  // All requests → 200 empty
  final fake = Http.fake();

  // URL pattern stubs
  final fake = Http.fake({
    'users/*': Http.response({'id': 1, 'name': 'Alice'}, 200),
    'auth/login': Http.response({'token': 'abc'}, 200),
  });

  // Callback stub
  final fake = Http.fake((request) {
    return Http.response({'ok': true}, 200);
  });
});
```

### `Http.response([dynamic data, int statusCode = 200])` → `MagicResponse`

Factory helper for building stub responses.

```dart
Http.response()                                  // 200, empty Map ({})
Http.response({'id': 1, 'name': 'Alice'})        // 200, Map
Http.response({'message': 'Not found'}, 404)     // 404, Map
Http.response([{'id': 1}, {'id': 2}], 200)       // 200, List
```

### `Http.failure(MagicNetworkFailure kind)` → `MagicResponse`

The answer of a transport failure: status 0, `null` data. With `stubSequence` it scripts a retry, which the fake runs without waiting and records per attempt. The fake ignores `Http.timeout()`.

```dart
final fake = Http.fake()
  ..stubSequence('orders', [
    Http.failure(MagicNetworkFailure.timeout),
    Http.response({'data': []}),
  ]);

final response = await Http.retry(3).get('/orders');

expect(response.successful, isTrue);
fake.assertSentCount(2);
```

A binary answer is stubbed with its bytes (`Http.response(Uint8List.fromList([...]))`); an unmatched `Http.bytes` request answers empty bytes.

### `Http.unfake()` → `void`

Removes the fake from the IoC container and restores the original singleton binding. Call in `tearDown`.

```dart
tearDown(() {
  Http.unfake();
});
```

### Assertion Methods on `FakeNetworkDriver`

| Method | Description |
|:-------|:------------|
| `assertSent(bool Function(MagicRequest) predicate)` | Pass if at least one recorded request matches. |
| `assertNotSent(bool Function(MagicRequest) predicate)` | Pass if no recorded request matches. |
| `assertNothingSent()` | Pass if no requests were recorded at all. |
| `assertSentCount(int expected)` | Pass if exactly `expected` requests were recorded. |
| `preventStrayRequests()` | Throw `StrayRequestException` for unmatched requests. |
| `stub(String pattern, MagicResponse)` | Add a URL pattern stub after construction. |
| `stubSequence(String pattern, List<MagicResponse>)` | Answer in order, then keep repeating the last one. |
| `stubUsing(String pattern, FakeRequestHandler)` | Answer a pattern through a handler, so one response can be held back; recorded when it answers. |
| `reset()` | Clear recorded requests and stubs without restoring real driver. |
| `recorded` | `List<(MagicRequest, MagicResponse)>` of all request/response pairs. |

```dart
final fake = Http.fake({
  'users/*': Http.response({'id': 1}, 200),
})..preventStrayRequests();

await Http.get('/users/42');

fake.assertSent((r) => r.url.contains('users'));
fake.assertSentCount(1);
fake.assertNotSent((r) => r.method == 'DELETE');
```

## Gotchas

- **Null data on network errors**: `response.data` is `null` for timeouts or connection failures. Always guard before access.
- **422 is not a failure for rendering**: A 422 response is a successful HTTP transaction (validation error). Use `response.isValidationError` to distinguish from network errors.
- **Method spoofing for multipart**: For a Laravel PUT endpoint, use `POST` with `'_method': 'PUT'` in the data map. For a PATCH-only endpoint, use `POST` with `'_method': 'PATCH'`.
- **Timeout configuration**: Default timeout is 10 seconds (10000 ms). Adjust in `config/network.dart` if needed.
- **Response data wrapper**: Always check whether the API wraps data in a `"data"` key. Use `response['data']` or access the root depending on API design.
- **File upload field names**: Ensure field names in the `files` map match the API's expected form field names (e.g., `'photo'`, `'attachment'`).
