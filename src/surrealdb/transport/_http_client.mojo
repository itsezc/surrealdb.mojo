from std.collections import List, Optional

from ..errors import fail_connection, fail_protocol
from ._socket import TcpSocket
from ._tls import TlsConnection, https_built


struct HttpUrl(Copyable, Movable):
    var scheme: String
    var host: String
    var port: UInt16
    var path: String

    def __init__(out self, scheme: String, host: String, port: UInt16, path: String):
        self.scheme = scheme
        self.host = host
        self.port = port
        self.path = path


def parse_http_url(url: String) -> HttpUrl:
    """Parse `http://host[:port]/path` and `https://host[:port]/path` URLs.

    HTTPS is only usable when the consumer built the binary with
    `-D HTTPS=1` and linked against OpenSSL. `https://` URLs parse
    successfully on every build so that the routing decision can live
    in `http_post_cbor`, which raises a clearer error if HTTPS isn't
    available.
    """
    var rest: String
    var scheme: String
    var default_port: UInt16
    if url.startswith("http://"):
        scheme = "http"
        rest = String(url[7:len(url)])
        default_port = UInt16(80)
    elif url.startswith("https://"):
        scheme = "https"
        rest = String(url[8:len(url)])
        default_port = UInt16(443)
    else:
        fail_connection("unsupported url scheme (expected http:// or https://): " + url)
        return HttpUrl("", "", UInt16(0), "")

    # Split host[:port] from path.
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

    # Split host and port.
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
            fail_connection("invalid http port: " + String(p))
            return HttpUrl("", "", UInt16(0), "")
        port = UInt16(p)

    return HttpUrl(scheme, host^, port, path^)




def _find_double_crlf(buf: List[UInt8]) -> Int:
    """Return the index after the first \\r\\n\\r\\n, or -1 if not present."""
    if len(buf) < 4:
        return -1
    for i in range(len(buf) - 3):
        if (
            buf[i] == UInt8(0x0D)
            and buf[i + 1] == UInt8(0x0A)
            and buf[i + 2] == UInt8(0x0D)
            and buf[i + 3] == UInt8(0x0A)
        ):
            return i + 4
    return -1


def _parse_status_line(line: String) -> Int:
    """Parse `HTTP/1.x <status> <reason>` and return the status code, or -1."""
    var sp1 = -1
    for i in range(len(line)):
        if line[i:i + 1] == " ":
            sp1 = i
            break
    if sp1 < 0:
        return -1
    var rest = String(line[sp1 + 1:len(line)])
    var sp2 = -1
    for i in range(len(rest)):
        if rest[i:i + 1] == " ":
            sp2 = i
            break
    var code_str: String
    if sp2 < 0:
        code_str = rest^
    else:
        code_str = String(rest[0:sp2])
    return atol(code_str)


def _header_value(headers: String, name_lower: String) -> Optional[String]:
    """Case-insensitive lookup of an HTTP header value in a CRLF-joined block."""
    var i = 0
    while i < len(headers):
        var eol = -1
        for j in range(i, len(headers) - 1):
            if headers[j:j + 1] == "\r" and headers[j + 1:j + 2] == "\n":
                eol = j
                break
        if eol < 0:
            eol = len(headers)
        var line = String(headers[i:eol])
        var colon = -1
        for j in range(len(line)):
            if line[j:j + 1] == ":":
                colon = j
                break
        if colon > 0:
            var key = String(line[0:colon]).lower()
            if key == name_lower:
                var v = String(line[colon + 1:len(line)])
                # strip leading spaces
                var start = 0
                while start < len(v) and v[start:start + 1] == " ":
                    start += 1
                return Optional(String(v[start:len(v)]))
        i = eol + 2

    return None


def _build_request_head(
    url: HttpUrl,
    body_len: Int,
    auth_header: Optional[String],
    namespace: Optional[String],
    database: Optional[String],
    content_type: String,
) -> String:
    var head = String("POST ") + url.path + " HTTP/1.1\r\n"
    head += "Host: " + url.host + ":" + String(url.port) + "\r\n"
    head += "Content-Type: " + content_type + "\r\n"
    head += "Accept: " + content_type + "\r\n"
    head += "Content-Length: " + String(body_len) + "\r\n"
    head += "Connection: close\r\n"
    if auth_header:
        head += "Authorization: " + auth_header.value() + "\r\n"
    if namespace:
        head += "Surreal-NS: " + namespace.value() + "\r\n"
    if database:
        head += "Surreal-DB: " + database.value() + "\r\n"
    head += "\r\n"
    return head^


