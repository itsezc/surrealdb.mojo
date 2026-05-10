from std.collections import List, Optional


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
        var out = "SELECT " + self.projection + " FROM " + self.target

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
        self.set_clauses.append(field + " = " + value)
        return self^

    def build(self) -> String:
        var out = "CREATE " + self.target
        if self.content_json:
            out += " CONTENT " + self.content_json.value()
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
        var out = "UPDATE " + self.target

        if len(self.conditions) > 0:
            out += " WHERE "
            for i in range(len(self.conditions)):
                if i > 0:
                    out += " AND "
                out += self.conditions[i]

        out += " " + self.mode + " " + self.body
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
        return "UPSERT " + self.target + " " + self.mode + " " + self.body + ";"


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
        var out = "DELETE " + self.target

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
        if self.is_relation:
            return "INSERT RELATION INTO " + self.table + " " + self.data_json + ";"
        return "INSERT INTO " + self.table + " " + self.data_json + ";"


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
