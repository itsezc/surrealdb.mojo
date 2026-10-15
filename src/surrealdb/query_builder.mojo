# Builders for common statements. Targets are escaped and data is parsed
# from JSON and re-rendered as escaped SurrealQL, so neither can inject
# SurrealQL. Clause methods (`fields`, `where_clause`, `order_by`, `fetch`,
# `set_field`) take raw SurrealQL by design: never build them from
# untrusted input; bind values with `client.query(sql, vars)` instead.

from std.collections import List, Optional

from .errors import fail_serialization
from .json.value import decode_json_value
from .value.value import Value, ValueKind, escape_ident


def parse_target(thing: String) -> Value:
    """Reads a CRUD target given as text: `table` is a table and
    `table:key` a record id. A key of digits is an int key, a key wrapped
    in backticks or ⟨⟩ is unwrapped, and any other key is a string key.
    For anything else, such as a table name containing `:`, pass a typed
    `Table` or `RecordId` instead."""
    var colon = thing.find(":")
    if colon < 0:
        if len(thing) == 0:
            fail_serialization("empty table name")
        return Value.table(thing)
    var table = String(thing[0:colon])
    var key = String(thing[colon + 1 : len(thing)])
    if len(table) == 0 or len(key) == 0:
        fail_serialization("invalid record id '" + thing + "'")
    if key.startswith("`") and key.endswith("`") and len(key) >= 2:
        return Value.record_id(table, Value.string(String(key[1 : len(key) - 1])))
    if key.startswith("⟨") and key.endswith("⟩"):
        var open_len = len("⟨")
        return Value.record_id(table, Value.string(String(key[open_len : len(key) - open_len])))
    var digits = True
    for i in range(len(key)):
        var c = Int(key.as_bytes()[i])
        if not (c >= 0x30 and c <= 0x39) and not (i == 0 and c == 0x2D and len(key) > 1):
            digits = False
    if digits and len(key) <= 18:
        return Value.record_id(table, Value.integer(atol(key)))
    return Value.record_id(table, Value.string(key))


def render_target(target: Value) -> String:
    """`target` (a table or record id) as escaped SurrealQL."""
    if target.kind != ValueKind.TABLE and target.kind != ValueKind.RECORD_ID:
        fail_serialization("a target must be a table or record id, got " + target.kind)
    return target.to_string()


def parse_json_data(json: String) -> Value:
    """Parses statement data given as JSON text."""
    try:
        return decode_json_value(List[UInt8](json.as_bytes()))
    except e:
        fail_serialization("data is not valid JSON: " + String(e))
        return Value.none()


struct SelectBuilder(Copyable, Movable):
    var target: String
    var projection: String
    var conditions: List[String]
    var order_clause: Optional[String]
    var limit_val: Optional[Int]
    var start_val: Optional[Int]
    var fetch_relations: List[String]

    def __init__(out self, target: String):
        self.target = target
        self.projection = "*"
        self.conditions = List[String]()
        self.order_clause = None
        self.limit_val = None
        self.start_val = None
        self.fetch_relations = List[String]()

    def fields(var self, projection: String) -> Self:
        self.projection = projection
        return self^

    def where_clause(var self, condition: String) -> Self:
        self.conditions.append(condition)
        return self^

    def order_by(var self, clause: String) -> Self:
        self.order_clause = Optional(clause)
        return self^

    def limit(var self, n: Int) -> Self:
        self.limit_val = Optional(n)
        return self^

    def start(var self, n: Int) -> Self:
        self.start_val = Optional(n)
        return self^

    def fetch(var self, relation: String) -> Self:
        self.fetch_relations.append(relation)
        return self^

    def build(self) -> String:
        var out = "SELECT " + self.projection + " FROM " + render_target(parse_target(self.target))

        if len(self.conditions) > 0:
            out += " WHERE "
            for i in range(len(self.conditions)):
                if i > 0:
                    out += " AND "
                out += self.conditions[i]

        if self.order_clause:
            out += " ORDER BY " + self.order_clause.value()
        if self.limit_val:
            out += " LIMIT " + String(self.limit_val.value())
        if self.start_val:
            out += " START " + String(self.start_val.value())

        if len(self.fetch_relations) > 0:
            out += " FETCH "
            for i in range(len(self.fetch_relations)):
                if i > 0:
                    out += ", "
                out += self.fetch_relations[i]

        return out + ";"


