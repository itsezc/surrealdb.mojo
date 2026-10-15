# WebSocket transport. Scope:
#  - HTTP/1.1 upgrade handshake (ws:// and wss://).
#  - FIN binary frames; control frames close/ping/pong.
#  - round_trip() correlates response by envelope `id`; frames with
#    `id: null` are queued as live notifications.
# wss:// requires the same `-D HTTPS=1` build flag as the HTTPS transport.

from std.collections import List, Optional

from ..errors import fail_connection, fail_unsupported_feature
from ..cbor.codec import CborCodec
from ..json.value import decode_json_value
from ._socket import (
    tcp_close,
    tcp_connect_fd,
    tcp_read_some,
    tcp_write_all,
)
from ._tls import (
    https_built,
    tls_close_session,
    tls_open_session,
    tls_read_some,
    tls_write_all,
)
from ._crypto import base64_encode
from ._ws_frame import (
    OPCODE_BINARY,
    OPCODE_CLOSE,
    OPCODE_PING,
    OPCODE_PONG,
    OPCODE_TEXT,
    build_client_frame,
    check_handshake_response,
    try_parse_frame,
)
from .._random import random_bytes
from .engine_trait import EngineCapabilities


struct LiveNotificationRaw(Copyable, Movable):
    var query_id: String
    var action: String
    var record_raw: List[UInt8]

    def __init__(out self, query_id: String, action: String, var record_raw: List[UInt8]):
        self.query_id = query_id
        self.action = action
        self.record_raw = record_raw^


