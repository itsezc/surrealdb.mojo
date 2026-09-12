# surrealdb.mojo

A Mojo SDK for SurrealDB v3 with CBOR and JSON-RPC over HTTP/HTTPS.
The TLS layer is built on a thin OpenSSL FFI; the transport itself
sits on a small libc-socket layer with no third-party Mojo
dependencies.

## Features

* CBOR-RPC (`application/cbor`) and JSON-RPC (`application/json`) over
  the same `/rpc` endpoint. Pick the wire format with
  `ConnectOptions.format = RpcFormat.CBOR | RpcFormat.JSON`.
* All four transport schemes: `http://`, `https://`, `ws://`, `wss://`.
  HTTP runs on a libc-socket layer with no third-party Mojo
  dependencies. WebSocket is an RFC 6455 implementation on the same
  socket layer. TLS for `https://` and `wss://` is backed by a thin
  OpenSSL FFI with TLS 1.2 / 1.3 handshakes, SNI, and peer certificate
  verification against the system root store by default. The
  `tls_insecure` flag on `ConnectOptions` opts out for self-signed dev
  fixtures.
* Stateful WebSocket sessions, server-side transactions
  (`begin_transaction()` / `txn.commit()` / `txn.cancel()`), and live
  notification queueing (`pop_notification()`).
* Pluggable engine model. `Engine` is a four-method trait
  (`round_trip`, `close`, `is_connected`, `capabilities`); the SDK
  ships `HttpTransport` and `WebSocketTransport`. Adding a custom
  transport is a matter of implementing the trait and wiring it into
  `ActiveEngine`.
* `AsyncSurrealClient` and `SurrealClient` with `query`, `create`,
  `update`, `upsert`, `delete`, `insert`, `select`, `merge`, `patch`,
  and `call`. WebSocket clients also get `signin`, `authenticate`,
  `invalidate`, `begin_transaction`, `commit_transaction`, and
  `cancel_transaction`. HTTP clients get `transaction_multi(stmts)`
  for atomic multi-statement transactions that fit in one request.
* Query builders: `SelectBuilder`, `CreateBuilder`, `UpdateBuilder`,
  `UpsertBuilder`, `DeleteBuilder`, `InsertBuilder`. The older
  `QueryBuilder` is kept for backwards compatibility.
* Basic and Bearer authentication via the `access_token` field on
  `ConnectOptions`. WebSocket sessions can also authenticate via the
  `signin` RPC.
* CBOR encoders and decoders for the SurrealDB tagged value types:
  `RecordId`, `Uuid`, `DateTime`, `Duration`, `Decimal`, the geometry
  family, ranges, files, and sets.
* Typed error hierarchy (`SurrealErrorKind`) covering connection,
  protocol, RPC, query, auth, decode, engine, serialization, and
  unsupported-feature failures.
* Cross-platform: tested on macOS arm64, Linux x86_64, and Linux
  aarch64. CI runs against `ubuntu-latest` and `macos-latest`.

## Roadmap

* A dedicated API for passing arbitrary CBOR bindings to `query()`.
  Today only the default `"{}"` is supported, which the SDK encodes as
  an empty CBOR map. JSON-RPC bindings accept raw JSON strings via
  `bindings_json`.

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

### Supported platforms

| Platform | Architecture | Status |
|----------|--------------|--------|
| macOS    | arm64        | tested |
| Linux    | x86_64       | tested |
| Linux    | aarch64      | tested |
| Windows  | n/a          | use WSL2; Mojo has no native Windows toolchain |

CI runs the build and full test matrix on both `ubuntu-latest` and
`macos-latest` for every push.

## Quickstart

Start a local SurrealDB (CLI or Docker, your choice):

```bash
surreal start --bind 127.0.0.1:8000 --user root --pass root memory
```

Then in a Mojo file:

```mojo
from surrealdb import AsyncSurrealClient, ConnectOptions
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

    var resp = client.query("RETURN 1 + 1;")
    if resp.is_ok():
        print("result:", resp.result.value() if resp.result else "null")
    else:
        print("error:", resp.error_message().value())
```

