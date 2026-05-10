from std.collections import List, Optional

from lightbug_http.connection import TCPConnection, create_connection
from lightbug_http.header import HeaderKey, Headers, parse_response_headers
from lightbug_http.http import HTTPRequest
from lightbug_http.uri import URI

from ..errors import fail_connection, fail_unsupported_feature
from .engine_trait import EngineCapabilities


struct LiveNotificationRaw:
    var query_id: String
    var action: String
    var record_raw: List[UInt8]

    def __init__(out self, query_id: String, action: String, record_raw: List[UInt8]):
        self.query_id = query_id
        self.action = action
        self.record_raw = record_raw


struct WebSocketTransport:
    var endpoint: String
    var connected: Bool
    var socket: Optional[TCPConnection]
    var receive_buffer: List[Byte]
    var pending_notifications: List[LiveNotificationRaw]

    def __init__(out self, endpoint: String):
        self.endpoint = endpoint
        self.connected = False
        self.socket = None
        self.receive_buffer = List[Byte]()
        self.pending_notifications = List[LiveNotificationRaw]()

    def connect(mut self) raises:
        if len(self.endpoint) == 0:
            fail_connection("websocket endpoint is empty")
        if self.endpoint.startswith("wss://"):
            fail_unsupported_feature(
                "wss transport is not available in the current pure-Mojo websocket backend yet"
            )

        var uri: URI
        try:
            uri = URI.parse(self.endpoint)
        except e:
            fail_connection("websocket endpoint parse failed: " + String(e))

        if uri.scheme != "ws":
            fail_connection("unsupported websocket scheme: " + uri.scheme)

        var conn = create_connection(uri.host, self._port(uri))
        self._handshake_with_cbor_subprotocol(conn, uri)
        self.socket = Optional(conn)
        self.receive_buffer = List[Byte]()
        self.connected = True

    def close(mut self):
        if self.socket:
            try:
                self.socket.value().close()
            except:
                pass
        self.socket = None
        self.connected = False

    def round_trip(mut self, payload: List[UInt8]) raises -> List[UInt8]:
        if not self.connected:
            self.connect()

        if not self.socket:
            fail_connection("websocket not initialized")

        self._send_frame(opcode=UInt8(0x2), payload=payload)

        while True:
            var frame = self._recv_frame()
            var opcode = frame[0]
            var body = frame[1]

            # Binary or text frame — check if it's an unsolicited notification
            if opcode == UInt8(0x2) or opcode == UInt8(0x1):
                if self._is_live_notification(body):
                    var notif = self._parse_notification(body)
                    if notif:
                        self.pending_notifications.append(notif.value())
                    continue
                return body

            # Ping -> Pong
            if opcode == UInt8(0x9):
                self._send_frame(opcode=UInt8(0xA), payload=body)
                continue

            # Close
            if opcode == UInt8(0x8):
                self.connected = False
                fail_connection("websocket connection closed by server")

    def _handshake_with_cbor_subprotocol(mut self, mut conn: TCPConnection, uri: URI) raises:
        var headers = Headers()
        headers[HeaderKey.UPGRADE] = "websocket"
        headers[HeaderKey.CONNECTION] = "Upgrade"
        headers["sec-websocket-version"] = "13"
        headers["sec-websocket-key"] = "dGhlIHNhbXBsZSBub25jZQ=="
        headers["sec-websocket-protocol"] = "cbor"

        var request = HTTPRequest(
            uri=uri,
            headers=headers,
            method="GET",
        )
        var request_bytes = request.encode()
        _ = conn.write(Span(request_bytes))

        var response_bytes = List[Byte](capacity=2048)
        while True:
            var chunk = List[Byte](capacity=2048)
            try:
                _ = conn.read(chunk)
            except e:
                fail_connection("websocket handshake read failed: " + String(e))
            response_bytes.extend(chunk)

            try:
                var parsed = parse_response_headers(Span(response_bytes))
                if parsed.status != 101:
                    fail_connection(
                        "websocket handshake failed with status: " + String(parsed.status)
                    )
                var upgrade = parsed.headers.get(HeaderKey.UPGRADE)
                if not upgrade or upgrade.value().lower() != "websocket":
                    fail_connection("websocket handshake missing Upgrade: websocket")
                return
            except:
                pass

    def _send_frame(mut self, opcode: UInt8, payload: List[UInt8]) raises:
        if not self.socket:
            fail_connection("websocket not initialized")

        var frame = List[Byte](capacity=len(payload) + 32)
        frame.append(UInt8(0x80) | (opcode & UInt8(0x0F)))

        var payload_len = len(payload)
        if payload_len < 126:
            frame.append(UInt8(0x80) | UInt8(payload_len))
        elif payload_len <= 0xFFFF:
            frame.append(UInt8(0x80 | 126))
            frame.append(UInt8((payload_len >> 8) & 0xFF))
            frame.append(UInt8(payload_len & 0xFF))
        else:
            frame.append(UInt8(0x80 | 127))
            frame.append(UInt8((payload_len >> 56) & 0xFF))
            frame.append(UInt8((payload_len >> 48) & 0xFF))
            frame.append(UInt8((payload_len >> 40) & 0xFF))
            frame.append(UInt8((payload_len >> 32) & 0xFF))
            frame.append(UInt8((payload_len >> 24) & 0xFF))
            frame.append(UInt8((payload_len >> 16) & 0xFF))
            frame.append(UInt8((payload_len >> 8) & 0xFF))
            frame.append(UInt8(payload_len & 0xFF))

        # Client->server frames must be masked.
        var mask = List[UInt8](capacity=4)
        mask.append(UInt8(0x12))
        mask.append(UInt8(0x34))
        mask.append(UInt8(0x56))
        mask.append(UInt8(0x78))

        for b in mask:
            frame.append(Byte(b))

        for i in range(payload_len):
            var masked = payload[i] ^ mask[i % 4]
            frame.append(Byte(masked))

        try:
            _ = self.socket.value().write(Span(frame))
        except e:
            self.connected = False
            fail_connection("websocket send failed: " + String(e))

    def _recv_frame(mut self) raises -> (UInt8, List[UInt8]):
        if not self.socket:
            fail_connection("websocket not initialized")

        self._fill_receive_buffer(2)

        var b0 = UInt8(self.receive_buffer[0])
        var b1 = UInt8(self.receive_buffer[1])
        var masked = (b1 & UInt8(0x80)) != UInt8(0)
        var payload_len = Int(b1 & UInt8(0x7F))
        var offset = 2

        if payload_len == 126:
            self._fill_receive_buffer(offset + 2)
            payload_len = (
                (Int(UInt8(self.receive_buffer[offset])) << 8)
                | Int(UInt8(self.receive_buffer[offset + 1]))
            )
            offset += 2
        elif payload_len == 127:
            self._fill_receive_buffer(offset + 8)
            payload_len = 0
            for i in range(8):
                payload_len = (payload_len << 8) | Int(UInt8(self.receive_buffer[offset + i]))
            offset += 8

        var mask = List[UInt8]()
        if masked:
            self._fill_receive_buffer(offset + 4)
            mask = List[UInt8](capacity=4)
            for i in range(4):
                mask.append(UInt8(self.receive_buffer[offset + i]))
            offset += 4

        self._fill_receive_buffer(offset + payload_len)

        var payload = List[UInt8](capacity=payload_len)
        for i in range(payload_len):
            var value = UInt8(self.receive_buffer[offset + i])
            if masked:
                value = value ^ mask[i % 4]
            payload.append(value)

        self._consume_receive_buffer(offset + payload_len)
        return (b0 & UInt8(0x0F), payload)

    def _fill_receive_buffer(mut self, min_len: Int) raises:
        while len(self.receive_buffer) < min_len:
            var chunk = List[Byte](capacity=4096)
            try:
                _ = self.socket.value().read(chunk)
            except e:
                self.connected = False
                fail_connection("websocket read failed: " + String(e))
            self.receive_buffer.extend(chunk)

    def _consume_receive_buffer(mut self, count: Int):
        if count <= 0:
            return
        if count >= len(self.receive_buffer):
            self.receive_buffer.clear()
            return

        var remaining = List[Byte](capacity=len(self.receive_buffer) - count)
        for i in range(count, len(self.receive_buffer)):
            remaining.append(self.receive_buffer[i])
        self.receive_buffer = remaining

    def is_connected(self) -> Bool:
        return self.connected

    def capabilities(self) -> EngineCapabilities:
        return EngineCapabilities.websocket()

    def pop_notification(mut self, query_id: String) -> Optional[LiveNotificationRaw]:
        for i in range(len(self.pending_notifications)):
            if self.pending_notifications[i].query_id == query_id:
                var notif = self.pending_notifications[i]
                var remaining = List[LiveNotificationRaw]()
                for j in range(len(self.pending_notifications)):
                    if j != i:
                        remaining.append(self.pending_notifications[j])
                self.pending_notifications = remaining
                return Optional(notif)
        return None

    def pop_any_notification(mut self) -> Optional[LiveNotificationRaw]:
        if len(self.pending_notifications) == 0:
            return None
        var notif = self.pending_notifications[0]
        var remaining = List[LiveNotificationRaw]()
        for i in range(1, len(self.pending_notifications)):
            remaining.append(self.pending_notifications[i])
        self.pending_notifications = remaining
        return Optional(notif)

    def _try_drain_one_frame(mut self) raises:
        if not self.socket or not self.connected:
            return
        try:
            var conn = self.socket.value()
            conn.set_recv_timeout(0)
            var chunk = List[Byte](capacity=4096)
            try:
                _ = conn.read(chunk)
                self.receive_buffer.extend(chunk)
                if len(self.receive_buffer) >= 2:
                    var frame = self._recv_frame()
                    var opcode = frame[0]
                    var body = frame[1]
                    if opcode == UInt8(0x2) or opcode == UInt8(0x1):
                        if self._is_live_notification(body):
                            var notif = self._parse_notification(body)
                            if notif:
                                self.pending_notifications.append(notif.value())
            except:
                pass
            try:
                conn.set_recv_timeout(30)
            except:
                pass
        except:
            pass

    def _is_live_notification(self, payload: List[UInt8]) -> Bool:
        if len(payload) < 4:
            return False
        var first = Int(payload[0])
        if (first >> 5) != 5:
            return False
        # "id" as CBOR text string: 0x62 0x69 0x64 followed by null 0xF6
        for i in range(len(payload) - 3):
            if (payload[i] == 0x62 and payload[i + 1] == 0x69
                    and payload[i + 2] == 0x64):
                if i + 3 < len(payload) and payload[i + 3] == 0xF6:
                    return True
        return False

    def _parse_notification(self, payload: List[UInt8]) -> Optional[LiveNotificationRaw]:
        # Minimal extraction: find "action" string value and record CBOR bytes
        var action = self._extract_text_field(payload, "action")
        var query_id = self._extract_text_field(payload, "id")
        if len(action) == 0:
            action = "UPDATE"
        return Optional(LiveNotificationRaw(query_id=query_id, action=action, record_raw=payload))

    def _extract_text_field(self, payload: List[UInt8], field: String) -> String:
        var field_bytes = List(field.as_bytes())
        var field_len = len(field_bytes)
        if len(payload) < field_len + 2:
            return ""
        for i in range(len(payload) - field_len - 1):
            # CBOR text string: major type 3, length = field_len
            var header = Int(payload[i])
            if (header >> 5) == 3 and (header & 0x1F) == field_len:
                var match = True
                for j in range(field_len):
                    if i + 1 + j >= len(payload) or payload[i + 1 + j] != UInt8(field_bytes[j]):
                        match = False
                        break
                if match:
                    var val_start = i + 1 + field_len
                    if val_start < len(payload):
                        var vh = Int(payload[val_start])
                        if (vh >> 5) == 3:
                            var vlen = vh & 0x1F
                            if val_start + 1 + vlen <= len(payload):
                                var out = List[UInt8](capacity=vlen)
                                for k in range(vlen):
                                    out.append(payload[val_start + 1 + k])
                                return String(unsafe_from_utf8=Span(out))
        return ""

    def _port(self, uri: URI) -> UInt16:
        if uri.port:
            return uri.port.value()
        return UInt16(80)
