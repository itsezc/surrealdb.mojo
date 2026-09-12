from std.testing import TestSuite, assert_equal, assert_true, assert_false
from std.collections import List, Optional

from surrealdb.cbor import decode_value
from surrealdb.json.value_json import encode_value_json, parse_json_value
from surrealdb.query import BoundQuery, bind_all, bound
from surrealdb.rpc.envelope import RequestBuilder
from surrealdb.value import SurrealValue, ValueKind


def test_bind_allocates_sequential_placeholders() raises:
    var q = BoundQuery("SELECT * FROM user WHERE ")
    var a = q.bind(SurrealValue.string("alex"))
    var b = q.bind(SurrealValue.integer(30))
    assert_equal(a, "$bind__0")
    assert_equal(b, "$bind__1")
    assert_equal(q.binding_count(), 2)
    assert_equal(q.get_binding("bind__0").value().as_string(), "alex")
    assert_equal(q.get_binding("bind__1").value().as_int(), 30)


def test_values_never_reach_the_statement_text() raises:
    """The whole point: a hostile `thing` must not become SurrealQL."""
    var hostile = "user; DELETE user"
    var q = BoundQuery("SELECT * FROM ")
    q.append(q.bind(SurrealValue.table(hostile)))
    assert_equal(q.query, "SELECT * FROM $bind__0")
    assert_false("DELETE" in q.query)
    assert_equal(q.get_binding("bind__0").value().as_string(), hostile)


def test_named_bindings_reject_collisions() raises:
    var q = BoundQuery("RETURN $x;")
    _ = q.bind_named("x", SurrealValue.integer(1))
    var raised = False
    try:
        _ = q.bind_named("x", SurrealValue.integer(2))
    except:
        raised = True
    assert_true(raised, "a duplicate binding name must raise")
    assert_equal(q.get_binding("x").value().as_int(), 1)


def test_merge_bindings_rejects_duplicates() raises:
    var a = BoundQuery("A")
    _ = a.bind(SurrealValue.integer(1))
    var b = BoundQuery("B")
    _ = b.bind(SurrealValue.integer(2))
    # both allocated `bind__0`, so merging must raise rather than pick one
    var raised = False
    try:
        a.extend(b)
    except:
        raised = True
    assert_true(raised, "colliding placeholder names must raise on merge")


def test_extend_concatenates_disjoint_queries() raises:
    var a = BoundQuery("SELECT 1")
    var b = BoundQuery("; SELECT 2", counter=50)
    _ = b.bind(SurrealValue.integer(7))
    a.extend(b)
    assert_equal(a.query, "SELECT 1; SELECT 2")
    assert_equal(a.get_binding("bind__50").value().as_int(), 7)


def test_bound_helper_has_no_bindings() raises:
    var q = bound("INFO FOR DB")
    assert_equal(q.query, "INFO FOR DB")
    assert_false(q.has_bindings())


def test_bind_all_substitutes_in_order() raises:
    var vals = List[SurrealValue]()
    vals.append(SurrealValue.string("a"))
    vals.append(SurrealValue.integer(2))
    var q = bind_all("SELECT ? FROM t WHERE n = ?;", vals)
    assert_equal(q.query, "SELECT $bind__0 FROM t WHERE n = $bind__1;")
    assert_equal(q.get_binding("bind__0").value().as_string(), "a")
    assert_equal(q.get_binding("bind__1").value().as_int(), 2)


def test_bind_all_arity_mismatch_raises() raises:
    var one = List[SurrealValue]()
    one.append(SurrealValue.integer(1))
    var raised = False
    try:
        _ = bind_all("SELECT ? , ?;", one)
    except:
        raised = True
    assert_true(raised, "too few values must raise")

    var three = List[SurrealValue]()
    for i in range(3):
        three.append(SurrealValue.integer(i))
    raised = False
    try:
        _ = bind_all("SELECT ?;", three)
    except:
        raised = True
    assert_true(raised, "too many values must raise")


# ----- the wire encoding of bindings ---------------------------------------


def test_bindings_encode_as_a_cbor_map_not_a_text_item() raises:
    """v1 encoded the whole bindings JSON string as a single CBOR *text* item,
    so SurrealDB answered "Expected vars to be object, got Some(String(...))"
    and bindings silently did not work on the default transport."""
    var builder = RequestBuilder("cbor")
    var q = BoundQuery("RETURN $a;")
    _ = q.bind_named("a", SurrealValue.integer(42))
    var req = builder.query_bound(q)

    assert_equal(len(req.params), 2)
    # params[1] is the bindings object: major type 5 (map), not 3 (text)
    var first = Int(req.params[1][0])
    assert_equal(first >> 5, 5, "bindings must be a CBOR map")

    var decoded = decode_value(req.params[1])
    assert_equal(decoded.kind, ValueKind.OBJECT)
    assert_equal(decoded.get_or_null("a").as_int(), 42)


