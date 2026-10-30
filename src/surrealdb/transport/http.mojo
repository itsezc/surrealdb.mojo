from std.collections import List, Optional

from ..cbor.codec import CborCodec
from ..errors import fail_connection
from ..types import RpcRequest
from ._http_client import parse_http_url, http_post_cbor
from .engine_trait import EngineCapabilities

comptime _CBOR = "application/cbor"
comptime _CBOR2 = "application/cbor; v=2"


struct HttpTransport(Copyable, Movable):
    """One-shot HTTP/1.1 engine. `format` only picks the Content-Type /
    Accept headers; the body is whatever the codec produced.

    With `format` "cbor" the transport asks for cbor.2 once, with a
    `version` request (see `wire_format`), and uses it from then on if the
    server agrees. Servers before 4.0 answer in plain cbor."""

    var endpoint: String
    var auth_header: Optional[String]
    var namespace: Optional[String]
    var database: Optional[String]
    var timeout_ms: Int
    var tls_insecure: Bool
    var format: String
    var negotiated: Bool
    var cbor2: Bool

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
        self.negotiated = format == "json"
        self.cbor2 = False

    def wire_format(mut self) -> String:
        """"json", "cbor.2" or "cbor". The first call with `format` "cbor"
        sends `version` with `Accept: application/cbor; v=2`, which needs no
        authentication, and reads the reply's Content-Type."""
        if self.format == "json":
            return "json"
        if not self.negotiated:
            var probe = CborCodec().encode_rpc_request(RpcRequest(id="0", method="version"))
            var resp = self._post(probe, String(_CBOR), String(_CBOR2))
            self.cbor2 = is_cbor2_media_type(resp[1])
            self.negotiated = True
        return "cbor.2" if self.cbor2 else "cbor"

    def round_trip(mut self, payload: List[UInt8]) -> List[UInt8]:
        var content_type = String("application/json")
        if self.format != "json":
            content_type = String(_CBOR2) if self.cbor2 else String(_CBOR)
        return self._post(payload, content_type, content_type)[0].copy()

    def _post(
        mut self, payload: List[UInt8], content_type: String, accept: String
    ) -> Tuple[List[UInt8], String]:
        """The body and Content-Type of a 2xx reply."""
        if len(self.endpoint) == 0:
            fail_connection("http endpoint is empty")

        var url = parse_http_url(self.endpoint)

        var resp = http_post_cbor(
            url,
            payload,
            self.auth_header,
            self.namespace,
            self.database,
            self.timeout_ms,
            self.tls_insecure,
            content_type,
            accept,
        )

        var status = resp[0]
        if status < 200 or status >= 300:
            fail_connection("http status failure: " + String(status))

        return Tuple(resp[1].copy(), resp[2])

    def is_connected(self) -> Bool:
        return len(self.endpoint) > 0

    def close(mut self):
        pass

    def capabilities(self) -> EngineCapabilities:
        return EngineCapabilities.http()


fn is_cbor2_media_type(content_type: String) -> Bool:
    """Whether a Content-Type is `application/cbor` with parameter `v=2`."""
    var parts = content_type.split(";")
    if len(parts) == 0 or String(parts[0]).strip().lower() != _CBOR:
        return False
    for i in range(1, len(parts)):
        var param = String(parts[i]).replace(" ", "").lower()
        if param == "v=2" or param == 'v="2"':
            return True
    return False
