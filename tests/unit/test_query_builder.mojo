from std.testing import TestSuite, assert_equal, assert_true

from surrealdb.query_builder import (
    CreateBuilder,
    DeleteBuilder,
    InsertBuilder,
    QueryBuilder,
    SelectBuilder,
    UpdateBuilder,
    UpsertBuilder,
)


def test_select_builder_basic() raises:
    var sql = SelectBuilder("person").build()
    assert_equal(sql, "SELECT * FROM person;")


def test_select_builder_fields() raises:
    var sql = SelectBuilder("person").fields("id, name").build()
    assert_equal(sql, "SELECT id, name FROM person;")


def test_select_builder_where() raises:
    var sql = SelectBuilder("person").where_clause("age > 18").build()
    assert_equal(sql, "SELECT * FROM person WHERE age > 18;")


def test_select_builder_limit_start() raises:
    var sql = SelectBuilder("person").limit(10).start(20).build()
    assert_equal(sql, "SELECT * FROM person LIMIT 10 START 20;")


def test_select_builder_order_by() raises:
    var sql = SelectBuilder("person").order_by("name ASC").build()
    assert_equal(sql, "SELECT * FROM person ORDER BY name ASC;")


def test_select_builder_fetch() raises:
    var sql = SelectBuilder("person").fetch("friends").build()
    assert_equal(sql, "SELECT * FROM person FETCH friends;")


def test_select_builder_chained() raises:
    var sql = (
        SelectBuilder("person")
        .fields("id, name")
        .where_clause("age > 18")
        .limit(10)
        .start(0)
        .build()
    )
    assert_equal(sql, "SELECT id, name FROM person WHERE age > 18 LIMIT 10 START 0;")


def test_create_builder_content() raises:
    var sql = CreateBuilder("person:alice").content('{"name": "Alice"}').build()
    assert_equal(sql, 'CREATE person:alice CONTENT {"name": "Alice"};')


def test_create_builder_set() raises:
    var sql = CreateBuilder("person").set_field("name", '"Alice"').build()
    assert_equal(sql, 'CREATE person SET name = "Alice";')


def test_update_builder_content() raises:
    var sql = UpdateBuilder("person:alice").content('{"name": "Bob"}').build()
    assert_equal(sql, 'UPDATE person:alice CONTENT {"name": "Bob"};')


def test_update_builder_merge() raises:
    var sql = UpdateBuilder("person:alice").merge('{"age": 30}').build()
    assert_equal(sql, 'UPDATE person:alice MERGE {"age": 30};')


def test_update_builder_patch() raises:
    var sql = UpdateBuilder("person:alice").patch("[{}]").build()
    assert_equal(sql, "UPDATE person:alice PATCH [{}];")


def test_upsert_builder() raises:
    var sql = UpsertBuilder("person:alice").content('{"name": "Alice"}').build()
    assert_equal(sql, 'UPSERT person:alice CONTENT {"name": "Alice"};')


def test_delete_builder_basic() raises:
    var sql = DeleteBuilder("person:alice").build()
    assert_equal(sql, "DELETE person:alice;")


def test_delete_builder_where() raises:
    var sql = DeleteBuilder("person").where_clause("age < 18").build()
    assert_equal(sql, "DELETE person WHERE age < 18;")


def test_insert_builder_basic() raises:
    var sql = InsertBuilder("person").values('[{"name": "Alice"}]').build()
    assert_equal(sql, 'INSERT INTO person [{"name": "Alice"}];')


def test_insert_builder_relation() raises:
    var sql = InsertBuilder("likes").relation().values("[{}]").build()
    assert_equal(sql, "INSERT RELATION INTO likes [{}];")


def test_legacy_query_builder() raises:
    var qb = QueryBuilder("person")
    qb.where_clause("age > 18")
    qb.limit(5)
    var sql = qb.build()
    assert_equal(sql, "SELECT * FROM person WHERE age > 18 LIMIT 5;")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
