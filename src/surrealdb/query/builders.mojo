# The data-operation builders, compiled to SurrealQL.
#
# surrealdb.js v2 does not send `select`/`create`/`update`/... as RPC methods:
# it compiles each to a SurrealQL statement client-side and sends that over the
# plain `query` RPC. These builders emit the same statements, but every value
# goes through `BoundQuery.bind()`, so the target of a `select` can never be
# spliced into the statement text.
#
# Each builder is immutable-by-convention: a chain method takes `var self` and
# returns `Self`, so `.compile()` on a partially built chain is meaningful and
# the statement is deterministic (placeholders restart at `$bind__0`).
#
# Terminology matches the reference: `.content()/.merge()/.replace()/.patch()`
# supply data, `.output()` is the RETURN clause, `.only()` forces ONLY.

from std.collections import List, Optional

from ..errors import fail_query
from ..types import RpcResponse
from ..value.value import SurrealValue, ValueKind
from .bound import BoundQuery
from .executor import Mutation, Output, QueryExecutor


# --------------------------------------------------------------------------- #
# shared clause helpers                                                        #
# --------------------------------------------------------------------------- #


def _only_prefix(target: SurrealValue, forced: Bool) -> String:
    """`ONLY` is implied by a single record id, and can be forced otherwise."""
    if forced or target.kind == ValueKind.RECORD_ID:
        return "ONLY "
    return ""


def _fields_clause(mut q: BoundQuery, fields: List[String], value_field: String) -> String:
    """`*`, `type::fields($f)`, or `VALUE type::field($f)`.

    Field names are bound rather than interpolated, so a projection cannot
    carry SurrealQL of its own.
    """
    if value_field != "":
        return "VALUE type::field(" + q.bind(SurrealValue.string(value_field)) + ")"
    if len(fields) == 0:
        return "*"
    var names = List[SurrealValue]()
    for f in fields:
        names.append(SurrealValue.string(f))
    return "type::fields(" + q.bind(SurrealValue.array(names^)) + ")"


def _append_where(mut q: BoundQuery, condition: String):
    if condition != "":
        q.append(" WHERE " + condition)


def _append_timeout(mut q: BoundQuery, timeout: Optional[SurrealValue]):
    if timeout:
        q.append(" TIMEOUT " + timeout.value().to_surql())


def _append_version(mut q: BoundQuery, version: Optional[SurrealValue]):
    if version:
        q.append(" VERSION " + q.bind(version.value().copy()))


def _append_output(mut q: BoundQuery, output: String) raises:
    if output != "":
        var rendered = Output.render(output)
        if rendered == "":
            fail_query("unknown RETURN clause: " + output)
        q.append(" RETURN " + rendered)


def _append_fetch(mut q: BoundQuery, fetch: List[String]):
    if len(fetch) == 0:
        return
    var names = List[SurrealValue]()
    for f in fetch:
        names.append(SurrealValue.string(f))
    q.append(" FETCH type::fields(" + q.bind(SurrealValue.array(names^)) + ")")


def _append_data(mut q: BoundQuery, mutation: String, data: Optional[SurrealValue]):
    if data:
        q.append(" " + mutation + " " + q.bind(data.value().copy()))


# --------------------------------------------------------------------------- #
# SELECT                                                                       #
# --------------------------------------------------------------------------- #


