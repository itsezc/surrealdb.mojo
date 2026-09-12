from std.testing import TestSuite, assert_equal, assert_true, assert_false
from std.collections import List, Optional

from surrealdb.value import (
    SurrealValue,
    ValueKind,
    escape_ident,
    escape_surql_string,
    format_duration,
    format_timestamp,
    is_simple_ident,
)


def test_scalars_round_trip() raises:
    assert_true(SurrealValue.null().is_null())
    assert_true(SurrealValue.none().is_none())
    assert_true(SurrealValue.null().is_nullish())
    assert_true(SurrealValue.none().is_nullish())
    assert_equal(SurrealValue.boolean(True).as_bool(), True)
    assert_equal(SurrealValue.integer(-7).as_int(), -7)
    assert_equal(SurrealValue.floating(1.5).as_float(), 1.5)
    assert_equal(SurrealValue.string("hi").as_string(), "hi")


def test_null_and_none_are_distinct() raises:
    """SurrealQL distinguishes NULL (a known absence) from NONE (unset)."""
    assert_false(SurrealValue.null() == SurrealValue.none())
    assert_equal(SurrealValue.null().to_surql(), "null")
    assert_equal(SurrealValue.none().to_surql(), "NONE")


def test_as_string_does_not_render_other_kinds() raises:
    """A missing string field must not silently become a rendered tree."""
    assert_equal(SurrealValue.integer(3).as_string("<fallback>"), "<fallback>")
    assert_equal(SurrealValue.empty_array().as_string("<fallback>"), "<fallback>")
    # but the string-backed kinds do expose their payload
    assert_equal(SurrealValue.uuid("abc").as_string(), "abc")
    assert_equal(SurrealValue.decimal("1.5").as_string(), "1.5")


def test_object_preserves_insertion_order_and_replaces() raises:
    var o = SurrealValue.object()
    o.set("b", SurrealValue.integer(2))
    o.set("a", SurrealValue.integer(1))
    o.set("b", SurrealValue.integer(9))
    assert_equal(len(o), 2)
    assert_equal(o.keys[0], "b")
    assert_equal(o.keys[1], "a")
    assert_equal(o.get_or_null("b").as_int(), 9)
    assert_true(o.has("a"))
    assert_false(o.has("zz"))
    assert_true(o.get("zz") is None)


def test_object_equality_is_order_insensitive() raises:
    var a = SurrealValue.object()
    a.set("x", SurrealValue.integer(1))
    a.set("y", SurrealValue.string("s"))
    var b = SurrealValue.object()
    b.set("y", SurrealValue.string("s"))
    b.set("x", SurrealValue.integer(1))
    assert_true(a == b)
    b.set("x", SurrealValue.integer(2))
    assert_true(a != b)


def test_nested_tree() raises:
    var inner = SurrealValue.object()
    inner.set("name", SurrealValue.string("alex"))

    var items = List[SurrealValue]()
    items.append(SurrealValue.integer(1))
    items.append(inner^)
    var arr = SurrealValue.array(items^)

    assert_equal(len(arr), 2)
    assert_equal(arr.at(0).as_int(), 1)
    assert_equal(arr.at(1).get_or_null("name").as_string(), "alex")
    # out of range is NULL, not a crash
    assert_true(arr.at(99).is_null())
    assert_true(arr.at(-1).is_null())


def test_record_id_carries_a_value_not_a_string() raises:
    """The v1 model could only hold string ids; numeric/uuid/array ids are
    just as valid in SurrealDB."""
    var numeric = SurrealValue.record("user", SurrealValue.integer(42))
    assert_equal(numeric.record_table(), "user")
    assert_equal(numeric.record_id().as_int(), 42)
    assert_equal(numeric.to_surql(), "user:42")

    var textual = SurrealValue.record_str("user", "alex")
    assert_equal(textual.to_surql(), "user:alex")

    var ids = List[SurrealValue]()
    ids.append(SurrealValue.string("a"))
    ids.append(SurrealValue.integer(2))
    var composite = SurrealValue.record("point", SurrealValue.array(ids^))
    assert_equal(composite.to_surql(), 'point:["a", 2]')


