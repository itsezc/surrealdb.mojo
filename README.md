# surrealdb.mojo

Mojo SDK for SurrealDB v3 focused on CBOR-first transport performance, multi-session support, and client-side transactions.

## Features

- CBOR-first RPC for SurrealDB v3 with request/response envelope support.
- Two client entry points:
- `AsyncSurrealClient` for async workflows.
- `SurrealClient` as a blocking wrapper over the same core.
- WebSocket engine for full feature access, including:
	- multi-session workflows (`sessions`, `attach`, `detach`, `new_session`).
- client-side transactions (`begin_transaction`, `commit`, `cancel`) with `txn` context propagation.
- HTTP engine for stateless RPC calls with explicit capability gating for unsupported features.
- Typed error hierarchy for connection, protocol, RPC, query, auth, decode, and unsupported-feature failures.

## Workarounds / Limitations

- HTTP round-trips post CBOR payloads as `application/cbor` and parse RPC envelope fields (`id`, `result`, `error`).
- WebSocket round-trips use binary frames and request `Sec-WebSocket-Protocol: cbor`.
- `https://` and `wss://` are currently flagged as unsupported in this pure-Mojo transport backend pending TLS-capable upstream support.

## Requirements

- Mojo stable toolchain (pinned in `pixi.toml` to `0.26.1.x`).
- Pixi with community channels enabled (configured in `pixi.toml`).
- The integration suite needs a SurrealDB server. `scripts/run_integration.sh`
  auto-detects: it uses the local `surreal` CLI when present, otherwise falls
  back to the `docker-compose.integration.yml` fixture.

### Supported platforms

The SDK has zero non-stdlib runtime dependencies — HTTP is implemented on a
small libc-socket layer (`socket`/`connect`/`send`/`recv`/`setsockopt`/
`getaddrinfo`) via Mojo's `sys.ffi.external_call`. Tested and CI-gated on:

| Platform        | Architecture | Status |
|-----------------|--------------|--------|
| macOS           | arm64        | ✅ tested |
| Linux           | x86_64       | ✅ tested |
| Linux           | aarch64      | ✅ tested |
| Windows         | —            | ⚠️ use WSL2 (Mojo isn't published for native Windows) |

## Quickstart

```bash
pixi run check
pixi run test-unit
pixi run test-integration
```

## How To Use

### 1) Connect and inspect structured response

```mojo
from surrealdb import AsyncSurrealClient, ConnectOptions
from std.collections import Optional

fn main() raises:
    var client = AsyncSurrealClient()
    _ = client.connect(
        "ws://localhost:8000/rpc",
        ConnectOptions(
            namespace=Optional("test"),
            database=Optional("test"),
            access_token=None,
        ),
    )

    var response = client.query("SELECT * FROM person;")
    if response.is_ok():
        print("Response id:", response.id.value() if response.id else "<none>")
        print("Decoded result:", response.result.value() if response.result else "null")
    else:
        print("Query error:", response.error_message().value())
```

### 2) Build queries with QueryBuilder

```mojo
from surrealdb import AsyncSurrealClient

fn main() raises:
    var client = AsyncSurrealClient()
    _ = client.connect("ws://localhost:8000/rpc")

    var qb = client.new_query("person")
    qb.select("id, name, age")
    qb.where_clause("age >= 18")
    qb.order_by("age DESC")
    qb.limit(20)

    var response = client.query_builder(qb)
    if response.is_ok():
        print("QueryBuilder result:", response.result.value() if response.result else "null")
    else:
        print("Query failed:", response.error_message().value())
```

### 3) Use client-side transactions (WebSocket only)

```mojo
from surrealdb import AsyncSurrealClient

fn main() raises:
    var client = AsyncSurrealClient()
    _ = client.connect("ws://localhost:8000/rpc")

    var txn = client.begin_transaction()
    _ = txn.query("CREATE person:chiru CONTENT { name: 'Chiru' };")
    txn.commit()
```

### 4) Isolate work with sessions (WebSocket only)

```mojo
from surrealdb import AsyncSurrealClient

fn main() raises:
    var client = AsyncSurrealClient()
    _ = client.connect("ws://localhost:8000/rpc")

    var session = client.new_session()
    session.use("test", "test")
    _ = session.query("LET $x = 42;")
    session.close_session()
```

### 5) Blocking API (sync client)

```mojo
from surrealdb import SurrealClient

fn main() raises:
    var client = SurrealClient()
    _ = client.connect("ws://localhost:8000/rpc")
    client.use("test", "test")
    var response = client.query("SELECT * FROM person;")
    if response.is_ok():
        print("Decoded result:", response.result.value() if response.result else "null")
```

### Notes

- Use `ws://` for full SDK features (sessions, transactions, live queries).
- Use `http://` for stateless RPC calls; unsupported operations raise `UnsupportedFeatureError`.
- Current pure-Mojo transport backend does not yet support `https://` or `wss://`.
- Query responses are automatically CBOR-decoded into `response.result` for convenience.
- `response.result_raw` is still available when you need low-level bytes.

## Design highlights

- `AsyncSurrealClient` and `SurrealClient` share one core RPC/transport path.
- `AsyncSessionHandle` / `SessionHandle` wrap session-scoped RPC usage.
- `AsyncTransactionHandle` / `TransactionHandle` ensure transaction-scoped calls include `txn`.
- HTTP transport enforces feature limits (no live/sessions/transactions).
- WebSocket transport is the full-feature engine with reconnect policy knobs.

## Repository layout

- `src/surrealdb/`: SDK source package.
- `tests/unit/`: Unit tests.
- `tests/integration/`: Docker-backed e2e tests for SurrealDB v3.