struct SelectBuilder[E: QueryExecutor](Copyable, Movable, Deinitable):
    var exec: Self.E
    var target: SurrealValue
    var fields: List[String]
    var value_field: String
    var condition: String
    var start_at: Int
    var limit_to: Int
    var fetch_fields: List[String]
    var timeout: Optional[SurrealValue]
    var version: Optional[SurrealValue]
    var forced_only: Bool
    var session: Optional[String]
    var txn: Optional[String]

    def __deinit__(deinit self):
        pass

    def __init__(out self, var exec: Self.E, var target: SurrealValue):
        self.exec = exec^
        self.target = target^
        self.fields = List[String]()
        self.value_field = ""
        self.condition = ""
        self.start_at = -1
        self.limit_to = -1
        self.fetch_fields = List[String]()
        self.timeout = None
        self.version = None
        self.forced_only = False
        self.session = None
        self.txn = None

    def select_fields(var self, var names: List[String]) -> Self:
        self.fields = names^
        return self^

    def value(var self, field: String) -> Self:
        """Project a single field as a bare value (`SELECT VALUE ...`)."""
        self.value_field = field
        return self^

    def where(var self, condition: String) -> Self:
        """Raw SurrealQL condition, as in surrealdb.js. Interpolate caller data
        with `BoundQuery` rather than string concatenation."""
        self.condition = condition
        return self^

    def start(var self, n: Int) -> Self:
        self.start_at = n
        return self^

    def limit(var self, n: Int) -> Self:
        self.limit_to = n
        return self^

    def fetch(var self, var names: List[String]) -> Self:
        self.fetch_fields = names^
        return self^

    def timeout_after(var self, var duration: SurrealValue) -> Self:
        self.timeout = Optional(duration^)
        return self^

    def at_version(var self, var moment: SurrealValue) -> Self:
        self.version = Optional(moment^)
        return self^

    def only(var self) -> Self:
        self.forced_only = True
        return self^

    def in_session(var self, id: String) -> Self:
        self.session = Optional(id)
        return self^

    def in_txn(var self, id: String) -> Self:
        self.txn = Optional(id)
        return self^

    def compile(self) raises -> BoundQuery:
        var q = BoundQuery("SELECT ")
        q.append(_fields_clause(q, self.fields, self.value_field))
        q.append(" FROM " + _only_prefix(self.target, self.forced_only))
        q.append(q.bind(self.target.copy()))
        _append_where(q, self.condition)
        if self.start_at >= 0:
            q.append(" START " + String(self.start_at))
        if self.limit_to >= 0:
            q.append(" LIMIT " + String(self.limit_to))
        _append_fetch(q, self.fetch_fields)
        _append_timeout(q, self.timeout)
        _append_version(q, self.version)
        return q^

    def run(var self) raises -> RpcResponse:
        return self.exec.run_bound(self.compile(), self.session, self.txn)


# --------------------------------------------------------------------------- #
# CREATE / UPDATE / UPSERT (same clause set)                                   #
# --------------------------------------------------------------------------- #


struct MutateBuilder[E: QueryExecutor](Copyable, Movable, Deinitable):
    """Backs `create`, `update` and `upsert`; `verb` selects which."""

    var exec: Self.E
    var verb: String
    var target: SurrealValue
    var mutation: String
    var data: Optional[SurrealValue]
    var condition: String
    var return_clause: String
    var timeout: Optional[SurrealValue]
    var version: Optional[SurrealValue]
    var forced_only: Bool
    var session: Optional[String]
    var txn: Optional[String]

    def __deinit__(deinit self):
        pass

    def __init__(out self, var exec: Self.E, verb: String, var target: SurrealValue):
        self.exec = exec^
        self.verb = verb
        self.target = target^
        self.mutation = ""
        self.data = None
        self.condition = ""
        self.return_clause = ""
        self.timeout = None
        self.version = None
        self.forced_only = False
        self.session = None
        self.txn = None

    def content(var self, var data: SurrealValue) -> Self:
        self.mutation = Mutation.CONTENT
        self.data = Optional(data^)
        return self^

    def merge(var self, var data: SurrealValue) -> Self:
        self.mutation = Mutation.MERGE
        self.data = Optional(data^)
        return self^

    def replace(var self, var data: SurrealValue) -> Self:
        self.mutation = Mutation.REPLACE
        self.data = Optional(data^)
        return self^

    def patch(var self, var patches: SurrealValue) -> Self:
        self.mutation = Mutation.PATCH
        self.data = Optional(patches^)
        return self^

    def where(var self, condition: String) -> Self:
        self.condition = condition
        return self^

    def output(var self, clause: String) -> Self:
        self.return_clause = clause
        return self^

    def timeout_after(var self, var duration: SurrealValue) -> Self:
        self.timeout = Optional(duration^)
        return self^

    def at_version(var self, var moment: SurrealValue) -> Self:
        self.version = Optional(moment^)
        return self^

    def only(var self) -> Self:
        self.forced_only = True
        return self^

    def in_session(var self, id: String) -> Self:
        self.session = Optional(id)
        return self^

    def in_txn(var self, id: String) -> Self:
        self.txn = Optional(id)
        return self^

    def compile(self) raises -> BoundQuery:
        var q = BoundQuery(self.verb + " ")
        q.append(_only_prefix(self.target, self.forced_only))
        q.append(q.bind(self.target.copy()))
        _append_data(q, self.mutation, self.data)
        # CREATE has no WHERE; UPDATE and UPSERT do
        if self.verb != "CREATE":
            _append_where(q, self.condition)
        _append_output(q, self.return_clause)
        _append_timeout(q, self.timeout)
        if self.verb == "CREATE":
            _append_version(q, self.version)
        return q^

    def run(var self) raises -> RpcResponse:
        return self.exec.run_bound(self.compile(), self.session, self.txn)


