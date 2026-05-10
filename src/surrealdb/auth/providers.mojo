from std.collections import List, Optional

from ..cbor.codec import CborCodec


struct StaticCredentialProvider:
    var namespace: String
    var database: String
    var username: String
    var password: String
    var cached_token: Optional[String]

    def __init__(
        out self,
        namespace: String,
        database: String,
        username: String,
        password: String,
    ):
        self.namespace = namespace
        self.database = database
        self.username = username
        self.password = password
        self.cached_token = None

    def get_credentials_cbor(self) -> List[UInt8]:
        var codec = CborCodec()
        var pairs = List[Tuple[String, List[UInt8]]]()
        pairs.append(("ns", codec.encode_text(self.namespace)))
        pairs.append(("db", codec.encode_text(self.database)))
        pairs.append(("user", codec.encode_text(self.username)))
        pairs.append(("pass", codec.encode_text(self.password)))
        return codec.encode_map(pairs)

    def set_cached_token(mut self, token: String):
        self.cached_token = Optional(token)

    def clear_cached_token(mut self):
        self.cached_token = None
