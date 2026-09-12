# Resource namespaces for the AgentMemory client.
#
# These mirror the Python SDK's blocking namespaces (`documents`, `sessions`,
# `entities`, `scopes`, `principals`, `keys`, `traces`, `lifecycle`). Each is a
# small value type holding a `Connection` and the context id; the parent client
# hands one out through an accessor (`client.documents()` etc.).
#
# The memory verbs on the client return typed models; these namespaces cover
# the broader, more variable resource surface, so their reads return parsed
# `JsonValue` trees. Document upload and reprocess still return the typed
# `UploadResult`. Every method accepts an optional `on_behalf_of` delegation
# target, forwarded as the `X-Spectron-On-Behalf-Of` header.

from std.collections import List, Optional

from .connection import Connection
from .json import JsonBuilder, JsonValue, parse_json, str_array_json
from .models import UploadResult, parse_upload_result
from .scope import normalise_scope, scope_sets_json
from .util import QueryString, body_or_none, quote_component


def _ctx_base(context: String) -> String:
    return "/api/v1/" + quote_component(context)


def _append_str(mut buf: List[UInt8], s: String):
    for b in s.as_bytes():
        buf.append(b)


# --------------------------------------------------------------------------- #
# Documents                                                                    #
# --------------------------------------------------------------------------- #


struct DocumentKeywords(Copyable, Movable):
    """Corpus-level keyword index for a context's documents."""

    var conn: Connection
    var base: String
    var docs_base: String

    def __init__(out self, var conn: Connection, docs_base: String):
        self.conn = conn^
        self.docs_base = docs_base
        self.base = docs_base + "/keywords"

    def list(
        self,
        q: Optional[String] = None,
        min_document_count: Optional[Int] = None,
        sort: Optional[String] = None,
        page: Optional[Int] = None,
        page_size: Optional[Int] = None,
        on_behalf_of: Optional[String] = None,
    ) raises -> JsonValue:
        var qs = QueryString()
        qs.add_str("q", q)
        qs.add_int("minDocumentCount", min_document_count)
        qs.add_str("sort", sort)
        qs.add_int("page", page)
        qs.add_int("page_size", page_size)
        var resp = self.conn.request(
            "GET", self.base, query=qs.finish(), on_behalf_of=on_behalf_of
        )
        return parse_json(resp.body_text())

    def get(
        self, normalised: String, on_behalf_of: Optional[String] = None
    ) raises -> JsonValue:
        var resp = self.conn.request(
            "GET",
            self.base + "/" + quote_component(normalised),
            on_behalf_of=on_behalf_of,
        )
        return parse_json(resp.body_text())

    def search(
        self,
        query: String,
        k: Optional[Int] = None,
        threshold: Optional[Float64] = None,
        on_behalf_of: Optional[String] = None,
    ) raises -> JsonValue:
        var b = JsonBuilder()
        b.field_str("query", query)
        if k:
            b.field_int("k", k.value())
        if threshold:
            b.field_float("threshold", threshold.value())
        var resp = self.conn.request(
            "POST",
            self.base + "/search",
            Optional(b.finish()),
            on_behalf_of=on_behalf_of,
        )
        return parse_json(resp.body_text())

    def for_document(
        self, doc_id: String, on_behalf_of: Optional[String] = None
    ) raises -> JsonValue:
        var resp = self.conn.request(
            "GET",
            self.docs_base + "/" + quote_component(doc_id) + "/keywords",
            on_behalf_of=on_behalf_of,
        )
        return parse_json(resp.body_text())


