# surrealdb.mojo

> [!WARNING]
> **Experimental.** This SDK talks to SurrealDB 3.x and 4.0 over HTTP and
> WebSocket, and is tested against the latest 3.x release and the nightly
> build. Its API will change without notice, it does not cover everything
> the official SDKs do, and it is not supported for production use.

A Mojo SDK for SurrealDB with CBOR and JSON RPC over HTTP(S) and
WebSocket. The transport sits on a small libc-socket layer with no
third-party Mojo dependencies; TLS goes through a thin OpenSSL FFI.

## What works

* CBOR (default) and JSON RPC over `http://`, `https://`, `ws://` and
  `wss://`. Pick the wire format with `ConnectOptions.format`.
* A `Value` type for everything SurrealDB returns and accepts: none,
  null, booleans, integers, floats, decimals, strings, bytes, durations,
  datetimes, UUIDs, tables, record ids, ranges, files, geometries,
  arrays, sets and objects, plus SurrealDB 4.0's sized numbers (`i8`
  to `u64`, `f16`, `f32`). Results decode into `Value`; query
  variables and record data are sent as `Value`s. Futures (CBOR tag
  15) are not decoded; SurrealDB 3.x and 4.0 don't send them.
* Queries with bound variables, and `create`, `select`, `update`,
  `upsert`, `merge`, `patch`, `delete` and `insert`. Targets are escaped
  and record data is bound as a variable, never spliced into the query.
* Authentication: `signin`, `signup`, `authenticate` and `invalidate`,
  plus a token or Basic credentials in `ConnectOptions.access_token`.
  Over HTTP, where every request stands alone, the SDK resends the
  token, namespace, database and variables (`set`/`unset`) with each
  request.
* WebSocket sessions (`new_session()`), live queries
  (`live_query()`, `next_notification()`, `kill()`), and calls to
  `DEFINE API` endpoints (`api()`).
* Transactions, sent as a single `BEGIN ... COMMIT` query: either
  `transaction_multi(statements)`, or a handle from
  `begin_transaction()` that buffers statements until `commit()`.

Not supported: the embedded engine and gRPC (both waiting on a shared C
ABI), reconnecting after a dropped WebSocket, refresh tokens, and
server-side transactions spanning several requests.

## Install

