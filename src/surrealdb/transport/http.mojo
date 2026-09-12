from std.collections import List, Optional

from ..errors import fail_connection
from ._http_client import parse_http_url, http_post_cbor
from .engine_trait import EngineCapabilities


struct HttpTransport(Copyable, Movable):
    """One-shot HTTP/1.1 engine. `format` only picks the Content-Type /
    Accept headers; the body is whatever the codec produced."""

    var endpoint: String
    var auth_header: Optional[String]
    var namespace: Optional[String]
    var database: Optional[String]
    var timeout_ms: Int
    var tls_insecure: Bool
    var format: String

    def __init__(
        out self,
        endpoint: String,
        auth_header: Optional[String] = None,
        namespace: Optional[String] = None,
        database: Optional[String] = None,
        timeout_ms: Int = 10000,
        tls_insecure: Bool = False,
        format: String = "cbor",
    ):
        self.endpoint = endpoint
        self.auth_header = auth_header
        self.namespace = namespace
        self.database = database
        self.timeout_ms = timeout_ms
        self.tls_insecure = tls_insecure
        self.format = format

    def round_trip(mut self, payload: List[UInt8]) raises -> List[UInt8]:
        if self.endpoint.byte_length() == 0:
            fail_connection("http endpoint is empty")

        var url = parse_http_url(self.endpoint)

        var content_type = String("application/cbor")
        if self.format == "json":
            content_type = String("application/json")

        var resp = http_post_cbor(
            url,
            payload,
            self.auth_header,
            self.namespace,
            self.database,
            self.timeout_ms,
            self.tls_insecure,
            content_type,
        )

        var status = resp[0]
        var body = resp[1].copy()
        if status < 200 or status >= 300:
            fail_connection("http status failure: " + String(status))

        return body^

    def is_connected(self) -> Bool:
        return self.endpoint.byte_length() > 0

    def close(mut self):
        pass

    def capabilities(self) -> EngineCapabilities:
        return EngineCapabilities.http()
