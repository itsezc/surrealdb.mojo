from std.collections import List


struct EngineCapabilities:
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
    fn round_trip(mut self, payload: List[UInt8]) raises -> List[UInt8]:
        ...
    fn close(mut self):
        ...
    fn is_connected(self) -> Bool:
        ...
    fn capabilities(self) -> EngineCapabilities:
        ...
