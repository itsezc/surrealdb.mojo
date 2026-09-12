# The seam between the query builders and the client.
#
# The builders need to send what they compile, and the client needs to hand
# out builders -- which would be a module cycle. A trait breaks it: `query/`
# knows only how to hand a `BoundQuery` to *something* that can run one, and
# `client/` conforms to that.

from std.collections import List, Optional

from ..types import RpcResponse
from .bound import BoundQuery


trait QueryExecutor(Copyable, Movable, Deinitable):
    """Anything that can run a compiled statement. `SurrealClient` conforms."""

    def run_bound(
        mut self,
        bound: BoundQuery,
        session: Optional[String],
        txn: Optional[String],
    ) raises -> RpcResponse:
        ...


struct Output:
    """`RETURN` clause values, matching surrealdb.js's `Output` union."""

    comptime NONE = "none"
    comptime NULL = "null"
    comptime DIFF = "diff"
    comptime BEFORE = "before"
    comptime AFTER = "after"

    @staticmethod
    def render(value: String) -> String:
        if value == Output.NONE:
            return "NONE"
        if value == Output.NULL:
            return "null"
        if value == Output.DIFF:
            return "DIFF"
        if value == Output.BEFORE:
            return "BEFORE"
        if value == Output.AFTER:
            return "AFTER"
        return ""


struct Mutation:
    """How `create`/`update`/`upsert` apply their data."""

    comptime CONTENT = "CONTENT"
    comptime MERGE = "MERGE"
    comptime REPLACE = "REPLACE"
    comptime PATCH = "PATCH"