The project uses [pixi](https://pixi.sh/) to manage the Mojo toolchain.
The only runtime dependency is Mojo itself (pinned to `0.26.1.x`).

```bash
git clone https://github.com/surrealdb/surrealdb.mojo
cd surrealdb.mojo
pixi install
```

To use it from your own project, vendor `src/surrealdb` into your Mojo
package path, or build it into a `.mojopkg`:

```bash
pixi run check     # produces build/surrealdb.mojopkg
```

Mojo is published for Linux x86_64, Linux aarch64 and macOS arm64; on
Windows, use WSL2. CI builds and runs the tests on Linux x86_64
(`ubuntu-latest`) and macOS arm64 (`macos-latest`); Linux aarch64 is
supported by the pixi environment but not tested in CI.

## Quickstart

Start a local SurrealDB:

```bash
surreal start --bind 127.0.0.1:8000 --user root --pass root memory
```

Then in a Mojo file:

```mojo
from surrealdb import AsyncSurrealClient, ConnectOptions, Value
from std.collections import Optional


def main():
    var client = AsyncSurrealClient()
    _ = client.connect(
        "http://localhost:8000/rpc",
        ConnectOptions(
            namespace=Optional(String("test")),
            database=Optional(String("test")),
            access_token=Optional(String("Basic cm9vdDpyb290")),  # root:root
        ),
    )

    # A new server has no namespaces or databases.
    _ = client.query("DEFINE NAMESPACE IF NOT EXISTS test; DEFINE DATABASE IF NOT EXISTS test;")

    var vars = Value.object()
    vars.put("name", String("Tobie"))
    vars.put("age", 30)
    # take(i) is the result of statement i; it raises if that statement
    # failed.
    var person = client.query("CREATE person CONTENT { name: $name, age: $age };", vars).take(0)
    print(person[0]["name"].as_string())   # Tobie
    print(person[0].to_string())           # SurrealQL text of the record
```

Run it:

```bash
pixi run mojo run -I src yourfile.mojo
```

## Values

`Value` holds any SurrealDB value. Build one with a constructor or an
implicit conversion, read it with the `as_*` accessors (which raise on
the wrong kind), and render it as SurrealQL with `to_string()`:

```mojo
from surrealdb import Duration, RecordId, Uuid, Value, ValueKind

var obj = Value.object()
obj.put("id", Value(RecordId("person", "tobie")))
obj.put("ttl", Value(Duration(90, 0)))
obj.put("tags", Value.array())
obj.put("owner", Value(Uuid.v4()))

if obj["ttl"].kind == ValueKind.DURATION:
    print(obj["ttl"].to_string())          # 1m30s
```

Sized numbers are their own kinds (`ValueKind.U8`, `ValueKind.F32` and so
on). Build one with `Value.sized_int(ValueKind.U8, 5)`,
`Value.sized_float(ValueKind.F32, 1.5)` or, for a u64 above `Int.MAX`,
`Value.u64(n)`. `as_int()` and `as_float()` read them as plain numbers,
and `as_u64()` reads any u64. A `5u8` and a `5` are different `Value`s,
though the server compares them equal.

Over CBOR every type round-trips exactly. JSON has no type tags:
results come back as plain JSON types (a record id or datetime as a
string), and query variables and CRUD data may only hold null, booleans,
numbers, strings, arrays and objects. Anything else, including NONE,
raises a `SerializationError`; use CBOR (the default) to send typed
values.

## Running queries

`query()` returns an `RpcResponse`. `take(i)` gives the result of
statement `i` as a `Value` and raises with the server's message if the
statement failed; `value()` gives the whole RPC result; a failed RPC
raises from both.

```mojo
var bindings = Value.object()
bindings.put("min", 18)
var resp = client.query("SELECT * FROM person WHERE age > $min;", bindings)
for person in resp.take(0).items():
    print(person["name"].as_string())
```

The CRUD helpers take a target and data as `Value`s, or as text (a table
name, and JSON):

```mojo
_ = client.create(Value(RecordId("person", "chiru")), data)
_ = client.select(Value(RecordId("person", "chiru")))
_ = client.update(Value(RecordId("person", "chiru")), '{ "age": 31 }')
_ = client.delete(Value(RecordId("person", "chiru")))
_ = client.insert("person", '[{ "name": "Alice" }, { "name": "Bob" }]')
```

A plain string target is always a table name, never a record id, even when
it contains a colon: a table can legitimately be named `person:chiru`, so
`client.select("person:chiru")` selects from that table and not from the
record `chiru` in `person`. Pass a `RecordId` (or `Value.record_id(table,
key)` for an integer, UUID or other key) to target a record.

## Query builders

`SelectBuilder`, `CreateBuilder`, `UpdateBuilder`, `UpsertBuilder`,
`DeleteBuilder` and `InsertBuilder` build statements as text:

```mojo
var qb = client.select_builder("person")
    .fields("id, name, age")
    .where_clause("age >= 18")
    .order_by("age DESC")
    .limit(20)

var resp = client.query_select(qb)
```

Targets and JSON data (`content`, `merge`, `patch`, `replace`,
`values`) are escaped. `fields`, `where_clause`, `order_by`, `fetch`,
both arguments of `set_field`, and the legacy `QueryBuilder`'s `select`,
`where_clause` and `order_by` are inserted as written: never pass user
input to them; use a query with bound variables instead.

## WebSocket, sessions and live queries

A `ws://` or `wss://` URL keeps one connection open. `signin` takes the
credentials already encoded in the wire format:

```mojo
from surrealdb import AsyncSurrealClient, CborCodec, ConnectOptions, LiveAction
from std.collections import Optional, List


def main():
    var client = AsyncSurrealClient()
    _ = client.connect("ws://localhost:8000/rpc")

    var codec = CborCodec()
    var creds = List[Tuple[String, List[UInt8]]]()
    creds.append(Tuple(String("user"), codec.encode_text("root")))
    creds.append(Tuple(String("pass"), codec.encode_text("root")))
    _ = client.signin(codec.encode_map(creds))
    client.use("test", "test")

    var id = client.live_query("person")
    _ = client.query("CREATE person:alice SET age = 30;")

    # Waits up to 5 seconds. Notifications that arrive while other calls
    # wait for their responses are queued, not lost.
    var n = client.next_notification(5000, Optional(id))
    if n and n.value().action == LiveAction.CREATE:
        print(n.value().record.to_string(), n.value().result.to_string())
    client.kill(id)
```

There are no background threads: notifications are read from the
socket when you call `next_notification()` (a negative timeout waits
indefinitely, 0 only returns what has arrived) or `poll_notifications()`,
or while another request waits for its response.

`new_session()` starts another session on the same connection, with its
own authentication, namespace, database and variables. Copies of a
client and its session handles share one connection.

## Transactions

SurrealDB runs each `query` call in its own transaction, so a
transaction has to be sent as one query. `transaction_multi` wraps a
list of statements in `BEGIN TRANSACTION; ... COMMIT TRANSACTION;`:

```mojo
var stmts = List[String]()
stmts.append("CREATE car:a SET wheels = 4;")
stmts.append("CREATE car:b SET wheels = 4;")
var resp = client.transaction_multi(stmts)
```

`begin_transaction()` returns a handle that buffers statements (and
their variables) and sends them the same way on `commit()`; `cancel()`
drops them. Nothing reaches the server before `commit()`, so results
are only available from the response `commit()` returns.

## HTTPS and WSS

TLS sits behind a compile-time flag so that programs without it need no
OpenSSL. Build with `-D HTTPS=1` and link `libssl` and `libcrypto` from
the pixi environment:

```bash
PIXI_ENV=$(pwd)/.pixi/envs/default
pixi run mojo build -I src -o app \
  -D HTTPS=1 \
  -Xlinker -L$PIXI_ENV/lib \
  -Xlinker -lssl -Xlinker -lcrypto \
  yourfile.mojo

DYLD_LIBRARY_PATH=$PIXI_ENV/lib ./app  # macOS
LD_LIBRARY_PATH=$PIXI_ENV/lib ./app    # Linux
```

Then use an `https://` or `wss://` URL. Certificates are checked against
the system root store; `tls_insecure=True` on `ConnectOptions` turns
that off for self-signed development certificates (never in
production). Without `-D HTTPS=1`, those URLs raise `ConnectionError`
naming the flags to add.

## Authentication over HTTP

`access_token` goes into the `Authorization` header. A value starting
with `Bearer `, `Basic ` or `Digest ` is sent as is; anything else is
taken for a JWT and sent as `Bearer <token>`. After `signin`, `signup`
or `authenticate`, the client sends the new token instead, and `use()`
changes the `Surreal-NS` and `Surreal-DB` headers.

## Wire format

`ConnectOptions.format` is `RpcFormat.CBOR` (default) or
`RpcFormat.JSON`. CBOR keeps every SurrealDB type intact. JSON is easier
to read on the wire but loses the types, as described under
[Values](#values).

With CBOR the SDK offers `cbor.2`, the dialect SurrealDB 4.0 adds for
the sized numbers, and falls back to plain `cbor` on older servers. Over
WebSocket it offers both subprotocols in the handshake. Over HTTP it sends
one `version` request with `Accept: application/cbor; v=2` and reads the
reply's Content-Type; if the server can't be reached at `connect()`, it
asks before the first request instead. `client.wire_format()` returns
the result: `"cbor.2"`, `"cbor"` or `"json"`. Plain `cbor` and JSON carry
sized numbers widened: as an int, a float, or a decimal for a u64 above
`Int.MAX`.

The decoder is as strict as SurrealDB 4.0's. It refuses the text-form
tags 0, 9 and 13 (the SDK sends tags 12, 37 and 14 instead, which
every server since 1.5.0 reads), integers outside i64, duplicate map keys,
and tag 6 around anything but null.

## Engines

`ActiveEngine` holds the engine for the URL scheme: `HttpTransport` or
`WebSocketTransport`. Each reports `EngineCapabilities`, and the client
raises `UnsupportedFeatureError` rather than sending a request the
engine can't serve, such as a live query over HTTP. A new engine
implements the `Engine` trait in `surrealdb.transport.engine_trait` and
is added to `ActiveEngine`.

## Errors

Failures raise Mojo `Error`s whose message starts with a kind from
`SurrealErrorKind`:

```
ConnectionError(-1): tcp connect failed to localhost:8000
RpcError(-1): There was a problem with the database: ... (code -32000)
```

Connection, RPC, authentication and unsupported-feature failures are
raised this way, through the `fail_*` helpers in `surrealdb.errors`.
Other errors are plain `Error`s without a kind: a `Value` accessor
called on the wrong kind (`as_int()` on a string), and malformed JSON,
CBOR or UUID input.

## Development

```bash
pixi run check                    # build build/surrealdb.mojopkg
pixi run test-unit                # unit tests
pixi run test-integration         # HTTP and WebSocket tests against a local SurrealDB
pixi run test-integration-https   # HTTPS tests with a self-signed certificate
pixi run -e conformance test-conformance   # surrealdb-protocol CBOR test vectors
pixi run bench                    # CBOR benchmark
pixi run fmt                      # mojo format
```

`scripts/run_integration.sh` starts the `surreal` binary named by
`$SURREAL_BIN` (or on your `PATH`) on `$SURREAL_PORT` (default 8000),
and falls back to the Docker Compose fixture (`$SURREAL_IMAGE`)
otherwise. To run the tests against a server that is already running,
set `SURREAL_HOST`:

```bash
SURREAL_HOST=127.0.0.1:8000 pixi run mojo run -I src tests/integration/test_http_ws.mojo
```

`test-conformance` runs the CBOR test vectors of
[surrealdb-protocol](https://github.com/surrealdb/surrealdb-protocol)
v0.14.0 (`spec/vectors/cbor.yaml` and `cbor2.yaml`) through the codec, as
plain `cbor` and as `cbor.2`. `scripts/run_conformance.sh` clones the
pinned tag into `build/` at test time, so the vectors aren't copied into
this repository, and bun converts the YAML for the Mojo runner. Vectors
the SDK doesn't pass yet are listed in
`tests/conformance/known_failures.txt`. The cbor.2 integration checks are
skipped when the server answers in plain `cbor`.

## Repository layout

```
src/surrealdb/
  client/         AsyncSurrealClient, SurrealClient, session and transaction handles
  transport/      HTTP and WebSocket engines, socket and TLS layers
  cbor/           CBOR codec and Value encoding
  json/           JSON codec and Value encoding
  value/          Value and the SurrealDB value types
  live/           Live query notifications
  rpc/            RPC method names and request builder
  errors.mojo     Error kinds and raise helpers
  query_builder.mojo
  types.mojo      ConnectOptions, RpcRequest, RpcResponse
tests/unit/       Unit tests
tests/integration/  Tests against a running SurrealDB
tests/conformance/  surrealdb-protocol test vector runner
scripts/          Integration and conformance runners
```

## Compatibility

```
SurrealDB:  >= 3.0.0, < 5.0.0 (tested: 3.3.4 and nightly)
Mojo:       >= 0.26.1.0, < 0.26.2.0
```