struct Documents(Copyable, Movable):
    """The `documents` namespace: Layer 0 knowledge ingestion."""

    var conn: Connection
    var base: String

    def __init__(out self, context: String, var conn: Connection):
        self.base = _ctx_base(context) + "/documents"
        self.conn = conn^

    def keywords(self) -> DocumentKeywords:
        return DocumentKeywords(self.conn.copy(), self.base)

    def upload(
        self,
        filename: String,
        content: List[UInt8],
        content_type: String = "application/octet-stream",
        title: Optional[String] = None,
        source: Optional[String] = None,
        on_behalf_of: Optional[String] = None,
    ) raises -> UploadResult:
        """Upload a document as `multipart/form-data`. The `file` part carries
        the bytes and MIME type; an optional `metadata` part carries `title`
        and `source`."""
        var boundary = String(
            "----surrealdbmojoAgentMemoryBoundary7MA4YWxkTrZu0gW"
        )
        var body = List[UInt8]()

        _append_str(body, "--" + boundary + "\r\n")
        _append_str(
            body,
            'Content-Disposition: form-data; name="file"; filename="'
            + filename
            + '"\r\n',
        )
        _append_str(body, "Content-Type: " + content_type + "\r\n\r\n")
        for i in range(len(content)):
            body.append(content[i])
        _append_str(body, "\r\n")

        if title or source:
            var mb = JsonBuilder()
            if title:
                mb.field_str("title", title.value())
            if source:
                mb.field_str("source", source.value())
            _append_str(body, "--" + boundary + "\r\n")
            _append_str(
                body,
                'Content-Disposition: form-data; name="metadata"\r\n\r\n',
            )
            _append_str(body, mb.finish())
            _append_str(body, "\r\n")

        _append_str(body, "--" + boundary + "--\r\n")

        var resp = self.conn.request_raw(
            "POST",
            self.base,
            body,
            "multipart/form-data; boundary=" + boundary,
            on_behalf_of=on_behalf_of,
        )
        return parse_upload_result(resp.body_text())

    def get(
        self, doc_id: String, on_behalf_of: Optional[String] = None
    ) raises -> JsonValue:
        var resp = self.conn.request(
            "GET",
            self.base + "/" + quote_component(doc_id),
            on_behalf_of=on_behalf_of,
        )
        return parse_json(resp.body_text())

    def delete(self, doc_id: String, on_behalf_of: Optional[String] = None) raises:
        _ = self.conn.request(
            "DELETE",
            self.base + "/" + quote_component(doc_id),
            on_behalf_of=on_behalf_of,
        )

    def list(
        self,
        status: Optional[String] = None,
        mime_type: Optional[String] = None,
        page: Optional[Int] = None,
        page_size: Optional[Int] = None,
        on_behalf_of: Optional[String] = None,
    ) raises -> JsonValue:
        var qs = QueryString()
        qs.add_str("status", status)
        qs.add_str("mime_type", mime_type)
        qs.add_int("page", page)
        qs.add_int("page_size", page_size)
        var resp = self.conn.request(
            "GET", self.base, query=qs.finish(), on_behalf_of=on_behalf_of
        )
        return parse_json(resp.body_text())

    def query(
        self,
        query: String,
        k: Optional[Int] = None,
        mode: Optional[String] = None,
        threshold: Optional[Float64] = None,
        expand_graph: Optional[Bool] = None,
        filter_json: Optional[String] = None,
        on_behalf_of: Optional[String] = None,
    ) raises -> JsonValue:
        var b = JsonBuilder()
        b.field_str("query", query)
        if k:
            b.field_int("k", k.value())
        if mode:
            b.field_str("mode", mode.value())
        if threshold:
            b.field_float("threshold", threshold.value())
        if expand_graph:
            b.field_bool("expandGraph", expand_graph.value())
        if filter_json:
            b.field_raw("filter", filter_json.value())
        var resp = self.conn.request(
            "POST",
            self.base + "/query",
            Optional(b.finish()),
            on_behalf_of=on_behalf_of,
        )
        return parse_json(resp.body_text())

    def fetch_raw(
        self, doc_id: String, on_behalf_of: Optional[String] = None
    ) raises -> List[UInt8]:
        """Fetch a document's original bytes (`GET /documents/{id}/raw`)."""
        var resp = self.conn.request(
            "GET",
            self.base + "/" + quote_component(doc_id) + "/raw",
            accept="*/*",
            on_behalf_of=on_behalf_of,
        )
        return resp.body.copy()

    def reprocess(
        self, doc_id: String, on_behalf_of: Optional[String] = None
    ) raises -> UploadResult:
        var resp = self.conn.request(
            "PUT",
            self.base + "/" + quote_component(doc_id),
            on_behalf_of=on_behalf_of,
        )
        return parse_upload_result(resp.body_text())

    def recompute_links(
        self, on_behalf_of: Optional[String] = None
    ) raises -> JsonValue:
        var resp = self.conn.request(
            "POST", self.base + "/recompute-links", on_behalf_of=on_behalf_of
        )
        return parse_json(resp.body_text())

    def chunks(
        self,
        doc_id: String,
        page: Optional[Int] = None,
        page_size: Optional[Int] = None,
        on_behalf_of: Optional[String] = None,
    ) raises -> JsonValue:
        var qs = QueryString()
        qs.add_int("page", page)
        qs.add_int("page_size", page_size)
        var resp = self.conn.request(
            "GET",
            self.base + "/" + quote_component(doc_id) + "/chunks",
            query=qs.finish(),
            on_behalf_of=on_behalf_of,
        )
        return parse_json(resp.body_text())


