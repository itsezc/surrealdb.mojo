# surrealdb.memory

A typed Mojo client for the [SurrealDB Agent Memory](https://surrealdb.com/agent-memory)
API -- the same surface as the `@surrealdb/memory` npm package. The wire shapes
track the OpenAPI specs (`doc/spec/enduser.swagger.json` and
`management.swagger.json`), which are the authoritative contract where the
reference clients disagree.

The client is a hand-written verb-tree facade: callers work in terms of
`remember`, `recall`, `forget`, `chat`, and `documents().upload`, not raw
endpoint URLs. It sits on the same libc-socket and OpenSSL transport the
SurrealDB SDK ships, so it adds no third-party dependency.

## Quickstart

```mojo
from surrealdb.memory import AgentMemory
from std.collections import Optional


def main() raises:
    var memory = AgentMemory(
        "acme-prod",
        api_key=Optional(String("sk-...")),  # or set AGENT_MEMORY_API_KEY
    )

    _ = memory.remember("I work at Acme as CTO")

    var hits = memory.recall("what do I do at Acme")
    print(hits.tier, len(hits.hits))
    for i in range(len(hits.hits)):
        print(hits.hits[i].score, hits.hits[i].text)

    var reply = memory.chat("what's my role?")
    print(reply.reply)
```

The API key is read from the `AGENT_MEMORY_API_KEY` environment variable when it
is not passed to the constructor. Authentication follows the OpenAPI security
scheme `{type: http, scheme: bearer}`, i.e. an `Authorization: Bearer <key>`
header. Keys have the form `sp-{id}-{secret}` and are shown once, at mint or
rotate time.

## End-user surface

| Method | Endpoint |
| --- | --- |
| `remember(text, ...)` | `POST /api/v1/{context}/facts` |
| `remember_triples(triples_json, ...)` | `POST /api/v1/{context}/facts` (`infer=triples`) |
| `remember_many(messages, ...)` | `POST /api/v1/{context}/facts/batch` |
| `recall(query, ...)` | `POST /api/v1/{context}/query` |
| `forget(query, purge=False)` | `POST /api/v1/{context}/forget` |
| `chat(message, ...)` | `POST /api/v1/{context}/chat` |
| `chat_stream(message, ...)` | `POST /api/v1/{context}/chat` (SSE) |
| `consolidate(...)` | `POST /api/v1/{context}/consolidate` |
| `reflect(query, persist?)` | `POST /api/v1/{context}/reflect` |
| `elaborate(...)` | `POST /api/v1/{context}/elaborate` |
| `query_context(query, ...)` | `POST /api/v1/{context}/context` |
| `audit(...)` | `GET /api/v1/{context}/audit` |
| `inspect(reference, ...)` | `GET /api/v1/{context}/inspect` |
| `state()` | `GET /api/v1/{context}/state` |
| `profile()` | `GET /api/v1/{context}/profile` |
| `whoami()` | `GET /api/v1/{context}/me` |
| `health()` | `GET /api/v1/health` |

`recall` returns a `QueryResult` (`tier`, `query_ms`, `hits`, `seed_entities`,
`classification_kind`, and the full `raw` tree). `remember` returns a
`FactsResult`; `chat` returns a `ChatResult`; `consolidate`, `reflect`,
`elaborate`, `query_context`, `whoami` return their own typed results; `state`
and `profile` keep the nested families on the parsed `raw` tree; `inspect` and
`health` return a parsed `JsonValue`. Every typed view keeps the parsed `raw`
JSON tree so a caller can read fields the typed surface does not lift.

### Delegation

Every method takes an optional `on_behalf_of` argument, sent as the
`X-Spectron-On-Behalf-Of` header. A supervisor-tier key can act on behalf of an
agent principal (`principal:<id>` or a bare `<id>`):

```mojo
_ = memory.recall("status", on_behalf_of=Optional(String("principal:planner")))
```

### Resource namespaces

Beyond the verbs, the client exposes the full resource surface through
namespace accessors. Namespace reads return a parsed `JsonValue` tree;
`documents().upload` and `documents().reprocess` return the typed
`UploadResult`.

```mojo
var doc = memory.documents().upload("returns.pdf", bytes, content_type="application/pdf")
var chunks = memory.documents().chunks(doc.id, page=Optional(0), page_size=Optional(50))
var kw = memory.documents().keywords().search("refunds", k=Optional(10))

var session = memory.sessions().create(scope=scope)
var turns = memory.sessions().turns("sess:1", limit=Optional(20))

var ent = memory.entities().get("Person", "alex")
var hist = memory.entities().history("Person", "alex", "role")

var verbs = List[String](); verbs.append("read")
_ = memory.principals().grant("agent:planner", "org/acme", verbs)
_ = memory.keys().create(name=Optional(String("planner")), ttl_seconds=Optional(86400))
_ = memory.traces().stats()
_ = memory.lifecycle().fsck(check=Optional(String("duplicates")))
```

| Namespace | Methods |
| --- | --- |
| `documents()` | `upload`, `get`, `delete`, `list`, `query`, `fetch_raw`, `reprocess`, `recompute_links`, `chunks`, `keywords()` |
| `documents().keywords()` | `list`, `get`, `search`, `for_document` |
| `sessions()` | `create`, `delete`, `context`, `turns` |
| `entities()` | `list`, `get`, `delete`, `history` |
| `scopes()` | `register`, `list`, `delete`, `forget` |
| `principals()` | `list`, `get`, `grant`, `revoke`, `effective` |
| `keys()` | `create`, `list`, `delete`, `rotate` |
| `traces()` | `list`, `get`, `stats` |
| `lifecycle()` | `decay`, `expire`, `fsck` |

### Scope

Scope is a **DNF selector**: an OR of conjunctive clauses, where each clause is
a list of slash-paths *all* of which a reader must cover.

```
[["team/a"], ["team/b", "clearance/secret"]]
  ==  team/a  OR  (team/b AND clearance/secret)
```

Writes anchor with `scopes`; reads narrow with `lens`, which can only ever
reduce what is visible (an out-of-region lens returns no rows rather than a
403). Build selectors with the helpers rather than by hand:

```mojo
from surrealdb.memory import scope_all, scope_any, scope_one, scope_path

# one path
_ = memory.remember("Prefers dark mode", scope=scope_one("org/acme"))

# a reader covering either path matches
var either = List[String]()
either.append("team/eng")
either.append(scope_path("user", "tobie"))   # "user/tobie"
_ = memory.remember("...", scope=scope_any(either))

# a reader must cover both
var both = List[String]()
both.append("team/b")
both.append("clearance/secret")
_ = memory.remember("...", scope=scope_all(both))
```

Selectors are normalised before they go on the wire: de-duplication within each
clause preserving first-seen order, empty strings dropped, and clauses that
empty out removed. An empty selector omits the field, which means the key's
default write region.

> Earlier revisions of this client sent a flat `scope: ["team/eng"]`. The
> current API takes the nested `scopes` form above.

### Streaming chat

The client is synchronous, so `chat_stream` reads the whole Server-Sent Events
response to completion and returns the frames as an ordered `List[ChatChunk]`.
`assemble_reply` concatenates the deltas:

```mojo
from surrealdb.memory import assemble_reply

var chunks = memory.chat_stream("summarise what you know about me")
print(assemble_reply(chunks))
```

### Documents

```mojo
var bytes = read_file_bytes("returns.pdf")  # your own loader
var doc = memory.documents().upload(
    "returns.pdf", bytes, content_type="application/pdf"
)
print(doc.id, doc.status)  # e.g. "doc:...", "queued"
```

## Management surface

`MemoryManagement` is the control-plane client. It targets
`/api/v1/contexts/...` and requires a management-tier key. Context and key
bodies vary more than the end-user surface, so reads return a parsed
`JsonValue` tree and config updates accept a raw JSON fragment.

```mojo
from surrealdb.memory import AgentMemoryManagement
from std.collections import Optional


def main() raises:
    var admin = MemoryManagement(api_key=Optional(String("mgmt-...")))
    _ = admin.create_context(
        "acme-prod",
        "acme",
        "prod",
        config_json=Optional(String('{"token_limit":1000000}')),
    )
    _ = admin.update_context("acme-prod", '{"models":{"response":"gpt-4o"}}')
    var key = admin.create_key("acme-prod", "planner", ttl_seconds=Optional(86400))
```

| Method | Endpoint |
| --- | --- |
| `create_context(id, namespace, database, config_json?)` | `POST /api/v1/contexts/{id}` |
| `list_contexts()` | `GET /api/v1/contexts` |
| `get_context(id)` | `GET /api/v1/contexts/{id}` |
| `update_context(id, config_patch_json)` | `PATCH /api/v1/contexts/{id}` |
| `delete_context(id)` | `DELETE /api/v1/contexts/{id}` |
| `list_keys(id)` | `GET /api/v1/contexts/{id}/keys` |
| `create_key(id, name, ttl_seconds?)` | `POST /api/v1/contexts/{id}/keys/{name}` |
| `delete_key(id, name)` | `DELETE /api/v1/contexts/{id}/keys/{name}` |

## Retries and idempotency

Idempotent reads (`GET`) and the marked writes (`/facts`, `/facts/batch`) retry
on transient failures (408, 429, 5xx, and connection errors) with capped
exponential backoff. Those writes carry an `Idempotency-Key` derived from
`sha256(METHOD \0 path \0 body \0 time-bucket)`, rendered as lowercase hex, so a
retry that lands in the same bucket collapses onto the first attempt
server-side. Tune the behaviour with a `RetryPolicy`:

```mojo
from surrealdb.memory import AgentMemory, RetryPolicy
from std.collections import Optional

var memory = AgentMemory(
    "acme-prod",
    api_key=Optional(String("sk-...")),
    retry=RetryPolicy(max_attempts=5, base_ms=200, max_ms=4000, bucket_seconds=30),
)
```

## Errors

A non-2xx response raises a Mojo `Error` whose message carries a typed prefix
from `MemoryErrorKind`, the HTTP status, the server's `message`, and the
`X-Trace-Id` when present:

```
MemoryScopeError(403): scope floor rejects this write [trace=abc123]
MemoryNotFoundError(404): document not found
MemoryValidationError(422): unknown enum value for `infer`
```

The status-to-kind mapping is auth (401), scope (403), not-found (404),
validation (400 and 422), rate-limit (429), and server (5xx).

## TLS

`https://` base URLs route through the same OpenSSL FFI as the SurrealDB SDK.
Build with `-D HTTPS=1` and link `libssl`/`libcrypto`:

```bash
PIXI_ENV=$(pwd)/.pixi/envs/default
pixi run mojo build -I src -o app \
  -D HTTPS=1 \
  -Xlinker -L$PIXI_ENV/lib \
  -Xlinker -lssl -Xlinker -lcrypto \
  yourfile.mojo
```

Pass `tls_insecure=True` for self-signed development fixtures only.

## Development

```bash
pixi run check                            # build build/surrealdb.mojoc
pixi run mojo -I src tests/unit/test_memory.mojo
pixi run fmt
```

## Layout

```
src/surrealdb/memory/
  client.mojo       AgentMemory: verbs, introspection, namespace accessors
  namespaces.mojo   documents/sessions/entities/scopes/principals/keys/traces/lifecycle
  management.mojo   MemoryManagement: contexts and keys (control plane)
  connection.mojo   shared URL building, headers, retry loop, error mapping
  http.mojo         HTTP/1.1 over the reused socket and TLS layer
  streaming.mojo    Server-Sent Events parser for /chat
  models.mojo       typed response views (QueryResult, FactsResult, ...)
  json.mojo         JSON value tree, parser, and request builder
  util.mojo         percent-encoding and query-string helpers
  retry.mojo        retry policy, backoff, SHA-256, idempotency key
  errors.mojo       MemoryApiError and the status-to-kind mapping
```