struct WebSocketTransport(Copyable, Movable):
    """Persistent connection. Lazy connect on first round_trip. Copyable
    because handles in the SDK clone the client by value; copies share
    the fd, which is fine for single-task use."""

    var endpoint: String
    var format: String
    var fd: Int32
    # Both 0 unless wss:// is in use, in which case I/O routes through
    # SSL_write / SSL_read.
    var tls_ssl: Int
    var tls_ctx: Int
    var tls_insecure: Bool
    var connected: Bool
    var pending_notifications: List[LiveNotificationRaw]
    var receive_buffer: List[UInt8]

    def __init__(
        out self,
        endpoint: String,
        format: String = "cbor",
        tls_insecure: Bool = False,
    ):
        self.endpoint = endpoint
        self.format = format
        self.fd = Int32(-1)
        self.tls_ssl = 0
        self.tls_ctx = 0
        self.tls_insecure = tls_insecure
        self.connected = False
        self.pending_notifications = List[LiveNotificationRaw]()
        self.receive_buffer = List[UInt8]()

    # ----- engine API ----------------------------------------------------

    def connect(mut self):
        if self.connected:
            return
        if len(self.endpoint) == 0:
            fail_connection("websocket endpoint is empty")

        var is_tls = False
        var rest: String
        var default_port = UInt16(80)
        if self.endpoint.startswith("wss://"):
            is_tls = True
            default_port = UInt16(443)
            rest = String(self.endpoint[6:len(self.endpoint)])
            @parameter
            if not https_built():
                fail_connection(
                    "wss:// transport requires building with `-D HTTPS=1`"
                    " and `-Xlinker -lssl -Xlinker -lcrypto`"
                )
        elif self.endpoint.startswith("ws://"):
            rest = String(self.endpoint[5:len(self.endpoint)])
        else:
            fail_connection("unsupported websocket scheme: " + self.endpoint)
            rest = String("")

        # Extract host:port and path.
        var slash = -1
        for i in range(len(rest)):
            if rest[i:i + 1] == "/":
                slash = i
                break
        var hostport: String
        var path: String
        if slash < 0:
            hostport = rest^
            path = "/"
        else:
            hostport = String(rest[0:slash])
            path = String(rest[slash:len(rest)])

        var colon = -1
        for i in range(len(hostport)):
            if hostport[i:i + 1] == ":":
                colon = i
                break
        var host: String
        var port: UInt16
        if colon < 0:
            host = hostport^
            port = default_port
        else:
            host = String(hostport[0:colon])
            var p = atol(String(hostport[colon + 1:len(hostport)]))
            if p <= 0 or p > 65535:
                fail_connection("invalid ws port")
            port = UInt16(p)

        self.fd = tcp_connect_fd(host, port, timeout_seconds=30)
        try:
            if is_tls:
                @parameter
                if https_built():
                    var pair = tls_open_session(host, self.fd, self.tls_insecure)
                    self.tls_ctx = pair[0]
                    self.tls_ssl = pair[1]
            self._handshake(host, port, path)
        except e:
            # Don't leak the socket (or TLS session) when a retry follows.
            self._drop_connection()
            raise e^
        self.connected = True

    def round_trip(mut self, payload: List[UInt8]) -> List[UInt8]:
        if not self.connected:
            self.connect()

        var request_id = self._peek_request_id(payload)

        var frame = build_client_frame(OPCODE_BINARY, payload, self._next_mask())
        self._raw_write(Span(frame))

        while True:
            var got = self._recv_frame()
            var opcode = got[0]
            var body = got[1].copy()

            if opcode == OPCODE_PING:
                var pong = build_client_frame(OPCODE_PONG, body.copy(), self._next_mask())
                self._raw_write(Span(pong))
                continue

            if opcode == OPCODE_PONG:
                continue

            if opcode == OPCODE_CLOSE:
                self.connected = False
                if self.tls_ssl != 0:
                    tls_close_session(self.tls_ssl, self.tls_ctx)
                    self.tls_ssl = 0
                    self.tls_ctx = 0
                tcp_close(self.fd)
                self.fd = Int32(-1)
                fail_connection("websocket peer sent close frame")

            if opcode == OPCODE_BINARY or opcode == OPCODE_TEXT:
                var body_id = self._envelope_id(body)
                if body_id and body_id.value() == request_id:
                    return body^
                # Only one request is in flight, so an error without an id
                # (the server could not read the request's id) answers it.
                if self._is_notification(body) and not self._is_error(body):
                    self._queue_notification(body^)
                    continue
                # Unmatched non-notification: return it rather than block
                # waiting for an id that may never come.
                return body^

    def close(mut self):
        if self.fd >= 0:
            try:
                var close_frame = build_client_frame(OPCODE_CLOSE, List[UInt8](), self._next_mask())
                self._raw_write(Span(close_frame))
            except:
                pass
            if self.tls_ssl != 0:
                tls_close_session(self.tls_ssl, self.tls_ctx)
                self.tls_ssl = 0
                self.tls_ctx = 0
            tcp_close(self.fd)
            self.fd = Int32(-1)
        self.connected = False

    def is_connected(self) -> Bool:
        return self.connected

    def capabilities(self) -> EngineCapabilities:
        return EngineCapabilities.websocket()

    # ----- live notifications -------------------------------------------

    def pop_notification(mut self, query_id: String) -> Optional[LiveNotificationRaw]:
        for i in range(len(self.pending_notifications)):
            if self.pending_notifications[i].query_id == query_id:
                var notif = self.pending_notifications[i].copy()
                var remaining = List[LiveNotificationRaw]()
                for j in range(len(self.pending_notifications)):
                    if j != i:
                        remaining.append(self.pending_notifications[j].copy())
                self.pending_notifications = remaining^
                return Optional(notif^)
        return None

    def pop_any_notification(mut self) -> Optional[LiveNotificationRaw]:
        if len(self.pending_notifications) == 0:
            return None
        var notif = self.pending_notifications[0].copy()
        var remaining = List[LiveNotificationRaw]()
        for i in range(1, len(self.pending_notifications)):
            remaining.append(self.pending_notifications[i].copy())
        self.pending_notifications = remaining^
        return Optional(notif^)

    # ----- internals -----------------------------------------------------

    def _next_mask(mut self) -> List[UInt8]:
        # Straight from the OS for every frame: a pool kept on the struct
        # would be duplicated by copies of the transport, which share the
        # socket, and so reuse masks.
        return random_bytes(4)

    def _drop_connection(mut self):
        self.connected = False
        if self.tls_ssl != 0:
            tls_close_session(self.tls_ssl, self.tls_ctx)
            self.tls_ssl = 0
            self.tls_ctx = 0
        tcp_close(self.fd)
        self.fd = Int32(-1)
        self.receive_buffer = List[UInt8]()

    def _raw_write(mut self, data: Span[UInt8]):
        @parameter
        if https_built():
            if self.tls_ssl != 0:
                tls_write_all(self.tls_ssl, data)
                return
        tcp_write_all(self.fd, data)

    def _raw_read(mut self, mut buf: List[UInt8], max_bytes: Int) -> Int:
        @parameter
        if https_built():
            if self.tls_ssl != 0:
                return tls_read_some(self.tls_ssl, buf, max_bytes)
        return tcp_read_some(self.fd, buf, max_bytes)

    def _handshake(mut self, host: String, port: UInt16, path: String):
        # A fresh random key per connection, checked against the server's
        # Sec-WebSocket-Accept below (RFC 6455 section 4.1).
        var key = base64_encode(Span(random_bytes(16)))
        var protocol = String("json") if self.format == "json" else String("cbor")
        var req = String("GET ") + path + " HTTP/1.1\r\n"
        req += "Host: " + host + ":" + String(port) + "\r\n"
        req += "Upgrade: websocket\r\n"
        req += "Connection: Upgrade\r\n"
        req += "Sec-WebSocket-Version: 13\r\n"
        req += "Sec-WebSocket-Key: " + key + "\r\n"
        req += "Sec-WebSocket-Protocol: " + protocol + "\r\n"
        req += "\r\n"
        self._raw_write(Span(req.as_bytes()))

        # Drain until CRLFCRLF; any trailing bytes are the start of the
        # first WS frame and get pushed into receive_buffer below.
        var raw = List[UInt8]()
        var header_end = -1
        while header_end < 0:
            var got = self._raw_read(raw, 4096)
            if got == 0:
                fail_connection("websocket handshake: peer closed")
            for i in range(len(raw) - 3):
                if (
                    raw[i] == UInt8(0x0D)
                    and raw[i + 1] == UInt8(0x0A)
                    and raw[i + 2] == UInt8(0x0D)
                    and raw[i + 3] == UInt8(0x0A)
                ):
                    header_end = i + 4
                    break

        var head_bytes = List[UInt8](capacity=header_end)
        for i in range(header_end - 4):
            head_bytes.append(raw[i])
        try:
            check_handshake_response(String(unsafe_from_utf8=Span(head_bytes)), key, protocol)
        except e:
            fail_connection(String(e))

        for i in range(header_end, len(raw)):
            self.receive_buffer.append(raw[i])

    def _recv_frame(mut self) -> Tuple[UInt8, List[UInt8]]:
        while True:
            var parsed = try_parse_frame(self.receive_buffer)
            if parsed:
                var frame = parsed.value().copy()
                var remaining = List[UInt8]()
                for i in range(frame.bytes_consumed, len(self.receive_buffer)):
                    remaining.append(self.receive_buffer[i])
                self.receive_buffer = remaining^
                return Tuple(frame.opcode, frame.payload.copy())

            # Read into a local to sidestep Mojo's alias checker; copying
            # into receive_buffer afterwards keeps it happy.
            var chunk = List[UInt8]()
            var got = self._raw_read(chunk, 4096)
            if got == 0:
                fail_connection("websocket: peer closed mid-frame")
            for i in range(got):
                self.receive_buffer.append(chunk[i])

    # ----- envelope inspection (format-aware) ---------------------------

    def _peek_request_id(self, payload: List[UInt8]) -> String:
        # The SDK writes `id` first; the parser is non-tolerant by design.
        if self.format == "json":
            return _json_first_id(payload)
        return _cbor_first_id(payload)

    def _envelope_id(self, payload: List[UInt8]) -> Optional[String]:
        if self.format == "json":
            return _json_envelope_id(payload)
        return _cbor_envelope_id(payload)

    def _is_notification(self, payload: List[UInt8]) -> Bool:
        if self.format == "json":
            return _json_is_notification(payload)
        return _cbor_is_notification(payload)

    def _is_error(self, payload: List[UInt8]) -> Bool:
        if self.format == "json":
            # Only the top-level key counts: a notification's record may
            # well have an `error` field of its own.
            try:
                return decode_json_value(payload).contains("error")
            except:
                return False
        return _cbor_has_key(payload, "error")

    def _queue_notification(mut self, var payload: List[UInt8]):
        if self.format == "json":
            var notif = _json_parse_notification(payload^)
            if notif:
                self.pending_notifications.append(notif.value().copy())
        else:
            var codec = CborCodec()
            var parsed = codec.decode_live_notification(payload)
            if parsed:
                var triple = parsed.value().copy()
                self.pending_notifications.append(
                    LiveNotificationRaw(
                        query_id=triple[0],
                        action=triple[1],
                        record_raw=triple[2].copy(),
                    )
                )


