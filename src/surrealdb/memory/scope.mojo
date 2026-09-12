# Scope normalisation for the AgentMemory wire format.
#
# Scope is a list of slash-path strings, e.g. `["team/eng"]`. A `key/value`
# path narrows the write region; fewer path segments make a memory visible to
# more queries, more segments make it more specific. `scope_paths` normalises a
# caller-supplied list the same way the Python reference SDK does as of
# surrealdb.py PR #264: order-preserving de-duplication, dropping empties.
# `scope_pair` / `scope_pairs` build `key/value` paths from key/value inputs.

from std.collections import List


def scope_paths(paths: List[String]) -> List[String]:
    """Order-preserving de-duplication; drops empty strings. An empty result is
    valid and represents the key's default write region."""
    var out = List[String]()
    for i in range(len(paths)):
        var p = paths[i]
        if p.byte_length() == 0:
            continue
        var seen = False
        for j in range(len(out)):
            if out[j] == p:
                seen = True
                break
        if not seen:
            out.append(p)
    return out^


def scope_path(key: String, value: String) -> String:
    """Build a single `key/value` scope path."""
    return key + "/" + value


def scope_pairs(pairs: List[Tuple[String, String]]) -> List[String]:
    """Build `key/value` paths from `(key, value)` pairs, then normalise."""
    var raw = List[String]()
    for i in range(len(pairs)):
        var pair = pairs[i]
        raw.append(pair[0] + "/" + pair[1])
    return scope_paths(raw)
