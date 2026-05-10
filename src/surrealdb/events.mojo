from std.collections import List, Optional


struct SurrealEventKind:
    comptime CONNECT = "connect"
    comptime DISCONNECT = "disconnect"
    comptime ERROR = "error"
    comptime AUTH_CHANGE = "auth"
    comptime NS_DB_CHANGE = "using"


struct SurrealEvent(Copyable, Movable):
    var kind: String
    var detail: Optional[String]

    def __init__(out self, kind: String, detail: Optional[String] = None):
        self.kind = kind
        self.detail = detail

    def to_string(self) -> String:
        if self.detail:
            return self.kind + ": " + self.detail.value()
        return self.kind


struct EventLog:
    var events: List[SurrealEvent]

    def __init__(out self):
        self.events = List[SurrealEvent]()

    def push(mut self, var event: SurrealEvent):
        self.events.append(event^)

    def push_kind(mut self, kind: String, detail: Optional[String] = None):
        self.events.append(SurrealEvent(kind=kind, detail=detail))

    def drain(mut self) -> List[SurrealEvent]:
        var out = self.events^
        self.events = List[SurrealEvent]()
        return out^

    def len(self) -> Int:
        return len(self.events)

    def is_empty(self) -> Bool:
        return len(self.events) == 0