# --------------------------------------------------------------------------- #
# DELETE                                                                       #
# --------------------------------------------------------------------------- #


struct DeleteBuilder[E: QueryExecutor](Copyable, Movable, Deinitable):
    var exec: Self.E
    var target: SurrealValue
    var condition: String
    var return_clause: String
    var timeout: Optional[SurrealValue]
    var forced_only: Bool
    var session: Optional[String]
    var txn: Optional[String]

    def __deinit__(deinit self):
        pass

    def __init__(out self, var exec: Self.E, var target: SurrealValue):
        self.exec = exec^
        self.target = target^
        self.condition = ""
        # surrealdb.js defaults delete to RETURN BEFORE, so the caller gets the
        # rows that were removed rather than an empty result.
        self.return_clause = Output.BEFORE
        self.timeout = None
        self.forced_only = False
        self.session = None
        self.txn = None

    def where(var self, condition: String) -> Self:
        self.condition = condition
        return self^

    def output(var self, clause: String) -> Self:
        self.return_clause = clause
        return self^

    def timeout_after(var self, var duration: SurrealValue) -> Self:
        self.timeout = Optional(duration^)
        return self^

    def only(var self) -> Self:
        self.forced_only = True
        return self^

    def in_session(var self, id: String) -> Self:
        self.session = Optional(id)
        return self^

    def in_txn(var self, id: String) -> Self:
        self.txn = Optional(id)
        return self^

    def compile(self) raises -> BoundQuery:
        var q = BoundQuery("DELETE ")
        q.append(_only_prefix(self.target, self.forced_only))
        q.append(q.bind(self.target.copy()))
        _append_where(q, self.condition)
        _append_output(q, self.return_clause)
        _append_timeout(q, self.timeout)
        return q^

    def run(var self) raises -> RpcResponse:
        return self.exec.run_bound(self.compile(), self.session, self.txn)


# --------------------------------------------------------------------------- #
# INSERT                                                                       #
# --------------------------------------------------------------------------- #