# ----- format-specific envelope helpers -----------------------------------


def _cbor_first_id(payload: List[UInt8]) -> String:
    """Returns "" if the payload isn't a well-formed map; round_trip
    falls through to the first response in that case."""
    var codec = CborCodec()
    var head = codec._read_head(payload, 0)
    if head[0] != 5:
        return ""
    var pairs = head[2]
    var cursor = head[3]
    for _ in range(pairs):
        var key_start = cursor
        cursor = codec._item_end(payload, key_start)
        if cursor <= key_start:
            return ""
        var key = codec._decode_text_item(payload, key_start)
        var val_start = cursor
        cursor = codec._item_end(payload, val_start)
        if key == "id":
            return codec._decode_text_item(payload, val_start)
    return ""


def _cbor_envelope_id(payload: List[UInt8]) -> Optional[String]:
    """None when `id` is absent or null (the live-notification marker)."""
    if len(payload) == 0:
        return None
    var codec = CborCodec()
    var head = codec._read_head(payload, 0)
    if head[0] != 5:
        return None
    var pairs = head[2]
    var cursor = head[3]
    for _ in range(pairs):
        var key_start = cursor
        cursor = codec._item_end(payload, key_start)
        if cursor <= key_start:
            return None
        var key = codec._decode_text_item(payload, key_start)
        var val_start = cursor
        cursor = codec._item_end(payload, val_start)
        if key == "id":
            if val_start < len(payload) and payload[val_start] == UInt8(0xF6):
                return None  # CBOR null
            return Optional(codec._decode_text_item(payload, val_start))
    return None


