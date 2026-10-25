from std.collections import List, Optional

from ..types import RpcRequest
from ..cbor.codec import CborCodec
from ..cbor.value_codec import encode_value
from ..errors import fail_serialization
from ..json.codec import JsonCodec
from ..json.value import decode_json_value, encode_json_value
from ..value.types import Uuid
from ..value.value import Value, ValueKind
from .methods import RpcMethod


struct RequestBuilder(Copyable, Movable):
    """`params` items are pre-encoded in `format`. Both codecs are held
    on the builder so dispatch is a runtime switch."""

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
        # CBOR empty map = 0xA0; JSON = "{}".
        if self._is_json():
            return self.json.encode_empty_object()
        var out = List[UInt8]()
        out.append(UInt8(0xA0))
        return out^

    def _array(self, var items: List[List[UInt8]]) -> List[UInt8]:
        if self._is_json():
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

    def use_values(
        mut self,
        namespace: Value,
        database: Value,
        session: Optional[String] = None,
    ) -> RpcRequest:
        """`use` with each side as the server reads it: a string selects,
        NULL clears, NONE leaves the current selection."""
        var params = List[List[UInt8]]()
        params.append(self.value(namespace))
        params.append(self.value(database))
        return self.make(RpcMethod.USE, params=params^, session=session)

    def value(self, v: Value) -> List[UInt8]:
        """`v` encoded in this builder's wire format."""
        if self._is_json():
            var text = encode_json_value(v)
            return List[UInt8](text.as_bytes())
        return encode_value(v, self.cbor.cbor2)

    def query(
        mut self,
        query: String,
        vars: Value,
        session: Optional[String] = None,
        txn: Optional[String] = None,
    ) -> RpcRequest:
        """`vars` must be an object; each field is bound as `$field`."""
        if not vars.is_object():
            fail_serialization("query variables must be an object, got " + vars.kind)
        if self._is_json():
            _check_plain_json(vars)
        var params = List[List[UInt8]]()
        params.append(self._text(query))
        params.append(self.value(vars))
        return self.make(RpcMethod.QUERY, params=params^, session=session, txn=txn)

    def query(
        mut self,
        query: String,
        bindings_json: String = "{}",
        session: Optional[String] = None,
        txn: Optional[String] = None,
    ) -> RpcRequest:
        """Bindings given as a JSON object, e.g. `{"name": "Tobie"}`."""
        return self.query(query, parse_bindings_json(bindings_json), session=session, txn=txn)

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
        diff: Bool = False,
        session: Optional[String] = None,
    ) -> RpcRequest:
        var params = List[List[UInt8]]()
        params.append(self._text(table))
        params.append(self._bool(diff))
        return self.make(RpcMethod.LIVE, params=params^, session=session)

    def kill_query(
        mut self,
        query_id: String,
        session: Optional[String] = None,
    ) -> RpcRequest:
        # The server expects the UUID the live query returned, not text.
        var params = List[List[UInt8]]()
        params.append(self.value(Value(Uuid(query_id))))
        return self.make(RpcMethod.KILL, params=params^, session=session)


def _check_plain_json(v: Value):
    """JSON has no type tags, so a duration, record id, UUID and so on would
    reach the server as a string, and NONE as NULL. Refuse rather than
    change the type."""
    var kind = v.kind
    if kind == ValueKind.ARRAY or kind == ValueKind.OBJECT:
        for item in v.items():
            _check_plain_json(item)
    elif not (
        kind == ValueKind.NULL or kind == ValueKind.BOOL
        or kind == ValueKind.INT or kind == ValueKind.FLOAT or kind == ValueKind.STRING
        # Sized numbers widen to plain numbers, as plain cbor widens them.
        or v.is_sized_int() or v.is_sized_float()
    ):
        fail_serialization(
            "a " + kind + " variable can't be sent over JSON without becoming a"
            " string; use the CBOR format (the default) to bind typed values"
        )


def parse_bindings_json(bindings_json: String) -> Value:
    """Parses query bindings given as JSON text into an object Value."""
    var vars: Value
    try:
        vars = decode_json_value(List[UInt8](bindings_json.as_bytes()))
    except e:
        fail_serialization("query bindings are not valid JSON: " + String(e))
        return Value.object()
    if not vars.is_object():
        fail_serialization("query bindings must be a JSON object, got " + vars.kind)
    return vars^
