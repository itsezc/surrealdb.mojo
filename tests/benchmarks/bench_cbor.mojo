from std.time import perf_counter_ns
from std.collections import List, Optional

from surrealdb.cbor import CborCodec
from surrealdb.types import RpcRequest

def main() raises:
    var codec = CborCodec()
    # RpcRequest.params holds pre-encoded CBOR items, one per positional arg.
    var params = List[List[UInt8]]()
    params.append(codec.encode_text("SELECT 1"))
    params.append(codec.encode_text("{}"))
    var req = RpcRequest(id="1", method="query", params=Optional(params^))

    var iters = 100000
    var start = perf_counter_ns()

    var total = Int(0)
    for _ in range(iters):
        var out = codec.encode_rpc_request(req)
        total += len(out)

    var elapsed = perf_counter_ns() - start
    print("encoded bytes:", total)
    print("iterations:", iters)
    print("elapsed:", elapsed)
