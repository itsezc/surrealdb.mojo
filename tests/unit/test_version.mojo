from std.testing import TestSuite, assert_equal, assert_true

from surrealdb import SDK_VERSION


def test_sdk_version_matches_pixi_manifest():
    """SDK_VERSION and pixi.toml's version disagreed (0.2.0 vs 0.1.0)."""
    var manifest: String
    with open("pixi.toml", "r") as f:
        manifest = f.read()
    var found = False
    for line in manifest.split("\n"):
        if line.startswith("version = "):
            assert_equal(String(line), 'version = "' + SDK_VERSION + '"')
            found = True
            break
    assert_true(found)


def main():
    TestSuite.discover_tests[__functions_in_module()]().run()
