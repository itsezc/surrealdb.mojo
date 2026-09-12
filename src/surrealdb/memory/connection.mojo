# Shared connection plumbing for the end-user and management clients.
#
# A `Connection` owns the base URL, API key, timeout, and retry policy, and
# knows how to issue a single request: build the URL, attach the standard
# headers (`API-KEY`, `Accept`, `User-Agent`, and an `Idempotency-Key` for
# marked writes), retry idempotent calls on transient failures, and map a
# non-2xx response onto a typed `MemoryApiError`.
#
# Auth follows the OpenAPI security scheme in `doc/spec/enduser.swagger.json`:
# an `API-KEY` request header (no `Bearer` prefix). The key is taken from the
# constructor or, when omitted, the `AGENT_MEMORY_API_KEY` environment variable.

from std.collections import List, Optional
from std.os import getenv

from ..transport._http_client import HttpUrl, parse_http_url

from .errors import raise_for_status, fail_transport, MemoryErrorKind
from .http import Header, HttpResponse, http_request
from .json import parse_json
from .retry import (
    RetryPolicy,
    idempotency_key,
    is_retryable_status,
    backoff_ms,
    sleep_ms,
)
from .._bytes import byte_str, bytes_str, byte_at, matches_at, find_bytes

comptime DEFAULT_BASE_URL = "https://api.spectron.dev"
comptime SDK_VERSION = "0.1.0"


def resolve_token(api_key: Optional[String]) raises -> String:
    if api_key and (api_key.value()).byte_length() > 0:
        return api_key.value()
    var from_env = getenv("AGENT_MEMORY_API_KEY", "")
    if from_env.byte_length() > 0:
        return from_env
    raise Error(
        MemoryErrorKind.AUTH
        + "(-1): no API key provided; pass `api_key` or set AGENT_MEMORY_API_KEY"
    )


def _strip_trailing_slash(s: String) -> String:
    if s.byte_length() > 0 and matches_at(s, s.byte_length() - 1, "/"):
        return (byte_str(s, 0, s.byte_length() - 1))
    return s


struct Connection(Copyable, Movable):
    var base_url: String
    var token: String
    var timeout_ms: Int
    var tls_insecure: Bool
    var retry: RetryPolicy

    def __init__(
        out self,
        base_url: String,
        token: String,
        timeout_ms: Int = 30000,
        tls_insecure: Bool = False,
        retry: RetryPolicy = RetryPolicy(),
    ):
        self.base_url = _strip_trailing_slash(base_url)
        self.token = token
        self.timeout_ms = timeout_ms
        self.tls_insecure = tls_insecure
        self.retry = retry.copy()

    def _user_agent(self) -> String:
        return String("surrealdb-memory-mojo/") + SDK_VERSION

    def _headers(
        self,
        content_type: Optional[String],
        accept: String,
        on_behalf_of: Optional[String] = None,
    ) -> List[Header]:
        var headers = List[Header]()
        # The spec's securityScheme is {type: http, scheme: bearer}; an older
        # revision used a raw API-KEY header, which the server no longer reads.
        headers.append(Header("Authorization", "Bearer " + self.token))
        headers.append(Header("Accept", accept))
        headers.append(Header("User-Agent", self._user_agent()))
        if content_type:
            headers.append(Header("Content-Type", content_type.value()))
        if on_behalf_of and (on_behalf_of.value()).byte_length() > 0:
            headers.append(
                Header("X-Spectron-On-Behalf-Of", on_behalf_of.value())
            )
        return headers^

    def request(
        self,
        method: String,
        path: String,
        body_text: Optional[String] = None,
        idempotent: Bool = False,
        accept: String = "application/json",
        query: String = "",
        on_behalf_of: Optional[String] = None,
    ) raises -> HttpResponse:
        """Issue a JSON (or empty-body) request and return the raw response.

        `idempotent` marks a call as safe to retry and, when a body is present,
        attaches a derived `Idempotency-Key`. GET requests always retry. The
        idempotency key is keyed off `path` (without the query string), matching
        the reference SDKs."""
        var url = parse_http_url(self.base_url + path + query)

        var body = List[UInt8]()
        var content_type: Optional[String] = None
        if body_text:
            for b in body_text.value().as_bytes():
                body.append(b)
            content_type = Optional(String("application/json"))

        var headers = self._headers(content_type, accept, on_behalf_of)
        if idempotent and body_text:
            headers.append(
                Header(
                    "Idempotency-Key",
                    idempotency_key(
                        method,
                        path,
                        body_text.value(),
                        self.retry.bucket_seconds,
                    ),
                )
            )

        var may_retry = method == "GET" or idempotent
        var response = self._send_with_retry(
            url, method, headers, body, may_retry
        )
        if response.status < 200 or response.status >= 300:
            self._raise(response)
        return response^

    def request_raw(
        self,
        method: String,
        path: String,
        body: List[UInt8],
        content_type: String,
        accept: String = "application/json",
        on_behalf_of: Optional[String] = None,
    ) raises -> HttpResponse:
        """Issue a request with an arbitrary body (e.g. multipart upload).

        Never retried, since the body is not necessarily reconstructible and
        the call is not marked idempotent."""
        var url = parse_http_url(self.base_url + path)
        var headers = self._headers(
            Optional(content_type), accept, on_behalf_of
        )
        var response = http_request(
            url, method, headers, body, self.timeout_ms, self.tls_insecure
        )
        if response.status < 200 or response.status >= 300:
            self._raise(response)
        return response^

    def _send_with_retry(
        self,
        url: HttpUrl,
        method: String,
        headers: List[Header],
        body: List[UInt8],
        may_retry: Bool,
    ) raises -> HttpResponse:
        var attempt = 1
        while True:
            var failed = False
            var response = HttpResponse(0, "", List[UInt8]())
            try:
                response = http_request(
                    url,
                    method,
                    headers,
                    body,
                    self.timeout_ms,
                    self.tls_insecure,
                )
            except e:
                failed = True
                if not may_retry or attempt >= self.retry.max_attempts:
                    raise e^
            if not failed:
                if not (
                    may_retry
                    and is_retryable_status(response.status)
                    and attempt < self.retry.max_attempts
                ):
                    return response^
            sleep_ms(backoff_ms(attempt, self.retry))
            attempt += 1

    def _raise(self, response: HttpResponse) raises:
        var trace = response.header("x-trace-id")
        var body_text = response.body_text()
        var message = String("request failed")
        if body_text.byte_length() > 0:
            var parsed = parse_json(body_text)
            if parsed.is_object():
                var m = parsed.get_str("message")
                if not m:
                    m = parsed.get_str("error")
                if m:
                    message = m.value()
        raise_for_status(response.status, message, trace, body_text)
