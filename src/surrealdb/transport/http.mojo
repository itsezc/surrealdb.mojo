from std.collections import List, Optional

from lightbug_http.connection import create_connection
from lightbug_http.header import HeaderKey, Headers, parse_response_headers
from lightbug_http.http import HTTPRequest, HTTPResponse
from lightbug_http.uri import URI

from ..errors import fail_connection, fail_protocol, fail_unsupported_feature
from .engine_trait import EngineCapabilities


struct HttpTransport:
    var endpoint: String
    var auth_header: Optional[String]
    var namespace: Optional[String]
    var database: Optional[String]
    var timeout_ms: Int

    def __init__(
        out self,
        endpoint: String,
        auth_header: Optional[String] = None,
        namespace: Optional[String] = None,
        database: Optional[String] = None,
        timeout_ms: Int = 10000,
    ):
        self.endpoint = endpoint
        self.auth_header = auth_header
        self.namespace = namespace
        self.database = database
        self.timeout_ms = timeout_ms

    def round_trip(mut self, payload: List[UInt8]) raises -> List[UInt8]:
        if len(self.endpoint) == 0:
            fail_connection("http endpoint is empty")

        var uri: URI
        try:
            uri = URI.parse(self.endpoint)
        except e:
            fail_connection("http endpoint parse failed: " + String(e))

        if uri.scheme == "https":
            fail_unsupported_feature(
                "https transport is not available in the current pure-Mojo HTTP backend yet"
            )
        if uri.scheme != "http":
            fail_connection("unsupported http scheme: " + uri.scheme)

        var headers = Headers()
        headers[HeaderKey.CONTENT_TYPE] = "application/cbor"
        headers[HeaderKey.ACCEPT] = "application/cbor"
        headers[HeaderKey.CONNECTION] = "close"

        if self.auth_header:
            headers[HeaderKey.AUTHORIZATION] = self.auth_header.value()
        if self.namespace:
            headers["surreal-ns"] = self.namespace.value()
        if self.database:
            headers["surreal-db"] = self.database.value()

        var body = List[Byte](capacity=len(payload))
        for b in payload:
            body.append(Byte(b))

        var request = HTTPRequest(
            uri=uri,
            headers=headers,
            method="POST",
            body=body,
        )
        var request_bytes = request.encode()

        var conn = create_connection(uri.host, self._port(uri))
        if self.timeout_ms > 0:
            try:
                var timeout_seconds = self.timeout_ms / 1000
                if timeout_seconds < 1:
                    timeout_seconds = 1
                conn.set_recv_timeout(timeout_seconds)
            except:
                pass

        try:
            _ = conn.write(Span(request_bytes))
        except e:
            fail_connection("http write failed: " + String(e))

        var raw_response = List[Byte](capacity=4096)
        var headers_parsed = False
        var expect_total_bytes = -1
        var chunked_encoding = False
        while True:
            var chunk = List[Byte](capacity=4096)
            try:
                _ = conn.read(chunk)
                raw_response.extend(chunk)

                if not headers_parsed:
                    try:
                        var parsed = parse_response_headers(Span(raw_response))
                        headers_parsed = True
                        expect_total_bytes = parsed.bytes_consumed + parsed.headers.content_length()
                        var transfer_encoding = parsed.headers.get(HeaderKey.TRANSFER_ENCODING)
                        if transfer_encoding and "chunked" in transfer_encoding.value().lower():
                            chunked_encoding = True
                    except:
                        pass

                if headers_parsed and not chunked_encoding and expect_total_bytes >= 0:
                    if len(raw_response) >= expect_total_bytes:
                        break
            except e:
                if "EOF" in String(e):
                    break
                fail_connection("http read failed: " + String(e))

        try:
            conn.close()
        except:
            pass

        var response: HTTPResponse
        try:
            response = HTTPResponse.from_bytes(Span(raw_response))
        except e:
            fail_protocol("http response parse failed: " + String(e))

        if response.status_code < 200 or response.status_code >= 300:
            fail_connection("http status failure: " + String(response.status_code))

        var out = List[UInt8](capacity=len(response.body_raw))
        for b in response.body_raw:
            out.append(UInt8(b))
        return out

    def is_connected(self) -> Bool:
        return len(self.endpoint) > 0

    def close(mut self):
        pass

    def capabilities(self) -> EngineCapabilities:
        return EngineCapabilities.http()

    def _port(self, uri: URI) -> UInt16:
        if uri.port:
            return uri.port.value()
        return UInt16(80)
