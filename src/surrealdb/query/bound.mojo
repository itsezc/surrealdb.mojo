# `BoundQuery`: SurrealQL text plus the parameters it refers to.
#
# surrealdb.js v2 compiles every data operation -- select, create, update,
# upsert, delete, insert, relate, run, live -- to SurrealQL on the client and
# sends it over the plain `query` RPC. This SDK does the same, but the v1 code
# concatenated caller strings straight into the statement, which made every
# helper an injection site:
#
#     "SELECT * FROM " + thing          # thing = "user; DELETE user"
#
# Here a value never reaches the statement text. `bind()` allocates a
# placeholder, stashes the value, and returns the `$name` to interpolate, so
# the server does the substitution.

from std.collections import List, Optional

from ..errors import fail_query
from ..value.value import SurrealValue, ValueKind


struct BoundQuery(Copyable, Movable, Deinitable):
    """A SurrealQL statement and its bindings.

    Placeholder numbering restarts per query, so the compiled text is
    deterministic and can be asserted against directly in tests.
    """

    var query: String
    var bindings: SurrealValue
    var counter: Int

    def __deinit__(deinit self):
        pass

    def __init__(out self, query: String = "", counter: Int = 0):
        self.query = query
        self.bindings = SurrealValue.object()
        self.counter = counter

    def bind(mut self, var value: SurrealValue) -> String:
        """Stash `value` under a fresh placeholder and return `$name`."""
        var name = String("bind__") + String(self.counter)
        self.counter += 1
        self.bindings.set(name, value^)
        return "$" + name

    def bind_named(mut self, name: String, var value: SurrealValue) raises -> String:
        """Stash `value` under an explicit name. Raises on a collision rather
        than silently overwriting a caller's parameter."""
        if self.bindings.has(name):
            fail_query("duplicate query binding: $" + name)
        self.bindings.set(name, value^)
        return "$" + name

    def append(mut self, text: String):
        self.query += text

    def merge_bindings(mut self, other: SurrealValue) raises:
        """Fold another binding set in. Duplicate names raise -- silently
        preferring one side would change which value the server sees."""
        for i in range(len(other.keys)):
            var key = other.keys[i]
            if self.bindings.has(key):
                fail_query("duplicate query binding: $" + key)
            self.bindings.set(key, other.values[i].copy())

    def extend(mut self, other: BoundQuery) raises:
        """Concatenate another statement and its bindings onto this one."""
        self.query += other.query
        self.merge_bindings(other.bindings)
        if other.counter > self.counter:
            self.counter = other.counter

    def binding_count(self) -> Int:
        return len(self.bindings.keys)

    def has_bindings(self) -> Bool:
        return len(self.bindings.keys) > 0

    def get_binding(self, name: String) -> Optional[SurrealValue]:
        return self.bindings.get(name)

    def take_bindings(mut self) -> SurrealValue:
        var out = SurrealValue.object()
        swap(out, self.bindings)
        return out^

    def __str__(self) -> String:
        return self.query

    def write_to[W: Writer](self, mut writer: W):
        writer.write(self.query)

    def describe(self) -> String:
        """Statement plus bindings, for diagnostics and test failure output."""
        if not self.has_bindings():
            return self.query
        return self.query + "  -- " + self.bindings.to_surql()


def bound(query: String) -> BoundQuery:
    """A statement with no parameters."""
    return BoundQuery(query)


def bind_all(
    query_template: String, values: List[SurrealValue]
) raises -> BoundQuery:
    """Build a statement by substituting `?` placeholders left to right.

    Each `?` in `query_template` consumes the next value and is replaced by a
    generated `$bind__N`. Useful for fixed statement shapes; the builders in
    `query/` use `bind()` directly.
    """
    var out = BoundQuery()
    var b = query_template.as_bytes()
    var used = 0
    var start = 0
    for i in range(len(b)):
        if b[i] != 63:  # '?'
            continue
        if used >= len(values):
            fail_query("bind_all: more '?' placeholders than values")
        var chunk = List[UInt8](capacity=i - start)
        for k in range(start, i):
            chunk.append(b[k])
        out.query += String(unsafe_from_utf8=Span(chunk))
        out.query += out.bind(values[used].copy())
        used += 1
        start = i + 1
    if used != len(values):
        fail_query("bind_all: more values than '?' placeholders")
    var tail = List[UInt8](capacity=len(b) - start)
    for k in range(start, len(b)):
        tail.append(b[k])
    out.query += String(unsafe_from_utf8=Span(tail))
    return out^