# --------------------------------------------------------------------------- #
# Sessions                                                                     #
# --------------------------------------------------------------------------- #


struct Sessions(Copyable, Movable):
    var conn: Connection
    var base: String

    def __init__(out self, context: String, var conn: Connection):
        self.base = _ctx_base(context) + "/sessions"
        self.conn = conn^

    def create(
        self,
        scope: List[List[String]] = List[List[String]](),
        metadata_json: Optional[String] = None,
        on_behalf_of: Optional[String] = None,
    ) raises -> JsonValue:
        var b = JsonBuilder()
        var norm = normalise_scope(scope)
        if len(norm) > 0:
            b.field_raw("scopes", scope_sets_json(norm))
        if metadata_json:
            b.field_raw("metadata", metadata_json.value())
        var resp = self.conn.request(
            "POST",
            self.base,
            body_or_none(b.finish()),
            on_behalf_of=on_behalf_of,
        )
        return parse_json(resp.body_text())

    def delete(self, session_id: String, on_behalf_of: Optional[String] = None) raises:
        _ = self.conn.request(
            "DELETE",
            self.base + "/" + quote_component(session_id),
            on_behalf_of=on_behalf_of,
        )

    def context(
        self,
        session_id: String,
        query: String,
        on_behalf_of: Optional[String] = None,
    ) raises -> JsonValue:
        var b = JsonBuilder()
        b.field_str("query", query)
        var resp = self.conn.request(
            "POST",
            self.base + "/" + quote_component(session_id) + "/context",
            Optional(b.finish()),
            on_behalf_of=on_behalf_of,
        )
        return parse_json(resp.body_text())

    def turns(
        self,
        session_id: String,
        limit: Optional[Int] = None,
        offset: Optional[Int] = None,
        on_behalf_of: Optional[String] = None,
    ) raises -> JsonValue:
        var qs = QueryString()
        qs.add_int("limit", limit)
        qs.add_int("offset", offset)
        var resp = self.conn.request(
            "GET",
            self.base + "/" + quote_component(session_id) + "/turns",
            query=qs.finish(),
            on_behalf_of=on_behalf_of,
        )
        return parse_json(resp.body_text())


# --------------------------------------------------------------------------- #
# Entities                                                                     #
# --------------------------------------------------------------------------- #


struct Entities(Copyable, Movable):
    var conn: Connection
    var base: String

    def __init__(out self, context: String, var conn: Connection):
        self.base = _ctx_base(context) + "/entities"
        self.conn = conn^

    def list(
        self,
        entity_type: Optional[String] = None,
        on_behalf_of: Optional[String] = None,
    ) raises -> JsonValue:
        var qs = QueryString()
        qs.add_str("type", entity_type)
        var resp = self.conn.request(
            "GET", self.base, query=qs.finish(), on_behalf_of=on_behalf_of
        )
        return parse_json(resp.body_text())

    def get(
        self,
        entity_type: String,
        entity_name: String,
        on_behalf_of: Optional[String] = None,
    ) raises -> JsonValue:
        var resp = self.conn.request(
            "GET",
            self.base
            + "/"
            + quote_component(entity_type)
            + "/"
            + quote_component(entity_name),
            on_behalf_of=on_behalf_of,
        )
        return parse_json(resp.body_text())

    def delete(
        self,
        entity_type: String,
        entity_name: String,
        on_behalf_of: Optional[String] = None,
    ) raises:
        _ = self.conn.request(
            "DELETE",
            self.base
            + "/"
            + quote_component(entity_type)
            + "/"
            + quote_component(entity_name),
            on_behalf_of=on_behalf_of,
        )

    def history(
        self,
        entity_type: String,
        entity_name: String,
        key: String,
        on_behalf_of: Optional[String] = None,
    ) raises -> JsonValue:
        var resp = self.conn.request(
            "GET",
            self.base
            + "/"
            + quote_component(entity_type)
            + "/"
            + quote_component(entity_name)
            + "/history/"
            + quote_component(key),
            on_behalf_of=on_behalf_of,
        )
        return parse_json(resp.body_text())


# --------------------------------------------------------------------------- #
# Scopes                                                                       #
# --------------------------------------------------------------------------- #


