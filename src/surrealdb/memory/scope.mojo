# Scope selectors for the Agent Memory wire format.
#
# A scope is a DNF selector: `ScopeSets` is an OR of conjunctive clauses, and
# each clause is a list of slash-paths ALL of which a reader must cover.
#
#     [["team/a"], ["team/b", "clearance/secret"]]
#       == team/a  OR  (team/b AND clearance/secret)
#
# Writes anchor with `scopes`; reads narrow with `lens`, which can only ever
# reduce what is visible.
#
# This replaces the flat `List[String]` the client previously sent under a
# `scope` key. That matched an older revision of the API; the current spec
# (enduser.swagger.json `ScopeSets`) and `@surrealdb/memory` both use the
# nested form under `scopes`.

from std.collections import List

from .json import json_escape


comptime ScopeSets = List[List[String]]


def normalise_scope(clauses: List[List[String]]) -> List[List[String]]:
    """De-duplicate within each clause preserving first-seen order, drop empty
    strings, and drop clauses that empty out. An empty result means "omit the
    field", i.e. the key's default region."""
    var out = List[List[String]]()
    for i in range(len(clauses)):
        var clause = List[String]()
        for j in range(len(clauses[i])):
            var p = clauses[i][j]
            if p.byte_length() == 0:
                continue
            var seen = False
            for k in range(len(clause)):
                if clause[k] == p:
                    seen = True
                    break
            if not seen:
                clause.append(p)
        if len(clause) > 0:
            out.append(clause^)
    return out^


def scope_any(paths: List[String]) -> List[List[String]]:
    """Each path becomes its own clause: a reader covering *any* of them
    matches. `["a", "b"]` -> `[["a"], ["b"]]`."""
    var out = List[List[String]]()
    for i in range(len(paths)):
        var clause = List[String]()
        clause.append(paths[i])
        out.append(clause^)
    return normalise_scope(out)


def scope_all(paths: List[String]) -> List[List[String]]:
    """One clause: a reader must cover *every* path. `["a", "b"]` ->
    `[["a", "b"]]`."""
    var out = List[List[String]]()
    out.append(paths.copy())
    return normalise_scope(out)


def scope_one(path: String) -> List[List[String]]:
    var one = List[String]()
    one.append(path)
    return scope_all(one)


def scope_path(key: String, value: String) -> String:
    """Build a single `key/value` scope path."""
    return key + "/" + value


def scope_pairs(pairs: List[Tuple[String, String]]) -> List[String]:
    """`(key, value)` pairs -> `key/value` paths."""
    var raw = List[String]()
    for i in range(len(pairs)):
        var pair = pairs[i]
        raw.append(pair[0] + "/" + pair[1])
    return raw^


def scope_sets_json(clauses: List[List[String]]) -> String:
    """Serialise a normalised selector as a JSON array of arrays."""
    var norm = normalise_scope(clauses)
    var out = String("[")
    for i in range(len(norm)):
        if i > 0:
            out += ","
        out += "["
        for j in range(len(norm[i])):
            if j > 0:
                out += ","
            out += json_escape(norm[i][j])
        out += "]"
    return out + "]"


def is_empty_scope(clauses: List[List[String]]) -> Bool:
    return len(normalise_scope(clauses)) == 0