def _drive_tcp(
    url: HttpUrl,
    head: String,
    body: List[UInt8],
    timeout_s: Int,
) -> List[UInt8]:
    var sock = TcpSocket(url.host, url.port, timeout_seconds=timeout_s)
    sock.write_all(Span(head.as_bytes()))
    sock.write_all(Span(body))

    var raw = List[UInt8]()
    var header_end = -1
    var content_length = -1
    while True:
        var got = sock.read_some(raw, 4096)
        if got == 0:
            break

        if header_end < 0:
            header_end = _find_double_crlf(raw)
            if header_end > 0:
                var head_block = List[UInt8](capacity=header_end)
                for i in range(header_end - 4):
                    head_block.append(raw[i])
                var head_str = String(unsafe_from_utf8=Span(head_block))
                var cl = _header_value(head_str, "content-length")
                if cl:
                    content_length = atol(cl.value())

        if header_end >= 0 and content_length >= 0:
            if len(raw) >= header_end + content_length:
                break

    sock.close()
    return raw^


def _drive_tls(
    url: HttpUrl,
    head: String,
    body: List[UInt8],
    timeout_s: Int,
    tls_insecure: Bool,
) -> List[UInt8]:
    @parameter
    if not https_built():
        fail_connection(
            "https transport requires building with `-D HTTPS=1` and"
            " `-Xlinker -lssl -Xlinker -lcrypto`"
        )
        return List[UInt8]()

    @parameter
    if https_built():
        var conn = TlsConnection(
            url.host,
            url.port,
            timeout_seconds=timeout_s,
            insecure=tls_insecure,
        )
        conn.write_all(Span(head.as_bytes()))
        conn.write_all(Span(body))

        var raw = List[UInt8]()
        var header_end = -1
        var content_length = -1
        while True:
            var got = conn.read_some(raw, 4096)
            if got == 0:
                break

            if header_end < 0:
                header_end = _find_double_crlf(raw)
                if header_end > 0:
                    var head_block = List[UInt8](capacity=header_end)
                    for i in range(header_end - 4):
                        head_block.append(raw[i])
                    var head_str = String(unsafe_from_utf8=Span(head_block))
                    var cl = _header_value(head_str, "content-length")
                    if cl:
                        content_length = atol(cl.value())

            if header_end >= 0 and content_length >= 0:
                if len(raw) >= header_end + content_length:
                    break

        conn.close()
        return raw^

    return List[UInt8]()


def http_post_cbor(
    url: HttpUrl,
    body: List[UInt8],
    auth_header: Optional[String],
    namespace: Optional[String],
    database: Optional[String],
    timeout_ms: Int,
    tls_insecure: Bool = False,
    content_type: String = "application/cbor",
) -> Tuple[Int, List[UInt8]]:
    """Send a POST with an application/cbor body and parse the response.

    Uses Connection: close + Content-Length framing, which is what the
    SurrealDB RPC endpoint returns. Transfer-Encoding: chunked isn't
    handled.

    For `https://` URLs the body is routed through `_drive_tls`, which
    requires the binary to be built with `-D HTTPS=1` and linked against
    OpenSSL. For plain `http://` URLs the request goes over a raw TCP
    socket with no extra dependencies.
    """
    var timeout_s = timeout_ms // 1000
    if timeout_s < 1:
        timeout_s = 1

    var head = _build_request_head(
        url, len(body), auth_header, namespace, database, content_type
    )

    var raw: List[UInt8]
    if url.scheme == "https":
        raw = _drive_tls(url, head, body, timeout_s, tls_insecure)
    else:
        raw = _drive_tcp(url, head, body, timeout_s)

    var header_end = _find_double_crlf(raw)
    if header_end < 0:
        fail_protocol("http response has no header terminator")
        return Tuple(-1, List[UInt8]())

    var status_eol = -1
    for i in range(header_end - 4):
        if raw[i] == UInt8(0x0D) and raw[i + 1] == UInt8(0x0A):
            status_eol = i
            break
    if status_eol < 0:
        fail_protocol("http response has malformed status line")
        return Tuple(-1, List[UInt8]())

    var status_bytes = List[UInt8](capacity=status_eol)
    for i in range(status_eol):
        status_bytes.append(raw[i])
    var status = _parse_status_line(String(unsafe_from_utf8=Span(status_bytes)))

    # Look up Content-Length to know how many body bytes to slice.
    var head_block = List[UInt8](capacity=header_end)
    for i in range(header_end - 4):
        head_block.append(raw[i])
    var head_str = String(unsafe_from_utf8=Span(head_block))
    var cl = _header_value(head_str, "content-length")
    var content_length = -1
    if cl:
        content_length = atol(cl.value())

    var body_out = List[UInt8]()
    if content_length >= 0:
        var end = header_end + content_length
        if end > len(raw):
            end = len(raw)
        for i in range(header_end, end):
            body_out.append(raw[i])
    else:
        for i in range(header_end, len(raw)):
            body_out.append(raw[i])

    return Tuple(status, body_out^)
