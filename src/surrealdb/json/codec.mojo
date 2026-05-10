"""JSON-RPC codec for the SurrealDB `/rpc` endpoint.

Mirrors the surface of `surrealdb.cbor.CborCodec` so the RPC layer can
switch wire formats by swapping the codec. The codec produces and
parses just enough JSON to handle the SurrealDB v2-style RPC envelope:

    { "id": "1", "method": "query", "params": [...], "session": "...", "txn": "..." }
    { "id": "1", "result": <value>, "error": { "code": ..., "message": "..." } }

Values stored in `RpcRequest.params` are pre-encoded JSON byte sequences
(the request envelope splices them in verbatim, separated by commas).
"""

from std.collections import List, Optional

from ..types import RpcErrorObject, RpcRequest, RpcResponse


fn _append_bytes(mut buf: List[UInt8], s: String):
    for b in s.as_bytes():
        buf.append(b)


fn _escape_into(mut buf: List[UInt8], s: String):
    """Append a JSON string literal (`"..."`) with the necessary escapes."""
    buf.append(UInt8(0x22))  # opening quote
    for i in range(len(s)):
        var c = s[i:i + 1]
        if c == '"':
            buf.append(UInt8(0x5C))  # \
            buf.append(UInt8(0x22))  # "
        elif c == "\\":
            buf.append(UInt8(0x5C))
            buf.append(UInt8(0x5C))
        elif c == "\n":
            buf.append(UInt8(0x5C))
            buf.append(UInt8(0x6E))  # n
        elif c == "\r":
            buf.append(UInt8(0x5C))
            buf.append(UInt8(0x72))  # r
        elif c == "\t":
            buf.append(UInt8(0x5C))
            buf.append(UInt8(0x74))  # t
        else:
            for b in c.as_bytes():
                buf.append(b)
    buf.append(UInt8(0x22))  # closing quote


def encode_string_literal(s: String) -> List[UInt8]:
    """Public helper: encode an arbitrary string as a JSON string literal."""
    var out = List[UInt8]()
    _escape_into(out, s)
    return out^


def encode_int_literal(n: Int) -> List[UInt8]:
    """Public helper: encode an integer as a JSON number literal."""
    var out = List[UInt8]()
    _append_bytes(out, String(n))
    return out^


struct JsonCodec(Copyable, Movable):
    """Encodes and decodes SurrealDB RPC envelopes as JSON."""

    def __init__(out self):
        pass

    # ----- value encoders -------------------------------------------------

    def encode_text(self, s: String) -> List[UInt8]:
        return encode_string_literal(s)

    def encode_int(self, n: Int) -> List[UInt8]:
        return encode_int_literal(n)

    def encode_bool(self, b: Bool) -> List[UInt8]:
        var out = List[UInt8]()
        if b:
            _append_bytes(out, "true")
        else:
            _append_bytes(out, "false")
        return out^

    def encode_null(self) -> List[UInt8]:
        var out = List[UInt8]()
        _append_bytes(out, "null")
        return out^

    def encode_empty_object(self) -> List[UInt8]:
        var out = List[UInt8]()
        _append_bytes(out, "{}")
        return out^

    def encode_raw(self, raw_json: String) -> List[UInt8]:
        """Splice a pre-formed JSON fragment (e.g. an object literal supplied
        by the user) into the request."""
        var out = List[UInt8]()
        _append_bytes(out, raw_json)
        return out^

    # ----- request envelope ----------------------------------------------

    def encode_rpc_request(self, request: RpcRequest) -> List[UInt8]:
        var out = List[UInt8]()
        _append_bytes(out, '{"id":')
        _escape_into(out, request.id)
        _append_bytes(out, ',"method":')
        _escape_into(out, request.method)

        if request.has_params:
            _append_bytes(out, ',"params":[')
            for i in range(len(request.params)):
                if i > 0:
                    out.append(UInt8(0x2C))  # ,
                for b in request.params[i]:
                    out.append(b)
            out.append(UInt8(0x5D))  # ]

        if request.session:
            _append_bytes(out, ',"session":')
            _escape_into(out, request.session.value())

        if request.txn:
            _append_bytes(out, ',"txn":')
            _escape_into(out, request.txn.value())

        out.append(UInt8(0x7D))  # }
        return out^

    # ----- response envelope ---------------------------------------------

    def decode_rpc_response(self, payload: List[UInt8]) -> RpcResponse:
        """Best-effort parser for `{"id":..., "result":..., "error":...}`.

        The parser stays shallow: it walks the top-level object and
        captures the `id`, `error.code`, and `error.message` fields. The
        full `result` is retained as raw bytes and re-rendered into the
        `result` string field for callers that expect a text view.
        """
        var response = RpcResponse(result_raw=payload.copy())
        if len(payload) == 0:
            response.result = Optional(String("null"))
            return response^

        var s = String(unsafe_from_utf8=Span(payload))
        var i = _skip_ws(s, 0)
        if i >= len(s) or s[i:i + 1] != "{":
            response.result = Optional(s)
            return response^
        i += 1

        while i < len(s):
            i = _skip_ws(s, i)
            if i < len(s) and s[i:i + 1] == "}":
                break
            var key_pair = _parse_string(s, i)
            var key = key_pair[0]
            i = _skip_ws(s, key_pair[1])
            if i >= len(s) or s[i:i + 1] != ":":
                break
            i = _skip_ws(s, i + 1)

            var value_start = i
            var value_end = _skip_value(s, i)
            var value_text = String(s[value_start:value_end])

            if key == "id":
                if value_text != "null":
                    var id_pair = _parse_string(s, value_start)
                    response.id = Optional(id_pair[0])
            elif key == "result":
                # Stash the raw result bytes so the caller can decode
                # whatever shape lives inside.
                var bytes = List[UInt8]()
                for k in range(value_start, value_end):
                    bytes.append(payload[k])
                response.result_raw = bytes.copy()
                response.result = Optional(value_text)
            elif key == "error":
                response.error = _parse_error_object(s, value_start, value_end)

            i = _skip_ws(s, value_end)
            if i < len(s) and s[i:i + 1] == ",":
                i += 1

        if not response.result:
            response.result = Optional(String("null"))
        return response^


