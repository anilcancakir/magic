# HTTP Client

The `Http` facade is Magic's HTTP client, built on top of Dio, with one API for making requests and handling responses.

- [Introduction](#introduction)
- [Configuration](#configuration)
    - [Network Config](#network-config)
    - [Register in Config](#register-in-config)
    - [Header Casing](#header-casing)
- [Making Requests](#making-requests)
    - [GET Requests](#get-requests)
    - [POST Requests](#post-requests)
    - [PUT, PATCH & DELETE](#put-patch--delete)
- [Timeout and Retry](#timeout-and-retry)
    - [A Timeout for One Request](#a-timeout-for-one-request)
    - [Retrying a Read](#retrying-a-read)
- [A Request Without the Session](#a-request-without-the-session)
- [Binary Answers](#binary-answers)
- [RESTful Resources](#restful-resources)
- [Paginated Collections](#paginated-collections)
    - [A Source That Is Not a URL](#a-source-that-is-not-a-url)
    - [Cursor or Offset](#cursor-or-offset)
    - [Rendering It Lazily](#rendering-it-lazily)
- [Handling Responses](#handling-responses)
    - [Response Properties](#response-properties)
    - [When Nobody Answered](#when-nobody-answered)
    - [The Connectivity Signal](#the-connectivity-signal)
    - [The Server's Request Id](#the-server-request-id)
    - [Validation Errors](#validation-errors)
    - [Showing a Refusal to a Person](#showing-a-refusal)
- [File Uploads](#file-uploads)
- [Interceptors](#interceptors)
    - [Configuring the Underlying Driver](#configuring-the-underlying-driver)
- [Testing HTTP](#testing-http)
- [Gotchas](#gotchas)
- [Related Documentation](#related-documentation)

<a name="introduction"></a>
## Introduction

Every request method on the `Http` facade returns a `MagicResponse` and does not throw for a failed request: a failure is a value you read, including a transport failure, which arrives as status code `0`. `Http.upload()` is the exception, because it reads the files before it sends anything: a path in `files` that cannot be read throws a `FileSystemException`, and an unsupported file value throws an `ArgumentError` (see [File Uploads](#file-uploads)). Two mistakes in the code itself throw as well: retrying a write, and a custom driver that cannot send the request (see [Timeout and Retry](#timeout-and-retry)).

```dart
final response = await Http.get('/users');

if (response.successful) {
  final users = response.data;
}
```

<a name="configuration"></a>
## Configuration

<a name="network-config"></a>
### Network Config

Create `lib/config/network.dart`:

```dart
Map<String, dynamic> get networkConfig => {
  'network': {
    'default': 'api',
    'drivers': {
      'api': {
        'base_url': env('API_BASE_URL', 'https://api.example.com/v1'),
        'timeout': 10000,
        'headers': {
          'Accept': 'application/json',
          'Content-Type': 'application/json',
        },
      },
    },
  },
};
```

#### The default User-Agent

`NetworkServiceProvider` adds a `User-Agent` of `<App Name> (Flutter; <platform>)`
unless `headers` already carries one, reading the name from `app.name` and the
platform from `defaultTargetPlatform`, or `tvOS` on an Apple TV, which Flutter
reports as iOS. Without it Dart sends
`Dart/<sdk> (dart:io)`, which says nothing about the app and is identical across
every Flutter client a backend has, so anything the server derives from the agent
answers wrongly rather than partially.

It is skipped on WEB: `User-Agent` is a forbidden header name for
`XMLHttpRequest`, so the browser drops it and sends its own, which is the right
agent there anyway. Set your own in `headers` to override it; the match is
case-insensitive, so writing `user-agent` replaces it rather than adding a second.

**The name is folded to ASCII on the way out, so what you see on the wire may
not be what you wrote.** `dart:io` refuses any header value carrying a byte
above 127 and throws a `FormatException` from `HttpHeaders.set`, which Dio
surfaces as a `DioException`, so an unfolded name would lose every request the
app makes. Accented Latin letters fold to their base letter rather than being
dropped, since dropping leaves a mangled word:

| `app.name` | sent as |
|:---|:---|
| `Uptizm` | `Uptizm (Flutter; iOS)` |
| `Şirket Takip` | `Sirket Takip (Flutter; iOS)` |
| `Café Münster` | `Cafe Munster (Flutter; iOS)` |
| `日本` | `Magic App (Flutter; iOS)` |

The table covers every letter in Latin-1 Supplement and Latin Extended-A, which
is Turkish, German, French, Spanish, Nordic, Polish, Czech and Dutch. A test
walks both ranges and fails on any letter that does not survive, so the claim
checks itself rather than being maintained by hand. A script with no Latin base has nothing to
fold to, so it is dropped and the agent falls back to the config default rather
than opening with a bare space. Set your own `User-Agent` in `headers` if you
need an exact string; it is passed through untouched.

<a name="register-in-config"></a>
### Register in Config

```dart
await Magic.init(
  configFactories: [
    () => appConfig,
    () => networkConfig,
  ],
);
```

Don't forget to add `NetworkServiceProvider` to your app providers:

```dart
'providers': [
  (app) => NetworkServiceProvider(app),
  // ...
],
```

<a name="header-casing"></a>
### Header Casing

Header names you set, in the config map above or per request, reach the wire exactly as you wrote them. `User-Agent` goes out as `User-Agent`, not as `user-agent`.

HTTP/1.1 treats header names as case-insensitive, so this rarely matters. It matters when the other end reads a header by exact key: ExoPlayer looks its request headers up case-sensitively and finds nothing when the key arrives lowercased, which costs you a user agent on a media request and gets the wrong stream served back without an error.

```dart
final response = await Http.get('/stream', headers: {
  'User-Agent': 'MyApp/1.0',
  'X-Request-Id': requestId,
});
```

> [!NOTE]
> This holds on mobile and desktop, where Dio's IO adapter runs. On the web, header names are still lowercased: `dio_web_adapter` writes them through `XMLHttpRequest.setRequestHeader`, which the browser normalises on its own. Do not build a web feature on a case-sensitive header.

Responses are a separate matter. `MagicResponse.headers` keys are always lowercase, whatever casing the server sent, because `HttpHeaders` lowercases on receipt. Read them with a lowercase key.

<a name="making-requests"></a>
## Making Requests

<a name="get-requests"></a>
### GET Requests

```dart
// Simple GET
final response = await Http.get('/users');

// With query parameters
final response = await Http.get('/users', query: {
  'page': 1,
  'per_page': 25,
  'sort': 'name',
});

// Access the data
if (response.successful) {
  final users = response.data; // Parsed JSON
}
```

<a name="post-requests"></a>
### POST Requests

```dart
final response = await Http.post('/users', data: {
  'name': 'John Doe',
  'email': 'john@example.com',
  'password': 'secret123',
});

if (response.successful) {
  final user = response.data;
  Magic.success('Success', 'User created!');
}
```

<a name="put-patch--delete"></a>
### PUT, PATCH & DELETE

```dart
// PUT - Full update
await Http.put('/users/1', data: {
  'name': 'Jane Doe',
  'email': 'jane@example.com',
});

// PATCH - Partial update
await Http.patch('/users/1', data: {
  'name': 'Jane Doe',
});

// DELETE
await Http.delete('/users/1');

// DELETE with a body, query parameters, or both
await Http.delete('/user', data: {
  'password': password,
}, query: {
  'force': 1,
});
```

<a name="timeout-and-retry"></a>
## Timeout and Retry

`Http.timeout()` and `Http.retry()` start a `PendingRequest`: a request with its own options, sent by the verb you call last (`get`, `bytes`, `post`, `put`, `patch` or `delete`, with the same parameters as on the facade). It is immutable, so you can keep one and send from it many times.

```dart
final response = await Http.timeout(const Duration(seconds: 4))
    .retry(3)
    .get('/orders');
```

A plain `Http.get()` is untouched by this: one attempt, with the `timeout` from the network config.

<a name="a-timeout-for-one-request"></a>
### A Timeout for One Request

`timeout` replaces the driver's timeout for this request. It limits connecting, sending, and each wait for data (the first byte, then the next chunk), on every attempt. So it is not a limit on the whole call: a body that keeps arriving may take longer, and three attempts of four seconds and the waits between them can take longer than twelve. `Duration.zero` means no limit.

When a 401 makes the auth layer refresh the token and send the request again, that second request uses the driver's own timeout.

<a name="retrying-a-read"></a>
### Retrying a Read

`retry(times)` sends a GET up to `times` times **in total**, while the attempt ends in one of these:

| Tried again | Final |
|:---|:---|
| a `connection` or `timeout` failure (see [When Nobody Answered](#when-nobody-answered)) | a `certificate` or `unknown` failure |
| 502, 503, 504 | every other status, 500 and all 4xx included |

The last answer comes back as it is, so read it the way you read any other.

The wait after the first attempt is 200 ms, or the `delay` you pass, and it doubles after each further one, plus up to half of that again at random so that clients which failed together do not come back together. A `Retry-After` header in seconds replaces that wait when it is at most 10, and ends the retries when it is longer. The date form of the header is ignored. On the web the browser hides the header from a cross-origin client unless the server lists it in `Access-Control-Expose-Headers`.

> [!WARNING]
> `retry` is for reads. `post`, `put`, `patch` and `delete` after it throw a `StateError` and send nothing: a write that timed out may have reached the server, so repeating it may act twice.

**Interceptors hear a retried request once.** `onRequest` runs once, before the first attempt, and `onResponse` or `onError` runs once, with the final answer; every attempt goes out under the same request id. An interceptor that reports errors therefore never reports a 503 that the next attempt cured, and one that counts requests counts one, not three.

Every attempt also carries the headers that one `onRequest` wrote. When another request refreshes the token during a wait, the next attempt still presents the old one, is refused with a 401 and is not sent again: the caller reads the 401.

> [!NOTE]
> `Http.patch`, `Http.timeout`, `Http.retry` and an `Http.delete` with `data` or a `query` need a driver that implements `SendsRequests` beside `NetworkDriver`. `DioNetworkDriver` and `FakeNetworkDriver` do. With a driver of your own that does not, they throw an `UnsupportedError` naming the contract, and every other call keeps working. `Http.withoutSession` needs [a further contract](#a-request-without-the-session).

<a name="a-request-without-the-session"></a>
## A Request Without the Session

A sign-in can be sent while a session is already open, a guest's for example. It says nothing about that session, so it must not carry its token, and a refused password must not end it. `Http.withoutSession` sends such a request:

```dart
final response = await Http.withoutSession.post('/auth/login', data: {
  'email': email,
  'password': password,
});
```

- The guard's token is not attached, whoever signs in or out while the request is on its way.
- A 401 comes back to you as it is: no token refresh, no retry, no sign-out.
- An auth header you pass yourself in `headers` is sent as you wrote it. Its 401 is yours to read too, and never touches the open session.
- Your own interceptors still run, so a tenant header or tracing stays. They can read `request.withoutSession`; an interceptor of yours that attaches a session's credential has to skip such a request, as `AuthInterceptor` does. One that sends the request again itself has to use `Http.withoutSession` for it.
- A cookie is not removed: the browser, or a cookie jar of yours, still sends the one it holds for that address.

It is a `PendingRequest`, so it takes the same verbs and combines with `timeout` and `retry` in any order. The next ordinary request carries the token again.

> [!WARNING]
> `Http.withoutSession` needs a driver that implements `LeavesSessionOut`, as `DioNetworkDriver` and `FakeNetworkDriver` do. With any other the call throws an `UnsupportedError` and sends nothing, so the token never goes out unnoticed. `LeavesSessionOut` extends `SendsRequests` and adds no member: implement it on a driver of your own once it copies `withoutSession` onto every `MagicRequest` it builds for its interceptors.

<a name="binary-answers"></a>
## Binary Answers

`Http.bytes` reads an answer that is not text, such as a ZIP, a PDF or an image, behind the same token, headers and interceptors as any other request:

```dart
final response = await Http.timeout(const Duration(seconds: 60))
    .retry(2)
    .bytes('/exports/1');

final Uint8List? file = response.bytes;
if (file == null) {
  Magic.toast(response.userMessage ?? trans('exports.failed'));
}
```

It is a GET, so it takes `query`, `headers`, `timeout`, `retry` and `withoutSession`.

- On a 2xx status `response.data` is a `Uint8List`, and `response.bytes` is the same value with its type.
- Any other answer is decoded as for any request, so `errorMessage`, `errors` and `response['code']` work, and `response.bytes` is `null`. A body labelled as JSON that is empty or broken keeps its status code.
- `toString()` prints `<N bytes>` in place of the body, and an interceptor's `onResponse` is shown that text as `response.data`, so a logger never writes the file out. `MagicRequest.wantsBytes` tells an interceptor what was asked for; one that sends the request again uses `Http.bytes` for it, as `AuthInterceptor` does.

> [!NOTE]
> `Http.bytes` needs a driver that implements `ReadsBytes`, as `DioNetworkDriver` and `FakeNetworkDriver` do. With any other it throws an `UnsupportedError` and sends nothing. `ReadsBytes` extends `SendsRequests` and adds no member.

<a name="restful-resources"></a>
## RESTful Resources

For RESTful APIs, Magic provides resource helper methods:

```dart
// GET /users
final all = await Http.index('users');

// GET /users/1
final one = await Http.show('users', '1');

// POST /users
final created = await Http.store('users', {
  'name': 'New User',
  'email': 'new@example.com',
});

// PUT /users/1
final updated = await Http.update('users', '1', {
  'name': 'Updated Name',
});

// DELETE /users/1
await Http.destroy('users', '1');
```

<a name="paginated-collections"></a>
## Paginated Collections

`Http.index()` and `fetchList()` read a collection in one request and hand you every row. That is the right shape for a settings screen and the wrong one for a log, a check history, or a feed: a long collection rendered as a column of every row costs one build, one layout and one semantics node per row on the first frame, whether or not the reader ever scrolls that far.

`MagicPaginator` reads such a collection one page at a time. It holds the rows fetched so far, knows whether the server has more, and appends rather than replaces:

```dart
final checks = MagicPaginator<CheckRow>(
  url: 'monitors/$id/checks',
  fromMap: CheckRow.fromMap,
  perPage: 50,
);

await checks.loadFirst();   // first page
await checks.loadMore();    // append the next one
await checks.refresh();     // start over from page one

checks.items;         // every row so far, oldest page first
checks.total;         // how many rows MATCH on the server, or null
checks.hasMore;       // is there another page
checks.loadedPages;   // how many pages are held
checks.isLoading;     // a request is in flight
checks.isRefreshing;  // ...rebuilding page one under rows already on screen
checks.isLoadingMore; // ...fetching the page after the last one
checks.error;         // the last failure, cleared by the next request; magic.load_failed when the server wrote no userMessage
checks.exception;     // what a fetcher threw for it, for a log
checks.isEmpty;       // a first page arrived and held nothing
checks.mode;          // cursor, offset or single, read from the response
checks.generation;    // bumps on every landed reset
```

### Three Loading States, Not One

A list renders a loading state three different ways and `isLoading` cannot tell them apart on its own:

| State | What the screen does |
|:---|:---|
| first load, nothing on screen | render a skeleton |
| `isRefreshing`, rows already held | keep the rows, say more is coming |
| `isLoadingMore` | put a footer under the last row |

Blanking a list the reader is already looking at on every filter change is a flash for no information: the rows are still true until the answer lands. And a footer during a refresh promises a page nothing asked for. `MagicPaginatedListView` reads `isLoadingMore` for exactly this reason.

Both are false on a first load, since there is nothing on screen to preserve and no page being appended, and all three are false once the request lands.

> [!NOTE]
> A `refresh()` arriving while a `loadMore()` is in flight is deferred rather than started, so until that page lands the paginator still reports `isLoadingMore` and not `isRefreshing`: a footer stays up through a refresh that has been asked for and not yet begun. That is what is happening on the wire, and it is the only path where the flags follow the REQUEST rather than the caller's most recent ask. A screen that must show its refresh indicator immediately owns that state itself.

### The Total

`total` reads `meta.total`, so it is the size of the whole collection rather than of the pages in hand: `items.length` answers "how much have I fetched", and a header reading "11 of 240" needs the other number.

> [!NOTE]
> It is null on a cursor collection. Laravel's `cursorPaginate()` deliberately does not count, and null is the honest answer there rather than a total invented from the page that happens to be loaded. A later page that omits the key leaves the last known value alone, so an endpoint that sends the count on page one only keeps it.

### The Page Count

`loadedPages` counts what is HELD rather than requests made: a `refresh()` puts it back to one and a failed page counts nothing. A screen that writes its position into a URL wants this rather than the cursor, because a cursor names a position in one ordered result: shared, it drops the reader into the middle of a list with nothing above it, and points nowhere once that row is renamed or deleted. A page count re-fetches pages one to N, which is the same rows with the top intact.

`generation` exists for views that throttle themselves. A list that stops asking once a page adds no rows has to tell that from a fresh first page of the same length, and a row count alone cannot; compare the generation beside it and a `refresh()` re-arms whatever the count had disarmed.

It is a `ChangeNotifier`, so a widget can listen to it directly and a controller can hold several without inventing a state enum per list.

> [!NOTE]
> `loadMore()` is a no-op while a request is in flight and when there is nothing more to fetch, so it is safe to call from a scroll callback that fires every frame.

A failed `loadMore()` keeps the rows already on screen and leaves `hasMore` alone, so the reader does not lose page one because page two timed out, and a retry still has a target. A **transport** failure counts as a failure here: a timeout or a dead link arrives as statusCode 0, and `error` is set rather than the collection reporting itself empty, because "no rows" and "nobody answered" are different screens.

`refresh()` issued while the tail is auto-fetching waits for that page to land and then starts over, so a pull-to-refresh cannot retract over stale rows having done nothing. Disposing the paginator while a request is in flight is safe.

<a name="a-source-that-is-not-a-url"></a>
### A Source That Is Not a URL

Some collections do not arrive from `Http.get`. A billing history reaches the client through a payments service whose store build refuses rather than answering; a search result needs its query assembled; a list comes from a local store. Pointing the url constructor at the endpoint such a service wraps walks around the abstraction, and the abstraction is usually there for a reason.

`MagicPaginator.fetcher` pages anything:

```dart
final invoices = MagicPaginator<Invoice>.fetcher(
  fetch: (MagicPageRequest request) async {
    final page = await Payments.getInvoices(cursor: request.cursor);

    return MagicPage<Invoice>(
      items: page.invoices,
      nextCursor: page.nextCursor,
    );
  },
);
```

`fetch` receives a `MagicPageRequest`: the `cursor` the previous page reported, plus `isFirst`. Report `nextCursor` when the source pages by token, or `hasMore` when it pages by something the paginator never sees:

```dart
fetch: (MagicPageRequest request) async {
  final int page = request.isFirst ? 1 : _page + 1;
  ...

  return MagicPage<Row>(items: rows, hasMore: page < lastPage);
}
```

> [!WARNING]
> A source that keeps its own position MUST branch on `isFirst`. The cursor is null for every page of such a source, so without it a `refresh()` is indistinguishable from a `loadMore()` and renders whatever page it was up to as the whole list.

> [!NOTE]
> A fetcher reports failure by **throwing**, where an endpoint reports it with a status code. Either way the rows already in hand stay, `error` is set, and `hasMore` is untouched so a retry has a target. Only an `Exception` becomes state: an `Error` (a bad cast, a failed assertion) is the fetcher itself being wrong and propagates instead of landing in `error`. Throw `ActionRequestFailed(action, response)` for a refused request, or `ActionRequestFailed.withMessage(action, sentence)` for a sentence of your own: `error` shows those, and `magic.load_failed` for any other exception, whose text is on `exception` for a log.

`mode` reports `PaginationMode.fetcher` on this path, because how the pages are addressed is the fetcher's business and the paginator does not know.

Everything else (accumulation, the in-flight and disposal guards, the lazy list) is the same as the url mode.

<a name="cursor-or-offset"></a>
### Cursor or Offset

The mode is read from the response rather than configured, so one paginator serves whichever the endpoint uses:

| Response `meta` | Mode | Next page |
|:---|:---|:---|
| `next_cursor` | `PaginationMode.cursor` | `?cursor=<token>` |
| `current_page` + `last_page` | `PaginationMode.offset` | `?page=<n+1>` |
| neither | `PaginationMode.single` | there is no next page |

**Prefer `cursorPaginate()` on the server for anything that grows at the head**, which is most live data: checks, events, messages, notifications.

```php
// Drifts: a row inserted at the top between two requests shifts
// everything down, so page two repeats the last row of page one.
return CheckResource::collection($query->paginate($perPage));

// Stable: the cursor names a position in the ordering.
return CheckResource::collection($query->cursorPaginate($perPage));
```

Cursor pagination also costs the database the same at any depth, because it seeks to a position instead of counting past every row it skips. What you give up is a total count and the ability to jump to page five, neither of which an infinitely scrolling list uses.

<a name="rendering-it-lazily"></a>
### Rendering It Lazily

`MagicPaginatedListView` builds the rows the viewport can show and asks for the next page as the tail comes into view:

```dart
WDiv(
  className: 'h-[600px]',
  child: MagicPaginatedListView<CheckRow>(
    paginator: controller.checks,
    itemBuilder: (_, CheckRow row, _) => CheckHistoryRow(row: row),
    separatorBuilder: (_, _) => const WDiv(className: 'h-px bg-gray-200'),
    emptyState: const WText('No checks yet'),
    loadingFooter: const WDiv(className: 'p-4', child: WText('Loading...')),
  ),
)
```

A first page too short to fill the viewport still fetches its successor: the widget checks after the frame whether there is anything to scroll, so a small `perPage` cannot strand the reader on a truncated list. That fill stops on an error and on a page that added no rows, so a failing endpoint is asked once rather than once per frame.

> [!WARNING]
> It is a `ListView`, so it needs a **bounded height**. Dropping it into a page that already scrolls without a bound throws, and reaching for `shrinkWrap: true` to make that work defeats the whole thing: shrink-wrapping measures every row, so all of them get built and nothing is saved. Give it a height, or give the page a sliver-based scaffold.

<a name="handling-responses"></a>
## Handling Responses

The `MagicResponse` object provides helpful properties and methods for handling API responses.

<a name="response-properties"></a>
### Response Properties

```dart
final response = await Http.get('/users');

// Status checks
response.successful        // true if 2xx status
response.failed           // true if 4xx or 5xx, or status 0 (no connection, timeout)
response.unauthorized     // true if 401
response.forbidden        // true if 403
response.notFound         // true if 404
response.isValidationError // true if 422

// Access data
response.statusCode       // HTTP status code
response.data            // Parsed response body
response.bytes           // The body of a successful Http.bytes, else null
response.requestId       // The server's X-Request-Id, else null
response['key']          // Direct access to data key
response.dataAs<List>()  // Typed access
response.failure         // Why nobody answered, null when somebody did
```

<a name="when-nobody-answered"></a>
### When Nobody Answered

A response with status code `0` holds no answer to read, and `response.failure` says why:

| `MagicNetworkFailure` | What happened |
|:---|:---|
| `connection` | No connection was made, or it was lost before the whole answer arrived |
| `timeout` | Connecting, sending or a wait for data took longer than the timeout |
| `certificate` | The server's certificate was refused |
| `unknown` | Anything else: a cancelled request, or an answer whose body could not be decoded, such as an HTML page labelled as JSON |

```dart
final response = await Http.get('/orders');

final notice = switch (response.failure) {
  null => null, // a server answered: read the status code
  MagicNetworkFailure.connection => trans('network.offline'),
  MagicNetworkFailure.timeout => trans('network.slow'),
  _ => trans('network.failed'),
};
```

It is `null` for every answer the driver could read, a 500 included. An interceptor reads the same value from `MagicError.failure`; `MagicError.response` stays `null` for a transport failure.

> [!NOTE]
> A browser does not say why a request failed, so on the web a refused certificate and a CORS refusal are both `connection`.

<a name="the-connectivity-signal"></a>
### The Connectivity Signal

`Http.online` is a `ValueListenable<bool>`, so that screens and controllers share one answer to "did the last request get through?":

```dart
ValueListenableBuilder<bool>(
  valueListenable: Http.online,
  builder: (context, online, child) =>
      online ? child! : const OfflineBanner(),
  child: const Orders(),
);
```

[Pending Writes](../digging-deeper/pending-writes.md) sends what it kept when this turns `true`.

It starts as `true`. A `connection` or `timeout` failure turns it `false`, and the next answer turns it `true` again, whatever its status. A `certificate` or `unknown` failure (a cancelled request included) leaves it as it is, and a retried request counts once, by its last attempt. Listeners hear of a change only. `Http.fake()`, `Http.unfake()` and `Magic.flush()` set it back to `true`.

> [!WARNING]
> It is not a check of the network and not a promise that the next request succeeds. Nothing is sent to find out: it changes only when a request of the `Http` facade ends, so it stays `false` until you send one that is answered. A request made on the driver itself is not seen. The order is that of the calls ending, not of the server answering: a 401 handed back after a token refresh that got no connection turns it `true` again, and so does an interceptor that answers a lost connection itself, from a cache for one.

<a name="the-server-request-id"></a>
### The Server's Request Id

`response.requestId` is the id the server gave the request, for a person to quote to support:

```dart
final response = await Http.get('/orders');

if (response.failed) {
  Log.error('Orders failed, request ${response.requestId}');
}
```

It reads the `X-Request-Id` header, whatever its case. For a server that uses another name, set `network.drivers.api.request_id_header`. It is `null` when the header is missing or empty, and when nobody answered. On the web a cross-origin server has to list the header in `Access-Control-Expose-Headers`. It is not `response.id`, which the app numbers itself.

<a name="validation-errors"></a>
### Validation Errors

A Laravel-style 422 response is parsed into field errors:

```dart
final response = await Http.post('/register', data: formData);

if (response.isValidationError) {
  // Get all errors as a Map
  final errors = response.errors;
  // {'email': ['Email already taken'], 'password': ['Too short']}
  
  // Get flat list of all error messages
  final allMessages = response.errorsList;
  // ['Email already taken', 'Too short']
  
  // Get just the first error
  final firstError = response.firstError;
  // 'Email already taken'
  
  // Get the main error message
  final message = response.errorMessage;
  // 'The given data was invalid.'
}
```

<a name="showing-a-refusal"></a>
### Showing a Refusal to a Person

`errorMessage` and `firstError` are raw text. Offline they hold the HTTP client's diagnosis ("The connection errored: ..."), on a 500 Laravel's "Server Error", so keep them for a log or a test. On a screen, read `userMessage` with your own copy behind it:

```dart
if (!response.successful) {
  Log.error('Order refused: ${response.errorMessage}');
  Magic.error(trans('common.error'), response.userMessage ?? trans('orders.failed'));
}
```

| Response | `userMessage` |
|:---|:---|
| A 4xx whose JSON body has a `message` of the app | That message |
| A 4xx with a sentence Laravel or HTTP wrote itself: "Unauthenticated.", "Unauthorized", "Forbidden", "Not Found", "Bad Request", "This action is unauthorized.", "CSRF token mismatch.", "Invalid signature.", "The POST data is too large.", "Too Many Attempts.", "Too Many Requests", "No query results for model [...]", "The route ... could not be found.", "The ... method is not supported for route ..." | `null`. It is matched whole: "This action is unauthorized for guests." is returned |
| Any 5xx, a debug body and a 503 in maintenance included | `null` |
| No connection, a timeout, any other `failure` | `null` |
| A body that is not JSON, or a blank `message` | `null` |

`handleApiError`, `fetchList`, `fetchOne`, `MagicPaginator.error`, `ActionRequestFailed.message` and `AuthResult.fromResponse` all read it.

### Controller Integration

Use `ValidatesRequests` mixin in your controller for automatic error handling:

```dart
class AuthController extends MagicController with ValidatesRequests {
  Future<void> register(Map<String, dynamic> data) async {
    clearErrors();
    
    final response = await Http.post('/register', data: data);
    
    if (response.successful) {
      // Handle success
    } else {
      // Automatically populates controller errors from 422 response
      handleApiError(response, fallback: 'Registration failed');
    }
  }
}
```

<a name="file-uploads"></a>
## File Uploads

> [!NOTE]
> Picking a file from the device (the `Pick` facade) belongs to the `magic_picker` plugin: `flutter pub add magic_picker`, then `dart run magic:dowel plugin:install magic_picker`. See its [Pick page](https://anilcancakir.com/magic/docs/picker/basics/pick).

### Using MagicFile (Recommended)

```dart
// Upload a stored file
final image = await Storage.getFile('avatars/1.jpg');

if (image != null) {
  final response = await image.upload('/upload', fieldName: 'avatar');
  
  if (response.successful) {
    final url = response['url'];
  }
}

// With additional form data
final response = await image.upload(
  '/upload',
  fieldName: 'photo',
  data: {'title': 'Profile Photo', 'public': true},
);
```

### Using Http.upload()

```dart
final file = await Storage.getFile('documents/contract.pdf');

final response = await Http.upload(
  '/documents',
  data: {'title': 'My Document'},
  files: {'document': file},
);
```

The Dio driver catches only `DioException`, so a string path in `files` that cannot be read raises a `FileSystemException` out of the call instead of a status `0` response. A value that is not a path, a `MagicFile`, a `MultipartFile`, a `Uint8List` or a `List<int>` raises an `ArgumentError`. Wrap an upload that takes user-chosen paths in `try`/`catch`.

<a name="interceptors"></a>
## Interceptors

Extend `MagicNetworkInterceptor` to modify requests or handle responses and errors globally. Each hook receives a driver-agnostic type (`MagicRequest`, `MagicResponse`, `MagicError`) and returns it, possibly changed:

```dart
class RequestHeaderInterceptor extends MagicNetworkInterceptor {
  @override
  dynamic onRequest(MagicRequest request) {
    request.headers['X-Client'] = 'my-app';
    return request;
  }

  @override
  dynamic onResponse(MagicResponse response) {
    Log.debug('Response ${response.statusCode}');
    return response;
  }

  @override
  dynamic onError(MagicError error) {
    if (error.isUnauthorized) {
      // React to a 401 here
    }
    return error;
  }
}
```

Register an interceptor on the network driver from a service provider's `boot()`:

```dart
class HttpServiceProvider extends ServiceProvider {
  HttpServiceProvider(super.app);

  @override
  Future<void> boot() async {
    Magic.make<NetworkDriver>('network').addInterceptor(RequestHeaderInterceptor());
  }
}
```

`AuthServiceProvider` already registers an `AuthInterceptor` that attaches the guard's token to each request and refreshes it on a 401, so you do not write one for that. To work with Dio's own `Interceptor` type, use `configureDriver` below.

<a name="configuring-the-underlying-driver"></a>
### Configuring the Underlying Driver

For integrations that need direct Dio access (a Dio package that attaches its own interceptor, or certificate pinning), resolve the `DioNetworkDriver` from the IoC container and call `configureDriver()`:

```dart
final driver = Magic.make<DioNetworkDriver>('network');
driver.configureDriver((dio) {
  dio.interceptors.add(LogInterceptor());
});
```

Reporting failed requests to Sentry is the job of the `magic_sentry` plugin (`flutter pub add magic_sentry`, then `dart run magic:dowel plugin:install magic_sentry`), which registers its own interceptor; see its [HTTP Reporting page](https://anilcancakir.com/magic/docs/sentry/basics/http-reporting).

You can also use this hook to pin a certificate by supplying a custom `HttpClientAdapter`:

```dart
final driver = Magic.make<DioNetworkDriver>('network');
driver.configureDriver((dio) {
  dio.httpClientAdapter = PinnedHttpClientAdapter(
    trustedCertificate: certBytes,
  );
});
```

> [!NOTE]
> `configureDriver()` is specific to `DioNetworkDriver`. Call it after `Magic.init()` completes, typically in a service provider's `boot()` method.

<a name="testing-http"></a>
## Testing HTTP

Magic provides first-class HTTP faking so tests never make real network calls. For a full guide to request assertions and stubbing strategies, see [HTTP Tests](../testing/http-tests.md).

```dart
import 'package:magic/testing.dart';

// Replace the real driver with a fake that returns 200 for all requests
Http.fake();

// Stub specific URL patterns
Http.fake({
  '/users': Http.response({'data': []}, 200),
  '/users/1': Http.response({'id': 1, 'name': 'Alice'}, 200),
});

// Restore the real driver when done
Http.unfake();
```

`Http.failure(kind)` builds the answer of a transport failure, and `stubSequence` answers a list in order, then keeps repeating its last entry. Together they test a retry. The fake follows the same retry rules as the real driver but does not wait, and it records every attempt:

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

The fake ignores `Http.timeout()`: stub a `timeout` failure rather than a slow answer.

<a name="gotchas"></a>
## Gotchas

| Mistake | Fix |
|:---|:---|
| Wrapping `Http` calls in `try`/`catch` for a failed request | A failed request does not throw: read `response.successful`. A timeout or dead link is a `MagicResponse` with status code `0` and a `failure`, not an exception |
| Matching on `response.message` to tell a timeout from a dead link | Read `response.failure`: the message is English text from the HTTP client |
| Showing `response.errorMessage` or `response.firstError` on a screen | Show `response.userMessage ?? yourCopy`: the first two carry the HTTP client's and the framework's own English text |
| `Http.retry(3).post(...)` | Throws a `StateError`: a repeated write may act twice. Retry a `get`, or let the user send the write again |
| Expecting `retry(3)` to mean three more attempts | It is the total: one request and at most two repeats |
| Downloading a file with `Http.get` | Use `Http.bytes`: `get` decodes the body as text, which loses binary data |
| Reading `Http.online` as "the network is up" | It only says whether the last request was answered |
| Building a second driver so that a public sign-in leaves the open session's token out | Send it with `Http.withoutSession`: a second driver also loses your own interceptors |
| `Http.fake()` with a callback that may answer `null`, or with a map of callbacks | Throws an `ArgumentError`: pass one callback that answers a `MagicResponse` from every branch, or a map of responses |
| Passing a file path to `Http.upload()` without a `try`/`catch` | The files are read before the request, outside the driver's `DioException` handling, so an unreadable path throws a `FileSystemException`. Catch it around `upload()` |
| Looking for `Http.addInterceptor` or passing a Dio `Interceptor` to the driver | Extend `MagicNetworkInterceptor` and call `addInterceptor` on `Magic.make<NetworkDriver>('network')`; reach Dio's own types through `DioNetworkDriver.configureDriver` |
| Relying on header name casing on the web | Casing is preserved on mobile and desktop only; the browser lowercases names, so do not build a web feature on a case-sensitive header |
| Reading a response header with its original casing | `MagicResponse.headers` keys are always lowercase |
| A fetcher-backed `MagicPaginator` that keeps its own page counter | Branch on `request.isFirst`: the cursor is null for every page of such a source, so a `refresh()` is otherwise indistinguishable from a `loadMore()` |
| `MagicPaginatedListView` inside an unbounded-height parent | Give it a bounded height; `shrinkWrap` builds every row and defeats the lazy list |

<a name="related-documentation"></a>
## Related Documentation

- [HTTP Tests](../testing/http-tests.md)
- [Pending Writes](../digging-deeper/pending-writes.md)
- [Controllers](./controllers.md)
- [Forms](./forms.md)
- [Authentication](../security/authentication.md)
- [Configuration](../getting-started/configuration.md)
