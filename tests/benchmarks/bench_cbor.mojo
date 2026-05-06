from std.time import now
from std.collections import List, Optional

from surrealdb.cbor import CborCodec
from surrealdb.types import RpcRequest

def main() raises:
    var codec = CborCodec()
    var params = List[String]()
    params.append("SELECT 1")
    params.append("{}")
    var req = RpcRequest(id="1", method="query", params=Optional(params))

    var iters = 100000
    var start = now()

    var total = Int(0)
    for _ in range(iters):
        var out = codec.encode_rpc_request(req)
        total += len(out)

    var elapsed = now() - start
    print("encoded bytes:", total)
    print("iterations:", iters)
    print("elapsed:", elapsed)