def _cbor_has_key(payload: List[UInt8], wanted: String) -> Bool:
    var codec = CborCodec()
    var head = codec._read_head(payload, 0)
    if head[0] != 5:
        return False
    var cursor = head[3]
    for _ in range(head[2]):
        var key_start = cursor
        cursor = codec._item_end(payload, key_start)
        if cursor <= key_start:
            return False
        if codec._decode_text_item(payload, key_start) == wanted:
            return True
        var val_start = cursor
        cursor = codec._item_end(payload, val_start)
        if cursor <= val_start:
            return False
    return False


def _cbor_is_notification(payload: List[UInt8]) -> Bool:
    var id = _cbor_envelope_id(payload)
    return not id


fn _json_first_id(payload: List[UInt8]) -> String:
    var s = String(unsafe_from_utf8=Span(payload))
    var p = s.find('"id":')
    if p < 0:
        return ""
    var i = p + 5
    while i < len(s) and (s[i:i + 1] == " " or s[i:i + 1] == "\t"):
        i += 1
    if i >= len(s) or s[i:i + 1] != '"':
        return ""
    i += 1
    var out = String("")
    while i < len(s) and s[i:i + 1] != '"':
        out += s[i:i + 1]
        i += 1
    return out^


fn _json_envelope_id(payload: List[UInt8]) -> Optional[String]:
    var s = String(unsafe_from_utf8=Span(payload))
    var p = s.find('"id":')
    if p < 0:
        return None
    var i = p + 5
    while i < len(s) and (s[i:i + 1] == " " or s[i:i + 1] == "\t"):
        i += 1
    if i + 4 <= len(s) and s[i:i + 4] == "null":
        return None
    if i >= len(s) or s[i:i + 1] != '"':
        return None
    i += 1
    var out = String("")
    while i < len(s) and s[i:i + 1] != '"':
        out += s[i:i + 1]
        i += 1
    return Optional(out^)


fn _json_is_notification(payload: List[UInt8]) -> Bool:
    var s = String(unsafe_from_utf8=Span(payload))
    return s.find('"id":null') >= 0


def _json_parse_notification(payload: List[UInt8]) -> Optional[LiveNotificationRaw]:
    # SurrealDB notification shape:
    #   {"id":null,"result":{"id":<query>,"action":"CREATE","result":{...}}}
    # Pulls query id and action; record_raw is the whole payload.
    var s = String(unsafe_from_utf8=Span(payload))
    var result_pos = s.find('"result":')
    if result_pos < 0:
        return None
    var query_id = _extract_string_field(s, result_pos, "id")
    var action = _extract_string_field(s, result_pos, "action")
    if len(action) == 0:
        action = "UPDATE"
    return Optional(LiveNotificationRaw(
        query_id=query_id^, action=action^, record_raw=payload.copy()
    ))


fn _extract_string_field(s: String, start: Int, field: String) -> String:
    var needle = String('"') + field + '":"'
    var p = s.find(needle, start)
    if p < 0:
        return ""
    var i = p + len(needle)
    var out = String("")
    while i < len(s) and s[i:i + 1] != '"':
        out += s[i:i + 1]
        i += 1
    return out^
