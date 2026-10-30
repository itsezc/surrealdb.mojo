from std.testing import TestSuite, assert_equal, assert_raises, assert_true

from surrealdb.query_builder import (
    CreateBuilder,
    DeleteBuilder,
    InsertBuilder,
    QueryBuilder,
    SelectBuilder,
    UpdateBuilder,
    UpsertBuilder,
    parse_target,
    render_target,
)
from surrealdb.client.core import AsyncSurrealClient, AsyncTransactionHandle
from surrealdb.value import RecordId, Value, ValueKind


def test_select_builder_basic():
    var sql = SelectBuilder("person").build()
    assert_equal(sql, "SELECT * FROM person;")


def test_select_builder_fields():
    var sql = SelectBuilder("person").fields("id, name").build()
    assert_equal(sql, "SELECT id, name FROM person;")


def test_select_builder_where():
    var sql = SelectBuilder("person").where_clause("age > 18").build()
    assert_equal(sql, "SELECT * FROM person WHERE age > 18;")


def test_select_builder_limit_start():
    var sql = SelectBuilder("person").limit(10).start(20).build()
    assert_equal(sql, "SELECT * FROM person LIMIT 10 START 20;")


def test_select_builder_order_by():
    var sql = SelectBuilder("person").order_by("name ASC").build()
    assert_equal(sql, "SELECT * FROM person ORDER BY name ASC;")


def test_select_builder_fetch():
    var sql = SelectBuilder("person").fetch("friends").build()
    assert_equal(sql, "SELECT * FROM person FETCH friends;")


def test_select_builder_chained():
    var sql = (
        SelectBuilder("person")
        .fields("id, name")
        .where_clause("age > 18")
        .limit(10)
        .start(0)
        .build()
    )
    assert_equal(sql, "SELECT id, name FROM person WHERE age > 18 LIMIT 10 START 0;")


def test_create_builder_content():
    var sql = CreateBuilder("person:alice").content('{"name": "Alice"}').build()
    assert_equal(sql, "CREATE `person:alice` CONTENT { name: 'Alice' };")


def test_create_builder_set():
    var sql = CreateBuilder("person").set_field("name", '"Alice"').build()
    assert_equal(sql, 'CREATE person SET name = "Alice";')


def test_update_builder_content():
    var sql = UpdateBuilder("person:alice").content('{"name": "Bob"}').build()
    assert_equal(sql, "UPDATE `person:alice` CONTENT { name: 'Bob' };")


def test_update_builder_merge():
    var sql = UpdateBuilder("person:alice").merge('{"age": 30}').build()
    assert_equal(sql, "UPDATE `person:alice` MERGE { age: 30 };")


def test_update_builder_patch():
    var sql = UpdateBuilder("person:alice").patch("[{}]").build()
    assert_equal(sql, "UPDATE `person:alice` PATCH [{}];")


def test_upsert_builder():
    var sql = UpsertBuilder("person:alice").content('{"name": "Alice"}').build()
    assert_equal(sql, "UPSERT `person:alice` CONTENT { name: 'Alice' };")


def test_delete_builder_basic():
    var sql = DeleteBuilder("person:alice").build()
    assert_equal(sql, "DELETE `person:alice`;")


def test_delete_builder_where():
    var sql = DeleteBuilder("person").where_clause("age < 18").build()
    assert_equal(sql, "DELETE person WHERE age < 18;")


def test_insert_builder_basic():
    var sql = InsertBuilder("person").values('[{"name": "Alice"}]').build()
    assert_equal(sql, "INSERT INTO person [{ name: 'Alice' }];")


def test_insert_builder_relation():
    var sql = InsertBuilder("likes").relation().values("[{}]").build()
    assert_equal(sql, "INSERT RELATION INTO likes [{}];")


def test_legacy_query_builder():
    var qb = QueryBuilder("person")
    qb.where_clause("age > 18")
    qb.limit(5)
    var sql = qb.build()
    assert_equal(sql, "SELECT * FROM person WHERE age > 18 LIMIT 5;")


def test_targets_are_escaped():
    # A string target is one table name, colon and all.
    assert_equal(SelectBuilder("person:42").build(), "SELECT * FROM `person:42`;")
    assert_equal(SelectBuilder("my-table").build(), "SELECT * FROM `my-table`;")
    assert_equal(
        SelectBuilder("person; DELETE person").build(),
        "SELECT * FROM `person; DELETE person`;",
    )
    assert_equal(
        DeleteBuilder("person:x; DELETE person").build(),
        "DELETE `person:x; DELETE person`;",
    )
    assert_equal(
        InsertBuilder("t`; DELETE t; --").values("[]").build(),
        "INSERT INTO `t\\`; DELETE t; --` [];",
    )


def test_data_is_parsed_and_escaped():
    # Data that is not JSON is rejected rather than spliced into the query.
    with assert_raises(contains="not valid JSON"):
        _ = CreateBuilder("person").content("{}; DELETE person").build()
    var sql = CreateBuilder("person").content('{"name": "x\'}; DELETE person; --"}').build()
    assert_equal(sql, "CREATE person CONTENT { name: 'x\\'}; DELETE person; --' };")


def test_update_where_follows_data_clause():
    var sql = UpdateBuilder("person").merge('{"adult": true}').where_clause("age >= 18").build()
    assert_equal(sql, "UPDATE person MERGE { adult: true } WHERE age >= 18;")


def test_parse_target():
    # A plain string is ALWAYS a table name. It is never parsed as a record id
    # and never refused for containing a colon: a table can be named that way.
    assert_equal(parse_target("person").kind, ValueKind.TABLE)
    assert_equal(parse_target("person").as_table().name, "person")
    for text in [
        "person:tobie",
        "person:1",
        "person:-7",
        "person:a:b",
        "person:`a:b`",
        "person:⟨a b⟩",
        "person:u'550e8400-e29b-41d4-a716-446655440000'",
        "temperature:ulid()",
        "weather:['London', '2025-02-14']",
        "person:1..5",
        "`my-table`:alice",
        "`a:b`",
        "person:",
    ]:
        var target = parse_target(text)
        assert_equal(target.kind, ValueKind.TABLE)
        assert_equal(target.as_table().name, text)
    # Such a name is escaped, so it renders as one table and cannot inject.
    assert_equal(render_target(parse_target("person:1")), "`person:1`")
    assert_equal(render_target(parse_target("person:tobie")), "`person:tobie`")
    assert_equal(
        render_target(parse_target("x:y; REMOVE TABLE x; --")), "`x:y; REMOVE TABLE x; --`"
    )
    # A record is given as a typed value, with any kind of key.
    var rid = Value.record_id("person", Value.integer(1))
    assert_equal(render_target(rid), "person:1")
    assert_equal(render_target(Value(RecordId("person", "tobie"))), "person:tobie")
    assert_equal(render_target(Value.table("10_product")), "`10_product`")
    assert_equal(render_target(Value.table("select")), "`select`")
    with assert_raises():
        _ = parse_target("")


def test_transaction_data_names_avoid_caller_bindings():
    var txn = AsyncTransactionHandle(AsyncSurrealClient(), None, None)
    var vars = Value.object()
    vars.put("data_1", 7)
    _ = txn.query("RETURN $data_1;", vars)
    var data = Value.object()
    data.put("n", 1)
    _ = txn.create(Value.table("person"), data)
    assert_equal(txn.statements[1], "CREATE person CONTENT $data_2;")
    assert_equal(txn.vars["data_1"].as_int(), 7)
    assert_equal(txn.vars["data_2"]["n"].as_int(), 1)


def main():
    TestSuite.discover_tests[__functions_in_module()]().run()