Run it:

```bash
pixi run mojo run -I src yourfile.mojo
```

## HTTPS

The SDK can talk to SurrealDB over TLS through OpenSSL. The TLS code
sits behind a comptime gate so that `mojo run` invocations without
HTTPS keep working with no OpenSSL on the system.

To use HTTPS, build your program with `mojo build`, define the `HTTPS`
flag, and link against `libssl` and `libcrypto` from the pixi
environment:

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

In the program itself the URL scheme is the only switch:

```mojo
from surrealdb import AsyncSurrealClient, ConnectOptions
from std.collections import Optional


def main():
    var client = AsyncSurrealClient()
    _ = client.connect(
        "https://db.example.com/rpc",
        ConnectOptions(
            namespace=Optional(String("prod")),
            database=Optional(String("app")),
            access_token=Optional(String("Bearer eyJhbGciOi...")),
        ),
    )
    var resp = client.query("SELECT * FROM person LIMIT 5;")
```

Certificates are validated against the system root store by default.
For self-signed dev fixtures, set `tls_insecure=True` on
`ConnectOptions`:

```mojo
ConnectOptions(
    namespace=Optional(String("test")),
    access_token=Optional(String("Basic cm9vdDpyb290")),
    tls_insecure=True,  # never use in production
)
```

If you try to use an `https://` URL without `-D HTTPS=1`, the SDK
raises `ConnectionError` with the build flags you need.

## Wire format: CBOR or JSON

Both protocols use the same `/rpc` endpoint and the same SurrealDB RPC
methods. The SDK ships codecs for both and picks one via
`ConnectOptions.format`:

```mojo
from surrealdb import AsyncSurrealClient, ConnectOptions, RpcFormat
from std.collections import Optional


def main():
    var client = AsyncSurrealClient()
    _ = client.connect(
        "http://localhost:8000/rpc",
        ConnectOptions(
            namespace=Optional(String("test")),
            database=Optional(String("test")),
            access_token=Optional(String("Basic cm9vdDpyb290")),
            format=RpcFormat.JSON,  # or RpcFormat.CBOR (default)
        ),
    )
    var resp = client.query("RETURN 1 + 1;")
```

Switching `format` swaps the `Content-Type` / `Accept` headers
(`application/json` vs `application/cbor`) and the codec used to encode
and decode the RPC envelope. Everything else stays the same.

CBOR is the default because it is what the SurrealDB server uses
internally and the most compact on the wire. JSON is useful when you
want to eyeball traffic in DevTools, match the SurrealDB JavaScript v2
SDK behaviour, or proxy through a JSON-only gateway.

## Engines

The transport is pluggable. `Engine` is a four-method trait that lives
in `surrealdb.transport.engine_trait`:

```mojo
trait Engine:
    fn round_trip(mut self, payload: List[UInt8]) raises -> List[UInt8]:
        ...
    fn close(mut self):
        ...
    fn is_connected(self) -> Bool:
        ...
    fn capabilities(self) -> EngineCapabilities:
        ...
```

The SDK ships two implementations:

* `HttpTransport` (HTTP/1.1, plus HTTPS when built with `-D HTTPS=1`).
* `WebSocketTransport` (currently stubbed; raises
  `UnsupportedFeatureError` on `connect`).

The client picks one based on the URL scheme via `ActiveEngine`, which
is a tagged union that holds whichever engine is active. To add a new
transport (a custom proxy, a unix-socket engine, a fake-server engine
for tests), implement the trait, then extend `ActiveEngine` to carry
the new kind and the matching `EngineCapabilities` set.

`EngineCapabilities` is how engines declare which RPC features they
support (live queries, server-side sessions, server-side transactions,
the API endpoint). The client checks these flags before issuing
requests, so an HTTP-only engine reports `live_queries=False` and the
SDK raises `UnsupportedFeatureError` instead of sending a request the
server would reject.

## WebSocket and transactions