struct Scopes(Copyable, Movable):
    var conn: Connection
    var base: String

    def __init__(out self, context: String, var conn: Connection):
        self.base = _ctx_base(context) + "/scopes"
        self.conn = conn^

    def register(
        self,
        path: String,
        description: Optional[String] = None,
        display_name: Optional[String] = None,
        on_behalf_of: Optional[String] = None,
    ) raises -> JsonValue:
        var b = JsonBuilder()
        b.field_str("path", path)
        if description:
            b.field_str("description", description.value())
        if display_name:
            b.field_str("displayName", display_name.value())
        var resp = self.conn.request(
            "POST", self.base, Optional(b.finish()), on_behalf_of=on_behalf_of
        )
        return parse_json(resp.body_text())

    def list(self, on_behalf_of: Optional[String] = None) raises -> JsonValue:
        var resp = self.conn.request(
            "GET", self.base, on_behalf_of=on_behalf_of
        )
        return parse_json(resp.body_text())

    def delete(self, path: String, on_behalf_of: Optional[String] = None) raises:
        var qs = QueryString()
        qs.add_str("path", Optional(path))
        _ = self.conn.request(
            "DELETE", self.base, query=qs.finish(), on_behalf_of=on_behalf_of
        )

    def forget(
        self,
        path: Optional[String] = None,
        on_behalf_of: Optional[String] = None,
    ) raises -> JsonValue:
        var b = JsonBuilder()
        if path:
            b.field_str("path", path.value())
        var resp = self.conn.request(
            "POST",
            self.base + "/forget",
            body_or_none(b.finish()),
            on_behalf_of=on_behalf_of,
        )
        return parse_json(resp.body_text())


# --------------------------------------------------------------------------- #
# Principals                                                                   #
# --------------------------------------------------------------------------- #


struct Principals(Copyable, Movable):
    var conn: Connection
    var base: String

    def __init__(out self, context: String, var conn: Connection):
        self.base = _ctx_base(context) + "/principals"
        self.conn = conn^

    def list(self, on_behalf_of: Optional[String] = None) raises -> JsonValue:
        var resp = self.conn.request(
            "GET", self.base, on_behalf_of=on_behalf_of
        )
        return parse_json(resp.body_text())

    def get(
        self, principal_id: String, on_behalf_of: Optional[String] = None
    ) raises -> JsonValue:
        var resp = self.conn.request(
            "GET",
            self.base + "/" + quote_component(principal_id),
            on_behalf_of=on_behalf_of,
        )
        return parse_json(resp.body_text())

    def _grants_body(self, path: String, verbs: List[String]) -> String:
        var b = JsonBuilder()
        b.field_str("path", path)
        b.field_str_array("verbs", verbs)
        return b.finish()

    def grant(
        self,
        principal_id: String,
        path: String,
        verbs: List[String],
        on_behalf_of: Optional[String] = None,
    ) raises -> JsonValue:
        var resp = self.conn.request(
            "POST",
            self.base + "/" + quote_component(principal_id) + "/grants",
            Optional(self._grants_body(path, verbs)),
            on_behalf_of=on_behalf_of,
        )
        return parse_json(resp.body_text())

    def revoke(
        self,
        principal_id: String,
        path: String,
        verbs: List[String],
        on_behalf_of: Optional[String] = None,
    ) raises -> JsonValue:
        var resp = self.conn.request(
            "DELETE",
            self.base + "/" + quote_component(principal_id) + "/grants",
            Optional(self._grants_body(path, verbs)),
            on_behalf_of=on_behalf_of,
        )
        return parse_json(resp.body_text())

    def effective(
        self,
        principal_id: String,
        path: String,
        as_of: Optional[String] = None,
        on_behalf_of: Optional[String] = None,
    ) raises -> JsonValue:
        var qs = QueryString()
        qs.add_str("path", Optional(path))
        qs.add_str("asOf", as_of)
        var resp = self.conn.request(
            "GET",
            self.base + "/" + quote_component(principal_id) + "/effective",
            query=qs.finish(),
            on_behalf_of=on_behalf_of,
        )
        return parse_json(resp.body_text())


# --------------------------------------------------------------------------- #
# Keys                                                                         #
# --------------------------------------------------------------------------- #


