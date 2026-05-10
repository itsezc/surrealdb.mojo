from std.collections import List, Optional

from ..types import RpcRequest
from ..cbor.codec import CborCodec
from ..json.codec import JsonCodec
from .methods import RpcMethod


struct RequestBuilder(Copyable, Movable):
    """Builds `RpcRequest` envelopes whose `params` items are pre-encoded
    in the chosen wire format (CBOR by default, JSON when constructed with
    `format="json"`). Switching format swaps the per-value encoder so the
    same builder API produces wire-correct bytes for either protocol.
    """

    var next_id: Int
    var cbor: CborCodec
    var json: JsonCodec
    var format: String

    def __init__(out self, format: String = "cbor"):
        self.next_id = 1
        self.cbor = CborCodec()
        self.json = JsonCodec()
        self.format = format

    def new_id(mut self) -> String:
        var id = String(self.next_id)
        self.next_id += 1
        return id

    # --- value encoders that dispatch on the active format ---------------

    fn _is_json(self) -> Bool:
        return self.format == "json"

    def _text(self, s: String) -> List[UInt8]:
        if self._is_json():
            return self.json.encode_text(s)
        return self.cbor.encode_text(s)

    def _bool(self, b: Bool) -> List[UInt8]:
        if self._is_json():
            return self.json.encode_bool(b)
        return self.cbor.encode_bool(b)

    def _null(self) -> List[UInt8]:
        if self._is_json():
            return self.json.encode_null()
        return self.cbor.encode_null()

    def _empty_object(self) -> List[UInt8]:
        """Empty map/object literal. CBOR -> `0xA0`. JSON -> `{}`."""
        if self._is_json():
            return self.json.encode_empty_object()
        var out = List[UInt8]()
        out.append(UInt8(0xA0))
        return out^

    def _array(self, var items: List[List[UInt8]]) -> List[UInt8]:
        if self._is_json():
            # Splice the pre-encoded JSON items into a `[...]` literal.
            var out = List[UInt8]()
            out.append(UInt8(0x5B))  # [
            for i in range(len(items)):
                if i > 0:
                    out.append(UInt8(0x2C))  # ,
                for b in items[i]:
                    out.append(b)
            out.append(UInt8(0x5D))  # ]
            return out^
        return self.cbor.encode_array(items^)

    # --- request envelope helpers ---------------------------------------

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
        params.append(self._text(namespace))
        params.append(self._text(database))
        return self.make(RpcMethod.USE, params=params^, session=session)

    def query(
        mut self,
        query: String,
        bindings_json: String = "{}",
        session: Optional[String] = None,
        txn: Optional[String] = None,
    ) -> RpcRequest:
        var params = List[List[UInt8]]()
        params.append(self._text(query))
        # SurrealDB expects the second param to be a (CBOR or JSON) object
        # of bindings. The default "{}" maps to the format-native empty
        # object literal. Arbitrary bindings will get a typed entrypoint
        # in v1.x; for now we splice user-supplied text through as JSON
        # only when running over JSON-RPC.
        if bindings_json == "{}":
            params.append(self._empty_object())
        elif self._is_json():
            params.append(self.json.encode_raw(bindings_json))
        else:
            params.append(self.cbor.encode_text(bindings_json))
        return self.make(RpcMethod.QUERY, params=params^, session=session, txn=txn)

    def begin(mut self, session: Optional[String] = None) -> RpcRequest:
        return self.make(RpcMethod.BEGIN, session=session)

    def commit(mut self, txn: String, session: Optional[String] = None) -> RpcRequest:
        var params = List[List[UInt8]]()
        params.append(self._text(txn))
        return self.make(RpcMethod.COMMIT, params=params^, session=session)

    def cancel(mut self, txn: String, session: Optional[String] = None) -> RpcRequest:
        var params = List[List[UInt8]]()
        params.append(self._text(txn))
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
        params.append(self._text(name))
        params.append(value_cbor^)
        return self.make(RpcMethod.LET, params=params^, session=session)

    def unset_var(
        mut self,
        name: String,
        session: Optional[String] = None,
    ) -> RpcRequest:
        var params = List[List[UInt8]]()
        params.append(self._text(name))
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
        params.append(self._text(token))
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
        params.append(self._text(fn_name))
        params.append(self._null())
        params.append(self._array(args_cbor^))
        return self.make(RpcMethod.RUN, params=params^, session=session, txn=txn)

    def live_query(
        mut self,
        table: String,
        session: Optional[String] = None,
    ) -> RpcRequest:
        var params = List[List[UInt8]]()
        params.append(self._text(table))
        params.append(self._bool(False))
        return self.make(RpcMethod.LIVE, params=params^, session=session)

    def kill_query(
        mut self,
        query_id: String,
        session: Optional[String] = None,
    ) -> RpcRequest:
        var params = List[List[UInt8]]()
        params.append(self._text(query_id))
        return self.make(RpcMethod.KILL, params=params^, session=session)
