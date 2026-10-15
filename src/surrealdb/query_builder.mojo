# Builders for common statements. Targets are escaped and data is parsed
# from JSON and re-rendered as escaped SurrealQL, so neither can inject
# SurrealQL. Clause methods (`fields`, `select`, `where_clause`, `order_by`, `fetch`,
# `set_field`) take raw SurrealQL by design: never build them from
# untrusted input; bind values with `client.query(sql, vars)` instead.

from std.collections import List, Optional

from .errors import fail_serialization
from .json.value import decode_json_value
from .value.types import Uuid
from .value.value import Value, ValueKind, escape_ident


def parse_target(thing: String) -> Value:
    """Reads a CRUD target given as text: `table` is a table and
    `table:key` a record id. Either part may be wrapped in backticks (or
    the key in ⟨⟩), with `\\` escapes. A key of digits in the signed 64-bit
    range is an int key and any other bare key a string key. Array, object
    and range keys are refused: pass a typed `RecordId` Value for those.
    A `u'...'` key is a UUID; generated keys (`ulid()`, `uuid()`,
    `rand()`) are refused."""
    var table: String
    var rest: String
    if thing.startswith("`"):
        var close = _closing(thing, 1, "`")
        table = _unescape(String(thing[1:close]))
        rest = String(thing[close + 1 : len(thing)])
        if len(rest) > 0 and not rest.startswith(":"):
            fail_serialization("invalid target '" + thing + "'")
    else:
        var colon = thing.find(":")
        if colon < 0:
            table = thing
            rest = String("")
        else:
            table = String(thing[0:colon])
            rest = String(thing[colon : len(thing)])
    if len(table) == 0:
        fail_serialization("empty table name in '" + thing + "'")
    if len(rest) == 0:
        return Value.table(table)
    var key = String(rest[1 : len(rest)])
    if len(key) == 0:
        fail_serialization("invalid record id '" + thing + "'")
    if key.startswith("`"):
        if _closing(key, 1, "`") != len(key) - 1:
            fail_serialization("invalid record id '" + thing + "'")
        return Value.record_id(table, Value.string(_unescape(String(key[1 : len(key) - 1]))))
    if key.startswith("⟨"):
        var open_len = len("⟨")
        if _closing(key, open_len, "⟩") != len(key) - open_len:
            fail_serialization("invalid record id '" + thing + "'")
        return Value.record_id(
            table, Value.string(_unescape(String(key[open_len : len(key) - open_len])))
        )
    if (key.startswith("u'") and key.endswith("'")) or (key.startswith('u"') and key.endswith('"')):
        # A UUID literal key, as the renderer writes it.
        var uuid = Uuid(String(key[2 : len(key) - 1]))
        try:
            _ = uuid.to_bytes()
        except:
            fail_serialization("invalid UUID key in '" + thing + "'")
        return Value.record_id(table, Value(uuid))
    if key == "ulid()" or key == "uuid()" or key == "rand()":
        fail_serialization(
            "generated record keys ('" + thing + "') aren't supported as targets; pass"
            " the table alone for a random id, or write the statement with query()"
        )
    if key.startswith("[") or key.startswith("{") or key.find("..") >= 0:
        fail_serialization(
            "array, object and range record keys can't be given as text ('" + thing
            + "'); pass a RecordId Value instead"
        )
    var number = _parse_i64(key)
    if number:
        return Value.record_id(table, Value.integer(number.value()))
    return Value.record_id(table, Value.string(key))


def _closing(text: String, start: Int, delimiter: String) -> Int:
    """The byte offset of the `delimiter` closing a quoted part that begins
    at `start`, skipping `\\x` escapes. Raises if there is none."""
    var bytes = text.as_bytes()
    var i = start
    while i < len(bytes):
        if Int(bytes[i]) == 0x5C:
            i += 2
            continue
        if String(text[i : min(i + len(delimiter), len(bytes))]) == delimiter:
            return i
        i += 1
    fail_serialization("unterminated quote in '" + text + "'")
    return -1


fn _unescape(text: String) -> String:
    """Drops the backslash from each `\\x` escape inside a quoted key."""
    var bytes = text.as_bytes()
    var out = List[UInt8](capacity=len(bytes))
    var i = 0
    while i < len(bytes):
        if Int(bytes[i]) == 0x5C and i + 1 < len(bytes):
            i += 1
        out.append(bytes[i])
        i += 1
    return String(unsafe_from_utf8=Span(out))


fn _parse_i64(text: String) -> Optional[Int]:
    """`text` as a signed 64-bit integer, or None if it is not one (including
    when it is out of range)."""
    var bytes = text.as_bytes()
    var negative = len(bytes) > 0 and Int(bytes[0]) == 0x2D
    var start = 1 if negative else 0
    if len(bytes) == start or len(bytes) - start > 19:
        return None
    # Accumulate as a negative number so that Int.MIN fits.
    var value = 0
    for i in range(start, len(bytes)):
        var c = Int(bytes[i])
        if c < 0x30 or c > 0x39:
            return None
        var digit = c - 0x30
        # value * 10 - digit must stay >= -9223372036854775808.
        if value < -922337203685477580 or (value == -922337203685477580 and digit > 8):
            return None
        value = value * 10 - digit
    if negative:
        return Optional(value)
    if value == Int.MIN:
        return None
    return Optional(-value)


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