struct Keys(Copyable, Movable):
    var conn: Connection
    var base: String

    def __init__(out self, context: String, var conn: Connection):
        self.base = _ctx_base(context) + "/keys"
        self.conn = conn^

    def create(
        self,
        name: Optional[String] = None,
        grants_json: Optional[String] = None,
        ttl_seconds: Optional[Int] = None,
        on_behalf_of: Optional[String] = None,
    ) raises -> JsonValue:
        var b = JsonBuilder()
        if name:
            b.field_str("name", name.value())
        if grants_json:
            b.field_raw("grants", grants_json.value())
        var qs = QueryString()
        qs.add_int("ttlSeconds", ttl_seconds)
        var resp = self.conn.request(
            "POST",
            self.base,
            body_or_none(b.finish()),
            query=qs.finish(),
            on_behalf_of=on_behalf_of,
        )
        return parse_json(resp.body_text())

    def list(self, on_behalf_of: Optional[String] = None) raises -> JsonValue:
        var resp = self.conn.request(
            "GET", self.base, on_behalf_of=on_behalf_of
        )
        return parse_json(resp.body_text())

    def delete(self, key_name: String, on_behalf_of: Optional[String] = None) raises:
        _ = self.conn.request(
            "DELETE",
            self.base + "/" + quote_component(key_name),
            on_behalf_of=on_behalf_of,
        )

    def rotate(
        self,
        key_name: String,
        ttl_seconds: Optional[Int] = None,
        on_behalf_of: Optional[String] = None,
    ) raises -> JsonValue:
        var qs = QueryString()
        qs.add_int("ttlSeconds", ttl_seconds)
        var resp = self.conn.request(
            "POST",
            self.base + "/" + quote_component(key_name) + "/rotate",
            query=qs.finish(),
            on_behalf_of=on_behalf_of,
        )
        return parse_json(resp.body_text())


# --------------------------------------------------------------------------- #
# Traces                                                                       #
# --------------------------------------------------------------------------- #


struct Traces(Copyable, Movable):
    var conn: Connection
    var base: String

    def __init__(out self, context: String, var conn: Connection):
        self.base = _ctx_base(context) + "/traces"
        self.conn = conn^

    def list(
        self, limit: Optional[Int] = None, on_behalf_of: Optional[String] = None
    ) raises -> JsonValue:
        var qs = QueryString()
        qs.add_int("limit", limit)
        var resp = self.conn.request(
            "GET", self.base, query=qs.finish(), on_behalf_of=on_behalf_of
        )
        return parse_json(resp.body_text())

    def get(
        self, trace_id: String, on_behalf_of: Optional[String] = None
    ) raises -> JsonValue:
        var resp = self.conn.request(
            "GET",
            self.base + "/" + quote_component(trace_id),
            on_behalf_of=on_behalf_of,
        )
        return parse_json(resp.body_text())

    def stats(self, on_behalf_of: Optional[String] = None) raises -> JsonValue:
        var resp = self.conn.request(
            "GET", self.base + "/stats", on_behalf_of=on_behalf_of
        )
        return parse_json(resp.body_text())


# --------------------------------------------------------------------------- #
# Lifecycle                                                                    #
# --------------------------------------------------------------------------- #


struct Lifecycle(Copyable, Movable):
    var conn: Connection
    var base: String

    def __init__(out self, context: String, var conn: Connection):
        self.base = _ctx_base(context)
        self.conn = conn^

    def decay(self, on_behalf_of: Optional[String] = None) raises -> JsonValue:
        var resp = self.conn.request(
            "POST", self.base + "/lifecycle/decay", on_behalf_of=on_behalf_of
        )
        return parse_json(resp.body_text())

    def expire(self, on_behalf_of: Optional[String] = None) raises -> JsonValue:
        var resp = self.conn.request(
            "POST", self.base + "/lifecycle/expire", on_behalf_of=on_behalf_of
        )
        return parse_json(resp.body_text())

    def fsck(
        self,
        check: Optional[String] = None,
        duplicate_threshold: Optional[Float64] = None,
        max_results: Optional[Int] = None,
        on_behalf_of: Optional[String] = None,
    ) raises -> JsonValue:
        var b = JsonBuilder()
        if check:
            b.field_str("check", check.value())
        if duplicate_threshold:
            b.field_float("duplicateThreshold", duplicate_threshold.value())
        if max_results:
            b.field_int("maxResults", max_results.value())
        var resp = self.conn.request(
            "POST",
            self.base + "/fsck",
            body_or_none(b.finish()),
            on_behalf_of=on_behalf_of,
        )
        return parse_json(resp.body_text())
