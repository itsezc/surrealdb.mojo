"""OpenSSL FFI bindings for the HTTPS transport.

Every OpenSSL call sits behind a comptime gate. Code paths that touch
TLS only get compiled when the consumer builds with `-D HTTPS=1` and
passes `-Xlinker -lssl -Xlinker -lcrypto` to the linker. Builds without
the flag (and `mojo run` invocations) never reference the OpenSSL
symbols, so the SDK remains usable for plain HTTP without OpenSSL on
the system.

The bindings deliberately use `Int` for every `void *` / handle. This
keeps the function signatures concrete (parametric pointer types are
rejected by Mojo's dynamic call machinery) and matches the C ABI on
64-bit platforms where pointers are pointer-sized integers.
"""

from sys.ffi import external_call
from sys.param_env import is_defined
from memory import UnsafePointer

from ..errors import fail_connection
from ._socket import TcpSocket


@parameter
fn https_built() -> Bool:
    """True when the consumer asked for HTTPS at build time."""
    return is_defined["HTTPS"]()


# SSL_ctrl command numbers and constants we need. Values are from
# OpenSSL 3.x headers and are stable across the 1.1.x / 3.x series.
comptime _SSL_CTRL_SET_TLSEXT_HOSTNAME: Int32 = 55
comptime _TLSEXT_NAMETYPE_host_name: Int = 0
comptime _SSL_VERIFY_PEER: Int32 = 1