struct InsertBuilder[E: QueryExecutor](Copyable, Movable, Deinitable):
    var exec: Self.E
    var table: Optional[String]
    var data: SurrealValue
    var is_relation: Bool
    var ignores: Bool
    var return_clause: String
    var timeout: Optional[SurrealValue]
    var session: Optional[String]
    var txn: Optional[String]

    def __deinit__(deinit self):
        pass

    def __init__(
        out self,
        var exec: Self.E,
        table: Optional[String],
        var data: SurrealValue,
    ):
        self.exec = exec^
        self.table = table
        self.data = data^
        self.is_relation = False
        self.ignores = False
        self.return_clause = ""
        self.timeout = None
        self.session = None
        self.txn = None

    def relation(var self) -> Self:
        """`INSERT RELATION`, the v2 spelling of v1's `insert_relation`."""
        self.is_relation = True
        return self^

    def ignore(var self) -> Self:
        self.ignores = True
        return self^

    def output(var self, clause: String) -> Self:
        self.return_clause = clause
        return self^

    def timeout_after(var self, var duration: SurrealValue) -> Self:
        self.timeout = Optional(duration^)
        return self^

    def in_session(var self, id: String) -> Self:
        self.session = Optional(id)
        return self^

    def in_txn(var self, id: String) -> Self:
        self.txn = Optional(id)
        return self^

    def compile(self) raises -> BoundQuery:
        var q = BoundQuery("INSERT")
        if self.is_relation:
            q.append(" RELATION")
        if self.ignores:
            q.append(" IGNORE")
        if self.table:
            q.append(" INTO " + q.bind(SurrealValue.table(self.table.value())))
        q.append(" " + q.bind(self.data.copy()))
        _append_output(q, self.return_clause)
        _append_timeout(q, self.timeout)
        return q^

    def run(var self) raises -> RpcResponse:
        return self.exec.run_bound(self.compile(), self.session, self.txn)


# --------------------------------------------------------------------------- #
# RELATE                                                                       #
# --------------------------------------------------------------------------- #


struct RelateBuilder[E: QueryExecutor](Copyable, Movable, Deinitable):
    var exec: Self.E
    var from_value: SurrealValue
    var edge: SurrealValue
    var to_value: SurrealValue
    var data: Optional[SurrealValue]
    var uniques: Bool
    var return_clause: String
    var timeout: Optional[SurrealValue]
    var forced_only: Bool
    var session: Optional[String]
    var txn: Optional[String]

    def __deinit__(deinit self):
        pass

    def __init__(
        out self,
        var exec: Self.E,
        var from_value: SurrealValue,
        var edge: SurrealValue,
        var to_value: SurrealValue,
    ):
        self.exec = exec^
        self.from_value = from_value^
        self.edge = edge^
        self.to_value = to_value^
        self.data = None
        self.uniques = False
        self.return_clause = ""
        self.timeout = None
        self.forced_only = False
        self.session = None
        self.txn = None

    def content(var self, var data: SurrealValue) -> Self:
        self.data = Optional(data^)
        return self^

    def unique(var self) -> Self:
        self.uniques = True
        return self^

    def output(var self, clause: String) -> Self:
        self.return_clause = clause
        return self^

    def timeout_after(var self, var duration: SurrealValue) -> Self:
        self.timeout = Optional(duration^)
        return self^

    def only(var self) -> Self:
        self.forced_only = True
        return self^

    def in_session(var self, id: String) -> Self:
        self.session = Optional(id)
        return self^

    def in_txn(var self, id: String) -> Self:
        self.txn = Optional(id)
        return self^

    def compile(self) raises -> BoundQuery:
        var q = BoundQuery("RELATE ")
        if self.forced_only:
            q.append("ONLY ")
        q.append(q.bind(self.from_value.copy()))
        q.append("->" + q.bind(self.edge.copy()))
        q.append("->" + q.bind(self.to_value.copy()))
        if self.uniques:
            q.append(" UNIQUE")
        _append_data(q, Mutation.CONTENT, self.data)
        _append_output(q, self.return_clause)
        _append_timeout(q, self.timeout)
        return q^

    def run(var self) raises -> RpcResponse:
        return self.exec.run_bound(self.compile(), self.session, self.txn)


# --------------------------------------------------------------------------- #
# RUN (custom function invocation)                                             #
# --------------------------------------------------------------------------- #


def _is_valid_function_name(name: String) -> Bool:
    """`[A-Za-z0-9_:]+`, as surrealdb.js validates it. The name is the one
    thing here that cannot be a bound parameter, so it is checked instead."""
    if name.byte_length() == 0:
        return False
    var b = name.as_bytes()
    for i in range(len(b)):
        var c = Int(b[i])
        var ok = (
            (c >= 48 and c <= 57)
            or (c >= 65 and c <= 90)
            or (c >= 97 and c <= 122)
            or c == 95
            or c == 58
        )
        if not ok:
            return False
    return True