def test_record_id_escapes_non_simple_ids() raises:
    var weird = SurrealValue.record_str("user", "has space")
    assert_equal(weird.to_surql(), "user:`has space`")


def test_range_bounds() raises:
    var r = SurrealValue.range(
        Optional(SurrealValue.integer(1)), True,
        Optional(SurrealValue.integer(5)), False,
    )
    assert_true(r.has_begin())
    assert_true(r.begin_inclusive())
    assert_true(r.has_end())
    assert_false(r.end_inclusive())

    var open_ended = SurrealValue.range(
        Optional(SurrealValue.integer(1)), True, None, False
    )
    assert_true(open_ended.has_begin())
    assert_false(open_ended.has_end())


def test_bytes_equality() raises:
    var a = List[UInt8]()
    a.append(1)
    a.append(2)
    var b = List[UInt8]()
    b.append(1)
    b.append(2)
    var c = List[UInt8]()
    c.append(1)
    c.append(3)
    assert_true(SurrealValue.raw_bytes(a^) == SurrealValue.raw_bytes(b^))
    assert_false(SurrealValue.raw_bytes(c^) == SurrealValue.raw_bytes(List[UInt8]()))


def test_kind_names() raises:
    assert_equal(SurrealValue.string("x").kind_name(), "string")
    assert_equal(SurrealValue.record_str("t", "i").kind_name(), "record")
    assert_equal(SurrealValue.point(1.0, 2.0).kind_name(), "geometry")
    assert_true(SurrealValue.point(1.0, 2.0).is_geometry())
    assert_false(SurrealValue.string("x").is_geometry())


def test_ident_escaping() raises:
    assert_true(is_simple_ident("user_name"))
    assert_true(is_simple_ident("_x9"))
    assert_false(is_simple_ident("9lives"))
    assert_false(is_simple_ident("has space"))
    assert_false(is_simple_ident(""))
    assert_equal(escape_ident("plain"), "plain")
    assert_equal(escape_ident("has space"), "`has space`")


def test_string_escaping() raises:
    assert_equal(escape_surql_string("hi"), '"hi"')
    assert_equal(escape_surql_string('a"b'), '"a\\"b"')
    assert_equal(escape_surql_string("a\\b"), '"a\\\\b"')
    assert_equal(escape_surql_string("a\nb"), '"a\\nb"')


def test_duration_formatting() raises:
    assert_equal(format_duration(0, 0), "0ns")
    assert_equal(format_duration(90, 0), "1m30s")
    assert_equal(format_duration(3600, 0), "1h")
    assert_equal(format_duration(0, 250000000), "250ms")
    assert_equal(format_duration(0, 1500), "1us500ns")
    assert_equal(format_duration(604800, 0), "1w")


def test_timestamp_formatting() raises:
    assert_equal(format_timestamp(0, 0), "1970-01-01T00:00:00Z")
    assert_equal(format_timestamp(1700000000, 0), "2023-11-14T22:13:20Z")
    assert_equal(format_timestamp(1700000000, 123456789), "2023-11-14T22:13:20.123456789Z")
    # pre-epoch dates must not fall over
    assert_equal(format_timestamp(-86400, 0), "1969-12-31T00:00:00Z")


def test_surql_rendering() raises:
    var o = SurrealValue.object()
    o.set("n", SurrealValue.integer(1))
    o.set("s", SurrealValue.string("x"))
    assert_equal(o.to_surql(), '{ n: 1, s: "x" }')
    assert_equal(SurrealValue.uuid("dead-beef").to_surql(), 'u"dead-beef"')
    assert_equal(SurrealValue.duration(90, 0).to_surql(), "1m30s")
    assert_equal(SurrealValue.file("bucket", "k/v").to_surql(), "f'bucket:/k/v'")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
