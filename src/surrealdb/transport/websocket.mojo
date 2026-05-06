from std.collections import List, Optional

from lightbug_http.connection import TCPConnection, create_connection
from lightbug_http.header import HeaderKey, Headers, parse_response_headers
from lightbug_http.http import HTTPRequest
from lightbug_http.uri import URI

from ..errors import fail_connection, fail_unsupported_feature

struct WebSocketTransport:
    var endpoint: String
    var connected: Bool
    var socket: Optional[TCPConnection]
    var receive_buffer: List[Byte]

    def __init__(out self, endpoint: String):
        self.endpoint = endpoint
        self.connected = False
        self.socket = None
        self.receive_buffer = List[Byte]()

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

            # Binary frame
            if opcode == UInt8(0x2):
                return body

            # Text frame fallback
            if opcode == UInt8(0x1):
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

    def _port(self, uri: URI) -> UInt16:
        if uri.port:
            return uri.port.value()
        return UInt16(80)