def _is_valid_function_version(version: String) -> Bool:
    """`[0-9.]+`."""
    if version.byte_length() == 0:
        return False
    var b = version.as_bytes()
    for i in range(len(b)):
        var c = Int(b[i])
        if not ((c >= 48 and c <= 57) or c == 46):
            return False
    return True


struct RunBuilder[E: QueryExecutor](Copyable, Movable, Deinitable):
    var exec: Self.E
    var name: String
    var version: String
    var args: List[SurrealValue]
    var session: Optional[String]
    var txn: Optional[String]

    def __deinit__(deinit self):
        pass

    def __init__(
        out self, var exec: Self.E, name: String, var args: List[SurrealValue]
    ):
        self.exec = exec^
        self.name = name
        self.version = ""
        self.args = args^
        self.session = None
        self.txn = None

    def at_version(var self, version: String) -> Self:
        self.version = version
        return self^

    def in_session(var self, id: String) -> Self:
        self.session = Optional(id)
        return self^

    def in_txn(var self, id: String) -> Self:
        self.txn = Optional(id)
        return self^

    def compile(self) raises -> BoundQuery:
        if not _is_valid_function_name(self.name):
            fail_query("invalid function name: " + self.name)
        var q = BoundQuery(self.name)
        if self.version != "":
            if not _is_valid_function_version(self.version):
                fail_query("invalid function version: " + self.version)
            q.append("<" + self.version + ">")
        q.append("(")
        for i in range(len(self.args)):
            if i > 0:
                q.append(", ")
            q.append(q.bind(self.args[i].copy()))
        q.append(")")
        return q^

    def run(var self) raises -> RpcResponse:
        return self.exec.run_bound(self.compile(), self.session, self.txn)


# --------------------------------------------------------------------------- #
# LIVE SELECT                                                                  #
# --------------------------------------------------------------------------- #


struct LiveBuilder[E: QueryExecutor](Copyable, Movable, Deinitable):
    var exec: Self.E
    var target: SurrealValue
    var fields: List[String]
    var value_field: String
    var diffs: Bool
    var condition: String
    var fetch_fields: List[String]
    var session: Optional[String]

    def __deinit__(deinit self):
        pass

    def __init__(out self, var exec: Self.E, var target: SurrealValue):
        self.exec = exec^
        self.target = target^
        self.fields = List[String]()
        self.value_field = ""
        self.diffs = False
        self.condition = ""
        self.fetch_fields = List[String]()
        self.session = None

    def diff(var self) -> Self:
        self.diffs = True
        return self^

    def select_fields(var self, var names: List[String]) -> Self:
        self.fields = names^
        return self^

    def value(var self, field: String) -> Self:
        self.value_field = field
        return self^

    def where(var self, condition: String) -> Self:
        self.condition = condition
        return self^

    def fetch(var self, var names: List[String]) -> Self:
        self.fetch_fields = names^
        return self^

    def in_session(var self, id: String) -> Self:
        self.session = Optional(id)
        return self^

    def compile(self) raises -> BoundQuery:
        var q = BoundQuery("LIVE SELECT ")
        if self.diffs:
            q.append("DIFF")
        else:
            q.append(_fields_clause(q, self.fields, self.value_field))
        q.append(" FROM " + q.bind(self.target.copy()))
        _append_where(q, self.condition)
        _append_fetch(q, self.fetch_fields)
        return q^

    def run(var self) raises -> RpcResponse:
        return self.exec.run_bound(self.compile(), self.session, None)


def kill_query(query_id: String) -> BoundQuery:
    """`KILL` takes no parameters, so the uuid is written as a literal --
    the same exception surrealdb.js makes."""
    return BoundQuery('KILL u"' + query_id + '"')


def auth_query() -> BoundQuery:
    """`auth()` replaces v1's `info()`; both compile to the same statement."""
    return BoundQuery("SELECT * FROM ONLY $auth")
