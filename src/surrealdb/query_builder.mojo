from std.collections import List, Optional


struct QueryBuilder:
    var table: String
    var projection: String
    var filters: List[String]
    var sort_clause: Optional[String]
    var limit_clause: Optional[Int]
    var start_clause: Optional[Int]

    def __init__(out self, table: String):
        self.table = table
        self.projection = "*"
        self.filters = List[String]()
        self.sort_clause = None
        self.limit_clause = None
        self.start_clause = None

    def select(mut self, projection: String):
        self.projection = projection

    def where_clause(mut self, condition: String):
        self.filters.append(condition)

    def order_by(mut self, clause: String):
        self.sort_clause = Optional(clause)

    def limit(mut self, count: Int):
        self.limit_clause = Optional(count)

    def start(mut self, count: Int):
        self.start_clause = Optional(count)

    def build(self) -> String:
        var out = "SELECT " + self.projection + " FROM " + self.table

        if len(self.filters) > 0:
            out += " WHERE "
            for i in range(len(self.filters)):
                if i > 0:
                    out += " AND "
                out += self.filters[i]

        if self.sort_clause:
            out += " ORDER BY " + self.sort_clause.value()
        if self.limit_clause:
            out += " LIMIT " + String(self.limit_clause.value())
        if self.start_clause:
            out += " START " + String(self.start_clause.value())

        return out + ";"