def test_empty_bindings_encode_as_an_empty_map() raises:
    var builder = RequestBuilder("cbor")
    var req = builder.query_bound(BoundQuery("RETURN 1;"))
    var decoded = decode_value(req.params[1])
    assert_equal(decoded.kind, ValueKind.OBJECT)
    assert_equal(len(decoded), 0)


def test_legacy_bindings_json_now_encodes_as_a_map() raises:
    """The `bindings_json` string form has to produce a map too."""
    var builder = RequestBuilder("cbor")
    var req = builder.query("RETURN $a + $b;", '{"a": 20, "b": 22}')
    var decoded = decode_value(req.params[1])
    assert_equal(decoded.kind, ValueKind.OBJECT)
    assert_equal(decoded.get_or_null("a").as_int(), 20)
    assert_equal(decoded.get_or_null("b").as_int(), 22)


def test_json_format_bindings() raises:
    var builder = RequestBuilder("json")
    var q = BoundQuery("RETURN $a;")
    _ = q.bind_named("a", SurrealValue.string("x"))
    var req = builder.query_bound(q)
    var text = String(unsafe_from_utf8=Span(req.params[1]))
    assert_equal(text, '{"a":"x"}')


# ----- SQON-J ---------------------------------------------------------------


def _json_round_trip(value: SurrealValue) raises -> SurrealValue:
    return parse_json_value(encode_value_json(value))


def test_sqonj_round_trips_tagged_types() raises:
    var cases = List[SurrealValue]()
    cases.append(SurrealValue.null())
    cases.append(SurrealValue.none())
    cases.append(SurrealValue.boolean(True))
    cases.append(SurrealValue.integer(-5))
    cases.append(SurrealValue.string('quotes " and \\ and \n'))
    cases.append(SurrealValue.uuid("8c6b0f5a-1e2d-4c3b-9a7e-0d1f2e3a4b5c"))
    cases.append(SurrealValue.decimal("1.25"))
    cases.append(SurrealValue.table("user"))
    cases.append(SurrealValue.duration(90, 0))
    cases.append(SurrealValue.datetime(1700000000, 0))
    cases.append(SurrealValue.record_str("user", "alex"))
    cases.append(SurrealValue.record("user", SurrealValue.integer(1)))
    cases.append(SurrealValue.file("bucket", "key"))
    for i in range(len(cases)):
        var back = _json_round_trip(cases[i])
        assert_true(
            back == cases[i],
            String("sqon-j round trip changed ") + cases[i].to_surql()
            + " -> " + back.to_surql(),
        )


def test_sqonj_bytes_round_trip() raises:
    var raw = List[UInt8]()
    for i in range(10):
        raw.append(UInt8(i * 25))
    var v = SurrealValue.raw_bytes(raw^)
    assert_true(_json_round_trip(v) == v)


def test_sqonj_range_keeps_bound_inclusivity() raises:
    var r = SurrealValue.range(
        Optional(SurrealValue.integer(1)), True,
        Optional(SurrealValue.integer(9)), False,
    )
    var back = _json_round_trip(r)
    assert_true(back.has_begin())
    assert_true(back.begin_inclusive())
    assert_true(back.has_end())
    assert_false(back.end_inclusive(), "an exclusive end must not become inclusive")


def test_sqonj_escapes_user_dollar_keys() raises:
    """A user object with a `$`-prefixed key must not be mistaken for a tag."""
    var o = SurrealValue.object()
    o.set("$uuid", SurrealValue.string("not really a uuid"))
    var encoded = encode_value_json(o)
    assert_true("$object" in encoded)
    var back = parse_json_value(encoded)
    assert_equal(back.kind, ValueKind.OBJECT)
    assert_equal(back.get_or_null("$uuid").as_string(), "not really a uuid")


def test_sqonj_parses_plain_json() raises:
    var v = parse_json_value('{"a": [1, 2.5, true, null], "b": {"c": "d"}}')
    assert_equal(v.get_or_null("a").at(0).as_int(), 1)
    assert_equal(v.get_or_null("a").at(1).as_float(), 2.5)
    assert_equal(v.get_or_null("a").at(2).as_bool(), True)
    assert_true(v.get_or_null("a").at(3).is_null())
    assert_equal(v.get_or_null("b").get_or_null("c").as_string(), "d")


def test_sqonj_parses_unicode_escapes() raises:
    assert_equal(parse_json_value('"\\u0041\\u00e9"').as_string(), "Aé")
    # surrogate pair -> a single astral codepoint
    assert_equal(parse_json_value('"\\ud83d\\ude00"').as_string(), "😀")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