WebSocket connections work the same way as HTTP from the caller side
but unlock the stateful features SurrealDB offers: authenticated
sessions, server-side transactions that span multiple requests, and
live-query notifications delivered out-of-band.

```mojo
from surrealdb import AsyncSurrealClient, CborCodec, ConnectOptions
from std.collections import Optional, List


def main():
    var client = AsyncSurrealClient()
    _ = client.connect(
        "ws://localhost:8000/rpc",
        ConnectOptions(
            namespace=Optional(String("test")),
            database=Optional(String("test")),
        ),
    )

    # Authenticate via the `signin` RPC. The credentials map is encoded
    # as a CBOR object {"user": "root", "pass": "root"}.
    var codec = CborCodec()
    var pairs = List[Tuple[String, List[UInt8]]]()
    pairs.append(Tuple(String("user"), codec.encode_text("root")))
    pairs.append(Tuple(String("pass"), codec.encode_text("root")))
    _ = client.signin(codec.encode_map(pairs))
    client.use("test", "test")

    # Session-based transaction: BEGIN, do work, COMMIT.
    var txn = client.begin_transaction()
    _ = txn.query("CREATE person:alice SET age = 30;")
    _ = txn.query("CREATE person:bob   SET age = 31;")
    txn.commit()
```

For HTTPS / WSS endpoints, build with the `-D HTTPS=1` flag described
in the [HTTPS](#https) section. `wss://` URLs route through the same
OpenSSL FFI as `https://`.

For HTTP clients that don't have a stateful session, the SDK exposes
`transaction_multi(stmts)`, which wraps the supplied statements in
`BEGIN TRANSACTION;` / `COMMIT TRANSACTION;` and sends them as a
single atomic query:

```mojo
var stmts = List[String]()
stmts.append("CREATE car:a SET wheels = 4;")
stmts.append("CREATE car:b SET wheels = 4;")
var resp = client.transaction_multi(stmts)
```

Live query notifications arrive on the WebSocket out of band. The
transport queues them as they come in; pull them out with
`pop_notification(query_id)` (filter by id) or
`pop_any_notification()` (FIFO across all queries).

## Authentication

The HTTP transport puts whatever you pass in `access_token` into the
`Authorization` header. If the value already starts with `Bearer `,
`Basic `, or `Digest `, it's passed through verbatim. Otherwise the SDK
assumes it's a raw JWT and prepends `Bearer `.

```mojo
# Basic auth (root user, dev fixtures)
ConnectOptions(access_token=Optional(String("Basic cm9vdDpyb290")))

# JWT from a previous signin()
ConnectOptions(access_token=Optional(String("Bearer eyJhbGciOi...")))
```

The `Surreal-NS` and `Surreal-DB` headers are sent automatically when
`namespace` and `database` are set on `ConnectOptions`.

## Running queries

`AsyncSurrealClient.query()` returns an `RpcResponse`:

```mojo
var resp = client.query("SELECT * FROM person WHERE age > 18;")

if resp.is_ok():
    # CBOR-decoded text representation for convenience
    if resp.result:
        print(resp.result.value())
    # Raw CBOR bytes if you need them
    print("bytes:", len(resp.result_raw))
else:
    print("code:", resp.error_code().value())
    print("message:", resp.error_message().value())
```

Convenience methods that wrap common statements:

```mojo
client.create("person", '{ "name": "Chiru", "age": 30 }')
client.select("person:chiru")
client.update("person:chiru", '{ "age": 31 }')
client.delete("person:chiru")
client.insert("person", '[{ "name": "Alice" }, { "name": "Bob" }]')
```

## Query builders

Each builder is `Copyable` and `Movable`, so you can chain calls or pass
them around:

```mojo
var qb = client.select_builder("person")
    .fields("id, name, age")
    .where_clause("age >= 18")
    .order_by("age DESC")
    .limit(20)

var resp = client.query_select(qb)
```

Available builders: `SelectBuilder`, `CreateBuilder`, `UpdateBuilder`,
`UpsertBuilder`, `DeleteBuilder`, `InsertBuilder`. The older
`QueryBuilder` is kept for backwards compatibility.

## Blocking client

`SurrealClient` is a thin synchronous wrapper around
`AsyncSurrealClient` with the same surface:

```mojo
from surrealdb import SurrealClient

def main():
    var client = SurrealClient()
    _ = client.connect("http://localhost:8000/rpc")
    client.use("test", "test")
    var resp = client.query("SELECT * FROM person;")
```

## Errors

All transport and protocol failures raise Mojo `Error` values whose
messages carry a typed prefix from `SurrealErrorKind`:

```
ConnectionError(-1): tcp connect failed to localhost:8000
ProtocolError(-1): http response has no header terminator
UnsupportedFeatureError(-1): websocket transport is not available in v1; use the http engine
```

The kinds live in `surrealdb.errors.SurrealErrorKind` and the helper
functions (`fail_connection`, `fail_protocol`, etc.) are exported in
case you want to raise SDK-shaped errors from your own code.

## Development

```bash
pixi run check                    # build and produce build/surrealdb.mojopkg
pixi run test-unit                # unit tests
pixi run test-integration         # HTTP integration tests against a local SurrealDB
pixi run test-integration-https   # HTTPS integration tests with a self-signed cert
pixi run bench                    # CBOR benchmark
pixi run fmt                      # mojo format
```

`scripts/run_integration.sh` uses a local `surreal` CLI if one is on
your `PATH`, and falls back to the Docker Compose fixture otherwise.
`scripts/run_integration_https.sh` generates a fresh self-signed
certificate, boots SurrealDB with `--web-crt`/`--web-key`, builds the
HTTPS test binary against OpenSSL from the pixi environment, and runs
it against `https://127.0.0.1:8443`.

## Repository layout

```
src/surrealdb/
  client/         AsyncSurrealClient, SurrealClient, session/txn handles
  transport/      HTTP engine, libc socket layer, WS stub
  cbor/           Codec, value encoder, value decoder, tag constants
  rpc/            RpcMethod constants, RequestBuilder
  value/          Tagged value types (RecordId, Uuid, DateTime, geometry, ...)
  errors.mojo     Error kinds and raise helpers
  events.mojo     EventLog for diagnostic events
  query_builder.mojo
  types.mojo      ClientOptions, ConnectOptions, RpcRequest, RpcResponse
tests/unit/       Unit tests
tests/integration/  End-to-end tests against a live SurrealDB
scripts/          Integration runner
```

## Spectron client

This repository also ships `spectron`, a typed Mojo client for the
[Spectron](https://github.com/surrealdb/spectron) knowledge and memory API.
It is a hand-written verb-tree facade over the REST surface, compatible with
the TypeScript and Python reference clients, and built on the same socket and
TLS transport as the SurrealDB SDK so it adds no third-party dependency. It
covers the memory verbs (`remember`, `recall`, `forget`, `chat`), the
introspection verbs (`consolidate`, `reflect`, `elaborate`, `query_context`,
`audit`, `inspect`, `state`, `profile`, `whoami`, `health`), and the resource
namespaces (`documents`, `sessions`, `entities`, `scopes`, `principals`,
`keys`, `traces`, `lifecycle`), with `on_behalf_of` delegation on every call.

```mojo
from spectron import Spectron
from std.collections import Optional


def main():
    var memory = Spectron("acme-prod", api_key=Optional(String("sk-...")))
    _ = memory.remember("I work at Acme as CTO")
    var hits = memory.recall("what do I do at Acme")
    print(hits.tier, len(hits.hits))
```

See [`src/spectron/README.md`](src/spectron/README.md) for the full surface,
scope semantics, streaming chat, management client, retries, and errors. Build
and test it with:

```bash
pixi run check-spectron
pixi run mojo run -I src tests/unit/test_spectron.mojo
```

## Compatibility

```
SurrealDB:  3.X
Mojo:       >= 0.26.1.0, < 0.26.2.0
```
