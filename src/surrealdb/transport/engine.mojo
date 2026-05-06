from std.collections import Dict


struct EngineFeatures:
    var flags: Dict[String, Bool]

    def __init__(out self):
        self.flags = Dict[String, Bool]()

    def set(mut self, feature: String, enabled: Bool):
        self.flags[feature] = enabled

    def has(self, feature: String) -> Bool:
        if feature in self.flags:
            return self.flags[feature]
        return False


struct EngineType:
    comptime HTTP = "http"
    comptime WEBSOCKET = "ws"
