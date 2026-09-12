# The end-user AgentMemory client: a verb-tree façade over the REST surface.
#
# Callers work in terms of `remember` / `recall` / `forget` / `chat`, the
# introspection verbs (`state` / `profile` / `whoami` / `inspect` / ...), and
# the resource namespaces (`documents()` / `sessions()` / `entities()` / ...),
# not raw endpoint URLs. Every method is a single HTTP call against
# `/api/v1/{context}/…`, mirroring the TypeScript and Python reference SDKs.
#
# The memory and introspection responses come back as the typed views in
# `models.mojo`; namespace responses (documents, sessions, entities, scopes,
# principals, keys, traces, lifecycle) come back as parsed `JsonValue` trees so
# every endpoint stays reachable without hand-modelling a hundred structs.

from std.collections import List, Optional

from .connection import Connection, DEFAULT_BASE_URL, resolve_token
from .json import JsonBuilder, str_array_json
from .models import (
    AuditResult,
    ChatResult,
    ConsolidateResult,
    ContextQueryResult,
    ElaborateResult,
    FactsBatchResult,
    FactsResult,
    ForgetResult,
    ProfileResult,
    QueryResult,
    ReflectResult,
    StateResult,
    WhoamiResult,
    parse_audit_result,
    parse_chat_result,
    parse_consolidate_result,
    parse_context_query_result,
    parse_elaborate_result,
    parse_facts_batch_result,
    parse_facts_result,
    parse_forget_result,
    parse_profile_result,
    parse_query_result,
    parse_reflect_result,
    parse_state_result,
    parse_whoami_result,
)
from .json import JsonValue, parse_json
from .namespaces import (
    Documents,
    Entities,
    Keys,
    Lifecycle,
    Principals,
    Scopes,
    Sessions,
    Traces,
)
from .retry import RetryPolicy
from .scope import normalise_scope, scope_sets_json
from .streaming import ChatChunk, parse_sse
from .util import QueryString, body_or_none, quote_component


struct Message(Copyable, Movable):
    """One message in a `/facts/batch` payload."""

    var role: String
    var content: String

    def __init__(out self, role: String, content: String):
        self.role = role
        self.content = content


def _add_labels(mut b: JsonBuilder, labels: List[String]):
    if len(labels) > 0:
        b.field_raw("labels", str_array_json(labels))


def _add_scope(mut b: JsonBuilder, scope: List[List[String]]):
    """Writes anchor with `scopes`, a DNF selector. The old flat `scope` key
    matched an earlier revision of the API."""
    var norm = normalise_scope(scope)
    if len(norm) > 0:
        b.field_raw("scopes", scope_sets_json(norm))


