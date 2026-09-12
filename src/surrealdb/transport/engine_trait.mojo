# Engine = the thing that ships an RPC envelope over the wire. Codec
# choice (CBOR/JSON) lives in the client; the engine just moves bytes
# and sets the matching Content-Type/Accept headers when relevant.
# To add a new engine, implement `Engine` and extend `ActiveEngine`.

from std.collections import List


struct EngineCapabilities:
    """Flags the client checks before issuing feature-specific RPCs.
    Engines must report False for anything they can't deliver."""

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
    def round_trip(mut self, payload: List[UInt8]) raises -> List[UInt8]:
        ...
    def close(mut self):
        ...
    def is_connected(self) -> Bool:
        ...
    def capabilities(self) -> EngineCapabilities:
        ...
