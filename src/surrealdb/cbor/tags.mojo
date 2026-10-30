struct CborTags:
    # IANA / SurrealDB. Tags 0, 9 and 13 are text forms that SurrealDB 4.0
    # refuses; the SDK sends and reads 12, 37 and 14 instead.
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

    # Sized numbers, cbor.2 only (surrealdb-protocol spec/cbor-tags.yaml)
    comptime I8 = 180
    comptime U8 = 181
    comptime I16 = 182
    comptime U16 = 183
    comptime I32 = 184
    comptime U32 = 185
    comptime U64 = 186
    comptime F16 = 187
    comptime F32 = 188
