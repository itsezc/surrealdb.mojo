from std.collections import List, Optional


struct Table:
    var name: String

    def __init__(out self, name: String):
        self.name = name


struct Uuid:
    var value: String

    def __init__(out self, value: String):
        self.value = value


struct Decimal:
    var value: String

    def __init__(out self, value: String):
        self.value = value


struct DateTime:
    var seconds: Int
    var nanos: Int

    def __init__(out self, seconds: Int, nanos: Int = 0):
        self.seconds = seconds
        self.nanos = nanos


struct Duration:
    var seconds: Int
    var nanos: Int

    def __init__(out self, seconds: Int, nanos: Int = 0):
        self.seconds = seconds
        self.nanos = nanos


struct RecordId:
    var table: Table
    var id: String

    def __init__(out self, table: String, id: String):
        self.table = Table(table)
        self.id = id

    def to_string(self) -> String:
        return self.table.name + ":" + self.id


struct FutureValue:
    var body: String

    def __init__(out self, body: String):
        self.body = body


struct FileRef:
    var bucket: String
    var key: String

    def __init__(out self, bucket: String, key: String):
        self.bucket = bucket
        self.key = key


struct BoundIncluded:
    var value: String

    def __init__(out self, value: String):
        self.value = value


struct BoundExcluded:
    var value: String

    def __init__(out self, value: String):
        self.value = value


struct RangeValue:
    var begin_included: Optional[BoundIncluded]
    var begin_excluded: Optional[BoundExcluded]
    var end_included: Optional[BoundIncluded]
    var end_excluded: Optional[BoundExcluded]

    def __init__(
        out self,
        begin_included: Optional[BoundIncluded] = None,
        begin_excluded: Optional[BoundExcluded] = None,
        end_included: Optional[BoundIncluded] = None,
        end_excluded: Optional[BoundExcluded] = None,
    ):
        self.begin_included = begin_included
        self.begin_excluded = begin_excluded
        self.end_included = end_included
        self.end_excluded = end_excluded


struct GeometryPoint:
    var longitude: Float64
    var latitude: Float64

    def __init__(out self, longitude: Float64, latitude: Float64):
        self.longitude = longitude
        self.latitude = latitude


struct GeometryLine:
    var points: List[GeometryPoint]

    def __init__(out self, points: Optional[List[GeometryPoint]] = None):
        if points:
            self.points = points.value()
        else:
            self.points = List[GeometryPoint]()


struct GeometryPolygon:
    var lines: List[GeometryLine]

    def __init__(out self, lines: Optional[List[GeometryLine]] = None):
        if lines:
            self.lines = lines.value()
        else:
            self.lines = List[GeometryLine]()


struct GeometryMultiPoint:
    var points: List[GeometryPoint]

    def __init__(out self, points: Optional[List[GeometryPoint]] = None):
        if points:
            self.points = points.value()
        else:
            self.points = List[GeometryPoint]()


struct GeometryMultiLine:
    var lines: List[GeometryLine]

    def __init__(out self, lines: Optional[List[GeometryLine]] = None):
        if lines:
            self.lines = lines.value()
        else:
            self.lines = List[GeometryLine]()


struct GeometryMultiPolygon:
    var polygons: List[GeometryPolygon]

    def __init__(out self, polygons: Optional[List[GeometryPolygon]] = None):
        if polygons:
            self.polygons = polygons.value()
        else:
            self.polygons = List[GeometryPolygon]()


struct GeometryCollection:
    var points: List[GeometryPoint]
    var lines: List[GeometryLine]
    var polygons: List[GeometryPolygon]

    def __init__(out self):
        self.points = List[GeometryPoint]()
        self.lines = List[GeometryLine]()
        self.polygons = List[GeometryPolygon]()


struct SurrealSet:
    var items: List[String]

    def __init__(out self):
        self.items = List[String]()

    def add(mut self, value: String):
        for item in self.items:
            if item == value:
                return
        self.items.append(value)
