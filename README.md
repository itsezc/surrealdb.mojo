# surrealdb.mojo

A Mojo SDK for SurrealDB v3. CBOR over HTTP, no third-party runtime
dependencies.

## Features

* `http://` connections to SurrealDB 3.x against the `/rpc` endpoint
  using `application/cbor`.
* Libc-socket HTTP transport built into the SDK.
* `AsyncSurrealClient` and `SurrealClient` with `query`, `create`,
  `update`, `upsert`, `delete`, `insert`, `select`, `merge`, `patch`,
  and `call`.
* Query builders: `SelectBuilder`, `CreateBuilder`, `UpdateBuilder`,
  `UpsertBuilder`, `DeleteBuilder`, `InsertBuilder`. The older
  `QueryBuilder` is kept for backwards compatibility.
* Basic and Bearer authentication via the `access_token` field on
  `ConnectOptions`.
* CBOR encoders and decoders for the SurrealDB tagged value types:
  `RecordId`, `Uuid`, `DateTime`, `Duration`, `Decimal`, the geometry
  family, ranges, files, and sets.
* Typed error hierarchy (`SurrealErrorKind`) covering connection,
  protocol, RPC, query, auth, decode, engine, serialization, and
  unsupported-feature failures.
* Cross-platform: tested on macOS arm64, Linux x86_64, and Linux
  aarch64. CI runs against `ubuntu-latest` and `macos-latest`.

## Roadmap

* WebSocket transport (`ws://`). Until this lands, calling the WS engine
  raises `UnsupportedFeatureError`.
* Live queries, server-side sessions, and server-side transactions.
  These depend on the WebSocket transport.
* `https://` and `wss://`. The libc-socket layer needs TLS support
  first.
* A dedicated API for passing arbitrary CBOR bindings to `query()`.
  Today only the default `"{}"` is supported, which the SDK encodes as
  an empty CBOR map.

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
pixi run check              # build and produce build/surrealdb.mojopkg
pixi run test-unit          # 66 unit tests
pixi run test-integration   # starts SurrealDB locally and runs the integration suite
pixi run bench              # CBOR benchmark
pixi run fmt                # mojo format
```

`scripts/run_integration.sh` will use a local `surreal` CLI if you have
one on your `PATH`, and fall back to the Docker Compose fixture
otherwise.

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

## Compatibility

```
SurrealDB:  3.X
Mojo:       >= 0.26.1.0, < 0.26.2.0
```