struct AgentMemory(Copyable, Movable):
    """A Context-scoped AgentMemory client.

    ```mojo
    var memory = AgentMemory("acme-prod", api_key=Optional(String("sk-...")))
    _ = memory.remember("I work at Acme as CTO")
    var hits = memory.recall("what do I do at Acme")
    ```
    """

    var context: String
    var conn: Connection

    def __init__(
        out self,
        context: String,
        api_key: Optional[String] = None,
        base_url: String = DEFAULT_BASE_URL,
        timeout_ms: Int = 30000,
        tls_insecure: Bool = False,
        retry: RetryPolicy = RetryPolicy(),
    ) raises:
        if context.byte_length() == 0:
            raise Error("MemoryApiError(-1): `context` is required")
        self.context = context
        self.conn = Connection(
            base_url, resolve_token(api_key), timeout_ms, tls_insecure, retry
        )

    def _path(self, suffix: String) -> String:
        return "/api/v1/" + quote_component(self.context) + suffix

    # ----- remember (POST /facts) ----------------------------------------

    def remember(
        self,
        text: String,
        infer: String = "full",
        session_id: Optional[String] = None,
        scope: List[List[String]] = List[List[String]](),
        role: Optional[String] = None,
        memory_category: Optional[String] = None,
        labels: List[String] = List[String](),
        on_behalf_of: Optional[String] = None,
    ) raises -> FactsResult:
        var b = JsonBuilder()
        b.field_str("text", text)
        b.field_str("infer", infer)
        if session_id:
            b.field_str("session_id", session_id.value())
        _add_scope(b, scope)
        if role:
            b.field_str("role", role.value())
        if memory_category:
            b.field_str("memory_category", memory_category.value())
        _add_labels(b, labels)
        var resp = self.conn.request(
            "POST",
            self._path("/facts"),
            Optional(b.finish()),
            idempotent=True,
            on_behalf_of=on_behalf_of,
        )
        return parse_facts_result(resp.body_text())

    def remember_triples(
        self,
        triples_json: String,
        session_id: Optional[String] = None,
        scope: List[List[String]] = List[List[String]](),
        labels: List[String] = List[String](),
        on_behalf_of: Optional[String] = None,
    ) raises -> FactsResult:
        """Persist caller-supplied triples without LLM extraction.

        `triples_json` is a JSON array of `Triple` objects (see the OpenAPI
        `Triple` schema)."""
        var b = JsonBuilder()
        b.field_str("infer", "triples")
        b.field_raw("triples", triples_json)
        if session_id:
            b.field_str("session_id", session_id.value())
        _add_scope(b, scope)
        _add_labels(b, labels)
        var resp = self.conn.request(
            "POST",
            self._path("/facts"),
            Optional(b.finish()),
            idempotent=True,
            on_behalf_of=on_behalf_of,
        )
        return parse_facts_result(resp.body_text())

    # ----- remember_many (POST /facts/batch) -----------------------------

    def remember_many(
        self,
        messages: List[Message],
        session_id: Optional[String] = None,
        scope: List[List[String]] = List[List[String]](),
        extract: Optional[String] = None,
        infer: Optional[String] = None,
        labels: List[String] = List[String](),
        on_behalf_of: Optional[String] = None,
    ) raises -> FactsBatchResult:
        var msgs = String("[")
        for i in range(len(messages)):
            if i > 0:
                msgs += ","
            var mb = JsonBuilder()
            mb.field_str("role", messages[i].role)
            mb.field_str("content", messages[i].content)
            msgs += mb.finish()
        msgs += "]"

        var b = JsonBuilder()
        b.field_raw("messages", msgs)
        if session_id:
            b.field_str("session_id", session_id.value())
        _add_scope(b, scope)
        if extract:
            b.field_str("extract", extract.value())
        if infer:
            b.field_str("infer", infer.value())
        _add_labels(b, labels)
        var resp = self.conn.request(
            "POST",
            self._path("/facts/batch"),
            Optional(b.finish()),
            idempotent=True,
            on_behalf_of=on_behalf_of,
        )
        return parse_facts_batch_result(resp.body_text())

    # ----- recall (POST /query) ------------------------------------------

    def recall(
        self,
        query: String,
        k: Optional[Int] = None,
        mode: Optional[String] = None,
        session_id: Optional[String] = None,
        include: List[String] = List[String](),
        as_of: Optional[String] = None,
        at_instant: Optional[String] = None,
        labels: List[String] = List[String](),
        lens: List[List[String]] = List[List[String]](),
        scope_view: Optional[String] = None,
        valid_from: Optional[String] = None,
        valid_until: Optional[String] = None,
        source: Optional[String] = None,
        location_json: Optional[String] = None,
        on_behalf_of: Optional[String] = None,
    ) raises -> QueryResult:
        var b = JsonBuilder()
        b.field_str("query", query)
        if k:
            b.field_int("k", k.value())
        if mode:
            b.field_str("mode", mode.value())
        if session_id:
            b.field_str("sessionId", session_id.value())
        if len(include) > 0:
            b.field_raw("include", str_array_json(include))
        if as_of:
            b.field_str("asOf", as_of.value())
        if at_instant:
            b.field_str("atInstant", at_instant.value())
        _add_labels(b, labels)
        if len(lens) > 0:
            b.field_raw("lens", scope_sets_json(lens))
        if scope_view:
            b.field_str("scopeView", scope_view.value())
        if valid_from:
            b.field_str("validFrom", valid_from.value())
        if valid_until:
            b.field_str("validUntil", valid_until.value())
        if source:
            b.field_str("source", source.value())
        if location_json:
            b.field_raw("location", location_json.value())
        var resp = self.conn.request(
            "POST",
            self._path("/query"),
            Optional(b.finish()),
            on_behalf_of=on_behalf_of,
        )
        return parse_query_result(resp.body_text())

    # ----- forget (POST /forget) -----------------------------------------

    def forget(
        self,
        query: String,
        purge: Bool = False,
        on_behalf_of: Optional[String] = None,
    ) raises -> ForgetResult:
        var b = JsonBuilder()
        b.field_str("query", query)
        if purge:
            b.field_bool("purge", True)
        var resp = self.conn.request(
            "POST",
            self._path("/forget"),
            Optional(b.finish()),
            on_behalf_of=on_behalf_of,
        )
        return parse_forget_result(resp.body_text())

    # ----- chat (POST /chat) ---------------------------------------------

    def _chat_body(
        self,
        message: String,
        stream: Bool,
        session_id: Optional[String],
        scope: List[List[String]],
        model: Optional[String],
        bypass_cache: Bool,
        labels: List[String],
    ) -> String:
        var b = JsonBuilder()
        b.field_str("message", message)
        if stream:
            b.field_bool("stream", True)
        if session_id:
            b.field_str("sessionId", session_id.value())
        _add_scope(b, scope)
        if model:
            b.field_str("model", model.value())
        if bypass_cache:
            b.field_bool("bypassCache", True)
        _add_labels(b, labels)
        return b.finish()

    def chat(
        self,
        message: String,
        session_id: Optional[String] = None,
        scope: List[List[String]] = List[List[String]](),
        model: Optional[String] = None,
        bypass_cache: Bool = False,
        labels: List[String] = List[String](),
        on_behalf_of: Optional[String] = None,
    ) raises -> ChatResult:
        var body = self._chat_body(
            message, False, session_id, scope, model, bypass_cache, labels
        )
        var resp = self.conn.request(
            "POST",
            self._path("/chat"),
            Optional(body),
            on_behalf_of=on_behalf_of,
        )
        return parse_chat_result(resp.body_text())

    def chat_stream(
        self,
        message: String,
        session_id: Optional[String] = None,
        scope: List[List[String]] = List[List[String]](),
        model: Optional[String] = None,
        bypass_cache: Bool = False,
        labels: List[String] = List[String](),
        on_behalf_of: Optional[String] = None,
    ) raises -> List[ChatChunk]:
        """Open the streaming `/chat` endpoint and collect the SSE frames.

        The client is synchronous, so the whole stream is read to completion
        and returned as an ordered list of chunks. Use `assemble_reply` (from
        `surrealdb.memory.streaming`) to concatenate the deltas into the full reply."""
        var body = self._chat_body(
            message, True, session_id, scope, model, bypass_cache, labels
        )
        var resp = self.conn.request(
            "POST",
            self._path("/chat"),
            Optional(body),
            accept="text/event-stream",
            on_behalf_of=on_behalf_of,
        )
        return parse_sse(resp.body_text())

    # ----- intelligence + introspection ----------------------------------

    def consolidate(
        self,
        dry_run: Bool = False,
        fact_limit: Optional[Int] = None,
        observation_limit: Optional[Int] = None,
        on_behalf_of: Optional[String] = None,
    ) raises -> ConsolidateResult:
        var b = JsonBuilder()
        if dry_run:
            b.field_bool("dryRun", True)
        if fact_limit:
            b.field_int("factLimit", fact_limit.value())
        if observation_limit:
            b.field_int("observationLimit", observation_limit.value())
        var resp = self.conn.request(
            "POST",
            self._path("/consolidate"),
            body_or_none(b.finish()),
            on_behalf_of=on_behalf_of,
        )
        return parse_consolidate_result(resp.body_text())

    def audit(
        self,
        principal: Optional[String] = None,
        key: Optional[String] = None,
        kind: Optional[String] = None,
        since: Optional[String] = None,
        until: Optional[String] = None,
        limit: Optional[Int] = None,
        on_behalf_of: Optional[String] = None,
    ) raises -> AuditResult:
        var q = QueryString()
        q.add_str("principal", principal)
        q.add_str("key", key)
        q.add_str("kind", kind)
        q.add_str("since", since)
        q.add_str("until", until)
        q.add_int("limit", limit)
        var resp = self.conn.request(
            "GET",
            self._path("/audit"),
            query=q.finish(),
            on_behalf_of=on_behalf_of,
        )
        return parse_audit_result(resp.body_text())

    def reflect(
        self,
        query: String,
        persist: Bool = False,
        on_behalf_of: Optional[String] = None,
    ) raises -> ReflectResult:
        var b = JsonBuilder()
        b.field_str("query", query)
        if persist:
            b.field_bool("persist", True)
        var resp = self.conn.request(
            "POST",
            self._path("/reflect"),
            Optional(b.finish()),
            on_behalf_of=on_behalf_of,
        )
        return parse_reflect_result(resp.body_text())

    def elaborate(
        self,
        entity_ref: Optional[String] = None,
        budget: Optional[Int] = None,
        dry_run: Bool = False,
        sweep: Bool = False,
        on_behalf_of: Optional[String] = None,
    ) raises -> ElaborateResult:
        var b = JsonBuilder()
        if entity_ref:
            b.field_str("entityRef", entity_ref.value())
        if budget:
            b.field_int("budget", budget.value())
        if dry_run:
            b.field_bool("dryRun", True)
        if sweep:
            b.field_bool("sweep", True)
        var resp = self.conn.request(
            "POST",
            self._path("/elaborate"),
            body_or_none(b.finish()),
            on_behalf_of=on_behalf_of,
        )
        return parse_elaborate_result(resp.body_text())

    def inspect(
        self,
        reference: String,
        as_of: Optional[String] = None,
        at_instant: Optional[String] = None,
        valid_from: Optional[String] = None,
        valid_until: Optional[String] = None,
        on_behalf_of: Optional[String] = None,
    ) raises -> JsonValue:
        """Inspect a single memory object by reference.

        The wire grammar for `reference` is `entity:<type>/<name>`,
        `attribute:<type>/<name>/<key>`,
        `relation:<subject>/<label>/<object>`, or `trace:<id>`. The response
        shape varies by the addressed object, so it is returned as the parsed
        tree rather than a fixed model."""
        var q = QueryString()
        q.add_str("ref", Optional(reference))
        q.add_str("asOf", as_of)
        q.add_str("atInstant", at_instant)
        q.add_str("validFrom", valid_from)
        q.add_str("validUntil", valid_until)
        var resp = self.conn.request(
            "GET",
            self._path("/inspect"),
            query=q.finish(),
            on_behalf_of=on_behalf_of,
        )
        return parse_json(resp.body_text())

    def query_context(
        self,
        query: String,
        k: Optional[Int] = None,
        labels: List[String] = List[String](),
        lens: List[List[String]] = List[List[String]](),
        scope_view: Optional[String] = None,
        on_behalf_of: Optional[String] = None,
    ) raises -> ContextQueryResult:
        var b = JsonBuilder()
        b.field_str("query", query)
        if k:
            b.field_int("k", k.value())
        _add_labels(b, labels)
        if len(lens) > 0:
            b.field_raw("lens", scope_sets_json(lens))
        if scope_view:
            b.field_str("scopeView", scope_view.value())
        var resp = self.conn.request(
            "POST",
            self._path("/context"),
            Optional(b.finish()),
            on_behalf_of=on_behalf_of,
        )
        return parse_context_query_result(resp.body_text())

    def state(self, on_behalf_of: Optional[String] = None) raises -> StateResult:
        var resp = self.conn.request(
            "GET", self._path("/state"), on_behalf_of=on_behalf_of
        )
        return parse_state_result(resp.body_text())

    def whoami(self, on_behalf_of: Optional[String] = None) raises -> WhoamiResult:
        var resp = self.conn.request(
            "GET", self._path("/me"), on_behalf_of=on_behalf_of
        )
        return parse_whoami_result(resp.body_text())

    def profile(self, on_behalf_of: Optional[String] = None) raises -> ProfileResult:
        var resp = self.conn.request(
            "GET", self._path("/profile"), on_behalf_of=on_behalf_of
        )
        return parse_profile_result(resp.body_text())

    def health(self) raises -> JsonValue:
        """Liveness probe. Not context-scoped; hits `/api/v1/health`."""
        var resp = self.conn.request("GET", "/api/v1/health")
        return parse_json(resp.body_text())

    # ----- resource namespaces -------------------------------------------

    def documents(self) -> Documents:
        return Documents(self.context, self.conn.copy())

    def sessions(self) -> Sessions:
        return Sessions(self.context, self.conn.copy())

    def entities(self) -> Entities:
        return Entities(self.context, self.conn.copy())

    def scopes(self) -> Scopes:
        return Scopes(self.context, self.conn.copy())

    def principals(self) -> Principals:
        return Principals(self.context, self.conn.copy())

    def keys(self) -> Keys:
        return Keys(self.context, self.conn.copy())

    def traces(self) -> Traces:
        return Traces(self.context, self.conn.copy())

    def lifecycle(self) -> Lifecycle:
        return Lifecycle(self.context, self.conn.copy())
