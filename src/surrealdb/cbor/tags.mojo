struct CborTags:
    # IANA / SurrealDB
    comptime SPEC_DATETIME = 0
    comptime NONE = 6
    comptime TABLE = 7
    comptime RECORD_ID = 8
    comptime UUID_STRING = 9
    comptime DECIMAL_STRING = 10
    comptime CUSTOM_DATETIME = 12
    comptime DURATION_STRING = 13
    comptime DURATION_COMPACT = 14
    comptime FUTURE = 15
    comptime SPEC_UUID = 37

    # Ranges
    comptime RANGE = 49
    comptime BOUND_INCLUDED = 50
    comptime BOUND_EXCLUDED = 51

    # SDK parity tags
    comptime FILE_POINTER = 55
    comptime SET = 56

    # Geometries
    comptime GEOMETRY_POINT = 88
    comptime GEOMETRY_LINE = 89
    comptime GEOMETRY_POLYGON = 90
    comptime GEOMETRY_MULTI_POINT = 91
    comptime GEOMETRY_MULTI_LINE = 92
    comptime GEOMETRY_MULTI_POLYGON = 93
    comptime GEOMETRY_COLLECTION = 94