struct TlsConnection(Movable):
    """Owns an OpenSSL `SSL` and its `SSL_CTX`, plus the underlying TCP
    socket. The socket is kept inside the struct so destruction order is
    deterministic: shutdown the TLS session, free the SSL, free the CTX,
    then close the TCP fd."""

    var ctx: Int
    var ssl: Int
    var socket: TcpSocket

    def __init__(
        out self,
        host: String,
        port: UInt16,
        timeout_seconds: Int = 30,
        insecure: Bool = False,
    ):
        @parameter
        if not https_built():
            fail_connection(
                "https transport requires building with `-D HTTPS=1` and"
                " `-Xlinker -lssl -Xlinker -lcrypto`"
            )
            self.ctx = 0
            self.ssl = 0
            self.socket = TcpSocket(host, port, timeout_seconds=timeout_seconds)
            return

        # Open the raw TCP socket first; failure here doesn't allocate
        # any OpenSSL state.
        var sock = TcpSocket(host, port, timeout_seconds=timeout_seconds)

        @parameter
        if https_built():
            var method = external_call["TLS_client_method", Int]()
            if method == 0:
                fail_connection("TLS_client_method returned null")
            var ctx = external_call["SSL_CTX_new", Int](method)
            if ctx == 0:
                fail_connection("SSL_CTX_new failed")

            if not insecure:
                # Trust the system root store. SSL_CTX_set_default_verify_paths
                # returns 1 on success.
                var rc = external_call["SSL_CTX_set_default_verify_paths", Int32](ctx)
                if rc != 1:
                    _ = external_call["SSL_CTX_free", Int32](ctx)
                    fail_connection("SSL_CTX_set_default_verify_paths failed")

            # SSL_VERIFY_PEER (1) when verifying, SSL_VERIFY_NONE (0) when
            # the caller has opted out (self-signed dev fixtures).
            var verify_mode = _SSL_VERIFY_PEER
            if insecure:
                verify_mode = Int32(0)
            var null_cb: Int = 0
            _ = external_call["SSL_CTX_set_verify", Int32](
                ctx, verify_mode, null_cb
            )

            var ssl = external_call["SSL_new", Int](ctx)
            if ssl == 0:
                _ = external_call["SSL_CTX_free", Int32](ctx)
                fail_connection("SSL_new failed")

            # Attach the OpenSSL session to our TCP socket.
            var fd_rc = external_call["SSL_set_fd", Int32](ssl, sock.fd)
            if fd_rc != 1:
                _ = external_call["SSL_free", Int32](ssl)
                _ = external_call["SSL_CTX_free", Int32](ctx)
                fail_connection("SSL_set_fd failed")

            # SNI: send the server hostname in the TLS ClientHello so
            # virtual-hosted endpoints (SurrealDB Cloud, Cloudflare, ...)
            # route to the right backend.
            var host_c = host
            var host_ptr = host_c.as_c_string_slice().unsafe_ptr()
            _ = external_call["SSL_ctrl", Int](
                ssl,
                _SSL_CTRL_SET_TLSEXT_HOSTNAME,
                _TLSEXT_NAMETYPE_host_name,
                host_ptr,
            )

            # Drive the handshake.
            var hs_rc = external_call["SSL_connect", Int32](ssl)
            if hs_rc != 1:
                var err = external_call["SSL_get_error", Int32](ssl, hs_rc)
                _ = external_call["SSL_free", Int32](ssl)
                _ = external_call["SSL_CTX_free", Int32](ctx)
                fail_connection(
                    "TLS handshake failed (SSL_get_error="
                    + String(err)
                    + ")"
                )

            self.ctx = ctx
            self.ssl = ssl
            self.socket = sock^
        else:
            # Unreachable when https_built() is False (we returned above),
            # but Mojo's flow analysis needs an initializer on every
            # branch.
            self.ctx = 0
            self.ssl = 0
            self.socket = sock^

    fn __moveinit__(out self, deinit existing: Self):
        self.ctx = existing.ctx
        self.ssl = existing.ssl
        self.socket = existing.socket^

    def write_all(mut self, data: Span[UInt8]):
        @parameter
        if not https_built():
            fail_connection("https not built")
            return

        @parameter
        if https_built():
            var total = 0
            var n = len(data)
            while total < n:
                var sent = external_call["SSL_write", Int32](
                    self.ssl,
                    data.unsafe_ptr() + total,
                    Int32(n - total),
                )
                if sent <= 0:
                    var err = external_call["SSL_get_error", Int32](
                        self.ssl, sent
                    )
                    fail_connection(
                        "SSL_write failed (SSL_get_error="
                        + String(err)
                        + ")"
                    )
                total += Int(sent)

    def read_some(mut self, mut buf: List[UInt8], max_bytes: Int) -> Int:
        @parameter
        if not https_built():
            fail_connection("https not built")
            return 0

        @parameter
        if https_built():
            var tmp = List[UInt8](capacity=max_bytes)
            for _ in range(max_bytes):
                tmp.append(UInt8(0))
            var got = external_call["SSL_read", Int32](
                self.ssl,
                tmp.unsafe_ptr(),
                Int32(max_bytes),
            )
            if got < 0:
                var err = external_call["SSL_get_error", Int32](
                    self.ssl, got
                )
                # SSL_ERROR_ZERO_RETURN (6) or SSL_ERROR_SYSCALL on EOF
                # are treated like a clean close.
                if err == 6 or err == 5:
                    return 0
                fail_connection(
                    "SSL_read failed (SSL_get_error="
                    + String(err)
                    + ")"
                )
            var n = Int(got)
            for i in range(n):
                buf.append(tmp[i])
            return n
        return 0

    fn close(mut self):
        @parameter
        if https_built():
            if self.ssl != 0:
                _ = external_call["SSL_shutdown", Int32](self.ssl)
                _ = external_call["SSL_free", Int32](self.ssl)
                self.ssl = 0
            if self.ctx != 0:
                _ = external_call["SSL_CTX_free", Int32](self.ctx)
                self.ctx = 0
        self.socket.close()

    fn __del__(deinit self):
        @parameter
        if https_built():
            if self.ssl != 0:
                _ = external_call["SSL_shutdown", Int32](self.ssl)
                _ = external_call["SSL_free", Int32](self.ssl)
            if self.ctx != 0:
                _ = external_call["SSL_CTX_free", Int32](self.ctx)
