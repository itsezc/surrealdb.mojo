"""The transport engine abstraction.

A SurrealDB engine is the thing that ships RPC envelopes across the
wire. The SDK ships two engines (HTTP and WebSocket-stub) and selects
between them by URL scheme. Adding a third engine is a matter of
implementing the four-method `Engine` trait below and wiring it into
`ActiveEngine` (see `src/surrealdb/transport/engine.mojo`).

The engine is **codec-agnostic**: it consumes and produces opaque byte
buffers. Picking CBOR vs JSON happens in the SDK layer (`AsyncSurrealClient`
holds both codecs and selects one per `ConnectOptions.format`). The
engine's only job is to set the right `Content-Type` / `Accept` headers
when it carries a codec hint.
"""

from std.collections import List


struct EngineCapabilities:
    """Describes which SurrealDB RPC features a given engine supports.

    The client uses these flags before issuing requests that need a
    specific feature (live queries, server-side sessions/transactions,
    the API endpoint). Engines that don't support a feature should set
    it to `False` and the client will raise `UnsupportedFeatureError`
    rather than send a request the server will reject.
    """

    var live_queries: Bool
    var sessions: Bool
    var transactions: Bool
    var refresh_tokens: Bool
    var api_rpc: Bool
    var tls: Bool

    def __init__(
        out self,
        live_queries: Bool = False,
        sessions: Bool = False,
        transactions: Bool = False,
        refresh_tokens: Bool = True,
        api_rpc: Bool = True,
        tls: Bool = False,
    ):
        self.live_queries = live_queries
        self.sessions = sessions
        self.transactions = transactions
        self.refresh_tokens = refresh_tokens
        self.api_rpc = api_rpc
        self.tls = tls

    @staticmethod
    def http() -> EngineCapabilities:
        return EngineCapabilities(
            live_queries=False,
            sessions=False,
            transactions=False,
            refresh_tokens=True,
            api_rpc=True,
            tls=False,
        )

    @staticmethod
    def websocket() -> EngineCapabilities:
        return EngineCapabilities(
            live_queries=True,
            sessions=True,
            transactions=True,
            refresh_tokens=True,
            api_rpc=True,
            tls=False,
        )


trait Engine:
    """The contract every transport engine satisfies.

    `round_trip` is the one method that does real work: take an
    already-encoded request payload, ship it to the server, and return
    the raw response bytes. The client wraps it with the appropriate
    codec.

    `close`, `is_connected`, and `capabilities` are housekeeping. They
    let the client manage engine lifetime and gate feature requests.
    """

    fn round_trip(mut self, payload: List[UInt8]) raises -> List[UInt8]:
        ...
    fn close(mut self):
        ...
    fn is_connected(self) -> Bool:
        ...
    fn capabilities(self) -> EngineCapabilities:
        ...
