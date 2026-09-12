# The management (control-plane) Spectron client.
#
# Talks to the `/api/v1/contexts/…` surface and requires a management-tier API
# key. Context and key bodies vary more than the end-user surface and are not
# worth hand-modelling field-by-field, so reads return a parsed `JsonValue`
# tree and writes accept a raw JSON config fragment. Every call raises a typed
# `SpectronApiError` on a non-2xx response.

from std.collections import List, Optional

from .connection import Connection, DEFAULT_BASE_URL, resolve_token
from .json import JsonBuilder, JsonValue, parse_json
from .retry import RetryPolicy
from .._bytes import byte_str, bytes_str, byte_at, matches_at, find_bytes


def _enc(s: String) -> String:
    var out = String("")
    for i in range(s.byte_length()):
        var c = byte_str(s, i, i + 1)
        if c == " ":
            out += "%20"
        elif c == "/":
            out += "%2F"
        else:
            out += c
    return out^


def _parse_or_null(body: String) -> JsonValue:
    if body.byte_length() == 0:
        return JsonValue.null()
    return parse_json(body)


struct SpectronManagement(Copyable, Movable):
    """Control-plane client for contexts and API keys.

    ```mojo
    var admin = SpectronManagement(api_key=Optional(String("mgmt-...")))
    _ = admin.create_context("acme-prod", "acme", "prod")
    var contexts = admin.list_contexts()
    ```
    """

    var conn: Connection

    def __init__(
        out self,
        api_key: Optional[String] = None,
        base_url: String = DEFAULT_BASE_URL,
        timeout_ms: Int = 30000,
        tls_insecure: Bool = False,
        retry: RetryPolicy = RetryPolicy(),
    ) raises:
        self.conn = Connection(
            base_url, resolve_token(api_key), timeout_ms, tls_insecure, retry
        )

    # ----- contexts ------------------------------------------------------

    def create_context(
        self,
        context_id: String,
        namespace: String,
        database: String,
        config_json: Optional[String] = None,
    ) raises -> JsonValue:
        var b = JsonBuilder()
        b.field_str("namespace", namespace)
        b.field_str("database", database)
        if config_json:
            b.field_raw("config", config_json.value())
        var resp = self.conn.request(
            "POST", "/api/v1/contexts/" + _enc(context_id), Optional(b.finish())
        )
        return _parse_or_null(resp.body_text())

    def list_contexts(self) raises -> JsonValue:
        var resp = self.conn.request("GET", "/api/v1/contexts")
        return _parse_or_null(resp.body_text())

    def get_context(self, context_id: String) raises -> JsonValue:
        var resp = self.conn.request(
            "GET", "/api/v1/contexts/" + _enc(context_id)
        )
        return _parse_or_null(resp.body_text())

    def update_context(
        self, context_id: String, config_patch_json: String
    ) raises -> JsonValue:
        """Deep-merge update of a Context's config (`PATCH /contexts/{id}`)."""
        var resp = self.conn.request(
            "PATCH",
            "/api/v1/contexts/" + _enc(context_id),
            Optional(config_patch_json),
        )
        return _parse_or_null(resp.body_text())

    def delete_context(self, context_id: String) raises:
        _ = self.conn.request("DELETE", "/api/v1/contexts/" + _enc(context_id))

    # ----- API keys ------------------------------------------------------

    def list_keys(self, context_id: String) raises -> JsonValue:
        var resp = self.conn.request(
            "GET", "/api/v1/contexts/" + _enc(context_id) + "/keys"
        )
        return _parse_or_null(resp.body_text())

    def create_key(
        self,
        context_id: String,
        key_name: String,
        ttl_seconds: Optional[Int] = None,
    ) raises -> JsonValue:
        var path = (
            "/api/v1/contexts/" + _enc(context_id) + "/keys/" + _enc(key_name)
        )
        if ttl_seconds:
            path += "?ttl_seconds=" + String(ttl_seconds.value())
        var resp = self.conn.request("POST", path)
        return _parse_or_null(resp.body_text())

    def delete_key(self, context_id: String, key_name: String) raises:
        _ = self.conn.request(
            "DELETE",
            "/api/v1/contexts/" + _enc(context_id) + "/keys/" + _enc(key_name),
        )