struct CreateBuilder(Copyable, Movable):
    var target: String
    var content_json: Optional[String]
    var set_clauses: List[String]

    def __init__(out self, target: String):
        self.target = target
        self.content_json = None
        self.set_clauses = List[String]()

    def content(var self, json: String) -> Self:
        self.content_json = Optional(json)
        return self^

    def set_field(var self, field: String, value: String) -> Self:
        """`field = value`, both raw SurrealQL."""
        self.set_clauses.append(field + " = " + value)
        return self^

    def build(self) -> String:
        var out = "CREATE " + render_target(parse_target(self.target))
        if self.content_json:
            out += " CONTENT " + parse_json_data(self.content_json.value()).to_string()
        elif len(self.set_clauses) > 0:
            out += " SET "
            for i in range(len(self.set_clauses)):
                if i > 0:
                    out += ", "
                out += self.set_clauses[i]
        return out + ";"


struct UpdateBuilder(Copyable, Movable):
    var target: String
    var mode: String
    var body: String
    var conditions: List[String]

    def __init__(out self, target: String):
        self.target = target
        self.mode = "CONTENT"
        self.body = "{}"
        self.conditions = List[String]()

    def content(var self, json: String) -> Self:
        self.mode = "CONTENT"
        self.body = json
        return self^

    def merge(var self, json: String) -> Self:
        self.mode = "MERGE"
        self.body = json
        return self^

    def patch(var self, json: String) -> Self:
        self.mode = "PATCH"
        self.body = json
        return self^

    def replace(var self, json: String) -> Self:
        self.mode = "REPLACE"
        self.body = json
        return self^

    def where_clause(var self, condition: String) -> Self:
        self.conditions.append(condition)
        return self^

    def build(self) -> String:
        var out = "UPDATE " + render_target(parse_target(self.target))
        out += " " + self.mode + " " + parse_json_data(self.body).to_string()

        # WHERE follows the data clause in SurrealQL.
        if len(self.conditions) > 0:
            out += " WHERE "
            for i in range(len(self.conditions)):
                if i > 0:
                    out += " AND "
                out += self.conditions[i]
        return out + ";"


struct UpsertBuilder(Copyable, Movable):
    var target: String
    var mode: String
    var body: String

    def __init__(out self, target: String):
        self.target = target
        self.mode = "CONTENT"
        self.body = "{}"

    def content(var self, json: String) -> Self:
        self.mode = "CONTENT"
        self.body = json
        return self^

    def merge(var self, json: String) -> Self:
        self.mode = "MERGE"
        self.body = json
        return self^

    def build(self) -> String:
        return (
            "UPSERT " + render_target(parse_target(self.target)) + " " + self.mode + " "
            + parse_json_data(self.body).to_string() + ";"
        )


struct DeleteBuilder(Copyable, Movable):
    var target: String
    var conditions: List[String]

    def __init__(out self, target: String):
        self.target = target
        self.conditions = List[String]()

    def where_clause(var self, condition: String) -> Self:
        self.conditions.append(condition)
        return self^

    def build(self) -> String:
        var out = "DELETE " + render_target(parse_target(self.target))

        if len(self.conditions) > 0:
            out += " WHERE "
            for i in range(len(self.conditions)):
                if i > 0:
                    out += " AND "
                out += self.conditions[i]

        return out + ";"


struct InsertBuilder(Copyable, Movable):
    var table: String
    var data_json: String
    var is_relation: Bool

    def __init__(out self, table: String):
        self.table = table
        self.data_json = "[]"
        self.is_relation = False

    def values(var self, json: String) -> Self:
        self.data_json = json
        return self^

    def relation(var self) -> Self:
        self.is_relation = True
        return self^

    def build(self) -> String:
        var data = parse_json_data(self.data_json).to_string()
        if self.is_relation:
            return "INSERT RELATION INTO " + escape_ident(self.table) + " " + data + ";"
        return "INSERT INTO " + escape_ident(self.table) + " " + data + ";"


# Backward-compatible alias: the old QueryBuilder is now SelectBuilder
struct QueryBuilder(Copyable, Movable):
    var inner: SelectBuilder

    def __init__(out self, table: String):
        self.inner = SelectBuilder(table)

    def select(mut self, projection: String):
        self.inner.projection = projection

    def where_clause(mut self, condition: String):
        self.inner.conditions.append(condition)

    def order_by(mut self, clause: String):
        self.inner.order_clause = Optional(clause)

    def limit(mut self, count: Int):
        self.inner.limit_val = Optional(count)

    def start(mut self, count: Int):
        self.inner.start_val = Optional(count)

    def build(self) -> String:
        return self.inner.build()
