# WebSocket transport. Scope:
#  - HTTP/1.1 upgrade handshake (ws:// and wss://).
#  - FIN binary frames; control frames close/ping/pong.
#  - round_trip() correlates response by envelope `id`; live query
#    notifications (messages without an `id` whose `result` is a
#    notification object) are queued, and next_notification() waits on the
#    socket for more. There are no threads: notifications are read
#    whenever the caller sends a request or asks for one.
# wss:// requires the same `-D HTTPS=1` build flag as the HTTPS transport.

from std.collections import List, Optional
from std.time import perf_counter_ns

from ..errors import fail_connection, fail_unsupported_feature
from ..cbor.codec import CborCodec
from ..cbor.value_codec import decode_value
from ..json.value import decode_json_value
from ..live.query import LiveNotification
from ..value.value import Value
from ._socket import (
    tcp_close,
    tcp_connect_fd,
    tcp_read_some,
    tcp_set_recv_timeout_ms,
    tcp_wait_readable,
    tcp_write_all,
)
from ._tls import (
    https_built,
    tls_close_session,
    tls_open_session,
    tls_pending,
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

# How long a blocking socket read waits before the connection is given up.
comptime _RECV_TIMEOUT_MS = 30_000


struct WebSocketTransport(Copyable, Movable):
    """Persistent connection. Lazy connect on first round_trip. Copyable
    because handles in the SDK clone the client by value; copies share
    the fd, which is fine for single-task use."""

    var endpoint: String
    var format: String
    # The subprotocol the server chose: "cbor.2", "cbor" or "json". Empty
    # until the handshake.
    var protocol: String
    var fd: Int32
    # Both 0 unless wss:// is in use, in which case I/O routes through
    # SSL_write / SSL_read.
    var tls_ssl: Int
    var tls_ctx: Int
    var tls_insecure: Bool
    var connected: Bool
    # Set once the connection has been open. A transport is never reopened:
    # a new socket would have none of the session's namespace, database or
    # authentication, so the client must connect() again instead.
    var opened: Bool
    var pending_notifications: List[LiveNotification]
    var receive_buffer: List[UInt8]

    def __init__(
        out self,
        endpoint: String,
        format: String = "cbor",
        tls_insecure: Bool = False,
    ):
        self.endpoint = endpoint
        self.format = format
        self.protocol = String("")
        self.fd = Int32(-1)
        self.tls_ssl = 0
        self.tls_ctx = 0
        self.tls_insecure = tls_insecure
        self.connected = False
        self.opened = False
        self.pending_notifications = List[LiveNotification]()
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

        self.fd = tcp_connect_fd(host, port, timeout_seconds=_RECV_TIMEOUT_MS // 1000)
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
        self.opened = True

    def wire_format(mut self) -> String:
        """Opens the connection if needed and returns the subprotocol the
        server chose: "cbor.2", "cbor" or "json"."""
        self._open()
        return self.protocol

    def _open(mut self):
        if not self.connected:
            if self.opened:
                fail_connection("websocket connection is closed; connect the client again")
            self.connect()

    def round_trip(mut self, payload: List[UInt8]) -> List[UInt8]:
        self._open()

        var request_id = self._peek_request_id(payload)

        var frame = build_client_frame(OPCODE_BINARY, payload, self._next_mask())
        self._raw_write(Span(frame))

        while True:
            var got = self._recv_frame()
            var body = got[1].copy()
            if not self._is_data(got[0], body):
                continue
            var body_id = self._envelope_id(body)
            if body_id and body_id.value() == request_id:
                return body^
            if not body_id and self._queue_if_notification(body):
                continue
            # Only one request is in flight, so anything else answers it
            # (an error without an id, when the server could not read the
            # request's id) rather than blocking for an id that may never
            # come.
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

    def next_notification(
        mut self,
        timeout_ms: Int = -1,
        query_id: Optional[String] = None,
    ) -> Optional[LiveNotification]:
        """The oldest queued notification (for `query_id`, if given),
        reading from the socket for up to `timeout_ms` milliseconds if none
        is queued yet. A negative timeout waits indefinitely; 0 only takes
        what has already arrived. None on timeout."""
        var found = self._pop_notification(query_id)
        if found or not self.connected:
            return found^
        var deadline = perf_counter_ns() + UInt(max(timeout_ms, 0)) * 1_000_000
        # Past the deadline the socket is read once more without waiting,
        # and after that only to finish a frame that is already partly
        # read: another live query's steady traffic would otherwise keep
        # the socket readable and this loop running.
        var last_read = False
        var finished_after_deadline = False
        while True:
            # Frames already buffered first; they may hold several messages.
            var frame = self._take_buffered_frame()
            if frame:
                if last_read:
                    finished_after_deadline = True
                var body = frame.value()[1].copy()
                if self._is_data(frame.value()[0], body):
                    # No request is in flight, so any data frame that isn't
                    # a notification is stray and dropped.
                    if self._queue_if_notification(body):
                        found = self._pop_notification(query_id)
                        if found:
                            return found^
                continue
            var wait_ms = -1
            if timeout_ms >= 0:
                var now = perf_counter_ns()
                if now >= deadline:
                    if last_read and (finished_after_deadline or len(self.receive_buffer) == 0):
                        return None
                    last_read = True
                    wait_ms = 0
                else:
                    # Round up, so a wait never ends before the deadline.
                    wait_ms = Int((deadline - now + 999_999) // 1_000_000)
            if not self._wait_readable(wait_ms):
                return None
            var read_ms = -1
            if timeout_ms >= 0:
                # The poll may have used most of the time left; a wss read
                # gets only what remains.
                var now = perf_counter_ns()
                read_ms = 1 if now >= deadline else Int((deadline - now + 999_999) // 1_000_000)
            self._read_more(read_ms)

    def take_notifications(mut self) -> List[LiveNotification]:
        """Every notification that has arrived, after one read of the
        socket within next_notification(0)'s bounds; a stream that keeps
        arriving is left for the next call."""
        if self.connected:
            # No notification has an empty query id, so this reads and
            # queues without returning one.
            _ = self.next_notification(0, Optional(String("")))
        var out = self.pending_notifications^
        self.pending_notifications = List[LiveNotification]()
        return out^

    def _pop_notification(mut self, query_id: Optional[String]) -> Optional[LiveNotification]:
        for i in range(len(self.pending_notifications)):
            if not query_id or self.pending_notifications[i].query_id == query_id.value():
                return Optional(self.pending_notifications.pop(i))
        return None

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
        # cbor.2 first: a 4.0 server picks it, and older ones fall back to
        # plain cbor.
        var protocol = String("json") if self.format == "json" else String("cbor.2, cbor")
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
            var chosen = check_handshake_response(String(unsafe_from_utf8=Span(head_bytes)), key, protocol)
            # A server that names no subprotocol speaks what the URL implies.
            if len(chosen) == 0:
                chosen = String("json") if self.format == "json" else String("cbor")
            self.protocol = chosen
        except e:
            fail_connection(String(e))

        for i in range(header_end, len(raw)):
            self.receive_buffer.append(raw[i])

    def _recv_frame(mut self) -> Tuple[UInt8, List[UInt8]]:
        while True:
            var frame = self._take_buffered_frame()
            if frame:
                return frame.value().copy()
            self._read_more()

    def _take_buffered_frame(mut self) -> Optional[Tuple[UInt8, List[UInt8]]]:
        var parsed = try_parse_frame(self.receive_buffer)
        if not parsed:
            return None
        var frame = parsed.value().copy()
        var remaining = List[UInt8]()
        for i in range(frame.bytes_consumed, len(self.receive_buffer)):
            remaining.append(self.receive_buffer[i])
        self.receive_buffer = remaining^
        return Optional(Tuple(frame.opcode, frame.payload.copy()))

    def _read_more(mut self, timeout_ms: Int = -1):
        """Reads what the socket has. With `timeout_ms`, a wss read waits
        at most that long: a readable socket may hold only part of a TLS
        record, and SSL_read would otherwise block for the rest."""
        # Read into a local to sidestep Mojo's alias checker; copying
        # into receive_buffer afterwards keeps it happy.
        var chunk = List[UInt8]()
        var got: Int
        @parameter
        if https_built():
            if self.tls_ssl != 0 and timeout_ms >= 0:
                tcp_set_recv_timeout_ms(self.fd, timeout_ms)
                try:
                    got = tls_read_some(self.tls_ssl, chunk, 4096, timeout_ok=True)
                finally:
                    tcp_set_recv_timeout_ms(self.fd, _RECV_TIMEOUT_MS)
                if got < 0:
                    return
            else:
                got = self._raw_read(chunk, 4096)
        else:
            got = self._raw_read(chunk, 4096)
        if got == 0:
            self._drop_connection()
            fail_connection("websocket: peer closed the connection")
        for i in range(got):
            self.receive_buffer.append(chunk[i])

    def _wait_readable(mut self, timeout_ms: Int) -> Bool:
        @parameter
        if https_built():
            if self.tls_ssl != 0 and tls_pending(self.tls_ssl) > 0:
                return True
        return tcp_wait_readable(self.fd, timeout_ms)

    def _is_data(mut self, opcode: UInt8, body: List[UInt8]) -> Bool:
        """Answers control frames; True for a text or binary message."""
        if opcode == OPCODE_PING:
            var pong = build_client_frame(OPCODE_PONG, body.copy(), self._next_mask())
            self._raw_write(Span(pong))
            return False
        if opcode == OPCODE_CLOSE:
            self._drop_connection()
            fail_connection("websocket peer sent close frame")
        return opcode == OPCODE_BINARY or opcode == OPCODE_TEXT

    def _peek_request_id(self, payload: List[UInt8]) -> String:
        # The SDK writes `id` first; the parser is non-tolerant by design.
        if self.format == "json":
            return _json_first_id(payload)
        return _cbor_first_id(payload)

    def _envelope_id(self, payload: List[UInt8]) -> Optional[String]:
        if self.format == "json":
            return _json_envelope_id(payload)
        return _cbor_envelope_id(payload)

    def _queue_if_notification(mut self, payload: List[UInt8]) -> Bool:
        """Queues `payload` if it is a live notification: a message with
        no `id` whose `result` is `{ id, action, record, result }`."""
        var message: Value
        try:
            if self.format == "json":
                message = decode_json_value(payload)
            else:
                message = decode_value(payload, self.protocol == "cbor.2")
        except:
            return False
        if not message.is_object() or message.contains("error"):
            return False
        var result = message.get("result")
        if not result or not result.value().contains("action"):
            return False
        try:
            self.pending_notifications.append(LiveNotification.from_value(result.value()))
        except:
            return False
        return True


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


def _json_envelope_id(payload: List[UInt8]) -> Optional[String]:
    """None when the top-level `id` is absent or null. A notification's
    nested `result.id` must not be mistaken for it."""
    try:
        var message = decode_json_value(payload)
        var id = message.get("id")
        if id and id.value().is_string():
            return Optional(id.value().as_string())
    except:
        pass
    return None
