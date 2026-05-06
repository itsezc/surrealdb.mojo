struct RpcMethod:
    comptime HEALTH = "health"
    comptime VERSION = "version"
    comptime USE = "use"
    comptime INFO = "info"

    comptime SIGNUP = "signup"
    comptime SIGNIN = "signin"
    comptime AUTHENTICATE = "authenticate"
    comptime REFRESH = "refresh"
    comptime REVOKE = "revoke"
    comptime INVALIDATE = "invalidate"
    comptime RESET = "reset"

    comptime LET = "let"
    comptime UNSET = "unset"
    comptime QUERY = "query"

    comptime SELECT = "select"
    comptime CREATE = "create"
    comptime UPDATE = "update"
    comptime UPSERT = "upsert"
    comptime MERGE = "merge"
    comptime PATCH = "patch"
    comptime DELETE = "delete"
    comptime INSERT = "insert"
    comptime INSERT_RELATION = "insert_relation"

    comptime LIVE = "live"
    comptime KILL = "kill"

    comptime API = "api"
    comptime RUN = "run"

    comptime ATTACH = "attach"
    comptime DETACH = "detach"
    comptime SESSIONS = "sessions"

    comptime BEGIN = "begin"
    comptime COMMIT = "commit"
    comptime CANCEL = "cancel"


struct FeatureFlag:
    comptime SESSIONS = "sessions"
    comptime TRANSACTIONS = "transactions"
    comptime LIVE = "live"
    comptime API = "api"
    comptime REFRESH_TOKENS = "refresh-tokens"