# ----- shared parsing helpers ---------------------------------------------


fn _skip_ws(s: String, start: Int) -> Int:
    var i = start
    while i < len(s):
        var c = s[i:i + 1]
        if c == " " or c == "\t" or c == "\n" or c == "\r":
            i += 1
        else:
            return i
    return i


fn _parse_string(s: String, start: Int) raises -> Tuple[String, Int]:
    if start >= len(s) or s[start:start + 1] != '"':
        return Tuple(String(""), start)
    var i = start + 1
    var out = String("")
    while i < len(s):
        var c = s[i:i + 1]
        if c == '"':
            return Tuple(out^, i + 1)
        if c == "\\" and i + 1 < len(s):
            var esc = s[i + 1:i + 2]
            if esc == '"':
                out += '"'
            elif esc == "\\":
                out += "\\"
            elif esc == "/":
                out += "/"
            elif esc == "n":
                out += "\n"
            elif esc == "r":
                out += "\r"
            elif esc == "t":
                out += "\t"
            else:
                out += esc
            i += 2
        else:
            out += c
            i += 1
    return Tuple(out^, i)


fn _skip_value(s: String, start: Int) -> Int:
    var i = _skip_ws(s, start)
    if i >= len(s):
        return i
    var c = s[i:i + 1]
    if c == '"':
        # walk past the closing quote, honouring escapes
        i += 1
        while i < len(s):
            var d = s[i:i + 1]
            if d == "\\" and i + 1 < len(s):
                i += 2
                continue
            if d == '"':
                return i + 1
            i += 1
        return i
    if c == "{" or c == "[":
        var open_ch = c
        var close_ch = "}" if c == "{" else "]"
        var depth = 1
        i += 1
        while i < len(s) and depth > 0:
            var d = s[i:i + 1]
            if d == '"':
                # skip string
                i += 1
                while i < len(s):
                    var e = s[i:i + 1]
                    if e == "\\" and i + 1 < len(s):
                        i += 2
                        continue
                    if e == '"':
                        i += 1
                        break
                    i += 1
            elif d == open_ch:
                depth += 1
                i += 1
            elif d == close_ch:
                depth -= 1
                i += 1
            else:
                i += 1
        return i
    # bare token: number, true, false, null
    while i < len(s):
        var d = s[i:i + 1]
        if d == "," or d == "}" or d == "]" or d == " " or d == "\t" or d == "\n" or d == "\r":
            return i
        i += 1
    return i


def _parse_error_object(s: String, start: Int, stop: Int) -> Optional[RpcErrorObject]:
    var i = _skip_ws(s, start)
    if i >= stop or s[i:i + 1] != "{":
        return None
    i += 1
    var code = -1
    var message = String("")
    while i < stop:
        i = _skip_ws(s, i)
        if i < stop and s[i:i + 1] == "}":
            break
        try:
            var key_pair = _parse_string(s, i)
            var key = key_pair[0]
            i = _skip_ws(s, key_pair[1])
            if i >= stop or s[i:i + 1] != ":":
                break
            i = _skip_ws(s, i + 1)
            var value_start = i
            var value_end = _skip_value(s, i)
            if key == "code":
                code = atol(String(s[value_start:value_end]))
            elif key == "message":
                var msg_pair = _parse_string(s, value_start)
                message = msg_pair[0]
            i = _skip_ws(s, value_end)
            if i < stop and s[i:i + 1] == ",":
                i += 1
        except:
            break
    return Optional(RpcErrorObject(code, message^))
