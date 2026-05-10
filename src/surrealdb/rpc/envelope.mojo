from std.collections import List, Optional

from ..types import RpcRequest
from ..cbor.codec import CborCodec
from .methods import RpcMethod


struct RequestBuilder(Copyable, Movable):
    var next_id: Int
    var codec: CborCodec

    def __init__(out self):
        self.next_id = 1
        self.codec = CborCodec()

    def new_id(mut self) -> String:
        var id = String(self.next_id)
        self.next_id += 1
        return id

    def make(
        mut self,
        method: String,
        var params: Optional[List[List[UInt8]]] = None,
        session: Optional[String] = None,
        txn: Optional[String] = None,
    ) -> RpcRequest:
        return RpcRequest(
            id=self.new_id(),
            method=method,
            params=params^,
            session=session,
            txn=txn,
        )

    def health(mut self) -> RpcRequest:
        return self.make(RpcMethod.HEALTH)

    def version(mut self) -> RpcRequest:
        return self.make(RpcMethod.VERSION)

    def use_ns_db(
        mut self,
        namespace: String,
        database: String,
        session: Optional[String] = None,
    ) -> RpcRequest:
        var params = List[List[UInt8]]()
        params.append(self.codec.encode_text(namespace))
        params.append(self.codec.encode_text(database))
        return self.make(RpcMethod.USE, params=params^, session=session)

    def query(
        mut self,
        query: String,
        bindings_json: String = "{}",
        session: Optional[String] = None,
        txn: Optional[String] = None,
    ) -> RpcRequest:
        var params = List[List[UInt8]]()
        params.append(self.codec.encode_text(query))
        # SurrealDB's `query` RPC expects the second param to be a CBOR map of
        # bindings, not a JSON-encoded string. For the v1 default of "{}" we
        # emit an empty CBOR map (0xA0). Arbitrary bindings will be supported
        # via a dedicated CBOR-bindings entrypoint in v1.x.
        if bindings_json == "{}":
            var empty_map = List[UInt8]()
            empty_map.append(UInt8(0xA0))
            params.append(empty_map^)
        else:
            params.append(self.codec.encode_text(bindings_json))
        return self.make(RpcMethod.QUERY, params=params^, session=session, txn=txn)

    def begin(mut self, session: Optional[String] = None) -> RpcRequest:
        return self.make(RpcMethod.BEGIN, session=session)

    def commit(mut self, txn: String, session: Optional[String] = None) -> RpcRequest:
        var params = List[List[UInt8]]()
        params.append(self.codec.encode_text(txn))
        return self.make(RpcMethod.COMMIT, params=params^, session=session)

    def cancel(mut self, txn: String, session: Optional[String] = None) -> RpcRequest:
        var params = List[List[UInt8]]()
        params.append(self.codec.encode_text(txn))
        return self.make(RpcMethod.CANCEL, params=params^, session=session)

    def attach(mut self, session_id: String) -> RpcRequest:
        return self.make(RpcMethod.ATTACH, session=Optional(session_id))

    def detach(mut self, session_id: String) -> RpcRequest:
        return self.make(RpcMethod.DETACH, session=Optional(session_id))

    def let_var(
        mut self,
        name: String,
        var value_cbor: List[UInt8],
        session: Optional[String] = None,
    ) -> RpcRequest:
        var params = List[List[UInt8]]()
        params.append(self.codec.encode_text(name))
        params.append(value_cbor^)
        return self.make(RpcMethod.LET, params=params^, session=session)

    def unset_var(
        mut self,
        name: String,
        session: Optional[String] = None,
    ) -> RpcRequest:
        var params = List[List[UInt8]]()
        params.append(self.codec.encode_text(name))
        return self.make(RpcMethod.UNSET, params=params^, session=session)

    def signin(
        mut self,
        var credentials_cbor: List[UInt8],
        session: Optional[String] = None,
    ) -> RpcRequest:
        var params = List[List[UInt8]]()
        params.append(credentials_cbor^)
        return self.make(RpcMethod.SIGNIN, params=params^, session=session)

    def signup(
        mut self,
        var credentials_cbor: List[UInt8],
        session: Optional[String] = None,
    ) -> RpcRequest:
        var params = List[List[UInt8]]()
        params.append(credentials_cbor^)
        return self.make(RpcMethod.SIGNUP, params=params^, session=session)

    def authenticate(
        mut self,
        token: String,
        session: Optional[String] = None,
    ) -> RpcRequest:
        var params = List[List[UInt8]]()
        params.append(self.codec.encode_text(token))
        return self.make(RpcMethod.AUTHENTICATE, params=params^, session=session)

    def invalidate(
        mut self,
        session: Optional[String] = None,
    ) -> RpcRequest:
        return self.make(RpcMethod.INVALIDATE, session=session)

    def run_fn(
        mut self,
        fn_name: String,
        var args_cbor: List[List[UInt8]],
        session: Optional[String] = None,
        txn: Optional[String] = None,
    ) -> RpcRequest:
        var params = List[List[UInt8]]()
        params.append(self.codec.encode_text(fn_name))
        params.append(self.codec.encode_null())
        params.append(self.codec.encode_array(args_cbor^))
        return self.make(RpcMethod.RUN, params=params^, session=session, txn=txn)

    def live_query(
        mut self,
        table: String,
        session: Optional[String] = None,
    ) -> RpcRequest:
        var params = List[List[UInt8]]()
        params.append(self.codec.encode_text(table))
        params.append(self.codec.encode_bool(False))
        return self.make(RpcMethod.LIVE, params=params^, session=session)

    def kill_query(
        mut self,
        query_id: String,
        session: Optional[String] = None,
    ) -> RpcRequest:
        var params = List[List[UInt8]]()
        params.append(self.codec.encode_text(query_id))
        return self.make(RpcMethod.KILL, params=params^, session=session)
